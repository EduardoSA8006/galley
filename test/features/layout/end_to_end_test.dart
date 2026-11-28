// Ponta a ponta do layout (Task 17): um EPUB montado por `buildEpub` com 3
// capítulos (texto em português com `hyphens: auto`, tabela, float, imagem
// PNG, lista e `@font-face`) aberto pelo SP2, cada capítulo lido por
// `parseDocumentBytes` (SP3) e estilizado por `styleDocument` (SP4) no
// provedor do [BookPaginator]; os três modos de leitura paginam até
// `complete` sem nenhum diagnóstico `error`, com a fonte do `@font-face`
// carregada, coordenadas finitas e a conservação de elementos
// ([checkConservation]) em todas as páginas de cada capítulo.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/data/epub_resources.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../support/conservation.dart';
import '../../support/epub_builder.dart';
import '../../support/page_checks.dart';
import '../../support/real_fonts.dart';

Uint8List _be32(int v) =>
    Uint8List.fromList([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);

/// Cabeçalho PNG (assinatura + IHDR) de [w] × [h]: o layout só lê as
/// dimensões.
Uint8List _png(int w, int h) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, ...'IHDR'.codeUnits, ..._be32(w), ..._be32(h), 8, 2, 0, 0, 0,
]);

const String _css = '''
@font-face {
  font-family: "Livro";
  src: url(../fonts/livro.ttf) format("truetype");
}
body { font-family: "Livro", serif; margin: 0 }
p { hyphens: auto; text-align: justify; margin: 0 0 0.5em }
table { border-collapse: collapse }
td, th { border: 1px solid #333; padding: 2px }
.lado { float: right; width: 40%; background: #eee; margin: 0 0 0 1em }
ul { padding-left: 1.5em }
''';

const String _palavras =
    'A responsabilidade extraordinariamente constitucional das '
    'paralelepípedos acompanhou o desenvolvimento independentemente da '
    'compreensão internacionalizada dos leitores brasileiros, que '
    'atravessaram as madrugadas lendo histórias inconstitucionalíssimas.';

String _paras(int n) =>
    List.generate(n, (i) => '<p>$i. $_palavras $_palavras</p>').join();

String _xhtml(String title, String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR" '
    'xml:lang="pt-BR"><head><title>$title</title>'
    '<link rel="stylesheet" type="text/css" href="../css/livro.css"/>'
    '</head><body>$body</body></html>';

/// Os três capítulos.
final Map<String, String> _chapters = {
  'OEBPS/text/c1.xhtml': _xhtml(
    'Um',
    '<h1>Capítulo um</h1>${_paras(12)}'
        '<ul>${List.generate(8, (i) => '<li>Item $i da lista de compras</li>').join()}</ul>'
        '${_paras(6)}',
  ),
  'OEBPS/text/c2.xhtml': _xhtml(
    'Dois',
    '<h1>Capítulo dois</h1>'
        '<div class="lado"><p>Nota ao lado: $_palavras</p></div>'
        '${_paras(8)}'
        '<table><tr><th>Nome</th><th>Descrição</th><th>Valor</th></tr>'
        '${List.generate(30, (i) => '<tr><td>Linha $i</td><td>$_palavras</td><td>${i * 3}</td></tr>').join()}'
        '</table>${_paras(4)}',
  ),
  'OEBPS/text/c3.xhtml': _xhtml(
    'Três',
    '<h1>Capítulo três</h1>${_paras(3)}'
        '<p><img src="../images/figura.png" alt="Figura"/></p>'
        '${_paras(5)}'
        '<p>Em linha <img src="../images/figura.png" alt="mini" '
        'style="height:1em"/> no meio do texto.</p>${_paras(3)}',
  ),
};

Uint8List _epub() => buildEpub({
  'OEBPS/content.opf': opf3(
    manifest:
        '<item id="c1" href="text/c1.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="c2" href="text/c2.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="c3" href="text/c3.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="css" href="css/livro.css" media-type="text/css"/>'
        '<item id="img" href="images/figura.png" media-type="image/png"/>'
        '<item id="font" href="fonts/livro.ttf" media-type="font/ttf"/>'
        '<item id="nav" href="nav.xhtml" properties="nav" '
        'media-type="application/xhtml+xml"/>',
    spine: '<itemref idref="c1"/><itemref idref="c2"/><itemref idref="c3"/>',
  ),
  'OEBPS/nav.xhtml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>N</title>'
      '</head><body><nav epub:type="toc"><ol>'
      '<li><a href="text/c1.xhtml">Um</a></li>'
      '<li><a href="text/c2.xhtml">Dois</a></li>'
      '<li><a href="text/c3.xhtml">Três</a></li></ol></nav></body></html>',
  'OEBPS/css/livro.css': _css,
  'OEBPS/images/figura.png': _png(600, 400),
  'OEBPS/fonts/livro.ttf': fixtureFontBytes(kRealFontFiles[kSerif]!),
  ..._chapters,
});

/// Carregador de fontes que aceita tudo e anota as famílias.
final class _Loader implements FontLoader {
  final List<String> families = [];

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    families.add(internalFamily);
    return true;
  }
}

/// Livro aberto com o pipeline inteiro: provedor que lê, analisa e
/// estiliza cada capítulo.
final class _Pipeline {
  _Pipeline(this.book, this.css);

