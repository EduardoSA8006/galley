import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../analysis/ink.dart' show Rect;
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../device/conditions.dart';
import '../device/device.dart';
import '../device/thermal_gate.dart';
import '../analysis/input_touches.dart';
import '../analysis/trace_processor.dart' show loadPerfettoSql;
import '../paths.dart';
import '../run/run_analysis.dart' show MediaSource;
import '../run/runner.dart' show defaultMedia;
import '../run/scenarios.dart' show traceSettle;
import 'campaign_command.dart' show expectedDevice;
import 'command_failure.dart';
import 'device_options.dart';

/// Confere se uma ferramenta do PC está disponível.
typedef ToolCheck = Future<bool> Function(String tool);

/// Ferramentas do PC que a campanha usa.
const List<String> requiredTools = [
  'adb',
  'ffmpeg',
  'ffprobe',
  'apkanalyzer',
  'trace_processor_shell',
];

/// O que só a interface do One UI faz e o `doctor` não confere (anunciado ao
/// usuário antes da primeira sessão de medição). RAM Plus, "Proteger
/// bateria" e economia de energia o `doctor` lê pelo adb (ver [runDoctor]).
const List<String> oneUiManualChecks = [
  'hosts em "Apps que nunca hibernam" (Bateria > Limites de uso em segundo '
      'plano)',
  'atualização automática da Galaxy Store e da Play Store desligadas',
  'bateria adaptativa e "Otimização automática" desligadas (Assistência do '
      'aparelho)',
];

/// Confere aparelho, condições e ferramentas; grava a sessão.
final class DoctorCommand extends Command<int> {
  /// [root] é a pasta `readers/`; [device] e [tools] substituem o aparelho e
  /// as ferramentas (testes).
  DoctorCommand({
    this._root,
    this._device,
    this._tools,
    this._transport,
    Clock? clock,
  }) : _clock = clock ?? const SystemClock() {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addFlag(
        'restore',
        negatable: false,
        help: 'Restaura as configurações da última sessão aberta.',
      )
      ..addOption(
        'session-kind',
        allowed: ['usb', 'wifi'],
        help:
            'usb (medição válida) ou wifi (compilar e sondar); padrão: o '
            'transporte do adb.',
      )
      ..addOption(
        'rest-minutes',
        defaultsTo: '0',
        help:
            'Mede a temperatura de repouso da sessão por N minutos '
            '(10 na campanha; 0 = não mede).',
      );
    addSerialOption(argParser);
  }

  final Directory? _root;
  final Device Function()? _device;
  final ToolCheck? _tools;
  final String? _transport;
  final Clock _clock;

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Confere aparelho, condições e ferramentas; grava a sessão.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final campaignDir = p.join(readers, 'results', args['campaign'] as String);
    final Device d;
    final String transport;
    if (_device != null) {
      d = _device();
      transport = _transport ?? 'usb';
    } else {
      final adb = await adbDeviceFor(
        args['serial'] as String?,
        clock: _clock,
        readersDir: readers,
      );
      d = adb;
      transport = adb.adb.isWifi ? 'wifi' : 'usb';
    }

    if (args['restore'] as bool) {
      final diff = await runRestore(
        d: d,
        campaignDir: campaignDir,
        say: stdout.writeln,
      );
      return diff.planKeys.isEmpty ? 0 : 1;
    }

    final out = await runDoctor(
      d: d,
      campaignDir: campaignDir,
      cfg: CampaignConfig.load(p.join(readers, 'campaign.yaml')),
      kind: (args['session-kind'] as String?) ?? transport,
      transport: transport,
      tools: _tools ?? (t) => defaultToolCheck(t, readers),
      clock: _clock,
      restMinutes: int.parse(args['rest-minutes'] as String),
      // Com aparelho injetado (testes) o probe não roda: ele lê os
      // arquivos puxados de verdade.
      mediaProbe: _device != null
          ? null
          : (d) => probeVideoAndInput(
              d,
              readersDir: readers,
              media: defaultMedia(
                CampaignConfig.load(p.join(readers, 'campaign.yaml')),
                readers,
              ),
              clock: _clock,
            ),
      say: stdout.writeln,
    );
    return out.failures.isEmpty ? 0 : 1;
  }
}

