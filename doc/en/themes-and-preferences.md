[Português](../pt-BR/themes-and-preferences.md)

# Themes and preferences

Two objects shape the look of the book: `ReaderPreferences` (colors and text settings, on top of the book's own CSS) and `GalleyLayout` (mode, margins, fallback fonts). Both are immutable; assign a new one to `controller.preferences` or `controller.layout` and the change applies while keeping the position.

## Theme

`ReaderTheme` holds ARGB colors (`0xAARRGGBB`) for the page background, the text and the links:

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

A change that only touches the theme does not repaginate: the pages are repainted with the new colors. The search-result and spoken-sentence colors are derived from the theme; `searchHighlight` and `speechHighlight` override them.

## Preferences

Each field is optional: `null` keeps the book's value, and `ReaderPreferences.none` shows the book as published. A value comes wrapped in a `Preference` with a `PreferencePolicy`:

- `adjust` (the default): adjusts the book's value, generally only in running text;
- `force`: replaces the book's value everywhere;
- `publisher`: keeps the book's value.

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

`copyWith` changes some fields; `clear` sends fields back to the book's value:

<!-- snippet: themes_and_preferences.dart#clear -->
```dart
controller.preferences = controller.preferences.copyWith(
  clear: {ReaderPreferenceField.fontSize},
);
```

Non-finite numbers and a font size or line height of 0 or less are dropped with a `reader.invalidPreference` diagnostic.

## Units

| Field | `adjust` | `force` |
|---|---|---|
| `fontSize` | factor over the book's size | size of running text in logical pixels |
| `lineHeight` | factor over the book's line height | line height without unit (× font size) |
| `paragraphSpacing`, `textIndent`, `wordSpacing`, `letterSpacing` | em | em |

The em fields are relative to the font size. To offer a spacing in pixels, divide by the font size:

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

## App fonts

Galley measures and paints text with Flutter's text engine, so any font family the app registers (fonts in `pubspec.yaml`, `FontLoader`, a font package) works by name:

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

- `fontFamily`: the font family chosen by the user; with `preserveHeadingFonts`, headings keep the book's font.
- `genericFamilies`: what the book's generic families (`serif`, `sans-serif`, `monospace`...) map to.
- `GalleyLayout.fallbackFamilies`: appended to every font list, for scripts the other fonts do not cover.

Fonts embedded in the EPUB are loaded by Galley itself.

## Layout

`GalleyLayout` holds the reading mode (see [Reading](reading.md)), the page `margins` (`PageInsets`, in logical pixels), the `spreadGap` between the two pages of a spread, and `fallbackFamilies`. `copyWith` derives a variant:

<!-- snippet: themes_and_preferences.dart#layout -->
```dart
controller.layout = controller.layout.copyWith(
  margins: const PageInsets(top: 32, right: 20, bottom: 32, left: 20),
);
```

The margins and padding the book gives its `body` (or any block) add to these: with 20 px here and `body { margin: 0 5% }` in the book, the text starts 20 px plus 5% of the page area from the edge. Text stays inside both; only a table whose words do not fit extends over the margins of the book, up to the margins set here, and only where it covers nothing (no float, list marker, border or background around it). The margins of an `@page` rule do not add: each side uses the larger of the two, and the book's counts for at most 12.5% of the page.
