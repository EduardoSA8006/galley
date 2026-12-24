/// O único caminho até o celular: só leituras de uma lista e mudanças nos
/// apps do próprio medidor. O resto é recusado antes de chegar ao `adb`.
library;

import 'dart:async';
import 'dart:io';

import 'package:galley_device_meter/src/core/app_id.dart';
import 'package:galley_device_meter/src/core/process_runner.dart';

final String _pkg = '${RegExp.escape(appOrg)}\\.[a-z0-9_]+';

/// As leituras permitidas, cada uma pelo comando inteiro. `getprop` só com
/// nome: sem ele, a saída traz o serial.
final List<RegExp> _reads = [
  for (final pattern in [
    r'getprop (?:sys\.boot_completed|ro\.(?:product\.(?:manufacturer|model|cpu\.abi)|'
        r'hardware|kernel\.qemu|boot\.qemu|'
        r'build\.version\.(?:release|sdk)))',
    'settings get global low_power',
    'pm list packages ${RegExp.escape(appOrg)}',
    'pm path $_pkg',
    'pidof $_pkg',
    r'dumpsys (?:battery|thermalservice|trust|window|power)',
    r'dumpsys meminfo \d+',
    'cat /proc/uptime',
    'df /data',
    'sha256sum /[\\w./=~+-]*/$_pkg-[\\w=~+-]+/base\\.apk',
    'cat /sdcard/Android/data/$_pkg/files/[a-z0-9-]{1,40}\\.json',
  ])
    RegExp('^$pattern\$'),
];

/// Comando ou pacote fora do que a ferramenta pode tocar.
final class ForbiddenCommand implements Exception {
  /// Cria a recusa.
  const ForbiddenCommand(this.command);

  /// O que foi recusado.
  final String command;

  @override
  String toString() => 'comando recusado pela própria ferramenta: $command';
}

/// O celular não responde: cabo solto, reinício ou depuração não autorizada.
final class DeviceGone implements Exception {
  /// Cria a falha.
  const DeviceGone();

  @override
  String toString() => 'o celular não responde pelo cabo';
}

/// O programa `adb` não abriu. Não diz com que argumentos, porque o serial é
/// um deles.
final class AdbNotOpened implements Exception {
  /// Cria a falha.
  const AdbNotOpened();

  @override
  String toString() => 'o programa `adb` não abriu; confira se está instalado';
}

/// O `adb` foi encerrado por [Adb.abort].
final class AdbAborted implements Exception {
  /// Cria a falha.
  const AdbAborted();
}

/// O comando chegou ao celular e falhou. Não guarda a saída, que pode ter
/// dado pessoal.
final class AdbFailure implements Exception {
  /// Cria a falha.
  const AdbFailure(this.command, this.exitCode);

  /// O comando, sem o serial.
  final String command;

  /// Código de saída.
  final int exitCode;

  @override
  String toString() => 'o comando `$command` falhou no celular ($exitCode)';
}

/// O Android recusou a instalação.
final class InstallFailure implements Exception {
  /// Cria a falha.
  const InstallFailure(this.code);

  /// Código do Android (`INSTALL_FAILED_…`) ou `desconhecido`.
  final String code;

  @override
  String toString() => 'o Android recusou a instalação ($code)';
}

/// Ninguém respondeu ao aviso de instalação na tela do celular.
final class InstallNotAnswered implements Exception {
  /// Cria a falha.
  const InstallNotAnswered();
}

/// Um aparelho da lista do `adb`.
typedef ListedDevice = ({String serial, String state, String? model});

/// O celular de um serial. O serial nunca entra em mensagem.
final class Adb {
  /// Cria o acesso; [start] abre o processo do `adb`.
  Adb({required this._serial, required this._start, this._executable = 'adb'});

  final String _serial;
  final ProcessStarter _start;
  final String _executable;
  StartedProcess? _current;
  bool _aborted = false;

  /// Teto de um comando comum: passou disso, o cabo ou o celular travou.
  static const Duration commandDeadline = Duration(seconds: 40);

  /// Os aparelhos ligados, em qualquer estado.
  static Future<List<ListedDevice>> devices(
    ProcessRunner run, {
    String executable = 'adb',
  }) async {
    final ProcessResult r;
    try {
      r = await run(executable, ['devices', '-l']);
    } on ProcessException {
      throw const AdbNotOpened();
    }
    if (r.exitCode != 0) throw AdbFailure('devices', r.exitCode);
    return [
      for (final m in RegExp(
        r'^(\S+)[ \t]+(device|unauthorized|offline|recovery|sideload|'
        r'authorizing|connecting|no permissions)\b(.*)$',
        multiLine: true,
      ).allMatches('${r.stdout}'))
        (
          serial: m[1]!,
          state: m[2]!,
          model: RegExp(r'\bmodel:(\S+)')
              .firstMatch(m[3]!)?[1]
              ?.replaceAll('_', ' '),
        ),
    ];
  }

  /// Encerra o comando em andamento e recusa os próximos.
  void abort() {
    _aborted = true;
    _current?.kill();
  }

  /// A saída de uma leitura da lista. Sem [check], um código de falha do
  /// celular não lança (ex.: `pidof` sem processo).
  Future<String> read(String command, {bool check = true}) {
    if (!_reads.any((re) => re.hasMatch(command))) {
      throw ForbiddenCommand(command);
    }
    return _shell(command, check: check);
  }

