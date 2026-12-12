// Linha de comando `dart run site` (ver `bin/site.dart`), D5.
import 'dart:io';

import 'build.dart';
import 'highlight.dart';
import 'media.dart';

const String _usage = '''
uso: dart run site --commit <sha> --out <dir> [--repo <dir>]

  --commit <sha>  commit dos links para o GitHub e do manifesto
  --out <dir>     pasta de saída (apagada antes se vazia ou se for um site
                  gerado antes)
  --repo <dir>    raiz do repositório (padrão: ../..)

Saída: 0 = ok, 1 = erro na geração, 64 = uso errado.''';

const String _mediaUsage = '''
uso: dart run site media --out <dir> [--repo <dir>]

  --out <dir>     site já gerado (com CNAME); a mídia vai para <dir>/media/
  --repo <dir>    raiz do repositório (padrão: ../..)

Baixa o vídeo do results.json (se houver) e confere o sha256.
Saída: 0 = baixado ou nada a baixar, 1 = erro, 64 = uso errado.''';

/// Roda a linha de comando com [args] e devolve o código de saída. Primeiro
/// argumento `media`: subcomando de download da mídia (D5), com [download]
/// (padrão: [httpDownloader]). O realce do código usa [highlighter]
/// (padrão: [nodeHighlighter] da raiz do `--repo`; os testes passam um
/// falso).
Future<int> runSite(
  List<String> args, {
  required StringSink out,
  required StringSink err,
  Downloader? download,
  Highlighter? highlighter,
}) async {
  if (args.isNotEmpty && args.first == 'media') {
    return _runMedia(args.sublist(1), out, err, download ?? httpDownloader());
  }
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
    await buildSite(
      repoRoot: repo,
      out: target,
      commit: commit,
      highlighter: highlighter ?? nodeHighlighter(repo.path),
    );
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

Future<int> _runMedia(
  List<String> args,
  StringSink out,
  StringSink err,
  Downloader download,
) async {
  var repoPath = '../..';
  String? outPath;
  for (var i = 0; i < args.length; i++) {
    String? value() =>
        i + 1 < args.length && !args[i + 1].startsWith('--') ? args[++i] : null;
    switch (args[i]) {
      case '--repo':
        final v = value();
        if (v == null) {
          return _badUsage(err, '--repo pede um diretório', _mediaUsage);
        }
        repoPath = v;
      case '--out':
        outPath = value();
        if (outPath == null) {
          return _badUsage(err, '--out pede um diretório', _mediaUsage);
        }
      default:
        return _badUsage(err, 'opção desconhecida: ${args[i]}', _mediaUsage);
    }
  }
  if (outPath == null) return _badUsage(err, 'falta --out', _mediaUsage);

  final List<String> written;
  try {
    written = await fetchMedia(
      repoRoot: Directory(repoPath),
      siteOut: Directory(outPath),
      download: download,
    );
  } on StateError catch (e) {
    err.writeln(e.message);
    return 1;
  } on FileSystemException catch (e) {
    err.writeln(e);
    return 1;
  }
  if (written.isEmpty) {
    out.writeln('nada a baixar (sem results.json ou sem vídeo)');
  } else {
    out.writeln('mídia baixada: ${written.join(', ')}');
  }
  return 0;
}

int _badUsage(StringSink err, String message, [String usage = _usage]) {
  err
    ..writeln(message)
    ..writeln(usage);
  return 64;
}
