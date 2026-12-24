// Capítulos ao acaso na rolagem: em partes = de uma vez só, nenhuma faixa
// publicada muda e nenhum alvo é dado como pronto na faixa errada
// (`compareScroll`).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/scroll_harness.dart';

const LayoutConfig _wide = LayoutConfig(
  viewportWidth: 780,
  viewportHeight: 340,
  mode: ReadingMode.scroll,
);

Future<void> _run(int from, int to) async {
  var early = 0;
  var strips = 0;
  for (var seed = from; seed < to; seed++) {
    final body = randomScrollBody(math.Random(seed));
    final r = await compareScroll(
      chapter(body, css: 'body{margin:0} p{margin:0 0 8px}'),
      config: const [kScrollTestConfig, _wide, kTinyScrollConfig][seed % 3],
      reason: 'seed $seed',
    );
    early += r.early;
    strips += r.strips;
  }
  // Controle: boa parte sai antes do fim.
  expect(early, greaterThan(strips ~/ 10));
}

void main() {
  test('300 capítulos ao acaso', () => _run(0, 300));

  // Em partes, para dizer onde parou.
  for (var from = 300; from < 20300; from += 2000) {
    test(
      'capítulos $from a ${from + 1999}',
      () => _run(from, from + 2000),
      tags: ['heavy'],
      timeout: Timeout.none,
    );
  }
}
