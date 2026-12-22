// Conservação do texto de leitura (7a, Task 17, spec SP7 §10): nenhum texto
// do documento se perde entre o `ReadingText` e as páginas.
//
// Os livros são lidos de `corpus/handmade/<livro>/` (a lista é a de
// `kHandmadeSpineBooks`, sem os `malformed-*`), paginados com o medidor
// falso em 400 × 576 e 250 × 320. Cada capítulo compara, normalizados, o
// texto do documento das páginas com o do `ReadingText` ([textConserved]).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../support/conservation.dart' show paginate;
import '../../support/layout_fixture.dart';
import '../../support/style_fixture.dart' show checkedMatch, checkedStyle;

/// Os livros `hm/*` bem formados (espelho de `kHandmadeSpineBooks`).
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

/// Larguras × alturas de página do teste.
const List<(double, double)> _sizes = [(400, 576), (250, 320)];

Directory _corpusRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('corpus/handmade não encontrado');
    }
    dir = parent;
  }
}

/// Um capítulo pronto: documento, estilo e texto de leitura.
typedef _Chapter = ({
  ParsedDocument document,
  StyledDocument styled,
  ReadingText text,
});

_Chapter _build(BookStyleContext context, ParsedDocument document) {
  final links = linkPass(document.tree, path: document.path);
  final styled = checkedStyle(
    restyle(
      checkedMatch(
        matchDocument(
          context,
          document,
          kLayoutTestEnvironment,
          hiddenNodes: links.hiddenNotes,
        ),
      ),
      ReaderPreferences.none,
    ),
  );
  return (
    document: document,
    styled: styled,
    text: buildReadingText(0, document.tree, styled, links),
  );
}

_Chapter _file(Directory root, String book, String name) {
  final context = BookStyleContext(
    resolve: (path) {
      final f = File('${root.path}/$path');
      return f.existsSync() ? Uint8List.fromList(f.readAsBytesSync()) : null;
    },
    bookKey: 'hm/$book',
  );
  final path = '$book/$name';
  return _build(
    context,
    parseDocumentBytes(
      File('${root.path}/$path').readAsBytesSync(),
      path: path,
    ),
  );
}

_Chapter _inline(String body, {String css = ''}) => _build(
  BookStyleContext(resolve: (_) => null, bookKey: 'inline'),
  parseDocumentBytes(
    Uint8List.fromList(
      utf8.encode(
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t</title>'
        '<style>$css</style></head><body>$body</body></html>',
      ),
    ),
    path: 'inline/c.xhtml',
  ),
);

/// Confere [c] em [width] × [height]; a mensagem mostra ±40 caracteres.
String? _failure(_Chapter c, double width, double height) {
  final out = paginate(c.document, c.styled, width: width, height: height);
  final r = textConserved(out.pages, c.text, c.document.tree);
  if (r.ok) return null;
  return '${c.document.path} @ $width×$height: diverge em ${r.at}\n'
      '  esperado: "${r.expected}"\n  páginas:  "${r.actual}"';
}

/// As partes de texto de todas as páginas.
List<TextPart> _parts(List<PageContent> pages) => [
  for (final p in pages)
    for (final part in pageSemanticsParts(p))
      if (part is TextPart) part,
];

