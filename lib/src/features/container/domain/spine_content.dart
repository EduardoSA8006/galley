import 'models/manifest.dart';
import 'models/spine.dart';

/// Media types of the documents a spine item can be read as.
const Set<String> _documentTypes = {
  'application/xhtml+xml',
  'text/html',
  'image/svg+xml',
};

/// Media types (with the common aliases) of the images that a spine item
/// with no document in its fallback chain shows as a page with just the
/// image (#34).
const Set<String> _imageTypes = {
  'image/jpeg',
  'image/jpg',
  'image/pjpeg',
  'image/png',
  'image/x-png',
  'image/gif',
  'image/webp',
};

/// [mediaType] in lowercase, without parameters or surrounding spaces.
String normalizeMediaType(String mediaType) {
  final semicolon = mediaType.indexOf(';');
  final type = semicolon < 0 ? mediaType : mediaType.substring(0, semicolon);
  return type.trim().toLowerCase();
}

/// Whether [mediaType] is a document type the reader reads.
bool isDocumentMediaType(String mediaType) =>
    _documentTypes.contains(normalizeMediaType(mediaType));

/// What a spine item shows: the manifest [item] read as the chapter and
/// whether it is an [image] (a document is made around it).
typedef SpineContent = ({ManifestItem item, bool image});

/// What the spine [item] shows: the item itself when it is a document;
/// otherwise the first document of its fallback chain in [manifest]
/// (EPUB 3.3 "Manifest fallbacks"), or, with none, the first image of the
/// chain; `null` when the chain has neither. A cycle or a `fallback` to an
/// id missing from [manifest] ends the chain.
SpineContent? spineContentOf(
  ManifestItem item,
  Map<String, ManifestItem> manifest,
) {
  final seen = <String>{};
  ManifestItem? image;
  for (
    ManifestItem? i = item;
    i != null && seen.add(i.id);
    i = i.fallbackId == null ? null : manifest[i.fallbackId]
  ) {
    final type = normalizeMediaType(i.mediaType);
    if (_documentTypes.contains(type)) return (item: i, image: false);
    if (image == null && _imageTypes.contains(type)) image = i;
  }
  return image == null ? null : (item: image, image: true);
}

/// The spine index of each path that leads to a spine item: the path of
/// the item itself and, for a path outside the spine, the item that reads
/// it as its fallback document (the first one, in spine order).
Map<String, int> spineIndexByPath(
  List<SpineItem> spine,
  Map<String, ManifestItem> manifest,
) {
  final out = <String, int>{};
  for (final (i, s) in spine.indexed) {
    out.putIfAbsent(s.item.path, () => i);
  }
  for (final (i, s) in spine.indexed) {
    final content = spineContentOf(s.item, manifest);
    if (content != null && !content.image) {
      out.putIfAbsent(content.item.path, () => i);
    }
  }
  return out;
}
