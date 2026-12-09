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

/// Livro EPUB aberto: metadados, manifest, spine, navegação e acesso aos
/// recursos.
///
/// Os recursos são lidos sob demanda do zip e não ficam em cache (memória
/// mínima). Feche com [close] ao terminar. Só [GalleyException] escapa desta
/// API; problemas recuperáveis viram [Diagnostic] em [diagnostics].
final class EpubBook {
  EpubBook._(
    this._archive,
    this._opf,
    this.packagePath,
    this.navigation,
    this._obfuscated,
    this._sink,
    this._origin,
  );

  /// Abre o EPUB do arquivo em [path], lendo-o sob demanda.
  ///
  /// Arquivo inexistente ou ilegível lança [NotAnEpubException]. Os demais
  /// erros são os de [fromBytes]. Se a abertura falhar, o arquivo é fechado.
  static Future<EpubBook> open(
    String path, {
    DiagnosticSink? diagnostics,
    ZipLimits limits = const ZipLimits(),
  }) async => _openSource(
    await _openFile(path),
    diagnostics,
    limits,
    EpubFileOrigin(path, limits: limits),
  );

  /// Abre o EPUB contido em [bytes] (sem copiá-los: não os altere enquanto o
  /// livro estiver aberto).
  ///
  /// Lança [NotAnEpubException] se não for um zip,
  /// [DrmProtectedException] se houver DRM,
  /// [MissingPackageDocumentException] se não houver OPF legível,
  /// [ArchiveLimitExceededException] se um limite de [limits] for excedido e
  /// [CorruptArchiveException] para qualquer outra falha.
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

