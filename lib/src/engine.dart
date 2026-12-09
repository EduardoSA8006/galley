/// Fachada interna do motor puro (sem Flutter/`dart:ui`).
///
/// Reexporta o mesmo que `galley.dart` expõe hoje, para o `benchmark/` (Dart
/// puro) compilar com `dart compile exe` mesmo depois que `galley.dart`
/// exportar widgets. Não faz parte da API pública.
library;

export 'core/diagnostics/diagnostic.dart' show Diagnostic, DiagnosticSeverity;
export 'core/diagnostics/diagnostic_sink.dart'
    show CollectingDiagnosticSink, DiagnosticSink, NullDiagnosticSink;
export 'core/errors/galley_exception.dart';
export 'core/diagnostics/diagnostic_codes.dart' show DiagnosticCodes;
export 'features/container/data/zip/zip_limits.dart' show ZipLimits;
export 'features/container/domain/epub_book.dart' show EpubBook;
export 'features/container/domain/models/epub_contributor.dart'
    show EpubContributor;
export 'features/container/domain/models/epub_cover.dart'
    show EpubCover, EpubCoverConfidence, EpubCoverImage, EpubCoverSource;
export 'features/container/domain/models/epub_date.dart'
    show EpubDate, EpubDatePrecision;
export 'features/container/domain/models/epub_identifier.dart'
    show EpubIdentifier, EpubIdentifierScheme;
export 'features/container/domain/models/epub_info.dart' show EpubInfo;
export 'features/container/domain/models/epub_meta_entry.dart'
    show EpubMetaEntry, EpubMetaKind;
export 'features/container/domain/models/epub_metadata.dart'
    show EpubMetadata, EpubVersion;
export 'features/container/domain/models/epub_series.dart'
    show EpubCollectionType, EpubRawSeries, EpubSeries, EpubSeriesSource;
export 'features/container/domain/models/epub_subject.dart' show EpubSubject;
export 'features/container/domain/models/epub_title.dart'
    show EpubAlternateScript, EpubTitle, EpubTitleType;
export 'features/container/domain/models/manifest.dart' show ManifestItem;
export 'features/container/domain/models/navigation.dart'
    show EpubNavigation, NavPoint;
export 'features/container/domain/models/rendition.dart'
    show EpubRendition, RenditionLayout, RenditionOrientation, RenditionSpread;
export 'features/container/domain/models/spine.dart'
    show EpubSpine, PageProgressionDirection, SpineItem;
