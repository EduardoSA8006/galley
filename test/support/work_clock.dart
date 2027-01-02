/// O leitor de produção com o tempo contado em **trabalho**, não em tempo
/// de parede, para os testes de rolagem quadro a quadro.
///
/// Quantas fatias o agendador precisa para pôr um capítulo (e, daí, em que
/// quadro ele aparece) sai do orçamento em µs. Com o relógio real, isso é a
/// velocidade da máquina naquele instante: num runner disputado, o mesmo
/// código precisa de mais quadros e o caso falha sem regressão nenhuma.
/// Aqui o relógio só anda pelo texto medido e montado, a um custo fixo por
/// caractere, e o worker roda no próprio isolate (sem latência real). Os
/// quadros de cada caso saem iguais em qualquer máquina, e uma regressão
/// que trabalhe mais, peça tarde ou corte mal a fatia muda a contagem.
///
/// O que ele **não** vê: custo de CPU fora do medidor e da fábrica de
/// pintura (um laço quadrático no paginador, por exemplo). No harness de
/// fluidez, quem o vê são os casos de tempo real: o de paginar, o que espera
/// a 1ª faixa de um capítulo ainda não posto; o de montar, o do teto de 8 ms
/// de uma fatia (nele o capítulo já está posto). Com folga larga nos dois:
/// custos menores ficam para o benchmark.
library;

import 'dart:ui' as ui;

import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart'
    show FakeClock;
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';

import 'controller_harness.dart' show kSyncHyphenators;

/// Custo de medir ou montar um caractere, em µs: ~0,13 ms por parágrafo do
/// harness (260 caracteres), entre o debug medido numa máquina de
/// desenvolvimento (~0,25 ms) e o AOT. É uma referência fixa, não uma
/// medida: mudar o valor muda em que quadro cada capítulo fica pronto.
const double kWorkMicrosPerChar = 0.5;

/// Controller com o medidor, a pintura e o agendador de produção, sobre
/// [clock] (um novo, se não vier). [paintFactor] encarece a montagem dos
/// parágrafos de pintura; [measureFactor], a medida do texto (a paginação).
GalleyController workClockController({
  FakeClock? clock,
  int paintFactor = 1,
  int measureFactor = 1,
}) {
  final c = clock ?? FakeClock();
  return debugGalleyController(
    clock: c,
    measurer: _WorkMeasurer(c, measureFactor),
    paintFactory: _WorkPaintFactory(c, paintFactor),
    hyphenators: kSyncHyphenators,
    sourceFactory: (book, preferences, environment) =>
        InProcessChapterSource.start(
          book,
          preferences: preferences,
          environment: environment,
        ),
  );
}

int _cost(int chars, [int factor = 1]) =>
    (chars * kWorkMicrosPerChar * factor).ceil();

/// O medidor de produção, cobrando de [clock] cada caractere medido,
/// [factor] vezes.
final class _WorkMeasurer implements TextMeasurer {
  _WorkMeasurer(this.clock, this.factor);

  final FakeClock clock;
  final int factor;

  static const _inner = FlutterTextMeasurer();

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    clock.advance(_cost(spec.text.length, factor));
    return _inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    // Antes da chamada: ela pode invalidar [previous].
    clock.advance(_cost(previous.spec.text.length, factor));
    return _inner.relayout(previous, width);
  }
}

/// A fábrica de pintura de produção, cobrando de [clock] cada caractere
/// montado, [factor] vezes.
final class _WorkPaintFactory implements PaintParagraphFactory {
  _WorkPaintFactory(this.clock, this.factor);

  final FakeClock clock;
  final int factor;

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    clock.advance(_cost(spec.text.length, factor));
    return const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
  }
}
