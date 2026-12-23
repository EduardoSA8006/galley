import 'dart:io';

import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/core/app_id.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

const _a = '$appOrg.a';

void main() {
  late Directory tmp;
  late File apk;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('medidor-adb');
    apk = File('${tmp.path}/x.apk')..writeAsStringSync('a 0.2.4');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Roda [body] contra um aparelho falso.
  T onDevice<T>(Future<T> Function(FakeDevice d, Adb adb) body) =>
      inFakeTime((clock) {
        final d = FakeDevice(nowMs: () => clock.nowMs);
        return body(d, Adb(serial: d.serial, start: d.start));
      });

  Future<void> install(Adb adb, File apk, {void Function()? onWaiting}) =>
      adb.install(
        apk,
        pkg: _a,
        warnAfter: const Duration(seconds: 15),
        giveUpAfter: const Duration(minutes: 3),
        onWaiting: onWaiting ?? () {},
      );

  test('leitura fora da lista é recusada e não chega ao aparelho', () {
    onDevice((d, adb) async {
      for (final command in [
        'settings put global zen_mode 1',
        'settings delete global zen_mode',
        'svc power stayon true',
        'setprop debug.x 1',
        'cmd notification set_dnd on',
        'pm clear $_a',
        'settings get secure android_id',
        'settings get global low_power; rm -rf /',
        'settings get global low_power\nreboot',
        r'pidof $(reboot)',
        'pm list packages',
        'getprop',
        'getprop ro.serialno',
        'pidof com.outro',
        'dumpsys account',
        'input keyevent 26',
        'cat /sdcard/Android/data/$_a/files/../x.json',
      ]) {
        expect(
          () => adb.read(command),
          throwsA(isA<ForbiddenCommand>()),
          reason: command,
        );
      }
      expect(d.log, isEmpty);
      // Controle: o permitido passa.
      expect(await adb.read('settings get global low_power'), '0\n');
      expect(d.log, ['settings get global low_power']);
    });
  });

  test('só mexe em app do medidor', () {
    onDevice((d, adb) async {
      for (final pkg in ['online.eduardoalves.outro', '$_a;reboot', appOrg]) {
        for (final call in [
          () => adb.uninstall(pkg),
          () => adb.clearData(pkg),
          () => adb.forceStop(pkg),
          () => adb.startApp(pkg, mode: 'hold'),
          () => adb.install(
            apk,
            pkg: pkg,
            warnAfter: Duration.zero,
            giveUpAfter: Duration.zero,
            onWaiting: () {},
          ),
        ]) {
          await expectLater(call, throwsA(isA<ForbiddenCommand>()));
        }
      }
      await expectLater(
        () => adb.startApp(_a, mode: 'run', run: 'x; reboot'),
        throwsA(isA<ForbiddenCommand>()),
      );
      expect(d.log, isEmpty);
      await install(adb, apk);
      await adb.startApp(_a, mode: 'hold');
      expect(await adb.pidOf(_a), isNotNull);
      await adb.uninstall(_a);
      expect(await adb.ownPackages(), isEmpty);
    });
  });

  test('o código-fonte não tem comando que mude ajuste do celular', () {
    final banned = RegExp(
      r'settings (?:put|delete)|\bsetprop\b|\bsvc\b|\bcmd [a-z]+ set|'
      r'\binput (?:keyevent|tap|swipe)|verifier_|kill-server|\breboot\b',
    );
    expect(banned.hasMatch("adb.shell('settings put global x 1')"), isTrue);
    final sources = [
      for (final dir in ['lib', 'bin'])
        if (Directory(dir).existsSync())
          ...Directory(dir).listSync(recursive: true).whereType<File>(),
    ];
    expect(sources, isNotEmpty);
    for (final f in sources) {
      expect(banned.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });

  group('instalação', () {
    test('confere o APK instalado', () {
      onDevice((d, adb) async {
        await install(adb, apk);
        expect(await adb.isInstalled(_a, d.packages[_a]!), isTrue);
        expect(await adb.isInstalled(_a, '0' * 64), isFalse);
        expect(await adb.isInstalled('$appOrg.b', '0' * 64), isFalse);
      });
    });

    test('o motivo do Android vira código', () {
      onDevice((d, adb) async {
        d.failNext(FakeFault.installRestricted);
        await expectLater(
          () => install(adb, apk),
          throwsA(
            isA<InstallFailure>().having(
              (e) => e.code,
              'code',
              'INSTALL_FAILED_USER_RESTRICTED',
            ),
          ),
        );
      });
    });

    test('aviso na tela: avisa uma vez aos 15 s e aceita a resposta', () {
      inFakeTime((clock) async {
        final d = FakeDevice(nowMs: () => clock.nowMs)
          ..acceptAfter = const Duration(minutes: 1)
          ..failNext(FakeFault.installWaitsForUser);
        final warned = <int>[];
        await install(
          Adb(serial: d.serial, start: d.start),
          apk,
          onWaiting: () => warned.add(clock.nowMs),
        );
        expect(warned, [15000]);
        expect(clock.nowMs, 60000);
        expect(d.packages, contains(_a));
      });
    });

    test('sem resposta, desiste aos 3 min e encerra o adb', () {
      inFakeTime((clock) async {
        final d = FakeDevice(nowMs: () => clock.nowMs)
          ..failNext(FakeFault.installWaitsForUser);
        var killed = 0;
        final adb = Adb(
          serial: d.serial,
          start: (exe, args) async {
            final p = await d.start(exe, args);
            return (
              result: p.result,
              kill: () {
                killed++;
                p.kill();
              },
            );
          },
        );
        await expectLater(
          () => install(adb, apk),
          throwsA(isA<InstallNotAnswered>()),
        );
        expect((clock.nowMs, killed), (180000, 1));
      });
    });
  });

  test('cabo solto, sem autorização e comando travado viram DeviceGone', () {
    for (final (code, out, err) in [
      (1, '', "adb: device 'APARELHO-FALSO-1' not found"),
      (1, '', 'error: device offline'),
      (1, '', 'adb: device unauthorized.\nThis adb server…'),
      (1, '', 'error: closed'),
      (255, '', ''),
      (null, '', ''),
    ]) {
      inFakeTime((clock) async {
        final adb = Adb(
          serial: 'APARELHO-FALSO-1',
          start: (_, _) async => (
            result: code == null
                ? clock
                      .delay(const Duration(hours: 1))
                      .then((_) => ProcessResult(0, 0, '', ''))
                : Future.value(ProcessResult(0, code, out, err)),
            kill: () {},
          ),
        );
        await expectLater(
          () => adb.read('df /data').timeout(const Duration(hours: 2)),
          throwsA(isA<DeviceGone>()),
          reason: err,
        );
      });
    }
    // Controle: falha do comando não é cabo solto.
    expect(
      () => onDevice((d, adb) => adb.uninstall('$appOrg.b')),
      throwsA(isA<AdbFailure>()),
    );
  });

  test('adb que não abre: a falha não mostra o serial', () async {
    Never closed(String exe, List<String> args) =>
        throw ProcessException(exe, args, 'não encontrado', 2);
    final adb = Adb(
      serial: 'APARELHO-FALSO-1',
      start: (exe, args) async => closed(exe, args),
    );
    for (final call in [
      () => adb.read('df /data'),
      () => adb.uninstall(_a),
      () => Adb.devices(
        (exe, args, {workingDirectory}) async => closed(exe, args),
      ),
    ]) {
      await expectLater(
        call,
        throwsA(
          isA<AdbNotOpened>().having(
            (e) => '$e',
            'texto',
            allOf(contains('adb'), isNot(contains('APARELHO'))),
          ),
        ),
      );
    }
  });

  test('app que não existe: o `am start` acusa pela saída de erro', () {
    expect(
      () => onDevice((d, adb) => adb.startApp(_a, mode: 'hold')),
      throwsA(isA<AdbFailure>()),
    );
  });

  test('depois do abort nada mais chega ao aparelho', () {
    onDevice((d, adb) async {
      adb.abort();
      await expectLater(() => adb.read('df /data'), throwsA(isA<AdbAborted>()));
      expect(d.log, isEmpty);
    });
  });

  test('lista os aparelhos em qualquer estado', () async {
    final found = await Adb.devices(
      (_, _, {workingDirectory}) async => ProcessResult(
        0,
        0,
        'List of devices attached\n'
            'APARELHO-FALSO-1       device usb:1-1 product:x model:SM_A135M\n'
            'APARELHO-FALSO-2       unauthorized usb:1-2\n\n',
        '',
      ),
    );
    expect(found, [
      (serial: 'APARELHO-FALSO-1', state: 'device', model: 'SM A135M'),
      (serial: secondSerial, state: 'unauthorized', model: null),
    ]);
  });
}
