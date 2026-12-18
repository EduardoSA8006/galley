import 'package:flutter_test/flutter_test.dart';

import 'binding.dart';
import 'sliced_measure.dart';

List<ParagraphSpec> _paragraphs() {
  const samples = [
    'O rato roeu a roupa do rei de Roma, e a rainha, com raiva, rasgou o resto. ',
    '吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。',
    'בראשית ברא אלהים את השמים ואת הארץ והארץ היתה תהו ובהו. ',
    'Galley ação — 漢字かな — עברית mixed bidi ',
  ];
  return [
    for (var i = 0; i < 400; i++)
      ParagraphSpec(
        samples[i % samples.length] * (3 + i % 7),
        12.0 + (i % 13),
        200.0 + (i * 37) % 201,
      ),
  ];
}

void main() {
  ensureIntegrationBinding();

  testWidgets('layout fatiado respeita o orçamento por lote', (tester) async {
    // Aquecimento (fontes, caches do motor): fora da medição.
    await measureSliced(
      _paragraphs().take(20).toList(),
      budget: const Duration(milliseconds: 4),
    );
    final r = await measureSliced(
      _paragraphs(),
      budget: const Duration(milliseconds: 4),
    );
    expect(r.measured, 400);
    // O que esta asserção prova: só que o mecanismo de fatiar de
    // `measureSliced` para o lote no orçamento (estoura por no máximo um
    // parágrafo). Ela vale pela construção do laço: o lote para quando o
    // relógio de parede passa do orçamento, a parede já contém a soma dos
    // cronômetros por parágrafo, então antes do último parágrafo a soma é
    // menor que o orçamento. Um layout lento não a reprova; só um laço que
    // deixa de ceder no orçamento. Não mede o custo do layout, nem é código
    // do Galley (`measureSliced` usa `dart:ui` direto): quem vigia o custo
    // é o bench `flutter-layout` (bench-flutter-layout.yml) e o gate de
    // instruções do bench-pr.yml. O resto do teste é relatório (o `print`
    // abaixo). A asserção antiga, no lote pela parede com folga de 1 ms,
    // incluía GC e preempção do runner e quebrou no macOS por 0,9 ms
    // (run 50395533395).
    expect(
      r.maxBatchWork,
      lessThanOrEqualTo(const Duration(milliseconds: 4) + r.maxParagraph),
    );
    final perParagraph = r.total.inMicroseconds / r.measured;
    // ignore: avoid_print
    print(
      'LAYOUT FATIADO: ${r.measured} parágrafos em ${r.batches} lotes, '
      'total ${r.total.inMilliseconds} ms, '
      'média ${perParagraph.toStringAsFixed(1)} us/parágrafo, '
      'maior lote ${r.maxBatch.inMicroseconds} us '
      '(layout ${r.maxBatchWork.inMicroseconds} us), '
      'maior parágrafo ${r.maxParagraph.inMicroseconds} us',
    );
  });
}
