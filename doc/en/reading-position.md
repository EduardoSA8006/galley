[Português](../pt-BR/reading-position.md)

# Reading position

A `DocumentPosition` points to a place in the book. Store it as JSON and pass it back to `open` to resume reading.

Two values hold a position, for two different jobs. `controller.value.resumePosition` is the place to resume: the position requested on `open` or `goTo` until the reader moves, then the start of the page (in `scroll` mode, the top of the screen). It stays put when the page is repaginated, so a change of font or size never throws it back to a page start. In `scroll` mode, the text at the top of the screen also stays there; next to an image with text beside it, `resumePosition` can be the line of that text. Read on pause, it gives the current place; `PositionSettled` is the moment to save it. `controller.value.position` is what is on screen right now (the start of the page; in `scroll` mode, the top of the viewport), for display. Save `resumePosition` to resume reading; `position` is for display.

After a `goTo` with an [`alignment`](reading.md#turning-pages), in `scroll` mode, the two differ until the reader moves: `resumePosition` is the requested position, and `position` is the top of the screen, above it. The same happens after any jump near the end of the book, where the scrolling stops before the line reaches the top. The height on the screen is not part of the position, and its JSON does not have it. `controller.value.resumeAlignment` is that height: the `alignment` of the jump until the reader moves, then 0. Save it next to the position, as the snippets below do, and pass it back to `open`. Without it, the book opens with the line at the top.

## Save

Save on the `PositionSettled` event. It is emitted when the reading position comes to rest: at the end of a page turn, 200 ms after a scroll stops, and when a jump (`goTo`, a table-of-contents entry, speech reaching another page) lands. It carries the `position` to save. Store the book's `contentFingerprint` with it, so a position is never applied to another edition.

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PositionSettled(:final position)) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      controller.value.resumeAlignment,
    );
  }
});
```

Do not store `value.progress`, or the `progress` of the event: they only count the whole book once its page estimate has arrived, soon after opening; before that they can read 0 in the middle of the book, or be far from the right value. To record how far the reader got, from 0 to 1, ask `progressOf`, which returns `null` until then:

<!-- snippet: reading_position.dart#progress -->
```dart
void save() {
  // `null` until the estimate of the whole book arrives: store nothing.
  final position = controller.value.position;
  final progress = position == null ? null : controller.progressOf(position);
  if (progress != null) store(progress);
}

final subscription = controller.events.listen((event) {
  if (event is PositionSettled) save();
});
```

It is the progress at the start of the page, so it does not reach 1 at the end of the book. To mark a book as finished, use `BookEndReached` (see [The end of the book](reading.md#the-end-of-the-book)), not `progress` or `isLastPage`.

Do not save on `PageChanged`. It reports the page on screen, so it also fires when the book opens (with the position the app passed in) and for every page a scroll passes through, and a position saved from it can lead the reader back to the start of the page instead of where they were. `PositionSettled` is not emitted on open, on background repagination (a font or size change), for a page turn that is undone before it finishes, or twice in a row for the same position, even if only `resumeAlignment` changed; saving on pause and on close, below, covers that case. If the app writes to disk or to a server, debounce the writes in the app.

Also save when the app goes to the background, because the reader may be in the middle of a gesture, and when the reader screen closes, before the controller's `dispose()`: a `goTo` to the same position with another `alignment` changes `resumeAlignment` without a `PositionSettled`. Read `resumePosition` and `resumeAlignment` at those moments; for the progress, call the `save` of the snippet above too. Keep the `AppLifecycleListener` and call its `dispose()` when you no longer need it. To add up reading time along with the position, see [Active reading time](reading.md#active-reading-time). On desktop the app is hidden rather than paused, so handle both `onPause` and `onHide`:

<!-- snippet: reading_position.dart#flush -->
```dart
void save() {
  final position = controller.value.resumePosition;
  if (position != null) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      controller.value.resumeAlignment,
    );
  }
}

