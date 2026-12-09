import 'package:galley/galley.dart';

// #docregion theme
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
// #enddocregion theme

GalleyController createController() {
  // #docregion preferences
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
  // #enddocregion preferences
  return controller;
}

void resetFontSize(GalleyController controller) {
  // #docregion clear
  controller.preferences = controller.preferences.copyWith(
    clear: {ReaderPreferenceField.fontSize},
  );
  // #enddocregion clear
}

// #docregion units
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
// #enddocregion units

GalleyController withAppFonts() {
  // #docregion fonts
  final controller = GalleyController(
    preferences: const ReaderPreferences(
      fontFamily: Preference('Literata'),
      preserveHeadingFonts: true,
      genericFamilies: {'serif': 'Literata', 'sans-serif': 'Inter'},
    ),
    layout: const GalleyLayout(fallbackFamilies: ['Noto Sans JP']),
  );
  // #enddocregion fonts
  return controller;
}

void widerMargins(GalleyController controller) {
  // #docregion layout
  controller.layout = controller.layout.copyWith(
    margins: const PageInsets(top: 32, right: 20, bottom: 32, left: 20),
  );
  // #enddocregion layout
}
