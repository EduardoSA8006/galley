/// A native Dart/Flutter EPUB reader that lays out and paints books itself,
/// with no WebView.
///
/// See the documentation at <https://galley.dudualves.com/docs/en/>.
library;

export 'src/core/diagnostics/diagnostic.dart'
    show Diagnostic, DiagnosticSeverity;
export 'src/core/diagnostics/diagnostic_sink.dart'
    show CollectingDiagnosticSink, DiagnosticSink, NullDiagnosticSink;
export 'src/core/errors/galley_exception.dart'
    show
        ArchiveLimitExceededException,
        BookClosedException,
        BookFileUnavailableException,
        CorruptArchiveException,
        DrmProtectedException,
        GalleyException,
        InvalidPositionException,
        MissingPackageDocumentException,
        NotAnEpubException,
        ResourceNotFoundException,
        WorkerFailedException;
export 'src/core/diagnostics/diagnostic_codes.dart' show DiagnosticCodes;
export 'src/features/container/data/zip/zip_limits.dart' show ZipLimits;
export 'src/features/container/domain/epub_book.dart' show EpubBook;
export 'src/features/container/domain/models/epub_contributor.dart'
    show EpubContributor;
export 'src/features/container/domain/models/epub_cover.dart'
    show EpubCover, EpubCoverConfidence, EpubCoverImage, EpubCoverSource;
export 'src/features/container/domain/models/epub_date.dart'
    show EpubDate, EpubDatePrecision;
export 'src/features/container/domain/models/epub_identifier.dart'
    show EpubIdentifier, EpubIdentifierScheme;
export 'src/features/container/domain/models/epub_info.dart' show EpubInfo;
export 'src/features/container/domain/models/epub_meta_entry.dart'
    show EpubMetaEntry, EpubMetaKind;
export 'src/features/container/domain/models/epub_metadata.dart'
    show EpubMetadata, EpubVersion;
export 'src/features/container/domain/models/epub_series.dart'
    show EpubCollectionType, EpubRawSeries, EpubSeries, EpubSeriesSource;
export 'src/features/container/domain/models/epub_subject.dart'
    show EpubSubject;
export 'src/features/container/domain/models/epub_title.dart'
    show EpubAlternateScript, EpubTitle, EpubTitleType;
export 'src/features/container/domain/models/manifest.dart' show ManifestItem;
export 'src/features/container/domain/models/navigation.dart'
    show EpubNavigation, NavPoint;
export 'src/features/container/domain/models/rendition.dart'
    show EpubRendition, RenditionLayout, RenditionOrientation, RenditionSpread;
export 'src/features/container/domain/models/spine.dart'
    show EpubSpine, PageProgressionDirection, SpineItem;
export 'src/features/layout/domain/document_position.dart'
    show DocumentPosition;
export 'src/features/layout/domain/geometry.dart' show PageInsets;
export 'src/features/layout/domain/layout_config.dart' show ReadingMode;
export 'src/features/reader/data/image_cache.dart' show GalleyImageDecoder;
export 'src/features/reader/domain/galley_layout.dart' show GalleyLayout;
export 'src/features/reader/domain/reader_state.dart'
    show
        InteractionKind,
        PageChangeOrigin,
        ReaderChapter,
        ReaderFailed,
        ReaderIdle,
        ReaderOpening,
        ReaderReady,
        ReaderState,
        ReaderStatus;
export 'src/features/reader/presentation/activation/activation_target.dart'
    show ActivationTarget, LongPressTarget;
export 'src/features/reader/presentation/activation/reader_image.dart'
    show ReaderImage;
export 'src/features/reader/presentation/activation/reader_link.dart'
    show ExternalLink, InternalLink, NoteLink, ReaderLink;
export 'src/features/reader/presentation/reader_events.dart'
    show
        BookEndReached,
        ExternalLinkTapped,
        HighlightTapped,
        ImageActivated,
        InternalLinkTapped,
        LinkLongPressed,
        NoteTapped,
        PageChanged,
        PositionSettled,
        ReaderEvent,
        ReaderInteraction,
        TableActivated;
// `ChapterSourceFactory` (typedef interno do mesmo arquivo) fica de fora.
export 'src/features/reader/presentation/galley_controller.dart'
    show GalleyController;
export 'src/features/reader/presentation/galley_reader.dart' show GalleyReader;
export 'src/features/reader/presentation/note/galley_note_view.dart'
    show GalleyNoteView;
export 'src/features/reader/presentation/page/galley_page.dart'
    show PageGeometry, PageOverlay;
export 'src/features/reader/presentation/speech/sentence_reader.dart'
    show SentenceReader;
export 'src/features/reader/presentation/search/galley_search.dart'
    show GalleySearch;
export 'src/features/reader/presentation/table/galley_table_view.dart'
    show GalleyTableView;
export 'src/features/reader/presentation/table/reader_table.dart'
    show ReaderTable;
export 'src/features/reader/presentation/page_transition.dart'
    show EdgeTapZones, PageTransition, PageTransitions, PageTurnDirection;
export 'src/features/reading/domain/highlight.dart'
    show Highlight, HighlightStyle;
export 'src/features/reader/domain/search_hit.dart' show SearchHit;
export 'src/features/reading/domain/notes.dart' show NoteDetection;
export 'src/features/reading/domain/sentence.dart' show Sentence;
export 'src/features/reading/domain/search_options.dart'
    show SearchOptions, SearchProgress, SearchSummary, SpeechOptions;
export 'src/features/reading/domain/text_anchor.dart'
    show AnchorResolution, AnchorStatus, TextAnchor, TextQuote;
export 'src/features/reading/presentation/reader_note.dart' show ReaderNote;
export 'src/features/reading/presentation/reader_selection.dart'
    show ReaderSelection;
export 'src/features/style/domain/reader_preferences.dart'
    show
        Preference,
        PreferencePolicy,
        ReaderPreferenceField,
        ReaderPreferences,
        ReaderTextAlign,
        ReaderTheme;
