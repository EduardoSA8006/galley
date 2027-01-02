import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../../core/diagnostics/diagnostic.dart';
import '../../../core/diagnostics/diagnostic_codes.dart';
import '../../../core/diagnostics/diagnostic_sink.dart';
import '../../../core/errors/galley_exception.dart';
import '../data/cover/cover_resolver.dart';
import '../data/fonts/font_deobfuscator.dart';
import '../data/parsers/container_xml_parser.dart';
import '../data/parsers/encryption_parser.dart';
import '../data/parsers/nav_parser.dart';
import '../data/parsers/ncx_parser.dart';
import '../data/parsers/opf_parser.dart';
import '../data/text/decode_text.dart';
import '../data/zip/byte_source.dart';
import '../data/zip/content_fingerprint.dart';
import '../data/zip/zip_archive.dart';
import '../data/zip/zip_entry.dart';
import '../data/zip/zip_limits.dart';
import '../data/epub_origin.dart';
import 'models/epub_cover.dart';
import 'models/epub_info.dart';
import 'models/epub_metadata.dart';
import 'models/manifest.dart';
import 'models/navigation.dart';
import 'models/opf_document.dart';
import 'models/rendition.dart';
import 'models/spine.dart';

const String _mimetype = 'application/epub+zip';
const String _containerPath = 'META-INF/container.xml';
const String _encryptionPath = 'META-INF/encryption.xml';

/// Arquivos cuja presença indica DRM (Adobe ADEPT e Readium LCP).
const List<String> _drmMarkers = [
  'META-INF/rights.xml',
  'META-INF/license.lcpl',
];

/// An open EPUB book: metadata, manifest, spine, navigation and access to its
/// resources.
///
/// Resources are read from the zip on demand and are not cached, which keeps
/// memory use low. Call [close] when done. Only [GalleyException] escapes this
/// API; recoverable problems become a [Diagnostic] in [diagnostics].
final class EpubBook {
  EpubBook._(
    this._archive,
    this._opf,
    this.packagePath,
    this.navigation,
    this._obfuscated,
    this._sink,
    this._origin,
    this._opfEntry,
  );

  /// Opens the EPUB file at [path], reading it on demand.
  ///
  /// Throws [BookFileUnavailableException] if the file does not exist or
  /// cannot be read, which says nothing about its content. The other errors
  /// are those of [fromBytes]. If opening fails, the file is closed.
  ///
  /// The file must stay readable while the book is open: a later read that
  /// fails, such as [resource] or [readCover], also throws
  /// [BookFileUnavailableException].
  static Future<EpubBook> open(
    String path, {
    DiagnosticSink? diagnostics,
    ZipLimits limits = const ZipLimits(),
  }) async => _openSource(
    await FileByteSource.open(path),
    diagnostics,
    limits,
    EpubFileOrigin(path, limits: limits),
  );

  /// Opens the EPUB held in [bytes], without copying them: do not modify them
  /// while the book is open.
  ///
  /// Throws [NotAnEpubException] if the data is not a zip,
  /// [DrmProtectedException] if the book is DRM-protected,
  /// [MissingPackageDocumentException] if there is no readable OPF,
  /// [ArchiveLimitExceededException] if a limit in [limits] is exceeded while
  /// opening (limits are also checked when a resource is read later), and
  /// [CorruptArchiveException] for any other failure.
  static Future<EpubBook> fromBytes(
    Uint8List bytes, {
    DiagnosticSink? diagnostics,
    ZipLimits limits = const ZipLimits(),
  }) => _openSource(
    MemoryByteSource(bytes),
    diagnostics,
    limits,
    EpubBytesOrigin(bytes, limits: limits),
  );

  /// Opens an EPUB over an arbitrary [ByteSource], for injection in tests.
  ///
  /// Throws the same exceptions as [fromBytes].
  @visibleForTesting
  static Future<EpubBook> fromSource(
    ByteSource source, {
    DiagnosticSink? diagnostics,
    ZipLimits limits = const ZipLimits(),
  }) => _openSource(source, diagnostics, limits, null);

