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

Store the highlighted text alongside the positions: `anchorBetween` does it for you, saving the text and some of its context in a `TextAnchor`. Positions are exact for one book file only, while a `TextAnchor` can find the text again after the file changes.

## Re-anchoring highlights

Positions break when the book changes: a new edition, a corrected file, the same book from another source, or a highlight imported from another app that only kept the quoted text. A `TextAnchor` keeps the text (a `TextQuote` with a few characters before and after it) plus the positions and the chapter as hints, so Galley can find it again.

Save an anchor instead of the bare positions, and resolve the saved anchors when the book opens:

<!-- snippet: selection_highlights_notes.dart#reanchor -->
```dart
Future<String> saveAnchor(GalleyController controller, Highlight h) async {
  final anchor = await controller.anchorBetween(h.start, h.end);
  return jsonEncode(anchor.toJson());
}

Future<void> restoreHighlights(
  GalleyController controller,
  Map<String, String> savedJsonById, // highlight id -> saved anchor JSON
  Map<String, HighlightStyle> styleById, // the app's own data
) async {
  // Two highlights can share the same range, so one anchor can have
  // several ids.
  final idsByAnchor = <TextAnchor, List<String>>{};
  for (final entry in savedJsonById.entries) {
    final anchor = TextAnchor.fromJson(jsonDecode(entry.value));
    (idsByAnchor[anchor] ??= []).add(entry.key);
  }
  final restored = <Highlight>[];
  await for (final result in controller.resolveAnchors(idsByAnchor.keys)) {
    final start = result.start;
    final end = result.end;
    // notFound: keep the saved anchor. If `result.skippedChapters` is empty,
    // ask the user what to do; if not, try again the next time the book opens.
    if (start == null || end == null) continue;
    // With a non-empty `result.skippedChapters` this may be another copy of
    // the text: show it, but do not call `saveAnchor` for it.
    for (final id in idsByAnchor[result.anchor]!) {
      restored.add(
        Highlight(id: id, start: start, end: end, style: styleById[id]!),
      );
    }
  }
  controller.highlights = restored;
}
```

`resolveAnchors` searches in the background and gives one `AnchorResolution` per anchor. Results arrive as each step of the search ends (the saved chapter first, then its neighbors, then the rest of the book), **not** in the order of the input: `AnchorResolution.anchor` tells which anchor a result belongs to. `resolveAnchor` is the same for a single anchor. What to do with each `status`:

- `exact`: the saved positions still match the text. Use `start` and `end` as they are.
- `relocated`: the text was found at a different place, with a single best match (even in the same chapter, at another offset). Use `start` and `end` and, if `skippedChapters` is empty, save the new anchor (`anchorBetween(start, end)`) so the next resolution is `exact`.
- `ambiguous`: the text appears in more than one place and the context does not decide. `start` and `end` are the place closest to the saved one; show the highlight, or ask the user to confirm.
- `notFound`: the text was not found (`start` and `end` are `null`). Keep the anchor and, if `skippedChapters` is empty, offer to remove it or to show its quoted text.

Check `skippedChapters` before saving anything. It lists the chapters (spine indices) searched for that anchor that could not be read, such as one whose file is missing or above the size limits; it is always empty for `exact`. When it is not empty the answer is incomplete, because the text may be in one of those chapters: `notFound` does not mean the text is gone, and `relocated` or `ambiguous` may point to another copy of it. You can show the place found, but keep the saved anchor as it is and resolve it again the next time the book opens; a chapter above the size limits only opens with higher `ZipLimits`. The first time a chapter brings the worker down in a session, Galley repeats the request; the second time, the chapter goes into the list.

An empty list means that no chapter searched failed to be read. It does not prove that the text is gone: a damaged file that can still be opened counts as read, and part of its text may be missing. So never delete a highlight on `notFound` alone; let the user decide.

The quote ignores extra spaces and soft hyphens, crosses paragraphs and inline images, and, when it is not found as written, ignores case and accents too. A very short and common quote (a single word, say) that occurs more than 64 times in a chapter is reported as `ambiguous`. If a quote is edited in the middle (a long passage with a corrected word), it is not found: Galley matches the whole quote.

`TextAnchor.toJson` is a stable format, saved with `"v": 1`; see [API stability](stability.md). A `TextAnchor` is a plain data value; only the controller reads the book.

### Migrating offset-based highlights

If your app saved highlights as a start position and a length (or just the text), build an anchor from the text, resolve it, and turn the result into a full anchor:

<!-- snippet: selection_highlights_notes.dart#migrate -->
```dart
enum Migration {
  /// Save the new anchor in place of the old highlight.
  found,

  /// Not found in any chapter: keep the old highlight and ask the user.
  notFound,

  /// Some chapters could not be read, so there is no answer yet: keep the old
  /// highlight and migrate it the next time the book opens.
  unknown,
}

/// The anchor is null unless the result is [Migration.found].
Future<(Migration, TextAnchor?)> migrateOffsetHighlight(
  GalleyController controller, {
  required String savedText,
  String before = '',
  String after = '',
  int? spineIndex,
}) async {
  final found = await controller.resolveAnchor(
    TextAnchor.fromQuote(
      TextQuote(savedText, prefix: before, suffix: after),
      spineIndex: spineIndex,
    ),
  );
  // First of all: even a place that was found may be the wrong one.
  if (found.skippedChapters.isNotEmpty) return (Migration.unknown, null);
  final start = found.start;
  if (start == null) return (Migration.notFound, null);
  // Check `found.status` before saving: `ambiguous` is only the closest of
  // several places.
  final end = await controller.positionAfter(start, savedText.length);
  return (Migration.found, await controller.anchorBetween(start, end));
}
```

