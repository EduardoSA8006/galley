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
/// Bidi (spec SP7 §8.2b): a ordem visual de uma linha não é a lógica. O
/// caractere sob um ponto sai do deslocamento **lógico** que o medidor dá
/// (`offsetAt`, `boxesFor`, bidi-cientes) e vira posição pelo mapa; nunca
/// da posição horizontal de um trecho (todos os trechos de uma linha
/// repetem a caixa dela).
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
  final best = _spanAt(page, x, y);
  if (best == null) return null;
  final spine = page.start.spineIndex;
  final m = _paragraphOf(page, best);
  if (m == null) return DocumentPosition(spine, best.node, best.start);
  var t = _charUnder(page, best, m, x);
  final source = page.sourceOf(best.paragraph);
  // Além do fim do que vem do livro (a marca de direção de uma linha
  // remontada): o fim dele.
  if (source != null) t = source.clamp(t);
  if (source == null) {
    // Sem mapa: o texto de cada trecho é o do nó, caractere a caractere; o
    // trecho é o da linha que contém o deslocamento lógico.
    final s = _spanOfOffset(page, best, m, t);
    final offset = s.start + t - s.textStart;
    return DocumentPosition(
      spine,
      s.node,
      math.min(math.max(offset, s.start), s.end),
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

/// A palavra sob o ponto ([x], [y]) da página [page], como intervalo
/// `[start, end)` do documento (seleção por toque longo, spec SP7 §8.3).
///
/// Só vale um ponto **dentro** de um trecho (a caixa de uma linha vai do
/// início ao fim visível dela): na margem, entre parágrafos ou depois do
/// fim de uma linha curta, `null`. O trecho e o caractere são os de
/// [positionAtPoint]; a palavra é a do medidor
/// (`MeasuredParagraph.wordBoundaryAt`: no real, a segmentação do motor —
/// CJK, tailandês, apóstrofo), convertida pelo mapa do parágrafo: o início
/// é a posição do primeiro caractere dela que vem do documento, o fim é o
/// `sourceEndAt` do último (uma expansão de `text-transform` entra
/// inteira). Numa imagem (em bloco ou num U+FFFC), o elemento inteiro:
/// `(img, 0)` até o fim dele (o primeiro nó depois da subárvore, o
/// `sourceEndAt` do U+FFFC ou o [PositionSpan.subtreeEnd] do trecho). Na anotação de um ruby (sem
/// trechos), o U+FFFC do ruby: o ruby inteiro. `null` se o ponto não está
/// num trecho ou se a "palavra" é só de espaço (ou só de caracteres
/// inseridos pelo layout).
@experimental
({DocumentPosition start, DocumentPosition end})? wordRangeAtPoint(
  PageContent page,
  double x,
  double y,
) {
  final best = _spanAt(page, x, y, inside: true);
  if (best == null) return null;
  final spine = page.start.spineIndex;
  final m = _paragraphOf(page, best);
  if (m == null) {
    // Imagem em bloco (ou outro trecho sem parágrafo): o elemento.
    if (best.start < best.end) {
      return (
        start: DocumentPosition(spine, best.node, best.start),
        end: DocumentPosition(spine, best.node, best.end),
      );
    }
    // O fim do elemento: o nó depois da subárvore (gravado pelo layout);
    // sem ele (trecho montado à mão), o nó seguinte.
    final end = best.subtreeEnd >= 0 ? best.subtreeEnd : best.node + 1;
    return (
      start: DocumentPosition(spine, best.node, 0),
      end: DocumentPosition(spine, end, 0),
    );
  }
  final text = m.spec.text;
  final line = m.lineAt(m.lineNumberAt(best.textStart));
  final source = page.sourceOf(best.paragraph);
  // Até o fim do que vem do livro (sem a marca de direção do fim).
  final lineEnd = source == null ? line.end : source.clamp(line.end);
  var t = _charUnder(page, best, m, x);
  // Na borda direita da linha: o último caractere dela.
  if (t >= lineEnd) t = lineEnd - 1;
  if (t < line.start) t = line.start;
  if (t < 0 || t >= text.length) return null;
  final w = m.wordBoundaryAt(t);
  var ws = math.max(0, math.min(w.start, t));
  var we = math.min(text.length, math.max(w.end, t + 1));
  if (source != null) we = source.clamp(we);
  if (source == null) {
    // Sem mapa: identidade com o texto do trecho do deslocamento.
    final s = _spanOfOffset(page, best, m, t);
    ws = math.max(ws, s.textStart);
    we = math.min(we, s.textStart + s.end - s.start);
    if (!_hasWordCharacter(text, ws, we, (_) => true)) return null;
    return (
      start: DocumentPosition(spine, s.node, s.start + ws - s.textStart),
      end: DocumentPosition(spine, s.node, s.start + we - s.textStart),
    );
  }
  final map = source.map;
  final d = source.delta;
  bool fromDocument(int k) => k - d < map.length && map.fromDocument(k - d);
  if (!_hasWordCharacter(text, ws, we, fromDocument)) return null;
  var first = ws;
  while (!fromDocument(first)) {
    first++;
  }
  var last = we - 1;
  while (!fromDocument(last)) {
    last--;
  }
  final end = map.sourceEndAt(last - d);
  return (
    start: DocumentPosition(
      spine,
      map.nodeAt(first - d),
      map.nodeOffsetAt(first - d),
    ),
    end: DocumentPosition(spine, end.node, end.offset),
  );
}

/// Há em `[start, end)` de [text] um caractere que vem do documento
/// ([fromDocument]) e não é espaço?
bool _hasWordCharacter(
  String text,
  int start,
  int end,
  bool Function(int) fromDocument,
) {
  for (var k = start; k < end; k++) {
    if (!_isSpace(text.codeUnitAt(k)) && fromDocument(k)) return true;
  }
  return false;
}

/// Branco (ou hífen opcional), que não forma palavra.
bool _isSpace(int u) =>
    u == 0x20 ||
    (u >= 0x09 && u <= 0x0D) ||
    u == 0xA0 ||
    u == 0xAD ||
    u == 0x1680 ||
    (u >= 0x2000 && u <= 0x200B) ||
    u == 0x2028 ||
    u == 0x2029 ||
    u == 0x202F ||
    u == 0x205F ||
    u == 0x3000 ||
    u == 0xFEFF;

/// O trecho sob o ponto ([x], [y]): o que o contém (o de menor área, se
/// mais de um); senão o da linha mais próxima na vertical e, nela, o mais
/// próximo na horizontal. `null` se a página não mostra trechos ou, com
/// [inside], se nenhum contém o ponto.
PositionSpan? _spanAt(
  PageContent page,
  double x,
  double y, {
  bool inside = false,
}) {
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
  if (inside && !bestInside) return null;
  return best;
}

/// O caractere (deslocamento no texto de [m]) sob a abscissa [x] da página
/// na linha do trecho [s].
int _charUnder(
  PageContent page,
  PositionSpan s,
  MeasuredParagraph m,
  double x,
) {
  final lineIndex = m.lineNumberAt(s.textStart);
  final line = m.lineAt(lineIndex);
  final (dx, _) = _ItemsByParagraph(page).origin(s, lineIndex, line);
  return _charAt(m, line, x - dx);
}

/// O trecho, entre os da linha de [best] no mesmo parágrafo, que contém o
/// deslocamento lógico [t] do texto de [m] (o de maior início `≤ t`); sem
/// nenhum, [best]. É o agrupamento pela ordem lógica: a posição horizontal
/// dos trechos não conta (numa linha bidi, ela não segue a lógica).
PositionSpan _spanOfOffset(
  PageContent page,
  PositionSpan best,
  MeasuredParagraph m,
  int t,
) {
  final lineIndex = m.lineNumberAt(best.textStart);
  PositionSpan? found;
  for (final s in page.positions) {
    if (s.paragraph != best.paragraph || s.textStart < 0) continue;
    if (s.textStart > t) continue;
    if (!spanShownOnPage(s, page)) continue;
    if (m.lineNumberAt(s.textStart) != lineIndex) continue;
    if (found == null || s.textStart > found.textStart) found = s;
  }
  return found ?? best;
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
        from = source.clamp(map.offsetOf(lo.node, lo.offset) + d);
        to = source.clamp(map.offsetOf(hi.node, hi.offset) + d);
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
