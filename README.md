<p align="center">
  <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/logo/galley-logo.svg" alt="Galley" width="160">
  <br><a href="https://github.com/EduardoSA8006/galley/blob/main/README.pt-BR.md">Português</a>
</p>

# Galley

A native EPUB reader for Flutter, with no WebView.

Galley lays out and paints books itself, in pure Dart, straight onto Flutter's canvas. It is fast and lightweight, and handles many languages and scripts: built-in hyphenation, right-to-left text and pages, CJK and ruby.

## Features

- EPUB 2 and EPUB 3, with malformed books opened whenever possible and problems reported as diagnostics.
- Own CSS engine, layout and pagination: single page, two-page spread and continuous scroll.
- Reader preferences: themes, app fonts, size, spacing, alignment and margins, applied without losing the position.
- Selection, highlights, footnotes in the book's own style, and link handling.
- Full-text search in the background, ignoring case and accents.
- Sentences in reading order for text-to-speech, with the page following the voice.
- Typed metadata and covers, plus a quick `readInfo` for bookshelves with a stable JSON format.
- Reading positions you can save as JSON and restore later.

## Quick start

```sh
flutter pub add galley
```

<!-- snippet: quick_start.dart#quick-start -->
```dart
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

class BookReader extends StatefulWidget {
  const BookReader({super.key, required this.path});
  final String path;

  @override
  State<BookReader> createState() => _BookReaderState();
}

class _BookReaderState extends State<BookReader> {
  final _controller = GalleyController();
  late final Future<EpubBook> _book = EpubBook.open(widget.path);

  @override
  void initState() {
    super.initState();
    // Opening can throw a GalleyException: see the getting-started guide.
    _book.then(_controller.open);
  }

  @override
  void dispose() {
    _controller.dispose();
    _book.then((book) => book.close(), onError: (_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GalleyReader(controller: _controller);
}
```

## Platforms

Android, iOS, Linux, macOS and Windows. Web is not supported.

## Status

Beta (0.x): breaking changes only when the minor version changes (0.1 → 0.2), always listed in the changelog. See the [stability policy](https://galley.eduardoalves.online/docs/en/stability/).

## Links

- Documentation: [guides](https://galley.eduardoalves.online/docs/en/) (also [on GitHub](https://github.com/EduardoSA8006/galley/blob/main/doc/en/README.md))
- [API reference](https://pub.dev/documentation/galley/latest/)
- [Website](https://galley.eduardoalves.online)
- [Example app](https://github.com/EduardoSA8006/galley/tree/main/example)
- [Contributing](https://github.com/EduardoSA8006/galley/blob/main/CONTRIBUTING.md)

## License

BSD-3-Clause, see [LICENSE](https://github.com/EduardoSA8006/galley/blob/main/LICENSE). Galley bundles third-party material (hyphenation patterns, Unicode data, WHATWG rendering rules) under their own licenses, listed in [NOTICE](https://github.com/EduardoSA8006/galley/blob/main/NOTICE). Once your app creates a `GalleyController`, these notices also appear in Flutter's `showLicensePage`.
