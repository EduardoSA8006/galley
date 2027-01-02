import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/parsers/container_xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/domain/models/opf_document.dart';

import 'epub_builder.dart';

/// Documentos válidos dos tipos que a abertura lê, mais os capítulos do
/// repositório: nome → XML, sempre na mesma ordem (a semente do fuzz sai da
/// posição).
Map<String, String> xmlSamples() => {
  'opf3': opf3(
    title: 'Caf&eacute; &amp; <![CDATA[x<y]]>',
    manifest:
        '<item id="c1" href="a%20b.xhtml" media-type="application/xhtml+xml" '
        'properties="nav  svg"/>',
    spine: '<itemref idref="c1" linear="no"/>',
    extraMetadata:
        '<!-- comentário --><?pi x?>'
        '<dc:description><p>Um <b>dois</b></p>\n</dc:description>'
        '<meta property="belongs-to-collection" id="s">Série</meta>'
        '<meta refines="#s" property="group-position">2</meta>',
    packageAttrs: 'xml:lang="pt-BR" prefix="a: http://a/"',
  ),
  'opf2': opf2(
    extraMetadata: '<meta name="cover" content="img"/>',
    identifierAttrs: 'opf:scheme="ISBN"',
  ),
  'container':
      '<container version="1.0" '
      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="OEBPS/c.opf" '
      'media-type="application/oebps-package+xml"/></rootfiles></container>',
  'ncx':
      '<?xml version="1.0"?><!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx//EN" '
      '"http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">'
      '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>'
      '<navPoint id="a" playOrder="1"><navLabel><text>A</text></navLabel>'
      '<content src="a.xhtml#x"/></navPoint></navMap></ncx>',
  'nav':
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://www.idpf.org/2007/ops"><head><meta '
      'charset="utf-8"/></head><body><nav epub:type="toc"><ol><li>'
      '<a href="a.xhtml">A&nbsp;1</a></li></ol></nav></body></html>',
  'encryption':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
      'xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
      '<enc:EncryptedData>'
      '<enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>'
      '<enc:CipherData><enc:CipherReference URI="OEBPS/f.otf"/>'
      '</enc:CipherData></enc:EncryptedData></encryption>',
  ..._bookSamples('example/assets/sample.epub'),
  for (final f in _filesUnder('corpus/handmade', '.xhtml'))
    f.path: decodeText(f.readAsBytesSync()),
  // No fim, para não mudar a semente das outras.
  'opf com CRLF e DTD':
      '<?xml version="1.0"?>\r\n'
      "<!DOCTYPE package SYSTEM 'o.dtd' [\r\n"
      '<!-- ]> --><?p ]> ?>\r\n'
      '<!ENTITY t "]>">\r\n'
      '<!ATTLIST item id CDATA "]>">\r\n'
      '<!NOTATION n SYSTEM "]>"> ] >\r\n'
      '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">\r\n'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\r\n'
      '<dc:title>&t; &amp;\r\nT</dc:title></metadata>\r\n'
      '<manifest><item id="c" href=\'c&apos;.xhtml\'\r\n'
      'media-type="application/xhtml+xml"/></manifest>\r\n'
      '<spine><itemref idref="c"/></spine>\r\n</package>\r\n',
};

/// Os XML do EPUB em [path], por nome.
Map<String, String> _bookSamples(String path) {
  final zip = SyncZip(File(path).readAsBytesSync());
  final names = zip.names.where(_isXml).toList()..sort();
  return {for (final n in names) '$path!$n': decodeText(zip.read(n)!)};
}

bool _isXml(String name) => const [
  '.xml',
  '.opf',
  '.ncx',
  '.xhtml',
  '.html',
].any(name.toLowerCase().endsWith);

/// Arquivos de [dir] com a extensão [suffix], ordenados pelo caminho: a ordem
/// do `listSync` muda com a máquina.
List<File> _filesUnder(String dir, String suffix) =>
    Directory(dir)
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith(suffix))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

