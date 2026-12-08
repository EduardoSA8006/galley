// Cenários da §10.9 no aparelho (C2): cada função roda uma execução e devolve
// os brutos ([RunOutcome]); a medida sai do `run_analysis.dart`, igual no
// `run` e no `analyze`.
//
// Toda ação grava o REALTIME do aparelho (`TimelineEvent`). Nas execuções
// com vídeo (A, C, E-video) roda junto um Perfetto só-`input`
// (`input_only.pbtxt`): o MP4 traz o BOOTTIME de cada quadro (trilha
// Winscope) e o trace, o instante exato de cada toque injetado (sonda do
// toque); não há toque de sincronia. Esperas: tela parada antes de
// `back`/`stop` (`holdBeforeEnd`) e página estável antes de cada gesto
// (`waitStable`, registrada em `stableWaits`, nunca durante a janela medida
// de um gesto: a primeira leitura só vem `cadenceMs` depois do swipe).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../analysis/apk_size.dart';
import '../analysis/app_processes.dart';
import '../analysis/ink.dart' show Rect;
import '../analysis/timeline.dart';
import '../build/build_host.dart' show ProcessRunner;
import '../config/campaign_config.dart';
import '../device/device.dart';
import '../device/stable_wait.dart';
import 'calibration_file.dart';

/// Sessão pausada (portão fechado além de `maxWaitS`, bateria abaixo do
/// mínimo): o `run` sai com [exitCode] 3 e a mensagem "sessão pausada".
final class SessionPaused implements Exception {
  const SessionPaused(this.reason);

  final String reason;

  int get exitCode => 3;

  @override
  String toString() => 'sessão pausada: $reason';
}

/// Dados da execução para o `runs.csv` (sessão, rodada, posição…).
final class RunMeta {
  const RunMeta({
    required this.session,
    required this.round,
    required this.orderPos,
    required this.readerVersion,
    required this.timestamp,
    this.battLevel,
    this.charging,
  });

  factory RunMeta.fromJson(Map<String, Object?> j) => RunMeta(
    session: j['session']! as int,
    round: j['round']! as int,
    orderPos: j['orderPos']! as int,
    readerVersion: j['readerVersion']! as String,
    timestamp: DateTime.parse(j['timestamp']! as String),
    battLevel: j['battLevel'] as int?,
    charging: j['charging'] as bool?,
  );

  final int session;
  final int round;
  final int orderPos;
  final String readerVersion;
  final DateTime timestamp;
  final int? battLevel;
  final bool? charging;

  Map<String, Object?> toJson() => {
    'session': session,
    'round': round,
    'orderPos': orderPos,
    'readerVersion': readerVersion,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'battLevel': battLevel,
    'charging': charging,
  };
}

/// Uma espera de página estável, com o rótulo e o instante (relógio do PC)
/// em que começou (carry 3: registrar quando a `roiHash` roda).
final class LabeledWait {
  const LabeledWait(this.label, this.startMs, this.wait);

  factory LabeledWait.fromJson(Map<String, Object?> j) => LabeledWait(
    j['label']! as String,
    j['startMs']! as int,
    StableWait.fromJson(j),
  );

  final String label;
  final int startMs;
  final StableWait wait;

  Map<String, Object?> toJson() => {
    'label': label,
    'startMs': startMs,
    ...wait.toJson(),
  };
}

/// Brutos de uma execução (`raw/<run_id>.events.json`): a linha do tempo e
/// tudo o que foi lido no aparelho e não sai do vídeo nem do trace.
final class RunOutcome {
  RunOutcome({
    required this.runId,
    required this.scenario,
    required this.host,
    required this.book,
  });

