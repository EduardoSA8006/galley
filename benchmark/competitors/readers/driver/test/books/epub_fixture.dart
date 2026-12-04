// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley_benchmark/src/corpus/epub_writer.dart';

/// OPF de fixture: uma capa (`cover`) e um capítulo, um `itemref` por linha.
String fixtureOpf({String spineAttrs = '', String metaExtra = ''}) =>
    '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="id">x</dc:identifier>
    <dc:title>T</dc:title>
    <dc:language>en</dc:language>
$metaExtra  </metadata>
  <manifest>
    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="css" href="s.css" media-type="text/css"/>
  </manifest>
  <spine$spineAttrs>
    <itemref idref="cover"/>
    <itemref idref="c1"/>
  </spine>
</package>
''';

String xhtml(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:svg="http://www.w3.org/2000/svg" '
    'xmlns:xlink="http://www.w3.org/1999/xlink">'
    '<head><title>t</title></head><body>$body</body></html>';

/// Monta um EPUB mínimo: `mimetype` primeiro (stored), o resto com deflate.
Uint8List buildEpub({
  required String coverBody,
  String? opf,
  String css = 'p { margin: 0 }',
}) {
  final out = BytesBuilder(copy: false);
  ZipWriter(out.add)
    ..addBytes('mimetype', utf8.encode('application/epub+zip'), deflate: false)
    ..addBytes(
      'META-INF/container.xml',
      utf8.encode(
        '<?xml version="1.0"?><container version="1.0" '
        'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
        '<rootfile full-path="OEBPS/content.opf" '
        'media-type="application/oebps-package+xml"/></rootfiles></container>',
      ),
    )
    ..addBytes('OEBPS/content.opf', utf8.encode(opf ?? fixtureOpf()))
    ..addBytes('OEBPS/cover.xhtml', utf8.encode(xhtml(coverBody)))
    ..addBytes('OEBPS/c1.xhtml', utf8.encode(xhtml('<p>Capítulo um</p>')))
    ..addBytes('OEBPS/s.css', utf8.encode(css))
    ..addBytes('OEBPS/img.png', List<int>.generate(300, (i) => i % 251))
    ..finish();
  return out.takeBytes();
}
