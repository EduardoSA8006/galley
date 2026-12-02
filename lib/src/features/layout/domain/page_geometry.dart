/// Geometria de uma página posta (base dos ganchos do SP7: seleção,
/// marcações, toque): a posição do documento sob um ponto e as caixas de um
/// intervalo do documento.
///
/// Coordenadas da **página**: os itens e as [PositionSpan] de um
/// [PageContent] já saem deslocados pela origem da área de conteúdo
/// (`clip.left`, `clip.top` — as margens; F-08), então nada é transladado
/// aqui.
///
/// O texto de um parágrafo medido não é o texto do nó (hifenização, recuo,
/// caixas em linha, texto gerado, `text-transform`): a conversão é a do
/// `SourceMap` do parágrafo ([PageContent.sources], spec SP7 §8.2a), que
/// sabe exatamente o que vem do documento:
/// - um caractere inserido (U+00AD da hifenização, U+FFFC do recuo, texto
///   gerado) vale o caractere seguinte do documento; um U+00AD do livro
///   (`hyphens: manual`) é dele;
/// - os caracteres de uma expansão (`ß` → `SS`) valem todos a posição
///   dela: um ponto no meio cai no início, e um intervalo nunca a corta;
/// - um elemento (U+FFFC de imagem, ruby, `vertical-align`, caixa em linha;
///   o `br`) é sempre `(elemento, 0)`.
///
/// Só contam os trechos que a página mostra ([spanShownOnPage]): um float
/// cortado repete posições de páginas anteriores acima do recorte.
library;

import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:meta/meta.dart';

/// Posição do documento sob o ponto ([x], [y]) da página [page].
///
/// O trecho é o que contém o ponto (o de menor área, se mais de um — uma
/// imagem dentro da linha, o texto de um `inline-block` ou da base de um
/// ruby); senão o da linha mais próxima na vertical e, nela, o mais próximo
/// na horizontal. Num trecho de texto, o caractere do parágrafo sob o ponto
/// na linha do trecho (à direita do fim da linha, o fim dela; no fim do
/// parágrafo, o `sourceEndAt` do último caractere) vira posição pelo mapa
/// do parágrafo ([PageContent.sources]); numa imagem em bloco,
/// `(nó, 0)`. O item do spine é o de `page.start`. `null` se a página não
/// tem trechos.
@experimental
DocumentPosition? positionAtPoint(PageContent page, double x, double y) {
  PositionSpan? best;
  var bestInside = false;
  var bestV = 0.0;
  var bestH = 0.0;
  var bestArea = 0.0;
  for (final s in page.positions) {
    if (!spanShownOnPage(s, page)) continue;
    final r = s.rect;
    final v = _distance(y, r.top, r.bottom);
    final h = _distance(x, r.left, r.right);
    final inside = v == 0 && h == 0;
    final area = r.width * r.height;
    bool better;
    if (best == null) {
      better = true;
    } else if (inside != bestInside) {
      better = inside;
    } else if (inside) {
      better = area < bestArea - kLayoutEpsilon;
    } else if ((v - bestV).abs() > kLayoutEpsilon) {
      better = v < bestV;
    } else {
      better = h < bestH - kLayoutEpsilon;
    }
    if (better) {
      best = s;
      bestInside = inside;
      bestV = v;
      bestH = h;
      bestArea = area;
    }
  }
  if (best == null) return null;
  final spine = page.start.spineIndex;
  final m = _paragraphOf(page, best);
  if (m == null) return DocumentPosition(spine, best.node, best.start);
  final lineIndex = m.lineNumberAt(best.textStart);
  final line = m.lineAt(lineIndex);
  final (dx, dy) = _ItemsByParagraph(page).origin(best, lineIndex, line);
  final t = _charAt(m, line, x - dx);
  final source = page.sourceOf(best.paragraph);
  if (source == null) {
    // Sem mapa: o texto do trecho é o do nó, caractere a caractere.
    final offset = best.start + t - best.textStart;
    return DocumentPosition(
      spine,
      best.node,
      math.min(math.max(offset, best.start), best.end),
    );
  }
  final map = source.map;
  final o = t - source.delta;
  if (o >= map.length) {
    // Depois do fim do parágrafo: o fim do último caractere do documento.
    for (var k = map.length - 1; k >= 0; k--) {
      if (!map.fromDocument(k)) continue;
      final end = map.sourceEndAt(k);
      return DocumentPosition(spine, end.node, end.offset);
    }
  }
  return DocumentPosition(spine, map.nodeAt(o), map.nodeOffsetAt(o));
}

/// O caractere de [m] sob a abscissa [x] (coordenadas do parágrafo) na
/// linha [line]: o deslocamento do medidor (`offsetAt`, que é o da borda
/// mais próxima) recuado um caractere quando o ponto está dentro da caixa
/// do anterior — o centro de um caractere é dele, não da borda seguinte.
int _charAt(MeasuredParagraph m, LineInfo line, double x) {
  final t = m.offsetAt(x, line.top + line.height / 2);
  if (t <= line.start) return t;
  for (final box in m.boxesFor(t - 1, t)) {
    final middle = box.top + box.height / 2;
    if (middle < line.top || middle > line.top + line.height) continue;
    if (x >= box.left && x < box.right) return t - 1;
  }
  return t;
}

