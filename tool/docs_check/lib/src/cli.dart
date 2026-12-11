// Linha de comando `dart run docs_check` (ver `bin/docs_check.dart`).
import 'dart:io';

import 'at_commit.dart';
import 'files.dart';
import 'manifest.dart';
import 'parity.dart';
import 'remote.dart';
import 'snippets.dart';

const String _usage =
    '''
uso: dart run docs_check [--repo <dir>] [--commit <sha>]
                         [--write-manifest <arquivo>] [--remote [url]]

  --repo <dir>                raiz do repositório (padrão: ../..)
  --commit <sha>              commit do manifesto (padrão: git rev-parse HEAD);
                              não vale com --remote
  --write-manifest <arquivo>  grava o manifesto esperado
  --remote [url]              confere o manifesto publicado com o doc/ do
                              commit que o site carimba (esse commit precisa
                              estar no clone; padrão: $defaultManifestUrl)

Modo local: paridade en × pt-BR e trechos; imprime o manifesto esperado.
Saída: 0 = ok, 1 = problemas. Com --remote: 0 = igual, 1 = divergente,
2 = site ou manifesto indisponível. 64 = uso errado.''';

/// Roda a linha de comando com [args] e devolve o código de saída.
Future<int> runDocsCheck(
  List<String> args, {
  required StringSink out,
  required StringSink err,
}) async {
  var repoPath = '../..';
  String? commit;
  String? manifestPath;
  Uri? remote;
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
      case '--write-manifest':
        manifestPath = value();
        if (manifestPath == null) {
          return _badUsage(err, '--write-manifest pede um arquivo');
        }
      case '--remote':
        final v = value() ?? defaultManifestUrl;
        remote = Uri.tryParse(v);
        if (remote == null) return _badUsage(err, 'URL inválida: $v');
      default:
        return _badUsage(err, 'opção desconhecida: ${args[i]}');
    }
  }

  if (remote != null && commit != null) {
    return _badUsage(err, '--commit não vale com --remote');
  }

  final repo = Directory(repoPath);
  if (remote != null) {
    // O esperado é o `doc/` do commit que o site carimba, não o da árvore.
    return checkRemote(
      url: remote,
      expectedFor: (c) => manifestAtCommit(repo, c, out),
      repoRoot: repo,
      out: out,
    );
  }

  final docRoot = Directory('${repo.path}/doc');
  if (!docRoot.existsSync()) {
    err.writeln('doc/ não encontrada em ${repo.absolute.path}');
    return 1;
  }
  commit ??= _head(repo, err);
  if (commit == null) return 1;
  final expected = buildManifest(docRoot, commit: commit);

  final problems = [
    ...checkParity(docRoot),
    ...checkSnippets(
      Directory('${docRoot.path}/snippets'),
      docsMarkdownFiles(repo),
    ),
  ];
  final encoded = encodeManifest(expected);
  if (manifestPath != null) {
    final file = File(manifestPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(encoded);
  }
  out.write(encoded);
  if (problems.isEmpty) {
    err.writeln('docs_check: paridade e trechos ok');
    return 0;
  }
  err.writeln('docs_check: ${problems.length} problema(s):');
  for (final problem in problems) {
    err.writeln('  $problem');
  }
  return 1;
}

int _badUsage(StringSink err, String message) {
  err
    ..writeln(message)
    ..writeln(_usage);
  return 64;
}

/// `git rev-parse HEAD` em [repo], ou `null` (com o motivo em [err]).
String? _head(Directory repo, StringSink err) {
  try {
    final result = Process.runSync('git', [
      'rev-parse',
      'HEAD',
    ], workingDirectory: repo.path);
    if (result.exitCode == 0) return (result.stdout as String).trim();
    err.writeln('git rev-parse HEAD falhou: ${result.stderr}');
  } on ProcessException catch (e) {
    err.writeln('git indisponível: ${e.message}; use --commit <sha>');
  }
  return null;
}