void main() {
  final root = _corpusRoot();

  for (final book in _books) {
    test('hm/$book: o texto de leitura se conserva nas páginas', () {
      final chapters =
          Directory('${root.path}/$book')
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.xhtml'))
              .map((f) => f.uri.pathSegments.last)
              .toList()
            ..sort();
      expect(chapters, isNotEmpty);
      final failures = <String>[];
      for (final name in chapters) {
        final c = _file(root, book, name);
        for (final (w, h) in _sizes) {
          final f = _failure(c, w, h);
          if (f != null) failures.add(f);
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }

  test('notes-epub2: EPUB 2 sem semântica, nenhuma nota é ocultada', () {
    for (final name in ['cap1.xhtml', 'notas.xhtml']) {
      final path = 'notes-epub2/$name';
      final doc = parseDocumentBytes(
        File('${root.path}/$path').readAsBytesSync(),
        path: path,
      );
      expect(linkPass(doc.tree, path: path).hiddenNotes, isEmpty, reason: name);
    }
    final c = _file(root, 'notes-epub2', 'notas.xhtml');
    expect(c.text.text, contains('A guarda do porto foi extinta'));
    expect(_failure(c, 400, 576), isNull);
  });

  test('typography (listas): os marcadores não entram na comparação', () {
    final c = _file(root, 'typography', 'cap1.xhtml');
    final out = paginate(c.document, c.styled);
    final parts = _parts(out.pages);
    // Há marcadores (`•`, `1.`) nas páginas, fora do documento…
    expect(
      parts.where((p) => !p.fromDocument && p.text.trim().isNotEmpty),
      isNotEmpty,
    );
    expect(parts.map((p) => p.text).join(' '), contains('pão de milho'));
    // …e mesmo assim o texto se conserva.
    expect(_failure(c, 400, 576), isNull);
  });

  test('cjk (ruby): a anotação sai dos dois lados', () {
    final c = _file(root, 'cjk', 'cap1.xhtml');
    expect(
      c.text.roles.where((r) => r.role == TextRole.rubyAnnotation),
      isNotEmpty,
    );
    expect(c.text.text, contains('ほほえ'));
    final out = paginate(c.document, c.styled);
    final parts = _parts(out.pages);
    expect(parts.any((p) => !p.fromDocument && p.text.contains('ほほえ')), isTrue);
    expect(
      parts.where((p) => p.fromDocument).any((p) => p.text.contains('ほほえ')),
      isFalse,
    );
    expect(_failure(c, 400, 576), isNull);
  });

  test('straße com text-transform: uppercase confere com SS', () {
    final c = _inline(
      '<p style="text-transform: uppercase">Rua da straße grande</p>'
      '<p>straße normal</p>',
    );
    final out = paginate(c.document, c.styled);
    final shown = _parts(out.pages).map((p) => p.text).join(' ');
    expect(shown, contains('STRASSE'));
    expect(c.text.text, contains('straße'));
    expect(_failure(c, 400, 576), isNull);
  });

  test('sup e sub (chamada, fórmula, fração, aninhado) em várias páginas: '
      'o texto se conserva', () {
    final c = _inline(
      '<p>${[for (var i = 0; i < 300; i++) 'palavra$i<sup><a href="#n">[$i]</a></sup> H<sub>2</sub>O '
            '3<sup>1</sup>⁄<sub>2</sub> x<sup>a<sup>b</sup>c</sup>'].join(' ')}</p>',
    );
    for (final (w, h) in _sizes) {
      expect(_failure(c, w, h), isNull);
    }
  });

  // `inline-block` mais alto que a página (poema e índice do PG, análise
  // do `wide`): partido entre páginas, o texto todo chega à semântica, em
  // ordem.
  for (final (name, body) in [
    (
      'poema em inline-block mais alto que a página',
      '<p>antes</p><div style="text-align:center"><div '
          'style="display:inline-block;text-align:left">'
          '${[for (var i = 0; i < 80; i++) '<p>verso $i do poema</p>'].join()}'
          '</div></div><p>depois</p>',
    ),
    (
      'índice em ul inline-block mais alto que a página',
      '<ul style="display:inline-block;list-style:none">'
          '${[for (var i = 0; i < 120; i++) '<li>Entrada $i, ${i + 3}</li>'].join()}'
          '</ul><p>depois</p>',
    ),
  ]) {
    test('$name: o texto todo nas páginas', () {
      final c = _inline(body);
      expect(_failure(c, 400, 576), isNull);
      expect(_failure(c, 250, 320), isNull);
    });
  }

  test('texto que sumiu das páginas é apontado com o índice', () {
    final full = _inline('<p>um dois três quatro cinco</p>');
    final cut = _inline('<p>um dois quatro cinco</p>');
    final out = paginate(cut.document, cut.styled);
    final r = textConserved(out.pages, full.text, full.document.tree);
    expect(r.ok, isFalse);
    expect(r.at, 8);
    expect(r.expected, contains('TRÊS'));
    expect(r.actual, contains('QUATRO'));
  });

  group('texto fora do lugar ou repetido', () {
    // Três parágrafos, um por página.
    final c = _inline(
      '<p>primeiro parágrafo aqui</p><p>segundo parágrafo aqui</p>'
      '<p>terceiro parágrafo aqui</p>',
    );
    final pages = paginate(c.document, c.styled, width: 400, height: 24).pages;

    test('o fluxo íntegro passa em páginas de uma linha', () {
      expect(pages.length, greaterThanOrEqualTo(3));
      expect(textConserved(pages, c.text, c.document.tree).ok, isTrue);
    });

    test('parágrafo deslocado para outra página falha', () {
      final moved = [pages[1], pages[0], ...pages.skip(2)];
      final r = textConserved(moved, c.text, c.document.tree);
      expect(r.ok, isFalse);
      expect(r.actual, contains('página 1 volta'));
    });

    test('páginas fora de ordem falham', () {
      final r = textConserved(pages.reversed.toList(), c.text, c.document.tree);
      expect(r.ok, isFalse);
    });

    test('trecho duplicado falha', () {
      final dup = [pages[0], pages[0], ...pages.skip(1)];
      expect(textConserved(dup, c.text, c.document.tree).ok, isFalse);
      final tail = [...pages, pages.last];
      expect(textConserved(tail, c.text, c.document.tree).ok, isFalse);
    });
  });
}
