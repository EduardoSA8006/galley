import '../../layout/domain/document_position.dart';
import 'chapter_links.dart';
import 'reading_text.dart';

/// O que a leitura precisa de um capítulo: o texto em ordem de leitura e
/// a tabela de links (com as notas tiradas do fluxo).
final class ChapterReading {
  /// Junta [text] e [links] do mesmo capítulo.
  const ChapterReading(this.text, this.links);

  /// O texto do capítulo.
  final ReadingText text;

  /// Os links e as notas ocultas do capítulo.
  final ChapterLinks links;

  /// O item do spine.
  int get spine => text.spine;
}

/// O intervalo entre [a] e [b] cortado ao capítulo de [text] (ruling F17
/// da 7a: Dart puro, ao lado do [ChapterReading]).
///
/// - As pontas são ordenadas (trocar não é ajuste).
/// - Ponta antes do capítulo → o primeiro ponto visível; ponta depois dele
///   (outro capítulo ou nó além do documento) → `text.end`.
/// - Ponta que não aponta para um caractere → o próximo ponto visível
///   ([ReadingText.offsetOf]). Só conta como ajuste se o nó dela está
///   oculto ([ReadingText.isHiddenNode]: `display: none`, nota oculta,
///   `visibility: hidden`, fora do `body`); a posição de um elemento
///   visível (`(p, 0)` de um bloco, `(spine, 0, 0)`, a âncora de um
///   sumário) e um deslocamento além do texto de um nó visível são só
///   canonicalizados.
/// - Num elemento que ocupa um caractere (`br`, imagem), o deslocamento é
///   normalizado para `(elemento, 0)` (regra [A] do spec, a mesma do
///   `normalizeElementOffset`), sem contar como ajuste.
/// - Uma ponta logo depois do último caractere de um nó de texto (o fim de
///   uma palavra no fim do nó) e `text.end` ficam como estão.
///
/// [adjusted] diz se alguma ponta mudou de lugar; quem chama emite o
/// diagnóstico (`reading.positionOutOfText`).
({DocumentPosition start, DocumentPosition end, bool adjusted}) clampToChapter(
  DocumentPosition a,
  DocumentPosition b,
  ReadingText text,
) {
  if (a > b) (a, b) = (b, a);
  final start = _clamp(a, text, isEnd: false);
  final end = _clamp(b, text, isEnd: true);
  return (
    start: start.position,
    end: end.position,
    adjusted: start.adjusted || end.adjusted,
  );
}

({DocumentPosition position, bool adjusted}) _clamp(
  DocumentPosition p,
  ReadingText text, {
  required bool isEnd,
}) {
  final spine = text.spine;
  if (p.spineIndex < spine || (p.spineIndex == spine && p.node < 0)) {
    return (position: text.positionAt(0), adjusted: true);
  }
  if (p.spineIndex > spine || p.node >= text.nodeCount) {
    final atEnd = p.spineIndex == spine && p.node == text.nodeCount;
    return (position: text.end, adjusted: !(atEnd && p.offset == 0));
  }
  final n = _normalized(p, text);
  if (_onText(n, text)) return (position: n, adjusted: false);
  final o = isEnd ? text.endOffsetOf(n) : text.offsetOf(n);
  return (position: text.positionAt(o), adjusted: text.isHiddenNode(n.node));
}

/// `true` se [p] é um ponto do texto: o de um caractere (ou do `\n` entre
/// blocos, que vale o bloco seguinte) ou o logo depois do último caractere
/// de um trecho de texto.
bool _onText(DocumentPosition p, ReadingText text) {
  final o = text.endOffsetOf(p);
  if (text.positionAt(o) == p) return true;
  if (o == 0 || p.offset == 0) return false;
  final q = text.positionAt(o - 1);
  return q.node == p.node && q.offset + 1 == p.offset;
}

/// [p] com o deslocamento zerado se o nó dele é um elemento do texto
/// (`br`, imagem: trecho com deslocamento −1).
DocumentPosition _normalized(DocumentPosition p, ReadingText text) {
  if (p.offset == 0) return p;
  final nodes = text.pieceNode;
  var lo = 0;
  var hi = nodes.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (nodes[mid] < p.node) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo < nodes.length && nodes[lo] == p.node && text.pieceOffset[lo] < 0) {
    return DocumentPosition(p.spineIndex, p.node, 0, href: p.href);
  }
  return p;
}
