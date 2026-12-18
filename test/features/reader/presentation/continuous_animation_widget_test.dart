// #53: o leitor de produção (worker em isolate e `SchedulerFrameDriver`)
// com uma animação contínua ao lado (`AnimationController..repeat()`, como
// um spinner). Há sempre quadro pedido e o ocioso do agendador cede a vez a
// ele, por desenho: nada que dependa do ocioso anda. A vizinha do modo
// Páginas só era montada no ocioso, e o arrasto não virava. A troca de tema
// também: a barreira da `PageStore` esperava as vizinhas montadas no ocioso.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf;
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
import 'package:galley/src/features/reader/presentation/reader_engine.dart'
    show ReaderEngine;
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/reader_fixture.dart';
import '../../../support/spin_guard.dart';

String _body(int c) => [
  for (var i = 0; i < 120; i++)
    '<p id="p$i">Cap $c, parágrafo $i. ${'palavra ' * 40}</p>',
].join();

/// Um spinner: pede quadro em todo quadro, para sempre.
class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    width: 4,
    height: 4,
    child: RotationTransition(turns: _turns, child: const SizedBox.expand()),
  );
}

Future<GalleyController> _open(
  WidgetTester tester, {
  bool spin = true,
  ReadingMode mode = ReadingMode.singlePage,
  double width = 400,
  DocumentPosition? at,
}) async {
  tester.view
    ..physicalSize = Size(width, 700)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final book = (await tester.runAsync(
    () => readerBook(chapters: 3, body: _body),
  ))!;
  addTearDown(() => tester.runAsync(book.close));
  final controller = GalleyController()..layout = GalleyLayout(mode: mode);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned.fill(
            child: GalleyReader(
              controller: controller,
              edgeTaps: const EdgeTapZones(),
            ),
          ),
          if (spin) const _Spinner(),
        ],
      ),
    ),
  );
  unawaited(controller.open(book, at: at));
  await _frames(tester, 500, () => controller.value.status is ReaderReady);
  expect(controller.value.status, isA<ReaderReady>());
  return controller;
}

/// O worker anda no tempo real; os quadros, no falso.
Future<void> _frames(
  WidgetTester tester,
  int n, [
  bool Function()? done,
]) async {
  for (var i = 0; i < n && !(done?.call() ?? false); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _close(WidgetTester tester, GalleyController c) async {
  await tester.pumpWidget(const SizedBox.shrink());
  c.dispose();
  await tester.pump(const Duration(seconds: 1));
}

/// Controle: a animação vale (quadro sempre pedido).
void _expectSpinning(WidgetTester tester) {
  expect(tester.binding.hasScheduledFrame, isTrue);
  expect(tester.binding.transientCallbackCount, greaterThan(0));
}

/// As vizinhas montadas (fora da vista) têm snapshot e `Picture` gravado.
bool Function() _neighborsReady(ReaderEngine e) {
  List<PageKey> nb() => [...e.session!.mountedPages]
    ..removeWhere(
      (k) =>
          k == e.session!.currentView.left || k == e.session!.currentView.right,
    );
  return () =>
      nb().isNotEmpty &&
      nb().every(
        (k) => e.pages!.snapshotOf(k) != null && e.pictures!.debugContains(k),
      );
}

const ReaderTheme _dark = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFFFFFFF,
  link: 0xFF8888FF,
);

const ReaderTheme _light = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF000000,
  link: 0xFF0000FF,
);

/// Teto de quadros para a vista na tela mostrar o tema novo.
const int _kThemeFrames = 60;

