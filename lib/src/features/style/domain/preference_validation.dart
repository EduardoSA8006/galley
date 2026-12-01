import '../../../core/diagnostics/diagnostic.dart';
import '../../../core/diagnostics/diagnostic_codes.dart';
import '../../../core/diagnostics/diagnostic_sink.dart';
import 'reader_preferences.dart';

/// Valida [p]: valor `double` não finito, e `fontSize`/`lineHeight` ≤ 0,
/// viram `null` (vale a editora), com um `reader.invalidPreference` por
/// campo descartado.
ReaderPreferences sanitizePreferences(
  ReaderPreferences p,
  DiagnosticSink sink,
) {
  final clear = <ReaderPreferenceField>{};

  void check(
    ReaderPreferenceField field,
    Preference<double>? pref, {
    bool positive = false,
  }) {
    if (pref == null) return;
    final v = pref.value;
    if (!v.isFinite || (positive && v <= 0)) {
      clear.add(field);
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: DiagnosticCodes.readerInvalidPreference,
          message: 'Preferência ${field.name} ignorada: valor inválido ($v).',
        ),
      );
    }
  }

  check(ReaderPreferenceField.fontSize, p.fontSize, positive: true);
  check(ReaderPreferenceField.lineHeight, p.lineHeight, positive: true);
  check(ReaderPreferenceField.paragraphSpacing, p.paragraphSpacing);
  check(ReaderPreferenceField.textIndent, p.textIndent);
  check(ReaderPreferenceField.wordSpacing, p.wordSpacing);
  check(ReaderPreferenceField.letterSpacing, p.letterSpacing);

  return clear.isEmpty ? p : p.copyWith(clear: clear);
}