  static Future<EpubBook> _openSource(
    ByteSource source,
    DiagnosticSink? diagnostics,
    ZipLimits limits,
    EpubOrigin? origin,
  ) async {
    final sink = _BookSink(diagnostics);
    ZipArchive? archive;
    try {
      archive = await ZipArchive.open(source, limits: limits, sink: sink);
      return await _load(archive, sink, origin);
    } catch (e) {
      try {
        await (archive?.close() ?? source.close());
      } catch (_) {
        // A falha original é a que interessa.
      }
      if (e is GalleyException) rethrow;
      throw CorruptArchiveException('Failed to parse the EPUB: $e');
    }
  }

  static Future<EpubBook> _load(
    ZipArchive archive,
    _BookSink sink,
    EpubOrigin? origin,
  ) async {
    final package = await _readPackage(archive, sink, tolerateDrm: false);
    final navigation = await _loadNavigation(archive, package.opf, sink);
    final book = EpubBook._(
      archive,
      package.opf,
      package.opfPath,
      navigation,
      package.obfuscated,
      sink,
      origin,
      package.opfEntry,
    );
    book._cover = await book._coverResolver.resolveAtOpen();
    return book;
  }

  /// Reads a summary of the EPUB at [path] without building the book:
  /// metadata, version, rendition, direction and cover, but no table of
  /// contents. The file is opened and closed, even on error.
  ///
  /// Cheap: it does not read the navigation and, without [withCover], reads at
  /// most one small XHTML cover page, as [open] does. With [withCover], it
  /// also reads and validates the cover bytes in the same pass, as
  /// [readCover] does (at most three XHTML pages), and [EpubInfo.cover]
  /// becomes the candidate actually used.
  ///
  /// Tolerates DRM: instead of throwing [DrmProtectedException], it returns an
  /// [EpubInfo] with [EpubInfo.drmProtected] `true`, the OPF metadata and no
  /// cover (reported as a `cover.drm` diagnostic). Throws
  /// [BookFileUnavailableException] (missing or unreadable file, also when
  /// only the cover could not be read),
  /// [NotAnEpubException] (not a zip),
  /// [MissingPackageDocumentException] (no readable OPF, including an
  /// encrypted one), [ArchiveLimitExceededException] and
  /// [CorruptArchiveException].
  ///
  /// To keep the metadata when [withCover] throws
  /// [BookFileUnavailableException], call this again without [withCover]. That
  /// helps when the cover image could not be read, not when the XHTML cover
  /// page could not: that page is read in both cases.
  ///
  /// Pure Dart with a sendable result, so it can run off the root isolate,
  /// for example to scan a library:
  ///
  /// ```dart
  /// final info = await Isolate.run(
  ///   () => EpubBook.readInfo(path, withCover: true),
  /// );
  /// ```
  static Future<EpubInfo> readInfo(
    String path, {
    bool withCover = false,
    ZipLimits limits = const ZipLimits(),
    DiagnosticSink? diagnostics,
  }) async => _readInfo(
    await FileByteSource.open(path),
    withCover,
    limits,
    diagnostics,
  );

  /// Like [readInfo], over the EPUB held in [bytes], without copying them.
  static Future<EpubInfo> readInfoFromBytes(
    Uint8List bytes, {
    bool withCover = false,
    ZipLimits limits = const ZipLimits(),
    DiagnosticSink? diagnostics,
  }) => _readInfo(MemoryByteSource(bytes), withCover, limits, diagnostics);

  /// Like [readInfo], over an arbitrary [ByteSource], for injection in tests.
  @visibleForTesting
  static Future<EpubInfo> readInfoFromSource(
    ByteSource source, {
    bool withCover = false,
    ZipLimits limits = const ZipLimits(),
    DiagnosticSink? diagnostics,
  }) => _readInfo(source, withCover, limits, diagnostics);

