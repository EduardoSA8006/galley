// Guarda contra regressão em conteúdo NORMAL (Ruling T17c): a paginação
// (por página: trechos de posição, linhas, imagens, fundos/bordas e
// diagnósticos) dos livros `corpus/handmade` e de documentos com CSS
// realista de editora (margens negativas moderadas, ícones em linha com
// margem negativa, capitulares, letter-spacing negativo em títulos, células
// com padding e parágrafo com margem negativa, imagens que sangram) tem de
// ser IGUAL ao instantâneo gerado em 35b79f7. Uma diferença só entra com
// justificativa escrita no relatório da task, regenerando com
// `SNAPSHOT_UPDATE=1 flutter test test/features/layout/domain/layout_snapshot_test.dart`.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/style_fixture.dart' show checkedMatch, checkedStyle;

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/i.png': ImageSize(32, 32),
  'OEBPS/text/w.png': ImageSize(4000, 2000),
  'OEBPS/text/m.png': ImageSize(300, 100),
  'OEBPS/text/p.png': ImageSize(600, 900),
};

const String _base = 'body{margin:0} p{margin:0}';

/// CSS realista de editora (casos do revisor da T17 e outros comuns).
const Map<String, (String, String)> _realistic = {
  'inline-img-mb-neg': (
    _base,
    '<p>Texto antes <img src="i.png" style="height:1em;margin-bottom:-4px"/> '
        'depois e mais</p>',
  ),
  'inline-img-mt-neg': (
    _base,
    '<p>Texto antes <img src="i.png" style="margin-top:-0.3em"/> depois</p>'
        '<p>Seguinte</p>',
  ),
  'inline-block-mt-neg': (
    _base,
    '<p>a</p><p>Texto <span style="display:inline-block;margin-top:-6px;'
        'margin-bottom:-6px;border:1px solid">caixa</span> fim</p>',
  ),
  'ls-005': (
    _base,
    '<p style="letter-spacing:-0.05em">Um paragrafo comum com letter-spacing '
        'negativo leve para ajustar a linha.</p>',
  ),
  'ls-1px': (
    _base,
    '<p style="letter-spacing:-1px">Um paragrafo comum com letter-spacing '
        'negativo leve para ajustar a linha.</p>',
  ),
  'ls-03em': (
    _base,
    '<h1 style="letter-spacing:-0.3em;font-size:2em">TITULO APERTADO</h1>',
  ),
  'ws-neg': (
    _base,
    '<p style="word-spacing:-0.1em;letter-spacing:-0.1em">palavras juntas um '
        'pouco mais do que o normal aqui</p>',
  ),
  'ws-neg2': (
    _base,
    '<p style="word-spacing:-0.2em">palavras juntas um pouco mais do que o '
        'normal aqui</p>',
  ),
  'fullbleed-bq': (
    _base,
    '<blockquote style="margin:0 2em"><p>citacao</p><img src="w.png" '
        'style="display:block;margin-left:-2em;margin-right:-2em"/></blockquote>',
  ),
  'fullbleed-bq-width': (
    _base,
    '<blockquote style="margin:0 2em"><img src="m.png" style="display:block;'
        'margin-left:-2em;width:calc(100% + 4em)"/></blockquote>',
  ),
  'hang-img': (
    _base,
    '<div style="margin-left:3em"><img src="w.png" style="display:block;'
        'margin-left:-3em"/></div>',
  ),
  'overlap-mid': (
    _base,
    '<p>a</p><p>b</p><h2 style="margin:0">T</h2><p style="margin-top:-1em">'
        'sobrepoe</p>',
  ),
  'first-neg': (
    _base,
    '<h2 style="margin-top:-0.5em">Capitulo</h2><p>texto</p>',
  ),
  'cell-neg': (
    _base,
    '<table><tr><td style="padding:6px;border:1px solid">'
        '<p style="margin-top:-4px">celula</p></td><td>b</td></tr></table>',
  ),
  'float-neg-child': (
    _base,
    '<p>a</p><div style="float:right;width:40%;padding:8px;border:1px solid">'
        '<p style="margin-top:-6px">nota lateral</p></div><p>texto</p>',
  ),
  'dropcap': (
    _base,
    '<p>intro</p><p><span style="float:left;font-size:3em;line-height:1;'
        'margin-top:-0.1em;margin-bottom:-0.2em;margin-right:0.1em">L</span>'
        'orem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod '
        'tempor</p>',
  ),
  'caption-neg': (
    _base,
    '<table><caption style="margin-bottom:-4px">Tabela 1</caption><tr><td>a'
        '</td></tr></table>',
  ),
  'img-inline-valign': (
    _base,
    '<p>a</p><p>icone <img src="i.png" style="vertical-align:middle;'
        'margin:-3px 2px"/> fim</p>',
  ),
  'hanging-indent': (
    'body{margin:0} p{margin:0 0 0 2em;text-indent:-2em}',
    '<p>1. Item de bibliografia com recuo pendente e texto longo o bastante '
        'para quebrar em mais de uma linha na página.</p>'
        '<p>2. Outro item de bibliografia com recuo pendente.</p>',
  ),
  'poem-neg-margins': (
    'body{margin:0} p{margin:0} .v{margin-left:2em;text-indent:-1em}',
    '<div><p class="v">Verso primeiro, longo, que quebra na largura da '
        'página estreita</p><p class="v" style="margin-top:-0.2em">Verso '
        'segundo</p></div>',
  ),
  'figure-bleed': (
    'body{margin:0 1em} p{margin:0}',
    '<p>Antes da figura.</p><div style="margin:1em -1em"><img src="p.png" '
        'style="width:100%"/><p style="font-size:0.8em;margin-top:-0.5em">'
        'Legenda da figura</p></div><p>Depois.</p>',
  ),
  // Página final de editora: o título existe para o sumário e o leitor de
  // tela, fora da tela, e o que se vê é o logotipo e o texto.
  'offscreen-title': (
    'body{margin:0} p{margin:0 0 0.5em} '
        'section.colofao h2{position:absolute;left:-999em}',
    '<section class="colofao"><h2>Sobre esta edição</h2>'
        '<p><img src="m.png" alt="Selo"/></p>'
        '<p>Esta edição inventada foi composta para um teste de layout.</p>'
        '<p>A capa usa um quadro que nunca existiu.</p></section>',
  ),
  'small-caps-title': (
    _base,
    '<h1 style="letter-spacing:-0.02em;margin:-0.2em 0 1em">Capítulo Um</h1>'
        '<p style="text-indent:1.5em">Era uma vez um texto corrido com recuo '
        'de primeira linha.</p>',
  ),
};

