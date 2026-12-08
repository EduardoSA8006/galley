import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../json/info_json.dart';

/// De onde veio a capa (passos da cascata, §9 do spec).
enum EpubCoverSource {
  /// Item do manifest com o token `cover-image` em `properties`.
  coverImage,

  /// `<meta name="cover">`.
  metaCover,

  /// Referência `cover` (ou variante da Microsoft) do `guide`.
  guide,

  /// Primeiro item linear do spine é uma imagem.
  spineImage,

  /// Imagem extraída de uma página de capa XHTML (declarada ou o primeiro
  /// item linear do spine); a página fica em [EpubCover.pagePath].
  coverPage,

  /// Nome do arquivo ou id do item no manifest (`cover.jpg`, `capa.png`...).
  manifestName,
}

/// Quanto a capa é confiável.
enum EpubCoverConfidence {
  /// Imagem declarada como capa pelo próprio livro.
  declared,

  /// Imagem tirada de uma página de capa declarada pelo livro.
  derived,

  /// Achada por heurística (spine, página do spine ou nome do arquivo).
  heuristic,
}

/// Referência à imagem de capa no pacote, sem os bytes.
///
/// [path] é sempre uma imagem (nunca XHTML). Para obter os bytes validados,
/// use `EpubBook.readCover()`.
@immutable
final class EpubCover {
  /// Cria a referência.
  const EpubCover({
    required this.path,
    required this.mediaType,
    required this.source,
    required this.confidence,
    this.pagePath,
  });

  /// Caminho da imagem no zip, já resolvido.
  final String path;

  /// Media type declarado no manifest; fora do manifest, deduzido pela
  /// extensão (ou `application/octet-stream`).
  final String mediaType;

  /// Passo da cascata que achou a capa.
  final EpubCoverSource source;

  /// Confiança na capa.
  final EpubCoverConfidence confidence;

  /// Página de capa XHTML de onde a imagem saiu, se houver.
  final String? pagePath;

  /// Lê o JSON de [toJson] (spec §10); dado inválido lança
  /// [FormatException].
  factory EpubCover.fromJson(Map<String, Object?> json) => decodeCover(json);

  /// Forma JSON da referência, sem `v` e sem bytes.
  Map<String, Object?> toJson() => encodeCover(this);

  @override
  bool operator ==(Object other) =>
      other is EpubCover &&
      other.path == path &&
      other.mediaType == mediaType &&
      other.source == source &&
      other.confidence == confidence &&
      other.pagePath == pagePath;

  @override
  int get hashCode =>
      Object.hash(path, mediaType, source, confidence, pagePath);

  @override
  String toString() =>
      'EpubCover(path: $path, mediaType: $mediaType, source: $source, '
      'confidence: $confidence, pagePath: $pagePath)';
}

/// Bytes da capa, validados pelo farejo do formato.
@immutable
final class EpubCoverImage {
  /// Cria a imagem; [bytes] não é copiado, só embrulhado numa vista não
  /// modificável.
  EpubCoverImage({
    required Uint8List bytes,
    required this.mediaType,
    required this.declaredMediaType,
    this.width,
    this.height,
    required this.isRaster,
    required this.cover,
  }) : bytes = bytes.asUnmodifiableView();

  /// Bytes da imagem, como estão no pacote (vista não modificável: escrever
  /// nela lança [UnsupportedError]).
  final Uint8List bytes;

  /// Media type farejado pelos bytes; vence o declarado.
  final String mediaType;

  /// Media type declarado ([EpubCover.mediaType]).
  final String declaredMediaType;

  /// Largura em pixels, do cabeçalho; `null` se desconhecida (SVG, AVIF).
  final int? width;

  /// Altura em pixels, do cabeçalho; `null` se desconhecida.
  final int? height;

  /// `false` para SVG.
  final bool isRaster;

  /// O candidato que de fato foi usado; pode ser posterior a
  /// `EpubBook.cover`.
  final EpubCover cover;

  @override
  bool operator ==(Object other) =>
      other is EpubCoverImage &&
      other.mediaType == mediaType &&
      other.declaredMediaType == declaredMediaType &&
      other.width == width &&
      other.height == height &&
      other.isRaster == isRaster &&
      other.cover == cover &&
      _bytesEqual(other.bytes, bytes);

  @override
  int get hashCode => Object.hash(
    mediaType,
    declaredMediaType,
    width,
    height,
    isRaster,
    cover,
    bytes.length,
    // Só o começo: a capa pode ter megabytes e o hash não precisa de tudo.
    Object.hashAll(bytes.take(64)),
  );

  @override
  String toString() =>
      'EpubCoverImage(${bytes.length} bytes, mediaType: $mediaType, '
      'declaredMediaType: $declaredMediaType, width: $width, '
      'height: $height, isRaster: $isRaster, cover: $cover)';
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
