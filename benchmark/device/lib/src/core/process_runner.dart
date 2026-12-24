/// Execução de processos, trocável por um falso nos testes.
library;

import 'dart:convert';
import 'dart:io';

/// Roda [exe] com [args] e devolve a saída e o código.
typedef ProcessRunner = Future<ProcessResult> Function(
  String exe,
  List<String> args, {
  String? workingDirectory,
});

/// O [ProcessRunner] de verdade.
Future<ProcessResult> runProcess(
  String exe,
  List<String> args, {
  String? workingDirectory,
}) => Process.run(
  exe,
  args,
  workingDirectory: workingDirectory,
  stdoutEncoding: const Utf8Codec(allowMalformed: true),
  stderrEncoding: const Utf8Codec(allowMalformed: true),
);
