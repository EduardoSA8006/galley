[Português](../pt-BR/diagnostics-and-errors.md)

# Diagnostics and errors

Galley tells apart two kinds of problems:

- **Errors** stop an operation: opening a file that is not an EPUB, reading a closed book. They are thrown as a `GalleyException`.
- **Diagnostics** are problems Galley works around: a malformed tag, a CSS property it does not support, an unreadable image. The book still opens and reads; each problem becomes a `Diagnostic`.

## Errors

`GalleyException` is the only exception type the package throws, apart from the JSON case below and programming errors (such as an offset out of range). Its subtypes:

| Exception | When |
|---|---|
| `NotAnEpubException` | The file does not exist, cannot be read or is not an EPUB. |
| `DrmProtectedException` | The book is DRM-protected; `algorithms` lists what was found. |
| `MissingPackageDocumentException` | The book has no readable package document. |
| `ArchiveLimitExceededException` | The file exceeds a limit of `ZipLimits` (size, number of entries, compression ratio). |
| `CorruptArchiveException` | Any other failure reading the file. |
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
      NotAnEpubException() => 'This file is not an EPUB.',
      DrmProtectedException() => 'This book is DRM-protected.',
      _ => 'This book could not be opened.',
    });
    return null;
  }
}
```

`GalleyException` is `sealed` and may gain subtypes in a minor version; the `_` branch above covers them (see [API stability](stability.md)).

Once the book is in a `GalleyController`, most failures no longer throw:

- `controller.open` never throws; a failure arrives in the state as `ReaderFailed` (see [Reading](reading.md)).
- A search reports its errors to `onError` of `results` and to `done` (see [Search](search.md)).
- `sentencesFrom` and `next` throw, as described in [Text to speech](text-to-speech.md).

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
