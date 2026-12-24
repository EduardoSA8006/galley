/// O app de teste: mostra a página vazia ou o leitor e mede quando pedido.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming, PlatformDispatcher;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

import 'config.g.dart';
import 'open_mark.dart';
import 'page_probe.dart';
import 'run_flow.dart';

/// O sistema por baixo do app.
abstract interface class HostPlatform {
  /// O pedido que abriu o app.
  Future<Launch> launch();

  /// Liga os avisos de pedido novo, com o app já aberto, e de foco: o
  /// instante em que a janela o ganhou, ou `null` se o perdeu.
  void listen({
    required void Function(Launch) onLaunch,
    required void Function(int? sinceUs) onFocus,
  });

  /// `refreshRate` e `bootMinusMonoNs`, para o resultado.
  Future<Map<String, Object?>> deviceState();
}

/// Sobe o app e atende os pedidos de [platform], com os livros de [books].
Future<void> runHost(
  HostPlatform platform, {
  Map<String, HostBook> books = hostBooks,
}) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final host = _Host(platform, books, binding);
  runApp(_HostView(shown: host.shown, root: host.root));
  platform.listen(onLaunch: host.serve, onFocus: host.onFocus);
  host.serve(await platform.launch());
}

final class _Host {
  _Host(this._platform, this._books, WidgetsBinding binding) {
    binding.addTimingsCallback(_onTimings);
    void endOfFrame(Duration _) {
      _recorder?.onFrameEnd();
      // Não pede quadro: só acompanha os que houver.
      binding.addPostFrameCallback(endOfFrame);
    }

    binding.addPostFrameCallback(endOfFrame);
  }

  final HostPlatform _platform;
  final Map<String, HostBook> _books;
  final ValueNotifier<GalleyController?> shown = ValueNotifier(null);
  final GlobalKey root = GlobalKey();
  MarkRecorder? _recorder;
  Opening? _opening;
  int? _firstFrameUs;
  int? _focusedSinceUs;
  bool _focusLost = false;
  Future<void> _queue = Future.value();

  void _onTimings(List<FrameTiming> timings) {
    _firstFrameUs ??= timings.first.timestampInMicroseconds(
      FramePhase.rasterFinish,
    );
    _recorder?.onTimings(timings);
  }

  void onFocus(int? sinceUs) {
    _focusedSinceUs = sinceUs;
    _focusLost = sinceUs == null;
    _recorder?.onFocus(sinceUs);
  }

  /// Um pedido por vez: o que chega no meio de outro espera a vez.
  void serve(Launch launch) => _queue = _queue
      .then((_) => _serve(launch))
      .onError<Object>((e, _) => debugPrint('pedido recusado: $e'));

  Future<void> _serve(Launch launch) async {
    final request = LaunchRequest.parse(launch.extras);
    final config = _books[request.book];
    if (config == null) throw FormatException('book inválido', request.book);
    // O sha256 no nome: outro livro com o mesmo id nunca é aproveitado.
    final book = File(
      '${launch.filesDir}/${request.book}-${config.sha256.substring(0, 12)}'
      '.epub',
    );
    if (request.hold) {
      await _opening?.close();
      _opening = null;
      if (!await _matches(book, config)) await _copyBook(request.book, book);
      return _write(launch, request, 'held', const {});
    }
    Map<String, Object?> refused(String reason) => {
      'cold': refusedCold(reason),
      'warm': const <Object>[],
    };
    final refusal = coldRefusal(launch, hasBook: book.existsSync());
    var measured = refusal != null
        ? refused(refusal)
        : await measureRun(
            processStartUs: launch.processStartUs,
            firstFrameUs: () => _firstFrameUs,
            open: (observe) => _open(book, config, observe),
            wait: Future<void>.delayed,
            warmOpens: warmOpens,
            observation: observation,
            blankPage: blankPage,
          );
    // Conferido depois de medir: antes, a leitura entraria na abertura fria.
    if (refusal == null && !await _matches(book, config)) {
      measured = refused('livro-diferente');
    }
    await _write(launch, request, 'done', {
      ...measured,
      'processToActivityMs': (launch.activityUs - launch.processStartUs) / 1000,
      ...await _platform.deviceState(),
    });
  }

