import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';
import '../metadata/description_text.dart';
import '../metadata/language_tag.dart';
import '../metadata/series_reconcile.dart';
import 'epub_contributor.dart';
import 'epub_date.dart';
import 'epub_identifier.dart';
import 'epub_meta_entry.dart';
import 'epub_series.dart';
import 'epub_subject.dart';
import 'epub_title.dart';

/// Versão do formato EPUB declarada (ou deduzida) pelo pacote.
enum EpubVersion {
  /// EPUB 2.x (NCX).
  epub2,

  /// EPUB 3.x (nav document).
  epub3,
}

/// Metadados da publicação, extraídos do `<metadata>` do OPF.
///
/// Guarda os dados crus (o que vai para o JSON) e expõe vistas recalculadas
/// deles na construção ([languages], [collections] e os getters de
/// conveniência). O que o OPF pode repetir é lista, nunca nula; o que é único
/// é escalar anulável. `==` e `hashCode` comparam só os dados crus.
@immutable
final class EpubMetadata {
  /// Cria os metadados; as listas são copiadas como não modificáveis.
  ///
  /// [titles] fica ordenado de forma estável (o `main` primeiro, depois
  /// `displaySeq`, depois a ordem recebida); [creators] e [contributors], por
  /// `displaySeq` e depois a ordem recebida. A ordenação é idempotente.
  EpubMetadata({
    List<EpubTitle> titles = const [],
    List<EpubContributor> creators = const [],
    List<EpubContributor> contributors = const [],
    List<String> rawLanguages = const [],
    this.packageLanguage,
    List<EpubIdentifier> identifiers = const [],
    this.uniqueIdentifier,
    List<String> publishers = const [],
    List<EpubSubject> subjects = const [],
    List<EpubDate> dates = const [],
    this.modified,
    List<String> rights = const [],
    this.description,
    List<EpubRawSeries> rawSeries = const [],
    List<EpubMetaEntry> meta = const [],
  }) : titles = List.unmodifiable(_sortTitles(titles)),
       creators = List.unmodifiable(_sortContributors(creators)),
       contributors = List.unmodifiable(_sortContributors(contributors)),
       rawLanguages = List.unmodifiable(rawLanguages),
       languages = List.unmodifiable(
         languagesView(rawLanguages, packageLanguage),
       ),
       identifiers = List.unmodifiable(identifiers),
       publishers = List.unmodifiable(publishers),
       subjects = List.unmodifiable(subjects),
       dates = List.unmodifiable(dates),
       rights = List.unmodifiable(rights),
       rawSeries = List.unmodifiable(rawSeries),
       collections = reconcileSeries(rawSeries).collections,
       meta = List.unmodifiable(meta);

  /// Lê o JSON de [toJson] (spec §10): exige `v` entre 1 e a versão atual e
  /// recalcula as vistas a partir dos dados crus. Dado inválido lança
  /// [FormatException] (a exceção documentada à regra "só
  /// `GalleyException`").
  factory EpubMetadata.fromJson(Map<String, Object?> json) =>
      decodeMetadata(json, root: true);

  /// Títulos: o `main` primeiro, depois por `display-seq`, depois na ordem do
  /// documento.
  final List<EpubTitle> titles;

  /// Criadores (`dc:creator`), por `display-seq` e depois na ordem do
  /// documento.
  final List<EpubContributor> creators;

  /// Colaboradores (`dc:contributor`), na mesma ordem de [creators].
  final List<EpubContributor> contributors;

  /// `dc:language` como vieram (com trim), inclusive os inválidos.
  final List<String> rawLanguages;

  /// `xml:lang` do `<package>`, cru.
  final String? packageLanguage;

  /// Vista: tags BCP 47 normalizadas e válidas de [rawLanguages], sem
  /// repetidos; sem nenhuma válida, a de [packageLanguage] (se válida).
  final List<String> languages;

  /// Identificadores (`dc:identifier`).
  final List<EpubIdentifier> identifiers;

  /// Valor do identificador apontado por `unique-identifier`.
  final String? uniqueIdentifier;

  /// Editoras (`dc:publisher`).
  final List<String> publishers;

  /// Assuntos (`dc:subject`), sem quebrar por vírgula nem deduplicar.
  final List<EpubSubject> subjects;

  /// Todas as `dc:date`, com evento.
  final List<EpubDate> dates;

  /// `dcterms:modified` (EPUB 3).
  final EpubDate? modified;

  /// Direitos (`dc:rights`).
  final List<String> rights;

  /// Primeira `dc:description` como escrita: só com trim, espaço e marcação
  /// preservados.
  final String? description;

  /// Fontes cruas de série: coleções EPUB 3, `calibre:series` e títulos
  /// `collection`.
  final List<EpubRawSeries> rawSeries;

  /// Vista: todas as coleções (séries e conjuntos) reconciliadas de
  /// [rawSeries].
  final List<EpubSeries> collections;

  /// Escape cru: todo `<meta>` (inclusive os refinadores), `<link>` e
  /// elemento Dublin Core sem campo próprio, na ordem do documento.
  final List<EpubMetaEntry> meta;

  /// Texto do título `main`, ou do primeiro título.
  String? get title => titles.firstOrNull?.text;

  /// Primeiro título `subtitle`.
  String? get subtitle =>
      titles.where((t) => t.type == EpubTitleType.subtitle).firstOrNull?.text;

  /// Forma de ordenação do título: `file-as` do principal (o primeiro de
  /// [titles]), senão o `calibre:title_sort`.
  late final String? sortTitle =
      titles.firstOrNull?.fileAs ?? metaValue('calibre:title_sort');