The result separates the three cases, and none of them deletes the old highlight: replace it on `found`, ask the user on `notFound`, and leave it alone on `unknown`.

`TextAnchor.fromQuote` has no positions, so the first step skips the `exact` check and searches directly; `spineIndex`, `href` and `progression` (the place within the chapter, 0 to 1) are optional hints. `positionAfter` counts the characters of the reading text: images do not count, a paragraph break counts as one and a chapter change as none. For a long passage, the counts of your old format may drift from these, and the end of the highlight can land a little before or after the original; check long passages if the exact end matters.

## Exchanging highlights with other readers

A `TextAnchor` can be exported to, and imported from, two common formats: a Readium Locator (`toReadiumLocator`, `TextAnchor.fromReadiumLocator`) and the target of a W3C Web Annotation (`toWebAnnotationTarget`, `TextAnchor.fromWebAnnotationTarget`). The two directions take and give plain JSON maps, so you handle `jsonEncode` and `jsonDecode` yourself.

<!-- snippet: selection_highlights_notes.dart#interop -->
```dart
Map<String, Object?> exportForOtherReaders(TextAnchor anchor) {
  // Needs an anchor with `href`, as `anchorBetween` makes. For a Web
  // Annotation, use `anchor.toWebAnnotationTarget(source: chapterUri)`.
  return anchor.toReadiumLocator(title: 'Chapter 3', totalProgression: 0.42);
}

Stream<AnchorResolution> importFromOtherReader(
  GalleyController controller,
  String json,
) {
  // Throws `InvalidPositionException` if the JSON is not a usable Locator.
  final anchor = TextAnchor.fromReadiumLocator(jsonDecode(json));
  // The imported anchor has no positions: resolve it before using it.
  return controller.resolveAnchors([anchor]);
}
```

These four methods are **experimental** (`@experimental`): they can change in any release, patches included, and they have not yet been checked against exports from other readers. See [API stability](stability.md).

What travels: the quoted text with its prefix and suffix, and, for a Locator, the chapter `href` and the progression within the chapter (and the progression in the whole book, if you pass it). What does not travel: positions. The other app counts characters its own way, so an imported anchor comes with no positions (like `TextAnchor.fromQuote`), and the exported `href` is the one the anchor has, which may not match how the other app names its chapters. For a Web Annotation, `source` is the address of the chapter in the other tool and you provide it; its model expects an absolute IRI. On import, `source` is not read, so the anchor has no `href`.

Resolve imported anchors with `resolveAnchors` (or `resolveAnchor`), as in [Re-anchoring highlights](#re-anchoring-highlights): the quote finds the text, and `href` and the progression act as hints. Invalid input throws `InvalidPositionException`; exporting an anchor with no `href` as a Locator throws `StateError`.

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
- `InternalLinkTapped`: a link to another place in the book; call `goTo` if you want to follow it. The number that opens a note and leads back to the text also arrives this way, unless it is not clear which of the two is the note: then it is a `NoteTapped` too.
- `ExternalLinkTapped`: a link out of the book.

Events that come from inside an open note have `fromNote: true`, and those from an enlarged table (see [Reading](reading.md#tables)) have `fromTable: true`. A tap while a selection is active only clears the selection.

### Long press on a link

By default, holding a link selects its word, like any other text. To show where a link leads before the reader leaves the page, ask for `LinkLongPressed`:

<!-- snippet: selection_highlights_notes.dart#link-long-press -->
```dart
Widget readerWithLinkMenu(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    longPressTargets: const {LongPressTarget.link},
  );
}

StreamSubscription<ReaderEvent> listenToHeldLinks(
  GalleyController controller, {
  required void Function(ReaderNote note) showNote,
  required void Function(Uri uri, Rect anchorRect) showAddressMenu,
  required void Function(DocumentPosition target, Rect anchorRect) showGoTo,
}) {
  return controller.events.listen((event) {
    if (event case LinkLongPressed(:final link, :final anchorRect)) {
      switch (link) {
        case NoteLink(:final note):
          showNote(note);
        case ExternalLink(:final uri):
          showAddressMenu(uri, anchorRect);
        case InternalLink(:final target):
          showGoTo(target, anchorRect);
      }
    }
  });
}
```

The event comes while the finger is still down, and releasing it does not open the link. Galley does not navigate, open or show anything: the menu, the bubble and the vibration belong to your app. `GalleyNoteView` and `GalleyTableView` have the same `longPressTargets`, and each widget only answers if you turn it on there; their events have `fromNote: true` or `fromTable: true`.

- `link.text` is the text of the link or, without any, the alternative text of its images. It can be empty.
- `anchorRect` is in the coordinates of the widget that received the gesture. The `anchorRect` of a `ReaderNote` is always in those of the `GalleyReader`, so use the one in the event to place something next to the link.
- To offer "Select text", call `controller.select(link.start, link.end)`.
- To select the text of a link with a finger, the reader starts from a word next to it and drags the handle. While a selection is active, holding a link selects, as before.
- Screen readers get a long press action on the links.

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