  static Future<EpubInfo> _readInfo(
    ByteSource source,
    bool withCover,
    ZipLimits limits,
    DiagnosticSink? diagnostics,
  ) async {
    final sink = _BookSink(diagnostics);
    ZipArchive? archive;
    try {
      final zip = archive = await ZipArchive.open(
        source,
        limits: limits,
        sink: sink,
      );
      final package = await _readPackage(zip, sink, tolerateDrm: true);
      EpubCover? cover;
      EpubCoverImage? coverImage;
      if (package.drm) {
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.coverDrm,
            message: 'DRM-protected book: the cover is not looked up.',
            location: package.opfPath,
          ),
        );
      } else {
        final resolver = _newCoverResolver(
          zip,
          package.opf,
          package.opfPath,
          package.obfuscated,
          sink,
          read: (path) => zip.read(
            _findEntry(zip, path, sink) ??
                (throw ResourceNotFoundException(path)),
          ),
        );
        if (withCover) {
          coverImage = await resolver.readCover();
          cover = coverImage?.cover;
        } else {
          cover = await resolver.resolveAtOpen();
        }
      }
      final opf = package.opf;
      return EpubInfo(
        metadata: opf.metadata,
        version: opf.version,
        rendition: opf.rendition,
        direction: opf.spine.direction,
        cover: cover,
        coverImage: coverImage,
        drmProtected: package.drm,
        contentFingerprint: _fingerprintOf(zip, package.opfEntry, opf),
        diagnostics: sink.collector.diagnostics,
      );
    } on GalleyException {
      rethrow;
    } catch (e) {
      throw CorruptArchiveException('Failed to parse the EPUB: $e');
    } finally {
      try {
        await (archive?.close() ?? source.close());
      } catch (_) {
        // O resumo já foi lido (ou a falha original é a que interessa).
      }
    }
  }

  /// A sequência comum a [_load] e [_readInfo]: mimetype → encryption → OPF.
  ///
  /// Com [tolerateDrm], DRM vira `drm: true` em vez de
  /// [DrmProtectedException], e uma entrada cifrada no zip ao ler o
  /// mimetype, o container ou o OPF vira [MissingPackageDocumentException]:
  /// assim a exceção de DRM nunca escapa do resumo.
  static Future<_Package> _readPackage(
    ZipArchive archive,
    _BookSink sink, {
    required bool tolerateDrm,
  }) async {
    Future<T> step<T>(String what, Future<T> Function() read) async {
      try {
        return await read();
      } on DrmProtectedException {
        if (!tolerateDrm) rethrow;
        throw MissingPackageDocumentException(
          'Unreadable package document: $what is encrypted.',
        );
      }
    }

    await step('mimetype', () => _checkMimetype(archive, sink));
    final encryption = await _checkEncryption(
      archive,
      sink,
      tolerateDrm: tolerateDrm,
    );
    final opfEntry = await step(
      'container.xml',
      () => _locatePackage(archive, sink),
    );
    final opfBytes = await step('OPF', () => archive.read(opfEntry));
    final opf = parseOpf(
      decodeText(opfBytes),
      opfPath: opfEntry.name,
      sink: sink,
    );
    return (
      opf: opf,
      opfEntry: opfEntry,
      opfPath: opfEntry.name,
      obfuscated: encryption.obfuscated,
      drm: encryption.drm,
    );
  }

  final ZipArchive _archive;
  final OpfDocument _opf;
  final _BookSink _sink;
  final EpubOrigin? _origin;

  /// Entrada do OPF no diretório central (CRC-32 e tamanho), guardada para a
  /// impressão do conteúdo sem I/O depois da abertura.
  final ZipEntry _opfEntry;

  /// Algoritmo de ofuscação por caminho do recurso (normalizado como os
  /// caminhos do manifest).
  final Map<String, String> _obfuscated;
  Map<String, ManifestItem>? _byPath;
  bool _closed = false;
  EpubCover? _cover;

  late final CoverResolver _coverResolver = _newCoverResolver(
    _archive,
    _opf,
    packagePath,
    _obfuscated,
    _sink,
    read: resource,
  );

  /// Path of the package document (OPF) inside the zip.
  final String packagePath;

  /// The navigation: table of contents, page list and landmarks.
  final EpubNavigation navigation;

  /// Where the book was opened from (a path or bytes, with the limits used),
  /// so a worker can reopen it; `null` if opened through [fromSource].
  @internal
  EpubOrigin? get origin => _origin;

  /// The limits the book was opened with (those of [origin], when there is
  /// one; through [fromSource], the ones passed to it).
  @internal
  ZipLimits get limits => _archive.limits;

  /// The EPUB version.
  EpubVersion get version => _opf.version;

  /// The publication metadata.
  EpubMetadata get metadata => _opf.metadata;

  /// The manifest items, keyed by id.
  Map<String, ManifestItem> get manifest => _opf.manifest;

  /// The reading order. Items whose file is missing from the zip stay in the
  /// spine; the error only surfaces when the resource is accessed.
  EpubSpine get spine => _opf.spine;

  /// The rendition properties.
  EpubRendition get rendition => _opf.rendition;

  /// A reference to the cover image, resolved when the book is opened without
  /// reading any image bytes (at most one small XHTML cover page); `null` if
  /// no candidate was found within that read.
  ///
  /// This is the first candidate, before validation. [readCover] is the
  /// authority and may end up using a later candidate.
  EpubCover? get cover => _cover;

  /// The cover bytes, validated by image format (and, for heuristically found
  /// covers, by aspect ratio). When a candidate fails validation the next one
  /// is tried; at most three XHTML cover pages are read in total.
  ///
  /// A bad or missing cover yields `null` plus a `cover.*` diagnostic, never
  /// an exception. Throws [BookFileUnavailableException] if the book's file
  /// can no longer be read, which does not mean that the book has no cover. A
  /// later call tries again, but on the same open file: if it keeps failing,
  /// as it can after a memory card was removed and put back, open the book
  /// again. Throws [BookClosedException] after [close], including when the
  /// book is closed while the read is in progress.
  Future<EpubCoverImage?> readCover() async {
    if (_closed) throw const BookClosedException();
    final image = await _coverResolver.readCover();
    if (_closed) throw const BookClosedException();
    return image;
  }

  /// A fingerprint of this book's content, as 16 lowercase hex digits.
  ///
  /// It identifies the content (the package document plus every resource
  /// listed in the manifest), not the file: repacking the zip (another entry
  /// order, another compression, a zip64 container) keeps it, while changing
  /// any manifest resource, or the package document (even only its metadata,
  /// an item's name or the manifest order), changes it. Files outside the
  /// manifest are ignored.
  ///
  /// Its input is only zip central directory metadata: the CRC-32 and
  /// uncompressed size of the package document's entry, then, for each
  /// manifest item in manifest order, those of its entry (or a marker when
  /// the entry is missing). No bytes of the package document or of the
  /// resources are hashed; item paths and their order are covered by the
  /// package document's CRC-32, since renaming or reordering items changes it.
  ///
  /// It is not cryptographic and is stable across Galley versions. It is
  /// computed on first read from the already loaded zip directory, so reading
  /// it does no file I/O and works after [close].
  /// It does not deduplicate a library and is not a required primary key:
  /// two different books can share a fingerprint only by a checksum (CRC-32)
  /// or hash collision, but identical copies of one book always do.
  late final String contentFingerprint = _fingerprintOf(
    _archive,
    _opfEntry,
    _opf,
  );

  /// A summary of the open book, like the one [readInfo] returns without
  /// `withCover`: `drmProtected` is `false` (opening a DRM-protected book
  /// throws), `coverImage` is `null`, and [EpubInfo.diagnostics] is a copy of
  /// the current [diagnostics].
  EpubInfo get info => EpubInfo(
    metadata: metadata,
    version: version,
    rendition: rendition,
    direction: spine.direction,
    cover: cover,
    drmProtected: false,
    contentFingerprint: contentFingerprint,
    diagnostics: diagnostics,
  );

  /// All diagnostics from opening and from later resource accesses, as a live
  /// unmodifiable view.
  List<Diagnostic> get diagnostics => _sink.collector.diagnostics;

  /// The manifest item whose path is exactly [path], or `null`.
  ManifestItem? manifestItemByPath(String path) {
    final index = _byPath ??= () {
      final map = <String, ManifestItem>{};
      for (final item in manifest.values) {
        map.putIfAbsent(item.path, () => item);
      }
      return map;
    }();
    return index[path];
  }

  /// The bytes of the resource at [path], a decoded path relative to the zip
  /// root.
  ///
  /// If the resource only exists with different letter case, it is returned
  /// and a `resource.caseMismatch` diagnostic is reported. Obfuscated fonts
  /// (IDPF/Adobe) listed in `encryption.xml` are returned deobfuscated.
  /// Throws [ResourceNotFoundException] if the resource does not exist,
  /// [BookClosedException] after [close],
  /// [ArchiveLimitExceededException] if the entry exceeds the book's
  /// [ZipLimits], [DrmProtectedException] if the entry is encrypted,
  /// [BookFileUnavailableException] if the book's file can no longer be read,
  /// and [CorruptArchiveException] if the entry is damaged.
  Future<Uint8List> resource(String path) async {
    if (_closed) throw const BookClosedException();
    try {
      final entry =
          _findEntry(_archive, path, _sink) ??
          (throw ResourceNotFoundException(path));
      final bytes = await _archive.read(entry);
      final algorithm = _obfuscated[entry.name] ?? _obfuscated[path];
      return algorithm == null ? bytes : _deobfuscate(bytes, algorithm, path);
    } on GalleyException {
      // Fechado durante a leitura: não é corrupção.
      if (_closed) throw const BookClosedException();
      rethrow;
    } catch (e) {
      if (_closed) throw const BookClosedException();
      throw CorruptArchiveException('Failed to read "$path": $e');
    }
  }

  /// The same as [resource], for a caller on the UI thread that keeps the
  /// bytes: large entries are inflated in another isolate, and the result
  /// never shares memory with the book. Closing the book while the read is
  /// in progress always throws [BookClosedException].
  @internal
  Future<Uint8List> resourceDetached(String path) async {
    if (_closed) throw const BookClosedException();
    try {
      final entry =
          _findEntry(_archive, path, _sink) ??
          (throw ResourceNotFoundException(path));
      final bytes = await _archive.readDetached(entry);
      if (_closed) throw const BookClosedException();
      final algorithm = _obfuscated[entry.name] ?? _obfuscated[path];
      return algorithm == null ? bytes : _deobfuscate(bytes, algorithm, path);
    } on GalleyException {
      if (_closed) throw const BookClosedException();
      rethrow;
    } catch (e) {
      if (_closed) throw const BookClosedException();
      throw CorruptArchiveException('Failed to read "$path": $e');
    }
  }

  /// The first [maxBytes] bytes of the resource at [path] (all of it when it
  /// is not larger), without reading or inflating the rest; see
  /// [ZipArchive.readPrefix] (the CRC-32 is only checked when the whole entry
  /// is read). Obfuscated fonts are read whole, deobfuscated, then cut.
  ///
  /// Throws the same exceptions as [resource].
  @internal
  Future<Uint8List> resourcePrefix(String path, int maxBytes) async {
    if (_closed) throw const BookClosedException();
    try {
      final entry =
          _findEntry(_archive, path, _sink) ??
          (throw ResourceNotFoundException(path));
      final algorithm = _obfuscated[entry.name] ?? _obfuscated[path];
      if (algorithm != null) {
        final bytes = _deobfuscate(await _archive.read(entry), algorithm, path);
        return bytes.length <= maxBytes
            ? bytes
            : Uint8List.sublistView(bytes, 0, maxBytes < 0 ? 0 : maxBytes);
      }
      return await _archive.readPrefix(entry, maxBytes);
    } on GalleyException {
      if (_closed) throw const BookClosedException();
      rethrow;
    } catch (e) {
      if (_closed) throw const BookClosedException();
      throw CorruptArchiveException('Failed to read "$path": $e');
    }
  }

  /// The CRC-32 and uncompressed size of the zip entry of the resource at
  /// [path] (found as [resource] finds it, without reporting a case
  /// mismatch), from the central directory: no file I/O. `null` when the
  /// entry does not exist. For an obfuscated font they are those of the
  /// stored (obfuscated) bytes, which still tell contents apart. The values
  /// are the declared ones, not checked against the data.
  ///
  /// Throws [BookClosedException] after [close].
  @internal
  ({int crc32, int size})? resourceStamp(String path) {
    if (_closed) throw const BookClosedException();
    final entry = _archive.entry(path) ?? _archive.entryIgnoringCase(path);
    return entry == null
        ? null
        : (crc32: entry.crc32, size: entry.uncompressedSize);
  }

  /// Reads the whole source (the complete `.epub`) without going through the
  /// zip.
  ///
  /// Throws [BookClosedException] after [close].
  @internal
  Future<Uint8List> readAllBytes() async {
    if (_closed) throw const BookClosedException();
    try {
      return await _archive.readAllSourceBytes();
    } on GalleyException {
      if (_closed) throw const BookClosedException();
      rethrow;
    } catch (e) {
      if (_closed) throw const BookClosedException();
      throw CorruptArchiveException('Failed to read the file: $e');
    }
  }

  /// The text of the resource at [path], decoded (BOM, UTF-16, windows-1252 or
  /// UTF-8).
  ///
  /// Throws the same exceptions as [resource].
  Future<String> resourceText(String path) async =>
      decodeText(await resource(path));

  /// Closes the book and the underlying file. Calling it again is harmless.
  ///
  /// The book ends up closed even if releasing the file fails, in which case
  /// this throws [CorruptArchiveException].
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _archive.close();
    } on GalleyException {
      rethrow;
    } catch (e) {
      throw CorruptArchiveException('Failed to close the file: $e');
    }
  }

  Uint8List _deobfuscate(Uint8List bytes, String algorithm, String path) {
    final ids = <String>[
      ?metadata.uniqueIdentifier,
      if (algorithm == adobeObfuscation)
        for (final id in metadata.identifiers)
          if (id.value != metadata.uniqueIdentifier) id.value,
    ];
    if (algorithm == idpfObfuscation && ids.isNotEmpty) {
      return deobfuscateIdpf(bytes, ids.first);
    }
    for (final id in ids) {
      try {
        return deobfuscateAdobe(bytes, id);
      } on FormatException {
        // Tenta o próximo identificador.
      }
    }
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.fontDeobfuscationFailed,
        message: ids.isEmpty
            ? 'Obfuscated font, but the book has no unique identifier.'
            : 'No identifier is a valid UUID for Adobe '
                  'obfuscation.',
        location: path,
      ),
    );
    return bytes;
  }
}

