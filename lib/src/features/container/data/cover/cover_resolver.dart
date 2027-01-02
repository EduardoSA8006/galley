import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/errors/galley_exception.dart';
import '../../../../core/path/epub_path.dart';
import '../../domain/models/epub_cover.dart';
import '../../domain/models/epub_meta_entry.dart';
import '../../domain/models/manifest.dart';
import '../../domain/models/opf_document.dart';
import '../text/decode_text.dart';
import 'cover_page_scanner.dart';
import 'image_sniffer.dart';

/// Tamanho máximo (descomprimido) de uma página de capa XHTML lida.
const int kCoverPageMaxBytes = 64 * 1024;

/// Páginas de capa XHTML que a abertura pode ler.
const int kCoverOpenPageBudget = 1;

/// Páginas de capa XHTML que a resolução pode ler no total (abertura mais
/// `readCover`).
const int kCoverPageBudget = 3;

/// Cascata da capa (§9 do spec): monta os candidatos a partir do OPF e do
/// diretório central do zip, resolve a referência da abertura e valida os
/// bytes no [readCover].
///
/// Os passos 1–3 (`cover-image`, `meta cover`, `guide`) geram candidatos em
/// ordem; os heurísticos (imagem no spine, página do spine, nome no manifest)
/// só entram se aqueles não deram nenhum. Cada página XHTML lida fica
/// guardada, e as leituras da abertura contam no teto de [kCoverPageBudget].
final class CoverResolver {
  /// Cria o resolvedor sobre [opf], localizado em [opfPath].
  ///
  /// [entrySize] dá o tamanho descomprimido da entrada (aceitando outra
  /// caixa), ou `null` se não existe; [read] lê a entrada e lança
  /// [GalleyException]; [unreadable] diz se o recurso está cifrado (no
  /// `encryption.xml` ou na própria entrada do zip). Com [skipDeclared], os
  /// passos 1–3 são ignorados (teste do acervo).
  CoverResolver(
    this._opf, {
    required this._opfPath,
    required this._entrySize,
    required this._read,
    required this._unreadable,
    required this._sink,
    @visibleForTesting this._skipDeclared = false,
  });

  final OpfDocument _opf;
  final String _opfPath;
  final int? Function(String path) _entrySize;
  final Future<Uint8List> Function(String path) _read;
  final bool Function(String path) _unreadable;
  final DiagnosticSink _sink;
  final bool _skipDeclared;

  /// Resultado de cada página já examinada: a imagem achada, ou `null`.
  final Map<String, _ImageCandidate?> _pages = {};
  final Set<String> _reported = {};
  int _pagesRead = 0;
  int _pagesParsed = 0;

  late final List<_Candidate> _candidates = _collect();

  /// Páginas XHTML lidas até agora.
  @visibleForTesting
  int get pagesRead => _pagesRead;

  /// Páginas XHTML lidas que foram analisadas pelo [scanCoverPage].
  @visibleForTesting
  int get pagesParsed => _pagesParsed;

  /// Primeiro candidato, sem validar os bytes, lendo no máximo
  /// [kCoverOpenPageBudget] página.
  ///
  /// Se o primeiro candidato é uma página que não cabe no orçamento, devolve
  /// `null`: a capa fica para o [readCover]. As exceções são as dele.
  Future<EpubCover?> resolveAtOpen() async {
    final cover = await _walk<EpubCover>(
      kCoverOpenPageBudget,
      (image) async => image.cover,
      // Sem diagnóstico de propósito: o teto da abertura não é falha, e o
      // readCover segue para as páginas seguintes (e reporta o seu teto).
      onLimit: () {},
    );
    if (cover != null && cover.confidence == EpubCoverConfidence.heuristic) {
      _reportHeuristic(cover);
    }
    return cover;
  }

