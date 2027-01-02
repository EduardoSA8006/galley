import 'dart:async';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/app/app.dart';
import 'package:galley_example/app/router.dart';
import 'package:galley_example/features/reader/data/book_repository.dart';
import 'package:galley_example/features/reader/domain/reader_settings.dart';
import 'package:galley_example/features/reader/domain/speech_engine.dart';
import 'package:galley_example/features/reader/presentation/read_aloud_controller.dart';
import 'package:galley_example/features/reader/presentation/search_sheet.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';

/// Motor de voz falso: guarda o que foi falado e deixa o teste decidir
/// quando cada frase termina (ou termina sozinha, com [autoComplete]).
class FakeSpeechEngine implements SpeechEngine {
  FakeSpeechEngine({this.isAvailable = true, this.autoComplete = false});

  final bool isAvailable;
  final bool autoComplete;
  final spoken = <String>[];
  int stopCount = 0;
  final _progress = StreamController<({int start, int end})>.broadcast();
  final _completed = StreamController<void>.broadcast();

  /// A frase em curso terminou.
  void finish() => _completed.add(null);

  @override
  Future<bool> get available async => isAvailable;

  @override
  Future<void> speak(String text, {String? language}) async {
    spoken.add(text);
    if (autoComplete) scheduleMicrotask(finish);
  }

  @override
  Future<void> stop() async => stopCount++;

  @override
  Stream<({int start, int end})> get progress => _progress.stream;

  @override
  Stream<void> get completed => _completed.stream;
}

/// Relógio das barras que só anda quando o teste manda.
class _ManualTimer implements Timer {
  _ManualTimer(this.delay, this._callback);

  final Duration delay;
  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;

  /// O prazo venceu.
  void fire() {
    expect(isActive, isTrue);
    isActive = false;
    _callback();
  }
}

/// Repositório cujo livro não é EPUB: `openSample` falha com
/// `NotAnEpubException` antes de existir controller.
class _NotAnEpubRepository implements BookRepository {
  @override
  Future<EpubInfo> readSampleInfo() async => EpubInfo(
    metadata: EpubMetadata(titles: [EpubTitle(text: 'Quebrado')]),
    version: EpubVersion.epub3,
    rendition: const EpubRendition(),
    direction: PageProgressionDirection.ltr,
    drmProtected: false,
  );

  @override
  Future<EpubBook> openSample() =>
      EpubBook.fromBytes(Uint8List.fromList([1, 2, 3]));
}

/// Abre o app com [_NotAnEpubRepository] e devolve o roteador.
Future<GoRouter> _pumpBroken(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bookRepositoryProvider.overrideWithValue(_NotAnEpubRepository()),
      ],
      child: const GalleyExampleApp(),
    ),
  );
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  await _until(tester, () => _shows('library-book'));
  final container = ProviderScope.containerOf(
    tester.element(find.byType(GalleyExampleApp)),
  );
  return container.read(routerProvider);
}

/// Deixa o worker (isolate), o laço de eventos real e os quadros andarem até
/// [done] valer.
Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  int tries = 500,
}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue);
}

bool _shows(String key) => find.byKey(Key(key)).evaluate().isNotEmpty;

