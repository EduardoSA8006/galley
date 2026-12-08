// Condições do aparelho (§9.1): instantâneo gravado na sessão e ajustes
// reversíveis (instantâneo antes, restauração depois).
//
// O aparelho é o celular pessoal do usuário: nada que identifique o aparelho
// ou o usuário (serial, `android_id`, endereços, nomes de rede, contas, apps
// instalados) vai para os arquivos da campanha, que são versionados.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../config/campaign_config.dart' show hostPackagePrefix;
import 'adb.dart' show shQuote;
import 'device.dart';

/// Um ajuste `settings put <namespace> <key> <value>`.
final class SettingSpec {
  const SettingSpec(this.namespace, this.key, this.value);

  /// `global`, `system` ou `secure`.
  final String namespace;
  final String key;
  final String value;

  /// Chave no instantâneo: `<namespace>/<key>`.
  String get id => '$namespace/$key';
}

/// Os ajustes da §9.1 que o adb alcança.
final class SettingsPlan {
  const SettingsPlan(this.entries);

  final List<SettingSpec> entries;

  /// Plano da campanha. `stay_on_while_plugged_in 2` = `svc power stayon usb`
  /// (a mesma chave que o `svc` grava, restaurável pelo instantâneo).
  /// `zen_mode 1` = "Não perturbe" só prioridade; `ui_night_mode 1` = tema
  /// claro (os dois aplicados por `cmd`, ver [settingCommand]). Brilho manual
  /// e fixo; tela apagando só depois de 30 min; Play Protect sem verificar
  /// instalações pelo adb. Sem `show_touches`: o círculo
  /// não aparece para toques do `input` (sonda do toque); o instante do toque
  /// vem do trace só-`input`.
  static const SettingsPlan campaign = SettingsPlan([
    SettingSpec('global', 'window_animation_scale', '0'),
    SettingSpec('global', 'transition_animation_scale', '0'),
    SettingSpec('global', 'animator_duration_scale', '1'),
    SettingSpec('system', 'screen_brightness_mode', '0'),
    SettingSpec('system', 'screen_brightness', '128'),
    SettingSpec('system', 'screen_off_timeout', '1800000'),
    SettingSpec('global', 'zen_mode', '1'),
    SettingSpec('secure', 'ui_night_mode', '1'),
    SettingSpec('global', 'stay_on_while_plugged_in', '2'),
    // Play Protect (autorizado pelo usuário, Task 18): sem a verificação de
    // instalações pelo adb, o `adb install` não para no diálogo "Enviar o
    // app para uma verificação de segurança?". Só durante a sessão; o
    // `--restore` devolve o original (no A13, a chave não existia).
    SettingSpec('global', 'verifier_verify_adb_installs', '0'),
  ]);
}

/// `cmd uimode night` por valor de `secure/ui_night_mode`.
const Map<String, String> _uiModeByValue = {
  '0': 'auto',
  '1': 'no',
  '2': 'yes',
  '3': 'custom',
};

/// `cmd notification set_dnd` por valor de `global/zen_mode`.
const Map<String, String> _dndByValue = {
  '0': 'off',
  '1': 'priority',
  '2': 'none',
  '3': 'alarms',
};

/// Comando que leva a chave [id] (`<namespace>/<key>`) ao valor [value]
/// (`null` = a chave não existia → `settings delete`).
///
/// Duas chaves não aceitam `settings put` direto: o `ZenModeHelper` desfaz
/// escrita externa em `global/zen_mode` (vai por `cmd notification set_dnd`)
/// e `secure/ui_night_mode` só troca o tema na hora por `cmd uimode night`
/// (que também grava a chave).
String settingCommand(String id, String? value) {
  final (ns, key) = splitSettingId(id);
  if (value == null) return 'settings delete $ns $key';
  if (id == 'secure/ui_night_mode' && _uiModeByValue.containsKey(value)) {
    return 'cmd uimode night ${_uiModeByValue[value]}';
  }
  if (id == 'global/zen_mode' && _dndByValue.containsKey(value)) {
    return 'cmd notification set_dnd ${_dndByValue[value]}';
  }
  return 'settings put $ns $key ${shQuote(value)}';
}

