/// A seleção de texto corrente do leitor (spec §8.2).
library;

import 'dart:ui' show Rect;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// A text selection.
@immutable
final class ReaderSelection {
  /// Creates the selection.
  const ReaderSelection({
    required this.start,
    required this.end,
    required this.text,
    required this.anchorRect,
    required this.isAdjusting,
  });

  /// Start of the selection.
  final DocumentPosition start;

  /// End of the selection (exclusive).
  final DocumentPosition end;

  /// The selected text.
  final String text;

  /// Rectangle of the selection, in the local coordinates of the
  /// `GalleyReader`, for anchoring a menu.
  ///
  /// These coincide with the coordinates of a `Stack` only when the reader
  /// fills it (for example with `Positioned.fill`); if the reader is offset
  /// within the `Stack`, convert the rectangle before positioning the menu.
  final Rect anchorRect;

  /// Whether the user is still dragging a selection handle.
  final bool isAdjusting;

  @override
  bool operator ==(Object other) =>
      other is ReaderSelection &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.anchorRect == anchorRect &&
      other.isAdjusting == isAdjusting;

  @override
  int get hashCode => Object.hash(start, end, text, anchorRect, isAdjusting);

  @override
  String toString() =>
      'ReaderSelection($start..$end, "$text", $anchorRect, '
      'ajustando: $isAdjusting)';
}
