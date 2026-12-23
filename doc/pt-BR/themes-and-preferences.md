[English](../en/themes-and-preferences.md)

# Temas e preferências

Dois objetos definem a aparência do livro: `ReaderPreferences` (cores e ajustes de texto, por cima do CSS do próprio livro) e `GalleyLayout` (modo, margens, fontes de reserva). Os dois são imutáveis; atribua um novo a `controller.preferences` ou `controller.layout` e a mudança entra mantendo a posição.

## Tema

O `ReaderTheme` guarda cores ARGB (`0xAARRGGBB`) para o fundo da página, o texto e os links:

<!-- snippet: themes_and_preferences.dart#theme -->
```dart
const sepia = ReaderTheme(
  background: 0xFFF4ECD8,
  text: 0xFF5B4636,
  link: 0xFF8B4513,
);

void useSepia(GalleyController controller) {
  controller.preferences = controller.preferences.copyWith(
    theme: const Preference(sepia),
  );
}
```

Uma mudança só de tema não repagina: as páginas são repintadas com as cores novas. As cores do resultado de busca e da frase falada derivam do tema; `searchHighlight` e `speechHighlight` as substituem.

## Preferências

Todo campo é opcional: `null` mantém o valor do livro, e `ReaderPreferences.none` mostra o livro como foi publicado. O valor vem dentro de uma `Preference`, com uma `PreferencePolicy`:

- `adjust` (o padrão): ajusta o valor do livro, em geral só no texto corrido;
- `force`: substitui o valor do livro em todo lugar;
- `publisher`: mantém o valor do livro.

<!-- snippet: themes_and_preferences.dart#preferences -->
```dart
final controller = GalleyController(
  preferences: const ReaderPreferences(
    fontSize: Preference(1.2),
    lineHeight: Preference(1.4),
    hyphenation: Preference(true),
    textAlign: Preference(
      ReaderTextAlign.justify,
      policy: PreferencePolicy.force,
    ),
  ),
);
```

`copyWith` troca alguns campos; `clear` devolve campos ao valor do livro:

<!-- snippet: themes_and_preferences.dart#clear -->
```dart
controller.preferences = controller.preferences.copyWith(
  clear: {ReaderPreferenceField.fontSize},
);
```

Números não finitos e tamanho de fonte ou altura de linha menor ou igual a 0 são descartados, com o diagnóstico `reader.invalidPreference`.

## Unidades

| Campo | `adjust` | `force` |
|---|---|---|
| `fontSize` | fator sobre o tamanho do livro | tamanho do texto corrido em pixels lógicos |
| `lineHeight` | fator sobre a altura de linha do livro | altura de linha sem unidade (× tamanho da fonte) |
| `paragraphSpacing`, `textIndent`, `wordSpacing`, `letterSpacing` | em | em |

Os campos medidos em em são relativos ao tamanho da fonte. Para oferecer um espaçamento em pixels, divida pelo tamanho da fonte:

<!-- snippet: themes_and_preferences.dart#units -->
```dart
ReaderPreferences fromPixels({
  required double fontSizePx,
  required double paragraphSpacingPx,
}) {
  return ReaderPreferences(
    fontSize: Preference(fontSizePx, policy: PreferencePolicy.force),
    paragraphSpacing: Preference(
      paragraphSpacingPx / fontSizePx,
      policy: PreferencePolicy.force,
    ),
  );
}
```

## Fontes do app

O Galley mede e pinta o texto com o motor de texto do Flutter, então qualquer família de fonte que o app registre (fontes do `pubspec.yaml`, `FontLoader`, um pacote de fontes) funciona pelo nome:

<!-- snippet: themes_and_preferences.dart#fonts -->
```dart
final controller = GalleyController(
  preferences: const ReaderPreferences(
    fontFamily: Preference('Literata'),
    preserveHeadingFonts: true,
    genericFamilies: {'serif': 'Literata', 'sans-serif': 'Inter'},
  ),
  layout: const GalleyLayout(fallbackFamilies: ['Noto Sans JP']),
);
```

- `fontFamily`: a família de fonte escolhida pelo usuário; com `preserveHeadingFonts`, os títulos mantêm a fonte do livro.
- `genericFamilies`: para onde vão as famílias genéricas do livro (`serif`, `sans-serif`, `monospace`...).
- `GalleyLayout.fallbackFamilies`: entram no fim de toda lista de fontes, para escritas que as outras fontes não cobrem.

As fontes embutidas no EPUB o próprio Galley carrega.

## Layout

O `GalleyLayout` guarda o modo de leitura (veja [Leitura](reading.md)), as margens da página (`margins`, um `PageInsets` em pixels lógicos), o espaço entre as duas páginas lado a lado (`spreadGap`) e as `fallbackFamilies`. O `copyWith` deriva uma variante:

<!-- snippet: themes_and_preferences.dart#layout -->
```dart
controller.layout = controller.layout.copyWith(
  margins: const PageInsets(top: 32, right: 20, bottom: 32, left: 20),
);
```

As margens e o padding que o livro dá ao `body` (ou a qualquer bloco) somam com estas: com 20 px aqui e `body { margin: 0 5% }` no livro, o texto começa a 20 px mais 5% da área da página da borda. O texto fica dentro das duas; só uma tabela cujas palavras não cabem avança sobre as margens do livro, até as definidas aqui, e só onde não cobre nada (sem float, marcador de lista, borda ou fundo em volta). As margens de uma regra `@page` não somam: em cada lado vale a maior das duas, e a do livro conta no máximo 12,5% da página.
