// #52: na rolagem, abrir (ou saltar) no meio de uma seção longa esperava a
// fatia ociosa marcar o capítulo como completo — todas as faixas já
// existiam no ReaderReady, mas a vista só desenha capítulo exato. Com o app
// animando sem parar (sempre há quadro pedido), o ocioso não roda e a tela
// ficava em branco para sempre. O leitor de produção (worker em isolate e
// `SchedulerFrameDriver`) pela API pública.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf;
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';

import '../../../support/reader_fixture.dart';

/// Capítulo 0 curto; 1 e 2 com 200 parágrafos (≈ 100 faixas cada).
String _body(int spine) => [
  for (var i = 0; i < (spine == 0 ? 20 : 200); i++)
    '<p>Capítulo $spine, parágrafo $i. ${'palavra ' * 40}</p>',
].join();

/// Perto do parágrafo 100 do capítulo [spine] (o meio).
DocumentPosition _middle(int spine) => DocumentPosition(spine, 200, 0);

/// Quadros que o texto tem para aparecer depois do ReaderReady ou de um
/// salto. Generoso (o worker anda no tempo real e, com a CPU carregada,
/// atrasa); a prova é ele aparecer: sem a correção, com animação contínua,
/// não aparecia nunca.
const int _generous = 1500;

class _Reader {
  _Reader(this.tester, this.book, this.controller);

  final WidgetTester tester;
  final EpubBook book;
  final GalleyController controller;
  final events = <ReaderEvent>[];
  late final StreamSubscription<ReaderEvent> _sub;

