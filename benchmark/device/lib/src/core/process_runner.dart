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

/// Um processo que dá para encerrar antes do fim.
typedef StartedProcess = ({Future<ProcessResult> result, void Function() kill});

/// Abre um processo e volta logo.
typedef ProcessStarter = Future<StartedProcess> Function(
  String exe,
  List<String> args,
);

/// O [ProcessStarter] de verdade.
Future<StartedProcess> startProcess(String exe, List<String> args) async {
  const codec = Utf8Codec(allowMalformed: true);
  final p = await Process.start(exe, args);
  p.stdin.close().ignore();
  final out = p.stdout.transform(codec.decoder).join();
  final err = p.stderr.transform(codec.decoder).join();
  return (
    result: () async {
      final code = await p.exitCode;
      return ProcessResult(p.pid, code, await out, await err);
    }(),
    kill: () => p.kill(),
  );
}
