import 'package:meta/meta.dart';

/// How a reader preference is applied against the book's own styling.
enum PreferencePolicy {
  /// The preference has no effect; the book's own value applies.
  publisher,

  /// The default. The preference adjusts the book's value, generally only in
  /// running text.
  adjust,

  /// The preference replaces the book's value everywhere.
  force,
}

/// A value chosen by the reader, together with its [policy].
@immutable
final class Preference<T> {
  /// Creates a preference.
  const Preference(this.value, {this.policy = PreferencePolicy.adjust});

  /// The value; its meaning depends on the preference and on the [policy].
  final T value;

  /// How the value is applied.
  final PreferencePolicy policy;

  @override
  bool operator ==(Object other) =>
      other is Preference<T> && other.value == value && other.policy == policy;

  @override
  int get hashCode => Object.hash(value, policy);

  @override
  String toString() => 'Preference($value, $policy)';
}

/// Reader theme: ARGB colors (`0xAARRGGBB`) for background, text and links.
@immutable
final class ReaderTheme {
  /// Creates a theme.
  const ReaderTheme({
    required this.background,
    required this.text,
    required this.link,
    this.searchHighlight,
    this.speechHighlight,
  });

  /// Page background color.
  final int background;

  /// Text color.
  final int text;

  /// Link color.
  final int link;

  /// ARGB color of the current search result; `null` derives it from the
  /// theme.
  final int? searchHighlight;

  /// ARGB color of the sentence being spoken; `null` derives it from the
  /// theme.
  final int? speechHighlight;

  @override
  bool operator ==(Object other) =>
      other is ReaderTheme &&
      other.background == background &&
      other.text == text &&
      other.link == link &&
      other.searchHighlight == searchHighlight &&
      other.speechHighlight == speechHighlight;

  @override
  int get hashCode =>
      Object.hash(background, text, link, searchHighlight, speechHighlight);
}

/// Text alignment chosen by the reader.
enum ReaderTextAlign {
  /// Start of the line.
  start,

  /// End of the line.
  end,

  /// Left.
  left,

  /// Right.
  right,

  /// Centered.
  center,

  /// Justified.
  justify,
}

/// Fields of [ReaderPreferences] that `copyWith(clear: ...)` can clear.
enum ReaderPreferenceField {
  /// [ReaderPreferences.fontFamily].
  fontFamily,

  /// [ReaderPreferences.fontSize].
  fontSize,

  /// [ReaderPreferences.lineHeight].
  lineHeight,

  /// [ReaderPreferences.paragraphSpacing].
  paragraphSpacing,

  /// [ReaderPreferences.textIndent].
  textIndent,

  /// [ReaderPreferences.textAlign].
  textAlign,

  /// [ReaderPreferences.hyphenation].
  hyphenation,

  /// [ReaderPreferences.wordSpacing].
  wordSpacing,

  /// [ReaderPreferences.letterSpacing].
  letterSpacing,

  /// [ReaderPreferences.theme].
  theme,
}

/// The reader's text and theme preferences.
///
/// Each preference is optional: `null` means the book's own value applies, so
/// with none set ([none]) the result is identical to the book. Non-finite
/// numbers (NaN, infinities) and a font size or line height <= 0 are
/// ignored, and other numeric values are clamped to ±1e9.
@immutable
final class ReaderPreferences {
  /// Creates a set of preferences.
  const ReaderPreferences({
    this.fontFamily,
    this.preserveHeadingFonts = false,
    this.fontSize,
    this.lineHeight,
    this.paragraphSpacing,
    this.textIndent,
    this.textAlign,
    this.hyphenation,
    this.wordSpacing,
    this.letterSpacing,
    this.theme,
    this.genericFamilies = const {},
  });

  /// No preferences: the book's own styling applies.
  static const ReaderPreferences none = ReaderPreferences();

  /// Font family, by a name already registered with Flutter.
  final Preference<String>? fontFamily;

  /// Whether headings keep the book's font when [fontFamily] applies.
  final bool preserveHeadingFonts;

  /// Font size: a scale factor when adjusting, and the running-text size in
  /// logical pixels when forcing.
  final Preference<double>? fontSize;

  /// Line spacing: a multiplier when adjusting, and a unitless line height
  /// when forcing.
  final Preference<double>? lineHeight;

  /// Spacing between paragraphs, in em.
  final Preference<double>? paragraphSpacing;

