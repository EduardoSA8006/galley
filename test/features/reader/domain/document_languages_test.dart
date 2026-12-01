import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';

void main() {
  test('reúne lang, xml:lang, o do html e o do livro, sem vazios', () {
    const xml =
        '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt">'
        '<head/><body><p xml:lang="en">a</p><p lang="">b</p></body></html>';
    final d = parseDocumentBytes(
      Uint8List.fromList(utf8.encode(xml)),
      path: 'a.xhtml',
    );
    expect(documentLanguages(d, bookLanguage: 'fr'), {'pt', 'en', 'fr'});
    expect(documentLanguages(d), {'pt', 'en'});
  });
}
