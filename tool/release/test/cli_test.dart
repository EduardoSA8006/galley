import 'dart:io';

import 'package:release/release.dart';
import 'package:test/test.dart';

late Directory repo;

void setUpRepo({required String pubspec, required String changelog}) {
  File('${repo.path}/pubspec.yaml').writeAsStringSync(pubspec);
  File('${repo.path}/CHANGELOG.md').writeAsStringSync(changelog);
}

Future<({int code, String out, String err})> run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await runRelease(args, out: out, err: err);
  return (code: code, out: out.toString(), err: err.toString());
}

void main() {
  setUp(() => repo = Directory.systemTemp.createTempSync('release_cli_'));
  tearDown(() => repo.deleteSync(recursive: true));

  group('check', () {
    test('versão com seção ok → 0', () async {
      setUpRepo(
        pubspec: 'name: x\nversion: 0.2.0\n',
        changelog: '## 0.2.0\n\n* New.\n',
      );
      expect((await run(['check', '--repo', repo.path])).code, 0);
    });

    test('seção ausente → 1 e stderr com a versão', () async {
      setUpRepo(
        pubspec: 'name: x\nversion: 0.3.0\n',
        changelog: '## 0.2.0\n\n* New.\n',
      );
      final r = await run(['check', '--repo', repo.path]);
      expect(r.code, 1);
      expect(r.err, contains('0.3.0'));
    });

    test('seção aberta de versão futura é ignorada → 0', () async {
      setUpRepo(
        pubspec: 'name: x\nversion: 0.1.0\n',
        changelog: '## 0.2.0 (Unreleased)\n\n* New.\n\n## 0.1.0\n\nFirst.\n',
      );
      expect((await run(['check', '--repo', repo.path])).code, 0);
    });

    test('pubspec sem version → 1', () async {
      setUpRepo(pubspec: 'name: x\n', changelog: '## 0.1.0\n\nFirst.\n');
      final r = await run(['check', '--repo', repo.path]);
      expect(r.code, 1);
      expect(r.err, contains('version'));
    });

    test('versão inválida no pubspec → 1', () async {
      setUpRepo(
        pubspec: 'name: x\nversion: 0.1.0-dev\n',
        changelog: '## 0.1.0-dev\n\nFirst.\n',
      );
      expect((await run(['check', '--repo', repo.path])).code, 1);
    });

    test('regressão no repositório real: check --repo ../.. → 0', () async {
      final r = await run(['check', '--repo', '../..']);
      expect(r.code, 0, reason: r.err);
    });
  });

  group('verify --main', () {
    test('ref curta (não qualificada) → 64 e mensagem em português', () async {
      for (final curta in ['origin/main', 'main']) {
        final r = await run([
          'verify',
          '--repo',
          repo.path,
          '--tag',
          'v0.2.0',
          '--main',
          curta,
        ]);
        expect(r.code, 64, reason: curta);
        expect(r.err, contains('refs/'));
        expect(r.err, contains('--main'));
      }
    });
  });

  group('notes', () {
    setUp(
      () => setUpRepo(
        pubspec: 'name: x\nversion: 0.1.0\n',
        changelog: '## 0.1.0\n\nFirst.\n\n* Item.\n',
      ),
    );

    test('imprime o corpo no stdout', () async {
      final r = await run(['notes', '--repo', repo.path, '--version', '0.1.0']);
      expect(r.code, 0);
      expect(r.out.trim(), 'First.\n\n* Item.');
    });

    test(
      '--output grava o corpo no arquivo e deixa o stdout para humanos',
      () async {
        final file = '${repo.path}/notes.md';
        final r = await run([
          'notes',
          '--repo',
          repo.path,
          '--version',
          '0.1.0',
          '--output',
          file,
        ]);
        expect(r.code, 0);
        expect(File(file).readAsStringSync(), 'First.\n\n* Item.\n');
        expect(r.out, isNot(contains('* Item.')));
      },
    );

    test('--output em diretório inexistente → 1, sem exceção', () async {
      final r = await run([
        'notes',
        '--repo',
        repo.path,
        '--version',
        '0.1.0',
        '--output',
        '${repo.path}/nao/existe/x.md',
      ]);
      expect(r.code, 1);
      expect(r.err, contains('x.md'));
    });

    test('seção ausente → 1', () async {
      final r = await run(['notes', '--repo', repo.path, '--version', '0.9.0']);
      expect(r.code, 1);
      expect(r.err, contains('0.9.0'));
    });

    test('sem --version → 64', () async {
      expect((await run(['notes', '--repo', repo.path])).code, 64);
    });

    test('--version inválida → 64', () async {
      final r = await run(['notes', '--repo', repo.path, '--version', 'v1']);
      expect(r.code, 64);
    });

    test('--output sem valor → 64', () async {
      final r = await run([
        'notes',
        '--repo',
        repo.path,
        '--version',
        '0.1.0',
        '--output',
      ]);
      expect(r.code, 64);
    });
  });

  test('subcomando desconhecido → 64', () async {
    expect((await run(['foo'])).code, 64);
  });

  test('sem argumentos → 64 com o uso no stderr', () async {
    final r = await run([]);
    expect(r.code, 64);
    expect(r.err, contains('uso:'));
  });

  test('opção desconhecida → 64', () async {
    expect((await run(['check', '--x'])).code, 64);
  });
}