  static Future<_Reader> mount(
    WidgetTester tester, {
    required bool spinner,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(chapters: 3, body: _body),
    ))!;
    final controller = GalleyController()
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    final r = _Reader(tester, book, controller);
    r._sub = controller.events.listen(r.events.add);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            GalleyReader(controller: controller),
            if (spinner) const _Spinner(),
          ],
        ),
      ),
    );
    return r;
  }

  /// Um quadro (16 ms falsos); o worker anda no tempo real.
  Future<void> frame() async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }

  /// A vista mostra texto do capítulo [spine]: faixas visíveis, a primeira
  /// dele, todas com snapshot.
  bool shows(int spine) {
    if (controller.value.status is! ReaderReady) return false;
    final slivers = tester.allRenderObjects
        .whereType<RenderGalleyScrollSliver>();
    if (slivers.isEmpty) return false;
    final keys = slivers.single.visibleStrips;
    final pages = readerEngineOf(controller).pages;
    return keys.isNotEmpty &&
        keys.first.spine == spine &&
        keys.every((k) => pages!.snapshotOf(k) != null);
  }

  /// Quadros até [done] (no máximo [limit]); devolve quantos rodaram.
  Future<int> until(bool Function() done, {int limit = 1500}) async {
    var f = 0;
    for (; f < limit && !done(); f++) {
      await frame();
    }
    return f;
  }

  /// Abre em [at] e devolve os quadros do ReaderReady ao texto do capítulo
  /// do alvo (`null` se o texto não aparece em [_generous] quadros).
  Future<({int ready, int? toText})> open(DocumentPosition at) async {
    unawaited(controller.open(book, at: at));
    final ready = await until(() => controller.value.status is ReaderReady);
    expect(controller.value.status, isA<ReaderReady>());
    final toText = await until(() => shows(at.spineIndex), limit: _generous);
    return (ready: ready, toText: shows(at.spineIndex) ? toText : null);
  }

  /// Observa, a cada aviso do agendador (síncrono, logo depois de cada
  /// passo do paginador), o primeiro em que o capítulo [spine] fica exato
  /// (completo, com a altura da rolagem); [onExact] recebe o paginador
  /// nesse instante.
  void whenExact(int spine, void Function(BookPaginator p) onExact) {
    final engine = readerEngineOf(controller);
    StreamSubscription<void>? sub;
    var done = false;
    void check() {
      final p = engine.paginator;
      if (done || p == null || p.scrollExtentOf(spine) == null) return;
      done = true;
      onExact(p);
    }

    void bind() {
      if (sub != null || engine.paginator == null) return;
      sub = engine.layoutChanges.listen((_) => check());
    }

    engine.addListener(bind);
    addTearDown(() async {
      engine.removeListener(bind);
      await sub?.cancel();
    });
  }

  int get settled => events.whereType<PositionSettled>().length;

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await tester.runAsync(() async {
      await _sub.cancel();
      await book.close();
    });
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  testWidgets('abrir no meio da seção com animação contínua mostra o '
      'texto', (tester) async {
    final r = await _Reader.mount(tester, spinner: true);
    final o = await r.open(_middle(1));
    // Sempre há quadro pedido: a fatia ociosa não roda.
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(
      o.toText,
      isNotNull,
      reason: 'ready no quadro ${o.ready}, sem texto',
    );
    // A posição da âncora, no capítulo dela.
    expect(r.controller.value.position?.spineIndex, 1);
    await r.close();
  });

  testWidgets('abrir no meio da seção sem animação: capítulo do alvo exato '
      'sem a fatia ociosa; abrir não assenta, o salto assenta uma vez; layoutComplete '
      'ao fim', (tester) async {
    final r = await _Reader.mount(tester, spinner: false);
    // Sem depender da fatia ociosa: o capítulo do alvo fica exato no
    // trabalho urgente e no de fundo. A fatia ociosa pagina primeiro o primeiro capítulo
    // incompleto (o 0, que o alvo no meio do 1 não toca); se o 1 ficasse
    // exato só no ocioso, o 0 já teria começado.
    bool? zeroStarted;
    r.whenExact(1, (p) => zeroStarted = p.index.isStarted(0));
    final o = await r.open(_middle(1));
    expect(o.toText, isNotNull);
    // O texto sai antes de o capítulo completar; o resto dele não espera o
    // ocioso.
    await r.until(() => zeroStarted != null);
    expect(zeroStarted, isFalse);
    expect(r.controller.value.position?.spineIndex, 1);
    // O resto do livro continua no ocioso e termina (#37).
    await r.until(() => r.controller.value.layoutComplete);
    expect(r.controller.value.layoutComplete, isTrue);
    // Abrir não emite PositionSettled (contrato do evento)...
    await r.until(() => false, limit: 20);
    expect(r.settled, 0);
    // ...e o salto (controle positivo) emite uma vez só, depois de drenar.
    unawaited(r.controller.goTo(_middle(2)));
    await r.until(() => r.settled > 0 && r.shows(2), limit: _generous);
    await r.until(() => false, limit: 20);
    expect(r.shows(2), isTrue);
    expect(r.settled, 1);
    await r.close();
  });

  testWidgets('abrir no começo da seção com animação contínua mostra o '
      'texto', (tester) async {
    final r = await _Reader.mount(tester, spinner: true);
    final o = await r.open(const DocumentPosition(1, 0, 0));
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(
      o.toText,
      isNotNull,
      reason: 'ready no quadro ${o.ready}, sem texto',
    );
    await r.close();
  });

  testWidgets('goTo para o meio de outra seção e goToSpine com animação '
      'contínua mostram o texto', (tester) async {
    final r = await _Reader.mount(tester, spinner: true);
    final o = await r.open(const DocumentPosition(0, 0, 0));
    expect(o.toText, isNotNull);

    unawaited(r.controller.goTo(_middle(2)));
    final toMiddle = await r.until(
      () => r.settled > 0 && r.shows(2),
      limit: _generous,
    );
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(r.shows(2), isTrue, reason: 'goTo: sem texto em $toMiddle quadros');
    expect(r.controller.value.position?.spineIndex, 2);
    await r.until(() => false, limit: 20);
    expect(r.settled, 1);

    unawaited(r.controller.goToSpine(1));
    final toStart = await r.until(
      () => r.settled > 1 && r.shows(1),
      limit: _generous,
    );
    expect(r.shows(1), isTrue, reason: 'goToSpine: sem texto em $toStart');
    expect(r.controller.value.position?.spineIndex, 1);
    await r.until(() => false, limit: 20);
    expect(r.settled, 2);
    await r.close();
  });
}

/// Animação contínua do app: sempre há quadro pedido.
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
    child: RotationTransition(
      turns: _turns,
      child: const SizedBox(width: 10, height: 10),
    ),
  );
}
