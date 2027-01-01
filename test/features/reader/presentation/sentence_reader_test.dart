// `SentenceReader` e `GalleyController.sentencesFrom` (SP7b, Task 8): as
// frases em ordem de leitura atravessando capítulos pelo `ReadingCache`,
// com a pré-busca do capítulo seguinte e o orçamento de varredura.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/speech/sentence_reader.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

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

/// Sonda cujo `reading` do capítulo 1 falha sem ser fatal (e sem
/// envenenar: a sonda não é uma `SupervisedChapterSource`) enquanto
/// [failing].
final class _FailingReading extends ProbeChapterSource {
  _FailingReading(super.inner);

  bool failing = true;

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) {
    if (failing && spine == 1) {
      return Future.error(WorkerFailedException('caiu', fatal: false));
    }
    return super.reading(spine, priority: priority);
  }

  @override
  ChapterReading? peekReading(int spine) =>
      failing && spine == 1 ? null : super.peekReading(spine);
}

void main() {
  test('a fala não lê o título jogado para fora da tela', () async {
    final book = await readerBook(
      chapters: 1,
      css: 'h2{position:absolute;left:-999em}',
      body: (_) => '<p>Antes.</p><h2>Oculto.</h2><p>Depois.</p>',
    );
    final h = await _open(book);
    final reader = await h.controller.sentencesFrom(DocumentPosition(0, 0, 0));
    final spoken = await _drain(reader);
    expect([for (final s in spoken) s.text], ['Antes.', 'Depois.']);
  });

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

  test('chamada de nota sem sobrescrito: pulada, salvo com '
      'skipNotes: false; a bibliografia é lida', () async {
    final h = await _open(
      await readerBook(
        chapters: 1,
        body: (_) =>
            '<p>O rio secou<a id="r1" href="#n1">[1]</a> ontem.</p>'
            '<p>Como diz o autor<a href="#b2">[2]</a> do livro.</p>'
            '<div id="n1"><p><a href="#r1">[1]</a> A nota do rio.</p></div>'
            '<p id="b2">Autor, Obra.</p>',
      ),
    );
    Future<List<String>> read(SpeechOptions options) async => [
      for (final s in await _drain(
        await h.controller.sentencesFrom(
          const DocumentPosition(0, 0, 0),
          options: options,
        ),
      ))
        s.text,
    ];
    expect(await read(const SpeechOptions()), [
      'O rio secou ontem.',
      'Como diz o autor[2] do livro.',
      'Autor, Obra.',
    ]);
    expect(
      (await read(const SpeechOptions(skipNotes: false))).first,
      'O rio secou[1] ontem.',
    );
  });

  test('chamada curta para nota marcada, sem marca nem sobrescrito: a fala a '
      'pula e a busca a atravessa', () async {
    final h = await _open(
      await readerBook(
        chapters: 1,
        body: (_) =>
            '<p>O rio secou<a href="#n1">[1]</a> ontem.</p>'
            '<p>Veja <a href="#n1">a nota do rio</a>.</p>'
            '<aside epub:type="footnote" id="n1"><p>Choveu pouco.</p></aside>',
      ),
    );
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    expect(
      [for (final s in await _drain(reader)) s.text],
      ['O rio secou ontem.', 'Veja a nota do rio.'],
    );
    final hits = await h.controller.search('secou ontem').results.toList();
    expect(hits, hasLength(1));
  });

  test('número solto para uma nota é lido e achado; colado, pulado', () async {
    const marked =
        '<div epub:type="footnote" id="n1"><p>Choveu pouco.</p></div>';
    const back =
        '<p id="n1">Choveu. <a href="#a">voltar</a> <a href="#b">voltar</a></p>';
    String a(String text, [String id = 'a']) =>
        '<a id="$id" href="#n1">$text</a>';
    for (final (body, note, spoken, query) in [
      (
        'Como dito, ver nota ${a('3')}.',
        marked,
        ['Como dito, ver nota 3.'],
        'nota 3.',
      ),
      (
        'Ver notas ${a('3')} e ${a('4', 'b')}.',
        marked,
        ['Ver notas 3 e 4.'],
        'notas 3 e 4',
      ),
      (
        'Ver notas ${a('3')}-${a('4', 'b')}.',
        marked,
        ['Ver notas 3-4.'],
        'notas 3-4',
      ),
      ('Ver nota ${a('A')}.', marked, ['Ver nota A.'], 'nota A.'),
      (
        'Partes: ${a('I')} ${a('II', 'b')}',
        back,
        ['Partes: I II'],
        'partes: i ii',
      ),
      (
        'Sumário<br/>${a('I')}<br/>${a('II', 'b')}',
        back,
        ['Sumário', 'I', 'II'],
        'ii',
      ),
      (
        'O rio ${a('[1]')} secou.${a('2', 'b')} Depois choveu.',
        marked,
        ['O rio secou.', 'Depois choveu.'],
        'rio secou. depois',
      ),
    ]) {
      final h = await _open(
        await readerBook(
          chapters: 1,
          body: (_) => '<p>Abertura.</p><p>$body</p><p>Meio.</p>$note',
        ),
      );
      final reader = await h.controller.sentencesFrom(
        const DocumentPosition(0, 0, 0),
      );
      final sentences = [for (final s in await _drain(reader)) s.text];
      expect(sentences.skip(1).take(spoken.length), spoken, reason: body);
      final hits = await h.controller.search(query).results.toList();
      expect(hits, hasLength(1), reason: '$body: $query');
    }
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

  test('capítulo indisponível: next() pula para o seguinte, sem laço e sem '
      'pedido dele ao worker', () async {
    final book = await readerBook(
      chapters: 4,
      body: (i) => '<p>Frase $i um. Frase $i dois.</p>',
    );
    final plan = FaultPlan()..crashOn(1, times: 2);
    late FaultChapterSource fault;
    final h = ControllerHarness(
      sourceFactory: (b, _, _) async => fault = await FaultChapterSource.open(
        b,
        plan,
        ManualSupervisorClock(),
      ),
    );
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    // A paginação pediu o 1: caiu duas vezes e ficou indisponível.
    expect(fault.debugPoisoned, {1});
    final sent = <WorkerRequest>[];
    fault.onSendForTest = sent.add;
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    final all = await _drain(reader);
    expect(
      [for (final s in all) s.text],
      [
        'Frase 0 um.',
        'Frase 0 dois.',
        'Frase 2 um.',
        'Frase 2 dois.',
        'Frase 3 um.',
        'Frase 3 dois.',
      ],
    );
    expect(await reader.next(), isNull);
    expect(sent.where((r) => requestSpine(r) == 1), isEmpty);
    expect(h.state.status, isA<ReaderReady>());
  });

  test('o leitor que começa antes de dois capítulos indisponíveis seguidos '
      'pula os dois', () async {
    final book = await readerBook(chapters: 4, body: (i) => '<p>Frase $i.</p>');
    final plan = FaultPlan()
      ..crashOn(1, times: 2)
      ..crashOn(2, times: 2);
    late FaultChapterSource fault;
    final h = ControllerHarness(
      sourceFactory: (b, _, _) async => fault = await FaultChapterSource.open(
        b,
        plan,
        ManualSupervisorClock(),
      ),
    );
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    expect(fault.debugPoisoned, {1, 2});
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    expect(
      [for (final s in await _drain(reader)) s.text],
      ['Frase 0.', 'Frase 3.'],
    );
  });

  test('falha não fatal num capítulo não envenenado: next() lança, como '
      'hoje, e a chamada seguinte tenta de novo', () async {
    final book = await readerBook(body: (i) => '<p>Frase $i.</p>');
    late _FailingReading probe;
    final h = await _open(
      book,
      wrap: (inner) => probe = _FailingReading(inner),
    );
    final reader = await h.controller.sentencesFrom(
      const DocumentPosition(0, 0, 0),
    );
    expect((await reader.next())!.text, 'Frase 0.');
    await expectLater(
      reader.next(),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
      ),
    );
    // O leitor fica no capítulo: a próxima chamada pede o 1 de novo.
    probe.failing = false;
    expect((await reader.next())!.text, 'Frase 1.');
    expect((await reader.next())!.text, 'Frase 2.');
  });

  test('sentencesFrom num capítulo indisponível: começa no seguinte, sem '
      'pedido dele ao worker', () async {
    final book = await readerBook(chapters: 4, body: (i) => '<p>Frase $i.</p>');
    final plan = FaultPlan()..crashOn(1, times: 2);
    late FaultChapterSource fault;
    final h = ControllerHarness(
      sourceFactory: (b, _, _) async => fault = await FaultChapterSource.open(
        b,
        plan,
        ManualSupervisorClock(),
      ),
    );
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    expect(fault.debugPoisoned, {1});
    final sent = <WorkerRequest>[];
    fault.onSendForTest = sent.add;
    final reader = await h.controller.sentencesFrom(
      DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
    );
    expect(
      [for (final s in await _drain(reader)) s.text],
      ['Frase 2.', 'Frase 3.'],
    );
    expect(sent.where((r) => requestSpine(r) == 1), isEmpty);
  });

  test('sentencesFrom com falha não fatal num capítulo não envenenado: '
      'lança, como hoje', () async {
    final book = await readerBook(body: (i) => '<p>Frase $i.</p>');
    final h = await _open(book, wrap: _FailingReading.new);
    await expectLater(
      h.controller.sentencesFrom(
        DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      ),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
      ),
    );
  });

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
