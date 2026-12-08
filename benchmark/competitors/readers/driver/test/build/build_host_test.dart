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

      final r = await buildHost(
        'demo',
        run: fake,
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
      );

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
        containsAll(['--release', '--split-per-abi', 'android-arm']),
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
        final apk = File(p.join(host, apkPathFor('android-arm')))
          ..createSync(recursive: true);
        apk.writeAsBytesSync([1, 2, 3]);
      }
      return ok('{"frameworkVersion":"3.50.1"}');
    }

    File(p.join(out, 'demo.log')).createSync(recursive: true); // log velho
    final r = await buildHost(
      'demo',
      run: fake,
      outDir: out,
      hostPath: host,
      targetPlatform: 'android-arm',
    );
    expect(r.ok, isTrue);
    expect(r.apk, apkPathFor('android-arm'));
    expect(r.apkSha256, hasLength(64));
    expect(File(p.join(out, 'demo.log')).existsSync(), isFalse);
    final json =
        jsonDecode(File(p.join(out, 'demo.json')).readAsStringSync()) as Map;
    expect(json['ok'], isTrue);
    expect(json['apkSha256'], r.apkSha256);
  });

  group('nativeDependencies', () {
    const readium = 'org.readium.kotlin-toolkit';
    final gradleOut = File(
      'test/fixtures/gradle/dependencies/flutter_readium_release_runtime.txt',
    ).readAsStringSync();

    Future<ProcessResult> Function(
      String,
      List<String>, {
      String? workingDirectory,
    })
    fake(List<List<String>> calls, {int gradleExit = 0}) =>
        (exe, args, {workingDirectory}) async {
          calls.add([exe, ...args]);
          if (exe.endsWith('gradlew')) {
            expect(workingDirectory, p.join(host, 'android'));
            return ProcessResult(
              1,
              gradleExit,
              gradleExit == 0 ? gradleOut : '',
              'erro',
            );
          }
          if (args.first == 'build') {
            File(p.join(host, apkPathFor('android-arm')))
              ..createSync(recursive: true)
              ..writeAsBytesSync([1, 2, 3]);
          }
          return ok('{"frameworkVersion":"3.50.1"}');
        };

    Map<String, Object?> json() =>
        (jsonDecode(File(p.join(out, 'demo.json')).readAsStringSync()) as Map)
            .cast<String, Object?>();

    test('sucesso: resolve pelo Gradle e grava no JSON', () async {
      final calls = <List<String>>[];
      final r = await buildHost(
        'demo',
        run: fake(calls),
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
        nativeDependencies: const [readium],
      );
      expect(r.ok, isTrue);
      expect(r.nativeDependencies, {readium: '3.4.0'});
      expect(json()['nativeDependencies'], {readium: '3.4.0'});
      expect(calls.last, [
        p.join(host, 'android', 'gradlew'),
        ':app:dependencies',
        '--configuration',
        'releaseRuntimeClasspath',
        '-q',
      ]);
    });

    test('Gradle falha: grupos nulos, build continua ok', () async {
      final r = await buildHost(
        'demo',
        run: fake([], gradleExit: 1),
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
        nativeDependencies: const [readium],
      );
      expect(r.ok, isTrue);
      expect(json()['nativeDependencies'], {readium: null});
    });

    test(
      'sem grupos declarados: Gradle não roda e o campo não aparece',
      () async {
        final calls = <List<String>>[];
        await buildHost(
          'demo',
          run: fake(calls),
          outDir: out,
          hostPath: host,
          targetPlatform: 'android-arm',
        );
        expect(calls.where((c) => c.first.endsWith('gradlew')), isEmpty);
        expect(json().containsKey('nativeDependencies'), isFalse);
      },
    );

    test('build falho: Gradle não roda', () async {
      final calls = <List<String>>[];
      Future<ProcessResult> falha(
        String exe,
        List<String> args, {
        String? workingDirectory,
      }) async {
        calls.add([exe, ...args]);
        if (args.first == 'build') {
          return ProcessResult(1, 1, '', 'FAILURE: Build failed\n');
        }
        return ok();
      }

      final r = await buildHost(
        'demo',
        run: falha,
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
        nativeDependencies: const [readium],
      );
      expect(r.ok, isFalse);
      expect(calls.where((c) => c.first.endsWith('gradlew')), isEmpty);
    });
  });

  test('android-arm64: flags e APK do split arm64 e JSON com a ABI', () async {
    final calls = <List<String>>[];
    Future<ProcessResult> fake(
      String exe,
      List<String> args, {
      String? workingDirectory,
    }) async {
      calls.add([exe, ...args]);
      if (args.first == 'build') {
        File(p.join(host, apkPathFor('android-arm64')))
          ..createSync(recursive: true)
          ..writeAsBytesSync([1]);
      }
      return ok();
    }

    final r = await buildHost(
      'demo',
      run: fake,
      outDir: out,
      hostPath: host,
      targetPlatform: 'android-arm64',
    );
    expect(r.ok, isTrue);
    expect(calls.last, containsAll(['--target-platform', 'android-arm64']));
    expect(r.apk, endsWith('app-arm64-v8a-release.apk'));
    final json =
        jsonDecode(File(p.join(out, 'demo.json')).readAsStringSync()) as Map;
    expect(json['targetPlatform'], 'android-arm64');
    expect(json['abi'], 'arm64-v8a');
  });

  test('android-arm: split armeabi-v7a', () {
    expect(
      apkPathFor('android-arm'),
      'build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk',
    );
    expect(() => apkPathFor('ios'), throwsFormatException);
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

    final r = await buildHost(
      'demo',
      run: fake,
      outDir: out,
      hostPath: host,
      targetPlatform: 'android-arm',
    );
    expect(r.ok, isFalse);
    expect(r.reason, startsWith('build: exit 1'));
  });

  group('build-notes.json', () {
    Future<ProcessResult> fake(
      String exe,
      List<String> args, {
      String? workingDirectory,
    }) async {
      if (args.first == 'build') {
        File(p.join(host, apkPathFor('android-arm')))
          ..createSync(recursive: true)
          ..writeAsBytesSync([1]);
      }
      return ok('{"frameworkVersion":"3.50.1","dartSdkVersion":"3.14.0"}');
    }

    test('notas do host entram no JSON sem sobrescrever o resultado', () async {
      File(p.join(host, 'build-notes.json')).writeAsStringSync(
        jsonEncode({
          'outOfTheBox': {'ok': false, 'error': 'x'},
          'constraints': {'html': '<0.15.6', 'reason': 'y'},
          'ok': false,
        }),
      );
      await buildHost(
        'demo',
        run: fake,
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
      );
      final j = jsonDecode(
        File(p.join(out, 'demo.json')).readAsStringSync(),
      ) as Map<String, Object?>;
      expect((j['outOfTheBox'] as Map)['ok'], isFalse);
      expect((j['constraints'] as Map)['html'], '<0.15.6');
      expect(j['ok'], isTrue);
    });

    test('sem notas o JSON não ganha chaves extras', () async {
      await buildHost(
        'demo',
        run: fake,
        outDir: out,
        hostPath: host,
        targetPlatform: 'android-arm',
      );
      final j = jsonDecode(
        File(p.join(out, 'demo.json')).readAsStringSync(),
      ) as Map<String, Object?>;
      expect(j.containsKey('outOfTheBox'), isFalse);
      expect(j.containsKey('constraints'), isFalse);
    });
  });
}