/// Os livros de `corpus/handmade` usados nos testes de posição.
const List<String> _books = [
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
  'notes-epub2',
];

String _n(double v) => v.toStringAsFixed(2);

String _r(dynamic r) =>
    '${_n(r.left as double)},${_n(r.top as double)},'
    '${_n(r.width as double)},${_n(r.height as double)}';

/// Instantâneo de um capítulo paginado.
String _dump(PaginatedChapter r) {
  final b = StringBuffer();
  for (var i = 0; i < r.pages.length; i++) {
    final p = r.pages[i];
    var lines = 0;
    for (final it in p.items.whereType<TextLinesItem>()) {
      lines += it.lineCount;
    }
    b.writeln('page $i lines $lines');
    for (final s in p.positions) {
      b.writeln('  pos ${s.node}:${s.start}-${s.end} ${_r(s.rect)}');
    }
    for (final it in p.items) {
      if (it is ImageItem) b.writeln('  img ${_r(it.rect)}');
      if (it is BoxDecorationItem) b.writeln('  deco ${_r(it.rect)}');
    }
  }
  for (final d in r.diagnostics) {
    b.writeln('diag ${d.code} ${d.message}');
  }
  return b.toString();
}

Directory _corpusRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('corpus/handmade');
    dir = parent;
  }
}

/// Instantâneo de [book] (cada capítulo em 400 × 576 e em 250 × 320).
String _bookDump(String book) {
  final root = _corpusRoot();
  final dir = Directory('${root.path}/$book');
  final names =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.xhtml'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();
  final context = BookStyleContext(
    resolve: (path) {
      final f = File('${root.path}/$path');
      return f.existsSync() ? Uint8List.fromList(f.readAsBytesSync()) : null;
    },
    bookKey: 'hm/$book',
  );
  final b = StringBuffer();
  for (final name in names) {
    final path = '$book/$name';
    final document = parseDocumentBytes(
      File('${root.path}/$path').readAsBytesSync(),
      path: path,
    );
    final styled = checkedStyle(
      restyle(
        checkedMatch(
          matchDocument(
            context,
            document,
            kLayoutTestEnvironment,
            hiddenNodes: linkPass(document.tree, path: path).hiddenNotes,
          ),
        ),
        ReaderPreferences.none,
      ),
    );
    for (final (w, h) in const [(400.0, 576.0), (250.0, 320.0)]) {
      b
        ..writeln('### $name @ ${w}x$h')
        ..write(_dump(paginate(document, styled, width: w, height: h)));
    }
  }
  return b.toString();
}

File _golden(String name) => File('test/fixtures/layout_snapshot/$name.txt');

void _expectSnapshot(String name, String actual) {
  final f = _golden(name);
  if (Platform.environment['SNAPSHOT_UPDATE'] != null) {
    f
      ..createSync(recursive: true)
      ..writeAsStringSync(actual);
    return;
  }
  expect(f.existsSync(), isTrue, reason: 'instantâneo $name ausente');
  final expected = f.readAsStringSync();
  if (expected == actual) return;
  final e = expected.split('\n');
  final a = actual.split('\n');
  var i = 0;
  while (i < e.length && i < a.length && e[i] == a[i]) {
    i++;
  }
  fail(
    'paginação de $name mudou (linha ${i + 1}):\n'
    '  antes: ${i < e.length ? e[i] : '(fim)'}\n'
    '  agora: ${i < a.length ? a[i] : '(fim)'}',
  );
}

void main() {
  group('instantâneo: CSS realista de editora', () {
    for (final MapEntry(:key, :value) in _realistic.entries) {
      test(key, () {
        final c = chapter(value.$2, css: value.$1);
        final b = StringBuffer();
        for (final (w, h) in const [(400.0, 576.0), (250.0, 320.0)]) {
          b
            ..writeln('### ${w}x$h')
            ..write(
              _dump(
                paginate(
                  c.document,
                  c.styled,
                  width: w,
                  height: h,
                  imageSizes: _sizes,
                ),
              ),
            );
        }
        _expectSnapshot('css-$key', b.toString());
      });
    }
  });

  group('instantâneo: livros corpus/handmade', () {
    for (final book in _books) {
      test('hm/$book', () => _expectSnapshot('hm-$book', _bookDump(book)));
    }
  });
}
