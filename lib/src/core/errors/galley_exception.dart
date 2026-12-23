/// An unrecoverable error while opening or using an EPUB.
///
/// This is the only exception type that escapes the public API for problems
/// with a book; recoverable problems are reported as `Diagnostic`s instead.
/// The exceptions are `fromJson` constructors, which throw `FormatException`
/// on malformed input, and programming errors (such as `ArgumentError`,
/// `RangeError` or `StateError` from invalid arguments or use after dispose),
/// which are not `GalleyException`s.
///
/// This type is `sealed`, and subtypes may be added in a minor release: catch
/// `GalleyException`, or handle the subtypes you need and end with a general
/// case (`case _`).
sealed class GalleyException implements Exception {
  const GalleyException();

  /// Human-readable description of the error.
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The file is not an EPUB (for example, the `mimetype` entry is missing or
/// wrong).
final class NotAnEpubException extends GalleyException {
  /// Creates the exception with the given [message].
  const NotAnEpubException(this.message);

  @override
  final String message;
}

/// The book's file could not be read: it does not exist, access to it was
/// denied, the path is a directory, or the disk failed while the book was
/// open.
///
/// It says nothing about the content: the file may well be a valid EPUB. A
/// file that was read and is not an EPUB is a [NotAnEpubException] or a
/// [CorruptArchiveException].
final class BookFileUnavailableException extends GalleyException {
  /// Creates the exception for the file at [path], with the original error in
  /// [cause].
  const BookFileUnavailableException(this.path, this.cause);

  /// The path given when the book was opened.
  final String path;

  /// The original error, usually a `FileSystemException` from `dart:io`: a
  /// `PathNotFoundException` when the file does not exist, a
  /// `PathAccessException` when access was denied.
  final Object cause;

  @override
  String get message => 'Failed to read the file "$path": $cause';
}

/// The ZIP archive is corrupt or malformed.
final class CorruptArchiveException extends GalleyException {
  /// Creates the exception with the given [message].
  const CorruptArchiveException(this.message);

  @override
  final String message;
}

/// The archive exceeds a safety limit (size, entry count or compression
/// ratio).
final class ArchiveLimitExceededException extends GalleyException {
  /// Creates the exception with the given [message].
  const ArchiveLimitExceededException(this.message);

  @override
  final String message;
}

/// The package document (OPF) was not found or could not be read.
final class MissingPackageDocumentException extends GalleyException {
  /// Creates the exception with the given [message].
  const MissingPackageDocumentException(this.message);

  @override
  final String message;
}

/// The EPUB uses DRM or encryption that Galley does not support.
final class DrmProtectedException extends GalleyException {
  /// Creates the exception with the encryption [algorithms] found.
  DrmProtectedException(List<String> algorithms)
    : algorithms = List.unmodifiable(algorithms);

  /// URIs of the encryption algorithms found.
  final List<String> algorithms;

  @override
  String get message =>
      'DRM-protected EPUB; unsupported algorithms: '
      '${algorithms.join(', ')}';
}

/// A requested resource does not exist in the EPUB.
final class ResourceNotFoundException extends GalleyException {
  /// Creates the exception for the missing [path].
  const ResourceNotFoundException(this.path);

  /// Path of the missing resource.
  final String path;

  @override
  String get message => 'Resource not found: $path';
}

/// The book has been closed and can no longer be used.
final class BookClosedException extends GalleyException {
  /// Creates the exception.
  const BookClosedException();

  @override
  String get message => 'The book is already closed.';
}

/// The layout worker failed and the reader could not continue.
final class WorkerFailedException extends GalleyException {
  /// Creates the exception with the given [message].
  ///
  /// [fatal] is `false` when only the chapter being processed was lost with
  /// the worker and the reader remains usable.
  WorkerFailedException(this.message, {this.fatal = true});

  @override
  final String message;

  /// Whether the whole reader became unusable (`false`: only the chapter
  /// being processed was lost).
  final bool fatal;
}

/// The given position does not exist in the book (invalid spine index or
/// offset).
final class InvalidPositionException extends GalleyException {
  /// Creates the exception with the given [message].
  const InvalidPositionException(this.message);

  @override
  final String message;
}
