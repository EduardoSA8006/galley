import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/notes_fixture.dart';
import '../../../support/style_fixture.dart';

const int _spine = 3;

/// Capítulo montado do corpo [body] (com a folha padrão e [css]).
({
  DocumentTree tree,
  StyledDocument styled,
  ChapterLinks links,
  ReadingText text,
})
_build(
  String body, {
  String css = '',
  String htmlAttrs = '',
  bool notes = false,
}) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml"'
    ' xmlns:epub="http://www.idpf.org/2007/ops" $htmlAttrs>'
    '<head><title>n</title><style>$css</style></head>'
    '<body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return (
    tree: matched.tree,
    styled: styled,
    links: links,
    text: buildReadingText(
      _spine,
      matched.tree,
      styled,
      links,
      notes: notes ? NoteContext(path: matched.path) : null,
    ),
  );
}

/// [file] do livro de notas [book], estilizado com a folha padrão.
Future<({DocumentTree tree, ReadingText text})> _buildFromBook(
  NotesBook book,
  String file, {
  NoteContext? notes,
}) async {
  final document = await parseDocument(book.book, notesPath(file));
  final matched = checkedMatch(
    matchDocument(
      BookStyleContext(resolve: (_) => null, bookKey: 'notas'),
      document,
      testEnvironment,
    ),
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(document.tree, path: notesPath(file));
  return (
    tree: document.tree,
    text: buildReadingText(_spine, document.tree, styled, links, notes: notes),
  );
}

/// O primeiro nó de texto que começa com [prefix].
int _textNode(DocumentTree tree, String prefix) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix)) {
      return n;
    }
  }
  throw StateError('sem texto "$prefix"');
}

DocumentPosition _p(int node, int offset) =>
    DocumentPosition(_spine, node, offset);

/// Os alvos dos links de [c] que abrem o popup, na ordem do texto.
List<String> _popups(
  ({
    DocumentTree tree,
    StyledDocument styled,
    ChapterLinks links,
    ReadingText text,
  })
  c,
) => [
  for (final e in c.links.entries)
    if (classifyNote(
          callTree: c.tree,
          callElement: e.element,
          callSuperscript: callIsSuperscript(c.tree, c.styled, e.element),
          targetTree: c.tree,
          targetElement: c.tree.elementById(e.targetId!)!,
          targetIsNavTarget: false,
          sameDocument: true,
        ) !=
        null)
      e.targetId!,
];

List<String> _rolesText(ReadingText t, TextRole role) => [
  for (final r in t.roles)
    if (r.role == role) t.text.substring(r.start, r.end),
];

void _expectRoundTrip(ReadingText t) {
  for (var i = 0; i < t.text.length; i++) {
    if (t.text.codeUnitAt(i) == 0x0A) continue;
    expect(t.offsetOf(t.positionAt(i)), i, reason: 'offset $i');
  }
}

