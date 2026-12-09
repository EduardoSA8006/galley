/// Igualdade e hash profundos de listas e mapas: elementos comparados por `==`,
/// descendo em listas e mapas aninhados. Servem aos modelos imutáveis, cujos
/// campos de coleção não têm `==` por conteúdo.
library;

/// Se [a] e [b] têm os mesmos elementos, na mesma ordem.
bool deepListEquals(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_equals(a[i], b[i])) return false;
  }
  return true;
}

/// Se [a] e [b] têm as mesmas chaves, com valores iguais.
bool deepMapEquals(Map<Object?, Object?> a, Map<Object?, Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || !_equals(entry.value, b[entry.key])) {
      return false;
    }
  }
  return true;
}

/// Hash de [l] coerente com [deepListEquals].
int deepListHash(List<Object?> l) => Object.hashAll(l.map(_hash));

/// Hash de [m] coerente com [deepMapEquals]; não depende da ordem das chaves.
int deepMapHash(Map<Object?, Object?> m) {
  var sum = 0;
  for (final entry in m.entries) {
    sum = (sum + Object.hash(entry.key, _hash(entry.value))) & 0x3fffffff;
  }
  return Object.hash(m.length, sum);
}

bool _equals(Object? a, Object? b) {
  if (a is List && b is List) return deepListEquals(a, b);
  if (a is Map && b is Map) return deepMapEquals(a, b);
  return a == b;
}

int _hash(Object? o) => switch (o) {
  List() => deepListHash(o),
  Map() => deepMapHash(o),
  _ => o.hashCode,
};
