[Português](../pt-BR/reading-position.md)

# Reading position

A `DocumentPosition` points to a place in the book. Store it as JSON and pass it back to `open` to resume reading.

Two values hold a position, for two different jobs. `controller.value.resumePosition` is the place to resume: the position requested on `open` or `goTo` until the reader moves, then the start of the page (in `scroll` mode, the top of the screen). It stays put when the page is repaginated, so a change of font or size never throws it back to a page start. Read on pause, it gives the current place; `PositionSettled` is the moment to save it. `controller.value.position` is what is on screen right now (the start of the page; in `scroll` mode, the top of the viewport), for display. Save `resumePosition` to resume reading; `position` is for display.

## Save

Save on the `PositionSettled` event. It is emitted when the reading position comes to rest: at the end of a page turn, 200 ms after a scroll stops, and when a jump (`goTo`, a table-of-contents entry, speech reaching another page) lands. It carries the `position` to save and the `progress` of the book, from 0 to 1. Store the book's `contentFingerprint` with them, so a position is never applied to another edition.

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PositionSettled(:final position, :final progress)) {
    store(book.contentFingerprint, jsonEncode(position.toJson()), progress);
  }
});
```

Do not save on `PageChanged`. It reports the page on screen, so it also fires when the book opens (with the position the app passed in) and for every page a scroll passes through, and a position saved from it can lead the reader back to the start of the page instead of where they were. `PositionSettled` is not emitted on open, on background repagination (a font or size change), for a page turn that is undone before it finishes, or twice in a row for the same position. If the app writes to disk or to a server, debounce the writes in the app.

Also save when the app goes to the background, because the reader may be in the middle of a gesture. Read `resumePosition` at that moment. Keep the `AppLifecycleListener` and call its `dispose()` when you no longer need it. To add up reading time along with the position, see [Active reading time](reading.md#active-reading-time). On desktop the app is hidden rather than paused, so handle both `onPause` and `onHide`:

<!-- snippet: reading_position.dart#flush -->
```dart
void save() {
  final state = controller.value;
  final position = state.resumePosition;
  if (position != null) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      state.progress,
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
await controller.open(book, at: position);
```

`DocumentPosition.fromJson` throws `InvalidPositionException` if the JSON is not a valid position; `jsonDecode` throws `FormatException` on broken text. In both cases the snippet opens at the start.

`open` checks the position against the book by the chapter's `href`. If the chapter is no longer in the spine (another edition of the book, for instance), the reader opens at the start of the nearest chapter and reports a `reader.positionMismatch` diagnostic (see [Diagnostics and errors](diagnostics-and-errors.md)).

## The format

```json
{"v": 1, "spine": 4, "href": "text/chapter4.xhtml", "node": 118, "offset": 37}
```

`v` is the format version, `spine` the chapter's index in the spine, `node` a node of the chapter's document tree and `offset` an offset inside that node's text, in UTF-16 code units. A position stays valid for the same book file, whatever the page size, font or theme. After an update of Galley, see [API stability](stability.md).

A position is exact for one book file. To keep a highlight or a place that must survive a new edition of the book, save a `TextAnchor` (the quoted text plus context), which Galley can find again: see [Re-anchoring highlights](selection-highlights-notes.md#re-anchoring-highlights).

The same type is used by `goTo`, `InternalLinkTapped.target` and the ends of selections and highlights.
