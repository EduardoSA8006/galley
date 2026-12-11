## 0.2.0

* New `contentFingerprint` on `EpubBook` and `EpubInfo`: a content fingerprint of the edition (16 hex digits) to key saved positions and caches. It survives repacking the `.epub`, is cheap to compute and is an optional key in the `readInfo` JSON v1.
* New `EpubMetadata.releaseIdentifier`: the identifier plus modification date (`uid@dcterms:modified`) declared by the publisher.
* Fixed: embedded fonts of different books that share an identifier (or have none) no longer collide.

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