  factory RunOutcome.fromJson(Map<String, Object?> j) {
    List<int> ints(Object? v) => [
      for (final x in (v ?? const []) as List) x as int,
    ];
    final o = RunOutcome(
      runId: j['runId']! as String,
      scenario: Scenario.parse(j['scenario']! as String),
      host: j['host']! as String,
      book: j['book']! as String,
    );
    o.meta = j['meta'] == null
        ? null
        : RunMeta.fromJson((j['meta']! as Map).cast<String, Object?>());
    o.events.addAll([
      for (final e in j['events']! as List)
        TimelineEvent.fromJson((e as Map).cast<String, Object?>()),
    ]);
    o.stableWaits.addAll([
      for (final e in (j['stableWaits'] ?? const []) as List)
        LabeledWait.fromJson((e as Map).cast<String, Object?>()),
    ]);
    o.videos.addAll([
      for (final v in (j['videos'] ?? const []) as List) v as String,
      if (j['video'] != null) j['video']! as String,
    ]);
    o.trace = j['trace'] as String?;
    o.amStartTotalMs = j['amStartTotalMs'] as int?;
    o.pidsStart = ints(j['pidsStart']);
    o.pidsEnd = ints(j['pidsEnd']);
    final ap = j['appPids'] as Map?;
    o.appPids = ap == null
        ? null
        : (own: ints(ap['own']), isolated: ints(ap['isolated']));
    o.appPidsError = j['appPidsError'] as String?;
    o.meminfo = {
      for (final e in ((j['meminfo'] ?? const {}) as Map).entries)
        int.parse(e.key as String): e.value as String,
    };
    o.procStat = ((j['procStat'] ?? const {}) as Map).cast<String, String>();
    o.thermalStart = j['thermalStart'] == null
        ? null
        : ThermalReading.fromJson((j['thermalStart']! as Map).cast());
    o.thermalEnd = j['thermalEnd'] == null
        ? null
        : ThermalReading.fromJson((j['thermalEnd']! as Map).cast());
    o.pmCleared = (j['pmCleared'] as bool?) ?? false;
    o.traceMarkerDenied = (j['traceMarkerDenied'] as bool?) ?? false;
    o.invalidReason = j['invalidReason'] as String?;
    o.gestureKind = j['gestureKind'] as String?;
    o.scriptedDurationMs = j['scriptedDurationMs'] as int?;
    o.extra = ((j['extra'] ?? const {}) as Map).cast<String, Object?>();
    return o;
  }

  static RunOutcome load(String path) => RunOutcome.fromJson(
    (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, Object?>(),
  );

  final String runId;
  final Scenario scenario;

  /// Leitor ou `baseline`.
  final String host;
  final String book;
  RunMeta? meta;

  final List<TimelineEvent> events = [];
  final List<LabeledWait> stableWaits = [];

  /// Nomes dos brutos em `raw/`: os segmentos do vídeo, em ordem (eventos
  /// `record-<k>`/`stop-<k>`), e o trace.
  final List<String> videos = [];
  String? trace;
  int? amStartTotalMs;
  List<int> pidsStart = [];
  List<int> pidsEnd = [];

  /// Processos do app na leitura de memória/CPU (próprios e isolados).
  ({List<int> own, List<int> isolated})? appPids;

  /// Falha ao ligar o renderer ao app (`appPidsDetailed`).
  String? appPidsError;

  /// `dumpsys meminfo <pid>` crus (o `analyze` relê).
  Map<int, String> meminfo = {};

  /// `/proc/<pid>/stat` por rótulo (`start`, `end`).
  Map<String, String> procStat = {};
  ThermalReading? thermalStart;
  ThermalReading? thermalEnd;
  bool pmCleared = false;
  bool traceMarkerDenied = false;

  /// Inválida já na captura (`pid-mudou`, `sem-pagina-estavel`,
  /// `temperatura`, `erro-driver: …`).
  String? invalidReason;

  /// `turn` ou `scroll` (C, D, E).
  String? gestureKind;
  int? scriptedDurationMs;
  Map<String, Object?> extra = {};

  void event(String name, int deviceNs) =>
      events.add(TimelineEvent(name, deviceNs));

  void invalidate(String reason) => invalidReason ??= reason;

  Map<String, Object?> toJson() => {
    'runId': runId,
    'scenario': scenario.cliName,
    'host': host,
    'book': book,
    'meta': meta?.toJson(),
    'events': [for (final e in events) e.toJson()],
    'stableWaits': [for (final w in stableWaits) w.toJson()],
    'videos': videos,
    'trace': trace,
    'amStartTotalMs': amStartTotalMs,
    'pidsStart': pidsStart,
    'pidsEnd': pidsEnd,
    'appPids': appPids == null
        ? null
        : {'own': appPids!.own, 'isolated': appPids!.isolated},
    'appPidsError': appPidsError,
    'meminfo': {for (final e in meminfo.entries) '${e.key}': e.value},
    'procStat': procStat,
    'thermalStart': thermalStart?.toJson(),
    'thermalEnd': thermalEnd?.toJson(),
    'pmCleared': pmCleared,
    'traceMarkerDenied': traceMarkerDenied,
    'invalidReason': invalidReason,
    'gestureKind': gestureKind,
    'scriptedDurationMs': scriptedDurationMs,
    'extra': extra,
  };

  void save(String path) {
    File(path).parent.createSync(recursive: true);
    File(path).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n',
    );
  }
}

