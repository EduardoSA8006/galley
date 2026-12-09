/// JSON versionado dos metadados (spec §10): só dados crus, chaves e nomes de
/// enum escritos à mão; as vistas são recalculadas pelos construtores ao ler.
///
/// Escalares nulos e listas vazias são omitidos; `v` só existe na raiz
/// ([encodeMetadata] e [decodeMetadata] com `root: true`). A leitura segue
/// as regras comuns do [JsonReader].
library;

import '../models/epub_contributor.dart';
import '../models/epub_date.dart';
import '../models/epub_identifier.dart';
import '../models/epub_meta_entry.dart';
import '../models/epub_metadata.dart';
import '../models/epub_series.dart';
import '../models/epub_subject.dart';
import '../models/epub_title.dart';
import '../models/rendition.dart';
import 'json_reader.dart';

export 'json_reader.dart' show kMetadataJsonVersion;

const String _label = 'metadados JSON';

// --- Metadata. ---

/// Codifica [m]; com [root] escreve `v`.
Map<String, Object?> encodeMetadata(EpubMetadata m, {required bool root}) => {
  if (root) 'v': kMetadataJsonVersion,
  ..._list('titles', m.titles, encodeTitle),
  ..._list('creators', m.creators, encodeContributor),
  ..._list('contributors', m.contributors, encodeContributor),
  ..._strings('rawLanguages', m.rawLanguages),
  ..._opt('packageLanguage', m.packageLanguage),
  ..._list('identifiers', m.identifiers, encodeIdentifier),
  ..._opt('uniqueIdentifier', m.uniqueIdentifier),
  ..._strings('publishers', m.publishers),
  ..._list('subjects', m.subjects, encodeSubject),
  ..._list('dates', m.dates, encodeDate),
  if (m.modified case final modified?) 'modified': encodeDate(modified),
  ..._strings('rights', m.rights),
  ..._opt('description', m.description),
  ..._list('rawSeries', m.rawSeries, encodeRawSeries),
  ..._list('meta', m.meta, encodeMetaEntry),
};

/// Decodifica [json]; com [root] exige `v` entre 1 e [kMetadataJsonVersion].
EpubMetadata decodeMetadata(Object? json, {required bool root}) =>
    decodeMetadataFrom(JsonReader.of(json, label: _label), root: root);

/// Decodifica o objeto em [r] (aninhado em outro documento, os erros saem
/// com o caminho de [r], como `$.metadata.titles[0].text`); com [root]
/// exige `v`.
EpubMetadata decodeMetadataFrom(JsonReader r, {required bool root}) {
  if (root) r.checkVersion();
  final modified = r.optObj('modified');
  return EpubMetadata(
    titles: r.list('titles', _decodeTitle),
    creators: r.list('creators', _decodeContributor),
    contributors: r.list('contributors', _decodeContributor),
    rawLanguages: r.strings('rawLanguages'),
    packageLanguage: r.optString('packageLanguage'),
    identifiers: r.list('identifiers', _decodeIdentifier),
    uniqueIdentifier: r.optString('uniqueIdentifier'),
    publishers: r.strings('publishers'),
    subjects: r.list('subjects', _decodeSubject),
    dates: r.list('dates', _decodeDate),
    modified: modified == null ? null : _decodeDate(modified),
    rights: r.strings('rights'),
    description: r.optString('description'),
    rawSeries: r.list('rawSeries', _decodeRawSeries),
    meta: r.list('meta', _decodeMetaEntry),
  );
}

// --- Títulos e colaboradores. ---

/// Codifica um [EpubAlternateScript].
Map<String, Object?> encodeAlternateScript(EpubAlternateScript a) => {
  'text': a.text,
  ..._opt('lang', a.lang),
};

/// Decodifica um [EpubAlternateScript].
EpubAlternateScript decodeAlternateScript(Object? json) =>
    _decodeAlternateScript(JsonReader.of(json, label: _label));

EpubAlternateScript _decodeAlternateScript(JsonReader r) =>
    EpubAlternateScript(text: r.string('text'), lang: r.optString('lang'));

/// Codifica um [EpubTitle] (só os crus; `type` sai de `rawType`).
Map<String, Object?> encodeTitle(EpubTitle t) => {
  'text': t.text,
  ..._opt('rawType', t.rawType),
  ..._opt('fileAs', t.fileAs),
  ..._opt('displaySeq', t.displaySeq),
  ..._opt('lang', t.lang),
  ..._list('alternateScripts', t.alternateScripts, encodeAlternateScript),
};

/// Decodifica um [EpubTitle].
EpubTitle decodeTitle(Object? json) =>
    _decodeTitle(JsonReader.of(json, label: _label));

EpubTitle _decodeTitle(JsonReader r) => EpubTitle(
  text: r.string('text'),
  rawType: r.optString('rawType'),
  fileAs: r.optString('fileAs'),
  displaySeq: r.optInt('displaySeq'),
  lang: r.optString('lang'),
  alternateScripts: r.list('alternateScripts', _decodeAlternateScript),
);

