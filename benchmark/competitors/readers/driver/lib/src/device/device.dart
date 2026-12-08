// Camada de aparelho (C2): o que o orquestrador (Task 17) usa do celular.
//
// Toda ação devolve o instante do relógio do aparelho (`date +%s%N` na mesma
// chamada de `adb shell`, logo antes da ação), que vira `TimelineEvent`. O
// toque de sincronia grava também o instante **depois** da injeção
// (`syncAfter`, obrigatório no `alignTimeline`).

import 'dart:async';
import 'dart:math' as math;

import '../analysis/ink.dart' show Rect;
import '../analysis/timeline.dart' show TimelineEvent, alignmentMarginMs;
import 'adb.dart';

/// Relógio do driver (F14): toda espera recebe um, para os testes não
/// dormirem.
abstract interface class Clock {
  int nowMs();
  Future<void> delay(Duration d);
}

/// Relógio de verdade (parede do PC).
final class SystemClock implements Clock {
  const SystemClock();

  @override
  int nowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<void> delay(Duration d) => Future<void>.delayed(d);
}

/// Pasta de trabalho do driver no aparelho (gravável pelo `shell`).
const String deviceBenchDir = '/data/local/tmp/bench';

/// Pasta `files` do app (a `getExternalFilesDir(null)` da activity); [pkg]
/// conferido por [requireBenchPackage].
String appFilesDir(String pkg) =>
    '/sdcard/Android/data/${requireBenchPackage(pkg)}/files';

/// Leitura de temperatura e de teto de frequência.
final class ThermalReading {
  const ThermalReading({
    required this.cpuC,
    required this.battC,
    required this.thermalStatus,
    required this.scalingMaxFreqKhz,
    required this.cpuinfoMaxFreqKhz,
    this.scalingByPolicy = const {},
    this.cpuinfoByPolicy = const {},
  });

  factory ThermalReading.fromJson(Map<String, Object?> j) => ThermalReading(
    cpuC: (j['cpuC']! as num).toDouble(),
    battC: (j['battC']! as num).toDouble(),
    thermalStatus: j['thermalStatus']! as int,
    scalingMaxFreqKhz: j['scalingMaxFreqKhz']! as int,
    cpuinfoMaxFreqKhz: j['cpuinfoMaxFreqKhz']! as int,
    scalingByPolicy: ((j['scalingByPolicy'] ?? const {}) as Map)
        .cast<String, int>(),
    cpuinfoByPolicy: ((j['cpuinfoByPolicy'] ?? const {}) as Map)
        .cast<String, int>(),
  );

  final double cpuC;
  final double battC;

  /// `Thermal Status` do `dumpsys thermalservice` (0 = sem restrição).
  final int thermalStatus;

  /// Menor `scaling_max_freq` entre as políticas de CPU (o teto que o
  /// estrangulamento baixa).
  final int scalingMaxFreqKhz;

  /// Menor `cpuinfo_max_freq` entre as políticas (o teto de hardware).
  final int cpuinfoMaxFreqKhz;

  /// `policyN` → `scaling_max_freq` (kHz).
  final Map<String, int> scalingByPolicy;

  /// `policyN` → `cpuinfo_max_freq` (kHz).
  final Map<String, int> cpuinfoByPolicy;

  Map<String, Object?> toJson() => {
    'cpuC': cpuC,
    'battC': battC,
    'thermalStatus': thermalStatus,
    'scalingMaxFreqKhz': scalingMaxFreqKhz,
    'cpuinfoMaxFreqKhz': cpuinfoMaxFreqKhz,
    'scalingByPolicy': scalingByPolicy,
    'cpuinfoByPolicy': cpuinfoByPolicy,
  };
}

/// Estado da bateria (`dumpsys battery`).
final class Battery {
  const Battery({
    required this.levelPct,
    required this.tempC,
    required this.plugged,
  });

  final int levelPct;
  final double tempC;

  /// Fontes ligadas (`ac`, `usb`, `wireless`); vazio = descarregando.
  final List<String> plugged;

