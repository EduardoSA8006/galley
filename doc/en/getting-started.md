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
EpubBook? _book;

@override
void initState() {
  super.initState();
  unawaited(_open());
}

Future<void> _open() async {
  final book = await EpubBook.open(widget.path);
  if (!mounted) {
    await book.close();
    return;
  }
  _book = book;
  await _controller.open(book);
}
```

`EpubBook.open` throws a `GalleyException` when the file is not a readable EPUB (`NotAnEpubException`, `DrmProtectedException`, ...). For bytes already in memory, use `EpubBook.fromBytes`. Once the book is in the controller, failures no longer throw: they arrive in the state, as described in [Reading](reading.md).

## Show it

<!-- snippet: getting_started.dart#show -->
```dart
@override
Widget build(BuildContext context) {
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
  final book = _book;
  if (book != null) unawaited(book.close());
  super.dispose();
}
```

The controller releases the reader; the book belongs to your app, so close it after disposing the controller.

## Next

- [Reading](reading.md): modes, page turns, transitions and failures.
- [Reading position](reading-position.md): resume where the reader stopped.
- [Themes and preferences](themes-and-preferences.md): colors, fonts and text settings.
- [Selection, highlights and notes](selection-highlights-notes.md).
- [Search](search.md).
