/// O que se registra do aparelho: só campos que não identificam a unidade.
library;

import 'package:galley_device_meter/src/core/adb.dart';

/// Modelo e sistema de um aparelho.
typedef DeviceInfo = ({
  String manufacturer,
  String model,

  /// Versão do Android (`14`) e da API (`34`).
  String android,
  int sdk,

  /// Arquitetura principal.
  String abi,

  /// Emulador só serve para testar a ferramenta. Não vai no resultado.
  bool emulator,
});

/// Lê a descrição do aparelho.
Future<DeviceInfo> readDeviceInfo(Adb adb) async {
  Future<String> prop(String name) async =>
      (await adb.read('getprop $name')).trim();
  return (
    manufacturer: await prop('ro.product.manufacturer'),
    model: await prop('ro.product.model'),
    android: await prop('ro.build.version.release'),
    sdk: int.tryParse(await prop('ro.build.version.sdk')) ?? 0,
    abi: await prop('ro.product.cpu.abi'),
    emulator:
        await prop('ro.kernel.qemu') == '1' ||
        await prop('ro.boot.qemu') == '1' ||
        {'goldfish', 'ranchu'}.contains(await prop('ro.hardware')),
  );
}

/// Os campos de [info] que vão no resultado.
Map<String, Object?> deviceJson(DeviceInfo info) => {
  'manufacturer': info.manufacturer,
  'model': info.model,
  'android': info.android,
  'sdk': info.sdk,
  'abi': info.abi,
};

/// Carga da bateria, em %, ou `null` se o aparelho não diz.
Future<int?> readBatteryLevel(Adb adb) async => int.tryParse(
  RegExp(
        r'^\s*level:\s*(\d+)',
        multiLine: true,
      ).firstMatch(await adb.read('dumpsys battery', check: false))?[1] ??
      '',
);
