[Português](../pt-BR/reading-position.md)

# Reading position

A `DocumentPosition` points to a place in the book. `controller.value.position` is the start of the page on screen (in `scroll` mode, the top of the viewport). Store it as JSON and pass it back to `open` to resume reading.

## Save

Each `PageChanged` event carries the new position:

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PageChanged(:final position)) {
    store(jsonEncode(position.toJson()));
  }
});
```

To read it at any moment, for example when the app goes to the background:

<!-- snippet: reading_position.dart#current -->
```dart
final position = controller.value.position;
return position == null ? null : jsonEncode(position.toJson());
```

## Restore

<!-- snippet: reading_position.dart#restore -->
```dart
DocumentPosition? position;
if (saved != null) {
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
