import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart';

import '../../../support/notes_fixture.dart';

/// Classifica a chamada `callId` de [callFile] para o alvo `targetId` de
/// [targetFile] em [book].
NoteDetection? _classify(
  NotesBook book, {
  String callFile = 'cap1.xhtml',
  required String callId,
  String? targetFile,
  required String targetId,
  bool superscript = false,
  bool navTarget = false,
}) {
  final file = targetFile ?? callFile;
  return classifyNote(
    callTree: book.tree(callFile),
    callElement: book.byId(callFile, callId),
    callSuperscript: superscript,
    targetTree: book.tree(file),
    targetElement: book.byId(file, targetId),
    targetIsNavTarget: navTarget,
    sameDocument: file == callFile,
  );
}

/// O `<a>` de [file] cujo `href` é [href].
int _linkTo(NotesBook book, String file, String href) {
  final tree = book.tree(file);
  return book
      .named(file, 'a')
      .firstWhere((a) => tree.attribute(a, Namespaces.none, 'href') == href);
}

void main() {
  group('isNoteRefText / isBacklinkText', () {
    test('formas de chamada', () {
      for (final t in [
        '1',
        '12',
        '[3]',
        '(4)',
        'a',
        'iv',
        'XII',
        '*',
        '**',
        '†',
        '‡',
        ' 7 ',
      ]) {
        expect(isNoteRefText(t), isTrue, reason: t);
      }
      for (final t in ['', 'Capítulo 3', '12345', 'ab', '1a', '↩', '1.']) {
        expect(isNoteRefText(t), isFalse, reason: t);
      }
      expect(isNoteRefText('12345', maxChars: 5), isTrue);
    });

    test('setas de volta', () {
      for (final t in ['↩', '↩︎', ' ↑ ', '⤴', '^', '[↩]']) {
        expect(isBacklinkText(t), isTrue, reason: t);
      }
      for (final t in ['Voltar', '1', '↩↩', '']) {
        expect(isBacklinkText(t), isFalse, reason: t);
      }
    });
  });

  group('classifyNote', () {
    test('(a) chamada noteref → semantic', () async {
      final book = await notesSemanticAside();
      expect(
        _classify(book, callId: 'r1', targetId: 'n1'),
        NoteDetection.semantic,
      );
    });

    test('(b) alvo endnote em outro arquivo → semantic', () async {
      final book = await notesEndnotesFile();
      expect(
        _classify(
          book,
          callId: 'r1',
          targetFile: 'notas.xhtml',
          targetId: 'e1',
          superscript: true,
        ),
        NoteDetection.semantic,
      );
    });

    test('alvo num p dentro de aside semântico → semantic', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a href="#n1" id="r1">ver</a>.</p>'
            '<aside epub:type="footnote"><p id="n1">A nota.</p></aside>',
      });
      expect(
        _classify(book, callId: 'r1', targetId: 'n1'),
        NoteDetection.semantic,
      );
    });

    test('(c) EPUB 2 no mesmo arquivo, sobrescrito → heuristic', () async {
      final book = await notesEpub2SameFile();
      expect(
        _classify(book, callId: 'r1', targetId: 'n1', superscript: true),
        NoteDetection.heuristic,
      );
      // Só o link de volta (no mesmo arquivo) já é sinal forte.
      expect(
        _classify(book, callId: 'r1', targetId: 'n1'),
        NoteDetection.heuristic,
      );
    });

    test('(d) EPUB 2 em notas.xhtml, sobrescrito → heuristic', () async {
      final book = await notesEpub2SeparateFile();
      expect(
        _classify(
          book,
          callId: 'r1',
          targetFile: 'notas.xhtml',
          targetId: 'n1',
          superscript: true,
        ),
        NoteDetection.heuristic,
      );
      // O link de volta entre arquivos (`cap1.xhtml#r1`) basta.
      expect(
        _classify(
          book,
          callId: 'r1',
          targetFile: 'notas.xhtml',
          targetId: 'n1',
        ),
        NoteDetection.heuristic,
      );
    });

    test('(d) sem sobrescrito e sem link de volta → null', () async {
      final book = await notesEpub2SeparateFile();
      final call = _linkTo(book, 'cap1.xhtml', 'notas.xhtml#n2');
      expect(
        classifyNote(
          callTree: book.tree('cap1.xhtml'),
          callElement: call,
          callSuperscript: false,
          targetTree: book.tree('notas.xhtml'),
          targetElement: book.byId('notas.xhtml', 'n2'),
          targetIsNavTarget: false,
          sameDocument: false,
        ),
        isNull,
      );
    });

    test('link de volta entre arquivos exige caminho no href', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<h1>Um</h1><p>Texto<a href="notas.xhtml#n1" id="r1">1</a>.</p>',
        'notas.xhtml': '<h1>Notas</h1><p id="n1">Nota. <a href="#r1">↩</a></p>',
      }, epub2: true);
      expect(
        _classify(
          book,
          callId: 'r1',
          targetFile: 'notas.xhtml',
          targetId: 'n1',
        ),
        isNull,
      );
    });

    test('nota que é o primeiro bloco do arquivo → null', () async {
      final book = await notesEpub2SeparateFile();
      expect(
        _classify(
          book,
          callId: 'r3',
          targetFile: 'notas-soltas.xhtml',
          targetId: 's1',
          superscript: true,
        ),
        isNull,
      );
    });

    test('só a class "note" (sinal fraco) não basta', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<h1>Um</h1><p>Texto<a class="noteref" href="#n1" id="r1">1</a>'
            '.</p><p class="footnote" id="n1">A nota.</p>',
      }, epub2: true);
      final signals = noteSignals(
        callTree: book.tree('cap1.xhtml'),
        callElement: book.byId('cap1.xhtml', 'r1'),
        callSuperscript: false,
        targetTree: book.tree('cap1.xhtml'),
        targetElement: book.byId('cap1.xhtml', 'n1'),
        targetIsNavTarget: false,
        sameDocument: true,
      );
      expect(signals.noteClass, isTrue);
      expect(signals.shortText, isTrue);
      expect(signals.smallTarget, isTrue);
      expect(signals.detection, isNull);
    });

    test('alvo maior que kNoteMaxTargetChars → null', () async {
      final long = 'palavra ' * (kNoteMaxTargetChars ~/ 7 + 10);
      final book = await notesBook({
        'cap1.xhtml':
            '<h1>Um</h1><p>Texto<sup><a href="#n1" id="r1">1</a></sup>.</p>'
            '<p id="n1">$long</p>',
      }, epub2: true);
      expect(
        _classify(book, callId: 'r1', targetId: 'n1', superscript: true),
        isNull,
      );
    });

    group('(g) falsos positivos', () {
      test('sumário interno e "ver capítulo 3" → null', () async {
        final book = await notesFalsePositives();
        for (final id in ['t3', 'v3']) {
          expect(
            _classify(book, callId: id, targetId: 'cap3', superscript: true),
            isNull,
            reason: id,
          );
        }
      });

      test('índice remissivo para h2 → null', () async {
        final book = await notesFalsePositives();
        expect(
          _classify(book, callId: 'i12', targetId: 'p12', superscript: true),
          isNull,
        );
      });

      test('link curto para o primeiro bloco de cap2 → null', () async {
        final book = await notesFalsePositives();
        expect(
          _classify(
            book,
            callId: 'l2',
            targetFile: 'cap2.xhtml',
            targetId: 'c2',
            superscript: true,
          ),
          isNull,
        );
      });

      test(
        'alvo da navegação → null (o mesmo alvo fora do nav é nota)',
        () async {
          final book = await notesFalsePositives();
          NoteDetection? classify({required bool nav}) => _classify(
            book,
            callId: 'ls',
            targetFile: 'cap2.xhtml',
            targetId: 's2',
            superscript: true,
            navTarget: nav,
          );
          expect(classify(nav: true), isNull);
          expect(classify(nav: false), NoteDetection.heuristic);
        },
      );
    });
  });

  group('extractNote', () {
    test('marcador "1." e link de volta saem', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final n1 = book.byId('cap1.xhtml', 'n1');
      final e = extractNote(tree, n1, callId: 'r1', callLabel: '1')!;
      expect(e.block, n1);
      expect(e.blocks, hasLength(1));
      expect(extractedText(tree, e), 'O rio foi desviado no século XIX.');
      // O link de volta sai inteiro.
      final back = _linkTo(book, 'cap1.xhtml', '#r1');
      expect(e.skip, contains((node: back, start: 0, end: -1)));
    });

    test('número como link de volta sai inteiro', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final e = extractNote(tree, book.byId('cap1.xhtml', 'n2'))!;
      expect(extractedText(tree, e), 'O mar era longe.');
    });

    test('(c) número e ↩ saem, com e sem callId', () async {
      final book = await notesEpub2SameFile();
      final tree = book.tree('cap1.xhtml');
      final n1 = book.byId('cap1.xhtml', 'n1');
      expect(
        extractedText(tree, extractNote(tree, n1, callId: 'r1')!),
        'Texto.',
      );
      expect(extractedText(tree, extractNote(tree, n1)!), 'Texto.');
    });

    test('(d) nota em notas.xhtml', () async {
      final book = await notesEpub2SeparateFile();
      final tree = book.tree('notas.xhtml');
      final e = extractNote(
        tree,
        book.byId('notas.xhtml', 'n1'),
        callId: 'r1',
        callLabel: '1',
      )!;
      expect(extractedText(tree, e), 'Texto da nota.');
    });

    test('li de ol → sem número, só o texto', () async {
      final book = await notesEndnotesFile();
      final tree = book.tree('notas.xhtml');
      final e1 = book.byId('notas.xhtml', 'e1');
      final e = extractNote(tree, e1, callId: 'r1')!;
      expect(e.block, e1);
      expect(extractedText(tree, e), 'Texto da nota de fim.');
      expect(
        extractedText(tree, extractNote(tree, book.byId('notas.xhtml', 'e2'))!),
        'Outra nota de fim.',
      );
    });

    test('marcadores em texto iguais ao rótulo: [1], (a), a., *, †', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p id="m1">[1] Um.</p><p id="m2">(a) Dois.</p>'
            '<p id="m3">a. Três.</p><p id="m4">* Quatro.</p>'
            '<p id="m5">† Cinco.</p><p id="m6">1) Seis.</p>'
            '<p id="w1">A casa.</p><p id="w2">I was here.</p>'
            '<p id="m7"><sup><a href="#x">[7]</a></sup>. Sete.</p>',
      });
      final tree = book.tree('cap1.xhtml');
      String text(String id, [String? label]) => extractedText(
        tree,
        extractNote(tree, book.byId('cap1.xhtml', id), callLabel: label)!,
      );
      expect(text('m1', '[1]'), 'Um.');
      expect(text('m2', 'a'), 'Dois.');
      expect(text('m3', 'a'), 'Três.');
      expect(text('m4', '*'), 'Quatro.');
      expect(text('m5', '†'), 'Cinco.');
      expect(text('m6', '1'), 'Seis.');
      expect(text('w1', 'A'), 'A casa.');
      expect(text('w2', 'I'), 'I was here.');
      // Marcador com link de volta sai mesmo sem rótulo.
      expect(text('m7'), 'Sete.');
      // Sem rótulo, ou com outro rótulo, o número em texto fica.
      expect(text('m1'), '[1] Um.');
      expect(text('m6', '2'), '1) Seis.');
    });

    test(
      'a nota não perde conteúdo: número só sai se é o da chamada',
      () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<p id="y1">1850 foi o ano da cheia.</p>'
              '<p id="t3">3. Texto</p>'
              '<p id="s3"><span>3</span> Texto</p>',
        });
        final tree = book.tree('cap1.xhtml');
        String text(String id, String? label) => extractedText(
          tree,
          extractNote(tree, book.byId('cap1.xhtml', id), callLabel: label)!,
        );
        expect(text('y1', '3'), '1850 foi o ano da cheia.');
        expect(text('y1', null), '1850 foi o ano da cheia.');
        expect(text('t3', '3'), 'Texto');
        expect(text('t3', ' [3] '), 'Texto');
        expect(text('t3', null), '3. Texto');
        // Marcador-elemento sem link: só sai igual ao rótulo.
        expect(text('s3', '3'), 'Texto');
        expect(text('s3', '4'), '3 Texto');
        expect(text('s3', null), '3 Texto');
      },
    );

    test('linkPass usa o texto da chamada como rótulo', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a epub:type="noteref" href="#n1">3</a>.</p>'
            '<aside epub:type="footnote" id="n1"><p>1850 foi o ano.</p>'
            '</aside>',
      });
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
      );
      expect(links.hiddenNotes, [book.byId('cap1.xhtml', 'n1')]);
    });

    test('id num span dentro do p → o p', () async {
      final book = await notesBook({
        'cap1.xhtml': '<p id="p1"><span id="n1">1</span> A nota.</p>',
      });
      final tree = book.tree('cap1.xhtml');
      final e = extractNote(
        tree,
        book.byId('cap1.xhtml', 'n1'),
        callLabel: '1',
      )!;
      expect(e.block, book.byId('cap1.xhtml', 'p1'));
      expect(extractedText(tree, e), 'A nota.');
    });

    test('(e) itálico, link externo e imagem ficam', () async {
      final book = await notesRichContent();
      final tree = book.tree('cap1.xhtml');
      final e = extractNote(tree, book.byId('cap1.xhtml', 'n1'), callId: 'r1')!;
      expect(extractedText(tree, e), 'Ver Obra em x.');
      final kept = {
        book.named('cap1.xhtml', 'i').single,
        book.named('cap1.xhtml', 'img').single,
        _linkTo(book, 'cap1.xhtml', 'http://x'),
      };
      expect(e.skip.where((s) => kept.contains(s.node)), isEmpty);
    });

    test('(f) aside com três p → três blocos', () async {
      final book = await notesMultiBlock();
      final tree = book.tree('cap1.xhtml');
      final n1 = book.byId('cap1.xhtml', 'n1');
      final e = extractNote(tree, n1, callId: 'r1')!;
      expect(e.block, n1);
      expect(e.blocks, book.named('cap1.xhtml', 'p').sublist(1));
      expect(e.blocks.length, 3);
      expect(
        extractedText(tree, e),
        'Primeiro parágrafo. Segundo parágrafo. Terceiro parágrafo.',
      );
    });

    test('âncora vazia antes dos p não impede os vários blocos', () async {
      final book = await notesBook({
        'cap1.xhtml': '<div id="n1"><a id="x"/><p>Um.</p><p>Dois.</p></div>',
      });
      final e = extractNote(
        book.tree('cap1.xhtml'),
        book.byId('cap1.xhtml', 'n1'),
      )!;
      expect(e.blocks, hasLength(2));
    });

    test('nota só com "1" e ↩ → null', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<aside epub:type="footnote" id="n1"><p><a href="#r1">1</a> '
            '<a href="#r1">↩</a></p></aside>',
      });
      final tree = book.tree('cap1.xhtml');
      final n1 = book.byId('cap1.xhtml', 'n1');
      expect(extractNote(tree, n1, callId: 'r1'), isNull);
      expect(extractNote(tree, n1), isNull);
    });

    test('nota só com imagem não é vazia', () async {
      final book = await notesBook({
        'cap1.xhtml': '<p id="n1">1. <img src="f.png" alt=""/></p>',
      });
      final e = extractNote(
        book.tree('cap1.xhtml'),
        book.byId('cap1.xhtml', 'n1'),
      );
      expect(e, isNotNull);
    });

    test('skip ordenado e faixas dentro dos nós', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final e = extractNote(tree, book.byId('cap1.xhtml', 'n1'), callId: 'r1')!;
      for (var i = 1; i < e.skip.length; i++) {
        expect(e.skip[i].node, greaterThanOrEqualTo(e.skip[i - 1].node));
      }
      for (final s in e.skip) {
        if (s.end == -1) {
          expect(tree.kindOf(s.node), NodeKind.element);
          expect(s.start, 0);
        } else {
          expect(tree.kindOf(s.node), NodeKind.text);
          expect(s.start, lessThan(s.end));
          expect(s.end, lessThanOrEqualTo(tree.textOf(s.node).length));
        }
      }
    });
  });
}
