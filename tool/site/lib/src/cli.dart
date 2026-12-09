// Linha de comando `dart run site` (ver `bin/site.dart`), D5.
import 'dart:io';

import 'build.dart';

const String _usage = '''
uso: dart run site --commit <sha> --out <dir> [--repo <dir>]

  --commit <sha>  commit dos links para o GitHub e do manifesto
  --out <dir>     pasta de saída (apagada antes se vazia ou se for um site
                  gerado antes)
  --repo <dir>    raiz do repositório (padrão: ../..)

Saída: 0 = ok, 1 = erro na geração, 64 = uso errado.''';

/// Roda a linha de comando com [args] e devolve o código de saída.
Future<int> runSite(
  List<String> args, {
  required StringSink out,
  required StringSink err,
}) async {
  var repoPath = '../..';
  String? commit;
  String? outPath;
  for (var i = 0; i < args.length; i++) {
    String? value() =>
        i + 1 < args.length && !args[i + 1].startsWith('--') ? args[++i] : null;
    switch (args[i]) {
      case '--repo':
        final v = value();
        if (v == null) return _badUsage(err, '--repo pede um diretório');
        repoPath = v;
      case '--commit':
        commit = value();
        if (commit == null) return _badUsage(err, '--commit pede um sha');
      case '--out':
        outPath = value();
        if (outPath == null) return _badUsage(err, '--out pede um diretório');
      default:
        return _badUsage(err, 'opção desconhecida: ${args[i]}');
    }
  }
  if (commit == null) return _badUsage(err, 'falta --commit');
  if (outPath == null) return _badUsage(err, 'falta --out');

  final repo = Directory(repoPath);
  if (!Directory('${repo.path}/doc').existsSync()) {
    err.writeln('doc/ não encontrada em ${repo.absolute.path}');
    return 1;
  }
  final target = Directory(outPath);
  try {
    await buildSite(repoRoot: repo, out: target, commit: commit);
  } on StateError catch (e) {
    err.writeln(e.message);
    return 1;
  } on FileSystemException catch (e) {
    err.writeln(e);
    return 1;
  }
  out.writeln('site gerado em ${target.absolute.path}');
  return 0;
}

int _badUsage(StringSink err, String message) {
  err
    ..writeln(message)
    ..writeln(_usage);
  return 64;
}
