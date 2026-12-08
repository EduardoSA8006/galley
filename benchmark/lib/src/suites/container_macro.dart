// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';

import '../bench.dart';
import '../corpus/epub_writer.dart';
import '../corpus/handmade.dart';

/// Ciclos de abertura por `run`, para o ciclo cair em 10–50 ms.
const int _opensPerRun = 80;

/// O livro EPUB 2 é menor e precisa de mais aberturas por `run`.
const int _opensPerRunSmall = 160;

/// Corpus escrito à mão, montado uma vez por processo.
Future<Map<String, Uint8List>>? _corpus;

/// Macro: abre o livro e, com [readSpine], lê todos os itens do spine.
final class _MacroBench implements Bench {
  _MacroBench(this._name, {required this.readSpine, required this.repeats});

  final String _name;
  final bool readSpine;
  final int repeats;
  Uint8List? _bytes;

  @override
  String get id => 'container/open-${readSpine ? 'read-spine-' : ''}$_name';

  @override
  Future<void> setUp() async {
    final corpus = await (_corpus ??= buildHandmadeCorpus());
    _bytes = corpus['hm/$_name']!;
  }

  @override
  Future<int> run() async {
    var sum = 0;
    for (var i = 0; i < repeats; i++) {
      final book = await EpubBook.fromBytes(_bytes!);
      try {
        sum +=
            book.manifest.length +
            book.spine.items.length +
            book.metadata.titles.length +
            book.diagnostics.length;
        if (readSpine) {
          for (final item in book.spine.items) {
            sum += (await book.resource(item.item.path)).length;
          }
        }
      } finally {
        await book.close();
      }
    }
    return sum;
  }

  @override
  Future<void> tearDown() async => _bytes = null;
}

/// Macro: `readInfo` (sem capa) do livro, a estante de listagem. Mesmas
/// repetições do [_MacroBench] de abertura, para comparar lado a lado.
final class _ReadInfoBench implements Bench {
  _ReadInfoBench(this._name, {required this.repeats});

  final String _name;
  final int repeats;
  Uint8List? _bytes;

  @override
  String get id => 'container/read-info-$_name';

  @override
  Future<void> setUp() async {
    final corpus = await (_corpus ??= buildHandmadeCorpus());
    _bytes = corpus['hm/$_name']!;
  }

  @override
  Future<int> run() async {
    var sum = 0;
    for (var i = 0; i < repeats; i++) {
      final info = await EpubBook.readInfoFromBytes(_bytes!);
      sum +=
          info.metadata.titles.length +
          info.diagnostics.length +
          (info.cover == null ? 0 : 1);
    }
    return sum;
  }

  @override
  Future<void> tearDown() async => _bytes = null;
}

/// Leituras de estante por `run` (D10).
const int _shelfReads = 300;

/// Macro: 300 `readInfoFromBytes` em rodízio sobre a mistura da estante (D10):
/// os livros `hm/*` (sem capa declarada), um com `cover-image` e um com
/// `META-INF/rights.xml` (DRM).
final class _ShelfBench implements Bench {
  _ShelfBench({required this.withCover});

  final bool withCover;
  List<Uint8List>? _shelf;

  @override
  String get id => 'container/shelf-300${withCover ? '-with-cover' : ''}';

  @override
  Future<void> setUp() async {
    final corpus = await (_corpus ??= buildHandmadeCorpus());
    _shelf = [
      for (final name in _books) corpus['hm/$name']!,
      _shelfBook(declaredCover: true),
      _shelfBook(rightsXml: true),
    ];
  }

  @override
  Future<int> run() async {
    final shelf = _shelf!;
    var drm = 0;
    var covers = 0;
    for (var i = 0; i < _shelfReads; i++) {
      final info = await EpubBook.readInfoFromBytes(
        shelf[i % shelf.length],
        withCover: withCover,
      );
      if (info.drmProtected) drm++;
      if (info.cover != null) covers++;
    }
    return drm + covers;
  }

  @override
  Future<void> tearDown() async => _shelf = null;
}

/// JPEG mínimo de cabeçalho 600×900 (SOI, SOF0, EOI): basta para o farejo.
final Uint8List _jpeg600x900 = Uint8List.fromList(const [
  0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x03, 0x84, 0x02, 0x58, //
  0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, 0xFF, 0xD9,
]);

/// Livro extra da estante: EPUB 3 de um capítulo. [declaredCover] acrescenta
/// o item `cover-image`; [rightsXml] acrescenta `META-INF/rights.xml`.
Uint8List _shelfBook({bool declaredCover = false, bool rightsXml = false}) {
  const xhtml = 'application/xhtml+xml';
  final opf = buildOpf(
    version: '3.0',
    title: declaredCover ? 'Estante com capa' : 'Estante com DRM',
    identifier: 'urn:uuid:6c1f0a52-3d4e-4b8a-9f27-0a1b2c3d4e5f',
    language: 'pt-BR',
    items: [
      const OpfItem('c1', 'ch1.xhtml', xhtml),
      const OpfItem('nav', 'nav.xhtml', xhtml, properties: 'nav'),
      if (declaredCover)
        const OpfItem(
          'cover',
          'cover.jpg',
          'image/jpeg',
          properties: 'cover-image',
        ),
    ],
    spineIds: const ['c1'],
  );
  final bytes = BytesBuilder(copy: false);
  final zip = ZipWriter(bytes.add)
    ..addBytes('mimetype', ascii.encode('application/epub+zip'), deflate: false)
    ..addBytes(
      'META-INF/container.xml',
      utf8.encode(containerXml('content.opf')),
    );
  if (rightsXml) {
    zip.addBytes(
      'META-INF/rights.xml',
      utf8.encode('<?xml version="1.0"?><rights xmlns="urn:rights"/>'),
    );
  }
  zip
    ..addBytes('content.opf', utf8.encode(opf))
    ..addBytes(
      'nav.xhtml',
      utf8.encode(
        buildNavXhtml(
          language: 'pt-BR',
          title: 'Sumário',
          entries: const [('ch1.xhtml', 'Capítulo 1')],
        ),
      ),
    )
    ..addBytes(
      'ch1.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>1</title>'
        '</head><body><p>Texto do capítulo.</p></body></html>',
      ),
    );
  if (declaredCover) zip.addBytes('cover.jpg', _jpeg600x900);
  zip.finish();
  return bytes.takeBytes();
}

/// Livros `hm/*` bem formados usados nos benchmarks macro.
const List<String> _books = <String>[
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
  'notes-epub2',
];

/// Benchmarks macro: abrir cada livro, e abrir + ler o spine inteiro.
List<Bench> containerMacroBenches() => <Bench>[
  for (final name in _books) ...[
    _MacroBench(
      name,
      readSpine: false,
      repeats: name.contains('epub2') ? _opensPerRunSmall : _opensPerRun,
    ),
    _MacroBench(
      name,
      readSpine: true,
      repeats: name.contains('epub2') ? _opensPerRunSmall : _opensPerRun,
    ),
    _ReadInfoBench(
      name,
      repeats: name.contains('epub2') ? _opensPerRunSmall : _opensPerRun,
    ),
  ],
  _ShelfBench(withCover: false),
  _ShelfBench(withCover: true),
];
