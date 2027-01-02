[Português](../pt-BR/metadata-and-shelf.md)

# Metadata and shelf

## Book metadata

`book.metadata` is an `EpubMetadata`: the book's package metadata, typed, with the differences between EPUB 2 and EPUB 3 already resolved.

<!-- snippet: metadata_and_shelf.dart#metadata -->
```dart
String describe(EpubBook book) {
  final metadata = book.metadata;
  final authors = metadata.authors.map((author) => author.name).join(', ');
  final series = metadata.series;
  final number = series?.positionLabel ?? series?.position?.toString();
  return [
    metadata.title ?? '',
    authors,
    if (series != null) '${series.name} #${number ?? '?'}',
  ].join(' · ');
}
```

- `title`, `subtitle` and `sortTitle`; all titles are in `titles`.
- `authors` and `primaryAuthor`, as `EpubContributor` (`name`, `fileAs`, `roles`).
- `series`: the main series, with EPUB 3 collections and Calibre's `calibre:series` reconciled; `collections` has all of them.
- `language`, `publisher`, `date` and `isbn`.
- `descriptionText` is the synopsis as plain text; `description` keeps it as written, markup included.
- Anything without its own field stays in `meta`; `metaValue` reads it by property name.

Whatever the package can repeat is a list, never `null`; whatever is unique may be `null`.

## Cover

`book.cover` is only a reference to the cover image, resolved when the book opens, without reading the image. `readCover` reads the bytes and checks them against the actual image format:

<!-- snippet: metadata_and_shelf.dart#cover -->
```dart
Future<Widget?> coverOf(EpubBook book) async {
  try {
    final cover = await book.readCover();
    if (cover == null || !cover.isRaster) return null;
    return Image.memory(cover.bytes, fit: BoxFit.cover);
  } on BookFileUnavailableException {
    // The file could not be read now: do not save this as "no cover".
    return null;
  }
}
```

A missing or broken cover gives `null` and a `cover.*` diagnostic, never an exception. Only two cases throw: `BookClosedException` after `close`, and `BookFileUnavailableException` when the book's file can no longer be read. The second one does not mean that the book has no cover: do not save it as "no cover", and try again later. If it keeps failing with the book open, open the book again: a file on a memory card that was removed and put back usually needs that. `mediaType` comes from the bytes, `width` and `height` from the image header (`null` for SVG), and `isRaster` is `false` for SVG, which `Image.memory` cannot draw.

## Shelf

To list many books, `EpubBook.readInfo` reads only what a shelf needs (metadata, version, rendition, direction and cover) without the table of contents and without opening the book for reading. It opens and closes the file, even on error. It is pure Dart and its result can be sent between isolates, so you can run it off the UI isolate:

<!-- snippet: metadata_and_shelf.dart#read-info -->
```dart
Future<EpubInfo> scan(String path) {
  return Isolate.run(() async {
    try {
      return await EpubBook.readInfo(path, withCover: true);
    } on BookFileUnavailableException {
      // The image could not be read: keep the metadata, look for it later.
      // If the whole file cannot be read, this throws too.
      return EpubBook.readInfo(path);
    }
  });
}
```

- With `withCover: true`, `coverImage` carries the cover bytes; without it, only the `cover` reference.
- A DRM-protected book does not throw: `drmProtected` is `true`, the metadata is there and the cover is not read.
- The other failures throw the same `GalleyException`s as `EpubBook.open`. A `BookFileUnavailableException` means the file is missing or cannot be read, not that the book is bad (see [Diagnostics and errors](diagnostics-and-errors.md)). It is also thrown when the metadata was read and only the cover could not be. To keep the metadata, catch it and call `readInfo(path)` without `withCover`, as above: `coverImage` is then `null`, which does not mean "no cover". This does not help when what fails is the XHTML page that leads to the cover, because `readInfo(path)` reads it too.
- `EpubBook.readInfoFromBytes` does the same for a book already in memory.

## Save as JSON

<!-- snippet: metadata_and_shelf.dart#json -->
```dart
String encodeInfo(EpubInfo info) => jsonEncode(info.toJson());

EpubInfo? decodeInfo(String saved) {
  try {
    final json = jsonDecode(saved);
    return json is Map<String, Object?> ? EpubInfo.fromJson(json) : null;
  } on FormatException {
    return null;
  }
}
```

- The JSON has `v: 1` at the root. This format is stable: later versions of Galley read it (see [API stability](stability.md)). `fromJson(toJson(info))` equals `info`.
- `toJson` leaves out the cover bytes (`coverImage`) and the `diagnostics`; keep the cover image in your app's own storage.
- `fromJson` throws `FormatException` for invalid data, a missing or unknown version, or an unknown enum value. It is the only documented exception in the package that is not a `GalleyException` (see [Diagnostics and errors](diagnostics-and-errors.md)).
- `EpubMetadata` has the same `toJson` and `fromJson`.

## The book's key

Use `contentFingerprint` as the key of an edition, for example for a saved reading position or a layout cache. It is a string of 16 hex digits, available on `EpubInfo` (from `readInfo`) and on an open `EpubBook`.

<!-- snippet: metadata_and_shelf.dart#edition-key -->
```dart
Future<bool> isSameEdition(String path, String savedFingerprint) async {
  final info = await EpubBook.readInfo(path);
  return info.contentFingerprint == savedFingerprint;
}
```

- Compare the saved fingerprint with the book's before you restore a position. If they differ, the content changed and the position may no longer point to the same text.
- It identifies the content, not the file. Repacking the `.epub` (another zip order or compression) keeps it. Changing any resource listed in the manifest, or the package document (even only its metadata, the name of an item or the order of the manifest), changes it. Files outside the manifest are ignored.
- It is computed only from the zip's central directory (the checksum and size of the package document and of each manifest resource, in manifest order), without reading any of the book's bytes, so it is cheap. It is stable across versions of Galley, but it is not cryptographic and it is not a primary key: it does not deduplicate your shelf, and two different books can share one only by a checksum or hash collision.
- In `EpubInfo` it is optional (`null`) only for summaries saved as JSON before the field existed; the key is optional in JSON v1, which does not change.
- `metadata.releaseIdentifier` is the identifier plus the modification date (`uid@dcterms:modified`) that the publisher declares. Use it to show or compare the version the publisher states. It is `null` when either part is missing, and it is not in the JSON.
- If your app needs file integrity, compute a hash of the `.epub` (for example, SHA-256 of its bytes) yourself.

Do not use `uniqueIdentifier` or the ISBN as the key: Calibre identifiers change when a book is converted, the same identifier shows up in different editions, and some books have none.