/// O diretório do corpus público, com a convenção do `cover_corpus_test`:
/// `GALLEY_PUBLIC_CORPUS` é um diretório (recursivo) ou `1`, que vale
/// `.corpus-cache/`; `null` sem a variável ou sem o diretório.
String? get _corpusDir {
  final value = Platform.environment['GALLEY_PUBLIC_CORPUS'] ?? '';
  final dir = value == '1' ? '.corpus-cache' : value;
  return dir.isNotEmpty && Directory(dir).existsSync() ? dir : null;
}

/// Se há corpus público para ler (ver [corpusSamples]).
bool get hasCorpus => _corpusDir != null;

/// Container, encryption, OPF, NCX e nav de cada EPUB do corpus público, em
/// ordem de caminho. Preguiçoso: um livro por vez na memória. O nome é só um
/// número e o tipo do arquivo, nunca o caminho nem o título.
Iterable<(String, String)> corpusSamples() sync* {
  final dir = _corpusDir;
  if (dir == null) return;
  for (final (i, file) in _filesUnder(dir, '.epub').indexed) {
    for (final (kind, xml) in _packageFiles(file)) {
      yield ('$i $kind', xml);
    }
  }
}

/// Os capítulos (XHTML, HTML e SVG do spine) de cada EPUB do corpus público,
/// em ordem de caminho: nome, media-type e bytes. Um livro por vez na
/// memória. O nome é só o número do livro e o do item, nunca o caminho nem o
/// título.
Iterable<(String name, String mediaType, Uint8List bytes)>
corpusChapters() sync* {
  final dir = _corpusDir;
  if (dir == null) return;
  for (final (i, file) in _filesUnder(dir, '.epub').indexed) {
    for (final (k, (type, bytes)) in _spineFiles(file).indexed) {
      yield ('$i capítulo $k', type, bytes);
    }
  }
}

/// Os capítulos de [file]; o que falta ou não se lê fica de fora.
Iterable<(String, Uint8List)> _spineFiles(File file) sync* {
  const sink = NullDiagnosticSink();
  final SyncZip zip;
  final OpfDocument package;
  try {
    zip = SyncZip(file.readAsBytesSync());
    final container = zip.read('META-INF/container.xml');
    if (container == null) return;
    final opfPath = parseContainerXml(decodeText(container), sink).firstOrNull;
    final opf = opfPath == null ? null : zip.read(opfPath);
    if (opf == null) return;
    package = parseOpf(decodeText(opf), opfPath: opfPath!, sink: sink);
  } on FormatException {
    return;
  } on GalleyException {
    return;
  }
  const types = {'application/xhtml+xml', 'text/html', 'image/svg+xml'};
  for (final entry in package.spine.items) {
    final item = entry.item;
    if (!types.contains(item.mediaType)) continue;
    final Uint8List? bytes;
    try {
      bytes = zip.read(item.path);
    } on FormatException {
      continue;
    }
    if (bytes != null) yield (item.mediaType, bytes);
  }
}

/// Os arquivos do pacote de [file]; o que falta ou não se lê fica de fora.
Iterable<(String, String)> _packageFiles(File file) sync* {
  final SyncZip zip;
  try {
    zip = SyncZip(file.readAsBytesSync());
  } on FormatException {
    return;
  }
  String? text(String? path) {
    if (path == null) return null;
    try {
      final bytes = zip.read(path);
      return bytes == null ? null : decodeText(bytes);
    } on FormatException {
      return null;
    }
  }

  final encryption = text('META-INF/encryption.xml');
  if (encryption != null) yield ('encryption', encryption);
  final container = text('META-INF/container.xml');
  if (container == null) return;
  yield ('container', container);
  const sink = NullDiagnosticSink();
  final opfPath = parseContainerXml(container, sink).firstOrNull;
  final opf = text(opfPath);
  if (opf == null) return;
  yield ('opf', opf);
  final String? ncxPath, navPath;
  try {
    final package = parseOpf(opf, opfPath: opfPath!, sink: sink);
    ncxPath = package.ncxItem?.path;
    navPath = package.navItem?.path;
  } on GalleyException {
    return;
  }
  final ncx = text(ncxPath);
  if (ncx != null) yield ('ncx', ncx);
  final nav = text(navPath);
  if (nav != null) yield ('nav', nav);
}

