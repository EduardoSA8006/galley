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

/// Os links internos com alvo existente de todos os arquivos de [book]:
/// chave `arquivo:índice do <a>` → (arquivo do alvo, id).
Map<String, (String, String)> _internalLinks(NotesBook book) {
  final out = <String, (String, String)>{};
  for (final MapEntry(key: path, value: tree) in book.trees.entries) {
    final file = path.substring(notesPath('').length);
    final as = tree.elementsNamed(Namespaces.xhtml, 'a');
    for (var i = 0; i < as.length; i++) {
      final href = tree.attribute(as[i], Namespaces.none, 'href');
      if (href == null || !href.contains('#')) continue;
      final hash = href.indexOf('#');
      final targetFile = hash == 0 ? file : href.substring(0, hash);
      final id = href.substring(hash + 1);
      if (book.trees[notesPath(targetFile)]?.elementById(id) == null) continue;
      out['$file:$i'] = (targetFile, id);
    }
  }
  return out;
}

/// A classificação e os sinais da chamada [key] de [_internalLinks] nas
/// quatro combinações de sobrescrito e alvo da navegação, num texto curto:
/// por combinação, `s`/`h`/`-` e os sinais em 0/1.
String _signature(NotesBook book, String key, (String, String) target) {
  final [file, index] = key.split(':');
  final callTree = book.tree(file);
  final call = callTree.elementsNamed(Namespaces.xhtml, 'a')[int.parse(index)];
  final (targetFile, id) = target;
  final out = <String>[];
  for (final nav in [false, true]) {
    for (final sup in [false, true]) {
      final args = (
        targetTree: book.tree(targetFile),
        targetElement: book.byId(targetFile, id),
        sameDocument: targetFile == file,
      );
      final detection = classifyNote(
        callTree: callTree,
        callElement: call,
        callSuperscript: sup,
        targetTree: args.targetTree,
        targetElement: args.targetElement,
        targetIsNavTarget: nav,
        sameDocument: args.sameDocument,
      );
      final s = noteSignals(
        callTree: callTree,
        callElement: call,
        callSuperscript: sup,
        targetTree: args.targetTree,
        targetElement: args.targetElement,
        targetIsNavTarget: nav,
        sameDocument: args.sameDocument,
      );
      String b(bool v) => v ? '1' : '0';
      out.add(
        '${switch (detection) {
          NoteDetection.semantic => 's',
          NoteDetection.heuristic => 'h',
          null => '-',
        }}'
        '${b(s.semanticRef)}${b(s.semanticTarget)}${b(s.shortText)}'
        '${b(s.superscript)}${b(s.backlink)}${b(s.smallTarget)}'
        '${b(s.noteClass)}',
      );
    }
  }
  return out.join(' ');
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

    test('isBacklinkSubtree = isBacklinkText do texto do elemento', () async {
      const texts = [
        '↩',
        '↩︎',
        ' ↑ ',
        '⤴',
        '^',
        '[↩]',
        '( ↩ )',
        '\u0085↩\u00a0',
        'Voltar',
        '1',
        '↩↩',
        '↩ ↩',
        '',
        '  ',
        '[]',
        'x↩',
        '↩.',
        '↩<i>︎</i>',
        '<i>[</i>↑<b>]</b>',
        '<i>↩</i><b>↑</b>',
      ];
      for (final t in texts) {
        final book = await notesBook({
          'cap1.xhtml': '<p><a href="#x" id="a">$t</a></p><p id="x">x</p>',
        });
        final tree = book.tree('cap1.xhtml');
        final a = book.byId('cap1.xhtml', 'a');
        expect(
          isBacklinkSubtree(tree, a),
          isBacklinkText(textContentOf(tree, a)),
          reason: t,
        );
      }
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

  test('callIdsOf: a âncora sem texto logo antes do link', () async {
    for (final (before, ids) in [
      ('<a id="a"/>', ['x', 'a']),
      ('<a id="a"> </a> ', ['x', 'a']),
      ('<a id="b"/><a id="a"/>', ['x', 'a']),
      ('<a id="a"/>, ', ['x']),
      ('<a id="a">texto</a>', ['x']),
      ('<a/>', ['x']),
      ('<span id="a"/>', ['x']),
      ('', ['x']),
    ]) {
      final book = await notesBook({
        'cap1.xhtml': '<p>O rio$before<a id="x" href="#n">1</a></p>',
      });
      final tree = book.tree('cap1.xhtml');
      final call = book.byId('cap1.xhtml', 'x');
      expect(callIdsOf(tree, call), ids, reason: before);
    }
  });

  group('callSignals / targetSignals', () {
    test('sinais da chamada', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final call = callSignals(
        tree,
        book.byId('cap1.xhtml', 'r1'),
        path: notesPath('cap1.xhtml'),
        superscript: true,
      );
      expect(call.path, notesPath('cap1.xhtml'));
      expect(call.callIds, ['r1']);
      expect(call.semanticRef, isTrue);
      expect(call.shortText, isTrue);
      expect(call.superscript, isTrue);
    });

    test('a composição dá a classificação de classifyNote', () async {
      final books = [
        await notesSemanticAside(),
        await notesEndnotesFile(),
        await notesEpub2SameFile(),
        await notesEpub2SeparateFile(),
        await notesFalsePositives(),
      ];
      for (final book in books) {
        for (final MapEntry(key: key, value: (targetFile, id))
            in _internalLinks(book).entries) {
          final [file, index] = key.split(':');
          final callTree = book.tree(file);
          final a = callTree.elementsNamed(
            Namespaces.xhtml,
            'a',
          )[int.parse(index)];
          for (final sup in [false, true]) {
            for (final nav in [false, true]) {
              final split = targetSignals(
                callSignals(
                  callTree,
                  a,
                  path: notesPath(file),
                  superscript: sup,
                ),
                book.tree(targetFile),
                book.byId(targetFile, id),
                targetIsNavTarget: nav,
                sameDocument: targetFile == file,
              );
              expect(
                split.detection,
                classifyNote(
                  callTree: callTree,
                  callElement: a,
                  callSuperscript: sup,
                  targetTree: book.tree(targetFile),
                  targetElement: book.byId(targetFile, id),
                  targetIsNavTarget: nav,
                  sameDocument: targetFile == file,
                ),
                reason: '$key sup=$sup nav=$nav',
              );
            }
          }
        }
      }
    });
  });

  group('chamada e nota que apontam uma para a outra', () {
    test('sinais guardados sem a árvore (detach) dão o mesmo', () async {
      for (final call in [
        '<a id="r1" href="n.xhtml#n1">1</a>',
        '<a href="n.xhtml#n1">1</a>',
        '<a id="r1" href="n.xhtml#n1">uma palavra</a>',
        '<a id="r1" epub:type="noteref" href="n.xhtml#n1">1</a>',
      ]) {
        for (final (open, note) in [
          ('<p>', 'A nota.'),
          ('<p>', '<a href="cap1.xhtml#r1">1</a> A nota.'),
          ('<p id="p1">', '<a href="cap1.xhtml#p1">1</a> A nota.'),
        ]) {
          final b = await notesBook({
            'cap1.xhtml': '$open O rio secou$call.</p>',
            'n.xhtml': '<p>Notas.</p><p id="n1">$note</p>',
          });
          final tree = b.tree('cap1.xhtml');
          List<Object?> signals({required bool detached}) {
            final c = callSignals(
              tree,
              _linkTo(b, 'cap1.xhtml', 'n.xhtml#n1'),
              path: notesPath('cap1.xhtml'),
              superscript: true,
            );
            if (detached) c.detach();
            final t = targetSignals(
              c,
              b.tree('n.xhtml'),
              b.byId('n.xhtml', 'n1'),
              targetIsNavTarget: false,
              sameDocument: false,
            );
            return [t.detection, t.backlink, t.smallTarget, t.ambiguous];
          }

          expect(
            signals(detached: true),
            signals(detached: false),
            reason: '$call $note',
          );
        }
      }
    });

    test('linkPlaceOf', () async {
      for (final (body, place) in [
        ('<p>@ A nota.</p>', LinkPlace.opens),
        ('<p>[@] A nota.</p>', LinkPlace.opens),
        ('<p>^ <a href="#a">a</a> @ A nota.</p>', LinkPlace.opens),
        ('<p>Nota @: a nota.</p>', LinkPlace.opens),
        ('<p>Fußnote @. A nota.</p>', LinkPlace.opens),
        ('<p>Um.<br/>@ A nota.</p>', LinkPlace.opens),
        ('<p>Nota@ a nota.</p>', LinkPlace.middle),
        ('<p>Ver nota @: a nota.</p>', LinkPlace.middle),
        ('<p>Paralelepipedos @ a nota.</p>', LinkPlace.middle),
        ('<p>10 @ a nota.</p>', LinkPlace.middle),
        ('<p>O rio@ secou.</p>', LinkPlace.middle),
        ('<p>O rio secou.@</p>', LinkPlace.ends),
        ('<p>O rio secou (@).</p>', LinkPlace.ends),
        ('<p>Total @</p>', LinkPlace.ends),
        ('<p>Um.<br/>@</p>', LinkPlace.ends),
        ('<p>@</p>', LinkPlace.alone),
        ('<dl><dt>[@]</dt><dd>A nota.</dd></dl>', LinkPlace.alone),
        ('<table><tr><td>@</td><td>1</td></tr></table>', LinkPlace.cell),
        ('<table><tr><td><p>@</p></td></tr></table>', LinkPlace.cell),
        ('<p>${'<i/>' * 5000}@ A nota.</p>', LinkPlace.middle),
      ]) {
        final b = await notesBook({
          'cap1.xhtml': body.replaceFirst('@', '<a id="x" href="#y">1</a>'),
        });
        expect(
          linkPlaceOf(b.tree('cap1.xhtml'), b.byId('cap1.xhtml', 'x')),
          place,
          reason: body.length > 80 ? 'muitos nós' : body,
        );
      }
    });

    test('noteSideOf: a tabela, e o id que desempata', () {
      const t = NoteSide.target;
      const c = NoteSide.call;
      const u = NoteSide.unknown;
      // Linhas e colunas na ordem de LinkPlace: opens, alone, cell, middle,
      // ends.
      const table = [
        [u, c, c, c, c],
        [c, u, u, c, c],
        [t, u, u, c, u],
        [t, t, t, u, t],
        [t, u, u, u, u],
      ];
      for (final call in LinkPlace.values) {
        for (final back in LinkPlace.values) {
          NoteSide side(bool target, bool block) =>
              noteSideOf(call, back, targetIsBlock: target, backToBlock: block);
          final place = table[call.index][back.index];
          expect(side(false, false), place, reason: '$call $back');
          expect(side(true, true), place, reason: '$call $back');
          expect(side(true, false), place == c ? u : t);
          expect(side(false, true), place == t ? u : c);
        }
      }
    });

    Future<NotesBook> book() => notesBook({
      'cap1.xhtml':
          '<h1>Um</h1><p>O rio<sup><a id="r1" href="#n1">1</a></sup> secou'
          '<a id="r2" href="#n2">2</a>.</p>'
          '<p><sup><a id="n1" href="#r1">1</a></sup> Nota um.</p>'
          '<p>Nota dois. <a id="n2" href="#r2">↩</a></p>',
    }, epub2: true);

    test('o número que abre a nota não é chamada do texto', () async {
      final b = await book();
      for (final sup in [false, true]) {
        NoteDetection? classify(String call, String target) =>
            _classify(b, callId: call, targetId: target, superscript: sup);
        expect(classify('r1', 'n1'), NoteDetection.heuristic);
        expect(classify('n1', 'r1'), isNull);
        expect(classify('r2', 'n2'), NoteDetection.heuristic);
      }
    });
  });

  group('classifyNote', () {
    test(
      'regressão: a mesma classificação e os mesmos sinais nas fixtures',
      () async {
        final books = {
          'a': await notesSemanticAside(),
          'b': await notesEndnotesFile(),
          'c': await notesEpub2SameFile(),
          'd': await notesEpub2SeparateFile(),
          'g': await notesFalsePositives(),
        };
        final got = <String, String>{
          for (final MapEntry(key: name, value: book) in books.entries)
            for (final MapEntry(key: key, value: target) in _internalLinks(
              book,
            ).entries)
              '$name $key': _signature(book, key, target),
        };
        // ignore: avoid_print
        print(got.entries.map((e) => "'${e.key}': '${e.value}',").join('\n'));
        expect(got, _regressionTable);
      },
    );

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

    test('tamanho do alvo: espaços colapsados e aparados', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<h1>Um</h1><p>Texto<a href="#n1" id="r1">1</a>.</p>'
            '<p id="n1">  a<i>b</i> \u2003\n cd  </p>'
            '<p id="n2">\u0085 ab\u0085</p>',
      }, epub2: true);
      bool small(String id, int max) => noteSignals(
        callTree: book.tree('cap1.xhtml'),
        callElement: book.byId('cap1.xhtml', 'r1'),
        callSuperscript: true,
        targetTree: book.tree('cap1.xhtml'),
        targetElement: book.byId('cap1.xhtml', id),
        targetIsNavTarget: false,
        sameDocument: true,
        maxTargetChars: max,
      ).smallTarget;
      // "ab cd"
      expect(small('n1', 5), isTrue);
      expect(small('n1', 4), isFalse);
      // "ab": o U+0085 das bordas sai no trim.
      expect(small('n2', 2), isTrue);
      expect(small('n2', 1), isFalse);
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

/// A tabela da 7a (gerada antes da divisão dos sinais por lado).
/// Por chamada (`fixture arquivo:índice do <a>`), as quatro combinações
/// (sem/com sobrescrito; fora/dentro da navegação) de [_signature].
const Map<String, String> _regressionTable = {
  'a cap1.xhtml:0': 's1110110 s1111110 s1110100 s1111100',
  'a cap1.xhtml:1': 's1110110 s1111110 s1110100 s1111100',
  'a cap1.xhtml:2': '-0000010 -0001010 -0000000 -0001000',
  'a cap1.xhtml:3': '-0010000 -0011000 -0010000 -0011000',
  'b cap1.xhtml:0': 's0110110 s0111110 s0110100 s0111100',
  'b notas.xhtml:0': '-0000010 -0001010 -0000000 -0001000',
  'c cap1.xhtml:0': 'h0010110 h0011110 -0010100 -0011100',
  'c cap1.xhtml:1': '-0010000 -0011000 -0010000 -0011000',
  'c cap1.xhtml:2': '-0000010 -0001010 -0000000 -0001000',
  'd cap1.xhtml:0': 'h0010110 h0011110 -0010100 -0011100',
  'd cap1.xhtml:1': '-0010010 h0011010 -0010000 -0011000',
  'd cap1.xhtml:2': '-0010100 -0011100 -0010100 -0011100',
  'd notas.xhtml:0': '-0000010 -0001010 -0000000 -0001000',
  'd notas-soltas.xhtml:0': '-0000010 -0001010 -0000000 -0001000',
  'g cap1.xhtml:0': '-0000000 -0001000 -0000000 -0001000',
  'g cap1.xhtml:1': '-0000000 -0001000 -0000000 -0001000',
  'g cap1.xhtml:2': '-0010000 -0011000 -0010000 -0011000',
  'g cap1.xhtml:3': '-0010000 -0011000 -0010000 -0011000',
  'g cap1.xhtml:4': '-0010010 h0011010 -0010000 -0011000',
};
