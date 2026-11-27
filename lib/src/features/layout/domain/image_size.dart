import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Dimensões intrínsecas de uma imagem, em pixels lógicos, lidas do
/// cabeçalho (sem decodificar).
@immutable
final class ImageSize {
  /// Cria o tamanho; [preserveAspectRatio] só existe para capa SVG.
  const ImageSize(this.width, this.height, {this.preserveAspectRatio});

  /// Largura (> 0).
  final double width;

  /// Altura (> 0).
  final double height;

  /// Valor de `preserveAspectRatio` do `<svg>` externo, ou `null` (vale o
  /// padrão `xMidYMid meet`; `none` estica).
  final String? preserveAspectRatio;

  @override
  bool operator ==(Object other) =>
      other is ImageSize &&
      other.width == width &&
      other.height == height &&
      other.preserveAspectRatio == preserveAspectRatio;

  @override
  int get hashCode => Object.hash(width, height, preserveAspectRatio);

  @override
  String toString() =>
      'ImageSize($width, $height'
      '${preserveAspectRatio == null ? '' : ', $preserveAspectRatio'})';
}

/// Fonte dos bytes de um recurso do livro por caminho (ou `null` se não
/// existir). Implementada fora do layout (ex.: sobre o `EpubBook`).
typedef ResourceBytes = Future<Uint8List?> Function(String path);

/// Lê as dimensões das imagens [paths] por [read] (`null` = ilegível); só
/// uma `GalleyException` da leitura escapa (o capítulo fica
/// indisponível). Implementada na camada de dados (`resolveImageSizes`,
/// pelo cabeçalho) e injetada no paginador.
typedef ImageSizeResolver = Future<Map<String, ImageSize?>> Function(
  Iterable<String> paths,
  ResourceBytes read,
);
