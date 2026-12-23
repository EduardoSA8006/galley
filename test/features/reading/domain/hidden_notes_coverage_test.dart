import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/notes_fixture.dart';
import '../../../support/style_fixture.dart';

/// Confere que todo elemento de `hiddenNotes` de [tree] (documento [path])
/// tem uma chamada no mesmo documento para um alvo dentro dele e que a
/// extração dessa chamada não é nula. Devolve quantos estão ocultos.
int _checkHidden(DocumentTree tree, String path) {
  final links = linkPass(tree, path: path);
  for (final hidden in links.hiddenNotes) {
    final end = subtreeEnd(tree, hidden);
    var called = false;
    for (final e in links.entries) {
      if (e.kind != LinkKind.internal || e.targetPath != path) continue;
      final id = e.targetId;
      if (id == null) continue;
      final target = tree.elementById(id);
      if (target == null || target < hidden || target >= end) continue;
      // A chamada fica fora da nota (os links de volta não contam).
      if (e.element >= hidden && e.element < end) continue;
      called = true;
      expect(
        extractNote(
          tree,
          target,
          callId: callIdOf(tree, e.element),
          callLabel: textContentOf(tree, e.element),
        ),
        isNotNull,
        reason: '$path: nota $hidden (#$id)',
      );
    }
    expect(called, isTrue, reason: '$path: nota $hidden sem chamada');
  }
  return links.hiddenNotes.length;
}

Directory _corpusNotes() {
  var dir = Directory.current;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade/notes');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('corpus/handmade/notes');
    dir = parent;
  }
}

void main() {
  test('título jogado para fora da tela fica fora do texto de leitura', () {
    final matched = matchCss(
      '<h2 style="position:absolute;left:-999em">Oculto <em>todo</em></h2>'
      '<p>Visível</p>',
      defaultSheet: true,
    );
    final text = buildReadingText(
      0,
      matched.tree,
      restyleChecked(matched, ReaderPreferences.none),
      linkPass(matched.tree, path: matched.path),
    ).text;
    expect(text, isNot(contains('Oculto')));
    expect(text, isNot(contains('todo')), reason: 'os filhos somem junto');
    expect(text, contains('Visível'));
  });

  final fixtures = <String, Future<NotesBook> Function()>{
    '(a) aside semântico': notesSemanticAside,
    '(b) notas de fim em arquivo': notesEndnotesFile,
    '(c) EPUB 2 no mesmo arquivo': notesEpub2SameFile,
    '(d) EPUB 2 em arquivo separado': notesEpub2SeparateFile,
    '(e) conteúdo rico': notesRichContent,
    '(f) vários blocos': notesMultiBlock,
    '(g) falsos positivos': notesFalsePositives,
  };
  const expected = {
    '(a) aside semântico': 2,
    '(e) conteúdo rico': 1,
    '(f) vários blocos': 1,
  };

  group('notes_fixture: notas ocultas têm chamada e extração', () {
    for (final MapEntry(key: name, value: build) in fixtures.entries) {
      test(name, () async {
        final book = await build();
        var hidden = 0;
        for (final MapEntry(key: path, value: tree) in book.trees.entries) {
          hidden += _checkHidden(tree, path);
        }
        expect(hidden, expected[name] ?? 0);
      });
    }
  });

  test('corpus/handmade/notes: notas ocultas têm chamada e extração', () {
    final dir = _corpusNotes();
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.xhtml'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);
    final counts = <String, int>{};
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      final path = 'notes/$name';
      final document = parseDocumentBytes(f.readAsBytesSync(), path: path);
      counts[name] = _checkHidden(document.tree, path);
    }
    // As 2 notas de rodapé de cap1; a de cap2 é endnote e fica no fluxo.
    expect(counts, {'cap1.xhtml': 2, 'cap2.xhtml': 0});
  });
}
