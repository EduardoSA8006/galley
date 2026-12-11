/// O prefixo das famílias de fontes embutidas vem da impressão do conteúdo:
/// livros diferentes não podem compartilhar o prefixo (e o cache de fontes)
/// só porque o identificador e o caminho do OPF coincidem.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/hash/fnv1a.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;

String _opf({String? uid}) =>
    '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
${uid == null ? '' : '<dc:identifier id="bookid">$uid</dc:identifier>'}
<dc:title>T</dc:title><dc:language>pt</dc:language>
</metadata>
<manifest>
<item id="c" href="s.css" media-type="text/css"/>
<item id="f" href="f.ttf" media-type="font/ttf"/>
<item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="ch"/></spine>
</package>''';

Uint8List _epub({String? uid, required int font}) => buildEpub({
  'OEBPS/content.opf': _opf(uid: uid),
  'OEBPS/s.css': '@font-face { font-family: Body; src: url(f.ttf) }',
  'OEBPS/f.ttf': List<int>.filled(32, font),
  'OEBPS/ch.xhtml':
      '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>x</p></body></html>',
});

Future<(EpubBook, String)> _open(Uint8List bytes) async {
  final book = await EpubBook.fromBytes(bytes);
  final pipeline = await ChapterPipeline.start(
    book,
    preferences: const ReaderPreferences(),
    environment: kLayoutTestEnvironment,
    sink: const NullDiagnosticSink(),
  );
  final prefix = pipeline.debugFontPrefix;
  await pipeline.close();
  return (book, prefix);
}

void main() {
  test('sem unique-identifier, mesmo caminho do OPF, conteúdo diferente: '
      'prefixos diferentes', () async {
    final (a, pa) = await _open(_epub(font: 1));
    final (b, pb) = await _open(_epub(font: 2));
    addTearDown(a.close);
    addTearDown(b.close);
    expect(pa, isNot(pb));
  });

  test('mesmo uid e conteúdo diferente: prefixos diferentes', () async {
    final (a, pa) = await _open(_epub(uid: 'urn:x:1', font: 1));
    final (b, pb) = await _open(_epub(uid: 'urn:x:1', font: 2));
    addTearDown(a.close);
    addTearDown(b.close);
    expect(pa, isNot(pb));
  });

  test('o mesmo livro aberto duas vezes: mesmo prefixo', () async {
    final bytes = _epub(uid: 'urn:x:1', font: 1);
    final (a, pa) = await _open(bytes);
    final (b, pb) = await _open(bytes);
    addTearDown(a.close);
    addTearDown(b.close);
    expect(pa, pb);
  });

  test('prefixo = gf + fnv1a32Hex da impressão + hífen', () async {
    final (book, prefix) = await _open(_epub(uid: 'urn:x:1', font: 1));
    addTearDown(book.close);
    expect(prefix, 'gf${fnv1a32Hex(utf8.encode(book.contentFingerprint))}-');
  });
}
