/// `Diagnostic.location` que aponta um nó do documento: o caminho no EPUB
/// mais `#node=<índice na DocumentTree>` (ex.: `OEBPS/ch1.xhtml#node=42`),
/// e, opcionalmente, a faixa exata afetada dentro dele:
/// `&range=<nó>:<deslocamento>-<nó>:<deslocamento>` (início incluído, fim
/// excluído, em ordem de documento — os nós são índices em pré-ordem).
///
/// Um corte só na horizontal (linha ou tabela mais larga que a página)
/// leva também o marcador `&axis=x` (antes da faixa): o verificador de
/// conservação não o usa para isentar perdas na vertical.
///
/// O `layout.oversizedContent` diz assim o que foi cortado: com faixa, o
/// verificador de conservação aceita só as faltas dentro dela (a linha
/// larga ou alta, o conteúdo além de um teto); sem faixa, as do nó e da
/// subárvore dele.
library;

const String _marker = '#node=';
const String _rangeMarker = '&range=';
const String _horizontalMarker = '&axis=x';

/// Uma faixa do documento: de ([fromNode], [fromOffset]) incluído a
/// ([toNode], [toOffset]) excluído.
typedef NodeRange = ({int fromNode, int fromOffset, int toNode, int toOffset});

/// `location` de [node] no documento [path], com a faixa [range] se dada;
/// [horizontal] marca um corte só na horizontal (`&axis=x`).
String nodeLocation(
  String path,
  int node, {
  NodeRange? range,
  bool horizontal = false,
}) {
  final base = '$path$_marker$node${horizontal ? _horizontalMarker : ''}';
  if (range == null) return base;
  return '$base$_rangeMarker${range.fromNode}:${range.fromOffset}-'
      '${range.toNode}:${range.toOffset}';
}

/// O nó de uma `location` feita por [nodeLocation], ou `null` sem nó.
int? nodeOfLocation(String? location) {
  if (location == null) return null;
  final i = location.lastIndexOf(_marker);
  if (i < 0) return null;
  var rest = location.substring(i + _marker.length);
  final r = rest.indexOf('&');
  if (r >= 0) rest = rest.substring(0, r);
  return int.tryParse(rest);
}

/// A `location` feita por [nodeLocation] marca um corte só na horizontal.
bool isHorizontalCut(String? location) =>
    location != null && location.contains(_horizontalMarker);

/// A faixa de uma `location` feita por [nodeLocation], ou `null` sem faixa.
NodeRange? rangeOfLocation(String? location) {
  if (location == null) return null;
  final i = location.lastIndexOf(_rangeMarker);
  if (i < 0) return null;
  final m = RegExp(r'^(\d+):(\d+)-(\d+):(\d+)$')
      .firstMatch(location.substring(i + _rangeMarker.length));
  if (m == null) return null;
  return (
    fromNode: int.parse(m[1]!),
    fromOffset: int.parse(m[2]!),
    toNode: int.parse(m[3]!),
    toOffset: int.parse(m[4]!),
  );
}

/// ([node], [offset]) está em [range].
bool rangeContains(NodeRange range, int node, int offset) {
  final afterStart =
      node > range.fromNode ||
      (node == range.fromNode && offset >= range.fromOffset);
  final beforeEnd =
      node < range.toNode || (node == range.toNode && offset < range.toOffset);
  return afterStart && beforeEnd;
}

/// Índice das faixas cortadas para consultar por posição sem varrer a lista
/// inteira (um documento pode ter dezenas de milhares de faixas e a
/// conferência pergunta por caractere). [firstContaining] devolve o mesmo
/// que o laço linear sobre a lista na ordem de inserção: a primeira faixa
/// que contém ([node], [offset]).
///
/// Faixas dentro de um só nó vão num mapa por nó; as que atravessam nós
/// (raras) ficam numa lista própria, varrida em cada consulta.
class NodeRangeIndex {
  /// Indexa [ranges], na ordem dada.
  NodeRangeIndex(Iterable<NodeRange> ranges) {
    var i = 0;
    for (final r in ranges) {
      if (r.fromNode == r.toNode) {
        (_byNode[r.fromNode] ??= []).add((i, r));
      } else {
        _wide.add((i, r));
      }
      i++;
    }
  }

  final Map<int, List<(int, NodeRange)>> _byNode = {};
  final List<(int, NodeRange)> _wide = [];

  /// Índice (na ordem de inserção) da primeira faixa que contém
  /// ([node], [offset]), ou `-1`.
  int firstContaining(int node, int offset) {
    var best = -1;
    final own = _byNode[node];
    if (own != null) {
      for (final (i, r) in own) {
        if (rangeContains(r, node, offset)) {
          best = i;
          break;
        }
      }
    }
    for (final (i, r) in _wide) {
      if (best >= 0 && i > best) break;
      if (rangeContains(r, node, offset)) {
        best = i;
        break;
      }
    }
    return best;
  }

  /// Alguma faixa contém ([node], [offset]).
  bool contains(int node, int offset) => firstContaining(node, offset) >= 0;
}
