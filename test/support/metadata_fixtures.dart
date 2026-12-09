import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/features/container/data/zip/crc32.dart';

import 'epub_builder.dart';

// Fixtures sintéticas dos casos reais de metadados e capa (apenas uso em
// testes). Os textos são genéricos: nada vem dos livros reais.

// --- Imagens falsas: só o cabeçalho que o farejo lê, sem decodificação. ---

/// JPEG mínimo (SOI, [APP1 Exif], SOF0 com [w]×[h], EOI), sem dados de
/// imagem. Com [exif] há um segmento `FF E1` antes do `FF C0`.
Uint8List fakeJpeg(int w, int h, {bool exif = false}) {
  final out = BytesBuilder()..add([0xFF, 0xD8]);
  if (exif) {
    final payload = [...ascii.encode('Exif'), 0, 0, ...List.filled(16, 0)];
    out
      ..add([0xFF, 0xE1])
      ..add(_u16(payload.length + 2))
      ..add(payload);
  }
  out
    ..add([0xFF, 0xC0])
    ..add(_u16(17))
    ..addByte(8)
    ..add(_u16(h))
    ..add(_u16(w))
    ..addByte(3)
    ..add([1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1])
    ..add([0xFF, 0xD9]);
  return out.toBytes();
}

/// PNG mínimo (assinatura e `IHDR` de [w]×[h]); com [alpha] o tipo de cor é 6
/// (RGBA), senão 2 (RGB).
Uint8List fakePng(int w, int h, {bool alpha = false}) {
  final ihdr = BytesBuilder()
    ..add(_u32(w))
    ..add(_u32(h))
    ..add([8, alpha ? 6 : 2, 0, 0, 0]);
  final type = ascii.encode('IHDR');
  final body = [...type, ...ihdr.toBytes()];
  return (BytesBuilder()
        ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(_u32(13))
        ..add(body)
        ..add(_u32(crc32(body)))
        ..add(_u32(0))
        ..add(ascii.encode('IEND'))
        ..add(_u32(crc32(ascii.encode('IEND')))))
      .toBytes();
}

/// WebP mínimo: `RIFF`/`WEBP` com um chunk `VP8X` de [w]×[h].
Uint8List fakeWebp(int w, int h) {
  final chunk = BytesBuilder()
    ..add(ascii.encode('VP8X'))
    ..add(_u32le(10))
    ..add([0, 0, 0, 0])
    ..add(_u24le(w - 1))
    ..add(_u24le(h - 1));
  final payload = [...ascii.encode('WEBP'), ...chunk.toBytes()];
  return (BytesBuilder()
        ..add(ascii.encode('RIFF'))
        ..add(_u32le(payload.length))
        ..add(payload))
      .toBytes();
}

List<int> _u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];
List<int> _u32(int v) => [..._u16(v >> 16), ..._u16(v & 0xFFFF)];
List<int> _u32le(int v) => _u32(v).reversed.toList();
List<int> _u24le(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF];

// --- Peças comuns. ---

const _xhtmlNs = 'xmlns="http://www.w3.org/1999/xhtml"';
const _epubNs = 'xmlns:epub="http://www.idpf.org/2007/ops"';