  final EpubBook book;

  /// Recursos de folha de estilo lidos de antemão (o resolvedor do SP4 é
  /// síncrono).
  final Map<String, Uint8List> css;

  final CollectingDiagnosticSink sink = CollectingDiagnosticSink();
  final _Loader loader = _Loader();
  final Map<int, (ParsedDocument, StyledDocument)> inputs = {};

  late final BookStyleContext context = BookStyleContext(
    resolve: (path) => css[path],
    bookKey: 'ponta-a-ponta',
  );

  List<String> get spinePaths => [
    for (final item in book.spine.items) item.item.path,
  ];

  BookPaginator paginator(LayoutConfig config) => BookPaginator(
    chapterCount: spinePaths.length,
    provider: (s) async {
      final path = spinePaths[s];
      final document = parseDocumentBytes(
        await book.resource(path),
        path: path,
      );
      document.diagnostics.forEach(sink.report);
      final styled = styleDocument(
        context,
        document,
        StyleEnvironment(
          pageWidth: config.pageWidth,
          pageHeight: config.pageHeight,
        ),
        ReaderPreferences.none,
        sink: sink,
      );
      inputs[s] = (document, styled);
      return ChapterInput(document: document, styled: styled);
    },
    measurer: FakeTextMeasurer(),
    config: config,
    resources: epubResourceBytes(book),
    imageSizes: resolveImageSizes,
    fonts: FontRegistry(loader, epubResourceBytes(book), sink: sink),
    hyphenators: HyphenationCatalog.forLanguage,
    bookLanguage: 'pt-BR',
    sink: sink,
  );
}

Future<_Pipeline> _open() async {
  final book = await EpubBook.fromBytes(_epub());
  final css = <String, Uint8List>{};
  for (final item in book.manifest.values) {
    if (item.mediaType == 'text/css') {
      css[item.path] = await book.resource(item.path);
    }
  }
  return _Pipeline(book, css);
}

Future<void> _finish(BookPaginator p) async {
  for (var i = 0; i < 100000; i++) {
    if (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 4000,
        ) ==
        LayoutStep.complete) {
      return;
    }
  }
  fail('não chegou a complete');
}

void main() {
  const configs = {
    'página única': LayoutConfig(viewportWidth: 448, viewportHeight: 624),
    'lado a lado': LayoutConfig(
      viewportWidth: 896,
      viewportHeight: 624,
      mode: ReadingMode.spread,
      spreadGap: 16,
    ),
    'rolagem': LayoutConfig(
      viewportWidth: 448,
      viewportHeight: 624,
      mode: ReadingMode.scroll,
    ),
  };
  for (final MapEntry(key: name, value: config) in configs.entries) {
    test('$name: os 3 capítulos paginam até complete, sem diagnóstico '
        'error, com a fonte do @font-face e sem perder elementos', () async {
      final pipe = await _open();
      final p = pipe.paginator(config);
      await _finish(p);
      expect(p.complete, isTrue);
      final errors = [
        ...pipe.book.diagnostics,
        ...pipe.sink.diagnostics,
      ].where((d) => d.severity == DiagnosticSeverity.error).toList();
      expect(errors, isEmpty);
      expect(pipe.loader.families, isNotEmpty, reason: '@font-face');
      for (var s = 0; s < 3; s++) {
        expect(p.hadInternalError(s), isFalse);
        expect(p.index.pageCountOf(s), greaterThan(0), reason: 'cap. $s');
      }
      // Páginas de cada capítulo, em ordem; o paginador refaz as de fora
      // da janela pelo índice.
      for (var s = 0; s < 3; s++) {
        final first = p.index.firstPageOfChapter(s);
        final pages = <PageContent>[];
        for (var i = first; i < first + p.index.pageCountOf(s); i++) {
          final page = await p.page(i);
          expect(nonFinite(page), isEmpty, reason: 'página $i');
          pages.add(page);
        }
        if (config.mode == ReadingMode.scroll) continue;
        final (document, styled) = pipe.inputs[s]!;
        final report = checkConservation(
          tree: document.tree,
          styled: styled,
          pages: pages,
          diagnostics: pipe.sink.diagnostics,
          documentPath: document.path,
        );
        expectConserved(report, context: '$name, capítulo $s');
      }
      await pipe.book.close();
    });
  }

  test('o texto do capítulo 1 é hifenizado (hyphens: auto em pt-BR)', () async {
    final pipe = await _open();
    final p = pipe.paginator(configs['página única']!);
    await _finish(p);
    var hyphenated = 0;
    for (var i = 0; i < p.index.pageCountOf(0); i++) {
      final page = await p.page(i);
      for (final item in page.items.whereType<TextLinesItem>()) {
        final m = page.paragraphs[item.paragraph];
        final text = fakeParagraphText(m);
        if (text == null) continue;
        for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
          // O texto não tem hífen nem U+00AD: uma linha que termina em
          // um deles foi partida pela hifenização.
          final line = text.substring(m.lineAt(l).start, m.lineAt(l).end);
          final t = line.trimRight();
          if (t.endsWith('-') || t.endsWith('\u00AD')) hyphenated++;
        }
      }
    }
    expect(hyphenated, greaterThan(0));
    await pipe.book.close();
  });
}