void main() {
  group('buildReadingText', () {
    test('blocos, espaço colapsado e posições', () {
      final c = _build('<h1>Título</h1><p>Um  <b>dois</b>\n três</p>');
      final t = c.text;
      expect(t.text, 'Título\nUm dois três');
      expect(t.spine, _spine);
      expect(t.positionAt(7), _p(_textNode(c.tree, 'Um'), 0));
      expect(t.offsetOf(_p(_textNode(c.tree, 'dois'), 1)), 11);
      // O `\n` entre blocos não é ponto visível: o elemento do bloco e o
      // fim do texto anterior caem no começo do bloco seguinte.
      final p = c.tree.elementsNamed(Namespaces.xhtml, 'p').single;
      expect(t.offsetOf(_p(p, 0)), 7);
      expect(t.offsetOf(_p(_textNode(c.tree, 'Título'), 6)), 7);
      expect(
        t.textBetween(_p(_textNode(c.tree, 'Título'), 0), _p(p, 0)),
        'Título',
      );
      _expectRoundTrip(t);
    });

    test('U+00AD do livro sai e o trecho pula o caractere', () {
      final c = _build('<p>extra­ordinário</p>');
      expect(c.text.text, 'extraordinário');
      expect(c.text.positionAt(5), _p(_textNode(c.tree, 'extra'), 6));
      _expectRoundTrip(c.text);
    });

    test('sem text-transform', () {
      final c = _build('<p style="text-transform:uppercase">straße</p>');
      expect(c.text.text, 'straße');
    });

    test('br vira \\n na posição do br', () {
      final c = _build('<p>um<br/>dois</p>');
      expect(c.text.text, 'um\ndois');
      final br = c.tree.elementsNamed(Namespaces.xhtml, 'br').single;
      expect(c.text.positionAt(2), _p(br, 0));
      _expectRoundTrip(c.text);
    });

    test('imagem vira U+FFFC com o alt à parte', () {
      final c = _build('<p>a<img src="m.png" alt="Mapa"/>b</p>');
      final t = c.text;
      expect(t.text, 'a￼b');
      expect(t.imageAlts[1], 'Mapa');
      final a = _textNode(c.tree, 'a');
      expect(t.textBetween(_p(a, 0), t.end), 'ab');
      expect(t.textBetween(t.end, _p(a, 0)), 'ab');
      _expectRoundTrip(t);
    });

    test('pre preserva os espaços', () {
      expect(_build('<pre>a  b</pre>').text.text, 'a  b');
    });

    test('display:none, visibility:hidden e a nota oculta ficam fora', () {
      final c = _build(
        '<p>Texto<a epub:type="noteref" href="#n1">1</a> fim.</p>'
        '<p style="display:none">sumido</p>'
        '<p>a<span style="visibility:hidden">oculto</span>b</p>'
        '<aside epub:type="footnote" id="n1"><p>A nota.</p></aside>'
        '<p>depois</p>',
      );
      expect(c.links.hiddenNotes, hasLength(1));
      expect(c.text.text, 'Texto1 fim.\nab\ndepois');
      _expectRoundTrip(c.text);
    });

    test('um só \\n entre blocos seguidos e nenhum no início', () {
      final c = _build('<div>\n<p> a </p>\n<p></p><div><p>b</p></div></div>');
      expect(c.text.text, 'a\nb');
      _expectRoundTrip(c.text);
    });

    test('pre-line colapsa espaços e mantém as quebras', () {
      final c = _build('<p style="white-space:pre-line">a  b\n  c</p>');
      expect(c.text.text, 'a b\nc');
      _expectRoundTrip(c.text);
    });

    test('callIsSuperscript: sup ou vertical-align até o bloco', () {
      final c = _build(
        '<p><sup><a href="#x">1</a></sup>'
        '<span style="vertical-align:super"><a href="#x">2</a></span>'
        '<a href="#x">3</a></p>'
        '<p style="vertical-align:super"><a href="#x">4</a></p>',
      );
      final as = c.tree.elementsNamed(Namespaces.xhtml, 'a');
      expect(
        [for (final a in as) callIsSuperscript(c.tree, c.styled, a)],
        [true, true, false, false],
      );
    });

    test('callIsSuperscript: todo o texto do link em sobrescrito', () {
      final c = _build(
        '<p>a<a href="#n1"><sup>1</sup></a> b'
        '<a href="#n1"> <span style="vertical-align:super">2</span> </a> c'
        '<a href="#n1">3 <sup>a</sup></a> d'
        '<a href="#n1"><sup>4</sup><span style="display:none">x</span></a>'
        '</p><p id="n1">Nota.</p>',
      );
      final as = c.tree.elementsNamed(Namespaces.xhtml, 'a');
      expect(
        [for (final a in as) callIsSuperscript(c.tree, c.styled, a)],
        [true, true, false, true],
      );
      // A faixa do papel é a do link inteiro (com os espaços dele).
      expect(_rolesText(c.text, TextRole.noteRef).take(2), ['1', ' 2 ']);
      expect(_rolesText(c.text, TextRole.link), contains('3 a'));
    });

    test('ruby: rubyAnnotation na anotação', () {
      final c = _build('<p><ruby>漢<rt>かん</rt></ruby></p>');
      expect(_rolesText(c.text, TextRole.rubyAnnotation), ['かん']);
    });

    test('nota semântica no fluxo é noteBody', () {
      final c = _build(
        '<p>Texto.</p>'
        '<section epub:type="endnotes"><ol>'
        '<li epub:type="endnote" id="e1"><p>Nota de fim.</p></li>'
        '</ol></section>',
      );
      expect(_rolesText(c.text, TextRole.noteBody), ['Nota de fim.']);
    });

    test('(d) chamada sobrescrita é noteRef; sem sobrescrito é link', () async {
      final book = await notesEpub2SeparateFile();
      final c = await _buildFromBook(book, 'cap1.xhtml');
      expect(_rolesText(c.text, TextRole.noteRef), ['1', '3']);
      expect(_rolesText(c.text, TextRole.link), ['2']);
      _expectRoundTrip(c.text);
    });

    test('(g) sumário interno é link', () async {
      final book = await notesFalsePositives();
      final c = await _buildFromBook(book, 'cap1.xhtml');
      expect(_rolesText(c.text, TextRole.noteRef), isEmpty);
      expect(_rolesText(c.text, TextRole.link), contains('Capítulo 3'));
    });

    group('papéis de nota com NoteContext', () {
      test('(c) corpo, link de volta e chamada no mesmo arquivo', () async {
        final book = await notesEpub2SameFile();
        final c = await _buildFromBook(
          book,
          'cap1.xhtml',
          notes: NoteContext(path: notesPath('cap1.xhtml')),
        );
        expect(_rolesText(c.text, TextRole.noteBody), ['1 Texto. ↩']);
        expect(_rolesText(c.text, TextRole.backlink), ['1', '↩']);
        expect(_rolesText(c.text, TextRole.noteRef), ['1']);
        expect(_rolesText(c.text, TextRole.link), isEmpty);
      });

      test('(c) sem NoteContext: só o ↩ (pelo texto) é de volta', () async {
        final book = await notesEpub2SameFile();
        final c = await _buildFromBook(book, 'cap1.xhtml');
        expect(_rolesText(c.text, TextRole.noteBody), isEmpty);
        expect(_rolesText(c.text, TextRole.backlink), ['↩']);
        expect(_rolesText(c.text, TextRole.noteRef), ['1']);
        expect(_rolesText(c.text, TextRole.link), ['1']);
      });

      test('(d) notas.xhtml com a chamada recebida de cap1', () async {
        final book = await notesEpub2SeparateFile();
        final call = callSignals(
          book.tree('cap1.xhtml'),
          book.byId('cap1.xhtml', 'r1'),
          path: notesPath('cap1.xhtml'),
          superscript: true,
        );
        final c = await _buildFromBook(
          book,
          'notas.xhtml',
          notes: NoteContext(
            path: notesPath('notas.xhtml'),
            incoming: {
              'n1': [call],
            },
          ),
        );
        expect(_rolesText(c.text, TextRole.noteBody), ['1. Texto da nota. ↩']);
        expect(_rolesText(c.text, TextRole.backlink), ['↩']);
      });

      test('volta numérica em sobrescrito de outro arquivo não é chamada: o '
          'capítulo da chamada fica só com noteRef', () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<h1>Capítulo 1</h1>'
              '<p>Texto<sup><a href="notas.xhtml#n1" id="r1">1</a></sup> e '
              'mais.</p>',
          'notas.xhtml':
              '<h1>Notas</h1>'
              '<p id="n1"><sup><a href="cap1.xhtml#r1">1</a></sup> Texto da '
              'nota.</p>',
        }, epub2: true);
        final back = callSignals(
          book.tree('notas.xhtml'),
          book.named('notas.xhtml', 'a').single,
          path: notesPath('notas.xhtml'),
          superscript: true,
        );
        final cap1 = await _buildFromBook(
          book,
          'cap1.xhtml',
          notes: NoteContext(
            path: notesPath('cap1.xhtml'),
            incoming: {
              'r1': [back],
            },
          ),
        );
        expect(_rolesText(cap1.text, TextRole.noteBody), isEmpty);
        expect(_rolesText(cap1.text, TextRole.noteRef), ['1']);
        // O arquivo de notas, com a chamada de cap1, segue com o corpo, e o
        // número de volta é de volta.
        final call = callSignals(
          book.tree('cap1.xhtml'),
          book.byId('cap1.xhtml', 'r1'),
          path: notesPath('cap1.xhtml'),
          superscript: true,
        );
        final notas = await _buildFromBook(
          book,
          'notas.xhtml',
          notes: NoteContext(
            path: notesPath('notas.xhtml'),
            incoming: {
              'n1': [call],
            },
          ),
        );
        expect(_rolesText(notas.text, TextRole.noteBody), ['1 Texto da nota.']);
        expect(_rolesText(notas.text, TextRole.backlink), ['1']);
      });

      test('nota cujo alvo é o próprio link de volta (chamada e nota apontam '
          'uma para a outra) segue com noteBody', () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<h1>Capítulo 1</h1>'
              '<p>Texto<sup><a href="notas.xhtml#n1" id="r1">1</a></sup> e '
              'mais.</p>',
          'notas.xhtml':
              '<h1>Notas</h1>'
              '<p><a id="n1" href="cap1.xhtml#r1">1</a> Texto da nota.</p>',
        }, epub2: true);
        final call = callSignals(
          book.tree('cap1.xhtml'),
          book.byId('cap1.xhtml', 'r1'),
          path: notesPath('cap1.xhtml'),
          superscript: true,
        );
        final notas = await _buildFromBook(
          book,
          'notas.xhtml',
          notes: NoteContext(
            path: notesPath('notas.xhtml'),
            incoming: {
              'n1': [call],
            },
          ),
        );
        expect(_rolesText(notas.text, TextRole.noteBody), ['1 Texto da nota.']);
      });

      test('(d) notas.xhtml sem incoming: sem corpo, ↩ pelo texto', () async {
        final book = await notesEpub2SeparateFile();
        for (final notes in [
          null,
          NoteContext(path: notesPath('notas.xhtml')),
        ]) {
          final c = await _buildFromBook(book, 'notas.xhtml', notes: notes);
          expect(_rolesText(c.text, TextRole.noteBody), isEmpty);
          expect(_rolesText(c.text, TextRole.backlink), ['↩']);
        }
      });

      test('(g) falsos positivos: nenhum corpo novo', () async {
        final book = await notesFalsePositives();
        final c = await _buildFromBook(
          book,
          'cap1.xhtml',
          notes: NoteContext(path: notesPath('cap1.xhtml')),
        );
        expect(_rolesText(c.text, TextRole.noteBody), isEmpty);
        expect(_rolesText(c.text, TextRole.backlink), isEmpty);
        expect(_rolesText(c.text, TextRole.link), contains('Capítulo 3'));

        NoteCallSignals call(String id) => callSignals(
          book.tree('cap1.xhtml'),
          book.byId('cap1.xhtml', id),
          path: notesPath('cap1.xhtml'),
          superscript: true,
        );
        final cap2 = await _buildFromBook(
          book,
          'cap2.xhtml',
          notes: NoteContext(
            path: notesPath('cap2.xhtml'),
            incoming: {
              'c2': [call('l2')],
              's2': [call('ls')],
            },
            isNavTarget: (path, id) =>
                path == notesPath('cap2.xhtml') && id == 's2',
          ),
        );
        expect(_rolesText(cap2.text, TextRole.noteBody), isEmpty);
      });

      test('link de volta pelo texto "Voltar" com href para a chamada', () {
        const body =
            '<p>Texto<sup><a href="#n1" id="r1">1</a></sup> mais.</p>'
            '<p id="n1">Nota. <a href="#r1">Voltar</a></p>';
        final c = _build(body, notes: true);
        expect(_rolesText(c.text, TextRole.backlink), ['Voltar']);
        expect(_rolesText(c.text, TextRole.noteBody), ['Nota. Voltar']);
        expect(_rolesText(_build(body).text, TextRole.link), ['Voltar']);
      });

      test('link de volta por marca, mesmo sem NoteContext', () {
        final c = _build(
          '<p>Texto<a href="#n1" id="r1">ver</a>.</p>'
          '<p id="n1">Nota. <a epub:type="backlink" href="#r1">a</a> '
          '<a role="doc-backlink" href="#r1">b</a></p>',
        );
        expect(_rolesText(c.text, TextRole.backlink), ['a', 'b']);
        // Só epub:type, sem nenhum role no documento.
        final typeOnly = _build(
          '<p>Texto<a href="#n1" id="r1">ver</a>.</p>'
          '<p id="n1">Nota. <a epub:type="backlink" href="#r1">a</a></p>',
        );
        expect(_rolesText(typeOnly.text, TextRole.backlink), ['a']);
      });

      test('número sobrescrito de volta na nota não vira nota', () {
        final c = _build(
          '<p>Texto<sup><a href="#n1" id="r1">1</a></sup> mais.</p>'
          '<p id="n1"><sup><a href="#r1">1</a></sup> Nota.</p>',
          notes: true,
        );
        expect(_rolesText(c.text, TextRole.noteBody), ['1 Nota.']);
        expect(_rolesText(c.text, TextRole.noteRef), ['1']);
        expect(_rolesText(c.text, TextRole.backlink), ['1']);
      });
    });

    group('chamada sem sobrescrito', () {
      const fim = '<p>Outro texto qualquer.</p>';
      ReadingText text(String body) => _build(body, notes: true).text;

      test('com link de volta na nota é noteRef', () {
        final t = text(
          '<p>O rio secou<a id="r1" href="#n1">[1]</a> ontem.</p>$fim'
          '<div id="n1"><p><a href="#r1">[1]</a> A nota do rio.</p></div>',
        );
        expect(_rolesText(t, TextRole.noteRef), ['[1]']);
        expect(_rolesText(t, TextRole.backlink), ['[1]']);
        expect(_rolesText(t, TextRole.noteBody), ['[1] A nota do rio.']);
        expect(_rolesText(t, TextRole.link), isEmpty);
      });

      test('chamada e número da nota apontam um para o outro', () {
        final t = text(
          '<p>O rio secou<a id="r1" href="#n1">1</a> ontem.</p>$fim'
          '<p><a id="n1" href="#r1">1</a> A nota do rio.</p>',
        );
        expect(_rolesText(t, TextRole.noteRef), ['1']);
        expect(_rolesText(t, TextRole.backlink), ['1']);
      });

      test('nota antes da chamada, uma apontando para a outra: só a nota é '
          'corpo', () {
        for (final (open, close) in [('', ''), ('<sup>', '</sup>')]) {
          final t = text(
            '<h2>Título</h2>'
            '<p>$open<a id="n1" href="#r1">[1]</a>$close A nota do rio.</p>'
            '$fim'
            '<p>O rio secou$open<a id="r1" href="#n1">[1]</a>$close ontem.</p>',
          );
          expect(_rolesText(t, TextRole.noteBody), ['[1] A nota do rio.']);
          expect(_rolesText(t, TextRole.noteRef), ['[1]']);
          expect(_rolesText(t, TextRole.backlink), ['[1]']);
        }
      });

      test('na dúvida entre a nota e o texto da chamada, nada é corpo', () {
        const um = '<a id="n1" href="#r1">[1]</a>';
        const dois = '<a id="r1" href="#n1">[1]</a>';
        for (final (a, b) in [
          // Os dois abrem o bloco, ou nenhum abre.
          ('$um O rio.', '$dois A nota.'),
          ('O rio$um secou.', 'A nota$dois do rio.'),
        ]) {
          final t = text('<h2>Título</h2><p>$a</p>$fim<p>$b</p>');
          expect(_rolesText(t, TextRole.noteBody), isEmpty, reason: a);
        }
        // A `class` de nota no alvo desfaz a dúvida.
        final t = text(
          '<h2>Título</h2><p>$dois O rio.</p>$fim'
          '<p class="footnote">$um A nota.</p>',
        );
        expect(_rolesText(t, TextRole.noteBody), ['[1] A nota.']);
      });

      test('âncora vazia logo antes do link (Gutenberg) é o id da chamada', () {
        for (final gap in ['', ' ', '\n']) {
          final t = text(
            '<p>O rio secou<a id="r1"/>$gap<a href="#n1">[1]</a> ontem.</p>'
            '$fim<div><p><a id="n1"/>$gap<a href="#r1">[1]</a> A nota do rio.'
            '</p></div>',
          );
          expect(_rolesText(t, TextRole.noteRef), ['[1]']);
          expect(_rolesText(t, TextRole.backlink), ['[1]']);
          expect(_rolesText(t, TextRole.noteBody), ['[1] A nota do rio.']);
        }
      });

      test('âncora que não é a do link: segue link', () {
        for (final anchor in [
          '<a id="r1"/> e ',
          '<a id="r1">secou</a>',
          '<span id="r1"/>',
          '<b><a id="r1"/></b>',
        ]) {
          final t = text(
            '<p>O rio$anchor<a href="#n1">[1]</a> ontem.</p>$fim'
            '<p id="n1"><a href="#r1">[1]</a> A nota do rio.</p>',
          );
          expect(_rolesText(t, TextRole.noteRef), isEmpty, reason: anchor);
          expect(_rolesText(t, TextRole.noteBody), isEmpty, reason: anchor);
        }
      });

      test('âncora vazia antes do link, nota antes da chamada ou noutro '
          'arquivo: o texto da chamada não é corpo', () async {
        const call =
            '<p>O rio secou<a id="r1"/><a href="#n1">[1]</a> ontem.'
            '</p>';
        const note = '<p><a id="n1"/><a href="#r1">[1]</a> A nota do rio.</p>';
        final t = text('<h2>Título</h2>$note$fim$call');
        expect(_rolesText(t, TextRole.noteBody), ['[1] A nota do rio.']);
        expect(_rolesText(t, TextRole.noteRef), ['[1]']);

        for (final (open, close) in [('', ''), ('[', ']')]) {
          final book = await notesBook({
            'cap1.xhtml':
                '<h1>Um</h1>${call.replaceAll('#n1', 'notas.xhtml#n1')}',
            'notas.xhtml':
                '<h1>Notas</h1>${note.replaceAll('#r1', 'cap1.xhtml#r1')}'
                    .replaceAll('<p><a id="n1"/>', '<p>$open<a id="n1"/>')
                    .replaceAll('</a> A nota', '</a>$close A nota'),
          }, epub2: true);
          Future<List<String>> bodies(
            String file,
            String from,
            String id,
          ) async {
            final c = await _buildFromBook(
              book,
              file,
              notes: NoteContext(
                path: notesPath(file),
                incoming: {
                  id: [
                    callSignals(
                      book.tree(from),
                      book.named(from, 'a').last,
                      path: notesPath(from),
                      superscript: false,
                    ),
                  ],
                },
              ),
            );
            return _rolesText(c.text, TextRole.noteBody);
          }

          expect(await bodies('notas.xhtml', 'cap1.xhtml', 'n1'), [
            '$open[1]$close A nota do rio.',
          ]);
          expect(await bodies('cap1.xhtml', 'notas.xhtml', 'r1'), isEmpty);
        }
      });

      test('quem é a nota: popup e fala', () {
        String txt(String call) => '<p>O rio secou$call ontem.</p>$fim';
        String cell(String call) =>
            '<table><tr><td>10</td><td>$call</td></tr></table>';
        const c1 = '<sup><a id="r1" href="#n1">1</a></sup>';
        const c2 = '<sup><a id="r2" href="#n2">2</a></sup>';
        const volta = '<a id="n1" href="#r1">1</a>';
        // (caso, corpo, alvos dos links que abrem o popup, textos calados).
        for (final (name, body, popup, muted) in [
          (
            'colchete fora do link, nos dois',
            '${txt('[<a id="r1" href="#n1">1</a>]')}<p>[$volta] A nota.</p>',
            ['n1'],
            ['[1] A nota.'],
          ),
          (
            'colchete fora do link, na nota',
            '${txt(c1)}<p>[$volta] A nota.</p>',
            ['n1'],
            ['[1] A nota.'],
          ),
          (
            'rótulo antes do número',
            '${txt(c1)}<p>Nota $volta: a nota.</p>',
            ['n1'],
            ['Nota 1: a nota.'],
          ),
          (
            'palavra colada não é rótulo',
            '<p>Poemas.$volta Artigos.</p>$fim'
                '<p><a id="r1" href="#n1">1</a> Por permissão.</p>',
            ['r1'],
            ['1 Por permissão.'],
          ),
          (
            'volta no fim, id no bloco',
            '${txt(c1)}<p id="n1">A nota. <a href="#r1">[1]</a></p>',
            ['n1'],
            <String>[],
          ),
          (
            'volta no fim, id no link',
            '${txt(c1)}<p>A nota. <a id="n1" href="#r1">[1]</a></p>',
            // Nenhum abre: dúvida. O popup fica nos dois, e a fala os lê.
            ['n1', 'r1'],
            <String>[],
          ),
          (
            'parágrafo que volta pelo id dele',
            '<p id="p12">O rio secou$c1 ontem.</p>$fim'
                '<p>A nota. <a id="n1" href="#p12">[1]</a></p>',
            ['n1', 'p12'],
            <String>[],
          ),
          (
            'várias voltas (Wikipedia)',
            '<p>O rio<sup><a id="r1" href="#n1">[1]</a></sup> secou'
                '<sup><a id="r2" href="#n1">[1]</a></sup>.</p>$fim'
                '<ol><li id="n1">^ <a href="#r1">a</a> <a href="#r2">b</a> '
                'A nota.</li></ol>',
            ['n1', 'n1'],
            ['^ a b A nota.'],
          ),
          (
            'chamada sozinha na célula, nota com rótulo',
            '${cell('<a id="r1" href="#n1">a</a>')}'
                '<p>Nota <a id="n1" href="#r1">a</a>: estimado.</p>',
            ['n1', 'r1'],
            <String>[],
          ),
          (
            'chamada sozinha na célula, volta no fim',
            '${cell('<sup><a id="r1" href="#n1">a</a></sup>')}'
                '<p id="n1">Estimado. <a href="#r1">[a]</a></p>',
            ['n1'],
            <String>[],
          ),
          (
            'chamada sozinha no parágrafo, volta no fim',
            '<p>[<a id="r1" href="#n1">1</a>]</p>$fim'
                '<p>Nota do autor <a id="n1" href="#r1">1</a>: a nota.</p>',
            ['n1', 'r1'],
            <String>[],
          ),
          (
            'chamada sozinha sob a figura, volta no fim',
            '<div><img src="a.png" alt="Um rio"/>'
                '<p><sup><a id="r1" href="#n1">1</a></sup></p></div>$fim'
                '<p>A nota. <a id="n1" href="#r1">[1]</a></p>',
            ['n1', 'r1'],
            <String>[],
          ),
          (
            'número com texto depois não está sozinho',
            '<p><a id="r1" href="#n1">1</a> A nota.</p>$fim'
                '<p>O rio secou.<a id="n1" href="#r1">1</a></p>',
            ['r1'],
            ['1 A nota.'],
          ),
          (
            'chamada depois do valor na célula, nota abaixo da tabela',
            '${cell('7<sup><a id="r1" href="#n1">a</a></sup>')}'
                '<p><a id="n1" href="#r1">a</a> Estimado.</p>',
            ['n1'],
            ['a Estimado.'],
          ),
          (
            'id da nota no p',
            '${txt(c1)}<p id="n1"><sup><a href="#r1">1</a></sup> A nota.</p>',
            ['n1'],
            ['1 A nota.'],
          ),
          (
            'id da nota no p, antes do texto',
            '<p id="n1"><sup><a href="#r1">1</a></sup> A nota.</p>$fim'
                '${txt(c1)}',
            ['n1'],
            ['1 A nota.'],
          ),
          (
            'id da nota no li, com p dentro',
            '<ol><li id="n1"><p><sup><a href="#r1">1</a></sup> A nota.</p>'
                '</li></ol>$fim${txt(c1)}',
            ['n1'],
            ['1 A nota.'],
          ),
          (
            'id nos dois parágrafos: o do texto não vira id da chamada',
            '<p id="r1">O rio secou<sup><a href="#n1">1</a></sup> ontem.</p>'
                '$fim<p id="n1"><sup><a href="#r1">1</a></sup> A nota.</p>',
            ['n1'],
            ['1 A nota.'],
          ),
          (
            'link comum para o parágrafo da chamada não é volta',
            '<p id="p1">O rio secou<a href="#n1">1</a> ontem.</p>$fim'
                '<p id="n1">A nota, de <a href="#p1">1</a> e outros.</p>',
            <String>[],
            <String>[],
          ),
          (
            'nota que cita outra',
            '${txt(c1)}${txt(c2)}'
                '<p>$volta Nota um; ver <a href="#n2">2</a>.</p>'
                '<p><a id="n2" href="#r2">2</a> Nota dois; ver '
                '<a href="#n1">1</a>.</p>',
            ['n1', 'n2'],
            ['1 Nota um; ver 2.', '2 Nota dois; ver 1.'],
          ),
          (
            'duas chamadas, uma nota',
            '${txt(c1)}${txt('<sup><a id="r2" href="#n1">1</a></sup>')}'
                '<p>$volta A nota.</p>',
            ['n1', 'n1'],
            ['1 A nota.'],
          ),
          (
            'notas num parágrafo só, com br',
            '${txt(c1)}${txt(c2)}'
                '<p>$volta Nota um.<br/><a id="n2" href="#r2">2</a> Dois.</p>',
            ['n1', 'n2', 'r2'],
            ['1 Nota um.\n2 Dois.'],
          ),
          (
            'sumário com romano, título em p',
            '<p><a id="t1"/><a href="#c1">I</a> A partida</p>$fim'
                '<p><a id="c1"/><a href="#t1">I</a></p>$fim',
            ['c1', 't1'],
            <String>[],
          ),
        ]) {
          final c = _build('<h2>Título</h2>$fim$body', notes: true);
          expect(_popups(c), popup, reason: '$name: popup');
          expect(_rolesText(c.text, TextRole.noteBody), muted, reason: name);
        }
      });

      test('chamada depois de texto: o popup dela fica e o texto é lido, '
          'seja qual for a nota', () {
        for (final before in ['O rio secou', 'Assim ', '— Não! ', 'Um.<br/>']) {
          for (final (note, number) in [
            ('@ A nota.', true),
            ('Nota @: a nota.', true),
            ('A nota. @', false),
            ('Nota do autor @: a nota.', false),
            ('注@ A nota.', false),
          ]) {
            for (final onBlock in [false, true]) {
              final id = onBlock ? ' id="n1"' : '';
              final p =
                  '<p>$before<a id="r1" href="#n1">[1]</a> — disse ele.</p>';
              final n = note.replaceFirst(
                '@',
                '<a${onBlock ? '' : ' id="n1"'} href="#r1">[1]</a>',
              );
              for (final body in ['$p$fim<p$id>$n</p>', '<p$id>$n</p>$fim$p']) {
                final c = _build('<h2>Título</h2>$fim$body', notes: true);
                final reason = '$before | $note | $onBlock';
                expect(
                  _popups(c)..sort(),
                  // Sem id no link, o número da nota já não abria o popup.
                  number || onBlock ? ['n1'] : ['n1', 'r1'],
                  reason: reason,
                );
                expect(
                  _rolesText(c.text, TextRole.noteBody),
                  number ? [note.replaceFirst('@', '[1]')] : isEmpty,
                  reason: reason,
                );
              }
            }
          }
        }
      });

      test('não é nota: segue link', () {
        for (final (name, body, label) in [
          (
            'bibliografia sem volta',
            '<p>Como diz<a id="r1" href="#b1">[1]</a> o autor.</p>$fim'
                '<p id="b1">[1] Autor, Obra.</p>',
            '[1]',
          ),
          (
            'palavra',
            '<p>Veja <a id="r1" href="#n1">aqui</a> o resto.</p>$fim'
                '<p id="n1">O resto. <a href="#r1">voltar</a></p>',
            'aqui',
          ),
          (
            'sumário que aponta para o título, com volta',
            '<p>Capítulo <a id="r1" href="#c1">1</a></p>$fim'
                '<h2 id="c1"><a href="#r1">Um</a></h2><p>Texto.</p>',
            '1',
          ),
          (
            'número que abre a linha do sumário, com volta',
            '<p>Sumário</p>'
                '<p><a id="r1" href="#c1">1</a> O começo</p>$fim'
                '<p id="c1"><a href="#r1">Um</a></p><p>Texto.</p>',
            '1',
          ),
        ]) {
          final t = text(body);
          expect(_rolesText(t, TextRole.noteRef), isEmpty, reason: name);
          expect(_rolesText(t, TextRole.link), contains(label), reason: name);
        }
      });

      test('alvo com marca de nota, sem link de volta: noteRef se o texto é '
          'curto', () {
        for (final mark in [
          'epub:type="footnote"',
          'epub:type="endnote"',
          'role="doc-footnote"',
        ]) {
          final t = text(
            '<p>O rio secou<a href="#n1">[1]</a> ontem, e '
            '<a href="#n1">a nota conta por quê</a>.</p>$fim'
            '<div $mark id="n1"><p>A nota do rio.</p></div>',
          );
          expect(_rolesText(t, TextRole.noteRef), ['[1]'], reason: mark);
          expect(_rolesText(t, TextRole.link), [
            'a nota conta por quê',
          ], reason: mark);
        }
        // Sem texto antes no bloco, e sem marca nem link de volta.
        for (final body in [
          '<p><a href="#n1">1</a> O rio</p>$fim'
              '<div epub:type="endnote" id="n1"><p>A nota do rio.</p></div>',
          '<p>O rio<a href="#n1">1</a></p>$fim'
              '<div id="n1"><p>A nota do rio.</p></div>',
        ]) {
          final t = text(body);
          expect(_rolesText(t, TextRole.noteRef), isEmpty, reason: body);
          expect(_rolesText(t, TextRole.link), ['1'], reason: body);
        }
      });

      // Alvo marcado e, sem marca, com link de volta para cada chamada.
      Iterable<ReadingText> both(String before, String link, String after) => [
        text(
          '<p>$before<a href="#n1">$link</a>$after</p>$fim'
          '<div epub:type="footnote" id="n1"><p>A nota.</p></div>',
        ),
        text(
          '<p>$before<a id="r1" href="#n1">$link</a>$after</p>$fim'
          '<p id="n1">A nota. <a href="#r1">voltar</a></p>',
        ),
      ];

      test('pulada: entre colchetes, símbolo ou colada ao texto', () {
        for (final (before, link) in [
          ('O rio secou ', '[1]'),
          ('O rio secou ', '(a)'),
          ('O rio secou ', ' [iv] '),
          ('O rio secou ', '*'),
          ('O rio secou&#xA0;', '†'),
          ('O rio secou ', '‡'),
          ('O rio secou', '1'),
          ('O rio secou', 'a'),
          ('O rio secou', 'iv'),
          ('O rio <i>secou</i>', '1'),
          ('O rio secou.', '1'),
          ('O rio secou,', '1'),
          ('O rio secou;', '1'),
          ('O rio secou!', '1'),
          ('O rio secou…', '1'),
          ('O rio secou”', '1'),
          ('O rio “secou.”', '1'),
          ('O rio "secou"', '1'),
          ('O rio «secou»', '1'),
          ('O rio secou (1990)', '1'),
          ('O rio secou em “1990”', '1'),
          ('Cafe&#x301;', '1'),
          ('ver nota ', '[3]'),
          ('注', '3'),
        ]) {
          for (final t in both(before, link, ' ontem.')) {
            expect(
              [for (final r in _rolesText(t, TextRole.noteRef)) r.trim()],
              [link.trim()],
              reason: '$before<$link>',
            );
          }
        }
      });

      test('lida: solta, em intervalo ou depois de número', () {
        for (final (before, link) in [
          ('Como dito, ver nota ', '3'),
          ('Como dito, ver nota', ' 3'),
          ('Como dito, ver nota&#xA0;', '3'),
          ('ver nota ', 'A'),
          ('ver notas 3 e ', '4'),
          ('ver notas 3-', '4'),
          ('ver notas 3–', '4'),
          ('ver notas 3—', '4'),
          ('ver notas 3/', '4'),
          ('ver notas 3,', '4'),
          ('ver notas 3.', '4'),
          ('ver notas 3:', '4'),
          ('ver nota [', '3'),
          ('ver nota (', '3'),
          ('ver nota "', '3'),
          ('ver nota “', '3'),
          ('ver nota »', '3'),
          ('ver nota ("', '3'),
          ('Sumário<br/>', 'II'),
          ('Partes: I ', 'II'),
          ('innocence ', '6'),
          ('<img src="m.png" alt="x"/>', '1'),
          ('O texto <img src="m.png" alt="x"/>', '1'),
        ]) {
          for (final t in both(before, link, ' fim.')) {
            expect(
              _rolesText(t, TextRole.noteRef),
              isEmpty,
              reason: '$before<$link>',
            );
          }
        }
      });

      test('§ e ¶: só com a nota marcada, como no popup', () {
        for (final symbol in ['§', '¶']) {
          final [marked, back] = both('O rio secou ', symbol, '.').toList();
          expect(_rolesText(marked, TextRole.noteRef), [symbol]);
          expect(_rolesText(back, TextRole.noteRef), isEmpty);
        }
      });

      test('com sobrescrito ou marca própria, também a solta', () {
        for (final call in [
          '<sup><a href="#n1">3</a></sup>',
          '<a epub:type="noteref" href="#n1">3</a>',
          '<a role="doc-noteref" href="#n1">3</a>',
        ]) {
          final t = text(
            '<p>O rio secou $call ontem.</p>$fim'
            '<div epub:type="endnote" id="n1"><p>A nota.</p></div>',
          );
          expect(_rolesText(t, TextRole.noteRef), ['3'], reason: call);
        }
      });

      test('alvo da navegação segue link', () {
        final matched = matchSource(
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<p>Parte <a id="r1" href="#c1">1</a></p>$fim'
          '<p id="c1"><a href="#r1">Um</a></p></body></html>',
          defaultSheet: true,
        );
        final t = buildReadingText(
          _spine,
          matched.tree,
          restyleChecked(matched, ReaderPreferences.none),
          linkPass(matched.tree, path: matched.path),
          notes: NoteContext(
            path: matched.path,
            isNavTarget: (_, id) => id == 'c1',
          ),
        );
        expect(_rolesText(t, TextRole.noteRef), isEmpty);
        expect(_rolesText(t, TextRole.link), contains('1'));
      });
    });

    test('textBetween entre capítulos → ArgumentError', () {
      final t = _build('<p>a</p>').text;
      expect(
        () => t.textBetween(
          DocumentPosition(_spine, 0, 0),
          DocumentPosition(_spine + 1, 0, 0),
        ),
        throwsArgumentError,
      );
    });

    test('end é o fim do capítulo', () {
      final c = _build('<p>abc</p>');
      expect(c.text.end, _p(c.tree.nodeCount, 0));
      expect(c.text.offsetOf(c.text.end), 3);
      expect(c.text.positionAt(3), c.text.end);
      expect(c.text.retainedBytes, greaterThan(0));
    });

    test('ChapterReading junta texto e links', () {
      final c = _build('<p>a</p>');
      final r = ChapterReading(c.text, c.links);
      expect(r.spine, _spine);
    });
  });

  group('sameReadingStyle', () {
    MatchedDocument matched(String css) => matchSource(
      '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>n</title>'
      '<style>$css</style></head>'
      '<body><p>a <span class="w">b</span> <sup>1</sup></p></body></html>',
      defaultSheet: true,
    );

    test('fonte, tamanho, espaçamento e cor: mesmo texto', () {
      final m = matched('');
      final base = restyleChecked(m, ReaderPreferences.none);
      for (final prefs in const [
        ReaderPreferences(fontSize: Preference(1.5)),
        ReaderPreferences(lineHeight: Preference(2)),
        ReaderPreferences(fontFamily: Preference('serif')),
        ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF000000,
              text: 0xFFFFFFFF,
              link: 0xFF00FF00,
            ),
          ),
        ),
      ]) {
        expect(sameReadingStyle(base, restyleChecked(m, prefs)), isTrue);
      }
    });

    test(
      'display, visibility, white-space ou vertical-align mudam o texto',
      () {
        final base = restyleChecked(matched(''), ReaderPreferences.none);
        for (final css in [
          '.w{display:none}',
          '.w{visibility:hidden}',
          'p{white-space:pre}',
          '.w{vertical-align:super}',
        ]) {
          expect(
            sameReadingStyle(
              base,
              restyleChecked(matched(css), ReaderPreferences.none),
            ),
            isFalse,
            reason: css,
          );
        }
      },
    );
  });

  group('quebra de bloco, idioma e fim de intervalo', () {
    int nodeOf(DocumentTree tree, String text) {
      for (var n = 0; n < tree.nodeCount; n++) {
        if (tree.kindOf(n) == NodeKind.text && tree.textOf(n) == text) return n;
      }
      throw StateError('sem o nó "$text"');
    }

    test('isBlockBreak é só o \\n entre blocos', () {
      final t = _build('<p>um<br/>dois</p><p>três</p>').text;
      expect(t.text, 'um\ndois\ntrês');
      expect(t.isBlockBreak(2), isFalse);
      expect(t.isBlockBreak(7), isTrue);
      expect(t.isBlockBreak(0), isFalse);
      expect(() => t.isBlockBreak(t.text.length), throwsRangeError);
    });

    test('o \\n que fecha o bloco faz as vezes da fronteira', () {
      final br = _build('<p>um<br/></p><p>dois</p>').text;
      expect(br.text, 'um\ndois');
      expect(br.isBlockBreak(2), isTrue);
      final pre = _build('<pre>a\n</pre><p>b</p>').text;
      expect(pre.text, 'a\nb');
      expect(pre.isBlockBreak(1), isTrue);
      expect(_build('<p>um<br/>dois</p>').text.isBlockBreak(2), isFalse);
    });

    test('o \\n de pre e de pre-line não é quebra de bloco', () {
      expect(_build('<pre>a\nb</pre>').text.isBlockBreak(1), isFalse);
      final t = _build('<p style="white-space:pre-line">a\nb</p>').text;
      expect(t.text, 'a\nb');
      expect(t.isBlockBreak(1), isFalse);
    });

    test('languageAt: o mais próximo, com herança e xml:lang', () {
      final t = _build(
        '<p>Olá <span xml:lang="en">world</span>.</p><p lang="">x</p>',
        htmlAttrs: 'lang="pt-BR"',
      ).text;
      expect(t.text, 'Olá world.\nx');
      expect(t.languageAt(0), 'pt-BR');
      expect(t.languageAt(3), 'pt-BR'); // o espaço é do `p`
      expect(t.languageAt(4), 'en');
      expect(t.languageAt(9), 'pt-BR');
      expect(t.languageAt(11), '');
    });

    test('languageAt: sem declaração é null; valor aparado', () {
      expect(_build('<p>x</p>').text.languageAt(0), isNull);
      expect(_build('<p lang=" fr ">x</p>').text.languageAt(0), 'fr');
    });

    test('languageAt: xml:lang vence lang no mesmo elemento', () {
      final t = _build('<p><span lang="fr" xml:lang="de">x</span></p>').text;
      expect(t.languageAt(0), 'de');
    });

    test('as corridas só mudam com o idioma', () {
      final t = _build(
        '<p>a <b>b</b> <i lang="en">c</i> d</p>',
        htmlAttrs: 'lang="pt"',
      ).text;
      expect(t.languageRunValue, ['pt', 'en', 'pt']);
      expect(t.languageRunStart.length, 3);
    });

    test('endPositionAt: logo depois do caractere end − 1', () {
      final b = _build('<p>Um <b>dois</b></p>');
      final t = b.text;
      final um = nodeOf(b.tree, 'Um ');
      final dois = nodeOf(b.tree, 'dois');
      expect(t.endPositionAt(7), DocumentPosition(_spine, dois, 4));
      expect(t.endPositionAt(2), DocumentPosition(_spine, um, 2));
      expect(t.endPositionAt(0), t.positionAt(0));
    });

    test('endPositionAt conta o U+00AD do livro no nó', () {
      final b = _build('<p>extra\u00ADordinário</p>');
      expect(b.text.text, 'extraordinário');
      expect(
        b.text.endPositionAt(14),
        DocumentPosition(_spine, nodeOf(b.tree, 'extra\u00ADordinário'), 15),
      );
    });

    test('endPositionAt de elemento e do \\n entre blocos', () {
      final t = _build('<p>a<img alt="x"/></p><p>b</p>').text;
      expect(t.endPositionAt(2), t.positionAt(2));
      expect(t.text, 'a\uFFFC\nb');
      expect(t.endPositionAt(3), t.positionAt(3));
    });

    test('retainedBytes cresce com as corridas de idioma', () {
      final plain = _build('<p>a <i>b</i> c</p>').text;
      final langs = _build(
        '<p>a <i lang="en">b</i> c</p>',
        htmlAttrs: 'lang="pt"',
      ).text;
      expect(plain.text, langs.text);
      expect(langs.retainedBytes, greaterThan(plain.retainedBytes));
    });
  });
}