  /// Os apps com o prefixo do medidor.
  Future<Set<String>> ownPackages() async => {
    for (final m in RegExp(
      '^package:($_pkg)\\s*\$',
      multiLine: true,
    ).allMatches(await read('pm list packages $appOrg')))
      m[1]!,
  };

  /// Instala [apk], que é o app [pkg]. [onWaiting] avisa, uma vez, que a
  /// instalação passou de [warnAfter]; em [giveUpAfter], desiste.
  Future<void> install(
    File apk, {
    required String pkg,
    required Duration warnAfter,
    required Duration giveUpAfter,
    required void Function() onWaiting,
  }) async {
    _own(pkg);
    final warning = Timer(warnAfter, onWaiting);
    final ProcessResult r;
    try {
      r = await _run(
        ['install', '-r', apk.path],
        deadline: giveUpAfter,
        late: const InstallNotAnswered(),
      );
    } finally {
      warning.cancel();
    }
    final out = '${r.stdout}\n${r.stderr}';
    if (r.exitCode == 0 && out.contains('Success')) return;
    throw InstallFailure(
      RegExp(r'INSTALL_[A-Z_]+').firstMatch(out)?[0] ?? 'desconhecido',
    );
  }

  /// Se [pkg] está instalado e é exatamente o APK de [apkSha256].
  Future<bool> isInstalled(String pkg, String apkSha256) async {
    _own(pkg);
    final path = RegExp(
      r'^package:(\S+/base\.apk)\s*$',
      multiLine: true,
    ).firstMatch(await read('pm path $pkg', check: false))?[1];
    if (path == null) return false;
    return (await read('sha256sum $path')).startsWith('$apkSha256 ');
  }

  /// Apaga os dados de [pkg].
  Future<void> clearData(String pkg) => _change('pm clear ${_own(pkg)}');

  /// Remove [pkg].
  Future<void> uninstall(String pkg) async {
    final r = await _run(['uninstall', _own(pkg)]);
    if (r.exitCode != 0 || !'${r.stdout}'.contains('Success')) {
      throw AdbFailure('uninstall $pkg', r.exitCode);
    }
  }

  /// Abre [pkg] em [mode] (`run` mede, `hold` mostra a página vazia).
  Future<void> startApp(
    String pkg, {
    required String mode,
    String? run,
    String? book,
  }) async {
    _own(pkg);
    for (final v in [mode, ?run, ?book]) {
      if (!RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(v)) throw ForbiddenCommand(v);
    }
    await _change(
      [
        'am start -n $pkg/.MainActivity --es mode $mode',
        if (run != null) '--es run $run',
        if (book != null) '--es book $book',
      ].join(' '),
    );
  }

  /// Encerra [pkg].
  Future<void> forceStop(String pkg) => _change('am force-stop ${_own(pkg)}');

  /// O processo de [pkg], ou `null` se não há.
  Future<int?> pidOf(String pkg) async => int.tryParse(
    (await read('pidof ${_own(pkg)}', check: false)).trim().split(' ').first,
  );

  /// O arquivo de resultado de [run], ou `null` se ainda não existe.
  Future<String?> readResult(String pkg, String run) async {
    final out = await read(
      'cat /sdcard/Android/data/${_own(pkg)}/files/$run.json',
      check: false,
    );
    return out.trimLeft().startsWith('{') ? out : null;
  }

  String _own(String pkg) => RegExp('^$_pkg\$').hasMatch(pkg)
      ? pkg
      : throw ForbiddenCommand('pacote $pkg');

  Future<void> _change(String command) async {
    // O `am start` sai com 0 mesmo quando não abre.
    final r = await _run(['shell', command]);
    if (r.exitCode != 0 ||
        RegExp(
          '^(?:Error|Failed)',
          multiLine: true,
        ).hasMatch('${r.stdout}\n${r.stderr}')) {
      throw AdbFailure(command, r.exitCode);
    }
  }

  Future<String> _shell(String command, {bool check = true}) async {
    final r = await _run(['shell', command]);
    if (check && r.exitCode != 0) throw AdbFailure(command, r.exitCode);
    return '${r.stdout}'.replaceAll('\r\n', '\n');
  }

  Future<ProcessResult> _run(
    List<String> args, {
    Duration deadline = commandDeadline,
    Exception late = const DeviceGone(),
  }) async {
    if (_aborted) throw const AdbAborted();
    final StartedProcess p;
    try {
      p = _current = await _start(_executable, ['-s', _serial, ...args]);
    } on ProcessException {
      throw const AdbNotOpened();
    }
    if (_aborted) p.kill();
    var expired = false;
    final timer = Timer(deadline, () {
      expired = true;
      p.kill();
    });
    final ProcessResult r;
    try {
      r = await p.result;
    } finally {
      timer.cancel();
      _current = null;
    }
    if (_aborted) throw const AdbAborted();
    if (expired) throw late;
    if (r.exitCode != 0 && _gone(r)) throw const DeviceGone();
    return r;
  }

  /// Se foi o cabo, e não o comando, que falhou. O 255 sem saída é o `adb`
  /// cortado no meio.
  static bool _gone(ProcessResult r) =>
      RegExp(
        r"^(?:adb: |error: )+(?:failed to get feature set: )?(?:device '.*' "
        r'not found|device (?:not found|offline|unauthorized|still)|'
        r'no devices|closed|protocol fault|connection reset|cannot connect)',
        multiLine: true,
      ).hasMatch('${r.stderr}') ||
      (r.exitCode == 255 && '${r.stdout}${r.stderr}'.trim().isEmpty);
}
