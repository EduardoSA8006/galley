// #134 e #115: na rolagem, o texto aparece assim que a posição de leitura
// está pronta, seja qual for o tamanho do capítulo, na abertura, no salto do
// sumário e na troca de preferência; na troca, a tela tem sempre o texto
// antigo ou o novo. Quadros contados com o relógio de trabalho
// (`work_clock.dart`): iguais em qualquer máquina.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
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
    int paintFactor = 1,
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
    final c = workClockController(paintFactor: paintFactor)..layout = _layout;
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
            child: GalleyReader(controller: c, enableSelection: true),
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
    // Na pausa sem quadro cabem várias fatias: com o orçamento mínimo, o texto
    // não chega ao topo antes da troca.
    tester.view.display.refreshRate = 40000;
    await r.scrollTo(r.scroll.pixels + 30000);
    expect(r.session.topUnknown, isTrue);
    tester.view.display.resetRefreshRate();
    r.controller.layout = _margins(44);
    final next = r.session.generation;
    await r.until(() => r.session.generation != next || r.full(1));
    await r.toText(1, generation: r.session.generation);
    expect(r.session.topUnknown, isFalse);
    expect(r.controller.value.position, before);
    await r.close();
  });

  group('leitor à frente do que está pronto', () {
    /// Quadros até a tela ter texto e trabalho (µs) até o capítulo 1
    /// completar, com o leitor no começo dele ou em [at] da altura estimada.
    /// Trabalho, não quadros: parado, sem quadro pedido, cabem várias fatias
    /// entre dois `frame`.
    Future<({int text, int work})> mount(
      WidgetTester tester,
      int size, {
      double? at,
    }) async {
      final r = await _Reader.open(tester, [5, size, 5]);
      await r.toText(1);
      final model = r.sliver!.strips!.model;
      final jumped = model.offsetOf(1) + model.extentOf(1) * (at ?? 0);
      if (at != null) r.scroll.jumpTo(jumped);
      final scheduler = readerEngineOf(r.controller).scheduler!;
      final before = scheduler.totalSliceMicros;
      int? text;
      await r.until(
        () => r.paginator.index.isComplete(1),
        each: (f) {
          if (at != null) expect(r.scroll.pixels, jumped);
          if (text == null && r.inked) text = f + 1;
        },
      );
      if (at != null) expect(text, greaterThan(1), reason: 'controle');
      final work = scheduler.totalSliceMicros - before;
      expect(scheduler.sliceOverruns, 0);
      await r.close();
      return (text: text!, work: work);
    }

    testWidgets('a montagem não anda mais devagar do que com ele parado', (
      tester,
    ) async {
      for (final (n, frames) in [(300, 8), (800, 14), (3000, 46)]) {
        final still = await mount(tester, n);
        final ahead = await mount(tester, n, at: 0.8);
        final why = '$n parágrafos: $still parado, $ahead à frente';
        expect(ahead.text, lessThanOrEqualTo(frames), reason: why);
        // A tela nova é o que se prepara a mais.
        expect(ahead.work, lessThanOrEqualTo(still.work + 5000), reason: why);
      }
    });

    // Pintura cara: a tela e o texto novo saem em fatias diferentes, e a faixa
    // que afasta o fim não é vizinha da tela. Nada refaz o layout.
    testWidgets('perto do fim do pronto, o resto só pede quadro até ele se '
        'afastar', (tester) async {
      final r = await _Reader.open(tester, [5, 800, 5], paintFactor: 30);
      await r.toText(1);
      final h = tester.view.physicalSize.height;
      final (:strips, :extent) = r.paginator.partialScrollOf(1)!;
      r.scroll.jumpTo(r.sliver!.strips!.model.offsetOf(1) + extent - 2 * h);
      await r.frame();
      expect(SchedulerBinding.instance.hasScheduledFrame, isTrue);
      var mounted = strips;
      await r.until(() {
        // Antes das fatias de fundo, que andam entre dois quadros.
        if (SchedulerBinding.instance.hasScheduledFrame) {
          mounted = r.paginator.partialScrollOf(1)!.strips;
          return false;
        }
        return true;
      });
      expect(mounted, inInclusiveRange(strips, strips + 15));
      expect(r.paginator.index.isComplete(1), isFalse);
      await r.close();
    });

    testWidgets('o capítulo seguinte, já na tela, ganha texto logo e não sai '
        'do lugar até o de cima completar', (tester) async {
      for (final n in [300, 800, 3000]) {
        final r = await _Reader.open(tester, [5, n, 300, 5]);
        await r.toText(1);
        final model = r.sliver!.strips!.model;
        r.scroll.jumpTo(model.offsetOf(2) - 200);
        double? top() {
          for (final (key, rect) in r.session.viewGeometry) {
            if (key.spine == 2 && key.local == 0) return rect.top;
          }
          return null;
        }

        final frames = await r.until(
          () => r.sliver!.debugStripPaint.entries.any(
            (e) => e.key.spine == 2 && e.value == StripPaint.ink,
          ),
        );
        expect(frames, lessThanOrEqualTo(5), reason: '$n parágrafos');
        expect(r.paginator.index.isComplete(1), isFalse, reason: 'controle');
        final whole = await r.until(
          () => r.paginator.index.isComplete(1),
          each: (_) => expect(top(), closeTo(200, 1e-6)),
        );
        await r.frame();
        expect(top(), closeTo(200, 1e-6));
        // O de cima divide as fatias só até o seguinte ter texto.
        expect(whole, lessThanOrEqualTo(n ~/ 25 + 5), reason: '$n parágrafos');
        await r.close();
      }
    });
  });

  // Pintura cara: a tela ganha tinta antes de a fronteira andar.
  // A tela fica nas faixas do capítulo 0, e a memória também: as prontas do
  // capítulo distante já saíram do layout em andamento, que não as refaz.
  testWidgets('salto para o fundo de um capítulo distante: monta uma vez só', (
    tester,
  ) async {
    // A letra muda se ele já tinha faixas publicadas antes do salto.
    for (final (font, started) in [(1.0, false), (0.8, true)]) {
      final r = await _Reader.open(tester, [
        8,
        5,
        5,
        700,
        5,
      ], at: const DocumentPosition(0, 0, 0));
      r.controller.preferences = ReaderPreferences(fontSize: Preference(font));
      await r.until(() => r.controller.value.status is ReaderReady);
      for (var i = 0; i < 4; i++) {
        await r.frame();
      }
      final index = r.paginator.index;
      expect(index.isComplete(3), isFalse, reason: 'controle');
      expect(index.pageCountOf(3) > 0, started, reason: 'controle: $font');
      final model = r.sliver!.strips!.model;
      r.scroll.jumpTo(model.offsetOf(3) + model.extentOf(3) * 0.98);
      await r.frame();
      var published = -1;
      final frames = await r.until(
        () => r.inked,
        each: (_) {
          // Sem recomeço: as prontas continuam todas na memória.
          if (index.isComplete(3)) return;
          final now = index.pageCountOf(3);
          expect(now, greaterThanOrEqualTo(published));
          published = now;
          for (var i = 0; i < now; i++) {
            expect(r.paginator.memory.lookup(3, i), isNotNull);
          }
        },
      );
      // Montar o capítulo inteiro uma vez leva 27 quadros.
      expect(frames, lessThanOrEqualTo(29), reason: 'letra $font');
      await r.close();
    }
  });

  // Cada capítulo visitado começa a montar; o que saiu da tela tem de ser
  // largado, mesmo com a posição de leitura parada no primeiro.
  for (final (name, short) in [
    ('longos', false),
    ('longos com curtos entre eles', true),
  ]) {
    for (final back in [true, false]) {
      testWidgets('saltos ${back ? 'para trás' : 'para a frente'} por 24 '
          'capítulos $name, sem esperar o texto: só os da tela ficam na '
          'memória', (tester) async {
        final sizes = [
          5,
          for (var i = 0; i < 24; i++) ...[1500, if (short) 5],
          5,
        ];
        final r = await _Reader.open(
          tester,
          sizes,
          at: const DocumentPosition(0, 0, 0),
        );
        await r.toText(0);
        final index = r.paginator.index;
        final memory = r.paginator.memory;
        if (back) r.scroll.jumpTo(r.scroll.maxScrollExtent);
        await r.frame();
        final order = [for (var c = 1; c < sizes.length - 1; c++) c];
        var most = 0;
        for (final c in back ? order.reversed : order) {
          final model = r.sliver!.strips!.model;
          r.scroll.jumpTo(model.offsetOf(c) + model.extentOf(c) * 0.9);
          for (var i = 0; i < 6; i++) {
            await r.frame();
            final started = [
              for (var s = 0; s < sizes.length; s++)
                if (!index.isComplete(s) && index.pageCountOf(s) > 0) s,
            ];
            expect(started.length, lessThanOrEqualTo(3), reason: '$started');
            most = math.max(most, memory.paragraphCount);
          }
        }
        expect(most, inInclusiveRange(50, 600));
        await r.close();
      });
    }
  }

  testWidgets('next e previous 3 vezes, uma por quadro, com o topo num '
      'capítulo sem texto: 3 telas', (tester) async {
    for (final step in [1, -1]) {
      final r = await _Reader.open(tester, [
        5,
        5,
        5,
        800,
        5,
      ], at: const DocumentPosition(0, 0, 0));
      await r.toText(0);
      r.scroll.jumpTo(r.sliver!.strips!.model.offsetOf(3) + 700 * 5.3);
      await r.frame();
      expect(r.session.topUnknown, isTrue, reason: 'controle');
      var done = 0;
      for (var i = 0; i < 3; i++) {
        final turn = step > 0 ? r.controller.next() : r.controller.previous();
        unawaited(turn.then((_) => done++));
        await r.frame();
      }
      await r.until(() => done == 3 && r.inked);
      // O último pouso só aparece no quadro seguinte ao pedido.
      for (var i = 0; i < 5; i++) {
        await r.frame();
      }
      final (key, rect) = r.session.viewGeometry.first;
      expect((key.spine, key.local), (3, 5 + 3 * step));
      expect(rect.top, inInclusiveRange(-30, 0));
      await r.close();
    }
  });

  // O topo da tela ainda na faixa 5; a linha de leitura, sob a barra de
  // status, já na 6.
  testWidgets('next sob a barra de status, num capítulo sem texto: anda a '
      'partir da linha de leitura', (tester) async {
    final r = await _Reader.open(
      tester,
      [5, 5, 5, 800, 5],
      at: const DocumentPosition(0, 0, 0),
      inset: 47,
    );
    await r.toText(0);
    r.scroll.jumpTo(r.sliver!.strips!.model.offsetOf(3) + 700 * 6 - 30);
    await r.frame();
    expect(r.session.topUnknown, isTrue, reason: 'controle');
    var done = false;
    unawaited(r.controller.next().then((_) => done = true));
    await r.until(() => done && r.inked);
    for (var i = 0; i < 5; i++) {
      await r.frame();
    }
    final line = r.session.viewGeometry.firstWhere((g) => g.$2.bottom > 48);
    expect((line.$1.spine, line.$1.local), (3, 7));
    await r.close();
  });

  testWidgets('segurar e arrastar para o esqueleto: a seleção para no fim do '
      'texto pronto e não muda quando o resto chega', (tester) async {
    final r = await _Reader.open(tester, [5, 800, 5], paintFactor: 30);
    await r.toText(1);
    // O texto de leitura do capítulo, que chega do worker.
    r.controller.select(
      const DocumentPosition(1, 2, 0),
      const DocumentPosition(1, 2, 5),
    );
    await r.until(() => r.controller.selection.value != null);
    r.controller.clearSelection();
    // A fronteira no meio da tela, com tinta em cima e esqueleto embaixo.
    bool split() =>
        r.sliver!.debugStripPaint.values.contains(StripPaint.ink) &&
        r.sliver!.debugUncoveredPaint == StripPaint.genericSkeleton;
    for (var i = 0; !split(); i++) {
      if (i > 40) fail('não parou na fronteira');
      final ready = r.paginator.partialScrollOf(1)!.extent;
      r.scroll.jumpTo(r.sliver!.strips!.model.offsetOf(1) + ready - 300);
      await r.frame();
      for (var k = 0; k < 4 && !split(); k++) {
        await r.frame();
      }
    }
    final finger = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(r.controller.selection.value, isNotNull, reason: 'controle');
    await finger.moveTo(const Offset(150, 200));
    await tester.pump();
    final ready = r.paginator.partialScrollOf(1)!.strips;
    await finger.moveTo(const Offset(200, 600));
    await tester.pump();
    final selected = r.controller.selection.value!;
    final last = r.paginator.pageOf(selected.end);
    final first = r.paginator.index.firstPageOfChapter(1);
    expect(last, isNotNull);
    expect(last! - first, lessThanOrEqualTo(ready));
    await finger.up();
    await r.frame();
    final kept = r.controller.selection.value!;
    await r.until(() => r.paginator.index.isComplete(1));
    final now = r.controller.selection.value!;
    expect((now.start, now.end, now.text), (kept.start, kept.end, kept.text));
    await r.close();
  });

  testWidgets('app em segundo plano com o capítulo em montagem: na volta a '
      'tela é a mesma e a montagem termina', (tester) async {
    final binding = tester.binding;
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    final r = await _Reader.open(tester, [5, 800, 5]);
    await r.toText(1);
    await r.scrollTo(r.scroll.pixels + 300);
    await r.until(() => r.full(1));
    final position = r.controller.value.position;
    final geometry = r.session.viewGeometry.toString();
    expect(r.paginator.index.isComplete(1), isFalse, reason: 'controle');
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.binding.delayed(const Duration(milliseconds: 1));
    }
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 3; i++) {
      await r.frame();
      expect(r.inked, isTrue);
      expect(r.session.viewGeometry.toString(), geometry);
    }
    await r.until(
      () => r.paginator.index.isComplete(1),
      each: (_) => expect(r.session.viewGeometry.toString(), geometry),
    );
    expect(r.controller.value.position, position);
    await r.close();
  });
}
