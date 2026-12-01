// Transições de fábrica (SP6 §8.4, Task 18): slide, fade e none compõem a
// página que sai e a que entra pelo progresso e pela direção na tela.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';

const _out = ValueKey('sai');
const _in = ValueKey('entra');

Future<void> _pump(
  WidgetTester tester,
  PageTransition t, {
  required double progress,
  PageTurnDirection direction = PageTurnDirection.forward,
}) async {
  tester.view
    ..physicalSize = const Size(400, 300)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Builder(
        builder: (context) => t.build(
          context,
          outgoing: const SizedBox.expand(key: _out),
          incoming: const SizedBox.expand(key: _in),
          direction: direction,
          progress: progress,
        ),
      ),
    ),
  );
}

void main() {
  group('slide', () {
    testWidgets('forward: a que sai vai para a esquerda, a nova vem da '
        'direita', (tester) async {
      await _pump(tester, PageTransitions.slide, progress: 0.25);
      expect(tester.getTopLeft(find.byKey(_out)).dx, -100);
      expect(tester.getTopLeft(find.byKey(_in)).dx, 300);
    });

    testWidgets('backward: o espelho', (tester) async {
      await _pump(
        tester,
        PageTransitions.slide,
        progress: 0.25,
        direction: PageTurnDirection.backward,
      );
      expect(tester.getTopLeft(find.byKey(_out)).dx, 100);
      expect(tester.getTopLeft(find.byKey(_in)).dx, -300);
    });

    testWidgets('progresso fora de [0, 1] ou não finito é limitado', (
      tester,
    ) async {
      await _pump(tester, PageTransitions.slide, progress: 7);
      expect(tester.getTopLeft(find.byKey(_in)).dx, 0);
      await _pump(tester, PageTransitions.slide, progress: double.nan);
      expect(tester.getTopLeft(find.byKey(_out)).dx, 0);
    });
  });

  testWidgets('fade: no meio, a nova com opacidade 0,5 por cima', (
    tester,
  ) async {
    await _pump(tester, PageTransitions.fade, progress: 0.5);
    final opacity = tester.widget<Opacity>(
      find.ancestor(of: find.byKey(_in), matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, closeTo(0.5, 1e-9));
    expect(find.byKey(_out), findsOneWidget);
  });

  testWidgets('none: só a que sai até o fim; só a nova no fim', (tester) async {
    await _pump(tester, PageTransitions.none, progress: 0.99);
    expect(find.byKey(_out), findsOneWidget);
    expect(find.byKey(_in), findsNothing);
    await _pump(tester, PageTransitions.none, progress: 1);
    expect(find.byKey(_out), findsNothing);
    expect(find.byKey(_in), findsOneWidget);
  });

  test('EdgeTapZones: 0,28 por padrão; igualdade por valor', () {
    expect(const EdgeTapZones().fraction, 0.28);
    expect(
      const EdgeTapZones(fraction: 0.2),
      const EdgeTapZones(fraction: 0.2),
    );
  });
}
