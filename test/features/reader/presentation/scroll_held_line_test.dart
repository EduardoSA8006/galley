// #113: na rolagem, mudar e desfazer letra, margem, entrelinha ou a tela
// devolve a leitura ao mesmo lugar, com qualquer coisa no topo, e o lugar salvo
// não muda sem o leitor se mexer. Medidor e relógio falsos; px, nada de tempo.
import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart';
import 'package:galley/src/features/reader/domain/scroll_line.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart' show pngHeader;
import '../../../support/reader_fixture.dart';

const Size _tall = Size(360, 700);
const Size _wide = Size(700, 360);
const double _bar = 24;

/// Uma linha de texto da letra normal, com folga: até aqui, "o mesmo lugar".
const double _line = 26;

const String _css =
    'body{margin:0} p{margin:0 0 12px;line-height:1.6} h1{margin:24px 0} '
    '.f{float:left;width:40%;margin:0 8px 4px 0} '
    '.b{display:block;width:100%} .w{width:100%}';

GalleyLayout _layout(double side, {ReadingMode mode = ReadingMode.scroll}) =>
    GalleyLayout(
      mode: mode,
      margins: PageInsets(left: side, right: side, top: 24, bottom: 24),
    );

String _p(int lines) => '<p>${wordsForLines(lines)}</p>';