/// Procura [tool] no `PATH` (e o `apkanalyzer` no SDK, o
/// `trace_processor_shell` no `.tools/` do driver).
Future<bool> defaultToolCheck(String tool, String readersDir) async {
  if (tool == 'trace_processor_shell') {
    final tools = Directory(p.join(readersDir, '.tools'));
    if (tools.existsSync() &&
        tools.listSync().any(
          (f) => p.basename(f.path).startsWith('trace_processor_shell'),
        )) {
      return true;
    }
  }
  if (tool == 'apkanalyzer') {
    final sdk =
        Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'];
    if (sdk != null &&
        File(p.join(sdk, 'cmdline-tools', 'latest', 'bin', 'apkanalyzer'))
            .existsSync()) {
      return true;
    }
  }
  final r = await Process.run('which', [tool]);
  return r.exitCode == 0;
}

/// Barras de sistema lidas dos insets do `dumpsys window`: fundo da barra de
/// status e topo da de navegação (sem ela, [screenHeight]).
({int statusBottom, int navTop}) parseSystemBars(
  String dumpsysWindow, {
  required int screenHeight,
}) {
  var status = 0;
  var nav = screenHeight;
  final re = RegExp(
    r'InsetsSource id=\S+ type=(statusBars|navigationBars) '
    r'frame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\] visible=true',
  );
  for (final m in re.allMatches(dumpsysWindow)) {
    final top = int.parse(m.group(3)!);
    final bottom = int.parse(m.group(5)!);
    if (m.group(1) == 'statusBars') {
      if (bottom > status) status = bottom;
    } else if (top > 0 && top < nav) {
      nav = top;
    }
  }
  return (statusBottom: status, navTop: nav);
}

/// `wm size` → (largura, altura) físicas.
({int width, int height}) parseWmSize(String out) {
  final m = RegExp(r'Physical size:\s*(\d+)x(\d+)').firstMatch(out);
  if (m == null) throw FormatException('wm size inesperado', out);
  return (width: int.parse(m.group(1)!), height: int.parse(m.group(2)!));
}

/// A tela fora das barras de sistema (onde o relógio não muda nada).
Future<Rect> screenOutsideBars(Device d) async {
  final size = parseWmSize(await d.shell('wm size'));
  final bars = parseSystemBars(
    await d.shell('dumpsys window'),
    screenHeight: size.height,
  );
  return Rect(
    0,
    bars.statusBottom,
    size.width,
    bars.navTop - bars.statusBottom,
  );
}

/// Resultado do [runDoctor].
final class DoctorOutcome {
  const DoctorOutcome({
    required this.session,
    required this.failures,
    required this.warnings,
    required this.manual,
  });

  final int session;
  final List<String> failures;
  final List<String> warnings;
  final List<String> manual;
}

Map<String, Object?> _readJson(String path) =>
    (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, Object?>();

void _writeJson(String path, Object? value) {
  File(path).parent.createSync(recursive: true);
  File(
    path,
  ).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(value)}\n');
}

