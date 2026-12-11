import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';

import '../../../support/counting_byte_source.dart';
import '../../../support/epub_builder.dart';
import '../../../support/zip_builder.dart';

const String _opfPath = 'OEBPS/content.opf';

final Uint8List _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, //
]);

String _item(String id, String href, [String type = 'application/xhtml+xml']) =>
    '<item id="$id" href="$href" media-type="$type"/>';

String _opf({String title = 'T', List<String> extraItems = const []}) => opf3(
  title: title,
  manifest:
      _item('c1', 'Text/c1.xhtml') +
      _item('c2', 'Text/c2.xhtml') +
      _item('css', 'Style/s.css', 'text/css') +
      _item('img', 'Images/i.png', 'image/png') +
      extraItems.join(),
  spine: '<itemref idref="c1"/><itemref idref="c2"/>',
);

/// Os arquivos do livro-base (sem o `mimetype` e o `container.xml`).
Map<String, List<int>> _baseFiles({String? opf}) => {
  _opfPath: utf8.encode(opf ?? _opf()),
  'OEBPS/Text/c1.xhtml': utf8.encode('<html><body><p>Um</p></body></html>'),
  'OEBPS/Text/c2.xhtml': utf8.encode('<html><body><p>Dois</p></body></html>'),
  'OEBPS/Style/s.css': utf8.encode('p { margin: 0 }'),
  'OEBPS/Images/i.png': _png,
};

/// Monta o zip: `mimetype` armazenado primeiro, `container.xml` e [files]
/// (na ordem de [order], se dado). Os nomes em [rawNames] vão em bytes crus.
Uint8List _pack(
  Map<String, List<int>> files, {
  List<String>? order,
  bool deflate = true,
  bool dataDescriptor = false,
  bool zip64 = false,
  Map<List<int>, List<int>> rawNames = const {},
}) {
  final zip = ZipBuilder()
    ..addFile('mimetype', utf8.encode('application/epub+zip'), deflate: false)
    ..addFile(
      'META-INF/container.xml',
      utf8.encode(
        '<?xml version="1.0"?>'
        '<container version="1.0" '
        'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="$_opfPath" '
        'media-type="application/oebps-package+xml"/></rootfiles>'
        '</container>',
      ),
    );
  final names = order ?? files.keys.toList();
  expect(names.toSet(), files.keys.toSet());
  for (final name in names) {
    zip.addFile(
      name,
      files[name]!,
      deflate: deflate && name.endsWith('/') == false,
      dataDescriptor: dataDescriptor,
    );
  }
  rawNames.forEach((name, data) => zip.addRawName(name, data));
  return zip.build(zip64: zip64);
}

Future<String> _fp(Uint8List bytes) async {
  final book = await EpubBook.fromBytes(bytes);
  addTearDown(book.close);
  return book.contentFingerprint;
}

Future<String?> _infoFp(Uint8List bytes) async =>
    (await EpubBook.readInfoFromBytes(bytes)).contentFingerprint;

