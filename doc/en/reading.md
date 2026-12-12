[Português](../pt-BR/reading.md)

# Reading

## Reading modes

`GalleyLayout.mode` picks how the book is shown:

- `ReadingMode.singlePage`: one page per view (the default);
- `ReadingMode.spread`: two pages side by side, `spreadGap` apart;
- `ReadingMode.scroll`: each chapter as one continuous strip, scrolled vertically.

<!-- snippet: reading.dart#layout -->
```dart
final controller = GalleyController(
  layout: const GalleyLayout(
    mode: ReadingMode.spread,
    margins: PageInsets.all(24),
    spreadGap: 32,
  ),
);
```

To change the mode while reading, assign a new layout. `copyWith` keeps the other fields; the book repaginates and stays at the same position:

<!-- snippet: reading.dart#switch-mode -->
```dart
controller.layout = controller.layout.copyWith(mode: ReadingMode.scroll);
```

## Turning pages

The user turns pages by dragging (or scrolling). From code:

<!-- snippet: reading.dart#navigation -->
```dart
await controller.next();
await controller.previous();
await controller.goTo(position);
await controller.goToSpine(2);
await controller.goToTocEntry(book.navigation.toc.first);
```

`next` and `previous` move by one view (two pages in `spread`); at the edge of the book they do nothing. `goToSpine` clamps the index to the spine, and `goToTocEntry` takes an entry of `book.navigation.toc`. The current page stays on screen until the requested one is ready; if several requests arrive meanwhile, the last one wins.

## Page number and progress

`GalleyController` is a `ValueListenable<ReaderState>`. The state carries the page on screen (`page`, 1-based), `estimatedTotalPages`, `progress` (0 to 1), `chapter`, `pagesLeftInChapter`, `isFirstPage` and `isLastPage`. The total is an estimate until the whole book has been laid out (`layoutComplete`); `pageIsEstimate` tells which:

<!-- snippet: reading.dart#page-number -->
```dart
Widget pageNumber(GalleyController controller) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      final page = state.page;
      if (page == null) return const SizedBox.shrink();
      final total = state.pageIsEstimate
          ? '~${state.estimatedTotalPages}'
          : '${state.estimatedTotalPages}';
      return Text('$page / $total');
    },
  );
}
```

When a page or a repagination takes longer than about 300 ms, `isRepaginating` turns `true`, which is a good moment to show a progress hint.

## Transitions and edge taps

<!-- snippet: reading.dart#reader-widget -->
```dart
Widget readerWidget(GalleyController controller, VoidCallback toggleBars) {
  return GalleyReader(
    controller: controller,
    transition: PageTransitions.fade,
    edgeTaps: const EdgeTapZones(fraction: 0.2),
    turnDuration: const Duration(milliseconds: 200),
    onTap: (localPosition) => toggleBars(),
  );
}
```

- `transition`: `PageTransitions.slide` (the default), `.fade` or `.none`, used in the paged modes.
- `edgeTaps`: a strip of `fraction` of the width on each side turns the page (left goes back, right goes forward). `null`, the default, turns edge taps off.
- `onTap`: taps outside the strips, at their local position. In `scroll` mode every tap goes here.
- `turnDuration`: how long a turn started by a tap or by code takes.

Right-to-left books swap the gestures, the edges, the transition direction and the pair of pages in `spread`.

A custom transition extends `PageTransition` and composes the two pages for a `progress` from 0 (only `outgoing`) to 1 (only `incoming`). `build` runs on every frame of the turn, so keep it cheap:

<!-- snippet: reading.dart#custom-transition -->
```dart
class ZoomTransition extends PageTransition {
  const ZoomTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 1 - progress, child: outgoing),
        Opacity(
          opacity: progress,
          child: Transform.scale(scale: 0.9 + 0.1 * progress, child: incoming),
        ),
      ],
    );
  }
}
```

## Opening and failures

`controller.open` never throws. Its future completes when the first page is ready or the opening has failed, or right away if the `GalleyReader` has not measured its area yet: the opening then continues as soon as the size arrives. So keep the `GalleyReader` in the tree while the book opens, and read the outcome from `state.status`:

<!-- snippet: reading.dart#status -->
```dart
Widget statusView(
  GalleyController controller,
  Widget reader,
  Widget spinner,
  Widget Function(GalleyException error) errorView,
) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      if (state.status case ReaderFailed(:final error)) {
        return errorView(error);
      }
      return Stack(
        fit: StackFit.expand,
        children: [reader, if (state.status is ReaderOpening) spinner],
      );
    },
  );
}
```

`ReaderFailed.error` is a `GalleyException`. Problems Galley can work around (an unreadable image, an unsupported CSS property) do not fail the reader; they go to the `DiagnosticSink` passed to the controller (see [Diagnostics and errors](diagnostics-and-errors.md)).

`ReaderStatus` is `sealed` and may gain new subtypes in a minor release. A `switch` that lists every subtype stops compiling when one is added: handle the subtypes you need and end with `case _`, as below. The same holds for `ReaderEvent`. See [API stability](stability.md).

## Page events

`controller.events` delivers a `PageChanged` for each new page, with its `origin`: `gesture`, `program`, `accessibility`, `restore` or `speech`. `PositionSettled` arrives when the reading position comes to rest, and is the event to save the position on (see [Reading position](reading-position.md#save)). `ReaderInteraction` is a reading activity signal: its `kind` is `tap`, `drag`, `scroll`, `accessibility`, `select`, `speech` or `key`. An app can use it to know the reader is still active.

<!-- snippet: reading.dart#page-events -->
```dart
final subscription = controller.events.listen((event) {
  switch (event) {
    case PageChanged(:final origin, :final page)
        when origin == PageChangeOrigin.gesture:
      onUserTurn(page);
    case _:
  }
});
```

### Keys and buttons

The package does not listen to keys. The app maps the key to the action and reports it first, so the key counts as activity. A keyboard, volume key, remote or pedal is a `key`; a button on the app's own screen is a `tap`.

<!-- snippet: reading.dart#key-turn -->
```dart
controller.reportInteraction(InteractionKind.key);
await controller.next();
```

The turn then arrives as a `PageChanged` with origin `program`.
