import 'package:meta/meta.dart';

/// A navigation entry (table of contents, page list or landmarks).
@immutable
final class NavPoint {
  /// Creates an entry; [children] becomes an unmodifiable list.
  NavPoint({
    required this.label,
    this.path,
    this.fragment,
    this.type,
    List<NavPoint> children = const [],
  }) : children = List.unmodifiable(children);

  /// The displayed label; may be empty when the EPUB provides no text.
  final String label;

  /// The resolved path inside the zip; `null` for entries with no link or an
  /// external one.
  final String? path;

  /// The target fragment (without `#`), if any.
  final String? fragment;

  /// The `epub:type` value (for `landmarks` entries).
  final String? type;

  /// The child entries.
  final List<NavPoint> children;

  @override
  String toString() => 'NavPoint($label, $path#$fragment)';
}

/// The book navigation: table of contents, page list and landmarks.
@immutable
final class EpubNavigation {
  /// Creates the navigation; the lists become unmodifiable.
  EpubNavigation({
    List<NavPoint> toc = const [],
    List<NavPoint> pageList = const [],
    List<NavPoint> landmarks = const [],
  }) : toc = List.unmodifiable(toc),
       pageList = List.unmodifiable(pageList),
       landmarks = List.unmodifiable(landmarks);

  const EpubNavigation._empty()
    : toc = const [],
      pageList = const [],
      landmarks = const [];

  /// An empty navigation.
  static const EpubNavigation empty = EpubNavigation._empty();

  /// The table of contents.
  final List<NavPoint> toc;

  /// The page list.
  final List<NavPoint> pageList;

  /// The landmarks.
  final List<NavPoint> landmarks;
}
