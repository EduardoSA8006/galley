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
/// Sai com 0 em sucesso, 64 em argumentos inválidos e 70 em falha. Os
/// benchmarks `flutter/*` não desenham nada (nenhum `runApp`); os `render/*`
/// (`render_benches.dart`) montam o leitor de verdade, então precisam de
/// display (`xvfb-run` no CI). Os `render/*` rodam **uma vez** (`--iterations`
/// é aceito pela mesma interface e ignorado) e imprimem `ns=` (a duração
/// da execução), `checksum=0` e uma linha `metric=ID/MEDIDA value=N
/// unit=UNIDADE` (us, count ou bytes) por medida.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';

import 'benches.dart';
import 'fluidez_benches.dart';
import 'paging.dart' show kBenchSerif;
import 'render_benches.dart';
import 'table_view_benches.dart';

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
    for (final b in renderBenches) {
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
  final renders = [
    ...renderBenches,
    ...fluidezBenches,
    ...tableViewBenches,
  ].where((b) => b.id == id);
  if ((matches.isEmpty && renders.isEmpty) ||
      iterations == null ||
      iterations < 2 ||
      !timing) {
    stderr.writeln(
      'uso: --list | --bench <id> --iterations <k ≥ 2> --timing '
      '(ids: ${[...flutterBenches.map((b) => b.id), ...renderBenches.map((b) => b.id)].join(', ')})',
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

  if (renders.isNotEmpty) return _runRender(renders.first);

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

/// Roda um benchmark de render uma vez, com quadros de verdade.
Future<int> _runRender(RenderBench bench) async {
  final clock = Stopwatch()..start();
  final metrics = await bench.run(
    AppRenderHost(),
    RenderParams(
      // O livro e o termo do `render/search-book` (o app não embute o corpus).
      searchBookPath: Platform.environment['GALLEY_SEARCH_BOOK'],
      searchTerm: Platform.environment['GALLEY_SEARCH_TERM'],
      timeout: const Duration(minutes: 15),
    ),
  );
  clock.stop();
  stdout
    ..writeln('ns=${clock.elapsedMicroseconds * 1000}')
    ..writeln('checksum=0');
  for (final m in metrics) {
    stdout.writeln('metric=${m.name} value=${m.value} unit=${m.unit}');
  }
  return 0;
}
