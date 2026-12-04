// `SentenceReader` e `GalleyController.sentencesFrom` (SP7b, Task 8): as
// frases em ordem de leitura atravessando capítulos pelo `ReadingCache`,
// com a pré-busca do capítulo seguinte e o orçamento de varredura.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/speech/sentence_reader.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';

/// Todas as frases de [reader] até o fim do livro.
Future<List<Sentence>> _drain(SentenceReader reader) async {
  final out = <Sentence>[];
  for (var guard = 0; guard < 1000; guard++) {
    final s = await reader.next();
    if (s == null) return out;
    out.add(s);
  }
  fail('o leitor de frases não terminou');
}

Future<ControllerHarness> _open(
  EpubBook book, {
  ProbeChapterSource Function(ChapterSource inner)? wrap,
}) async {
  final h = ControllerHarness(wrap: wrap);
  addTearDown(h.close);
  await h.openReady(book);
  return h;
}

int _textNode(DocumentTree tree, String prefix) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix)) {
      return n;
    }
  }
  throw StateError('sem nó "$prefix"');
}

void main() {
  test('atravessa capítulos e pula o só de imagem; null no fim', () async {
    final book = await readerBook(
      body: (i) => switch (i) {
        0 => '<p>Zero um. Zero dois.</p>',
        1 => '<p><img src="nada.png"/></p>',
        _ => '<p>Dois um.</p>',
      },
    );
    final h = await _open(book);
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    final all = await _drain(reader);
    expect(
      [for (final s in all) s.text],
      ['Zero um.', 'Zero dois.', 'Dois um.'],
    );
    expect([for (final s in all) s.start.spineIndex], [0, 0, 2]);
    expect(await reader.next(), isNull);
    await reader.dispose();
    expect(await reader.next(), isNull);
  });

  test('pede o capítulo seguinte (prefetch) ao dar a primeira frase, mesmo '
      'com as estatísticas seguradas', () async {
    final hold = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });
    final book = await readerBook(
      chapters: 6,
      body: (i) =>
          '<p>Frase $i um. Frase $i dois.</p><p>${wordsForLines(100)}</p>',
    );
    final h = await _open(
      book,
      wrap: (inner) => ProbeChapterSource(inner)..holdStats = hold,
    );
    // Começa no capítulo 3: o 4 não foi paginado nem pedido.
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(3, 0, 0),
    );
    expect(h.engine.readings!.peek(4), isNull);
    expect(
      h.source.readingCalls,
      isNot(contains((spine: 4, priority: ChapterPriority.prefetch))),
    );
    expect((await reader.next())!.text, 'Frase 3 um.');
    expect(
      h.source.readingCalls,
      contains((spine: 4, priority: ChapterPriority.prefetch)),
    );
    expect((await reader.next())!.text, 'Frase 3 dois.');
    await reader.dispose();
  });

  test('nota oculta (aside) não é lida', () async {
    final notes = await notesSemanticAside();
    final h = await _open(notes.book);
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    final text = [for (final s in await _drain(reader)) s.text].join(' ');
    expect(text, contains('O rio corria para o mar.'));
    expect(text, isNot(contains('desviado')));
    expect(text, isNot(contains('longe')));
  });

  test('começa na palavra da posição', () async {
    final book = await readerBook(
      chapters: 1,
      body: (_) =>
          '<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> '
          'secou. Fim.</p>',
    );
    final h = await _open(book);
    final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
    final node = _textNode(tree, ' secou');
    final reader = await h.controller.sentencesFrom(
      DocumentPosition(0, node, 3),
    );
    final first = (await reader.next())!;
    expect(first.text, 'secou.');
    expect(first.start, DocumentPosition(0, node, 1));
    expect((await reader.next())!.text, 'Fim.');
    expect(await reader.next(), isNull);
  });

  test('opções: notas lidas com skipNotes: false', () async {
    final book = await readerBook(
      chapters: 1,
      body: (_) =>
          '<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> '
          'secou.</p>',
    );
    final h = await _open(book);
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
      options: const SpeechOptions(skipNotes: false),
    );
    expect((await reader.next())!.text, 'O rio1 secou.');
  });

  test(
    'capítulo de 2.000 notas de fim: cede pelo orçamento e acha a frase',
    () async {
      final notes = StringBuffer();
      for (var i = 0; i < 2000; i++) {
        notes.write(
          '<li epub:type="endnote" id="e$i"><p>Nota de fim número $i, '
          'com texto bastante longo para pesar.</p></li>',
        );
      }
      final book = await readerBook(
        chapters: 2,
        body: (i) =>
            i == 0 ? '<p>Antes.</p>' : '<ol>$notes</ol><p>Frase final.</p>',
      );
      final h = await _open(book);
      final reader = await h.controller.sentencesFrom(
        const DocumentPosition(0, 0, 0),
      );
      expect((await reader.next())!.text, 'Antes.');
      expect((await reader.next())!.text, 'Frase final.');
      expect(reader.debugScannedUnits, lessThanOrEqualTo(kSpeechScanBudget));
      expect(reader.debugScannedUnits, lessThan(10000));
    },
  );

  test(
    'dispose do controller com next() pendente → BookClosedException',
    () async {
      final book = await readerBook(body: (i) => '<p>Frase $i.</p>');
      final h = ControllerHarness();
      await h.openReady(book);
      final reader = await h.controller.sentencesFrom(
        const DocumentPosition(0, 0, 0),
      );
      final pending = reader.next();
      h.controller.dispose();
      await expectLater(pending, throwsA(isA<BookClosedException>()));
      await expectLater(reader.next(), throwsA(isA<BookClosedException>()));
      await expectLater(
        h.controller.sentencesFrom(const DocumentPosition(0, 0, 0)),
        throwsA(isA<BookClosedException>()),
      );
    },
  );

  test('posição fora do spine → InvalidPositionException', () async {
    final h = await _open(await readerBook());
    await expectLater(
      h.controller.sentencesFrom(const DocumentPosition(99, 0, 0)),
      throwsA(isA<InvalidPositionException>()),
    );
  });

  test('sem livro → BookClosedException', () async {
    final h = ControllerHarness();
    addTearDown(h.close);
    await expectLater(
      h.controller.sentencesFrom(const DocumentPosition(0, 0, 0)),
      throwsA(isA<BookClosedException>()),
    );
  });
}