/// Resultado de [EpubBook._readPackage]: o OPF, a entrada dele no zip, o
/// caminho, o algoritmo de ofuscação por caminho das fontes e se o livro tem
/// DRM (só no modo tolerante; no outro, DRM lança).
typedef _Package = ({
  OpfDocument opf,
  ZipEntry opfEntry,
  String opfPath,
  Map<String, String> obfuscated,
  bool drm,
});

/// Impressão do conteúdo (`galley-cf1`): a única montagem, usada pelo livro
/// aberto e pelo resumo, para os dois nunca divergirem. Os itens vão na ordem
/// do manifest; a entrada de cada um é a mesma que `resource()` acha, mas sem
/// reportar diagnóstico de caixa: o getter preguiçoso não pode criar
/// diagnóstico depois da abertura.
String _fingerprintOf(ZipArchive zip, ZipEntry opfEntry, OpfDocument opf) =>
    computeContentFingerprint(
      opfEntry: opfEntry,
      manifestPaths: opf.manifest.values.map((item) => item.path),
      entryOf: (path) => zip.entry(path) ?? zip.entryIgnoringCase(path),
    );

/// Resolvedor de capa sobre [archive]; [read] lê o recurso pelo caminho.
CoverResolver _newCoverResolver(
  ZipArchive archive,
  OpfDocument opf,
  String opfPath,
  Map<String, String> obfuscated,
  DiagnosticSink sink, {
  required Future<Uint8List> Function(String path) read,
}) => CoverResolver(
  opf,
  opfPath: opfPath,
  entrySize: (path) => (archive.entry(path) ?? archive.entryIgnoringCase(path))
      ?.uncompressedSize,
  read: read,
  unreadable: (path) {
    final entry = archive.entry(path) ?? archive.entryIgnoringCase(path);
    return obfuscated.containsKey(path) ||
        (entry != null &&
            (entry.isEncrypted || obfuscated.containsKey(entry.name)));
  },
  sink: sink,
);