  /// Bytes da capa, do primeiro candidato que passa na validação (§9.2), ou
  /// `null` com diagnóstico. Lê até [kCoverPageBudget] páginas no total.
  ///
  /// Só [BookClosedException] e [BookFileUnavailableException] atravessam;
  /// qualquer outra [GalleyException] vira `cover.unreadable` e a cascata
  /// segue. Uma falha do disco não diz nada da capa: a próxima chamada tenta
  /// de novo.
  ///
  /// Chamadas simultâneas são serializadas: cada uma começa depois que a
  /// anterior termina, então o teto de páginas vale para todas juntas.
  Future<EpubCoverImage?> readCover() {
    final result = _pending.then((_) => _readCover());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _pending = Future.value();

  Future<EpubCoverImage?> _readCover() => _walk<EpubCoverImage>(
    kCoverPageBudget,
    _validate,
    onLimit: () => _report(
      DiagnosticCodes.coverPageLimit,
      'Limit of $kCoverPageBudget XHTML cover pages reached without finding '
      'the cover.',
      _opfPath,
    ),
  );

  /// Visita as imagens candidatas em ordem, abrindo as páginas enquanto
  /// [budget] permite; para no primeiro resultado não nulo de [visit]. Uma
  /// página que precisa de leitura além do orçamento encerra a busca.
  Future<T?> _walk<T>(
    int budget,
    Future<T?> Function(_ImageCandidate image) visit, {
    required void Function() onLimit,
  }) async {
    final visited = <String>{};
    for (final candidate in _candidates) {
      final _ImageCandidate? image;
      switch (candidate) {
        case _ImageCandidate():
          image = candidate;
        case _PageCandidate(:final path):
          if (!_pages.containsKey(path)) {
            final skip = _pageSkipReason(path);
            if (skip != null) {
              _pageFailed(candidate, skip);
              _pages[path] = null;
            } else if (_pagesRead >= budget) {
              onLimit();
              return null;
            } else {
              _pages[path] = await _scanPage(candidate);
            }
          }
          image = _pages[path];
      }
      if (image == null || !visited.add(image.cover.path)) continue;
      final result = await visit(image);
      if (result != null) return result;
    }
    _report(DiagnosticCodes.coverNone, 'No cover found.', _opfPath);
    return null;
  }

  String? _pageSkipReason(String path) {
    if (_unreadable(path)) return 'Encrypted cover page; not read.';
    final size = _entrySize(path);
    if (size == null) return 'Cover page not found in the zip.';
    if (size > kCoverPageMaxBytes) {
      return 'Cover page has $size bytes (over '
          '$kCoverPageMaxBytes); not read.';
    }
    return null;
  }

  Future<_ImageCandidate?> _scanPage(_PageCandidate page) async {
    _pagesRead++;
    final Uint8List bytes;
    try {
      bytes = await _read(page.path);
    } on BookClosedException {
      rethrow;
    } on BookFileUnavailableException {
      // Nada se sabe da página: ela fica por ler e não gasta o teto.
      _pagesRead--;
      rethrow;
    } on GalleyException catch (e) {
      _pageFailed(page, 'Failed to read the cover page: ${e.message}');
      return null;
    }
    // Sem tag de imagem, o scanCoverPage daria null: poupa a decodificação
    // e o parse (a página heurística quase sempre é um capítulo de texto).
    // UTF-16 não é compatível com ASCII nos bytes: vai sempre ao parse.
    final utf16 =
        bytes.length >= 2 &&
        ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
            (bytes[0] == 0xFE && bytes[1] == 0xFF));
    final CoverPageImage? found;
    if (!utf16 && !mayHaveImageTagBytes(bytes)) {
      found = null;
    } else {
      _pagesParsed++;
      found = scanCoverPage(
        decodeText(bytes),
        pagePath: page.path,
        strict: page.strict,
        guideTitlePage: page.guideTitlePage,
      );
    }
    if (found == null) {
      _pageFailed(page, 'Cover page has no recognizable cover image.');
      return null;
    }
    for (final path in found.paths) {
      final target = _target(path);
      // `<img src="x.xhtml">` não vira capa: só imagem, ou tipo desconhecido
      // (decidido pelo farejo no readCover).
      if (target == null ||
          !(_isImage(target.mediaType) || target.mediaType == _octetStream)) {
        continue;
      }
      return _ImageCandidate(
        EpubCover(
          path: target.path,
          mediaType: target.mediaType,
          source: EpubCoverSource.coverPage,
          confidence: page.confidence,
          pagePath: page.path,
        ),
        marked: found.marked,
      );
    }
    _pageFailed(
      page,
      'Image "${found.paths.first}" of the cover page is in neither the '
      'manifest nor the zip, or is not an image.',
    );
    return null;
  }

