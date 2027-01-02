// A altura da linha salva (#172): `ReaderState.resumeAlignment` a publica, e
// `open(alignment:)` a repõe ao reabrir. Medidor e relógio falsos; todo caso de
// "nada muda" tem um controle no mesmo arquivo.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 400;
const double _short = 624;
const double _tall = 900;
const double _third = 1 / 3;

/// Um trecho no meio do 1º capítulo, longe das pontas do livro.
const _target = DocumentPosition(0, 8, 1800);

GalleyLayout _layout([ReadingMode mode = ReadingMode.scroll]) => GalleyLayout(
  mode: mode,
  margins: const PageInsets(left: 8, top: 8, right: 8, bottom: 8),
);

Future<EpubBook> _book(
  WidgetTester tester, {
  String Function(int spine)? body,
}) async => (await tester.runAsync(
  () => readerBook(
    chapters: 3,
    css: kRigCss,
    body: body ?? (_) => '<p id="inicio">${wordsForLines(100)}</p>',
  ),
))!;

final class _Rig {
  _Rig(this.tester, {ReadingMode mode = ReadingMode.scroll})
    : h = ControllerHarness(layout: _layout(mode)) {
    h.settler = tester.pump;
    tester.view
      ..physicalSize = const Size(800, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  final WidgetTester tester;
  final ControllerHarness h;

  GalleyController get c => h.controller;
  ReaderState get state => h.state;
  ScrollPosition get scroll =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  Future<void> show([double height = _short]) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: height,
          child: GalleyReader(controller: c),
        ),
      ),
    ),
  );

  /// Quadros e fatias até assentar, com a pausa do repouso cumprida.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await h.drain();
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Bombeia até o livro estar pronto, e assenta.
  Future<void> ready() async {
    for (var i = 0; i < 5000 && state.status is! ReaderReady; i++) {
      await tester.pump();
      await h.driver.pump();
    }
    expect(state.status, isA<ReaderReady>());
    await settle();
  }

  /// Bombeia até a sessão publicar o lugar salvo, ainda sem texto.
  Future<void> started() async {
    for (var i = 0; i < 50 && state.resumePosition == null; i++) {
      await tester.pump();
    }
    expect(state.resumePosition, isNotNull);
    expect(state.status, isA<ReaderOpening>(), reason: 'o cenário');
  }

  Future<void> aim(DocumentPosition p, double a) async {
    unawaited(c.goTo(p, alignment: a));
    await settle();
  }

  /// O topo da linha de [p] e a altura dela, na área do leitor.
  Rect line(DocumentPosition p) {
    final rects = c.rectsFor(
      p,
      DocumentPosition(p.spineIndex, p.node, p.offset + 1),
    );
    expect(rects, isNotEmpty, reason: 'fora da tela: $state');
    return rects.first;
  }

  void expectAt(DocumentPosition p, double a, {double height = _short}) {
    final l = line(p);
    expect(l.top, closeTo(a * (height - l.height), 1), reason: '$a: $state');
  }

  /// Um arraste de [moves] (depois da folga do gesto), sem arremesso.
  Future<void> drag(List<double> moves) async {
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(Offset(0, moves.first.sign * 20));
    for (final dy in moves) {
      await g.moveBy(Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await g.moveBy(Offset.zero);
    await g.up();
    await settle();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('o estado publica a altura pedida', () {
    Future<_Rig> opened(WidgetTester tester) async {
      final r = _Rig(tester);
      await r.show();
      unawaited(r.c.open(await _book(tester)));
      await r.ready();
      return r;
    }

    testWidgets('goTo: a pedida, normalizada; sem ela, 0', (tester) async {
      final r = await opened(tester);
      expect(r.state.resumeAlignment, 0);
      for (final (asked, got) in [
        (_third, _third),
        (-1.0, 0.0),
        (2.0, 1.0),
        (double.nan, 0.0),
        (double.infinity, 1.0),
        (double.negativeInfinity, 0.0),
      ]) {
        await r.aim(_target, asked);
        expect(r.state.resumePosition, _target);
        expect(r.state.resumeAlignment, got, reason: '$asked');
        r.expectAt(_target, got);
      }
      unawaited(r.c.goTo(_target));
      await r.settle();
      expect(r.state.resumeAlignment, 0);
      await r.close();
    });

    testWidgets('no PositionSettled do salto já é a dele', (tester) async {
      final r = await opened(tester);
      final seen = <double>[];
      r.c.events.listen((e) {
        if (e is PositionSettled) seen.add(r.state.resumeAlignment);
      });
      await r.aim(_target, _third);
      expect(seen, [_third]);
      await r.close();
    });

    testWidgets('rolar a zera, também de volta ao mesmo lugar', (tester) async {
      for (final moves in [
        [-40.0],
        [-40.0, 60.0],
      ]) {
        final r = await opened(tester);
        await r.aim(_target, _third);
        r.h.states.clear();
        await r.drag(moves);
        expect(r.state.resumeAlignment, 0, reason: '$moves');
        expect(r.h.states, isNotEmpty);
        await r.close();
      }
    });

    testWidgets('virar a página a zera; girar a tela e a letra a mantêm', (
      tester,
    ) async {
      final r = await opened(tester);
      await r.aim(_target, _third);
      await r.show(_tall);
      await r.settle();
      expect(r.state.resumeAlignment, _third);
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      await r.settle();
      expect(r.state.resumeAlignment, _third);
      unawaited(r.c.next());
      await r.settle();
      expect(r.state.resumeAlignment, 0);
      await r.close();
    });
  });
}
