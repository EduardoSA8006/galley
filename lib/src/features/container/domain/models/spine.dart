import 'package:meta/meta.dart';

import 'manifest.dart';

/// The page progression direction declared in the spine.
enum PageProgressionDirection {
  /// Left to right.
  ltr,

  /// Right to left.
  rtl,

  /// Not declared.
  unspecified,
}

/// An item of the reading order.
@immutable
final class SpineItem {
  /// Creates a spine item.
  SpineItem({
    required this.item,
    this.linear = true,
    Set<String> properties = const {},
  }) : properties = Set.unmodifiable(properties);

  /// The referenced manifest item.
  final ManifestItem item;

  /// `false` when `linear="no"`.
  final bool linear;

  /// The `itemref` properties, such as `page-spread-left`.
  final Set<String> properties;
}

/// The reading order of the book.
@immutable
final class EpubSpine {
  /// Creates the spine.
  EpubSpine({
    required List<SpineItem> items,
    this.direction = PageProgressionDirection.unspecified,
  }) : items = List.unmodifiable(items);

  /// The items, in reading order.
  final List<SpineItem> items;

  /// The page progression direction.
  final PageProgressionDirection direction;
}
