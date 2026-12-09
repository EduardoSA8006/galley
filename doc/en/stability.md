[Português](../pt-BR/stability.md)

# API stability

Galley is in beta (0.x). This page says what can change between versions and what your code can rely on.

## Versions

- Breaking changes come only in a minor version (0.1 → 0.2) and are always listed in the [changelog](../../CHANGELOG.md).
- Patch versions (0.1.0 → 0.1.1) bring fixes.

A dependency on `galley: ^0.1.0` accepts only 0.1.x versions, so it never picks up a breaking change by itself.

## Experimental APIs

`PageOverlay` and `PageGeometry` are marked `@experimental` and can change in any version, patches included.

## Sealed types

`ReaderStatus` (the `status` of `ReaderState`) and `ReaderEvent` are `sealed`, and new subtypes can arrive in a minor version. A `switch` over them needs a `case _`, so that your code still compiles and does something sensible with a subtype it does not know yet (see [Reading](reading.md)). `ReaderState` itself is a regular `final class`.

## Diagnostic codes

New codes in `DiagnosticCodes` can appear in any version. Existing codes keep their names throughout 0.1.x, so it is safe to match on them (see [Diagnostics and errors](diagnostics-and-errors.md)).

## JSON of the book information

The JSON format v1 of `EpubInfo` and `EpubMetadata` is stable: later versions of Galley read v1, so what your app saves today can be read back after an update (see [Metadata and shelf](metadata-and-shelf.md)).