  /// Só a página declarada falha de verdade; a do spine é um palpite, e
  /// quase sempre um capítulo comum.
  void _pageFailed(_PageCandidate page, String reason) {
    if (page.confidence == EpubCoverConfidence.heuristic) return;
    _report(DiagnosticCodes.coverUnreadable, reason, page.path);
  }

  Future<EpubCoverImage?> _validate(_ImageCandidate image) async {
    final cover = image.cover;
    void fail(String reason) =>
        _report(DiagnosticCodes.coverUnreadable, reason, cover.path);

    if (_unreadable(cover.path)) {
      fail('Encrypted cover image.');
      return null;
    }
    if (_entrySize(cover.path) == null) {
      fail('Cover image not found in the zip.');
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = await _read(cover.path);
    } on BookClosedException {
      rethrow;
    } on BookFileUnavailableException {
      rethrow;
    } on GalleyException catch (e) {
      fail('Failed to read the cover image: ${e.message}');
      return null;
    }
    final sniffed = sniffImage(bytes);
    if (sniffed == null) {
      fail('The cover bytes are not a recognized image.');
      return null;
    }
    if (cover.confidence == EpubCoverConfidence.heuristic) {
      final rejection = _heuristicRejection(sniffed, bytes.length, image);
      if (rejection != null) {
        fail('Heuristic cover rejected: $rejection.');
        return null;
      }
    }
    final declared = _normalizeMediaType(cover.mediaType);
    if (declared != _octetStream && declared != sniffed.mediaType) {
      _report(
        DiagnosticCodes.coverMediaTypeMismatch,
        'Cover declared as "${cover.mediaType}", but the bytes are '
        '"${sniffed.mediaType}"; the sniffed type is used.',
        cover.path,
      );
    }
    if (cover.confidence == EpubCoverConfidence.heuristic) {
      _reportHeuristic(cover);
    }
    return EpubCoverImage(
      bytes: bytes,
      mediaType: sniffed.mediaType,
      declaredMediaType: cover.mediaType,
      width: sniffed.width,
      height: sniffed.height,
      isRaster: sniffed.isRaster,
      cover: cover,
    );
  }

  /// Filtro só dos heurísticos (§9.2): menor lado ≥ 200 px, altura/largura
  /// entre 1,0 e 2,2, e nada de PNG com alfa abaixo de 5 KB sem marca de
  /// capa. Dimensões desconhecidas não passam.
  String? _heuristicRejection(
    SniffedImage sniffed,
    int size,
    _ImageCandidate image,
  ) {
    final w = sniffed.width;
    final h = sniffed.height;
    if (w == null || h == null || w <= 0 || h <= 0) {
      return 'unknown dimensions';
    }
    final shortest = math.min(w, h);
    if (shortest < 200) return 'shortest side is $shortest px (minimum 200)';
    final ratio = h / w;
    if (ratio < 1.0 || ratio > 2.2) {
      return '${w}x$h, aspect ratio ${ratio.toStringAsFixed(2)} outside '
          '1.0–2.2';
    }
    if (size < 5 * 1024 && sniffed.hasAlpha && !image.marked) {
      return '$size-byte PNG with alpha and no cover mark';
    }
    return null;
  }

  // --- Candidatos -----------------------------------------------------------

