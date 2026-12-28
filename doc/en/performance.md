[Português](../pt-BR/performance.md)

# Performance

## Frame budget

Galley aims to spend at most 4 ms of work per frame on the UI isolate. Layout and the preparation of painting run in slices that fit that budget, so page turns, scrolling and theme changes keep up with the screen. While a requested page is not ready, the current one stays on screen; after about 300 ms, `isRepaginating` turns `true` (see [Reading](reading.md)).

A chapter is laid out from its start. In `scroll` mode its text appears as soon as the reading position is ready, but opening a book, or jumping, deep inside a long chapter waits for everything before that point.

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

Measured on a release Android build (arm64) that uses the full reader, built-in hyphenation patterns included:

- **Worst case**, an app with nothing but a `Text` besides the reader: Galley adds about @@MEDIR@@ MiB of installed code (the uncompressed `libapp.so`).
- **A typical Material app** (`MaterialApp`, `Scaffold`, lists, dialogs, text fields), which already has most of the scrolling and gesture code the reader uses: about @@MEDIR@@ MiB installed.
- **Download** (the store compresses the APK): about @@MEDIR@@ MiB in the worst case and about @@MEDIR@@ MiB in the Material app.

Build your release app with `--obfuscate --split-debug-info=<dir>`: it drops symbol names and part of the stack-trace tables, which cuts Galley's share by roughly another @@MEDIR@@ MiB.

## Hyphenation

Galley has built-in patterns for Portuguese, English (US patterns, used for every English variant), Spanish, French and German (1996 spelling, also used for `de-1901` and `de-CH`). Text is hyphenated where the CSS says `hyphens: auto`, which the `hyphenation` preference can turn on or off (see [Themes and preferences](themes-and-preferences.md)). The language comes from the element's `lang`, otherwise from the book's language. Text in other languages is not hyphenated, and a `layout.hyphenationUnavailable` diagnostic says so.

A word wider than its line has to be split anyway, so it breaks at a syllable, with a hyphen, whatever `hyphens` and the preference say. Without patterns for the language, and in web addresses, e-mail addresses, numbers and code, it is split between characters, with no hyphen and without leaving a single letter alone where the line allows it. The inserted hyphen is not part of the text: selection, copy, search, speech and screen readers do not see it.

## Enlarged tables

`GalleyTableView` prepares the table in slices between frames, like the reader. Measured on a desktop computer in a profile (AOT) build, not on a phone:

- **1,800 cells**: 1.3 to 3.2 s to appear, most of it waiting between frames. Building the slowest frame took at most 7.3 ms, and memory grew by up to 13 MiB.
- **12,000 cells**: about 10 s to appear, with a single step of 63 to 70 ms, which can make an animation stutter once. We estimate that a step stops fitting in a frame at about 3,000 cells.

Show a progress indicator as the `placeholder`.

## Measurements

The benchmarks, their numbers (opening, page turns, scrolling, theme change, memory) and the size measurement are described in [`benchmark/README.md`](../../benchmark/README.md) (in Portuguese).
