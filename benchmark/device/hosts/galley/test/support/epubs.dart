import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Texto da página certa dos testes, com mais de 40 caracteres.
const String goodText = 'A lanterna do farol acendeu antes da chuva chegar.';

/// EPUB com um item de spine por entrada de [chapters], o corpo XHTML de
/// cada um; `null` declara o capítulo e deixa o arquivo fora do zip. Leva
/// `ponto.png`, para página só com imagem.
Uint8List tinyEpub({required List<String?> chapters}) {
  final ids = [for (var i = 0; i < chapters.length; i++) 'c$i'];
  final zip = Archive();
  void add(String name, List<int> bytes) =>
      zip.addFile(ArchiveFile(name, bytes.length, bytes));

  add('mimetype', utf8.encode('application/epub+zip'));
  add(
    'META-INF/container.xml',
    utf8.encode(
      '<?xml version="1.0"?><container version="1.0" '
      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
      '<rootfile full-path="book.opf" '
      'media-type="application/oebps-package+xml"/></rootfiles></container>',
    ),
  );
  add(
    'book.opf',
    utf8.encode(
      '<?xml version="1.0"?><package version="3.0" unique-identifier="id" '
      'xmlns="http://www.idpf.org/2007/opf"><metadata '
      'xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:identifier id="id">teste</dc:identifier><dc:title>Teste</dc:title>'
      '<dc:language>pt</dc:language></metadata><manifest>'
      '<item id="img" href="ponto.png" media-type="image/png"/>'
      '${[for (final id in ids) '<item id="$id" href="$id.xhtml" media-type="application/xhtml+xml"/>'].join()}'
      '</manifest><spine>'
      '${[for (final id in ids) '<itemref idref="$id"/>'].join()}'
      '</spine></package>',
    ),
  );
  add(
    'ponto.png',
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
      'hgGAWjR9awAAAABJRU5ErkJggg==',
    ),
  );
  for (final (i, body) in chapters.indexed) {
    if (body == null) continue;
    add(
      '${ids[i]}.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title>'
        '</head><body>$body</body></html>',
      ),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(zip));
}