String _page(String body, {String title = 'Página', String ns = _xhtmlNs}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html $ns lang="pt-BR"><head><title>$title</title></head>'
    '<body>$body</body></html>';

String _nav(String ns) => _page(
  '<nav epub:type="toc"><ol><li><a href="Text/ch1.xhtml">Capítulo</a></li>'
  '</ol></nav>',
  title: 'Sumário',
  ns: '$_xhtmlNs $_epubNs',
);

const _chapter = '<p>Texto do capítulo.</p>';

String _item(String id, String href, String type, [String properties = '']) =>
    '<item id="$id" href="$href" media-type="$type"'
    '${properties.isEmpty ? '' : ' properties="$properties"'}/>';

const _xhtml = 'application/xhtml+xml';

/// Metadado `dc:creator` com papel e ordem de exibição (EPUB 3).
String _creator(String id, String name, String role, int seq) =>
    '<dc:creator id="$id">$name</dc:creator>'
    '<meta refines="#$id" property="role" scheme="marc:relators">$role</meta>'
    '<meta refines="#$id" property="display-seq">$seq</meta>';

// --- Casos. ---

/// EPUB 3 sem capa declarada: quatro criadores (`aut`/`ill`/`trl`/`edt`),
/// identificador `urn:uuid` com `identifier-type` 15 (ONIX) e primeira página
/// do spine com uma `<img>` de 1400×2000 (a "capa" só pelo conteúdo).
Uint8List misfitEpub() {
  final cover = _page(
    '<img src="../Images/Cover.jpg" alt="Capa"/>'
    '<!-- ${'x' * 410} -->',
    title: 'Capa',
  );
  final opf = opf3(
    title: 'Título B',
    identifier: 'urn:uuid:12345678-1234-1234-1234-123456789abc',
    manifest: [
      _item('nav', 'nav.xhtml', _xhtml, 'nav'),
      _item('cover', 'Text/cover.xhtml', _xhtml),
      _item('ch1', 'Text/ch1.xhtml', _xhtml),
      _item('img', 'Images/Cover.jpg', 'image/jpeg'),
    ].join(),
    spine: '<itemref idref="cover"/><itemref idref="ch1"/>',
    extraMetadata: [
      _creator('c1', 'Autor A', 'aut', 1),
      _creator('c2', 'Autor B', 'ill', 2),
      _creator('c3', 'Autor C', 'trl', 3),
      _creator('c4', 'Autor D', 'edt', 4),
      '<meta refines="#bookid" property="identifier-type" '
          'scheme="onix:codelist5">15</meta>',
    ].join(),
  );
  return buildEpub({
    'OEBPS/content.opf': opf,
    'OEBPS/nav.xhtml': _nav(_epubNs),
    'OEBPS/Text/cover.xhtml': cover,
    'OEBPS/Text/ch1.xhtml': _page(_chapter),
    'OEBPS/Images/Cover.jpg': fakeJpeg(1400, 2000),
  });
}

/// EPUB 3 sem `dc:language` (idioma só em `xml:lang` do `<package>`), com
/// coleção/série `Shadow Slave` nº 2, tradutor, página de capa com título e
/// autor em texto (268 caracteres) e a imagem de capa sem extensão, declarada
/// `image/jpeg` mas com bytes WebP.
Uint8List shadowSlaveEpub() {
  const title = 'Título B';
  const author = 'Autor A';
  final pad = 'z' * (268 - title.length - author.length);
  final cover = _page(
    '<img alt="Capa" class="cover-image" src="../Images/cover_image"/>'
    '<h1>$title</h1><p>$author</p><p>$pad</p>',
    title: 'Capa',
  );
  final opf = opf3(
    title: title,
    language: null,
    packageAttrs: 'xml:lang="pt-BR"',
    manifest: [
      _item('nav', 'nav.xhtml', _xhtml, 'nav'),
      _item('cover', 'Text/cover_title.xhtml', _xhtml),
      _item('ch1', 'Text/ch1.xhtml', _xhtml),
      _item('cover_image', 'Images/cover_image', 'image/jpeg'),
    ].join(),
    spine: '<itemref idref="cover"/><itemref idref="ch1"/>',
    extraMetadata: [
      '<dc:creator id="a1">$author</dc:creator>',
      '<dc:contributor id="t1">Tradutor E</dc:contributor>'
          '<meta refines="#t1" property="role" scheme="marc:relators">trl'
          '</meta>',
      '<meta id="col" property="belongs-to-collection">Shadow Slave</meta>'
          '<meta refines="#col" property="collection-type">series</meta>'
          '<meta refines="#col" property="group-position">2</meta>',
      '<meta name="calibre:series" content="Shadow Slave"/>',
      '<meta name="calibre:series_index" content="2.0"/>',
    ].join(),
  );
  return buildEpub({
    'OEBPS/content.opf': opf,
    'OEBPS/nav.xhtml': _nav(_epubNs),
    'OEBPS/Text/cover_title.xhtml': cover,
    'OEBPS/Text/ch1.xhtml': _page(_chapter),
    'OEBPS/Images/cover_image': fakeWebp(1000, 1500),
  });
}

/// EPUB 3 no estilo Standard Ebooks: capa `images/cover.jpg` (com
/// `cover-image` só se [declaredCover]), página de rosto com uma única
/// `<img>` PNG (com `epub:type="titlepage"` só se [titlepageMarked]),
/// `dc:description` com HTML escapado (incluindo `&amp;amp;`),
/// `se:long-description` e três `schema:accessibilityFeature`.
Uint8List standardEbooksEpub({
  bool declaredCover = true,
  bool titlepageMarked = true,
}) {
  final titlepage = _page(
    '<section${titlepageMarked ? ' epub:type="titlepage"' : ''}>'
    '<img src="../images/titlepage.png" alt="Título B"/></section>',
    title: 'Rosto',
    ns: '$_xhtmlNs $_epubNs',
  );
  final opf = opf3(
    title: 'Título B',
    language: 'en-GB',
    packageAttrs: 'prefix="schema: http://schema.org/ se: https://standardebooks.org/vocab/1.0"',
    manifest: [
      _item('nav', 'toc.xhtml', _xhtml, 'nav'),
      _item('titlepage', 'text/titlepage.xhtml', _xhtml),
      _item('ch1', 'text/ch1.xhtml', _xhtml),
      _item(
        'cover',
        'images/cover.jpg',
        'image/jpeg',
        declaredCover ? 'cover-image' : '',
      ),
      _item('tp-img', 'images/titlepage.png', 'image/png'),
    ].join(),
    spine: '<itemref idref="titlepage"/><itemref idref="ch1"/>',
    extraMetadata: [
      '<dc:creator id="a1">Autor A</dc:creator>',
      '<dc:description id="description">&lt;p&gt;Um resumo &amp;amp; '
          'outro.&lt;/p&gt;</dc:description>',
      '<meta property="se:long-description" refines="#description">'
          '&lt;p&gt;Descrição longa &amp;amp; completa.&lt;/p&gt;</meta>',
      '<meta property="schema:accessibilityFeature">tableOfContents</meta>',
      '<meta property="schema:accessibilityFeature">readingOrder</meta>',
      '<meta property="schema:accessibilityFeature">structuralNavigation'
          '</meta>',
    ].join(),
  );
  return buildEpub({
    'OEBPS/content.opf': opf,
    'OEBPS/toc.xhtml': _nav(_epubNs).replaceAll('Text/', 'text/'),
    'OEBPS/text/titlepage.xhtml': titlepage,
    'OEBPS/text/ch1.xhtml': _page(_chapter),
    'OEBPS/images/cover.jpg': fakeJpeg(1400, 2100),
    'OEBPS/images/titlepage.png': fakePng(1400, 790, alpha: true),
  });
}

/// EPUB 2 com NCX no estilo Project Gutenberg: duas `dc:date`
/// (`conversion` antes de `publication`), só um `dc:contributor` com
/// `opf:role="com"`, `dc:identifier opf:scheme="URI"` e `guide` `cover`
/// apontando para `wrap0000.xhtml` (uma `<img>` de `images/cover.jpg`).
Uint8List gutenbergEpub() {
  final opf = opf2(
    title: 'Título B',
    identifier: 'http://example.org/ebooks/1',
    identifierAttrs: 'opf:scheme="URI"',
    packageAttrs: 'xmlns:opf="http://www.idpf.org/2007/opf"',
    manifest: [
      _item('ncx', 'toc.ncx', 'application/x-dtbncx+xml'),
      _item('wrap', 'wrap0000.xhtml', _xhtml),
      _item('ch1', 'ch1.xhtml', _xhtml),
      _item('cover', 'images/cover.jpg', 'image/jpeg'),
    ].join(),
    spine: '<itemref idref="wrap"/><itemref idref="ch1"/>',
    spineAttrs: 'toc="ncx"',
    extraMetadata: [
      '<dc:contributor opf:role="com">Autor C</dc:contributor>',
      '<dc:date opf:event="conversion">2024-05-03T10:00:00+00:00</dc:date>',
      '<dc:date opf:event="publication">1998-01-01</dc:date>',
    ].join(),
  );
  // O guide vem depois do spine, fora do alcance de opf2.
  final withGuide = opf.replaceFirst(
    '</package>',
    '<guide><reference type="cover" title="Capa" href="wrap0000.xhtml"/>'
        '</guide></package>',
  );
  const ncx =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
      '<head><meta name="dtb:uid" content="http://example.org/ebooks/1"/>'
      '</head><docTitle><text>Título B</text></docTitle><navMap>'
      '<navPoint id="n1" playOrder="1"><navLabel><text>Capítulo</text>'
      '</navLabel><content src="ch1.xhtml"/></navPoint></navMap></ncx>';
  return buildEpub({
    'OEBPS/content.opf': withGuide,
    'OEBPS/toc.ncx': ncx,
    'OEBPS/wrap0000.xhtml': _page('<div><img src="images/cover.jpg"/></div>'),
    'OEBPS/ch1.xhtml': _page(_chapter),
    'OEBPS/images/cover.jpg': fakeJpeg(600, 900),
  });
}

/// EPUB 3 com título, autor e `cover-image`, protegido por DRM:
/// `META-INF/rights.xml` e `META-INF/encryption.xml` cifrando o capítulo com
/// `aes128-cbc`. Abrir lança `DrmProtectedException`.
Uint8List drmEpub() {
  final opf = opf3(
    title: 'Título B',
    manifest: [
      _item('nav', 'nav.xhtml', _xhtml, 'nav'),
      _item('ch1', 'Text/ch1.xhtml', _xhtml),
      _item('cover', 'Images/cover.jpg', 'image/jpeg', 'cover-image'),
    ].join(),
    spine: '<itemref idref="ch1"/>',
    extraMetadata: '<dc:creator>Autor A</dc:creator>',
  );
  const encryption =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
      'xmlns:enc="http://www.w3.org/2001/04/xmlenc#"><enc:EncryptedData>'
      '<enc:EncryptionMethod '
      'Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>'
      '<enc:CipherData><enc:CipherReference URI="OEBPS/Text/ch1.xhtml"/>'
      '</enc:CipherData></enc:EncryptedData></encryption>';
  return buildEpub({
    'OEBPS/content.opf': opf,
    'OEBPS/nav.xhtml': _nav(_epubNs),
    'OEBPS/Text/ch1.xhtml': _page(_chapter),
    'OEBPS/Images/cover.jpg': fakeJpeg(600, 900),
    'META-INF/rights.xml': '<rights/>',
    'META-INF/encryption.xml': encryption,
  });
}

/// EPUB 3 com quatro páginas de capa declaradas, nesta ordem: `p1.xhtml`
/// (`cover-image` num XHTML), `p2.xhtml` (`meta name="cover"`), `p3.xhtml`
/// (guide `cover`) e `p4.xhtml` (guide `other.ms-coverimage-standard`).
///
/// As [failing] primeiras não têm imagem (só texto); as demais até a
/// terceira têm uma `<img>` única de `Images/c<n>.jpg` (600×900); a quarta
/// só tem imagem se [fourthValid]. Serve ao teto de páginas XHTML (abertura
/// lê 1, `readCover` até 3).
Uint8List coverPagesEpub({int failing = 3, bool fourthValid = true}) {
  bool valid(int n) => n <= 3 ? n > failing : fourthValid;
  String page(int n) => _page(
    valid(n)
        ? '<img src="../Images/c$n.jpg"/>'
        : '<p>Página $n sem imagem.</p>',
    title: 'Capa $n',
  );
  final opf =
      opf3(
        title: 'Título B',
        manifest: [
          _item('nav', 'nav.xhtml', _xhtml, 'nav'),
          _item('p1', 'Text/p1.xhtml', _xhtml, 'cover-image'),
          _item('p2', 'Text/p2.xhtml', _xhtml),
          _item('p3', 'Text/p3.xhtml', _xhtml),
          _item('p4', 'Text/p4.xhtml', _xhtml),
          _item('ch1', 'Text/ch1.xhtml', _xhtml),
          for (var n = 1; n <= 4; n++)
            _item('c$n', 'Images/c$n.jpg', 'image/jpeg'),
        ].join(),
        spine: '<itemref idref="ch1"/>',
        extraMetadata: '<meta name="cover" content="p2"/>',
      ).replaceFirst(
        '</package>',
        '<guide><reference type="cover" href="Text/p3.xhtml"/>'
            '<reference type="other.ms-coverimage-standard" '
            'href="Text/p4.xhtml"/></guide></package>',
      );
  return buildEpub({
    'OEBPS/content.opf': opf,
    'OEBPS/nav.xhtml': _nav(_epubNs),
    for (var n = 1; n <= 4; n++) 'OEBPS/Text/p$n.xhtml': page(n),
    'OEBPS/Text/ch1.xhtml': _page(_chapter),
    for (var n = 1; n <= 4; n++) 'OEBPS/Images/c$n.jpg': fakeJpeg(600, 900),
  });
}
