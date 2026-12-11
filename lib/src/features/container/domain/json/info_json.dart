/// JSON do [EpubInfo] e da referência da capa ([EpubCover]), spec §10.
///
/// `v` só na raiz do [EpubInfo] (a mesma versão do esquema dos metadados);
/// o `metadata` aninhado não o repete. Bytes da capa, [EpubCoverImage] e
/// diagnósticos nunca entram. Nomes de enum escritos à mão; a leitura segue
/// as regras comuns do [JsonReader], e um erro dentro do `metadata` aninhado
/// sai com o caminho completo (`$.metadata.titles[0].text`).
library;

import '../models/epub_cover.dart';
import '../models/epub_info.dart';
import '../models/epub_metadata.dart';
import '../models/rendition.dart';
import '../models/spine.dart';
import 'json_reader.dart';
import 'metadata_json.dart';

const String _label = 'info JSON';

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
  'contentFingerprint': ?info.contentFingerprint,
};

/// Decodifica [json]; exige `v` entre 1 e [kMetadataJsonVersion].
///
/// `rendition` e `direction` ausentes valem os padrões.
EpubInfo decodeInfo(Object? json) {
  final r = JsonReader.of(json, label: _label)..checkVersion();
  final rendition = r.optObj('rendition');
  final cover = r.optObj('cover');
  return EpubInfo(
    metadata: decodeMetadataFrom(r.obj('metadata'), root: false),
    version: r.enumValue('version', _versionOf)!,
    rendition: rendition == null
        ? const EpubRendition()
        : decodeRenditionFrom(rendition),
    direction:
        r.enumValue('direction', _directionOf, required: false) ??
        PageProgressionDirection.unspecified,
    cover: cover == null ? null : _decodeCover(cover),
    drmProtected: r.boolean('drmProtected'),
    contentFingerprint: r.optString('contentFingerprint'),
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
EpubCover decodeCover(Object? json) =>
    _decodeCover(JsonReader.of(json, label: _label));

EpubCover _decodeCover(JsonReader r) => EpubCover(
  path: r.string('path'),
  mediaType: r.string('mediaType'),
  source: r.enumValue('source', _sourceOf)!,
  confidence: r.enumValue('confidence', _confidenceOf)!,
  pagePath: r.optString('pagePath'),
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
