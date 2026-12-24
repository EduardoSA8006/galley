// O cortador das faixas da rolagem: igual ao corte de antes
// (`strip_reference.dart`), saia o conteúdo de uma vez ou em partes.
import 'dart:math' as math;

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

  test('ao acaso: a menor posição e os parágrafos abertos são os de um '
      'modelo ingênuo', () {
    for (var seed = 0; seed < 200; seed++) {
      final rnd = math.Random(seed);
      final cutter = StripCutter(
        stripHeight: _h,
        clip: const LayoutRect(0, 0, 400, 0),
        styleEpoch: 0,
        tracked: true,
      )..hasContent = true;
      // (nó, início, faixa) e (parágrafo, última faixa).
      final spans = <(int, int, int)>[];
      final used = <(MeasuredParagraph, int)>[];
      var given = <List<MeasuredParagraph>>[];
      for (var base = 0; base < 12;) {
        for (var i = rnd.nextInt(6); i > 0; i--) {
          final node = rnd.nextInt(50);
          final start = rnd.nextInt(3);
          final k = base + rnd.nextInt(8);
          cutter.addPosition(
            PositionSpan(
              LayoutRect(0, k * _h + 10, 100, rnd.nextInt(3) * _h + 5),
              node,
              start,
              start + 1,
            ),
          );
          spans.add((node, start, k));
          final first = base + rnd.nextInt(8);
          final lines = 1 + rnd.nextInt(20);
          final m = _text(lines);
          cutter.add(
            cutter.nextOrder++,
            TextLinesItem(0, 0, lines, 0, first * _h + 1),
            paragraph: m,
          );
          used.add((m, ((first * _h + 1 + lines * 19.2 - 0.01) / _h).floor()));
        }
        base += rnd.nextInt(3);
        final strips = cutter.takeUntil(base, base * _h, _start);
        final open = [
          for (final (n, s, k) in spans)
            if (k >= base) (n, s),
        ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
        expect(
          cutter.firstOpen,
          open.isEmpty ? null : (node: open.first.$1, offset: open.first.$2),
          reason: 'seed $seed, from $base',
        );
        given = [...given, for (final s in strips) s.paragraphs];
        final seen = {for (final list in given) ...list};
        final still = cutter.stillOpen(given);
        expect(still.toSet(), {
          for (final (m, last) in used)
            if (last >= base && seen.contains(m)) m,
        }, reason: 'seed $seed, from $base');
        given = [still];
      }
    }
  });

  test('stillOpen: parágrafo de uma linha na divisa, e parágrafo entregue aos '
      'pedaços; o que coube inteiro numa faixa não fica', () {
    final cutter = StripCutter(
      stripHeight: _h,
      clip: const LayoutRect(0, 0, 400, 0),
      styleEpoch: 0,
      tracked: true,
    )..hasContent = true;
    void put(MeasuredParagraph m, int first, int count, double y) => cutter.add(
      cutter.nextOrder++,
      TextLinesItem(0, first, count, 0, y),
      paragraph: m,
    );
    final whole = _text(1);
    final border = _text(1);
    final pieces = _text(2);
    put(whole, 0, 1, 5);
    put(border, 0, 1, _h - 10);
    // A 1ª linha na faixa 0; a 2ª, empurrada, na faixa 2.
    put(pieces, 0, 1, 30);
    put(pieces, 1, 1, 2 * _h + 5);
    var strips = cutter.takeUntil(1, _h, _start);
    expect(strips.single.paragraphs, containsAll([whole, border, pieces]));
    var still = cutter.stillOpen([for (final s in strips) s.paragraphs]);
    expect(still.toSet(), {border, pieces});
    strips = cutter.takeUntil(2, 2 * _h, _start);
    expect(strips.single.paragraphs, [border]);
    still = cutter.stillOpen([still, for (final s in strips) s.paragraphs]);
    expect(still, [pieces]);
    strips = cutter.takeUntil(3, 3 * _h, _start);
    expect(
      cutter.stillOpen([still, for (final s in strips) s.paragraphs]),
      isEmpty,
    );
  });

  test('ao lado de um float alto, cada entrega só revê o que está perto', () {
    // Um float de [n] faixas, com texto e listas, já posto; depois o texto ao
    // lado, uma faixa por vez.
    int cost(int n) {
      final cutter = StripCutter(
        stripHeight: _h,
        clip: const LayoutRect(0, 0, 400, 0),
        styleEpoch: 0,
        tracked: true,
      )..hasContent = true;
      final m = _text(4);
      void fill(int k, int node) => cutter
        ..add(
          cutter.nextOrder++,
          TextLinesItem(0, 0, 4, 0, k * _h + 5),
          paragraph: node == 1 ? _text(4) : m,
        )
        ..add(cutter.nextOrder++, _marker(k * _h + 15))
        ..addPosition(
          PositionSpan(LayoutRect(0, k * _h + 5, 100, 76), node, 4 * k, 4),
        );
      for (var k = 0; k < n; k++) {
        fill(k, 1);
      }
      var before = <MeasuredParagraph>[];
      for (var k = 0; k + 3 < n; k++) {
        fill(k + 2, 2);
        final strips = cutter.takeUntil(k + 1, (k + 2) * _h, _start);
        expect(cutter.firstOpen, (node: 1, offset: 4 * (k + 1)));
        before = cutter.stillOpen([
          before,
          for (final s in strips) s.paragraphs,
        ]);
      }
      return cutter.visits;
    }

    final small = cost(100);
    expect(small, lessThan(100 * 60));
    expect(cost(800), lessThan(9 * small));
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
