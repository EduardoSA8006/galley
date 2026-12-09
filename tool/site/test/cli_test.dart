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
    final code = await runSite(args, out: out, err: err);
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
}
