// Ordem das rodadas (spec §9.2, C1): quadrado latino equilibrado (desenho de
// Williams), repetido em ciclo. Nenhum leitor fica numa posição fixa nem com
// o mesmo vizinho.

/// Ciclo de Williams para [readers] (na ordem fixa do cenário).
///
/// Primeira linha pelos índices `0, 1, k−1, 2, k−2, …`; linha *i* = primeira
/// linha + *i* (mod *k*). Com *k* par, o ciclo são essas *k* linhas (cada
/// leitor uma vez em cada posição; cada par ordenado de vizinhos uma vez).
/// Com *k* ímpar, as *k* linhas seguidas das *k* linhas espelhadas, na mesma
/// ordem (2*k* linhas; cada posição e cada par duas vezes).
List<List<String>> williamsCycle(List<String> readers) {
  final k = readers.length;
  if (k == 0) throw ArgumentError.value(readers, 'readers', 'lista vazia');
  final first = <int>[0];
  for (var j = 1; first.length < k; j++) {
    first.add(j);
    if (first.length < k) first.add(k - j);
  }
  final rows = [
    for (var i = 0; i < k; i++) [for (final j in first) readers[(j + i) % k]],
  ];
  if (k.isEven) return rows;
  return [...rows, for (final r in rows) r.reversed.toList()];
}

/// Ordem da rodada [round] (a partir de 1): a linha `(round − 1) mod L` do
/// [williamsCycle].
List<String> roundOrder(List<String> readers, int round) {
  if (round < 1) throw ArgumentError.value(round, 'round', 'começa em 1');
  final cycle = williamsCycle(readers);
  return cycle[(round - 1) % cycle.length];
}
