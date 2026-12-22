/// Safety limits applied when reading a zip archive.
///
/// Exceeding one throws `ArchiveLimitExceededException`, either while opening
/// the book or when reading the offending entry later.
final class ZipLimits {
  /// Creates the limits; the defaults guard against zip bombs.
  const ZipLimits({
    this.maxEntries = 100000,
    this.maxEntrySize = 512 * 1024 * 1024,
    this.maxCompressionRatio = 1000,
    this.ratioCheckThreshold = 1024 * 1024,
    this.maxContentDocumentSize = 64 * 1024 * 1024,
    this.maxDocumentNodes = 4000000,
  });

  /// The maximum number of entries in the central directory.
  final int maxEntries;

  /// The maximum uncompressed size of one entry, in bytes.
  final int maxEntrySize;

  /// The maximum ratio of uncompressed to compressed size.
  final int maxCompressionRatio;

  /// The uncompressed size, in bytes, from which the ratio is checked.
  final int ratioCheckThreshold;

  /// The maximum declared uncompressed size, in bytes, of a content document
  /// (an XHTML chapter) read by the reader.
  ///
  /// A larger chapter is not read: it fails with
  /// `ArchiveLimitExceededException` and is shown as unavailable, while the
  /// rest of the book keeps working.
  final int maxContentDocumentSize;

  /// The maximum number of nodes (elements, text and others) in the tree
  /// of one content document.
  ///
  /// A chapter with more nodes fails with `ArchiveLimitExceededException`
  /// and is shown as unavailable, while the rest of the book keeps working.
  final int maxDocumentNodes;
}
