import 'dart:convert';
import 'dart:io';

import 'package:site/site.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('site_cli_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(int, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    // Realçador falso: os testes rodam sem Node (o real tem teste próprio).
    final code = await runSite(
      args,
      out: out,
      err: err,
      highlighter: (blocks) async => [
        for (final b in blocks)
          const HtmlEscape(HtmlEscapeMode.element).convert(b.code),
      ],
    );
    return (code, '$out$err');
  }

  test('--commit e --out são obrigatórios', () async {
    expect((await run(['--out', tmp.path])).$1, 64);
    expect((await run(['--commit', 'abc'])).$1, 64);
    expect((await run(['--commit', 'abc', '--out', tmp.path, '-x'])).$1, 64);
  });

  test('sem doc/ no --repo: 1', () async {
    final (code, text) = await run([
      '--commit',
      'abc',
      '--out',
      '${tmp.path}/out',
      '--repo',
      tmp.path,
    ]);
    expect(code, 1);
    expect(text, contains('doc/'));
  });

  test('gera o site do repositório (padrão ../..)', () async {
    final out = '${tmp.path}/out';
    final (code, _) = await run(['--commit', 'abc', '--out', out]);
    expect(code, 0);
    expect(File('$out/CNAME').readAsStringSync(), '$siteDomain\n');
    expect(File('$out/docs/en/index.html').existsSync(), isTrue);
  });

  group('media', () {
    test('sem --out ou com opção errada: 64', () async {
      expect((await run(['media'])).$1, 64);
      expect((await run(['media', '--out'])).$1, 64);
      expect((await run(['media', '--out', tmp.path, '-x'])).$1, 64);
      expect((await run(['media', '--out', tmp.path, '--commit', 'a'])).$1, 64);
    });

    test('site sem results.json: 0 e "nada a baixar"', () async {
      final site = Directory('${tmp.path}/site')..createSync();
      File('${site.path}/CNAME').writeAsStringSync('$siteDomain\n');
      Directory('${tmp.path}/repo').createSync();
      final (code, text) = await run([
        'media',
        '--out',
        site.path,
        '--repo',
        '${tmp.path}/repo',
      ]);
      expect(code, 0);
      expect(text, contains('nada a baixar'));
      expect(Directory('${site.path}/media').existsSync(), isFalse);
    });

    test('pasta que não é site (sem CNAME): 1 sem escrever', () async {
      final (code, text) = await run(['media', '--out', tmp.path]);
      expect(code, 1);
      expect(text, contains('CNAME'));
      expect(tmp.listSync(), isEmpty);
    });
  });
}
