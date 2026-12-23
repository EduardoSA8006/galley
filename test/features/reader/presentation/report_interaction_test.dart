import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/worker_faults.dart';

List<InteractionKind> _kinds(ControllerHarness h) =>
    h.events.whereType<ReaderInteraction>().map((e) => e.kind).toList();

void main() {
  group('reportInteraction', () {
    test('key → um ReaderInteraction(key); posição e página iguais', () async {
      final book = await readerBook(chapters: 3, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      final antes = h.state;
      final pagesAntes = h.pageChanges.length;
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      final n = [
        for (var i = 0; i < tree.nodeCount; i++)
          if (tree.kindOf(i) == NodeKind.text && tree.textOf(i).length > 4) i,
      ].first;
      h.controller.select(DocumentPosition(0, n, 0), DocumentPosition(0, n, 4));
      await h.drain();
      final selecao = h.controller.selection.value;
      expect(selecao, isNotNull, reason: 'pré-condição: há seleção');
      h.controller.reportInteraction(InteractionKind.key);
      await h.drain();
      expect(h.controller.selection.value, selecao);
      expect(_kinds(h), [InteractionKind.key]);
      expect(h.state, antes);
      expect(h.pageChanges, hasLength(pagesAntes));
    });

    test('cada kind sai como veio', () async {
      final book = await readerBook(chapters: 3, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      for (final k in InteractionKind.values) {
        h.controller.reportInteraction(k);
      }
      await h.drain();
      expect(_kinds(h), InteractionKind.values);
    });

    test('receita: key + next → [ReaderInteraction(key), '
        'PageChanged(program)]', () async {
      final book = await readerBook(chapters: 3, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      final antes = h.events.length;
      h.controller.reportInteraction(InteractionKind.key);
      await h.run(h.controller.next);
      final novos = h.events
          .skip(antes)
          .where((e) => e is ReaderInteraction || e is PageChanged)
          .toList();
      expect(novos, hasLength(2));
      expect(novos[0], const ReaderInteraction(kind: InteractionKind.key));
      expect((novos[1] as PageChanged).origin, PageChangeOrigin.program);
    });
  });

  group('sem livro', () {
    test('antes de open: não lança e não emite', () async {
      final h = ControllerHarness();
      addTearDown(h.close);
      h.controller.reportInteraction(InteractionKind.key);
      await h.drain();
      expect(h.events, isEmpty);
    });

    test(
      'open em curso, antes da sessão existir: não lança e não emite',
      () async {
        final book = await readerBook(chapters: 3, linesPerChapter: 100);
        final h = ControllerHarness();
        addTearDown(h.close);
        h.controller.engineAttach(448, 624);
        final f = h.controller.open(book);
        h.controller.reportInteraction(InteractionKind.key);
        await h.untilReady();
        await f;
        await h.drain();
        expect(_kinds(h), isEmpty);
      },
    );

    test('livro falho (ReaderFailed): não emite', () async {
      final book = await readerBook(chapters: 6, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      expect(
        await crashUntilFailed(h.inners.single, h.settle),
        kSessionDeathBudget + 1,
      );
      await h.drain();
      expect(h.state.status, isA<ReaderFailed>());
      h.controller.reportInteraction(InteractionKind.key);
      await h.drain();
      expect(_kinds(h), isEmpty);
    });

    test('depois de dispose: não lança e não emite', () async {
      final book = await readerBook(chapters: 3, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      h.controller.dispose();
      final antes = h.events.length;
      h.controller.reportInteraction(InteractionKind.key);
      await h.settle();
      expect(h.events.length, antes);
    });
  });
}