/// Repassa ao coletor interno e ao sink do chamador, se houver.
final class _BookSink implements DiagnosticSink {
  _BookSink(this._external);

  final DiagnosticSink? _external;
  final CollectingDiagnosticSink collector = CollectingDiagnosticSink();

  @override
  void report(Diagnostic diagnostic) {
    collector.report(diagnostic);
    _external?.report(diagnostic);
  }
}

/// Entrada com nome [path]; se só existir com outra caixa, reporta
/// `resource.caseMismatch` e a devolve.
ZipEntry? _findEntry(ZipArchive archive, String path, DiagnosticSink sink) {
  final exact = archive.entry(path);
  if (exact != null) return exact;
  final loose = archive.entryIgnoringCase(path);
  if (loose != null) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.resourceCaseMismatch,
        message: 'Resource found with different letter case: "${loose.name}".',
        location: path,
      ),
    );
  }
  return loose;
}

Future<void> _checkMimetype(ZipArchive archive, DiagnosticSink sink) async {
  final entry = archive.entry('mimetype');
  if (entry == null) {
    sink.report(
      const Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.mimetypeMissing,
        message: 'Missing mimetype file.',
        location: 'mimetype',
      ),
    );
    return;
  }
  if (!identical(archive.entries.first, entry)) {
    sink.report(
      const Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.mimetypeNotFirst,
        message: 'mimetype is not the first entry of the zip.',
        location: 'mimetype',
      ),
    );
  }
  final String content;
  try {
    content = latin1.decode(await archive.read(entry)).trim();
  } on DrmProtectedException {
    rethrow;
  } on GalleyException catch (e) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.mimetypeInvalid,
        message: 'Failed to read the mimetype: $e',
        location: 'mimetype',
      ),
    );
    return;
  }
  if (content != _mimetype) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.mimetypeInvalid,
        message: 'mimetype contains "$content", expected "$_mimetype".',
        location: 'mimetype',
      ),
    );
  }
}

