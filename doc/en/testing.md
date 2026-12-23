[Português](../pt-BR/testing.md)

# Testing

## The fake clock

`testWidgets` runs on a fake clock: timers and futures only move when the test pumps. Galley's reader depends on things outside that clock, such as the worker isolate and file reads. A test that simply awaits `controller.open` or `controller.next` waits for an answer that never comes, and hangs.

Two things are needed:

- run whatever touches files or the worker inside `tester.runAsync`, which uses the real clock;
- pump frames while waiting: `next` and `goToSpine`, for instance, only complete as frames are pumped.

## Wait for a condition

This helper alternates a short real wait and a frame until the condition holds:

<!-- snippet: testing.dart#pump-until -->
```dart
Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue);
}
```

## A reader test

<!-- snippet: testing.dart#reader-test -->
```dart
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
```

- The book is opened and closed inside `runAsync`.
- `open` and `next` are not awaited; the test waits for the state they lead to.
- The controller is disposed before the book is closed, as in an app.
- Up to Flutter 3.47, `flutter_test` checks for pending timers before the `addTearDown` callbacks run. On those versions, also dispose the controller at the end of the test body (after `await tester.pumpWidget(const SizedBox())`), or a layout slice still scheduled, or a worker request still in flight, makes the test fail with "A Timer is still pending".

## The live binding

Calling `LiveTestWidgetsFlutterBinding.ensureInitialized()` at the top of `main` runs the tests on the real clock, as integration tests do. Pumping is still needed for the steps that complete with frames, so `pumpUntil` stays useful.

## Without widgets

`EpubBook`, its metadata, `readInfo` and the JSON of `EpubInfo` are pure Dart and need neither the fake clock nor a widget:

<!-- snippet: testing.dart#metadata-test -->
```dart
test('reads the title without a widget', () async {
  final info = await EpubBook.readInfo('test/assets/book.epub');
  expect(info.metadata.title, isNotEmpty);
});
```
