/// Âncoras de texto: citação, posições opcionais e resultado da re-ancoragem.
/// Dart puro.
library;

import 'package:galley/src/core/equality/deep_equality.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

part 'anchor_interop.dart';

/// A passage of text identified by its content, so it can be found again
/// even if the book is a different edition.
///
/// [exact], [prefix] and [suffix] follow the W3C Web Annotation
/// `TextQuoteSelector`: [exact] is the whole quoted text, and [prefix] and
/// [suffix] are the text just before and just after it, used to tell apart
/// repeated occurrences.
@immutable
final class TextQuote {
  /// Creates a quote of [exact], optionally with its surrounding context.
  ///
  /// Throws [ArgumentError] if [exact] is empty.
  TextQuote(this.exact, {this.prefix = '', this.suffix = ''}) {
    if (exact.isEmpty) {
      throw ArgumentError.value(exact, 'exact', 'must not be empty');
    }
  }

  /// The whole quoted text.
  final String exact;

  /// The text right before [exact] (empty if unknown).
  final String prefix;

  /// The text right after [exact] (empty if unknown).
  final String suffix;

  @override
  bool operator ==(Object other) =>
      other is TextQuote &&
      other.exact == exact &&
      other.prefix == prefix &&
      other.suffix == suffix;

  @override
  int get hashCode => Object.hash(exact, prefix, suffix);

  @override
  String toString() =>
      'TextQuote(${_clip(exact)}, prefix: ${_clip(prefix)}, '
      'suffix: ${_clip(suffix)})';
}

String _clip(String s) =>
    s.length <= 40 ? '"$s"' : '"${s.substring(0, 40)}..."';

/// A place in a book's text, kept by its quoted text and, optionally, its
/// positions, so it can be found again after the book changes.
///
/// [start] and [end] are the positions where the text was when the anchor
/// was made; [spineIndex], [href] and [progression] are hints that narrow
/// the search when the text is not there any more.
@immutable
final class TextAnchor {
  /// Creates an anchor from a [quote] and the positions of its text.
  ///
  /// [start] and [end] must be in the same chapter, with [start] not after
  /// [end]. [spineIndex] defaults to the chapter of [start] and, if given,
  /// must equal it; [href] defaults to the href of [start]. [progression]
  /// is the approximate place of the text within its chapter, between 0
  /// and 1 (like Readium's `locations.progression`, not a place in the
  /// whole book).
  ///
  /// Throws [ArgumentError] if any of these rules is broken.
  TextAnchor({
    required DocumentPosition this.start,
    required DocumentPosition this.end,
    required this.quote,
    int? spineIndex,
    String? href,
    this.progression,
  }) : spineIndex = spineIndex ?? start.spineIndex,
       href = href ?? start.href {
    final from = start!;
    if (from.spineIndex != end!.spineIndex) {
      throw ArgumentError('start and end must be in the same chapter');
    }
    if (from > end!) {
      throw ArgumentError('start must not be after end');
    }
    if (spineIndex != null && spineIndex != from.spineIndex) {
      throw ArgumentError.value(
        spineIndex,
        'spineIndex',
        'must equal start.spineIndex',
      );
    }
    _checkSpine(this.spineIndex);
    _checkProgression(progression);
  }

  /// Creates an anchor with no positions, only the [quote] and hints.
  ///
  /// It is always searched for by its text, so looking it up gives
  /// [AnchorStatus.relocated], [AnchorStatus.ambiguous] or
  /// [AnchorStatus.notFound], never [AnchorStatus.exact]. [spineIndex] must
  /// not be negative; [progression], if given, is the approximate place of
  /// the text within its chapter, from 0 to 1.
  TextAnchor.fromQuote(
    this.quote, {
    this.spineIndex,
    this.href,
    this.progression,
  }) : start = null,
       end = null {
    _checkSpine(spineIndex);
    _checkProgression(progression);
  }

  static void _checkSpine(int? i) {
    if (i != null && i < 0) {
      throw ArgumentError.value(i, 'spineIndex', 'must not be negative');
    }
  }

