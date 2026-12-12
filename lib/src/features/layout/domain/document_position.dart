/// Document point: where a page starts and where reading returns to after
/// repagination.
library;

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:meta/meta.dart';

/// A position in the book: spine item, document-tree node and offset.
///
/// [node] is the node's pre-order index in the tree, which is stable for the
/// same document bytes. [offset] is in UTF-16 code units within a text
/// node's text (0 on an element). Positions are ordered by (spine, node,
/// offset), which follows reading order because nodes are numbered in
/// pre-order.
@immutable
final class DocumentPosition implements Comparable<DocumentPosition> {
  /// Creates the position at [offset] in [node] of spine item [spineIndex].
  ///
  /// [href] is the item's manifest href, used to check that the book is the
  /// same; it is ignored by `==`, `hashCode` and `compareTo`.
  const DocumentPosition(this.spineIndex, this.node, this.offset, {this.href});

  /// Version of the JSON format used by [toJson] and [fromJson].
  static const int jsonVersion = 1;

  /// Reads a position from [json] (the `jsonDecode` result of [toJson]).
  ///
  /// Requires a map with `v` the integer 1, integers >= 0 in `spine`,
  /// `node` and `offset`, and an `href` that is a `String` or absent/null.
  /// Throws [InvalidPositionException] otherwise.
  static DocumentPosition fromJson(Object? json) {
    if (json is! Map) {
      throw const InvalidPositionException('posição salva não é um objeto');
    }
    if (json['v'] is! int || json['v'] != jsonVersion) {
      throw InvalidPositionException(
        'versão de posição não suportada: ${json['v']}',
      );
    }
    int field(String key) {
      final v = json[key];
      if (v is! int || v < 0) {
        throw InvalidPositionException('campo "$key" inválido: $v');
      }
      return v;
    }

    final href = json['href'];
    if (href != null && href is! String) {
      throw InvalidPositionException('campo "href" inválido: $href');
    }
    return DocumentPosition(
      field('spine'),
      field('node'),
      field('offset'),
      href: href as String?,
    );
  }

  /// Manifest href of the spine item (`null` if unknown).
  final String? href;

  /// A copy of this position with [href] replaced.
  DocumentPosition withHref(String? href) =>
      DocumentPosition(spineIndex, node, offset, href: href);

  /// Versioned JSON form (`v: 1`). Later versions of Galley still read it and
  /// keep the chapter; the exact place within the chapter may shift if a
  /// version changes how documents are read, which the changelog announces.
  Map<String, Object?> toJson() => {
    'v': jsonVersion,
    'spine': spineIndex,
    'href': href,
    'node': node,
    'offset': offset,
  };

  /// Index of the spine item.
  final int spineIndex;

  /// Pre-order index of the document-tree node.
  final int node;

  /// UTF-16 offset in the node's text (0 on an element).
  final int offset;

  @override
  int compareTo(DocumentPosition other) {
    if (spineIndex != other.spineIndex) {
      return spineIndex.compareTo(other.spineIndex);
    }
    if (node != other.node) return node.compareTo(other.node);
    return offset.compareTo(other.offset);
  }

  /// Whether this position comes before [other].
  bool operator <(DocumentPosition other) => compareTo(other) < 0;

  /// Whether this position comes before [other] or equals it.
  bool operator <=(DocumentPosition other) => compareTo(other) <= 0;

  /// Whether this position comes after [other].
  bool operator >(DocumentPosition other) => compareTo(other) > 0;

  /// Whether this position comes after [other] or equals it.
  bool operator >=(DocumentPosition other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is DocumentPosition &&
      other.spineIndex == spineIndex &&
      other.node == node &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(spineIndex, node, offset);

  @override
  String toString() => 'DocumentPosition($spineIndex, $node, $offset)';
}

/// Caminho de [node] na árvore [t] por índices de filhos, da raiz (o nó do
/// documento, que não entra no caminho) até ele: `[]` para o próprio nó do
/// documento. Iterativo; custo proporcional à profundidade mais os irmãos
/// anteriores de cada ancestral.
List<int> pathOf(DocumentTree t, int node) {
  if (node < 0 || node >= t.nodeCount) {
    throw RangeError.range(node, 0, t.nodeCount - 1, 'node');
  }
  final reversed = <int>[];
  for (var n = node; t.parentOf(n) >= 0; n = t.parentOf(n)) {
    var index = 0;
    for (var s = t.previousSiblingOf(n); s >= 0; s = t.previousSiblingOf(s)) {
      index++;
    }
    reversed.add(index);
  }
  return reversed.reversed.toList();
}

/// [p] com o deslocamento normalizado contra a árvore [tree] do capítulo
/// (spec SP7 §8.2a, regra única **[A]**: posição dentro de um elemento é
/// sempre `(elemento, 0)`):
/// - num elemento (inclusive `br`) com deslocamento ≠ 0 → `(elemento, 0)`;
/// - num nó de texto, deslocamento além do fim → o fim do texto.
///
/// Nó fora da árvore fica como está (quem chama decide); o `href` segue.
DocumentPosition normalizeElementOffset(DocumentPosition p, DocumentTree tree) {
  final node = p.node;
  if (node < 0 || node >= tree.nodeCount) return p;
  final int offset;
  if (tree.kindOf(node) == NodeKind.text) {
    final length = tree.textEndOf(node) - tree.textStartOf(node);
    offset = p.offset.clamp(0, length);
  } else {
    offset = 0;
  }
  if (offset == p.offset) return p;
  return DocumentPosition(p.spineIndex, node, offset, href: p.href);
}