/// Quatro trocas de tema (escuro ↔ claro), no meio de um capítulo (com
/// vizinhas dos dois lados): a vista na tela mostra a geração de cor nova
/// em até [_kThemeFrames] quadros, a cada troca, e nunca metade dela.
Future<void> _switchThemes(
  WidgetTester tester, {
  required bool spin,
  required ReadingMode mode,
}) async {
  final c = await _open(
    tester,
    spin: spin,
    mode: mode,
    width: mode == ReadingMode.spread ? 900 : 400,
    at: const DocumentPosition(1, 20, 0),
  );
  await _frames(tester, 60);
  if (spin) _expectSpinning(tester);
  final engine = readerEngineOf(c);
  final store = engine.pages!;
  final session = engine.session!;
  final view = session.currentView;
  final shown = [view.left, view.right].whereType<PageKey>().toList();
  expect(shown, hasLength(mode == ReadingMode.spread ? 2 : 1));
  bool fresh(int generation) =>
      store.colorGeneration > generation &&
      [
        session.currentView.left,
        session.currentView.right,
      ].whereType<PageKey>().every(
        (k) => store.snapshotOf(k)?.colorGeneration == store.colorGeneration,
      );
  for (var t = 0; t < 4; t++) {
    final generation = store.colorGeneration;
    c.preferences = ReaderPreferences(
      theme: Preference(t.isEven ? _dark : _light),
    );
    var frames = 0;
    for (; frames < _kThemeFrames && !fresh(generation); frames++) {
      await _frames(tester, 1);
      // Atômica: nenhum quadro com metade da vista no tema novo.
      final gens = {
        for (final k in [
          session.currentView.left,
          session.currentView.right,
        ].whereType<PageKey>())
          store.snapshotOf(k)?.colorGeneration,
      };
      expect(gens, hasLength(1), reason: 'troca $t, quadro $frames');
    }
    expect(
      fresh(generation),
      isTrue,
      reason:
          'troca $t: a vista não mostrou o tema novo em $_kThemeFrames '
          'quadros',
    );
  }
  if (spin) _expectSpinning(tester);
  await _close(tester, c);
}

