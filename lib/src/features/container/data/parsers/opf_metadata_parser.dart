import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/diagnostics/work_counter.dart';
import '../../../../core/text/white_space.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../domain/metadata/identifier_view.dart';
import '../../domain/metadata/language_tag.dart';
import '../../domain/metadata/series_reconcile.dart';
import '../../domain/metadata/shared_roles.dart';
import '../../domain/models/epub_contributor.dart';
import '../../domain/models/epub_date.dart';
import '../../domain/models/epub_identifier.dart';
import '../../domain/models/epub_meta_entry.dart';
import '../../domain/models/epub_metadata.dart';
import '../../domain/models/epub_series.dart';
import '../../domain/models/epub_subject.dart';
import '../../domain/models/epub_title.dart';
import 'opf_xml.dart';

/// Determina a versão do EPUB a partir do elemento `<package>`.
///
/// `version` iniciando em `3` → [EpubVersion.epub3]; em `2` →
/// [EpubVersion.epub2]. Ausente ou inválida: epub3 se o manifest tiver item
/// com `properties` contendo `nav`, senão epub2, com `opf.versionInvalid`.
EpubVersion parseEpubVersion(XmlElement package, DiagnosticSink sink) {
  final version = package.getAttribute('version')?.trim() ?? '';
  if (version.startsWith('3')) return EpubVersion.epub3;
  if (version.startsWith('2')) return EpubVersion.epub2;

  final hasNav = package.descendantElements.any(
    (e) =>
        isOpfElement(e, 'item') &&
        splitProperties(e.getAttribute('properties')).contains('nav'),
  );
  sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.opfVersionInvalid,
      message:
          'Missing or invalid version attribute ("$version"); '
          'assuming ${hasNav ? 'EPUB 3 (nav item present)' : 'EPUB 2'}.',
    ),
  );
  return hasNav ? EpubVersion.epub3 : EpubVersion.epub2;
}