  /// Abre o EPUB sobre uma [ByteSource] arbitrária (injeção em testes).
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
      throw CorruptArchiveException('Falha ao interpretar o EPUB: $e');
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
    );
    book._cover = await book._coverResolver.resolveAtOpen();
    return book;
  }

  /// Lê o resumo do EPUB em [path] sem montar o livro: metadados, versão,
  /// rendition, direção e capa, sem sumário. Abre e fecha o arquivo, mesmo
  /// em erro.
  ///
  /// Barato: não lê a navegação e, sem [withCover], lê no máximo uma página
  /// de capa XHTML pequena (como a abertura). Com [withCover], lê e valida
  /// os bytes da capa na mesma abertura (o mesmo que [readCover], com o teto
  /// de três páginas XHTML), e [EpubInfo.cover] passa a ser o candidato de
  /// fato usado.
  ///
  /// Tolera DRM: em vez de lançar [DrmProtectedException], devolve
  /// [EpubInfo.drmProtected] `true` com os metadados do OPF, sem capa e com
  /// `cover.drm`. Lança [NotAnEpubException] (arquivo inexistente, ilegível
  /// ou que não é zip), [MissingPackageDocumentException] (sem OPF legível,
  /// inclusive cifrado), [ArchiveLimitExceededException] e
  /// [CorruptArchiveException].
  ///
  /// Dart puro e com resultado enviável, serve para ler a estante fora do
  /// isolate raiz:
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
  }) async => _readInfo(await _openFile(path), withCover, limits, diagnostics);

  /// Como [readInfo], sobre o EPUB contido em [bytes] (sem copiá-los).
  static Future<EpubInfo> readInfoFromBytes(
    Uint8List bytes, {
    bool withCover = false,
    ZipLimits limits = const ZipLimits(),
    DiagnosticSink? diagnostics,
  }) => _readInfo(MemoryByteSource(bytes), withCover, limits, diagnostics);

  /// Como [readInfo], sobre uma [ByteSource] arbitrária (injeção em testes).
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
            message: 'Livro com DRM: a capa não é procurada.',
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
        diagnostics: sink.collector.diagnostics,
      );
    } on GalleyException {
      rethrow;
    } catch (e) {
      throw CorruptArchiveException('Falha ao interpretar o EPUB: $e');
    } finally {
      try {
        await (archive?.close() ?? source.close());
      } catch (_) {
        // O resumo já foi lido (ou a falha original é a que interessa).
      }
    }
  }

  /// Fonte do arquivo em [path]; inexistente ou ilegível lança
  /// [NotAnEpubException].
  static Future<ByteSource> _openFile(String path) async {
    try {
      return await FileByteSource.open(path);
    } on GalleyException {
      rethrow;
    } catch (e) {
      throw NotAnEpubException('Não foi possível abrir o arquivo "$path": $e');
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
          'Documento de pacote ilegível: $what cifrado.',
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
    final opfText = await step(
      'OPF',
      () async => decodeText(await archive.read(opfEntry)),
    );
    final opf = parseOpf(opfText, opfPath: opfEntry.name, sink: sink);
    return (
      opf: opf,
      opfPath: opfEntry.name,
      obfuscated: encryption.obfuscated,
      drm: encryption.drm,
    );
  }

  final ZipArchive _archive;
  final OpfDocument _opf;
  final _BookSink _sink;
  final EpubOrigin? _origin;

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

  /// Caminho do documento de pacote (OPF) no zip.
  final String packagePath;

  /// Navegação (sumário, lista de páginas e marcos).
  final EpubNavigation navigation;

  /// De onde o livro foi aberto (caminho ou bytes, com os limites da
  /// abertura), para o worker reabri-lo; `null` se aberto por `fromSource`.
  @internal
  EpubOrigin? get origin => _origin;

  /// Versão do EPUB.
  EpubVersion get version => _opf.version;

  /// Metadados da publicação.
  EpubMetadata get metadata => _opf.metadata;

  /// Itens do manifest por id.
  Map<String, ManifestItem> get manifest => _opf.manifest;

  /// Ordem de leitura. Itens cujo arquivo falta no zip continuam aqui; o
  /// erro só aparece ao acessar o recurso.
  EpubSpine get spine => _opf.spine;

  /// Propriedades de rendition.
  EpubRendition get rendition => _opf.rendition;

  /// Referência à imagem de capa, resolvida na abertura sem ler bytes de
  /// imagem (no máximo uma página de capa XHTML pequena); `null` se nenhum
  /// candidato coube nessa leitura.
  ///
  /// É o primeiro candidato antes da validação: a fonte de verdade é
  /// [readCover], que pode acabar usando um candidato posterior.
  EpubCover? get cover => _cover;

  /// Bytes da capa, validados pelo formato (e, nas capas heurísticas, pela
  /// proporção), passando ao candidato seguinte quando um falha; lê até três
  /// páginas de capa XHTML no total.
  ///
  /// Capa ruim ou ausente dá `null` com diagnóstico (`cover.*`), nunca
  /// exceção. Lança [BookClosedException] após [close], inclusive se o livro
  /// for fechado durante a leitura.
  Future<EpubCoverImage?> readCover() async {
    if (_closed) throw const BookClosedException();
    final image = await _coverResolver.readCover();
    if (_closed) throw const BookClosedException();
    return image;
  }

  /// Resumo do livro aberto, como o de [readInfo] sem `withCover`:
  /// `drmProtected` `false` (com DRM a abertura lança), sem `coverImage` e
  /// com uma cópia dos [diagnostics] atuais.
  EpubInfo get info => EpubInfo(
    metadata: metadata,
    version: version,
    rendition: rendition,
    direction: spine.direction,
    cover: cover,
    drmProtected: false,
    diagnostics: diagnostics,
  );

  /// Todos os diagnósticos da abertura e dos acessos a recursos posteriores
  /// (visão viva e não modificável).
  List<Diagnostic> get diagnostics => _sink.collector.diagnostics;

  /// Item do manifest cujo caminho é exatamente [path], ou `null`.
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

  /// Bytes do recurso em [path] (caminho na raiz do zip, já decodificado).
  ///
  /// Se só existir com outra caixa, devolve-o e reporta
  /// `resource.caseMismatch`. Fontes ofuscadas (IDPF/Adobe) listadas em
  /// `encryption.xml` são devolvidas desofuscadas. Lança
  /// [ResourceNotFoundException] se não existir e [BookClosedException] após
  /// [close].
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
      throw CorruptArchiveException('Falha ao ler "$path": $e');
    }
  }

  /// Lê a fonte inteira (o `.epub` completo) sem passar pelo zip.
  ///
  /// Lança [BookClosedException] após [close].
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
      throw CorruptArchiveException('Falha ao ler o arquivo: $e');
    }
  }

  /// Texto do recurso em [path], decodificado (BOM/UTF-16/latin1/UTF-8).
  Future<String> resourceText(String path) async =>
      decodeText(await resource(path));

  /// Fecha o livro e o arquivo subjacente. Chamadas repetidas são
  /// inofensivas.
  ///
  /// O livro fica fechado mesmo se a liberação do arquivo falhar; nesse caso
  /// lança [CorruptArchiveException].
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _archive.close();
    } on GalleyException {
      rethrow;
    } catch (e) {
      throw CorruptArchiveException('Falha ao fechar o arquivo: $e');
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
            ? 'Fonte ofuscada, mas o livro não tem identificador único.'
            : 'Nenhum identificador é um UUID válido para a ofuscação '
                  'Adobe.',
        location: path,
      ),
    );
    return bytes;
  }
}

