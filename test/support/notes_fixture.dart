import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/reading/domain/notes.dart';

import 'epub_builder.dart';
import 'metadata_fixtures.dart' show fakePng;

/// Livro de notas feito à mão: o EPUB aberto e as árvores dos documentos.
final class NotesBook {
  NotesBook._(this.book, this.trees);

  /// O livro.
  final EpubBook book;

  /// Árvore de cada documento, por caminho no zip (`OEBPS/cap1.xhtml`).
  final Map<String, DocumentTree> trees;

  /// A árvore de [file] (`cap1.xhtml`).
  DocumentTree tree(String file) => trees[notesPath(file)]!;

  /// O elemento com o [id] em [file].
  int byId(String file, String id) => tree(file).elementById(id)!;

  /// Os elementos [localName] de [file], em ordem de documento.
  List<int> named(String file, String localName) =>
      tree(file).elementsNamed(Namespaces.xhtml, localName);
}

/// Caminho no zip do documento [file] dos livros de notas.
String notesPath(String file) => 'OEBPS/$file';

/// Documento XHTML com [body]; [epub2] tira o namespace `epub:`.
String notesDocument(String body, {bool epub2 = false}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"'
    '${epub2 ? '' : ' xmlns:epub="http://www.idpf.org/2007/ops"'}>'
    '<head><title>n</title></head><body>$body</body></html>';

/// Monta e abre um livro com os documentos [bodies] (nome do arquivo →
/// corpo), na ordem do spine; [epub2] usa OPF 2.0. Um arquivo de
/// [asFallback] fica só no manifest: no lugar dele, o spine tem uma imagem
/// (`<arquivo>.png`) com `fallback` para ele (#34).
Future<NotesBook> notesBook(
  Map<String, String> bodies, {
  bool epub2 = false,
  Set<String> asFallback = const {},
}) async {
  final manifest = StringBuffer();
  final spine = StringBuffer();
  var i = 0;
  for (final file in bodies.keys) {
    manifest.write(
      '<item id="d$i" href="$file" media-type="application/xhtml+xml"/>',
    );
    if (asFallback.contains(file)) {
      manifest.write(
        '<item id="i$i" href="$file.png" media-type="image/png" '
        'fallback="d$i"/>',
      );
      spine.write('<itemref idref="i$i"/>');
    } else {
      spine.write('<itemref idref="d$i"/>');
    }
    i++;
  }
  final files = <String, Object>{
    'OEBPS/content.opf': epub2
        ? opf2(manifest: '$manifest', spine: '$spine')
        : opf3(manifest: '$manifest', spine: '$spine'),
    for (final MapEntry(key: file, value: body) in bodies.entries)
      notesPath(file): notesDocument(body, epub2: epub2),
    for (final file in asFallback) notesPath('$file.png'): fakePng(10, 10),
  };
  final book = await EpubBook.fromBytes(buildEpub(files));
  final trees = <String, DocumentTree>{
    for (final file in bodies.keys)
      notesPath(file): (await parseDocument(book, notesPath(file))).tree,
  };
  return NotesBook._(book, trees);
}

/// O texto que a [extraction] mostra: a subárvore do bloco sem as faixas
/// de `skip`.
String extractedText(DocumentTree tree, NoteExtraction extraction) {
  final end = subtreeEnd(tree, extraction.block);
  final out = StringBuffer();
  var n = extraction.block + 1;
  while (n < end) {
    final whole = extraction.skip.where((s) => s.node == n && s.end == -1);
    if (whole.isNotEmpty) {
      n = subtreeEnd(tree, n);
      continue;
    }
    if (tree.kindOf(n) == NodeKind.text) {
      final text = tree.textOf(n);
      final cuts = extraction.skip.where((s) => s.node == n).toList();
      for (var i = 0; i < text.length; i++) {
        if (cuts.any((c) => i >= c.start && i < c.end)) continue;
        out.write(text[i]);
      }
    }
    n++;
  }
  return out.toString();
}

/// (a) EPUB 3 com notas de rodapé semânticas em `aside`, no mesmo arquivo.
///
/// `n1`: `1. O rio foi desviado no século XIX. Voltar` (link de volta para
/// `r1`); `n2`: nota com o número como link de volta.
Future<NotesBook> notesSemanticAside() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> corria '
      'para o mar<a epub:type="noteref" href="#n2" id="r2">2</a>.</p>'
      '<aside epub:type="footnote" id="n1"><p>1. O rio foi desviado no '
      'século XIX. <a href="#r1">Voltar</a></p></aside>'
      '<aside epub:type="footnote" id="n2"><p><a href="#r2">2</a> O mar '
      'era longe.</p></aside>',
});

