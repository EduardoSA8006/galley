import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/style/domain/preference_validation.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

const _claro = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF000000,
  link: 0xFF0000EE,
);
const _escuro = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFFFFFFF,
  link: 0xFF8888FF,
);

void main() {
  group('ReaderTheme: cores de destaque', () {
    test('o construtor sem elas continua valendo e deixa null', () {
      expect(_claro.searchHighlight, isNull);
      expect(_claro.speechHighlight, isNull);
    });

    test('mudar só uma delas muda == e hashCode', () {
      const base = ReaderTheme(background: 1, text: 2, link: 3);
      for (final o in const [
        ReaderTheme(
          background: 1,
          text: 2,
          link: 3,
          searchHighlight: 0x80FF0000,
        ),
        ReaderTheme(
          background: 1,
          text: 2,
          link: 3,
          speechHighlight: 0x80FF0000,
        ),
      ]) {
        expect(o, isNot(base));
        expect(o.hashCode, isNot(base.hashCode));
      }
    });
  });

  group('igualdade', () {
    test('mapas distintos de mesmo conteúdo são == e têm o mesmo hashCode', () {
      final a = ReaderPreferences(genericFamilies: {'serif': 'A', 'mono': 'B'});
      final b = ReaderPreferences(genericFamilies: {'mono': 'B', 'serif': 'A'});
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('conteúdo diferente não é ==', () {
      expect(
        const ReaderPreferences(fontSize: Preference(1.2)),
        isNot(const ReaderPreferences(fontSize: Preference(1.3))),
      );
      expect(
        ReaderPreferences(genericFamilies: {'serif': 'A'}),
        isNot(ReaderPreferences(genericFamilies: {'serif': 'B'})),
      );
      expect(
        ReaderPreferences(genericFamilies: {'serif': 'A'}),
        isNot(ReaderPreferences.none),
      );
    });
  });

  group('copyWith', () {
    const base = ReaderPreferences(
      fontSize: Preference(1.2),
      lineHeight: Preference(1.4),
      theme: Preference(_claro),
    );

    test('clear limpa só o campo pedido', () {
      final c = base.copyWith(clear: {ReaderPreferenceField.fontSize});
      expect(c.fontSize, isNull);
      expect(c.lineHeight, const Preference(1.4));
      expect(c.theme, const Preference(_claro));
    });

    test('valor novo muda só o campo', () {
      final c = base.copyWith(lineHeight: const Preference(1.5));
      expect(c.lineHeight, const Preference(1.5));
      expect(c.fontSize, base.fontSize);
      expect(c.theme, base.theme);
    });

    test('sem argumentos copia igual', () {
      expect(base.copyWith(), base);
    });

    test('preserveHeadingFonts e genericFamilies', () {
      final c = base.copyWith(
        preserveHeadingFonts: true,
        genericFamilies: {'serif': 'X'},
      );
      expect(c.preserveHeadingFonts, isTrue);
      expect(c.genericFamilies, {'serif': 'X'});
    });
  });

  group('onlyColorsDiffer', () {
    test('claro x escuro: true', () {
      const a = ReaderPreferences(theme: Preference(_claro));
      const b = ReaderPreferences(theme: Preference(_escuro));
      expect(a.onlyColorsDiffer(b), isTrue);
    });

    test('tema + fontSize: false', () {
      const a = ReaderPreferences(theme: Preference(_claro));
      const b = ReaderPreferences(
        theme: Preference(_escuro),
        fontSize: Preference(1.2),
      );
      expect(a.onlyColorsDiffer(b), isFalse);
    });

    test('iguais: false', () {
      const a = ReaderPreferences(theme: Preference(_claro));
      expect(a.onlyColorsDiffer(a), isFalse);
    });
  });

  group('sanitizePreferences', () {
    test('NaN e infinito viram null, um diagnóstico por campo', () {
      final sink = CollectingDiagnosticSink();
      final p = sanitizePreferences(
        const ReaderPreferences(
          fontSize: Preference(double.nan),
          letterSpacing: Preference(double.infinity),
          lineHeight: Preference(1.5),
        ),
        sink,
      );
      expect(p.fontSize, isNull);
      expect(p.letterSpacing, isNull);
      expect(p.lineHeight, const Preference(1.5));
      expect(sink.diagnostics, hasLength(2));
      expect(
        sink.diagnostics.map((d) => d.code),
        everyElement(DiagnosticCodes.readerInvalidPreference),
      );
      expect(sink.diagnostics[0].message, contains('fontSize'));
      expect(sink.diagnostics[1].message, contains('letterSpacing'));
    });

    test('fontSize 0 vira null com um diagnóstico', () {
      final sink = CollectingDiagnosticSink();
      final p = sanitizePreferences(
        const ReaderPreferences(fontSize: Preference(0)),
        sink,
      );
      expect(p.fontSize, isNull);
      expect(sink.diagnostics, hasLength(1));
      expect(
        sink.diagnostics.single.code,
        DiagnosticCodes.readerInvalidPreference,
      );
    });

    test('lineHeight -1 vira null com um diagnóstico', () {
      final sink = CollectingDiagnosticSink();
      final p = sanitizePreferences(
        const ReaderPreferences(lineHeight: Preference(-1)),
        sink,
      );
      expect(p.lineHeight, isNull);
      expect(sink.diagnostics, hasLength(1));
      expect(sink.diagnostics.single.message, contains('lineHeight'));
    });

    test('valores válidos (inclusive negativos em spacing) ficam intactos', () {
      final sink = CollectingDiagnosticSink();
      const prefs = ReaderPreferences(
        fontSize: Preference(1.2),
        wordSpacing: Preference(-0.1),
        textIndent: Preference(0),
      );
      expect(sanitizePreferences(prefs, sink), prefs);
      expect(sink.diagnostics, isEmpty);
    });
  });
}