/// `<namespace>/<key>` conferido (o instantâneo vem de arquivo: nada de
/// texto arbitrário no shell do aparelho).
(String, String) splitSettingId(String id) {
  final m = RegExp(r'^(global|system|secure)/([A-Za-z0-9_.]+)$').firstMatch(id);
  if (m == null) throw FormatException('chave de configuração inválida', id);
  return (m.group(1)!, m.group(2)!);
}

/// `settings get` de cada chave do plano → valor original (`null` = a chave
/// não existia).
Future<Map<String, String?>> snapshotSettings(
  Device d,
  SettingsPlan plan,
) async {
  final out = <String, String?>{};
  for (final e in plan.entries) {
    final v = (await d.shell('settings get ${e.namespace} ${e.key}')).trim();
    out[e.id] = v == 'null' ? null : v;
  }
  return out;
}

/// Aplica o plano.
Future<void> applySettings(Device d, SettingsPlan plan) async {
  for (final e in plan.entries) {
    await d.shell(settingCommand(e.id, e.value));
  }
}

/// Devolve cada chave ao valor do instantâneo: o original, ou
/// `settings delete` para a que não existia antes.
Future<void> restoreSettings(Device d, Map<String, String?> snapshot) async {
  for (final e in snapshot.entries) {
    await d.shell(settingCommand(e.key, e.value));
  }
}

/// Chaves do plano cujo valor atual difere do instantâneo (conferência da
/// restauração).
Future<List<String>> settingsDifferingFrom(
  Device d,
  Map<String, String?> snapshot,
) async {
  final out = <String>[];
  for (final e in snapshot.entries) {
    final (ns, key) = splitSettingId(e.key);
    final v = (await d.shell('settings get $ns $key')).trim();
    if ((v == 'null' ? null : v) != e.value) out.add('${e.key}=$v');
  }
  return out;
}

/// Marcador **no aparelho** de que há ajustes da campanha aplicados, com os
/// valores ORIGINAIS (`snapshot`), a campanha e a sessão. É a trava que vale
/// entre campanhas e sobrevive a `results/` apagado: o `doctor` recusa aplicar
/// com ele presente, e só o `--restore` (que restaura a partir dele) o apaga.
/// A pasta `/data/local/tmp/bench` nunca é apagada inteira pelo driver.
const String deviceMarkerPath = '$deviceBenchDir/settings-applied.json';

/// Lê o marcador; `null` se não existe. Marcador ilegível lança
/// [FormatException] (nunca é tratado como ausente).
Future<Map<String, Object?>?> readDeviceMarker(Device d) async {
  final out = (await d.shell('cat $deviceMarkerPath 2>/dev/null || true'))
      .trim();
  if (out.isEmpty) return null;
  final Object? j;
  try {
    j = jsonDecode(out);
  } on FormatException {
    throw FormatException('marcador $deviceMarkerPath ilegível', out);
  }
  if (j is! Map || j['snapshot'] is! Map) {
    throw FormatException('marcador $deviceMarkerPath sem snapshot', out);
  }
  return j.cast<String, Object?>();
}

/// Grava o marcador e confere lendo de volta.
Future<void> writeDeviceMarker(Device d, Map<String, Object?> marker) async {
  final text = jsonEncode(marker);
  await d.shell(
    "mkdir -p $deviceBenchDir && printf '%s' ${shQuote(text)} > "
    '$deviceMarkerPath',
  );
  final back = await readDeviceMarker(d);
  if (back == null || jsonEncode(back) != text) {
    throw StateError('marcador $deviceMarkerPath não foi gravado');
  }
}

Future<void> deleteDeviceMarker(Device d) => d.shell('rm -f $deviceMarkerPath');

