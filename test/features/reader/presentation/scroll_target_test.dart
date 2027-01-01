// O alvo de um salto na rolagem (#88): o lugar salvo é o trecho pedido até o
// leitor se mexer, também onde o livro acaba e o trecho não chega ao topo.
// Medidor e relógio falsos; todo caso de "nada muda" tem um controle no mesmo
// arquivo.
import 'dart:async';

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kLongPressTimeout;
import 'package:flutter/rendering.dart' show SemanticsAction;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart'
    show ImageItem;
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart' show pngHeader;
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 400;
const double _short = 624;
const double _tall = 1100;

GalleyLayout _layout({
  double side = 8,
  ReadingMode mode = ReadingMode.scroll,
}) => GalleyLayout(
  mode: mode,
  margins: PageInsets(left: side, top: 8, right: side, bottom: 8),
);

/// Uma fonte que só acha o nó de um `id` depois de [ready].
final class _SlowIds extends ProbeChapterSource {
  _SlowIds(super.inner, this.ready);

  final Future<void> ready;

  @override
  Future<int?> nodeOfId(int spine, String id) async {
    await ready;
    return super.nodeOfId(spine, id);
  }
}

final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;

  static Future<_Rig> open(
    WidgetTester tester, {
    DocumentPosition? at,
    bool urgentOnly = false,
    int openFrames = 5,
    ProbeChapterSource Function(ChapterSource inner)? wrap,
    String Function(int spine)? body,
    Map<String, Object> extra = const {},
  }) async {
    tester.view
      ..physicalSize = const Size(800, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final EpubBook book = (await tester.runAsync(
      () => readerBook(
        chapters: 3,
        css: kRigCss,
        body: body ?? (_) => '<p id="inicio">${wordsForLines(100)}</p>',
        extra: extra,
      ),
    ))!;
    final h = ControllerHarness(layout: _layout(), wrap: wrap)
      ..settler = tester.pump;
    final r = _Rig(tester, h);
    await r.resize(_short, settle: false);
    var done = false;
    final opened = h.controller.open(book, at: at).then((_) => done = true);
    for (var i = 0; i < 5000 && !done; i++) {
      await tester.pump();
      await (urgentOnly ? h.driver.urgentUpTo(1) : h.driver.pump());
    }
    await opened;
    await (urgentOnly ? r.frames(openFrames) : r.settle());
    expect(h.state.status, isA<ReaderReady>());
    return r;
  }

  GalleyController get c => h.controller;
  ReaderState get state => h.state;
  BookPaginator get paginator => readerPaginatorOf(c)!;
  ScrollPosition get scroll =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  /// O começo da última faixa do livro: não chega ao topo da tela.
  DocumentPosition get last => paginator.positionOf(paginator.index.length - 1);

  /// As faixas na tela sem texto pronto.
  List<PageKey> get blankStrips => [
    for (final (k, _) in h.engine.session!.viewGeometry)
      if (h.engine.pages!.snapshotOf(k) == null) k,
  ];

  /// Quadros e fatias até assentar, com a pausa do repouso cumprida.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await h.drain();
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> resize(double height, {bool settle = true}) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _w,
            height: height,
            child: GalleyReader(controller: h.controller),
          ),
        ),
      ),
    );
    if (settle) await this.settle();
  }

  Future<void> goTo(DocumentPosition p) async {
    unawaited(c.goTo(p));
    await settle();
  }

  /// Salta para [p] com o alinhamento [a].
  Future<void> aim(DocumentPosition p, double a) async {
    unawaited(c.goTo(p, alignment: a));
    await settle();
  }

  /// O resultado de busca de [start], com [length] caracteres.
  SearchHit hit(DocumentPosition start, [int length = 10]) => SearchHit(
    start: start,
    end: DocumentPosition(start.spineIndex, start.node, start.offset + length),
    spineIndex: start.spineIndex,
    excerpt: 'x',
    matchStart: 0,
    matchEnd: 1,
    chapter: c.chapterOf(start)!,
  );

  /// Uma posição [offset] caracteres adiante do começo da faixa [global].
  DocumentPosition inside(int global, [int offset = 130]) {
    final p = paginator.positionOf(global);
    return DocumentPosition(p.spineIndex, p.node, p.offset + offset);
  }

  /// A linha de [p] está a [a] da área descoberta (entre os recuos [top] e
  /// [bottom], numa tela de [height]).
  void expectAt(
    DocumentPosition p,
    double a, {
    double top = 0,
    double bottom = 0,
    double height = _short,
    String? reason,
  }) {
    final rects = c.rectsFor(
      p,
      DocumentPosition(p.spineIndex, p.node, p.offset + 1),
    );
    expect(rects, isNotEmpty, reason: 'fora da tela: $reason');
    final line = rects.first;
    expect(
      line.top,
      closeTo(top + a * (height - top - bottom - line.height), 0.5),
      reason: reason,
    );
  }

  /// Salta para [last] e confere o cenário: o alvo abaixo do topo.
  Future<DocumentPosition> goToLast() async {
    final target = last;
    await goTo(target);
    expect(scroll.pixels, closeTo(scroll.maxScrollExtent, 0.5));
    expect(state.position! < target, isTrue, reason: 'o cenário: $state');
    return target;
  }

  /// Um arraste de [dy] px (depois da folga do gesto), sem arremesso.
  Future<void> drag(double dy) async {
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(Offset(0, dy.sign * 20));
    await g.moveBy(Offset(0, dy));
    await tester.pump(const Duration(milliseconds: 300));
    await g.moveBy(Offset.zero);
    await g.up();
    await settle();
  }

  /// Um arremesso para baixo no livro, a 3.000 px/s, com 66 ms de inércia.
  Future<void> fling() async {
    await tester.flingFrom(const Offset(200, 500), const Offset(0, -200), 3000);
    await frames(4);
    expect(scroll.isScrollingNotifier.value, isTrue, reason: 'o cenário');
  }

  /// [n] quadros de 16 ms, com uma fatia urgente depois de cada um.
  Future<void> frames(int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await h.driver.urgentUpTo(1);
    }
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('o lugar salvo fica no alvo', () {
    testWidgets('goTo no fim do livro: o alvo, assentado uma vez', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      expect(r.state.resumePosition, target);
      expect(r.state.resumePosition!.href, isNotNull);
      expect(r.h.settles.single.origin, PageChangeOrigin.program);
      expect(r.h.settles.single.position, target);
      await r.close();
    });

    testWidgets('<a id> vazio no fim do capítulo: a última linha dele no '
        'topo, também com outra letra', (tester) async {
      final r = await _Rig.open(
        tester,
        body: (_) => '<p>${wordsForLines(100)}</p><p><a id="fim"></a></p>',
      );
      final target = DocumentPosition(
        0,
        r.paginator.treeOf(0)!.elementById('fim')!,
        0,
      );
      // As linhas do capítulo à vista, até o alvo: só uma, a do topo.
      void expectLastLine(String reason) {
        expect(r.state.resumePosition, target, reason: reason);
        final top = r.state.position!;
        expect(top.spineIndex, 0, reason: reason);
        final lines = {for (final l in r.c.rectsFor(top, target)) l.top};
        expect(lines, hasLength(1), reason: reason);
        expect(lines.single, closeTo(0, 0.5), reason: reason);
        expect(r.blankStrips, isEmpty, reason: reason);
      }

      await r.goTo(target);
      expectLastLine('salto');
      await r.goTo(target);
      expectLastLine('de novo');
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      await r.settle();
      expectLastLine('letra maior');
      expect(r.h.settles, hasLength(1));
      // Em páginas, a última do capítulo.
      r.c.layout = _layout(mode: ReadingMode.singlePage);
      await r.settle();
      await r.goTo(const DocumentPosition(1, 0, 0));
      await r.goTo(target);
      expect(r.h.currentPage!.spine, 0);
      expect(r.state.pagesLeftInChapter, 0);
      await r.close();
    });

    testWidgets('altura da tela, ida e volta', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      for (final height in [_tall, _short]) {
        await r.resize(height);
        expect(r.state.resumePosition, target, reason: '$height px');
      }
      expect(r.h.settles, hasLength(1));
      await r.close();
    });

    testWidgets('letra, margem e modo, ida e volta', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      for (final scale in [1.3, 1.0]) {
        r.c.preferences = ReaderPreferences(fontSize: Preference(scale));
        await r.settle();
        expect(r.state.resumePosition, target, reason: 'letra $scale');
      }
      for (final side in [44.0, 8.0]) {
        r.c.layout = _layout(side: side);
        await r.settle();
        expect(r.state.resumePosition, target, reason: 'margem $side');
      }
      for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
        r.c.layout = _layout(mode: mode);
        await r.settle();
        expect(r.state.resumePosition, target, reason: '$mode');
      }
      expect(r.h.settles, hasLength(1));
      await r.close();
    });

    testWidgets('arrastar preso no fim e tocar sem mover: nada muda', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final before = r.state.position;
      final changes = r.h.pageChanges.length;
      await r.drag(-100);
      expect(r.state.resumePosition, target);
      await tester.tapAt(const Offset(200, 300));
      await r.settle();
      expect(r.state.resumePosition, target);
      expect(r.state.position, before);
      expect(r.h.settles, hasLength(1));
      expect(r.h.pageChanges, hasLength(changes));
      await r.close();
    });

    testWidgets('arraste preso no fim durante a troca de letra: nada muda', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      final waiting = r.h.engine.session!;
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, -20));
      await g.moveBy(const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        r.h.currentPage!.generation,
        lessThan(waiting.generation),
        reason: 'o cenário: as faixas antigas ainda na tela',
      );
      expect(r.state.resumePosition, target);
      await tester.pump(const Duration(milliseconds: 300));
      await g.moveBy(Offset.zero);
      await g.up();
      await r.settle();
      expect(r.state.resumePosition, target);
      expect(r.h.settles, hasLength(1));
      await r.close();
    });

    testWidgets('esticar o fim do livro (iOS) e soltar: nada muda', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      await r.drag(-100);
      expect(r.scroll.pixels, closeTo(r.scroll.maxScrollExtent, 0.5));
      expect(r.state.resumePosition, target);
      expect(r.h.settles, hasLength(1));
      // Controle: descer solta.
      await r.drag(40);
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('resultado de busca e frase falada já à vista', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final pixels = r.scroll.pixels;
      final seen = DocumentPosition(
        target.spineIndex,
        target.node,
        target.offset - 150,
      );
      final end = DocumentPosition(
        seen.spineIndex,
        seen.node,
        seen.offset + 10,
      );
      expect(r.h.engine.session!.isInView(seen), isTrue, reason: 'o cenário');
      await r.c.showSearchHit(
        SearchHit(
          start: seen,
          end: end,
          spineIndex: seen.spineIndex,
          excerpt: 'x',
          matchStart: 0,
          matchEnd: 1,
          chapter: r.c.chapterOf(seen)!,
        ),
      );
      await r.settle();
      await r.c.showSpoken(seen, end);
      await r.settle();
      expect(r.scroll.pixels, pixels);
      expect(r.state.resumePosition, target);
      expect(r.h.settles, hasLength(1));
      await r.close();
    });

    testWidgets('abrir no fim do livro: o alvo, sem PositionSettled', (
      tester,
    ) async {
      final probe = await _Rig.open(tester);
      final target = probe.last;
      await probe.close();
      final r = await _Rig.open(tester, at: target);
      expect(r.state.position! < target, isTrue, reason: 'o cenário');
      expect(r.state.resumePosition, target);
      expect(r.h.settles, isEmpty);
      await r.close();
    });

    testWidgets('tirar o leitor da tela e pôr de volta: o mesmo lugar', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final pixels = r.scroll.pixels;
      await tester.pumpWidget(const SizedBox());
      await r.resize(_short);
      expect(r.state.resumePosition, target);
      expect(r.scroll.pixels, closeTo(pixels, 0.5));
      // Depois de rolar, volta à linha do topo, e não ao alvo.
      await r.drag(900);
      final read = r.state.resumePosition!;
      await tester.pumpWidget(const SizedBox());
      await r.resize(_short);
      expect(r.state.resumePosition, read);
      expect(r.state.position, read);
      await r.close();
    });
  });

  group('o leitor se mexe: o lugar salvo é o topo visível', () {
    void expectReleased(_Rig r, DocumentPosition target) {
      final position = r.state.position;
      expect(position, isNot(target));
      expect(r.state.resumePosition, position);
      expect(r.h.settles, hasLength(2));
      expect(r.h.settles.last.position, position);
    }

    testWidgets('arrastar 40 px', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      await r.drag(40);
      expectReleased(r, target);
      expect(r.h.settles.last.origin, PageChangeOrigin.gesture);
      // E a repaginação parte dele.
      final read = r.state.resumePosition;
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      await r.settle();
      expect(r.state.resumePosition, read);
      await r.close();
    });

    testWidgets('arrastar 1 px, com o topo na mesma linha', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final before = r.state.position;
      final pixels = r.scroll.pixels;
      await r.drag(1);
      expect(pixels - r.scroll.pixels, inExclusiveRange(0, 3));
      expect(r.state.position, before, reason: 'o cenário: a mesma linha');
      expectReleased(r, target);
      await r.close();
    });

    testWidgets('roda do mouse', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(200, 300),
          scrollDelta: Offset(0, -40),
        ),
      );
      await r.settle();
      expectReleased(r, target);
      await r.close();
    });

    testWidgets('tecla (ScrollAction)', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      ScrollAction().invoke(
        const ScrollIntent(direction: AxisDirection.up),
        tester.element(find.byType(Viewport)),
      );
      await r.settle();
      expectReleased(r, target);
      await r.close();
    });

    testWidgets('ação de rolar do leitor de tela', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      tester.semantics.performAction(
        find.semantics.scrollable(),
        SemanticsAction.scrollDown,
      );
      await r.settle();
      expectReleased(r, target);
      expect(r.h.settles.last.origin, PageChangeOrigin.accessibility);
      await r.close();
      handle.dispose();
    });

    testWidgets('alça da seleção na borda', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final press = await tester.startGesture(const Offset(180, 300));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await press.up();
      await r.settle();
      expect(r.state.resumePosition, target, reason: 'selecionar não rola');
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
      await r.settle();
      expectReleased(r, target);
      await r.close();
    });

    testWidgets('outro goTo e fala fora da vista: o novo', (tester) async {
      final r = await _Rig.open(tester);
      await r.goToLast();
      final other = r.paginator.positionOf(2);
      await r.goTo(other);
      expect(r.state.resumePosition, other);
      expect(r.state.position, other);
      await r.goToLast();
      final spoken = r.paginator.positionOf(1);
      unawaited(
        r.c.showSpoken(
          spoken,
          DocumentPosition(spoken.spineIndex, spoken.node, spoken.offset + 9),
        ),
      );
      await r.settle();
      expect(r.state.resumePosition, spoken);
      expect(r.h.settles.last.origin, PageChangeOrigin.speech);
      await r.close();
    });
  });

  testWidgets('sem salto: perto do fim, mudar a altura da tela não muda o '
      'lugar salvo', (tester) async {
    final r = await _Rig.open(tester);
    r.scroll.jumpTo(r.scroll.maxScrollExtent - 20);
    await r.settle();
    final read = r.state.resumePosition!;
    expect(r.state.position, read, reason: 'o cenário: rolado pelo leitor');
    // Os quadros entre a mudança e a repaginação também contam.
    for (final height in [_tall, _short]) {
      final seen = r.h.states.length;
      await r.resize(height);
      expect(r.state.resumePosition, read, reason: '$height px');
      expect({for (final s in r.h.states.skip(seen)) s.resumePosition}, {read});
    }
    expect(r.h.settles, hasLength(1));
    await r.close();
  });

  group('um PageChanged por salto', () {
    /// Os `PageChanged` de [action], conferidos com o estado assentado.
    Future<List<PageChanged>> during(
      _Rig r,
      Future<void> Function() action,
    ) async {
      final before = r.h.pageChanges.length;
      await action();
      return r.h.pageChanges.sublist(before);
    }

    void expectOne(
      _Rig r,
      List<PageChanged> changes, {
      PageChangeOrigin origin = PageChangeOrigin.program,
    }) {
      expect(changes, hasLength(1));
      expect(changes.single.origin, origin);
      expect(changes.single.position, r.state.position);
      expect(changes.single.page, r.state.page);
    }

    testWidgets('goTo no fim do livro, e de novo: um, com o topo visível', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.last;
      expectOne(r, await during(r, () => r.goTo(target)));
      expect(r.state.position! < target, isTrue, reason: 'o cenário');
      expect(await during(r, () => r.goTo(target)), isEmpty);
      expect(r.state.resumePosition, target);
      expect(r.h.settles, hasLength(1));
      await r.close();
    });

    testWidgets('no quadro da troca, position e page já são as do pouso', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.last;
      final seen = r.h.states.length;
      await r.goTo(target);
      final landed = [
        for (final s in r.h.states.skip(seen))
          if (s.resumePosition == target) (s.position, s.page),
      ];
      expect(landed.toSet(), {(r.state.position, r.state.page)});
      await r.close();
    });

    testWidgets('goTo entre dois trechos da mesma tela no fim: nenhum, e '
        'assenta no novo', (tester) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final near = DocumentPosition(
        target.spineIndex,
        target.node,
        target.offset + 60,
      );
      expect(await during(r, () => r.goTo(near)), isEmpty);
      expect(r.state.resumePosition, near);
      expect(r.h.settles, hasLength(2));
      expect(r.h.settles.last.position, near);
      // A fala no mesmo lugar não assenta: sairia um evento por frase.
      final spoken = DocumentPosition(
        near.spineIndex,
        near.node,
        near.offset + 60,
      );
      await during(r, () async {
        unawaited(r.h.engine.session!.request(spoken, PageChangeOrigin.speech));
        await r.settle();
      });
      expect(r.state.resumePosition, spoken);
      expect(r.h.settles, hasLength(2));
      await r.close();
    });

    testWidgets('next() até o fim e mais duas: um por vista, nenhum depois', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      var turns = 0;
      while (r.scroll.pixels < r.scroll.maxScrollExtent - 0.5) {
        expect(++turns, lessThan(50));
        final page = r.state.page;
        final changes = await during(r, () async {
          unawaited(r.c.next());
          await r.settle();
        });
        if (r.state.page == page) {
          expect(changes, isEmpty);
        } else {
          expectOne(r, changes);
        }
      }
      expect(turns, greaterThan(5), reason: 'o cenário');
      final settles = r.h.settles.length;
      final at = r.state.resumePosition;
      for (var i = 0; i < 2; i++) {
        final changes = await during(r, () async {
          unawaited(r.c.next());
          await r.settle();
        });
        expect(changes, isEmpty);
      }
      expect(r.state.resumePosition, at);
      expect(r.h.settles, hasLength(settles));
      await r.close();
    });

    testWidgets('previous() logo depois do salto: sobe, com um evento', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final pixels = r.scroll.pixels;
      final changes = await during(r, () async {
        unawaited(r.c.previous());
        await r.settle();
      });
      expect(r.scroll.pixels, lessThan(pixels));
      expect(r.state.position! < target, isTrue);
      expectOne(r, changes);
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('abrir no fim do livro: um, com origem restore', (
      tester,
    ) async {
      final probe = await _Rig.open(tester);
      final target = probe.last;
      await probe.close();
      final r = await _Rig.open(tester, at: target);
      expectOne(r, r.h.pageChanges, origin: PageChangeOrigin.restore);
      await r.close();
    });

    testWidgets('mudar a altura no fim do livro: nenhum; arrastar: um', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      r.scroll.jumpTo(r.scroll.maxScrollExtent - 20);
      await r.settle();
      for (final height in [_tall, _short]) {
        expect(await during(r, () => r.resize(height)), isEmpty);
      }
      final changes = await during(r, () => r.drag(700));
      expect(changes, isNotEmpty);
      expect(changes.first.origin, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('com a barra de status e alvos em cada faixa do fim: um, com '
        'o topo visível', (tester) async {
      final r = await _Rig.open(tester);
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 24);
      await r.settle();
      final n = r.paginator.index.length;
      for (var i = 0; i < 3; i++) {
        await r.goTo(r.paginator.positionOf(1));
        final p = r.paginator.positionOf(n - 3 + i);
        final changes = await during(
          r,
          () => r.goTo(DocumentPosition(p.spineIndex, p.node, p.offset + 130)),
        );
        expectOne(r, changes);
      }
      await r.close();
    });

    // A 1ª linha do livro fica à vista abaixo da barra, com a margem de cima:
    // o topo é o alvo, e não a linha que a barra corta.
    for (final (name, target) in [
      ('começo da seção', const DocumentPosition(0, 0, 0)),
      ('1ª letra', null),
    ]) {
      testWidgets('com a barra de status, ao começo do livro ($name): um, já '
          'com o alvo', (tester) async {
        final r = await _Rig.open(tester);
        tester.view.padding = const FakeViewPadding(top: 48, bottom: 24);
        await r.settle();
        final to = target ?? r.paginator.positionOf(0);
        await r.goTo(r.paginator.positionOf(5));
        final seen = r.h.states.length;
        final changes = await during(r, () => r.goTo(to));
        expectOne(r, changes);
        expect(changes.single.position, to);
        expect(
          {
            for (final s in r.h.states.skip(seen))
              if (s.resumePosition == to) s.position,
          },
          {to},
        );
        await r.close();
      });
    }

    testWidgets('sair do alvo no fim do livro para o meio do capítulo: um, e '
        'nenhuma faixa em branco nos dois sentidos', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.last;
      for (final p in [target, r.paginator.positionOf(5), target]) {
        final before = r.h.pageChanges.length;
        var done = false;
        unawaited(r.c.goTo(p).whenComplete(() => done = true));
        for (var i = 0; i < 200 && !done; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(r.blankStrips, isEmpty);
          await r.h.driver.urgentUpTo(1);
        }
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(r.blankStrips, isEmpty);
        }
        await r.settle();
        expectOne(r, r.h.pageChanges.sublist(before));
      }
      await r.close();
    });

    testWidgets('a resposta de um toque longo cai com o salto, e não com um '
        'next() que não sai do lugar', (tester) async {
      final r = await _Rig.open(tester);
      final session = r.h.engine.session!;
      final before = session.debugViewChanges;
      await r.goToLast();
      expect(session.debugViewChanges, before + 1);
      final landings = session.landings;
      unawaited(r.c.next());
      await r.settle();
      final settled = session.debugViewChanges;
      unawaited(r.c.next());
      await r.settle();
      expect(session.debugViewChanges, settled);
      expect(session.landings, greaterThan(landings));
      await r.close();
    });
  });

  group('salto pedido durante um arremesso', () {
    testWidgets('goTo na mesma faixa: pousa no alvo e fica', (tester) async {
      final r = await _Rig.open(tester);
      await r.goTo(r.paginator.positionOf(1));
      await r.fling();
      final at = r.state.position!;
      final target = DocumentPosition(at.spineIndex, at.node, at.offset + 200);
      unawaited(r.c.goTo(target));
      await r.frames(2);
      expect(r.state.position, target);
      final pixels = r.scroll.pixels;
      for (var i = 0; i < 20; i++) {
        await r.frames(1);
        expect(r.scroll.pixels, pixels);
      }
      await r.settle();
      expect(r.state.resumePosition, target);
      expect(r.h.settles.last.position, target);
      await r.close();
    });

    for (final held in [false, true]) {
      testWidgets(
        'showSearchHit à vista: ${held ? 'o dedo arrastando '
                  'continua' : 'a inércia para, e ele fica na tela'}',
        (tester) async {
          final r = await _Rig.open(tester);
          await r.goTo(r.paginator.positionOf(1));
          TestGesture? g;
          if (held) {
            g = await tester.startGesture(const Offset(200, 500));
            await g.moveBy(const Offset(0, -20));
            await g.moveBy(const Offset(0, -20));
            await r.frames(1);
          } else {
            await r.fling();
          }
          final at = r.state.position!;
          final start = DocumentPosition(
            at.spineIndex,
            at.node,
            at.offset + 300,
          );
          expect(
            r.h.engine.session!.isInView(start),
            isTrue,
            reason: 'cenário',
          );
          unawaited(
            r.c.showSearchHit(
              SearchHit(
                start: start,
                end: DocumentPosition(
                  start.spineIndex,
                  start.node,
                  start.offset + 10,
                ),
                spineIndex: start.spineIndex,
                excerpt: 'x',
                matchStart: 0,
                matchEnd: 1,
                chapter: r.c.chapterOf(start)!,
              ),
            ),
          );
          final pixels = r.scroll.pixels;
          if (g != null) {
            await g.moveBy(const Offset(0, -60));
            await r.frames(1);
            expect(r.scroll.pixels, closeTo(pixels + 60, 0.5));
            await tester.pump(const Duration(milliseconds: 300));
            await g.up();
            await r.settle();
          } else {
            await r.settle();
            expect(r.scroll.pixels, pixels);
            expect(r.h.engine.session!.isInView(start), isTrue);
          }
          expect(r.state.resumePosition, r.state.position);
          await r.close();
        },
      );
    }

    // O capítulo 2 ainda sem texto: o pedido espera, e a inércia não o larga.
    for (final (name, jump) in [
      ('goTo', (_Rig r) => r.c.goTo(DocumentPosition(2, 0, 0))),
      (
        'goToTocEntry com fragmento',
        (_Rig r) => r.c.goToTocEntry(
          NavPoint(label: 'x', path: readerChapterPath(2), fragment: 'inicio'),
        ),
      ),
    ]) {
      testWidgets('$name para um capítulo sem texto: chega', (tester) async {
        final r = await _Rig.open(tester, urgentOnly: true);
        expect(r.paginator.index.pageCountOf(2), 0, reason: 'o cenário');
        await r.fling();
        var done = false;
        unawaited(jump(r).whenComplete(() => done = true));
        for (var i = 0; i < 400 && !done; i++) {
          await r.frames(1);
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        expect(done, isTrue);
        await r.frames(5);
        expect(r.state.position!.spineIndex, 2);
        expect(r.state.position!.offset, 0);
        expect(r.state.resumePosition, r.state.position);
        final top = r.h.engine.session!.viewGeometry
            .firstWhere((e) => e.$1.spine == 2)
            .$2;
        expect(top.top, closeTo(0, 0.5));
        await r.close();
      });
    }

    testWidgets('next(): a faixa seguinte no topo, e fica', (tester) async {
      final r = await _Rig.open(tester);
      await r.goTo(r.paginator.positionOf(1));
      await r.fling();
      final from = r.h.globalPage!;
      unawaited(r.c.next());
      await r.settle();
      expect(r.h.globalPage, from + 1);
      expect(r.state.resumePosition, r.paginator.positionOf(from + 1));
      await r.close();
    });

    testWidgets('na borda, next() só para: o lugar salvo é o de agora', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await r.goTo(r.paginator.positionOf(2));
      await tester.flingFrom(const Offset(200, 200), const Offset(0, 200), 900);
      await r.frames(4);
      expect(r.scroll.isScrollingNotifier.value, isTrue, reason: 'o cenário');
      while (r.h.globalPage! > 0 && r.scroll.isScrollingNotifier.value) {
        await r.frames(1);
      }
      if (!r.scroll.isScrollingNotifier.value) {
        await tester.flingFrom(
          const Offset(200, 200),
          const Offset(0, 100),
          900,
        );
        await r.frames(2);
      }
      unawaited(r.c.previous());
      await r.settle();
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('esticado antes do começo (iOS): previous() volta à borda', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await tester.flingFrom(
        const Offset(200, 200),
        const Offset(0, 200),
        3000,
      );
      await r.frames(3);
      expect(r.scroll.outOfRange, isTrue, reason: 'o cenário');
      unawaited(r.c.previous());
      await r.settle();
      expect(r.scroll.pixels, 0);
      await r.close();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('arraste e salto no mesmo quadro: vale o salto', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, 20));
      await g.moveBy(const Offset(0, 40));
      await r.frames(1);
      expect(r.state.resumePosition, r.state.position, reason: 'o cenário');
      await g.moveBy(const Offset(0, 5));
      unawaited(r.c.goTo(target));
      await r.frames(3);
      await g.up();
      await r.settle();
      expect(r.scroll.pixels, closeTo(r.scroll.maxScrollExtent, 0.5));
      expect(r.state.resumePosition, target);
      await r.close();
    });

    testWidgets('goToTocEntry enquanto o worker procura o fragmento: a inércia '
        'não o larga', (tester) async {
      final hold = Completer<void>();
      final r = await _Rig.open(
        tester,
        wrap: (inner) => _SlowIds(inner, hold.future),
      );
      await r.fling();
      unawaited(
        r.c.goToTocEntry(
          NavPoint(label: 'x', path: readerChapterPath(2), fragment: 'inicio'),
        ),
      );
      await r.frames(10);
      expect(r.state.position!.spineIndex, 0, reason: 'ainda procura');
      hold.complete();
      await r.settle();
      expect(r.state.position!.spineIndex, 2);
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('o dedo na tela vence', (tester) async {
      final r = await _Rig.open(tester);
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, -20));
      await g.moveBy(const Offset(0, -20));
      await r.frames(1);
      final target = r.paginator.positionOf(2);
      unawaited(r.c.goTo(target));
      await r.frames(5);
      expect(r.state.resumePosition, target, reason: 'o salto pousou');
      await g.moveBy(const Offset(0, -60));
      await r.frames(2);
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      await r.settle();
      expect(r.state.position! > target, isTrue);
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('arremesso depois do pedido: o pedido cai', (tester) async {
      final r = await _Rig.open(tester, urgentOnly: true);
      unawaited(r.c.goTo(DocumentPosition(2, 0, 0)));
      await tester.flingFrom(
        const Offset(200, 500),
        const Offset(0, -200),
        3000,
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await r.settle();
      expect(r.state.position!.spineIndex, lessThan(2));
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('a fala fora da vista não para a inércia', (tester) async {
      final r = await _Rig.open(tester);
      await r.fling();
      final p = r.paginator.positionOf(6);
      unawaited(
        r.c.showSpoken(p, DocumentPosition(p.spineIndex, p.node, p.offset + 9)),
      );
      expect(r.scroll.isScrollingNotifier.value, isTrue);
      await r.settle();
      await r.close();
    });
  });

  group('alinhamento', () {
    for (final (top, bottom) in [(0.0, 0.0), (48.0, 24.0)]) {
      testWidgets('a linha na altura pedida, com recuos $top e $bottom', (
        tester,
      ) async {
        final r = await _Rig.open(tester);
        tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
        await r.settle();
        final near = r.inside(2);
        final far = r.inside(r.paginator.index.firstPageOfChapter(1) + 2);
        for (final a in [0.0, 1 / 3, 0.5, 1.0]) {
          for (final target in [near, far]) {
            final before = r.h.pageChanges.length;
            await r.aim(target, a);
            final reason = '$target a $a';
            r.expectAt(target, a, top: top, bottom: bottom, reason: reason);
            expect(r.state.resumePosition, target, reason: reason);
            final changes = r.h.pageChanges.sublist(before);
            expect(changes, hasLength(1), reason: reason);
            expect(changes.single.position, r.state.position, reason: reason);
            expect(changes.single.page, r.state.page, reason: reason);
            expect(
              r.state.position! < target,
              a > 0,
              reason: 'position é o topo da tela: $reason',
            );
          }
        }
        await r.close();
      });
    }

    testWidgets('o mesmo alvo com 0 e depois 1/2 rola de novo; e de volta', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.inside(2);
      for (final a in [0.0, 0.5, 0.0, 1.0]) {
        await r.aim(target, a);
        r.expectAt(target, a, reason: 'a $a');
      }
      await r.close();
    });

    // Só faixas do mesmo capítulo: um capítulo vizinho ainda sem layout não
    // segura o salto e mostra o esqueleto até chegar.
    testWidgets('na mesma faixa, logo após abrir: nenhum quadro em branco', (
      tester,
    ) async {
      final probe = await _Rig.open(tester);
      final starts = [
        for (final i in [1, 5]) probe.paginator.positionOf(i),
      ];
      await probe.close();
      for (final a in [0.0, 1 / 3, 0.5, 1.0]) {
        for (final (start, ahead) in [
          for (final s in starts) ...[(s, 100), (s, 500), (s, 1000)],
        ]) {
          final r = await _Rig.open(
            tester,
            at: start,
            urgentOnly: true,
            openFrames: 0,
          );
          final reason = '$ahead caracteres adiante de $start, a $a';
          expect(r.blankStrips, isEmpty, reason: 'o cenário: $reason');
          final target = DocumentPosition(
            start.spineIndex,
            start.node,
            start.offset + ahead,
          );
          var done = false;
          unawaited(
            r.c.goTo(target, alignment: a).whenComplete(() => done = true),
          );
          var after = 0;
          for (var i = 0; i < 400 && after < 5; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(r.blankStrips, isEmpty, reason: 'quadro $i: $reason');
            if (done) after++;
            await r.h.driver.urgentUpTo(1);
          }
          expect(done, isTrue, reason: reason);
          r.expectAt(target, a, reason: reason);
          await r.close();
        }
      }
    });

    testWidgets('começo da faixa, sem linha antes dele: a 1ª linha a 1/3', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.paginator.positionOf(2);
      await r.aim(target, 1 / 3);
      r.expectAt(target, 1 / 3);
      await r.close();
    });

    testWidgets('fora de 0 a 1 vale a borda, e NaN, o topo', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.inside(2);
      for (final (given, used) in [
        (1 / 3, 1 / 3),
        (double.nan, 0.0),
        (7.0, 1.0),
        (-3.0, 0.0),
      ]) {
        await r.aim(target, given);
        r.expectAt(target, used, reason: '$given');
      }
      await r.close();
    });

    testWidgets('2ª linha do capítulo com 1: o começo dele no topo', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final start = r.paginator.positionOf(
        r.paginator.index.firstPageOfChapter(1),
      );
      await r.aim(const DocumentPosition(1, 0, 0), 0);
      final pixels = r.scroll.pixels;
      final second = DocumentPosition(
        start.spineIndex,
        start.node,
        start.offset + 60,
      );
      await r.aim(r.inside(1), 0);
      await r.aim(second, 1);
      expect(r.scroll.pixels, closeTo(pixels, 0.5));
      expect(r.state.position!.spineIndex, 1, reason: 'nada do anterior');
      expect(r.state.resumePosition, second);
      await r.close();
    });

    testWidgets('fim do livro com 0: a rolagem no fim, o alvo mais baixo', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = await r.goToLast();
      final low = r.c
          .rectsFor(
            target,
            DocumentPosition(target.spineIndex, target.node, target.offset + 1),
          )
          .first
          .top;
      expect(low, greaterThan(100));
      // Com 1, a altura pedida cabe: a rolagem sobe do fim.
      await r.aim(target, 1);
      r.expectAt(target, 1);
      await r.close();
    });

    testWidgets('imagem mais alta que a área, com 1/2: o topo dela no topo', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        body: (_) =>
            '<p>${wordsForLines(40)}</p>'
            '<div><img src="m.png" alt="m"/></div>'
            '<p>${wordsForLines(60)}</p>',
        extra: {'OEBPS/m.png': pngHeader(400, 1600)},
      );
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 24);
      await r.settle();
      // A posição da imagem: a primeira cuja faixa a mostra no topo.
      final page = [
        for (var i = 0; i < r.paginator.index.length; i++)
          if (r.paginator.positionOf(i).spineIndex == 1)
            ...?r.paginator.pageIfReady(i)?.items.whereType<ImageItem>(),
      ];
      expect(page, isNotEmpty, reason: 'o cenário');
      final target = DocumentPosition(1, page.first.node, 0);
      await r.aim(target, 0);
      final pixels = r.scroll.pixels;
      await r.aim(r.inside(0), 0);
      await r.aim(target, 0.5);
      expect(r.scroll.pixels, closeTo(pixels, 0.5));
      await r.close();
    });

    // O alvo é o lugar já salvo: nada muda no estado publicado, e a tela tem de
    // andar mesmo assim.
    testWidgets('goTo para o que já está cortado no topo: na altura pedida', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        body: (_) =>
            '<p>${wordsForLines(30)}</p>'
            '<img style="display:block" src="m.png" alt="m"/>'
            '<p>${wordsForLines(100)}</p>',
        extra: {'OEBPS/m.png': pngHeader(384, 400)},
      );
      final index = r.paginator.index;
      final (strip, image) = [
        for (var i = 0; i < index.pageCountOf(0); i++)
          for (final item
              in r.paginator.pageIfReady(i)!.items.whereType<ImageItem>())
            (i, item),
      ].single;
      final top = strip * _short + image.rect.top;
      final target = DocumentPosition(0, image.node, 0);
      for (final a in [0.0, 0.25, 0.5, 1.0]) {
        r.scroll.jumpTo(top + 200);
        await r.settle();
        expect(r.state.resumePosition!.node, target.node, reason: 'o cenário');
        await r.aim(target, a);
        expect(
          r.scroll.pixels,
          closeTo(top - a * (_short - image.rect.height), 0.5),
          reason: 'imagem a $a',
        );
        expect(r.state.resumePosition!.node, target.node);
      }
      await r.close();
    });

    testWidgets('goTo para a linha do topo, inteira ou cortada: na altura '
        'pedida', (tester) async {
      final r = await _Rig.open(tester);
      // Longe das bordas da faixa: a 1/3 e a 1/2, o topo fica na mesma.
      await r.aim(r.inside(2, 1000), 0);
      final line = r.scroll.pixels;
      for (final cut in [0.0, 12.0]) {
        for (final a in [0.0, 1 / 3, 0.5, 1.0]) {
          r.scroll.jumpTo(line + 300);
          await r.settle();
          r.scroll.jumpTo(line + cut);
          await r.settle();
          final top = r.state.resumePosition!;
          final settles = r.h.settles.length;
          await r.aim(top, a);
          r.expectAt(top, a, reason: 'cortada em $cut, a $a');
          expect(r.state.resumePosition, top);
          expect(r.h.settles, hasLength(settles), reason: 'o mesmo lugar');
        }
      }
      await r.close();
    });

    testWidgets('goTo no quadro da rolagem que já pôs a linha na altura '
        'pedida: vale o goTo', (tester) async {
      final r = await _Rig.open(tester);
      await r.aim(r.inside(2, 1000), 0.5);
      final half = r.scroll.pixels;
      await r.aim(r.inside(2, 1000), 0);
      final target = r.state.resumePosition!;
      r.scroll.jumpTo(half);
      unawaited(r.c.goTo(target, alignment: 0.5));
      await r.settle();
      expect(r.scroll.pixels, closeTo(half, 0.5));
      expect(r.state.resumePosition, target);
      r.c.layout = _layout(side: 44);
      await r.settle();
      r.expectAt(target, 0.5, reason: 'depois da troca de margem');
      await r.close();
    });

    testWidgets('showSearchHit: à vista não rola; fora, a 1/3, também um '
        'trecho de 20 linhas', (tester) async {
      final r = await _Rig.open(tester);
      await r.aim(r.inside(2), 0);
      final pixels = r.scroll.pixels;
      final landed = r.state;
      final seen = r.inside(2, 400);
      expect(r.h.engine.session!.isInView(seen), isTrue, reason: 'o cenário');
      await r.c.showSearchHit(r.hit(seen), alignment: 1 / 3);
      await r.settle();
      expect(r.scroll.pixels, pixels);
      expect(r.state.resumePosition, landed.resumePosition);

      for (final (global, length) in [(5, 10), (9, 1000)]) {
        final away = r.inside(global);
        unawaited(r.c.showSearchHit(r.hit(away, length), alignment: 1 / 3));
        await r.settle();
        r.expectAt(away, 1 / 3, reason: '$length caracteres');
      }
      // Sem o parâmetro, no topo.
      final other = r.inside(3);
      unawaited(r.c.showSearchHit(r.hit(other)));
      await r.settle();
      r.expectAt(other, 0);
      await r.close();
    });

    testWidgets('sumário e fala fora da vista: no topo, também depois de um '
        'salto alinhado', (tester) async {
      final r = await _Rig.open(tester);
      await r.aim(r.inside(2), 1 / 3);
      final spoken = r.inside(5);
      unawaited(
        r.c.showSpoken(
          spoken,
          DocumentPosition(spoken.spineIndex, spoken.node, spoken.offset + 9),
        ),
      );
      await r.settle();
      r.expectAt(spoken, 0, reason: 'fala');
      await r.aim(r.inside(2), 1 / 3);
      unawaited(
        r.c.goToTocEntry(NavPoint(label: 'x', path: readerChapterPath(1))),
      );
      await r.settle();
      expect(r.state.position!.spineIndex, 1);
      expect(r.state.resumePosition, r.state.position);
      await r.close();
    });

    testWidgets('letra, margem, altura e modo, ida e volta: a mesma altura na '
        'tela e o mesmo lugar salvo', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.inside(6);
      await r.aim(target, 1 / 3);
      void check(String reason, {double height = _short}) {
        r.expectAt(target, 1 / 3, height: height, reason: reason);
        expect(r.state.resumePosition, target, reason: reason);
      }

      check('salto');
      for (final scale in [1.3, 1.0]) {
        r.c.preferences = ReaderPreferences(fontSize: Preference(scale));
        await r.settle();
        check('letra $scale');
      }
      for (final side in [44.0, 8.0]) {
        r.c.layout = _layout(side: side);
        await r.settle();
        check('margem $side');
      }
      for (final height in [_tall, _short]) {
        await r.resize(height);
        check('altura $height', height: height);
      }
      r.c.layout = _layout(mode: ReadingMode.singlePage);
      await r.settle();
      r.c.layout = _layout();
      await r.settle();
      check('páginas e de volta');
      expect(r.h.settles.last.position, target);
      await r.close();
    });

    testWidgets('giro que troca o recuo de 48 para 0: a 1/3 da área nova', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      tester.view.padding = const FakeViewPadding(top: 48);
      await r.settle();
      final target = r.inside(6);
      await r.aim(target, 1 / 3);
      r.expectAt(target, 1 / 3, top: 48);
      tester.view.padding = FakeViewPadding.zero;
      await r.resize(500);
      r.expectAt(target, 1 / 3, height: 500, reason: 'deitado');
      tester.view.padding = const FakeViewPadding(top: 48);
      await r.resize(_short);
      r.expectAt(target, 1 / 3, top: 48, reason: 'de volta');
      expect(r.state.resumePosition, target);
      await r.close();
    });

    testWidgets('letra trocada antes do pouso: a 1/3, na letra nova', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.inside(r.paginator.index.firstPageOfChapter(2) + 2);
      unawaited(r.c.goTo(target, alignment: 1 / 3));
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      expect(r.state.resumePosition, isNot(target), reason: 'o cenário');
      await r.settle();
      r.expectAt(target, 1 / 3);
      expect(r.state.resumePosition, target);
      await r.close();
    });

    testWidgets('em páginas: a mesma página que sem alinhamento; na rolagem, '
        'a 1/3', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.inside(6);
      r.c.layout = _layout(mode: ReadingMode.singlePage);
      await r.settle();
      await r.aim(target, 0);
      final page = r.state.page;
      await r.aim(r.inside(2), 0);
      await r.aim(target, 1 / 3);
      expect(r.state.page, page);
      expect(r.state.resumePosition, target);
      r.c.layout = _layout();
      await r.settle();
      r.expectAt(target, 1 / 3);
      await r.close();
    });

    testWidgets('next() e previous() depois do salto: uma vista a partir da '
        'faixa do topo', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.inside(5, 3);
      for (final (name, turn, page) in [
        ('next', r.c.next, 5),
        ('previous', r.c.previous, 3),
      ]) {
        await r.aim(target, 0.5);
        final top = r.h.currentPage!;
        expect((top.spine, top.local), (1, 0), reason: 'o cenário');
        final before = r.h.pageChanges.length;
        unawaited(turn());
        await r.settle();
        final start = r.paginator.positionOf(page);
        expect(r.state.position, start, reason: name);
        expect(r.state.resumePosition, start, reason: name);
        expect(r.h.pageChanges, hasLength(before + 1), reason: name);
        r.expectAt(start, 0, reason: name);
      }
      // A virada desfeita, sem o alinhamento de antes.
      await r.aim(target, 0.5);
      unawaited(r.c.next());
      unawaited(r.c.previous());
      await r.settle();
      expect(r.h.engine.session!.alignment, 0);
      await r.close();
    });

    testWidgets('rolar 40 px solta o alinhamento: a linha do topo fica no '
        'topo na letra nova', (tester) async {
      final r = await _Rig.open(tester);
      await r.aim(r.inside(5), 1 / 3);
      await r.drag(-40);
      final read = r.state.resumePosition!;
      expect(read, r.state.position);
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      await r.settle();
      expect(r.state.resumePosition, read);
      r.expectAt(read, 0);
      await r.close();
    });

    testWidgets('roda que leva a linha do alvo ao topo durante a troca de '
        'letra: ela fica no topo', (tester) async {
      final r = await _Rig.open(tester);
      final target = r.inside(6);
      await r.aim(target, 1 / 3);
      final line = r.c
          .rectsFor(
            target,
            DocumentPosition(target.spineIndex, target.node, target.offset + 1),
          )
          .first;
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.3));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: const Offset(200, 300),
          scrollDelta: Offset(0, line.top),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        r.h.currentPage!.generation,
        lessThan(r.h.engine.session!.generation),
        reason: 'o cenário: as faixas antigas ainda na tela',
      );
      r.expectAt(target, 0, reason: 'o cenário: a roda');
      await r.settle();
      r.expectAt(target, 0);
      await r.close();
    });

    testWidgets('reabrir com at: resumePosition: o alvo no topo', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final target = r.inside(5);
      await r.aim(target, 1 / 3);
      final saved = r.state.resumePosition!;
      expect(saved, target);
      await r.close();
      final again = await _Rig.open(tester, at: saved);
      again.expectAt(target, 0);
      await again.close();
    });
  });
}
