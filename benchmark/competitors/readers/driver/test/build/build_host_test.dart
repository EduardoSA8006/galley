import 'dart:convert';
import 'dart:io';

import 'package:galley_bench_readers/src/build/build_host.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String host;
  late String out;
  late String builds;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('build_host_test');
    host = p.join(tmp.path, 'hosts', 'demo');
    out = p.join(tmp.path, 'out');
    builds = buildsDir();
    // Host de fixture com os arquivos Android da configuração única.
    final android = p.join(host, 'android');
    Directory(p.join(android, 'app', 'src', 'main', 'kotlin'))
        .createSync(recursive: true);
    Directory(p.join(android, 'gradle', 'wrapper')).createSync(recursive: true);
    const fx = 'test/fixtures/gradle/unified';
    File('$fx/settings.gradle.kts')
        .copySync(p.join(android, 'settings.gradle.kts'));
    File('$fx/gradle-wrapper.properties').copySync(
      p.join(android, 'gradle', 'wrapper', 'gradle-wrapper.properties'),
    );
    File('$fx/app.build.gradle.kts')
        .copySync(p.join(android, 'app', 'build.gradle.kts'));
    File('$fx/MainActivity.kt').copySync(
      p.join(android, 'app', 'src', 'main', 'kotlin', 'MainActivity.kt'),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  ProcessResult ok([String stdout = '']) => ProcessResult(1, 0, stdout, '');

  test(
    'falha do gen_snapshot com linearscan.cc: reason dart-aot-64917 e .log',
    () async {
      final calls = <List<String>>[];
      Future<ProcessResult> fake(
        String exe,
        List<String> args, {
        String? workingDirectory,
      }) async {
        calls.add([exe, ...args]);
        expect(workingDirectory, host);
        if (args.first == 'build') {
          return ProcessResult(
            1,
            255,
            'Compiling...\n',
            'Unhandled exception:\nUNREACHABLE linearscan.cc: 1234\n',
          );
        }
        if (args.first == '--version') {
          return ok('{"frameworkVersion":"3.50.1","dartSdkVersion":"3.14.0"}');
        }
        return ok();
      }

      final before = Directory(builds).existsSync()
          ? Directory(builds).listSync().map((e) => e.path).toList()
          : <String>[];

      final r = await buildHost('demo', run: fake, outDir: out, hostPath: host);

      expect(r.ok, isFalse);
      expect(r.reason, 'dart-aot-64917');
      expect(r.config, 'unified');
      expect(calls.map((c) => c.skip(1).take(2).join(' ')), [
        '--version --machine',
        'pub get',
        'build apk',
      ]);
      expect(
        calls.last,
        containsAll(['--release', '--split-per-abi', 'android-arm64']),
      );

      final json =
          jsonDecode(File(p.join(out, 'demo.json')).readAsStringSync()) as Map;
      expect(json['host'], 'demo');
      expect(json['ok'], isFalse);
      expect(json['reason'], 'dart-aot-64917');
      expect(json['flutter'], '3.50.1');
      expect(json['dart'], '3.14.0');
      expect(json['config'], 'unified');
      expect((json['toolchain'] as Map)['agp'], '9.1.1');
      expect(json['apk'], isNull);
      expect(json.containsKey('durationS'), isTrue);

      final log = File(p.join(out, 'demo.log'));
      expect(log.existsSync(), isTrue);
      expect(log.readAsStringSync(), contains('linearscan.cc'));

      // O builds/ versionado fica intocado.
      final after = Directory(builds).existsSync()
          ? Directory(builds).listSync().map((e) => e.path).toList()
          : <String>[];
      expect(after, before);
    },
  );

  test('sucesso grava apk e sha256 e não deixa .log', () async {
    Future<ProcessResult> fake(
      String exe,
      List<String> args, {
      String? workingDirectory,
    }) async {
      if (args.first == 'build') {
        final apk = File(p.join(host, arm64ApkPath))
          ..createSync(recursive: true);
        apk.writeAsBytesSync([1, 2, 3]);
      }
      return ok('{"frameworkVersion":"3.50.1"}');
    }

    File(p.join(out, 'demo.log')).createSync(recursive: true); // log velho
    final r = await buildHost('demo', run: fake, outDir: out, hostPath: host);
    expect(r.ok, isTrue);
    expect(r.apk, arm64ApkPath);
    expect(r.apkSha256, hasLength(64));
    expect(File(p.join(out, 'demo.log')).existsSync(), isFalse);
    final json =
        jsonDecode(File(p.join(out, 'demo.json')).readAsStringSync()) as Map;
    expect(json['ok'], isTrue);
    expect(json['apkSha256'], r.apkSha256);
  });

  test('falha comum de build ganha reason build:', () async {
    Future<ProcessResult> fake(
      String exe,
      List<String> args, {
      String? workingDirectory,
    }) async {
      if (args.first == 'build') {
        return ProcessResult(1, 1, '', 'FAILURE: Build failed\n');
      }
      return ok();
    }

    final r = await buildHost('demo', run: fake, outDir: out, hostPath: host);
    expect(r.ok, isFalse);
    expect(r.reason, startsWith('build: exit 1'));
  });
}
