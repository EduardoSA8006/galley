/// O idioma do livro que o leitor usa (hifenização e TTS) é o normalizado
/// de `EpubMetadata.language`, não o `dc:language` cru.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';

/// Livro de um capítulo sem `lang`, cujo OPF só tem o [language] dado
/// (o `dc:language` padrão do `opf3` fica de fora) e os [packageAttrs].
Future<EpubBook> _book({String? language, String packageAttrs = ''}) {
  return EpubBook.fromBytes(
    buildEpub({
      readerStylePath: '',
      readerChapterPath(0): readerChapter('<p>Primeira frase. Segunda.</p>'),
      'OEBPS/content.opf': opf3(
        language: null,
        packageAttrs: packageAttrs,
        extraMetadata: language == null
            ? ''
            : '<dc:language>$language</dc:language>',
        manifest:
            '<item id="css" href="style.css" media-type="text/css"/>'
            '<item id="c0" href="ch0.xhtml" '
            'media-type="application/xhtml+xml"/>',
        spine: '<itemref idref="c0"/>',
      ),
    }),
  );
}

Future<Set<String>> _languages(EpubBook book) async {
  final pipeline = await ChapterPipeline.start(
    book,
    preferences: const ReaderPreferences(),
    environment: kLayoutTestEnvironment,
    sink: const NullDiagnosticSink(),
  );
  addTearDown(pipeline.close);
  return pipeline.languages(0);
}

Future<String?> _firstSentenceLanguage(EpubBook book) async {
  final h = ControllerHarness();
  addTearDown(h.close);
  await h.openReady(book);
  final reader = await h.controller.sentencesFrom(
    const DocumentPosition(0, 0, 0),
  );
  addTearDown(reader.dispose);
  return (await reader.next())!.language;
}

void main() {
  test('dc:language "pt_br" chega ao pool como pt-BR (não pt_br)', () async {
    final book = await _book(language: 'pt_br');
    addTearDown(book.close);
    final languages = await _languages(book);
    expect(languages, contains('pt-BR'));
    expect(languages, isNot(contains('pt_br')));
  });

  test('"Português" inválido com xml:lang no package: o idioma do livro '
      'é pt-BR na frase e na hifenização', () async {
    final book = await _book(
      language: 'Português',
      packageAttrs: 'xml:lang="pt-BR"',
    );
    addTearDown(book.close);
    expect(book.metadata.language, 'pt-BR');
    expect(await _languages(book), contains('pt-BR'));
    expect(HyphenationCatalog.patternKeyOf('pt-BR'), isNotNull);
    expect(HyphenationCatalog.patternKeyOf('Português'), isNull);
    expect(await _firstSentenceLanguage(book), 'pt-BR');
  });

  test('dc:language "en" segue como estava', () async {
    final book = await _book(language: 'en');
    addTearDown(book.close);
    expect(await _languages(book), contains('en'));
    expect(await _firstSentenceLanguage(book), 'en');
  });
}
