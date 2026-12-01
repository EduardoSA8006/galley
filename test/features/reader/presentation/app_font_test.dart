// Fontes do app (SP6 §8.7, Task 17): uma família registrada pelo app no
// motor de texto do Flutter funciona pelo nome em `fontFamily`, sem API
// nova. Medidor real; a Noto Serif de teste registrada como `AppSerif` mede
// igual à mesma fonte registrada como `Serif` e diferente da fonte padrão
// dos testes.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/real_fonts.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

/// As larguras das primeiras linhas da página na tela, com [family]
/// imposta (ou sem preferência de fonte).
Future<List<double>> _widths(String? family) async {
  final book = await readerBook(
    chapters: 1,
    linesPerChapter: 20,
    // Uma família que ninguém registrou: sem preferência, vale a fonte
    // padrão dos testes (`serif` acharia a `Serif` registrada).
    css: '$kRigCss p { font-family: "Desconhecida" }',
    body: (_) =>
        '<p>Galley mede com o motor de texto do Flutter, '
        'sem WebView; o app registra a fonte e a usa pelo nome.</p>',
  );
  final h = ControllerHarness(
    measurer: const FlutterTextMeasurer(),
    preferences: family == null
        ? ReaderPreferences.none
        : ReaderPreferences(
            fontFamily: Preference(family, policy: PreferencePolicy.force),
          ),
  );
  try {
    await h.openReady(book);
    final snapshot = h.engine.pages!.snapshotOf(h.currentPage!)!;
    final paragraph = snapshot.content.paragraphs.first;
    expect(
      paragraph.spec.runs.first.style.fontFamilies.first,
      family ?? 'Desconhecida',
    );
    return [
      for (var i = 0; i < paragraph.lineCount; i++) paragraph.lineAt(i).width,
    ];
  } finally {
    await h.close();
    await book.close();
  }
}

void main() {
  setUpAll(() async {
    await loadRealFonts();
    final ok = await const FlutterFontLoader().load(
      'AppSerif',
      fixtureFontBytes(kRealFontFiles[kSerif]!),
    );
    expect(ok, isTrue);
  });

  test('fonte do app pelo nome: mede como a mesma fonte', () async {
    final app = await _widths('AppSerif');
    final serif = await _widths(kSerif);
    final plain = await _widths(null);
    expect(app, isNotEmpty);
    expect(app, serif);
    expect(app, isNot(plain));
  });
}