  Opening _open(File file, HostBook config, Duration observe) {
    final calledUs = monotonicUs();
    final recorder = _recorder = MarkRecorder(
      inspect: () {
        final box = root.currentContext?.findRenderObject();
        return box == null
            ? (verdict: PageVerdict.none, page: null, content: null)
            : inspectPage(
                box,
                spineIndex: config.spineIndex,
                prefix: config.prefix,
              );
      },
      frameNumber: () => PlatformDispatcher.instance.frameData.frameNumber,
      nowUs: monotonicUs,
      observe: observe,
      deadline: markDeadline,
    );
    final controller = GalleyController(
      layout: const GalleyLayout(mode: ReadingMode.singlePage),
      diagnostics: _Diagnostics(recorder.onDiagnostic),
    );
    if (_focusLost || _focusedSinceUs != null) {
      recorder.onFocus(_focusedSinceUs);
    }
    shown.value = controller;
    final book = EpubBook.open(file.path);
    unawaited(
      book
          .then(
            (b) => controller.open(
              b,
              at: DocumentPosition(config.spineIndex, 0, 0),
            ),
          )
          .onError<Object>((e, _) {
            debugPrint('abertura falhou: $e');
            recorder.onOpenFailed();
          }),
    );
    return _opening = _GalleyOpening(calledUs, recorder.result, () async {
      shown.value = null;
      await WidgetsBinding.instance.endOfFrame;
      controller.dispose();
      await book.then((b) => b.close()).onError<Object>((_, _) {});
    });
  }

  Future<bool> _matches(File book, HostBook config) async =>
      book.existsSync() &&
      '${await sha256.bind(book.openRead()).first}' == config.sha256;

  Future<void> _copyBook(String id, File target) async {
    final data = await rootBundle.load('assets/books/$id.epub');
    await _replace(target, Uint8List.sublistView(data));
  }

  Future<void> _write(
    Launch launch,
    LaunchRequest request,
    String state,
    Map<String, Object?> measured,
  ) async {
    final run = request.run;
    if (run == null) return;
    final json = {
      'v': 1,
      'markVersion': markVersion,
      'run': run,
      'state': state,
      ...measured,
    };
    await _replace(
      File('${launch.filesDir}/$run.json'),
      utf8.encode(jsonEncode(json)),
    );
  }

  /// Grava em arquivo temporário e renomeia: quem lê nunca vê metade.
  Future<void> _replace(File target, List<int> bytes) async {
    final partial = File('${target.path}.parcial');
    await partial.writeAsBytes(bytes, flush: true);
    await partial.rename(target.path);
  }
}

final class _GalleyOpening implements Opening {
  _GalleyOpening(this.calledUs, this.mark, this._close);
  final Future<void> Function() _close;
  @override
  final int calledUs;
  @override
  final Future<OpenMark> mark;
  @override
  Future<void> close() => _close();
}

final class _Diagnostics implements DiagnosticSink {
  _Diagnostics(this._onCode);
  final void Function(String code) _onCode;
  @override
  void report(Diagnostic diagnostic) => _onCode(diagnostic.code);
}

/// A página vazia ou o leitor do controller mostrado.
class _HostView extends StatelessWidget {
  const _HostView({required this.shown, required this.root});

  final ValueNotifier<GalleyController?> shown;
  final GlobalKey root;

  @override
  Widget build(BuildContext context) => MediaQuery.fromView(
    view: View.of(context),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: KeyedSubtree(
          key: root,
          child: ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, controller, _) => controller == null
                ? const SizedBox.expand()
                : GalleyReader(
                    key: ObjectKey(controller),
                    controller: controller,
                  ),
          ),
        ),
      ),
    ),
  );
}
