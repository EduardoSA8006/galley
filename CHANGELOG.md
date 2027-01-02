## Unreleased

### Added

* `GalleyController.open` takes an `alignment`, and `ReaderState.resumeAlignment` is the value to save for it, so that a book reopened in scroll mode shows the line at the height where it was, for example a third of the way down after a jump to a search result. It goes back to 0 when the reader moves. Without it the line opens at the top, as before. The JSON of `DocumentPosition` does not change. The paged modes ignore it (#172).

### Fixed

* Fixed the page number going past the total ("page 71 of 24") for a moment after a smaller font, or any other change that lays the book out again. Until the new page is on screen, `estimatedTotalPages` stays the one of the page shown, and `layoutComplete` stays `false`. `progress` follows `position`; if the page estimate of the book has not arrived yet, it keeps its last value instead of dropping to 0.
* Fixed speech starting in the middle of a word with a hyphen or an apostrophe (`mother-in-law`, `don't`) when it starts from a position inside it. It now starts at the beginning of the whole word, or at the part on the current page when the word is split between two pages.
* Fixed a saved position opening at the wrong place in a book that lists the same file more than once in its reading order: `open` and `goTo` went to the first occurrence, not to the one that was saved.
* Fixed an uncaught `ArgumentError` after opening a book with nothing in its reading order. The reader is ready and empty, as with a book with no visible content.
* Fixed an anchor (`resolveAnchor`, `resolveAnchors`) made in a file that the book lists more than once in its reading order resolving to the first occurrence, as `relocated`. It now resolves to the one where it was made, as `exact`.
* Fixed speech reading a note number that is not superscript ("The river dried up[1] yesterday"), when the note is in the same file and either has note markup (`epub:type="footnote"` and similar) or links back to the number. There must be text before the number in its paragraph, and the number must be in brackets inside the link, be a symbol such as `*` or `†`, or come right after a letter or closing punctuation. A number that stands alone is still read, as in "see note 3" or "notes 3-4". Search also matches across it now, as with the other note numbers: `dried up yesterday` finds that text, and `up[1]` no longer does.
* Fixed `SearchHit.start` and `SearchHit.end` coming without the `href` of the chapter, unlike the other positions. A search result can now be saved like a bookmark. Equality does not change: positions are compared without the `href`.
* Fixed, in scroll mode, a link to an empty anchor at the very end of a chapter (`<a id="end"></a>` with nothing after it) landing up to one screen before it. It now lands on the last line of the chapter.
* Fixed notes not being recognized when the `id` of the number is on an empty anchor right before the link (`<a id="FNanchor_1"></a><a href="#Footnote_1">[1]</a>`), as in many Project Gutenberg books. A tap on the number now emits `NoteTapped`, which a popup can show, instead of `InternalLinkTapped`, and speech skips the number and the note. Search matches across the number in the text in these books too: `dried up yesterday` finds "dried up[1] yesterday", and `up[1]` no longer does. The number in the note is still an `InternalLinkTapped` back to the text. An app that handles `NoteTapped` needs no change.
* Fixed speech skipping a whole paragraph of the text when a note comes before the number that calls it and the two link to each other. Speech now skips only the note, and only when it is clear which of the two is the note: its number opens its paragraph, and the number in the text comes after some text. Otherwise both are read, including some notes that speech used to skip, such as one with its number at the end (`The note. [1]`). A paragraph that opens with the number of a note, when the number in that note comes after some text, looks exactly like a note and is still taken for one. Notes with note markup or a `class` such as `footnote` are still skipped.
* Fixed a tap on the number that opens a note, in books where that number leads back to the one in the text, being reported as a note (`NoteTapped`) whose content was the paragraph of the text. It is now an `InternalLinkTapped` to the place in the text, like other links back. When it is not clear which of the two is the note, both numbers still emit `NoteTapped`. A number that opens a paragraph of the text, with text after it, and leads to a note whose own number comes after some text is taken for the number of a note, and now emits `InternalLinkTapped` too.
* Fixed a crafted chapter with thousands of unterminated `<!ENTITY` declarations taking time that grew with the square of their number, which could keep it from opening. The time is now proportional to the size of the file.
* Fixed, in scroll mode, `goTo` with an `alignment` to a position that the book no longer has applying that height to the start of the chapter, which hid part of a large space above its first line. The chapter now shows from its start.

### Changed

* `GalleyController.open` has a new optional parameter, `alignment`. Calls do not change; a class that extends or implements `GalleyController` and overrides `open`, such as a fake in a test, needs to add it.
* `package:xml` is no longer a dependency. Chapters are now read by the small reader, internal to the package, that already read the rest of the book. They open with the same text, the same positions and the same recovery of malformed files; only the wording of XML errors inside diagnostic messages changed. Apps get smaller, unless they use `package:xml` themselves. **If your app imports `package:xml` without listing it in its own `pubspec.yaml`, add it there** (`flutter pub add xml`): it no longer comes with Galley.

## 0.3.0

What readers will notice most:

* Scroll mode shows text without waiting for the whole chapter, and the place on screen no longer moves after a jump, a change of font or margins, or a rotation.
* A color theme no longer moves text or changes the number of pages.
* Text that was missing or out of place in tables, notes, poems and numbered lists is now shown where it belongs.

Moving from 0.2? See the [migration guide](https://galley.dudualves.com/docs/en/migrating-to-0-3/). From 0.3.0 on, only 0.3.x receives fixes; a 0.2.6 would come only for something serious.

### Fixed: reading in scroll mode

* Fixed scroll mode showing nothing until a whole chapter was laid out. Text now appears as soon as the reading position is ready, however much of the chapter comes after it (#134). Scrolling past the text that is ready shows a placeholder until it arrives, and the reading position does not move until then. Opening or jumping deep inside a long chapter still waits for the text before that point (#172).
* Fixed a change of font, margins or screen size in scroll mode waiting for the whole chapter. The previous text stays on screen until the new one is ready, and scrolling through it during that wait is kept (#115).
* Fixed the reading position moving, in scroll mode, to the start of a chapter that was not laid out yet when a book was opened near its end or the font changed there. The last known position is kept, and is the one to save.
* Fixed, in scroll mode, `resumePosition` moving away from the requested position after a jump near the end of the book, and two `PageChanged` events for one jump. It also no longer moves when the screen is rotated there. A second `PageChanged` can still follow when the jump lands in a short last chapter, or next to a chapter not laid out yet, and the top of the screen changes once that chapter is ready (#88).
* Fixed, in scroll mode, the text moving back after a change of font, margins, line spacing or screen size, by up to a whole image when the top of the screen was inside one, or by a few lines between two chapters. The line, or the part of an image, that was at the top stays there. Next to a floated image, the line of text beside it can be the one that stays, and `resumePosition` is then that line. Undoing the change brings the screen back to the same place, within one line (#113).
* Fixed `goTo` doing nothing, in scroll mode, when its target is the line or image already at the top of the screen, even if cut off there. It now lands at the requested height (#88).
* Fixed the text being laid out very slowly on some phones while the app shows an animation, such as a progress indicator. On a Galaxy A13, a jump deep into a long chapter did not finish until the screen was scrolled, because the frames came about 380 ms apart with no finger on the screen. The text now keeps being laid out between them.
* Fixed a jump asked by the app (`goTo`, a search hit, the table of contents, `next()`) being lost, or drifting away, when the text was still moving from a fling. The jump now stops it; a finger dragging still wins.
* Fixed, in scroll mode over a chapter that was not laid out yet, a jump to the start of that chapter doing nothing and `next()` going back.

### Fixed: missing or misplaced text

* Fixed a color theme changing where pages break. Opening a book with a theme could give a different page count than without one, a paragraph gap left at the top of a page, or a blank page; switching between no theme and a theme with the book open could leave lines that no page showed until the book was reopened. Pages are now the same with and without a theme, except in books whose own CSS changes the layout with `prefers-color-scheme`. In books read with a theme, page numbers and totals may change once with this version; saved positions keep pointing to the same text, but one saved right after a table may open one page earlier.
* Fixed a table cell taller than the page losing text when it contains a float or a nested table: the content now continues on the next page (#127).
* Fixed a table cell losing text when it contains an `inline-block` taller than the page, in a paragraph made only of `inline-block`s and images (#133).
* Fixed note references (`word<sup>1</sup>`) and other raised or lowered text sometimes moving alone to the next line, away from the word they follow, or leaving a period or comma alone there. A line now breaks beside them only where it would break without them, including next to the no-break space of French punctuation, unless a very short word and its note do not fit on a line together. Table columns are wide enough for the word and its note together. Page breaks may change in books with notes.
* Fixed the horizontal `padding` and `margin` of inline elements (`span`, `a`, `code`…) being ignored, which glued together the columns of some tables and removed the indentation of poems, indexes and tables of contents that rely on it. If any space at the start of an element is wider than half of the text column, or does not fit in its block or table cell, all of them are ignored in that paragraph, since they were meant for a wider page.
* Fixed an empty line being added after a forced line break (`<br/>`, or a line end in preformatted text) when the next line starts with a closing mark, such as the apostrophe of "’Tis", a parenthesis or a brace.
* Fixed an Arabic word broken across lines sometimes extending past the edge of its column: the last letter before the break takes a wider final form, which was not counted.
* Fixed images with `object-fit` (`contain`, `cover`, `none`, `scale-down`) being stretched to fill their box.
* Fixed text that a book moves far off screen (as in `position: absolute; left: -999em`) being shown on the page. It is hidden, as in a browser, and is also left out of search, speech and screen readers. A highlight saved on it is no longer drawn.
* Fixed numbers generated with CSS counters (`counter()` and `counters()`) being left out, as in lists numbered "(1)", "(2)" that showed "()".

### Fixed: opening, progress and notes

* Fixed a book failing to open with `CorruptArchiveException` when its `dc:description` has elements nested thousands of levels deep.
* Fixed a book with thousands of nested `EncryptedData` elements in `encryption.xml` taking minutes to open.
* Fixed a book with forged metadata (thousands of series, or thousands of titles or creators with the same `id` and as many refinements) taking seconds or minutes to open.
* Fixed `ReaderState.progress` briefly reading 1 while the book opened or repaginated at a saved position that the layout had not reached yet, and staying at 1 in scroll mode after a jump to an empty chapter at the end of the book.
* Fixed `GalleyNoteView` staying on its `placeholder` when the text size or the page changed while the note was loading, and keeping the old text size forever after one failed update: it now tries again at the next change.
* Fixed the message of the `WorkerFailedException` that ends a search after an unexpected error being in Portuguese. It now starts with `Search failed:`.

### Breaking

* A book file that does not exist or cannot be opened (no permission, a directory) now throws the new `BookFileUnavailableException`, with the `path` and the original error in `cause`, instead of `NotAnEpubException`. This applies to `EpubBook.open`, `EpubBook.readInfo` and `ReaderFailed.error`. A read that fails once the file is open (a disk that failed or was removed) throws it too, instead of `CorruptArchiveException`, both during `EpubBook.open` or `EpubBook.readInfo` and later, with the book open. Code that catches those two types for these cases no longer does, without a compile error: handle `BookFileUnavailableException` as well. Data that is not a zip, including an empty file, is still `NotAnEpubException`, and `EpubBook.fromBytes` never throws the new exception (#35).
* New subtypes in `sealed` types: a `switch` that lists every `ReaderEvent` subtype needs cases for `BookEndReached`, `ImageActivated`, `TableActivated` and `LinkLongPressed`, and one that lists every `GalleyException` subtype needs `BookFileUnavailableException`. Or end it with `case _`.
* Only for a class that implements `GalleyController`, or extends it and overrides these methods, such as a fake in a test: `goTo` and `showSearchHit` need the new `alignment` parameter. One that implements it also needs `progressOf` and `chapterOf`.

### Added

* Added `GalleyReader.doubleTapTargets`: with `ActivationTarget.image`, a double tap on an image emits `ImageActivated`, with the image path, its alternative text, its rectangle and `load()` for the original bytes. Off by default; when on, only a tap on an image waits for a possible second tap.
* Added `TableActivated` and `GalleyTableView`: with `ActivationTarget.table` in `doubleTapTargets`, a double tap on a table that is squeezed or wraps on the page can open it at its natural width, with the book's formatting and links. The app provides the screen around it, zoom and the close button; `errorBuilder` shows its own message when the table cannot be shown. Tables with a link in half of their rows or more, such as a table of contents, are not targets. Screen readers can activate the table, named by its caption or by `GalleyReader.tableSemanticLabel`.
* Added `fromTable` to `NoteTapped`, `InternalLinkTapped` and `ExternalLinkTapped`: `true` when the tap came from a `GalleyTableView`.
* Added `longPressTargets` to `GalleyReader`, `GalleyNoteView` and `GalleyTableView`: with `LongPressTarget.link`, a long press on a link emits `LinkLongPressed`, with the kind of link (`ExternalLink`, `InternalLink` or `NoteLink`), its text, its range and its rectangle, instead of selecting the word. Off by default.
* Added `BookEndReached`, emitted once per opened book when the reader reaches its end.
* `GalleyController.goTo` and `showSearchHit` take an `alignment`, from 0 (the default, the top of the screen) to 1 (the bottom), so that a highlight or a search result can appear with some text above it. Scroll mode only; paged modes ignore it (#88).
* `GalleyController.progressOf(position)` and `GalleyController.chapterOf(position)` give the reading progress and the chapter (with its table-of-contents entry) of any position, such as a bookmark, a highlight or a search result, without going there. `progressOf` uses the calculation of `ReaderState.progress` and returns `null`, never a guess, until the page estimate of the book arrives; `chapterOf` answers as soon as the book is open. The `href` of the position wins over its index, and one that is not in the book gives `null` (#39).
* `AnchorResolution.skippedChapters` and `SearchSummary.skippedChapters` list the chapters (spine indices) that could not be read while looking for an anchor or searching the book. An empty list means none of them failed; a damaged file that can still be opened counts as read, even if part of its text is missing. Before, an anchor whose chapter failed came back as `notFound`, or as `relocated` to another copy of the text, with nothing to tell it from a certain answer, and a search just returned fewer results. Do not save a resolution whose list is not empty (#40).

### Changed: tables, images and alignment

Books that use what follows can change in appearance and number of pages.

* The HTML attributes `align`, `valign` and `font size` are now applied, with less weight than any CSS of the book: columns of numbers aligned with `align="right"` are now on the right. A table header is no longer centered when the element around it sets another alignment, as in browsers. The alignment of `<center>` and of the `align` attribute of the elements around a table no longer applies to the text inside the table, also as in browsers.
* The HTML attributes `border`, `width`, `cellpadding`, `cellspacing` and `align` of tables, and `width` and `height` of images, are now applied, with less weight than any CSS of the book. The border of the `border` attribute is gray, also under a reader theme. These attributes never stretch an image: it keeps its proportions inside the declared size, and both are ignored if the CSS of the book gives a size to either side. `height: auto` in the CSS cancels only the `height` attribute, and `width: auto` only the `width`, as in browsers. An image that cannot be read and has no `alt` now keeps the space of its declared size, instead of disappearing.
* A table that does not fit the page now gives up the side padding of its cells, only as much as needed and never below 1 px next to a border or 0.2em without one, before it breaks words, as Kindle does. It applies to `cellpadding` and to CSS `padding`. The space used by list markers and hanging indents is kept. Tables that fit do not change; the others can take fewer pages.
* Percentage widths of table cells and columns are now respected without `table-layout: fixed` too, as in browsers. In these tables, a column with a width in px gives way to the percentages, down to its longest word, when the table does not fit. The percentages are still ignored in a table whose words do not fit the page, and in one where the content of a cell can stick out of it (a list marker, a hanging indent, a negative margin, or a block with `width: 100%` plus padding or margins), so that it does not cover the next column because of them.
* In scroll mode, a negative margin now moves content up by at most one screen, with a `layout.contentLimited` diagnostic, as paged mode already does at the top of a page.

### Changed: opening a book

* Opening a book no longer uses the parser of `package:xml`: `container.xml`, the package document, the navigation document, the NCX, `encryption.xml`, cover pages and `EpubMetadata.descriptionText` are now read by a small linear reader internal to the package, with the same results. Only the wording of XML errors changed, in diagnostic messages and in `MissingPackageDocumentException`; codes and lines did not. Chapters are still read by `package:xml`.

## 0.2.5

### Changed

* The text of exception messages (`GalleyException`, `FormatException` from the `fromJson` constructors, `ArgumentError`, `RangeError` and `StateError`) and of diagnostic messages changed from Portuguese to English. Message text is meant for people and is not a stable API: do not match on it, use the exception types, their fields and the diagnostic `code`s, which are unchanged.

### Fixed

* Fixed search missing text because of the style of a quotation mark or apostrophe: `"don't"` now finds `"don’t"`, and `"` also matches `“ ” „ « »`, in both directions. Saved anchors and quotes still tell the styles apart.
* Fixed anchors saved with 0.2.3 or earlier in books declared `iso-8859-1`, `latin1` or `windows-1252` not being found by `resolveAnchors`, or resolving to the wrong occurrence, since 0.2.4 when the saved text has curly quotes, dashes, ellipses or `€` (#116).
* Fixed books declared `us-ascii` or `ascii` that actually contain UTF-8 showing garbled text (`â€œ` instead of `“`) since 0.2.4. Each file is read as UTF-8 if it is valid UTF-8, and as windows-1252 otherwise (so a file cut in the middle of a character still shows garbled text). In these books, a reading position saved with 0.2.4 may land slightly off, and an anchor saved with 0.2.4 is not found if its quote has garbled text.
* Fixed invisible zero-width characters (U+200B, U+2060, U+FEFF) in the book or in the query preventing a search match.
* Fixed speech not ending a sentence at the closing quotes of other languages (`„Hallo.“`, `»Hallo.«`, `« Bonjour. »`) and splitting French dialogue tags (`« Viens ! », dit-il.`) from their quote.
* Fixed speech splitting sentences after `Capt.`, `Rev.`, `Gen.`, `Lt.`, `Col.`, `Mt.`, `Sgt.` and `p.` in English, and `Cel.` and `Gen.` in Portuguese.
* Fixed speech merging sentences after `"No."` (it is now an abbreviation only before a number, as in `No. 5` or `No. IV`) and after a note reference that follows a number (`1990.¹`), and splitting full-width compound numbering (`１．２．`) from its heading.
* Fixed screen readers reading superscript and subscript text after the paragraph instead of in place (`H<sub>2</sub>O` is now read as "H2O", and a note reference stays next to its word).
* Fixed screen readers splitting into separate readings a long paragraph, or one next to a float, in text without spaces (such as Chinese or Japanese).
* Fixed a chapter disappearing (0 pages) when its fonts or image sizes could not be loaded: the request is retried once, and the chapter is shown with its text, using the fallback font or the `alt` text for what still cannot be read.
* Fixed fonts or images that crash the chapter worker ending the reader. After repeated crashes in the same book, some valid fonts or images may be left out too, until the book is reopened.
* Fixed a chapter showing the unavailable notice after a temporary failure while it was being loaded ahead: it is now requested again when it is needed.
* Fixed scroll mode falling into the next chapter when the chapter at the top of the screen turned out shorter than its estimate or became the "chapter unavailable" notice: it now stays in the same chapter, at the same proportion of it.
* Fixed the next chapter appearing without text in a fast fling: it is now laid out several frames earlier.
* Fixed the tips of the letters of a page's last line (as in `g` or `p`) appearing at the top of the next page, and being cut off at the bottom of their own, in books with tight line spacing. This fix does not move page breaks.
* Fixed a word wider than its line being cut mid-word with no hyphen, sometimes leaving a single letter on the next line ("Corrente / s"), as in large headings. Such a word now breaks at a syllable, with a hyphen, even where the book says `hyphens: none` or hyphenation is turned off. Without patterns for the language, and in web and e-mail addresses, numbers and code, it is split between characters, with no hyphen and without leaving a single letter alone where the line allows it. The inserted hyphen is not part of the text for selection, copy, search, speech or screen readers (#112).
* Fixed screen readers reading one paragraph as several when a line was hyphenated or split, for example after "super-" in "super-desenvolvimento" (#112).
* Fixed long-pressing the last word of a paragraph also selecting the first word of the next one, in books with no white space between the paragraphs (#112).
* Fixed the placeholder bars of scroll mode making every frame much more expensive to draw with a software renderer while the text is being prepared: they are now drawn in a solid color, with the same appearance (#117).
* Fixed the first page of a long chapter waiting for the whole chapter to be measured whenever the `body`, or a block around the text, had a horizontal margin, border or padding (the default style sheet already gives the `body` one). Opening such a chapter now costs the same as one without margins: with 1,600 paragraphs, 7 text measurements up to the first page instead of 1,607. Opening in the middle of a chapter still lays out the text before it (#111).
* Fixed the horizontal margin of the `body` disappearing from a whole chapter because of one word, table or image wider than the text column. Behavior change: text always stays inside the margins of the book, and a word that does not fit is broken in its column. A table whose words do not fit between the margins keeps them whole and extends over the margins, up to the edges of the page area, first on the side where lines end. It stays between the margins, with narrower columns, when it is wider than the page area, when it is a float or sits next to one, or when a block around it has a border, a background or a list marker. A declared `width` that does not fit is reduced to the column instead of splitting words or extending the table. Margins only shrink where they would leave a column narrower than 4 em. The `body` margin adds to the margins set by the app. Chapters where the margin used to disappear can take more pages (#109).
* Fixed an image wider than the text column removing the margins, borders and padding of the blocks around it: the image now shrinks to the column. Behavior change: an image that a negative margin pulls to the left edge of the page can now extend to the right edge; this also enlarges some images that already fit on the page, and one that shared a line with text may move to its own line (#109).

## 0.2.4

### Added

* `NavPoint.hidden` tells whether a navigation document entry carries the HTML `hidden` attribute (on the `li`, on an enclosing nested `ol` or `li`, or on its `a`/`span` label; not on the `nav` or its top-level `ol`). Hidden entries are still listed, as EPUB 3.3 requires (`hidden` only removes navigation data from the content flow); an app that wants the shorter table of contents the publisher shows in the book can skip them.
* `GalleyReader.showTextPlaceholders` (default `true`); set it to `false` to keep the plain background. Changing it only repaints, and the paged modes ignore it.
* `ZipLimits.maxContentDocumentSize` (default 64 MiB) and `ZipLimits.maxDocumentNodes` (default 4,000,000) cap the declared size of a chapter's XHTML and the number of nodes in its tree. Raise them through the `limits` of `EpubBook.open` or `EpubBook.fromBytes` if a book needs more.

### Changed

* `reader.workerRestarted` is now reported each time the worker is recreated, when the new worker starts (before, at the moment the old one failed, and only once: a second failure ended the reader); with the app in the background, the restart waits for its return.
* Scroll mode shows placeholder bars at the real line positions while a strip's text is being prepared (generic bars over chapters not laid out yet), instead of the plain background.
* The documentation site moved to https://galley.dudualves.com and the package moved to the dudualves.com verified publisher.
* A chapter above `ZipLimits.maxContentDocumentSize` or `ZipLimits.maxDocumentNodes` is no longer read: it fails with `ArchiveLimitExceededException` and stays unavailable for the session, as a chapter that brings the worker down does, while the rest of the book keeps working. Before, such a chapter was read whatever its size and could exhaust the memory of the app. With the defaults, no chapter of the 300-book wide corpus is affected: the largest (677 KiB, 42,885 nodes) is over 90× below both caps.
* Speech now skips a chapter that cannot be opened in this session (one that brought the chapter worker down repeatedly): `SentenceReader.next` goes on to the next chapter instead of throwing on every call until the app creates another reader past it, and `GalleyController.sentencesFrom` with a position in such a chapter starts at the next chapter instead of throwing. Other chapter load failures are still thrown, as before.
* A chapter that cannot be opened is shown as a notice (an icon, the chapter's title from the table of contents when there is one, and a short message, in Portuguese or English following the app's `Localizations`), taking one page in paged modes and one screen in scroll mode, instead of 0 pages; a position inside it now lands on the notice and is kept. A chapter that stops opening after it was laid out keeps its page numbers and shows the notice, instead of blank pages, where it cannot be loaded again. `layout.chapterUnavailable` is still reported; a chapter whose fonts or images alone cannot be read still has 0 pages.

### Fixed

* Fixed a chapter that hangs or crashes the layout worker stopping or killing the reader: each request now has a deadline that grows with the chapter size (15 s plus 4 s per MiB of XHTML, at most 90 s), a request lost in a crash is retried once, and a chapter that fails twice is marked unavailable (`WorkerFailedException` with `fatal: false`) while the rest of the book keeps working. Text-to-speech, search and statistics skip it. The reader only fails (`reader.workerFailed`) when the worker goes down a fifth time with no chapter to blame, or when 12 chapters become unavailable. New diagnostic `reader.workerTimedOut`.
* Fixed an EPUB 3 navigation document whose `toc` has no entry linking to a file (empty, missing or only unlinked labels) leaving the book without a table of contents when an NCX is present: the table of contents now comes from the NCX, with a `nav.fallbackToNcx` diagnostic, and the landmarks and page list of the navigation document are kept. The NCX diagnostics are only reported when the NCX is used.
* Fixed spine items declared as `text/x-oeb1-document` (OEB 1.x) and spine items with a wrong media type but XHTML/HTML content (an `<html>` root in the first bytes, or markup text in an `.xhtml`, `.html` or `.htm` file) showing as empty chapters. OEB 1 documents are read as XHTML; the others are read as XHTML (as HTML for `.html`/`.htm` without an XML declaration) with a `document.mediaTypeMismatch` warning. Only the first KiB is read to decide, once per item; images, binary files and entries that cannot be read still give an empty chapter with `document.unsupportedMediaType`.
* Fixed search not finding words with ruby or with a note call inside them: "漢字が" did not match `<ruby>漢字<rt>かんじ</rt></ruby>が`, and "end of the sentence." did not match "end of the sentence¹.". Search now skips ruby annotations and note call numbers, the text that speech already skips; hits and their highlights still point at the original text, and a hit right before or after a note call no longer covers it. Behavior change: the text of a ruby annotation and the number of a note call are no longer searchable on their own ("かんじ" no longer matches `<rt>かんじ</rt>`).
* Fixed XHTML, OPF, NCX and navigation documents declared as `windows-1252` (or `iso-8859-1`, `latin1`) being decoded as Latin-1, which turned curly quotes, dashes, ellipses and `€` (bytes 0x80–0x9F) into invisible control characters. They are now decoded with the windows-1252 table, and every windows-1252 label of the WHATWG Encoding Standard (such as `ascii`, `us-ascii` and `cp1252`, previously read as UTF-8) is recognized, in the XML declaration and in a CSS `@charset` rule. A byte order mark still takes precedence, and `<meta charset>` is still ignored in XHTML, as in browsers. Behavior change: a book that declares `us-ascii` or `ascii` but actually contains UTF-8 bytes was shown correctly before and now shows mojibake, as it does in browsers, since these labels mean windows-1252. The XML declaration is now read without a regular expression, so opening a small book runs about 2% fewer instructions (`container/open-typography` −2.2%, `read-info-typography` −2.0%).
* Fixed a jump in scroll mode landing under the status bar in an edge-to-edge app without a `SafeArea` (the default on Android 15+): `goTo`, table of contents entries, search hits and speech put the target line at the very top of the reader, where a 24–48 px status bar covered it, and `position`, `resumePosition` and `PositionSettled` pointed at that hidden line. Scroll mode now reads `MediaQuery.paddingOf`: a jump lands its line just below the top inset (it was at 0 px, under a 48 px bar; now at 48 px), the reading position is the first line below it, and `showSpoken` and `showSearchHit` treat text under the top or bottom inset as off screen. An app that already wraps the reader in a `SafeArea` gets zero padding and sees no change; the paged modes still ignore the padding, as documented (#88).
* Fixed books whose OPF package document is not well-formed XML (an `<item>` without `/>`, unquoted attribute values, a stray `<` in a title, a stray or mismatched end tag, an unterminated comment, markup after the root element) failing to open with `MissingPackageDocumentException`, while other readers open them. When strict parsing fails, the OPF, `container.xml`, the NCX and the navigation document are now read again in lenient mode, with a `document.recovered` warning at the line of the original error. `MissingPackageDocumentException` is still thrown when even lenient mode finds no `package` root with a `manifest` and a `spine`, and a malformed NCX or navigation document that yields no table of contents is still ignored (`ncx.invalid`, `nav.invalid`), as before. Well-formed files are parsed exactly as before, with no extra opening cost.
* Fixed strips never painting during a fast fling in scroll mode: the page of a new strip was dropped every frame while being prepared (at 8,000 px/s, 8 → 0 of the new strips never painted).
* Fixed blank strips for a few frames during a fling in scroll mode: 2 to 4 strips ahead are prepared by speed (at most 8 mounted), and the strips next to the screen at rest without requesting frames (blank frames within a chapter, out of 130 at 8,000 px/s: 30 → 0; at 5,000 px/s, out of 92: 9 → 0; at 2,000 px/s the 2 blank frames at the start of the fling remain; worst delay of a new strip's first paint: 50 → 0 ms).
* Fixed the previous and next pages in paged and spread modes never being prepared while the app animated; they are now ready within 30 frames, without requesting frames. The paged view also no longer rebuilds while the reader is still when a neighboring page becomes ready, which saves battery.
* Fixed crafted malformed chapters that could make lenient parsing take quadratic time, freezing the reader: the lenient pre-pass of chapters now follows the XML grammar the parser uses for names, white space and processing instructions, as the OPF/NCX lenient mode already did. Well-formed chapters are parsed exactly as before.
* Fixed the next chapter in scroll mode staying unlaid near a chapter end, showing only the background for seconds while the app animated: it is laid out ahead, without requesting frames at rest, and shown once ready.
* Fixed read-aloud sentences breaking in the middle of dialogue and after abbreviations: `— Olá! — disse ele.`, `"Hello!" she said.` and `etc. and more` came out as two sentences. A `.`, `!` or `?` followed on the same line by a lowercase letter, even after a dash or an opening quote, no longer ends the sentence. A joined sentence over the 300-unit limit is split at such a mark when possible, rather than at a comma.
* Fixed read-aloud sentences not ending at `।`, `॥`, `։`, `．` and `｡` (a `．` between digits, as in `３．１４`, does not end one), and ending after the Portuguese abbreviations `p.`, `pp.`, `séc.`, `sec.`, `n.`, `av.`, `col.` and `ed.` and the English `approx.`.
* Fixed the chapter worker's time limit running while the app is in the background: a request in progress when the app was hidden (or the system froze the process) could be taken as hung and the worker restarted. The limit now stops while the app is not in the foreground and starts over, in full, when it comes back; a worker that went down is also only recreated after the app returns.
* Fixed scroll mode taking the strip above as the one at the top of the screen when a jump stopped a tiny fraction of a pixel short of it: opening or jumping to the start of a chapter could report the end of the previous one (in `position`, `resumePosition` and `PositionSettled`), and the screen could jump when a chapter above, still estimated, got its real height.

## 0.2.3

### Fixed

* Fixed text disappearing when an `inline-block` taller than the page (the Project Gutenberg pattern for centered poems, indexes and side-by-side columns) was laid out: only its first page was shown and the rest was dropped. A line holding only such boxes and white space is now split across pages between the lines inside them, like a table row taller than the page; an `inline-block` that fits stays unbroken. On the 300-book wide corpus, the text dropped this way goes from 2,210 nodes in 5 books to 0.
* Fixed a `PageOverlay` whose `repaint` getter returns a new `Listenable` on each read leaking one listener per attach or overlay change, in both paged and scroll mode: the listener stayed on the first `Listenable` and kept the page alive. The page now removes its listener from the same `Listenable` it was added to.
* Fixed a paragraph split across two pages being released while still shown, when the second page was requested outside the memory window right after the first: the previous requested page was dropped before the new one was kept.
* Fixed scrolling through a chapter above 2,000 paragraphs re-laying out the whole chapter every few strips: a strip outside the memory window now keeps a band of up to 2,000 paragraphs / 256 strips around it, leaning toward the scroll direction. Scrolling a 4,000-paragraph chapter end to end went from 123× to 3× the initial layout (2,001 paragraphs: 61×; 8,000 did not finish in 10 minutes).
* Fixed blank strips for one or more frames after a jump in scroll mode: the jump now waits for every strip that will be on screen, not just the one it lands on — the strip below when the target line is not at the top of its strip, the strips after a short chapter, and the strips above when scrolling stops at the end of the book — so the first frame shows them all (0 blank frames, from 1 to 5) (#42).
* Fixed idle layout work waiting behind an entire in-progress book search, quote match or statistics pass: a background chapter request now goes ahead of the queued per-chapter search, quote and statistics requests (in a 30-chapter book, from 29 requests ahead to at most 1), so the serial paginator step, and with it navigation to another chapter, no longer stalls behind them.
* Fixed a theme change that could stay stuck on the old colors: when the last page the switch was waiting for had no previous snapshot, the other pages never swapped (in spread mode, the first switch could stay stuck indefinitely); and while the app ran a continuous animation, the neighboring pages the switch waits for were only built in idle time, so the switch never appeared. These pages are now built as urgent work during a theme change, so the new theme appears within a few frames.
* Fixed images in scroll mode disappearing from mounted strips after the device pixel ratio changed (for example, moving the window to another monitor): the images are now requested again at the new size.

### Changed

* The README no longer calls Galley "fast and lightweight" without numbers; it now gives measured `readInfo` figures (about 0.2 ms per small book in memory, 300 books in 58 ms on a GitHub Actions runner).
* Releasing pages from the layout's memory window costs only the paragraphs of those pages (a reference count per paragraph) instead of rebuilding the set of every live paragraph on each release: dropping 100 pages of 10 paragraphs next to a pinned 10,000-paragraph layout visits 1,000 paragraphs instead of 1,001,000.
* Reading backward through a long chapter in paged and spread modes re-lays out less: the replay reserve keeps up to 2,000 paragraphs / 256 pages (was 512 / 64), the same that scroll mode already holds. Reading a 4,000-paragraph chapter from the end to the start went from 6.4× to 1.5× the cost of reading it forward.
* Faster layout text assembly: the source map of each paragraph is built with a cached fast path and the style of a text run is checked once per run instead of once per UTF-16 unit, cutting layout instructions by 5.3% on a 256 KiB chapter, 4.9% on a chapter with many breaks, 2.6% on typography- and CJK-heavy books and 0.5% on a large table, with identical output.
* Opening a book now re-applies the page-count estimate once after font calibration finishes instead of after every font key, removing (keys − 1) full passes over the book's blocks from idle time (about 15–30 ms of overrun slices with 50 thousand blocks, under load).
* The reader no longer rebuilds its widget tree on every frame: in scroll mode, 80 frames of drag and fling rebuild 39 elements instead of 609 (−94%), and in paged mode an animated page turn rebuilds the paged view 3 times instead of about 20, without updating the accessibility node of the view on every frame.
* Hyphenation patterns are never built on the UI isolate during layout: a chapter whose languages could not be read from the worker now has them read from the chapter itself and prepared off the UI isolate before layout, instead of building the trie inside a frame (up to 128–281 ms for German under load).
* The built-in hyphenation patterns are now stored compressed (raw deflate) and inflated once per language, off the UI isolate, when a language is first needed; the Spanish, French and German patterns also drop their TeX comments (their license notices stay in `NOTICE` and on the license page). Galley adds about 220 KB less to a release Android app (arm64), with no API change.
* Faster in-book search: text normalization folds most characters through a one-unit lookup table, checks for block breaks only at line feeds and scans for the first two units instead of calling `String.indexOf` (instructions: `search-rare` −73%, `search-common` −60%, first search in a cold 1 MiB chapter −52%, `normalize-large` −30%). Results are unchanged.
* Text-to-speech no longer scans a whole huge block in one call: a chapter in a single `<pre>`, or a `<p>` with many `<br/>`, is now cut at the first line break after the scan budget, so one `SentenceReader` step scans about 65.6 thousand units instead of the whole block (748,889 units in a 20,000-line block, 11.4× less). The sentences are unchanged. A huge `<p>` without line breaks is still read in one step.
* Faster opening of books without a declared cover: the first spine page, read to look for a cover image, is no longer decoded and parsed when it has no `img`, `image` or `object` tag (the usual text chapter). Opening cost drops 15% to 27% in instruction count (`container/open-epub2-ncx` −14.8%, `open-notes-epub2` −21.4%, `open-typography` −27.4%, `read-info-epub2-ncx` −19.5%, `shelf-300` −21.9%); the detected cover is the same.
* Faster cold opening: `container.xml`, the OPF, the NCX and `encryption.xml` are now parsed with the same HTML5 entity mapping as the navigation document, the cover page and the content documents, so a fresh process or isolate builds one XML parser instead of two. Opening a small book in a new process (AOT) executes 16% to 18% fewer instructions above an empty process. Behavior change: an OPF, NCX, `container.xml` or `encryption.xml` that uses HTML named entities such as `&nbsp;` or `&eacute;` (not valid XML, but common) now has them decoded in the title, creator, description and table of contents labels, and also in the `full-path`, `href` and encryption `URI` values, instead of showing them literally; unknown entities stay literal. Valid XML parses as before.
* Faster document parsing: carriage returns and characters not allowed in XML 1.0 are now found in a single pass over the source, and text nodes skip sanitization when the document has none (−6.3% instructions building a 1 MiB document, −1.2% on a typical chapter).
* Scroll mode lays out chapters above 2,000 paragraphs much faster: the strips of a long chapter are released in one batch instead of rebuilding the set of live paragraphs once per strip (quadratic in the chapter size). On a synthetic 12,000-paragraph chapter (1,477 strips) the longest layout step went from 5.6–7.9 s to 0.7–1.0 s (#52).
* Large tables paginate faster: the layout's bookkeeping of released paragraphs is amortized instead of scanning every measured cell after each page (`layout/table-large` −3.4% instructions; tables of 4,000–8,000 rows −24%), with identical output.
* Reading text rebuilt for a chapter whose incoming note calls changed (EPUB 2 books with notes in a separate file) is now kept in the worker's text cache: after the statistics pass, four loads of such a chapter outside the layout window build the text once instead of four times and send one copy to the main isolate instead of four.
* The first color scheme switch no longer decodes and lowercases every chapter on the worker to look for `prefers-color-scheme`: it scans the raw bytes instead (UTF-16 documents with a byte order mark are still decoded), about 4 ms instead of 23–32 ms per MiB of XHTML (AOT, desktop); inflating the chapters remains.
* Re-anchoring by quote is cheaper on the worker: the quotes of a batch are normalized once per batch instead of once per chapter request, and the multi-needle scan no longer makes an out-of-line integer addition per position. A batch of 1,000 unmatched quotes over three 8 KiB chapters drops from 153 M to 70 M instructions (−55%), and 500 quotes in a 1 MiB chapter from 346 M to 282 M (−18%).
* Re-anchoring many anchors without a chapter hint no longer copies the whole quote list to the worker once per chapter: a quote list shared by every chapter of a batch is sent once and kept by the worker, and the following chapter requests only reference it. For 5,000 quotes over 300 chapters, copying the requests through the `SendPort` drops from about 1.58 G to 7.8 M instructions per batch (−99.5%, on the main isolate); the whole batch runs about 1.8 G fewer instructions (−4.5%). Results are unchanged.
* Loading a chapter no longer inflates every image just to read its dimensions: the worker now inflates only the first 64 KiB of each image (up to 1 MiB for a JPEG whose size marker comes later), so a 2 MiB JPEG costs about 0.13 M instructions instead of 51.5 M (−99.7%); the full image is still read, and its CRC checked, when it is decoded.
* Opening a book with embedded fonts no longer reads and hashes each font file on the worker, even when the fonts were already loaded: the font cache key now comes from the zip central directory (CRC-32 and size), so a 1 MiB font costs about 4 thousand instructions instead of 197 M; a font larger than 32 MiB is now rejected from its declared size, before it is read.
* Faster style hashing: computed styles are hashed one 32-bit word at a time (MurmurHash3-style mixing with a final avalanche) instead of byte by byte, cutting `restyle` on a 1 MiB chapter by 12.9% (CPU instructions).
* Faster chapter styling: the built-in stylesheet's rule index is built once and reused for every chapter instead of being rebuilt per chapter, cutting the matching of small styled chapters by 7.6% to 24.7% (CPU instructions).
* Leaner CSS tokens: whitespace and punctuation tokens no longer carry numeric and text fields, cutting peak memory while reading a 1 MiB stylesheet by about 20% (96 to 77 MiB) and parsing a 256 KiB stylesheet by 14.8% (CPU instructions).
* README and pub.dev page: four screenshots, a safer quick start (loading, error, dispose) and a list of unsupported features; topic `reader` replaced by `rtl`.

## 0.2.2

### Fixed

* Fixed idle layout work never running when a frame callback was pending but no frame was requested (as with flutter_riverpod 3.x's `ProviderScope`): the book could stay unpaginated (`layoutComplete` stayed `false`) and features that depend on it stalled (#51).
* Fixed jumps in scroll mode to an element with no text of its own (a heading targeted by `goTo`, `goToTocEntry`, a link or a note) landing at the top of the strip instead of on the element, and `resumePosition` moving away from the requested position (such as the start of a section, on open) without the reader scrolling (#50).
* Fixed scroll mode opening or jumping to the middle of a section showing a blank screen until the app went idle (forever while the app kept animating): the target section is now finished as urgent work (#52).
* Fixed dragging in paged mode not turning the page while the app ran a continuous animation (a spinner, `AnimationController.repeat()`): the next or previous page was only built in idle time, which never comes while frames are always scheduled; the page the drag pulls toward is now built as urgent work (#53).

## 0.2.1

### Fixed

* Fixed spine items that are not documents opening as blank chapters: the manifest `fallback` chain is followed to a document, an image with none (JPEG, PNG, GIF, WebP) shows as a page with just the image, scaled to fit, and other types stay empty with the new `document.unsupportedMediaType` diagnostic instead of `document.unparseable` (#34).
* A position saved in 0.2.0 in one of these chapters keeps its chapter, but the exact point inside it may change: the chapter was empty before and now has the image or the fallback document; it opens at the start of the chapter (#34).
* Fixed `ReaderState.layoutComplete` staying `false` (and `pageIsEstimate` `true`) after the whole book was paginated, when the last chapter finished in a layout step that added no page (#37).
* Fixed a pending idle-slice timer left behind by `GalleyController.dispose`, which made widget tests fail with "A Timer is still pending" after the controller was disposed. On Flutter 3.47 and earlier, `flutter_test` checks timers before `addTearDown` callbacks run, so dispose the controller in the test body (see the testing guide) (#36).
* Fixed the rest of the screen staying blank in scroll mode after a jump to the middle of a section until the user scrolled: every strip on screen is now built as urgent work (#42).
* Fixed navigation requested right after `ReaderReady` in scroll mode (`goToSpine`, `goTo`, `goToTocEntry`, `showSearchHit`, `next`, `previous`) being dropped without moving or emitting `PositionSettled`: the view's opening jump no longer cancels a newer request; only the user's scrolling does (#41).
* Fixed `goToTocEntry` with a fragment jumping away after the reader turned, dragged or scrolled the page while the fragment was being looked up: the user's gesture now wins and the jump is dropped (#38).

## 0.2.0

### Breaking

* `InteractionKind` gains `speech` and `key`. A `switch` that lists every value needs a `case _`.
* `ReaderEvent` gains the subtype `PositionSettled` (see below). A `switch` that lists every `ReaderEvent` subtype stops compiling: add a case for it or end with `case _`.
* `showSpoken` now emits `ReaderInteraction(speech)` on every call with a position in the book, so speech counts as reading activity. Code that treats every `ReaderInteraction` as a touch should check its `kind`.
* `DocumentPosition.fromJson` now rejects a non-integer `v` (such as `1.0`) with `InvalidPositionException`.

### New

* Saveable reading position: the `PositionSettled` event and `ReaderState.resumePosition`. `PositionSettled` is emitted at the end of a page turn, 200 ms after a scroll comes to rest (touch, fling, wheel, keys and accessibility merge into one event) and when a jump (`goTo`, a table-of-contents entry, speech reaching another page or screen of text) lands. It is not emitted on open, on background repagination, for an undone turn or twice in a row for the same position. `resumePosition` is the place to resume (the requested position until the reader moves, then the start of the page or the top of the screen) and stays put across repagination; `position` stays the start of the page on screen, for display. Save `resumePosition`, show `position`: a saved `position` can drift back a little on each reopen.
* `GalleyController.reportInteraction` reports an interaction the app handled (a key, a button, its own speech) as a `ReaderInteraction`.
* New `contentFingerprint` on `EpubBook` and `EpubInfo`: a content fingerprint of the edition (16 hex digits) to key saved positions and caches. It survives repacking the `.epub`, is cheap to compute and is an optional key in the `readInfo` JSON v1.
* New `EpubMetadata.releaseIdentifier`: the identifier plus modification date (`uid@dcterms:modified`) declared by the publisher.
* New text anchors, so saved highlights and notes can follow the text when the book changes (another edition, a corrected file): `TextQuote`, `TextAnchor` (JSON v1 with `toJson`/`fromJson` and `TextAnchor.fromQuote`), `AnchorStatus` and `AnchorResolution`.
* New `GalleyController.anchorBetween` (builds an anchor from two positions), `resolveAnchor` and `resolveAnchors` (find anchors again in the open book, in the background, with `exact`, `relocated`, `ambiguous` and `notFound` results). A whitespace-only range throws `ArgumentError`.
* New `GalleyController.positionAfter(start, length)`: the position a number of characters after another, to turn "position plus length" into a range.
* Experimental: `TextAnchor.toReadiumLocator` / `fromReadiumLocator` and `toWebAnnotationTarget` / `fromWebAnnotationTarget` convert anchors to and from a Readium Locator and a W3C Web Annotation target (quoted text, `href` and progression; no positions). They may change in any release.

### Changed

* `textBetween` now reports a `reading.positionOutOfText` warning when it moves an end that falls on hidden content or past the end of the chapter, instead of moving it silently.
* `showSpoken` with an `end` before `start` (also in an earlier chapter) draws nothing.

### Fixed

* Embedded fonts of different books that share an identifier (or have none) no longer collide.
* A `next()` merged into a repagination could skip `PageChanged`.
* In scroll mode, the top of the viewport no longer freezes inside a long paragraph that crosses strips.
* Highlights, selection and taps on justified lines follow the stretched glyphs instead of ending short of the last letter.
* Ruby and other inline boxes on justified lines sit where they are painted instead of overlapping the stretched text.
* Right-to-left text: a hyphen or trailing Latin punctuation at the end of a hyphenated or justified line no longer jumps to the wrong edge, and a tap past the end of such a line no longer lands in the next line.
* Background layout no longer busy-loops while it waits for a frame (this also made `pump` hang in widget tests under fake time).

### Docs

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
