import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/device/thermal_gate.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

const spec = ThermalSpec(
  cpuDeltaC: 3,
  battDeltaC: 2,
  pollS: 15,
  maxWaitS: 600,
  minRestS: 30,
  minBatteryPct: 80,
);
const base = ThermalBaseline(cpuC: 35, battC: 30);

ThermalReading reading({
  double cpu = 35,
  double batt = 30,
  int status = 0,
  int scaling = 2002000,
  int cpuinfo = 2002000,
}) => ThermalReading(
  cpuC: cpu,
  battC: batt,
  thermalStatus: status,
  scalingMaxFreqKhz: scaling,
  cpuinfoMaxFreqKhz: cpuinfo,
);

void main() {
  group('decide', () {
    test('CPU repouso 35 °C e agora 38,1 → wait', () {
      expect(decide(reading(cpu: 38.1), base, spec).open, isFalse);
    });
    test('CPU 37,9 com bateria +2,5 → wait', () {
      final g = decide(reading(cpu: 37.9, batt: 32.5), base, spec);
      expect(g.open, isFalse);
      expect(g.reason, contains('bateria'));
    });
    test('Thermal Status: 1 → wait', () {
      expect(decide(reading(status: 1), base, spec).open, isFalse);
    });
    test('tudo dentro → open', () {
      expect(decide(reading(cpu: 37.9, batt: 31.9), base, spec).open, isTrue);
    });
  });

  group('decideMidRun', () {
    final start = reading();
    test('fim 4 °C acima do portão, status 0, teto intacto → válida', () {
      final d = decideMidRun(
        start,
        reading(cpu: 35 + 3 + 4),
        restScalingMaxFreqKhz: 2002000,
      );
      expect(d.valid, isTrue);
    });
    test("status 1 no fim → 'temperatura'", () {
      final d = decideMidRun(
        start,
        reading(status: 1),
        restScalingMaxFreqKhz: 2002000,
      );
      expect(d.invalidReason, 'temperatura');
    });
    test("teto 1.690 MHz no fim com repouso 2.002 MHz → 'temperatura'", () {
      final d = decideMidRun(
        start,
        reading(scaling: 1690000),
        restScalingMaxFreqKhz: 2002000,
      );
      expect(d.invalidReason, 'temperatura');
    });
    test('teto 1.690 MHz no fim com repouso também 1.690 (cpuinfo 2.002) '
        '→ válida', () {
      final d = decideMidRun(
        reading(scaling: 1690000),
        reading(scaling: 1690000, cpuinfo: 2002000),
        restScalingMaxFreqKhz: 1690000,
      );
      expect(d.valid, isTrue);
    });
  });

  test('waitForGate: 41 consultas fechadas → false (pausa)', () async {
    final clock = FakeClock();
    final d = FakeDevice(clock: clock);
    for (var i = 0; i < 41; i++) {
      d.thermalReadings.add(reading(cpu: 40));
    }
    final open = await waitForGate(d, base, spec, clock: clock);
    expect(open, isFalse);
    expect(d.thermalReadings, isEmpty);
    expect(clock.nowMs(), 600000);
  });

  test('waitForGate abre na primeira leitura dentro', () async {
    final clock = FakeClock();
    final d = FakeDevice(clock: clock)
      ..thermalReadings.addAll([reading(cpu: 40), reading(cpu: 36)]);
    expect(await waitForGate(d, base, spec, clock: clock), isTrue);
    expect(clock.nowMs(), 15000);
  });

  test('measureBaseline: mediana das leituras de 10 min a cada 15 s', () async {
    final clock = FakeClock();
    final d = FakeDevice(clock: clock);
    for (var i = 0; i < 41; i++) {
      d.thermalReadings.add(reading(cpu: 30.0 + i, batt: 20.0 + i));
    }
    final b = await measureBaseline(d, clock: clock);
    expect(b.cpuC, 50);
    expect(b.battC, 40);
    expect(d.thermalReadings, isEmpty);
  });

  test('parseThermals lê o sensor de CPU do HAL, a bateria e as políticas', () {
    const out = '''
Thermal Status: 0
Cached temperatures:
	Temperature{mValue=41.7, mType=0, mName=AP, mStatus=0}
HAL Ready: true
Current temperatures from HAL:
	Temperature{mValue=34.5, mType=0, mName=AP, mStatus=0}
	Temperature{mValue=32.3, mType=2, mName=BAT, mStatus=0}
	Temperature{mValue=34.2, mType=3, mName=SKIN, mStatus=0}
Current cooling devices from HAL:
batt 323
freq policy0 2002000 2002000
freq policy4 1690000 2002000
''';
    final r = parseThermals(out);
    expect(r.cpuC, 34.5);
    expect(r.battC, closeTo(32.3, 1e-9));
    expect(r.thermalStatus, 0);
    expect(r.scalingMaxFreqKhz, 1690000);
    expect(r.cpuinfoMaxFreqKhz, 2002000);
    expect(r.scalingByPolicy, {'policy0': 2002000, 'policy4': 1690000});
    expect(pickCpuSensor(out), 'AP');
    expect(parseThermals(out, cpuSensor: 'SKIN').cpuC, 34.2);
  });
}