  Map<String, Object?> toJson() => {
    'levelPct': levelPct,
    'tempC': tempC,
    'plugged': plugged,
  };
}

/// `am start -W`: instante antes da ação e o `TotalTime` informado.
typedef AmStart = ({int deviceNs, int amStartTotalMs});

/// Instantes antes (`sync`) e depois (`syncAfter`) do toque de sincronia.
final class SyncStamp {
  const SyncStamp(this.beforeNs, this.afterNs);

  final int beforeNs;
  final int afterNs;

  /// Largura do intervalo em que a injeção caiu (= `uncertaintyMs` do
  /// `VideoTimeline`).
  double get uncertaintyMs => (afterNs - beforeNs) / 1e6;

  List<TimelineEvent> get events => [
    TimelineEvent('sync', beforeNs),
    TimelineEvent('syncAfter', afterNs),
  ];

  /// Pausa mínima entre o fim do toque de sincronia e a ação seguinte
  /// (`amStart`): maior que a incerteza + 2 quadros (`alignmentMarginMs`), com
  /// [slackMs] de folga. Sem ela, o limite inferior do segmento seguinte
  /// (`toVideoMs − margem`) poderia cair antes do próprio toque.
  Duration pauseAfter({int slackMs = 200}) => Duration(
    milliseconds: (uncertaintyMs + alignmentMarginMs).ceil() + slackMs,
  );

  /// Tempo mínimo de tela parada antes de `back`/`stop`: o quadro final
  /// estável precisa de `stableHoldMs` sem mudança dentro do segmento, que o
  /// alinhamento conservador encurta em até incerteza + 2 quadros.
  Duration holdBeforeEnd(int stableHoldMs, {int slackMs = 200}) => Duration(
    milliseconds:
        stableHoldMs + (uncertaintyMs + alignmentMarginMs).ceil() + slackMs,
  );
}

/// Argumentos do `gestures.sh`.
final class GestureScriptArgs {
  const GestureScriptArgs({
    required this.kind,
    required this.count,
    required this.cadenceMs,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.durationMs,
    this.log = '$deviceBenchDir/gestures.log',
    this.firstIndex = 0,
  });

  /// `turn` ou `scroll` (só vai para o log).
  final String kind;
  final int count;
  final int cadenceMs;
  final int x1;
  final int y1;
  final int x2;
  final int y2;
  final int durationMs;

  /// Arquivo do log no aparelho.
  final String log;

  /// Índice do primeiro gesto (`gesture-<firstIndex + i>`): o orquestrador
  /// roda um gesto por chamada, com a espera de página estável entre eles.
  final int firstIndex;

  /// Argumentos já conferidos e prontos para o shell do aparelho (o
  /// [firstIndex] só entra quando ≠ 0).
  List<String> get argv => [
    shQuote(requireToken(kind, 'kind')),
    '$count',
    '$cadenceMs',
    '$x1',
    '$y1',
    '$x2',
    '$y2',
    '$durationMs',
    shQuote(requireDeviceLog(log)),
    if (firstIndex != 0) '$firstIndex',
  ];
}

/// Caminho de log no aparelho: arquivo direto em [deviceBenchDir].
String requireDeviceLog(String path) {
  const dir = '$deviceBenchDir/';
  if (!path.startsWith(dir)) {
    throw ArgumentError.value(path, 'log', 'fora de $deviceBenchDir');
  }
  requireDeviceName(path.substring(dir.length), 'log');
  return path;
}

/// As três saídas que o `appPids` (Task 13) lê.
typedef AppProcessesDump = ({
  String ps,
  String activityProcesses,
  String services,
});

/// O que o orquestrador usa do aparelho.
abstract interface class Device {
  /// Comando cru (`adb shell`): condições, ajustes, `doctor`.
  Future<String> shell(String command);
  Future<void> push(String local, String remote);
  Future<void> pull(String remote, String local);
  Future<void> install(String apk);
  Future<void> uninstall(String pkg);