  static void _checkProgression(double? p) {
    if (p != null && !(p.isFinite && p >= 0 && p <= 1)) {
      throw ArgumentError.value(p, 'progression', 'must be in [0, 1]');
    }
  }

  /// Where the text started when the anchor was made (`null` for an anchor
  /// made with [TextAnchor.fromQuote]).
  final DocumentPosition? start;

  /// Where the text ended when the anchor was made (`null` if [start] is).
  final DocumentPosition? end;

  /// The quoted text and its context.
  final TextQuote quote;

  /// Index of the chapter where the text was (`null` if unknown).
  final int? spineIndex;

  /// Manifest href of the chapter where the text was (`null` if unknown).
  final String? href;

  /// Approximate place of the text within its chapter, from 0 to 1, like
  /// Readium's `locations.progression` (not a place in the whole book;
  /// `null` if unknown).
  final double? progression;

  /// Version of the JSON format used by [toJson] and [fromJson].
  static const int jsonVersion = 1;

  /// Versioned JSON form (`v: 1`), ready for `jsonEncode`.
  Map<String, Object?> toJson() => {
    'v': jsonVersion,
    'quote': {
      'exact': quote.exact,
      'prefix': quote.prefix,
      'suffix': quote.suffix,
    },
    'start': start?.toJson(),
    'end': end?.toJson(),
    'spine': spineIndex,
    'href': href,
    'progression': progression,
  };

  /// Reads an anchor from [json] (the `jsonDecode` result of [toJson]).
  ///
  /// Throws [InvalidPositionException] if [json] is not a valid anchor:
  /// a missing map, a `v` other than the integer 1, an empty or missing
  /// `exact`, only one of `start` and `end`, an invalid position, a
  /// `progression` outside 0 to 1, a negative `spine`, or values that
  /// contradict each other. A missing `prefix` or `suffix` reads as an empty
  /// string.
  static TextAnchor fromJson(Object? json) {
    if (json is! Map) {
      throw const InvalidPositionException('saved anchor is not an object');
    }
    if (json['v'] is! int || json['v'] != jsonVersion) {
      throw InvalidPositionException(
        'unsupported anchor version: ${json['v']}',
      );
    }
    final q = json['quote'];
    if (q is! Map) {
      throw const InvalidPositionException('invalid field "quote"');
    }
    String text(String key, {bool optional = false}) {
      final v = q[key];
      if (v == null && optional) return '';
      if (v is! String) {
        throw InvalidPositionException('invalid field "quote.$key": $v');
      }
      return v;
    }

    final exact = text('exact');
    if (exact.isEmpty) {
      throw const InvalidPositionException('empty field "quote.exact"');
    }
    final quote = TextQuote(
      exact,
      prefix: text('prefix', optional: true),
      suffix: text('suffix', optional: true),
    );
    final start = json['start'];
    final end = json['end'];
    if ((start == null) != (end == null)) {
      throw const InvalidPositionException(
        'anchor with only one of "start" and "end"',
      );
    }
    final spine = json['spine'];
    if (spine != null && (spine is! int || spine < 0)) {
      throw InvalidPositionException('invalid field "spine": $spine');
    }
    final href = json['href'];
    if (href != null && href is! String) {
      throw InvalidPositionException('invalid field "href": $href');
    }
    final raw = json['progression'];
    if (raw != null && raw is! num) {
      throw InvalidPositionException('invalid field "progression": $raw');
    }
    final progression = (raw as num?)?.toDouble();
    try {
      if (start == null) {
        return TextAnchor.fromQuote(
          quote,
          spineIndex: spine as int?,
          href: href as String?,
          progression: progression,
        );
      }
      return TextAnchor(
        start: DocumentPosition.fromJson(start),
        end: DocumentPosition.fromJson(end),
        quote: quote,
        spineIndex: spine as int?,
        href: href as String?,
        progression: progression,
      );
    } on ArgumentError catch (e) {
      throw InvalidPositionException('inconsistent anchor: ${e.message}');
    }
  }