void main() {
  for (final spin in [false, true]) {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      testWidgets(
        'troca de tema aparece em até $_kThemeFrames quadros '
        '(${spin ? 'com' : 'sem'} animação contínua, ${mode.name})',
        (tester) => _switchThemes(tester, spin: spin, mode: mode),
      );
    }
  }

  for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
    testWidgets('animação contínua (${mode.name}): vizinhas com snapshot e '
        'Picture em ≤ 30 quadros depois da página pronta, sem gesto', (
      tester,
    ) async {
      final c = await _open(
        tester,
        mode: mode,
        width: mode == ReadingMode.spread ? 900 : 400,
        at: const DocumentPosition(1, 20, 0),
      );
      final ready = _neighborsReady(readerEngineOf(c));
      await _frames(tester, 30, ready);
      expect(ready(), isTrue);
      _expectSpinning(tester);
      await _close(tester, c);
    });
  }

  testWidgets('animação contínua: virada por toque logo depois não grava nem '
      'mostra vizinha sem snapshot', (tester) async {
    final c = await _open(tester, at: const DocumentPosition(1, 20, 0));
    final e = readerEngineOf(c);
    final ready = _neighborsReady(e);
    await _frames(tester, 30, ready);
    expect(ready(), isTrue);
    _expectSpinning(tester);
    // O arrasto acharia a vizinha pronta: nada a puxar como urgente.
    final lanes = e.pages!.debugLanes;
    expect(e.session!.urgeNeighbor(forward: true), isTrue);
    expect(e.pages!.debugLanes, lanes);
    final rec = e.pictures!.recordCount;
    final next = e.session!.currentPage!.local + 1;
    await tester.tapAt(const Offset(380, 350));
    await tester.pump();
    expect(e.session!.currentPage!.local, next);
    expect(e.pictures!.recordCount, rec, reason: 'a página nova já gravada');
    expect(e.pages!.snapshotOf(e.session!.currentPage!), isNotNull);
    await _close(tester, c);
  });

  // C8 do pré-voo, por analogia: cada vizinha pronta avisa a vista (um
  // quadro legítimo por mudança de snapshot); o que se proíbe é quadro
  // pedido para adiantar o trabalho dela. A paginação (urgente, do
  // agendador) e a montagem da vista na tela ficam fora da janela medida.
  testWidgets('sem animação: o trabalho das vizinhas não pede '
      'quadro', (tester) async {
    final c = await _open(tester, spin: false);
    final e = readerEngineOf(c);
    final store = e.pages!;
    var done = false;
    unawaited(
      c.goTo(const DocumentPosition(1, 20, 0)).whenComplete(() => done = true),
    );
    final ready = _neighborsReady(e);
    List<PageKey> neighbors() =>
        [...e.session!.mountedPages]..remove(e.session!.currentPage);
    // Vista na tela pronta e alvo pronto (nada urgente do agendador): o que
    // falta das vizinhas é da loja.
    bool settled() =>
        done &&
        e.scheduler!.targetReady &&
        store.snapshotOf(e.session!.currentPage!) != null &&
        neighbors().isNotEmpty;
    var pending = 0;
    var changes = 0;
    var frames = 0;
    final sub = store.changes.listen((_) {
      if (settled()) changes++;
    });
    addTearDown(sub.cancel);
    for (var i = 0; i < 400 && !(done && ready()); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      // C1: anda o relógio falso (o `Timer` do driver) sem pedir quadro.
      await tester.binding.delayed(const Duration(milliseconds: 5));
      if (settled() && neighbors().any((k) => store.snapshotOf(k) == null)) {
        pending++;
      }
      if (tester.binding.hasScheduledFrame) {
        if (settled()) frames++;
        await tester.pump();
      }
    }
    // Controle positivo: as vizinhas ficaram prontas (snapshot e `Picture`)
    // dentro da janela medida.
    expect(ready(), isTrue);
    expect(pending, greaterThan(0), reason: 'janela sem vizinha por montar');
    expect(changes, greaterThan(0));
    expect(
      frames,
      lessThanOrEqualTo(changes),
      reason: 'quadro além dos avisos das vizinhas',
    );
    await _close(tester, c);
  });

  testWidgets('animação contínua: troca de tema sem impasse nem quadro de '
      'página em branco', (tester) async {
    final c = await _open(tester, at: const DocumentPosition(1, 20, 0));
    final e = readerEngineOf(c);
    await _frames(tester, 30, _neighborsReady(e));
    final store = e.pages!;
    final session = e.session!;
    for (var t = 0; t < 4; t++) {
      final generation = store.colorGeneration;
      c.preferences = ReaderPreferences(
        theme: Preference(t.isEven ? _dark : _light),
      );
      var frames = 0;
      for (
        ;
        frames < _kThemeFrames &&
            (store.colorGeneration == generation ||
                store.snapshotOf(session.currentPage!)?.colorGeneration !=
                    store.colorGeneration);
        frames++
      ) {
        await _frames(tester, 1);
        expect(
          store.snapshotOf(session.currentPage!),
          isNotNull,
          reason: 'troca $t, quadro $frames',
        );
      }
      expect(
        store.snapshotOf(session.currentPage!)?.colorGeneration,
        store.colorGeneration,
        reason: 'troca $t',
      );
    }
    _expectSpinning(tester);
    await _close(tester, c);
  });

  testWidgets('animação contínua: o arrasto em Páginas vira (#53)', (
    tester,
  ) async {
    final spin = SpinGuard();
    final c = await _open(tester);
    await _frames(tester, 60);
    _expectSpinning(tester);
    final before = c.value.page!;
    await tester.timedDrag(
      find.byType(GalleyReader),
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await _frames(tester, 600, () => c.value.page == before + 1);
    expect(c.value.page, before + 1);
    expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
    await _close(tester, c);
  });

  testWidgets('animação contínua: o toque na borda vira (#53)', (tester) async {
    final c = await _open(tester);
    await _frames(tester, 60);
    _expectSpinning(tester);
    final before = c.value.page!;
    await tester.tapAt(const Offset(380, 350));
    await _frames(tester, 60, () => c.value.page == before + 1);
    expect(c.value.page, before + 1);
    await _close(tester, c);
  });

  testWidgets('animação contínua: a virada por acessibilidade vira (#53)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final c = await _open(tester);
    await _frames(tester, 60);
    _expectSpinning(tester);
    final before = c.value.page!;
    final view = tester.getSemantics(find.byType(GalleyPagedView));
    view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
    await _frames(tester, 60, () => c.value.page == before + 1);
    expect(c.value.page, before + 1);
    await _close(tester, c);
    handle.dispose();
  });

  testWidgets('animação contínua: na fronteira de capítulo, o 1º arrasto '
      'cruza (#53)', (tester) async {
    final c = await _open(tester);
    var done = false;
    unawaited(c.goToSpine(1).whenComplete(() => done = true));
    await _frames(tester, 600, () => done);
    done = false;
    unawaited(c.previous().whenComplete(() => done = true));
    await _frames(tester, 600, () => done);
    expect(c.value.chapter?.spineIndex, 0, reason: 'última página do cap. 0');
    _expectSpinning(tester);
    final before = c.value.page!;
    await tester.timedDrag(
      find.byType(GalleyReader),
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await _frames(tester, 600, () => c.value.page == before + 1);
    expect(c.value.page, before + 1);
    expect(c.value.chapter?.spineIndex, 1);
    await _close(tester, c);
  });

  // Guarda do livelock: a página pedida em voo não é descartada por foco
  // novo; nas viradas seguidas, a final ainda chega à tela.
  testWidgets('guarda do livelock, animação contínua: três viradas seguidas no paginado, a página '
      'final com snapshot em ≤ 10 quadros', (tester) async {
    final c = await _open(tester);
    final engine = readerEngineOf(c);
    for (var i = 0; i < 3; i++) {
      unawaited(c.next());
      await _frames(tester, 1);
    }
    // A página 0 já tem snapshot: espera a final (3), não só um snapshot.
    bool landed() {
      final current = engine.session!.currentPage!;
      return current.local == 3 && engine.pages!.snapshotOf(current) != null;
    }

    await _frames(tester, 10, landed);
    expect(engine.pages!.snapshotOf(engine.session!.currentPage!), isNotNull);
    expect(engine.session!.currentPage!.local, 3);
    _expectSpinning(tester);
    await _close(tester, c);
  });

  testWidgets('sem animação: o arrasto vira (controle)', (tester) async {
    final c = await _open(tester, spin: false);
    await _frames(tester, 60);
    final before = c.value.page!;
    await tester.timedDrag(
      find.byType(GalleyReader),
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await _frames(tester, 600, () => c.value.page == before + 1);
    expect(c.value.page, before + 1);
    await _close(tester, c);
  });

  testWidgets('animação contínua: saltos na rolagem pousam no capítulo do '
      'alvo (#53)', (tester) async {
    final c = await _open(tester, mode: ReadingMode.scroll);
    await _frames(tester, 30);
    _expectSpinning(tester);
    RenderGalleyScrollSliver sliver() =>
        tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;
    for (final target in [
      DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      DocumentPosition(2, 0, 0, href: readerChapterPath(2)),
      DocumentPosition(0, 0, 0, href: readerChapterPath(0)),
      DocumentPosition(2, 60, 0, href: readerChapterPath(2)),
    ]) {
      var done = false;
      final settled = c.events
          .where((e) => e is PositionSettled)
          .first
          .timeout(const Duration(days: 1));
      var landed = false;
      unawaited(settled.then((_) => landed = true, onError: (_) {}));
      unawaited(c.goTo(target).whenComplete(() => done = true));
      await _frames(
        tester,
        600,
        () =>
            done &&
            landed &&
            sliver().visibleStrips.isNotEmpty &&
            sliver().visibleStrips.first.spine == target.spineIndex,
      );
      expect(done, isTrue, reason: '$target');
      expect(landed, isTrue, reason: 'PositionSettled de $target');
      expect(sliver().visibleStrips.first.spine, target.spineIndex);
      expect(c.value.position!.spineIndex, target.spineIndex);
    }
    await _close(tester, c);
  });
}
