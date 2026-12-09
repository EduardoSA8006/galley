import 'package:meta/meta.dart';

/// Severity of a [Diagnostic].
enum DiagnosticSeverity {
  /// Information with no impact on reading.
  info,

  /// Recoverable problem; the content remains usable.
  warning,

  /// Problem that degrades or blocks part of the content.
  error,
}

/// A recoverable problem found while processing an EPUB.
@immutable
final class Diagnostic {
  /// Creates a diagnostic.
  const Diagnostic({
    required this.severity,
    required this.code,
    required this.message,
    this.location,
  });

  /// Severity of the problem.
  final DiagnosticSeverity severity;

  /// Stable code (see `DiagnosticCodes`).
  final String code;

  /// Human-readable description.
  final String message;

  /// Where it happened (a path inside the EPUB, optionally with detail);
  /// `null` when there is no specific location.
  final String? location;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Diagnostic &&
          other.severity == severity &&
          other.code == code &&
          other.message == message &&
          other.location == location;

  @override
  int get hashCode => Object.hash(severity, code, message, location);

  @override
  String toString() =>
      'Diagnostic(${severity.name}, $code, $message'
      '${location == null ? '' : ', $location'})';
}
