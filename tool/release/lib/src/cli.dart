// Linha de comando `dart run release` (ver `bin/release.dart`).
import 'dart:io';

import 'changelog.dart';
import 'version.dart';

const String _usage = '''
uso: dart run release check [--repo <dir>]
     dart run release notes [--repo <dir>] --version <x.y.z> [--output <arquivo>]

  check            confere a seção do CHANGELOG.md da versão do pubspec.yaml
  notes            imprime o corpo da seção da versão (notas do Release)

  --repo <dir>     raiz do repositório (padrão: ../..)
  --version <v>    versão (x.y.z) cujas notas serão extraídas
  --output <arq>   grava as notas no arquivo (o stdout fica para humanos)

Saída: 0 = ok, 1 = problemas, 64 = uso errado.''';

/// Roda a linha de comando com [args] e devolve o código de saída.
Future<int> runRelease(
  List<String> args, {
  required StringSink out,
  required StringSink err,
}) async {
  if (args.isEmpty) return _badUsage(err, 'faltou o subcomando');
  final command = args.first;
  if (command != 'check' && command != 'notes') {
    return _badUsage(err, 'subcomando desconhecido: $command');
  }

  var repoPath = '../..';
  String? version;
  String? output;
  for (var i = 1; i < args.length; i++) {
    String? value() =>
        i + 1 < args.length && !args[i + 1].startsWith('--') ? args[++i] : null;
    switch (args[i]) {
      case '--repo':
        final v = value();
        if (v == null) return _badUsage(err, '--repo pede um diretório');
        repoPath = v;
      case '--version' when command == 'notes':
        version = value();
        if (version == null) return _badUsage(err, '--version pede uma versão');
      case '--output' when command == 'notes':
        output = value();
        if (output == null) return _badUsage(err, '--output pede um arquivo');
      default:
        return _badUsage(err, 'opção desconhecida: ${args[i]}');
    }
  }

  final changelogFile = File('$repoPath/CHANGELOG.md');
  if (command == 'check') {
    return _check(repoPath, changelogFile, out: out, err: err);
  }
  if (version == null) return _badUsage(err, 'notes pede --version');
  if (Version.parse(version) == null) {
    return _badUsage(err, 'versão inválida (esperado x.y.z): $version');
  }
  return _notes(changelogFile, version, output, out: out, err: err);
}

int _check(
  String repoPath,
  File changelogFile, {
  required StringSink out,
  required StringSink err,
}) {
  final pubspec = File('$repoPath/pubspec.yaml');
  if (!pubspec.existsSync() || !changelogFile.existsSync()) {
    err.writeln('pubspec.yaml ou CHANGELOG.md não encontrado em $repoPath');
    return 1;
  }
  final version = pubspecVersion(pubspec.readAsStringSync());
  if (version == null || Version.parse(version) == null) {
    err.writeln(
      'pubspec.yaml: "version:" ausente ou fora do formato x.y.z '
      '(${version ?? 'nenhuma'})',
    );
    return 1;
  }
  final problems = checkChangelog(changelogFile.readAsStringSync(), version);
  if (problems.isNotEmpty) {
    problems.forEach(err.writeln);
    return 1;
  }
  out.writeln('versão $version: CHANGELOG.md ok');
  return 0;
}

int _notes(
  File changelogFile,
  String version,
  String? output, {
  required StringSink out,
  required StringSink err,
}) {
  if (!changelogFile.existsSync()) {
    err.writeln('${changelogFile.path} não encontrado');
    return 1;
  }
  final text = changelogFile.readAsStringSync();
  final problems = checkChangelog(text, version);
  if (problems.isNotEmpty) {
    problems.forEach(err.writeln);
    return 1;
  }
  final body = sectionsFor(text, version).single.body;
  if (output == null) {
    out.writeln(body);
  } else {
    try {
      File(output).writeAsStringSync('$body\n');
    } on FileSystemException catch (e) {
      err.writeln('não consegui gravar $output: ${e.message}');
      return 1;
    }
    out.writeln('notas da versão $version gravadas em $output');
  }
  return 0;
}

int _badUsage(StringSink err, String message) {
  err.writeln(message);
  err.writeln(_usage);
  return 64;
}
