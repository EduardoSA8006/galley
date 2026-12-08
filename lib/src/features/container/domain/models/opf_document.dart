import 'package:meta/meta.dart';

import 'epub_metadata.dart';
import 'manifest.dart';
import 'rendition.dart';
import 'spine.dart';

/// Referência do `guide` (EPUB 2): [type] sem espaços nas pontas e em
/// minúsculas; [path] resolvido contra o OPF, sem `#fragmento`.
typedef GuideReference = ({String type, String path});

/// Documento de pacote (OPF) interpretado.
@immutable
final class OpfDocument {
  /// Cria o documento.
  OpfDocument({
    required this.version,
    required this.metadata,
    required Map<String, ManifestItem> manifest,
    required this.spine,
    required this.rendition,
    List<GuideReference> guide = const [],
    this.navItem,
    this.ncxItem,
  }) : manifest = Map.unmodifiable(manifest),
       guide = List.unmodifiable(guide);

  /// Versão do EPUB.
  final EpubVersion version;

  /// Metadados.
  final EpubMetadata metadata;

  /// Itens do manifest por id.
  final Map<String, ManifestItem> manifest;

  /// Ordem de leitura.
  final EpubSpine spine;

  /// Propriedades de rendition.
  final EpubRendition rendition;

  /// Referências do `guide`, na ordem do documento.
  final List<GuideReference> guide;

  /// Documento de navegação EPUB 3 (property `nav`).
  final ManifestItem? navItem;

  /// Documento NCX (EPUB 2).
  final ManifestItem? ncxItem;
}
