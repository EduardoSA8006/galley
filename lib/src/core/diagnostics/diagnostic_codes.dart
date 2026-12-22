/// Stable codes for `Diagnostic`.
///
/// New codes may appear in any release; existing codes keep their names
/// and values throughout a minor series (such as 0.2.x), so it is safe to
/// match on them.
abstract final class DiagnosticCodes {
  /// ZIP entry name that is not UTF-8, read as CP437 (info).
  static const String zipNameNotUtf8 = 'zip.nameNotUtf8';

  /// ZIP entry with an absolute path or `..`, skipped (warning).
  static const String zipUnsafePath = 'zip.unsafePath';

  /// Duplicate ZIP entry; the first one wins (warning).
  static const String zipDuplicateEntry = 'zip.duplicateEntry';

  /// Content CRC-32 differs from the central directory; the bytes
  /// are returned anyway (error).
  static const String zipCrcMismatch = 'zip.crcMismatch';

  /// Malformed `META-INF/container.xml`; no rootfile read (error).
  static const String containerXmlInvalid = 'container.xmlInvalid';

  /// `container.xml` declares more than one rootfile (multiple
  /// renditions); all are returned in order (info).
  static const String containerMultipleRenditions =
      'container.multipleRenditions';

  /// The `version` attribute of `<package>` is missing or invalid; the
  /// version is inferred from the presence of the `nav` item (warning).
  static const String opfVersionInvalid = 'opf.versionInvalid';

  /// No `dc:identifier` matches `unique-identifier`; the first
  /// identifier is used (warning).
  static const String opfUniqueIdentifierMissing =
      'opf.uniqueIdentifierMissing';

  /// OPF without `dc:title` (warning).
  static const String opfTitleMissing = 'opf.titleMissing';

  /// Manifest item without `id`, `href` or `media-type`, or with an
  /// unresolvable `href`; skipped (warning).
  static const String opfManifestItemInvalid = 'opf.manifestItemInvalid';

  /// Duplicate manifest `id`; the first item wins (warning).
  static const String opfDuplicateId = 'opf.duplicateId';

  /// Spine `itemref` whose `idref` is not in the manifest; skipped
  /// (warning).
  static const String opfSpineRefMissing = 'opf.spineRefMissing';

  /// Unknown value in `rendition:*`; the default applies (warning).
  static const String opfRenditionValueInvalid = 'opf.renditionValueInvalid';

  /// Spine with no readable item (error, not fatal).
  static const String opfSpineEmpty = 'opf.spineEmpty';

  /// `refines` points to an `id` that is not in the package document;
  /// the refinement is kept only in `meta`; reported once per target (info).
  static const String opfRefinesTargetMissing = 'opf.refinesTargetMissing';

  /// Invalid `dc:date` or `dcterms:modified`, or a Calibre sentinel
  /// (`0101-01-01`); only the text is kept, with no `value` (info).
  static const String opfDateInvalid = 'opf.dateInvalid';

  /// Identifier labelled as an ISBN whose value is not a valid ISBN;
  /// the scheme is inferred from the value (info).
  static const String opfIsbnInvalid = 'opf.isbnInvalid';

  /// Invalid `dc:language`; it is left out of `languages` and the
  /// original value goes in the message (warning: affects hyphenation and
  /// speech).
  static const String opfLanguageInvalid = 'opf.languageInvalid';

  /// No valid `dc:language`; the `xml:lang` of `<package>` is used
  /// (info).
  static const String opfLanguageFromPackage = 'opf.languageFromPackage';

  /// EPUB 3 and Calibre series with differing names or positions; the
  /// EPUB 3 one wins (info).
  static const String opfSeriesConflict = 'opf.seriesConflict';

  /// More than one item with `cover-image`; the first wins (info).
  static const String coverMultiple = 'cover.multiple';

  /// `<meta name="cover">` points to no manifest item or ZIP entry;
  /// the cascade continues (info).
  static const String coverMetaUnresolved = 'cover.metaUnresolved';

