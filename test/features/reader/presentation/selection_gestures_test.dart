// Gestos de seleção (Task 14): long-press na palavra (também a partida
// pela hifenização), estender segurando, alças com troca de papéis,
// travessia de páginas (paginada, lado a lado) e autorrolagem, sempre
// dentro do capítulo; alças escondidas na virada e na repaginação; o toque
// com seleção ativa só limpa; `enableSelection: false` desliga tudo.
import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/real_fonts.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;
const Offset _center = Offset(_w / 2, _h / 2);
const GalleyLayout _spread = GalleyLayout(
  mode: ReadingMode.spread,
  spreadGap: 20,
);
const GalleyLayout _scroll = GalleyLayout(mode: ReadingMode.scroll);

/// PNG 1 × 1 (a imagem dos testes de `<img>`).
const List<int> _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

final class _Rig {
  _Rig(this.tester, this.h, this.taps);

  final WidgetTester tester;
  final ControllerHarness h;
  final List<Offset> taps;

  GalleyController get c => h.controller;
  ReaderSession get session => h.engine.session!;

  SelectionGestures get gestures =>
      tester.widget<SelectionHandles>(find.byType(SelectionHandles)).gestures;

  static Future<_Rig> open(
    WidgetTester tester, {
    EpubBook? book,
    int chapters = 2,
    int lines = 100,
    GalleyLayout layout = const GalleyLayout(),
    bool enableSelection = true,
    TextMeasurer? measurer,
    ProbeChapterSource Function(ChapterSource inner)? wrap,
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final b =
        book ??
        (await tester.runAsync(
          () => readerBook(
            chapters: chapters,
            linesPerChapter: lines,
            css: kRigCss,
          ),
        ))!;
    final taps = <Offset>[];
    final h = ControllerHarness(layout: layout, measurer: measurer, wrap: wrap)
      ..settler = tester.pump;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyReader(
          controller: h.controller,
          edgeTaps: const EdgeTapZones(),
          onTap: taps.add,
          enableSelection: enableSelection,
        ),
      ),
    );
    await h.openReady(b);
    final r = _Rig(tester, h, taps);
    await r.settle();
    expect(h.state.status, isA<ReaderReady>());
    return r;
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pumpAndSettle();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  /// O primeiro nó de texto do capítulo [spine] que começa com [prefix].
  int textNode(int spine, [String prefix = 'aaaa']) {
    final tree = readerPaginatorOf(c)!.treeOf(spine)!;
    for (var n = 0; n < tree.nodeCount; n++) {
      if (tree.kindOf(n) == NodeKind.text &&
          tree.textOf(n).startsWith(prefix)) {
        return n;
      }
    }
    throw StateError('sem nó "$prefix"');
  }

  /// O centro da caixa de `[a, b)` na tela.
  Offset centerOf(DocumentPosition a, DocumentPosition b) =>
      c.rectsFor(a, b).first.center;

  /// O centro da palavra que começa em [k] do nó [n] (palavras de 4).
  Offset word(int n, int k, {int spine = 0}) => centerOf(
    DocumentPosition(spine, n, k),
    DocumentPosition(spine, n, k + 4),
  );

  /// Long-press em [p] e solta.
  Future<void> longPress(Offset p) async {
    await tester.longPressAt(p);
    await tester.pumpAndSettle();
  }

  ReadingText text(int spine) => h.engine.readings!.peek(spine)!.text;

  Finder get handles => find.byType(SelectionHandle);

  /// A alça de início ([isStart]) ou de fim na tela.
  Offset handle({required bool isStart}) => tester.getCenter(
    find.byWidgetPredicate((w) => w is SelectionHandle && w.isStart == isStart),
  );

  List<ReaderInteraction> get selects => [
    for (final e in h.events.whereType<ReaderInteraction>())
      if (e.kind == InteractionKind.select) e,
  ];

  /// Segura a alça ([isStart]) pela metade de cima do alvo (a de baixo de
  /// uma alça na última linha sai da tela) e leva o dedo a [to] em passos;
  /// devolve o gesto (ainda segurando).
  Future<TestGesture> grab({required bool isStart, required Offset to}) async {
    final from = handle(isStart: isStart) - const Offset(0, 16);
    final g = await tester.startGesture(from);
    const steps = 8;
    for (var i = 1; i <= steps; i++) {
      await g.moveTo(Offset.lerp(from, to, i / steps)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    return g;
  }

  /// Bombeia [d] em quadros de 16 ms (a autorrolagem anda por quadro).
  Future<void> frames(Duration d) async {
    var t = Duration.zero;
    while (t < d) {
      await tester.pump(const Duration(milliseconds: 16));
      t += const Duration(milliseconds: 16);
    }
  }
}

/// Livro de um capítulo com `extraordinariamente de …` hifenizável (`pt`).
/// Fonte cujo texto de leitura sai do cache ([outOfCache]: `peekReading`
/// nulo) e cujo pedido de texto espera [release].
final class _HeldReadings extends ProbeChapterSource {
  _HeldReadings(super.inner);

  bool outOfCache = false;
  Completer<void>? release;

  @override
  ChapterReading? peekReading(int spine) =>
      outOfCache ? null : super.peekReading(spine);

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) async {
    final r = await super.reading(spine, priority: priority);
    await release?.future;
    return r;
  }
}

/// Fonte cujo `restyle` espera [hold]: a mudança pedida ainda não chegou ao
/// paginador.
final class _HeldRestyle extends ProbeChapterSource {
  _HeldRestyle(super.inner);

  Completer<void>? hold;