/// Abre o app com o livro de exemplo e devolve o que os testes precisam.
class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  late final EpubBook book;

  Future<void> start({
    SpeechEngine? engine,
    Timer Function(Duration, void Function())? barsTimer,
  }) async {
    book = (await tester.runAsync(
      () => EpubBook.fromBytes(File('assets/sample.epub').readAsBytesSync()),
    ))!;
    addTearDown(() async {
      // Desmonta a árvore (cancela o relógio das barras) antes do fim.
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bookProvider.overrideWith((ref) => book),
          if (engine != null) speechEngineProvider.overrideWithValue(engine),
          if (barsTimer != null) barsTimerProvider.overrideWithValue(barsTimer),
        ],
        child: const GalleyExampleApp(),
      ),
    );
    await until(
      () => find.byKey(const Key('library-book')).evaluate().isNotEmpty,
    );
  }

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(GalleyExampleApp)));

  GalleyController get controller =>
      container.read(readerControllerProvider).requireValue;

  ReaderState get state => controller.value;

  /// Deixa o worker (isolate) e os quadros andarem até [done] valer.
  Future<void> until(bool Function() done, {int tries = 500}) =>
      _until(tester, done, tries: tries);

  Future<void> openReader() async {
    // Da biblioteca passa pelos detalhes; depois de sair do leitor já se está
    // na página de detalhes.
    if (find.byKey(const Key('library-book')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('library-book')));
    }
    await until(() => find.byKey(const Key('book-read')).evaluate().isNotEmpty);
    await tester.tap(find.byKey(const Key('book-read')));
    await until(() => find.byType(GalleyReader).evaluate().isNotEmpty);
    await until(
      () =>
          container.read(readerControllerProvider).hasValue &&
          state.status is ReaderReady,
    );
    // O `until` decide pelo controller; um quadro a mais tira da árvore o
    // indicador de abertura antes do próximo gesto.
    await tester.pump();
  }

  /// Deixa a folha inferior (rota nova) montar e terminar de subir.
  Future<void> settleSheet() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Rect get readerRect =>
      tester.getTopLeft(find.byType(GalleyReader)) &
      tester.getSize(find.byType(GalleyReader));

  /// Escolhe o modo de leitura antes de [openReader]: com o leitor aberto, a
  /// troca pode acontecer no meio do teste e mover o texto.
  void setMode(ReadingMode mode) => container
      .read(readerSettingsProvider.notifier)
      .update((s) => s.copyWith(mode: mode));

  /// Uma palavra do primeiro parágrafo da Seção 1.1: na primeira página em
  /// qualquer modo e fora de link, ao contrário do centro da tela.
  Future<Offset> wordPoint() async {
    SearchHit? hit;
    final search = controller.search('navegador');
    final sub = search.results.listen((h) => hit ??= h);
    await until(() => hit != null);
    await tester.runAsync(sub.cancel);
    search.cancel();
    final rects = controller.rectsFor(hit!.start, hit!.end);
    expect(rects, isNotEmpty, reason: 'a palavra está na tela');
    return readerRect.topLeft + rects.first.center;
  }

  /// Long-press numa palavra e espera o menu de seleção.
  Future<void> selectWord() async {
    await tester.longPressAt(await wordPoint());
    await until(
      () =>
          controller.selection.value != null &&
          !controller.selection.value!.isAdjusting &&
          find.byKey(const Key('selection-menu')).evaluate().isNotEmpty,
    );
  }

  /// Toca em [at] (coordenada global) e deixa o evento chegar.
  Future<void> tapAndWait(Offset at, bool Function() done) async {
    await tester.tapAt(at);
    await until(done);
  }

  bool get barsVisible => container.read(barsVisibleProvider);

  Future<void> showBars() async {
    if (barsVisible) {
      // Já na tela, mas podem sumir antes do próximo toque: recomeça os 3 s.
      container.read(barsVisibleProvider.notifier).show();
      return;
    }
    await tester.tapAt(tester.getCenter(find.byType(GalleyReader)));
    await tester.pump();
    expect(barsVisible, isTrue);
  }
}