/// Codifica um [EpubContributor] (só os crus; `roles` sai de `rawRoles`).
Map<String, Object?> encodeContributor(EpubContributor c) => {
  'name': c.name,
  ..._opt('fileAs', c.fileAs),
  ..._strings('rawRoles', c.rawRoles),
  ..._opt('displaySeq', c.displaySeq),
  ..._list('alternateScripts', c.alternateScripts, encodeAlternateScript),
};

/// Decodifica um [EpubContributor].
EpubContributor decodeContributor(Object? json) =>
    _decodeContributor(JsonReader.of(json, label: _label));

EpubContributor _decodeContributor(JsonReader r) => EpubContributor(
  name: r.string('name'),
  fileAs: r.optString('fileAs'),
  rawRoles: r.strings('rawRoles'),
  displaySeq: r.optInt('displaySeq'),
  alternateScripts: r.list('alternateScripts', _decodeAlternateScript),
);

// --- Identificadores, datas e assuntos. ---

/// Codifica um [EpubIdentifier] (só os crus).
Map<String, Object?> encodeIdentifier(EpubIdentifier i) => {
  'value': i.value,
  ..._opt('id', i.id),
  ..._opt('rawScheme', i.rawScheme),
};

/// Decodifica um [EpubIdentifier].
EpubIdentifier decodeIdentifier(Object? json) =>
    _decodeIdentifier(JsonReader.of(json, label: _label));

EpubIdentifier _decodeIdentifier(JsonReader r) => EpubIdentifier(
  value: r.string('value'),
  id: r.optString('id'),
  rawScheme: r.optString('rawScheme'),
);

/// Codifica um [EpubDate] (só os crus; `value` e `precision` saem de `raw`).
Map<String, Object?> encodeDate(EpubDate d) => {
  'raw': d.raw,
  ..._opt('event', d.event),
};

/// Decodifica um [EpubDate].
EpubDate decodeDate(Object? json) =>
    _decodeDate(JsonReader.of(json, label: _label));

EpubDate _decodeDate(JsonReader r) =>
    EpubDate(raw: r.string('raw'), event: r.optString('event'));

/// Codifica um [EpubSubject].
Map<String, Object?> encodeSubject(EpubSubject s) => {
  'label': s.label,
  ..._opt('authority', s.authority),
  ..._opt('code', s.code),
};

/// Decodifica um [EpubSubject].
EpubSubject decodeSubject(Object? json) =>
    _decodeSubject(JsonReader.of(json, label: _label));

EpubSubject _decodeSubject(JsonReader r) => EpubSubject(
  label: r.string('label'),
  authority: r.optString('authority'),
  code: r.optString('code'),
);

// --- Séries. ---

String _seriesSourceWire(EpubSeriesSource s) => switch (s) {
  EpubSeriesSource.epub3 => 'epub3',
  EpubSeriesSource.calibre => 'calibre',
  EpubSeriesSource.epub3AndCalibre => 'epub3AndCalibre',
  EpubSeriesSource.titleCollection => 'titleCollection',
};

EpubSeriesSource? _seriesSourceOf(String wire) => switch (wire) {
  'epub3' => EpubSeriesSource.epub3,
  'calibre' => EpubSeriesSource.calibre,
  'epub3AndCalibre' => EpubSeriesSource.epub3AndCalibre,
  'titleCollection' => EpubSeriesSource.titleCollection,
  _ => null,
};

String _collectionTypeWire(EpubCollectionType t) => switch (t) {
  EpubCollectionType.series => 'series',
  EpubCollectionType.set => 'set',
  EpubCollectionType.unspecified => 'unspecified',
};

EpubCollectionType? _collectionTypeOf(String wire) => switch (wire) {
  'series' => EpubCollectionType.series,
  'set' => EpubCollectionType.set,
  'unspecified' => EpubCollectionType.unspecified,
  _ => null,
};

/// Codifica um [EpubRawSeries].
Map<String, Object?> encodeRawSeries(EpubRawSeries s) => {
  'source': _seriesSourceWire(s.source),
  'name': s.name,
  ..._opt('rawType', s.rawType),
  ..._opt('rawPosition', s.rawPosition),
  ..._opt('id', s.id),
  ..._opt('parentId', s.parentId),
};

/// Decodifica um [EpubRawSeries].
EpubRawSeries decodeRawSeries(Object? json) =>
    _decodeRawSeries(JsonReader.of(json, label: _label));

EpubRawSeries _decodeRawSeries(JsonReader r) => EpubRawSeries(
  source: r.enumValue('source', _seriesSourceOf)!,
  name: r.string('name'),
  rawType: r.optString('rawType'),
  rawPosition: r.optString('rawPosition'),
  id: r.optString('id'),
  parentId: r.optString('parentId'),
);

/// Codifica um [EpubSeries] (vista; nunca entra no JSON do [EpubMetadata]).
Map<String, Object?> encodeSeries(EpubSeries s) => {
  'name': s.name,
  ..._opt('position', s.position),
  ..._opt('positionLabel', s.positionLabel),
  'type': _collectionTypeWire(s.type),
  'source': _seriesSourceWire(s.source),
  ..._opt('id', s.id),
  ..._opt('parentId', s.parentId),
};

