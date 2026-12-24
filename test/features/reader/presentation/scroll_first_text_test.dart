// #134 e #115: na rolagem, o texto aparece assim que a posição de leitura
// está pronta, seja qual for o tamanho do capítulo, na abertura, no salto do
// sumário e na troca de preferência; na troca, a tela tem sempre o texto
// antigo ou o novo. Quadros contados com o relógio de trabalho
// (`work_clock.dart`): iguais em qualquer máquina.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/reader_fixture.dart';
import '../../../support/work_clock.dart';

const _layout = GalleyLayout(mode: ReadingMode.scroll);

/// ~260 caracteres.
final String _text = 'palavra ' * 32;

class _Reader {
  _Reader(this.tester, this.controller, this.inset);

  final WidgetTester tester;
  final GalleyController controller;
  final double inset;

  static Future<_Reader> open(
    WidgetTester tester,
    List<int> sizes, {
    DocumentPosition at = const DocumentPosition(1, 0, 0),
    double inset = 0,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: sizes.length,
        body: (s) =>
            [for (var i = 0; i < sizes[s]; i++) '<p>$s.$i $_text</p>'].join(),
      ),
    ))!;
    final c = workClockController()..layout = _layout;
    final r = _Reader(tester, c, inset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) => MediaQuery(
            data: MediaQueryData(
              size: View.of(context).physicalSize,
              padding: EdgeInsets.only(top: inset),
            ),
            child: GalleyReader(controller: c),
          ),
        ),
      ),
    );
    unawaited(c.open(book, at: at));
    return r;
  }

  ReaderSession get session => readerEngineOf(controller).session!;
  BookPaginator get paginator => readerPaginatorOf(controller)!;

  RenderGalleyScrollSliver? get sliver =>
      tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().firstOrNull;

  ScrollPosition get scroll =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  Future<void> frame() async {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
  }

  /// Da linha de leitura ao pé da tela, ou ao fim do capítulo do topo, tudo
  /// tem texto; o topo é do capítulo [spine], na geração [generation] ou
  /// depois.
  bool full(int spine, {int generation = 0}) {
    final s = sliver;
    if (controller.value.status is! ReaderReady || s == null) return false;
    var end = inset;
    // A geometria informada no quadro: `visibleRects` já contaria as alturas
    // que chegaram depois da pintura.
    for (final (key, rect) in session.viewGeometry) {
      if (rect.bottom <= inset + 0.5) continue;
      if (key.spine != spine) return end > inset;
      if (key.generation < generation) return false;
      if (rect.top > end + 0.5 || s.debugStripPaint[key] != StripPaint.ink) {
        return false;
      }
      end = rect.bottom;
    }
    return end >= tester.view.physicalSize.height - 0.5;
  }

  /// O último quadro pintado tem texto na tela toda, antigo ou novo: nem
  /// branco nem esqueleto.
  bool get inked {
    final s = sliver!;
    final paint = s.debugStripPaint.values;
    return paint.isNotEmpty &&
        paint.every((p) => p == StripPaint.ink) &&
        s.debugUncoveredPaint == null;
  }

  /// Quadros até [done]; com [each], confere cada um.
  Future<int> until(bool Function() done, {void Function(int f)? each}) async {
    for (var f = 0; ; f++) {
      if (done()) return f;
      if (f > 3000) fail('não terminou');
      await frame();
      each?.call(f);
    }
  }

  Future<int> toText(int spine, {int generation = 0}) =>
      until(() => full(spine, generation: generation));

  /// Os quadros de [change] até o texto novo; em todos, a tela está cheia.
  Future<int> change(int spine, void Function() change) async {
    final next = session.generation + 1;
    change();
    return until(
      () => full(spine, generation: next),
      each: (f) => expect(inked, isTrue, reason: 'quadro $f'),
    );
  }

  Future<void> scrollTo(double pixels) async {
    scroll.jumpTo(pixels);
    await frame();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

GalleyLayout _margins(double side) => GalleyLayout(
  mode: ReadingMode.scroll,
  margins: PageInsets(left: side, right: side, top: 24, bottom: 24),
);

void main() {
  setUp(() => BookPaginator.debugProgressiveScroll = true);
  tearDown(() => BookPaginator.debugProgressiveScroll = false);

  testWidgets('do começo do capítulo ao texto: os mesmos quadros em qualquer '
      'tamanho, abrindo e trocando margem, fonte e tela', (tester) async {
    final all = <String, List<int>>{};
    for (final n in [300, 800, 1600, 3000]) {
      final r = await _Reader.open(tester, [5, n, 5]);
      void add(String name, int frames) => (all[name] ??= []).add(frames);
      add('abrir', await r.toText(1));
      add(
        'margem',
        await r.change(1, () => r.controller.layout = _margins(44)),
      );
      add(
        'fonte',
        await r.change(
          1,
          () => r.controller.preferences = const ReaderPreferences(
            fontSize: Preference(1.3),
          ),
        ),
      );
      add(
        'tela',
        await r.change(
          1,
          () => tester.view.physicalSize = const Size(360, 700),
        ),
      );
      expect(r.paginator.index.isComplete(1), isFalse, reason: 'controle');
      await r.close();
    }
    for (final MapEntry(:key, :value) in all.entries) {
      expect(value.toSet(), hasLength(1), reason: '$key: $value');
      expect(value.first, lessThanOrEqualTo(6), reason: '$key: $value');
    }
  });

  testWidgets('salto do sumário sob a barra de status: não espera o capítulo '
      'anterior', (tester) async {
    final frames = <int>[];
    for (final previous in [5, 800, 3000]) {
      final r = await _Reader.open(
        tester,
        [5, previous, 300, 5],
        at: const DocumentPosition(0, 0, 0),
        inset: 24,
      );
      await r.toText(0);
      unawaited(r.controller.goTo(const DocumentPosition(2, 0, 0)));
      frames.add(await r.toText(2));
      await r.close();
    }
    expect(frames.toSet(), hasLength(1), reason: '$frames');
    expect(frames.first, lessThanOrEqualTo(6));
  });

  testWidgets('abrir no meio do capítulo pousa na linha, com a tela cheia', (
    tester,
  ) async {
    const at = DocumentPosition(1, 300, 0);
    final r = await _Reader.open(tester, [5, 800, 5], at: at);
    await r.toText(1);
    expect(r.paginator.index.isComplete(1), isFalse);
    expect(r.controller.value.position, at);
    await r.close();
  });

  testWidgets('duas trocas seguidas com o capítulo parcial: texto em todo '
      'quadro, posição mantida', (tester) async {
    final r = await _Reader.open(tester, [5, 1600, 5]);
    await r.toText(1);
    await r.until(() => r.paginator.partialScrollOf(1)!.strips > 8);
    await r.scrollTo(r.scroll.pixels + 1500);
    await r.until(() => r.full(1));
    final resume = r.controller.value.resumePosition;
    expect(r.paginator.index.isComplete(1), isFalse);
    r.controller.layout = _margins(44);
    for (var i = 0; i < 2; i++) {
      await r.frame();
      expect(r.inked, isTrue);
    }
    await r.change(1, () => r.controller.layout = _margins(12));
    expect(r.controller.value.resumePosition, resume);
    expect(r.controller.value.isRepaginating, isFalse);
    expect(r.controller.value.layoutComplete, isFalse);
    await r.close();
  });

  testWidgets('troca com o topo no esqueleto: volta à última posição exata', (
    tester,
  ) async {
    final r = await _Reader.open(tester, [5, 1600, 5]);
    await r.toText(1);
    final before = r.controller.value.position;
    await r.scrollTo(r.scroll.pixels + 30000);
    expect(r.session.topUnknown, isTrue);
    r.controller.layout = _margins(44);
    final next = r.session.generation;
    await r.until(() => r.session.generation != next || r.full(1));
    await r.toText(1, generation: r.session.generation);
    expect(r.session.topUnknown, isFalse);
    expect(r.controller.value.position, before);
    await r.close();
  });
}
