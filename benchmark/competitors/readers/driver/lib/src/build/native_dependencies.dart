/// Versões de dependências nativas (Maven) resolvidas pelo Gradle.
///
/// Lê a saída de `./gradlew :app:dependencies --configuration
/// releaseRuntimeClasspath` (árvore com `+---`/`\---`) e devolve, para cada
/// grupo pedido:
/// - a versão, em texto, quando todos os módulos do grupo resolvem para ela;
/// - um mapa `módulo → versão` quando os módulos divergem;
/// - `null` quando o grupo não aparece.
///
/// A versão resolvida é a da direita da seta (`1.0 -> 1.2`). Linhas de
/// restrição `(c)`, não resolvidas `(n)` e `FAILED` são ignoradas.
Map<String, Object?> parseNativeDependencies(
  String gradleOutput,
  List<String> groups,
) {
  final modules = {for (final g in groups) g: <String, String>{}};
  for (final raw in gradleOutput.split('\n')) {
    final m = _line.firstMatch(raw.trimRight());
    if (m == null) continue;
    final found = modules[m.group(1)];
    if (found == null) continue;
    final version = m.group(4) ?? m.group(3);
    if (version == null) continue;
    found[m.group(2)!] = version;
  }
  return {
    for (final MapEntry(key: group, value: found) in modules.entries)
      group: switch (found.values.toSet()) {
        final vs when vs.isEmpty => null,
        final vs when vs.length == 1 => vs.single,
        _ => Map.fromEntries(
          found.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
        ),
      },
  };
}

/// `grupo:módulo[:pedida][ -> resolvida][ (*)]` numa linha da árvore; o fim
/// sem sufixo ou só com `(*)` exclui `(c)`, `(n)` e `FAILED`.
final RegExp _line = RegExp(
  r'[+\\]--- ([^\s:]+):([^\s:]+)(?::([^\s:]+))?(?: -> ([^\s]+))?(?: \(\*\))?$',
);