  /// Builds a Readium Locator (a JSON-ready map) for this anchor, to share
  /// it with other readers that use the Readium model.
  ///
  /// Experimental: this API may change in any release.
  ///
  /// The map has `href` (this anchor's [href], unchanged), `type`,
  /// `title` (if given), `locations` with [progression] and
  /// [totalProgression] (omitted when empty), and `text` with the quote's
  /// `before`, `highlight` and `after` (empty `before` and `after` are
  /// left out).
  ///
  /// Positions are not exported. When an anchor imported from a Locator is
  /// looked up again, the quote finds the text, and `href` and `progression`
  /// are only hints.
  ///
  /// [type] is the media type of the chapter. Readium requires it, and it
  /// defaults to XHTML because the anchor does not know the real type.
  /// [totalProgression] is the place in the whole book, from 0 to 1; the
  /// anchor does not know it, so pass it if you want it in the Locator.
  /// Other apps may build `href` from a different base (for example a
  /// path relative to the book root), so it may not match as-is.
  ///
  /// Throws [StateError] if [href] is `null`, and [ArgumentError] if
  /// [type] is empty or [totalProgression] is outside 0 to 1.
  @experimental
  Map<String, Object?> toReadiumLocator({
    String type = 'application/xhtml+xml',
    String? title,
    double? totalProgression,
  }) => _toReadiumLocator(
    this,
    type: type,
    title: title,
    totalProgression: totalProgression,
  );

  /// Reads a Readium Locator (the `jsonDecode` result) as an anchor with no
  /// positions, as made by [TextAnchor.fromQuote].
  ///
  /// Experimental: this API may change in any release.
  ///
  /// It uses `href` (without any `#fragment`; kept as given, so it may need
  /// mapping if the other app uses a different base), `locations.progression`
  /// and `text.before`, `text.highlight` and `text.after`. Everything else
  /// (`type`, `title`, `position`, `totalProgression`, `fragments`, CSS
  /// selectors and unknown fields) is ignored.
  ///
  /// A Locator without `text.highlight`, such as a bookmark or a reading
  /// progress Locator, is rejected: an anchor needs quoted text.
  ///
  /// Throws [InvalidPositionException] if [json] is not a valid Locator: not
  /// a map, no `href`, no or empty `text.highlight`, a value of the wrong
  /// type, or a `progression` outside 0 to 1.
  @experimental
  static TextAnchor fromReadiumLocator(Object? json) =>
      _fromReadiumLocator(json);

  /// Builds a W3C Web Annotation target (a JSON-ready map) that points at
  /// this anchor's quoted text, to share it with other annotation tools.
  ///
  /// Experimental: this API may change in any release.
  ///
  /// The map is `{source, selector}`, where `selector` is a
  /// `TextQuoteSelector` with `exact` and, when not empty, `prefix` and
  /// `suffix`. [source] is the address of the chapter in the other tool; the
  /// anchor does not know it, so you pass it. The W3C model expects an
  /// absolute IRI there, so a relative chapter href is not strictly
  /// conformant: pass an absolute one if the other tool needs it. The
  /// `type: SpecificResource` member, which the model makes optional, is left
  /// out.
  ///
  /// No `TextPositionSelector` is written: the W3C model counts characters
  /// in the page's DOM text, and the reading-text offsets of this package
  /// are different, so they would point at the wrong place.
  ///
  /// Throws [ArgumentError] if [source] is empty.
  @experimental
  Map<String, Object?> toWebAnnotationTarget({required String source}) =>
      _toWebAnnotationTarget(this, source: source);

  /// Reads a W3C Web Annotation target (the `jsonDecode` result of a
  /// `{source, selector}` object) as an anchor with no positions, as made by
  /// [TextAnchor.fromQuote].
  ///
  /// Experimental: this API may change in any release.
  ///
  /// `selector` may be one selector or a list; the first
  /// `TextQuoteSelector` is used and other kinds (such as
  /// `TextPositionSelector`) are ignored. A `refinedBy` inside a selector is
  /// not read. `source` is not used, so a missing or odd one is tolerated: it
  /// is the address of the resource in the other tool, and mapping it to a
  /// chapter is up to your app, so the anchor has no [href], [spineIndex] or
  /// [progression].
  ///
  /// Pass the target, not the whole annotation.
  ///
  /// Throws [InvalidPositionException] if [json] is not a map, has no
  /// `selector`, has no `TextQuoteSelector`, or that selector has an empty
  /// or missing `exact` or a `prefix` or `suffix` that is not a string.
  @experimental
  static TextAnchor fromWebAnnotationTarget(Object? json) =>
      _fromWebAnnotationTarget(json);

