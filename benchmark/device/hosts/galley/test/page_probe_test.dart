import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../lib/open_mark.dart';
import '../lib/page_probe.dart';
import 'support/epubs.dart';
import 'support/timings.dart';

/// O Galley em teste avisa o capítulo indisponível (da 0.2.4 em diante) ou o
/// pula em silêncio?
bool get _hasNotice {
  final lock = File('pubspec.lock').readAsStringSync();
  final v = RegExp(
    r'\n  galley:\n(?:    .*\n)*?    version: "(\d+)\.(\d+)\.(\d+)',
  ).firstMatch(lock)!;
  final [major, minor, patch] = [for (var i = 1; i < 4; i++) int.parse(v[i]!)];
  return (major * 1000 + minor) * 1000 + patch >= 2004;
}

/// Página falsa: o nome é o que o medidor procura.
final class RenderGalleyPage extends RenderBox {
  final snapshot = (
    content: (
      start: const DocumentPosition(1, 0, 0),
      paragraphs: [(spec: (text: goodText))],
    ),
  );
}

void main() {
  const prefix = 'A lanterna do farol acendeu antes da chu';
  const cover = '<p>Capa com algum texto de abertura do livro.</p>';
  // O U+00A0 e a quebra viram um espaço só no texto comparado.
  final good = '<p>${goodText.replaceFirst(' ', '&#160;\n ')}</p>';

  late GalleyController controller;
  final root = GlobalKey();

  PageHit inspect({int spineIndex = 1, String prefix = prefix}) => inspectPage(
    root.currentContext!.findRenderObject()!,
    spineIndex: spineIndex,
    prefix: prefix,
  );

  Future<void> show(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = GalleyController();
    await tester.pumpWidget(
      MediaQuery.fromView(
        view: tester.view,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: KeyedSubtree(
            key: root,
            child: GalleyReader(controller: controller),
          ),
        ),
      ),
    );
  }

  /// Bombeia quadros, com o tempo real de que o worker precisa, até [done].
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 1500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done(), isTrue, reason: '${controller.value.status}');
  }

  /// Fecha tudo dentro do teste: o leitor ainda tem temporizadores (até
  /// 10 s, o da imagem), e o `testWidgets` os cobra antes dos `addTearDown`.
  Future<void> close(WidgetTester tester, [EpubBook? book]) async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    if (book != null) await tester.runAsync(book.close);
    await tester.pump(const Duration(seconds: 15));
  }

  /// Teste com [chapters] abertos em [at].
  void testOpened(
    String description,
    List<String?> chapters,
    Future<void> Function(WidgetTester tester) body, {
    DocumentPosition? at = const DocumentPosition(1, 0, 0),
  }) => testWidgets(description, (tester) async {
    await show(tester);
    final book = await tester.runAsync(
      () => EpubBook.fromBytes(tinyEpub(chapters: chapters)),
    );
    try {
      final opening = controller.open(book!, at: at);
      await pumpUntil(tester, () => controller.value.status is ReaderReady);
      await opening;
      await tester.pump();
      await body(tester);
    } finally {
      await close(tester, book);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('antes de abrir: nenhuma página', (tester) async {
    await show(tester);
    expect(inspect().verdict, PageVerdict.none);
    await close(tester);
  });

  test('página sem tamanho não está na tela', () {
    expect(
      inspectPage(RenderGalleyPage(), spineIndex: 1, prefix: prefix).verdict,
      PageVerdict.none,
    );
  });

  testOpened('página certa', [cover, good], (tester) async {
    final hit = inspect();
    expect(hit.verdict, PageVerdict.ok);
    expect(hit.content, same(contentOf(hit.page!)));
  });

  testOpened('aberto no começo, esperado o item 1', [cover, good], (
    tester,
  ) async {
    expect(inspect().verdict, PageVerdict.wrongPage);
  }, at: null);

  testOpened('item certo com outro texto', [cover, good], (tester) async {
    expect(inspect(prefix: 'Outro começo').verdict, PageVerdict.wrongPage);
    expect(inspect(spineIndex: 0).verdict, PageVerdict.wrongPage);
  });

  testOpened(
    'capítulo ausente nunca é a página certa',
    [cover, null, '<p>Terceiro capítulo do livro.</p>'],
    (tester) async {
      expect(
        inspect().verdict,
        _hasNotice ? PageVerdict.unavailable : PageVerdict.wrongPage,
      );
    },
  );

  testOpened(
    'página só com imagem não conta',
    [cover, '<div><img src="ponto.png" alt=""/></div>'],
    (tester) async {
      expect(inspect().verdict, PageVerdict.none);
    },
  );

  testOpened('repaginar depois da marca conta como troca', [cover, good], (
    tester,
  ) async {
    var now = 0;
    final recorder =
        MarkRecorder(inspect: inspect, frameNumber: () => 1, nowUs: () => now)
          ..onFocus(0)
          ..onFrameEnd();
    recorder.onTimings([frameTiming(1, at: 0)]);
    now = 1000;
    recorder.onFrameEnd();
    final before = inspect().content;

    now = 300000;
    controller.layout = const GalleyLayout(margins: PageInsets.all(60));
    await pumpUntil(tester, () {
      final content = inspect().content;
      return content != null && !identical(content, before);
    });
    recorder.onFrameEnd();
    await tester.pump(const Duration(seconds: 3));
    final mark = await recorder.result;
    expect(mark.invalid, isNull);
    expect(mark.changedAtUs, 300000);
  });
}
