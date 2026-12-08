/// JSON do [EpubInfo] e da referência da capa ([EpubCover]), spec §10.
///
/// `v` só na raiz do [EpubInfo] (a mesma versão do esquema dos metadados);
/// o `metadata` aninhado não o repete. Bytes da capa, [EpubCoverImage] e
/// diagnósticos nunca entram. Nomes de enum escritos à mão; a leitura
/// ignora chaves desconhecidas e trata `null` como ausente; tipo errado,
/// campo obrigatório ausente, enum desconhecido ou `v` fora do suportado
/// lançam [FormatException] com o caminho da chave.
library;

import '../models/epub_cover.dart';
import '../models/epub_info.dart';
import '../models/epub_metadata.dart';
import '../models/rendition.dart';
import '../models/spine.dart';
import 'metadata_json.dart';

// --- EpubInfo. ---

/// Codifica [info] com `v`.
Map<String, Object?> encodeInfo(EpubInfo info) => {
  'v': kMetadataJsonVersion,
  'metadata': encodeMetadata(info.metadata, root: false),
  'version': _versionWire(info.version),
  'rendition': encodeRendition(info.rendition),
  'direction': _directionWire(info.direction),
  'drmProtected': info.drmProtected,
  if (info.cover case final cover?) 'cover': encodeCover(cover),
};

/// Decodifica [json]; exige `v` entre 1 e [kMetadataJsonVersion].
///
/// `rendition` e `direction` ausentes valem os padrões.
EpubInfo decodeInfo(Object? json) {
  final r = _Reader.of(json, r'$');
  final v = r.value<int>('v', 'inteiro', required: true)!;
  if (v < 1 || v > kMetadataJsonVersion) {
    throw r.error(
      'v',
      'versão $v não suportada (máximo $kMetadataJsonVersion)',
    );
  }
  final rendition = r.raw('rendition');
  final cover = r.raw('cover');
  return EpubInfo(
    metadata: decodeMetadata(
      r.raw('metadata') ?? (throw r.error('metadata', 'obrigatório ausente')),
      root: false,
    ),
    version: r.enumValue('version', _versionOf, required: true)!,
    rendition: rendition == null
        ? const EpubRendition()
        : decodeRendition(rendition),
    direction:
        r.enumValue('direction', _directionOf) ??
        PageProgressionDirection.unspecified,
    cover: cover == null ? null : _decodeCover(_Reader.of(cover, r'$.cover')),
    drmProtected: r.value<bool>('drmProtected', 'booleano', required: true)!,
  );
}

String _versionWire(EpubVersion v) => switch (v) {
  EpubVersion.epub2 => 'epub2',
  EpubVersion.epub3 => 'epub3',
};

EpubVersion? _versionOf(String wire) => switch (wire) {
  'epub2' => EpubVersion.epub2,
  'epub3' => EpubVersion.epub3,
  _ => null,
};

String _directionWire(PageProgressionDirection d) => switch (d) {
  PageProgressionDirection.ltr => 'ltr',
  PageProgressionDirection.rtl => 'rtl',
  PageProgressionDirection.unspecified => 'unspecified',
};

PageProgressionDirection? _directionOf(String wire) => switch (wire) {
  'ltr' => PageProgressionDirection.ltr,
  'rtl' => PageProgressionDirection.rtl,
  'unspecified' => PageProgressionDirection.unspecified,
  _ => null,
};

// --- EpubCover. ---

/// Codifica a referência [c] (sem bytes; `pagePath` só se houver).
Map<String, Object?> encodeCover(EpubCover c) => {
  'path': c.path,
  'mediaType': c.mediaType,
  'source': _sourceWire(c.source),
  'confidence': _confidenceWire(c.confidence),
  'pagePath': ?c.pagePath,
};

/// Decodifica uma referência de capa.
EpubCover decodeCover(Object? json) => _decodeCover(_Reader.of(json, r'$'));

EpubCover _decodeCover(_Reader r) => EpubCover(
  path: r.value<String>('path', 'texto', required: true)!,
  mediaType: r.value<String>('mediaType', 'texto', required: true)!,
  source: r.enumValue('source', _sourceOf, required: true)!,
  confidence: r.enumValue('confidence', _confidenceOf, required: true)!,
  pagePath: r.value<String>('pagePath', 'texto'),
);

String _sourceWire(EpubCoverSource s) => switch (s) {
  EpubCoverSource.coverImage => 'coverImage',
  EpubCoverSource.metaCover => 'metaCover',
  EpubCoverSource.guide => 'guide',
  EpubCoverSource.spineImage => 'spineImage',
  EpubCoverSource.coverPage => 'coverPage',
  EpubCoverSource.manifestName => 'manifestName',
};

EpubCoverSource? _sourceOf(String wire) => switch (wire) {
  'coverImage' => EpubCoverSource.coverImage,
  'metaCover' => EpubCoverSource.metaCover,
  'guide' => EpubCoverSource.guide,
  'spineImage' => EpubCoverSource.spineImage,
  'coverPage' => EpubCoverSource.coverPage,
  'manifestName' => EpubCoverSource.manifestName,
  _ => null,
};

String _confidenceWire(EpubCoverConfidence c) => switch (c) {
  EpubCoverConfidence.declared => 'declared',
  EpubCoverConfidence.derived => 'derived',
  EpubCoverConfidence.heuristic => 'heuristic',
};

EpubCoverConfidence? _confidenceOf(String wire) => switch (wire) {
  'declared' => EpubCoverConfidence.declared,
  'derived' => EpubCoverConfidence.derived,
  'heuristic' => EpubCoverConfidence.heuristic,
  _ => null,
};

// --- Leitura tolerante. ---

/// Objeto JSON em leitura, com o caminho até ele para as mensagens de erro.
final class _Reader {
  _Reader._(this._map, this._path);

  factory _Reader.of(Object? json, String path) {
    if (json is! Map) {
      throw FormatException(
        'info JSON: $path deve ser um objeto, veio ${json.runtimeType}',
      );
    }
    return _Reader._(json, path);
  }

  final Map<Object?, Object?> _map;
  final String _path;

  FormatException error(String key, String problem) =>
      FormatException('info JSON: $_path.$key $problem');

  Object? raw(String key) => _map[key];

  /// Valor do tipo [T] (descrito como [kind] nas mensagens); inteiros
  /// aceitam `2.0`, como o `jsonDecode` pode devolver.
  T? value<T>(String key, String kind, {bool required = false}) {
    Object? v = _map[key];
    if (v == null) {
      if (required) throw error(key, 'obrigatório ausente');
      return null;
    }
    if (T == int && v is double && v.isFinite && v == v.truncateToDouble()) {
      v = v.toInt();
    }
    if (v is T) return v as T;
    throw error(key, 'deve ser $kind, veio ${v.runtimeType} ($v)');
  }

  /// Valor de enum pelo nome de fio; desconhecido lança [FormatException].
  T? enumValue<T extends Enum>(
    String key,
    T? Function(String wire) parse, {
    bool required = false,
  }) {
    final wire = value<String>(key, 'texto', required: required);
    if (wire == null) return null;
    return parse(wire) ?? (throw error(key, 'valor desconhecido "$wire"'));
  }
}
