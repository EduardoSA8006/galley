import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:galley_bench_readers/src/commands/calibrate_command.dart';
import 'package:galley_bench_readers/src/commands/chars_command.dart';
import 'package:galley_bench_readers/src/commands/command_failure.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../books/epub_fixture.dart';
import '../support/campaign_fixture.dart';

/// Roda [cmd] com [args] e devolve (código, stdout).
Future<(int?, String)> _run(Command<int> cmd, List<String> args) async {
  final out = StringBuffer();
  final code = await IOOverrides.runZoned(
    () => (CommandRunner<int>('t', 't')..addCommand(cmd)).run(args),
    stdout: () => _Sink(out),
  );
  return (code, out.toString());
}

final class _Sink implements Stdout {
  _Sink(this.buf);
  final StringBuffer buf;
  @override
  void writeln([Object? o = '']) => buf.writeln(o);
  @override
  void write(Object? o) => buf.write(o);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  group('chars', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('chars_cmd');
      Directory(p.join(root.path, '.books')).createSync();
      File(p.join(root.path, '.books', 'small.epub')).writeAsBytesSync(
        buildEpub(coverBody: '<p>Era uma vez um gato. Fim.</p>'),
      );
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('conta o trecho no capítulo pedido', () async {
      final (code, out) = await _run(CharsCommand(root: root), [
        'chars',
        '--book',
        'small',
        '--href',
        'cover.xhtml',
        '--from',
        'Era uma',
        '--to',
        'um gato.',
      ]);
      expect(code, 0);
      expect(out, contains('16 caracteres'));
    });

    test('trecho ambíguo ou livro ausente → CommandFailure', () async {
      expect(
        () => _run(CharsCommand(root: root), [
          'chars',
          '--book',
          'small',
          '--href',
          'cover.xhtml',
          '--from',
          'um',
          '--to',
          'Fim.',
        ]),
        throwsA(isA<CommandFailure>()),
      );
      expect(
        () => _run(CharsCommand(root: root), [
          'chars',
          '--book',
          'large',
          '--from',
          'a',
          '--to',
          'b',
        ]),
        throwsA(isA<CommandFailure>()),
      );
    });
  });

  group('calibrate', () {
    late TestCampaign c;
    tearDown(() => c.dispose());

    /// Campanha de teste com o necessário para o `calibrate`: o
    /// `campaign.yaml`, o livro e o manifesto, e o build do host `a`.
    void prepare({required bool installed}) {
      c = TestCampaign([reader('a')]);
      final root = c.root.path;
      File(p.join(root, 'campaign.yaml')).writeAsStringSync(c.yaml);
      Directory(p.join(root, '.books')).createSync();
      File(p.join(root, '.books', 'small.epub'))
          .writeAsBytesSync(buildEpub(coverBody: '<p>x</p>'));
      Directory(p.join(root, 'books')).createSync();
      File(p.join(root, 'books', 'manifest.json')).writeAsStringSync(
        jsonEncode({
          'books': [
            {'id': 'small', 'benchSha256': 'sha-small'},
            {'id': 'large', 'benchSha256': 'sha-large'},
          ],
        }),
      );
      final apk = File(p.join(root, 'hosts', 'a', 'app.apk'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      File(p.join(c.dir, 'builds', 'a.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'host': 'a',
            'ok': true,
            'apk': 'app.apk',
            'apkSha256': sha256.convert(apk.readAsBytesSync()).toString(),
            'targetPlatform': c.cfg.targetPlatform,
            'abi': c.cfg.targetAbi,
          }),
        );
      c.device.shellReplies['pm path '] = installed
          ? 'package:/data/app/a/base.apk\n'
          : '';
    }

    Future<(int?, String)> calibrate() => _run(
      CalibrateCommand(
        root: c.root,
        device: () => c.device,
        clock: c.clock,
        jpeg: (png, jpg) async => File(jpg).writeAsStringSync('jpg'),
      ),
      [
        'calibrate',
        '--campaign',
        'c1',
        '--reader',
        'a',
        '--book',
        'small',
        '--turns',
        '3',
      ],
    );

    test('host ausente: instala o APK do build e grava p1/p4 no estado das '
        'execuções', () async {
      prepare(installed: false);
      final (code, _) = await calibrate();
      expect(code, 0);
      final log = c.device.log;
      final install = log.indexWhere((l) => l.startsWith('install -r '));
      expect(install, greaterThanOrEqualTo(0));
      expect(log[install], endsWith(p.join('hosts', 'a', 'app.apk')));
      // Prelúdio das execuções antes da abertura medida.
      final clear = log.indexOf('pm clear online.eduardoalves.galleybench.a');
      expect(clear, greaterThan(install));
      expect(
        log.where((l) => l.startsWith('sh ') && l.contains('gestures.sh')),
        hasLength(3),
      );
      for (final page in ['p1', 'p4']) {
        expect(
          File(p.join(c.dir, 'screens', 'a-small-$page.jpg')).existsSync(),
          isTrue,
          reason: page,
        );
      }
    });

    test('host instalado: não reinstala', () async {
      prepare(installed: true);
      final (code, _) = await calibrate();
      expect(code, 0);
      expect(c.device.log.where((l) => l.startsWith('install ')), isEmpty);
    });

    test('APK do build diferente do arquivo → recusa', () async {
      prepare(installed: false);
      File(p.join(c.root.path, 'hosts', 'a', 'app.apk')).writeAsBytesSync([9]);
      expect(calibrate, throwsA(isA<CommandFailure>()));
    });
  });
}
