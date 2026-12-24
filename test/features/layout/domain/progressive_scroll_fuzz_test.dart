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

/// Fundos do livro que o tema apaga, em caixas, tabelas e no `body`.
const List<String> _backgrounds = [
  'body{margin:0} p{margin:0 0 8px}',
  'body{margin:0;background:#faebd7} p{margin:0 0 8px;background:#dde}',
  'body{margin:0} p{margin:0 0 8px} li,tr{background:#dde} '
      'td{background:transparent} div{background:#fff;padding:3px 0}',
];

Future<void> _runThemes(int from, int to) async {
  var swapped = 0;
  for (var seed = from; seed < to; seed++) {
    final theme = seed % 3;
    final before = await compareThemes(
      randomScrollBody(math.Random(seed)),
      css: _backgrounds[seed ~/ 3 % 3],
      from: theme,
      to: (theme + 1 + seed ~/ 9 % 2) % 3,
      at: seed ~/ 18 % 4,
      config: const [
        kScrollTestConfig,
        _wide,
        kTinyScrollConfig,
      ][seed ~/ 72 % 3],
      reason: 'seed $seed',
    );
    if (before > 0) swapped++;
  }
  // Controle: em boa parte a troca pega o capítulo no meio.
  expect(swapped, greaterThan((to - from) ~/ 4));
}

void main() {
  test('300 capítulos ao acaso', () => _run(0, 300));

  test('300 capítulos ao acaso, com troca de tema no meio da montagem', () {
    return _runThemes(0, 300);
  });

  for (var from = 300; from < 6300; from += 2000) {
    test(
      'troca de tema, capítulos $from a ${from + 1999}',
      () => _runThemes(from, from + 2000),
      tags: ['heavy'],
      timeout: Timeout.none,
    );
  }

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