/// Detecta DRM e devolve o algoritmo de ofuscação por caminho das fontes.
///
/// Sem [tolerateDrm], DRM lança [DrmProtectedException], cujo
/// [DrmProtectedException.algorithms] traz os algoritmos não suportados de
/// `encryption.xml` seguidos dos arquivos-marcadores de DRM encontrados
/// (`META-INF/rights.xml`, `META-INF/license.lcpl`). Com [tolerateDrm],
/// devolve `drm: true` (inclusive se o próprio `encryption.xml` estiver
/// cifrado no zip).
Future<({Map<String, String> obfuscated, bool drm})> _checkEncryption(
  ZipArchive archive,
  DiagnosticSink sink, {
  required bool tolerateDrm,
}) async {
  final entry = archive.entry(_encryptionPath);
  final List<EncryptedResource> resources;
  try {
    resources = entry == null
        ? const <EncryptedResource>[]
        : parseEncryptionXml(decodeText(await archive.read(entry)), sink);
  } on DrmProtectedException {
    if (!tolerateDrm) rethrow;
    return (obfuscated: const <String, String>{}, drm: true);
  }
  final unsupported = <String>{
    for (final r in resources)
      if (r.algorithm != idpfObfuscation && r.algorithm != adobeObfuscation)
        r.algorithm,
  };
  final markers = _drmMarkers.where((m) => archive.entry(m) != null);
  final drm = unsupported.isNotEmpty || markers.isNotEmpty;
  if (drm && !tolerateDrm) {
    throw DrmProtectedException([...unsupported, ...markers]);
  }
  return (
    obfuscated: {for (final r in resources) r.path: r.algorithm},
    drm: drm,
  );
}

