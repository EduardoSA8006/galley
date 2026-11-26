import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';

import '../../../support/real_fonts.dart';

double widthOf(String text, List<String> families) {
  final m = FlutterTextMeasurer().layout(
    realParagraph(text, style: realStyle(families: families)),
    double.infinity,
  );
  try {
    return m.lineAt(0).width;
  } finally {
    m.dispose();
  }
}

void main() {
  setUpAll(loadRealFonts);

  group('FlutterFontLoader', () {
    test('Noto Serif como gf1-body → true e mede igual a Serif', () async {
      final ok = await FlutterFontLoader().load(
        'gf1-body',
        fixtureFontBytes(kRealFontFiles[kSerif]!),
      );
      expect(ok, isTrue);
      const text = 'Hamburgefonstiv, ação!';
      final serif = widthOf(text, const [kSerif]);
      // Sem a fonte registrada, a família cairia na padrão do motor.
      expect(widthOf(text, const ['familia-inexistente']), isNot(serif));
      expect(widthOf(text, const ['gf1-body']), serif);
    });

    test('OpenType CFF (OTTO) é aceito', () async {
      final ok = await FlutterFontLoader().load(
        'gf1-cjk',
        fixtureFontBytes(kRealFontFiles[kCjk]!),
      );
      expect(ok, isTrue);
    });

    test('10 bytes de lixo → false', () async {
      final junk = Uint8List.fromList(List.generate(10, (i) => i * 31 + 7));
      expect(await FlutterFontLoader().load('lixo', junk), isFalse);
    });

    test('cabeçalho válido com tabelas truncadas → false', () async {
      final bytes = fixtureFontBytes(kRealFontFiles[kSerif]!);
      final truncated = Uint8List.sublistView(bytes, 0, 200);
      expect(await FlutterFontLoader().load('truncada', truncated), isFalse);
    });

    test('WOFF, WOFF2 e vazio → false', () async {
      final loader = FlutterFontLoader();
      for (final tag in ['wOFF', 'wOF2']) {
        final bytes = Uint8List(64)..setAll(0, tag.codeUnits);
        expect(await loader.load('w', bytes), isFalse, reason: tag);
      }
      expect(await loader.load('vazio', Uint8List(0)), isFalse);
    });
  });
}
