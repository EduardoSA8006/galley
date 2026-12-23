import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley_device_meter/src/core/app_id.dart';
import 'package:galley_device_meter/src/core/personal_data.dart';
import 'package:galley_device_meter/src/core/process_runner.dart';

/// O que dá errado no aparelho.
enum FakeFault {
  /// O cabo solta por [FakeDevice.goneFor].
  unplug,

  /// A tela trava por um minuto, com o app na frente.
  lock,
  installRestricted,
  installNoSpace,

  /// O aviso de instalação fica na tela até [FakeDevice.acceptAfter].
  installWaitsForUser,
  appCrash,
  appNeverOpens,

  /// Some por 40 s, volta com processos encerrados e o relógio zerado.
  reboot,

  /// A CPU esquenta 10 °C por 4 min.
  hot,
  focusLost,
}

/// Um celular em memória, do outro lado do `adb`. Guarda tudo em [toJson],
/// para o `fake_adb.dart`, que é um processo por comando.
final class FakeDevice {
  FakeDevice({required this.nowMs, this.serial = 'APARELHO-FALSO-1'});

  final int Function() nowMs;
  final String serial;

  /// Tempo que uma execução leva dentro do app.
  int runMs = 13000;

  Map<String, String> props = {
    'sys.boot_completed': '1',
    'ro.product.manufacturer': 'samsung',
    'ro.product.model': 'SM-A135M',
    'ro.product.cpu.abi': 'arm64-v8a',
    'ro.build.version.release': '14',
    'ro.build.version.sdk': '34',
    // Nunca pode ser pedido.
    'ro.serialno': 'APARELHO-FALSO-1',
  };
  Map<String, String> settings = {
    'global/low_power': '0',
    'global/zen_mode': '0',
    'system/screen_brightness': '120',
  };

  /// `sha256` do APK por pacote; os de fora do medidor são do dono.
  Map<String, String> packages = {'online.eduardoalves.outro': 'dono'};
  Map<String, int> processes = {};
  Map<String, Map<String, Object?>> files = {};
  double cpuC = 40, batteryC = 32;
  int batteryLevel = 90, freeKb = 8000000, thermalStatus = 0;

  /// Processo que não morre com o `force-stop`.
  bool stubborn = false;
  bool thermalService = true, locked = false, authorized = true;
  int bootMs = -3600000, hotUntil = 0, goneUntil = 0, lockedUntil = 0;
  int goneFor = 60000, _pid = 1000;
  Duration? acceptAfter;

  /// Os comandos que chegaram, sem o `-s <serial>`.
  List<String> log = [];
  List<FakeFault> _next = [];

  /// Chamado antes de cada comando; pode injetar uma falha.
  void Function(String command)? onCommand;

  /// Muda o resultado de uma execução antes de gravar.
  void Function(String pkg, Map<String, Object?> result)? onResult;

  void failNext(FakeFault f) => _next.add(f);
  bool _take(FakeFault f) => _next.remove(f);

  /// Dispara agora uma falha que não espera um comando.
  void hit(FakeFault f) {
    switch (f) {
      case FakeFault.unplug:
        goneUntil = nowMs() + goneFor;
      case FakeFault.lock:
        lockedUntil = nowMs() + 60000;
        // A janela perde o foco: o que estava medindo sai inválido.
        for (final r in files.values.where(
          (r) => (r['at']! as int) > nowMs(),
        )) {
          _invalidate(r['json']! as Map<String, Object?>, 'sem-foco');
        }
      case FakeFault.reboot:
        goneUntil = nowMs() + 40000;
        bootMs = goneUntil;
        processes.clear();
      case FakeFault.hot:
        hotUntil = nowMs() + 240000;
      default:
        failNext(f);
    }
  }

  /// O que a ferramenta não pode mudar, e os apps dela.
  Map<String, Object?> snapshot() => {
    'settings': {...settings},
    'packages': {...packages},
  };

  Map<String, Object?> toJson() => {
    'packages': packages,
    'processes': processes,
    'files': files,
    'log': log,
    'pid': _pid,
    'next': [for (final f in _next) f.name],
    'goneUntil': goneUntil,
    'runMs': runMs,
  };

  void load(Map<String, Object?> j) {
    packages = (j['packages']! as Map).cast();
    processes = (j['processes']! as Map).cast();
    files = {
      for (final e in (j['files']! as Map<String, Object?>).entries)
        e.key: (e.value! as Map).cast(),
    };
    log = (j['log']! as List).cast();
    _pid = j['pid']! as int;
    _next = [
      for (final n in j['next']! as List) FakeFault.values.byName(n as String),
    ];
    goneUntil = j['goneUntil']! as int;
    runMs = j['runMs']! as int;
  }

