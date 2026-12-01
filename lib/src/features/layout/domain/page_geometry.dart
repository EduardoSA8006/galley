/// Geometria de uma página posta (base dos ganchos do SP7: seleção,
/// marcações, toque): a posição do documento sob um ponto e as caixas de um
/// intervalo do documento.
///
/// Coordenadas da **página**: os itens e as [PositionSpan] de um
/// [PageContent] já saem deslocados pela origem da área de conteúdo
/// (`clip.left`, `clip.top` — as margens; F-08), então nada é transladado
/// aqui.
///
/// O texto de um parágrafo medido não é o texto do nó: a hifenização insere
/// U+00AD, o recuo e as caixas em linha são U+FFFC. A conversão entre os
/// dois ([nodeOffsetForTextOffset], [textOffsetForNodeOffset]) parte do
/// [PositionSpan.textStart] do trecho e pula esses caracteres.
///
/// Limitações conhecidas (spec §8.11, por isso `@experimental`):
/// - um U+00AD que já estava no texto do nó (`hyphens: manual`) é contado
///   como inserido, e o deslocamento no nó sai uma unidade a menos depois
///   dele;
/// - o mapeamento supõe que cada caractere do trecho que não é U+00AD nem
///   U+FFFC corresponde a um caractere do nó. Espaço colapsado não desloca
///   a conta (o layout abre um trecho novo a cada salto no texto do nó), mas
///   uma expansão de `text-transform` (ß → SS) desloca (o resultado é
///   limitado a `[start, end]` do trecho).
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

const int _softHyphen = 0xAD;
const int _objectReplacement = 0xFFFC;

/// O caractere [codeUnit] do texto de um parágrafo medido é tratado como
/// inserido pelo layout (não vem do texto do nó): U+00AD (hífen suave da
/// hifenização) ou U+FFFC (placeholder do recuo ou de caixa em linha).
///
/// Exportado para a semântica de acessibilidade (A12(b)), que reusa este
/// mapeamento em vez de reescrevê-lo.
@internal
bool isInsertedText(int codeUnit) =>
    codeUnit == _softHyphen || codeUnit == _objectReplacement;

/// Deslocamento no texto do nó correspondente ao deslocamento [textOffset]
/// do [text] de um parágrafo, num trecho em que o caractere [textStart] do
/// parágrafo é o caractere [nodeStart] do nó: [nodeStart] mais os
/// caracteres de `[textStart, textOffset)` que não são inseridos
/// ([isInsertedText]). Antes de [textStart], vale [nodeStart].
///
/// Exportado para a semântica de acessibilidade (A12(b)).
@internal
int nodeOffsetForTextOffset(
  String text,
  int textStart,
  int nodeStart,
  int textOffset,
) {
  var offset = nodeStart;
  final end = math.min(textOffset, text.length);
  for (var k = math.max(textStart, 0); k < end; k++) {
    if (!isInsertedText(text.codeUnitAt(k))) offset++;
  }
  return offset;
}

/// Deslocamento no [text] de um parágrafo do caractere [nodeOffset] do nó,
/// no mesmo trecho de [nodeOffsetForTextOffset] (inversa dela): avança
/// `nodeOffset − nodeStart` caracteres do nó a partir de [textStart],
/// pulando os inseridos, e pula também os inseridos logo antes do caractere
/// alcançado — o resultado é o caractere do nó (ou, no fim do trecho, logo
/// depois do último). Limitado a `[textStart, text.length]`.
///
/// Exportado para a semântica de acessibilidade (A12(b)).
@internal
int textOffsetForNodeOffset(
  String text,
  int textStart,
  int nodeStart,
  int nodeOffset,
) {
  final n = text.length;
  var k = math.min(math.max(textStart, 0), n);
  var remaining = nodeOffset - nodeStart;
  while (k < n && isInsertedText(text.codeUnitAt(k))) {
    k++;
  }
  while (remaining > 0 && k < n) {
    k++;
    remaining--;
    while (k < n && isInsertedText(text.codeUnitAt(k))) {
      k++;
    }
  }
  return k;
}

