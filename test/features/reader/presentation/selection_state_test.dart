// Seleção (Task 13): o estado (`SelectionModel`), a API do controller
// (`selection`, `select`, `clearSelection`) e o desenho em camada. A
// seleção é por capítulo, sobrevive a repaginação, tema, modo e rotação, e
// a âncora acompanha as páginas na tela.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reading/presentation/reader_selection.dart';
import 'package:galley/src/features/reading/presentation/selection_model.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/paint_fixture.dart' show Pixels;
import '../../../support/reader_fixture.dart';
import '../../../support/real_fonts.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

final GlobalKey _boundaryKey = GlobalKey();

Future<EpubBook> _book(WidgetTester tester, {int chapters = 3}) async =>
    (await tester.runAsync(
      () => readerBook(chapters: chapters, linesPerChapter: 60, css: kRigCss),
    ))!;

/// O leitor ocupa a tela inteira (a rotação troca o tamanho da tela).
Future<ControllerHarness> _open(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
  TextMeasurer? measurer,
  Color? selectionColor,
  bool enableSelection = true,
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(layout: layout, measurer: measurer)
    ..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: _boundaryKey,
        child: GalleyReader(
          controller: h.controller,
          selectionColor: selectionColor,
          enableSelection: enableSelection,
        ),
      ),
    ),
  );
  await h.openReady(book);
  await _settle(tester, h);
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

Future<void> _settle(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

int _textNode(ControllerHarness h, int spine) {
  final tree = readerPaginatorOf(h.controller)!.treeOf(spine)!;
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith('aaaa')) {
      return n;
    }
  }
  throw StateError('sem nó de texto');
}

Rect _union(List<Rect> rects) => rects.reduce((a, b) => a.expandToInclude(b));

List<String> _outOfText(ControllerHarness h) => [
  for (final d in h.diagnostics(DiagnosticCodes.readingPositionOutOfText))
    d.message,
];

