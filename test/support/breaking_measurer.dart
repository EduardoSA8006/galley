import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// O texto que faz o [BreakingMeasurer] lançar.
const String kBreakingText = 'quebra';

/// Medidor que lança **sempre** que mede um parágrafo com [kBreakingText]:
/// tentar de novo falha de novo. O CSS do livro pede [kBreakingCss], e o
/// layout simples (`serif`) só lança com [plainToo].
final class BreakingMeasurer implements TextMeasurer {
  BreakingMeasurer(this.inner, {this.plainToo = false});

  final TextMeasurer inner;
  final bool plainToo;

  /// Vezes que lançou com o estilo do livro e no layout simples.
  int broke = 0;
  int brokePlain = 0;

  /// Chamado antes de lançar com o estilo do livro.
  void Function()? onBreak;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    if (spec.text.contains(kBreakingText)) {
      final plain = spec.baseStyle.fontFamilies.first == 'serif';
      if (!plain) {
        broke++;
        onBreak?.call();
        throw StateError('medida');
      }
      if (plainToo) {
        brokePlain++;
        throw StateError('medida simples');
      }
    }
    return inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}

/// A fonte que separa o estilo do livro do layout simples.
const String kBreakingCss = 'body{margin:0;font-family:monospace} p{margin:0}';