/// Abre a sessão `sessions.length + 1` em [campaignDir], grava condições e
/// configurações em `sessions/<n>/`, aplica o [SettingsPlan] e confere as
/// pré-condições da §9. Recusa (sem tocar no aparelho) se o modelo não for o
/// esperado. Falhas de pré-condição não lançam: vão em `failures` (o
/// comando sai com 1), e as configurações continuam aplicadas até o
/// `--restore`.
Future<DoctorOutcome> runDoctor({
  required Device d,
  required String campaignDir,
  required CampaignConfig cfg,
  required String kind,
  required String transport,
  required ToolCheck tools,
  required Clock clock,
  int restMinutes = 0,
  SettingsPlan plan = SettingsPlan.campaign,
  Future<List<String>> Function(Device d)? mediaProbe,
  void Function(String) say = _quiet,
}) async {
  final infoPath = p.join(campaignDir, 'campaign.json');
  if (!File(infoPath).existsSync()) {
    throw CommandFailure('$infoPath não existe; rode `campaign init` antes.');
  }
  final model = (await d.shell('getprop ro.product.model')).trim();
  if (model != expectedDevice['model']) {
    throw CommandFailure(
      'Aparelho errado: $model (esperado ${expectedDevice['model']}).',
    );
  }

  final failures = <String>[];
  final warnings = <String>[];
  for (final t in requiredTools) {
    if (!await tools(t)) {
      // O `trace_processor_shell` é baixado pelo próprio driver (Task 11).
      (t == 'trace_processor_shell' ? warnings : failures).add(
        'ferramenta ausente: $t',
      );
    }
  }

  // Trava autoritativa no aparelho: vale entre campanhas e sobrevive a
  // `results/` apagado.
  final marker = await readDeviceMarker(d);
  if (marker != null) {
    throw CommandFailure(
      'O aparelho já tem ajustes de campanha aplicados (campanha '
      '${marker['campaign']}, sessão ${marker['session']}; $deviceMarkerPath). '
      'Rode `doctor --campaign ${marker['campaign']} --restore` antes.',
    );
  }

  final info = CampaignInfo.load(infoPath);
  if (info.sessions.isNotEmpty) {
    // Sessão anterior com ajustes aplicados e sem restauração: um novo
    // instantâneo gravaria os valores da campanha como "originais".
    final prev = p.join(campaignDir, 'sessions', '${info.sessions.last.n}');
    if (File(p.join(prev, 'settings-before.json')).existsSync() &&
        !File(p.join(prev, 'restore.json')).existsSync()) {
      throw CommandFailure(
        'A sessão ${info.sessions.last.n} ainda não foi restaurada; rode '
        '`doctor --restore` antes de abrir outra.',
      );
    }
  }
  final n = info.sessions.length + 1;
  final dir = p.join(campaignDir, 'sessions', '$n');
  if (Directory(dir).existsSync()) {
    throw CommandFailure('$dir já existe; campaign.json fora de sincronia.');
  }
  final startedAt = DateTime.now().toUtc();
  info.addSession(SessionInfo(n: n, kind: kind, startedAt: startedAt));
  info.save(infoPath);
  say('Sessão $n ($kind) em $dir');

  final conditions = await captureConditions(d);
  _writeJson(p.join(dir, 'conditions.json'), conditions);
  // Versionado: só a lista de permissão, em claro. O `settings list`
  // inteiro (hash de cada valor) fica em `local/`, fora do git, só para
  // conferir a restauração.
  final settingsBefore = await settingsListAll(d);
  _writeJson(
    p.join(dir, 'settings-list-before.json'),
    committedSettings(settingsBefore),
  );
  _writeJson(
    p.join(dir, localSessionDir, 'settings-list-full.json'),
    fingerprintOf(settingsBefore),
  );
  // O original vai para o disco antes de qualquer `put`.
  final snapshot = await snapshotSettings(d, plan);
  _writeJson(p.join(dir, 'settings-before.json'), snapshot);
  await writeDeviceMarker(d, {
    'campaign': p.basename(campaignDir),
    'session': n,
    'createdAt': startedAt.toIso8601String(),
    'snapshot': snapshot,
  });
  try {
    await applySettings(d, plan);
  } catch (_) {
    await restoreSettings(d, snapshot);
    if ((await settingsDifferingFrom(d, snapshot)).isEmpty) {
      await deleteDeviceMarker(d);
    }
    rethrow;
  }
  try {
    return await _afterApply(
      d: d,
      dir: dir,
      n: n,
      kind: kind,
      transport: transport,
      model: model,
      startedAt: startedAt,
      info: info,
      infoPath: infoPath,
      cfg: cfg,
      plan: plan,
      clock: clock,
      restMinutes: restMinutes,
      conditions: conditions,
      failures: failures,
      warnings: warnings,
      mediaProbe: mediaProbe,
      say: say,
    );
  } finally {
    say(
      'Ajustes da campanha APLICADOS no aparelho; ao fim da sessão rode '
      '`doctor --campaign ${p.basename(campaignDir)} --restore`.',
    );
  }
}

