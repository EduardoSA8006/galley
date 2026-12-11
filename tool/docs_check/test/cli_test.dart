import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:test/test.dart';

import 'support/doc_tree.dart';
import 'support/git_repo.dart';

void main() {
  late Directory repo;
  late String head;

  setUp(() {
    repo = Directory.systemTemp.createTempSync('docs_cli_');
    writeDocTree(Directory('${repo.path}/doc'), validDocTree());
    gitInit(repo);
    head = gitCommitAll(repo, 'doc');
  });

  tearDown(() => repo.deleteSync(recursive: true));

  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runDocsCheck(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  String expectedManifest() => encodeManifest(
    buildManifest(Directory('${repo.path}/doc'), commit: head),
  );

  test('modo local com a árvore válida: 0 e o manifesto esperado', () async {
    final (code, out, err) = await run(['--repo', repo.path]);
    expect(code, 0, reason: '$out\n$err');
    expect(out, contains(expectedManifest()));
    expect(out, contains(head));
  });

  test('modo local com a árvore inválida: 1 e o problema', () async {
    File('${repo.path}/doc/pt-BR/extra.md').writeAsStringSync('# Extra\n');
    final (code, out, err) = await run(['--repo', repo.path]);
    expect(code, 1, reason: '$out\n$err');
    expect('$out$err', contains('pt-BR/extra.md'));
  });

  test('trecho diferente da região: 1', () async {
    final file = File('${repo.path}/doc/en/reading.md');
    file.writeAsStringSync(
      file.readAsStringSync().replaceFirst("print('page');", "print('x');"),
    );
    final (code, out, err) = await run(['--repo', repo.path]);
    expect(code, 1, reason: '$out\n$err');
    expect('$out$err', contains('basic.dart#show'));
  });

  test('--write-manifest grava o mesmo texto que encodeManifest', () async {
    final target = File('${repo.path}/out/manifest.json');
    final (code, out, err) = await run([
      '--repo',
      repo.path,
      '--write-manifest',
      target.path,
    ]);
    expect(code, 0, reason: '$out\n$err');
    expect(target.readAsStringSync(), expectedManifest());
  });

  test('--commit troca o commit do manifesto', () async {
    final (code, out, _) = await run([
      '--repo',
      repo.path,
      '--commit',
      'abc1234',
    ]);
    expect(code, 0);
    expect(out, contains('"commit": "abc1234"'));
  });

  test('--remote usa a URL dada e devolve o código da conferência', () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close(force: true);
    final (code, out, err) = await run([
      '--repo',
      repo.path,
      '--remote',
      'http://127.0.0.1:$port/docs/manifest.json',
    ]);
    expect(code, 2, reason: '$out\n$err');
  });

  group('--remote compara com o doc/ do commit publicado', () {
    late HttpServer server;
    late Uri url;
    String body = '';

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.write(body);
        request.response.close();
      });
      url = Uri.parse('http://127.0.0.1:${server.port}/docs/manifest.json');
    });

    tearDown(() => server.close(force: true));

    Map<String, Object> manifestAt(String commit) =>
        buildManifest(Directory('${repo.path}/doc'), commit: commit);

    test('HEAD com doc/ diferente do publicado → 0 (o caso do spec)', () async {
      final published = head;
      body = encodeManifest(manifestAt(published));
      File('${repo.path}/doc/en/reading.md').writeAsStringSync('# Outro\n');
      gitCommitAll(repo, 'muda doc');
      final (code, out, err) = await run([
        '--repo',
        repo.path,
        '--remote',
        url.toString(),
      ]);
      expect(code, 0, reason: '$out\n$err');
    });

    test('hash que não bate com o doc/ do commit publicado → 1', () async {
      final manifest = manifestAt(head);
      final pages = (manifest['pages']! as Map<String, Map<String, String>>);
      body = encodeManifest({
        ...manifest,
        'pages': {
          ...pages,
          'en': {...pages['en']!, 'reading.md': 'adulterado'},
        },
      });
      final (code, out, err) = await run([
        '--repo',
        repo.path,
        '--remote',
        url.toString(),
      ]);
      expect(code, 1, reason: '$out\n$err');
      expect(out, contains('en/reading.md'));
    });

    test('commit publicado desconhecido → 2', () async {
      body = encodeManifest(
        manifestAt('0123456789abcdef0123456789abcdef01234567'),
      );
      final (code, out, err) = await run([
        '--repo',
        repo.path,
        '--remote',
        url.toString(),
      ]);
      expect(code, 2, reason: '$out\n$err');
      expect(out, contains('doc/ do commit publicado indisponível'));
    });

    test('--commit junto de --remote → 64', () async {
      final (code, _, err) = await run([
        '--repo',
        repo.path,
        '--remote',
        url.toString(),
        '--commit',
        'abc',
      ]);
      expect(code, 64);
      expect(err, contains('--commit'));
    });
  });

  test('opção desconhecida: uso e código 64', () async {
    final (code, _, err) = await run(['--nada']);
    expect(code, 64);
    expect(err, contains('--write-manifest'));
  });
}
