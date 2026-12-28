<p align="center">
  <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/logo/galley-logo.svg" alt="Galley" width="160">
  <br><a href="https://github.com/EduardoSA8006/galley/blob/main/README.pt-BR.md">Português</a>
  <br><br><a href="https://pub.dev/packages/galley"><img alt="pub.dev version" src="https://img.shields.io/pub/v/galley.svg"></a> <a href="https://pub.dev/packages/galley/score"><img alt="pub points" src="https://img.shields.io/pub/points/galley"></a> <a href="https://github.com/EduardoSA8006/galley/actions/workflows/ci.yml"><img alt="CI status" src="https://github.com/EduardoSA8006/galley/actions/workflows/ci.yml/badge.svg?branch=main"></a> <a href="https://github.com/EduardoSA8006/galley/blob/main/LICENSE"><img alt="License: BSD-3-Clause" src="https://img.shields.io/badge/license-BSD--3--Clause-blue.svg"></a> <a href="https://pub.dev/packages/galley"><img alt="Supported platforms" src="https://img.shields.io/badge/platforms-android%20%7C%20ios%20%7C%20linux%20%7C%20macos%20%7C%20windows-informational"></a>
</p>

# Galley

A native EPUB reader for Flutter, with no WebView.

Galley lays out and paints books itself, in pure Dart, straight onto Flutter's canvas, and handles many languages and scripts: built-in hyphenation, right-to-left text and pages, CJK and ruby.

<p align="center"><img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/arabic-rtl.webp" alt="Arabic text laid out right to left, with the title and three paragraphs" width="200"> <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/cjk-ruby.webp" alt="Japanese text with furigana ruby above the kanji, in the opening of I Am a Cat" width="200"><br><img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/highlights.webp" alt="English text with hyphenated lines, one phrase highlighted and another underlined" width="200"> <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/dark-theme.webp" alt="The same English page in a dark theme, justified and hyphenated" width="200"></p>

## Features

- EPUB 2 and EPUB 3, with malformed books opened whenever possible and problems reported as diagnostics.
- Own CSS engine, layout and pagination: single page, two-page spread and continuous scroll.
- Reader preferences: themes, app fonts, size, spacing, alignment and margins, applied without losing the position.
- Selection, highlights, footnotes in the book's own style, and link handling.
- Full-text search in the background, ignoring case and accents.
- Sentences in reading order for text-to-speech, with the page following the voice.
- Typed metadata and covers, plus `readInfo` for bookshelves with a stable JSON format: about @@MEDIR@@ ms per small book already in memory (300 books in @@MEDIR@@ ms on a GitHub Actions runner).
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
  late final Future<EpubBook> _book = EpubBook.open(widget.path)
    ..then((book) {
      if (mounted) _controller.open(book);
    }, onError: (_) {});

  @override
  void dispose() {
    _controller.dispose();
    _book.then((book) => book.close(), onError: (_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _book,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final Object error) => Center(child: Text('$error')),
      AsyncSnapshot(hasData: true) => GalleyReader(controller: _controller),
      _ => const Center(child: Text('Opening…')),
    },
  );
}
```

## Platforms

Android, iOS, Linux, macOS and Windows. Web is not supported. Galley reads reflowable books: fixed-layout (pre-paginated) EPUBs are reflowed as text, DRM-protected books fail to open with `DrmProtectedException`, scripts do not run, audio and video do not play, and MathML is not laid out as math.

## Status

Beta (0.x): breaking changes only when the minor version changes (0.3 → 0.4), always listed in the changelog. Only 0.3.x receives fixes; a 0.2.6 would come only for something serious. Coming from 0.2? See [From 0.2 to 0.3](https://galley.dudualves.com/docs/en/migrating-to-0-3/) and the [stability policy](https://galley.dudualves.com/docs/en/stability/).

## Links

- Documentation: [guides](https://galley.dudualves.com/docs/en/) (also [on GitHub](https://github.com/EduardoSA8006/galley/blob/main/doc/en/README.md))
- [API reference](https://pub.dev/documentation/galley/latest/)
- [Website](https://galley.dudualves.com)
- [Example app](https://github.com/EduardoSA8006/galley/tree/main/example)
- [Contributing](https://github.com/EduardoSA8006/galley/blob/main/CONTRIBUTING.md)

## License

BSD-3-Clause, see [LICENSE](https://github.com/EduardoSA8006/galley/blob/main/LICENSE). Galley bundles third-party material (hyphenation patterns, Unicode data, WHATWG rendering rules) under their own licenses, listed in [NOTICE](https://github.com/EduardoSA8006/galley/blob/main/NOTICE). Once your app creates a `GalleyController`, these notices also appear in Flutter's `showLicensePage`.
