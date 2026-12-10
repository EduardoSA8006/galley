// Defeito 4 (vitrine da landing): o leitor de produção (worker em isolate
// e `SchedulerFrameDriver`) no tempo falso do `testWidgets`. Uma fatia
// ociosa (a calibração da estimativa) avisa o controller, o `setState` do
// leitor cai sob o `LayoutBuilder` dele, que adia a reconstrução com um
// callback de quadro; com a ociosa seguinte na fila de tarefas do Flutter,
// a fila girava a tempo zero até o quadro, e `pump` não voltava.
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../../../support/reader_fixture.dart';

/// Recusas de tarefa a partir das quais a estratégia cede (o teste falha
/// pela contagem em vez de travar).
const int _kSpinCap = 1000;

void main() {
  testWidgets('abrir, buscar e pump no tempo falso: sem laço na fila de '
      'tarefas', (tester) async {
    final binding = SchedulerBinding.instance;
    var refusals = 0;
    binding.schedulingStrategy =
        ({required int priority, required SchedulerBinding scheduler}) {
          if (defaultSchedulingStrategy(
            priority: priority,
            scheduler: scheduler,
          )) {
            return true;
          }
          return ++refusals >= _kSpinCap;
        };
    addTearDown(() => binding.schedulingStrategy = defaultSchedulingStrategy);
    tester.view
      ..physicalSize = const Size(400, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final book = (await tester.runAsync(() => readerBook(chapters: 3)))!;
    addTearDown(() => tester.runAsync(book.close));
    final controller = GalleyController();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyReader(controller: controller),
      ),
    );

    // O worker anda no tempo real; os quadros, no falso.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 500 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done(), isTrue);
    }

    final opening = controller.open(book);
    await until(() => controller.value.status is ReaderReady);
    await tester.runAsync(() => opening);
    await until(() => !controller.value.isRepaginating);
    for (var k = 0; k < 3; k++) {
      var finished = false;
      controller
          .search('the')
          .results
          .listen((_) {}, onDone: () => finished = true);
      await until(() => finished);
    }
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(refusals, lessThan(_kSpinCap), reason: 'laço na fila de tarefas');

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