  Future<void> forceStop(String pkg);
  Future<void> pmClear(String pkg);

  /// `am start -W -n <pkg>/.MainActivity --es book … --es mode … --ez autoOpen …`.
  Future<AmStart> start(
    String pkg, {
    String? book,
    required String mode,
    bool autoOpen = false,
  });

  /// Pressão parada (`input swipe x y x y ms`) → instante antes.
  Future<int> press(int x, int y, {int ms = 80});

  /// [press] com o instante também depois da injeção (toque de sincronia).
  Future<SyncStamp> syncPress(int x, int y, {int ms = 80});

  Future<int> back();
  Future<int?> pid(String pkg);

  /// Inicia o `screenrecord` em segundo plano no aparelho → instante antes.
  Future<int> startScreenrecord(
    String name, {
    String size = '540x1204',
    int bitRate = 8000000,
  });

  /// Para o `screenrecord` (SIGINT), espera fechar o MP4 e o puxa para
  /// [localDir] → (instante antes, arquivo local).
  Future<({int deviceNs, String file})> stopScreenrecord(String localDir);

  /// Inicia o Perfetto com a configuração de texto [configLocal] → instante.
  Future<int> startPerfetto(String configLocal, String name);
  Future<({int deviceNs, String file})> stopPerfetto(String localDir);

  /// Roda o `gestures.sh` e devolve o log `gesture-<i> <ns>` como eventos.
  Future<List<TimelineEvent>> runGestureScript(GestureScriptArgs a);

  /// `true` se o último `runGestureScript` não conseguiu escrever no
  /// `trace_marker` (SELinux): o trace do Perfetto fica sem marcadores e o
  /// orquestrador anota isso na execução.
  bool get traceMarkerDenied;

  /// `dumpsys meminfo <pid>` → (instante antes, saída).
  Future<({int deviceNs, String dump})> meminfo(int pid);
  Future<AppProcessesDump> appProcesses(String pkg);
  Future<String> procStat(int pid);
  Future<ThermalReading> thermals();
  Future<Battery> battery();

  /// Captura PNG puxada para [localPath].
  Future<String> screencap(String localPath);

  /// `md5` das linhas da ROI no `screencap` cru, calculado no aparelho.
  Future<String> roiHash(Rect roiPx);
}

/// Primeira linha só com dígitos (`date +%s%N`).
int parseDeviceNs(String out) {
  for (final line in out.split('\n')) {
    final t = line.trim();
    if (RegExp(r'^\d{10,}$').hasMatch(t)) return int.parse(t);
  }
  throw FormatException('sem instante (date +%s%N) na saída', out);
}

/// Todos os instantes (linhas só com dígitos), em ordem.
List<int> parseAllDeviceNs(String out) => [
  for (final line in out.split('\n'))
    if (RegExp(r'^\d{10,}$').hasMatch(line.trim())) int.parse(line.trim()),
];

/// Log do `gestures.sh`/`open_warm.sh`: linhas `<nome> <ns>`.
List<TimelineEvent> parseEventLog(String log) => [
  for (final m in RegExp(
    r'^(\S+) (\d{10,})\s*$',
    multiLine: true,
  ).allMatches(log))
    TimelineEvent(m.group(1)!, int.parse(m.group(2)!)),
];

/// Temperatura de um sensor do HAL térmico (`dumpsys thermalservice`).
typedef HalTemperature = ({String name, int type, double value});

/// Tipo `TYPE_CPU` do `android.os.Temperature`.
const int halTypeCpu = 0;

