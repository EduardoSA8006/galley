import 'dart:io';

import 'package:release/release.dart';
import 'package:test/test.dart';

import 'support/git_repo.dart';

late Directory repo;

void commitFiles({String version = '0.2.0', String? changelog}) {
  File('${repo.path}/pubspec.yaml')
      .writeAsStringSync('name: x\nversion: $version\n');
  File('${repo.path}/CHANGELOG.md')
      .writeAsStringSync(changelog ?? '## $version\n\n* Mudança.\n');
}

Future<({int code, String out, String err})> verify(
  List<String> args, {
  bool withRepo = true,
}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await runRelease(
    [
      'verify',
      if (withRepo) ...['--repo', repo.path, '--main', 'refs/heads/main'],
      ...args,
    ],
    out: out,
    err: err,
  );
  return (code: code, out: out.toString(), err: err.toString());
}

void main() {
  late String head;

  setUp(() {
    repo = Directory.systemTemp.createTempSync('release_verify_');
    gitInit(repo);
    commitFiles();
    head = gitCommitAll(repo, 'release: 0.2.0');
  });
  tearDown(() => repo.deleteSync(recursive: true));

  group('verify', () {
    test('tag leve na main → 0 e três linhas', () async {
      git(repo, ['tag', 'v0.2.0']);
      final r = await verify(['--tag', 'v0.2.0']);
      expect(r.code, 0, reason: r.err);
      expect(r.out, 'versao=0.2.0\ncommit=$head\nultima=true\n');
    });

    test('tag anotada → commit= é o sha do commit', () async {
      git(repo, ['tag', '-a', 'v0.2.0', '-m', 'v0.2.0']);
      expect(git(repo, ['rev-parse', 'v0.2.0']), isNot(head));
      final r = await verify(['--tag', 'v0.2.0']);
      expect(r.code, 0, reason: r.err);
      expect(r.out, contains('commit=$head\n'));
    });

    test('--output grava as três linhas no arquivo', () async {
      git(repo, ['tag', 'v0.2.0']);
      final f = '${repo.path}/../verify_out_${repo.hashCode}.txt';
      addTearDown(() => File(f).existsSync() ? File(f).deleteSync() : null);
      final r = await verify(['--tag', 'v0.2.0', '--output', f]);
      expect(r.code, 0, reason: r.err);
      expect(
        File(f).readAsStringSync(),
        'versao=0.2.0\ncommit=$head\nultima=true\n',
      );
    });

    test('tag v0.3.0 com pubspec 0.2.0 → 1 citando as duas versões', () async {
      git(repo, ['tag', 'v0.3.0']);
      final r = await verify(['--tag', 'v0.3.0']);
      expect(r.code, 1);
      expect(r.err, contains('0.3.0'));
      expect(r.err, contains('0.2.0'));
      expect(r.out, isEmpty);
    });

    test('tag fora da main → 1', () async {
      git(repo, ['checkout', '-q', '-b', 'lateral']);
      commitFiles();
      gitCommitAll(repo, 'lateral');
      git(repo, ['tag', 'v0.2.0']);
      git(repo, ['checkout', '-q', 'main']);
      final r = await verify(['--tag', 'v0.2.0']);
      expect(r.code, 1);
      expect(r.err, contains('não está contido em refs/heads/main'));
    });

    test('--main desconhecido → 1', () async {
      git(repo, ['tag', 'v0.2.0']);
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runRelease(
        [
          'verify',
          '--repo',
          repo.path,
          '--tag',
          'v0.2.0',
          '--main',
          'refs/remotes/origin/main',
        ],
        out: out,
        err: err,
      );
      expect(code, 1);
      expect(err.toString(), contains('refs/remotes/origin/main'));
    });

    test('tag chamada origin/main fora da main não passa o portão', () async {
      // Main real (remote-tracking) no commit inicial; a tag v0.2.0 e uma tag
      // `origin/main` apontam para um commit lateral, fora da main.
      git(repo, ['update-ref', 'refs/remotes/origin/main', head]);
      git(repo, ['checkout', '-q', '-b', 'lateral']);
      commitFiles();
      gitCommitAll(repo, 'lateral');
      git(repo, ['tag', 'v0.2.0']);
      git(repo, ['tag', 'origin/main']);
      git(repo, ['checkout', '-q', 'main']);
      final out = StringBuffer();
      final err = StringBuffer();
      // Sem --main: vale o padrão, que não pode ser o nome curto.
      final code = await runRelease(
        ['verify', '--repo', repo.path, '--tag', 'v0.2.0'],
        out: out,
        err: err,
      );
      expect(code, 1, reason: out.toString());
      expect(err.toString(), contains('refs/remotes/origin/main'));
    });

    test(
      'seção ausente no commit da tag → 1 (árvore de trabalho não salva)',
      () async {
        commitFiles(changelog: '## 0.1.0\n\n* Velho.\n');
        gitCommitAll(repo, 'sem seção');
        git(repo, ['tag', 'v0.2.0']);
        commitFiles(); // só na árvore de trabalho
        final r = await verify(['--tag', 'v0.2.0']);
        expect(r.code, 1);
        expect(r.err, contains('0.2.0'));
      },
    );

    test('tag inexistente → 1', () async {
      final r = await verify(['--tag', 'v0.2.0']);
      expect(r.code, 1);
      expect(r.err, contains('v0.2.0'));
    });

    test('formato de tag inválido → 1', () async {
      for (final t in ['0.2.0', 'v0.2.0-beta.1']) {
        git(repo, ['tag', '-f', t]);
        expect((await verify(['--tag', t])).code, 1, reason: t);
      }
    });

    test('falta --tag → 64', () async {
      expect((await verify([])).code, 64);
    });

    test('vários problemas ao mesmo tempo → todos no stderr', () async {
      commitFiles(version: '0.2.0', changelog: '## 0.1.0\n');
      gitCommitAll(repo, 'sem seção');
      git(repo, ['checkout', '-q', '-b', 'lateral']);
      gitCommitAll(repo, 'lateral');
      git(repo, ['tag', 'v0.3.0']);
      git(repo, ['checkout', '-q', 'main']);
      final r = await verify(['--tag', 'v0.3.0']);
      expect(r.code, 1);
      expect(r.err, contains('não está contido em refs/heads/main'));
      expect(r.err, contains('0.3.0'));
      expect(r.err, contains('CHANGELOG'));
    });
  });

  group('verify: ultima', () {
    Future<String> ultimaDe(String tag, {required List<String> outras}) async {
      for (final t in outras) {
        git(repo, ['tag', t]);
      }
      git(repo, ['tag', tag]);
      final r = await verify(['--tag', tag]);
      expect(r.code, 0, reason: r.err);
      return r.out.split('\n').firstWhere((l) => l.startsWith('ultima='));
    }

    test('v0.1.1 com v0.2.0 existente → ultima=false', () async {
      commitFiles(version: '0.1.1');
      gitCommitAll(repo, 'patch');
      expect(await ultimaDe('v0.1.1', outras: ['v0.2.0']), 'ultima=false');
    });

    test('v0.10.0 com v0.9.0 → ultima=true', () async {
      commitFiles(version: '0.10.0');
      gitCommitAll(repo, 'dez');
      expect(await ultimaDe('v0.10.0', outras: ['v0.9.0']), 'ultima=true');
    });

    test('v1.0.0-rc e vtest não mudam o resultado', () async {
      expect(
        await ultimaDe('v0.2.0', outras: ['v1.0.0-rc', 'vtest']),
        'ultima=true',
      );
    });
  });

  group('isLatest', () {
    test('ordem semântica e ignora tags fora do formato', () {
      const v = Version(0, 10, 0);
      expect(isLatest(v, ['v0.9.0', 'v0.10.0', 'v1.0.0-rc', 'vtest']), isTrue);
      expect(isLatest(const Version(0, 1, 1), ['v0.2.0']), isFalse);
      expect(isLatest(v, const []), isTrue);
    });
  });
}
