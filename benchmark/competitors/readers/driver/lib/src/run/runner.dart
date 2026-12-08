// Orquestrador das rodadas (Task 17): portão, repouso, ordem de Williams,
// retomada, brutos e `runs.csv`; e a reanálise da campanha (`analyze`).

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../analysis/trace_processor.dart' show ensureTraceProcessor;
import '../build/build_host.dart' show ProcessRunner, runProcess;
import '../commands/command_failure.dart';
import '../commands/install_command.dart' show pushBook, readBookManifest;
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../data/run_record.dart';
import '../data/runs_csv.dart';
import '../device/adb.dart' show AdbFailure;
import '../device/device.dart';
import '../device/thermal_gate.dart';
import '../paths.dart';
import '../stats/gestures.dart';
import 'calibration_file.dart';
import 'run_analysis.dart';
import 'run_detail.dart';
import 'scenarios.dart';
import 'schedule.dart';

void _quiet(String _) {}

/// `calibration.json` da campanha: o provisório em `results/<c>/` (fumaça)
/// ou o de `readers/` (Task 18).
String calibrationPathFor(String campaignDir, String readersDir) {
  final local = p.join(campaignDir, 'calibration.json');
  return File(local).existsSync()
      ? local
      : p.join(readersDir, 'calibration.json');
}

/// [MediaSource] de verdade (`ffmpeg` e `trace_processor_shell` em
/// `readers/.tools`).
MediaSource defaultMedia(CampaignConfig cfg, String readersDir) => ToolMedia(
  traceProcessor: () =>
      ensureTraceProcessor(cfg.tools, Directory(p.join(readersDir, '.tools'))),
);

/// Hosts de [scenario] na ordem fixa do `campaign.yaml` (o `baseline` no fim
/// quando o cenário o inclui), sem os leitores `enabled: false` (F9) e
/// filtrados por [only].
List<String> scenarioHosts(
  CampaignConfig cfg,
  Scenario scenario, {
  Set<String>? only,
}) => [
  for (final r in cfg.readersFor(scenario))
    if (r.enabled && (only == null || only.contains(r.id))) r.id,
  if (cfg.scenarios[scenario]!.withBaseline &&
      (only == null || only.contains(baselineHostId)))
    baselineHostId,
];

/// Execuções inválidas distintas da célula.
int invalidRuns(
  List<RunRecord> rs, {
  required String reader,
  required String book,
  required Scenario scenario,
}) => {
  for (final r in rs)
    if (!r.valid &&
        r.reader == reader &&
        r.book == book &&
        r.scenario == scenario)
      r.runId,
}.length;