/// Seção "Current temperatures from HAL" do `dumpsys thermalservice` (ou,
/// sem ela, "Cached temperatures"). Sem root, as zonas de
/// `/sys/class/thermal` não são legíveis no A13; o HAL é a fonte.
List<HalTemperature> parseHalTemperatures(String dump) {
  final re = RegExp(
    r'Temperature\{mValue=(-?[\d.]+), mType=(\d+), mName=([^,]+),',
  );
  List<HalTemperature> section(String title) {
    final i = dump.indexOf(title);
    if (i < 0) return const [];
    final rest = dump.substring(i + title.length);
    final end = RegExp(r'^\S', multiLine: true).firstMatch(rest);
    final body = end == null ? rest : rest.substring(0, end.start);
    return [
      for (final m in re.allMatches(body))
        (
          name: m.group(3)!,
          type: int.parse(m.group(2)!),
          value: double.parse(m.group(1)!),
        ),
    ];
  }

  final hal = section('Current temperatures from HAL:');
  return hal.isNotEmpty ? hal : section('Cached temperatures:');
}

/// Sensor de CPU do HAL: o primeiro com `mType=0` (no A13, `AP`).
String? pickCpuSensor(String thermalserviceDump) =>
    parseHalTemperatures(thermalserviceDump)
        .where((t) => t.type == halTypeCpu)
        .firstOrNull
        ?.name;

/// Lê a saída de [AdbDevice.thermalsCommand]: o `dumpsys thermalservice`
/// (`Thermal Status` e a temperatura do sensor [cpuSensor]; nulo = o
/// primeiro sensor de CPU), `batt <décimos de °C>` e
/// `freq <política> <scaling_max_freq> <cpuinfo_max_freq>`.
ThermalReading parseThermals(String out, {String? cpuSensor}) {
  final temps = parseHalTemperatures(out);
  final cpu = temps
      .where(
        (t) => cpuSensor == null ? t.type == halTypeCpu : t.name == cpuSensor,
      )
      .firstOrNull
      ?.value;
  final status = RegExp(
    r'^Thermal Status:\s*(\d+)',
    multiLine: true,
  ).firstMatch(out)?.group(1);
  double? batt;
  final scaling = <String, int>{};
  final cpuinfo = <String, int>{};
  for (final raw in out.split('\n')) {
    final f = raw.trim().split(RegExp(r'\s+'));
    if (f.length == 2 && f[0] == 'batt') batt = double.parse(f[1]) / 10;
    if (f.length == 4 && f[0] == 'freq') {
      scaling[f[1]] = int.parse(f[2]);
      cpuinfo[f[1]] = int.parse(f[3]);
    }
  }
  if (cpu == null || batt == null || status == null || scaling.isEmpty) {
    throw FormatException('leitura térmica incompleta', out);
  }
  return ThermalReading(
    cpuC: cpu,
    battC: batt,
    thermalStatus: int.parse(status),
    scalingMaxFreqKhz: scaling.values.reduce(math.min),
    cpuinfoMaxFreqKhz: cpuinfo.values.reduce(math.min),
    scalingByPolicy: scaling,
    cpuinfoByPolicy: cpuinfo,
  );
}

/// `dumpsys battery` → [Battery].
Battery parseBattery(String dump) {
  int field(String name) {
    final m = RegExp(
      '^\\s*$name:\\s*(-?\\d+)',
      multiLine: true,
    ).firstMatch(dump);
    if (m == null) throw FormatException('dumpsys battery sem $name', dump);
    return int.parse(m.group(1)!);
  }

  bool on(String name) => RegExp(
    '^\\s*$name powered:\\s*true',
    multiLine: true,
    caseSensitive: false,
  ).hasMatch(dump);

  return Battery(
    levelPct: field('level'),
    tempC: field('temperature') / 10,
    plugged: [
      if (on('AC')) 'ac',
      if (on('USB')) 'usb',
      if (on('Wireless')) 'wireless',
    ],
  );
}

/// Primeiro `TotalTime: <ms>` do `am start -W`.
int parseTotalTime(String out) {
  final m = RegExp(r'TotalTime:\s*(\d+)').firstMatch(out);
  if (m == null) throw FormatException('am start -W sem TotalTime', out);
  return int.parse(m.group(1)!);
}

/// `AdbDevice`: o [Device] de verdade, por `adb shell`.
final class AdbDevice implements Device {
  AdbDevice(this.adb, {this.cpuSensor, this.clock = const SystemClock()});

