// Consultas ao git. Só `Process.runSync('git', …)`: uma `ProcessException`
// (git ausente) vira "não sei" (null), nunca exceção para quem chama.
import 'dart:io';

import 'version.dart';

ProcessResult? _git(Directory repo, List<String> args) {
  try {
    return Process.runSync('git', args, workingDirectory: repo.path);
  } on ProcessException {
    return null;
  }
}

/// sha do commit apontado por [tag] (descasca tag anotada), ou null.
String? peelTag(Directory repo, String tag) {
  final r = _git(repo, ['rev-parse', '--verify', '--quiet', '$tag^{commit}']);
  if (r == null || r.exitCode != 0) return null;
  final sha = (r.stdout as String).trim();
  return sha.isEmpty ? null : sha;
}

/// Conteúdo de [path] em [commit], ou null se não existir.
String? showFile(Directory repo, String commit, String path) {
  final r = _git(repo, ['show', '$commit:$path']);
  if (r == null || r.exitCode != 0) return null;
  return r.stdout as String;
}

/// `true` se [commit] está contido em [ref]; `null` se [ref] é desconhecido.
bool? isAncestor(Directory repo, String commit, String ref) {
  final known = _git(repo, [
    'rev-parse',
    '--verify',
    '--quiet',
    '$ref^{commit}',
  ]);
  if (known == null || known.exitCode != 0) return null;
  final r = _git(repo, ['merge-base', '--is-ancestor', commit, ref]);
  if (r == null) return null;
  return switch (r.exitCode) {
    0 => true,
    1 => false,
    _ => null,
  };
}

/// Tags `v*` do repositório (vazio se o git falhar).
List<String> tagList(Directory repo) {
  final r = _git(repo, ['tag', '--list', 'v*']);
  if (r == null || r.exitCode != 0) return const [];
  return (r.stdout as String)
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

/// [version] é a maior entre as tags `vX.Y.Z` de [tags] (ordem semântica).
/// Tags fora do formato (`v1.0.0-rc`, `vtest`) são ignoradas.
bool isLatest(Version version, Iterable<String> tags) {
  for (final t in tags) {
    final v = Version.fromTag(t);
    if (v != null && v.compareTo(version) > 0) return false;
  }
  return true;
}
