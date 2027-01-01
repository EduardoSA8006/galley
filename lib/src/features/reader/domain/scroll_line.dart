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
    show ImageItem, PageContent, PositionSpan, spanShownOnPage;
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

/// A última linha de [page], com [p] depois de todo o conteúdo dela (um
/// `<a id>` vazio no fim do capítulo); `null` se há conteúdo depois de [p] ou
/// se ele é de outro capítulo.
({double top, double height})? _lineBefore(
  PageContent page,
  DocumentPosition p,
) {
  final spine = page.start.spineIndex;
  if (p.spineIndex != spine) return null;
  PositionSpan? last;
  for (final s in page.positions) {
    if (!spanShownOnPage(s, page)) continue;
    if (p < DocumentPosition(spine, s.node, s.end)) return null;
    if (last == null || s.rect.bottom > last.rect.bottom) last = s;
  }
  return last == null
      ? null
      : scrollLineOf(page, DocumentPosition(spine, last.node, last.start));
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

/// Onde a linha de [p] está com o topo visível [y] px abaixo do topo da faixa
/// [page]; `null` sem a linha dele ali.
HeldLine? heldLineAt(
  PageContent page,
  DocumentPosition p,
  double y, {
  required bool shownHere,
}) {
  if (page.unavailable) return null;
  final line = scrollLineOf(
    page,
    p,
    lead: leadsStrip(page, p, shownHere: shownHere),
  );
  if (line == null) return null;
  final bottom = line.top + line.height;
  final top = line.top - y;
  return HeldLine(
    // Até 1 px abaixo, ela já é a do topo ([scrollTopPosition]).
    top: top > 0 && top <= 1 + kScrollEdgeSlack ? 0 : top,
    height: line.height,
    image: page.items.any(
      (i) =>
          i is ImageItem &&
          // Dentro da linha: a imagem ao lado de um texto não é dele.
          i.rect.top >= line.top - 1 &&
          i.rect.bottom <= bottom + 1 &&
          i.rect.height > line.height / 2,
    ),
  );
}

/// O pouso ([scrollLanding]) de um salto para [p] na faixa [page], a partir do
/// topo dela: o da linha de [p] ou, sem linha, o topo da faixa. Com [p] depois
/// de todo o conteúdo do capítulo, a última linha dele. Com [p] antes
/// de todo o conteúdo ([leadsStrip]), também o topo da faixa, com a margem de
/// cima; com alinhamento, a primeira linha dela. Num bloco de aviso, que não
/// tem linhas, sempre o topo.
///
/// Uma linha onde o leitor a deixou ([LinePlace.held]) volta para lá, também
/// sem subir a vista além do começo do capítulo.
///
/// [viewport] é a altura da vista, e [chapterTop], onde o capítulo começa.
double scrollTargetLanding(
  PageContent page,
  DocumentPosition p,
  ScrollInsets insets, {
  required bool shownHere,
  required LinePlace place,
  required double viewport,
  required double chapterTop,
}) {
  final LinePlace(:alignment, :held) = place;
  final leads = leadsStrip(page, p, shownHere: shownHere);
  final line = page.unavailable || leads && alignment == 0 && held == null
      ? null
      : scrollLineOf(page, p, lead: leads) ?? _lineBefore(page, p);
  if (line == null) return scrollLanding(0, insets);
  if (held != null) {
    final free = viewport - insets.top - insets.bottom;
    final landing = line.top - held.topFor(line.height, free);
    return scrollLanding(math.max(landing, chapterTop), insets);
  }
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
/// Numa imagem cortada com texto ao lado, a posição é a do texto; [keep] nela só
/// cede a ele se o leitor rolou até aqui ([scrolled]).
///
/// [shownHere]: a faixa que mostra [keep] é esta. `null` sem posição no ponto.
DocumentPosition? scrollTopPosition(
  PageContent page,
  double y, {
  DocumentPosition? keep,
  bool shownHere = false,
  bool atBookStart = false,
  bool scrolled = false,
}) {
  // Um px dentro da linha que começa no topo.
  final inside = y + 1;
  if (keep != null && keep.spineIndex == page.start.spineIndex) {
    if (page.unavailable && shownHere) return keep;
    final lead = leadsStrip(page, keep, shownHere: shownHere);
    final rects = scrollLineRects(page, keep, lead: lead);
    if (rects.any((r) => (lead || r.top <= inside) && inside < r.bottom)) {
      return scrolled ? _besideImage(page, keep, inside) ?? keep : keep;
    }
    if (atBookStart && rects.any((r) => r.top < inside)) return keep;
  }
  final p = positionAtPoint(page, page.clip.left + 1, inside);
  return p == null ? null : _besideImage(page, p, inside) ?? p;
}

/// Com [p] numa imagem que passou de [y] e texto ao lado dela (um float), o
/// começo da 1ª linha desse texto que ainda não passou: é ele que se lê, e ao
/// girar a tela a imagem muda de altura, e ele não a acompanha (#113). `null`
/// se [p] não é uma imagem cortada, se ela está sozinha na linha ou se essa
/// linha ainda está a mais de uma altura dela de [y]: reabrir ali pularia o
/// trecho da imagem à vista.
DocumentPosition? _besideImage(PageContent page, DocumentPosition p, double y) {
  LayoutRect? image;
  for (final s in page.positions) {
    if (s.paragraph >= 0 || s.node != p.node) continue;
    final r = s.rect;
    if (r.top < y - 1 - kScrollEdgeSlack && y < r.bottom) image = r;
  }
  if (image == null) return null;
  var beside = false;
  PositionSpan? best;
  for (final s in page.positions) {
    final r = s.rect;
    if (s.paragraph < 0 || !spanShownOnPage(s, page)) continue;
    // A primeira abaixo da imagem também vale: o vão antes dela é do texto.
    final below = r.top >= image.bottom;
    if (r.top - y > r.height || !below && r.bottom <= image.top) continue;
    if (!below) {
      if (r.left < image.right && r.right > image.left) continue;
      // A linha da própria imagem, com texto nela.
      if (r.top <= image.top && r.bottom >= image.bottom) continue;
      beside = true;
    }
    if (r.bottom > y && (best == null || r.top < best.rect.top)) best = s;
  }
  return best == null || !beside
      ? null
      : DocumentPosition(p.spineIndex, best.node, best.start);
}
