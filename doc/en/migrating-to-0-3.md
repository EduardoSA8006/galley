[Português](../pt-BR/migrating-to-0-3.md)

# From 0.2 to 0.3

Only 0.3.x receives fixes from now on; a 0.2.6 would come only for something serious. Most apps need at most the first two steps below; reading positions, highlights and shelf data saved with 0.2 keep working.

```sh
flutter pub add galley:^0.3.0
```

## What to change

### A file that cannot be read has its own exception

This one gives no compile error. A file that is missing, or that the app may not read, used to be a `NotAnEpubException`. Now it is a `BookFileUnavailableException`. If you handle `NotAnEpubException`, add the new type:

```diff
 try {
   return await EpubBook.open(path);
+} on BookFileUnavailableException {
+  // Missing, moved or no permission: the book itself may be fine.
+  askToLocateAgain(path);
 } on NotAnEpubException {
   offerToRemove(path);
 }
```

The same goes for `EpubBook.readInfo` and for the `error` of `ReaderFailed`. A disk that fails while the book is being read also gives the new type, where it used to be `CorruptArchiveException`. If you catch `GalleyException`, nothing breaks.

### A `switch` that lists every event

`ReaderEvent` has four new subtypes: `BookEndReached`, `ImageActivated`, `TableActivated` and `LinkLongPressed`. A `switch` that lists them all stops compiling. End it with `case _`:

```diff
 switch (event) {
   case PageChanged(:final page):
     showPage(page);
   case NoteTapped(:final note):
     showNote(note);
-  case PositionSettled():
-  case ReaderInteraction():
-  case HighlightTapped():
-  case InternalLinkTapped():
-  case ExternalLinkTapped():
+  case _:
     break;
 }
```

The same goes for a `switch` that lists every `GalleyException`.

### A fake controller in your tests

`goTo` and `showSearchHit` have a new optional parameter, `alignment`. Calls do not change. A class that extends or implements `GalleyController` and overrides them needs the parameter:

```diff
 class FakeController extends GalleyController {
   DocumentPosition? requested;

   @override
-  Future<void> goTo(DocumentPosition position) async {
+  Future<void> goTo(DocumentPosition position, {double alignment = 0}) async {
     requested = position;
   }
 }
```

A class that implements `GalleyController` also needs the new methods `progressOf` and `chapterOf`. Mocks made by a code generator only need to be generated again.

### A name that is now in Galley too

If another file of your app declares one of the new names, such as `ReaderImage` or `ExternalLink`, and you import both, the compiler reports an ambiguous name. Hide the one you do not use:

```diff
-import 'package:galley/galley.dart';
+import 'package:galley/galley.dart' hide ReaderImage;
```

## What changes by itself

- **Page numbers.** Tables, images with a declared size, indents, notes and color themes are laid out better, so some books have a different number of pages. Saved positions still point to the same text; one saved with a color theme right after a table may open one page earlier. If you store page numbers, store positions instead.
- **Scroll mode.** Text appears as soon as the reading position is ready, instead of after the whole chapter. Scrolling past the text that is ready shows a placeholder until it arrives.
- **Jumps near the end of the book, in scroll mode.** The book ends before the requested line can reach the top. `resumePosition` is now the place you asked for, and `position` is still the top of the screen. To check where a jump went, use `resumePosition`.
- **Font, margins and rotation, in scroll mode.** The text at the top of the screen stays there, where it used to move back. Next to a floated image, `resumePosition` can be the line of text beside it.
- **Jumps during a fling.** `goTo`, `next()`, the table of contents and a search result now stop it. A finger dragging the text still wins.
- **`goTo` to what is already at the top, in scroll mode.** It used to do nothing if the line was cut off there. Now the line comes into full view.
- **Text the book hides.** Text a book moves far off screen is no longer shown, searched or spoken. A highlight saved on it is not drawn.
- **Taps and long presses.** Nothing changes until you turn on `doubleTapTargets` or `longPressTargets`.

The new features are in the guides: [enlarging images and tables, `alignment`, the end of the book](reading.md), [progress and chapter of any position](reading-position.md#chapter-and-progress-of-any-position), [long press on a link and `skippedChapters`](selection-highlights-notes.md). The [changelog](../../CHANGELOG.md) has every change.