/// Contexto de uma execução.
final class RunContext {
  RunContext({
    required this.cfg,
    required this.cal,
    required this.scenario,
    required this.host,
    required this.reader,
    required this.book,
    required this.runId,
    required this.clock,
    required this.rawDir,
    required this.perfettoDir,
    required this.gateAndRest,
    required this.pushBook,
    this.apk,
    this.say,
    this.maxSegmentS = maxScreenrecordS,
  });

  /// `--time-limit` de cada segmento do vídeo (s, < 180).
  final int maxSegmentS;

  /// Troca de segmento quando ele já passou disto: o limite menos o pior
  /// caso de uma espera estável (`stableTimeoutMs`) e 10 s de folga, para o
  /// segmento nunca acabar sozinho no meio do gesto seguinte.
  int get segmentRestartAfterMs =>
      maxSegmentS * 1000 - cfg.thresholds.stableTimeoutMs - 10000;

  /// Primeira captura depois de um gesto (I3): `max(animationMs +
  /// settleQuietMs, 2 s)`.
  int get gestureFirstPollMs => math.max(
    2000,
    ((cal.animationMs(host, book) ?? 0) + cfg.thresholds.settleQuietMs).ceil(),
  );

  final CampaignConfig cfg;
  final CalibrationFile cal;
  final Scenario scenario;

  /// Leitor ou `baseline`.
  final String host;

  /// `null` no `baseline`.
  final ReaderSpec? reader;
  final String book;
  final String runId;
  final Clock clock;

  /// `results/<c>/raw` (vídeos, traces e linhas do tempo).
  final String rawDir;

  /// `readers/perfetto` (configurações `*.pbtxt`).
  final String perfettoDir;

  /// Portão de temperatura + repouso mínimo; devolve a leitura do começo.
  /// Lança [SessionPaused].
  final Future<ThermalReading> Function() gateAndRest;

  /// Empurra de novo o livro (depois do `pm clear`, I2).
  final Future<void> Function() pushBook;

  /// Cenário F: mede o APK do host.
  final Future<Map<String, int>> Function()? apk;
  final void Function(String)? say;

  bool get isBaseline => host == baselineHostId;
  String get pkg => '$hostPackagePrefix.$host';
  Thresholds get t => cfg.thresholds;

  /// Modo do host: `blank` no baseline; `scroll` nos cenários de rolagem e
  /// nos leitores sem paginação; senão `paginated`.
  String get mode {
    if (isBaseline) return 'blank';
    if (scenario == Scenario.eVideo || scenario == Scenario.ePerfetto) {
      return 'scroll';
    }
    return reader!.paginated ? 'paginated' : 'scroll';
  }

  /// ROI da espera de página estável.
  Rect get stableRoi => cal.stableRoi(host, book);

  /// Primeira sondagem da abertura (`firstPollMsFor`, Task 16).
  int get openFirstPollMs =>
      firstPollMsFor(t, medianMs: cal.textStableMedianMs(host, book));

  RunOutcome newOutcome() =>
      RunOutcome(runId: runId, scenario: scenario, host: host, book: book);
}

Future<StableWait> _wait(
  Device d,
  RunContext c,
  RunOutcome o,
  String label, {
  required int firstPollMs,
}) async {
  final start = c.clock.nowMs();
  final w = await waitStable(
    d,
    c.stableRoi,
    firstPollMs: firstPollMs,
    pollMs: c.t.stablePollMs,
    timeoutMs: c.t.stableTimeoutMs,
    clock: c.clock,
  );
  o.stableWaits.add(LabeledWait(label, start, w));
  // Cada captura (`screencap`, ~0,85 s e ~1 s de CPU) entra na linha do
  // tempo, para a análise marcar o gesto em cujo assentamento ela caiu.
  for (final ns in w.captureNs) {
    o.event('capture', ns);
  }
  if (!w.stable) o.invalidate(w.invalidReason!);
  return w;
}

/// Prelúdio uniforme de **todo** host, `baseline` inclusive (I2, I4):
/// `pm clear` → empurra o livro → **uma abertura sem medida** (o mesmo
/// `am start` da medida, até a página estável) → `force-stop`. A abertura
/// medida é, então, "fria" = processo novo com os dados do app já
/// inicializados (banco, preferências, cache de fontes), igual para todos.
/// Sem ela, o `cosmos_epub` abre em branco na primeira vez depois do
/// `pm clear` (fumaça da Task 17) — anotado em `extra['warmup']`, sem
/// invalidar. O portão e o repouso vêm depois (o aquecimento esquenta o
/// aparelho).
Future<void> _prelude(Device d, RunContext c, RunOutcome o) async {
  await d.pmClear(c.pkg);
  await c.pushBook();
  await d.forceStop(c.pkg);
  o.pmCleared = true;
  final am = await d.start(c.pkg, book: c.book, mode: c.mode, autoOpen: true);
  final w = await waitStable(
    d,
    c.stableRoi,
    firstPollMs: c.openFirstPollMs,
    pollMs: c.t.stablePollMs,
    timeoutMs: c.t.stableTimeoutMs,
    clock: c.clock,
  );
  o.extra['warmup'] = {'amStartNs': am.deviceNs, ...w.toJson()};
  await d.forceStop(c.pkg);
}

