import 'dart:convert';
import 'dart:io';

import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/shared/checkup.dart';
import 'package:galley_device_meter/src/shared/device_info.dart';
import 'package:galley_device_meter/src/shared/lock_state.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

void main() {
  test('PC: diz o que falta e como instalar', () async {
    Future<ProcessResult> missing(
      String exe,
      List<String> args, {
      String? workingDirectory,
    }) => throw ProcessException(exe, args);
    final all = await checkPc(missing, needsFlutter: true);
    expect(all.map((p) => p.title), [contains('`adb`'), contains('Flutter')]);
    expect(all.first.fix, contains('apt install'));
    expect(await checkPc(missing, needsFlutter: false), hasLength(1));
  });

  group('escolha do aparelho', () {
    Future<String> pick(String lines, [String? wanted]) => pickDevice(
      wanted: wanted,
      run: (_, _, {workingDirectory}) async =>
          ProcessResult(0, 0, 'List of devices attached\n$lines\n', ''),
    );
    Matcher refused(String text) =>
        throwsA(isA<NotReady>().having((e) => '$e', 'texto', contains(text)));
    const one = 'APARELHO-FALSO-1 device usb:1-1 model:SM_A135M';
    const two =
        '$one\n'
        'emulator-5554 device product:sdk model:sdk_phone';

    test('nenhum, não autorizado e um só', () async {
      await expectLater(() => pick(''), refused('Depuração USB'));
      await expectLater(
        () => pick('APARELHO-FALSO-1 unauthorized usb:1-1'),
        refused('Permitir depuração USB?'),
      );
      await expectLater(
        () => pick('APARELHO-FALSO-1 no permissions (udev); see [http://x]'),
        refused('android-udev'),
      );
      expect(await pick(one), 'APARELHO-FALSO-1');
    });

    test('com dois, lista e exige o número, sem mostrar o serial', () async {
      await expectLater(
        () => pick(two),
        throwsA(
          isA<NotReady>().having(
            (e) => '$e',
            'texto',
            allOf(
              contains('1. SM A135M\n  2. sdk phone'),
              isNot(contains('APARELHO-FALSO')),
            ),
          ),
        ),
      );
      expect(await pick(two, '1'), 'APARELHO-FALSO-1');
      for (final wrong in ['0', '3', 'x']) {
        await expectLater(() => pick(two, wrong), refused('Não existe'));
      }
    });
  });

  test('celular: um problema por caso, com o que fazer', () {
    for (final (change, title, blocking) in [
      ((FakeDevice d) {}, null, false),
      ((FakeDevice d) => d.props['ro.kernel.qemu'] = '1', 'emulador', true),
      (
        (FakeDevice d) => d.props['ro.build.version.sdk'] = '23',
        'antigo',
        true,
      ),
      ((FakeDevice d) => d.props['ro.product.cpu.abi'] = 'x86', 'proc', true),
      ((FakeDevice d) => d.locked = true, 'bloqueada', true),
      ((FakeDevice d) => d.batteryLevel = 29, '29%', true),
      ((FakeDevice d) => d.freeKb = 499999, '500 MB', true),
      (
        (FakeDevice d) => d.settings['global/low_power'] = '1',
        'economia',
        false,
      ),
    ]) {
      final problems = inFakeTime((clock) async {
        final d = FakeDevice(nowMs: () => clock.nowMs);
        change(d);
        final adb = Adb(serial: d.serial, start: d.start);
        return checkPhone(adb, await readDeviceInfo(adb));
      });
      if (title == null) {
        expect(problems, isEmpty);
      } else {
        expect(problems.single.title, contains(title));
        expect(problems.single.blocking, blocking, reason: title);
        expect(problems.single.fix, isNotEmpty);
      }
    }
  });

  test('a descrição do aparelho não tem serial nem o pede', () {
    inFakeTime((clock) async {
      final d = FakeDevice(nowMs: () => clock.nowMs);
      final info = await readDeviceInfo(Adb(serial: d.serial, start: d.start));
      expect(deviceJson(info), {
        'manufacturer': 'samsung',
        'model': 'SM-A135M',
        'android': '14',
        'sdk': 34,
        'abi': 'arm64-v8a',
      });
      expect(jsonEncode([deviceJson(info), d.log]), isNot(contains('serial')));
    });
  });

  group('tela bloqueada', () {
    const ok =
        'deviceLocked=0 (current)\nisKeyguardShowing=false\n'
        'mWakefulness=Awake\n';
    test('cada sinal basta; o usuário atual é o que vale', () {
      expect(parseLocked(ok), isFalse);
      expect(parseLocked('$ok deviceLocked=1 Pasta Segura'), isFalse);
      expect(parseLocked(ok.replaceFirst('=0', '=1')), isTrue);
      expect(parseLocked(ok.replaceFirst('=false', '=true')), isTrue);
      expect(parseLocked(ok.replaceFirst('Awake', 'Dozing')), isTrue);
      expect(parseLocked(''), isFalse);
      expect(parseLocked('mWakefulnessChanging=false'), isFalse);
    });

    test('espera desbloquear; em 10 min, para', () {
      for (final (minutes, stops) in [(3, false), (11, true)]) {
        inFakeTime((clock) async {
          final d = FakeDevice(nowMs: () => clock.nowMs)
            ..lockedUntil = minutes * 60000;
          final said = <String>[];
          final wait = waitUnlocked(
            Adb(serial: d.serial, start: d.start),
            clock,
            said.add,
          );
          if (stops) {
            await expectLater(wait, throwsA(isA<SessionStopped>()));
          } else {
            expect(await wait, minutes * 60000);
          }
          expect(said.first, contains('Desbloqueie'));
        });
      }
    });
  });
}
