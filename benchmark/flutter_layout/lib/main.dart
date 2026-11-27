// ignore_for_file: implementation_imports

/// App do modo `flutter-layout` do benchmark (`tool/bench.dart
/// flutter-layout`): roda um benchmark de layout com o medidor real e sai.
///
/// Mesma interface do `bench_runner`:
/// - `--list`: um id por linha;
/// - `--bench <id> --iterations <k> --timing`: `k ≥ 2` iterações; a
///   primeira esquenta e não conta. Imprime `ns=` (relógio das iterações
///   2 a `k`; o checksum de cada iteração, igual em todas, é calculado
///   fora do cronômetro) e `checksum=`; nos benchmarks com orçamento por passo, também
///   `overruns=` (o pior das iterações medidas) e `max-step-ns=` (o maior
///   passo).
///
/// Sai com 0 em sucesso, 64 em argumentos inválidos e 70 em falha. Não
/// desenha nada: nenhum `runApp`, a janela nunca aparece.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';

import 'benches.dart';
import 'paging.dart' show kBenchSerif;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  var code = 0;
  try {
    code = await _run(args);
  } on Object catch (e, st) {
    stderr.writeln('Falha: $e\n$st');
    code = 70;
  }
  await stdout.flush();
  await stderr.flush();
  exit(code);
}

Future<int> _run(List<String> args) async {
  if (args.length == 1 && args.single == '--list') {
    for (final b in flutterBenches) {
      stdout.writeln(b.id);
    }
    return 0;
  }
  String? id;
  int? iterations;
  var timing = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--bench' when i + 1 < args.length:
        id = args[++i];
      case '--iterations' when i + 1 < args.length:
        iterations = int.tryParse(args[++i]);
      case '--timing':
        timing = true;
      default:
        stderr.writeln('argumento desconhecido: ${args[i]}');
        return 64;
    }
  }
  final matches = flutterBenches.where((b) => b.id == id);
  if (matches.isEmpty || iterations == null || iterations < 2 || !timing) {
    stderr.writeln(
      'uso: --list | --bench <id> --iterations <k ≥ 2> --timing '
      '(ids: ${flutterBenches.map((b) => b.id).join(', ')})',
    );
    return 64;
  }

  final font = await rootBundle.load(
    'assets/fonts/NotoSerif-Regular-subset.ttf',
  );
  if (!await const FlutterFontLoader().load(
    kBenchSerif,
    font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  )) {
    stderr.writeln('a Noto Serif embutida foi recusada');
    return 70;
  }

  final iteration = matches.first.prepare();
  final clock = Stopwatch();
  int? checksum;
  int? overruns;
  int? maxStep;
  for (var i = 0; i < iterations; i++) {
    if (i >= 1) clock.start();
    final r = await iteration();
    clock.stop();
    // Fora do cronômetro: o checksum lê o índice já pronto.
    final sum = r.checksum();
    if (checksum != null && sum != checksum) {
      stderr.writeln(
        'checksum instável entre iterações: $checksum e $sum (iteração $i)',
      );
      return 70;
    }
    checksum = sum;
    if (i >= 1) {
      if (r.overruns != null && r.overruns! > (overruns ?? -1)) {
        overruns = r.overruns;
      }
      if (r.maxStepMicros != null && r.maxStepMicros! > (maxStep ?? -1)) {
        maxStep = r.maxStepMicros;
      }
    }
  }
  stdout
    ..writeln('ns=${(clock.elapsedTicks * 1e9 / clock.frequency).round()}')
    ..writeln('checksum=$checksum');
  if (overruns != null) stdout.writeln('overruns=$overruns');
  if (maxStep != null) stdout.writeln('max-step-ns=${maxStep * 1000}');
  return 0;
}