/// Prelúdio, depois portão e repouso, depois `am kill-all` (A e B).
Future<void> _preludeThenGate(Device d, RunContext c, RunOutcome o) async {
  await _prelude(d, c, o);
  o.thermalStart = await c.gateAndRest();
  await d.shell('am kill-all');
}

/// Tela inicial do launcher (estática, conferida pelo `doctor`).
Future<void> _home(Device d, RunContext c) async {
  await d.shell('input keyevent KEYCODE_HOME');
  await c.clock.delay(const Duration(milliseconds: 1500));
}

/// Processos e `dumpsys meminfo` do app → `meminfo` (instante do primeiro).
Future<void> _memory(Device d, RunContext c, RunOutcome o) async {
  final dump = await d.appProcesses(c.pkg);
  AppPids pids;
  try {
    pids = appPidsDetailed(
      package: c.pkg,
      ps: dump.ps,
      activityProcesses: dump.activityProcesses,
      services: dump.services,
      expectRenderer: c.reader?.webviewRenderer ?? false,
    );
  } on FormatException catch (e) {
    o.appPidsError = e.message;
    return;
  }
  o.appPids = (
    own: pids.own.toList()..sort(),
    isolated: pids.isolated.toList()..sort(),
  );
  var first = true;
  for (final pid in [...o.appPids!.own, ...o.appPids!.isolated]) {
    final m = await d.meminfo(pid);
    if (first) o.event('meminfo', m.deviceNs);
    first = false;
    o.meminfo[pid] = m.dump;
  }
}

/// Processos do app (sem memória), para os pids extras do `cpu.sql`.
Future<void> _processes(Device d, RunContext c, RunOutcome o) async {
  final dump = await d.appProcesses(c.pkg);
  try {
    final pids = appPidsDetailed(
      package: c.pkg,
      ps: dump.ps,
      activityProcesses: dump.activityProcesses,
      services: dump.services,
      expectRenderer: c.reader?.webviewRenderer ?? false,
    );
    o.appPids = (
      own: pids.own.toList()..sort(),
      isolated: pids.isolated.toList()..sort(),
    );
  } on FormatException catch (e) {
    o.appPidsError = e.message;
  }
}

Future<List<int>> _pid(Device d, RunContext c) async {
  final pid = await d.pid(c.pkg);
  return pid == null ? const [] : [pid];
}

void _checkPids(RunOutcome o) {
  if (o.pidsStart.isEmpty ||
      o.pidsEnd.isEmpty ||
      o.pidsStart.first != o.pidsEnd.first) {
    o.invalidate('pid-mudou');
  }
}

/// Gravação em segmentos (C1): cada `screenrecord` tem `--time-limit`
/// explícito ([RunContext.maxSegmentS], < 180 s) e o orquestrador troca de
/// segmento **entre** gestos — depois da espera estável (a tela parada
/// confirma o fim do assentamento) e 1 s antes do gesto seguinte — quando o
/// segmento já passou de [RunContext.segmentRestartAfterMs]. Os
/// segmentos são costurados pelo BOOTTIME da trilha Winscope; a análise
/// confere que nenhuma lacuna cai na parte medida de um gesto.
final class _Recorder {
  _Recorder(this.d, this.c, this.o);

  final Device d;
  final RunContext c;
  final RunOutcome o;
  int _segment = -1;
  int _segmentStartMs = 0;
  bool _recording = false;

  Future<void> start() async {
    _segment++;
    o.event(
      'record-$_segment',
      await d.startScreenrecord(
        '${c.runId}-s$_segment',
        timeLimitS: c.maxSegmentS,
      ),
    );
    _segmentStartMs = c.clock.nowMs();
    _recording = true;
    if (_segment == 0) o.event('record', o.events.last.deviceNs);
  }

  Future<void> stop() async {
    if (!_recording) return;
    _recording = false;
    final r = await d.stopScreenrecord(c.rawDir);
    o.event('stop-$_segment', r.deviceNs);
    o.videos.add(_moveRaw(r.file, c.rawDir, '${c.runId}-s$_segment.mp4'));
    if (!r.wasRunning) o.invalidate('video-cortado');
  }

