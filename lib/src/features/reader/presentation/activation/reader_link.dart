/// A link of the book, as delivered by a long press on it.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:meta/meta.dart' show immutable;

/// A link of the book: where it is, what it says and where it leads.
///
/// This type is `sealed`: an [ExternalLink], an [InternalLink] or a
/// [NoteLink]. Subtypes may be added in a minor release, and a `switch` that
/// lists every subtype stops compiling when one is added: handle the subtypes
/// you need and end with `case _`.
@immutable
sealed class ReaderLink {
  /// Creates the link.
  const ReaderLink({
    required this.start,
    required this.end,
    required this.text,
  });

  /// Start of the link in the book, with an `href`.
  final DocumentPosition start;

  /// End of the link (exclusive), with an `href`.
  ///
  /// `controller.select(link.start, link.end)` selects the text of the link.
  final DocumentPosition end;

  /// The text of the link or, without any, the alternative text of its images.
  /// It can be empty.
  final String text;
}

/// A link to an address outside the book.
final class ExternalLink extends ReaderLink {
  /// Creates the link.
  const ExternalLink({
    required super.start,
    required super.end,
    required super.text,
    required this.uri,
  });

  /// The address.
  final Uri uri;

  @override
  bool operator ==(Object other) =>
      other is ExternalLink &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.uri == uri;

  @override
  int get hashCode => Object.hash(start, end, text, uri);

  @override
  String toString() => 'ExternalLink($start..$end, "$text", $uri)';
}

/// A link to another place in the book that is not a note.
final class InternalLink extends ReaderLink {
  /// Creates the link.
  const InternalLink({
    required super.start,
    required super.end,
    required super.text,
    required this.target,
  });

  /// The target in the book, for `controller.goTo`.
  final DocumentPosition target;

  @override
  bool operator ==(Object other) =>
      other is InternalLink &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.target == target;

  @override
  int get hashCode => Object.hash(start, end, text, target);

  @override
  String toString() => 'InternalLink($start..$end, "$text", $target)';
}

/// A note call.
final class NoteLink extends ReaderLink {
  /// Creates the link.
  const NoteLink({
    required super.start,
    required super.end,
    required super.text,
    required this.note,
  });

  /// The note, to show with a `GalleyNoteView`.
  ///
  /// Its `anchorRect` is always relative to the `GalleyReader`; to place
  /// something next to the link, use the rectangle of the event.
  final ReaderNote note;

  @override
  bool operator ==(Object other) =>
      other is NoteLink &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.note == note;

  @override
  int get hashCode => Object.hash(start, end, text, note);

  @override
  String toString() => 'NoteLink($start..$end, "$text", $note)';
}