/// Roda [scenario] até cada célula (host × livro) ter [repetitions]
/// execuções válidas (padrão: `cfg.repetitions`).
///
/// Para cada rodada, para cada livro do cenário (ordem fixa), para cada host
/// da linha de Williams da rodada (`roundOrder`) cuja célula ainda pede
/// execução: portão de temperatura, repouso mínimo, `am kill-all`, execução,
/// brutos em `raw/`, `runs.csv` (`appendRuns`), `runs/<run_id>.json` e
/// `frames/<run_id>.csv`. Nos cenários C, D e E o portão e o repouso vêm
/// depois da navegação até o primeiro capítulo (M12). Execução inválida
/// grava a linha de inválida e a célula continua pedindo (até
/// [maxInvalidPerCell] inválidas, padrão = [repetitions], quando a célula é
/// abandonada com aviso: um leitor que sempre falha não prende a campanha).
///
/// - `run_id = <cenário>-<host>-<livro>-<sessão>-<rodada>`.
/// - [resume]: continua da rodada `lastRound(runs, scenario) + 1`. Sem ele e
///   com linhas deste cenário no `runs.csv` → [StateError].
/// - Portão fechado por mais de `maxWaitS` ou, numa sessão `usb`, bateria
///   abaixo do mínimo → [SessionPaused] (o comando sai com 3). Numa sessão
///   `wifi` (sondagem, dados descartados) a bateria baixa só avisa.
/// - O cenário F não usa o aparelho: um valor por host.
Future<void> runCampaign(
  Device d,
  CampaignConfig cfg, {
  required Scenario scenario,
  required String campaign,
  bool resume = false,
  Set<String>? readers,
  Set<String>? books,
  int? repetitions,
  String? readersDir,
  String? campaignDir,
  Clock clock = const SystemClock(),
  CalibrationFile? calibration,
  MediaSource? media,
  Map<String, String>? bookSha256,
  String? booksDir,
  ProcessRunner run = runProcess,
  String apkanalyzer = 'apkanalyzer',
  int? maxInvalidPerCell,
  void Function(String) say = _quiet,
}) async {
  final root = readersDir ?? readersRoot().path;
  final dir = campaignDir ?? p.join(root, 'results', campaign);
  final infoPath = p.join(dir, 'campaign.json');
  if (!File(infoPath).existsSync()) {
    throw CommandFailure('$infoPath não existe; rode `campaign init` antes.');
  }
  final info = CampaignInfo.load(infoPath);
  final runsFile = File(p.join(dir, 'runs.csv'));
  var runs = readRuns(runsFile);
  if (!resume && runs.any((r) => r.scenario == scenario)) {
    throw StateError(
      '${runsFile.path} já tem execuções do cenário ${scenario.cliName}; '
      'use --resume para continuar.',
    );
  }
  final reps = repetitions ?? cfg.repetitions;
  final maxInvalid = maxInvalidPerCell ?? reps;
  final cal =
      calibration ?? CalibrationFile.load(calibrationPathFor(dir, root));
  final inputsMedia = media ?? defaultMedia(cfg, root);
  final hosts = scenarioHosts(cfg, scenario, only: readers);
  if (hosts.isEmpty) throw CommandFailure('Nenhum leitor para o cenário.');
  final rawDir = p.join(dir, 'raw');
  // O `adb pull` não cria a pasta de destino.
  Directory(rawDir).createSync(recursive: true);
  final session = info.sessions.lastOrNull;

  String version(String host) => host == baselineHostId
      ? 'baseline'
      : (info.readerVersions[host] ??
            cfg.readers.firstWhere((r) => r.id == host).version);

  Future<void> record(RunOutcome o) async {
    o.save(p.join(rawDir, '${o.runId}.events.json'));
    final an = await analyzeOutcome(
      o,
      AnalysisInputs(
        cfg: cfg,
        cal: cal,
        media: inputsMedia,
        campaignDir: dir,
        priorRuns: runs,
      ),
    );
    final recs = an.records(o);
    appendRuns(runsFile, recs);
    runs = [...runs, ...recs];
    _writeDetail(dir, an);
    say(
      '${o.runId}: ${an.valid ? 'válida' : 'inválida (${an.invalidReason})'}',
    );
  }

  if (scenario == Scenario.f) {
    await _runApk(
      d,
      cfg,
      hosts: hosts,
      session: session?.n ?? 0,
      runs: runs,
      root: root,
      dir: dir,
      cal: cal,
      clock: clock,
      run: run,
      apkanalyzer: apkanalyzer,
      version: version,
      record: record,
      append: (rs) {
        appendRuns(runsFile, rs);
        runs = [...runs, ...rs];
      },
    );
    _writeExclusions(dir, cfg, runs);
    return;
  }

  if (session == null || session.endedAt != null) {
    throw const CommandFailure(
      'Nenhuma sessão aberta no campaign.json; rode `doctor` antes.',
    );
  }
  if (session.kind == 'usb' && session.rest == null) {
    throw const CommandFailure(
      'Sessão usb sem temperatura de repouso medida; rode `doctor` com '
      '--rest-minutes 10.',
    );
  }
  final base = info.restBaseline ?? session.rest;
  if (base == null) {
    throw const CommandFailure(
      'Sem temperatura de repouso medida para o portão; rode `doctor` com '
      '--rest-minutes.',
    );
  }
  final restFreq = restScalingMaxFreqKhz(session);
  if (restFreq == null) {
    throw const CommandFailure(
      'A sessão não tem o teto de frequência em repouso; rode `doctor`.',
    );
  }
  final bookIds = [
    for (final b in cfg.scenarios[scenario]!.books)
      if (books == null || books.contains(b)) b,
  ];
  if (bookIds.isEmpty) throw CommandFailure('Nenhum livro para o cenário.');
  final bookSpecs = {for (final b in cfg.books) b.id: b};
  final shas =
      bookSha256 ??
      (File(p.join(root, 'books', 'manifest.json')).existsSync()
          ? readBookManifest(p.join(root, 'books', 'manifest.json'))
          : const <String, String>{});
  final gated = scenario == Scenario.a || scenario == Scenario.b;

  bool needs(String host, String book) =>
      validRuns(runs, reader: host, book: book, scenario: scenario) < reps &&
      invalidRuns(runs, reader: host, book: book, scenario: scenario) <
          maxInvalid;

  var round = resume ? lastRound(runs, scenario) + 1 : 1;
  try {
    while (true) {
      var ran = false;
      final order = roundOrder(hosts, round);
      for (final book in bookIds) {
        var pos = 0;
        for (final host in order) {
          if (!needs(host, book)) continue;
          ran = true;
          pos++;
          final runId = '${scenario.cliName}-$host-$book-${session.n}-$round';
          final battery = await d.battery();
          if (battery.levelPct < cfg.thermal.minBatteryPct) {
            final why =
                'bateria ${battery.levelPct}% < ${cfg.thermal.minBatteryPct}%';
            // Só as sessões de medição (usb) pausam; numa de sondagem (wifi),
            // cujos dados não valem, fica o aviso.
            if (session.kind == 'usb') throw SessionPaused(why);
            say('aviso: $why (sessão ${session.kind}, sem pausa)');
          }
          ThermalReading? start;
          Future<ThermalReading> gateAndRest() async {
            final open = await waitForGate(
              d,
              base,
              cfg.thermal,
              clock: clock,
              onWait: (r, g) => say('portão: $g'),
            );
            if (!open) {
              throw SessionPaused(
                'portão de temperatura fechado por mais de '
                '${cfg.thermal.maxWaitS ~/ 60} min',
              );
            }
            await clock.delay(Duration(seconds: cfg.thermal.minRestS));
            return start = await d.thermals();
          }

          final reader = host == baselineHostId
              ? null
              : cfg.readers.firstWhere((r) => r.id == host);
          final ctx = RunContext(
            cfg: cfg,
            cal: cal,
            scenario: scenario,
            host: host,
            reader: reader,
            book: book,
            runId: runId,
            clock: clock,
            rawDir: rawDir,
            perfettoDir: p.join(root, 'perfetto'),
            gateAndRest: gateAndRest,
            pushBook: () => pushBook(
              d,
              '$hostPackagePrefix.$host',
              bookSpecs[book]!,
              booksDir: booksDir ?? p.join(root, '.books'),
              bookSha256: shas,
              clock: clock,
            ),
            say: say,
          );
          if (gated) await gateAndRest();
          await d.shell('am kill-all');
          RunOutcome o;
          try {
            o = await scenarioRunner(scenario)(d, ctx);
          } on SessionPaused {
            rethrow;
          } on AdbFailure {
            rethrow;
          } on CommandFailure {
            rethrow;
          } catch (e) {
            o = ctx.newOutcome()..invalidate('erro-driver: $e');
          }
          o.thermalStart ??= start;
          o.thermalEnd = await d.thermals();
          final ts = o.thermalStart;
          if (ts != null) {
            final mid = decideMidRun(
              ts,
              o.thermalEnd!,
              restScalingMaxFreqKhz: restFreq,
            );
            if (!mid.valid) o.invalidate(mid.invalidReason!);
          }
          final end = await d.battery();
          o.extra['batteryEnd'] = end.toJson();
          o.meta = RunMeta(
            session: session.n,
            round: round,
            orderPos: pos,
            readerVersion: version(host),
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              clock.nowMs(),
              isUtc: true,
            ),
            battLevel: battery.levelPct,
            charging: battery.plugged.isNotEmpty,
          );
          await record(o);
        }
      }
      if (!ran) break;
      round++;
    }
  } finally {
    _writeExclusions(dir, cfg, runs);
  }
  for (final book in bookIds) {
    for (final host in hosts) {
      final v = validRuns(runs, reader: host, book: book, scenario: scenario);
      if (v < reps) {
        say(
          'aviso: ${scenario.cliName}/$host/$book abandonada com $v de $reps '
          'válidas ($maxInvalid inválidas).',
        );
      }
    }
  }
}

