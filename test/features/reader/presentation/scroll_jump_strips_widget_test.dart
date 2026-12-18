// #42: na rolagem, depois de um salto para o meio de uma seção, o resto da
// tela ficava em branco até rolar. O leitor de produção (worker em isolate
// e `SchedulerFrameDriver`) pela API pública, com uma animação contínua ao
// lado (sempre há quadro pedido: a fatia ociosa não roda). Toda faixa
// visível precisa de snapshot sem depender do ocioso.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf;
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/reader_fixture.dart';

String _body(String name) => [
  for (var i = 0; i < 40; i++)
    '<p id="p$i">$name, parágrafo $i. ${'palavra ' * 40}</p>',
].join();

void main() {
  testWidgets('goTo no meio da seção com animação contínua: as faixas '
      'visíveis são pintadas', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final book = (await tester.runAsync(
      () => readerBook(
        chapters: 3,
        body: (i) => _body(['Um', 'Dois', 'Três'][i]),
      ),
    ))!;
    addTearDown(() => tester.runAsync(book.close));
    final controller = GalleyController()
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            GalleyReader(controller: controller),
            const _Spinner(),
          ],
        ),
      ),
    );

    // O worker anda no tempo real; os quadros, no falso (e o spinner pede
    // sempre o seguinte).
    Future<void> frames(int n) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    unawaited(controller.open(book));
    for (var i = 0; i < 500 && controller.value.status is! ReaderReady; i++) {
      await frames(1);
    }
    expect(controller.value.status, isA<ReaderReady>());
    await frames(30);

    final engine = readerEngineOf(controller);
    for (final target in const [
      DocumentPosition(1, 40, 100),
      DocumentPosition(2, 70, 50),
      DocumentPosition(0, 60, 10),
    ]) {
      var jumped = false;
      unawaited(controller.goTo(target).whenComplete(() => jumped = true));
      RenderGalleyScrollSliver sliver() =>
          tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;
      List<PageKey> missing() => [
        for (final k in sliver().visibleStrips)
          if (engine.pages!.snapshotOf(k) == null) k,
      ];
      // Guarda (Task 4.2): nenhum quadro só com o fundo — a faixa sem
      // snapshot sai em esqueleto, e a área sem faixa, em esqueleto
      // genérico. Hoje nenhum desses quadros ocorre aqui (o salto espera as
      // faixas): a guarda só trava a volta do fundo. O caso é exercitado,
      // com controle, em `galley_scroll_view_test.dart` ('debugStripPaint:
      // ink com snapshot, esqueleto sem; área de capítulo estimado:
      // genericSkeleton', salto a um capítulo ainda estimado).
      void noBackground(int i) {
        final s = sliver();
        expect(
          s.debugUncoveredPaint,
          anyOf(isNull, StripPaint.genericSkeleton),
          reason: '$target, quadro $i',
        );
        expect(
          s.debugStripPaint.values,
          isNot(contains(StripPaint.background)),
          reason: '$target, quadro $i',
        );
      }

      // O salto termina e a vista relata as duas faixas (o worker anda no
      // tempo real: sob carga, leva um número variável de quadros).
      bool reported() {
        final visible = sliver().visibleStrips;
        return jumped &&
            visible.length == 2 &&
            visible.first.spine == target.spineIndex &&
            engine.session!.currentPage == visible.first &&
            engine.session!.mountedPages.contains(visible.last);
      }

      for (var i = 0; i < 1000 && !reported(); i++) {
        await frames(1);
        noBackground(i);
      }
      // Controle: o salto caiu no meio de uma faixa (duas na tela).
      expect(reported(), isTrue, reason: '$target');
      // Com o quadro sempre pedido, o ocioso não roda: só a montagem
      // urgente pinta a faixa de baixo.
      for (var i = 0; i < 1000 && missing().isNotEmpty; i++) {
        await frames(1);
        noBackground(i);
        expect(tester.binding.hasScheduledFrame, isTrue);
      }
      expect(tester.binding.hasScheduledFrame, isTrue);
      expect(missing(), isEmpty, reason: '$target');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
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
    width: 4,
    height: 4,
    child: RotationTransition(turns: _turns, child: const SizedBox.expand()),
  );
}
