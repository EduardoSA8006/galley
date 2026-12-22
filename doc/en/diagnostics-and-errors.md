[Português](../pt-BR/diagnostics-and-errors.md)

# Diagnostics and errors

Galley tells apart two kinds of problems:

- **Errors** stop an operation: opening a file that is not an EPUB, reading a closed book. They are thrown as a `GalleyException`.
- **Diagnostics** are problems Galley works around: a malformed tag, a CSS property it does not support, an unreadable image. The book still opens and reads; each problem becomes a `Diagnostic`.

## Errors

`GalleyException` is the only exception type the package throws, apart from the JSON case below and programming errors (such as an offset out of range). Its subtypes:

| Exception | When |
|---|---|
| `BookFileUnavailableException` | The file does not exist or cannot be read, when opening or later, with the book open. |
| `NotAnEpubException` | The file was read and is not an EPUB. |
| `DrmProtectedException` | The book is DRM-protected; `algorithms` lists what was found. |
| `MissingPackageDocumentException` | The book has no readable package document. |
| `ArchiveLimitExceededException` | The file exceeds a limit of `ZipLimits` (size, number of entries, compression ratio, size of a chapter's XHTML, number of nodes in a chapter's tree). |
| `CorruptArchiveException` | The file was read and its content is damaged. |
| `ResourceNotFoundException` | `book.resource` was asked for a path that is not in the book. |
| `BookClosedException` | The book was used after `close`. |
| `WorkerFailedException` | The layout worker failed; `fatal` says whether the reader became unusable or only one chapter was lost. |
| `InvalidPositionException` | The position does not exist in the book. |

`EpubBook.open`, `EpubBook.fromBytes` and `EpubBook.readInfo` throw:

<!-- snippet: diagnostics_and_errors.dart#open-errors -->
```dart
Future<EpubBook?> openOrExplain(
  String path,
  void Function(String message) showError,
) async {
  try {
    return await EpubBook.open(path);
  } on GalleyException catch (error) {
    showError(switch (error) {
      BookFileUnavailableException() => 'The file could not be read.',
      NotAnEpubException() => 'This file is not an EPUB.',
      DrmProtectedException() => 'This book is DRM-protected.',
      _ => 'This book could not be opened.',
    });
    return null;
  }
}
```

`BookFileUnavailableException` says nothing about the content: the file may be a valid EPUB that was moved, or that the app has no access to. Offer to locate the file again rather than to remove the book. `path` is the path given to `open`, and `cause` is the original error, normally from `dart:io`: a `PathNotFoundException` when the file does not exist, a `PathAccessException` when access was denied. `EpubBook.fromBytes` never throws it. The layout worker opens the file again, so a file that disappears between `EpubBook.open` and `controller.open` arrives as the `error` of `ReaderFailed`. If it disappears later and the worker cannot be restarted, the `error` is a `WorkerFailedException`, without the reason.

Before 0.3.0, a file that was missing or could not be opened was a `NotAnEpubException`, and a read that failed once the file was open, even during `EpubBook.open` or `EpubBook.readInfo`, was a `CorruptArchiveException`. Code that catches those types for these cases must also handle `BookFileUnavailableException`.

`GalleyException` is `sealed` and may gain subtypes in a minor version; the `_` branch above covers them (see [API stability](stability.md)).

Once the book is in a `GalleyController`, most failures no longer throw:

- `controller.open` never throws; a failure arrives in the state as `ReaderFailed` (see [Reading](reading.md)).
- A search reports its errors to `onError` of `results` and to `done` (see [Search](search.md)).
- `sentencesFrom` and `next` throw, as described in [Text to speech](text-to-speech.md).

### A chapter the worker cannot handle

Layout runs in a worker isolate, which Galley supervises. Each request to the worker has a deadline that starts when it is sent: 15 s, plus 4 s per MiB of the chapter's XHTML (at most 90 s; four times as long in debug builds). The deadline stops while the app is not in the foreground and starts over, in full, when it comes back.

- A chapter whose request hangs past the deadline, or takes the worker down, is retried once on a new worker. If it fails again, the chapter becomes unavailable for the rest of the session: its requests fail with `WorkerFailedException(fatal: false)`, the reader stays `ReaderReady` and the rest of the book keeps working. Text to speech, search and statistics skip the chapter (see [Text to speech](text-to-speech.md)). Opening the book again starts over.
- A chapter above `ZipLimits.maxContentDocumentSize` (64 MiB) or `ZipLimits.maxDocumentNodes` (4,000,000) fails with `ArchiveLimitExceededException` and becomes unavailable at once, without bringing the worker down.

