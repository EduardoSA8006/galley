// Linha de comando `dart run release` (ver `bin/release.dart`).
import 'dart:convert';
import 'dart:io';

import 'changelog.dart';
import 'ci_status.dart';
import 'git.dart';
import 'version.dart';

const String _usage = '''
uso: dart run release check [--repo <dir>]
     dart run release notes [--repo <dir>] --version <x.y.z> [--output <arquivo>]
     dart run release verify [--repo <dir>] --tag <vX.Y.Z> [--main <ref>] [--output <arquivo>]
     dart run release ci-status --runs <arquivo.json> --sha <sha>

  check            confere a seção do CHANGELOG.md da versão do pubspec.yaml
  notes            imprime o corpo da seção da versão (notas do Release)

  --repo <dir>     raiz do repositório (padrão: ../..)
  --version <v>    versão (x.y.z) cujas notas serão extraídas
  --output <arq>   grava a saída (notas, ou as linhas do verify) no arquivo,
                   para o workflow não depender do stdout do `dart run`
  verify           confere tag, versão, CHANGELOG, ancestralidade e se é a
                   última versão; imprime versao=, commit=, ultima=
  --tag <tag>      tag de lançamento (vX.Y.Z)
  --main <ref>     ref da main totalmente qualificada
                   (padrão: refs/remotes/origin/main)
  ci-status        confere o CI do commit na resposta da API (--runs, --sha)

Saída: 0 = ok, 1 = problemas, 64 = uso errado.''';

/// Roda a linha de comando com [args] e devolve o código de saída.
Future<int> runRelease(
  List<String> args, {
  required StringSink out,
  required StringSink err,
}) async {
  if (args.isEmpty) return _badUsage(err, 'faltou o subcomando');
  final command = args.first;
  if (!const {'check', 'notes', 'verify', 'ci-status'}.contains(command)) {
    return _badUsage(err, 'subcomando desconhecido: $command');
  }

  var repoPath = '../..';
  String? version;
  String? output;
  String? tag;
  String? mainRef;
  String? runs;
  String? sha;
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
      case '--tag' when command == 'verify':
        tag = value();
        if (tag == null) return _badUsage(err, '--tag pede uma tag');
      case '--main' when command == 'verify':
        mainRef = value();
        if (mainRef == null) return _badUsage(err, '--main pede uma ref');
        // Nome curto (`origin/main`) é ambíguo: uma tag ou branch com esse
        // nome o sobrepõe e burlaria a conferência de ancestralidade.
        if (!mainRef.startsWith('refs/')) {
          return _badUsage(
            err,
            '--main pede uma ref totalmente qualificada (refs/...), '
            'não "$mainRef": nome curto é ambíguo com tags e branches',
          );
        }
      case '--runs' when command == 'ci-status':
        runs = value();
        if (runs == null) return _badUsage(err, '--runs pede um arquivo');
      case '--sha' when command == 'ci-status':
        sha = value();
        if (sha == null) return _badUsage(err, '--sha pede um commit');
      case '--output' when command == 'notes' || command == 'verify':
        output = value();
        if (output == null) return _badUsage(err, '--output pede um arquivo');
      default:
        return _badUsage(err, 'opção desconhecida: ${args[i]}');
    }
  }

  if (command == 'verify') {
    if (tag == null) return _badUsage(err, 'verify pede --tag');
    return _verify(
      Directory(repoPath),
      tag,
      mainRef ?? 'refs/remotes/origin/main',
      output,
      out: out,
      err: err,
    );
  }
  if (command == 'ci-status') {
    if (runs == null || sha == null) {
      return _badUsage(err, 'ci-status pede --runs e --sha');
    }
    return _ciStatus(runs, sha, err: err);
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

int _verify(
  Directory repo,
  String tag,
  String mainRef,
  String? output, {
  required StringSink out,
  required StringSink err,
}) {
  final tagVersion = Version.fromTag(tag);
  if (tagVersion == null) {
    err.writeln('tag fora do formato vX.Y.Z: $tag');
    return 1;
  }
  final commit = peelTag(repo, tag);
  if (commit == null) {
    err.writeln('a tag $tag não existe em ${repo.path}');
    return 1;
  }

  final problems = <String>[];
  final pubspecText = showFile(repo, commit, 'pubspec.yaml');
  final pubspec = pubspecText == null ? null : pubspecVersion(pubspecText);
  if (pubspec != '$tagVersion') {
    problems.add(
      'a tag $tag pede a versão $tagVersion, mas o pubspec.yaml do commit '
      'tem ${pubspec ?? 'nenhuma'}',
    );
  }

  final changelog = showFile(repo, commit, 'CHANGELOG.md');
  if (changelog == null) {
    problems.add('CHANGELOG.md não existe no commit da tag');
  } else {
    problems.addAll(checkChangelog(changelog, '$tagVersion'));
  }

  switch (isAncestor(repo, commit, mainRef)) {
    case true:
      break;
    case false:
      problems.add('o commit $commit da tag $tag não está contido em $mainRef');
    case null:
      problems.add('não consegui comparar com $mainRef (ref desconhecida)');
  }

  if (problems.isNotEmpty) {
    problems.forEach(err.writeln);
    return 1;
  }
  final lines =
      'versao=$tagVersion\ncommit=$commit\n'
      'ultima=${isLatest(tagVersion, tagList(repo))}\n';
  if (output != null) {
    try {
      File(output).writeAsStringSync(lines);
    } on FileSystemException catch (e) {
      err.writeln('não consegui gravar $output: ${e.message}');
      return 1;
    }
  }
  out.write(lines);
  return 0;
}

int _ciStatus(String runsPath, String sha, {required StringSink err}) {
  final file = File(runsPath);
  if (!file.existsSync()) {
    err.writeln('$runsPath não encontrado');
    return 1;
  }
  Object? json;
  try {
    json = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    err.writeln('$runsPath não é JSON válido: ${e.message}');
    return 1;
  }
  ciWarnings(json).forEach(err.writeln);
  return switch (ciVerdict(json, sha)) {
    CiOk() => 0,
    CiProblem(:final message) => () {
      err.writeln(message);
      return 1;
    }(),
  };
}

int _badUsage(StringSink err, String message) {
  err.writeln(message);
  err.writeln(_usage);
  return 64;
}