  @override
  Future<RestyleKind> restyle(
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) async {
    await hold?.future;
    return super.restyle(preferences, environment);
  }
}

Future<EpubBook> _hyphenBook(
  WidgetTester tester,
) async => (await tester.runAsync(
  () => readerBook(
    chapters: 1,
    css: 'body{margin:0} p{margin:0; hyphens:auto}',
    body: (_) =>
        '<p lang="pt">${List.generate(700, (i) => i.isEven ? 'extraordinariamente' : 'de').join(' ')}</p>',
  ),
))!;

/// Parágrafo `rtl` (árabe) com palavras latinas hifenizáveis: a linha que
/// parte uma delas é remontada com o `-` e a marca de direção (U+200E).
/// Com [manual], os U+00AD são do livro (`hyphens: manual`).
Future<EpubBook> _rtlHyphenBook(
  WidgetTester tester, {
  bool manual = false,
}) async => (await tester.runAsync(
  () => readerBook(
    chapters: 1,
    css: 'body{margin:0} p{margin:0; hyphens:${manual ? 'manual' : 'auto'}}',
    body: (_) =>
        '<p dir="rtl" lang="ar">${List.generate(300, (i) => i.isEven ? (manual ? 'ex&#173;tra&#173;or&#173;di&#173;na&#173;ri&#173;a&#173;men&#173;te' : '<span lang="pt">extraordinariamente</span>') : 'دى').join(' ')}</p>',
  ),
))!;

/// As quebras com hífen inserido de [page]: a posição que continua a
/// palavra na linha seguinte.
List<DocumentPosition> _breaks(PageContent page) {
  final out = <DocumentPosition>[];
  for (var i = 0; i < page.paragraphs.length; i++) {
    final s = page.sourceOf(i);
    if (s == null || !s.hyphen) continue;
    final dash = insertedHyphenIndex(page.paragraphs[i].spec.text);
    final end = s.map.sourceEndAt(dash - 1 - s.delta);
    out.add(DocumentPosition(page.start.spineIndex, end.node, end.offset));
  }
  return out;
}

void main() {
  test('constantes da travessia', () {
    expect(kHandleEdgeBand, 24);
    expect(kHandleEdgeDwell, const Duration(milliseconds: 500));
    expect(kAutoScrollZone, 48);
    expect(kHandleTarget, 48);
  });

  group('long-press', () {
    testWidgets('latino: a palavra, evento select, alças ao soltar', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      final s = r.c.selection.value!;
      expect(s.text, 'aaaa');
      expect(
        (s.start, s.end),
        (DocumentPosition(0, n, 5), DocumentPosition(0, n, 9)),
      );
      expect(s.isAdjusting, isFalse);
      expect(r.selects, hasLength(1));
      expect(r.taps, isEmpty);
      expect(r.handles, findsNWidgets(2));
      await r.close();
    });

    testWidgets('segurar e arrastar estende; isAdjusting até soltar; alças '
        'só depois', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      final g = await tester.startGesture(r.word(n, 0));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(r.c.selection.value!.text, 'aaaa');
      expect(r.c.selection.value!.isAdjusting, isTrue);
      expect(r.handles, findsNothing);
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(50, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final s = r.c.selection.value!;
      expect(s.start, DocumentPosition(0, n, 0));
      expect(s.end.offset, greaterThan(20));
      expect(s.isAdjusting, isTrue);
      expect(r.handles, findsNothing);
      await g.up();
      await tester.pumpAndSettle();
      expect(r.c.selection.value!.isAdjusting, isFalse);
      expect(r.c.selection.value!.end, s.end);
      expect(r.handles, findsNWidgets(2));
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 1, reason: 'o long-press vence o arraste');
      await r.close();
    });

    testWidgets('arraste horizontal antes do long-press vira, sem seleção', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      final g = await tester.startGesture(r.word(n, 100));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(-30, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 600));
      await g.up();
      await r.settle();
      expect(r.h.state.page, 2);
      expect(r.c.selection.value, isNull);
      expect(r.selects, isEmpty);
      await r.close();
    });

    testWidgets('sem texto: margem, entre as páginas do lado a lado e '
        'durante a virada → nada, sem onTap', (tester) async {
      var r = await _Rig.open(tester);
      await r.longPress(const Offset(6, _h / 2));
      expect(r.c.selection.value, isNull);
      // Durante a virada (next do app animando).
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.longPressAt(_center);
      await r.settle();
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      expect(r.selects, isEmpty);
      expect(tester.takeException(), isNull);
      await r.close();

      r = await _Rig.open(tester, layout: _spread, lines: 30);
      final geometry = r.session.viewGeometry;
      expect(geometry, hasLength(2));
      final gap = (geometry[0].$2.right + geometry[1].$2.left) / 2;
      await r.longPress(Offset(gap, _h / 2));
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      expect(tester.takeException(), isNull);
      await r.close();
    });

    testWidgets('numa <img>: (img, 0) até o fim do elemento, texto vazio', (
      tester,
    ) async {
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: '$kRigCss img{display:block; width:200px; height:100px}',
          body: (_) => '<p>aaaa bbbb</p><img src="i.png" alt=""/><p>cccc</p>',
          extra: {'OEBPS/i.png': _png},
        ),
      ))!;
      final r = await _Rig.open(tester, book: book);
      final tree = readerPaginatorOf(r.c)!.treeOf(0)!;
      final img = [
        for (var n = 0; n < tree.nodeCount; n++)
          if (tree.kindOf(n) == NodeKind.element &&
              tree.localNameOf(n) == 'img')
            n,
      ].single;
      final box = r.c.rectsFor(
        DocumentPosition(0, img, 0),
        DocumentPosition(0, img + 1, 0),
      );
      expect(box, isNotEmpty);
      await r.longPress(box.first.center);
      final s = r.c.selection.value!;
      expect(s.start, DocumentPosition(0, img, 0));
      // O fim do elemento (o `sourceEndAt`: o nó depois da subárvore), que o
      // `select` canoniza no próximo ponto visível — o mesmo ponto do texto.
      final text = r.text(0);
      expect(
        s.end,
        text.positionAt(text.offsetOf(DocumentPosition(0, img + 1, 0))),
      );
      expect(s.end > s.start, isTrue);
      expect(s.text, '');
      await r.close();
      // O prazo da decodificação da imagem (que nunca chega no relógio
      // falso).
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('enableSelection: false — segurar não seleciona e nenhuma '
        'alça aparece (nem com select do app)', (tester) async {
      final r = await _Rig.open(tester, enableSelection: false);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      expect(r.c.selection.value, isNull);
      expect(r.selects, isEmpty);
      r.c.select(DocumentPosition(0, n, 0), DocumentPosition(0, n, 4));
      await tester.pumpAndSettle();
      expect(r.c.selection.value!.text, 'aaaa');
      expect(r.handles, findsNothing);
      await r.close();
    });
  });

  // Uma palavra mais larga que a linha é partida mesmo com `hyphens: none`: na
  // sílaba com hífen (pt) ou, sem padrões, por caractere (eo).
  group('palavra maior que a linha', () {
    // Cabem 15 letras na linha: a de 16 deixaria a última sozinha.
    String wordOf(String lang) =>
        lang == 'pt' ? 'extraordinariamente' : 'extraordinariame';
    Future<EpubBook> book(
      WidgetTester tester,
      String lang,
    ) async => (await tester.runAsync(
      () => readerBook(
        chapters: 1,
        css:
            'body{margin:0} '
            'p{margin:0;width:120px;font-size:16px;hyphens:none}',
        // A linha de cima desalinha as palavras do fim das páginas.
        body: (_) =>
            '<p>de</p>'
            '<p lang="$lang">${List.filled(150, wordOf(lang)).join(' ')}</p>',
      ),
    ))!;

    /// Os trechos da palavra [i] nas linhas da página visível.
    List<PositionSpan> halves(PageContent page, String word, int i) {
      final at = i * (word.length + 1);
      return [
        for (final s in page.positions)
          if (s.end > at && s.start < at + word.length) s,
      ];
    }

    // Conforme a largura, a primeira linha fica no pedaço medido e a segunda
    // é remontada (ou começa outro pedaço).
    testWidgets('eo: uma linha é do pedaço, a outra é remontada', (
      tester,
    ) async {
      const word = 'extraordinariamente';
      const widths = [56, 64, 72, 80, 88, 96, 104, 112, 120, 128, 136, 144];
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: 'body{margin:0} p{margin:0;font-size:16px;hyphens:none}',
          body: (_) => [
            for (final w in widths)
              '<p lang="eo" style="width:${w}px">$word</p>',
          ].join(),
        ),
      ))!;
      final r = await _Rig.open(tester, book: book);
      final page = r.h.engine.pages!
          .snapshotOf(r.session.currentPage!)!
          .content;
      for (final s in page.positions) {
        await r.longPress(
          r.centerOf(
            DocumentPosition(0, s.node, s.start),
            DocumentPosition(0, s.node, s.start + 1),
          ),
        );
        expect(r.c.selection.value?.text, word, reason: '$s');
        r.c.clearSelection();
        await r.settle();
      }
      await r.close();
    });

    testWidgets('eo: as linhas em pedaços medidos diferentes, sem nenhuma '
        'remontada', (tester) async {
      const word = 'extraordinariamenteslong';
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css:
              'body{margin:0} '
              'p{margin:0;width:64px;font-size:16px;hyphens:none}',
          body: (_) => '<p lang="eo">${List.filled(40, word).join(' ')}</p>',
        ),
      ))!;
      final r = await _Rig.open(tester, book: book);
      final page = r.h.engine.pages!
          .snapshotOf(r.session.currentPage!)!
          .content;
      expect(page.paragraphs.length, greaterThan(1), reason: 'um pedaço só');
      expect(_breaks(page), isEmpty);
      for (final s in page.positions) {
        // Só as palavras inteiras na página.
        final at = s.start - s.start % (word.length + 1);
        if (at + word.length > page.positions.last.end) continue;
        await r.longPress(
          r.centerOf(
            DocumentPosition(0, s.node, s.start),
            DocumentPosition(0, s.node, s.start + 1),
          ),
        );
        expect(r.c.selection.value?.text, word, reason: '$s');
        r.c.clearSelection();
        await r.settle();
      }
      await r.close();
    });

    for (final lang in ['pt', 'eo']) {
      final word = wordOf(lang);
      testWidgets('$lang: segurar em qualquer parte seleciona a palavra '
          'inteira, sem hífen', (tester) async {
        final r = await _Rig.open(tester, book: await book(tester, lang));
        final page = r.h.engine.pages!
            .snapshotOf(r.session.currentPage!)!
            .content;
        final parts = halves(page, word, 1);
        expect(parts.length, greaterThan(1), reason: 'a palavra coube');
        for (final p in parts) {
          final from = p.start < word.length + 1 ? word.length + 1 : p.start;
          await r.longPress(
            r.centerOf(
              DocumentPosition(0, p.node, from),
              DocumentPosition(0, p.node, from + 1),
            ),
          );
          expect(r.c.selection.value?.text, word, reason: '$p');
          r.c.clearSelection();
          await r.settle();
        }
        await r.close();
      });

      testWidgets('$lang: a outra parte na página seguinte', (tester) async {
        final r = await _Rig.open(tester, book: await book(tester, lang));
        DocumentPosition? cut;
        for (var i = 0; i < 8 && cut == null; i++) {
          final end = r.session.visiblePages.single.end;
          if (end.offset % (word.length + 1) != 0) {
            cut = end;
          } else {
            await r.h.run(r.c.next);
            await r.settle();
          }
        }
        expect(cut, isNotNull, reason: 'nenhuma página parte palavra no fim');
        final b = cut!;
        await r.longPress(
          r.centerOf(DocumentPosition(0, b.node, b.offset - 1), b),
        );
        expect(r.c.selection.value!.text, word);
        r.c.clearSelection();
        await r.h.run(r.c.next);
        await r.settle();
        await r.longPress(
          r.centerOf(b, DocumentPosition(0, b.node, b.offset + 1)),
        );
        expect(r.c.selection.value!.text, word);
        await r.close();
      });
    }

    testWidgets('segurar no - pega a palavra da letra anterior', (
      tester,
    ) async {
      final r = await _Rig.open(tester, book: await book(tester, 'pt'));
      final word = wordOf('pt');
      final page = r.h.engine.pages!
          .snapshotOf(r.session.currentPage!)!
          .content;
      final b = _breaks(page).first;
      final last = r.c
          .rectsFor(DocumentPosition(0, b.node, b.offset - 1), b)
          .first;
      await r.longPress(last.centerRight + const Offset(3, 0));
      expect(r.c.selection.value!.text, word);
      expect(r.c.selection.value!.start.offset, 0);
      await r.close();
    });

    testWidgets('a busca e o texto de leitura não têm o hífen', (tester) async {
      final r = await _Rig.open(tester, book: await book(tester, 'pt'));
      final word = wordOf('pt');
      final page = r.h.engine.pages!
          .snapshotOf(r.session.currentPage!)!
          .content;
      expect(_breaks(page), isNotEmpty);
      expect(r.text(0).text, isNot(contains('-')));
      expect(r.text(0).text, contains('$word $word'));
      await r.close();
    });
  });

  group('palavra hifenizada', () {
    testWidgets('as duas metades na mesma página: segurar em qualquer uma '
        'seleciona a palavra inteira', (tester) async {
      final r = await _Rig.open(tester, book: await _hyphenBook(tester));
      final key = r.session.currentPage!;
      final page = r.h.engine.pages!.snapshotOf(key)!.content;
      final breaks = _breaks(page);
      expect(breaks.length, greaterThan(3), reason: 'sem hífen inserido');
      final b = breaks[1];
      final before = DocumentPosition(0, b.node, b.offset - 1);
      // Primeira metade: o caractere antes do hífen.
      await r.longPress(r.centerOf(before, b));
      expect(r.c.selection.value!.text, 'extraordinariamente');
      r.c.clearSelection();
      // Segunda metade: o primeiro caractere da linha seguinte (a caixa de
      // baixo; o "-" inserido vale o mesmo ponto).
      final after = DocumentPosition(0, b.node, b.offset + 1);
      final rects = r.c.rectsFor(b, after)
        ..sort((x, y) => x.top.compareTo(y.top));
      await r.longPress(rects.last.center);
      expect(r.c.selection.value!.text, 'extraordinariamente');
      await r.close();
    });

    for (final manual in [false, true]) {
      testWidgets('rtl com palavra latina partida (linha remontada com marca '
          'de direção, U+00AD ${manual ? 'do livro' : 'da hifenização'}): '
          'segurar na primeira metade seleciona a palavra inteira', (
        tester,
      ) async {
        final r = await _Rig.open(
          tester,
          book: await _rtlHyphenBook(tester, manual: manual),
        );
        final key = r.session.currentPage!;
        final page = r.h.engine.pages!.snapshotOf(key)!.content;
        final marked = page.paragraphs.where(
          (m) => m.spec.text.endsWith('-\u200E'),
        );
        expect(marked, isNotEmpty, reason: 'sem linha remontada com a marca');
        final breaks = _breaks(page);
        expect(breaks.length, greaterThan(1), reason: 'sem hífen inserido');
        final b = breaks[1];
        await r.longPress(
          r.centerOf(DocumentPosition(0, b.node, b.offset - 1), b),
        );
        expect(r.c.selection.value!.text, 'extraordinariamente');
        await r.close();
      });
    }

    testWidgets('a outra metade na página seguinte: também a palavra inteira', (
      tester,
    ) async {
      final r = await _Rig.open(tester, book: await _hyphenBook(tester));
      // A primeira página cuja última linha parte com hífen.
      DocumentPosition? cut;
      for (var i = 0; i < 12 && cut == null; i++) {
        final key = r.session.currentPage!;
        final page = r.h.engine.pages!.snapshotOf(key)!.content;
        final next = r.session.visiblePages.single.end;
        for (final b in _breaks(page)) {
          if (b == next) cut = b;
        }
        if (cut == null) {
          await r.h.run(r.c.next);
          await r.settle();
        }
      }
      expect(cut, isNotNull, reason: 'nenhuma página parte palavra no fim');
      final b = cut!;
      await r.longPress(
        r.centerOf(DocumentPosition(0, b.node, b.offset - 1), b),
      );
      var s = r.c.selection.value!;
      expect(s.text, 'extraordinariamente');
      expect(s.end > b, isTrue, reason: 'a seleção entra na página seguinte');
      r.c.clearSelection();

      await r.h.run(r.c.next);
      await r.settle();
      expect(r.session.visiblePages.single.start, b);
      await r.longPress(
        r.centerOf(b, DocumentPosition(0, b.node, b.offset + 1)),
      );
      s = r.c.selection.value!;
      expect(s.text, 'extraordinariamente');
      expect(s.start < b, isTrue, reason: 'a seleção volta à página anterior');
      await r.close();
    });
  });

  group('medidor real (ICU)', () {
    for (final (name, text) in [
      ('CJK', '我们今天在图书馆里读了一本很有意思的书。'),
      ('hebraico', 'שלום עולם זהו ספר טוב מאוד לקריאה'),
    ]) {
      testWidgets('$name: a palavra contém o ponto', (tester) async {
        await loadRealFonts();
        final book = (await tester.runAsync(
          () => readerBook(
            chapters: 1,
            css: kRigCss,
            body: (_) => '<p>$text</p>',
          ),
        ))!;
        final r = await _Rig.open(
          tester,
          book: book,
          measurer: const FlutterTextMeasurer(),
        );
        final n = r.textNode(0, text.substring(0, 2));
        for (final k in [2, 7]) {
          final at = DocumentPosition(0, n, k);
          final p = r.centerOf(at, DocumentPosition(0, n, k + 1));
          final under = r.c.positionAt(p)!;
          await r.longPress(p);
          final s = r.c.selection.value!;
          expect(
            s.start <= under && under < s.end,
            isTrue,
            reason: '$s ∌ $under',
          );
          expect(s.text, isNotEmpty);
          r.c.clearSelection();
        }
        await r.close();
      });
    }
  });

  group('alças em texto RTL (medidor real)', () {
    const hebrew =
        'שלום עולם זהו ספר טוב מאוד לקריאה ועוד כמה מילים בשורה הזאת';

    /// Livro de um parágrafo [dir] com o texto hebraico e a seleção de
    /// `[a, b)` do nó dele (já assentada, com as alças).
    Future<(_Rig, DocumentPosition, DocumentPosition)> open(
      WidgetTester tester, {
      required String dir,
      required int from,
      required int to,
    }) async {
      await loadRealFonts();
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: kRigCss,
          body: (_) => '<p style="direction:$dir">$hebrew</p>',
        ),
      ))!;
      final r = await _Rig.open(
        tester,
        book: book,
        measurer: const FlutterTextMeasurer(),
      );
      final n = r.textNode(0, hebrew.substring(0, 2));
      final a = DocumentPosition(0, n, from);
      final b = DocumentPosition(0, n, to);
      r.session.select(a, b);
      await tester.pumpAndSettle();
      expect(r.handles, findsNWidgets(2));
      return (r, a, b);
    }

    /// A caixa do caractere em [p] (de [p] ao seguinte).
    Rect charBox(_Rig r, DocumentPosition p) => r.c
        .rectsFor(p, DocumentPosition(p.spineIndex, p.node, p.offset + 1))
        .single;

    for (final dir in ['rtl', 'ltr']) {
      testWidgets('parágrafo $dir: a alça de início na borda direita do '
          'primeiro caractere e a de fim na esquerda do último', (
        tester,
      ) async {
        final (r, a, b) = await open(tester, dir: dir, from: 5, to: 13);
        final first = charBox(r, a);
        final last = charBox(r, DocumentPosition(0, b.node, b.offset - 1));
        expect(first.left, greaterThan(last.left), reason: 'linha RTL');
        expect(r.handle(isStart: true).dx, moreOrLessEquals(first.right));
        expect(r.handle(isStart: false).dx, moreOrLessEquals(last.left));
        await r.close();
      });

      for (final isStart in [true, false]) {
        testWidgets('parágrafo $dir: pegar a alça de '
            '${isStart ? 'início' : 'fim'} sem andar não muda a seleção; '
            'arrastar segue o dedo', (tester) async {
          final (r, a, b) = await open(tester, dir: dir, from: 5, to: 13);
          final from = r.handle(isStart: isStart) - const Offset(0, 16);
          final g = await tester.startGesture(from);
          await g.moveTo(from);
          await tester.pump(const Duration(milliseconds: 16));
          var s = r.c.selection.value!;
          expect((s.start, s.end), (a, b), reason: 'agarre parado');
          // Arrastar para a esquerda (adiante na ordem RTL) um caractere.
          final step = charBox(r, a).width;
          await g.moveTo(from - Offset(step, 0));
          await tester.pump(const Duration(milliseconds: 16));
          s = r.c.selection.value!;
          if (isStart) {
            expect(s.end, b);
            expect(s.start.offset, inInclusiveRange(a.offset, a.offset + 2));
            expect(s.start, isNot(a));
          } else {
            expect(s.start, a);
            expect(s.end.offset, inInclusiveRange(b.offset, b.offset + 2));
            expect(s.end, isNot(b));
          }
          await g.up();
          await tester.pumpAndSettle();
          await r.close();
        });
      }
    }
  });

  group('alças em linha bidi mista (medidor real)', () {
    // Parágrafo RTL com número e palavras latinas no meio: as caixas da
    // seleção vêm em ordem visual, uma por trecho de direção.
    const mixed = 'שלום עולם 123 hello world זהו ספר טוב';

    Future<(_Rig, DocumentPosition, DocumentPosition)> open(
      WidgetTester tester, {
      required int from,
      required int to,
    }) async {
      await loadRealFonts();
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: kRigCss,
          body: (_) => '<p style="direction:rtl">$mixed</p>',
        ),
      ))!;
      final r = await _Rig.open(
        tester,
        book: book,
        measurer: const FlutterTextMeasurer(),
      );
      final n = r.textNode(0, mixed.substring(0, 2));
      final a = DocumentPosition(0, n, from);
      final b = DocumentPosition(0, n, to);
      r.session.select(a, b);
      await tester.pumpAndSettle();
      expect(r.handles, findsNWidgets(2));
      expect(
        r.c.rectsFor(a, b).length,
        greaterThan(1),
        reason: 'mais de um trecho de direção na seleção',
      );
      return (r, a, b);
    }

    Rect charBox(_Rig r, DocumentPosition p) => r.c
        .rectsFor(p, DocumentPosition(p.spineIndex, p.node, p.offset + 1))
        .single;

    // (início, fim, início em RTL, fim em RTL)
    const cases = [
      (5, 28, true, true), // hebraico … hebraico, com 123 e latim no meio
      (11, 23, false, false), // do meio do 123 ao meio de "world"
      (7, 17, true, false), // hebraico … latim
    ];
    for (final (from, to, startRtl, endRtl) in cases) {
      final name = '[$from, $to)';
      testWidgets('$name: cada alça na borda lógica do caractere da ponta', (
        tester,
      ) async {
        final (r, a, b) = await open(tester, from: from, to: to);
        final first = charBox(r, a);
        final last = charBox(r, DocumentPosition(0, b.node, b.offset - 1));
        expect(
          r.handle(isStart: true).dx,
          moreOrLessEquals(startRtl ? first.right : first.left),
        );
        expect(
          r.handle(isStart: false).dx,
          moreOrLessEquals(endRtl ? last.left : last.right),
        );
        await r.close();
      });

      for (final isStart in [true, false]) {
        final rtl = isStart ? startRtl : endRtl;
        testWidgets('$name: pegar a alça de ${isStart ? 'início' : 'fim'} '
            'sem andar não muda a seleção; arrastar move só a ponta dela', (
          tester,
        ) async {
          final (r, a, b) = await open(tester, from: from, to: to);
          final from0 = r.handle(isStart: isStart) - const Offset(0, 16);
          final g = await tester.startGesture(from0);
          await g.moveTo(from0);
          await tester.pump(const Duration(milliseconds: 16));
          var s = r.c.selection.value!;
          expect((s.start, s.end), (a, b), reason: 'agarre parado');
          // Um caractere adiante na ordem lógica da ponta.
          final step = charBox(r, isStart ? a : b).width;
          await g.moveTo(from0 + Offset(rtl ? -step : step, 0));
          await tester.pump(const Duration(milliseconds: 16));
          s = r.c.selection.value!;
          if (isStart) {
            expect(s.end, b);
            expect(
              s.start.offset,
              inInclusiveRange(a.offset + 1, a.offset + 2),
            );
          } else {
            expect(s.start, a);
            expect(s.end.offset, inInclusiveRange(b.offset + 1, b.offset + 2));
          }
          await g.up();
          await tester.pumpAndSettle();
          await r.close();
        });
      }
    }
  });

  group('alças', () {
    testWidgets('a alça de início além da de fim troca as pontas', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 55));
      final first = r.c.selection.value!;
      expect(
        (first.start, first.end),
        (DocumentPosition(0, n, 55), DocumentPosition(0, n, 59)),
      );
      final selects = r.selects.length;
      // Três linhas abaixo da palavra.
      final g = await r.grab(
        isStart: true,
        to: r.handle(isStart: true) + const Offset(0, 3 * 19.2),
      );
      expect(r.c.selection.value!.isAdjusting, isTrue);
      await g.up();
      await tester.pumpAndSettle();
      final s = r.c.selection.value!;
      expect(s.start, first.end);
      expect(s.end.offset, greaterThan(first.end.offset + 100));
      expect(s.isAdjusting, isFalse);
      expect(r.selects.length, selects + 1);
      expect(r.h.state.page, 1, reason: 'a alça não vira página');
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('escondidas durante a virada de next() e durante '
        'isRepaginating; voltam depois', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      expect(r.handles, findsNWidgets(2));
      unawaited(r.c.next());
      await r.h.drain();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.handles, findsNothing);
      await r.settle();
      unawaited(r.c.previous());
      await r.h.drain();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.handles, findsNothing);
      await r.settle();
      expect(r.handles, findsNWidgets(2));

      r.c.preferences = const ReaderPreferences(
        fontSize: Preference(24, policy: PreferencePolicy.force),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(r.h.state.isRepaginating, isTrue);
      expect(r.handles, findsNothing);
      await r.settle();
      expect(r.h.state.isRepaginating, isFalse);
      expect(r.handles, findsNWidgets(2));
      expect(r.c.selection.value!.text, 'aaaa');
      await r.close();
    });
  });

  group('travessia', () {
    testWidgets('paginada: alça a 10 px da borda direita por 600 ms vira; a '
        'seleção começa na página anterior', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      // Última linha da primeira página (30 linhas de 50 caracteres).
      await r.longPress(r.word(n, 29 * 50 + 10));
      final start = r.c.selection.value!.start;
      final g = await r.grab(
        isStart: false,
        to: Offset(_w - 10, r.handle(isStart: false).dy),
      );
      await r.frames(const Duration(milliseconds: 600));
      expect(r.h.currentPage!.local, 1);
      expect(r.h.pageChanges.last.origin, PageChangeOrigin.gesture);
      // A virada assenta; a alça segue na página nova (sem segunda virada).
      await r.frames(const Duration(milliseconds: 300));
      await g.up();
      await tester.pumpAndSettle();
      final s = r.c.selection.value!;
      final page = r.session.visiblePages.single;
      expect(page.key.local, 1);
      expect(s.start, start);
      expect(s.start < page.start, isTrue);
      expect(s.end > page.start, isTrue);
      expect(s.end.spineIndex, 0);
      expect(s.isAdjusting, isFalse);
      await r.close();
    });

    testWidgets('última página do capítulo: não vira e o fim vai a '
        'text.end', (tester) async {
      // 40 linhas: duas páginas por capítulo.
      final r = await _Rig.open(tester, lines: 40);
      await r.h.run(r.c.next);
      await r.settle();
      expect(r.h.currentPage!.local, 1);
      expect(r.h.state.pagesLeftInChapter, 0);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 31 * 50 + 10));
      final g = await r.grab(
        isStart: false,
        to: Offset(_w - 10, r.handle(isStart: false).dy),
      );
      await r.frames(const Duration(milliseconds: 700));
      expect(r.h.currentPage!.local, 1);
      expect(r.h.currentPage!.spine, 0);
      await g.up();
      await tester.pumpAndSettle();
      expect(r.c.selection.value!.end, r.text(0).end);
      // E para trás, na primeira página: o início do capítulo.
      await r.h.run(r.c.previous);
      await r.settle();
      r.c.select(DocumentPosition(0, n, 50), DocumentPosition(0, n, 54));
      await tester.pumpAndSettle();
      final back = await r.grab(
        isStart: true,
        to: Offset(10, r.handle(isStart: true).dy),
      );
      await r.frames(const Duration(milliseconds: 700));
      expect(r.h.currentPage!.local, 0);
      await back.up();
      await tester.pumpAndSettle();
      expect(r.c.selection.value!.start, r.text(0).positionAt(0));
      expect(r.c.selection.value!.end, DocumentPosition(0, n, 54));
      await r.close();
    });

    testWidgets('arquivo com dois capítulos: a alça atravessa o começo do '
        'segundo e para no fim do arquivo', (tester) async {
      // 60 + 60 linhas: quatro páginas, e o capítulo 2 abre a terceira.
      final book = (await tester.runAsync(
        () => tocBook(
          [
            '<p>${wordsForLines(60)}</p><p id="b">${wordsForLines(60)}</p>',
            '<p>${wordsForLines(40)}</p>',
          ],
          toc:
              tocItem('1', 'ch0.xhtml') +
              tocItem('2', 'ch0.xhtml#b') +
              tocItem('3', 'ch1.xhtml'),
          css: kRigCss,
        ),
      ))!;
      final r = await _Rig.open(tester, book: book);
      final first = r.textNode(0);
      final b = readerPaginatorOf(r.c)!.treeOf(0)!.elementById('b')!;
      expect(readerPaginatorOf(r.c)!.pageOf(DocumentPosition(0, b, 0)), 2);
      await r.h.run(r.c.next);
      await r.settle();
      expect(r.h.currentPage!.local, 1);
      // Última linha da segunda página.
      await r.longPress(r.word(first, 59 * 50 + 10));
      final start = r.c.selection.value!.start;
      final g = await r.grab(
        isStart: false,
        to: Offset(_w - 10, r.handle(isStart: false).dy),
      );
      await r.frames(const Duration(milliseconds: 600));
      expect(r.h.currentPage!.local, 2);
      await r.frames(const Duration(milliseconds: 300));
      await g.up();
      await tester.pumpAndSettle();
      final s = r.c.selection.value!;
      expect(s.start, start);
      expect(s.end.node, greaterThan(b));

      await r.h.run(r.c.next);
      await r.settle();
      expect(r.h.currentPage!.local, 3);
      await r.longPress(r.word(b + 1, 31 * 50 + 10));
      final last = await r.grab(
        isStart: false,
        to: Offset(_w - 10, r.handle(isStart: false).dy),
      );
      await r.frames(const Duration(milliseconds: 700));
      expect(r.h.currentPage!.spine, 0);
      expect(r.h.currentPage!.local, 3);
      await last.up();
      await tester.pumpAndSettle();
      expect(r.c.selection.value!.end, r.text(0).end);
      await r.close();
    });

    group('troca de modo com a alça parada na borda lateral', () {
      const pages = GalleyLayout();

      Future<EpubBook> bookOf(WidgetTester tester, {required bool rtl}) async =>
          (await tester.runAsync(
            () => readerBook(
              linesPerChapter: 70,
              css: kRigCss,
              spineAttrs: rtl ? ' page-progression-direction="rtl"' : '',
            ),
          ))!;

      int turns(_Rig r) => r.h.pageChanges
          .where((e) => e.origin == PageChangeOrigin.gesture)
          .length;

      /// Troca para [layout] e espera a página nova, sem gastar a espera da
      /// borda.
      Future<void> switchTo(_Rig r, GalleyLayout layout) async {
        r.c.layout = layout;
        for (var i = 0; i < 10; i++) {
          await r.tester.pump(const Duration(milliseconds: 1));
          await r.h.drain();
        }
        expect(r.h.state.isRepaginating, isFalse);
      }

      for (final (name, from, rtl) in [
        ('páginas', pages, false),
        ('lado a lado', _spread, false),
        ('páginas da direita para a esquerda', pages, true),
      ]) {
        for (final local in [0, 2]) {
          for (final wait in [50, 400]) {
            testWidgets(
              '$name → rolagem, da página $local, depois de $wait ms: '
              'o texto não salta nem a seleção cresce; o arrasto continua',
              (tester) async {
                final r = await _Rig.open(
                  tester,
                  book: await bookOf(tester, rtl: rtl),
                  layout: from,
                );
                while (r.h.currentPage!.local < local) {
                  await r.h.run(r.c.next);
                  await r.settle();
                }
                expect(r.h.currentPage!.local, local);
                final n = r.textNode(0);
                final top = r.h.state.position!.offset;
                await r.longPress(r.word(n, top));
                // A borda por onde se avança.
                final g = await r.grab(
                  isStart: false,
                  to: Offset(rtl ? 10 : _w - 10, r.handle(isStart: false).dy),
                );
                await r.frames(Duration(milliseconds: wait));
                expect(turns(r), 0);
                await switchTo(r, _scroll);
                final position = tester
                    .state<ScrollableState>(find.byType(Scrollable))
                    .position;
                final pixels = position.pixels;
                final selection = r.c.selection.value!;
                expect(selection.isAdjusting, isTrue);

                await r.frames(const Duration(seconds: 1));
                await r.h.drain();
                expect(position.pixels, pixels);
                expect(turns(r), 0);
                expect(r.c.selection.value!.start, selection.start);
                expect(r.c.selection.value!.end, selection.end);

                // A mesma alça, sem soltar: segue o dedo e rola na base.
                await g.moveTo(const Offset(_w / 2, _h - 10));
                await r.frames(const Duration(milliseconds: 300));
                expect(r.c.selection.value!.end > selection.end, isTrue);
                if (local == 0) expect(position.pixels, greaterThan(pixels));
                await g.up();
                await tester.pumpAndSettle();
                expect(r.c.selection.value!.isAdjusting, isFalse);
                expect(r.c.selection.value!.start, selection.start);
                await r.close();
              },
            );
          }
        }
      }

      for (final (name, to, rtl) in [
        ('páginas', pages, false),
        ('lado a lado', _spread, false),
        ('páginas da direita para a esquerda', pages, true),
      ]) {
        testWidgets('rolagem → $name: parada não vira; ao se mexer na borda, '
            'vira', (tester) async {
          final r = await _Rig.open(
            tester,
            book: await bookOf(tester, rtl: rtl),
            layout: _scroll,
          );
          final n = r.textNode(0);
          await r.longPress(r.word(n, 10));
          final edge = Offset(rtl ? 10 : _w - 10, r.handle(isStart: false).dy);
          final g = await r.grab(isStart: false, to: edge);
          await r.frames(const Duration(milliseconds: 400));
          await switchTo(r, to);
          final selection = r.c.selection.value!;
          await r.frames(const Duration(seconds: 1));
          expect(r.h.currentPage!.local, 0);
          expect(turns(r), 0);
          expect(r.c.selection.value!.end, selection.end);

          await g.moveTo(edge + const Offset(0, 2));
          await r.frames(const Duration(milliseconds: 600));
          expect(turns(r), 1);
          expect(r.h.currentPage!.local, greaterThan(0));
          await r.frames(const Duration(milliseconds: 300));
          await g.up();
          await tester.pumpAndSettle();
          expect(r.c.selection.value!.start, selection.start);
          await r.close();
        });
      }

      testWidgets('a espera da borda acaba antes de a rolagem chegar: a '
          'virada não fica para depois', (tester) async {
        final r = await _Rig.open(
          tester,
          book: await bookOf(tester, rtl: false),
        );
        await r.longPress(r.word(r.textNode(0), 10));
        final g = await r.grab(
          isStart: false,
          to: Offset(_w - 10, r.handle(isStart: false).dy),
        );
        r.c.layout = _scroll;
        await r.frames(const Duration(milliseconds: 800));
        expect(r.h.state.isRepaginating, isTrue);
        expect(
          r.h.engine.shownLayoutConfig!.mode,
          ReadingMode.singlePage,
          reason: 'a página antiga ainda está na tela',
        );
        await r.h.drain();
        await r.frames(const Duration(milliseconds: 600));
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        expect(position.pixels, 0);
        expect(turns(r), 0);
        await g.up();
        await tester.pumpAndSettle();
        await r.close();
      });

      /// Alça de fim parada na borda por onde se avança.
      Future<(_Rig, TestGesture)> held(
        WidgetTester tester, {
        bool rtl = false,
        GalleyLayout layout = pages,
        ProbeChapterSource Function(ChapterSource inner)? wrap,
      }) async {
        final r = await _Rig.open(
          tester,
          book: await bookOf(tester, rtl: rtl),
          layout: layout,
          wrap: wrap,
        );
        await r.longPress(r.word(r.textNode(0), 10));
        final g = await r.grab(
          isStart: false,
          to: Offset(rtl ? 10 : _w - 10, r.handle(isStart: false).dy),
        );
        return (r, g);
      }

      /// Na rolagem, no começo do livro, e assim fica com a alça parada.
      Future<void> expectStill(_Rig r) async {
        final position = r.tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        final end = r.c.selection.value!.end;
        expect(end.offset, lessThan(200));
        for (var i = 0; i < 2; i++) {
          expect(position.pixels, 0);
          expect(turns(r), 0);
          expect(r.c.selection.value!.end, end);
          await r.frames(const Duration(seconds: 1));
          await r.settle();
        }
      }

      const bigger = ReaderPreferences(fontSize: Preference(1.25));
      void rotate(_Rig r) => r.tester.view.physicalSize = const Size(_h, _w);

      for (final rtl in [false, true]) {
        final side = rtl
            ? 'direita para a esquerda'
            : 'esquerda para a direita';
        for (final (name, from, change)
            in <(String, GalleyLayout, void Function(_Rig))>[
              ('lado a lado', _spread, (_) {}),
              ('com a letra', pages, (r) => r.c.preferences = bigger),
              ('com rotação', pages, rotate),
            ]) {
          testWidgets('$side, $name → rolagem: a espera acaba antes de a '
              'mudança chegar ao paginador', (tester) async {
            late _HeldRestyle source;
            final (r, g) = await held(
              tester,
              rtl: rtl,
              layout: from,
              wrap: (inner) => source = _HeldRestyle(inner),
            );
            final hold = source.hold = Completer<void>();
            change(r);
            // A rotação só chega ao leitor no quadro seguinte.
            if (name == 'com rotação') await tester.pump();
            r.c.layout = _scroll;
            await r.frames(const Duration(seconds: 1));
            expect(r.h.engine.layoutConfig!.mode, from.mode);
            expect(turns(r), 0);
            source.hold = null;
            hold.complete();
            await r.settle();
            await expectStill(r);
            await g.up();
            await tester.pumpAndSettle();
            await r.close();
          });
        }

        for (final (name, change) in <(String, void Function(_Rig))>[
          ('letra', (r) => r.c.preferences = bigger),
          ('rotação', rotate),
        ]) {
          testWidgets('$side: a espera acaba na troca de $name, e depois o app '
              'pede a rolagem', (tester) async {
            final (r, g) = await held(tester, rtl: rtl);
            change(r);
            await r.frames(const Duration(milliseconds: 800));
            expect(r.session.layoutPending, isTrue);
            r.c.layout = _scroll;
            await r.settle();
            await expectStill(r);
            await g.up();
            await tester.pumpAndSettle();
            await r.close();
          });
        }

        testWidgets('$side: troca só de letra; a borda vira quando a página '
            'nova chega', (tester) async {
          final (r, g) = await held(tester, rtl: rtl);
          r.c.preferences = bigger;
          await r.frames(const Duration(milliseconds: 800));
          expect(turns(r), 0);
          for (var i = 0; i < 6; i++) {
            await tester.pump();
            await r.h.drain();
          }
          await r.frames(const Duration(milliseconds: 100));
          expect(turns(r), 1);
          expect(r.h.currentPage!.local, 1);
          await g.up();
          await tester.pumpAndSettle();
          await r.close();
        });
      }

      testWidgets(
        'rotação em páginas: o dedo já não está na borda e nada vira',
        (tester) async {
          final (r, g) = await held(tester);
          await r.frames(const Duration(milliseconds: 200));
          rotate(r);
          await r.settle();
          await r.frames(const Duration(seconds: 1));
          expect(turns(r), 0);
          expect(r.h.currentPage!.local, 0);
          await g.up();
          await tester.pumpAndSettle();
          await r.close();
        },
      );

      testWidgets('na última página, com a letra por chegar, a ponta não vai '
          'ao fim do capítulo', (tester) async {
        final r = await _Rig.open(
          tester,
          book: await bookOf(tester, rtl: false),
        );
        while (!r.session.atFileEnd) {
          await r.h.run(r.c.next);
          await r.settle();
        }
        final top = r.h.state.position!.offset;
        await r.longPress(r.word(r.textNode(0), top));
        final g = await r.grab(
          isStart: false,
          to: Offset(_w - 10, r.handle(isStart: false).dy),
        );
        final end = r.c.selection.value!.end;
        r.c.preferences = bigger;
        await r.frames(const Duration(milliseconds: 800));
        expect(r.session.layoutPending, isTrue);
        expect(r.c.selection.value!.end, end);
        await g.up();
        await tester.pumpAndSettle();
        await r.close();
      });

      test('turnNow: com a vizinha por montar não vira nem deixa pedido; '
          'montada, vira na hora', () async {
        final h = ControllerHarness(layout: pages);
        addTearDown(h.controller.dispose);
        await h.openReady(await readerBook(css: kRigCss));
        final session = h.engine.session!;
        bool ready() =>
            h.engine.pages!.snapshotOf(
              PageKey(0, 1, h.currentPage!.generation),
            ) !=
            null;
        expect(h.currentPage!.local, 0);
        expect(ready(), isFalse);
        expect(session.turnNow(1, PageChangeOrigin.gesture), isFalse);
        expect(session.hasPendingRequest, isFalse);
        await h.drain();
        expect(ready(), isTrue);
        expect(h.currentPage!.local, 0);
        expect(session.turnNow(1, PageChangeOrigin.gesture), isTrue);
        expect(h.currentPage!.local, 1);
        expect(session.turnNow(-1, PageChangeOrigin.gesture), isTrue);
        expect(h.currentPage!.local, 0);
        // No começo do livro não há para onde voltar.
        await h.drain();
        expect(session.turnNow(-1, PageChangeOrigin.gesture), isFalse);
        expect(session.hasPendingRequest, isFalse);
      });

      testWidgets('a virada que o app pediu na espera não se perde', (
        tester,
      ) async {
        final (r, g) = await held(tester);
        // O `next()` fica na fila, com a letra nova por chegar.
        r.c.preferences = bigger;
        await r.frames(const Duration(milliseconds: 100));
        unawaited(r.c.next());
        await r.frames(const Duration(milliseconds: 800));
        r.c.layout = _scroll;
        await r.settle();
        expect(turns(r), 0);
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        expect(position.pixels, greaterThan(300));
        expect(position.pixels, lessThan(_h * 1.5), reason: 'uma página só');
        await g.up();
        await tester.pumpAndSettle();
        await r.close();
      });

      testWidgets('rolagem na tela com páginas já pedidas: a espera armada '
          'antes acaba ali', (tester) async {
        late _HeldRestyle source;
        final (r, g) = await held(
          tester,
          wrap: (inner) => source = _HeldRestyle(inner),
        );
        await r.frames(const Duration(milliseconds: 200));
        await switchTo(r, _scroll);
        final hold = source.hold = Completer<void>();
        r.c
          ..preferences = bigger
          ..layout = pages;
        await r.frames(const Duration(milliseconds: 600));
        expect(r.h.engine.shownLayoutConfig!.mode, ReadingMode.scroll);
        source.hold = null;
        hold.complete();
        await r.settle();
        await r.frames(const Duration(seconds: 1));
        expect(r.h.engine.shownLayoutConfig!.mode, ReadingMode.singlePage);
        expect(turns(r), 0);
        expect(r.h.currentPage!.local, 0);
        await g.up();
        await tester.pumpAndSettle();
        await r.close();
      });

      testWidgets('ida e volta: a borda vira uma vez só', (tester) async {
        final r = await _Rig.open(
          tester,
          book: await bookOf(tester, rtl: false),
        );
        await r.longPress(r.word(r.textNode(0), 10));
        final g = await r.grab(
          isStart: false,
          to: Offset(_w - 10, r.handle(isStart: false).dy),
        );
        await switchTo(r, _scroll);
        await switchTo(r, pages);
        await g.moveBy(const Offset(0, 2));
        await r.frames(const Duration(milliseconds: 900));
        expect(turns(r), 1);
        expect(r.h.currentPage!.local, 1);
        await g.up();
        await tester.pumpAndSettle();
        await r.close();
      });
    });

    testWidgets('da direita para a esquerda: a borda esquerda avança e a '
        'direita volta', (tester) async {
      final r = await _Rig.open(
        tester,
        book: (await tester.runAsync(
          () => readerBook(
            css: kRigCss,
            spineAttrs: ' page-progression-direction="rtl"',
          ),
        ))!,
      );
      await r.longPress(r.word(r.textNode(0), 10));
      final y = r.handle(isStart: false).dy;
      final g = await r.grab(isStart: false, to: Offset(10, y));
      await r.frames(const Duration(milliseconds: 600));
      expect(r.h.currentPage!.local, 1);
      await g.moveTo(Offset(_w - 10, y));
      await r.frames(const Duration(milliseconds: 900));
      expect(r.h.currentPage!.local, 0);
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('lado a lado: alça da página da esquerda para a da direita '
        'sem virar', (tester) async {
      final r = await _Rig.open(tester, layout: _spread);
      final pages = r.session.visiblePages;
      expect(pages, hasLength(2));
      final right = pages.firstWhere((p) => p.rect.left > 0);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 0));
      final g = await r.grab(isStart: false, to: right.rect.center);
      await r.frames(const Duration(milliseconds: 700));
      await g.up();
      await tester.pumpAndSettle();
      expect(r.h.currentPage!.local, 0);
      final s = r.c.selection.value!;
      expect(s.start, DocumentPosition(0, n, 0));
      expect(s.end > right.start, isTrue);
      expect(
        r.h.pageChanges.where((e) => e.origin == PageChangeOrigin.gesture),
        isEmpty,
      );
      await r.close();
    });

    testWidgets('rolagem: a alça na borda por 1 s rola com no máximo um '
        'ReaderInteraction(scroll)', (tester) async {
      final r = await _Rig.open(tester, layout: _scroll);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 50));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final before = position.pixels;
      int scrolls() => r.h.events
          .whereType<ReaderInteraction>()
          .where((e) => e.kind == InteractionKind.scroll)
          .length;
      final g = await r.grab(
        isStart: false,
        to: Offset(r.handle(isStart: false).dx, _h - 10),
      );
      final from = scrolls();
      await r.frames(const Duration(seconds: 1));
      expect(position.pixels, greaterThan(before + 100));
      expect(scrolls() - from, lessThanOrEqualTo(1));
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('rolagem: a alça na borda por 1 s não assenta a posição; '
        'ao soltar, exatamente 1 PositionSettled', (tester) async {
      final r = await _Rig.open(tester, layout: _scroll);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 50));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final before = position.pixels;
      final g = await r.grab(
        isStart: false,
        to: Offset(r.handle(isStart: false).dx, _h - 10),
      );
      await r.frames(const Duration(seconds: 1));
      await r.h.settle();
      expect(position.pixels, greaterThan(before + 100));
      expect(r.h.settles, isEmpty, reason: 'a alça ainda está segura');
      // Segura parada (a autorrolagem continua ou para na fronteira): nada.
      await r.frames(const Duration(milliseconds: 500));
      await r.h.settle();
      expect(r.h.settles, isEmpty, reason: 'a alça ainda está segura');
      await g.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expect(r.h.settles.single.origin, PageChangeOrigin.gesture);
      expect(r.h.settles.single.position, r.h.state.resumePosition);
      await r.close();
    });

    testWidgets('rolagem: a autorrolagem para na fronteira com a alça '
        'segura: nada assenta até soltar; ao soltar, 1 PositionSettled', (
      tester,
    ) async {
      final r = await _Rig.open(tester, layout: _scroll, lines: 60);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 50));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final g = await r.grab(
        isStart: false,
        to: Offset(r.handle(isStart: false).dx, _h - 10),
      );
      // Até a fronteira do capítulo e mais 1 s parada nela.
      await r.frames(const Duration(seconds: 3));
      final stopped = position.pixels;
      await r.frames(const Duration(seconds: 1));
      await r.h.settle();
      expect(position.pixels, stopped, reason: 'a autorrolagem parou');
      expect(r.h.settles, isEmpty, reason: 'a alça ainda está segura');
      await g.up();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expect(r.h.settles.single.position, r.h.state.resumePosition);
      await r.close();
    });

    testWidgets('rolagem: alça a 10 px do fim por 500 ms rola; o fim não '
        'sai do capítulo', (tester) async {
      final r = await _Rig.open(tester, layout: _scroll, lines: 60);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 50));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final before = position.pixels;
      final g = await r.grab(
        isStart: false,
        to: Offset(r.handle(isStart: false).dx, _h - 10),
      );
      await r.frames(const Duration(milliseconds: 500));
      expect(position.pixels, greaterThan(before + 100));
      expect(r.c.selection.value!.end.spineIndex, 0);
      // Até a fronteira: para nela, com o fim no fim do capítulo 0.
      await r.frames(const Duration(seconds: 3));
      final stopped = position.pixels;
      await r.frames(const Duration(milliseconds: 200));
      expect(position.pixels, stopped);
      expect(r.c.selection.value!.end.spineIndex, 0);
      await g.up();
      await tester.pumpAndSettle();
      final s = r.c.selection.value!;
      expect(s.start, DocumentPosition(0, n, 50));
      expect(s.end.spineIndex, 0);
      expect(s.end, r.text(0).end);
      expect(s.text.length, greaterThan(1000));
      await r.close();
    });
  });

  group('a seleção acaba com a alça segura', () {
    Future<EpubBook> other(WidgetTester tester) async =>
        (await tester.runAsync(() => readerBook(chapters: 1, css: kRigCss)))!;

    Widget reader(GalleyController c, {bool enableSelection = true}) =>
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: c, enableSelection: enableSelection),
        );

    Future<TestGesture> hold(_Rig r) async {
      await r.longPress(r.word(r.textNode(0), 10));
      final g = await r.grab(isStart: false, to: const Offset(_w / 2, _h / 3));
      expect(r.gestures.dragging, isTrue);
      expect(r.c.selection.value!.isAdjusting, isTrue);
      return g;
    }

    /// O dedo antigo não faz mais nada, e uma seleção nova se arrasta.
    Future<void> expectNextDrag(_Rig r, TestGesture old) async {
      expect(r.tester.takeException(), isNull);
      expect(r.gestures.dragging, isFalse);
      expect(r.c.selection.value, isNull);
      await old.moveTo(const Offset(_w / 2, _h / 2));
      await r.frames(const Duration(milliseconds: 100));
      await old.up();
      await r.tester.pumpAndSettle();
      expect(r.c.selection.value, isNull);

      await r.longPress(r.word(r.textNode(0), 10));
      final end = r.c.selection.value!.end;
      final g = await r.grab(isStart: false, to: const Offset(_w / 2, _h / 2));
      expect(r.c.selection.value!.end, greaterThan(end));
      await g.up();
      await r.tester.pumpAndSettle();
      expect(r.c.selection.value!.isAdjusting, isFalse);
      expect(r.handles, findsNWidgets(2));
      expect(r.tester.takeException(), isNull);
    }

    for (final (mode, layout) in [
      ('páginas', const GalleyLayout()),
      ('rolagem', _scroll),
    ]) {
      testWidgets('$mode: limpar', (tester) async {
        final r = await _Rig.open(tester, layout: layout);
        final g = await hold(r);
        r.c.clearSelection();
        await tester.pump();
        await expectNextDrag(r, g);
        await r.close();
      });

      testWidgets('$mode: limpar, e o dedo anda antes do quadro', (
        tester,
      ) async {
        final r = await _Rig.open(tester, layout: layout);
        final g = await hold(r);
        r.c.clearSelection();
        await g.moveTo(const Offset(_w / 2, _h / 2));
        expect(r.c.selection.value, isNull);
        await tester.pump();
        await expectNextDrag(r, g);
        await r.close();
      });

      testWidgets('$mode: trocar de livro', (tester) async {
        final r = await _Rig.open(tester, layout: layout);
        final book = await other(tester);
        final g = await hold(r);
        await r.h.openReady(book);
        await r.settle();
        await expectNextDrag(r, g);
        await r.close();
      });

      testWidgets('$mode: fechar o livro', (tester) async {
        final r = await _Rig.open(tester, layout: layout);
        final book = await other(tester);
        final g = await hold(r);
        r.c.dispose();
        await tester.pump();
        expect(tester.takeException(), isNull);
        final h = ControllerHarness(layout: layout)..settler = tester.pump;
        await tester.pumpWidget(reader(h.controller));
        await h.openReady(book);
        final next = _Rig(tester, h, []);
        await next.settle();
        await expectNextDrag(next, g);
        await next.close();
      });

      testWidgets('$mode: o leitor sai da árvore; a seleção assenta', (
        tester,
      ) async {
        final r = await _Rig.open(tester, layout: layout);
        final g = await hold(r);
        final end = r.c.selection.value!.end;
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
        expect(r.c.selection.value!.end, end);
        expect(r.c.selection.value!.isAdjusting, isFalse);
        await g.up();
        await r.close();
      });

      testWidgets('$mode: seleção desligada', (tester) async {
        final r = await _Rig.open(tester, layout: layout);
        final g = await hold(r);
        await tester.pumpWidget(reader(r.c, enableSelection: false));
        expect(tester.takeException(), isNull);
        expect(r.gestures.dragging, isFalse);
        expect(r.c.selection.value!.isAdjusting, isFalse);
        await g.up();
        await r.close();
      });
    }
  });

  testWidgets('leitor falhou com a alça na borda: nada mais é tentado', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.longPress(r.word(r.textNode(0), 10));
    final g = await r.grab(
      isStart: false,
      to: Offset(_w - 10, r.handle(isStart: false).dy),
    );
    r.session.fail(WorkerFailedException('caiu'));
    await r.frames(const Duration(seconds: 1));
    expect(r.h.state.status, isA<ReaderFailed>());
    expect(r.gestures.waitingAtEdge, isFalse);
    await g.up();
    await tester.pumpAndSettle();
    await r.close();
  });

  group('a vista sai no meio da virada', () {
    Future<_Rig> turning(WidgetTester tester) async {
      final r = await _Rig.open(tester);
      unawaited(r.c.next());
      await r.frames(const Duration(milliseconds: 80));
      expect(r.gestures.viewMoving, isTrue);
      return r;
    }

    Future<void> expectSelects(_Rig r) async {
      expect(r.gestures.viewMoving, isFalse);
      await r.longPress(_center);
      expect(r.c.selection.value!.text, 'aaaa');
      expect(r.handles, findsNWidgets(2));
    }

    testWidgets('troca para rolagem: o toque longo ainda seleciona', (
      tester,
    ) async {
      final r = await turning(tester);
      r.c.layout = _scroll;
      await r.settle();
      await expectSelects(r);
      await r.close();
    });

    testWidgets('troca para rolagem com a alça segura: ela continua', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await r.longPress(r.word(r.textNode(0), 12 * 50 + 10));
      final g = await r.grab(
        isStart: false,
        to: Offset(_w - 10, r.handle(isStart: false).dy),
      );
      await r.frames(const Duration(milliseconds: 560));
      expect(r.gestures.viewMoving, isTrue);
      r.c.layout = _scroll;
      await r.settle();
      final end = r.c.selection.value!.end;
      await g.moveTo(const Offset(_w / 2, _h / 4));
      await r.frames(const Duration(milliseconds: 100));
      expect(r.c.selection.value!.end, isNot(end));
      await g.up();
      await tester.pumpAndSettle();
      expect(r.handles, findsWidgets);
      await r.close();
    });

    testWidgets('outro livro', (tester) async {
      final r = await turning(tester);
      final other = (await tester.runAsync(
        () => readerBook(chapters: 1, css: kRigCss),
      ))!;
      await r.h.openReady(other);
      await r.settle();
      await expectSelects(r);
      await r.close();
    });

    testWidgets('outro livro já em rolagem', (tester) async {
      final r = await turning(tester);
      final other = (await tester.runAsync(
        () => readerBook(chapters: 1, css: kRigCss),
      ))!;
      r.c.layout = _scroll;
      await r.h.openReady(other);
      await r.settle();
      await expectSelects(r);
      await r.close();
    });

    testWidgets('fora da árvore e de volta', (tester) async {
      final r = await turning(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: r.c),
        ),
      );
      await r.settle();
      await expectSelects(r);
      await r.close();
    });

    testWidgets('movimento reduzido', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final r = await _Rig.open(tester);
      unawaited(r.c.next());
      await tester.pump();
      r.c.layout = _scroll;
      await r.settle();
      await expectSelects(r);
      await r.close();
    });
  });

  testWidgets('capítulo fora do cache: o dedo solta antes do texto chegar → '
      'a seleção sai assentada (isAdjusting falso); o texto é pedido em '
      'primeiro plano', (tester) async {
    late _HeldReadings source;
    final r = await _Rig.open(
      tester,
      wrap: (inner) => source = _HeldReadings(inner),
    );
    final n = r.textNode(0);
    final p = r.word(n, 5);
    source
      ..outOfCache = true
      ..release = Completer<void>();
    await r.longPress(p);
    expect(r.c.selection.value, isNull, reason: 'o texto ainda não chegou');
    expect(source.readingCalls.last.priority, ChapterPriority.target);
    source.release!.complete();
    await r.settle();
    final s = r.c.selection.value!;
    expect(s.text, 'aaaa');
    expect(s.isAdjusting, isFalse);
    await r.close();
  });

  group('toque', () {
    testWidgets('com seleção ativa: limpa, sem onTap nem borda; o seguinte '
        'vai ao onTap', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      expect(r.c.selection.value, isNotNull);
      // Na borda direita: não vira.
      await tester.tapAt(const Offset(_w - 10, _h / 2));
      await tester.pumpAndSettle();
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 1);
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, [_center]);
      await r.close();
    });

    testWidgets('F22: o toque que pega a virada assenta e limpa a seleção, '
        'sem onTap', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 2);
      await r.close();
    });

    testWidgets('F22: o toque na borda que pega a virada só limpa a seleção '
        'e assenta, sem acumular', (tester) async {
      final r = await _Rig.open(tester);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(Offset(_w - 8, _center.dy));
      await tester.pumpAndSettle();
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 2);
      await r.close();
    });

    testWidgets('rolagem: com seleção ativa o toque só limpa', (tester) async {
      final r = await _Rig.open(tester, layout: _scroll);
      final n = r.textNode(0);
      await r.longPress(r.word(n, 5));
      expect(r.c.selection.value!.text, 'aaaa');
      expect(r.handles, findsNWidgets(2));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.c.selection.value, isNull);
      expect(r.taps, isEmpty);
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, [_center]);
      await r.close();
    });
  });

  testWidgets('a página da seleção: alças na tela só com as pontas '
      'visíveis', (tester) async {
    final r = await _Rig.open(tester);
    final n = r.textNode(0);
    r.c.select(DocumentPosition(0, n, 5), DocumentPosition(0, n, 9));
    await tester.pumpAndSettle();
    expect(r.handles, findsNWidgets(2));
    final rect = r.c
        .rectsFor(DocumentPosition(0, n, 5), DocumentPosition(0, n, 9))
        .single;
    expect(r.handle(isStart: true).dx, closeTo(rect.left, 0.01));
    expect(r.handle(isStart: false).dx, closeTo(rect.right, 0.01));
    await r.h.run(r.c.next);
    await r.settle();
    expect(r.handles, findsNothing);
    expect(find.byType(GalleyPage), findsOneWidget);
    await r.close();
  });
}