  Future<ProcessResult> run(
    String exe,
    List<String> args, {
    String? workingDirectory,
  }) async => (await start(exe, args)).result;

  Future<StartedProcess> start(String exe, List<String> args) async {
    final done = Completer<ProcessResult>();
    void end((int, String, String) r) {
      if (!done.isCompleted) done.complete(ProcessResult(0, r.$1, r.$2, r.$3));
    }

    if (args.contains('install') && _take(FakeFault.installWaitsForUser)) {
      log.add(args.skip(2).join(' '));
      if (acceptAfter case final after?) {
        // A pessoa pode aceitar mesmo depois de o PC desistir.
        Timer(after, () => end(_install(File(args.last))));
      }
    } else {
      end(handle(args));
    }
    return (result: done.future, kill: () => end((-15, '', '')));
  }

  /// Atende um comando do `adb`: código, saída e erro.
  (int, String, String) handle(List<String> args) {
    if (args.first == 'version') return (0, 'Android Debug Bridge', '');
    if (args.first == 'devices') {
      final state = authorized ? 'device' : 'unauthorized';
      final gone = nowMs() < goneUntil;
      return (
        0,
        'List of devices attached\n'
            '${gone ? '' : '$serial $state usb:1-1 model:SM_A135M\n'}\n',
        '',
      );
    }
    if (args[0] != '-s' || args[1] != serial) {
      return (1, '', "adb: device '${args[1]}' not found");
    }
    final command = args.skip(args[2] == 'shell' ? 3 : 2).join(' ');
    onCommand?.call(command);
    if (nowMs() < goneUntil) {
      return (1, '', "adb: device '$serial' not found");
    }
    if (!authorized) return (1, '', 'adb: device unauthorized.');
    log.add(command);
    return args[2] == 'install' ? _install(File(args.last)) : _shell(command);
  }

  (int, String, String) _install(File apk) {
    (int, String, String) refused(String code) =>
        (1, '', 'adb: failed to install x.apk: Failure [$code: motivo]');
    if (_take(FakeFault.installRestricted)) {
      return refused('INSTALL_FAILED_USER_RESTRICTED');
    }
    if (_take(FakeFault.installNoSpace)) {
      return refused('INSTALL_FAILED_INSUFFICIENT_STORAGE');
    }
    // O APK falso é `<slot> <versão>`; o de verdade fica em `apks/<slot>/`.
    final bytes = apk.readAsBytesSync();
    final slot =
        RegExp(r'apks/(\w)/').firstMatch(apk.path)?[1] ??
        String.fromCharCode(bytes.first);
    packages['$appOrg.$slot'] = '${sha256.convert(bytes)}';
    return (0, 'Performing Streamed Install\nSuccess\n', '');
  }

