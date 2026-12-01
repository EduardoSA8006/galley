import 'package:galley/src/features/container/domain/epub_book.dart';

import 'epub_builder.dart';
import 'layout_fixture.dart' show wordsForLines;

export 'layout_fixture.dart' show wordsForLines;

/// Caminho do capítulo [spine] (0-based) nos livros de [readerBook].
String readerChapterPath(int spine) => 'OEBPS/ch$spine.xhtml';

/// Caminho da folha do livro de [readerBook].
const String readerStylePath = 'OEBPS/style.css';

/// Documento XHTML de capítulo com a folha do livro ligada e [body].
String readerChapter(String body, {String head = ''}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>c</title>'
    '<link rel="stylesheet" type="text/css" href="style.css"/>$head</head>'
    '<body>$body</body></html>';

/// Livro de teste do leitor, sobre o `buildEpub`: [chapters] capítulos
/// (`OEBPS/ch0.xhtml`, …) de um parágrafo com [linesPerChapter] linhas
/// ([wordsForLines]) cada, todos ligados à folha `OEBPS/style.css` com
/// [css].
///
/// [extra] acrescenta arquivos ao zip (caminho → `String` ou `List<int>`)
/// ou substitui os gerados (ex.: um capítulo com outro conteúdo). Cada
/// arquivo novo fora de `META-INF/` entra no manifest com o tipo pela
/// extensão (`.xhtml`, `.css`, `.png`, `.jpg`, `.svg`, `.otf`, `.ttf`,
/// `.woff`, `.woff2`); os que não são capítulos não entram no spine.
Future<EpubBook> readerBook({
  int chapters = 3,
  int linesPerChapter = 100,
  String css = '',
  Map<String, Object> extra = const {},
}) {
  final files = <String, Object>{
    readerStylePath: css,
    for (var i = 0; i < chapters; i++)
      readerChapterPath(i): readerChapter(
        '<p>${wordsForLines(linesPerChapter)}</p>',
      ),
  };
  final generated = files.keys.toSet();
  final manifest = StringBuffer()
    ..write('<item id="css" href="style.css" media-type="text/css"/>');
  for (var i = 0; i < chapters; i++) {
    manifest.write(
      '<item id="c$i" href="ch$i.xhtml" '
      'media-type="application/xhtml+xml"/>',
    );
  }
  var n = 0;
  for (final path in extra.keys) {
    if (generated.contains(path) || path.startsWith('META-INF/')) continue;
    if (!path.startsWith('OEBPS/')) continue;
    final type = _mediaTypeOf(path);
    if (type == null) continue;
    manifest.write(
      '<item id="x${n++}" href="${path.substring('OEBPS/'.length)}" '
      'media-type="$type"/>',
    );
  }
  files
    ..addAll(extra)
    ..['OEBPS/content.opf'] = opf3(
      manifest: manifest.toString(),
      spine: [for (var i = 0; i < chapters; i++) '<itemref idref="c$i"/>']
          .join(),
    );
  return EpubBook.fromBytes(buildEpub(files));
}

String? _mediaTypeOf(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  return switch (path.substring(dot + 1).toLowerCase()) {
    'xhtml' => 'application/xhtml+xml',
    'css' => 'text/css',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'svg' => 'image/svg+xml',
    'otf' => 'font/otf',
    'ttf' => 'font/ttf',
    'woff' => 'font/woff',
    'woff2' => 'font/woff2',
    _ => null,
  };
}
