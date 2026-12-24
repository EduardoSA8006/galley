// A regra de "faixa idêntica" (`strip_description.dart`): o que ela aceita e
// o que continua a acusar.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import 'layout_fixture.dart';
import 'scroll_harness.dart';
import 'strip_description.dart';

PageContent _with(
  PageContent s, {
  List<PaintItem>? items,
  List<ParagraphSource?>? sources,
  List<PositionSpan>? positions,
}) => PageContent(
  paragraphs: s.paragraphs,
  sources: sources ?? s.sources,
  items: items ?? s.items,
  positions: positions ?? s.positions,
  clip: s.clip,
  start: s.start,
  styleEpoch: s.styleEpoch,
);

void main() {
  late PageContent published;
  late PageContent redone;

  // Um parágrafo de muitas telas. Publicada: medida em fatias; refeita: em
  // pedaços maiores, sem orçamento.
  setUpAll(() async {
    final p = scrollPaginator([
      chapter('<p>${List.filled(4000, 'aaaa').join(' ')}</p><hr/><p>fim</p>'),
    ]);
    await finishChapterByUnits(p);
    published = p.memory.lookup(0, 4)!;
    p.memory.dropChapter(0);
    redone = await p.page(4);
  });

  int byLine(PageContent a, PageContent b) => firstDifference(
    describeStrip(a, byLine: true),
    describeStrip(b, byLine: true),
    tolerance: kStripTolerance,
  );

  test('publicada x refeita: só a divisão em pedaços muda', () {
    // Controle: a comparação estrita vê os pedaços.
    expect(
      firstDifference(describeStrip(published), describeStrip(redone)),
      isNot(-1),
    );
    expect(byLine(published, redone), -1);
  });

  group('linha a linha, ainda acusa', () {
    final texts = <TextLinesItem>[];
    setUp(
      () => texts
        ..clear()
        ..addAll(redone.items.whereType<TextLinesItem>()),
    );
    TextLinesItem moved(
      TextLinesItem t, {
      double dx = 0,
      double dy = 0,
      int skip = 0,
      int drop = 0,
    }) => TextLinesItem(
      t.paragraph,
      t.firstLine + skip,
      t.lineCount - skip - drop,
      t.dx + dx,
      t.dy + dy,
    );

    for (final (name, change) in <(String, PaintItem Function(TextLinesItem))>[
      ('texto 0,001 px abaixo', (t) => moved(t, dy: 0.001)),
      ('texto 0,001 px ao lado', (t) => moved(t, dx: 0.001)),
      ('a primeira linha a menos', (t) => moved(t, skip: 1)),
      ('a última linha a menos', (t) => moved(t, drop: 1)),
    ]) {
      test(name, () {
        final wrong = _with(
          redone,
          items: [
            for (final i in redone.items)
              if (identical(i, texts.first)) change(texts.first) else i,
          ],
        );
        expect(byLine(published, wrong), isNot(-1));
      });
    }

    test('uma linha repetida', () {
      final wrong = _with(
        redone,
        items: [
          ...redone.items,
          moved(texts.last, skip: texts.last.lineCount - 1),
        ],
      );
      expect(byLine(published, wrong), isNot(-1));
    });

    test('a mesma linha ligada a outro ponto do livro', () {
      final wrong = _with(
        redone,
        sources: [
          for (final s in redone.sources) ParagraphSource(s!.map, s.delta - 1),
        ],
      );
      expect(byLine(published, wrong), isNot(-1));
    });

    test('um trecho de posição a menos, deslocado ou com outro texto', () {
      final spans = redone.positions;
      PositionSpan span({double dy = 0, int text = 0}) => PositionSpan(
        LayoutRect(
          spans.first.rect.left,
          spans.first.rect.top + dy,
          spans.first.rect.width,
          spans.first.rect.height,
        ),
        spans.first.node,
        spans.first.start,
        spans.first.end,
        paragraph: spans.first.paragraph,
        textStart: spans.first.textStart + text,
        subtreeEnd: spans.first.subtreeEnd,
      );
      final rest = spans.skip(1);
      expect(
        byLine(published, _with(redone, positions: [span(), ...rest])),
        -1,
      );
      for (final wrong in [
        [...rest],
        [span(dy: 0.001), ...rest],
        [span(text: 1), ...rest],
      ]) {
        expect(byLine(published, _with(redone, positions: wrong)), isNot(-1));
      }
    });
  });

  test('números: exatos; com tolerância, 1e-5 px ainda conta', () {
    PageContent box(double top) => _with(
      redone,
      items: [
        BoxDecorationItem(
          LayoutRect(0, top, 100, 20),
          true,
          const [
            BorderSide.none,
            BorderSide.none,
            BorderSide.none,
            BorderSide.none,
          ],
          const [0, 0, 0, 0],
          node: 1,
          styleRef: 1,
        ),
      ],
    );
    int compare(double a, double b, {double tolerance = kStripTolerance}) =>
        firstDifference(
          describeStrip(box(a)),
          describeStrip(box(b)),
          tolerance: tolerance,
        );
    expect(compare(248.9375, 248.9375 - 3e-13, tolerance: 0), isNot(-1));
    expect(compare(248.9375, 248.9375 - 3e-13), -1);
    expect(compare(10, 10.00001), isNot(-1));
    expect(compare(10, double.infinity), isNot(-1));
  });
}
