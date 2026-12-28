[Português](../pt-BR/stability.md)

# API stability

Galley is in beta (0.x). This page says what can change between versions and what your code can rely on.

## Versions

- Breaking changes come only in a minor version (0.3 → 0.4) and are always listed in the [changelog](../../CHANGELOG.md).
- Patch versions (0.3.0 → 0.3.1) only bring fixes.
- Only the latest minor version receives fixes: now, 0.3.x. A 0.2.6 would come only for something serious. The 0.2.x versions already published stay available.

A dependency on `galley: ^0.3.0` accepts only 0.3.x versions, so it never picks up a breaking change by itself. To move from 0.2, see [From 0.2 to 0.3](migrating-to-0-3.md).

## Experimental APIs

`PageOverlay` and `PageGeometry` are marked `@experimental` and can change in any version, patches included. So are the four anchor conversions `TextAnchor.toReadiumLocator`, `TextAnchor.fromReadiumLocator`, `TextAnchor.toWebAnnotationTarget` and `TextAnchor.fromWebAnnotationTarget`; the rest of `TextAnchor` is stable.

## Sealed types

`ReaderStatus` (the `status` of `ReaderState`), `ReaderEvent`, `ReaderLink` and `GalleyException` are `sealed`, and new subtypes can arrive in a minor version, listed in the changelog. A `switch` that lists every subtype stops compiling when one is added: handle the subtypes you need and end with `case _` (see [Reading](reading.md)). For exceptions, catching `GalleyException` covers any new subtype (see [Diagnostics and errors](diagnostics-and-errors.md)).

`ReaderState` itself is a regular `final class`.

## Enums that can grow

`PageChangeOrigin`, `InteractionKind`, `AnchorStatus`, `ActivationTarget` and `LongPressTarget` can gain values in a minor version, listed in the changelog. A `switch` over them should end with `case _`.

## Diagnostic codes

New codes in `DiagnosticCodes` can appear in any version. Existing codes keep their names and values throughout a minor series (all of 0.2.x, for example), so it is safe to match on them (see [Diagnostics and errors](diagnostics-and-errors.md)).

## Saved JSON

- The JSON format v1 of `EpubInfo` and `EpubMetadata` is stable: later versions of Galley read v1, so what your app saves today can be read back after an update (see [Metadata and shelf](metadata-and-shelf.md)).
- The JSON of `DocumentPosition` (`v: 1`) stays readable after an update, and the position keeps its chapter. The exact place within the chapter can shift if a version changes how documents are read; the changelog will say so (see [Reading position](reading-position.md)).
- The JSON of `TextAnchor` (`v: 1`) stays readable after an update, so saved anchors keep working (see [Selection, highlights and notes](selection-highlights-notes.md)).