/// Decodifica um [EpubSeries]; `type` ausente vale `unspecified`.
EpubSeries decodeSeries(Object? json) {
  final r = JsonReader.of(json, label: _label);
  return EpubSeries(
    name: r.string('name'),
    position: r.optDouble('position'),
    positionLabel: r.optString('positionLabel'),
    type:
        r.enumValue('type', _collectionTypeOf, required: false) ??
        EpubCollectionType.unspecified,
    source: r.enumValue('source', _seriesSourceOf)!,
    id: r.optString('id'),
    parentId: r.optString('parentId'),
  );
}

// --- Meta crua. ---

String _metaKindWire(EpubMetaKind k) => switch (k) {
  EpubMetaKind.property => 'property',
  EpubMetaKind.name => 'name',
  EpubMetaKind.link => 'link',
  EpubMetaKind.dublinCore => 'dublinCore',
};

EpubMetaKind? _metaKindOf(String wire) => switch (wire) {
  'property' => EpubMetaKind.property,
  'name' => EpubMetaKind.name,
  'link' => EpubMetaKind.link,
  'dublinCore' => EpubMetaKind.dublinCore,
  _ => null,
};

/// Codifica um [EpubMetaEntry].
Map<String, Object?> encodeMetaEntry(EpubMetaEntry m) => {
  'kind': _metaKindWire(m.kind),
  'property': m.property,
  'value': m.value,
  ..._opt('id', m.id),
  ..._opt('refines', m.refines),
  ..._opt('scheme', m.scheme),
  ..._opt('lang', m.lang),
  if (m.attributes.isNotEmpty) 'attributes': {...m.attributes},
};

/// Decodifica um [EpubMetaEntry].
EpubMetaEntry decodeMetaEntry(Object? json) =>
    _decodeMetaEntry(JsonReader.of(json, label: _label));

EpubMetaEntry _decodeMetaEntry(JsonReader r) => EpubMetaEntry(
  kind: r.enumValue('kind', _metaKindOf)!,
  property: r.string('property'),
  value: r.string('value'),
  id: r.optString('id'),
  refines: r.optString('refines'),
  scheme: r.optString('scheme'),
  lang: r.optString('lang'),
  attributes: r.stringMap('attributes'),
);

// --- Rendition. ---

String _layoutWire(RenditionLayout l) => switch (l) {
  RenditionLayout.reflowable => 'reflowable',
  RenditionLayout.prePaginated => 'prePaginated',
};

RenditionLayout? _layoutOf(String wire) => switch (wire) {
  'reflowable' => RenditionLayout.reflowable,
  'prePaginated' => RenditionLayout.prePaginated,
  _ => null,
};

String _orientationWire(RenditionOrientation o) => switch (o) {
  RenditionOrientation.auto => 'auto',
  RenditionOrientation.portrait => 'portrait',
  RenditionOrientation.landscape => 'landscape',
};

RenditionOrientation? _orientationOf(String wire) => switch (wire) {
  'auto' => RenditionOrientation.auto,
  'portrait' => RenditionOrientation.portrait,
  'landscape' => RenditionOrientation.landscape,
  _ => null,
};

String _spreadWire(RenditionSpread s) => switch (s) {
  RenditionSpread.auto => 'auto',
  RenditionSpread.none => 'none',
  RenditionSpread.landscape => 'landscape',
  RenditionSpread.both => 'both',
};

RenditionSpread? _spreadOf(String wire) => switch (wire) {
  'auto' => RenditionSpread.auto,
  'none' => RenditionSpread.none,
  'landscape' => RenditionSpread.landscape,
  'both' => RenditionSpread.both,
  _ => null,
};

/// Codifica uma [EpubRendition] (os três campos sempre presentes).
Map<String, Object?> encodeRendition(EpubRendition r) => {
  'layout': _layoutWire(r.layout),
  'orientation': _orientationWire(r.orientation),
  'spread': _spreadWire(r.spread),
};

/// Decodifica uma [EpubRendition]; campo ausente vale o padrão.
EpubRendition decodeRendition(Object? json) =>
    decodeRenditionFrom(JsonReader.of(json, label: _label));

/// Decodifica a [EpubRendition] em [r] (aninhada em outro documento).
EpubRendition decodeRenditionFrom(JsonReader r) => EpubRendition(
  layout:
      r.enumValue('layout', _layoutOf, required: false) ??
      RenditionLayout.reflowable,
  orientation:
      r.enumValue('orientation', _orientationOf, required: false) ??
      RenditionOrientation.auto,
  spread:
      r.enumValue('spread', _spreadOf, required: false) ?? RenditionSpread.auto,
);

// --- Escrita. ---

Map<String, Object?> _opt(String key, Object? value) =>
    value == null ? const {} : {key: value};

Map<String, Object?> _strings(String key, List<String> values) => values.isEmpty
    ? const {}
    : {
        key: [...values],
      };

Map<String, Object?> _list<T>(
  String key,
  List<T> values,
  Map<String, Object?> Function(T) encode,
) => values.isEmpty
    ? const {}
    : {
        key: [for (final v in values) encode(v)],
      };
