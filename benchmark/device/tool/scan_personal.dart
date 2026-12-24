/// Procura dado pessoal antes de um PR: os padrões do teste e o serial de
/// cada aparelho ligado, nos arquivos e nos commits de `origin/main..HEAD`.
/// Diz o tipo e o lugar, nunca o valor. Qualquer falha sai com erro.
///
/// Com `--sem-adb`, não chama o `adb`: vale só a busca pelos padrões.
library;

import 'dart:io';

import 'package:galley_device_meter/src/core/personal_data.dart';

void main(List<String> args) {
  final withoutAdb = args.contains('--sem-adb');
  if (args.length > (withoutAdb ? 1 : 0)) {
    throw ArgumentError('só existe a opção --sem-adb');
  }
  if (withoutAdb) {
    stderr.writeln('aviso: os seriais dos aparelhos não foram conferidos');
  }
  final serials = withoutAdb ? const <String>[] : _connected();
  final root = Directory(
    gitOutput(Directory.current, ['rev-parse', '--show-toplevel']).trimRight(),
  );
  final found = [
    ...scanFiles(Directory.current),
    // Fora do medidor há ocorrências legítimas dos padrões: só o serial.
    if (serials.isNotEmpty)
      ...scanFiles(root, serials: serials, patterns: false),
    ...scanCommits(
      root,
      range: 'origin/main..HEAD',
      patternPaths: const [
        'benchmark/device/',
        '.github/workflows/device-meter.yml',
      ],
      serials: serials,
    ),
  ];
  if (found.isEmpty) {
    stdout.writeln('nada encontrado');
  } else {
    found.forEach(stdout.writeln);
    exitCode = 1;
  }
}

List<String> _connected() {
  final ProcessResult r;
  try {
    r = Process.runSync('adb', ['devices']);
  } on ProcessException {
    stderr.writeln('aviso: sem `adb`; aparelhos ligados não foram conferidos');
    return const [];
  }
  if (r.exitCode != 0) throw StateError('adb devices saiu com ${r.exitCode}');
  return connectedSerials(r.stdout as String);
}
