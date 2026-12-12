// Leitura dos blocos de código do HTML gerado (pacote `markdown` e landing),
// comum ao realce (`highlight.dart`) e à moldura (`code_frame.dart`).

/// `<pre …><code …>código</code></pre>` como o pacote `markdown` e a landing
/// o escrevem: grupos 1 = atributos do `<pre>`, 2 = do `<code>`, 3 = código
/// (escapado).
final RegExp codeBlockPattern = RegExp(
  r'<pre((?:\s[^>]*)?)><code((?:\s[^>]*)?)>([\s\S]*?)</code></pre>',
);

final RegExp _languageClass = RegExp(r'\bclass="[^"]*\blanguage-([^\s"]+)');
final RegExp _metadata = RegExp(r'\sdata-metadata="([^"]*)"');
final RegExp _title = RegExp(r'\btitle="([^"]*)"');

/// A linguagem da cerca nos atributos do `<code>` (`class="language-x"`),
/// ou `''` sem linguagem.
String languageOf(String codeAttributes) =>
    _languageClass.firstMatch(codeAttributes)?[1] ?? '';

/// O `title="…"` da info string da cerca (`data-metadata` do `<pre>`), cru.
String? fenceTitleOf(String preAttributes) {
  final metadata = _metadata.firstMatch(preAttributes)?[1];
  return metadata == null
      ? null
      : _title.firstMatch(decodeHtmlEntities(metadata))?[1];
}

/// Os atributos do `<pre>` sem o `data-metadata` da cerca.
String withoutFenceMetadata(String preAttributes) =>
    preAttributes.replaceFirst(_metadata, '');

/// Desfaz o escape de HTML do pacote `markdown` e da landing (`&lt;`,
/// `&amp;`, `&quot;`, `&#39;`, numéricas…), numa passada só.
String decodeHtmlEntities(String text) => text.replaceAllMapped(
  RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);'),
  (m) {
    final entity = m[1]!;
    if (entity.startsWith('#')) {
      final code = entity[1] == 'x' || entity[1] == 'X'
          ? int.tryParse(entity.substring(2), radix: 16)
          : int.tryParse(entity.substring(1));
      return code == null || code > 0x10FFFF
          ? m[0]!
          : String.fromCharCode(code);
    }
    return const {
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
        }[entity] ??
        m[0]!;
  },
);
