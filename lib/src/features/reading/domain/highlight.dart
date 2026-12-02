/// Marcação de texto (grifo) do leitor (spec §8.2). Dart puro.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// Como uma marcação é pintada: fundo ou sublinhado, numa cor ARGB.
@immutable
final class HighlightStyle {
  /// Pinta o fundo do texto com [argb].
  const HighlightStyle.background(int argb) : color = argb, isBackground = true;

  /// Sublinha o texto com [argb].
  const HighlightStyle.underline(int argb) : color = argb, isBackground = false;

  /// `true` para fundo, `false` para sublinhado.
  final bool isBackground;

  /// A cor, em ARGB (`0xAARRGGBB`).
  final int color;

  @override
  bool operator ==(Object other) =>
      other is HighlightStyle &&
      other.isBackground == isBackground &&
      other.color == color;

  @override
  int get hashCode => Object.hash(isBackground, color);

  @override
  String toString() =>
      'HighlightStyle.${isBackground ? 'background' : 'underline'}'
      '(0x${color.toRadixString(16).padLeft(8, '0')})';
}

/// Uma marcação entre duas posições do livro.
@immutable
final class Highlight {
  /// Cria a marcação.
  const Highlight({
    required this.id,
    required this.start,
    required this.end,
    required this.style,
  });

  /// Identificador dado pelo app.
  final String id;

  /// Início.
  final DocumentPosition start;

  /// Fim.
  final DocumentPosition end;

  /// Como pintar.
  final HighlightStyle style;

  @override
  bool operator ==(Object other) =>
      other is Highlight &&
      other.id == id &&
      other.start == start &&
      other.end == end &&
      other.style == style;

  @override
  int get hashCode => Object.hash(id, start, end, style);

  @override
  String toString() => 'Highlight($id, $start..$end, $style)';
}
