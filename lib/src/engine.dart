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
export 'features/container/domain/models/epub_metadata.dart'
    show EpubContributor, EpubIdentifier, EpubMetadata, EpubVersion;
export 'features/container/domain/models/manifest.dart' show ManifestItem;
export 'features/container/domain/models/navigation.dart'
    show EpubNavigation, NavPoint;
export 'features/container/domain/models/rendition.dart'
    show EpubRendition, RenditionLayout, RenditionOrientation, RenditionSpread;
export 'features/container/domain/models/spine.dart'
    show EpubSpine, PageProgressionDirection, SpineItem;