void _writeDetail(String dir, RunAnalysis an) {
  final id = an.detail.runId;
  final f = File(p.join(dir, 'runs', '$id.json'));
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(an.detail.toJson())}\n',
  );
  final csv = an.framesCsv;
  final fr = File(p.join(dir, 'frames', '$id.csv'));
  if (csv != null) {
    fr.parent.createSync(recursive: true);
    fr.writeAsStringSync(csv);
  } else if (fr.existsSync()) {
    fr.deleteSync();
  }
}

/// `exclusions.json`: por cenário e leitor, as execuções inválidas por
/// motivo e os gestos fora das medidas (carry 5; o relatório mostra).
void _writeExclusions(String dir, CampaignConfig cfg, List<RunRecord> runs) {
  final byScenario = <Scenario, ExclusionLedger>{};
  final seen = <String>{};
  for (final r in runs) {
    if (!seen.add(r.runId)) continue;
    final ledger = byScenario.putIfAbsent(r.scenario, ExclusionLedger.new);
    if (!r.valid) {
      ledger.addInvalidRun(r.reader, r.invalidReason ?? '?');
      continue;
    }
    final f = File(p.join(dir, 'runs', '${r.runId}.json'));
    if (!f.existsSync()) continue;
    final d = RunDetail.fromJson(
      (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>(),
    );
    final gs = d.gestures;
    if (gs != null && gs.isNotEmpty) {
      ledger.addRun(r.reader, summarizeGestures(gs, cfg.thresholds));
    }
  }
  if (byScenario.isEmpty) return;
  File(p.join(dir, 'exclusions.json')).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({for (final e in byScenario.entries) e.key.cliName: e.value.toJson()})}\n',
  );
}

