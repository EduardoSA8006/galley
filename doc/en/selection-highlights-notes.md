[Português](../pt-BR/selection-highlights-notes.md)

# Selection, highlights and notes

## Selection

Galley handles the gestures: a long press selects a word, dragging extends it, and the handles adjust the ends (holding a handle at the edge turns the page). `GalleyReader(enableSelection: false)` turns the gestures off.

The current selection is `controller.selection`, a `ValueListenable<ReaderSelection?>` with `start`, `end`, `text`, `anchorRect` and `isAdjusting` (`true` while a handle is being dragged). A selection never crosses chapters and survives repagination; closing the book clears it.

From code:

<!-- snippet: selection_highlights_notes.dart#select -->
```dart
controller.select(start, end);
controller.clearSelection();
```

## Placing a menu

`anchorRect` is in the local coordinates of the `GalleyReader`. Put the reader in a `Stack` with `Positioned.fill` so those coordinates are the `Stack`'s, and position the menu in the same `Stack`:

<!-- snippet: selection_highlights_notes.dart#menu -->
```dart
Widget readerWithMenu(
  GalleyController controller,
  Widget Function(ReaderSelection selection) menu,
) {
  return Stack(
    children: [
      Positioned.fill(child: GalleyReader(controller: controller)),
      ValueListenableBuilder<ReaderSelection?>(
        valueListenable: controller.selection,
        builder: (context, selection, _) {
          if (selection == null ||
              selection.isAdjusting ||
              selection.anchorRect == Rect.zero) {
            return const SizedBox.shrink();
          }
          final rect = selection.anchorRect;
          return Positioned(
            left: rect.left,
            top: rect.bottom + 8,
            child: menu(selection),
          );
        },
      ),
    ],
  );
}
```

`anchorRect` is the union of the visible boxes of the selection, or `Rect.zero` when none of it is on screen. If the reader does not fill the `Stack`, offset the rectangle by the reader's position. The same applies to `HighlightTapped.anchorRect` and `ReaderNote.anchorRect`.

For other overlays, `controller.positionAt(point)` gives the book position under a point and `controller.rectsFor(start, end)` the boxes of a range, both in the same coordinates.

## Highlights

The app owns the highlights: it stores them and hands Galley the whole list, which Galley paints. `controller.highlights` is replaced, never edited in place, so adding or removing one means assigning a new list:

<!-- snippet: selection_highlights_notes.dart#highlights -->
```dart
void addHighlight(GalleyController controller, ReaderSelection selection) {
  controller.highlights = [
    ...controller.highlights,
    Highlight(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      start: selection.start,
      end: selection.end,
      style: const HighlightStyle.background(0x66FFEB3B),
    ),
  ];
  controller.clearSelection();
}

void removeHighlight(GalleyController controller, String id) {
  controller.highlights = [
    for (final highlight in controller.highlights)
      if (highlight.id != id) highlight,
  ];
}
```

- `id` is yours; tap events report it.
- `HighlightStyle.background(argb)` paints behind the text, `HighlightStyle.underline(argb)` underlines it.
- The last highlight in the list is drawn on top.
- A highlight lives in the chapter of its start; an end in another chapter is cut at the end of that chapter.

Assigning the list only repaints, without repagination.

Store the highlighted text alongside the positions. When the book file may have changed, compare it with `textBetween`:

<!-- snippet: selection_highlights_notes.dart#check -->
```dart
Future<bool> stillMatches(
  GalleyController controller,
  Highlight saved,
  String savedText,
) async {
  final text = await controller.textBetween(saved.start, saved.end);
  return text == savedText;
}
```

## Taps on highlights, notes and links

Galley does not act on taps; it reports them in `controller.events`, and the app decides:

<!-- snippet: selection_highlights_notes.dart#events -->
```dart
final subscription = controller.events.listen((event) {
  switch (event) {
    case HighlightTapped(:final ids, :final anchorRect):
      showHighlightMenu(ids, anchorRect);
    case NoteTapped(:final note):
      showNote(note);
    case InternalLinkTapped(:final target):
      unawaited(controller.goTo(target));
    case ExternalLinkTapped(:final uri):
      openExternal(uri);
    case _:
  }
});
```

- `HighlightTapped`: the `ids` of every highlight under the tap, topmost first, and an `anchorRect` for a menu.
- `NoteTapped`: a note call, with the `ReaderNote`.
- `InternalLinkTapped`: a link to another place in the book; call `goTo` if you want to follow it.
- `ExternalLinkTapped`: a link out of the book.

Events that come from inside an open note have `fromNote: true`. A tap while a selection is active only clears the selection.

## Notes

`GalleyNoteView` renders the note's content in the book's style, at the width the app gives it. Put it in your own container (a bottom sheet, a popup):

<!-- snippet: selection_highlights_notes.dart#note-view -->
```dart
Widget noteContent(GalleyController controller, ReaderNote note) {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: GalleyNoteView(controller: controller, note: note),
  );
}
```

The view sizes itself to the content, so give it a scrollable parent for long notes. A tap that is not on a link is consumed by the view; to dismiss a popup, use a barrier behind it. To jump to the note in the text, call `controller.goTo(note.target)`.

Notes are recognized by their markup (`epub:type="noteref"`, `role="doc-noteref"` and similar) or, in books without it, by a heuristic (a short superscript call or a back link); `note.detection` says which. A footnote that is marked up and referenced in the same file leaves the text flow and only shows in `GalleyNoteView`.