Future<DoctorOutcome> _afterApply({
  required Device d,
  required String dir,
  required int n,
  required String kind,
  required String transport,
  required String model,
  required DateTime startedAt,
  required CampaignInfo info,
  required String infoPath,
  required CampaignConfig cfg,
  required SettingsPlan plan,
  required Clock clock,
  required int restMinutes,
  required Map<String, Object?> conditions,
  required List<String> failures,
  required List<String> warnings,
  required Future<List<String>> Function(Device d)? mediaProbe,
  required void Function(String) say,
}) async {
  final notApplied = await settingsDifferingFrom(d, {
    for (final e in plan.entries) e.id: e.value,
  });
  for (final k in notApplied) {
    warnings.add('ajuste não aplicado: $k');
  }

  final battery = await d.battery();
  if (battery.levelPct < cfg.thermal.minBatteryPct) {
    failures.add(
      'bateria ${battery.levelPct}% < ${cfg.thermal.minBatteryPct}%',
    );
  }
  final airplane =
      (await d.shell('settings get global airplane_mode_on')).trim() == '1';
  final wifiOn = (await d.shell('settings get global wifi_on')).trim() != '0';
  if (kind == 'usb') {
    if (transport != 'usb') failures.add('sessão usb com adb por $transport');
    if (!airplane) failures.add('modo avião desligado');
    if (wifiOn) failures.add('Wi-Fi ligado');
  } else if (transport != kind) {
    warnings.add('sessão $kind com adb por $transport');
  }
  // Ajustes do One UI que o adb só lê (mudá-los é do usuário): falha numa
  // sessão de medição, aviso numa de sondagem.
  void oneUi(String m) => (kind == 'usb' ? failures : warnings).add(m);
  final powerSaver =
      (await d.shell('settings get global low_power')).trim() == '1';
  if (powerSaver) oneUi('economia de energia ligada');
  final ramPlus = (await d.shell('getprop persist.sys.zram.ram_expand_size'))
      .trim();
  if (ramPlus.isNotEmpty && ramPlus != '0') {
    oneUi('RAM Plus ligada ($ramPlus MB; desligar pede reinício)');
  }
  final protect = RegExp(r'mProtectBatteryMode:\s*(\d+)')
      .firstMatch(await d.shell('dumpsys battery'))
      ?.group(1);
  if (protect != null && protect != '0') oneUi('"Proteger bateria" ligado');

  final thermalDump = await d.shell('dumpsys thermalservice');
  final sensor = pickCpuSensor(thermalDump);
  if (sensor == null) {
    failures.add('nenhum sensor de CPU no HAL térmico');
  } else {
    info.device['cpuThermalSensor'] = sensor;
    if (d is AdbDevice) d.cpuSensor = sensor;
  }
  final rest = await d.thermals();
  final restFreq = {
    for (final pol in rest.scalingByPolicy.keys)
      pol: {
        'scalingMaxFreqKhz': rest.scalingByPolicy[pol],
        'cpuinfoMaxFreqKhz': rest.cpuinfoByPolicy[pol],
      },
  };
  for (final pol in rest.scalingByPolicy.keys) {
    if (rest.scalingByPolicy[pol]! < rest.cpuinfoByPolicy[pol]!) {
      warnings.add(
        '$pol: scaling_max_freq ${rest.scalingByPolicy[pol]} < '
        'cpuinfo_max_freq ${rest.cpuinfoByPolicy[pol]} já em repouso',
      );
    }
  }

  // Tela inicial estática (F18e): fora das barras, duas capturas com 2 s.
  await d.shell('input keyevent KEYCODE_WAKEUP; input keyevent KEYCODE_HOME');
  await clock.delay(const Duration(milliseconds: 1500));
  final homeRoi = await screenOutsideBars(d);
  final h1 = (await d.roiHash(homeRoi)).hash;
  await clock.delay(const Duration(seconds: 2));
  final h2 = (await d.roiHash(homeRoi)).hash;
  final homeStatic = h1 == h2;
  if (!homeStatic) {
    failures.add(
      'tela inicial não está parada: deixe uma página vazia do launcher, '
      'sem widgets, com papel de parede liso (o início frio e a sincronia '
      'dependem disso)',
    );
  }

  // Pré-condições do método de medida (sonda do toque): MP4 com a trilha
  // Winscope e trace com os eventos de entrada.
  final probe = mediaProbe == null ? const <String>[] : await mediaProbe(d);
  failures.addAll(probe);

  RestBaseline? restBaseline;
  if (restMinutes > 0) {
    say('Medindo o repouso por $restMinutes min…');
    restBaseline = await measureBaseline(
      d,
      clock: clock,
      duration: Duration(minutes: restMinutes),
    );
  }

  final webview = RegExp(
    r'Current WebView package \(name, version\): \(([^)]*)\)',
  ).firstMatch('${conditions['webviewupdate']}')?.group(1);
  final getprop = (conditions['getprop']! as Map).cast<String, Object?>();
  final summary = <String, Object?>{
    'transport': transport,
    'model': model,
    'android': getprop['ro.build.version.release'],
    'fingerprint': getprop['ro.build.fingerprint'],
    'webview': ?webview,
    'batteryPct': battery.levelPct,
    'plugged': battery.plugged,
    'airplane': airplane,
    'wifi': wifiOn,
    'powerSaver': powerSaver,
    'ramPlusMb': int.tryParse(ramPlus),
    'protectBatteryMode': ?protect,
    'cpuThermalSensor': ?sensor,
    'restCpuFreq': restFreq,
    restScalingMaxFreqKey: rest.scalingMaxFreqKhz,
    'homeStatic': homeStatic,
    'mediaProbe': mediaProbe == null
        ? 'não rodou'
        : (probe.isEmpty ? 'ok' : probe),
    'files': 'sessions/$n/',
  };
  _writeJson(p.join(dir, 'doctor.json'), {
    'session': n,
    'kind': kind,
    'startedAt': startedAt.toIso8601String(),
    'summary': summary,
    'restReading': rest.toJson(),
    'homeRoi': homeRoi.toJson(),
    'settingsApplied': {for (final e in plan.entries) e.id: e.value},
    'failures': failures,
    'warnings': warnings,
    'manual': oneUiManualChecks,
  });
  info.sessions[info.sessions.length - 1] = SessionInfo(
    n: n,
    kind: kind,
    startedAt: startedAt,
    rest: restBaseline,
    conditions: summary,
  );
  info.save(infoPath);

  for (final f in failures) {
    say('FALHA: $f');
  }
  for (final w in warnings) {
    say('aviso: $w');
  }
  say('Conferir à mão no One UI (o adb não alcança):');
  for (final m in oneUiManualChecks) {
    say('  - $m');
  }
  return DoctorOutcome(
    session: n,
    failures: failures,
    warnings: warnings,
    manual: oneUiManualChecks,
  );
}

