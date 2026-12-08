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

  group('falha alto', () {
    const pkg = 'online.eduardoalves.galleybench.galley';

    Set<int> run({
      String? ps,
      String? services,
      String? activity,
      bool expectRenderer = true,
    }) => appPids(
      package: pkg,
      ps: ps ?? fixture('ps.txt'),
      activityProcesses: activity ?? fixture('activity_processes.txt'),
      services: services ?? fixture('activity_services.txt'),
      expectRenderer: expectRenderer,
    );

    test('services sem nenhum ServiceRecord → FormatException', () {
      expect(() => run(services: 'formato novo\n'), throwsFormatException);
      expect(() => run(services: ''), throwsFormatException);
    });

    test('isolados no ps e nenhum ligado ao app → FormatException', () {
      // Formato do cliente mudou: nenhum Client AppBindRecord reconhecido.
      final quebrado = fixture('activity_services.txt')
          .replaceAll('Client AppBindRecord', 'Cliente');
      expect(() => run(services: quebrado), throwsFormatException);
      // USER do isolado fora do padrão u0_i*: some do ps, mas o app fica sem
      // renderer; sem isolados no ps não há o que acusar aqui (ver helper).
    });

    test('leitor sem WebView tolera isolados de outros apps', () {
      final quebrado = fixture('activity_services.txt')
          .replaceAll('Client AppBindRecord', 'Cliente');
      expect(run(services: quebrado, expectRenderer: false), {1234, 1240});
    });

    test('pid só no activity processes e morto no ps não entra', () {
      final morto =
          '${fixture('activity_processes.txt')}'
          '  *APP* UID 10123 ProcessRecord{9999999 4242:$pkg:cache/u0a123}\n';
      expect(run(activity: morto), {1234, 1240, 2001});
    });
  });

  group('memoryInvalidReason', () {
    const sem = AppPids(own: {1234}, isolated: {});
    const com = AppPids(own: {1234}, isolated: {2001});

    test('espera renderer e não há → sem-renderer', () {
      expect(
        memoryInvalidReason(expectsRenderer: true, pids: sem),
        'sem-renderer',
      );
    });

    test('espera renderer e há → válida', () {
      expect(memoryInvalidReason(expectsRenderer: true, pids: com), isNull);
    });

    test('não espera renderer → válida', () {
      expect(memoryInvalidReason(expectsRenderer: false, pids: sem), isNull);
    });
  });

  group('sumApp', () {
    test('soma TOTAL PSS de todos os processos (swap só informativo)', () {
      final a = sumApp(
        {1234: mem(1000, 10), 2001: mem(500, 5)},
        expectedPids: {1234, 2001},
      );
      expect(a.totalPssKb, 1500);
      expect(a.totalSwapPssKb, 15);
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

  // Dumps reais do A13 (Task 18): leitor de WebView aberto no livro, com
  // isolados de outros apps no `ps` (pacotes de terceiros trocados por
  // com.example.*).
  group('A13 real', () {
    for (final (host, app, renderer) in [
      ('flutter_epub_viewer', 26132, 26190),
      ('flutter_readium', 26544, 26617),
    ]) {
      test('$host: acha o app e só o renderer sandboxed ligado a ele', () {
        final pids = appPidsDetailed(
          package: 'online.eduardoalves.galleybench.$host',
          ps: fixture('real-$host-ps.txt'),
          activityProcesses: fixture('real-$host-activity_processes.txt'),
          services: fixture('real-$host-activity_services.txt'),
        );
        expect(pids.own, {app});
        expect(pids.isolated, {renderer});
        expect(memoryInvalidReason(pids: pids, expectsRenderer: true), isNull);
      });
    }
  });
}