  /// Autores: os [creators] que são autores; se nenhum, todos os
  /// [creators]; sem criadores, os [contributors] com `aut` explícito; senão
  /// vazio.
  late final List<EpubContributor> authors = List.unmodifiable(() {
    if (creators.isNotEmpty) {
      final explicit = [
        for (final c in creators)
          if (c.isAuthor) c,
      ];
      return explicit.isEmpty ? creators : explicit;
    }
    return [
      for (final c in contributors)
        if (c.roles.contains('aut')) c,
    ];
  }());

  /// Primeiro de [authors].
  EpubContributor? get primaryAuthor => authors.firstOrNull;

  /// Primeira editora.
  String? get publisher => publishers.firstOrNull;

  /// Primeiro de [languages].
  String? get language => languages.firstOrNull;

  /// Data de publicação: a primeira com evento `publication`; senão a primeira
  /// sem evento; senão a primeira que não seja `modification` nem
  /// `conversion`; senão `null`. Eventos comparados sem caixa.
  late final EpubDate? date = () {
    String? event(EpubDate d) => d.event?.toLowerCase();
    return dates.where((d) => event(d) == 'publication').firstOrNull ??
        dates.where((d) => d.event == null || d.event!.isEmpty).firstOrNull ??
        dates.where((d) {
          final e = event(d);
          return e != 'modification' && e != 'conversion';
        }).firstOrNull;
  }();

  /// Série principal (spec §8.5): a primeira coleção `series`; senão a
  /// primeira sem tipo e de topo. Nunca um `set`.
  late final EpubSeries? series = pickSeries(collections);

  /// Primeiro ISBN-13 com dígito verificador válido.
  late final String? isbn = identifiers
      .where((i) => i.isValidIsbn)
      .firstOrNull
      ?.normalized;

  /// Sinopse em texto simples, sem marcação; calculada na primeira leitura.
  ///
  /// Uma falha inesperada da conversão dá `null` (o [description] cru segue
  /// disponível): nenhum erro além de `GalleyException` escapa do pacote.
  late final String? descriptionText = _safeDescriptionText(description);

  /// Valores das entradas de [meta] não refinadoras e que não são `<link>`,
  /// com `property` igual a [key], na ordem do documento.
  List<String> metaValues(String key) => [
    for (final m in meta)
      if (m.refines == null && m.kind != EpubMetaKind.link && m.property == key)
        m.value,
  ];

  /// Primeiro de [metaValues].
  String? metaValue(String key) {
    for (final m in meta) {
      if (m.refines == null &&
          m.kind != EpubMetaKind.link &&
          m.property == key) {
        return m.value;
      }
    }
    return null;
  }

  /// Forma JSON versionada (`v` na raiz), só com os dados crus: as vistas
  /// ([languages], [collections], [descriptionText] e as conveniências) ficam
  /// de fora e são recalculadas no [EpubMetadata.fromJson].
  Map<String, Object?> toJson() => encodeMetadata(this, root: true);

  static String? _safeDescriptionText(String? description) {
    try {
      return descriptionToText(description);
    } on Exception {
      return null;
    } on Error {
      // Ex.: StackOverflowError numa sinopse patológica.
      return null;
    }
  }

  static List<EpubTitle> _sortTitles(List<EpubTitle> titles) {
    final indexed = [for (var i = 0; i < titles.length; i++) (i, titles[i])];
    indexed.sort((a, b) {
      final am = a.$2.type == EpubTitleType.main;
      final bm = b.$2.type == EpubTitleType.main;
      if (am != bm) return am ? -1 : 1;
      final bySeq = _compareSeq(a.$2.displaySeq, b.$2.displaySeq);
      return bySeq != 0 ? bySeq : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  static List<EpubContributor> _sortContributors(List<EpubContributor> list) {
    final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
    indexed.sort((a, b) {
      final bySeq = _compareSeq(a.$2.displaySeq, b.$2.displaySeq);
      return bySeq != 0 ? bySeq : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// Com `display-seq` antes de sem; entre os com, em ordem crescente.
  static int _compareSeq(int? a, int? b) {
    if (a == b) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return a.compareTo(b);
  }

  @override
  bool operator ==(Object other) =>
      other is EpubMetadata &&
      deepListEquals(other.titles, titles) &&
      deepListEquals(other.creators, creators) &&
      deepListEquals(other.contributors, contributors) &&
      deepListEquals(other.rawLanguages, rawLanguages) &&
      other.packageLanguage == packageLanguage &&
      deepListEquals(other.identifiers, identifiers) &&
      other.uniqueIdentifier == uniqueIdentifier &&
      deepListEquals(other.publishers, publishers) &&
      deepListEquals(other.subjects, subjects) &&
      deepListEquals(other.dates, dates) &&
      other.modified == modified &&
      deepListEquals(other.rights, rights) &&
      other.description == description &&
      deepListEquals(other.rawSeries, rawSeries) &&
      deepListEquals(other.meta, meta);

  @override
  int get hashCode => Object.hash(
    deepListHash(titles),
    deepListHash(creators),
    deepListHash(contributors),
    deepListHash(rawLanguages),
    packageLanguage,
    deepListHash(identifiers),
    uniqueIdentifier,
    deepListHash(publishers),
    deepListHash(subjects),
    deepListHash(dates),
    modified,
    deepListHash(rights),
    description,
    deepListHash(rawSeries),
    deepListHash(meta),
  );

  @override
  String toString() =>
      'EpubMetadata(titles: $titles, creators: $creators, '
      'contributors: $contributors, rawLanguages: $rawLanguages, '
      'packageLanguage: $packageLanguage, identifiers: $identifiers, '
      'uniqueIdentifier: $uniqueIdentifier, publishers: $publishers, '
      'subjects: $subjects, dates: $dates, modified: $modified, '
      'rights: $rights, description: $description, rawSeries: $rawSeries, '
      'meta: $meta)';
}