  /// Troca de segmento se este já passou do limite (chamado entre gestos).
  Future<void> ensureRoom() async {
    if (c.clock.nowMs() - _segmentStartMs < c.segmentRestartAfterMs) return;
    await stop();
    await start();
    // O 1º quadro do segmento novo sai ~0,3 s depois; o gesto seguinte vem
    // bem depois do intervalo de contaminação (settleQuietMs).
    await c.clock.delay(const Duration(milliseconds: 1000));
  }
}

/// Duração (ms) do Perfetto de uma execução: o pior caso da sequência mais
/// longa, derivado do `campaign.yaml` — cada gesto com a espera estável no
/// teto (`stableTimeoutMs`), o roteiro mais lento e 3 s de folga (troca de
/// segmento, `input`), mais a abertura, a navegação e o fim (4 esperas no
/// teto) e 2 min de margem. Um trace mais curto que a sequência perderia os
/// últimos toques e invalidaria os leitores lentos (`toque-nao-visto`).
int perfettoDurationMs(CampaignConfig cfg) {
  final t = cfg.thresholds;
  final slowest = math.max(cfg.turn.durationMs, cfg.scroll.durationMs);
  final perGesture = t.stableTimeoutMs + slowest + 3000;
  return cfg.gesturesPerSequence * perGesture +
      4 * t.stableTimeoutMs +
      t.stableHoldMs +
      120000;
}

/// [template] (de `perfetto/`) com o `duration_ms` trocado por
/// `max(piso do arquivo, perfettoDurationMs)`. Sem `duration_ms` no arquivo
/// → [FormatException].
String perfettoConfigWithDuration(String template, CampaignConfig cfg) {
  final re = RegExp(r'^duration_ms:[ \t]*(\d+)[ \t]*$', multiLine: true);
  final m = re.firstMatch(template);
  if (m == null) {
    throw const FormatException('config do Perfetto sem duration_ms');
  }
  final ms = math.max(int.parse(m.group(1)!), perfettoDurationMs(cfg));
  return template.replaceFirst(re, 'duration_ms: $ms');
}