  /// `<meta name="cover">` points to a document: it is treated as
  /// a cover page, never as the cover itself (info).
  static const String coverMetaPointsToDocument = 'cover.metaPointsToDocument';

  /// Cover found only by heuristics (spine, a spine page or the file
  /// name), with no declaration in the book (info).
  static const String coverHeuristic = 'cover.heuristic';

  /// The format sniffed from the cover bytes differs from the
  /// declared media type; the sniffed one wins (info).
  static const String coverMediaTypeMismatch = 'cover.mediaTypeMismatch';

  /// Cover candidate that is missing, encrypted, too large,
  /// unreadable, not an image, or rejected by the heuristic filter; the
  /// reason goes in the message and the cascade moves to the next one
  /// (info).
  static const String coverUnreadable = 'cover.unreadable';

  /// No cover candidate (info).
  static const String coverNone = 'cover.none';

  /// The cap on XHTML cover pages read was reached without finding a
  /// cover (info).
  static const String coverPageLimit = 'cover.pageLimit';

  /// The book has DRM: `readInfo` returns the metadata but does not look
  /// for the cover (info).
  static const String coverDrm = 'cover.drm';

  /// Malformed navigation document (`nav.xhtml`); navigation ignored
  /// (warning).
  static const String navInvalid = 'nav.invalid';

  /// Malformed NCX; navigation ignored (warning).
  static const String ncxInvalid = 'ncx.invalid';

  /// Navigation nested past the depth limit; branch truncated
  /// (warning).
  static const String navTooDeep = 'nav.tooDeep';

  /// Malformed `encryption.xml`, or an entry without `Algorithm` or
  /// `URI`; entry ignored (warning).
  static const String encryptionInvalid = 'encryption.invalid';

  /// `mimetype` file missing from the ZIP (warning).
  static const String mimetypeMissing = 'container.mimetypeMissing';

  /// `mimetype` content (trimmed) differs from `application/epub+zip`
  /// (warning).
  static const String mimetypeInvalid = 'container.mimetypeInvalid';

  /// `mimetype` is not the first ZIP entry (info).
  static const String mimetypeNotFirst = 'container.mimetypeNotFirst';

  /// `META-INF/container.xml` missing, without a rootfile, or pointing
  /// to a file that does not exist; the first `.opf` in the ZIP is used
  /// (warning).
  static const String containerMissing = 'container.containerMissing';

  /// Resource found only by ignoring the case of its path (warning).
  static const String resourceCaseMismatch = 'resource.caseMismatch';

  /// Obfuscated font that could not be deobfuscated; the raw bytes
  /// are returned (error).
  static const String fontDeobfuscationFailed = 'font.deobfuscationFailed';

  /// EPUB 3 navigation document missing or invalid, or its table of
  /// contents has no entry that links to a file; the table of contents is
  /// read from the NCX (info).
  static const String navFallbackToNcx = 'nav.fallbackToNcx';

  /// No usable navigation; the navigation is empty (warning).
  static const String navMissing = 'nav.missing';

  /// Comments, processing instructions and doctype dropped from the
  /// document; the message carries the count of each kind (info).
  static const String droppedNodes = 'document.droppedNodes';

  /// Namespace prefix used without a declaration; `epub:` falls back
  /// to the OPS namespace and the others to an "unknown" namespace (info).
  static const String undeclaredPrefix = 'document.undeclaredPrefix';

  /// Root without a default `xmlns` declaration: unprefixed elements
  /// are read in the XHTML namespace (or SVG, on an `svg` root), as if it
  /// were declared (info).
  static const String impliedNamespace = 'document.impliedNamespace';

  /// Illegal namespace declaration (`xmlns:p=""` or `xmlns:="…"`),
  /// ignored (info).
  static const String invalidNamespaceDeclaration =
      'document.invalidNamespaceDeclaration';

  /// Malformed document read in lenient mode (warning).
  static const String recovered = 'document.recovered';

  /// End tag with no matching start tag, dropped (warning).
  static const String strayEndTag = 'document.strayEndTag';

