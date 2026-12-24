/// Confere o PC e o celular antes de começar, com o que fazer em cada caso.
library;

import 'dart:io';

import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/core/process_runner.dart';
import 'package:galley_device_meter/src/shared/device_info.dart';
import 'package:galley_device_meter/src/shared/lock_state.dart';

/// Algo a resolver, ou só a saber.
final class Problem {
  /// Cria o problema.
  const Problem(this.title, this.fix, {this.blocking = true});

  /// O que há.
  final String title;

  /// O que fazer.
  final String fix;

  /// Se impede a medição.
  final bool blocking;

  @override
  String toString() => '$title\n  $fix';
}

/// Não dá para começar.
final class NotReady implements Exception {
  /// Cria a recusa.
  const NotReady(this.problems);

  /// O que resolver.
  final List<Problem> problems;

  @override
  String toString() => problems.join('\n');
}

/// Confere os programas do PC. O Flutter só é preciso para compilar.
Future<List<Problem>> checkPc(
  ProcessRunner run, {
  required bool needsFlutter,
  String adb = 'adb',
}) async {
  Future<bool> opens(String exe, String arg) async {
    try {
      return (await run(exe, [arg])).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  return [
    if (!await opens(adb, 'version'))
      const Problem(
        'Falta o `adb`, o programa que conversa com o celular.',
        'Instale o Android SDK Platform-Tools: no Ubuntu ou Debian, '
            '`sudo apt install adb`; no Arch, `sudo pacman -S android-tools`; '
            'no Fedora, `sudo dnf install android-tools`.',
      ),
    if (needsFlutter && !await opens('flutter', '--version'))
      const Problem(
        'Falta o Flutter, que compila os apps de teste.',
        'Instale por https://docs.flutter.dev/get-started/install e confira '
            'com `flutter doctor` (precisa da parte do Android).',
      ),
  ];
}

/// O serial do aparelho a usar. Com mais de um ligado, exige [wanted], a
/// posição na lista.
Future<String> pickDevice({
  required ProcessRunner run,
  String? wanted,
  String adb = 'adb',
}) async {
  final found = await Adb.devices(run, executable: adb);
  if (found.isEmpty) {
    throw const NotReady([
      Problem(
        'Nenhum celular encontrado.',
        'Ligue o celular no PC com um cabo de dados. Nele, abra Configurações '
            '> Sobre o telefone, toque 7 vezes em "Número da versão" e, em '
            'Opções do desenvolvedor, ligue "Depuração USB".',
      ),
    ]);
  }
  final list = [
    for (final (i, d) in found.indexed)
      '${i + 1}. ${d.model ?? 'modelo desconhecido'}'
          '${d.state == 'device' ? '' : ' (não autorizado ou sem resposta)'}',
  ].join('\n  ');
  final at = wanted == null
      ? (found.length == 1 ? 1 : null)
      : int.tryParse(wanted);
  if (at == null || at < 1 || at > found.length) {
    throw NotReady([
      Problem(
        wanted == null
            ? 'Há mais de um aparelho ligado, e eu não escolho por você.'
            : 'Não existe o aparelho "$wanted" na lista.',
        'Rode de novo com --aparelho e o número:\n  $list',
      ),
    ]);
  }
  final chosen = found[at - 1];
  if (chosen.state == 'no permissions') {
    throw const NotReady([
      Problem(
        'O Linux não deixa o seu usuário falar com o celular.',
        'Instale as regras de USB do Android (no Ubuntu ou Debian, '
            '`android-sdk-platform-tools-common`; no Arch, `android-udev`) e '
            'ligue o cabo de novo.',
      ),
    ]);
  }
  if (chosen.state != 'device') {
    throw const NotReady([
      Problem(
        'O celular ainda não autorizou este PC.',
        'Desbloqueie o celular e aceite "Permitir depuração USB?". Se o aviso '
            'não aparecer, solte e ligue o cabo de novo.',
      ),
    ]);
  }
  return chosen.serial;
}

/// Confere o celular, só lendo.
Future<List<Problem>> checkPhone(Adb adb, DeviceInfo info) async {
  final battery = await readBatteryLevel(adb);
  final saving = await adb.read('settings get global low_power', check: false);
  final disk = (await adb.read('df /data', check: false)).trim().split('\n');
  final columns = disk.last.trim().split(RegExp(r'\s+'));
  final freeKb = columns.length > 3 ? int.tryParse(columns[3]) : null;
  return [
    if (info.emulator)
      const Problem(
        'Isto é um emulador.',
        'O tempo dele não diz nada sobre um celular. Ligue um de verdade.',
      ),
    if (info.sdk < 24)
      Problem(
        'O Android ${info.android} é antigo demais.',
        'O app de teste precisa do Android 7 ou mais novo.',
      ),
    if (!{'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(info.abi))
      const Problem(
        'O processador deste aparelho não é suportado pelo Flutter.',
        'Use outro aparelho.',
      ),
    if (await readLocked(adb))
      const Problem(
        'A tela do celular está bloqueada ou apagada.',
        'Desbloqueie, deixe a tela acesa e rode de novo.',
      ),
    if (battery != null && battery < 30)
      Problem(
        'A bateria está em $battery%.',
        'Carregue até pelo menos 30%: com pouca carga, o celular fica lento.',
      ),
    if (freeKb != null && freeKb < 500000)
      const Problem(
        'O celular tem menos de 500 MB livres.',
        'Libere espaço e rode de novo.',
      ),
    if (saving.trim() == '1')
      const Problem(
        'A economia de energia está ligada.',
        'Ela deixa o celular mais lento. Melhor desligar antes de medir.',
        blocking: false,
      ),
  ];
}