  @override
  bool operator ==(Object other) =>
      other is TextAnchor &&
      other.quote == quote &&
      other.start == start &&
      other.end == end &&
      other.start?.href == start?.href &&
      other.end?.href == end?.href &&
      other.spineIndex == spineIndex &&
      other.href == href &&
      other.progression == progression;

  @override
  int get hashCode => Object.hash(
    quote,
    start,
    end,
    start?.href,
    end?.href,
    spineIndex,
    href,
    progression,
  );

  @override
  String toString() =>
      'TextAnchor($quote, start: $start, end: $end, spine: $spineIndex, '
      'href: $href, progression: $progression)';
}

/// How [AnchorResolution] found an anchor.
enum AnchorStatus {
  /// The saved positions still match the quoted text. Only for anchors
  /// created with positions.
  exact,

  /// The text was found somewhere else; the hints and the quote's prefix
  /// and suffix decided which place.
  relocated,

  /// More than one place matches and the context does not decide between
  /// them; the one closest to the hints was chosen.
  ambiguous,

  /// The text was not found in the chapters that could be read (see
  /// [AnchorResolution.skippedChapters]).
  notFound,
}

/// The result of looking an anchor up again in a book.
@immutable
final class AnchorResolution {
  /// Creates a result for [anchor].
  ///
  /// [start] and [end] are null if and only if [status] is
  /// [AnchorStatus.notFound].
  const AnchorResolution({
    required this.anchor,
    required this.status,
    this.start,
    this.end,
    this.skippedChapters = const [],
  }) : assert(
         status == AnchorStatus.notFound
             ? (start == null && end == null)
             : (start != null && end != null),
         'start and end are null if and only if notFound',
       );

  /// The anchor this result belongs to.
  final TextAnchor anchor;

  /// How the anchor was found.
  final AnchorStatus status;

  /// Where the text starts now (`null` if [status] is
  /// [AnchorStatus.notFound]).
  final DocumentPosition? start;

  /// Where the text ends now (`null` if [status] is [AnchorStatus.notFound]).
  final DocumentPosition? end;

  /// The chapters (spine indices, in ascending order) that were searched for
  /// this anchor but could not be read; empty when none of them failed.
  ///
  /// A non-empty list means the answer is incomplete, because the text may be
  /// in one of these chapters: [AnchorStatus.notFound] does not mean that the
  /// text is not in the book, and with [AnchorStatus.relocated] or
  /// [AnchorStatus.ambiguous] the place found may not be the right one. Do
  /// not save such a result over the anchor you have.
  ///
  /// An empty list does not prove that the text is gone: a damaged file that
  /// can still be opened counts as read, and part of its text may be missing.
  ///
  /// Only the chapters searched up to the step that settled this anchor
  /// count: an anchor found in its hint chapter says nothing about the rest
  /// of the book. Always empty for [AnchorStatus.exact]. The list delivered
  /// by Galley is unmodifiable.
  final List<int> skippedChapters;

  @override
  bool operator ==(Object other) =>
      other is AnchorResolution &&
      other.anchor == anchor &&
      other.status == status &&
      other.start == start &&
      other.end == end &&
      other.start?.href == start?.href &&
      other.end?.href == end?.href &&
      deepListEquals(other.skippedChapters, skippedChapters);

  @override
  int get hashCode => Object.hash(
    anchor,
    status,
    start,
    end,
    start?.href,
    end?.href,
    deepListHash(skippedChapters),
  );

  @override
  String toString() =>
      'AnchorResolution(${status.name}, start: $start, end: $end, '
      'skippedChapters: $skippedChapters, anchor: $anchor)';
}