  /// Element with no end tag, closed implicitly (warning).
  static const String unclosedElement = 'document.unclosedElement';

  /// Character that does not start valid markup (for example a stray `<`
  /// in text), kept as text by lenient mode (warning).
  static const String markupAsText = 'document.markupAsText';

  /// Attribute repeated on the same element; the first wins (info).
  static const String duplicateAttribute = 'document.duplicateAttribute';

  /// Unrecoverable document; it becomes an empty `<body>` (error).
  static const String unparseable = 'document.unparseable';

  /// Spine item whose media type is not a supported document (nor an
  /// image) and with no fallback chain reaching one; it becomes an empty
  /// `<body>` (error).
  static const String unsupportedMediaType = 'document.unsupportedMediaType';

  /// Spine item whose media type is not a document but whose content is
  /// XHTML or HTML (recognized by its first bytes, or by an `.xhtml`,
  /// `.html` or `.htm` extension on markup text); it is read as XHTML
  /// (warning).
  static const String mediaTypeMismatch = 'document.mediaTypeMismatch';

  /// `<link>` or `<style>` outside `<head>`, collected anyway (info).
  static const String headInBody = 'document.headInBody';

  /// `<link rel="stylesheet">` with an external href or one that
  /// escapes the ZIP; ignored (info).
  static const String externalStyleSheet = 'document.externalStyleSheet';

  /// Error-recovery point in the CSS syntax (invalid declaration,
  /// unclosed block, excessive nesting); the fragment is dropped (warning).
  static const String cssParseError = 'css.parseError';

  /// Unsupported selector (unknown pseudo-class, `:has`, `:is`,
  /// `:nth-child(… of S)`...) or malformed; the whole rule is dropped
  /// (info).
  static const String cssUnsupportedSelector = 'css.unsupportedSelector';

  /// Property outside the engine's scope; declaration ignored
  /// (info).
  static const String cssUnsupportedProperty = 'css.unsupportedProperty';

  /// Invalid value for an in-scope property; declaration ignored
  /// (info).
  static const String cssInvalidValue = 'css.invalidValue';

  /// Unsupported at-rule (`@keyframes`, `@layer`, `@page :first`...);
  /// ignored (info).
  static const String cssUnsupportedAtRule = 'css.unsupportedAtRule';

  /// `@font-face` with no family or no usable source; rule dropped
  /// (warning).
  static const String cssFontFaceInvalid = 'css.fontFaceInvalid';

  /// `@import` that closes a cycle (the style sheet is already in the
  /// import chain); skipped (warning).
  static const String cssImportCycle = 'css.importCycle';

  /// `@import` beyond the depth limit (8) or the per-root-sheet count
  /// limit (64); skipped (warning).
  static const String cssImportLimit = 'css.importLimit';

  /// Style sheet (linked or imported) missing from the book (warning).
  static const String cssMissingStyleSheet = 'css.missingStyleSheet';

  /// Internal defect (unexpected exception) in matching or in
  /// `restyle`; the document falls back to the default style sheet's
  /// styles (error). Indicates a Galley bug.
  static const String cssInternalError = 'css.internalError';

  /// Unsupported layout construct (for example `position`, columns,
  /// vertical writing); the content stays in normal flow (info).
  static const String layoutUnsupported = 'layout.unsupported';

  /// Missing or unreadable image (unknown size); it becomes a
  /// placeholder box (warning).
  static const String layoutImageUnreadable = 'layout.imageUnreadable';

  /// Language with no hyphenation patterns available (missing, or
  /// with a license that does not allow redistribution); text is not
  /// hyphenated (info).
  static const String layoutHyphenationUnavailable =
      'layout.hyphenationUnavailable';

  /// Content larger than the page that cannot be fragmented (image, table
  /// row, indivisible block); clipped or scaled down (info).
  ///
  /// Always `info`, like `layout.contentLimited`: it is the last-resort cut
  /// when the page is smaller than something indivisible. It depends on the
  /// screen size, not on a defect in the book (`warning` is for missing or
  /// unreadable resources), and the clipped range goes in the `location`.
  static const String layoutOversizedContent = 'layout.oversizedContent';