return AppLifecycleListener(onPause: save, onHide: save);
```

To read the position to save at any other moment:

<!-- snippet: reading_position.dart#current -->
```dart
final position = controller.value.resumePosition;
return position == null ? null : jsonEncode(position.toJson());
```

## Restore

Compare the saved fingerprint with `book.contentFingerprint` before passing `at`; if they differ, open at the start.

<!-- snippet: reading_position.dart#restore -->
```dart
DocumentPosition? position;
if (saved != null && savedFingerprint == book.contentFingerprint) {
  try {
    position = DocumentPosition.fromJson(jsonDecode(saved));
  } on FormatException {
    position = null;
  } on InvalidPositionException {
    position = null;
  }
}
await controller.open(book, at: position, alignment: savedAlignment);
```

`DocumentPosition.fromJson` throws `InvalidPositionException` if the JSON is not a valid position; `jsonDecode` throws `FormatException` on broken text. In both cases the snippet opens at the start.

`savedAlignment` is the `resumeAlignment` stored with the position; pass 0 for a position saved without one. It is a fraction of the screen, so on another screen size or with another font size the line opens at the same fraction, not at the same distance in pixels. It only has effect in `scroll` mode, and `open` ignores it without `at` or when the book no longer has the chapter or the element of the position. An offset past the end of the text becomes the end of it, and the height still applies.

`open` checks the position against the book by the chapter's `href`. If the chapter is no longer in the spine (another edition of the book, for instance), the reader opens at the start of the nearest chapter and reports a `reader.positionMismatch` diagnostic (see [Diagnostics and errors](diagnostics-and-errors.md)).

## Chapter and progress of any position

A list of bookmarks, highlights or search results can show the chapter and the progress of each item without going there. `chapterOf` gives the chapter with its table-of-contents entry, and `progressOf` the progress in the book, from 0 to 1, by the same calculation as `controller.value.progress`:

<!-- snippet: reading_position.dart#places -->
```dart
Widget bookmarkList(
  GalleyController controller,
  List<DocumentPosition> bookmarks,
) {
  // Rebuilds when the page estimate arrives and when the layout completes.
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) => ListView(
      children: [
        for (final bookmark in bookmarks)
          Text(
            [
              controller.chapterOf(bookmark)?.tocEntry?.label ?? '',
              if (controller.progressOf(bookmark) case final progress?)
                '${(progress * 100).floor()}%',
            ].join(' · '),
          ),
      ],
    ),
  );
}
```

Both return `null` while there is no answer, except for the guess described in the third item:

- `progressOf` is `null` until the page estimate of the whole book arrives, soon after opening. The controller notifies its listeners then, and again when the whole book is laid out (`layoutComplete`): ask again at both moments, as the snippet does. In between, `pageIsEstimate` is `true` and the value is an estimate, which can get more precise without a notification; a list on screen may be slightly behind until the layout completes.
- `chapterOf` does not wait for the layout: it answers as soon as the book is open. Its `tocEntry` can be `null` for a moment after that, in a file whose entries have a fragment (`chapter.xhtml#part2`) and that has not been read yet. The controller notifies its listeners when all files have been read. If the reader fails before that, it stays `null` in the files not read.
- A file with no entry takes the last one of the closest earlier file that has any. While that file has not been read, `chapterOf` gives a guess, not `null`: its last entry in the order of the table of contents. If that order is not the order of the text, the name can be wrong until the file is read, or for good if the reader fails first. When the book opens in such a file, the same goes for `value.chapter`.
- Both are `null` with no book open, while one is opening, and for a position that is not in the book. The `href` of the position wins over its index, as in `goTo`; an unknown `href` gives `null`, not the nearest chapter.

`chapterOf` gives the chapter of the exact text at the position. For `value.position`, the top of the page, it can be the chapter before `value.chapter`, which is the one that starts on the page: see [The current chapter](reading.md#the-current-chapter).

What to expect from the number:

- The precision is one page (one screen in `scroll` mode). The last page is below 1, because the pages *before* the position are counted; an empty chapter at the end of the book gives the last page.
- Every position in a chapter not laid out yet gives the progress of the start of that chapter. The difference shows once the chapter is laid out in the background.
- With the reader at rest, `progressOf(value.position!)` equals `value.progress`. In `spread` mode that is the first page of the pair: a position on the second page gives one page more. In `scroll` mode, `value.progress` is that of the top of the screen, so the target of a jump that could not reach the top gives a little more.

Neither method navigates, emits events or loads a chapter.

## The format

```json
{"v": 1, "spine": 4, "href": "text/chapter4.xhtml", "node": 118, "offset": 37}
```

`v` is the format version, `spine` the chapter's index in the spine, `node` a node of the chapter's document tree and `offset` an offset inside that node's text, in UTF-16 code units. A position stays valid for the same book file, whatever the page size, font or theme. After an update of Galley, see [API stability](stability.md).

A position is exact for one book file. To keep a highlight or a place that must survive a new edition of the book, save a `TextAnchor` (the quoted text plus context), which Galley can find again: see [Re-anchoring highlights](selection-highlights-notes.md#re-anchoring-highlights).

The same type is used by `goTo`, `InternalLinkTapped.target` and the ends of selections and highlights.