Future<Pixels> _pixels(WidgetTester tester) async {
  final boundary =
      _boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      return await Pixels.of(image);
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  group('SelectionModel', () {
    test('ordena as pontas, notifica e limpa', () {
      final m = SelectionModel();
      var notified = 0;
      m.addListener(() => notified++);
      const a = DocumentPosition(0, 1, 3);
      const b = DocumentPosition(0, 1, 13);
      m.set(b, a, adjusting: true);
      expect((m.start, m.end, m.isAdjusting), (a, b, true));
      expect(notified, 1);
      m.set(a, b, adjusting: true);
      expect(notified, 1, reason: 'igual: não notifica');
      m.set(a, b, adjusting: false);
      expect((m.isAdjusting, notified), (false, 2));
      m.clear();
      expect((m.start, m.end, m.isAdjusting, notified), (null, null, false, 3));
      m.clear();
      expect(notified, 3);
      m.dispose();
    });
  });

  testWidgets('select: texto do ReadingText, isAdjusting falso e âncora = '
      'união de rectsFor; pontas trocadas são ordenadas', (tester) async {
    final h = await _open(tester, await _book(tester));
    final c = h.controller;
    final n = _textNode(h, 0);
    final a = DocumentPosition(0, n, 3);
    final b = DocumentPosition(0, n, 13);
    expect(c.selection.value, isNull);

    final published = <ReaderSelection?>[];
    c.selection.addListener(() => published.add(c.selection.value));
    c.select(a, b);
    final s = c.selection.value!;
    expect(s.start, a);
    expect(s.end, b);
    expect(s.start.href, 'OEBPS/ch0.xhtml');
    expect(s.text, wordsForLines(1).substring(3, 13));
    expect(s.isAdjusting, isFalse);
    expect(s.anchorRect, _union(c.rectsFor(a, b)));
    expect(s.anchorRect, isNot(Rect.zero));
    expect(published, hasLength(1));
    expect(_outOfText(h), isEmpty);
    // O pintor das marcações desenha as mesmas pontas.
    expect(h.engine.session!.marks.selection, (start: a, end: b));

    c.select(b, a);
    expect(c.selection.value!.start, a);
    expect(c.selection.value!.end, b);
    await _close(tester, h);
  });

  testWidgets('a seleção não atravessa capítulos: fim em outro capítulo '
      'para no fim do capítulo do início, com positionOutOfText', (
    tester,
  ) async {
    final h = await _open(tester, await _book(tester));
    final c = h.controller;
    final n = _textNode(h, 0);
    final a = DocumentPosition(0, n, 3);
    final tail = const DocumentPosition(1, 1, 5);
    c.select(tail, a);
    final s = c.selection.value!;
    expect(s.start, a);
    expect(s.end.spineIndex, 0);
    expect(s.text, wordsForLines(60).substring(3));
    expect(_outOfText(h), hasLength(1));
    await _close(tester, h);
  });

  testWidgets('capítulo fora do cache: publica depois de o texto chegar', (
    tester,
  ) async {
    final h = await _open(tester, await _book(tester, chapters: 12));
    final c = h.controller;
    final readings = h.engine.readings!;
    // Os capítulos têm a mesma estrutura: o nó de texto do 0 vale para
    // todos.
    final n = _textNode(h, 0);
    expect(readings.peek(2), isNull);
    final a = DocumentPosition(2, n, 0);
    final b = DocumentPosition(2, n, 4);
    c.select(a, b);
    expect(c.selection.value, isNull);
    await _settle(tester, h);
    final s = c.selection.value!;
    expect((s.start, s.end, s.text), (a, b, 'aaaa'));
    expect(s.anchorRect, Rect.zero, reason: 'fora da vista');
    expect(_outOfText(h), isEmpty);

    // Um clear antes de o texto chegar larga o pedido.
    expect(readings.peek(3), isNull);
    c
      ..select(DocumentPosition(3, n, 0), DocumentPosition(3, n, 4))
      ..clearSelection();
    await _settle(tester, h);
    expect(c.selection.value, isNull);
    await _close(tester, h);
  });

  testWidgets('sobrevive a fontSize, modo e rotação; a âncora acompanha as '
      'páginas na tela', (tester) async {
    final h = await _open(tester, await _book(tester));
    final c = h.controller;
    final n = _textNode(h, 0);
    final a = DocumentPosition(0, n, 3);
    final b = DocumentPosition(0, n, 13);
    c.select(a, b);
    final before = c.selection.value!.anchorRect;

    void expectKept() {
      final s = c.selection.value!;
      expect((s.start, s.end), (a, b));
      expect(s.text, wordsForLines(1).substring(3, 13));
      final rects = c.rectsFor(a, b);
      expect(rects, isNotEmpty);
      expect(s.anchorRect, _union(rects));
    }

    c.preferences = const ReaderPreferences(
      fontSize: Preference(24, policy: PreferencePolicy.force),
    );
    await _settle(tester, h);
    expectKept();
    expect(c.selection.value!.anchorRect, isNot(before));

    c.layout = const GalleyLayout(mode: ReadingMode.scroll);
    await _settle(tester, h);
    expect(h.engine.shownLayoutConfig!.mode, ReadingMode.scroll);
    expectKept();

    c.layout = const GalleyLayout();
    await _settle(tester, h);
    tester.view.physicalSize = const Size(_h, _w);
    await _settle(tester, h);
    expect(readerPaginatorOf(c)!.config.viewportWidth, _h);
    expectKept();
    tester.view.physicalSize = const Size(_w, _h);
    await _settle(tester, h);
    expect(readerPaginatorOf(c)!.config.viewportWidth, _w);
    expectKept();
    await _close(tester, h);
  });

  testWidgets('virar a página: âncora Rect.zero fora da vista e de volta '
      'na volta; as posições ficam', (tester) async {
    final h = await _open(tester, await _book(tester));
    final c = h.controller;
    final n = _textNode(h, 0);
    final a = DocumentPosition(0, n, 3);
    final b = DocumentPosition(0, n, 13);
    c.select(a, b);
    final anchor = c.selection.value!.anchorRect;
    await h.run(c.next);
    await _settle(tester, h);
    expect(h.currentPage!.local, 1);
    expect(c.selection.value!.anchorRect, Rect.zero);
    expect((c.selection.value!.start, c.selection.value!.end), (a, b));
    await h.run(c.previous);
    await _settle(tester, h);
    expect(c.selection.value!.anchorRect, anchor);
    await _close(tester, h);
  });

  testWidgets('clearSelection → null; enableSelection: false não impede o '
      'select do app', (tester) async {
    final h = await _open(tester, await _book(tester), enableSelection: false);
    final c = h.controller;
    expect(h.engine.enableSelection, isFalse);
    final n = _textNode(h, 0);
    c.select(DocumentPosition(0, n, 0), DocumentPosition(0, n, 4));
    expect(c.selection.value!.text, 'aaaa');
    c.clearSelection();
    expect(c.selection.value, isNull);
    expect(h.engine.session!.marks.selection, isNull);
    await _close(tester, h);
  });

  testWidgets('cor padrão: DefaultSelectionStyle ou 0x662196F3', (
    tester,
  ) async {
    final h = await _open(tester, await _book(tester));
    expect(h.engine.session!.marks.selectionColor, 0x662196F3);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultSelectionStyle(
          selectionColor: const Color(0x55112233),
          child: GalleyReader(controller: h.controller),
        ),
      ),
    );
    expect(h.engine.session!.marks.selectionColor, 0x55112233);
    await _close(tester, h);
  });

  testWidgets('pixel (medidor real): a cor da seleção aparece dentro da '
      'caixa, só depois do select', (tester) async {
    await loadRealFonts();
    const green = Color(0xFF00C853);
    final h = await _open(
      tester,
      await _book(tester),
      measurer: const FlutterTextMeasurer(),
      selectionColor: green,
    );
    final c = h.controller;
    final n = _textNode(h, 0);
    final a = DocumentPosition(0, n, 5);
    final b = DocumentPosition(0, n, 14);
    final box = c.rectsFor(a, b).single;
    final records = h.engine.pictures!.recordCount;
    expect((await _pixels(tester)).count(box, green.toARGB32()), 0);
    c.select(a, b);
    await tester.pump();
    final px = await _pixels(tester);
    final inside = px.count(box, green.toARGB32());
    expect(inside, greaterThan((box.width * box.height * 0.5).floor()));
    // Nada fora da caixa (a linha de baixo continua sem a cor).
    expect(px.count(box.shift(Offset(0, box.height * 2)), green.toARGB32()), 0);
    expect(h.engine.pictures!.recordCount, records, reason: 'só a camada');
    c.clearSelection();
    await tester.pump();
    expect((await _pixels(tester)).count(box, green.toARGB32()), 0);
    await _close(tester, h);
  });

  testWidgets('a seleção não muda o rótulo de semântica da página', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final h = await _open(tester, await _book(tester));
    final label = tester.getSemantics(find.byType(GalleyPage).first).label;
    expect(label, isNotEmpty);
    final n = _textNode(h, 0);
    h.controller.select(DocumentPosition(0, n, 0), DocumentPosition(0, n, 9));
    await tester.pump();
    expect(tester.getSemantics(find.byType(GalleyPage).first).label, label);
    await _close(tester, h);
    handle.dispose();
  });

  testWidgets('fechar o livro limpa a seleção', (tester) async {
    final h = await _open(tester, await _book(tester));
    final n = _textNode(h, 0);
    h.controller.select(DocumentPosition(0, n, 0), DocumentPosition(0, n, 4));
    expect(h.controller.selection.value, isNotNull);
    await _close(tester, h);
    expect(h.controller.selection.value, isNull);
  });
}