/// Entrada do OPF: primeiro rootfile do `container.xml`, ou o primeiro
/// `.opf` do zip (com `container.containerMissing`).
Future<ZipEntry> _locatePackage(ZipArchive archive, DiagnosticSink sink) async {
  final container = archive.entry(_containerPath);
  String reason;
  if (container == null) {
    reason = 'META-INF/container.xml is missing';
  } else {
    final rootfiles = parseContainerXml(
      decodeText(await archive.read(container)),
      sink,
    );
    if (rootfiles.isEmpty) {
      reason = 'container.xml has no rootfile';
    } else {
      final found = _findEntry(archive, rootfiles.first, sink);
      if (found != null) return found;
      reason = 'rootfile "${rootfiles.first}" not found';
    }
  }
  final fallback = archive.entries
      .where((e) => e.name.toLowerCase().endsWith('.opf'))
      .firstOrNull;
  if (fallback == null) {
    throw MissingPackageDocumentException(
      'No package document (.opf) found ($reason).',
    );
  }
  sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.containerMissing,
      message: '$reason; using "${fallback.name}".',
      location: _containerPath,
    ),
  );
  return fallback;
}

/// Se alguma entrada de [points] (em qualquer nível) aponta para um arquivo.
bool _hasTarget(List<NavPoint> points) =>
    points.any((p) => p.path != null || _hasTarget(p.children));