final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;

  static Future<_Rig> open(
    WidgetTester tester,
    String Function(int spine) body, {
    int chapters = 3,
    DocumentPosition at = const DocumentPosition(1, 0, 0),
  }) async {
    tester.view
      ..physicalSize = _tall
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: _bar);
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: chapters,
        css: _css,
        body: body,
        extra: {'OEBPS/i.png': pngHeader(400, 480)},
      ),
    ))!;
    final h = ControllerHarness(layout: _layout(8))..settler = tester.pump;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(
          view: tester.view,
          child: GalleyReader(controller: h.controller),
        ),
      ),
    );
    final r = _Rig(tester, h);
    var done = false;
    final opened = h.controller.open(book, at: at).then((_) => done = true);
    for (var i = 0; i < 5000 && !done; i++) {
      await tester.pump();
      await h.driver.pump();
    }
    await opened;
    await r.settle();
    return r;
  }

  GalleyController get c => h.controller;
  BookPaginator get paginator => readerPaginatorOf(c)!;
  DocumentPosition? get resume => h.state.resumePosition;
  ScrollPosition get scroll =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;
  double get px => scroll.pixels;

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await h.drain();
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Rola até [y], contado do começo do capítulo 1, ficar no topo descoberto.
  Future<void> topAt(double y) async {
    scroll.jumpTo(paginator.scrollExtentOf(0)! + y - _bar);
    await settle();
  }

  /// O que [test] escolhe no capítulo 1: o topo e o pé, do começo dele.
  (double, double) box(LayoutRect? Function(PageContent page) test) {
    final index = paginator.index;
    for (var i = 0; i < index.pageCountOf(1); i++) {
      final page = paginator.pageIfReady(index.firstPageOfChapter(1) + i);
      final rect = page == null ? null : test(page);
      if (rect == null) continue;
      final top = i * paginator.config.pageHeight;
      return (top + rect.top, top + rect.bottom);
    }
    fail('o cenário: nada no capítulo');
  }

  (double, double) get image =>
      box((p) => p.items.whereType<ImageItem>().firstOrNull?.rect);

  /// O topo da linha de [p] (do capítulo 1), do topo descoberto.
  double lineTop(DocumentPosition p) {
    final n = paginator.pageOf(p)!;
    final local = n - paginator.index.firstPageOfChapter(1);
    return paginator.scrollExtentOf(0)! +
        local * paginator.config.pageHeight +
        scrollLineOf(paginator.pageIfReady(n)!, p)!.top -
        px -
        _bar;
  }

  /// As mudanças, e como desfazer cada uma.
  late final Map<String, (void Function(), void Function())> changes = {
    'letra': (
      () => c.preferences = const ReaderPreferences(fontSize: Preference(1.3)),
      () => c.preferences = ReaderPreferences.none,
    ),
    'letra menor': (
      () => c.preferences = const ReaderPreferences(fontSize: Preference(0.7)),
      () => c.preferences = ReaderPreferences.none,
    ),
    'entrelinha': (
      () => c.preferences = const ReaderPreferences(lineHeight: Preference(2)),
      () => c.preferences = ReaderPreferences.none,
    ),
    'margem': (() => c.layout = _layout(44), () => c.layout = _layout(8)),
    'giro': (
      () => tester.view.physicalSize = _wide,
      () => tester.view.physicalSize = _tall,
    ),
    'tela mais alta': (
      () => tester.view.physicalSize = const Size(360, 1100),
      () => tester.view.physicalSize = _tall,
    ),
  };

  /// Muda e desfaz cada preferência com [y] no topo: volta ao lugar a menos de
  /// [within] px, e o lugar salvo não muda nem no meio.
  Future<void> roundTrips(double y, {double within = 0.5}) async {
    for (final MapEntry(key: name, value: (go, back)) in changes.entries) {
      await topAt(y + 1);
      await topAt(y);
      final from = px;
      final saved = resume;
      final generation = h.engine.session!.generation;
      final events = h.pageChanges.length;
      go();
      await settle();
      expect(h.engine.session!.generation, greaterThan(generation));
      expect(resume, saved, reason: name);
      back();
      await settle();
      expect(px, closeTo(from, within), reason: '$name em $y');
      expect(resume, saved, reason: '$name e de volta');
      expect(
        h.pageChanges.skip(events).map((e) => e.origin),
        everyElement(PageChangeOrigin.program),
        reason: '$name: sem gesto',
      );
    }
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('mudar e desfazer devolve ao lugar', () {
    testWidgets('vão entre capítulos, perto do de cima e do de baixo', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        (_) => '<h1>Título</h1>${_p(8)}${_p(20)}',
        chapters: 4,
      );
      final end = r.paginator.scrollExtentOf(1)!;
      // A última linha acaba na margem do parágrafo e na de baixo da página.
      for (final d in [-30.0, -8.0, 10.0, 30.0]) {
        await r.roundTrips(end + d);
      }
      await r.close();
    });

    testWidgets('vão entre dois parágrafos', (tester) async {
      final r = await _Rig.open(tester, (_) => _p(3) * 20);
      final (_, bottom) = r.box((p) {
        final first = p.positions.first;
        return p.positions
            .lastWhere((s) => s.node == first.node && s.rect.top < 200)
            .rect;
      });
      await r.roundTrips(bottom + 3);
      await r.roundTrips(bottom + 9);
      await r.close();
    });

    for (final (name, img) in [
      ('em bloco', '<img class="b" src="i.png" alt=""/>'),
      ('num parágrafo', '<p><img class="w" src="i.png" alt=""/></p>'),
      ('float', '<img class="f" src="i.png" alt=""/>'),
    ]) {
      testWidgets('imagem $name, cortada pelo topo', (tester) async {
        final r = await _Rig.open(tester, (_) => '${_p(6)}$img${_p(40)}');
        final (top, bottom) = r.image;
        // Ao lado do float, a linha mais perto pode ser a de texto, que sobe.
        final within = name == 'float' ? _line : 0.5;
        for (final f in [0.1, 0.5, 0.9]) {
          await r.roundTrips(top + (bottom - top) * f, within: within);
        }
        await r.close();
      });
    }

    testWidgets('imagem que abre o capítulo, sem sair dele', (tester) async {
      final r = await _Rig.open(
        tester,
        (_) => '<img class="b" src="i.png" alt=""/>${_p(40)}',
      );
      final (top, bottom) = r.image;
      await r.roundTrips((top + bottom) / 2);
      await r.close();
    });

    testWidgets('float de texto que abre o capítulo', (tester) async {
      final r = await _Rig.open(
        tester,
        (_) => '<div class="f">${wordsForLines(3)}</div>${_p(40)}',
      );
      // A 1ª linha do float e a do texto ao lado contam como uma, de 38,4 px.
      for (var y = 60.0; y < 360; y += 60) {
        await r.roundTrips(y, within: 39);
      }
      await r.close();
    });

    testWidgets('guarda: parágrafo, lista, tabela e título', (tester) async {
      final r = await _Rig.open(
        tester,
        (_) => [
          _p(5),
          '<ul>${'<li>${wordsForLines(2)}</li>' * 5}</ul>',
          '<table>${'<tr><td>a</td><td>${wordsForLines(3)}</td></tr>' * 5}'
              '</table>',
          '<h1>Título</h1>${_p(40)}',
        ].join(),
      );
      for (var y = 60.0; y < 800; y += 130) {
        await r.roundTrips(y, within: 36);
      }
      await r.close();
    });

    testWidgets('fim do livro', (tester) async {
      final r = await _Rig.open(tester, (_) => _p(5) * 6, chapters: 2);
      await r.roundTrips(
        r.paginator.scrollExtentOf(1)! - _tall.height + _bar,
        within: _line,
      );
      await r.close();
    });
  });

  testWidgets('a mesma parte da imagem à vista em cada tamanho', (
    tester,
  ) async {
    final r = await _Rig.open(
      tester,
      (_) => '${_p(6)}<img class="b" src="i.png" alt=""/>${_p(40)}',
    );
    double shown() {
      final (top, bottom) = r.image;
      final y = r.px + _bar - r.paginator.scrollExtentOf(0)!;
      return (y - top) / (bottom - top);
    }

    final (top, bottom) = r.image;
    await r.topAt(top + (bottom - top) * 0.7);
    expect(shown(), closeTo(0.7, 0.01));
    for (final MapEntry(key: name, value: (go, back)) in r.changes.entries) {
      go();
      await r.settle();
      expect(shown(), closeTo(0.7, 0.01), reason: name);
      back();
      await r.settle();
      expect(shown(), closeTo(0.7, 0.01), reason: '$name e de volta');
    }
    await r.close();
  });

  // A imagem muda de altura com a largura da tela, e o texto ao lado não a
  // acompanha: quem fica no lugar é a linha dele.
  for (final (name, style) in [
    ('à esquerda', 'width:60%'),
    // Acaba no vão entre dois parágrafos ao lado.
    ('à direita', 'float:right'),
  ]) {
    testWidgets('texto ao lado de uma imagem $name: a linha continua na tela', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        (_) =>
            '${_p(6)}<img class="f" style="$style" src="i.png" alt=""/>'
            '${_p(3) * 14}',
      );
      final (top, bottom) = r.image;
      for (var i = 0; i < 9; i++) {
        final y = top + 8 + (bottom - top - 18) * i / 8;
        // Vindo de longe, ou da imagem inteira, que era o lugar.
        await r.topAt(i.isEven ? 0 : top - 4);
        await r.topAt(y);
        final from = r.px;
        final saved = r.resume!;
        expect(r.lineTop(saved), inInclusiveRange(-_line, _line), reason: '$y');
        for (final MapEntry(key: name, value: (go, back))
            in r.changes.entries) {
          go();
          await r.settle();
          expect(r.resume, saved, reason: '$name em $y');
          expect(
            r.lineTop(saved),
            inInclusiveRange(-1, _line),
            reason: '$name em $y',
          );
          back();
          await r.settle();
          expect(r.resume, saved, reason: '$name em $y e de volta');
          expect(r.px, closeTo(from, _line), reason: '$name em $y');
        }
      }
      await r.close();
    });
  }

  for (final (name, body) in [
    (
      'um float',
      '<img class="f" style="width:60%" src="i.png" alt=""/>'
          '<p style="padding-top:150px">${wordsForLines(60)}</p>',
    ),
    (
      'uma célula',
      '<table><tr><td><img style="width:200px" src="i.png" alt=""/></td>'
          '<td style="vertical-align:top;padding-top:120px">'
          '${wordsForLines(1)}</td></tr></table>${_p(60)}',
    ),
  ]) {
    testWidgets('texto que começa abaixo do topo de uma imagem, em $name: '
        'reabrir no lugar salvo não pula parte dela', (tester) async {
      Future<_Rig> open([
        DocumentPosition at = const DocumentPosition(1, 0, 0),
      ]) => _Rig.open(tester, (_) => '${_p(6)}$body', at: at);
      final r = await open();
      final (top, bottom) = r.image;
      final saved = <(double, DocumentPosition)>[];
      for (final cut in [5.0, 40.0, (bottom - top) / 2, bottom - top - 20]) {
        await r.topAt(top + cut);
        saved.add((r.px, r.resume!));
      }
      await r.close();
      for (final (from, at) in saved) {
        final again = await open(at);
        // Uma linha, contada de 1 px abaixo do topo ([scrollTopPosition]).
        expect(again.px, lessThan(from + _line + 1), reason: '$at');
        await again.close();
      }
    });
  }

  group('vizinhos', () {
    /// Aberto com meia imagem acima do topo; com [first], ela abre o capítulo.
    Future<_Rig> halfImage(WidgetTester tester, {bool first = false}) async {
      final r = await _Rig.open(
        tester,
        (_) =>
            '${first ? '' : _p(6)}<img class="b" src="i.png" alt=""/>${_p(60)}',
      );
      final (top, bottom) = r.image;
      await r.topAt((top + bottom) / 2);
      return r;
    }

    testWidgets('a troca não mostra quadro sem texto nem o topo da imagem', (
      tester,
    ) async {
      // No topo da tela, a imagem que abre o capítulo ocuparia uma faixa só;
      // pela metade, a faixa seguinte aparece, e a troca tem de esperá-la.
      final r = await halfImage(tester, first: true);
      final session = r.h.engine.session!;
      final generation = session.generation;
      final (top, bottom) = r.image;
      final half = (bottom - top) / 2;
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      var swapped = false;
      for (var i = 0; i < 400 && !swapped; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final (k, _) in session.viewGeometry) {
          expect(r.h.engine.pages!.snapshotOf(k), isNotNull, reason: '$i, $k');
        }
        if (session.viewGeometry.first.$1.generation > generation) {
          swapped = true;
          expect(session.viewGeometry, hasLength(2), reason: 'o cenário');
          final (key, rect) = session.viewGeometry.first;
          final page = r.h.engine.pages!.snapshotOf(key)!.content;
          final image = page.items.whereType<ImageItem>().single.rect;
          expect(_bar - rect.top - image.top, closeTo(half, 1));
        }
        await r.h.driver.urgentUpTo(1);
      }
      expect(swapped, isTrue, reason: 'a troca não vem');
      await r.close();
    });

    testWidgets('goTo para a própria imagem: o começo dela no topo, também '
        'durante a troca e depois dela', (tester) async {
      final r = await halfImage(tester);
      final target = r.resume!;
      void atTop(String reason) => expect(
        r.px + _bar - r.paginator.scrollExtentOf(0)!,
        closeTo(r.image.$1, 1),
        reason: reason,
      );
      r.c.layout = _layout(44);
      unawaited(r.c.goTo(target));
      await r.settle();
      atTop('durante a troca');
      r.c.layout = _layout(8);
      await r.settle();
      atTop('a troca seguinte');
      await r.close();
    });

    testWidgets('goTo com alinhamento logo depois de rolar: vale o dele', (
      tester,
    ) async {
      final r = await halfImage(tester);
      final target = DocumentPosition(1, r.resume!.node + 2, 400);
      r.scroll.jumpTo(r.px + 5);
      unawaited(r.c.goTo(target, alignment: 0.5));
      await r.settle();
      expect(r.h.engine.session!.alignment, 0.5);
      expect(r.h.engine.session!.linePlace.held, isNull);
      await r.close();
    });

    testWidgets('alvo alinhado e rolar dentro dele durante a espera: solta o '
        'alinhamento e guarda onde parou', (tester) async {
      final r = await halfImage(tester);
      final target = r.resume!;
      final half = r.px;
      unawaited(r.c.goTo(target, alignment: 0.5));
      await r.settle();
      final session = r.h.engine.session!;
      expect(session.alignment, 0.5, reason: 'o cenário');
      expect(r.px, lessThan(half - 100), reason: 'o cenário');
      final generation = session.generation;
      r.h.engine.pages!.debugHoldBuilds = true;
      r.c.layout = _layout(44);
      for (var i = 0; session.generation == generation; i++) {
        if (i > 300) fail('a troca não começa');
        await tester.pump(const Duration(milliseconds: 16));
        await r.h.driver.pump();
      }
      r.scroll.jumpTo(half);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      r.h.engine.pages!.debugHoldBuilds = false;
      await r.settle();
      double shown() {
        final (top, bottom) = r.image;
        return (r.px + _bar - r.paginator.scrollExtentOf(0)! - top) /
            (bottom - top);
      }

      expect(r.resume, target);
      expect(session.alignment, 0);
      expect(shown(), closeTo(0.5, 0.01));
      r.c.layout = _layout(8);
      await r.settle();
      expect(shown(), closeTo(0.5, 0.01));
      await r.close();
    });

    testWidgets('alvo alinhado que a rolagem leva ao topo na espera, já noutra '
        'faixa: um PageChanged do gesto', (tester) async {
      final r = await _Rig.open(tester, (_) => _p(100));
      // Pouco abaixo do começo da 2ª faixa: com o alvo no meio da tela, o topo
      // é da 1ª.
      await r.topAt(_tall.height + 100);
      final target = r.resume!;
      final at = r.px;
      await r.topAt(0);
      unawaited(r.c.goTo(target, alignment: 0.5));
      await r.settle();
      final session = r.h.engine.session!;
      expect(session.currentPage!.local, 0, reason: 'o cenário');
      final generation = session.generation;
      r.h.engine.pages!.debugHoldBuilds = true;
      r.c.layout = _layout(12);
      for (var i = 0; session.generation == generation; i++) {
        if (i > 300) fail('a troca não começa');
        await tester.pump(const Duration(milliseconds: 16));
        await r.h.driver.pump();
      }
      final events = r.h.pageChanges.length;
      r.scroll.jumpTo(at);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      r.h.engine.pages!.debugHoldBuilds = false;
      await r.settle();
      expect(r.resume, target);
      expect(session.currentPage!.local, 1, reason: 'o cenário');
      expect(r.h.pageChanges.skip(events).map((e) => e.origin), [
        PageChangeOrigin.gesture,
      ]);
      await r.close();
    });

    testWidgets('a linha guardada é a do topo: a de um alvo alinhado abaixo '
        'dele não', (tester) async {
      final r = await halfImage(tester);
      final target = DocumentPosition(1, r.resume!.node + 2, 400);
      unawaited(r.c.goTo(target, alignment: 0.5));
      await r.settle();
      final session = r.h.engine.session!
        ..holdLine(const HeldLine(top: -5, height: 26, image: false));
      expect(session.alignment, 0.5);
      expect(session.linePlace.held, isNull);
      await r.close();
    });

    /// Arrasta [by] px e, no quadro em que solta, muda a altura da tela.
    Future<void> dragAndResize(_Rig r, double by) async {
      final finger = await r.tester.startGesture(const Offset(180, 600));
      await finger.moveBy(const Offset(0, -20));
      await finger.moveBy(Offset(0, -by));
      await r.tester.pump(const Duration(milliseconds: 300));
      await finger.moveBy(Offset.zero);
      await finger.up();
      r.tester.view.physicalSize = const Size(360, 1100);
      await r.settle();
    }

    testWidgets('da imagem para o texto, soltar e girar no mesmo quadro: a '
        'linha nova no topo, não onde a imagem estava', (tester) async {
      final r = await halfImage(tester);
      final image = r.resume!;
      await dragAndResize(r, 400);
      expect(r.resume!.node, greaterThan(image.node), reason: 'o cenário');
      expect(r.lineTop(r.resume!), closeTo(0, 1));
      await r.close();
    });

    testWidgets('dentro da imagem, soltar e girar no mesmo quadro: ela não '
        'volta inteira', (tester) async {
      final r = await halfImage(tester);
      final image = r.resume!;
      await dragAndResize(r, 40);
      expect(r.resume, image, reason: 'o cenário');
      expect(r.lineTop(image), lessThan(-150));
      await r.close();
    });

    for (final (name, end) in [
      ('no vão do fim do capítulo', ''),
      (
        'no fim da imagem que fecha o capítulo',
        '<img class="b" src="i.png" alt=""/>',
      ),
    ]) {
      testWidgets('troca $name: nenhum quadro sem o capítulo seguinte, e sem '
          'esperar que ele acabe', (tester) async {
        final r = await _Rig.open(
          tester,
          (s) => s == 2 ? _p(2) * 800 : '${_p(2) * 30}$end',
          chapters: 4,
        );
        await r.topAt(
          end.isEmpty ? r.paginator.scrollExtentOf(1)! - 8 : r.image.$2 - 40,
        );
        final session = r.h.engine.session!;
        final held = session.linePlace.held!;
        expect(held.top, lessThan(0), reason: 'o cenário');
        expect(held.image, end.isNotEmpty, reason: 'o cenário');
        expect(held.top > -held.height, held.image, reason: 'o cenário');
        final generation = session.generation;
        r.c.layout = _layout(44);
        for (
          var i = 0;
          session.viewGeometry.first.$1.generation == generation;
          i++
        ) {
          if (i > 100) fail('a troca não vem');
          await r.h.driver.urgentUpTo(1);
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(r.paginator.index.isComplete(2), isFalse);
        expect(session.viewGeometry.map((e) => e.$1.spine), contains(2));
        for (final (k, _) in session.viewGeometry) {
          expect(r.h.engine.pages!.snapshotOf(k), isNotNull, reason: '$k');
        }
        await r.close();
      });
    }

    testWidgets('soltar o dedo e girar no mesmo quadro, no fim do livro: o '
        'lugar salvo fica', (tester) async {
      final r = await _Rig.open(tester, (_) => _p(5) * 6, chapters: 2);
      r.scroll.jumpTo(r.scroll.maxScrollExtent - 200);
      await r.settle();
      final finger = await tester.startGesture(const Offset(180, 500));
      await finger.moveBy(const Offset(0, -20));
      await finger.moveBy(const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 300));
      final saved = r.resume;
      final from = r.px;
      await finger.moveBy(Offset.zero);
      await finger.up();
      tester.view.physicalSize = const Size(360, 1100);
      await r.settle();
      expect(r.px, lessThan(from - 100), reason: 'o cenário: presa ao fim');
      expect(r.resume, saved);
      await r.close();
    });

    testWidgets('next() e a troca: o começo da vista no topo', (tester) async {
      final r = await halfImage(tester);
      unawaited(r.c.next());
      await r.settle();
      final from = r.px;
      final saved = r.resume;
      r.c.layout = _layout(44);
      await r.settle();
      r.c.layout = _layout(8);
      await r.settle();
      expect(r.resume, saved);
      expect(r.px, closeTo(from, 0.5));
      await r.close();
    });

    testWidgets('rolar dentro da imagem durante a espera: vale onde parou', (
      tester,
    ) async {
      final r = await halfImage(tester);
      final (top, bottom) = r.image;
      final generation = r.h.engine.session!.generation;
      r.h.engine.pages!.debugHoldBuilds = true;
      r.c.layout = _layout(44);
      for (var i = 0; r.h.engine.session!.generation == generation; i++) {
        if (i > 300) fail('a troca não começa');
        await tester.pump(const Duration(milliseconds: 16));
        await r.h.driver.pump();
      }
      r.scroll.jumpTo(r.px + (bottom - top) / 4);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      r.h.engine.pages!.debugHoldBuilds = false;
      await r.settle();
      final (newTop, newBottom) = r.image;
      expect(
        (r.px + _bar - r.paginator.scrollExtentOf(0)! - newTop) /
            (newBottom - newTop),
        closeTo(0.75, 0.01),
      );
      await r.close();
    });

    testWidgets('troca no meio de um arremesso: para, e o lugar é um só', (
      tester,
    ) async {
      final r = await halfImage(tester);
      await tester.flingFrom(
        const Offset(180, 500),
        const Offset(0, -200),
        2000,
      );
      await tester.pump(const Duration(milliseconds: 32));
      expect(
        r.scroll.userScrollDirection,
        isNot(ScrollDirection.idle),
        reason: 'o cenário',
      );
      r.c.layout = _layout(44);
      await tester.pump(const Duration(seconds: 3));
      await r.settle();
      final from = r.px;
      final saved = r.resume;
      r.c.layout = _layout(8);
      await r.settle();
      r.c.layout = _layout(44);
      await r.settle();
      expect(r.resume, saved);
      expect(r.px, closeTo(from, _line));
      await r.close();
    });

    testWidgets('páginas e de volta à rolagem: a mesma parte da imagem', (
      tester,
    ) async {
      final r = await halfImage(tester);
      final from = r.px;
      final saved = r.resume;
      r.c.layout = _layout(8, mode: ReadingMode.singlePage);
      await r.settle();
      r.c.layout = _layout(8);
      await r.settle();
      expect(r.resume, saved);
      expect(r.px, closeTo(from, 0.5));
      await r.close();
    });
  });
}
