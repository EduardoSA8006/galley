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

### System bars and the safe area

`GalleyReader` paints edge to edge. Apps that draw behind the system bars (edge-to-edge, the default on Android 15+) have two options:

- Wrap the reader in a `SafeArea`. This works in every mode: the text stays out of the bars, and the area behind them shows the app's background.
- Leave the reader edge to edge. In `ReadingMode.scroll` the reader reads `MediaQuery.paddingOf(context)`: the text scrolls under the bars, but a jump (`goTo`, a table of contents entry, a search hit, speech) lands its line just below the top bar (or lower, with [`alignment`](#turning-pages)), `position` and `resumePosition` are the first line below it, and text under the top or bottom bar does not count as on screen. The top margin of the first chapter is still measured from the edge. The paged modes ignore the padding: their first line sits at `margins.top`, under a tall status bar, so use margins large enough for the bars.

Horizontal insets (a cutout in landscape) are not applied in any mode. Keep app bars that show and hide out of the reader's `MediaQuery` padding: the reading position would be refined each time they toggle.

### Placeholders during a fast fling

In `ReadingMode.scroll`, a strip whose text is not painted yet (a fast fling, a jump far away) shows faint bars where its lines will be, in the theme's text color, and generic bars over the text not laid out yet (a chapter, or the rest of one), instead of the plain page background. The text replaces them as soon as it is ready, without a fade. `GalleyReader(showTextPlaceholders: false)` turns them off: the strip shows only the background until its text arrives. Changing it only repaints; the paged modes ignore it.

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

`next` and `previous` move by one view (two pages in `spread`); at the edge of the book they do nothing. `goToSpine` clamps the index to the spine, and `goToTocEntry` takes an entry of `book.navigation.toc`. The list keeps every entry of the book's table of contents, including those the navigation document marks with the HTML `hidden` attribute (as EPUB 3.3 requires for a reader's own table of contents); `NavPoint.hidden` tells which, should the app want the shorter list the book shows in its content. The current page stays on screen until the requested one is ready; if several requests arrive meanwhile, the last one wins. While `goToTocEntry` looks up an entry's fragment, a gesture that moves the reading (a page turn, drag or scroll, by touch or through accessibility) also wins: the jump is dropped.

In `ReadingMode.scroll`, a request from the app stops a fling in progress: `next`, `previous`, `goTo`, `goToSpine`, `goToTocEntry` and `showSearchHit`. A finger dragging the text wins over the jump. `showSpoken` does not stop the scrolling.

In `ReadingMode.scroll`, `goTo` and `showSearchHit` take an `alignment`: where the line lands in the area between the system bars, from 0 (the top, the default) to 1 (the bottom). Keep 0 for places where reading starts, such as a bookmark or a chapter; use about 1/3 for a highlight, a note or a search result, so that the reader sees what comes before it:

<!-- snippet: reading.dart#alignment -->
```dart
// A third of the way down the screen, with the text before it in view.
await controller.goTo(highlight, alignment: 1 / 3);
```

The paged modes show the page of the position and ignore `alignment`. The line lands higher near the start of a chapter, since the jump shows nothing of the chapter before, and lower near the end of the book, where the scrolling stops. It keeps its height when the font, the margins or the screen size changes, until the reader moves.

## Page number and progress

`GalleyController` is a `ValueListenable<ReaderState>`. The state carries the page on screen (`page`, 1-based), `estimatedTotalPages`, `progress` (0 to 1), `chapter`, `pagesLeftInChapter`, `isFirstPage` and `isLastPage`. `progress` is that of the start of the page, and before the estimate of the whole book arrives it only counts what is laid out (see [Save](reading-position.md#save)). For `pagesLeftInChapter`, see [Pages left in the chapter](#pages-left-in-the-chapter). The total is an estimate until the whole book has been laid out (`layoutComplete`); `pageIsEstimate` tells which:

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

For the chapter and the progress of a position that is not on screen (a bookmark, a highlight), see [Chapter and progress of any position](reading-position.md#chapter-and-progress-of-any-position).

When a page or a repagination takes longer than about 300 ms, `isRepaginating` turns `true`, which is a good moment to show a progress hint.

### The current chapter

`value.chapter` is the chapter on screen: its file (`spineIndex`, `item`) and its entry in the table of contents (`tocEntry`). To mark the current entry in a list of `book.navigation.toc`, compare with `identical`:

<!-- snippet: reading.dart#toc-current -->
```dart
return ValueListenableBuilder<ReaderState>(
  valueListenable: controller,
  builder: (context, state, _) {
    final current = identical(entry, state.chapter?.tocEntry);
    return Semantics(
      selected: current,
      child: Text(
        entry.label,
        style: current ? const TextStyle(fontWeight: FontWeight.bold) : null,
      ),
    );
  },
);
```

- In the paged modes, it is the first entry that starts on the page (on either page, in `spread`); if none starts there, the last one passed. In `scroll` mode, it is the last one that reached the top of the screen.
- After `goToTocEntry`, it is the entry asked for, until the reader moves. An entry of `book.navigation.pageList` or `landmarks` navigates the same way, but does not become the chapter.
- A file with no entry keeps the previous one. `tocEntry` is `null` before the first entry of the book and in a book without a table of contents. It can also be `null` while the book opens, before the first page is on screen.
- Several chapters can be in one file, so `tocEntry` changes without `spineIndex` changing. To know whether the file changed, compare `spineIndex`.

### Pages left in the chapter

`value.pagesLeftInChapter` is the number of pages after the one on screen and before the page where the next entry of the table of contents starts, whatever its level: a section inside a chapter counts too. At 0, an entry starts on the next page, or the book ends.

- It can go past the end of a file, when the next one has no entry. The last entry counts to the end of the book.
- It is never an estimate: it is `null` while any of those pages is not known, so show nothing then. For the last entry, that is until the rest of the book is laid out.
- After a change of font or margins, it keeps the previous number until the new page is on screen. In scroll mode, it becomes `null` if the reader scrolls into another chapter during that wait.
- In `spread`, it counts pages, not views.
- In scroll mode, it counts screens from the last one in view, so it is accurate to one screen. It is 0 once the next entry is on screen. In table cells side by side, the next entry is the next one in the text, like `tocEntry`, even if one further on shows up first.
- In a book without a table of contents, it counts to the end of the file.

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

## Enlarging images and tables

On a phone, a map or a diagram is often too small to read on the page. The reader can report a double tap on it, and the app shows it in a screen of its own, with zoom and a close button:

<!-- snippet: reading.dart#image-activated -->
```dart
Widget readerWithImages(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image},
  );
}

StreamSubscription<ReaderEvent> openImages(
  GalleyController controller,
  void Function(Future<Uint8List> bytes, String? label) showImage,
) {
  return controller.events.listen((event) {
    switch (event) {
      case ImageActivated(:final image):
        showImage(image.load(), image.alt);
      case _:
    }
  });
}
```

- `doubleTapTargets` is empty by default, and then nothing changes for taps. Add `ActivationTarget.image`, `ActivationTarget.table` or both.
- `ImageActivated` brings the `image` (its `href` in the book, its `alt` text, its `naturalSize` and its `position`) and `anchorRect`, the part of the image on screen, in the coordinates of the reader, to animate from.
- With a target on, a single tap on an image waits for a possible second tap, about 300 ms, before it reaches `onTap`. If the page changes in the meantime, that tap is dropped. Taps anywhere else never wait.
- The `edgeTaps` strips win: a tap there turns the page at once, even over an image. An image inside a link stays a link. Images smaller than 48 px on their longest side, and those marked as decoration (`alt=""`), are not targets.
- Screen readers can activate an image that has an `alt` text, with the same event.
- `load()` reads the original bytes when you call it, and Galley keeps no copy. They do not go through a `GalleyImageDecoder`, nor through any size limit: decode a large image at the size you need (`ResizeImage`). It throws `BookClosedException` once the book is closed.

### Tables

A table too wide for the page is squeezed, and its words break. A double tap can open it at its natural width, with the formatting of the book:

<!-- snippet: reading.dart#table-activated -->
```dart
Widget readerWithTables(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image, ActivationTarget.table},
    tableSemanticLabel: 'Table',
  );
}

StreamSubscription<ReaderEvent> openTables(
  GalleyController controller, {
  required void Function(ReaderTable table) showTable,
  required VoidCallback closeTable,
}) {
  return controller.events.listen((event) {
    switch (event) {
      case TableActivated(:final table):
        showTable(table);
      case InternalLinkTapped(:final target, :final fromTable):
        if (fromTable) closeTable();
        unawaited(controller.goTo(target));
      case _:
    }
  });
}
```

`GalleyTableView` draws the table. It does not zoom, pan or close: put it in your own route, with a close button.

<!-- snippet: reading.dart#table-view -->
```dart
Widget enlargedTable(GalleyController controller, ReaderTable table) {
  return LayoutBuilder(
    builder: (context, viewport) {
      final content = ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: viewport.maxWidth,
          minHeight: viewport.maxHeight,
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GalleyTableView(
              controller: controller,
              table: table,
              errorBuilder: (_) => const Text('This table cannot be shown.'),
            ),
          ),
        ),
      );
      if (MediaQuery.accessibleNavigationOf(context)) {
        return SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          ),
        );
      }
      return InteractiveViewer(constrained: false, maxScale: 8, child: content);
    },
  );
}
```

- Only tables that gain from it are targets: those squeezed on the page, and those whose text would wrap less with more width. A table that already fits is not a target, nor is one with a link in half of its rows or more, such as a table of contents.
- `TableActivated` brings the `table` and `anchorRect`, as with images. Everything said above about taps holds for tables too. An image inside a table is a target of its own, and a link inside a table stays a link.
- Links work in the view and emit the same events as on the page, with `fromTable: true`. For a link to another place in the book, which includes the number that opens a note and leads back to the text (`InternalLinkTapped`), close your screen before `goTo`. If you handle `onDoubleTap` around the view, to zoom for example, a tap on a link waits about 300 ms, as Flutter does for any tap.
- Text selection, highlights and search results are not shown in the view.
- `placeholder` shows while the table is prepared, and `errorBuilder` when it cannot be shown. Without an `errorBuilder`, the placeholder stays.
- Keep the padding, so the text does not touch the edge of the screen, and the minimum size: an `InteractiveViewer` whose child is smaller than itself jumps to a larger scale at the first pinch. The side padding should not be larger than the side margin of the reader: with a margin of 8 and a padding of 16, a small table that fits on the page moves sideways.
- Screen readers can activate the table. It is named by its caption, or else by `tableSemanticLabel`, or else by the start of its text. A screen reader cannot move an `InteractiveViewer`, so the snippet uses two scroll views when `accessibleNavigationOf` is true; with them it reaches every link.

A very large table takes a moment to appear: see [Performance](performance.md#enlarged-tables).

The example app has complete viewers, with double-tap zoom, in `image_viewer_page.dart` and `table_viewer_page.dart`.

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

### Chapters that cannot be opened

A chapter that cannot be loaded does not fail the book: the reader stays `ReaderReady` and shows a notice where the chapter would be, with an icon, the chapter's title from the table of contents (when there is one) and a short message, in the colors of the theme. The message is in Portuguese when the app's `Localizations` locale is `pt`, and in English otherwise. In the paged modes the notice takes one page; in `ReadingMode.scroll` it takes one screen. A saved position inside the chapter opens on the notice, and `resumePosition` keeps it while the notice is on screen.

A chapter that stops loading after it was already laid out keeps its page numbers: the notice shows on each of its pages (or strips) that cannot be loaded again.

The app learns of it from the `layout.chapterUnavailable` diagnostic (see [Diagnostics and errors](diagnostics-and-errors.md#chapters-shown-as-a-notice)).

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

### The end of the book

`BookEndReached` arrives once per opened book, when the reader comes to rest on the last page or, in scroll mode, with the end of the text on screen, after the `PositionSettled` of that move; passing through the end and leaving it without stopping does not count. In scroll mode `isLastPage` can be `true` with text still to scroll, so use this event to mark a book as finished. The end is that of the last item of the spine, `linear="no"` ones included. It waits until the end is known: while the last chapters are still being laid out, nothing is emitted. A page turn that is undone does not count. A book that opens already showing its end (a short one, or a saved position there) emits it with the origin of the opening (`restore` or `program`), which the app can ignore. To react to a change of file, compare `position.spineIndex` of each `PageChanged`; for the chapter, which can change inside a file, listen to `value.chapter` ([The current chapter](#the-current-chapter)).

<!-- snippet: reading.dart#book-end -->
```dart
var chapter = -1;
final subscription = controller.events.listen((event) {
  switch (event) {
    case PageChanged(:final position) when position.spineIndex != chapter:
      chapter = position.spineIndex;
      onChapter(chapter);
    case BookEndReached(:final origin)
        when origin != PageChangeOrigin.restore:
      onBookEnd();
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

## Active reading time

To add up how long the reader spends reading, count the events on `controller.events` that mean the reader is there. That is every `ReaderInteraction`, whatever its `kind` (speech and keys included; see [Page events](#page-events) and [Keys and buttons](#keys-and-buttons)), and a `PageChanged` whose origin is `gesture`, `accessibility` or `speech`. A `PageChanged` with origin `restore` or `program` (opening the book, restoring a position, `goTo`) does not count. `PositionSettled` is for saving the position, not for measuring activity: it also fires for jumps the app makes itself.

The class below keeps the time for one book. Create one instance per open book, and `dispose()` it before opening another. The idle timeout is only an example: the app decides what counts as reading and for how long. Without activity for `idleAfter`, the span closes, and the idle window is included in the total. The duration comes from a `Stopwatch`, never from the wall clock, so changing the device clock does not change the total.

<!-- snippet: reading_time.dart#reading-time -->
```dart
/// Measures active reading time for one book. The numbers are examples; the
/// app decides what counts as reading. Create one instance per open book and
/// call [dispose] before opening another.
final class ActiveReadingTime {
  ActiveReadingTime(
    this.controller, {
    this.idleAfter = const Duration(minutes: 2),
    this.onPause,
    Duration Function()? monotonic,
  }) : _now = monotonic ?? _stopwatchClock() {
    _subscription = controller.events.listen(_onEvent, onDone: _stop);
  }

  final GalleyController controller;

  /// Without activity for this long the span closes, window included.
  final Duration idleAfter;

  /// Called when the app goes to the background after a span was open, with
  /// the total so far and the position to resume from. It is not called when
  /// no span was open (an idle close already ended it), so it cannot be the
  /// only place the total is saved: also persist [total] wherever the app
  /// saves the position unconditionally (see the reading position guide), and
  /// read it before [dispose].
  final void Function(Duration total, DocumentPosition position)? onPause;

  final Duration Function() _now;
  late final StreamSubscription<ReaderEvent> _subscription;
  Duration _closed = Duration.zero;
  Duration? _runningSince;
  Timer? _idle;

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Closed spans plus the one in progress.
  Duration get total {
    final since = _runningSince;
    return since == null ? _closed : _closed + (_now() - since);
  }

  bool get isRunning => _runningSince != null;

  void _onEvent(ReaderEvent event) {
    final active = switch (event) {
      ReaderInteraction() => true,
      PageChanged(:final origin) =>
        origin != PageChangeOrigin.restore &&
            origin != PageChangeOrigin.program,
      _ => false,
    };
    if (!active) return;
    _runningSince ??= _now();
    _idle?.cancel();
    _idle = Timer(idleAfter, _stop);
  }

  void _stop() {
    _idle?.cancel();
    _idle = null;
    final since = _runningSince;
    if (since == null) return;
    _closed += _now() - since;
    _runningSince = null;
  }

  /// Forward the state from your `AppLifecycleListener(onStateChange: ...)`.
  void onLifecycleChanged(AppLifecycleState state) {
    // `inactive` is transient (a dialog, a call, a mid-gesture app switch):
    // the reader may still be looking at the page, so it keeps counting.
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive) {
      return;
    }
    if (!isRunning) return;
    _stop();
    final position = controller.value.resumePosition;
    if (controller.value.status is ReaderReady && position != null) {
      onPause?.call(_closed, position);
    }
  }

  void dispose() {
    _subscription.cancel();
    _stop();
  }
}
```

The package does not observe the app lifecycle. Forward it from the `AppLifecycleListener` the app already has, and keep and dispose that listener:

<!-- snippet: reading_time.dart#reading-time-use -->
```dart
final time = ActiveReadingTime(controller, onPause: saveTotal);
final lifecycle = AppLifecycleListener(
  onStateChange: time.onLifecycleChanged,
);
// When the book changes: lifecycle.dispose(); time.dispose();
```

On `paused`, `hidden` or `detached` the open span closes and `onPause` receives the total and `resumePosition`. It is called only when a span was open, so it is a convenience for that case, not the place that saves anything on its own: time accumulated before an idle close, or before `dispose()` when the book changes, never reaches it. Persist `time.total` wherever the app already saves the position unconditionally (on `PositionSettled` and on pause, as in [Reading position](reading-position.md#save)), and read `total` before calling `dispose()`. `inactive` and `resumed` are ignored; only new activity starts a span again.

The package has no reading clock on purpose: how long is idle, what counts as reading and where the time is kept are decisions of the app.