  (int, String, String) _shell(String command) {
    (int, String, String) ok([String out = '']) => (0, out, '');
    final w = command.split(' ');
    final pkg =
        RegExp('${RegExp.escape(appOrg)}\\.[a-z0-9_]+')
            .firstMatch(command)?[0] ??
        '';
    final lockedNow = locked || nowMs() < lockedUntil;
    switch (w) {
      case ['getprop', final name]:
        return ok('${props[name] ?? ''}\n');
      case ['settings', 'get', final space, final key]:
        return ok('${settings['$space/$key'] ?? 'null'}\n');
      case ['cat', '/proc/uptime']:
        return ok('${(nowMs() - bootMs) / 1000} 1.0\n');
      case ['df', '/data']:
        return ok(
          'Filesystem 1K-blocks Used Available Use% Mounted on\n'
          '/dev/block/dm-41 24000000 9000 $freeKb 1% /data\n',
        );
      case ['dumpsys', 'battery']:
        return ok(
          'Current Battery Service state:\n  USB powered: true\n'
          '  level: $batteryLevel\n  temperature: ${(batteryC * 10).round()}\n',
        );
      case ['dumpsys', 'thermalservice']:
        if (!thermalService) {
          return (0, "Can't find service: thermalservice\n", '');
        }
        final t = cpuC + (nowMs() < hotUntil ? 10 : 0);
        return ok(
          'Thermal Status: $thermalStatus\nCached temperatures:\n'
          '\tTemperature{mValue=99.0, mType=0, mName=AP, mStatus=0}\n'
          'Current temperatures from HAL:\n'
          '\tTemperature{mValue=$t, mType=0, mName=AP, mStatus=0}\n'
          '\tTemperature{mValue=32.3, mType=2, mName=BAT, mStatus=0}\n'
          'Current cooling devices from HAL:\n',
        );
      case ['dumpsys', 'trust']:
        final on = lockedNow ? 1 : 0;
        return ok(
          ' User "Fulana" (id=0) (current): trusted=0, deviceLocked=$on\n'
          ' User "Pasta" (id=150): trusted=0, deviceLocked=1\n',
        );
      case ['dumpsys', 'window']:
        return ok('    isKeyguardShowing=$lockedNow\n');
      case ['dumpsys', 'power']:
        return ok('  mWakefulness=${lockedNow ? 'Asleep' : 'Awake'}\n');
      case ['dumpsys', 'meminfo', final pid]:
        if (!processes.containsValue(int.parse(pid))) return ok('No process\n');
        return ok('** MEMINFO in pid $pid **\n   TOTAL PSS:   123456   x\n');
      case ['pm', 'list', 'packages', final prefix]:
        return ok(
          [
            for (final p in packages.keys)
              if (p.contains(prefix)) 'package:$p\n',
          ].join(),
        );
      case ['pm', 'path', _]:
        if (!packages.containsKey(pkg)) return (1, '', '');
        return ok('package:/data/app/~~aB1==/$pkg-xY_2==/base.apk\n');
      case ['sha256sum', final path]:
        return ok('${packages[pkg]}  $path\n');
      case ['pm', 'clear', _]:
        files.removeWhere((k, _) => k.startsWith('$pkg/'));
        processes.remove(pkg);
        return ok('Success\n');
      case ['uninstall', _]:
        if (packages.remove(pkg) == null) return (1, 'Failure [X]\n', '');
        files.removeWhere((k, _) => k.startsWith('$pkg/'));
        processes.remove(pkg);
        return ok('Success\n');
      case ['pidof', _]:
        final pid = processes[pkg];
        return pid == null ? (1, '', '') : ok('$pid\n');
      case ['am', 'force-stop', _]:
        if (!stubborn) processes.remove(pkg);
        return ok();
      case ['am', 'start', ...]:
        return _open(pkg, w);
      case ['cat', final path]:
        final f = files['$pkg/${path.split('/').last}'];
        if (f == null || (f['at']! as int) > nowMs()) {
          return (1, '', 'No such file');
        }
        return ok(jsonEncode(f['json']));
    }
    return (127, '', 'comando desconhecido do aparelho falso');
  }

  (int, String, String) _open(String pkg, List<String> w) {
    if (!packages.containsKey(pkg)) return (0, '', 'Error: Activity not found');
    String? extra(String name) =>
        RegExp('--es $name (\\S+)').firstMatch(w.join(' '))?[1];

    final alive = processes.containsKey(pkg);
    processes[pkg] ??= ++_pid;
    final run = extra('run');
    final hold = extra('mode') == 'hold';
    if (!hold && _take(FakeFault.appCrash)) {
      processes.remove(pkg);
      return (0, 'Starting: Intent\n', '');
    }
    if (run == null || !hold && _take(FakeFault.appNeverOpens)) {
      return (0, 'Starting: Intent\n', '');
    }
    final json = hold
        ? {'v': 1, 'markVersion': 1, 'run': run, 'state': 'held'}
        : fakeResult(run);
    if (!hold) {
      if (alive) _invalidate(json, 'processo-antigo');
      if (!files.containsKey('$pkg/livro')) _invalidate(json, 'livro-ausente');
      if (_take(FakeFault.focusLost)) _invalidate(json, 'sem-foco');
      onResult?.call(pkg, json);
    } else {
      files['$pkg/livro'] = {'at': 0, 'json': null};
    }
    files['$pkg/$run.json'] = {
      'at': nowMs() + (hold ? runMs ~/ 13 : runMs),
      'json': json,
    };
    return (0, 'Starting: Intent\n', '');
  }
}

void _invalidate(Map<String, Object?> json, String reason) {
  if (json['state'] != 'done') return;
  json['cold'] = {'ms': null, 'invalid': reason};
  json['warm'] = <Object>[];
}

/// O resultado de uma execução boa, como o app de teste grava.
Map<String, Object?> fakeResult(String run, {double cold = 2000}) => {
  'v': 1,
  'markVersion': 1,
  'run': run,
  'state': 'done',
  'cold': <String, Object?>{
    'markMonoUs': 5000000,
    'ms': cold,
    'openToMarkMs': cold / 2,
    'firstFrameMs': 700.0,
    'focusAfterMarkMs': 35.0,
    'changedAfterMs': null,
    'invalid': null,
  },
  'warm': [
    for (final ms in [410.0, 400.0, 390.0])
      <String, Object?>{'ms': ms, 'changedAfterMs': null, 'invalid': null},
  ],
  'processToActivityMs': 320.0,
  'refreshRate': 60.0,
  'bootMinusMonoNs': 0,
};

/// Um serial dos permitidos em teste, para o segundo aparelho.
final String secondSerial = fakeSerials[1];