void main() {
  // Binding "ao vivo": relógio real. O leitor usa um worker (isolate) de
  // verdade e agenda trabalho com timers de duração zero; sob o relógio
  // falso do `testWidgets` padrão, `pump` pode girar sem fim esperando uma
  // resposta do worker que só chega no laço de eventos real.
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tocar no livro abre o GalleyReader e fica ReaderReady', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    expect(find.text('Livro de Exemplo do Galley'), findsOneWidget);
    await h.openReader();
    expect(find.byType(GalleyReader), findsOneWidget);
    expect(h.state.status, isA<ReaderReady>());
    expect(h.state.page, 1);
  });

  testWidgets('toque no centro alterna as barras, que somem após 3 s', (
    tester,
  ) async {
    final h = _Harness(tester);
    // O relógio é do teste: abrir o livro pode passar dos 3 s reais.
    late _ManualTimer timer;
    await h.start(
      barsTimer: (delay, hide) => timer = _ManualTimer(delay, hide),
    );
    await h.openReader();
    expect(h.barsVisible, isTrue);
    expect(timer.delay, const Duration(seconds: 3));
    timer.fire();
    await tester.pump();
    expect(h.barsVisible, isFalse);
    final center = tester.getCenter(find.byType(GalleyReader));
    await tester.tapAt(center);
    await tester.pump();
    expect(h.barsVisible, isTrue);
    expect(find.byKey(const Key('page-indicator')), findsOneWidget);
    expect(timer.delay, const Duration(seconds: 3));
    timer.fire();
    await tester.pump();
    expect(h.barsVisible, isFalse);
    // O segundo toque esconde, e o relógio para.
    await tester.tapAt(center);
    await tester.pump();
    expect(h.barsVisible, isTrue);
    await tester.tapAt(center);
    await tester.pump();
    expect(h.barsVisible, isFalse);
    expect(timer.isActive, isFalse);
  });

  testWidgets('item do sumário muda o capítulo', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    expect(h.state.chapter?.spineIndex, 0);
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-toc')));
    await h.settleSheet();
    // Sumário aninhado: capítulo e seções.
    expect(find.text('Segundo capítulo'), findsOneWidget);
    expect(find.text('Seção 2.1'), findsOneWidget);
    await tester.tap(find.text('Segundo capítulo'));
    await h.until(() => h.state.chapter?.spineIndex == 1);
    expect(h.state.chapter?.spineIndex, 1);
  });

  testWidgets('mudar o tema não muda a página', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    await h.until(() => h.state.estimatedTotalPages > 2);
    // Espera a virada acabar: um toque no meio dela só a assenta. Se abrir o
    // livro passou dos 3 s das barras, o toque que as mostra se perderia.
    var settled = false;
    final events = h.controller.events.listen((e) {
      if (e is PositionSettled) settled = true;
    });
    addTearDown(events.cancel);
    unawaited(h.controller.next());
    await h.until(() => settled && h.state.page == 2);
    final before = h.state.position;
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-preferences')));
    await h.settleSheet();
    await tester.tap(find.text('Escuro'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      h.container.read(readerSettingsProvider).themeKind,
      ReaderThemeKind.dark,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(h.state.page, 2);
    expect(h.state.position, before);
  });

  testWidgets('trocar para rolagem mantém o capítulo', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    unawaited(h.controller.goToSpine(1));
    await h.until(() => h.state.chapter?.spineIndex == 1);
    h.container
        .read(readerSettingsProvider.notifier)
        .update((s) => s.copyWith(mode: ReadingMode.scroll));
    await h.until(() => h.controller.layout.mode == ReadingMode.scroll);
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(h.state.status, isA<ReaderReady>());
    expect(h.state.chapter?.spineIndex, 1);
  });

  testWidgets('ir para segundo plano salva a posição de retomada', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    await h.until(() => h.state.estimatedTotalPages > 2);
    await tester.pump(const Duration(milliseconds: 300));
    // A abertura não salva nada.
    expect(h.container.read(savedPositionProvider), isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final saved = h.container.read(savedPositionProvider);
    expect(saved, isNotEmpty);
    expect(
      h.container
          .read(savedPositionProvider.notifier)
          .load(BookRepository.sampleId)
          ?.position,
      h.state.resumePosition,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('sair e voltar põe o resultado da busca na mesma altura', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    h.setMode(ReadingMode.scroll);
    await h.openReader();
    SearchHit? last;
    var done = false;
    final search = h.controller.search('livro');
    final sub = search.results.listen(
      (hit) => last = hit,
      onDone: () => done = true,
    );
    await h.until(() => done);
    await tester.runAsync(sub.cancel);
    final hit = last!;
    double? top() => h.controller.rectsFor(hit.start, hit.end).firstOrNull?.top;
    unawaited(h.controller.showSearchHit(hit, alignment: 1 / 3));
    await h.until(() => h.container.read(savedPositionProvider).isNotEmpty);
    await h.until(() => top() != null);
    final before = top()!;
    expect(before, greaterThan(50), reason: 'o cenário: longe do topo');

    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-back')));
    await h.until(() => find.byType(GalleyReader).evaluate().isEmpty);
    await tester.pump(const Duration(milliseconds: 500));

    await h.openReader();
    await h.until(() => top() != null);
    expect(h.state.resumePosition, hit.start);
    expect(top(), closeTo(before, 1));

    // A mesma posição noutra altura não emite `PositionSettled`: quem a salva é
    // a saída do leitor.
    final saved = h.container.read(savedPositionProvider);
    unawaited(h.controller.goTo(hit.start, alignment: 2 / 3));
    await h.until(() => h.state.resumeAlignment == 2 / 3);
    await h.until(() => (top() ?? before) > before + 50);
    await tester.pump(const Duration(milliseconds: 500));
    expect(h.container.read(savedPositionProvider), same(saved));
    final lower = top()!;
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-back')));
    await h.until(() => find.byType(GalleyReader).evaluate().isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);

    await h.openReader();
    await h.until(() => top() != null);
    expect(top(), closeTo(lower, 1));
  });

  testWidgets(
    'sair e voltar restaura a página e descarta o controller antigo',
    (tester) async {
      final h = _Harness(tester);
      await h.start();
      await h.openReader();
      await h.until(() => h.state.estimatedTotalPages > 2);
      // A abertura não salva nada (só o PositionSettled salva).
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.container.read(savedPositionProvider), isEmpty);
      unawaited(h.controller.next());
      await h.until(() => h.state.page == 2);
      // O salvamento vem do evento PositionSettled (assíncrono), no fim da virada.
      await h.until(() => h.container.read(savedPositionProvider).isNotEmpty);
      final old = h.controller;

      await h.showBars();
      await tester.tap(find.byKey(const Key('reader-back')));
      await h.until(() => find.byType(GalleyReader).evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      // Descartado: usar o controller antigo é erro de uso.
      expect(() => old.addListener(() {}), throwsFlutterError);

      await h.openReader();
      expect(identical(h.controller, old), isFalse);
      await h.until(() => h.state.page == 2);
      expect(h.state.status, isA<ReaderReady>());
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in ReadingMode.values) {
    testWidgets('seleção, destaque e remoção no modo ${mode.name}', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.start();
      h.setMode(mode);
      await h.openReader();
      expect(h.controller.layout.mode, mode);

      await h.selectWord();
      expect(find.byKey(const Key('selection-menu')), findsOneWidget);
      expect(find.text('Copiar'), findsOneWidget);
      final selection = h.controller.selection.value!;

      await tester.tap(find.byKey(const Key('selection-color-66ffeb3b')));
      await h.until(() => h.controller.highlights.length == 1);
      await h.until(() => h.controller.selection.value == null);
      await h.until(
        () => find.byKey(const Key('selection-menu')).evaluate().isEmpty,
      );
      expect(h.controller.highlights.single.start, selection.start);
      expect(
        h.controller.highlights.single.style,
        const HighlightStyle.background(0x66FFEB3B),
      );

      // Toca dentro do destaque: a folha com "Remover".
      final rect = h.controller
          .rectsFor(selection.start, selection.end)
          .first
          .center;
      await h.tapAndWait(
        h.readerRect.topLeft + rect,
        () => find.text('Remover').evaluate().isNotEmpty,
      );
      await h.settleSheet();
      await tester.tap(find.text('Remover'));
      await h.until(() => h.controller.highlights.isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('sublinhar cria um destaque de sublinhado', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    await h.selectWord();
    await tester.tap(find.byKey(const Key('selection-underline')));
    await h.until(() => h.controller.highlights.length == 1);
    expect(
      h.controller.highlights.single.style,
      const HighlightStyle.underline(0xFFE53935),
    );
  });

  testWidgets('tocar a chamada de nota abre a folha com o GalleyNoteView', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    // A chamada é o único nó de um caractere do 1o parágrafo: acha o nó
    // varrendo `positionAt` (barato, sem toques) e toca no retângulo dele.
    final r = h.readerRect;
    await h.until(
      () => h.controller.positionAt(r.size.center(Offset.zero)) != null,
    );
    Rect? call;
    final seen = <int>{};
    for (var y = 20.0; y < r.height / 2; y += 6) {
      for (var x = 40.0; x < r.width - 40; x += 3) {
        final p = h.controller.positionAt(Offset(x, y));
        if (p == null || !seen.add(p.node)) continue;
        final rects = h.controller.rectsFor(
          DocumentPosition(p.spineIndex, p.node, 0),
          DocumentPosition(p.spineIndex, p.node, 1),
        );
        // O sobrescrito é a menor caixa (fonte reduzida) do parágrafo.
        if (rects.isNotEmpty &&
            (call == null || rects.first.height < call.height)) {
          call = rects.first;
        }
      }
    }
    expect(call, isNotNull);
    await tester.tapAt(r.topLeft + call!.center);
    await h.until(() => find.byType(GalleyNoteView).evaluate().isNotEmpty);
    await h.settleSheet();
    expect(find.text('Ir para a nota'), findsOneWidget);
    expect(find.byType(GalleyNoteView), findsOneWidget);
  });

  group('segurar um link:', () {
    bool linked(String label) =>
        find.semantics.byLabel(label).evaluate().isNotEmpty;

    /// Um ponto no começo da última linha do link [label], na tela: num link
    /// quebrado em duas, o centro pode cair fora dele.
    Offset pointOf(WidgetTester tester, String label) {
      final node = find.semantics.byLabel(label).evaluate().single;
      var rect = node.rect;
      for (SemanticsNode? n = node; n != null; n = n.parent) {
        final transform = n.transform;
        if (transform != null) {
          rect = MatrixUtils.transformRect(transform, rect);
        }
      }
      // A raiz da semântica está em pixels físicos.
      return rect.bottomLeft / tester.view.devicePixelRatio +
          const Offset(3, -6);
    }

    /// Abre o capítulo [spine] e segura o link [label], na página dele.
    Future<_Harness> hold(WidgetTester tester, int spine, String label) async {
      final h = _Harness(tester);
      await h.start();
      await h.openReader();
      unawaited(h.controller.goToSpine(spine));
      await h.until(() => h.state.chapter?.spineIndex == spine);
      await h.settleSheet();
      // Os links da página só existem depois do texto do capítulo.
      final r = h.readerRect;
      await h.until(
        () => h.controller.positionAt(r.size.center(Offset.zero)) != null,
      );
      while (!linked(label)) {
        final page = h.state.page!;
        unawaited(h.controller.next());
        await h.until(() => h.state.page! > page);
        await h.settleSheet();
        expect(h.state.chapter?.spineIndex, spine);
      }
      await tester.longPressAt(pointOf(tester, label));
      return h;
    }

    testWidgets('a nota abre a folha da nota', (tester) async {
      final h = await hold(tester, 0, '1');
      await h.until(() => _shows('note-view'));
      await h.settleSheet();
      expect(find.text('Ir para a nota'), findsOneWidget);
    });

    testWidgets('o externo mostra o endereço, e "Copiar endereço" o copia', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final h = await hold(tester, 0, 'site do projeto');
      await h.until(() => _shows('link-copy'));
      await h.settleSheet();
      expect(find.text('https://example.com/galley'), findsOneWidget);
      await tester.tap(find.text('Copiar endereço'));
      await h.until(() => !_shows('link-copy'));
      expect(copied, 'https://example.com/galley');
    });

    testWidgets('o interno mostra "Ir para", que navega e fecha a folha', (
      tester,
    ) async {
      final h = await hold(tester, 2, 'figuras do livro');
      await h.until(() => _shows('link-goto'));
      await h.settleSheet();
      expect(h.state.chapter?.spineIndex, 2);
      await tester.tap(find.text('Ir para'));
      await h.until(() => h.state.chapter?.spineIndex == 1);
      await h.until(() => !_shows('link-goto'));
      expect(find.byType(GalleyReader), findsOneWidget);
    });
  });

  testWidgets('toque duplo numa imagem a abre em tela cheia; fechar volta ao '
      'livro', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    // O mapa abre o segundo capítulo.
    unawaited(h.controller.goToSpine(1));
    await h.until(() => h.state.chapter?.spineIndex == 1);
    // A animação da virada termina.
    await h.settleSheet();
    final place = h.state.resumePosition;
    // O meio dele: entre o título e a legenda, longe das bordas de virar.
    final reader = h.readerRect;
    final at = Offset(reader.center.dx, reader.top + reader.height * 0.4);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(at);
    await tester.pump();
    await h.until(() => _shows('image-viewer'));
    await h.settleSheet();
    await h.until(() => find.byType(RawImage).evaluate().isNotEmpty);
    await h.until(
      () => tester.widget<RawImage>(find.byType(RawImage)).image != null,
    );
    expect(find.bySemanticsLabel(RegExp('^Mapa da Ilha')), findsOneWidget);
    // O toque duplo da página amplia.
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    final center = tester.getCenter(find.byType(InteractiveViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await tester.pump();
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2.5);
    await tester.tap(find.byKey(const Key('image-viewer-close')));
    await h.until(() => !_shows('image-viewer'));
    expect(h.state.status, isA<ReaderReady>());
    expect(h.state.resumePosition, place);
  });

  group('tabela em tela cheia:', () {
    /// Abre a tabela do terceiro capítulo com um toque duplo.
    Future<_Harness> openTable(WidgetTester tester) async {
      final h = _Harness(tester);
      await h.start();
      await h.openReader();
      unawaited(h.controller.goToSpine(2));
      await h.until(() => h.state.chapter?.spineIndex == 2);
      await h.settleSheet();
      final at = h.readerRect.center;
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(at);
      await tester.pump();
      await h.until(() => _shows('table-viewer'));
      await h.settleSheet();
      await h.until(
        () => find.semantics.byLabel('figuras do livro').evaluate().isNotEmpty,
      );
      return h;
    }

    testWidgets('o toque duplo abre, com a letra do livro; outro amplia em '
        'volta do ponto e desfaz; fechar volta ao livro', (tester) async {
      final h = await openTable(tester);
      final place = h.state.resumePosition;
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      Matrix4 matrix() => viewer.transformationController!.value;
      final content = tester.getSize(find.byKey(const Key('table-content')));
      expect(content.width, greaterThan(800));
      expect(matrix().isIdentity(), isTrue);
      const at = Offset(600, 200);
      Future<void> doubleTap() async {
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 400));
      }

      await doubleTap();
      expect(matrix().getMaxScaleOnAxis(), 2.5);
      // O ponto tocado fica parado.
      expect(
        MatrixUtils.transformPoint(matrix(), at),
        within<Offset>(distance: 0.01, from: at),
      );
      await doubleTap();
      expect(matrix().getMaxScaleOnAxis(), 1);
      // Volta sem deixar vão entre a tabela e a borda da tela.
      final t = matrix().getTranslation();
      expect(t.x, inInclusiveRange(800 - content.width, 0));
      expect(t.y, inInclusiveRange(600 - content.height, 0));
      await tester.tap(find.byKey(const Key('table-viewer-close')));
      await h.until(() => !_shows('table-viewer'));
      expect(h.state.status, isA<ReaderReady>());
      expect(h.state.resumePosition, place);
    });

    testWidgets('a nota abre por cima da tabela; "Ir para a nota" fecha as '
        'duas', (tester) async {
      final h = await openTable(tester);
      tester.semantics.tap(find.semantics.byLabel('2'));
      await h.until(() => _shows('note-view'));
      await h.settleSheet();
      expect(_shows('table-viewer'), isTrue);
      await tester.tap(find.byKey(const Key('note-goto')));
      await h.until(() => !_shows('note-view') && !_shows('table-viewer'));
      expect(find.byType(GalleyReader), findsOneWidget);
    });

    testWidgets('o link interno fecha a tabela e leva ao lugar', (
      tester,
    ) async {
      final h = await openTable(tester);
      tester.semantics.tap(find.semantics.byLabel('figuras do livro'));
      await h.until(() => h.state.chapter?.spineIndex == 1);
      await h.until(() => !_shows('table-viewer'));
      expect(find.byType(GalleyReader), findsOneWidget);
    });

    testWidgets('segurar um link da tabela: a nota e "Ir para"', (
      tester,
    ) async {
      final h = await openTable(tester);
      tester.semantics.longPress(find.semantics.byLabel('2'));
      await h.until(() => _shows('note-view'));
      await h.settleSheet();
      Navigator.of(tester.element(find.byType(GalleyNoteView))).pop();
      await h.until(() => !_shows('note-view'));
      await h.settleSheet();
      tester.semantics.longPress(find.semantics.byLabel('figuras do livro'));
      await h.until(() => _shows('link-goto'));
      await h.settleSheet();
      await tester.tap(find.text('Ir para'));
      await h.until(() => h.state.chapter?.spineIndex == 1);
      await h.until(() => !_shows('link-goto') && !_shows('table-viewer'));
    });

    testWidgets('na tabela mais alta que a tela, o botão de fechar não cobre '
        'conteúdo', (tester) async {
      final h = await openTable(tester);
      await tester.binding.setSurfaceSize(const Size(800, 300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final close = find.byKey(const Key('table-viewer-close'));
      final table = find.byType(GalleyTableView);
      final viewer = find.byKey(const Key('table-viewer'));
      await h.until(() => tester.getSize(viewer).height == 300);
      expect(tester.getSize(table).height, greaterThan(300));
      expect(
        tester.getRect(table).top,
        greaterThanOrEqualTo(tester.getRect(close).bottom),
      );
      await tester.tap(close);
      await h.until(() => !_shows('table-viewer'));
    });

    testWidgets('a folga dos lados não passa da margem do leitor', (
      tester,
    ) async {
      final h = await openTable(tester);
      double side() => tester.getRect(find.byType(GalleyTableView)).left;
      expect(side(), 16);
      h.container
          .read(readerSettingsProvider.notifier)
          .update((s) => s.copyWith(margin: 8));
      await h.until(() => side() == 8);
    });

    testWidgets('com leitor de tela, a tabela rola nos dois sentidos', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final h = await openTable(tester);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('table-viewer')),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.byKey(const Key('table-viewer-close')));
      await h.until(() => !_shows('table-viewer'));
    });
  });

  testWidgets('buscar "pagina" lista resultados e tocar leva ao capítulo', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start(engine: FakeSpeechEngine());
    await h.openReader();
    // O resultado esperado, pedido antes de abrir a folha (a busca da
    // folha cancela esta).
    final first = (await tester.runAsync(
      () => h.controller.search('pagina').results.first,
    ))!;
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-search')));
    await h.settleSheet();
    await tester.enterText(find.byKey(const Key('search-field')), 'pagina');
    await tester.tap(find.byKey(const Key('search-submit')));
    await h.until(
      () => find.byKey(const Key('search-hit-0')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('página'), findsWidgets);
    await tester.tap(find.byKey(const Key('search-hit-0')));
    await h.settleSheet();
    expect(find.byType(SearchSheet), findsNothing);
    await h.until(() => h.state.chapter?.spineIndex == first.spineIndex);
    expect(h.state.chapter?.spineIndex, first.spineIndex);
  });

  testWidgets('ler em voz alta fala a primeira frase, segue e para', (
    tester,
  ) async {
    final engine = FakeSpeechEngine();
    final h = _Harness(tester);
    await h.start(engine: engine);
    await h.openReader();
    await h.until(
      () => find.byTooltip('Ler em voz alta').evaluate().isNotEmpty,
    );
    final expected = (await tester.runAsync(() async {
      final reader = await h.controller.sentencesFrom(h.state.position!);
      final sentence = await reader.next();
      await reader.dispose();
      return sentence!.text;
    }))!;
    await h.showBars();
    await tester.tap(find.byTooltip('Ler em voz alta'));
    await h.until(() => engine.spoken.isNotEmpty);
    expect(engine.spoken.first, startsWith(expected));
    engine.finish();
    await h.until(() => engine.spoken.length == 2);
    await h.showBars();
    await h.until(() => find.byTooltip('Parar').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Parar'));
    await tester.pump();
    expect(engine.stopCount, greaterThan(0));
    expect(h.container.read(readAloudProvider).status, ReadAloudStatus.idle);
  });

  testWidgets('a leitura chega ao fim do livro e limpa a faixa falada', (
    tester,
  ) async {
    final engine = FakeSpeechEngine(autoComplete: true);
    final h = _Harness(tester);
    await h.start(engine: engine);
    await h.openReader();
    await h.until(
      () => find.byTooltip('Ler em voz alta').evaluate().isNotEmpty,
    );
    await h.showBars();
    await tester.tap(find.byTooltip('Ler em voz alta'));
    await h.until(
      () =>
          h.state.chapter?.spineIndex == 2 &&
          h.container.read(readAloudProvider).status == ReadAloudStatus.idle,
      tries: 3000,
    );
    // Voltar ao repouso só acontece depois do `clearSpoken` do fim.
    expect(h.state.chapter?.spineIndex, 2);
    expect(engine.spoken.length, greaterThan(2));
  });

  testWidgets('sem motor de voz, o botão de ler não aparece', (tester) async {
    final h = _Harness(tester);
    await h.start(engine: FakeSpeechEngine(isAvailable: false));
    await h.openReader();
    await h.showBars();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('reader-search')), findsOneWidget);
    expect(find.byTooltip('Ler em voz alta'), findsNothing);
  });

  testWidgets('completed repetido e pause seguido de stop não dão erro', (
    tester,
  ) async {
    final engine = FakeSpeechEngine();
    final h = _Harness(tester);
    await h.start(engine: engine);
    await h.openReader();
    await h.until(
      () => find.byTooltip('Ler em voz alta').evaluate().isNotEmpty,
    );
    final reader = h.container.read(readAloudProvider.notifier);
    unawaited(reader.start());
    await h.until(() => engine.spoken.length == 1);
    // O motor dispara `completed` duas vezes seguidas.
    engine
      ..finish()
      ..finish();
    await h.until(() => engine.spoken.length == 2);
    expect(tester.takeException(), isNull);

    // Pausa e para sem continuar.
    await reader.pause();
    expect(h.container.read(readAloudProvider).status, ReadAloudStatus.paused);
    final stops = engine.stopCount;
    await reader.stop();
    expect(engine.stopCount, greaterThan(stops));
    expect(h.container.read(readAloudProvider).status, ReadAloudStatus.idle);
    expect(tester.takeException(), isNull);
  });

  group('bytes que não são EPUB', () {
    testWidgets('vindo da biblioteca: erro visível e "Voltar" volta', (
      tester,
    ) async {
      final router = await _pumpBroken(tester);
      unawaited(router.push(readerPath));
      await _until(tester, () => _shows('reader-failed'));
      expect(find.textContaining('NotAnEpubException'), findsOneWidget);
      await tester.tap(find.byKey(const Key('reader-back')));
      await _until(tester, () => !_shows('reader-failed'));
      expect(find.byKey(const Key('library-book')), findsOneWidget);
    });

    testWidgets('aberto direto em /reader (sem pilha): "Voltar" vai à '
        'biblioteca', (tester) async {
      final router = await _pumpBroken(tester);
      router.go(readerPath);
      await _until(tester, () => _shows('reader-failed'));
      expect(router.canPop(), isFalse);
      expect(find.textContaining('NotAnEpubException'), findsOneWidget);
      await tester.tap(find.byKey(const Key('reader-back')));
      await _until(tester, () => !_shows('reader-failed'));
      expect(find.byKey(const Key('library-book')), findsOneWidget);
    });
  });
}
