import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../device/adb.dart';
import '../device/device.dart';
import 'command_failure.dart';

/// `--serial` (padrão: `ANDROID_SERIAL` ou o único aparelho do `adb devices`).
void addSerialOption(ArgParser parser) => parser.addOption(
  'serial',
  help:
      'Serial do aparelho no adb (padrão: ANDROID_SERIAL ou o único '
      'conectado).',
);

/// Scripts de `readers/device/` empurrados para o aparelho.
Map<String, String> benchScripts(String readersDir) => {
  for (final name in const ['gestures.sh', 'open_warm.sh'])
    p.join(readersDir, 'device', name): name,
};

/// [AdbDevice] do serial pedido (ou do único conectado).
Future<AdbDevice> adbDeviceFor(
  String? serial, {
  required Clock clock,
  String? readersDir,
  String? cpuSensor,
}) async {
  var s = serial ?? Platform.environment['ANDROID_SERIAL'];
  if (s == null) {
    final all = await Adb().devices();
    if (all.length != 1) {
      throw CommandFailure(
        all.isEmpty
            ? 'Nenhum aparelho no adb.'
            : 'Mais de um aparelho no adb (${all.join(', ')}); use --serial.',
      );
    }
    s = all.single;
  }
  return AdbDevice(
    Adb(serial: s),
    cpuSensor: cpuSensor,
    clock: clock,
  )..scripts = readersDir == null ? const {} : benchScripts(readersDir);
}
