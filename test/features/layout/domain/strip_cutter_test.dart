// O cortador das faixas da rolagem: igual ao corte de antes
// (`strip_reference.dart`), saia o conteúdo de uma vez ou em partes.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/strip_cutter.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/strip_matcher.dart';
import '../../../support/strip_reference.dart';

const double _h = 100;
const DocumentPosition _start = DocumentPosition(0, 1, 0);
const BorderSide _none = BorderSide.none;
const List<double> _square = [0, 0, 0, 0];

MeasuredParagraph _text(int lines) =>
    FakeTextMeasurer().layout(plainParagraph(wordsForLines(lines)), 400);

BoxDecorationItem _box(
  double top,
  double height, {
  double left = 0,
  List<double> radii = _square,
  List<BorderSide> sides = const [_none, _none, _none, _none],
}) => BoxDecorationItem(
  LayoutRect(left, top, 300, height),
  true,
  sides,
  radii,
  node: 7,
  styleRef: 1,
);

ListMarkerItem _marker(double baseline) =>
    ListMarkerItem('*', 1, 2, baseline, textStyle: kTestBodyStyle, node: 3);

PageContent _page(
  List<PaintItem> items, {
  List<MeasuredParagraph> paragraphs = const [],
  List<PositionSpan> positions = const [],
  required double height,
}) => PageContent(
  paragraphs: paragraphs,
  items: items,
  positions: positions,
  clip: LayoutRect(0, 0, 400, height),
  start: _start,
);

StripCutter _cutter() => StripCutter(
  stripHeight: _h,
  clip: const LayoutRect(0, 0, 400, 0),
  styleEpoch: 0,
);

List<PageContent> _cut(PageContent page, {double after = 0}) {
  final bottom = page.clip.bottom;
  return (_cutter()..addPage(page)).finish(bottom + after, bottom, _start);
}