/// (b) Notas de fim em arquivo próprio: `<ol><li id epub:type="endnote">`.
Future<NotesBook> notesEndnotesFile() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Texto<sup><a href="notas.xhtml#e1" id="r1">1</a></sup>.</p>',
  'notas.xhtml':
      '<section epub:type="endnotes"><h1>Notas</h1><ol>'
      '<li id="e1" epub:type="endnote"><p>Texto da nota de fim. '
      '<a href="cap1.xhtml#r1" epub:type="backlink">↩</a></p></li>'
      '<li id="e2" epub:type="endnote"><p>Outra nota de fim.</p></li>'
      '</ol></section>',
});

/// (c) EPUB 2 com `<sup><a>` e a nota no mesmo arquivo, com link de volta.
Future<NotesBook> notesEpub2SameFile() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Texto<sup><a href="#n1" id="r1">1</a></sup> mais texto.</p>'
      '<p>Outro parágrafo.</p>'
      '<p id="n1"><a href="#r1">1</a> Texto. <a href="#r1">↩</a></p>',
}, epub2: true);

/// (d) EPUB 2 com as notas em `notas.xhtml` separado, que começa com
/// `<h1>Notas</h1>`. `r1` → `n1` (com link de volta); `r2` → `n2` (sem
/// sobrescrito nem link de volta). `notas-soltas.xhtml` começa direto
/// pela nota `s1` (o primeiro bloco do arquivo).
Future<NotesBook> notesEpub2SeparateFile() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Texto<sup><a href="notas.xhtml#n1" id="r1">1</a></sup> e '
      'mais<a href="notas.xhtml#n2">2</a>; solto'
      '<sup><a href="notas-soltas.xhtml#s1" id="r3">3</a></sup>.</p>',
  'notas.xhtml':
      '<h1>Notas</h1>'
      '<p id="n1">1. Texto da nota. <a href="cap1.xhtml#r1">↩</a></p>'
      '<p id="n2">2. Outra nota.</p>',
  'notas-soltas.xhtml':
      '<p id="s1">3. Nota sem título antes. '
      '<a href="cap1.xhtml#r3">↩</a></p>'
      '<p>Mais texto.</p>',
}, epub2: true);

/// (e) Nota com itálico, link externo e imagem.
Future<NotesBook> notesRichContent() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Texto<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
      '<aside epub:type="footnote" id="n1"><p>Ver <i>Obra</i> em '
      '<a href="http://x">x</a>. <img src="f.png" alt=""/></p></aside>',
});

/// (f) Nota de rodapé em `aside` com três parágrafos.
Future<NotesBook> notesMultiBlock() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Texto<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
      '<aside epub:type="footnote" id="n1">'
      '<p>Primeiro parágrafo.</p> <p>Segundo parágrafo.</p> '
      '<p>Terceiro parágrafo.</p></aside>',
});

/// (g) Falsos positivos: sumário interno (`#cap3`), "ver capítulo 3",
/// índice remissivo (`12` → `h2`), link curto para o primeiro bloco de
/// `cap2` (`c2`) e para um bloco pequeno de `cap2` (`s2`) que é alvo da
/// navegação.
Future<NotesBook> notesFalsePositives() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p><a href="#cap3" id="t3">Capítulo 3</a></p>'
      '<p>Como no <a href="#cap3" id="v3">ver capítulo 3</a>.</p>'
      '<p>Rio, <a href="#p12" id="i12">12</a>.</p>'
      '<p>Veja<a href="cap2.xhtml#c2" id="l2">2</a> e'
      '<a href="cap2.xhtml#s2" id="ls">3</a>.</p>'
      '<h2 id="cap3">Capítulo 3</h2><p>Texto do capítulo 3.</p>'
      '<h2 id="p12">12</h2><p>Página doze.</p>',
  'cap2.xhtml':
      '<p id="c2">Começo do capítulo 2.</p>'
      '<p id="s2">Uma seção curta.</p>',
});