/// Inicia o Perfetto com [name] de `perfetto/` e a duração derivada.
Future<int> _startTrace(Device d, RunContext c, String name) async {
  final tmp = Directory.systemTemp.createTempSync('bench_pf');
  try {
    final cfgFile = File(p.join(tmp.path, name))
      ..writeAsStringSync(
        perfettoConfigWithDuration(
          File(p.join(c.perfettoDir, name)).readAsStringSync(),
          c.cfg,
        ),
      );
    return await d.startPerfetto(cfgFile.path, c.runId);
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

/// Cauda do trace da B depois da página estável (Task 18): no A13 o galley
/// segue apresentando a cada ~150 ms por ~5 s depois do texto (o pior caso
/// visto, na abertura e depois das viradas), e o fim da abertura precisa de
/// 1 s parado dentro do trace; 10 s cobrem isso com folga. Sem a parada
/// mesmo assim, a execução sai `sem-fim-quieto`.
const Duration openQuietTail = Duration(seconds: 10);

/// Espera entre o início do `screenrecord` e a primeira ação gravada.
const Duration recordWarmup = Duration(milliseconds: 1500);

/// Espera antes de parar o Perfetto só-`input` (2 flushes periódicos).
const Duration traceSettle = Duration(seconds: 2);

/// Grava o vídeo ([RunOutcome.videos], em segmentos) com o Perfetto
/// só-`input` ([RunOutcome.trace]) e garante os `stop` mesmo com erro. O
/// Perfetto começa antes e para depois do vídeo, para cobrir todos os
/// toques. O evento `stop` é o fim do último segmento.
Future<void> _recording(
  Device d,
  RunContext c,
  RunOutcome o,
  Future<void> Function(_Recorder rec) body,
) async {
  o.event('perfetto', await _startTrace(d, c, 'input_only.pbtxt'));
  final rec = _Recorder(d, c, o);
  var traceStopped = false;
  Future<void> stopTrace() async {
    if (traceStopped) return;
    traceStopped = true;
    final r = await d.stopPerfetto(c.rawDir);
    o.trace = _moveRaw(r.file, c.rawDir, '${c.runId}.pftrace');
  }

  try {
    await c.clock.delay(const Duration(milliseconds: 500));
    await rec.start();
    try {
      // O 1º quadro do `screenrecord` sai 430–620 ms depois do início no A13
      // (Task 18); a ação seguinte (o `am start` do A) espera bem mais que
      // isso, senão o começo da abertura fria cai antes do vídeo.
      await c.clock.delay(recordWarmup);
      await body(rec);
      final hold = o.extra['holdEndMs'] as int?;
      if (hold != null) await c.clock.delay(Duration(milliseconds: hold));
      o.pidsEnd = await _pid(d, c);
    } finally {
      await rec.stop();
      o.event('stop', o.events.last.deviceNs);
    }
    // O SIGTERM não faz o flush final do Perfetto: o flush periódico (1 s,
    // `input_only.pbtxt`) precisa passar depois do último toque.
    await c.clock.delay(traceSettle);
    await stopTrace();
  } finally {
    if (!traceStopped) await stopTrace();
  }
}

/// Move o arquivo puxado para `raw/<nome>` (devolve o nome).
String _moveRaw(String pulled, String rawDir, String name) {
  final f = File(pulled);
  final target = p.join(rawDir, name);
  if (f.existsSync() && p.normalize(f.path) != p.normalize(target)) {
    Directory(rawDir).createSync(recursive: true);
    f.renameSync(target);
  }
  return name;
}

/// **A (C2):** fria e quente na mesma gravação. Prelúdio (aquecimento) →
/// portão e repouso → `am kill-all` → `force-stop` → Perfetto só-`input` →
/// `screenrecord` → [recordWarmup] (1,5 s) → `am start` (`amStart`) → página
/// estável → 5 s → `meminfo` → `back` →
/// casca estável → "Abrir" (`warmPress`) → página estável → tela parada
/// (`stableHoldMs` + 500 ms, no mínimo o `holdBeforeEnd`) → `stop`. O `pid`
/// antes da memória e no fim tem de ser o mesmo. No `baseline`, o mesmo com
/// `mode: blank`.
Future<RunOutcome> runA(Device d, RunContext c) async {
  final o = c.newOutcome();
  await _preludeThenGate(d, c, o);
  await d.forceStop(c.pkg);
  await _home(d, c);
  final btn = c.cal.buttonPoint(c.host, c.book);
  await _recording(d, c, o, (_) async {
    final am = await d.start(c.pkg, book: c.book, mode: c.mode, autoOpen: true);
    o.event('amStart', am.deviceNs);
    o.amStartTotalMs = am.amStartTotalMs;
    if (!(await _wait(
      d,
      c,
      o,
      'open-cold',
      firstPollMs: c.openFirstPollMs,
    )).stable) {
      return;
    }
    // Memória 5 s depois da página estável (§10.6), que também cobre a tela
    // parada antes do `back`.
    final holdMs = holdBeforeEnd(c.t.stableHoldMs).inMilliseconds;
    await c.clock.delay(Duration(milliseconds: math.max(5000, holdMs)));
    o.pidsStart = await _pid(d, c);
    await _memory(d, c, o);
    o.event('back', await d.back());
    if (!(await _wait(
      d,
      c,
      o,
      'shell',
      firstPollMs: c.t.stableMinFirstPollMs,
    )).stable) {
      return;
    }
    o.event('warmPress', await d.press(btn.x, btn.y, ms: c.t.pressMs));
    if (!(await _wait(
      d,
      c,
      o,
      'open-warm',
      firstPollMs: c.openFirstPollMs,
    )).stable) {
      return;
    }
    o.extra['holdEndMs'] = math.max(c.t.stableHoldMs + 500, holdMs);
  });
  _checkPids(o);
  return o;
}

/// **B:** a abertura fria do A com o Perfetto (`open.pbtxt`) e sem vídeo.
/// O fim da abertura sai do próprio trace (análise); `/proc/<pid>/stat` no
/// fim confere a CPU.
Future<RunOutcome> runB(Device d, RunContext c) async {
  final o = c.newOutcome();
  await _preludeThenGate(d, c, o);
  await d.forceStop(c.pkg);
  await _home(d, c);
  o.event(
    'perfetto',
    await d.startPerfetto(p.join(c.perfettoDir, 'open.pbtxt'), c.runId),
  );
  var stopped = false;
  try {
    await c.clock.delay(const Duration(seconds: 1));
    final am = await d.start(c.pkg, book: c.book, mode: c.mode, autoOpen: true);
    o.event('amStart', am.deviceNs);
    o.amStartTotalMs = am.amStartTotalMs;
    if ((await _wait(
      d,
      c,
      o,
      'open-cold',
      firstPollMs: c.openFirstPollMs,
    )).stable) {
      // O fim da abertura é a última apresentação antes de 1 s parada, e
      // esse 1 s tem de estar dentro do trace (`sem-fim-quieto`): cauda de
      // [openQuietTail] depois da página estável.
      await c.clock.delay(openQuietTail);
      o.pidsStart = await _pid(d, c);
      await _processes(d, c, o);
      if (o.pidsStart.isNotEmpty) {
        o.procStat['end'] = await d.procStat(o.pidsStart.first);
      }
      o.pidsEnd = await _pid(d, c);
    }
    // O SIGTERM não faz o flush final: o flush periódico (1 s, open.pbtxt)
    // tem de passar depois da cauda.
    await c.clock.delay(traceSettle);
    stopped = true;
    final r = await d.stopPerfetto(c.rawDir);
    o.event('stop', r.deviceNs);
    o.trace = _moveRaw(r.file, c.rawDir, '${c.runId}.pftrace');
  } finally {
    if (!stopped) await d.stopPerfetto(c.rawDir);
  }
  if (o.invalidReason == null) _checkPids(o);
  return o;
}

/// Abre o livro, espera estável e vai ao começo do primeiro capítulo de
/// texto (`turnsToFirstChapter`); devolve `false` se a execução já caiu.
Future<bool> _openAndNavigate(
  Device d,
  RunContext c,
  RunOutcome o, {
  required bool vertical,
}) async {
  await d.shell('am kill-all');
  await _prelude(d, c, o);
  await d.forceStop(c.pkg);
  final am = await d.start(c.pkg, book: c.book, mode: c.mode, autoOpen: true);
  o.event('amStart', am.deviceNs);
  if (!(await _wait(d, c, o, 'open', firstPollMs: c.openFirstPollMs)).stable) {
    return false;
  }
  final n = c.cal.turnsToFirstChapter(c.host, c.book);
  if (n > 0) {
    // Fora da medida: os eventos desta navegação não entram na linha do
    // tempo.
    await d.runGestureScript(
      _args(c, vertical: vertical, count: n, log: 'nav.log'),
    );
    if (!(await _wait(d, c, o, 'nav', firstPollMs: c.cfg.cadenceMs)).stable) {
      return false;
    }
  }
  return true;
}

GestureScriptArgs _args(
  RunContext c, {
  required bool vertical,
  int count = 1,
  int firstIndex = 0,
  String log = 'gestures.log',
}) {
  final spec = vertical ? c.cfg.scroll : c.cfg.turn;
  final s = vertical
      ? c.cal.scrollSwipe(c.host, c.book, distancePx: spec.distancePx)
      : c.cal.turnSwipe(c.host, c.book, distancePx: spec.distancePx);
  return GestureScriptArgs(
    kind: vertical ? 'scroll' : 'turn',
    count: count,
    cadenceMs: c.cfg.cadenceMs,
    x1: s.x1,
    y1: s.y1,
    x2: s.x2,
    y2: s.y2,
    durationMs: spec.durationMs,
    log: '$deviceBenchDir/$log',
    firstIndex: firstIndex,
  );
}

/// A sequência medida: [gesturesPerSequence] gestos, cada um depois da
/// página estável; um gesto por chamada do `gestures.sh`. A primeira captura
/// depois de um gesto só vem depois de `max(animationMs + settleQuietMs,
/// 2 s)` (I3), e a troca de segmento do vídeo ([rec]) acontece depois da
/// espera, com a tela parada.
Future<void> _sequence(
  Device d,
  RunContext c,
  RunOutcome o, {
  required bool vertical,
  _Recorder? rec,
}) async {
  for (var i = 0; i < c.cfg.gesturesPerSequence; i++) {
    if (!(await _wait(
      d,
      c,
      o,
      'gesture-$i',
      firstPollMs: c.gestureFirstPollMs,
    )).stable) {
      return;
    }
    // Troca de segmento só com a tela confirmada parada (o assentamento do
    // gesto anterior acabou) e longe do DOWN seguinte.
    if (i > 0) await rec?.ensureRoom();
    o.events.addAll(
      await d.runGestureScript(_args(c, vertical: vertical, firstIndex: i)),
    );
    if (d.traceMarkerDenied) o.traceMarkerDenied = true;
  }
}

Future<RunOutcome> _gesturesVideo(
  Device d,
  RunContext c, {
  required bool vertical,
}) async {
  final o = c.newOutcome()
    ..gestureKind = vertical ? 'scroll' : 'turn'
    ..scriptedDurationMs = (vertical ? c.cfg.scroll : c.cfg.turn).durationMs;
  if (!await _openAndNavigate(d, c, o, vertical: vertical)) return o;
  // M12: repouso e portão só agora, depois da navegação.
  o.thermalStart = await c.gateAndRest();
  o.pidsStart = await _pid(d, c);
  await _recording(d, c, o, (rec) async {
    await _sequence(d, c, o, vertical: vertical, rec: rec);
    if (o.invalidReason != null) return;
    if (!(await _wait(
      d,
      c,
      o,
      'end',
      firstPollMs: c.gestureFirstPollMs,
    )).stable) {
      return;
    }
    o.extra['holdEndMs'] = holdBeforeEnd(c.t.stableHoldMs).inMilliseconds;
  });
  _checkPids(o);
  return o;
}

/// **C:** viradas no vídeo (`turn-response`, `turn-settle`).
Future<RunOutcome> runC(Device d, RunContext c) =>
    _gesturesVideo(d, c, vertical: false);

/// **E-video:** rolagem no vídeo (`scroll-response`, `scroll-settle`).
Future<RunOutcome> runEVideo(Device d, RunContext c) =>
    _gesturesVideo(d, c, vertical: true);

Future<RunOutcome> _gesturesPerfetto(
  Device d,
  RunContext c, {
  required bool vertical,
}) async {
  final o = c.newOutcome()
    ..gestureKind = vertical ? 'scroll' : 'turn'
    ..scriptedDurationMs = (vertical ? c.cfg.scroll : c.cfg.turn).durationMs;
  if (!await _openAndNavigate(d, c, o, vertical: vertical)) return o;
  o.thermalStart = await c.gateAndRest();
  o.pidsStart = await _pid(d, c);
  o.event('perfetto', await _startTrace(d, c, 'reading.pbtxt'));
  var stopped = false;
  try {
    await c.clock.delay(const Duration(seconds: 1));
    if (o.pidsStart.isNotEmpty) {
      o.procStat['start'] = await d.procStat(o.pidsStart.first);
    }
    await _sequence(d, c, o, vertical: vertical);
    if (o.invalidReason == null) {
      // PSS 5 s depois do último gesto (§10.6).
      await c.clock.delay(const Duration(seconds: 5));
      await _memory(d, c, o);
      if (o.pidsStart.isNotEmpty) {
        o.procStat['end'] = await d.procStat(o.pidsStart.first);
      }
      o.pidsEnd = await _pid(d, c);
    }
    // O SIGTERM não faz o flush final: o flush periódico (1 s, open.pbtxt)
    // tem de passar depois da cauda.
    await c.clock.delay(traceSettle);
    stopped = true;
    final r = await d.stopPerfetto(c.rawDir);
    o.event('stop', r.deviceNs);
    o.trace = _moveRaw(r.file, c.rawDir, '${c.runId}.pftrace');
  } finally {
    if (!stopped) await d.stopPerfetto(c.rawDir);
  }
  if (o.invalidReason == null) _checkPids(o);
  return o;
}

/// **D:** viradas no Perfetto (quadros perdidos, CPU, PSS depois).
Future<RunOutcome> runD(Device d, RunContext c) =>
    _gesturesPerfetto(d, c, vertical: false);

/// **E-perfetto:** rolagem no Perfetto.
Future<RunOutcome> runEPerfetto(Device d, RunContext c) =>
    _gesturesPerfetto(d, c, vertical: true);

/// **F:** sem aparelho; o tamanho do APK do host (um valor por host).
Future<RunOutcome> runF(Device d, RunContext c) async {
  final o = c.newOutcome();
  final apk = c.apk;
  if (apk == null) throw StateError('cenário F sem APK');
  o.extra['apk'] = await apk();
  return o;
}

/// Função do cenário [s].
Future<RunOutcome> Function(Device, RunContext) scenarioRunner(Scenario s) =>
    switch (s) {
      Scenario.a => runA,
      Scenario.b => runB,
      Scenario.c => runC,
      Scenario.d => runD,
      Scenario.eVideo => runEVideo,
      Scenario.ePerfetto => runEPerfetto,
      Scenario.f => runF,
    };

/// Tamanhos do APK de [apkPath] (F): `apk-file-bytes`, `apk-lib-bytes`,
/// `apk-dex-bytes`, `apk-assets-bytes` e `apk-download-bytes` (pelo
/// `apkanalyzer`; sem número na saída → [StateError], nunca zero).
Future<Map<String, int>> measureApkFile(
  String apkPath, {
  required String abi,
  required String apkanalyzer,
  required ProcessRunner run,
}) async {
  final s = measureApk(File(apkPath), abi: abi);
  final r = await run(apkanalyzer, ['apk', 'download-size', apkPath]);
  final dl = r.exitCode == 0 ? parseDownloadSize('${r.stdout}') : null;
  if (dl == null) {
    throw StateError('apkanalyzer sem tamanho de download: ${r.stderr}');
  }
  return {
    'apk-file-bytes': s.fileBytes,
    'apk-lib-bytes': s.libBytes,
    'apk-dex-bytes': s.dexBytes,
    'apk-assets-bytes': s.assetsBytes,
    'apk-download-bytes': dl,
  };
}