void main() {
  late Uint8List baseBytes;
  late String baseFp;

  setUp(() async {
    baseBytes = _pack(_baseFiles());
    baseFp = await _fp(baseBytes);
  });

  test('16 hex minúsculos', () {
    expect(baseFp, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  group('reempacotar mantém', () {
    test('outra ordem das entradas', () async {
      final files = _baseFiles();
      expect(
        await _fp(_pack(files, order: files.keys.toList().reversed.toList())),
        baseFp,
      );
    });
    test('tudo armazenado × deflate', () async {
      expect(await _fp(_pack(_baseFiles(), deflate: false)), baseFp);
    });
    test('data descriptor', () async {
      expect(await _fp(_pack(_baseFiles(), dataDescriptor: true)), baseFp);
    });
    test('zip64', () async {
      expect(await _fp(_pack(_baseFiles(), zip64: true)), baseFp);
    });
  });

  test('fora do manifest não conta', () async {
    final files = {
      ..._baseFiles(),
      'calibre_bookmarks.txt': utf8.encode('x'),
      '.DS_Store': [1, 2, 3],
      '__MACOSX/OEBPS/._c1.xhtml': [4, 5],
      'OEBPS/': <int>[],
      'OEBPS/Text/': <int>[],
    };
    expect(await _fp(_pack(files)), baseFp);
  });

  group('mudam a impressão', () {
    test('1 byte num XHTML', () async {
      final files = _baseFiles();
      files['OEBPS/Text/c1.xhtml'] = utf8.encode(
        '<html><body><p>Uma</p></body></html>',
      );
      expect(await _fp(_pack(files)), isNot(baseFp));
    });
    test('só o dc:title no OPF', () async {
      final files = _baseFiles(opf: _opf(title: 'Outro'));
      expect(await _fp(_pack(files)), isNot(baseFp));
    });
    test('um item novo no manifest', () async {
      final files = {
        ..._baseFiles(opf: _opf(extraItems: [_item('c3', 'Text/c3.xhtml')])),
        'OEBPS/Text/c3.xhtml': utf8.encode('<html/>'),
      };
      expect(await _fp(_pack(files)), isNot(baseFp));
    });
    test('arquivo de um item apagado do zip × presente', () async {
      final files = _baseFiles()..remove('OEBPS/Images/i.png');
      expect(await _fp(_pack(files)), isNot(baseFp));
    });
    test('mesmo conteúdo, outra ordem no manifest (o OPF muda)', () async {
      final opf = opf3(
        title: 'T',
        manifest:
            _item('c2', 'Text/c2.xhtml') +
            _item('c1', 'Text/c1.xhtml') +
            _item('css', 'Style/s.css', 'text/css') +
            _item('img', 'Images/i.png', 'image/png'),
        spine: '<itemref idref="c1"/><itemref idref="c2"/>',
      );
      expect(await _fp(_pack(_baseFiles(opf: opf))), isNot(baseFp));
    });
    test('item renomeado no OPF e no zip, mesmos bytes', () async {
      final opf = _opf().replaceAll('Images/i.png', 'Images/j.png');
      final files = _baseFiles(opf: opf)
        ..remove('OEBPS/Images/i.png')
        ..['OEBPS/Images/j.png'] = _png;
      expect(await _fp(_pack(files)), isNot(baseFp));
    });
  });

  test('href repetido: cada item do manifest conta, na ordem', () async {
    // A contagem por item (sem dedup) está fixada no teste da função pura.
    final dupFirst = _pack(
      _baseFiles(
        opf: opf3(
          title: 'T',
          manifest:
              _item('d', 'Text/c1.xhtml') +
              _item('c1', 'Text/c1.xhtml') +
              _item('c2', 'Text/c2.xhtml') +
              _item('css', 'Style/s.css', 'text/css') +
              _item('img', 'Images/i.png', 'image/png'),
          spine: '<itemref idref="c1"/><itemref idref="c2"/>',
        ),
      ),
    );
    final info = await EpubBook.readInfoFromBytes(dupFirst);
    final book = await EpubBook.fromBytes(dupFirst);
    addTearDown(book.close);
    expect(book.manifest.length, 5);
    expect(info.contentFingerprint, book.contentFingerprint);
    expect(book.contentFingerprint, isNot(baseFp));
  });

  test('mesmo valor nos cinco caminhos', () async {
    final dir = Directory.systemTemp.createTempSync('galley_cf');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/b.epub';
    File(path).writeAsBytesSync(baseBytes);

    final opened = await EpubBook.open(path);
    addTearDown(opened.close);
    final fromBytes = await EpubBook.fromBytes(baseBytes);
    addTearDown(fromBytes.close);
    expect(opened.contentFingerprint, baseFp);
    expect(fromBytes.contentFingerprint, baseFp);
    expect((await EpubBook.readInfo(path)).contentFingerprint, baseFp);
    expect(await _infoFp(baseBytes), baseFp);
    expect(fromBytes.info.contentFingerprint, baseFp);
  });

  test('caixa diferente: usa a entrada achada, sem diagnóstico novo', () async {
    final opf = _opf(extraItems: [_item('c3', 'Text/Ch1.xhtml')]);
    final without = _baseFiles(opf: opf);
    final withEntry = {
      ...without,
      'OEBPS/text/ch1.xhtml': utf8.encode('<html/>'),
    };
    final absent = await _fp(_pack(without));
    final bytes = _pack(withEntry);
    final book = await EpubBook.fromBytes(bytes);
    addTearDown(book.close);
    final before = book.diagnostics.length;
    final fp = book.contentFingerprint;
    expect(fp, isNot(absent));
    expect(book.diagnostics.length, before);
    expect(await _infoFp(bytes), fp);
  });

  test('href repetido: mesmo valor em open e readInfo, sem exceção', () async {
    final opf = _opf(extraItems: [_item('dup', 'Text/c1.xhtml')]);
    final bytes = _pack(_baseFiles(opf: opf));
    final dir = Directory.systemTemp.createTempSync('galley_cf_dup');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/d.epub';
    File(path).writeAsBytesSync(bytes);
    final book = await EpubBook.open(path);
    addTearDown(book.close);
    expect(book.contentFingerprint, await _infoFp(bytes));
    expect(book.contentFingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('item remoto ou ausente: não lança, sem diagnóstico novo', () async {
    final remote = _opf(
      extraItems: [_item('x', 'http://example.com/x.css', 'text/css')],
    );
    final book = await EpubBook.fromBytes(_pack(_baseFiles(opf: remote)));
    addTearDown(book.close);
    final before = book.diagnostics.length;
    expect(book.contentFingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(book.diagnostics.length, before);

    final missing = _opf(extraItems: [_item('m', 'Text/falta.xhtml')]);
    final absent = await _fp(_pack(_baseFiles(opf: missing)));
    final present = await _fp(
      _pack({
        ..._baseFiles(opf: missing),
        'OEBPS/Text/falta.xhtml': utf8.encode('<html/>'),
      }),
    );
    expect(present, isNot(absent));
  });

  test('caminho não ASCII: UTF-8 e CP437 iguais nos cinco caminhos', () async {
    final opf = _opf(extraItems: [_item('a', 'Imagens/ação.png', 'image/png')]);
    final utf = _pack({
      ..._baseFiles(opf: opf),
      'OEBPS/Imagens/ação.png': _png,
    });
    // Nome sem flag UTF-8 e inválido em UTF-8: lido como CP437 (0x87 = ç).
    final cp437Opf = _opf(
      extraItems: [_item('a', 'Imagens/aço.png', 'image/png')],
    );
    final raw = _pack(
      _baseFiles(opf: cp437Opf),
      rawNames: {
        [...ascii.encode('OEBPS/Imagens/a'), 0x87, ...ascii.encode('o.png')]:
            _png,
      },
    );

    for (final bytes in [utf, raw]) {
      final dir = Directory.systemTemp.createTempSync('galley_cf_na');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/n.epub';
      File(path).writeAsBytesSync(bytes);
      final a = await EpubBook.open(path);
      addTearDown(a.close);
      final b = await EpubBook.fromBytes(bytes);
      addTearDown(b.close);
      expect(a.contentFingerprint, b.contentFingerprint);
      expect(await _infoFp(bytes), b.contentFingerprint);
      expect(
        (await EpubBook.readInfo(path)).contentFingerprint,
        b.contentFingerprint,
      );
    }
  });

  test('DRM: impressão presente e drmProtected', () async {
    final info = await EpubBook.readInfoFromBytes(
      _pack({..._baseFiles(), 'META-INF/rights.xml': utf8.encode('<rights/>')}),
    );
    expect(info.drmProtected, isTrue);
    expect(info.contentFingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('getter não faz I/O', () async {
    final source = CountingByteSource(MemoryByteSource(baseBytes));
    final book = await EpubBook.fromSource(source);
    addTearDown(book.close);
    final reads = source.reads;
    final bytes = source.bytesRead;
    expect(book.contentFingerprint, baseFp);
    expect(source.reads, reads);
    expect(source.bytesRead, bytes);
  });

  test('readInfo não lê os itens do manifest', () async {
    final rng = Random(17);
    final blob = Uint8List.fromList(
      List.generate(256 * 1024, (_) => rng.nextInt(256)),
    );
    final files = {
      ..._baseFiles(
        opf: _opf(extraItems: [_item('big', 'Images/big.bin', 'image/png')]),
      ),
      'OEBPS/Images/big.bin': blob,
    }..remove('OEBPS/Images/i.png');
    final bytes = _pack(files, deflate: false);
    final source = CountingByteSource(MemoryByteSource(bytes));
    final info = await EpubBook.readInfoFromSource(source);
    expect(info.contentFingerprint, isNotNull);
    expect(source.bytesRead, lessThan(256 * 1024));
  });

  test('depois de close: o mesmo valor, sem lançar', () async {
    final book = await EpubBook.fromBytes(baseBytes);
    await book.close();
    expect(book.contentFingerprint, baseFp);
  });
}