  /// First-line indent, in em.
  final Preference<double>? textIndent;

  /// Text alignment.
  final Preference<ReaderTextAlign>? textAlign;

  /// Whether hyphenation is on or off. A word wider than its line is still
  /// split at a syllable, with a hyphen, when this is off.
  final Preference<bool>? hyphenation;

  /// Extra space between words, in em.
  final Preference<double>? wordSpacing;

  /// Extra space between letters, in em.
  final Preference<double>? letterSpacing;

  /// Color theme.
  final Preference<ReaderTheme>? theme;

  /// Mapping from generic families (`serif`, `monospace`...) to families
  /// registered in the app.
  final Map<String, String> genericFamilies;

  /// A copy with the given fields replaced.
  ///
  /// The fields in [clear] go back to `null` (the book's value applies); a
  /// field in [clear] wins over a new value for the same field.
  ReaderPreferences copyWith({
    Preference<String>? fontFamily,
    bool? preserveHeadingFonts,
    Preference<double>? fontSize,
    Preference<double>? lineHeight,
    Preference<double>? paragraphSpacing,
    Preference<double>? textIndent,
    Preference<ReaderTextAlign>? textAlign,
    Preference<bool>? hyphenation,
    Preference<double>? wordSpacing,
    Preference<double>? letterSpacing,
    Preference<ReaderTheme>? theme,
    Map<String, String>? genericFamilies,
    Set<ReaderPreferenceField> clear = const {},
  }) {
    bool c(ReaderPreferenceField f) => clear.contains(f);
    return ReaderPreferences(
      fontFamily: c(ReaderPreferenceField.fontFamily)
          ? null
          : fontFamily ?? this.fontFamily,
      preserveHeadingFonts: preserveHeadingFonts ?? this.preserveHeadingFonts,
      fontSize: c(ReaderPreferenceField.fontSize)
          ? null
          : fontSize ?? this.fontSize,
      lineHeight: c(ReaderPreferenceField.lineHeight)
          ? null
          : lineHeight ?? this.lineHeight,
      paragraphSpacing: c(ReaderPreferenceField.paragraphSpacing)
          ? null
          : paragraphSpacing ?? this.paragraphSpacing,
      textIndent: c(ReaderPreferenceField.textIndent)
          ? null
          : textIndent ?? this.textIndent,
      textAlign: c(ReaderPreferenceField.textAlign)
          ? null
          : textAlign ?? this.textAlign,
      hyphenation: c(ReaderPreferenceField.hyphenation)
          ? null
          : hyphenation ?? this.hyphenation,
      wordSpacing: c(ReaderPreferenceField.wordSpacing)
          ? null
          : wordSpacing ?? this.wordSpacing,
      letterSpacing: c(ReaderPreferenceField.letterSpacing)
          ? null
          : letterSpacing ?? this.letterSpacing,
      theme: c(ReaderPreferenceField.theme) ? null : theme ?? this.theme,
      genericFamilies: genericFamilies ?? this.genericFamilies,
    );
  }

  /// Whether [theme] is the only difference from [other], so only colors
  /// change and the layout does not need to be redone.
  bool onlyColorsDiffer(ReaderPreferences other) =>
      theme != other.theme &&
      copyWith(clear: {ReaderPreferenceField.theme}) ==
          other.copyWith(clear: {ReaderPreferenceField.theme});

  @override
  bool operator ==(Object other) =>
      other is ReaderPreferences &&
      other.fontFamily == fontFamily &&
      other.preserveHeadingFonts == preserveHeadingFonts &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.paragraphSpacing == paragraphSpacing &&
      other.textIndent == textIndent &&
      other.textAlign == textAlign &&
      other.hyphenation == hyphenation &&
      other.wordSpacing == wordSpacing &&
      other.letterSpacing == letterSpacing &&
      other.theme == theme &&
      _mapEquals(other.genericFamilies, genericFamilies);

  @override
  int get hashCode => Object.hash(
    fontFamily,
    preserveHeadingFonts,
    fontSize,
    lineHeight,
    paragraphSpacing,
    textIndent,
    textAlign,
    hyphenation,
    wordSpacing,
    letterSpacing,
    theme,
    // Independe da ordem de inserção: soma dos hashes das entradas.
    genericFamilies.entries.fold<int>(
      0,
      (h, e) => h + Object.hash(e.key, e.value),
    ),
  );
}

bool _mapEquals(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
  }
  return true;
}