void _quiet(String _) {}

/// Grava 2 s de vídeo com o Perfetto só-`input` e dois `KEYCODE_HOME` (já
/// na tela inicial: não mudam nada nem tocam na tela do usuário), e confere as pré-condições do método: o MP4
/// tem a trilha Winscope e o trace tem eventos de entrada. Devolve as falhas.
Future<List<String>> probeVideoAndInput(
  Device d, {
  required String readersDir,
  required MediaSource media,
  required Clock clock,
}) async {
  final tmp = Directory.systemTemp.createTempSync('bench_probe');
  final out = <String>[];
  var tracing = false;
  var recording = false;
  try {
    await d.startPerfetto(
      p.join(readersDir, 'perfetto', 'input_only.pbtxt'),
      'doctor-probe',
    );
    tracing = true;
    await clock.delay(const Duration(milliseconds: 500));
    await d.startScreenrecord('doctor-probe', timeLimitS: 10);
    recording = true;
    await clock.delay(const Duration(milliseconds: 800));
    // Só teclas (o HOME já na tela inicial não muda nada): sem tocar na
    // tela do usuário. A subida do `iq` prova o atrace `input`.
    await d.shell('input keyevent KEYCODE_HOME');
    await d.shell('input keyevent KEYCODE_HOME');
    await clock.delay(const Duration(milliseconds: 800));
    recording = false;
    final String video;
    final String traceFile;
    try {
      video = (await d.stopScreenrecord(tmp.path)).file;
    } finally {
      // O Perfetto para mesmo se parar o vídeo falhar.
      await clock.delay(traceSettle);
      tracing = false;
      traceFile = (await d.stopPerfetto(tmp.path)).file;
    }

    try {
      await media.screenrecordMeta(video);
    } on FormatException catch (e) {
      out.add('MP4 do screenrecord sem a trilha Winscope (${e.message})');
    }
    final rows = parseInjections(
      await media.query(traceFile, loadPerfettoSql('input_inject.sql')),
    );
    if (rows.isEmpty) {
      out.add('trace só-input sem eventos de entrada (atrace input)');
    }
  } finally {
    // Nunca deixa gravação nem trace rodando no aparelho.
    if (recording) await d.stopScreenrecord(tmp.path);
    if (tracing) await d.stopPerfetto(tmp.path);
    tmp.deleteSync(recursive: true);
  }
  return out;
}

/// Resultado do [runRestore].
final class RestoreDiff {
  const RestoreDiff({required this.planKeys, required this.otherKeys});

  /// Chaves do plano que não voltaram ao original.
  final List<String> planKeys;

  /// Demais diferenças de `settings list` entre o começo da sessão e agora
  /// (`+`/`-`/`~ <namespace>/<chave>`; chaves voláteis do sistema aparecem
  /// aqui).
  final List<String> otherKeys;
}

