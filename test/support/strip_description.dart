// "Idêntico" entre faixas da rolagem (spec da rolagem progressiva, §2). Sem
// `flutter_test`: também serve à comparação no corpus.
import 'package:galley/src/features/layout/domain/paint_items.dart';

/// Descrição de [strip], um item por linha, na ordem de pintura. O pé (e a
/// borda de baixo) de uma caixa só entra se cai na faixa: uma caixa que passa
/// do pé dela aparece igual com qualquer altura. Um marcador de lista na
/// linha de um átomo alto vai para todas as faixas dela; onde a linha de base
/// fica a mais de 100 px da faixa ele não aparece, e não entra.
///
/// Com [byLine], um item de texto entra linha a linha, com o trecho do
/// parágrafo de layout que ela mostra, e não o pedaço medido em que está. É
/// para comparar uma faixa publicada com uma refeita (`BookPaginator.page`):
/// o refazer mede o parágrafo em pedaços de outro tamanho. Só a divisão em
/// pedaços fica de fora; o resto devia ser igual, e quase sempre é. A exceção
/// é um defeito anterior à publicação em partes: com margem negativa enorme
/// depois de um float, o tamanho do pedaço muda a quebra das linhas
/// (docs/PENDENCIAS.md, "Tamanho do pedaço").
///
/// Os números entram inteiros; comparar com [firstDifference].
List<String> describeStrip(PageContent strip, {bool byLine = false}) {
  String f(double v) => '$_open${v == 0 ? 0.0 : v}$_close';
  final foot = strip.clip.height;
  // Cada parágrafo pela ordem em que aparece nos itens: a ordem da lista
  // `paragraphs` é interna.
  final rank = <int, int>{};
  for (final item in strip.items) {
    if (item is TextLinesItem) rank[item.paragraph] ??= rank.length;
  }
  final lines = [
    'clip ${f(strip.clip.left)} ${f(strip.clip.top)} ${f(strip.clip.width)} '
        '${f(foot)} start ${strip.start} epoch ${strip.styleEpoch}',
    for (final item in strip.items)
      if (item is! ListMarkerItem ||
          (item.baseline > -100 && item.baseline < foot + 100))
        switch (item) {
          TextLinesItem() when byLine => () {
            final p = strip.paragraphs[item.paragraph];
            final source = strip.sourceOf(item.paragraph);
            final delta = source?.delta ?? 0;
            final text = p.spec.text;
            return [
              for (var i = 0; i < item.lineCount; i++)
                if (p.lineAt(item.firstLine + i) case final l)
                  'line ${f(item.dx + l.left)} ${f(item.dy + l.top)} '
                      '${f(l.width)} ${f(l.height)} '
                      '${f(item.dy + l.baseline)} '
                      '${source?.map.nodeAt(l.start - delta)} '
                      '${l.start - delta}..'
                      '${(source?.clamp(l.end) ?? l.end) - delta} '
                      '${text.substring(l.start, l.end)}',
            ].join('\n');
          }(),
          TextLinesItem() => () {
            final p = strip.paragraphs[item.paragraph];
            final source = strip.sourceOf(item.paragraph);
            final text = p.spec.text;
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
            '${f(s.rect.height)} '
            '${byLine ? _layoutStart(strip, s) : '${rank[s.paragraph]} ${s.textStart}'}',
    ]..sort(),
  ];
  return byLine ? [for (final l in lines) ...l.split('\n')] : lines;
}

/// Onde o trecho [s] começa no texto do parágrafo de layout (−1: fora dos
/// itens da faixa).
int _layoutStart(PageContent strip, PositionSpan s) => s.paragraph < 0
    ? -1
    : s.textStart - (strip.sourceOf(s.paragraph)?.delta ?? 0);

/// Entre uma faixa publicada e a refeita, diferença entre dois números que
/// ainda é a mesma posição, em px: a posição da linha soma a do pedaço, que é
/// outro, e o último dígito muda (~1e-13).
const double kStripTolerance = 1e-6;

const String _open = '\u2039';
const String _close = '\u203a';
final RegExp _number = RegExp('$_open([^$_close]*)$_close');

bool _same(String a, String b, double tolerance) {
  if (a == b) return true;
  if (tolerance == 0) return false;
  if (a.replaceAll(_number, '#') != b.replaceAll(_number, '#')) return false;
  final x = [for (final m in _number.allMatches(a)) double.parse(m[1]!)];
  final y = [for (final m in _number.allMatches(b)) double.parse(m[1]!)];
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i] && !((x[i] - y[i]).abs() < tolerance)) return false;
  }
  return true;
}

/// A primeira linha em que [a] e [b] ([describeStrip]) diferem, ou −1. Os
/// números são os mesmos, bit a bit, ou diferem menos que [tolerance].
int firstDifference(List<String> a, List<String> b, {double tolerance = 0}) {
  for (var i = 0; i < a.length || i < b.length; i++) {
    if (i >= a.length || i >= b.length || !_same(a[i], b[i], tolerance)) {
      return i;
    }
  }
  return -1;
}
