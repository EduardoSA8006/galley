import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley_bench_readers/src/commands/command_failure.dart';
import 'package:galley_bench_readers/src/commands/install_command.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

void main() {
  late Directory tmp;
  late String builds;
  late String hosts;
  late String books;
  late Map<String, String> bookSha;

  String sha(List<int> bytes) => sha256.convert(bytes).toString();

  /// APKs e `<host>.json` de fixture para a ABI [abi] (o aparelho é 32 bits:
  /// `armeabi-v7a`).
  void writeHosts(
    String abi, {
    String? platform = 'android-arm',
    String? jsonAbi,
  }) {
    for (final id in [
      'baseline',
      'galley',
      'flutter_epub_viewer',
      'flutter_readium',
      'epub_view',
      'cosmos_epub',
    ]) {
      final rel = 'build/app/outputs/flutter-apk/app-$abi-release.apk';
      final bytes = utf8.encode('apk $id $abi');
      File(p.join(hosts, id, rel))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      File(p.join(builds, '$id.json')).writeAsStringSync(
        jsonEncode({
          'host': id,
          'targetPlatform': ?platform,
          if (platform != null) 'abi': jsonAbi ?? abi,
          'ok': true,
          'apk': rel,
          'apkSha256': sha(bytes),
        }),
      );
    }
  }

  /// `campaign.yaml` real com `cosmos_epub` desabilitado.
  CampaignConfig config() {
    final yaml = File(campaignYamlPath()).readAsStringSync().replaceFirst(
      'persistsPosition: true\n    enabled: true',
      'persistsPosition: true\n    enabled: false\n'
          '    disabledReason: teste',
    );
    final cfg = CampaignConfig.parse(yaml);
    expect(cfg.readers.firstWhere((r) => r.id == 'cosmos_epub').enabled, false);
    return cfg;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('install_test');
    builds = p.join(tmp.path, 'builds');
    hosts = p.join(tmp.path, 'hosts');
    books = p.join(tmp.path, '.books');
    Directory(builds).createSync();
    Directory(books).createSync();
    bookSha = {};
    for (final id in ['small', 'large', 'ja', 'ar']) {
      final bytes = utf8.encode('epub $id');
      File(p.join(books, '$id.epub')).writeAsBytesSync(bytes);
      bookSha[id] = sha(bytes);
    }
    writeHosts('armeabi-v7a');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  FakeDevice device() => FakeDevice()
    ..shellReplies['getprop ro.product.cpu.abilist'] = 'armeabi-v7a,armeabi\n'
    ..shellReplies['test -d'] = 'ok\n'
    ..shellReplies['sha256sum'] = (String cmd) {
      final id = p.basenameWithoutExtension(cmd.split(' ').last);
      return '${bookSha[id]}  ${cmd.split(' ').last}\n';
    }
    ..shellFallback = '';

  Future<void> install(
    FakeDevice d, {
    Map<String, String> recorded = const {},
  }) => installHosts(
    d: d,
    cfg: config(),
    buildsDir: builds,
    hostsDir: hosts,
    booksDir: books,
    bookSha256: bookSha,
    recordedApkSha256: recorded,
    clock: FakeClock(),
  );

  test('para cada pacote, start em blank vem antes do mkdir e do push', () async {
    final d = device();
    await install(d);
    for (final id in [
      'baseline',
      'galley',
      'flutter_epub_viewer',
      'flutter_readium',
      'epub_view',
    ]) {
      final pkg = '$hostPackagePrefix.$id';
      final start = d.log.indexOf(
        'am start -W -n $pkg/.MainActivity --es mode blank --ez autoOpen false',
      );
      final stop = d.log.indexOf('am force-stop $pkg');
      final mkdir = d.log.indexOf(
        'mkdir -p /sdcard/Android/data/$pkg/files/books',
      );
      final push = d.log.indexOf(
        'push ${p.join(books, 'small.epub')} '
        '/sdcard/Android/data/$pkg/files/books/small.epub',
      );
      expect(start, greaterThanOrEqualTo(0), reason: id);
      expect(start, lessThan(stop), reason: id);
      expect(stop, lessThan(mkdir), reason: id);
      expect(mkdir, lessThan(push), reason: id);
      expect(
        d.log,
        contains('sha256sum /sdcard/Android/data/$pkg/files/books/ar.epub'),
      );
    }
    // Todos os installs antes do primeiro livro.
    final lastInstall = d.log.lastIndexWhere((c) => c.startsWith('install'));
    final firstStart = d.log.indexWhere((c) => c.startsWith('am start'));
    expect(lastInstall, lessThan(firstStart));
  });

  test('leitor enabled: false não é instalado', () async {
    final d = device();
    await install(d);
    expect(d.log.where((c) => c.contains('cosmos_epub')), isEmpty);
    expect(d.log.where((c) => c.startsWith('install')), hasLength(5));
  });

  test(
    'apkSha256 gravado e APK diferente → recusa antes de qualquer install',
    () async {
      final d = device();
      await expectLater(
        install(d, recorded: {'flutter_readium': 'outro-sha'}),
        throwsA(isA<CommandFailure>()),
      );
      expect(d.log, isEmpty);
    },
  );

  test(
    'APK arm64 num aparelho 32 bits → recusa antes de qualquer install',
    () async {
      writeHosts('arm64-v8a', jsonAbi: 'armeabi-v7a');
      final d = device();
      await expectLater(
        install(d),
        throwsA(
          isA<CommandFailure>().having(
            (e) => e.message,
            'message',
            contains('arm64-v8a'),
          ),
        ),
      );
      expect(d.log.where((c) => c.startsWith('install')), isEmpty);
    },
  );

  test(
    'builds sem targetPlatform/abi ou de outra plataforma → recusa',
    () async {
      for (final (platform, abi) in [
        (null, 'armeabi-v7a'),
        ('android-arm64', 'arm64-v8a'),
      ]) {
        writeHosts(abi, platform: platform);
        final d = device();
        await expectLater(
          install(d),
          throwsA(
            isA<CommandFailure>().having(
              (e) => e.message,
              'message',
              contains('recompile'),
            ),
          ),
        );
        expect(d.log.where((c) => c.startsWith('install')), isEmpty);
      }
    },
  );

  test('toolchain.json de outra plataforma → recusa', () async {
    File(p.join(builds, 'toolchain.json')).writeAsStringSync(
      jsonEncode({'targetPlatform': 'android-arm64', 'abi': 'arm64-v8a'}),
    );
    final d = device();
    await expectLater(install(d), throwsA(isA<CommandFailure>()));
    expect(d.log.where((c) => c.startsWith('install')), isEmpty);
  });

  test('sha256 do livro no aparelho diferente → falha', () async {
    final d = device()..shellReplies['sha256sum'] = 'deadbeef  x\n';
    await expectLater(install(d), throwsA(isA<CommandFailure>()));
  });

  test('uninstallAll remove só os hosts', () async {
    final d = FakeDevice()
      ..shellReplies['pm list packages'] =
          'package:$hostPackagePrefix.galley\n'
          'package:$hostPackagePrefix.baseline\n';
    final removed = await uninstallAll(d);
    expect(removed, hasLength(2));
    expect(d.log.last, 'uninstall $hostPackagePrefix.baseline');
  });
}
