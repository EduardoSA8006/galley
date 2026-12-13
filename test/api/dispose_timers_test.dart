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
}
