import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';

/// Tipo de um título (`title-type`).
enum EpubTitleType {
  /// Título principal.
  main,

  /// Subtítulo.
  subtitle,

  /// Título curto.
  short,

  /// Nome da coleção (EPUB 3.0 antigo).
  collection,

  /// Edição.
  edition,

  /// Título expandido.
  expanded,

  /// Sem tipo, ou tipo desconhecido.
  unspecified,
}

/// Grafia alternativa de um texto em outro sistema de escrita
/// (`alternate-script`).
@immutable
final class EpubAlternateScript {
  /// Cria uma grafia alternativa.
  const EpubAlternateScript({required this.text, this.lang});

  /// O texto na outra escrita.
  final String text;

  /// `xml:lang` da grafia.
  final String? lang;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubAlternateScript.fromJson(Map<String, Object?> json) =>
      decodeAlternateScript(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
  Map<String, Object?> toJson() => encodeAlternateScript(this);

  @override
  bool operator ==(Object other) =>
      other is EpubAlternateScript && other.text == text && other.lang == lang;

  @override
  int get hashCode => Object.hash(text, lang);

  @override
  String toString() => 'EpubAlternateScript(text: $text, lang: $lang)';
}

/// Um `dc:title` com seus refinamentos.
@immutable
final class EpubTitle {
  /// Cria um título; [type] é deduzido de [rawType].
  EpubTitle({
    required this.text,
    this.rawType,
    this.fileAs,
    this.displaySeq,
    this.lang,
    List<EpubAlternateScript> alternateScripts = const [],
  }) : alternateScripts = List.unmodifiable(alternateScripts),
       type = _typeOf(rawType);

  /// Texto do título.
  final String text;

  /// `title-type` como escrito.
  final String? rawType;

  /// Tipo deduzido de [rawType] (com trim e sem caixa); desconhecido vira
  /// [EpubTitleType.unspecified].
  final EpubTitleType type;

  /// `file-as`: forma de ordenação.
  final String? fileAs;

  /// `display-seq`.
  final int? displaySeq;

  /// `xml:lang` do elemento.
  final String? lang;

  /// Grafias em outros sistemas de escrita.
  final List<EpubAlternateScript> alternateScripts;

  static EpubTitleType _typeOf(String? raw) {
    if (raw == null) return EpubTitleType.unspecified;
    final key = raw.trim().toLowerCase();
    for (final t in EpubTitleType.values) {
      if (t != EpubTitleType.unspecified && t.name == key) return t;
    }
    return EpubTitleType.unspecified;
  }

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubTitle.fromJson(Map<String, Object?> json) => decodeTitle(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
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