  final Adb adb;

  /// Sensor de CPU do HAL térmico (`AP` no A13), escolhido no `doctor` e
  /// gravado no `campaign.json`; nulo = o primeiro com `mType=0`.
  String? cpuSensor;
  final Clock clock;

  /// Cabeçalho e largura do `screencap` cru (sondados na 1ª `roiHash`).
  ({int header, int width, int height})? _raw;
  int? _screenrecordPid;
  String? _screenrecordFile;
  int? _perfettoPid;
  String? _perfettoFile;
  bool _scriptsPushed = false;

  /// Scripts empurrados para [deviceBenchDir] antes do primeiro gesto
  /// (local → nome no aparelho); quem cria o `AdbDevice` informa onde estão.
  Map<String, String> scripts = const {};

  static const _now = 'date +%s%N';

  @override
  Future<String> shell(String command) => adb.shell(command);

  @override
  Future<void> push(String local, String remote) => adb.push(local, remote);

  @override
  Future<void> pull(String remote, String local) => adb.pull(remote, local);

  @override
  Future<void> install(String apk) => adb.install(apk);

  @override
  Future<void> uninstall(String pkg) => adb.uninstall(pkg);

  @override
  Future<void> forceStop(String pkg) async {
    requireBenchPackage(pkg);
    await adb.shell('am force-stop ${requireBenchPackage(pkg)}');
  }

  @override
  Future<void> pmClear(String pkg) async {
    requireBenchPackage(pkg);
    final out = await adb.shell('pm clear ${shQuote(pkg)}');
    if (!out.contains('Success')) {
      throw AdbFailure(['shell', 'pm clear $pkg'], 0, out);
    }
  }

  /// Linha do `am start` (sem o `date`).
  static String amStartCommand(
    String pkg, {
    String? book,
    required String mode,
    bool autoOpen = false,
  }) => [
    'am start -W -n ${shQuote('${requireBenchPackage(pkg)}/.MainActivity')}',
    if (book != null) '--es book ${shQuote(requireToken(book, 'book'))}',
    '--es mode ${shQuote(requireToken(mode, 'mode'))}',
    '--ez autoOpen $autoOpen',
  ].join(' ');

  @override
  Future<AmStart> start(
    String pkg, {
    String? book,
    required String mode,
    bool autoOpen = false,
  }) async {
    requireBenchPackage(pkg);
    final cmd = amStartCommand(pkg, book: book, mode: mode, autoOpen: autoOpen);
    final out = await adb.shell('$_now; $cmd');
    return (deviceNs: parseDeviceNs(out), amStartTotalMs: parseTotalTime(out));
  }

  @override
  Future<int> press(int x, int y, {int ms = 80}) async =>
      parseDeviceNs(await adb.shell('$_now; input swipe $x $y $x $y $ms'));

  @override
  Future<SyncStamp> syncPress(int x, int y, {int ms = 80}) async {
    final out = await adb.shell('$_now; input swipe $x $y $x $y $ms; $_now');
    final ns = parseAllDeviceNs(out);
    if (ns.length != 2) {
      throw FormatException('toque de sincronia sem os dois instantes', out);
    }
    return SyncStamp(ns[0], ns[1]);
  }

  @override
  Future<int> back() async =>
      parseDeviceNs(await adb.shell('$_now; input keyevent 4'));

  @override
  Future<int?> pid(String pkg) async {
    final out = await adb.shell('pidof ${shQuote(pkg)} || true');
    final first = out.trim().split(RegExp(r'\s+')).first;
    return int.tryParse(first);
  }

