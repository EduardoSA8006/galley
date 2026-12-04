// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:galley_benchmark/src/corpus/epub_writer.dart';
import 'package:xml/xml.dart';

import 'epub_package.dart';

/// Resultado de [removeImageOnlyCover].
///
/// [removed] descreve o que saiu (vazio se nada saiu): `document` (caminho no
/// zip), `manifestItems`, `guideReferences` e `navEntries` (arquivo → número de
/// entradas de nav/NCX apagadas).
typedef PreparedBook = ({
  Uint8List bytes,
  String? removedIdref,
  Map<String, Object?> removed,
});

/// Edição de benchmark (§8): tira a capa só de imagem do livro e mais nada.
///
/// O candidato é o primeiro `itemref` linear; sai só se o `<body>` do
/// documento não tem texto e tem pelo menos um `img` ou `svg:image`. Quando
/// sai, sai o documento inteiro, de forma consistente: o arquivo do zip, o
/// `itemref`, o item do manifesto, as `<reference>` do `<guide>` e as entradas
/// de `nav` e NCX que apontam para ele (o `playOrder` do NCX é renumerado).
/// As imagens da capa e todo o resto ficam. Sem candidato válido devolve
/// [epub] intacto e `removedIdref == null`. A saída é determinística
/// (`ZipWriter`: mimetype primeiro e *stored*, o resto com deflate, ordem
/// original). Os arquivos de texto são editados textualmente (em latin1, que
/// preserva qualquer byte): só os trechos apagados mudam.
PreparedBook removeImageOnlyCover(Uint8List epub) {
  final PreparedBook unchanged = (
    bytes: epub,
    removedIdref: null,
    removed: const {},
  );
  final archive = ZipDecoder().decodeBytes(epub);
  final pkg = EpubPackage.open(archive);
  final idref = pkg.firstLinearIdref;
  if (idref == null) return unchanged;
  final docPath = pkg.zipPathOf(idref);
  final doc = docPath == null ? null : archive.findFile(docPath);
  if (doc == null || !_isImageOnly(doc.readBytes()!)) return unchanged;

  final edits = <String, List<int>>{};

  // OPF: itemref, itens do manifesto e referências do guide.
  var opf = latin1.decode(pkg.opfBytes);
  final itemref = _removeMatches(
    opf,
    _itemref,
    (tag) => _attr(tag, 'idref') == idref,
  );
  if (itemref.count == 0) return unchanged;
  opf = itemref.text;
  final items = _removeMatches(
    opf,
    _manifestItem,
    (tag) => _points(tag, pkg.opfPath, docPath!),
  );
  opf = items.text;
  final guide = _removeMatches(
    opf,
    _reference,
    (tag) => _points(tag, pkg.opfPath, docPath!),
  );
  opf = guide.text;
  opf = _removeMatches(opf, _emptyGuide, (_) => true).text;
  edits[pkg.opfPath] = latin1.encode(opf);

  // nav (EPUB 3) e NCX (EPUB 2).
  final navEntries = <String, int>{};
  for (final item in pkg.manifestItems) {
    final isNav = item.properties.contains('nav');
    final isNcx = item.mediaType == 'application/x-dtbncx+xml';
    final file = archive.findFile(item.path);
    if (file == null || (!isNav && !isNcx)) continue;
    var text = latin1.decode(file.readBytes()!);
    final entry = isNcx
        ? _removeMatches(
            text,
            _navPoint,
            (tag) => _points(tag, item.path, docPath!, attr: 'src'),
          )
        : _removeMatches(
            text,
            _leafLi,
            (tag) => _anchors(tag).any((a) => _points(a, item.path, docPath!)),
          );
    if (entry.count == 0) continue;
    text = entry.text;
    if (isNcx) {
      text = _renumberPlayOrder(text, entry.removedPlayOrders);
    } else {
      text = _removeMatches(text, _emptyOl, (_) => true).text;
    }
    navEntries[item.path] = entry.count;
    edits[item.path] = latin1.encode(text);
  }
  _verifyNoReferences(edits, docPath!);

  final files = [
    for (final f in archive.files)
      if (f.isFile && f.name != docPath) f,
  ];
  final ordered = [
    ...files.where((f) => f.name == 'mimetype'),
    ...files.where((f) => f.name != 'mimetype'),
  ];
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add);
  for (final f in ordered) {
    zip.addBytes(
      f.name,
      edits[f.name] ?? f.readBytes()!,
      deflate: f.name != 'mimetype',
    );
  }
  zip.finish();
  return (
    bytes: out.takeBytes(),
    removedIdref: idref,
    removed: {
      'document': docPath,
      'manifestItems': items.count,
      'guideReferences': guide.count,
      'navEntries': navEntries,
    },
  );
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
final RegExp _manifestItem = RegExp(r'<item\b[^>]*?(?:/>|>\s*</item\s*>)');
final RegExp _reference = RegExp(
  r'<reference\b[^>]*?(?:/>|>\s*</reference\s*>)',
);
final RegExp _emptyGuide = RegExp(r'<guide\b[^>]*>\s*</guide\s*>');
final RegExp _emptyOl = RegExp(r'<ol\b[^>]*>\s*</ol\s*>');
final RegExp _leafLi = RegExp(r'<li\b[^>]*>(?:(?!<li\b|</li>)[\s\S])*</li\s*>');
final RegExp _navPoint = RegExp(
  r'<navPoint\b[^>]*>(?:(?!<navPoint\b|</navPoint>)[\s\S])*</navPoint\s*>',
);