  /// Margin, padding or `border-spacing` that would put content
  /// outside the area was clamped so it fits; nothing was clipped (info).
  /// The `location` points to the node.
  static const String layoutContentLimited = 'layout.contentLimited';

  /// Internal defect (unexpected exception) in a chapter's layout; the
  /// chapter falls back to the simple layout (unstyled text blocks) and has
  /// 0 pages only if even the document cannot be obtained from the provider
  /// (error). Indicates a Galley bug.
  static const String layoutInternalError = 'layout.internalError';

  /// Book font that could not be used; the fallback applies (info).
  static const String layoutFontUnusable = 'layout.fontUnusable';

  /// Chapter the provider could not deliver (or a spine item with no
  /// paginable document); it takes one page showing a notice (warning). A
  /// chapter whose fonts or images alone could not be read keeps its text,
  /// with [layoutFontUnusable] or [layoutImageUnreadable]; it has 0 pages
  /// only when the book was closed or the reader failed meanwhile.
  static const String layoutChapterUnavailable = 'layout.chapterUnavailable';

  /// Invalid or out-of-range reading preference; the default value or
  /// the nearest limit applies (warning).
  static const String readerInvalidPreference = 'reader.invalidPreference';

  /// The saved position does not match the chapter content (the book
  /// changed); the reader repositions as close as possible (warning).
  static const String readerPositionMismatch = 'reader.positionMismatch';

  /// The layout worker crashed and was restarted; the work in progress
  /// is redone (warning).
  static const String readerWorkerRestarted = 'reader.workerRestarted';

  /// The layout worker crashed and could not be recovered (error).
  static const String readerWorkerFailed = 'reader.workerFailed';

  /// A request to the layout worker ran past its deadline; the worker was
  /// killed and the crash is handled like one during that request. The
  /// message names the chapter (when the request has one) and the request
  /// type (warning).
  static const String readerWorkerTimedOut = 'reader.workerTimedOut';

  /// Painting a page failed; the page stays blank (error). Indicates a
  /// Galley bug.
  static const String readerPaintFailed = 'reader.paintFailed';

  /// Justified paragraph painted start-aligned because the line
  /// breaks of the paint paragraph diverged from the layout's (info).
  static const String readerJustifyFallback = 'reader.justifyFallback';

  /// A language's hyphenators could not be built (for example, the
  /// isolate ran out of memory); the chapter is shown without automatic
  /// hyphenation in that language (warning).
  static const String readerHyphenationUnavailable =
      'reader.hyphenationUnavailable';

  /// A reader scheduler job (building paint paragraphs, estimating)
  /// threw; it leaves the queue and its owner schedules it again on the next
  /// request (error). Indicates a Galley bug.
  static const String readerLayoutFailed = 'reader.layoutFailed';

  /// Internal link to a file or `id` that does not exist; reported
  /// once per target (warning).
  static const String readingLinkTargetMissing = 'reading.linkTargetMissing';

  /// Semantic note reference with no target or with empty extraction
  /// (warning).
  static const String readingNoteUnresolved = 'reading.noteUnresolved';

  /// Notes detected only by heuristics; reported once per book (info).
  static const String readingNoteHeuristic = 'reading.noteHeuristic';

  /// Highlight or selection position that does not fall in chapter
  /// text, adjusted to the next visible point; reported once per highlight
  /// or selection (warning). `GalleyController.textBetween` also reports it
  /// when it moves an end that falls on hidden content or past the end of
  /// the chapter.
  static const String readingPositionOutOfText = 'reading.positionOutOfText';

  /// The book's text cache in the worker (search) went over its cap:
  /// a chapter was left out and is rebuilt on demand; reported once per
  /// book, with the `location` of the root of the first chapter that did
  /// not fit (info).
  static const String readingTextCacheLimited = 'reading.textCacheLimited';
}
