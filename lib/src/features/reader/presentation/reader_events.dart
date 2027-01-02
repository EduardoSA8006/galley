/// The reader's events: page changes, interactions, taps on highlights,
/// notes and links, links pressed for long, and activated images and tables.
library;

import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_image.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/table/reader_table.dart';
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:meta/meta.dart';

/// An event emitted by the reader: a page change, an interaction, a tap on a
/// highlight, note or link, a long press on a link, or an activated image or
/// table.
///
/// This type is `sealed`, and subtypes may be added in a minor release. A
/// `switch` that lists every subtype stops compiling when one is added:
/// handle the subtypes you need and end with `case _`.
@immutable
sealed class ReaderEvent {
  const ReaderEvent();
}

/// The page (or view) on screen changed.
final class PageChanged extends ReaderEvent {
  /// Creates the event.
  const PageChanged({
    required this.origin,
    required this.page,
    required this.position,
  });

  /// Where the change came from.
  final PageChangeOrigin origin;

  /// The page number to display (1-based; provisional until the layout is
  /// complete, see [ReaderState.pageIsEstimate]).
  final int page;

  /// The start of the new page (or view), with an `href`.
  final DocumentPosition position;

  @override
  bool operator ==(Object other) =>
      other is PageChanged &&
      other.origin == origin &&
      other.page == page &&
      other.position == position;

  @override
  int get hashCode => Object.hash(origin, page, position);

  @override
  String toString() => 'PageChanged(${origin.name}, $page, $position)';
}

/// The reading position came to rest after the reader moved: a page turn or
/// a scroll finished, or a jump landed. This is the event to save the
/// reading position on.
///
/// Opening a book does not emit it, and neither does a relayout (a font or
/// size change); the same position is never emitted twice in a row, and a
/// page turn that is undone before it finishes emits nothing.
final class PositionSettled extends ReaderEvent {
  /// Creates the event.
  const PositionSettled({
    required this.origin,
    required this.position,
    required this.progress,
  });

  /// Where the last move came from.
  final PageChangeOrigin origin;

  /// The reading position, with an `href`: the same as
  /// [ReaderState.resumePosition] when the event is emitted.
  final DocumentPosition position;

  /// Reading progress, from 0 to 1: [ReaderState.progress] when the event is
  /// emitted.
  ///
  /// It is the progress of the page on screen, so it can be slightly behind
  /// [position] when the position is in the middle of that page.
  final double progress;

  @override
  bool operator ==(Object other) =>
      other is PositionSettled &&
      other.origin == origin &&
      other.position == position &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(origin, position, progress);

  @override
  String toString() => 'PositionSettled(${origin.name}, $position, $progress)';
}

/// The reader reached the end of the book: at rest on the last page, or in
/// scroll mode with the end of the content on screen. Emitted once per opened
/// book, after the [PositionSettled] of the same move. Passing through the end
/// and leaving it without coming to rest does not count.
///
/// The end of the book is the end of the last item of the spine, the items
/// marked `linear="no"` included.
///
/// It is not emitted while the end is not known yet (the last chapters are
/// still being laid out), and a page turn that is undone before it finishes
/// does not count. A book with no content never emits it, and going back and
/// reaching the end again does not repeat it. Without a `GalleyReader` on
/// screen it is not emitted.
///
/// Opening a book that already shows its end (a short book, or a saved
/// position at the end) emits it too: check [origin] to ignore that case.
final class BookEndReached extends ReaderEvent {
  /// Creates the event.
  const BookEndReached({required this.origin});

  /// Where the last move before the end was reached came from, speech on the
  /// same page included; without a move since the book was opened, the origin
  /// of the opening.
  final PageChangeOrigin origin;

  @override
  bool operator ==(Object other) =>
      other is BookEndReached && other.origin == origin;

  @override
  int get hashCode => origin.hashCode;

  @override
  String toString() => 'BookEndReached(${origin.name})';
}

