// Roteamento do toque no conteúdo (Task 14, spec §8.4): seleção ativa
// (limpa) → link/nota (encaixe da Task 15) → marcação; só depois as bordas e
// o `onTap` da vista.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/content_taps.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

void main() {
  group('ContentTaps', () {
    test('em ordem; o primeiro que fica com o toque encerra; um que lança '
        'não fica', () {
      final calls = <String>[];
      ContentTapStage stage(String name, bool takes) => (p) {
        calls.add(name);
        return takes;
      };
      final taps = ContentTaps([
        stage('a', false),
        (p) {
          calls.add('falha');
          throw StateError('defeito');
        },
        stage('b', true),
        stage('c', true),
      ]);
      expect(taps.handle(Offset.zero), isTrue);
      expect(calls, ['a', 'falha', 'b']);
      calls.clear();
      expect(ContentTaps([stage('a', false)]).handle(Offset.zero), isFalse);
      expect(ContentTaps(const []).handle(Offset.zero), isFalse);
    });
  });

  group('no leitor', () {
    late ControllerHarness h;
    late List<Offset> taps;
    late int node;

    GalleyController c() => h.controller;

    Future<void> open(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(_w, _h)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final book = (await tester.runAsync(
        () => readerBook(chapters: 2, linesPerChapter: 100, css: kRigCss),
      ))!;
      taps = [];
      h = ControllerHarness()..settler = tester.pump;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(
            controller: h.controller,
            edgeTaps: const EdgeTapZones(),
            onTap: taps.add,
          ),
        ),
      );
      await h.openReady(book);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await h.drain();
      }
      await tester.pumpAndSettle();
      expect(h.state.status, isA<ReaderReady>());
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      node = [
        for (var n = 0; n < tree.nodeCount; n++)
          if (tree.kindOf(n) == NodeKind.text &&
              tree.textOf(n).startsWith('aaaa'))
            n,
      ].first;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('com seleção ativa sobre uma marcação, o toque só limpa; '
        'sem seleção → HighlightTapped, sem borda nem onTap', (tester) async {
      await open(tester);
      // A primeira palavra fica na faixa da borda esquerda.
      final a = DocumentPosition(0, node, 0);
      final b = DocumentPosition(0, node, 4);
      c().highlights = [
        Highlight(
          id: 'h1',
          start: a,
          end: b,
          style: const HighlightStyle.background(0x66FFEB3B),
        ),
      ];
      c().select(a, b);
      await tester.pump();
      final p = c().rectsFor(a, b).single.center;
      expect(p.dx, lessThan(_w * 0.28));

      await tester.tapAt(p);
      await tester.pumpAndSettle();
      expect(c().selection.value, isNull);
      expect(h.events.whereType<HighlightTapped>(), isEmpty);
      expect(taps, isEmpty);
      expect(h.state.page, 1);

      await tester.tapAt(p);
      await tester.pumpAndSettle();
      expect(h.events.whereType<HighlightTapped>().single.ids, ['h1']);
      expect(taps, isEmpty);
      expect(h.state.page, 1, reason: 'a marcação vem antes da borda');
      await close(tester);
    });

    testWidgets('readerContentTaps: limpar → link/nota → marcação', (
      tester,
    ) async {
      await open(tester);
      final session = h.engine.session!;
      final a = DocumentPosition(0, node, 0);
      final b = DocumentPosition(0, node, 4);
      c().highlights = [
        Highlight(
          id: 'h1',
          start: a,
          end: b,
          style: const HighlightStyle.background(0x66FFEB3B),
        ),
      ];
      await tester.pump();
      final p = c().rectsFor(a, b).single.center;
      var linkCalls = 0;
      var linkTakes = true;
      final router = readerContentTaps(
        session,
        links: [
          (_) {
            linkCalls++;
            return linkTakes;
          },
        ],
      );
      // Com seleção: só limpa (o link nem é consultado).
      c().select(a, b);
      expect(router.handle(p), isTrue);
      expect(c().selection.value, isNull);
      expect(linkCalls, 0);
      // Sem seleção: o link vem antes da marcação.
      expect(router.handle(p), isTrue);
      expect(linkCalls, 1);
      await tester.pump();
      expect(h.events.whereType<HighlightTapped>(), isEmpty);
      // O link recusa: a marcação fica com o toque.
      linkTakes = false;
      expect(router.handle(p), isTrue);
      expect(linkCalls, 2);
      await tester.pump();
      expect(h.events.whereType<HighlightTapped>(), hasLength(1));
      // Fora de tudo: ninguém fica (a vista aplica borda e onTap).
      expect(router.handle(const Offset(_w / 2, _h - 6)), isFalse);
      await close(tester);
    });
  });
}