String _fromLatin1(String s) =>
    utf8.decode(latin1.encode(s), allowMalformed: true);

/// Valor do atributo [name] em [tag] (decodificado de latin1 para texto).
String? _attr(String tag, String name) {
  final m = RegExp('(?:^|[\\s<])$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')')
      .firstMatch(tag);
  final v = m?.group(1) ?? m?.group(2);
  return v == null ? null : _fromLatin1(v).replaceAll('&amp;', '&');
}

/// [tag] (ou o primeiro `<content>` dentro dele) aponta para o documento
/// [target] visto do arquivo [from].
bool _points(String tag, String from, String target, {String attr = 'href'}) {
  final inner = attr == 'src'
      ? RegExp(r'<content\b[^>]*>').firstMatch(tag)?.group(0) ?? tag
      : tag;
  final value = _attr(inner, attr);
  return value != null &&
      value.isNotEmpty &&
      resolveHref(from, value) == target;
}

Iterable<String> _anchors(String li) =>
    RegExp(r'<a\b[^>]*>').allMatches(li).map((m) => m.group(0)!);

typedef _Removal = ({String text, int count, List<int> removedPlayOrders});

/// Apaga de [text] os trechos de [pattern] aceitos por [test] (e a linha, se
/// o trecho a ocupava sozinho).
_Removal _removeMatches(
  String text,
  RegExp pattern,
  bool Function(String match) test,
) {
  final spans = <(int, int)>[];
  final playOrders = <int>[];
  for (final m in pattern.allMatches(text)) {
    final s = m.group(0)!;
    if (!test(s)) continue;
    spans.add(_lineSpan(text, m.start, m.end));
    final po = RegExp(r'playOrder\s*=\s*"(\d+)"').firstMatch(s)?.group(1);
    if (po != null) playOrders.add(int.parse(po));
  }
  var out = text;
  for (final (start, end) in spans.reversed) {
    out = out.replaceRange(start, end, '');
  }
  return (text: out, count: spans.length, removedPlayOrders: playOrders);
}

/// Estende o trecho [start, end) até a linha inteira se ele a ocupava sozinho.
(int, int) _lineSpan(String text, int start, int end) {
  var s = start;
  while (s > 0 && (text[s - 1] == ' ' || text[s - 1] == '\t')) {
    s--;
  }
  var e = end;
  while (e < text.length && (text[e] == ' ' || text[e] == '\t')) {
    e++;
  }
  final lineStart = s == 0 || text[s - 1] == '\n';
  if (lineStart && text.startsWith('\r\n', e)) return (s, e + 2);
  if (lineStart && e < text.length && text[e] == '\n') return (s, e + 1);
  return (start, end);
}

/// Mantém o `playOrder` do NCX sem lacunas depois de apagar entradas.
String _renumberPlayOrder(String text, List<int> removed) {
  if (removed.isEmpty) return text;
  final gone = removed.toSet();
  return text.replaceAllMapped(
    RegExp(r'(<navPoint\b[^>]*?playOrder\s*=\s*")(\d+)(")'),
    (m) {
      final v = int.parse(m.group(2)!);
      final shift = gone.where((g) => g < v).length;
      return '${m.group(1)}${v - shift}${m.group(3)}';
    },
  );
}

/// Falha se algum OPF/nav/NCX editado ainda aponta para o documento removido
/// (por exemplo, uma entrada de nav com filhos, que não sabemos apagar).
void _verifyNoReferences(Map<String, List<int>> edits, String docPath) {
  edits.forEach((path, bytes) {
    final text = latin1.decode(bytes);
    for (final m in RegExp(
      r'(?:href|src)\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27)',
    ).allMatches(text)) {
      final v = _fromLatin1(m.group(1) ?? m.group(2)!).replaceAll('&amp;', '&');
      if (resolveHref(path, v) == docPath) {
        throw FormatException(
          '$path ainda aponta para $docPath depois da edição '
          '(entrada com filhos?).',
        );
      }
    }
  });
}
