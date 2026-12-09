// Âncoras dos títulos iguais às do GitHub, para que `guia.md#título`
// funcione no GitHub e no site.

/// Tudo o que não é letra, marca, dígito decimal, `_` (pontuação conectora),
/// espaço ou `-`: o GitHub tira antes de trocar espaço por hífen.
final RegExp _notSlug = RegExp(r'[^\p{L}\p{M}\p{Nd}\p{Pc} \-]', unicode: true);

/// Âncora que o GitHub dá ao título de texto [headingText] (o texto já
/// renderizado: código sem crases, texto do link).
///
/// Minúsculas; tira o que não é letra, dígito, espaço, `-` ou `_` (letras
/// Unicode ficam); espaço vira `-`. [seen] guarda as âncoras já dadas no
/// documento: um repetido ganha `-1`, `-2`… (sem colidir com uma já dada).
String githubSlug(String headingText, Map<String, int> seen) {
  final base = headingText
      .toLowerCase()
      .replaceAll(_notSlug, '')
      .replaceAll(' ', '-');
  var slug = base;
  if (seen.containsKey(base)) {
    var n = seen[base]!;
    do {
      n++;
      slug = '$base-$n';
    } while (seen.containsKey(slug));
    seen[base] = n;
  }
  seen[slug] = 0;
  return slug;
}