  List<_Candidate> _collect() {
    final out = <_Candidate>[];
    final images = <String>{};
    final pages = <String>{};

    void addImage(
      String path,
      String mediaType,
      EpubCoverSource source,
      EpubCoverConfidence confidence, {
      required bool marked,
    }) {
      if (!images.add(path)) return;
      out.add(
        _ImageCandidate(
          EpubCover(
            path: path,
            mediaType: mediaType,
            source: source,
            confidence: confidence,
          ),
          marked: marked,
        ),
      );
    }

    void addPage(
      String path,
      EpubCoverConfidence confidence, {
      bool strict = false,
      bool guideTitlePage = false,
    }) {
      if (!pages.add(path)) return;
      out.add(
        _PageCandidate(
          path,
          confidence,
          strict: strict,
          guideTitlePage: guideTitlePage,
        ),
      );
    }

    void addDeclared(_Target target, EpubCoverSource source) {
      if (_isImage(target.mediaType)) {
        addImage(
          target.path,
          target.mediaType,
          source,
          EpubCoverConfidence.declared,
          marked: true,
        );
      } else if (_isDocument(target.mediaType)) {
        addPage(target.path, EpubCoverConfidence.derived);
      }
    }

    if (!_skipDeclared) {
      // 1. `cover-image` como token de `properties`.
      final coverImages = [
        for (final item in _opf.manifest.values)
          if (item.properties.contains('cover-image')) item,
      ];
      if (coverImages.length > 1) {
        _report(
          DiagnosticCodes.coverMultiple,
          '${coverImages.length} items with cover-image; the first one is used '
          '("${coverImages.first.path}").',
          _opfPath,
        );
      }
      for (final item in coverImages) {
        addDeclared(_targetOf(item), EpubCoverSource.coverImage);
      }

      // 2. `<meta name="cover" content="...">`.
      for (final m in _opf.metadata.meta) {
        if (m.kind != EpubMetaKind.name ||
            m.refines != null ||
            m.property.trim().toLowerCase() != 'cover') {
          continue;
        }
        final content = m.value.trim();
        final target = content.isEmpty ? null : _resolveMeta(content);
        if (target == null ||
            !(_isImage(target.mediaType) || _isDocument(target.mediaType))) {
          _report(
            DiagnosticCodes.coverMetaUnresolved,
            'meta cover "$content" points to neither an image nor a page of the '
            'package.',
            _opfPath,
          );
          continue;
        }
        if (_isDocument(target.mediaType)) {
          _report(
            DiagnosticCodes.coverMetaPointsToDocument,
            'meta cover "$content" points to the document "${target.path}"; '
            'treated as a cover page.',
            _opfPath,
          );
        }
        addDeclared(target, EpubCoverSource.metaCover);
      }

      // 3. `guide`.
      for (final ref in _opf.guide) {
        if (!_guideCoverTypes.contains(ref.type)) continue;
        final target = _target(ref.path);
        if (target != null) addDeclared(target, EpubCoverSource.guide);
      }
    }

    if (out.isNotEmpty) return out;

    // 4 e 5 (heurísticos): primeiro item linear do spine.
    final first = _opf.spine.items.where((s) => s.linear).firstOrNull?.item;
    if (first != null) {
      if (_isImage(first.mediaType)) {
        addImage(
          first.path,
          first.mediaType,
          EpubCoverSource.spineImage,
          EpubCoverConfidence.heuristic,
          marked: false,
        );
      } else if (_isDocument(first.mediaType)) {
        addPage(
          first.path,
          EpubCoverConfidence.heuristic,
          strict: true,
          guideTitlePage: _opf.guide.any(
            (r) => r.type == 'title-page' && r.path == first.path,
          ),
        );
      }
    }

    // 6. Nome no manifest; empate pela maior entrada.
    final named = [
      for (final item in _opf.manifest.values)
        if (_isRaster(item.mediaType) &&
            (_coverName.hasMatch(_stem(item.path)) ||
                _coverName.hasMatch(item.id)))
          item,
    ];
    final sizes = [for (final i in named) _entrySize(i.path) ?? -1];
    final order = List.generate(named.length, (i) => i)
      ..sort((a, b) {
        final bySize = sizes[b].compareTo(sizes[a]);
        return bySize != 0 ? bySize : a.compareTo(b);
      });
    for (final item in order.map((i) => named[i])) {
      addImage(
        item.path,
        item.mediaType,
        EpubCoverSource.manifestName,
        EpubCoverConfidence.heuristic,
        marked: true,
      );
    }

    return out;
  }