/// Lê o `<metadata>` do OPF (spec §8.3).
///
/// Elementos Dublin Core são reconhecidos pelo namespace, com qualquer
/// prefixo. A leitura é leniente quanto à [version]: tanto os refinamentos
/// EPUB 3 quanto os atributos `opf:*` e `<meta name content>` do EPUB 2 são
/// aceitos em qualquer versão.
///
/// - Refinamentos guardam todos os valores de cada propriedade. O alvo vale se
///   for qualquer `id` do documento de pacote; senão
///   `opf.refinesTargetMissing`, uma vez por alvo.
/// - Todo `<meta>`, `<link>`, DC sem campo próprio e `dc:description` além da
///   primeira vão para [EpubMetadata.meta], na ordem do documento.
/// - [packageLanguage] é o `xml:lang` do `<package>`, fallback dos idiomas.
/// - Os diagnósticos dos metadados tipados levam [opfPath] como `location`.
/// - [debugWork] recebe os elementos visitados, os refinamentos copiados e as
///   comparações entre séries.
EpubMetadata parseOpfMetadata(
  XmlElement metadata, {
  required EpubVersion version,
  required String? uniqueIdentifierId,
  String? packageLanguage,
  String? opfPath,
  required DiagnosticSink sink,
  WorkCounter? debugWork,
}) {
  void report(DiagnosticSeverity severity, String code, String message) =>
      sink.report(
        Diagnostic(
          severity: severity,
          code: code,
          message: message,
          location: opfPath,
        ),
      );

  final children = metadata.childElements.toList();
  final raw = _readRaw(metadata, children, debugWork);

  for (final target in raw.orphans) {
    report(
      DiagnosticSeverity.info,
      DiagnosticCodes.opfRefinesTargetMissing,
      'refines="#$target" points to an id not found in the package; the '
      'refinement is kept only in meta.',
    );
  }

  final refinements = raw.refinements;
  List<_Refinement> refined(XmlElement e, String property) {
    final id = e.getAttribute('id')?.trim();
    return id == null ? const [] : refinements[id]?[property] ?? const [];
  }

  String? first(XmlElement e, String property) =>
      refined(e, property).firstOrNull?.value;

  int? displaySeq(XmlElement e) => int.tryParse(first(e, 'display-seq') ?? '');

  String? fileAs(XmlElement e) =>
      first(e, 'file-as') ?? _nonEmpty(opfAttribute(e, 'file-as'));

  // O que vem dos refinamentos é montado uma vez por alvo: elementos de mesmo
  // `id` (inválido, mas possível) dividem a lista, em vez de cada um copiá-la.
  final alternatesOf = <List<_Refinement>, _SharedScripts>{};
  List<EpubAlternateScript> alternates(XmlElement e) {
    final values = refined(e, 'alternate-script');
    if (values.isEmpty) return const [];
    return (alternatesOf[values] ??= () {
      assert(debugWork == null || debugWork.add(values.length));
      return _SharedScripts(values);
    }()).list;
  }

  final rolesOf = <List<_Refinement>, SharedRoles>{};
  SharedRoles roles(XmlElement e) {
    final values = refined(e, 'role');
    return rolesOf[values] ??= () {
      assert(debugWork == null || debugWork.add(values.length));
      return SharedRoles([for (final r in values) r.value]);
    }();
  }

  Iterable<XmlElement> dc(String local) =>
      children.where((e) => isDcElement(e, local));

  // Títulos.
  final titles = <EpubTitle>[];
  final titleCollections = <EpubRawSeries>[];
  for (final e in dc('title')) {
    final text = _lineOf(e);
    if (text == null) continue;
    final title = EpubTitle.shared(
      text: text,
      rawType: first(e, 'title-type'),
      fileAs: fileAs(e),
      displaySeq: displaySeq(e),
      lang: _xmlLang(e),
      alternateScripts: alternates(e),
    );
    titles.add(title);
    if (title.type == EpubTitleType.collection) {
      titleCollections.add(
        EpubRawSeries(
          source: EpubSeriesSource.titleCollection,
          name: text,
          id: _nonEmpty(e.getAttribute('id')),
        ),
      );
    }
  }
  if (titles.isEmpty) {
    sink.report(
      const Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.opfTitleMissing,
        message: 'The OPF declares no dc:title.',
      ),
    );
  }

  // Criadores e colaboradores: papéis de todos os refinamentos `role`, mais o
  // `opf:role`.
  EpubContributor? contributor(XmlElement e) {
    final name = _lineOf(e);
    if (name == null) return null;
    return EpubContributor.shared(
      name: name,
      fileAs: fileAs(e),
      sharedRoles: roles(e),
      ownRole: _nonEmpty(opfAttribute(e, 'role')),
      displaySeq: displaySeq(e),
      alternateScripts: alternates(e),
    );
  }

  // Identificadores.
  final identifiers = <EpubIdentifier>[];
  String? uniqueIdentifier;
  for (final e in dc('identifier')) {
    final value = e.innerText.trim();
    if (value.isEmpty) continue;
    final id = _nonEmpty(e.getAttribute('id'));
    final rawScheme =
        _nonEmpty(opfAttribute(e, 'scheme')) ??
        switch (refined(e, 'identifier-type').firstOrNull) {
          null => null,
          (:final value, :final scheme, lang: _) when scheme != null =>
            '$scheme:$value',
          final type => type.value,
        };
    final identifier = EpubIdentifier(
      value: value,
      id: id,
      rawScheme: rawScheme,
    );
    identifiers.add(identifier);
    if (!identifier.isValidIsbn &&
        identifierView(value, rawScheme).labeledIsbn) {
      report(
        DiagnosticSeverity.info,
        DiagnosticCodes.opfIsbnInvalid,
        'Identifier "$value" is marked as ISBN, but the value is not a valid '
        'ISBN; inferred scheme: ${identifier.scheme.name}.',
      );
    }
    if (uniqueIdentifier == null && id != null && id == uniqueIdentifierId) {
      uniqueIdentifier = value;
    }
  }
  if (uniqueIdentifier == null) {
    uniqueIdentifier = identifiers.firstOrNull?.value;
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.opfUniqueIdentifierMissing,
        message:
            'No dc:identifier with id "$uniqueIdentifierId"; '
            'using the first identifier.',
      ),
    );
  }

  // Idiomas: os crus ficam todos; os inválidos só saem da vista.
  final rawLanguages = [
    for (final e in dc('language')) ?_nonEmpty(e.innerText),
  ];
  var anyValid = false;
  for (final language in rawLanguages) {
    if (normalizeLanguageTag(language) != null) {
      anyValid = true;
      continue;
    }
    report(
      DiagnosticSeverity.warning,
      DiagnosticCodes.opfLanguageInvalid,
      'dc:language "$language" is not a valid language tag; ignored.',
    );
  }
  if (!anyValid &&
      packageLanguage != null &&
      normalizeLanguageTag(packageLanguage) != null) {
    report(
      DiagnosticSeverity.info,
      DiagnosticCodes.opfLanguageFromPackage,
      'No valid dc:language; using the xml:lang of the package '
      '("$packageLanguage").',
    );
  }

  // Datas.
  final dates = [
    for (final e in dc('date'))
      if (_nonEmpty(e.innerText) case final text?)
        EpubDate(raw: text, event: _nonEmpty(opfAttribute(e, 'event'))),
  ];
  final modifiedValue = _nonEmpty(raw.modified?.value);
  final modified = modifiedValue == null ? null : EpubDate(raw: modifiedValue);
  for (final d in [...dates, ?modified]) {
    if (d.value != null) continue;
    report(
      DiagnosticSeverity.info,
      DiagnosticCodes.opfDateInvalid,
      'Invalid (or sentinel) date "${d.raw}"; kept only as text.',
    );
  }

  // Assuntos: nem quebrados por vírgula nem deduplicados.
  final subjects = [
    for (final e in dc('subject'))
      if (_lineOf(e) case final label?)
        EpubSubject(
          label: label,
          authority:
              first(e, 'authority') ?? _nonEmpty(opfAttribute(e, 'authority')),
          code: first(e, 'term'),
        ),
  ];

  // Séries cruas: coleções EPUB 3, calibre:series e títulos `collection`.
  final rawSeries = <EpubRawSeries>[];
  for (final c in raw.collections) {
    final name = _line(c.value);
    if (name.isEmpty) continue;
    final parent = c.refines;
    // Refinando outra coisa que não uma coleção: só fica em meta.
    if (parent != null && !raw.collectionIds.contains(parent)) continue;
    final refs = c.id == null ? null : refinements[c.id];
    rawSeries.add(
      EpubRawSeries(
        source: EpubSeriesSource.epub3,
        name: name,
        rawType: refs?['collection-type']?.firstOrNull?.value,
        rawPosition: refs?['group-position']?.firstOrNull?.value,
        id: c.id,
        parentId: parent,
      ),
    );
  }
  final calibreNames = _metaValuesOf(raw.meta, 'calibre:series');
  final calibreIndexes = _metaValuesOf(raw.meta, 'calibre:series_index');
  for (var i = 0; i < calibreNames.length; i++) {
    final name = _line(calibreNames[i]);
    if (name.isEmpty) continue;
    rawSeries.add(
      EpubRawSeries(
        source: EpubSeriesSource.calibre,
        name: name,
        rawPosition: calibreIndexes.elementAtOrNull(i),
      ),
    );
  }
  rawSeries.addAll(titleCollections);
  if (reconcileSeries(rawSeries, debugWork: debugWork).conflict) {
    report(
      DiagnosticSeverity.info,
      DiagnosticCodes.opfSeriesConflict,
      'The EPUB 3 and Calibre series differ (name or position); the EPUB 3 '
      'one is used.',
    );
  }

  List<String> lines(String local) => [for (final e in dc(local)) ?_lineOf(e)];

  return EpubMetadata(
    titles: titles,
    creators: [for (final e in dc('creator')) ?contributor(e)],
    contributors: [for (final e in dc('contributor')) ?contributor(e)],
    rawLanguages: rawLanguages,
    packageLanguage: packageLanguage,
    identifiers: identifiers,
    uniqueIdentifier: uniqueIdentifier,
    publishers: lines('publisher'),
    subjects: subjects,
    dates: dates,
    modified: modified,
    rights: lines('rights'),
    description: raw.description,
    rawSeries: rawSeries,
    meta: raw.meta,
  );
}

