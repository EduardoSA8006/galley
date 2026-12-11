import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:test/test.dart';

import 'support/git_repo.dart';

void main() {
  late Directory repo;
  late String commitA;
  late String commitB;
  late String commitSemDoc;

  setUpAll(() {
    repo = Directory.systemTemp.createTempSync('docs_at_commit_');
    gitInit(repo);
    // Antes de existir doc/.
    File('${repo.path}/leia.txt').writeAsStringSync('x');
    commitSemDoc = gitCommitAll(repo, 'sem doc');
    Directory('${repo.path}/doc/en').createSync(recursive: true);
    File('${repo.path}/doc/en/x.md').writeAsStringSync('a');
    commitA = gitCommitAll(repo, 'A');
    File('${repo.path}/doc/en/x.md').writeAsStringSync('b');
    commitB = gitCommitAll(repo, 'B');
  });

  tearDownAll(() => repo.deleteSync(recursive: true));

  test('manifesto do commit A usa o doc/ de A, não o do HEAD', () async {
    final out = StringBuffer();
    final manifest = await manifestAtCommit(repo, commitA, out);
    final dir = Directory.systemTemp.createTempSync('docs_at_expected_');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/en/x.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('a');
    expect(manifest, buildManifest(dir, commit: commitA), reason: '$out');
    expect(manifest!['commit'], commitA);
    expect(commitB, isNot(commitA));
  });

  test('sha desconhecido → null, "desconhecido"', () async {
    final out = StringBuffer();
    final manifest = await manifestAtCommit(
      repo,
      '0123456789abcdef0123456789abcdef01234567',
      out,
    );
    expect(manifest, isNull);
    expect('$out', contains('desconhecido'));
  });

  test('o que não é sha → null, "não é um sha", sem chamar o git', () async {
    final out = StringBuffer();
    // Diretório inexistente: se o git fosse chamado, o motivo seria outro.
    final manifest = await manifestAtCommit(
      Directory('${repo.path}/nao-existe'),
      '--help',
      out,
    );
    expect(manifest, isNull);
    expect('$out', contains('não é um sha'));
  });

  test('commit sem doc/ → null', () async {
    final out = StringBuffer();
    final manifest = await manifestAtCommit(repo, commitSemDoc, out);
    expect(manifest, isNull);
    expect('$out', contains('doc/'));
  });
}