/// Instantâneo (`<namespace>/<key>` → original) guardado no marcador.
Map<String, String?> markerSnapshot(Map<String, Object?> marker) =>
    (marker['snapshot']! as Map).cast<String, String?>();

/// `settings list <ns>` → mapa (linhas `chave=valor`).
Map<String, String> parseSettingsList(String out) => {
  for (final line in out.split('\n'))
    if (line.contains('='))
      line.substring(0, line.indexOf('=')).trim(): line
          .substring(line.indexOf('=') + 1)
          .trimRight(),
};

/// Lista de permissão (Task 18, correção 1): as únicas chaves do
/// `settings list` que saem nos arquivos versionados da campanha
/// (`conditions.json`, `settings-list-before.json`, `restore.json`). São as
/// que o harness altera ([SettingsPlan.campaign]) e as condições que o
/// `doctor` e o relatório conferem; os valores delas não identificam ninguém.
/// Nenhuma outra chave sai, nem como hash (um `sha256` simples de nome de
/// app, conta ou rede se reverte por dicionário).
const Set<String> committedSettingKeys = {
  // Plano da campanha (alterado e restaurado).
  'global/window_animation_scale',
  'global/transition_animation_scale',
  'global/animator_duration_scale',
  'system/screen_brightness_mode',
  'system/screen_brightness',
  'system/screen_off_timeout',
  'global/zen_mode',
  'secure/ui_night_mode',
  'global/stay_on_while_plugged_in',
  'global/verifier_verify_adb_installs',
  // Condições conferidas (§9.1, doctor e relatório).
  'system/show_touches',
  'system/pointer_location',
  'global/airplane_mode_on',
  'global/wifi_on',
  'global/bluetooth_on',
  'global/low_power',
  'global/restricted_device_performance',
  'global/adaptive_battery_management_enabled',
  'global/adb_enabled',
  'global/adb_wifi_enabled',
  'global/development_settings_enabled',
  'system/font_scale',
  'secure/display_density_forced',
  'system/peak_refresh_rate',
  'system/min_refresh_rate',
  'secure/refresh_rate_mode',
  'system/haptic_feedback_enabled',
  'system/sound_effects_enabled',
  'secure/accessibility_enabled',
  'global/package_verifier_user_consent',
  'global/upload_apk_enable',
};

/// [settings] (`<namespace>/<chave>` → valor) reduzido a
/// [committedSettingKeys].
Map<String, String> committedSettings(Map<String, String> settings) => {
  for (final e in settings.entries)
    if (committedSettingKeys.contains(e.key)) e.key: e.value,
};

/// `settings list global|system|secure` em claro, `<namespace>/<chave>` →
/// valor. Só para uso local: o que vai para o git passa por
/// [committedSettings].
Future<Map<String, String>> settingsListAll(Device d) async {
  final out = <String, String>{};
  for (final ns in const ['global', 'system', 'secure']) {
    final list = parseSettingsList(await d.shell('settings list $ns'));
    for (final e in list.entries) {
      out['$ns/${e.key}'] = e.value;
    }
  }
  return out;
}

/// Impressão digital do `settings list` inteiro (`sha256` de cada valor),
/// para conferir a restauração. Fica **fora do git** (pasta `local/` da
/// sessão, ignorada): no versionado vai só [committedSettings].
Future<Map<String, String>> settingsFingerprint(Device d) async =>
    fingerprintOf(await settingsListAll(d));

/// `sha256` de cada valor de [settings].
Map<String, String> fingerprintOf(Map<String, String> settings) => {
  for (final e in settings.entries)
    e.key: sha256.convert(utf8.encode(e.value)).toString(),
};

/// Subpasta da sessão que fica fora do git (`results/**/local/`).
const String localSessionDir = 'local';

