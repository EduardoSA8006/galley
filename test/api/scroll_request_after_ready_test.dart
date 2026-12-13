// #41 pela API pública: na rolagem, um `goToSpine` pedido logo depois do
// `ReaderReady` chega ao capítulo e assenta, também no segundo leitor do
// processo (caches e JIT quentes mudam a ordem entre o salto da abertura
// e o pedido). Worker e medidor reais, `GalleyReader`, tempo real nas
// fatias.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../support/reader_fixture.dart';

String _body(int spine) => [
  for (var i = 0; i < 30; i++)
    '<p>Capítulo $spine, parágrafo $i. ${'palavra ' * 40}</p>',
].join();

Future<void> _wait(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pump(const Duration(milliseconds: 16));
}

/// Abre um leitor em [mode], pede `goToSpine(1)` assim que fica pronto e
/// devolve o capítulo publicado e os `PositionSettled` emitidos.
Future<({int? chapter, List<PositionSettled> settled})> _readOnce(
  WidgetTester tester,
  ReadingMode mode,
) async {
  final book = (await tester.runAsync(
    () => readerBook(chapters: 3, body: _body),
  ))!;
  final controller = GalleyController()..layout = GalleyLayout(mode: mode);
  final settled = <PositionSettled>[];
  final sub = controller.events.listen((e) {
    if (e is PositionSettled) settled.add(e);
  });
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: GalleyReader(controller: controller),
    ),
  );
  unawaited(controller.open(book));
  for (var i = 0; i < 500 && controller.value.status is! ReaderReady; i++) {
    await _wait(tester);
  }
  expect(controller.value.status, isA<ReaderReady>());
  unawaited(controller.goToSpine(1));
  for (var i = 0; i < 200 && settled.isEmpty; i++) {
    await _wait(tester);
  }
  final chapter = controller.value.chapter?.spineIndex;
  await tester.pumpWidget(const SizedBox());
  controller.dispose();
  await tester.runAsync(() async {
    await sub.cancel();
    await book.close();
  });
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }
  return (chapter: chapter, settled: settled);
}

void main() {
  for (final mode in [ReadingMode.scroll, ReadingMode.singlePage]) {
    testWidgets('${mode.name}: goToSpine logo depois do ready chega ao '
        'capítulo e assenta, no 1º e no 2º leitor do processo', (tester) async {
      for (final reader in ['1º', '2º']) {
        final r = await _readOnce(tester, mode);
        expect(r.chapter, 1, reason: '$reader leitor');
        expect(r.settled, hasLength(1), reason: '$reader leitor');
        expect(r.settled.single.position.spineIndex, 1);
        expect(r.settled.single.origin, PageChangeOrigin.program);
      }
    });
  }
}
