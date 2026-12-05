// Chamadas cruas ao `adb` (um aparelho, escolhido pelo `serial`).
//
// Só monta a linha de comando e confere o código de saída; quem interpreta a
// saída é o `AdbDevice` (device.dart).

import '../build/build_host.dart' show ProcessRunner, runProcess;
import '../config/campaign_config.dart'
    show benchPackagePattern, bookIdPattern, hostPackagePrefix;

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
/// celular pessoal do usuário: `pm clear`, `force-stop`, `uninstall` e
/// `am start` só nos hosts `online.eduardoalves.galleybench.<id>`, conferidos
/// pelo padrão inteiro — nada de `;`, espaço ou outro pacote depois do
/// prefixo). Devolve [pkg].
String requireBenchPackage(String pkg) {
  if (!benchPackagePattern.hasMatch(pkg)) {
    throw ArgumentError.value(
      pkg,
      'pkg',
      'só pacotes $hostPackagePrefix.<id> (${benchPackagePattern.pattern}) '
          'podem ser abertos, parados, limpos ou removidos',
    );
  }
  return pkg;
}

/// Nome de arquivo no aparelho (`screenrecord`, `perfetto`, logs): letras,
/// dígitos, `.`, `_`, `-`, sem começar por `.`. Devolve [name].
String requireDeviceName(String name, [String what = 'name']) {
  if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$').hasMatch(name)) {
    throw ArgumentError.value(name, what, 'nome de arquivo inválido');
  }
  return name;
}

/// Palavra simples (id de livro, modo, tipo de gesto). Devolve [v].
String requireToken(String v, [String what = 'valor']) {
  if (!bookIdPattern.hasMatch(v)) {
    throw ArgumentError.value(v, what, 'esperado ${bookIdPattern.pattern}');
  }
  return v;
}

/// Argumento para o shell do aparelho: sem mudança quando só tem caracteres
/// seguros (o comando fica legível e igual ao do brief), senão entre aspas
/// simples.
String shQuote(String s) {
  if (s.isNotEmpty && RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(s)) {
    return s;
  }
  return "'${s.replaceAll("'", r"'\''")}'";
}

/// `adb [-s <serial>] …`.
final class Adb {
  Adb({this.serial, this.run = runProcess, this.executable = 'adb'});

  /// Serial do aparelho (`adb devices`); `null` = o único conectado.
  final String? serial;
  final String executable;
  final ProcessRunner run;

  /// `true` quando o serial é `host:porta` ou o mDNS da "Depuração sem fio"
  /// (adb por Wi-Fi).
  bool get isWifi =>
      serial != null &&
      (serial!.contains(':') || serial!.contains('._adb-tls-connect.'));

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