/// Restaura os valores originais. Fonte autoritativa: o marcador no
/// aparelho ([deviceMarkerPath], com a campanha e a sessão que aplicaram);
/// sem ele, a cópia local `settings-before.json` da última sessão de
/// [campaignDir]. Confere as chaves do plano, compara o `settings list` com o
/// do começo (quando a sessão é desta campanha) e fecha a sessão (`endedAt`).
/// O marcador só é apagado quando todas as chaves voltaram.
Future<RestoreDiff> runRestore({
  required Device d,
  required String campaignDir,
  void Function(String) say = _quiet,
}) async {
  final infoPath = p.join(campaignDir, 'campaign.json');
  final info = File(infoPath).existsSync() ? CampaignInfo.load(infoPath) : null;
  final marker = await readDeviceMarker(d);

  // Sessão local correspondente (a do marcador, se for desta campanha).
  SessionInfo? s;
  if (info != null && info.sessions.isNotEmpty) {
    if (marker == null) {
      s = info.sessions.last;
    } else if (marker['campaign'] == p.basename(campaignDir)) {
      s = info.sessions.where((x) => x.n == marker['session']).firstOrNull;
    }
  }
  final dir = s == null ? null : p.join(campaignDir, 'sessions', '${s.n}');
  final localPath = dir == null ? null : p.join(dir, 'settings-before.json');
  final local = localPath != null && File(localPath).existsSync()
      ? _readJson(localPath).cast<String, String?>()
      : null;

  final Map<String, String?> snapshot;
  if (marker != null) {
    snapshot = markerSnapshot(marker);
    say(
      'Restaurando pelo marcador do aparelho (campanha ${marker['campaign']}, '
      'sessão ${marker['session']}).',
    );
    if (local != null && jsonEncode(local) != jsonEncode(snapshot)) {
      say('aviso: a cópia local difere do marcador; vale o marcador.');
    }
  } else if (local != null) {
    snapshot = local;
    say('aviso: sem marcador no aparelho; restaurando pela cópia local.');
  } else {
    throw const CommandFailure(
      'Nada para restaurar: sem marcador no aparelho e sem '
      'settings-before.json local.',
    );
  }

  await restoreSettings(d, snapshot);
  final planKeys = await settingsDifferingFrom(d, snapshot);
  if (planKeys.isEmpty && marker != null) await deleteDeviceMarker(d);
  final now = await settingsListAll(d);
  List<String> diffAgainst(String? path, Map<String, String> current) =>
      path != null && File(path).existsSync()
      ? fingerprintDiff(_readJson(path).cast<String, String>(), current)
      : <String>[];
  // Versionado: só as chaves da lista de permissão.
  final committedKeys = diffAgainst(
    dir == null ? null : p.join(dir, 'settings-list-before.json'),
    committedSettings(now),
  );
  // Local (fora do git): o `settings list` inteiro, só para o terminal.
  // Sem o arquivo local (outra máquina, pasta apagada), a contagem fica
  // desconhecida (`null`) e o terminal avisa: nunca 0 em silêncio.
  final fullPath = dir == null
      ? null
      : p.join(dir, localSessionDir, 'settings-list-full.json');
  final fullKnown = fullPath != null && File(fullPath).existsSync();
  final otherKeys = diffAgainst(fullPath, fingerprintOf(now));
  final endedAt = DateTime.now().toUtc();
  if (dir != null && s != null && info != null) {
    _writeJson(p.join(dir, 'restore.json'), {
      'restoredAt': endedAt.toIso8601String(),
      'source': marker != null ? 'aparelho' : 'local',
      'planKeysNotRestored': planKeys,
      'settingsListDiff': committedKeys,
      'otherSettingsChanged': fullKnown
          ? otherKeys
                .where(
                  (k) => !committedSettingKeys.contains(k.substring(2).trim()),
                )
                .length
          : null,
    });
    final i = info.sessions.indexOf(s);
    info.sessions[i] = SessionInfo(
      n: s.n,
      kind: s.kind,
      startedAt: s.startedAt,
      endedAt: endedAt,
      rest: s.rest,
      conditions: s.conditions,
    );
    info.save(infoPath);
    say('Sessão ${s.n} restaurada.');
  } else {
    say('Aparelho restaurado (sessão fora desta campanha ou sem results/).');
  }
  for (final k in planKeys) {
    say('FALHA: não voltou ao original: $k');
  }
  if (!fullKnown) {
    say(
      'aviso: sem ${fullPath ?? 'local/settings-list-full.json'}: as '
      'chaves fora da lista de permissão não foram conferidas '
      '(otherSettingsChanged: null).',
    );
  }
  if (otherKeys.isNotEmpty) {
    say('Outras diferenças no settings list (voláteis?):');
    for (final k in otherKeys) {
      say('  $k');
    }
  }
  return RestoreDiff(planKeys: planKeys, otherKeys: otherKeys);
}
