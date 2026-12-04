// ignore_for_file: implementation_imports

/// Livro sintético dos benchmarks de render (`render/*`): um EPUB em
/// memória (zip sem compressão) com capítulos de texto determinístico, o
/// mesmo gerador do `flutter/chapter-large` (`chapterXhtml`). Sem `dart:ui`:
/// os testes também usam.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/features/container/data/zip/crc32.dart';

import 'paging.dart' show chapterXhtml, pseudoWords;

/// Capítulos do livro grande.
const int kBookChapters = 40;

/// Palavras por capítulo do livro grande (~110 KiB de XHTML cada).
const int kBookWordsPerChapter = 15000;

/// XHTML de cerca de [targetBytes] bytes (palavras calibradas por uma
/// amostra; o tamanho real fica a ±2% do pedido).
Uint8List chapterXhtmlOfSize(int targetBytes) {
  const sample = 2000;
  final perWord =
      (chapterXhtml(sample).length - chapterXhtml(0).length) / sample;
  final fixed = chapterXhtml(0).length;
  final words = ((targetBytes - fixed) / perWord).round().clamp(1, 1 << 24);
  return chapterXhtml(words);
}

/// EPUB com um capítulo por item de [chapters] (XHTML já pronto), todos no
/// spine, e um sumário mínimo.
Uint8List buildRenderBook(List<Uint8List> chapters) {
  final files = <String, List<int>>{
    'META-INF/container.xml': utf8.encode(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<container version="1.0" '
      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="OEBPS/content.opf" '
      'media-type="application/oebps-package+xml"/></rootfiles></container>',
    ),
    'OEBPS/content.opf': utf8.encode(_opf(chapters.length)),
    'OEBPS/nav.xhtml': utf8.encode(_nav(chapters.length)),
    for (var i = 0; i < chapters.length; i++) 'OEBPS/c$i.xhtml': chapters[i],
  };
  return _storedZip(files);
}

/// Frase em português do livro de busca; contém [kSearchBookTerm].
const String kSearchBookSentence =
    'A tipografia digital precisa equilibrar o tamanho da fonte e a largura '
    'da coluna para que a leitura longa seja confortável.';

/// Termo de `render/search-book` que ocorre no livro sintético (e em
/// `kSyntheticProse` do benchmark de instruções): a frase acima o tem.
const String kSearchBookTerm = 'leitura';

/// XHTML de [words] palavras como o `chapterXhtml`, mas com
/// [kSearchBookSentence] no fim de um parágrafo em [every] (resultados
/// esparsos: o capítulo de 15.000 palavras tem ~12, o livro todo < 1.000).
Uint8List searchChapterXhtml(int words, {int every = 10}) {
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR"><head>'
    '<title>Capítulo</title><style>p{margin:0 0 0.5em;text-indent:1.5em}'
    '</style></head><body>',
  );
  final paragraphs = (words / 120).ceil();
  for (var i = 0; i < paragraphs; i++) {
    if (i % 20 == 0) b.write('<h2>Parte ${i ~/ 20 + 1}</h2>');
    final tail = i % every == every - 1 ? ' $kSearchBookSentence' : '';
    b.write('<p>${pseudoWords(120, seed: i + 1)}$tail</p>');
  }
  b.write('</body></html>');
  return Uint8List.fromList(utf8.encode(b.toString()));
}

/// O livro de `render/search-book`: [chapters] capítulos de
/// [wordsPerChapter] palavras com o termo [kSearchBookTerm] esparso.
Uint8List buildSearchRenderBook({
  int chapters = kBookChapters,
  int wordsPerChapter = kBookWordsPerChapter,
}) => buildRenderBook([
  for (var i = 0; i < chapters; i++) searchChapterXhtml(wordsPerChapter),
]);

/// O livro grande: [chapters] capítulos de [wordsPerChapter] palavras.
Uint8List buildLargeRenderBook({
  int chapters = kBookChapters,
  int wordsPerChapter = kBookWordsPerChapter,
}) => buildRenderBook([
  for (var i = 0; i < chapters; i++) chapterXhtml(wordsPerChapter),
]);

String _opf(int n) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0" '
    'unique-identifier="bookid"><metadata>'
    '<dc:title>Livro de benchmark</dc:title>'
    '<dc:identifier id="bookid">urn:uuid:5e1d7a40-9b2c-4f63-8a15-7c0d4e9b21bb'
    '</dc:identifier><dc:language>pt-BR</dc:language>'
    '<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>'
    '</metadata><manifest>'
    '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" '
    'properties="nav"/>'
    '${[for (var i = 0; i < n; i++) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join()}'
    '</manifest><spine>'
    '${[for (var i = 0; i < n; i++) '<itemref idref="c$i"/>'].join()}'
    '</spine></package>';

String _nav(int n) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Sumário</title>'
    '</head><body><nav epub:type="toc"><ol>'
    '${[for (var i = 0; i < n; i++) '<li><a href="c$i.xhtml">Capítulo ${i + 1}</a></li>'].join()}'
    '</ol></nav></body></html>';

/// Zip só com entradas armazenadas (método 0), na ordem de [files] (o
/// `mimetype` vai primeiro).
Uint8List _storedZip(Map<String, List<int>> files) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  var count = 0;

  void u16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(BytesBuilder b, int v) =>
      b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

  void add(String name, List<int> data) {
    final n = utf8.encode(name);
    final crc = crc32(data);
    final offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x0800);
    u16(out, 0);
    u16(out, 0);
    u16(out, 0x21);
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, n.length);
    u16(out, 0);
    out
      ..add(n)
      ..add(data);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x0800);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0x21);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, n.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(n);
    count++;
  }

  add('mimetype', ascii.encode('application/epub+zip'));
  files.forEach(add);
  final cdOffset = out.length;
  final cd = central.takeBytes();
  out.add(cd);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, count);
  u16(out, count);
  u32(out, cd.length);
  u32(out, cdOffset);
  u16(out, 0);
  return out.takeBytes();
}