Future<void> _runApk(
  Device d,
  CampaignConfig cfg, {
  required List<String> hosts,
  required int session,
  required List<RunRecord> runs,
  required String root,
  required String dir,
  required CalibrationFile cal,
  required Clock clock,
  required ProcessRunner run,
  required String apkanalyzer,
  required String Function(String) version,
  required Future<void> Function(RunOutcome) record,
  required void Function(List<RunRecord>) append,
}) async {
  final buildsDir = Directory(p.join(dir, 'builds')).existsSync()
      ? p.join(dir, 'builds')
      : p.join(root, 'builds');
  for (final host in hosts) {
    if (validRuns(runs, reader: host, book: 'apk', scenario: Scenario.f) > 0) {
      continue;
    }
    final runId = 'f-$host-apk-$session-1';
    final ctx = RunContext(
      cfg: cfg,
      cal: cal,
      scenario: Scenario.f,
      host: host,
      reader: host == baselineHostId
          ? null
          : cfg.readers.firstWhere((r) => r.id == host),
      book: 'apk',
      runId: runId,
      clock: clock,
      rawDir: p.join(dir, 'raw'),
      perfettoDir: p.join(root, 'perfetto'),
      gateAndRest: () => throw StateError('cenário F não usa o portão'),
      pushBook: () async {},
      apk: () async {
        final j = (jsonDecode(
          File(p.join(buildsDir, '$host.json')).readAsStringSync(),
        ) as Map).cast<String, Object?>();
        final apk = p.join(root, 'hosts', host, j['apk']! as String);
        return measureApkFile(
          apk,
          abi: cfg.targetAbi,
          apkanalyzer: apkanalyzer,
          run: run,
        );
      },
    );
    RunOutcome o;
    try {
      o = await runF(d, ctx);
    } on CommandFailure {
      rethrow;
    } catch (e) {
      o = ctx.newOutcome()..invalidate('erro-driver: $e');
    }
    o.meta = RunMeta(
      session: session,
      round: 1,
      orderPos: hosts.indexOf(host) + 1,
      readerVersion: version(host),
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        clock.nowMs(),
        isUtc: true,
      ),
    );
    await record(o);
  }
  final all = readRuns(File(p.join(dir, 'runs.csv')));
  append(apkDeltaRecords(all, existing: all));
}

/// `apk-delta-bytes` de cada host contra o `baseline` (o próprio fica de
/// fora), a partir das linhas `apk-file-bytes` válidas; só os que ainda não
/// estão em [existing].
List<RunRecord> apkDeltaRecords(
  List<RunRecord> rs, {
  List<RunRecord> existing = const [],
}) {
  RunRecord? file(String host) => rs
      .where(
        (r) =>
            r.valid &&
            r.scenario == Scenario.f &&
            r.reader == host &&
            r.metric == 'apk-file-bytes',
      )
      .lastOrNull;
  final base = file(baselineHostId);
  if (base == null) return const [];
  final has = {
    for (final r in existing)
      if (r.metric == 'apk-delta-bytes') r.runId,
  };
  return [
    for (final host in {
      for (final r in rs)
        if (r.scenario == Scenario.f) r.reader,
    })
      if (host != baselineHostId)
        if (file(host) case final f?)
          if (!has.contains(f.runId))
            RunRecord(
              session: f.session,
              round: f.round,
              orderPos: f.orderPos,
              reader: f.reader,
              readerVersion: f.readerVersion,
              book: f.book,
              scenario: f.scenario,
              metric: 'apk-delta-bytes',
              value: f.value! - base.value!,
              unit: 'bytes',
              runId: f.runId,
              valid: true,
              invalidReason: null,
              cpuTempStart: null,
              cpuTempEnd: null,
              battTempStart: null,
              battLevel: null,
              charging: null,
              timestamp: f.timestamp,
            ),
  ];
}

/// Resultado do [analyzeCampaign].
final class AnalyzeOutcome {
  const AnalyzeOutcome(this.exitCode, {this.shortCells = const []});

