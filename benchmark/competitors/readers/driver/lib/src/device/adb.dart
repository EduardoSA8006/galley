// Chamadas cruas ao `adb` (um aparelho, escolhido pelo `serial`).
//
// Só monta a linha de comando e confere o código de saída; quem interpreta a
// saída é o `AdbDevice` (device.dart).

import '../build/build_host.dart' show ProcessRunner, runProcess;
import '../config/campaign_config.dart' show hostPackagePrefix;

/// Falha de uma chamada ao `adb` (código de saída diferente de 0).
final class AdbFailure implements Exception {
  const AdbFailure(this.args, this.exitCode, this.output);

  final List<String> args;
  final int exitCode;
  final String output;

  @override
  String toString() =>
      'adb ${args.join(' ')} saiu com $exitCode: ${output.trim()}';
}

/// Recusa de mexer num pacote que não é host do comparativo (o aparelho é o
/// celular pessoal do usuário: `pm clear`, `force-stop` e `uninstall` só nos
/// hosts `online.eduardoalves.galleybench.*`).
void requireBenchPackage(String pkg) {
  if (!pkg.startsWith('$hostPackagePrefix.')) {
    throw ArgumentError.value(
      pkg,
      'pkg',
      'só pacotes $hostPackagePrefix.* podem ser parados, limpos ou removidos',
    );
  }
}

/// `adb [-s <serial>] …`.
final class Adb {
  Adb({this.serial, this.run = runProcess, this.executable = 'adb'});

  /// Serial do aparelho (`adb devices`); `null` = o único conectado.
  final String? serial;
  final String executable;
  final ProcessRunner run;

  /// `true` quando o serial é `host:porta` (adb por Wi-Fi).
  bool get isWifi => serial != null && serial!.contains(':');

  List<String> _args(List<String> rest) => [
    if (serial != null) ...['-s', serial!],
    ...rest,
  ];

  Future<String> _call(List<String> rest, {bool check = true}) async {
    final args = _args(rest);
    final r = await run(executable, args);
    final out = '${r.stdout}';
    if (check && r.exitCode != 0) {
      throw AdbFailure(args, r.exitCode, '$out${r.stderr}');
    }
    return out;
  }

  /// `adb shell <command>` (o shell do aparelho interpreta [command]).
  /// Com [check], código de saída diferente de 0 lança [AdbFailure].
  Future<String> shell(String command, {bool check = true}) =>
      _call(['shell', command], check: check);

  Future<void> push(String local, String remote) =>
      _call(['push', local, remote]);

  Future<void> pull(String remote, String local) =>
      _call(['pull', remote, local]);

  /// `adb install -r <apk>` (reinstala mantendo nada além do que o app grava).
  Future<void> install(String apk) => _call(['install', '-r', apk]);

  Future<void> uninstall(String pkg) {
    requireBenchPackage(pkg);
    return _call(['uninstall', pkg]);
  }

  /// `adb devices`: seriais no estado `device`.
  Future<List<String>> devices() async {
    final r = await run(executable, ['devices']);
    if (r.exitCode != 0) {
      throw AdbFailure(['devices'], r.exitCode, '${r.stdout}${r.stderr}');
    }
    return [
      for (final line in '${r.stdout}'.split('\n').skip(1))
        if (line.trim().endsWith('\tdevice')) line.split('\t').first.trim(),
    ];
  }
}
