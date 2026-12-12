## 0.2.0

* **Breaking:** `InteractionKind` gains `speech` and `key`. A `switch` that lists every value needs a `case _`.
* `GalleyController.reportInteraction` reports an interaction the app handled (a key, a button, its own speech) as a `ReaderInteraction`.
* `showSpoken` emits `ReaderInteraction(speech)` on every call with a position in the book, so speech counts as reading activity.
* `showSpoken` with an `end` before `start` (also in an earlier chapter) draws nothing.
* New `contentFingerprint` on `EpubBook` and `EpubInfo`: a content fingerprint of the edition (16 hex digits) to key saved positions and caches. It survives repacking the `.epub`, is cheap to compute and is an optional key in the `readInfo` JSON v1.
* New `EpubMetadata.releaseIdentifier`: the identifier plus modification date (`uid@dcterms:modified`) declared by the publisher.
* New text anchors, so saved highlights and notes can follow the text when the book changes (another edition, a corrected file): `TextQuote`, `TextAnchor` (JSON v1 with `toJson`/`fromJson` and `TextAnchor.fromQuote`), `AnchorStatus` and `AnchorResolution`.
* New `GalleyController.anchorBetween` (builds an anchor from two positions), `resolveAnchor` and `resolveAnchors` (find anchors again in the open book, in the background, with `exact`, `relocated`, `ambiguous` and `notFound` results). A whitespace-only range throws `ArgumentError`.
* New `GalleyController.positionAfter(start, length)`: the position a number of characters after another, to turn "position plus length" into a range.
* Experimental: `TextAnchor.toReadiumLocator` / `fromReadiumLocator` and `toWebAnnotationTarget` / `fromWebAnnotationTarget` convert anchors to and from a Readium Locator and a W3C Web Annotation target (quoted text, `href` and progression; no positions). They may change in any release.
* `textBetween` now reports a `reading.positionOutOfText` warning when it moves an end that falls on hidden content or past the end of the chapter, instead of moving it silently.
* `DocumentPosition.fromJson` now rejects a non-integer `v` (such as `1.0`).
* Fixed: embedded fonts of different books that share an identifier (or have none) no longer collide.
* New `PositionSettled` event and `ReaderState.resumePosition`: the place to save to resume reading. `PositionSettled` is emitted at the end of a page turn, 200 ms after a scroll comes to rest (touch, fling, wheel, keys and accessibility merge into one event) and when a jump (`goTo`, a table-of-contents entry, speech reaching another page or screen of text) lands. It is not emitted on open, on background repagination, for an undone turn or twice in a row for the same position. `resumePosition` is the place to resume (the requested position until the reader moves, then the start of the page or the top of the screen) and stays put across repagination; `position` stays the start of the page on screen, for display. Save `resumePosition`, show `position`.
* Fixed: a `next()` merged into a repagination could skip `PageChanged`.
* Fixed: in scroll mode, the top of the viewport no longer freezes inside a long paragraph that crosses strips.
* Recipe for active reading time with `controller.events` (Reading guide, EN and pt-BR).

## 0.1.0

First public beta.

* Opens EPUB 2 and EPUB 3 books, with diagnostics for malformed content.
* Own CSS engine, layout and pagination, with page, two-page and scroll modes.
* Reader preferences (theme, font, units, layout).
* Selection, highlights, notes and link handling.
* Full-text search.
* Sentences for text-to-speech.
* Typed metadata, cover extraction and `readInfo` with JSON v1.
* Built-in hyphenation for pt, en-us, es, fr and de.

API stability: see https://github.com/EduardoSA8006/galley/blob/main/doc/en/stability.md