/// Valor de um refinamento, com o `xml:lang` e o `scheme` do `<meta>`.
typedef _Refinement = ({String value, String? lang, String? scheme});

/// As grafias alternativas comuns a todos os elementos de mesmo `id`.
///
/// Uma classe, e não a lista direto no mapa: ao sair de um mapa, o AOT não
/// sabe mais o tipo da lista, e quem percorre as dos modelos (o JSON dos
/// metadados) pagava +1% por isso. O tipo do campo ele conhece.
final class _SharedScripts {
  _SharedScripts(List<_Refinement> values)
    : list = List.unmodifiable([
        for (final r in values)
          EpubAlternateScript(text: r.value, lang: r.lang),
      ]);

  final List<EpubAlternateScript> list;
}

/// O que o passo cru lê do `<metadata>`, na ordem do documento.
typedef _Raw = ({
  List<EpubMetaEntry> meta,
  Map<String, Map<String, List<_Refinement>>> refinements,
  Set<String> orphans,
  List<EpubMetaEntry> collections,
  Set<String> collectionIds,
  EpubMetaEntry? modified,
  String? description,
});

/// Passo cru: monta [EpubMetadata.meta] e o mapa
/// `id → propriedade → valores` dos refinamentos.
_Raw _readRaw(
  XmlElement metadata,
  List<XmlElement> children,
  WorkCounter? work,
) {
  final meta = <EpubMetaEntry>[];
  final refinements = <String, Map<String, List<_Refinement>>>{};
  // Alvos de `refines`, na ordem em que aparecem.
  final targets = <String>{};
  final collections = <EpubMetaEntry>[];
  final collectionIds = <String>{};
  EpubMetaEntry? modified;
  String? description;

  void add(EpubMetaEntry entry) {
    meta.add(entry);
    if (entry.refines case final target?) targets.add(target);
  }

  for (final e in children) {
    if (isOpfElement(e, 'meta')) {
      final property = _nonEmpty(e.getAttribute('property'));
      if (property != null) {
        final entry = EpubMetaEntry(
          kind: EpubMetaKind.property,
          property: property,
          value: e.innerText.trim(),
          id: _nonEmpty(e.getAttribute('id')),
          refines: _refinesOf(e),
          scheme: _nonEmpty(e.getAttribute('scheme')),
          lang: _xmlLang(e),
          attributes: _otherAttributes(e, _metaPropertyAttrs),
        );
        add(entry);
        final target = entry.refines;
        if (target != null && entry.value.isNotEmpty) {
          refinements
              .putIfAbsent(target, () => {})
              .putIfAbsent(property, () => [])
              .add((
                value: entry.value,
                lang: entry.lang,
                scheme: entry.scheme,
              ));
        }
        if (property == 'belongs-to-collection') {
          collections.add(entry);
          if (entry.id case final id?) collectionIds.add(id);
        } else if (property == 'dcterms:modified' && target == null) {
          modified ??= entry;
        }
        continue;
      }
      final name = _nonEmpty(e.getAttribute('name'));
      if (name == null) continue;
      add(
        EpubMetaEntry(
          kind: EpubMetaKind.name,
          property: name,
          value: e.getAttribute('content')?.trim() ?? '',
          id: _nonEmpty(e.getAttribute('id')),
          refines: _refinesOf(e),
          scheme: _nonEmpty(e.getAttribute('scheme')),
          lang: _xmlLang(e),
          attributes: _otherAttributes(e, _metaNameAttrs),
        ),
      );
    } else if (isOpfElement(e, 'link')) {
      add(
        EpubMetaEntry(
          kind: EpubMetaKind.link,
          property: e.getAttribute('rel')?.trim() ?? '',
          value: e.getAttribute('href')?.trim() ?? '',
          id: _nonEmpty(e.getAttribute('id')),
          refines: _refinesOf(e),
          lang: _xmlLang(e),
          attributes: _otherAttributes(e, _linkAttrs),
        ),
      );
    } else if (e.name.namespaceUri == dcNamespace) {
      final local = e.name.local;
      final isDescription = local == 'description';
      if (!isDescription && _knownDc.contains(local)) continue;
      final value = isDescription ? _blockText(e) : e.innerText.trim();
      if (isDescription && description == null && value.isNotEmpty) {
        description = value;
        continue;
      }
      add(
        EpubMetaEntry(
          kind: EpubMetaKind.dublinCore,
          property: 'dc:$local',
          value: value,
          id: _nonEmpty(e.getAttribute('id')),
          scheme: _nonEmpty(opfAttribute(e, 'scheme')),
          lang: _xmlLang(e),
          attributes: _otherAttributes(e, _dcAttrs),
        ),
      );
    }
  }

  return (
    meta: meta,
    refinements: refinements,
    orphans: _missingIds(metadata, targets, work),
    collections: collections,
    collectionIds: collectionIds,
    modified: modified,
    description: description,
  );
}