  /// 0 = ok; 2 = limiar/calibração mudou depois do congelamento sem
  /// `--reason`; 4 = alguma célula ficou abaixo das repetições.
  final int exitCode;
  final List<String> shortCells;
}

/// Ordem da reanálise: A antes de B (o B usa o `text-stable` do A, M5).
const List<Scenario> _analysisOrder = [
  Scenario.a,
  Scenario.b,
  Scenario.c,
  Scenario.d,
  Scenario.eVideo,
  Scenario.ePerfetto,
  Scenario.f,
];

/// Refaz o `runs.csv` a partir dos brutos (`raw/*.events.json`, vídeos e
/// traces) de **todos** os leitores, com `rewriteRuns`.
///
/// Se `cfg.thresholdsSha256()` ou o `sha256` do `calibration.json` diferem
/// do congelado (`frozen`), recusa (2) salvo com [reason], que vai para
/// `thresholdOverrides` (I12). Célula com menos de [repetitions] válidas
/// depois da reanálise → lista e 4 (completa-se com `run --resume`, nunca
/// relaxando limiar).
Future<AnalyzeOutcome> analyzeCampaign({
  required String campaignDir,
  required CampaignConfig cfg,
  required String calibrationPath,
  MediaSource? media,
  String? readersDir,
  String? reason,
  int? repetitions,
  DateTime? now,
  void Function(String) say = _quiet,
}) async {
  final infoPath = p.join(campaignDir, 'campaign.json');
  if (!File(infoPath).existsSync()) {
    throw CommandFailure('$infoPath não existe.');
  }
  final info = CampaignInfo.load(infoPath);
  final calSha = sha256
      .convert(File(calibrationPath).readAsBytesSync())
      .toString();
  final frozen = info.frozen;
  if (frozen != null) {
    final changed = [
      if (cfg.thresholdsSha256() != frozen.thresholdsSha256) 'limiares',
      if (calSha != frozen.calibrationSha256) 'calibration.json',
    ];
    if (changed.isNotEmpty) {
      if (reason == null || reason.trim().isEmpty) {
        say(
          'Recusado: ${changed.join(' e ')} mudou depois do congelamento; '
          'use --reason "<motivo>" (reanalisa todos os leitores).',
        );
        return const AnalyzeOutcome(2);
      }
      info.thresholdOverrides.add(
        ThresholdOverride(
          reason: reason,
          timestamp: now ?? DateTime.now().toUtc(),
          thresholdsSha256: cfg.thresholdsSha256(),
        ),
      );
      info.save(infoPath);
      say('Mudança registrada em thresholdOverrides: $reason');
    }
  }

  final cal = CalibrationFile.load(calibrationPath);
  final m = media ?? defaultMedia(cfg, readersDir ?? readersRoot().path);
  final rawDir = Directory(p.join(campaignDir, 'raw'));
  final outcomes = <RunOutcome>[
    if (rawDir.existsSync())
      for (final f in rawDir.listSync())
        if (f is File && f.path.endsWith('.events.json'))
          RunOutcome.load(f.path),
  ];
  outcomes.sort((x, y) {
    final s = _analysisOrder
        .indexOf(x.scenario)
        .compareTo(_analysisOrder.indexOf(y.scenario));
    if (s != 0) return s;
    final t = (x.meta?.timestamp ?? DateTime(0)).compareTo(
      y.meta?.timestamp ?? DateTime(0),
    );
    return t != 0 ? t : x.runId.compareTo(y.runId);
  });

  final records = <RunRecord>[];
  for (final o in outcomes) {
    final an = await analyzeOutcome(
      o,
      AnalysisInputs(
        cfg: cfg,
        cal: cal,
        media: m,
        campaignDir: campaignDir,
        priorRuns: records,
      ),
    );
    records.addAll(an.records(o));
    _writeDetail(campaignDir, an);
  }
  records.addAll(apkDeltaRecords(records));
  rewriteRuns(File(p.join(campaignDir, 'runs.csv')), records);
  _writeExclusions(campaignDir, cfg, records);
  say('runs.csv reescrito: ${outcomes.length} execuções.');

  final reps = repetitions ?? cfg.repetitions;
  final short = <String>[];
  final cells = <(Scenario, String, String)>{
    for (final o in outcomes)
      if (o.scenario != Scenario.f) (o.scenario, o.host, o.book),
  };
  for (final (s, host, book) in cells) {
    final v = validRuns(records, reader: host, book: book, scenario: s);
    if (v < reps) short.add('${s.cliName}/$host/$book: $v de $reps válidas');
  }
  for (final c in short) {
    say('abaixo das repetições: $c');
  }
  return AnalyzeOutcome(short.isEmpty ? 0 : 4, shortCells: short);
}
