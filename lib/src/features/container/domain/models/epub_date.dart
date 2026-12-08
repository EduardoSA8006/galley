import 'package:meta/meta.dart';

import '../json/metadata_json.dart';
import '../metadata/w3cdtf.dart';

/// Precisão de uma data de publicação declarada no OPF (W3CDTF).
enum EpubDatePrecision {
  /// Só o ano (`2001`).
  year,

  /// Ano e mês (`2001-05`).
  month,

  /// Ano, mês e dia (`2001-05-03`).
  day,

  /// Data e hora (`2001-05-03T10:20:30Z`).
  dateTime,
}

/// Um `dc:date` (ou `dcterms:modified`).
@immutable
final class EpubDate {
  /// Cria uma data; [value] e [precision] saem de [raw].
  EpubDate({required this.raw, String? event})
    : event = event?.trim(),
      _parsed = parseW3cdtf(raw);

  /// Texto como escrito.
  final String raw;

  /// `opf:event` (EPUB 2): publication, creation, modification…
  final String? event;

  final W3cdtf? _parsed;

  /// Instante em UTC; `null` se a data é inválida ou sentinela do Calibre.
  DateTime? get value => _parsed?.value;

  /// Precisão declarada; `null` quando [value] é `null`.
  EpubDatePrecision? get precision => _parsed?.precision;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubDate.fromJson(Map<String, Object?> json) => decodeDate(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
  Map<String, Object?> toJson() => encodeDate(this);

  @override
  bool operator ==(Object other) =>
      other is EpubDate && other.raw == raw && other.event == event;

  @override
  int get hashCode => Object.hash(raw, event);

  @override
  String toString() => 'EpubDate(raw: $raw, event: $event)';
}
