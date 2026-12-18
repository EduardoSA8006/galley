import 'dart:ui' as ui;

/// Resultado de [measureSliced].
final class SlicedResult {
  /// Cria o resultado.
  const SlicedResult({
    required this.measured,
    required this.batches,
    required this.maxBatch,
    required this.maxBatchWork,
    required this.maxParagraph,
    required this.total,
  });

  /// Parágrafos medidos.
  final int measured;

  /// Número de lotes executados.
  final int batches;

  /// Duração do maior lote no relógio de parede (sem contar a cessão ao
  /// event loop). Inclui o que roda fora do cronômetro de cada parágrafo
  /// (o próprio laço, GC, preempção do sistema): serve para o relatório, não
  /// para asserção.
  final Duration maxBatch;

  /// Maior soma, num lote, dos tempos de layout de cada parágrafo (só o que
  /// fica dentro do cronômetro de cada um).
  final Duration maxBatchWork;

  /// Duração do maior parágrafo individual.
  final Duration maxParagraph;

  /// Duração total (inclui as cessões).
  final Duration total;
}

/// Um parágrafo a medir.
final class ParagraphSpec {
  /// Cria a especificação.
  const ParagraphSpec(this.text, this.fontSize, this.width);

  /// Texto.
  final String text;

  /// Tamanho da fonte.
  final double fontSize;

  /// Largura de layout.
  final double width;
}

/// Mede [paragraphs] no isolate raiz em lotes: cada lote mede parágrafos até
/// gastar [budget] e então cede ao event loop.
Future<SlicedResult> measureSliced(
  List<ParagraphSpec> paragraphs, {
  required Duration budget,
}) async {
  final total = Stopwatch()..start();
  var batches = 0;
  var measured = 0;
  var maxBatch = Duration.zero;
  var maxBatchWork = Duration.zero;
  var maxParagraph = Duration.zero;
  while (measured < paragraphs.length) {
    final batch = Stopwatch()..start();
    var work = Duration.zero;
    do {
      final one = Stopwatch()..start();
      final spec = paragraphs[measured++];
      final paragraph =
          (ui.ParagraphBuilder(
              ui.ParagraphStyle(fontSize: spec.fontSize),
            )..addText(spec.text)).build()
            ..layout(ui.ParagraphConstraints(width: spec.width));
      paragraph.dispose();
      final elapsed = one.elapsed;
      work += elapsed;
      if (elapsed > maxParagraph) maxParagraph = elapsed;
    } while (measured < paragraphs.length && batch.elapsed < budget);
    batch.stop();
    batches++;
    if (batch.elapsed > maxBatch) maxBatch = batch.elapsed;
    if (work > maxBatchWork) maxBatchWork = work;
    await Future<void>.delayed(Duration.zero);
  }
  return SlicedResult(
    measured: measured,
    batches: batches,
    maxBatch: maxBatch,
    maxBatchWork: maxBatchWork,
    maxParagraph: maxParagraph,
    total: total.elapsed,
  );
}
