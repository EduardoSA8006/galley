/// Os papéis em [raw] normalizados: minúsculos e com trim, sem vazios nem
/// repetidos.
Set<String> normalizeRoles(List<String> raw) {
  final seen = <String>{};
  for (final r in raw) {
    final role = _normalize(r);
    if (role.isNotEmpty) seen.add(role);
  }
  return seen;
}

String _normalize(String role) => role.trim().toLowerCase();

/// Papéis vindos de refinamentos, comuns a todos os elementos de mesmo `id`,
/// a que cada elemento pode somar o seu (`opf:role`).
///
/// Num livro forjado, milhares de elementos dividem milhares de papéis, e uma
/// lista para cada um custaria o produto dos dois: as listas só são montadas
/// quando alguém as pede, e as perguntas respondem sem elas.
///
/// As listas são sempre as do SDK, nunca uma vista própria: só por existir no
/// programa, outro tipo de lista impedia o AOT de fixar o tipo nos modelos, e
/// a ida e volta do JSON dos metadados custava +1,2% em qualquer livro.
final class SharedRoles {
  /// Guarda e normaliza [raw] uma vez.
  SharedRoles(List<String> raw)
    : _raw = List.unmodifiable(raw),
      _normalized = normalizeRoles(raw);

  final List<String> _raw;
  final Set<String> _normalized;
  late final List<String> _normalizedList = List.unmodifiable(_normalized);

  /// Os papéis como escritos, com [own] (o do próprio elemento) no fim.
  List<String> rawWith(String? own) =>
      own == null ? _raw : List.unmodifiable([..._raw, own]);

  /// Os papéis normalizados de [rawWith].
  List<String> normalizedWith(String? own) {
    final role = own == null ? '' : _normalize(own);
    return role.isEmpty || _normalized.contains(role)
        ? _normalizedList
        : List.unmodifiable([..._normalizedList, role]);
  }

  /// Se [role] está em [normalizedWith], sem montar a lista.
  bool contains(String role, String? own) =>
      _normalized.contains(role) || (own != null && _normalize(own) == role);

  /// Se [normalizedWith] é vazia, sem montar a lista.
  bool isEmpty(String? own) =>
      _normalized.isEmpty && (own == null || _normalize(own).isEmpty);
}