/// Posição do documento sob o ponto ([x], [y]) da página [page].
///
/// O trecho é o que contém o ponto (o de menor área, se mais de um — uma
/// imagem dentro da linha, o texto de um `inline-block`); senão o da linha
/// mais próxima na vertical e, nela, o mais próximo na horizontal. Num
/// trecho de texto, o deslocamento é o `offsetAt` do parágrafo na linha do
/// trecho, convertido para o nó a partir do `textStart`; numa imagem (ou
/// outro elemento), `(nó, 0)`. O item do spine é o de `page.start`. `null`
/// se a página não tem trechos.
@experimental
DocumentPosition? positionAtPoint(PageContent page, double x, double y) {
  final spans = [
    for (final s in page.positions)
      if (spanShownOnPage(s, page)) s,
  ];
  if (spans.isEmpty) return null;
  final items = _ItemsByParagraph(page);
  PositionSpan? best;
  var bestInside = false;
  var bestV = 0.0;
  var bestH = 0.0;
  var bestArea = 0.0;
  for (final s in spans) {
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
  final spine = page.start.spineIndex;
  final chosen = best!;
  final m = _paragraphOf(page, chosen);
  if (m == null || _isElement(m, chosen)) {
    return DocumentPosition(spine, chosen.node, chosen.start);
  }
  // Os trechos da mesma linha do mesmo parágrafo (a linha pode atravessar
  // nós), em ordem de texto.
  final lineIndex = m.lineNumberAt(chosen.textStart);
  final group = [
    for (final s in spans)
      if (s.paragraph == chosen.paragraph &&
          s.textStart >= 0 &&
          s.textStart < m.spec.text.length &&
          m.lineNumberAt(s.textStart) == lineIndex)
        s,
  ]..sort((a, b) => a.textStart.compareTo(b.textStart));
  final line = m.lineAt(lineIndex);
  final (dx, _) = items.origin(chosen, lineIndex, line);
  final offset = m.offsetAt(x - dx, line.top + line.height / 2);
  var pick = group.first;
  for (final s in group) {
    if (offset >= s.textStart) pick = s;
  }
  if (_isElement(m, pick)) {
    return DocumentPosition(spine, pick.node, pick.start);
  }
  final nodeOffset = nodeOffsetForTextOffset(
    m.spec.text,
    pick.textStart,
    pick.start,
    offset,
  );
  return DocumentPosition(
    spine,
    pick.node,
    math.min(math.max(nodeOffset, pick.start), pick.end),
  );
}

/// Caixas, em coordenadas da página, do intervalo `[start, end)` do
/// documento na página [page], na ordem dos trechos da página.
///
/// Trecho de texto → as caixas do medidor (`boxesFor`) da parte coberta,
/// convertida para o texto do parágrafo e limitada na horizontal à caixa
/// do trecho (que é a da linha: os trechos de uma linha que atravessa nós
/// ou saltos do nó repetem a mesma caixa); elemento posto num U+FFFC do
/// parágrafo → a caixa do U+FFFC; trecho sem parágrafo (imagem em bloco,
/// trecho `[0, 0)`) → a caixa dele, se `(nó, 0)` está no intervalo. Vazio se nada do intervalo está na
/// página.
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
    // A caixa do trecho é a da linha inteira (todos os trechos da linha a
    // repetem): mesmo coberto por inteiro, o trecho vale as caixas do
    // medidor. `lo` e `hi` ficam entre `a` e `b`, no mesmo nó.
    final text = m.spec.text;
    final element = _isElement(m, s);
    final from = element
        ? s.textStart
        : textOffsetForNodeOffset(text, s.textStart, s.start, lo.offset);
    final to = element
        ? s.textStart + 1
        : textOffsetForNodeOffset(text, s.textStart, s.start, hi.offset);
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

/// O trecho [s] é um elemento posto num U+FFFC do parágrafo [m] (imagem ou
/// caixa em linha): vale `(nó, 0)` por inteiro.
bool _isElement(MeasuredParagraph m, PositionSpan s) =>
    m.spec.text.codeUnitAt(s.textStart) == _objectReplacement;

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
