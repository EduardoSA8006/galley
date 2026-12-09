import 'package:meta/meta.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../json/info_json.dart';
import 'epub_cover.dart';
import 'epub_metadata.dart';
import 'rendition.dart';
import 'spine.dart';

/// Resumo barato de um livro, para a estante: metadados, versão, rendition,
/// direção de leitura e a referência da capa, sem sumário.
///
/// Vem de `EpubBook.readInfo`/`readInfoFromBytes` (que abrem e fecham o
/// arquivo, toleram DRM e são seguros para isolate) ou de `EpubBook.info`
/// num livro já aberto. Todos os campos são enviáveis entre isolates.
@immutable
final class EpubInfo {
  /// Cria o resumo; [diagnostics] é copiado numa lista não modificável.
  EpubInfo({
    required this.metadata,
    required this.version,
    required this.rendition,
    required this.direction,
    this.cover,
    this.coverImage,
    required this.drmProtected,
    List<Diagnostic> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  /// Lê o JSON de [toJson] (spec §10): exige `v` entre 1 e a versão atual;
  /// a capa volta só como referência e [coverImage] fica `null`. Dado
  /// inválido lança [FormatException] (a exceção documentada à regra "só
  /// `GalleyException`").
  factory EpubInfo.fromJson(Map<String, Object?> json) => decodeInfo(json);

  /// Metadados da publicação.
  final EpubMetadata metadata;

  /// Versão do EPUB.
  final EpubVersion version;

  /// Propriedades de rendition.
  final EpubRendition rendition;

  /// Direção de progressão das páginas (do `<spine>`).
  final PageProgressionDirection direction;

  /// Referência à capa. Com `withCover: true` é a do candidato de fato usado
  /// (`coverImage?.cover`); sem ele, a resolvida na abertura. `null` com DRM.
  final EpubCover? cover;

  /// Bytes da capa, só com `withCover: true`; nunca vai para o JSON.
  final EpubCoverImage? coverImage;

  /// Se o livro tem DRM: os metadados vêm do OPF, mas a capa não é lida.
  final bool drmProtected;

  /// Diagnósticos do momento da leitura; ficam fora do JSON e do `==`.
  final List<Diagnostic> diagnostics;

  /// Forma JSON com `v` na raiz; sem [coverImage] nem [diagnostics].
  Map<String, Object?> toJson() => encodeInfo(this);

  /// Compara os campos que vão para o JSON (ignora [coverImage] e
  /// [diagnostics]), para que `fromJson(toJson(x)) == x`.
  @override
  bool operator ==(Object other) =>
      other is EpubInfo &&
      other.metadata == metadata &&
      other.version == version &&
      other.rendition == rendition &&
      other.direction == direction &&
      other.cover == cover &&
      other.drmProtected == drmProtected;

  @override
  int get hashCode =>
      Object.hash(metadata, version, rendition, direction, cover, drmProtected);

  @override
  String toString() =>
      'EpubInfo(title: ${metadata.title}, version: $version, '
      'rendition: $rendition, direction: $direction, cover: $cover, '
      'coverImage: $coverImage, drmProtected: $drmProtected, '
      '${diagnostics.length} diagnósticos)';
}
