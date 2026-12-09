// Repositório git temporário para os testes. Identidade e assinatura vão na
// linha de comando: o runner do CI não tem `user.name`/`user.email`, e a
// máquina de quem roda pode exigir commit assinado.
import 'dart:io';

/// Roda `git` em [dir] e devolve a saída, sem espaços nas pontas.
String git(Directory dir, List<String> args) {
  final result = Process.runSync('git', [
    '-c',
    'user.name=docs_check',
    '-c',
    'user.email=docs_check@example.invalid',
    '-c',
    'commit.gpgsign=false',
    '-c',
    'init.defaultBranch=main',
    ...args,
  ], workingDirectory: dir.path);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')}: ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

/// `git init` em [dir].
void gitInit(Directory dir) => git(dir, ['init', '-q']);

/// Commita tudo em [dir] e devolve o sha do novo HEAD.
String gitCommitAll(Directory dir, String message) {
  git(dir, ['add', '-A']);
  git(dir, ['commit', '-q', '--allow-empty', '-m', message]);
  return git(dir, ['rev-parse', 'HEAD']);
}