void main() {
  final p = _text(20); // 20 linhas de 19,2 px: 384 px.
  final positions = [
    for (var l = 0; l < 20; l++)
      PositionSpan(
        LayoutRect(0, 10 + l * 19.2, 400, 19.2),
        4,
        l * 50,
        l * 50 + 50,
        paragraph: 0,
        textStart: l * 50,
      ),
  ];
  final cases = <String, PageContent>{
    'linhas cortadas na borda': _page(
      [const TextLinesItem(0, 0, 20, 0, 10)],
      paragraphs: [p],
      positions: positions,
      height: 400,
    ),
    'imagem e caixa de três faixas': _page([
      _box(50, 240),
      const ImageItem('a.png', LayoutRect(5, 60, 80, 220), 0, node: 5),
    ], height: 300),
    'marcador na borda': _page(
      [_marker(100.5), const TextLinesItem(0, 0, 5, 20, 47)],
      paragraphs: [p],
      height: 200,
    ),
    'além do fim': _page(
      [
        _box(150, 500),
        const TextLinesItem(0, 0, 20, 0, 130),
        const ImageItem('b.png', LayoutRect(5, 230, 80, 90), 0, node: 5),
        _box(320, 20),
        _marker(410),
      ],
      paragraphs: [p],
      positions: [
        for (final s in positions)
          PositionSpan(
            s.rect.translate(0, 120),
            s.node,
            s.start,
            s.end,
            paragraph: 0,
            textStart: s.textStart,
          ),
      ],
      height: 180,
    ),
    'sem itens': _page(const [], height: 10),
    'posição sem parágrafo': _page(
      const [],
      positions: const [PositionSpan(LayoutRect(0, 95, 0, 10), 9, 0, 1)],
      height: 120,
    ),
  };

  cases.forEach((name, page) {
    test('igual ao corte de antes: $name', () {
      for (final after in [0.0, 30.0, 150.0]) {
        expectSameStrips(
          _cut(page, after: after),
          referenceStrips(page, stripHeight: _h, after: after),
          reason: 'after $after',
        );
      }
    });
  });

  test('em partes, em qualquer altura: igual a de uma vez', () {
    final page = cases['linhas cortadas na borda']!;
    final once = _cut(page);
    for (var count = 1; count < 4; count++) {
      final cutter = _cutter()..addPage(page);
      final parts = [
        ...cutter.takeUntil(count, 390, _start),
        ...cutter.finish(400, 400, _start),
      ];
      expect(cutter.published, 4);
      expectSameStrips(parts, once, reason: 'cut at $count');
    }
  });

  test('caixa aberta: antes dos filhos, passando do pé da faixa', () {
    final cutter = _cutter();
    final box = cutter.nextOrder++;
    cutter
      ..add(
        cutter.nextOrder++,
        const TextLinesItem(0, 0, 20, 0, 10),
        paragraph: p,
      )
      ..addLateBox(box, _box(0, 900), upTo: 1);
    final first = cutter.takeUntil(2, 300, _start);
    for (final s in first) {
      expect(s.items.first, isA<BoxDecorationItem>());
      final rect = (s.items.first as BoxDecorationItem).rect;
      expect(rect.bottom, greaterThan(_h));
    }
    // A altura final só entra nas faixas que faltam.
    cutter.addLateBox(box, _box(0, 395));
    final rest = cutter.finish(400, 400, _start);
    expectSameStrips(
      [...first, ...rest],
      _cut(
        _page(
          [_box(0, 395), const TextLinesItem(0, 0, 20, 0, 10)],
          paragraphs: [p],
          height: 400,
        ),
      ),
    );
  });

  test('item numa faixa já entregue é recusado', () {
    final cutter = _cutter()..addPage(cases['linhas cortadas na borda']!);
    cutter.takeUntil(2, 300, _start);
    expect(() => cutter.add(99, _box(150, 10)), throwsA(isA<AssertionError>()));
  });

  test('a menor posição aberta não conta o que uma faixa entregue mostra', () {
    final cutter = _cutter()..addPage(cases['linhas cortadas na borda']!);
    expect(cutter.firstOpen, (node: 4, offset: 0));
    // Linha 4 (86,8 a 106): começa na primeira faixa.
    cutter.takeUntil(1, 300, _start);
    expect(cutter.firstOpen, (node: 4, offset: 250));
  });

  test('a menor posição aberta conta a que o índice ainda não mostra', () {
    PositionSpan span(int node, double top) =>
        PositionSpan(LayoutRect(0, top, 100, 50), node, 0, 5);
    // Começa a menos de 0,01 px do pé da 1ª faixa: só a 2ª a mostra
    // ([spanShownOnPage]).
    for (final (top, open) in [
      (99.995, (node: 5, offset: 0)),
      (100 - 4e-12, (node: 5, offset: 0)),
      (99.9, (node: 9, offset: 0)),
    ]) {
      final cutter = _cutter()
        ..hasContent = true
        ..addPosition(span(5, top))
        ..addPosition(span(9, 120));
      final first = cutter.takeUntil(1, 300, _start).single;
      expect(
        first.positions.where((s) => spanShownOnPage(s, first)),
        hasLength(open.node == 5 ? 0 : 1),
      );
      expect(cutter.firstOpen, open, reason: '$top');
    }
  });

  group('expectSameStrips acusa', () {
    void differs(BoxDecorationItem a, BoxDecorationItem b) => expect(
      () => expectSameStrips(
        [
          _page([a], height: _h),
        ],
        [
          _page([b], height: _h),
        ],
      ),
      throwsA(isA<TestFailure>()),
    );

    test('caixa mais curta que a faixa', () {
      differs(_box(0, 80), _box(0, 200));
      // Controle: as duas passam do pé.
      expectSameStrips(
        [
          _page([_box(0, 150)], height: _h),
        ],
        [
          _page([_box(0, 200)], height: _h),
        ],
      );
    });
    test(
      'raio',
      () => differs(_box(0, 200, radii: [4, 0, 0, 0]), _box(0, 200)),
    );
    test('lado', () {
      const side = BorderSide(2, 80);
      differs(
        _box(0, 200, sides: const [_none, _none, _none, side]),
        _box(0, 200),
      );
    });
    test('ordem', () {
      expect(
        () => expectSameStrips(
          [
            _page([_box(0, 200), _box(10, 200)], height: _h),
          ],
          [
            _page([_box(10, 200), _box(0, 200)], height: _h),
          ],
        ),
        throwsA(isA<TestFailure>()),
      );
    });
  });
}