/// Os [targets] que não são `id` de nenhum elemento do documento de pacote
/// (D8: overlays de mídia refinam itens do manifest), na ordem recebida.
///
/// Percorre o documento só enquanto falta achar algum alvo; sem `refines`, não
/// percorre nada. Os alvos costumam estar no próprio `<metadata>`, no começo.
Set<String> _missingIds(
  XmlElement metadata,
  Set<String> targets,
  WorkCounter? work,
) {
  if (targets.isEmpty) return const {};
  final missing = {...targets};
  final root = metadata.document?.rootElement ?? metadata;
  for (final e in [root].followedBy(root.descendantElements)) {
    assert(work == null || work.add(1));
    final id = e.getAttribute('id')?.trim();
    if (id != null && missing.remove(id) && missing.isEmpty) break;
  }
  return missing;
}

/// Texto de uma linha: espaço colapsado e trim.
String _line(String text) => collapseRegExpSpace(text.trim());

/// Texto de uma linha do elemento, ou `null` se vazio.
String? _lineOf(XmlElement e) {
  final t = _line(e.innerText);
  return t.isEmpty ? null : t;
}

/// [s] com trim, ou `null` se ausente ou vazio.
String? _nonEmpty(String? s) {
  final t = s?.trim();
  return t == null || t.isEmpty ? null : t;
}