/// Leitor de zip síncrono e mínimo (sem zip64 nem cifra): o `ZipArchive` do
/// pacote é assíncrono, e as amostras são usadas ao declarar os testes.
final class SyncZip {
  /// Lê o diretório central de [_bytes]; sem ele, lança [FormatException].
  SyncZip(this._bytes) : _data = ByteData.sublistView(_bytes) {
    try {
      _readDirectory();
    } on RangeError {
      throw const FormatException('zip truncado');
    }
  }

  final Uint8List _bytes;
  final ByteData _data;
  final Map<String, ({int method, int size, int header})> _entries = {};

  int _u16(int at) => _data.getUint16(at, Endian.little);
  int _u32(int at) => _data.getUint32(at, Endian.little);

  void _readDirectory() {
    var end = _bytes.length - 22;
    while (end >= 0 && _u32(end) != 0x06054b50) {
      end--;
    }
    if (end < 0) throw const FormatException('não é um zip');
    var at = _u32(end + 16);
    for (var n = _u16(end + 10); n > 0; n--) {
      if (_u32(at) != 0x02014b50) throw const FormatException('zip corrompido');
      final nameLength = _u16(at + 28);
      final name = decodeText(
        Uint8List.sublistView(_bytes, at + 46, at + 46 + nameLength),
      );
      _entries.putIfAbsent(
        name,
        () =>
            (method: _u16(at + 10), size: _u32(at + 20), header: _u32(at + 42)),
      );
      at += 46 + nameLength + _u16(at + 30) + _u16(at + 32);
    }
  }

  /// Nomes das entradas.
  Iterable<String> get names => _entries.keys;

  /// O conteúdo de [name], ou `null` se não existe.
  Uint8List? read(String name) {
    final entry = _entries[name];
    if (entry == null) return null;
    try {
      final start =
          entry.header + 30 + _u16(entry.header + 26) + _u16(entry.header + 28);
      final raw = Uint8List.sublistView(_bytes, start, start + entry.size);
      if (entry.method == 0) return raw;
      return Uint8List.fromList(ZLibDecoder(raw: true).convert(raw));
    } on RangeError {
      throw const FormatException('entrada fora do arquivo');
    }
  }
}

/// O que o fuzz insere ou põe no lugar de uma unidade.
const List<String> _fragments = [
  '<', '>', '/', '"', "'", '=', '&', ';', '[', ']', '%', //
  '<!--', '-->', '<![CDATA[', ']]>', '<?', '?>', '<?xml', '<!DOCTYPE',
  ' ', '\r', '\u0085', '\uFEFF', 'a',
];

/// [count] variações de [xml], cada uma com 1 a 3 mudanças em posições
/// sorteadas: inserir um dos [_fragments], apagar de 1 a 8 unidades ou trocar
/// uma unidade por um deles. A mesma [seed] dá sempre a mesma sequência.
Iterable<String> mutateXml(
  String xml, {
  required int seed,
  required int count,
}) sync* {
  final random = Random(seed);
  for (var i = 0; i < count; i++) {
    var s = xml;
    for (var n = 1 + random.nextInt(3); n > 0; n--) {
      final at = random.nextInt(s.length + 1);
      final kind = random.nextInt(3);
      final fragment = _fragments[random.nextInt(_fragments.length)];
      final removed = switch (kind) {
        0 => 0,
        1 => 1 + random.nextInt(8),
        _ => 1,
      };
      s = s.replaceRange(
        at,
        min(at + removed, s.length),
        kind == 1 ? '' : fragment,
      );
    }
    yield s;
  }
}
