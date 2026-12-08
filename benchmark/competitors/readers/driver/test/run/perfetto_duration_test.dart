import 'dart:io';
import 'dart:math' as math;

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:galley_bench_readers/src/run/scenarios.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final cfg = CampaignConfig.load(campaignYamlPath());
  String template(String name) =>
      File(p.join(readersRoot().path, 'perfetto', name)).readAsStringSync();
  int durationOf(String config) => int.parse(
    RegExp(
      r'^duration_ms:\s*(\d+)',
      multiLine: true,
    ).firstMatch(config)!.group(1)!,
  );

  test('a duração derivada cobre a sequência mais longa possível', () {
    final t = cfg.thresholds;
    // Pior caso de C/E/D: cada gesto com a espera estável no teto, o roteiro
    // mais lento e a troca de segmento; mais o fim e a abertura.
    final worst =
        cfg.gesturesPerSequence *
            (t.stableTimeoutMs + cfg.scroll.durationMs + 1000) +
        2 * t.stableTimeoutMs;
    expect(perfettoDurationMs(cfg), greaterThan(worst));
    // Bem acima dos 5 min que cortavam os leitores lentos.
    expect(perfettoDurationMs(cfg), greaterThan(300000));
  });

  test('input_only e reading: o driver grava a duração derivada', () {
    for (final name in ['input_only.pbtxt', 'reading.pbtxt']) {
      final tpl = template(name);
      expect(durationOf(tpl), greaterThanOrEqualTo(900000), reason: name);
      final rendered = perfettoConfigWithDuration(tpl, cfg);
      expect(
        durationOf(rendered),
        math.max(durationOf(tpl), perfettoDurationMs(cfg)),
        reason: name,
      );
      // Só a duração muda.
      expect(
        rendered.replaceAll(RegExp(r'duration_ms: \d+'), ''),
        tpl.replaceAll(RegExp(r'duration_ms: \d+'), ''),
      );
    }
  });

  test('o piso do arquivo vale quando é maior', () {
    const tpl = 'buffers { size_kb: 1 }\nduration_ms: 99999999\n';
    expect(durationOf(perfettoConfigWithDuration(tpl, cfg)), 99999999);
  });

  test('config sem duration_ms → FormatException', () {
    expect(
      () => perfettoConfigWithDuration('buffers { size_kb: 1 }\n', cfg),
      throwsFormatException,
    );
  });
}