/// A reading activity signal: a user interaction (tap, drag, scroll,
/// accessibility, selection, key) or speech. An app can use it to mark session
/// activity, and can report its own with [GalleyController.reportInteraction].
/// See the active reading time recipe in the Reading guide.
final class ReaderInteraction extends ReaderEvent {
  /// Creates the event.
  const ReaderInteraction({required this.kind});

  /// The kind of interaction.
  final InteractionKind kind;

  @override
  bool operator ==(Object other) =>
      other is ReaderInteraction && other.kind == kind;

  @override
  int get hashCode => kind.hashCode;

  @override
  String toString() => 'ReaderInteraction(${kind.name})';
}

/// A tap on one or more highlights (those that overlap at the tapped point).
final class HighlightTapped extends ReaderEvent {
  /// Creates the event.
  HighlightTapped({required List<String> ids, required this.anchorRect})
    : ids = List.unmodifiable(ids);

  /// The ids of the tapped highlights, unmodifiable, in the reverse order of
  /// `controller.highlights` (the most recent highlight first).
  ///
  /// The event carries only ids: look the highlights up in your own data.
  final List<String> ids;

  /// Rectangle of the tapped highlight, in the local coordinates of the
  /// `GalleyReader`, for anchoring a menu.
  ///
  /// These coincide with the coordinates of a `Stack` only when the reader
  /// fills it (for example with `Positioned.fill`); if the reader is offset
  /// within the `Stack`, convert the rectangle before positioning the menu.
  final Rect anchorRect;

  @override
  bool operator ==(Object other) =>
      other is HighlightTapped &&
      listEquals(other.ids, ids) &&
      other.anchorRect == anchorRect;

  @override
  int get hashCode => Object.hash(Object.hashAll(ids), anchorRect);

  @override
  String toString() => 'HighlightTapped($ids, $anchorRect)';
}

/// A tap on a note call.
final class NoteTapped extends ReaderEvent {
  /// Creates the event. [fromNote] is `true` when the tap came from inside an
  /// already open note, and [fromTable] when it came from a `GalleyTableView`.
  const NoteTapped({
    required this.note,
    this.fromNote = false,
    this.fromTable = false,
  });

  /// The tapped note.
  final ReaderNote note;

  /// Whether the tap came from inside an open note.
  final bool fromNote;

  /// Whether the tap came from a table shown by a `GalleyTableView`.
  final bool fromTable;

  @override
  bool operator ==(Object other) =>
      other is NoteTapped &&
      other.note == note &&
      other.fromNote == fromNote &&
      other.fromTable == fromTable;

  @override
  int get hashCode => Object.hash(note, fromNote, fromTable);

  @override
  String toString() =>
      'NoteTapped($note, fromNote: $fromNote, '
      'fromTable: $fromTable)';
}

/// A tap on an internal link that is not a note call.
///
/// This includes the number that opens a note and leads back to the text, with
/// the place of the call as the [target]. When it is not clear which of the two
/// is the note, that number emits [NoteTapped] too.
final class InternalLinkTapped extends ReaderEvent {
  /// Creates the event.
  const InternalLinkTapped({
    required this.target,
    this.fromNote = false,
    this.fromTable = false,
  });

  /// The target in the book.
  final DocumentPosition target;

  /// Whether the tap came from inside an open note.
  final bool fromNote;

  /// Whether the tap came from a table shown by a `GalleyTableView`.
  final bool fromTable;

  @override
  bool operator ==(Object other) =>
      other is InternalLinkTapped &&
      other.target == target &&
      other.fromNote == fromNote &&
      other.fromTable == fromTable;

  @override
  int get hashCode => Object.hash(target, fromNote, fromTable);

  @override
  String toString() =>
      'InternalLinkTapped($target, fromNote: $fromNote, '
      'fromTable: $fromTable)';
}

/// A tap on an external link (the app decides whether to open it).
final class ExternalLinkTapped extends ReaderEvent {
  /// Creates the event.
  const ExternalLinkTapped({
    required this.uri,
    this.fromNote = false,
    this.fromTable = false,
  });

