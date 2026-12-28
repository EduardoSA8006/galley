/// A linha de uma posição numa faixa da rolagem contínua e a posição no topo
/// visível (#88). Dart puro.
///
/// A vista de rolagem (onde o salto pousa, que posição o topo tem) e a sessão
/// (que faixas o salto põe na tela, qual delas fica no topo) usam as mesmas
/// contas: as daqui, com o pouso de `scrollLanding`.
library;

import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart'
    show LayoutRect;
import 'package:galley/src/features/layout/domain/page_geometry.dart'
    show positionAtPoint, rectsForRange;
import 'package:galley/src/features/layout/domain/paint_items.dart'
    show PageContent;
import 'package:galley/src/features/reader/domain/scroll_landing.dart';

/// As caixas da linha de [p] em [page]: as do caractere em [p] ou, sem caixa
/// própria (fim do nó, espaço colapsado), as da primeira linha do resto do nó
/// — só se [p] não vem antes da página: de uma página anterior do mesmo nó, o
/// resto dele cobriria cada linha desta. Num nó de elemento (sem texto
/// próprio: o texto dele é dos nós seguintes) ou com [lead] ([p] antes de todo
/// o conteúdo da página, ver [leadsStrip]), as da primeira linha do conteúdo
/// depois de [p] na página. Vazia se ela não aparece ali.
List<LayoutRect> scrollLineRects(
  PageContent page,
  DocumentPosition p, {
  bool lead = false,
}) {
  final spine = p.spineIndex;
  final rects = rectsForRange(
    page,
    p,
    DocumentPosition(spine, p.node, p.offset + 1),
  );
  if (rects.isNotEmpty || (p < page.start && !lead)) return rects;
  var rest = rectsForRange(page, p, DocumentPosition(spine, p.node + 1, 0));
  if (rest.isEmpty && (p.offset == 0 || lead)) {
    rest = rectsForRange(page, p, DocumentPosition(spine + 1, 0, 0));
  }
  if (rest.isEmpty) return rest;
  // Só a linha de cima: o resto inteiro casaria com qualquer linha dele.
  final first = rest.reduce((a, b) => b.top < a.top ? b : a);
  return [
    for (final r in rest)
      if (r.top < first.bottom && r.bottom > first.top) r,
  ];
}

/// A linha de [p] em [page] ([scrollLineRects]): o topo, a partir do da
/// faixa, e a altura; `null` se ela não aparece ali.
({double top, double height})? scrollLineOf(
  PageContent page,
  DocumentPosition p, {
  bool lead = false,
}) {
  final rects = scrollLineRects(page, p, lead: lead);
  if (rects.isEmpty) return null;
  final top = rects.map((r) => r.top).reduce(math.min);
  final bottom = rects.map((r) => r.bottom).reduce(math.max);
  return (top: top, height: bottom - top);
}

/// [p] vem antes de todo o conteúdo de [page] e é dela ([shownHere]: a faixa
/// que mostra [p] é esta): o começo da seção (nós sem texto antes do primeiro)
/// ou um elemento no vão entre esta faixa e a anterior. Não vale para uma
/// posição mostrada numa faixa anterior (o resto de um parágrafo que atravessa
/// faixas).
bool leadsStrip(
  PageContent page,
  DocumentPosition p, {
  required bool shownHere,
}) => shownHere && p.spineIndex == page.start.spineIndex && p < page.start;

/// O pouso ([scrollLanding]) de um salto para [p] na faixa [page], a partir do
/// topo dela: o da linha de [p] ou, sem linha, o topo da faixa. Com [p] antes
/// de todo o conteúdo ([leadsStrip]), também o topo da faixa, com a margem de
/// cima; com [alignment], a primeira linha dela. Num bloco de aviso, que não
/// tem linhas, sempre o topo.
///
/// [viewport] é a altura da vista, e [chapterTop], onde o capítulo começa.
double scrollTargetLanding(
  PageContent page,
  DocumentPosition p,
  ScrollInsets insets, {
  required bool shownHere,
  required double alignment,
  required double viewport,
  required double chapterTop,
}) {
  final leads = leadsStrip(page, p, shownHere: shownHere);
  final line = page.unavailable || leads && alignment == 0
      ? null
      : scrollLineOf(page, p, lead: leads);
  if (line == null) return scrollLanding(0, insets);
  return scrollLanding(
    line.top,
    insets,
    alignment: alignment,
    lineHeight: line.height,
    viewport: viewport,
    chapterTop: chapterTop,
  );
}

/// A posição no topo visível, [y] px abaixo do topo da faixa [page]: a do
/// ponto, ou [keep], se
///
/// - a linha dele é a do topo; com ele antes de todo o conteúdo da faixa
///   ([leadsStrip]), também a margem de cima (o salto pôs o topo da faixa no
///   topo);
/// - [atBookStart] (a rolagem está no começo do livro, sob um recuo): também
///   uma linha acima do topo, que a rolagem não desce mais;
/// - a faixa é o bloco de aviso da página dele, que não tem linhas (só a faixa
///   dele, e não o capítulo inteiro, que pode ter várias).
///
/// [shownHere]: a faixa que mostra [keep] é esta. `null` sem posição no ponto.
DocumentPosition? scrollTopPosition(
  PageContent page,
  double y, {
  DocumentPosition? keep,
  bool shownHere = false,
  bool atBookStart = false,
}) {
  // Um px dentro da linha que começa no topo.
  final inside = y + 1;
  if (keep != null && keep.spineIndex == page.start.spineIndex) {
    if (page.unavailable && shownHere) return keep;
    final lead = leadsStrip(page, keep, shownHere: shownHere);
    final rects = scrollLineRects(page, keep, lead: lead);
    if (rects.any((r) => (lead || r.top <= inside) && inside < r.bottom)) {
      return keep;
    }
    if (atBookStart && rects.any((r) => r.top < inside)) return keep;
  }
  return positionAtPoint(page, page.clip.left + 1, inside);
}
