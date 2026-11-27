/// `Diagnostic.location` que aponta um nó do documento: o caminho no EPUB
/// mais `#node=<índice na DocumentTree>` (ex.: `OEBPS/ch1.xhtml#node=42`).
///
/// O `layout.oversizedContent` diz assim qual caixa foi cortada (o
/// verificador de conservação aceita só as faltas dela e da subárvore).
library;

const String _marker = '#node=';

/// `location` de [node] no documento [path].
String nodeLocation(String path, int node) => '$path$_marker$node';

/// O nó de uma `location` feita por [nodeLocation], ou `null` sem nó.
int? nodeOfLocation(String? location) {
  if (location == null) return null;
  final i = location.lastIndexOf(_marker);
  if (i < 0) return null;
  return int.tryParse(location.substring(i + _marker.length));
}
