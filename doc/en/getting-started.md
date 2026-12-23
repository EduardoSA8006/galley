[Português](../pt-BR/getting-started.md)

# Getting started

Galley shows an EPUB inside a Flutter widget: you open the file as an `EpubBook`, hand it to a `GalleyController`, and put a `GalleyReader` on screen.

## Install

```sh
flutter pub add galley
```

Galley runs on Android, iOS, Linux, macOS and Windows. Web is not supported.

## Open a book

In the `State` of your reader screen, create the controller, open the file and pass the book to the controller:

<!-- snippet: getting_started.dart#open -->
```dart
final _controller = GalleyController();
late final Future<EpubBook> _book;
GalleyException? _error;

@override
void initState() {
  super.initState();
  _book = EpubBook.open(widget.path);
  unawaited(_open());
}

Future<void> _open() async {
  try {
    await _controller.open(await _book);
  } on GalleyException catch (error) {
    if (mounted) setState(() => _error = error);
  }
}
```

`EpubBook.open` throws a `GalleyException` when the file is not a readable EPUB (`BookFileUnavailableException`, `NotAnEpubException`, `DrmProtectedException`, ...); the screen keeps it in `_error` and shows it instead of the reader. For bytes already in memory, use `EpubBook.fromBytes`. Once the book is in the controller, failures no longer throw: they arrive in the state, as described in [Reading](reading.md).

## Show it

<!-- snippet: getting_started.dart#show -->
```dart
@override
Widget build(BuildContext context) {
  final error = _error;
  if (error != null) return Center(child: Text('$error'));
  return GalleyReader(controller: _controller);
}
```

`GalleyReader` fills the space it gets, measures it and reports it to the controller. The book is laid out for that size; rotation and resizing repaginate and keep the reading position.

## Close it

<!-- snippet: getting_started.dart#close -->
```dart
@override
void dispose() {
  _controller.dispose();
  unawaited(_book.then((book) => book.close(), onError: (_) {}));
  super.dispose();
}
```

The controller releases the reader; the book belongs to your app, so close it after disposing the controller. If the book never opened, there is nothing to close and the error is ignored.

## Next

- [Reading](reading.md): modes, page turns, transitions and failures.
- [Reading position](reading-position.md): resume where the reader stopped.
- [Themes and preferences](themes-and-preferences.md): colors, fonts and text settings.
- [Selection, highlights and notes](selection-highlights-notes.md).
- [Search](search.md).
- [Diagnostics and errors](diagnostics-and-errors.md): what can fail and how to tell.
- [Testing](testing.md): widget tests with the reader.