  @override
  Future<int> startScreenrecord(
    String name, {
    String size = '540x1204',
    int bitRate = 8000000,
  }) async {
    if (_screenrecordPid != null) {
      throw StateError('screenrecord já está gravando');
    }
    final file = shQuote('$deviceBenchDir/${requireDeviceName(name)}.mp4');
    if (!RegExp(r'^\d+x\d+$').hasMatch(size)) {
      throw ArgumentError.value(size, 'size', 'esperado <w>x<h>');
    }
    final out = await adb.shell(
      'mkdir -p $deviceBenchDir; rm -f $file; $_now; '
      'screenrecord --size $size --bit-rate $bitRate $file '
      '>/dev/null 2>&1 & echo pid \$!',
    );
    _screenrecordPid = int.parse(
      RegExp(r'pid (\d+)').firstMatch(out)!.group(1)!,
    );
    _screenrecordFile = file;
    return parseDeviceNs(out);
  }

  /// SIGINT/SIGTERM em [pid] e espera o processo sair (até ~10 s).
  Future<int> _stopBackground(int pid, String signal) async {
    final ns = parseDeviceNs(await adb.shell('$_now; kill -$signal $pid'));
    for (var i = 0; i < 50; i++) {
      final alive = await adb.shell(
        'kill -0 $pid 2>/dev/null && echo vivo || echo fim',
      );
      if (alive.trim() == 'fim') return ns;
      await clock.delay(const Duration(milliseconds: 200));
    }
    throw StateError('processo $pid não terminou depois de $signal');
  }

  @override
  Future<({int deviceNs, String file})> stopScreenrecord(
    String localDir,
  ) async {
    final pid = _screenrecordPid;
    final remote = _screenrecordFile;
    if (pid == null || remote == null) {
      throw StateError('screenrecord não está gravando');
    }
    _screenrecordPid = null;
    _screenrecordFile = null;
    final ns = await _stopBackground(pid, 'INT');
    final local = '$localDir/${remote.split('/').last}';
    await adb.pull(remote, local);
    await adb.shell('rm -f ${shQuote(remote)}');
    return (deviceNs: ns, file: local);
  }

  @override
  Future<int> startPerfetto(String configLocal, String name) async {
    if (_perfettoPid != null) throw StateError('perfetto já está gravando');
    requireDeviceName(name);
    final cfg = shQuote('$deviceBenchDir/$name.pbtx');
    final trace = shQuote('/data/misc/perfetto-traces/$name.pftrace');
    await adb.shell('mkdir -p $deviceBenchDir');
    await adb.push(configLocal, '$deviceBenchDir/$name.pbtx');
    // A configuração vai pela entrada padrão: o `perfetto` não lê arquivos de
    // /data/local/tmp no Android 12+ (SELinux).
    final out = await adb.shell(
      'rm -f $trace; $_now; '
      'cat $cfg | perfetto --background --txt -c - -o $trace',
    );
    final pids = RegExp(r'^\s*(\d{1,7})\s*$', multiLine: true).allMatches(out);
    if (pids.isEmpty) {
      throw FormatException('perfetto --background sem pid', out);
    }
    _perfettoPid = int.parse(pids.last.group(1)!);
    _perfettoFile = '/data/misc/perfetto-traces/$name.pftrace';
    return parseDeviceNs(out);
  }

  @override
  Future<({int deviceNs, String file})> stopPerfetto(String localDir) async {
    final pid = _perfettoPid;
    final remote = _perfettoFile;
    if (pid == null || remote == null) {
      throw StateError('perfetto não está gravando');
    }
    _perfettoPid = null;
    _perfettoFile = null;
    final ns = await _stopBackground(pid, 'TERM');
    final local = '$localDir/${remote.split('/').last}';
    await adb.pull(remote, local);
    return (deviceNs: ns, file: local);
  }

  Future<void> _pushScripts() async {
    if (_scriptsPushed) return;
    await adb.shell('mkdir -p $deviceBenchDir');
    for (final e in scripts.entries) {
      await adb.push(e.key, '$deviceBenchDir/${requireDeviceName(e.value)}');
    }
    _scriptsPushed = true;
  }

  @override
  bool traceMarkerDenied = false;

