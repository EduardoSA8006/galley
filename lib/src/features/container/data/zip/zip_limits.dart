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
  });

  /// The maximum number of entries in the central directory.
  final int maxEntries;

  /// The maximum uncompressed size of one entry, in bytes.
  final int maxEntrySize;

  /// The maximum ratio of uncompressed to compressed size.
  final int maxCompressionRatio;

  /// The uncompressed size, in bytes, from which the ratio is checked.
  final int ratioCheckThreshold;
}
