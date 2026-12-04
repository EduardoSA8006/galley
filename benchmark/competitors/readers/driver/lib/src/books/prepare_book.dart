// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:galley_benchmark/src/corpus/epub_writer.dart';
import 'package:xml/xml.dart';

import 'epub_package.dart';

/// Resultado de [removeImageOnlyCover].
typedef PreparedBook = ({Uint8List bytes, String? removedIdref});

/// Edição de benchmark (§8): tira do spine a capa só de imagem e mais nada.
///
/// O candidato é o primeiro `itemref` linear; sai só se o `<body>` do
/// documento não tem texto e tem pelo menos um `img` ou `svg:image`. Sem
/// candidato válido devolve [epub] intacto e `removedIdref == null`. A saída é
/// determinística (`ZipWriter`: mimetype primeiro e *stored*, o resto com
/// deflate, ordem original).
PreparedBook removeImageOnlyCover(Uint8List epub) {
  final archive = ZipDecoder().decodeBytes(epub);
  final pkg = EpubPackage.open(archive);
  final idref = pkg.firstLinearIdref;
  if (idref == null) return (bytes: epub, removedIdref: null);
  final docPath = pkg.zipPathOf(idref);
  final doc = docPath == null ? null : archive.findFile(docPath);
  if (doc == null || !_isImageOnly(doc.readBytes()!)) {
    return (bytes: epub, removedIdref: null);
  }

  final newOpf = _removeItemref(pkg.opfBytes, idref);
  if (newOpf == null) return (bytes: epub, removedIdref: null);

  final files = [
    for (final f in archive.files)
      if (f.isFile) f,
  ];
  final ordered = [
    ...files.where((f) => f.name == 'mimetype'),
    ...files.where((f) => f.name != 'mimetype'),
  ];
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add);
  for (final f in ordered) {
    final data = f.name == pkg.opfPath ? newOpf : f.readBytes()!;
    zip.addBytes(f.name, data, deflate: f.name != 'mimetype');
  }
  zip.finish();
  return (bytes: out.takeBytes(), removedIdref: idref);
}

bool _isImageOnly(List<int> bytes) {
  final XmlDocument xml;
  try {
    xml = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
  } on XmlException {
    return false;
  }
  final body = xml.findAllElements('body').firstOrNull;
  if (body == null) return false;
  var hasImage = false;
  for (final node in body.descendants) {
    if (node is XmlElement) {
      final n = node.name.local;
      if (n == 'img' || n == 'image') hasImage = true;
    } else if ((node is XmlText || node is XmlCDATA) &&
        node.value!.trim().isNotEmpty) {
      final parent = node.parent;
      if (parent is XmlElement &&
          (parent.name.local == 'script' || parent.name.local == 'style')) {
        continue;
      }
      return false;
    }
  }
  return hasImage;
}

final RegExp _itemref = RegExp(r'<itemref\b[^>]*?(?:/>|>\s*</itemref\s*>)');

/// Apaga só o elemento `itemref` de [idref] (e a linha, se ele a ocupava
/// sozinho); o resto do OPF fica byte a byte (edição em latin1, que preserva
/// qualquer byte).
Uint8List? _removeItemref(List<int> opf, String idref) {
  final text = latin1.decode(opf);
  final needle = RegExp.escape(latin1.decode(utf8.encode(idref)));
  final attr = RegExp('\\bidref\\s*=\\s*(?:"$needle"|\'$needle\')');
  for (final m in _itemref.allMatches(text)) {
    if (!attr.hasMatch(m.group(0)!)) continue;
    var start = m.start;
    var end = m.end;
    var s = start;
    while (s > 0 && (text[s - 1] == ' ' || text[s - 1] == '\t')) {
      s--;
    }
    var e = end;
    while (e < text.length && (text[e] == ' ' || text[e] == '\t')) {
      e++;
    }
    final lineStart = s == 0 || text[s - 1] == '\n';
    if (lineStart && text.startsWith('\r\n', e)) {
      start = s;
      end = e + 2;
    } else if (lineStart && e < text.length && text[e] == '\n') {
      start = s;
      end = e + 1;
    }
    return Uint8List.fromList(latin1.encode(text.replaceRange(start, end, '')));
  }
  return null;
}
