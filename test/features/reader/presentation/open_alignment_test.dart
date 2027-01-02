// A altura da linha salva (#172): `ReaderState.resumeAlignment` a publica, e
// `open(alignment:)` a repõe ao reabrir. Medidor e relógio falsos; todo caso de
// "nada muda" tem um controle no mesmo arquivo.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kLongPressTimeout;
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
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';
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

  Future<void> show([
    double height = _short,
    EdgeInsets padding = EdgeInsets.zero,
  ]) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: height,
          child: MediaQuery(
            data: MediaQueryData(padding: padding, viewPadding: padding),
            child: GalleyReader(controller: c),
          ),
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

/// Seleciona uma palavra e leva a alça de início à borda de cima, que rola.
Future<void> _dragHandleToTop(_Rig r) async {
  final tester = r.tester;
  final press = await tester.startGesture(const Offset(180, 300));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await press.up();
  await r.settle();
  expect(r.state.resumeAlignment, _third, reason: 'selecionar não rola');
  final from =
      tester.getCenter(
        find.byWidgetPredicate((w) => w is SelectionHandle && w.isStart),
      ) -
      const Offset(0, 16);
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 8; i++) {
    await g.moveTo(Offset.lerp(from, Offset(from.dx, 10), i / 8)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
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

  group('open com alignment', () {
    /// Abre [book] e assenta.
    Future<_Rig> reopened(
      WidgetTester tester,
      EpubBook book, {
      DocumentPosition? at = _target,
      double? alignment,
      ReadingMode mode = ReadingMode.scroll,
    }) async {
      final r = _Rig(tester, mode: mode);
      await r.show();
      // Sem o parâmetro, a chamada é a de quem não o conhece.
      unawaited(
        alignment == null
            ? r.c.open(book, at: at)
            : r.c.open(book, at: at, alignment: alignment),
      );
      await r.ready();
      return r;
    }

    testWidgets('a linha pousa onde o goTo a põe', (tester) async {
      final book = await _book(tester);
      for (final a in [0.0, _third, 0.5, 1.0]) {
        final jumped = await reopened(tester, book, at: null);
        await jumped.aim(_target, a);
        final top = jumped.line(_target).top;
        await jumped.close();

        final r = await reopened(tester, book, alignment: a);
        expect(r.line(_target).top, closeTo(top, 1), reason: '$a');
        r.expectAt(_target, a);
        expect(r.state.resumePosition, _target);
        expect(r.state.resumeAlignment, a);
        // A abertura não é um movimento.
        expect(r.h.settles, isEmpty);
        expect(r.h.pageChanges.single.origin, PageChangeOrigin.restore);
        await r.close();
      }
    });

    testWidgets('fechar e reabrir com os dois valores do estado; só com a '
        'posição, no topo', (tester) async {
      final book = await _book(tester);
      final first = await reopened(tester, book, at: null);
      await first.aim(_target, _third);
      final top = first.line(_target).top;
      final saved = jsonEncode(first.state.resumePosition!.toJson());
      final alignment = first.state.resumeAlignment;
      await first.close();

      final at = DocumentPosition.fromJson(jsonDecode(saved));
      final r = await reopened(tester, book, at: at, alignment: alignment);
      expect(r.line(_target).top, closeTo(top, 1));
      expect(jsonEncode(r.state.resumePosition!.toJson()), saved);
      await r.close();

      final old = await reopened(tester, book, at: at);
      old.expectAt(_target, 0);
      expect(old.state.resumeAlignment, 0);
      // O JSON é o mesmo com e sem a altura.
      expect(jsonEncode(old.state.resumePosition!.toJson()), saved);
      await old.close();
    });

    testWidgets('fora de 0 a 1, limitado; NaN vale 0', (tester) async {
      final book = await _book(tester);
      for (final (asked, got) in [
        (-1.0, 0.0),
        (2.0, 1.0),
        (double.nan, 0.0),
        (double.infinity, 1.0),
        (double.negativeInfinity, 0.0),
      ]) {
        final r = await reopened(tester, book, alignment: asked);
        expect(r.state.resumeAlignment, got, reason: '$asked');
        r.expectAt(_target, got);
        await r.close();
      }
    });

    testWidgets('antes do primeiro texto, o estado traz o que entrou', (
      tester,
    ) async {
      final r = _Rig(tester);
      await r.show();
      unawaited(r.c.open(await _book(tester), at: _target, alignment: _third));
      await r.started();
      expect(r.state.resumePosition, _target);
      expect(r.state.resumeAlignment, _third);
      for (final s in r.h.states.where((s) => s.resumePosition != null)) {
        expect(s.resumeAlignment, _third);
      }
      await r.close();
    });

    testWidgets('sem at, é ignorado', (tester) async {
      final r = await reopened(
        tester,
        await _book(tester),
        at: null,
        alignment: _third,
      );
      expect(r.scroll.pixels, 0);
      expect(r.state.resumeAlignment, 0);
      await r.close();
    });

    testWidgets('a posição não existe mais: o começo do capítulo no topo', (
      tester,
    ) async {
      // O começo do capítulo mostra a margem de cima; com a altura antiga, a
      // primeira linha subiria por cima dela.
      final book = await _book(
        tester,
        body: (_) => '<p style="margin-top: 400px">${wordsForLines(100)}</p>',
      );
      final plain = await reopened(
        tester,
        book,
        at: const DocumentPosition(1, 0, 0),
      );
      final pixels = plain.scroll.pixels;
      final begin = plain.state.resumePosition;
      await plain.close();
      for (final at in [
        const DocumentPosition(1, 999999, 0),
        const DocumentPosition(1, 8, 40, href: 'sumiu.xhtml'),
        const DocumentPosition(1, -1, 0),
      ]) {
        final r = await reopened(tester, book, at: at, alignment: _third);
        expect(r.state.resumeAlignment, 0, reason: '$at');
        expect(r.state.resumePosition, begin, reason: '$at');
        expect(r.scroll.pixels, closeTo(pixels, 1), reason: '$at');
        await r.close();
      }
      // Controle: a mesma linha, quando existe, guarda a altura.
      final kept = await reopened(
        tester,
        book,
        at: const DocumentPosition(1, 0, 0),
        alignment: _third,
      );
      expect(kept.state.resumeAlignment, _third);
      expect(kept.scroll.pixels, greaterThan(pixels + 100));
      await kept.close();
    });

    testWidgets('goTo para uma posição que não existe: no topo', (
      tester,
    ) async {
      final r = await reopened(tester, await _book(tester), at: null);
      for (final p in [
        const DocumentPosition(1, 999999, 0),
        const DocumentPosition(1, 8, 40, href: 'sumiu.xhtml'),
      ]) {
        await r.aim(_target, _third);
        expect(r.state.resumeAlignment, _third);
        await r.aim(p, _third);
        expect(r.state.resumePosition!.spineIndex, 1, reason: '$p');
        expect(r.state.resumeAlignment, 0, reason: '$p');
      }
      await r.close();
    });

    testWidgets('em páginas, a mesma página; a altura vale ao trocar para a '
        'rolagem', (tester) async {
      final book = await _book(tester);
      final plain = await reopened(tester, book, mode: ReadingMode.singlePage);
      final state = plain.state;
      final line = plain.line(_target);
      await plain.close();
      final r = await reopened(
        tester,
        book,
        mode: ReadingMode.singlePage,
        alignment: _third,
      );
      expect(r.state, state.copyWith(resumeAlignment: _third));
      expect(r.line(_target), line);

      r.c.layout = _layout();
      await r.settle();
      r.expectAt(_target, _third);
      await r.close();
    });

    testWidgets('em páginas, virar zera: a rolagem começa no topo', (
      tester,
    ) async {
      final r = await reopened(
        tester,
        await _book(tester),
        mode: ReadingMode.singlePage,
        alignment: _third,
      );
      unawaited(r.c.next());
      await r.settle();
      expect(r.state.resumeAlignment, 0);
      r.c.layout = _layout();
      await r.settle();
      r.expectAt(r.state.resumePosition!, 0);
      await r.close();
    });

    testWidgets('letra, modo e tela trocados antes do primeiro texto', (
      tester,
    ) async {
      final book = await _book(tester);
      for (final change in ['letra', 'modo', 'tela']) {
        final r = _Rig(
          tester,
          mode: change == 'modo' ? ReadingMode.singlePage : ReadingMode.scroll,
        );
        await r.show();
        unawaited(r.c.open(book, at: _target, alignment: _third));
        await r.started();
        var height = _short;
        switch (change) {
          case 'letra':
            r.c.preferences = const ReaderPreferences(
              fontSize: Preference(1.3),
            );
          case 'modo':
            r.c.layout = _layout();
          case _:
            await r.show(height = _tall);
        }
        await r.ready();
        r.expectAt(_target, _third, height: height);
        expect(r.state.resumePosition, _target, reason: change);
        expect(r.state.resumeAlignment, _third, reason: change);
        await r.close();
      }
    });

    testWidgets('girar e trocar a letra depois de abrir, antes de rolar', (
      tester,
    ) async {
      final r = await reopened(tester, await _book(tester), alignment: _third);
      for (final height in [_tall, _short]) {
        await r.show(height);
        await r.settle();
        r.expectAt(_target, _third, height: height);
      }
      for (final scale in [1.3, 1.0]) {
        r.c.preferences = ReaderPreferences(fontSize: Preference(scale));
        await r.settle();
        r.expectAt(_target, _third);
      }
      expect(r.state.resumeAlignment, _third);
      await r.drag([-40]);
      expect(r.state.resumeAlignment, 0);
      await r.close();
    });

    testWidgets('a área do leitor chega depois do open', (tester) async {
      final r = _Rig(tester);
      final book = await _book(tester);
      await r.c.open(book, at: _target, alignment: _third);
      expect(r.state.status, isA<ReaderOpening>());
      await r.show();
      await r.ready();
      r.expectAt(_target, _third);
      await r.close();
    });

    testWidgets('fim do livro: a altura que dá, e o valor pedido', (
      tester,
    ) async {
      final book = await _book(tester);
      const last = DocumentPosition(2, 8, 4905);
      for (final a in [0.0, _third]) {
        final jumped = await reopened(tester, book, at: null);
        await jumped.aim(last, a);
        final top = jumped.line(last).top;
        await jumped.close();
        final r = await reopened(tester, book, at: last, alignment: a);
        expect(
          r.scroll.pixels,
          closeTo(r.scroll.maxScrollExtent, 0.5),
          reason: '$a',
        );
        expect(r.line(last).top, closeTo(top, 1), reason: '$a');
        expect(r.state.resumePosition, last);
        expect(r.state.resumeAlignment, a);
        await r.close();
      }
    });

    testWidgets('livro menor que a tela: nada rola', (tester) async {
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: kRigCss,
          body: (_) => '<p>${wordsForLines(3)}</p>',
        ),
      ))!;
      const at = DocumentPosition(0, 8, 50);
      final plain = await reopened(tester, book, at: at);
      final top = plain.line(at).top;
      await plain.close();
      final r = await reopened(tester, book, at: at, alignment: 1);
      expect(r.scroll.pixels, 0);
      expect(r.line(at).top, closeTo(top, 0.5));
      expect(r.state.resumePosition, at);
      expect(r.state.resumeAlignment, 1);
      await r.close();
    });

    testWidgets('livro sem conteúdo visível: 0', (tester) async {
      final r = await reopened(
        tester,
        await _book(tester, body: (_) => '<p hidden="">x</p>'),
        at: const DocumentPosition(1, 0, 0),
        alignment: _third,
      );
      expect(r.state.page, isNull);
      expect(r.state.resumeAlignment, 0);
      await r.close();
    });

    testWidgets('arrastar antes do texto não muda o pouso', (tester) async {
      final r = _Rig(tester);
      await r.show();
      unawaited(r.c.open(await _book(tester), at: _target, alignment: _third));
      await r.started();
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, -20));
      await g.moveBy(const Offset(0, -80));
      await tester.pump(const Duration(milliseconds: 16));
      expect(r.state.status, isA<ReaderOpening>(), reason: 'o cenário');
      expect(r.state.resumeAlignment, _third);
      await g.up();
      await r.ready();
      r.expectAt(_target, _third);
      expect(r.state.resumeAlignment, _third);
      await r.close();
    });

    testWidgets('dedo na tela quando o texto chega: pousa na altura pedida', (
      tester,
    ) async {
      final r = _Rig(tester);
      await r.show();
      unawaited(r.c.open(await _book(tester), at: _target, alignment: _third));
      await r.started();
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, -20));
      for (var i = 0; i < 5000 && r.state.status is! ReaderReady; i++) {
        await tester.pump(const Duration(milliseconds: 1));
        await r.h.driver.pump();
      }
      await g.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 300));
      await g.moveBy(Offset.zero);
      await g.up();
      await r.settle();
      // O dedo desceu antes de haver o que rolar: o arraste não é da rolagem.
      expect(r.state.resumePosition, _target);
      expect(r.state.resumeAlignment, _third);
      r.expectAt(_target, _third);
      await r.close();
    });

    testWidgets('goTo durante a abertura: vale o dele', (tester) async {
      final r = _Rig(tester);
      await r.show();
      unawaited(r.c.open(await _book(tester), at: _target, alignment: _third));
      await r.started();
      const other = DocumentPosition(1, 8, 1800);
      unawaited(r.c.goTo(other));
      await r.ready();
      expect(r.state.resumePosition, other);
      expect(r.state.resumeAlignment, 0);
      r.expectAt(other, 0);
      await r.close();
    });

    testWidgets('com recuos do sistema, a altura é na área descoberta', (
      tester,
    ) async {
      const padding = EdgeInsets.only(top: 48, bottom: 32);
      final book = await _book(tester);
      for (final a in [_third, 1.0]) {
        final r = _Rig(tester);
        await r.show(_short, padding);
        unawaited(r.c.open(book, at: _target, alignment: a));
        await r.ready();
        final l = r.line(_target);
        expect(l.top, closeTo(48 + a * (_short - 80 - l.height), 1));
        await r.close();
      }
    });

    testWidgets('arremesso, roda, fala e alça que rola: 0', (tester) async {
      final book = await _book(tester);
      for (final (name, act) in <(String, Future<void> Function(_Rig))>[
        (
          'arremesso',
          (r) => tester.flingFrom(
            const Offset(200, 500),
            const Offset(0, -200),
            3000,
          ),
        ),
        (
          'roda',
          (r) => tester.sendEventToBinding(
            const PointerScrollEvent(
              position: Offset(200, 300),
              scrollDelta: Offset(0, 40),
            ),
          ),
        ),
        (
          'fala',
          (r) async => unawaited(
            r.c.showSpoken(
              const DocumentPosition(1, 8, 1800),
              const DocumentPosition(1, 8, 1809),
            ),
          ),
        ),
        ('alça', _dragHandleToTop),
      ]) {
        final r = await reopened(tester, book, alignment: _third);
        final pixels = r.scroll.pixels;
        await act(r);
        await r.settle();
        expect(r.scroll.pixels, isNot(closeTo(pixels, 1)), reason: name);
        expect(r.state.resumePosition, isNot(_target), reason: name);
        expect(r.state.resumeAlignment, 0, reason: name);
        await r.close();
      }
    });

    testWidgets('cinco reaberturas seguidas: a linha não anda', (tester) async {
      final book = await _book(tester);
      DocumentPosition at = _target;
      var alignment = _third;
      double? top;
      for (var i = 0; i < 5; i++) {
        final r = await reopened(tester, book, at: at, alignment: alignment);
        final now = r.line(_target).top;
        expect(now, closeTo(top ??= now, 0.01), reason: 'abertura $i');
        at = r.state.resumePosition!;
        alignment = r.state.resumeAlignment;
        expect(at, _target);
        expect(alignment, _third);
        await r.close();
      }
    });

    testWidgets('deslocamento além do fim do texto: o fim, na altura', (
      tester,
    ) async {
      final r = await reopened(
        tester,
        await _book(tester),
        at: const DocumentPosition(0, 8, 999999),
        alignment: _third,
      );
      expect(r.state.resumeAlignment, _third);
      r.expectAt(const DocumentPosition(0, 8, 4997), _third);
      await r.close();
    });

    testWidgets('abrir outro livro não herda a altura', (tester) async {
      final r = await reopened(tester, await _book(tester), alignment: _third);
      final other = await _book(tester);
      r.h.states.clear();
      unawaited(r.c.open(other, at: _target));
      expect(r.state.resumeAlignment, 0);
      await r.ready();
      expect(r.h.states.map((s) => s.resumeAlignment), everyElement(0));
      r.expectAt(_target, 0);
      await r.close();
    });
  });
}
