// "Idêntico" entre faixas da rolagem (spec da rolagem progressiva, §2).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

/// Descrição de [strip], um item por linha, na ordem de pintura. O pé (e a
/// borda de baixo) de uma caixa só entra se cai na faixa: uma caixa que passa
/// do pé dela aparece igual com qualquer altura. Um marcador de lista na
/// linha de um átomo alto vai para todas as faixas dela; onde a linha de base
/// fica a mais de 100 px da faixa ele não aparece, e não entra.
List<String> describeStrip(PageContent strip) {
  String f(double v) {
    final s = v.toStringAsFixed(3);
    return s == '-0.000' ? '0.000' : s;
  }

  final foot = strip.clip.height;
  // Cada parágrafo pela ordem em que aparece nos itens: a ordem da lista
  // `paragraphs` é interna.
  final rank = <int, int>{};
  for (final item in strip.items) {
    if (item is TextLinesItem) rank[item.paragraph] ??= rank.length;
  }
  return [
    'clip ${f(strip.clip.left)} ${f(strip.clip.top)} ${f(strip.clip.width)} '
        '${f(foot)} start ${strip.start} epoch ${strip.styleEpoch}',
    for (final item in strip.items)
      if (item is! ListMarkerItem ||
          (item.baseline > -100 && item.baseline < foot + 100))
        switch (item) {
          TextLinesItem() => () {
            final p = strip.paragraphs[item.paragraph];
            final source = strip.sourceOf(item.paragraph);
            final text = fakeParagraphText(p) ?? '';
            return 'text ${item.firstLine}+${item.lineCount} ${f(item.dx)} '
                '${f(item.dy)} source ${source?.delta} ${source?.textEnd} '
                '${[for (var i = 0; i < item.lineCount; i++)
                  if (p.lineAt(item.firstLine + i) case final l) '${f(l.left)},${f(l.top)},${f(l.width)},${text.substring(l.start, l.end)}']}';
          }(),
          ImageItem(:final rect) =>
            'image ${item.path} ${f(rect.left)} ${f(rect.top)} '
                '${f(rect.width)} ${f(rect.height)} ${item.objectFit} '
                '${item.node} ${item.alt}',
          BoxDecorationItem(:final rect) => () {
            final ends = rect.bottom <= foot;
            return 'box ${f(rect.left)} ${f(rect.top)} ${f(rect.width)} '
                '${ends ? f(rect.bottom) : 'beyond'} ${item.hasBackground} '
                '${item.radii.map(f)} ${item.node} ${item.styleRef} '
                '${[for (var i = 0; i < 4; i++)
                  if (i != 2 || ends) '${item.sides[i].width}/${item.sides[i].style}']}';
          }(),
          ListMarkerItem() =>
            'marker ${item.text} ${f(item.x)} ${f(item.baseline)} ${item.node}',
          TableRegionItem(:final rect) =>
            'region ${f(rect.left)} ${f(rect.top)} ${f(rect.width)} '
                '${f(rect.height)}',
        },
    // A ordem das posições não importa (o índice as ordena).
    ...[
      for (final s in strip.positions)
        'position ${s.node} ${s.start} ${s.end} ${s.subtreeEnd} '
            '${f(s.rect.left)} ${f(s.rect.top)} ${f(s.rect.width)} '
            '${f(s.rect.height)} ${rank[s.paragraph]} ${s.textStart}',
    ]..sort(),
  ];
}

/// Confere que [actual] mostra o mesmo que [expected], faixa a faixa.
void expectSameStrips(
  List<PageContent> actual,
  List<PageContent> expected, {
  String? reason,
}) {
  final why = reason == null ? '' : '$reason: ';
  expect(actual.length, expected.length, reason: '${why}strip count');
  for (var k = 0; k < expected.length; k++) {
    final a = describeStrip(actual[k]);
    final b = describeStrip(expected[k]);
    // Só a primeira diferença: a faixa inteira não se lê.
    for (var i = 0; i < a.length || i < b.length; i++) {
      final x = i < a.length ? a[i] : '(none)';
      final y = i < b.length ? b[i] : '(none)';
      if (x != y) expect(x, y, reason: '${why}strip $k, line $i');
    }
  }
}
