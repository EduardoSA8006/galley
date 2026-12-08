/// JSON versionado dos metadados (spec §10): só dados crus, chaves e nomes de
/// enum escritos à mão; as vistas são recalculadas pelos construtores ao ler.
///
/// Escalares nulos e listas vazias são omitidos; `v` só existe na raiz
/// ([encodeMetadata] e [decodeMetadata] com `root: true`). A leitura aceita o
/// que o `jsonDecode` devolve (`Map<String, dynamic>`, `List<dynamic>`,
/// inteiros como `2.0`), ignora chaves desconhecidas e trata `null` como
/// ausente; tipo errado, campo obrigatório ausente, enum desconhecido ou `v`
/// fora do suportado lançam [FormatException] com o caminho da chave.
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

/// Versão atual do esquema JSON dos metadados.
const int kMetadataJsonVersion = 1;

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
EpubMetadata decodeMetadata(Object? json, {required bool root}) {
  final r = _Obj.of(json, r'$');
  if (root) _checkVersion(r);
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

void _checkVersion(_Obj r) {
  final v = r.optInt('v');
  if (v == null) throw r.error('v', 'ausente');
  if (v < 1 || v > kMetadataJsonVersion) {
    throw r.error(
      'v',
      'versão $v não suportada (máximo $kMetadataJsonVersion)',
    );
  }
}

// --- Títulos e colaboradores. ---

/// Codifica um [EpubAlternateScript].
Map<String, Object?> encodeAlternateScript(EpubAlternateScript a) => {
  'text': a.text,
  ..._opt('lang', a.lang),
};

/// Decodifica um [EpubAlternateScript].
EpubAlternateScript decodeAlternateScript(Object? json) =>
    _decodeAlternateScript(_Obj.of(json, r'$'));

EpubAlternateScript _decodeAlternateScript(_Obj r) =>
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
EpubTitle decodeTitle(Object? json) => _decodeTitle(_Obj.of(json, r'$'));

EpubTitle _decodeTitle(_Obj r) => EpubTitle(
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
    _decodeContributor(_Obj.of(json, r'$'));

EpubContributor _decodeContributor(_Obj r) => EpubContributor(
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
    _decodeIdentifier(_Obj.of(json, r'$'));

EpubIdentifier _decodeIdentifier(_Obj r) => EpubIdentifier(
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
EpubDate decodeDate(Object? json) => _decodeDate(_Obj.of(json, r'$'));

EpubDate _decodeDate(_Obj r) =>
    EpubDate(raw: r.string('raw'), event: r.optString('event'));

/// Codifica um [EpubSubject].
Map<String, Object?> encodeSubject(EpubSubject s) => {
  'label': s.label,
  ..._opt('authority', s.authority),
  ..._opt('code', s.code),
};

/// Decodifica um [EpubSubject].
EpubSubject decodeSubject(Object? json) => _decodeSubject(_Obj.of(json, r'$'));

EpubSubject _decodeSubject(_Obj r) => EpubSubject(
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
    _decodeRawSeries(_Obj.of(json, r'$'));

EpubRawSeries _decodeRawSeries(_Obj r) => EpubRawSeries(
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
  final r = _Obj.of(json, r'$');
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
    _decodeMetaEntry(_Obj.of(json, r'$'));

EpubMetaEntry _decodeMetaEntry(_Obj r) => EpubMetaEntry(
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
EpubRendition decodeRendition(Object? json) {
  final r = _Obj.of(json, r'$');
  return EpubRendition(
    layout:
        r.enumValue('layout', _layoutOf, required: false) ??
        RenditionLayout.reflowable,
    orientation:
        r.enumValue('orientation', _orientationOf, required: false) ??
        RenditionOrientation.auto,
    spread:
        r.enumValue('spread', _spreadOf, required: false) ??
        RenditionSpread.auto,
  );
}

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

// --- Leitura tolerante. ---

/// Objeto JSON em leitura, com o caminho até ele para as mensagens de erro.
final class _Obj {
  _Obj._(this._map, this._path);

  /// Exige que [json] seja um mapa (de qualquer tipo de chave e valor).
  factory _Obj.of(Object? json, String path) {
    if (json is! Map) {
      throw FormatException(
        'metadados JSON: $path deve ser um objeto, veio ${_kind(json)}',
      );
    }
    return _Obj._(json, path);
  }

  final Map<Object?, Object?> _map;
  final String _path;

  String _at(String key) => '$_path.$key';

  FormatException error(String key, String problem) =>
      FormatException('metadados JSON: ${_at(key)} $problem');

  String string(String key) =>
      optString(key) ?? (throw error(key, 'obrigatório ausente'));

  String? optString(String key) {
    final v = _map[key];
    if (v == null || v is String) return v as String?;
    throw error(key, 'deve ser texto, veio ${_kind(v)}');
  }

  int? optInt(String key) {
    final v = _map[key];
    if (v == null) return null;
    final n = _integral(v);
    if (n != null) return n;
    throw error(key, 'deve ser inteiro, veio ${_kind(v)} ($v)');
  }

  double? optDouble(String key) {
    final v = _map[key];
    if (v == null) return null;
    if (v is num && v.isFinite) return v.toDouble();
    throw error(key, 'deve ser número finito, veio ${_kind(v)} ($v)');
  }

  _Obj? optObj(String key) {
    final v = _map[key];
    return v == null ? null : _Obj.of(v, _at(key));
  }

  /// Valor de enum pelo nome de fio; desconhecido lança [FormatException].
  T? enumValue<T extends Enum>(
    String key,
    T? Function(String wire) parse, {
    bool required = true,
  }) {
    final wire = required ? string(key) : optString(key);
    if (wire == null) return null;
    return parse(wire) ?? (throw error(key, 'valor desconhecido "$wire"'));
  }

  List<Object?> _rawList(String key) {
    final v = _map[key];
    if (v == null) return const [];
    if (v is List) return v;
    throw error(key, 'deve ser lista, veio ${_kind(v)}');
  }

  List<String> strings(String key) {
    final raw = _rawList(key);
    return [
      for (var i = 0; i < raw.length; i++)
        if (raw[i] case final String s)
          s
        else
          throw FormatException(
            'metadados JSON: ${_at(key)}[$i] deve ser texto, '
            'veio ${_kind(raw[i])}',
          ),
    ];
  }

  List<T> list<T>(String key, T Function(_Obj) decode) {
    final raw = _rawList(key);
    return [
      for (var i = 0; i < raw.length; i++)
        decode(_Obj.of(raw[i], '${_at(key)}[$i]')),
    ];
  }

  Map<String, String> stringMap(String key) {
    final v = _map[key];
    if (v == null) return const {};
    if (v is! Map) throw error(key, 'deve ser objeto, veio ${_kind(v)}');
    final out = <String, String>{};
    for (final MapEntry(key: k, value: s) in v.entries) {
      if (k is! String) {
        throw error(key, 'deve ter chaves de texto, veio ${_kind(k)}');
      }
      if (s is! String) {
        throw error('$key.$k', 'deve ser texto, veio ${_kind(s)}');
      }
      out[k] = s;
    }
    return out;
  }
}

/// [v] como inteiro, se for `int` ou `double` finito sem parte fracionária.
int? _integral(Object v) {
  if (v is int) return v;
  if (v is double && v.isFinite && v == v.truncateToDouble()) return v.toInt();
  return null;
}

String _kind(Object? v) => switch (v) {
  null => 'null',
  String() => 'texto',
  bool() => 'booleano',
  num() => 'número',
  List() => 'lista',
  Map() => 'objeto',
  _ => v.runtimeType.toString(),
};
