// Preenchimento de moldes `{{chave}}`, comum às docs e à landing.

/// [template] com cada `{{chave}}` trocada pelo valor de [values], numa
/// passada só (o conteúdo inserido não é reprocessado).
///
/// Marcador sem valor → [StateError] com [name] (o arquivo do molde) na
/// mensagem.
String fillTemplate(
  String template,
  Map<String, String> values, {
  required String name,
}) => template.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) {
  final value = values[m[1]];
  if (value == null) {
    throw StateError('$name: marcador sem valor: ${m[0]}');
  }
  return value;
});
