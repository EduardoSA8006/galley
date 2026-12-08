import 'package:meta/meta.dart';

/// Um `dc:subject`.
@immutable
final class EpubSubject {
  /// Cria um assunto.
  const EpubSubject({required this.label, this.authority, this.code});

  /// Texto do assunto.
  final String label;

  /// Autoridade (BISAC, THEMA, LCSH…), do refinamento `authority` ou de
  /// `opf:authority`.
  final String? authority;

  /// Código, do refinamento `term`.
  final String? code;

  @override
  bool operator ==(Object other) =>
      other is EpubSubject &&
      other.label == label &&
      other.authority == authority &&
      other.code == code;

  @override
  int get hashCode => Object.hash(label, authority, code);

  @override
  String toString() =>
      'EpubSubject(label: $label, authority: $authority, code: $code)';
}