  @override
  Future<List<TimelineEvent>> runGestureScript(GestureScriptArgs a) async {
    await _pushScripts();
    final argv = a.argv;
    final log = shQuote(requireDeviceLog(a.log));
    final out = await adb.shell(
      'rm -f $log; sh $deviceBenchDir/gestures.sh ${argv.join(' ')}; '
      'cat $log',
    );
    traceMarkerDenied = RegExp(
      r'^marker-denied\s*$',
      multiLine: true,
    ).hasMatch(out);
    return parseEventLog(out);
  }

  @override
  Future<({int deviceNs, String dump})> meminfo(int pid) async {
    final out = await adb.shell('$_now; dumpsys meminfo $pid');
    final nl = out.indexOf('\n');
    return (
      deviceNs: parseDeviceNs(out),
      dump: nl < 0 ? '' : out.substring(nl + 1),
    );
  }

  @override
  Future<AppProcessesDump> appProcesses(String pkg) async => (
    ps: await adb.shell('ps -A -o USER,PID,PPID,NAME'),
    activityProcesses: await adb.shell(
      'dumpsys activity processes ${shQuote(pkg)}',
    ),
    services: await adb.shell('dumpsys activity services'),
  );

  @override
  Future<String> procStat(int pid) => adb.shell('cat /proc/$pid/stat');

  /// Comando de [thermals] (uma chamada de `adb shell`).
  static const String thermalsCommand =
      'dumpsys thermalservice; '
      'echo batt \$(dumpsys battery | sed -n "s/^ *temperature: //p"); '
      'for p in /sys/devices/system/cpu/cpufreq/policy*; do '
      'echo freq \${p##*/} \$(cat \$p/scaling_max_freq) '
      '\$(cat \$p/cpuinfo_max_freq); done';

  @override
  Future<ThermalReading> thermals() async =>
      parseThermals(await adb.shell(thermalsCommand), cpuSensor: cpuSensor);

  @override
  Future<Battery> battery() async =>
      parseBattery(await adb.shell('dumpsys battery'));

  @override
  Future<String> screencap(String localPath) async {
    const remote = '$deviceBenchDir/screencap.png';
    await adb.shell('mkdir -p $deviceBenchDir; screencap -p $remote');
    await adb.pull(remote, localPath);
    await adb.shell('rm -f $remote');
    return localPath;
  }

  /// Sonda o `screencap` cru: tamanho da tela (`wm size`, física) e bytes do
  /// cabeçalho (total − largura × altura × 4).
  Future<({int header, int width, int height})> _probeRaw() async {
    final cached = _raw;
    if (cached != null) return cached;
    final out = await adb.shell('wm size; screencap | wc -c');
    final size = RegExp(r'Physical size:\s*(\d+)x(\d+)').firstMatch(out);
    final total = RegExp(r'^\s*(\d+)\s*$', multiLine: true).firstMatch(out);
    if (size == null || total == null) {
      throw FormatException('não deu para sondar o screencap', out);
    }
    final w = int.parse(size.group(1)!);
    final h = int.parse(size.group(2)!);
    final header = int.parse(total.group(1)!) - w * h * 4;
    if (header < 0 || header > 64) {
      throw FormatException('cabeçalho do screencap inesperado ($header)', out);
    }
    return _raw = (header: header, width: w, height: h);
  }

  /// Comando da [roiHash] para o `screencap` cru sondado.
  static String roiHashCommand(
    Rect roi, {
    required int header,
    required int width,
  }) {
    final start = header + roi.top * width * 4 + 1;
    final bytes = roi.height * width * 4;
    return 'screencap | tail -c +$start | head -c $bytes | md5sum';
  }

  @override
  Future<String> roiHash(Rect roiPx) async {
    final raw = await _probeRaw();
    final roi = roiPx.clip(raw.width, raw.height);
    final out = await adb.shell(
      roiHashCommand(roi, header: raw.header, width: raw.width),
    );
    final hash = out.trim().split(RegExp(r'\s+')).first;
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(hash)) {
      throw FormatException('md5sum inesperado', out);
    }
    return hash;
  }
}
