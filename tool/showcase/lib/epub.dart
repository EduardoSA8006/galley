/// EPUB 3 mínimo de uma cena de vitrine: `mimetype` armazenado e primeiro,
/// `META-INF/container.xml`, OPF, documento de navegação e um XHTML.
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'scenes.dart';

/// Línguas escritas da direita para a esquerda entre as das cenas.
const Set<String> _rtlLanguages = {'ar', 'he'};

/// Escapa texto para conteúdo e atributos XML.
String _xml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Monta o EPUB 3 da [scene] (bytes de um ZIP).
Uint8List buildSceneEpub(ShowcaseScene scene) {
  final lang = scene.lang;
  final rtl = _rtlLanguages.contains(lang.split('-').first);
  final dir = rtl ? 'rtl' : 'ltr';
  final title = _xml('Galley showcase: ${scene.name}');

  const container =
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<container version="1.0" '
      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="OEBPS/content.opf" '
      'media-type="application/oebps-package+xml"/></rootfiles>'
      '</container>';

  final opf =
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
      'unique-identifier="uid" xml:lang="$lang" dir="$dir">'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:identifier id="uid">urn:galley:showcase:${scene.name}'
      '</dc:identifier>'
      '<dc:title>$title</dc:title>'
      '<dc:language>$lang</dc:language>'
      '<meta property="dcterms:modified">2026-12-09T00:00:00Z</meta>'
      '</metadata>'
      '<manifest>'
      '<item id="nav" href="nav.xhtml" '
      'media-type="application/xhtml+xml" properties="nav"/>'
      '<item id="css" href="style.css" media-type="text/css"/>'
      '<item id="c1" href="chapter.xhtml" '
      'media-type="application/xhtml+xml"/>'
      '</manifest>'
      '<spine page-progression-direction="$dir">'
      '<itemref idref="c1"/>'
      '</spine>'
      '</package>';

  final nav =
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://www.idpf.org/2007/ops" '
      'lang="$lang" xml:lang="$lang" dir="$dir">'
      '<head><title>$title</title></head>'
      '<body><nav epub:type="toc"><ol>'
      '<li><a href="chapter.xhtml">$title</a></li>'
      '</ol></nav></body></html>';

  final chapter =
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'lang="$lang" xml:lang="$lang" dir="$dir">'
      '<head><title>$title</title>'
      '<link rel="stylesheet" type="text/css" href="style.css"/></head>'
      '<body>${scene.xhtmlBody}</body></html>';

  final archive = Archive()
    ..add(
      ArchiveFile.string('mimetype', 'application/epub+zip')
        ..compression = CompressionType.none,
    )
    ..add(ArchiveFile.string('META-INF/container.xml', container))
    ..add(ArchiveFile.string('OEBPS/content.opf', opf))
    ..add(ArchiveFile.string('OEBPS/nav.xhtml', nav))
    ..add(ArchiveFile.string('OEBPS/style.css', scene.css))
    ..add(ArchiveFile.string('OEBPS/chapter.xhtml', chapter));
  return ZipEncoder().encodeBytes(archive);
}