  /// `meta cover` por id exato, id sem caixa e caminho relativo ao OPF.
  _Target? _resolveMeta(String content) {
    final exact = _opf.manifest[content];
    if (exact != null) return _targetOf(exact);
    final lower = content.toLowerCase();
    for (final item in _opf.manifest.values) {
      if (item.id.toLowerCase() == lower) return _targetOf(item);
    }
    final resolved = resolveHref(_opfPath, content);
    if (resolved == null || resolved.path.isEmpty) return null;
    return _target(resolved.path);
  }

  /// Item do manifest com [path] (exato, depois sem caixa; o caminho
  /// devolvido é o do item) ou entrada do zip; `null` se não existe em
  /// nenhum dos dois.
  _Target? _target(String path) {
    final item =
        _manifestByPath[path] ?? _manifestByLowerPath[path.toLowerCase()];
    if (item != null) return (path: item.path, mediaType: item.mediaType);
    if (_entrySize(path) == null) return null;
    return (path: path, mediaType: _mediaTypeByExtension(path));
  }

  late final Map<String, ManifestItem> _manifestByPath = {
    for (final item in _opf.manifest.values.toList().reversed) item.path: item,
  };
  late final Map<String, ManifestItem> _manifestByLowerPath = {
    for (final item in _opf.manifest.values.toList().reversed)
      item.path.toLowerCase(): item,
  };

  // --- Diagnósticos ---------------------------------------------------------

  void _reportHeuristic(EpubCover cover) => _report(
    DiagnosticCodes.coverHeuristic,
    'Cover found by heuristics only (${cover.source.name}).',
    cover.path,
  );

  /// Reporta uma vez por código, local e mensagem: [readCover] pode rodar
  /// várias vezes sobre os mesmos candidatos.
  void _report(String code, String message, String location) {
    if (!_reported.add('$code\u0000$location\u0000$message')) return;
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: code,
        message: message,
        location: location,
      ),
    );
  }
}

typedef _Target = ({String path, String mediaType});

_Target _targetOf(ManifestItem item) =>
    (path: item.path, mediaType: item.mediaType);

sealed class _Candidate {
  const _Candidate();
}

/// Imagem candidata; [marked] é a marca de capa usada pelo filtro dos
/// heurísticos.
final class _ImageCandidate extends _Candidate {
  const _ImageCandidate(this.cover, {required this.marked});

  final EpubCover cover;
  final bool marked;
}

/// Página XHTML a examinar com o [scanCoverPage].
final class _PageCandidate extends _Candidate {
  const _PageCandidate(
    this.path,
    this.confidence, {
    required this.strict,
    required this.guideTitlePage,
  });

  final String path;
  final EpubCoverConfidence confidence;
  final bool strict;
  final bool guideTitlePage;
}

const Set<String> _guideCoverTypes = {
  'cover',
  'other.ms-coverimage-standard',
  'other.ms-coverimage',
  'coverimagestandard',
};

final RegExp _coverName = RegExp(
  r'^(cover|capa|portada|couverture|copertina|umschlag|表紙|封面)'
  r'([-_ .]?(image|img|front|art|\d+))?$',
  caseSensitive: false,
);

const String _octetStream = 'application/octet-stream';

bool _isImage(String mediaType) =>
    mediaType.trim().toLowerCase().startsWith('image/');

bool _isRaster(String mediaType) =>
    _isImage(mediaType) && _normalizeMediaType(mediaType) != 'image/svg+xml';

bool _isDocument(String mediaType) {
  final t = mediaType.trim().toLowerCase();
  return t == 'application/xhtml+xml' || t == 'text/html';
}

String _normalizeMediaType(String mediaType) {
  final t = mediaType.trim().toLowerCase();
  return switch (t) {
    'image/jpg' || 'image/pjpeg' => 'image/jpeg',
    'image/x-png' => 'image/png',
    _ => t,
  };
}

/// Nome do arquivo sem diretório nem extensão.
String _stem(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String _mediaTypeByExtension(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1);
  return switch (ext) {
    'jpg' || 'jpeg' || 'jpe' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'bmp' => 'image/bmp',
    'svg' => 'image/svg+xml',
    'avif' => 'image/avif',
    'heic' => 'image/heic',
    'xhtml' || 'xht' => 'application/xhtml+xml',
    'html' || 'htm' => 'text/html',
    _ => _octetStream,
  };
}
