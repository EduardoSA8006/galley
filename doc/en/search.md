[Português](../pt-BR/search.md)

# Search

`controller.search` searches the whole book, from the first chapter to the last, in the background: a page turn waits for at most one chapter of the search.

## Start a search

<!-- snippet: search.dart#start -->
```dart
final search = controller.search(
  query,
  options: const SearchOptions(maxResults: 200, highlightAll: true),
);
search.results.listen(hits.add, onError: showError);
```

`SearchOptions`:

- `matchCase` and `matchDiacritics`, both `false` by default: "acao" finds "ação" and "ABC" finds "abc". With any options, straight and typographic quotation marks match each other ("don't" finds "don’t"), single and double ones stay distinct, and the invisible characters U+200B, U+2060 and U+FEFF are ignored;
- `maxResults` (1000 by default): only the first results in book order are kept;
- `highlightAll`: paints every result on the visible pages, more faintly than the chosen one.

A new search cancels the previous one from the same controller.

## Results

`results` is a single-subscription stream with a buffer: listening after starting the search loses nothing. Results arrive in book order. Each `SearchHit` has the matched range (`start`, `end`), the `chapter` and an `excerpt` of about 120 characters, with the match at `matchStart`..`matchEnd`:

<!-- snippet: search.dart#hit -->
```dart
Widget hitTile(SearchHit hit) {
  final excerpt = hit.excerpt;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(hit.chapter.tocEntry?.label ?? ''),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: excerpt.substring(0, hit.matchStart)),
            TextSpan(
              text: excerpt.substring(hit.matchStart, hit.matchEnd),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: excerpt.substring(hit.matchEnd)),
          ],
        ),
      ),
    ],
  );
}
```

`hit.chapter` is the chapter of the start of the result, so two results in one file can have different ones. To group results by file, use `hit.spineIndex`.

To show how far into the book a result is, use `controller.progressOf(hit.start)`: see [Chapter and progress of any position](reading-position.md#chapter-and-progress-of-any-position).

If the user leaves the reader mid-search, `results` closes without an error. Only a failure of the background worker or of the reader reaches `onError`.

## Progress

`progress` updates once per chapter scanned:

<!-- snippet: search.dart#progress -->
```dart
Widget progressLine(GalleySearch search) {
  return ValueListenableBuilder<SearchProgress>(
    valueListenable: search.progress,
    builder: (context, progress, _) => Text(
      '${progress.chaptersDone}/${progress.chaptersTotal} · ${progress.found}',
    ),
  );
}
```

`done` completes with a `SearchSummary` when the search ends: `total` results, `truncated` when there were more than `maxResults`, `cancelled` when it was stopped. If the book closes first, `done` fails with `BookClosedException`; after a failure, with the same error that `results` delivered to `onError`:

<!-- snippet: search.dart#done -->
```dart
final SearchSummary summary;
try {
  summary = await search.done;
} on GalleyException {
  return;
}
report(summary.total, summary.truncated);
```

Nobody has to listen to `done`; its error is never reported as unhandled.

A chapter that cannot be read does not stop the search. `summary.skippedChapters` lists those chapters (spine indices), among the ones the search reached before it ended. If it is not empty, `total` may be lower than what the book contains: say so instead of "no results". An empty list means that none of them failed to be read; a damaged file that can still be opened counts as read, even if part of its text is missing.

## Showing a result

`showSearchHit` highlights the result and goes to its page if it is not in view; it completes when the page is on screen:

<!-- snippet: search.dart#show -->
```dart
await controller.showSearchHit(hit, alignment: 1 / 3);
```

In `scroll` mode, [`alignment`](reading.md#turning-pages) sets how far down the screen the result lands; without it, the result lands at the top. A result already in view does not move.

When the user closes the search:

<!-- snippet: search.dart#close -->
```dart
search.cancel();
controller.clearSearchHighlight();
```

The highlight colors are derived from the theme; `ReaderTheme.searchHighlight` overrides them (see [Themes and preferences](themes-and-preferences.md)).
