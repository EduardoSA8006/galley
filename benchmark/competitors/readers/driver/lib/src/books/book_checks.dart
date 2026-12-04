import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'epub_package.dart';

final RegExp _verticalMode = RegExp(
  r'writing-mode\s*:\s*vertical-',
  caseSensitive: false,
);

/// O EPUB declara escrita vertical (§8): `writing-mode` (ou as variantes
/// `-epub-`/`-webkit-`) com `vertical-*` em qualquer CSS ou atributo `style`,
/// ou `<meta name="primary-writing-mode" content="vertical-…">` no OPF.
bool declaresVerticalWriting(Uint8List epub) {
  final archive = ZipDecoder().decodeBytes(epub);
  for (final f in archive.files) {
    if (!f.isFile) continue;
    final name = f.name.toLowerCase();
    final isCss = name.endsWith('.css');
    final isMarkup =
        name.endsWith('.xhtml') ||
        name.endsWith('.html') ||
        name.endsWith('.htm') ||
        name.endsWith('.opf') ||
        name.endsWith('.svg');
    if (!isCss && !isMarkup) continue;
    final text = utf8.decode(f.readBytes()!, allowMalformed: true);
    if (_verticalMode.hasMatch(text)) return true;
    if (name.endsWith('.opf') && _opfDeclaresVertical(text)) return true;
  }
  return false;
}

bool _opfDeclaresVertical(String opf) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(opf);
  } on XmlException {
    return false;
  }
  for (final meta in doc.findAllElements('meta')) {
    final name = meta.getAttribute('name') ?? meta.getAttribute('property');
    if (name != 'primary-writing-mode') continue;
    final value = (meta.getAttribute('content') ?? meta.innerText)
        .trim()
        .toLowerCase();
    if (value.startsWith('vertical-')) return true;
  }
  return false;
}

/// `page-progression-direction` do `<spine>` (`rtl`, `ltr`) ou `null`.
String? pageProgressionDirection(Uint8List epub) {
  final pkg = EpubPackage.open(ZipDecoder().decodeBytes(epub));
  final value = pkg.spine.getAttribute('page-progression-direction')?.trim();
  return (value == null || value.isEmpty) ? null : value.toLowerCase();
}
