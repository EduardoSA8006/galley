import '../../../../core/collections/shared_items.dart';

/// Os papéis em [raw] normalizados: minúsculos e com trim, sem vazios nem
/// repetidos.
List<String> normalizeRoles(Iterable<String> raw) {
  final seen = <String>{};
  for (final r in raw) {
    final role = r.trim().toLowerCase();
    if (role.isNotEmpty) seen.add(role);
  }
  return seen.toList();
}

/// Papéis vindos de refinamentos, comuns a todos os elementos de mesmo `id`.
final class SharedRoles {
  /// Guarda e normaliza [raw] uma vez.
  SharedRoles(List<String> raw)
    : _raw = SharedItems(raw),
      _normalized = SharedItems(normalizeRoles(raw));

  final SharedItems<String> _raw;
  final SharedItems<String> _normalized;

  /// Os papéis como escritos, com [own] (o do próprio elemento) no fim.
  List<String> rawWith(String? own) =>
      own == null ? _raw.list : _raw.listWith(own);

  /// Os papéis normalizados de [rawWith].
  List<String> normalizedWith(String? own) {
    final role = own?.trim().toLowerCase() ?? '';
    return role.isEmpty || _normalized.contains(role)
        ? _normalized.list
        : _normalized.listWith(role);
  }
}