/// Diferenças entre dois [settingsFingerprint]: chaves novas, sumidas ou com
/// valor trocado.
List<String> fingerprintDiff(Map<String, String> a, Map<String, String> b) {
  final keys = {...a.keys, ...b.keys}.toList()..sort();
  return [
    for (final k in keys)
      if (!a.containsKey(k))
        '+ $k'
      else if (!b.containsKey(k))
        '- $k'
      else if (a[k] != b[k])
        '~ $k',
  ];
}

/// Linhas `chave=valor` de `getprop` (`[k]: [v]`).
Map<String, String> parseGetprop(String out) => {
  for (final m in RegExp(
    r'^\[([^\]]+)\]: \[([^\]]*)\]',
    multiLine: true,
  ).allMatches(out))
    m.group(1)!: m.group(2)!,
};

/// Propriedades que descrevem o aparelho e o software, sem identificá-lo.
bool _relevantProp(String k) =>
    !k.contains('serial') &&
    (k.startsWith('ro.product.') ||
        k.startsWith('ro.build.') ||
        k.startsWith('ro.system.build.') ||
        k.startsWith('ro.vendor.build.') ||
        k.startsWith('ro.board.') ||
        k.startsWith('ro.soc.') ||
        k.startsWith('ro.hardware') ||
        k.startsWith('ro.sf.') ||
        k.startsWith('ro.surface_flinger.') ||
        k.startsWith('ro.hwui.') ||
        k.startsWith('debug.hwui.') ||
        k.startsWith('dalvik.vm.') ||
        k == 'ro.config.low_ram' ||
        k == 'ro.zygote' ||
        k == 'persist.sys.locale');

/// Zonas térmicas: linhas `<zona> <tipo> <temp>`.
Map<String, Map<String, String>> parseThermalZones(String out) => {
  for (final line in out.split('\n'))
    if (line.trim().split(RegExp(r'\s+')) case [
      final zone,
      final type,
      final temp,
    ])
      zone: {'type': type, 'temp': temp},
};

/// Comando que lista as zonas térmicas (`<zona> <tipo> <temp>`).
const String thermalZonesCommand =
    r'for z in /sys/class/thermal/thermal_zone*; do '
    r'echo ${z##*/} $(cat $z/type) $(cat $z/temp 2>/dev/null || echo -); done';

/// Instantâneo das condições (§9.1) → JSON da sessão.
///
/// `ps -A` entra só como contagens e os processos dos hosts (os nomes dos
/// apps do usuário ficam de fora); `settings list` só nas chaves de
/// [committedSettingKeys].
Future<Map<String, Object?>> captureConditions(Device d) async {
  final props = parseGetprop(await d.shell('getprop'));
  final allowed = committedSettings(await settingsListAll(d));
  final settings = <String, Object?>{
    for (final ns in const ['global', 'system', 'secure'])
      ns: {
        for (final e in allowed.entries)
          if (e.key.startsWith('$ns/')) e.key.substring(ns.length + 1): e.value,
      },
  };
  final ps = await d.shell('ps -A -o USER,NAME');
  final psLines = ps.split('\n').skip(1).where((l) => l.trim().isNotEmpty);
  return {
    'capturedAt': DateTime.now().toUtc().toIso8601String(),
    'getprop': {
      for (final e in props.entries)
        if (_relevantProp(e.key)) e.key: e.value,
    },
    'settings': settings,
    'webviewupdate': await d.shell('dumpsys webviewupdate'),
    'battery': await d.shell('dumpsys battery'),
    'thermalservice': await d.shell('dumpsys thermalservice'),
    'thermalZones': parseThermalZones(await d.shell(thermalZonesCommand)),
    'meminfo': await d.shell('cat /proc/meminfo'),
    'ps': {
      'processes': psLines.length,
      'appProcesses': psLines
          .where((l) => RegExp(r'^u\d+_a\d+\s').hasMatch(l))
          .length,
      'benchProcesses': [
        for (final l in psLines)
          if (l.contains(hostPackagePrefix))
            l.trim().split(RegExp(r'\s+')).last,
      ],
    },
  };
}
