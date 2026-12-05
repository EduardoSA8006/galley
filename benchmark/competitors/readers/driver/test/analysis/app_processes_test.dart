import 'dart:io';

import 'package:galley_bench_readers/src/analysis/app_processes.dart';
import 'package:galley_bench_readers/src/analysis/meminfo.dart';
import 'package:test/test.dart';

String fixture(String name) =>
    File('test/fixtures/dumpsys/$name').readAsStringSync();

MemInfo mem(int pss, int swap) => MemInfo(
  totalPssKb: pss,
  totalSwapPssKb: swap,
  graphicsKb: 0,
  glMtrackKb: 0,
  nativeHeapKb: 0,
);

void main() {
  test('appPids: do pacote, :sandboxed e só o isolado ligado ao app', () {
    final pids = appPids(
      package: 'online.eduardoalves.galleybench.galley',
      ps: fixture('ps.txt'),
      activityProcesses: fixture('activity_processes.txt'),
      services: fixture('activity_services.txt'),
    );
    // 1235 é de outro pacote com prefixo parecido; 2002 é de outro app.
    expect(pids, {1234, 1240, 2001});
  });

  group('sumApp', () {
    test('soma PSS e Swap PSS de todos os processos', () {
      final a = sumApp(
        {1234: mem(1000, 10), 2001: mem(500, 5)},
        expectedPids: {1234, 2001},
      );
      expect(a.totalPssKb, 1500);
      expect(a.totalSwapPssKb, 15);
      expect(a.pssPlusSwapKb, 1515);
      expect(a.byPid.keys, {1234, 2001});
    });

    test('renderer reiniciado → pid-mudou', () {
      expect(
        () => sumApp(
          {1234: mem(1, 0), 2077: mem(1, 0)},
          expectedPids: {1234, 2001},
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('pid-mudou'),
          ),
        ),
      );
    });

    test('processo que sumiu → pid-mudou', () {
      expect(
        () => sumApp({1234: mem(1, 0)}, expectedPids: {1234, 2001}),
        throwsStateError,
      );
    });
  });
}