/// `xml:lang` do elemento, com trim; `null` se ausente ou vazio.
String? _xmlLang(XmlElement e) => _nonEmpty(xmlLang(e));

/// Texto de bloco, só com trim; com elementos filhos, o XML interno
/// serializado (marcação embutida, inválida mas comum, não se perde).
String _blockText(XmlElement e) =>
    (e.childElements.isEmpty ? e.innerText : e.innerXml).trim();

/// Id alvo de um `refines`, sem o `#` inicial; `null` se ausente ou vazio.
String? _refinesOf(XmlElement e) {
  final raw = _nonEmpty(e.getAttribute('refines'));
  if (raw == null) return null;
  return _nonEmpty(raw.startsWith('#') ? raw.substring(1) : raw);
}

/// Demais atributos de [e], fora os de [mapped] e as declarações `xmlns`.
Map<String, String> _otherAttributes(XmlElement e, Set<String> mapped) => {
  for (final a in e.attributes)
    if (a.name.prefix != 'xmlns' &&
        a.name.qualified != 'xmlns' &&
        !mapped.contains(a.name.qualified))
      a.name.qualified: a.value,
};

const _metaPropertyAttrs = {'property', 'refines', 'id', 'scheme', 'xml:lang'};
const _metaNameAttrs = {'name', 'content', 'id', 'scheme', 'xml:lang'};
const _linkAttrs = {'rel', 'href', 'id', 'refines', 'xml:lang'};
const _dcAttrs = {'id', 'xml:lang', 'opf:scheme', 'scheme'};

/// Elementos DC com campo próprio; os demais vão para `meta`.
const _knownDc = {
  'title',
  'creator',
  'contributor',
  'language',
  'identifier',
  'publisher',
  'subject',
  'date',
  'rights',
  'description',
};

/// Valores das entradas não refinadoras de [meta] com a chave [key], a mesma
/// regra de [EpubMetadata.metaValues].
List<String> _metaValuesOf(List<EpubMetaEntry> meta, String key) => [
  for (final m in meta)
    if (m.refines == null && m.kind != EpubMetaKind.link && m.property == key)
      m.value,
];
