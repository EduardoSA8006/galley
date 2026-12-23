// O padrão do guia de testes (doc/en/testing.md): `addTearDown` com o
// `dispose` do controller e nenhum `pump` depois. O dispose não pode deixar
// timer pendente (#36); a checagem é o invariante do próprio flutter_test.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../support/reader_fixture.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue);
}

void main() {
  // O timer só existe se há uma fatia ociosa agendada no instante do dispose;
  // vários tamanhos de livro e de avanço cobrem esse instante.
  for (final (chapters, turns) in [(3, 0), (6, 2)]) {
    testWidgets('dispose no teardown não deixa timer (capítulos=$chapters, '
        'viradas=$turns)', (tester) async {
      final book = (await tester.runAsync(
        () => readerBook(chapters: chapters),
      ))!;
      final controller = GalleyController();
      // O dispose do controller também acontece no fim do corpo: até o Flutter
      // 3.47 o flutter_test confere os timers antes dos `addTearDown`; a partir
      // do 3.50, depois deles. No corpo vale nas duas versões.
      addTearDown(() async {
        controller.dispose();
        await tester.runAsync(book.close);
      });
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: controller),
        ),
      );
      unawaited(controller.open(book));
      await _pumpUntil(tester, () => controller.value.status is ReaderReady);
      for (var i = 1; i <= turns; i++) {
        unawaited(controller.next());
        await _pumpUntil(tester, () => controller.value.page == i + 1);
      }
      expect(controller.value.status, isA<ReaderReady>());
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }

  // Não depende de quando o flutter_test confere os timers: conta os vivos
  // logo depois do dispose, sem `await`, com o worker de verdade.
  testWidgets('dispose com a troca de preferências no worker desarma o prazo '
      'na hora', (tester) async {
    // Só os do vigia do worker: os outros timers do leitor são curtos.
    final deadlines = <Timer>[];
    int live() => deadlines.where((t) => t.isActive).length;
    await runZoned(
      () async {
        final book = (await tester.runAsync(() => readerBook(chapters: 2)))!;
        final controller = GalleyController();
        addTearDown(() async {
          controller.dispose();
          await tester.runAsync(book.close);
        });
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: GalleyReader(controller: controller),
          ),
        );
        unawaited(controller.open(book));
        await _pumpUntil(tester, () => controller.value.layoutComplete);
        await _pumpUntil(tester, () => live() == 0);
        controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.5),
        );
        // Só as microtarefas: a resposta do isolate não chega sem runAsync.
        await tester.pump();
        expect(live(), 1);
        controller.dispose();
        expect(live(), 0);
        await tester.pumpWidget(const SizedBox());
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration >= const Duration(seconds: 15)) deadlines.add(timer);
          return timer;
        },
      ),
    );
  });
}
