import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/shared/thermal.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

void main() {
  /// Um controle já aquecido, de 30 a 37 °C.
  void warmed(
    Future<void> Function(FakeDevice d, FakeClock clock, ThermalControl t)
    body, {
    bool sensor = true,
  }) => inFakeTime((clock) async {
    final d = FakeDevice(nowMs: () => clock.nowMs)..thermalService = sensor;
    final t = ThermalControl(
      Adb(serial: d.serial, start: d.start),
      clock,
      (_) {},
    );
    for (var c = 30; c <= 37; c++) {
      d.cpuC = c.toDouble();
      await t.beforeWarmup();
    }
    await body(d, clock, t);
  });

  test('lê a CPU da seção do HAL, a bateria e o alerta', () {
    const hal =
        'Thermal Status: 1\nCached temperatures:\n'
        '\tTemperature{mValue=99.0, mType=0, mName=AP, mStatus=0}\n'
        'Current temperatures from HAL:\n'
        '\tTemperature{mValue=NaN, mType=0, mName=C, mStatus=0}\n'
        '\tTemperature{mValue=34.5, mType=0, mName=AP, mStatus=0}\n'
        '\tTemperature{mValue=32.3, mType=2, mName=BAT, mStatus=0}\n'
        'Current cooling devices from HAL:\n'
        '\tCoolingDevice{mValue=88, mType=0, mName=x}\n';
    expect(parseThermal(hal, '  temperature: 323\n'), (
      cpuC: 34.5,
      batteryC: 32.3,
      status: 1,
    ));
    expect(parseThermal("Can't find service: thermalservice", ''), (
      cpuC: null,
      batteryC: null,
      status: null,
    ));
  });

  test('a referência é a mediana das 3 últimas: 36 °C, mais ou menos 2', () {
    for (final (c, gate, seconds) in [
      (38.0, Gate.open, 10),
      (34.0, Gate.open, 10),
      (38.1, Gate.reheat, 310),
      (33.9, Gate.reheat, 310),
    ]) {
      warmed((d, clock, t) async {
        d.cpuC = c;
        final from = clock.nowMs;
        expect(await t.beforePair(), gate, reason: '$c');
        expect((clock.nowMs - from) / 1000, seconds, reason: '$c');
      });
    }
  });

  test('segunda do par: espera até 1 °C da primeira, por até 2 min', () {
    for (final (coolsAt, want) in [(90, true), (150, false)]) {
      warmed((d, clock, t) async {
        final first = t.last;
        d.cpuC = first.cpuC! + 1.1;
        clock.delay(Duration(seconds: coolsAt)).then((_) {
          d.cpuC = first.cpuC! + 1;
        }).ignore();
        expect(await t.beforeSecond(first), want);
      });
    }
  });

  test('alerta térmico do Android segura', () {
    warmed((d, clock, t) async {
      d
        ..cpuC = 36
        ..thermalStatus = 2;
      expect(await t.beforePair(), Gate.reheat);
      d.thermalStatus = 1;
      expect(await t.beforePair(), Gate.open);
    });
  });

  test('sem thermalservice, vale a bateria, com o mesmo repouso', () {
    warmed(sensor: false, (d, clock, t) async {
      expect(t.limited, isTrue);
      final from = clock.nowMs;
      expect(await t.beforePair(), Gate.open);
      expect(clock.nowMs - from, 10000);
      d.batteryC += 3;
      expect(await t.beforePair(), Gate.reheat);
    });
    warmed((d, clock, t) async => expect(t.limited, isFalse));
  });

  test('tela bloqueada não gasta o prazo do portão', () {
    warmed((d, clock, t) async {
      d
        ..cpuC = 50
        ..lockedUntil = clock.nowMs + 8 * 60000;
      clock.delay(const Duration(minutes: 9)).then((_) => d.cpuC = 36).ignore();
      expect(await t.beforePair(), Gate.open);
    });
  });
}
