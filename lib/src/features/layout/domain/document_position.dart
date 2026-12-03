/// Ponto do documento: onde uma página começa e para onde a leitura volta
/// depois de repaginar (spec §8.6).
library;

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:meta/meta.dart';

/// Posição no livro: item do spine, nó da `DocumentTree` e deslocamento.
///
/// [node] é o índice do nó em pré-ordem na árvore — estável para os mesmos
/// bytes do documento; o caminho por índices de filhos (para o SP7) sai de
/// [pathOf]. [offset] é em unidades UTF-16 no texto de um nó de texto (0 num
/// elemento). A ordem é (spine, nó, deslocamento), que segue a ordem de
/// leitura porque o nó está em pré-ordem.
@immutable
final class DocumentPosition implements Comparable<DocumentPosition> {
  /// Posição [offset] no nó [node] do item [spineIndex] do spine. [href] é o
  /// href do item no manifesto, para conferir que o livro é o mesmo; fica fora
  /// de `==`, `hashCode` e `compareTo`.
  const DocumentPosition(this.spineIndex, this.node, this.offset, {this.href});

  /// Versão do formato JSON de [toJson] e [fromJson].
  static const int jsonVersion = 1;

  /// Lê a posição de [json] (o resultado de `jsonDecode` de [toJson]).
  ///
  /// Exige um mapa com `v == 1`, inteiros >= 0 em `spine`, `node` e `offset`
  /// e `href` `String` ou ausente/nulo; senão lança [InvalidPositionException].
  static DocumentPosition fromJson(Object? json) {
    if (json is! Map) {
      throw const InvalidPositionException('posição salva não é um objeto');
    }
    if (json['v'] != jsonVersion) {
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

  /// Item do spine no manifesto (`null` se desconhecido).
  final String? href;

  /// Cópia desta posição com [href] trocado.
  DocumentPosition withHref(String? href) =>
      DocumentPosition(spineIndex, node, offset, href: href);

  /// Forma JSON estável e versionada (`v: 1`).
  Map<String, Object?> toJson() => {
    'v': jsonVersion,
    'spine': spineIndex,
    'href': href,
    'node': node,
    'offset': offset,
  };

  /// Item do spine.
  final int spineIndex;

  /// Nó da `DocumentTree` (pré-ordem).
  final int node;

  /// Deslocamento UTF-16 no texto do nó (0 num elemento).
  final int offset;

  @override
  int compareTo(DocumentPosition other) {
    if (spineIndex != other.spineIndex) {
      return spineIndex.compareTo(other.spineIndex);
    }
    if (node != other.node) return node.compareTo(other.node);
    return offset.compareTo(other.offset);
  }

  /// `true` se esta posição vem antes de [other].
  bool operator <(DocumentPosition other) => compareTo(other) < 0;

  /// `true` se esta posição vem antes de [other] ou é igual a ela.
  bool operator <=(DocumentPosition other) => compareTo(other) <= 0;

  /// `true` se esta posição vem depois de [other].
  bool operator >(DocumentPosition other) => compareTo(other) > 0;

  /// `true` se esta posição vem depois de [other] ou é igual a ela.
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
