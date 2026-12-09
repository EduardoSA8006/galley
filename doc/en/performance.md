[Português](../pt-BR/performance.md)

# Performance

## Frame budget

Galley aims to spend at most 4 ms of work per frame on the UI isolate. Layout and the preparation of painting run in slices that fit that budget, so page turns, scrolling and theme changes keep up with the screen. While a requested page is not ready, the current one stays on screen; after about 300 ms, `isRepaginating` turns `true` (see [Reading](reading.md)).

## The worker

Each book open in a `GalleyController` has its own long-lived worker isolate. It reads the chapter files, matches the CSS, computes the styles and builds the layout boxes; the UI isolate receives them and lays out and paints the pages, in slices.

- Prefer `EpubBook.open(path)` for large books: the worker reopens the file by its path. With `EpubBook.fromBytes`, the worker gets its own copy of the bytes, sent in 4 MiB pieces.
- The hyphenation patterns of a language are built once per process, off the UI isolate, the first time a book needs them.
- `EpubBook.readInfo` does not use the worker; to scan a library, run it with `Isolate.run` (see [Metadata and shelf](metadata-and-shelf.md)).

## Linux apps

By default, Flutter's GTK embedder runs the UI on the platform thread, and drawing the window costs 8 to 95 ms per frame. That shows up as jank in any app, not only in Galley. In your app's `linux/runner/my_application.cc`, right after `fl_dart_project_new()`, ask for a separate UI thread:

```c
fl_dart_project_set_ui_thread_policy(
    project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);
```

## App size

Galley adds about 3 MiB to a release Android APK (arm64) that uses the full reader. That includes the built-in hyphenation patterns.

## Hyphenation

Galley has built-in patterns for Portuguese, English (US patterns, used for every English variant), Spanish, French and German (1996 spelling, also used for `de-1901` and `de-CH`). Text is hyphenated where the CSS says `hyphens: auto`, which the `hyphenation` preference can turn on or off (see [Themes and preferences](themes-and-preferences.md)). The language comes from the element's `lang`, otherwise from the book's language. Text in other languages is not hyphenated, and a `layout.hyphenationUnavailable` diagnostic says so.

## Measurements

The benchmarks, their numbers (opening, page turns, scrolling, theme change, memory) and the size measurement are described in [`benchmark/README.md`](../../benchmark/README.md) (in Portuguese).
