// Manifesto esperado a partir do `doc/` de um commit, sem tocar na árvore
// de trabalho.
import 'dart:io';

import 'manifest.dart';

final RegExp _sha = RegExp(r'^[0-9a-f]{7,64}$');

/// Se [text] tem cara de sha de commit. Valores que vêm da rede só chegam à
/// linha de comando do git depois dessa conferência.
bool isCommitSha(String text) => _sha.hasMatch(text);

/// Manifesto do `doc/` em [commit] no repositório [repoRoot], com `commit`
/// igual a [commit]. Devolve `null`, com o motivo em [out], se [commit] não
/// for um sha, se o repositório não o conhecer ou se ele não tiver `doc/`.
/// O `doc/` é extraído para uma pasta temporária, apagada ao final.
Future<Map<String, Object>?> manifestAtCommit(
  Directory repoRoot,
  String commit,
  StringSink out,
) async {
  if (!isCommitSha(commit)) {
    out.writeln('commit publicado não é um sha: $commit');
    return null;
  }
  try {
    final known = await Process.run('git', [
      'cat-file',
      '-e',
      '$commit^{commit}',
    ], workingDirectory: repoRoot.path);
    if (known.exitCode != 0) {
      out.writeln(
        'commit publicado desconhecido neste repositório: $commit '
        '(é preciso que o ref esteja em origin e no clone)',
      );
      return null;
    }
    final tmp = Directory.systemTemp.createTempSync('docs_check_at_');
    try {
      final extract = await Process.run('sh', [
        '-c',
        'git archive --format=tar "\$1" doc | tar -x -C "\$2"',
        'sh',
        commit,
        tmp.path,
      ], workingDirectory: repoRoot.path);
      final docRoot = Directory('${tmp.path}/doc');
      if (extract.exitCode != 0 || !docRoot.existsSync()) {
        out.writeln('o commit $commit não tem doc/');
        return null;
      }
      return buildManifest(docRoot, commit: commit);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  } on ProcessException catch (e) {
    out.writeln('git indisponível: ${e.message}');
    return null;
  }
}
