/// A seleção de texto corrente do leitor (spec §8.2).
library;

import 'dart:ui' show Rect;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// Uma seleção de texto.
@immutable
final class ReaderSelection {
  /// Cria a seleção.
  const ReaderSelection({
    required this.start,
    required this.end,
    required this.text,
    required this.anchorRect,
    required this.isAdjusting,
  });

  /// Início.
  final DocumentPosition start;

  /// Fim.
  final DocumentPosition end;

  /// O texto selecionado.
  final String text;

  /// Retângulo (coordenadas do leitor) onde ancorar um menu.
  final Rect anchorRect;

  /// `true` enquanto o usuário ainda arrasta uma alça.
  final bool isAdjusting;

  @override
  bool operator ==(Object other) =>
      other is ReaderSelection &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.anchorRect == anchorRect &&
      other.isAdjusting == isAdjusting;

  @override
  int get hashCode => Object.hash(start, end, text, anchorRect, isAdjusting);

  @override
  String toString() =>
      'ReaderSelection($start..$end, "$text", $anchorRect, '
      'ajustando: $isAdjusting)';
}
