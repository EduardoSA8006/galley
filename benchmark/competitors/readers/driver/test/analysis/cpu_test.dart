import 'dart:io';

import 'package:galley_bench_readers/src/analysis/cpu.dart';
import 'package:test/test.dart';

String fixture(String name) =>
    File('test/fixtures/perfetto/$name').readAsStringSync();

void main() {
  test('parseCpuMs: ms por pid', () {
    expect(parseCpuMs(fixture('cpu.csv')), {4321: 812.5, 4400: 120.25});
  });

  test('parseFreqResidencyMs: ms por frequência (kHz)', () {
    expect(parseFreqResidencyMs(fixture('cpu.csv')), {
      546000: 300.0,
      2002000: 632.75,
    });
  });

  group('parseProcStat', () {
    test('nome com espaços e parênteses', () {
      // Campos 3.. depois do ")": estado, ppid, pgrp, session, tty_nr,
      // tpgid, flags, minflt, cminflt, majflt, cmajflt, utime (14),
      // stime (15), cutime, cstime...
      const stat =
          '4321 (Thread (x) y) S 1 4321 0 0 -1 4194560 100 0 2 0 '
          '1234 567 8 9 20 0 30 0 12345 0 0';
      final t = parseProcStat(stat);
      expect(t.utimeTicks, 1234);
      expect(t.stimeTicks, 567);
      expect(t.totalTicks, 1801);
    });

    test('linha truncada → FormatException', () {
      expect(() => parseProcStat('4321 (app) S 1 2'), throwsFormatException);
      expect(() => parseProcStat('sem parênteses'), throwsFormatException);
    });
  });
}
