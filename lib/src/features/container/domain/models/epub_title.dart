import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';

/// The type of a title (`title-type`).
enum EpubTitleType {
  /// The main title.
  main,

  /// A subtitle.
  subtitle,

  /// A short title.
  short,

  /// A collection name (early EPUB 3.0).
  collection,

  /// An edition title.
  edition,

  /// An expanded title.
  expanded,

  /// No type, or an unknown type.
  unspecified,
}

/// An alternate rendering of a text in another writing system
/// (`alternate-script`).
@immutable
final class EpubAlternateScript {
  /// Creates an alternate script.
  const EpubAlternateScript({required this.text, this.lang});

  /// The text in the other script.
  final String text;

  /// The `xml:lang` of the alternate script.
  final String? lang;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubAlternateScript.fromJson(Map<String, Object?> json) =>
      decodeAlternateScript(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeAlternateScript(this);

  @override
  bool operator ==(Object other) =>
      other is EpubAlternateScript && other.text == text && other.lang == lang;

  @override
  int get hashCode => Object.hash(text, lang);

  @override
  String toString() => 'EpubAlternateScript(text: $text, lang: $lang)';
}

/// A `dc:title` entry with its refinements.
@immutable
final class EpubTitle {
  /// Creates a title; [type] is derived from [rawType].
  EpubTitle({
    required this.text,
    this.rawType,
    this.fileAs,
    this.displaySeq,
    this.lang,
    List<EpubAlternateScript> alternateScripts = const [],
  }) : alternateScripts = List.unmodifiable(alternateScripts),
       type = _typeOf(rawType);

  /// Like the default constructor, but without copying [alternateScripts],
  /// which elements with the same `id` share; it must be unmodifiable.
  @internal
  EpubTitle.shared({
    required this.text,
    this.rawType,
    this.fileAs,
    this.displaySeq,
    this.lang,
    required this.alternateScripts,
  }) : type = _typeOf(rawType);

  /// The title text.
  final String text;

  /// The `title-type` as written.
  final String? rawType;

  /// The type inferred from [rawType] (trimmed, case-insensitive); an unknown
  /// value becomes [EpubTitleType.unspecified].
  final EpubTitleType type;

  /// The `file-as` sort form.
  final String? fileAs;

  /// `display-seq`.
  final int? displaySeq;

  /// The element `xml:lang`.
  final String? lang;

  /// The renderings in other writing systems.
  final List<EpubAlternateScript> alternateScripts;

  static EpubTitleType _typeOf(String? raw) {
    if (raw == null) return EpubTitleType.unspecified;
    final key = raw.trim().toLowerCase();
    for (final t in EpubTitleType.values) {
      if (t != EpubTitleType.unspecified && t.name == key) return t;
    }
    return EpubTitleType.unspecified;
  }

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubTitle.fromJson(Map<String, Object?> json) => decodeTitle(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeTitle(this);

  @override
  bool operator ==(Object other) =>
      other is EpubTitle &&
      other.text == text &&
      other.rawType == rawType &&
      other.fileAs == fileAs &&
      other.displaySeq == displaySeq &&
      other.lang == lang &&
      deepListEquals(other.alternateScripts, alternateScripts);

  @override
  int get hashCode => Object.hash(
    text,
    rawType,
    fileAs,
    displaySeq,
    lang,
    deepListHash(alternateScripts),
  );

  @override
  String toString() =>
      'EpubTitle(text: $text, rawType: $rawType, fileAs: $fileAs, '
      'displaySeq: $displaySeq, lang: $lang, '
      'alternateScripts: $alternateScripts)';
}