/// Resultado de [EpubBook._readPackage]: o OPF, o caminho dele, o algoritmo
/// de ofuscação por caminho das fontes e se o livro tem DRM (só no modo
/// tolerante; no outro, DRM lança).
typedef _Package = ({
  OpfDocument opf,
  String opfPath,
  Map<String, String> obfuscated,
  bool drm,
});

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
        message: 'Recurso encontrado com caixa diferente: "${loose.name}".',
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
        message: 'Arquivo mimetype ausente.',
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
        message: 'mimetype não é a primeira entrada do zip.',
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
        message: 'Não foi possível ler o mimetype: $e',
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
        message: 'mimetype contém "$content", esperado "$_mimetype".',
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
    reason = 'META-INF/container.xml ausente';
  } else {
    final rootfiles = parseContainerXml(
      decodeText(await archive.read(container)),
      sink,
    );
    if (rootfiles.isEmpty) {
      reason = 'container.xml sem rootfile';
    } else {
      final found = _findEntry(archive, rootfiles.first, sink);
      if (found != null) return found;
      reason = 'rootfile "${rootfiles.first}" inexistente';
    }
  }
  final fallback = archive.entries
      .where((e) => e.name.toLowerCase().endsWith('.opf'))
      .firstOrNull;
  if (fallback == null) {
    throw MissingPackageDocumentException(
      'Nenhum documento de pacote (.opf) encontrado ($reason).',
    );
  }
  sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.containerMissing,
      message: '$reason; usando "${fallback.name}".',
      location: _containerPath,
    ),
  );
  return fallback;
}

Future<EpubNavigation> _loadNavigation(
  ZipArchive archive,
  OpfDocument opf,
  DiagnosticSink sink,
) async {
  Future<String?> text(ManifestItem item) async {
    final entry = _findEntry(archive, item.path, sink);
    return entry == null ? null : decodeText(await archive.read(entry));
  }

  final navItem = opf.navItem;
  if (navItem != null) {
    final xhtml = await text(navItem);
    final nav = xhtml == null
        ? null
        : parseNavDocument(xhtml, navPath: navItem.path, sink: sink);
    if (nav != null) return nav;
  }

  final ncxItem = opf.ncxItem;
  final ncxXml = ncxItem == null ? null : await text(ncxItem);
  final ncx = ncxXml == null
      ? null
      : parseNcx(ncxXml, ncxPath: ncxItem!.path, sink: sink);
  if (ncx != null) {
    // No EPUB 2 o NCX é a navegação normal; só no EPUB 3 é um fallback.
    if (navItem != null || opf.version == EpubVersion.epub3) {
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.navFallbackToNcx,
          message: navItem == null
              ? 'EPUB 3 sem documento de navegação; usando o NCX.'
              : 'Documento de navegação ausente ou inválido; usando o NCX.',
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
      message: 'Nenhuma navegação utilizável (nav.xhtml ou NCX).',
    ),
  );
  return EpubNavigation.empty;
}
