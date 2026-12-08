import 'dart:io';

import 'package:galley_bench_readers/src/analysis/ink.dart';
import 'package:galley_bench_readers/src/device/adb.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';

/// `ProcessRunner` falso: grava os argumentos e devolve as saídas em ordem.
final class FakeRunner {
  FakeRunner(this.outputs);

  final List<String> outputs;
  final List<List<String>> calls = [];

  Future<ProcessResult> call(
    String exe,
    List<String> args, {
    String? workingDirectory,
  }) async {
    calls.add([exe, ...args]);
    if (outputs.isEmpty) throw StateError('sem saída roteirizada');
    return ProcessResult(1, 0, outputs.removeAt(0), '');
  }

  /// O comando passado ao `adb shell` em cada chamada.
  List<String> get shellCommands => [
    for (final c in calls)
      if (c.contains('shell')) c[c.indexOf('shell') + 1],
  ];
}

void main() {
  const pkg = 'online.eduardoalves.galleybench.galley';
  const ns = 1796430269699846352;

  AdbDevice device(FakeRunner r) => AdbDevice(
    Adb(serial: '192.168.28.142:36215', run: r.call),
    clock: FakeClock(),
  );

  test(
    'start monta o am start exato, devolve o deviceNs e lê TotalTime',
    () async {
      final r = FakeRunner([
        '$ns\n'
            'Starting: Intent { cmp=$pkg/.MainActivity (has extras) }\n'
            'Status: ok\nLaunchState: COLD\nActivity: $pkg/.MainActivity\n'
            'TotalTime: 812\nWaitTime: 815\nComplete\n',
      ]);
      final s = await device(r)
          .start(pkg, book: 'small', mode: 'paginated', autoOpen: true);
      expect(r.calls.single.take(4), [
        'adb',
        '-s',
        '192.168.28.142:36215',
        'shell',
      ]);
      expect(
        r.shellCommands.single,
        'date +%s%N; am start -W -n $pkg/.MainActivity --es book small '
        '--es mode paginated --ez autoOpen true',
      );
      expect(
        AdbDevice.amStartCommand(
          pkg,
          book: 'small',
          mode: 'paginated',
          autoOpen: true,
        ),
        'am start -W -n online.eduardoalves.galleybench.galley/.MainActivity '
        '--es book small --es mode paginated --ez autoOpen true',
      );
      expect(s.deviceNs, ns);
      expect(s.amStartTotalMs, 812);
    },
  );

  test('start em blank não passa livro', () {
    expect(
      AdbDevice.amStartCommand(pkg, mode: 'blank'),
      'am start -W -n $pkg/.MainActivity --es mode blank --ez autoOpen false',
    );
  });

  test('press(540, 2200) monta input swipe 540 2200 540 2200 80', () async {
    final r = FakeRunner(['$ns\n']);
    expect(await device(r).press(540, 2200), ns);
    expect(
      r.shellCommands.single,
      'date +%s%N; input swipe 540 2200 540 2200 80',
    );
  });

  test('holdBeforeEnd: stableHoldMs + 2 quadros + folga', () {
    expect(holdBeforeEnd(3000), const Duration(milliseconds: 3234));
  });

  test('back e pid', () async {
    final r = FakeRunner(['$ns\n', '12345 12399\n', '']);
    final d = device(r);
    expect(await d.back(), ns);
    expect(await d.pid(pkg), 12345);
    expect(await d.pid(pkg), isNull);
    expect(r.shellCommands, [
      'date +%s%N; input keyevent 4',
      'pidof $pkg || true',
      'pidof $pkg || true',
    ]);
  });

  test('roiHash sonda o cabeçalho, lê só as linhas da ROI e grava o instante '
      'da captura', () async {
    final r = FakeRunner([
      'Physical size: 1080x2408\n10402576\n',
      '$ns\nd41d8cd98f00b204e9800998ecf8427e  -\n',
      '${ns + 1}\n0cc175b9c0f1b6a831c399e269772661  -\n',
    ]);
    final d = device(r);
    const roi = Rect(0, 70, 1080, 2296);
    expect(await d.roiHash(roi), (
      hash: 'd41d8cd98f00b204e9800998ecf8427e',
      deviceNs: ns,
    ));
    expect(await d.roiHash(roi), (
      hash: '0cc175b9c0f1b6a831c399e269772661',
      deviceNs: ns + 1,
    ));
    // Cabeçalho de 16 bytes; linha 70 começa em 16 + 70 × 1080 × 4.
    expect(r.shellCommands, [
      'wm size; screencap | wc -c',
      'date +%s%N; screencap | tail -c +302417 | head -c 9918720 | md5sum',
      'date +%s%N; screencap | tail -c +302417 | head -c 9918720 | md5sum',
    ]);
  });

  test(
    'screenrecord com --time-limit e o stop diz se ainda gravava (C1)',
    () async {
      final r = FakeRunner([
        '$ns\npid 4321\n', // start
        'fim\n', // kill -0: já tinha parado sozinho
        '$ns\n', // kill -INT
        'fim\n', // espera sair
        '', // pull
        '', // rm
      ]);
      final d = device(r);
      await d.startScreenrecord('x', timeLimitS: 170);
      expect(r.shellCommands.first, contains('--time-limit 170 '));
      final s = await d.stopScreenrecord('/tmp');
      expect(s.wasRunning, isFalse);
      expect(
        () => d.startScreenrecord('y', timeLimitS: 181),
        throwsArgumentError,
      );
    },
  );

  test(
    'pm clear, force-stop e uninstall recusam pacote fora do comparativo',
    () async {
      final d = device(FakeRunner([]));
      expect(() => d.pmClear('com.whatsapp'), throwsArgumentError);
      expect(() => d.forceStop('com.whatsapp'), throwsArgumentError);
      expect(() => d.uninstall('com.whatsapp'), throwsArgumentError);
      expect(() => d.start('com.whatsapp', mode: 'blank'), throwsArgumentError);
    },
  );

  group('nomes maliciosos são recusados antes do shell', () {
    test('pacote: prefixo certo com sufixo injetado', () {
      for (final bad in [
        '$pkg; pm clear com.whatsapp',
        'online.eduardoalves.galleybench.a b',
        'online.eduardoalves.galleybench.',
        'online.eduardoalves.galleybench.Galley',
        'online.eduardoalves.galleybench.x\$(reboot)',
        'online.eduardoalves.galleybench.x/../../y',
      ]) {
        expect(
          () => requireBenchPackage(bad),
          throwsArgumentError,
          reason: bad,
        );
      }
      expect(requireBenchPackage(pkg), pkg);
    });

    test('nada vai ao aparelho com pacote, livro, modo ou nome ruim', () async {
      final r = FakeRunner([]);
      final d = device(r);
      expect(() => d.pmClear('$pkg; reboot'), throwsArgumentError);
      expect(() => d.forceStop('$pkg reboot'), throwsArgumentError);
      expect(() => d.uninstall('$pkg;reboot'), throwsArgumentError);
      expect(
        () => d.start(pkg, book: 'small; reboot', mode: 'paginated'),
        throwsArgumentError,
      );
      expect(() => d.start(pkg, mode: 'blank;reboot'), throwsArgumentError);
      expect(() => d.startScreenrecord('a; rm -rf /'), throwsArgumentError);
      expect(() => d.startScreenrecord('../x'), throwsArgumentError);
      expect(
        () => d.startScreenrecord('ok', size: '540x1204; reboot'),
        throwsArgumentError,
      );
      expect(() => d.startPerfetto('/tmp/cfg', 'x y'), throwsArgumentError);
      expect(r.calls, isEmpty);
    });

    test('argumentos do gestures.sh conferidos', () {
      const ok = GestureScriptArgs(
        kind: 'turn',
        count: 2,
        cadenceMs: 1500,
        x1: 900,
        y1: 1200,
        x2: 180,
        y2: 1200,
        durationMs: 150,
      );
      expect(ok.argv.first, 'turn');
      expect(ok.argv.last, '/data/local/tmp/bench/gestures.log');
      expect(
        () => const GestureScriptArgs(
          kind: 'turn; reboot',
          count: 1,
          cadenceMs: 1,
          x1: 0,
          y1: 0,
          x2: 0,
          y2: 0,
          durationMs: 1,
        ).argv,
        throwsArgumentError,
      );
      expect(
        () => const GestureScriptArgs(
          kind: 'turn',
          count: 1,
          cadenceMs: 1,
          x1: 0,
          y1: 0,
          x2: 0,
          y2: 0,
          durationMs: 1,
          log: '/sdcard/../x.log',
        ).argv,
        throwsArgumentError,
      );
    });

    test('shQuote: seguro fica igual, o resto vai entre aspas', () {
      expect(shQuote('small'), 'small');
      expect(
        shQuote('/sdcard/Android/data/$pkg/files'),
        '/sdcard/Android/data/$pkg/files',
      );
      expect(shQuote('a b'), "'a b'");
      expect(shQuote("it's; reboot"), "'it'\\''s; reboot'");
      expect(shQuote(''), "''");
    });
  });

  test('runGestureScript anota o trace_marker negado', () async {
    final r = FakeRunner([
      '',
      'kind turn\ngesture-0 $ns\nmarker-denied\ngesture-1 ${ns + 1}\n',
    ]);
    final d = device(r);
    final ev = await d.runGestureScript(
      const GestureScriptArgs(
        kind: 'turn',
        count: 2,
        cadenceMs: 1500,
        x1: 900,
        y1: 1200,
        x2: 180,
        y2: 1200,
        durationMs: 150,
      ),
    );
    expect(ev, hasLength(2));
    expect(d.traceMarkerDenied, isTrue);
  });

  test(
    'runGestureScript com firstIndex: índice no fim e log separado',
    () async {
      final r = FakeRunner(['', 'kind turn\ngesture-7 $ns\n']);
      final d = device(r);
      const a = GestureScriptArgs(
        kind: 'turn',
        count: 1,
        cadenceMs: 1500,
        x1: 900,
        y1: 1200,
        x2: 180,
        y2: 1200,
        durationMs: 150,
        firstIndex: 7,
      );
      expect(a.argv.last, '7');
      expect(a.argv[a.argv.length - 2], '/data/local/tmp/bench/gestures.log');
      final ev = await d.runGestureScript(a);
      expect(ev.single.name, 'gesture-7');
      final cmd = r.shellCommands.last;
      expect(cmd, startsWith('rm -f /data/local/tmp/bench/gestures.log; '));
      expect(
        cmd,
        contains('gestures.log 7; cat /data/local/tmp/bench/gestures.log'),
      );
    },
  );

  test('isWifi reconhece host:porta e o mDNS da depuração sem fio', () {
    expect(Adb(serial: '192.168.28.142:36215').isWifi, isTrue);
    expect(Adb(serial: 'adb-RX-HQ._adb-tls-connect._tcp').isWifi, isTrue);
    expect(Adb(serial: 'RX8T702F5MZ').isWifi, isFalse);
  });

  test('pmClear confere o Success', () async {
    final r = FakeRunner(['Success\n']);
    await device(r).pmClear(pkg);
    expect(r.shellCommands.single, 'pm clear $pkg');
  });

  test('código de saída diferente de 0 lança AdbFailure', () async {
    final adb = Adb(
      run: (exe, args, {workingDirectory}) async =>
          ProcessResult(1, 1, '', 'error: no devices'),
    );
    expect(() => adb.shell('true'), throwsA(isA<AdbFailure>()));
  });

  test('parseEventLog lê o log do gestures.sh e ignora o resto', () {
    final ev = parseEventLog(
      'kind turn\ngesture-0 1796430360803646672\nmarker-denied\n'
      'gesture-1 1796430361168820941\n',
    );
    expect(ev.map((e) => e.name), ['gesture-0', 'gesture-1']);
    expect(ev.last.deviceNs, 1796430361168820941);
  });

  test('parseBattery', () {
    final b = parseBattery(
      '  AC powered: false\n  USB powered: true\n  Wireless powered: false\n'
      '  level: 69\n  scale: 100\n  temperature: 323\n',
    );
    expect(b.levelPct, 69);
    expect(b.tempC, closeTo(32.3, 1e-9));
    expect(b.plugged, ['usb']);
  });
}