Future<EpubNavigation> _loadNavigation(
  ZipArchive archive,
  OpfDocument opf,
  DiagnosticSink sink,
) async {
  Future<String?> text(ManifestItem item) async {
    final entry = _findEntry(archive, item.path, sink);
    return entry == null ? null : decodeText(await archive.read(entry));
  }

  final ncxItem = opf.ncxItem;
  Future<EpubNavigation?> readNcx(DiagnosticSink into) async {
    final ncxXml = ncxItem == null ? null : await text(ncxItem);
    return ncxXml == null
        ? null
        : parseNcx(ncxXml, ncxPath: ncxItem!.path, sink: into);
  }

  final navItem = opf.navItem;
  if (navItem != null) {
    final xhtml = await text(navItem);
    final nav = xhtml == null
        ? null
        : parseNavDocument(xhtml, navPath: navItem.path, sink: sink);
    if (nav != null) {
      if (_hasTarget(nav.toc)) return nav;
      // nav legível, mas o toc não leva a lugar nenhum (vazio, ausente ou só
      // rótulos sem link): o NCX, se tiver sumário, fica com o toc. Landmarks
      // e page-list do nav continuam valendo.
      // Os avisos do NCX só valem se ele for usado.
      final ncxDiagnostics = CollectingDiagnosticSink();
      final ncx = await readNcx(ncxDiagnostics);
      if (ncx == null || !_hasTarget(ncx.toc)) return nav;
      ncxDiagnostics.diagnostics.forEach(sink.report);
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.navFallbackToNcx,
          message:
              'Navigation document has no usable table of contents entry; '
              'using the NCX table of contents.',
          location: ncxItem!.path,
        ),
      );
      return EpubNavigation(
        toc: ncx.toc,
        pageList: nav.pageList.isNotEmpty ? nav.pageList : ncx.pageList,
        landmarks: nav.landmarks,
      );
    }
  }

  final ncx = await readNcx(sink);
  if (ncx != null) {
    // No EPUB 2 o NCX é a navegação normal; só no EPUB 3 é um fallback.
    if (navItem != null || opf.version == EpubVersion.epub3) {
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.navFallbackToNcx,
          message: navItem == null
              ? 'EPUB 3 without a navigation document; using the NCX.'
              : 'Missing or invalid navigation document; using the NCX.',
          location: ncxItem!.path,
        ),
      );
    }
    return ncx;
  }

  sink.report(
    const Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.navMissing,
      message: 'No usable navigation (nav.xhtml or NCX).',
    ),
  );
  return EpubNavigation.empty;
}