  /// The address.
  final Uri uri;

  /// Whether the tap came from inside an open note.
  final bool fromNote;

  /// Whether the tap came from a table shown by a `GalleyTableView`.
  final bool fromTable;

  @override
  bool operator ==(Object other) =>
      other is ExternalLinkTapped &&
      other.uri == uri &&
      other.fromNote == fromNote &&
      other.fromTable == fromTable;

  @override
  int get hashCode => Object.hash(uri, fromNote, fromTable);

  @override
  String toString() =>
      'ExternalLinkTapped($uri, fromNote: $fromNote, '
      'fromTable: $fromTable)';
}

/// A long press on a link (or the long press action of a screen reader).
///
/// Only emitted when `longPressTargets` of the widget that received the
/// gesture has `LongPressTarget.link`. Nothing is opened: the app decides what
/// to show. It comes while the finger is still down; for a link inside the
/// book, as soon as Galley knows whether it leads to a note, and not at all if
/// the page changes before that.
final class LinkLongPressed extends ReaderEvent {
  /// Creates the event. [fromNote] is `true` when the link is inside an
  /// already open note, and [fromTable] when it is in a `GalleyTableView`.
  const LinkLongPressed({
    required this.link,
    required this.anchorRect,
    this.fromNote = false,
    this.fromTable = false,
  });

  /// The link: an [ExternalLink], an [InternalLink] or a [NoteLink].
  final ReaderLink link;

  /// Rectangle of the link, for anchoring a menu or a bubble, in the local
  /// coordinates of the widget that received the gesture: the `GalleyReader`,
  /// the `GalleyNoteView` or the `GalleyTableView`.
  final Rect anchorRect;

  /// Whether the link is inside an open note.
  final bool fromNote;

  /// Whether the link is in a table shown by a `GalleyTableView`.
  final bool fromTable;

  @override
  bool operator ==(Object other) =>
      other is LinkLongPressed &&
      other.link == link &&
      other.anchorRect == anchorRect &&
      other.fromNote == fromNote &&
      other.fromTable == fromTable;

  @override
  int get hashCode => Object.hash(link, anchorRect, fromNote, fromTable);

  @override
  String toString() =>
      'LinkLongPressed($link, $anchorRect, fromNote: $fromNote, '
      'fromTable: $fromTable)';
}

/// An image of the book was activated (double tap or screen reader action).
///
/// Only emitted when `GalleyReader.doubleTapTargets` has
/// `ActivationTarget.image`.
final class ImageActivated extends ReaderEvent {
  /// Creates the event.
  const ImageActivated({required this.image, required this.anchorRect});

  /// The activated image.
  final ReaderImage image;

  /// Rectangle of the visible part of the image, in the local coordinates of
  /// the `GalleyReader`.
  final Rect anchorRect;

  @override
  bool operator ==(Object other) =>
      other is ImageActivated &&
      other.image == image &&
      other.anchorRect == anchorRect;

  @override
  int get hashCode => Object.hash(image, anchorRect);

  @override
  String toString() => 'ImageActivated($image, $anchorRect)';
}

/// A table of the book was activated (double tap or screen reader action).
///
/// Only emitted when `GalleyReader.doubleTapTargets` has
/// `ActivationTarget.table`. Show it with a `GalleyTableView`.
final class TableActivated extends ReaderEvent {
  /// Creates the event.
  const TableActivated({required this.table, required this.anchorRect});

  /// The activated table.
  final ReaderTable table;

  /// Rectangle of the visible part of the table, in the local coordinates of
  /// the `GalleyReader`. When pages are shown, only the part on the tapped
  /// page.
  final Rect anchorRect;

  @override
  bool operator ==(Object other) =>
      other is TableActivated &&
      other.table == table &&
      other.anchorRect == anchorRect;

  @override
  int get hashCode => Object.hash(table, anchorRect);

  @override
  String toString() => 'TableActivated($table, $anchorRect)';
}
