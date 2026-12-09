import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

// #docregion pump-until
Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue);
}
// #enddocregion pump-until

void main() {
  // #docregion reader-test
  testWidgets('opens the book and turns the page', (tester) async {
    final book = (await tester.runAsync(
      () => EpubBook.open('test/assets/book.epub'),
    ))!;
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
    await pumpUntil(tester, () => controller.value.status is ReaderReady);

    unawaited(controller.next());
    await pumpUntil(tester, () => controller.value.page == 2);
  });
  // #enddocregion reader-test

  // #docregion metadata-test
  test('reads the title without a widget', () async {
    final info = await EpubBook.readInfo('test/assets/book.epub');
    expect(info.metadata.title, isNotEmpty);
  });
  // #enddocregion metadata-test
}