Related diagnostics:

| Code | Severity | When |
|---|---|---|
| `reader.workerTimedOut` | warning | A request passed its deadline; the message names the chapter and the kind of request. The worker is then restarted. |
| `reader.workerRestarted` | warning | A new worker is up after the previous one went down. It is emitted when the new worker starts, not when the old one fails, so with the app in the background it waits for the return. |
| `reader.workerFailed` | error | The reader gave up (`ReaderFailed`): see below. |

`reader.workerFailed` is reported in two cases only: the worker went down a fifth time with no chapter to blame (while idle, on a request that is not tied to a chapter, or when a new worker fails to start; the first four are tolerated, with waits of 0, 250 ms, 1 s and 2 s before each restart), or 12 chapters became unavailable in the same session, which marks the book as corrupted. Running out of memory still takes the whole app down.

### Chapters shown as a notice

When the document of a chapter cannot be loaded (one of the two cases above, or a resource of the book that is missing or cannot be read), the reader shows a notice in its place (see [Reading](reading.md#chapters-that-cannot-be-opened)) and reports `layout.chapterUnavailable` (warning), with `location` `spine[n]`. That diagnostic is the signal for the app. It is also reported when only the fonts or images of a chapter cannot be read; such a chapter still has 0 pages and no notice.

## JSON

`EpubInfo.fromJson` and `EpubMetadata.fromJson` throw `FormatException` on invalid data: the one documented exception to the rule above (see [Metadata and shelf](metadata-and-shelf.md)). `DocumentPosition.fromJson` throws `InvalidPositionException`. `jsonDecode` itself throws `FormatException` on broken text.

## Diagnostics

A `Diagnostic` has a `severity` (`info`, `warning` or `error`), a `code`, a `message` and, when there is one, a `location` (a path inside the book). Match on `code`, using the constants of `DiagnosticCodes`; the `message` is meant for people.

### The book's diagnostics

Problems found while opening the book and reading its files collect in `book.diagnostics`:

<!-- snippet: diagnostics_and_errors.dart#book -->
```dart
for (final diagnostic in book.diagnostics) {
  debugPrint('${diagnostic.severity.name} ${diagnostic.code}');
}
```

To receive them as they happen, pass a `DiagnosticSink` to `EpubBook.open` (or `fromBytes`, `readInfo`) as `diagnostics`. `EpubInfo.diagnostics` has the ones found by `readInfo`.

### The reader's diagnostics

Problems found while laying out and showing the book (documents, CSS, images, fonts, preferences, saved positions) go to the sink passed to the `GalleyController`. Without one, they are discarded.

<!-- snippet: diagnostics_and_errors.dart#sink -->
```dart
final diagnostics = CollectingDiagnosticSink();
final controller = GalleyController(diagnostics: diagnostics);
diagnostics.stream
    .where((diagnostic) => diagnostic.severity == DiagnosticSeverity.error)
    .listen((diagnostic) => debugPrint('$diagnostic'));
```

- `CollectingDiagnosticSink` keeps them in `diagnostics` and also emits them on `stream`.
- At most 20 diagnostics per code reach the sink; the rest becomes a single summary, sent on `dispose` or on the next `open`.
- A sink that throws does not bring the reader down.

Your own sink implements `report`:

<!-- snippet: diagnostics_and_errors.dart#custom-sink -->
```dart
class PositionMismatchSink implements DiagnosticSink {
  PositionMismatchSink(this.onMismatch);

  final VoidCallback onMismatch;

  @override
  void report(Diagnostic diagnostic) {
    if (diagnostic.code == DiagnosticCodes.readerPositionMismatch) {
      onMismatch();
    }
  }
}
```

New codes may appear in any release; existing codes keep their names and values (see [API stability](stability.md)).

## Third-party notices

Galley bundles hyphenation patterns, Unicode data and rendering rules from the HTML standard, each under its own license. When your app creates its first `GalleyController`, these notices are registered with Flutter's `LicenseRegistry`, once, and appear in `showLicensePage`. An app that only uses `EpubBook`, without a controller, registers nothing: the notices are in the package's [`NOTICE`](../../NOTICE) file.
