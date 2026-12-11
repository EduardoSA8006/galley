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

/// The EPUB format version declared (or inferred) by the package.
enum EpubVersion {
  /// EPUB 2.x (NCX).
  epub2,

  /// EPUB 3.x (nav document).
  epub3,
}

/// The publication metadata, extracted from the OPF `<metadata>`.
///
/// It stores the raw data (what goes into the JSON) and exposes views
/// recomputed from it ([languages], [collections] and the convenience
/// getters). Whatever the OPF can repeat is a list, never null; whatever is
/// unique is a nullable scalar. `==` and `hashCode` compare only the raw
/// data.
@immutable
final class EpubMetadata {
  /// Creates the metadata; the lists are copied as unmodifiable.
  ///
  /// [titles] is stably sorted (`main` first, then `displaySeq`, then the
  /// order received); [creators] and [contributors] by `displaySeq` and then
  /// the order received. Sorting is idempotent.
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

  /// Reads the JSON produced by [toJson]. It accepts any format version from
  /// 1 (the stable v1 format) up to the current one, and recomputes the views
  /// from the raw data.
  ///
  /// Throws a [FormatException] on invalid data (the documented exception to
  /// the rule that only `GalleyException` escapes the package).
  factory EpubMetadata.fromJson(Map<String, Object?> json) =>
      decodeMetadata(json, root: true);

  /// The titles: `main` first, then by `display-seq`, then in document
  /// order.
  final List<EpubTitle> titles;

  /// The creators (`dc:creator`), by `display-seq` and then in document
  /// order.
  final List<EpubContributor> creators;

  /// The contributors (`dc:contributor`), in the same order as [creators].
  final List<EpubContributor> contributors;

  /// The `dc:language` values as found (trimmed), invalid ones included.
  final List<String> rawLanguages;

  /// The raw `xml:lang` of the `<package>`.
  final String? packageLanguage;

  /// A view: the normalized, valid BCP 47 tags of [rawLanguages], without
  /// duplicates; if none is valid, the one from [packageLanguage] (if
  /// valid).
  final List<String> languages;

  /// The identifiers (`dc:identifier`).
  final List<EpubIdentifier> identifiers;

  /// The value of the identifier that `unique-identifier` points to.
  ///
  /// Do not use it as the key of a book in your storage: different books can
  /// share it, some omit it, and it stays the same across editions. Key
  /// books, and anything cached per edition, by `EpubBook.contentFingerprint`
  /// instead. A hash of the `.epub` file (for example SHA-256 of its bytes)
  /// remains a fine alternative when you need file integrity.
  final String? uniqueIdentifier;

  /// The publishers (`dc:publisher`).
  final List<String> publishers;

  /// The subjects (`dc:subject`), neither split on commas nor deduplicated.
  final List<EpubSubject> subjects;

  /// Every `dc:date`, with its event.
  final List<EpubDate> dates;

  /// The `dcterms:modified` date (EPUB 3).
  final EpubDate? modified;

  /// The rights statements (`dc:rights`).
  final List<String> rights;

  /// The first `dc:description` as written: only trimmed, with whitespace and
  /// markup preserved.
  final String? description;

  /// The raw series sources: EPUB 3 collections, `calibre:series` and
  /// `collection` titles.
  final List<EpubRawSeries> rawSeries;

  /// A view: every collection (series and sets) reconciled from
  /// [rawSeries].
  final List<EpubSeries> collections;

  /// The raw escape hatch: every `<meta>` (refinements included), `<link>`
  /// and Dublin Core element without a dedicated field, in document order.
  final List<EpubMetaEntry> meta;

  /// The text of the `main` title, or of the first title.
  String? get title => titles.firstOrNull?.text;

  /// The first `subtitle` title.
  String? get subtitle =>
      titles.where((t) => t.type == EpubTitleType.subtitle).firstOrNull?.text;

  /// The sort form of the title: the `file-as` of the main title (the first
  /// of [titles]), otherwise `calibre:title_sort`.
  late final String? sortTitle =
      titles.firstOrNull?.fileAs ?? metaValue('calibre:title_sort');

  /// The authors: the [creators] that are authors; if none, all [creators];
  /// with no creators, the [contributors] with an explicit `aut` role;
  /// otherwise empty.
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

  /// The first of [authors].
  EpubContributor? get primaryAuthor => authors.firstOrNull;

  /// The first publisher.
  String? get publisher => publishers.firstOrNull;

  /// The first of [languages].
  String? get language => languages.firstOrNull;

  /// The publication date: the first with a `publication` event; otherwise
  /// the first without an event; otherwise the first that is neither
  /// `modification` nor `conversion`; otherwise `null`. Events are compared
  /// case-insensitively.
  late final EpubDate? date = () {
    String? event(EpubDate d) => d.event?.toLowerCase();
    return dates.where((d) => event(d) == 'publication').firstOrNull ??
        dates.where((d) => d.event == null || d.event!.isEmpty).firstOrNull ??
        dates.where((d) {
          final e = event(d);
          return e != 'modification' && e != 'conversion';
        }).firstOrNull;
  }();

  /// The main series: the first `series` collection; otherwise the first
  /// untyped top-level one. Never a `set`.
  late final EpubSeries? series = pickSeries(collections);

  /// The first ISBN-13 with a valid check digit.
  late final String? isbn = identifiers
      .where((i) => i.isValidIsbn)
      .firstOrNull
      ?.normalized;

  /// A view: the EPUB 3 Release Identifier, which names one published
  /// version of a book: [uniqueIdentifier], an `@`, then the
  /// `dcterms:modified` text of [modified], each trimmed.
  ///
  /// `null` when either part is missing or blank. It is derived, so it is
  /// not part of the JSON or of `==`.
  ///
  /// EPUB 3.0.1 and 3.2 define this term (section 4.1.2); EPUB 3.3 dropped
  /// it but still requires `dcterms:modified`, so Galley keeps the view.
  /// Galley does not check the EPUB version: it is `null` only when the
  /// parts are missing.
  late final String? releaseIdentifier = () {
    final uid = uniqueIdentifier?.trim();
    final mod = modified?.raw.trim();
    if (uid == null || uid.isEmpty || mod == null || mod.isEmpty) return null;
    return '$uid@$mod';
  }();

  /// The synopsis as plain text, without markup; computed on first access.
  ///
  /// An unexpected conversion failure yields `null` (the raw [description]
  /// remains available): nothing other than `GalleyException` escapes the
  /// package.
  late final String? descriptionText = _safeDescriptionText(description);

  /// The values of the [meta] entries that are not refinements and not
  /// `<link>`s, whose `property` equals [key], in document order.
  List<String> metaValues(String key) => [
    for (final m in meta)
      if (m.refines == null && m.kind != EpubMetaKind.link && m.property == key)
        m.value,
  ];

  /// The first of [metaValues].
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

  /// The versioned JSON form, with `v` at the root, holding only the raw
  /// data. The format is stable (v1). The views ([languages], [collections],
  /// [descriptionText] and the convenience getters) are left out and
  /// recomputed by [EpubMetadata.fromJson].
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
