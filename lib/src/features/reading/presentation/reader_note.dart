/// Uma nota (de rodapé ou de fim) tocada no leitor (spec §8.2).
library;

import 'dart:ui' show Rect;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:meta/meta.dart';

/// A note: the call in the text and where its content is.
@immutable
final class ReaderNote {
  /// Creates the note.
  const ReaderNote({
    required this.id,
    required this.referenceStart,
    required this.referenceEnd,
    required this.target,
    required this.anchorRect,
    required this.detection,
  });

  /// Stable, opaque identifier: use it to compare and store notes, not to
  /// interpret.
  final String id;

  /// Start of the call in the text.
  final DocumentPosition referenceStart;

  /// End of the call in the text (exclusive).
  final DocumentPosition referenceEnd;

  /// Where the note content is.
  final DocumentPosition target;

  /// Rectangle of the call, in the local coordinates of the `GalleyReader`, for
  /// anchoring a popup.
  ///
  /// These coincide with the coordinates of a `Stack` only when the reader
  /// fills it (for example with `Positioned.fill`); if the reader is offset
  /// within the `Stack`, convert the rectangle before positioning the popup.
  final Rect anchorRect;

  /// How the note was recognized.
  final NoteDetection detection;

  @override
  bool operator ==(Object other) =>
      other is ReaderNote &&
      other.id == id &&
      other.referenceStart == referenceStart &&
      other.referenceEnd == referenceEnd &&
      other.target == target &&
      other.anchorRect == anchorRect &&
      other.detection == detection;

  @override
  int get hashCode => Object.hash(
    id,
    referenceStart,
    referenceEnd,
    target,
    anchorRect,
    detection,
  );

  @override
  String toString() =>
      'ReaderNote($id, $referenceStart..$referenceEnd -> $target, '
      '${detection.name})';
}