/// Caixas, em coordenadas da página, do intervalo `[start, end)` do
/// documento na página [page], na ordem dos trechos da página.
///
/// Trecho de texto → as caixas do medidor (`boxesFor`) da parte coberta,
/// levada ao texto do parágrafo pelo mapa (`offsetOf`: o próximo ponto
/// visível de cada ponta; o fim não leva os inseridos que vêm antes do
/// caractere seguinte, que são dele) e limitada na horizontal à caixa do
/// trecho (a da linha); elemento posto num U+FFFC (ou `br`) do parágrafo →
/// a caixa do caractere dele, se `(elemento, 0)` está no intervalo (o texto
/// dentro dele tem trechos próprios: a base de um ruby, um `sup`); trecho
/// sem parágrafo (imagem em bloco, trecho `[0, 0)`) → a caixa dele, se
/// `(nó, 0)` está no intervalo. Vazio se nada do intervalo está na página.
@experimental
List<LayoutRect> rectsForRange(
  PageContent page,
  DocumentPosition start,
  DocumentPosition end,
) {
  final out = <LayoutRect>[];
  if (start >= end) return out;
  final spine = page.start.spineIndex;
  final items = _ItemsByParagraph(page);
  for (final s in page.positions) {
    if (!spanShownOnPage(s, page)) continue;
    final a = DocumentPosition(spine, s.node, s.start);
    if (s.start >= s.end) {
      if (start <= a && a < end) out.add(s.rect);
      continue;
    }
    final b = DocumentPosition(spine, s.node, s.end);
    final lo = a < start ? start : a;
    final hi = b > end ? end : b;
    if (lo >= hi) continue;
    final m = _paragraphOf(page, s);
    if (m == null) {
      out.add(s.rect);
      continue;
    }
    final text = m.spec.text;
    final source = page.sourceOf(s.paragraph);
    int from;
    int to;
    if (source == null) {
      // Sem mapa: o texto do trecho é o do nó, caractere a caractere.
      from = s.textStart + lo.offset - s.start;
      to = s.textStart + hi.offset - s.start;
    } else {
      final map = source.map;
      final d = source.delta;
      final first = s.textStart - d;
      if (map.sourceEndAt(first).node != s.node) {
        // Elemento (o fim dele é outro nó): `(elemento, 0)`.
        if (!(start <= a && a < end)) continue;
        from = s.textStart;
        to = s.textStart + 1;
      } else {
        from = map.offsetOf(lo.node, lo.offset) + d;
        to = map.offsetOf(hi.node, hi.offset) + d;
        while (to > from && !map.fromDocument(to - 1 - d)) {
          to--;
        }
      }
    }
    from = from.clamp(0, text.length);
    to = to.clamp(from, text.length);
    if (from >= to) continue;
    // A caixa do trecho é a da linha inteira (todos os trechos da linha a
    // repetem): mesmo coberto por inteiro, o trecho vale as caixas do
    // medidor.
    final lineIndex = m.lineNumberAt(s.textStart);
    final line = m.lineAt(lineIndex);
    final (dx, dy) = items.origin(s, lineIndex, line);
    for (final box in m.boxesFor(from, to)) {
      // Só a linha do trecho.
      final middle = box.top + box.height / 2;
      if (middle < line.top || middle > line.top + line.height) continue;
      final left = math.max(box.left + dx, s.rect.left);
      final right = math.min(box.right + dx, s.rect.right);
      if (right <= left) continue;
      out.add(LayoutRect(left, box.top + dy, right - left, box.height));
    }
  }
  return out;
}

/// Distância de [v] ao intervalo `[lo, hi]` (0 dentro).
double _distance(double v, double lo, double hi) {
  if (v < lo) return lo - v;
  if (v > hi) return v - hi;
  return 0;
}

/// O parágrafo medido do trecho [s] na página, ou `null` (imagem, ou
/// parágrafo fora da página).
MeasuredParagraph? _paragraphOf(PageContent page, PositionSpan s) {
  if (s.paragraph < 0 || s.paragraph >= page.paragraphs.length) return null;
  final m = page.paragraphs[s.paragraph];
  if (s.textStart < 0 || s.textStart >= m.spec.text.length) return null;
  return m;
}

/// Os [TextLinesItem] de uma página por parágrafo, montados uma vez por
/// consulta (na primeira origem pedida).
final class _ItemsByParagraph {
  _ItemsByParagraph(this.page);

  final PageContent page;
  Map<int, List<TextLinesItem>>? _byParagraph;

  /// Origem (canto superior esquerdo) do parágrafo do trecho [s] na
  /// página: a do [TextLinesItem] que desenha a linha [lineIndex]; sem ele,
  /// a que põe a [line] na caixa do trecho [s].
  (double, double) origin(PositionSpan s, int lineIndex, LineInfo line) {
    final map = _byParagraph ??= _build();
    for (final item in map[s.paragraph] ?? const <TextLinesItem>[]) {
      if (item.firstLine <= lineIndex &&
          lineIndex < item.firstLine + item.lineCount) {
        return (item.dx, item.dy);
      }
    }
    return (s.rect.left - line.left, s.rect.top - line.top);
  }

  Map<int, List<TextLinesItem>> _build() {
    final map = <int, List<TextLinesItem>>{};
    for (final item in page.items) {
      if (item is TextLinesItem) {
        (map[item.paragraph] ??= []).add(item);
      }
    }
    return map;
  }
}
