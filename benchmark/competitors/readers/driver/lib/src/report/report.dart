// ignore_for_file: implementation_imports

// Relatório do comparativo (spec §13, Task 15): `report.md` e `claims.json`
// a partir dos dados da campanha (`campaign.json`, `runs.csv`,
// `runs/<run_id>.json`, `builds/<host>.json`). Puro: sem relógio, sem
// aparelho e determinístico (duas chamadas dão o mesmo texto).
//
// O que o relatório nunca faz: inventar número (sem dado, "—"), gerar frase
// do assentamento (`*-settle` é censurado à direita; vira "≥ x" e fica só
// como referência) ou afirmar sobre métrica fora de `claimMetrics`.

import 'package:galley_benchmark/src/modes/stats.dart' show median;

import '../analysis/gestures_video.dart' show GestureTiming;
import '../analysis/presentations.dart'
    show GestureJank, GestureLoss, crossCheckDiverges;
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../data/run_record.dart';
import '../run/calibration_file.dart';
import '../run/run_detail.dart';
import '../stats/claims.dart';
import '../stats/comparison.dart';
import '../stats/gestures.dart';
import 'report_format.dart';

/// Id do host do Galley (a base de todas as comparações).
const String galleyId = 'galley';

/// Frase de aviso do cabeçalho (§13).
const String reportWarning =
    'um aparelho (Samsung Galaxy A13), estes quatro livros; fria = processo '
    'novo, cache de páginas do sistema não limpo';

/// Diferença (pontos percentuais) entre as taxas de um motivo de execução
/// inválida, entre dois leitores, a partir da qual o relatório avisa de
/// assimetria (I11).
const double asymmetryPp = 20;

/// Métricas que existem só como coluna ao lado de outras (ou em seção
/// própria) e não ganham tabela.
const Set<String> _sideMetrics = {
  'presented',
  'expected',
  'animation-ms',
  'scroll-px',
};

/// Métricas de contagem de quadros: levam a resposta ao toque ao lado
/// (assimetria: quem mostra quadro no DOWN e trava é punido em quadros
/// perdidos; quem demora e anima liso só aparece na resposta).
const Set<String> _droppedFamily = {
  'dropped-rate',
  'dropped-per-gesture',
  'dropped-sum',
  'fraction-with-drop',
  'video-dropped-per-gesture',
};

/// Subconjunto de [_droppedFamily] que só vale com janela de animação
/// comparável.
const Set<String> _comparableGated = {
  'dropped-rate',
  'dropped-per-gesture',
  'dropped-sum',
  'fraction-with-drop',
};

const Set<String> _settleMetrics = {'turn-settle', 'scroll-settle'};

/// Célula repetida no segundo dia (§11): abertura fria do `large`.
const Scenario _day2Scenario = Scenario.a;
const String _day2Metric = 'open-cold-text-stable';
const String _day2Book = 'large';

/// Cenário de Perfetto que mede o mesmo gesto do de vídeo.
const Map<Scenario, Scenario> _perfettoPair = {
  Scenario.c: Scenario.d,
  Scenario.eVideo: Scenario.ePerfetto,
};

const Map<Scenario, String> _scenarioTitle = {
  Scenario.a: 'A — abertura fria e quente (vídeo)',
  Scenario.b: 'B — CPU da abertura (Perfetto)',
  Scenario.c: 'C — viradas de página (vídeo)',
  Scenario.d: 'D — viradas de página (Perfetto)',
  Scenario.eVideo: 'E — rolagem (vídeo)',
  Scenario.ePerfetto: 'E — rolagem (Perfetto)',
  Scenario.f: 'F — tamanho do APK',
};

/// Resultado do relatório: o texto e as frases permitidas.
final class ReportOutput {
  const ReportOutput({required this.markdown, required this.claims});

  final String markdown;
  final List<Claim> claims;

  /// O `claims.json`.
  String get claimsJsonText => claimsJson(claims);
}

/// O texto do `report.md` (ver [buildReport]).
String renderReport({
  required CampaignInfo info,
  required CampaignConfig cfg,
  required List<RunRecord> runs,
  required Map<String, RunDetail> details,
  Map<String, Map<String, Object?>> builds = const {},
  CalibrationFile? calibration,
  CampaignInfo? day2Info,
  List<RunRecord>? day2Runs,
}) => buildReport(
  info: info,
  cfg: cfg,
  runs: runs,
  details: details,
  builds: builds,
  calibration: calibration,
  day2Info: day2Info,
  day2Runs: day2Runs,
).markdown;

/// Monta o relatório e as frases.
///
/// [cfg] é o `campaign.yaml` (leitores, cenários, limiares) e [builds] os
/// `builds/<host>.json` (restrições, falha "de fábrica" e dependências
/// nativas); [details] é indexado por `run_id`. Com [day2Info] e [day2Runs]
/// (repetição da abertura fria do `large`), a margem de todas as células
/// passa pela regra congelada de `stats.day2Rule`.
ReportOutput buildReport({
  required CampaignInfo info,
  required CampaignConfig cfg,
  required List<RunRecord> runs,
  required Map<String, RunDetail> details,
  Map<String, Map<String, Object?>> builds = const {},
  CalibrationFile? calibration,
  CampaignInfo? day2Info,
  List<RunRecord>? day2Runs,
}) => _Report(
  info: info,
  cfg: cfg,
  idx: _Index(runs),
  details: details,
  builds: builds,
  calibration: calibration,
  day2Info: day2Info,
  day2Idx: day2Runs == null ? null : _Index(day2Runs),
).build();

// ---------------------------------------------------------------------------
// Índice das linhas do runs.csv

typedef _Cell = (String reader, Scenario scenario, String book);

final class _Index {
  _Index(Iterable<RunRecord> runs) {
    for (final r in runs) {
      final cell = (r.reader, r.scenario, r.book);
      if (r.metric == 'run') {
        if (!r.valid) {
          invalid.putIfAbsent(cell, () => {})[r.runId] = reasonKeyOf(
            r.invalidReason ?? 'sem-motivo',
          );
        }
        continue;
      }
      if (!r.valid || r.value == null) continue;
      vals
          .putIfAbsent((r.reader, r.scenario, r.book, r.metric), () => [])
          .add(r);
      validIds.putIfAbsent(cell, () => {}).add(r.runId);
    }
    for (final l in vals.values) {
      l.sort((a, b) {
        final t = a.timestamp.compareTo(b.timestamp);
        return t != 0 ? t : a.runId.compareTo(b.runId);
      });
    }
  }

  final Map<(String, Scenario, String, String), List<RunRecord>> vals = {};
  final Map<_Cell, Set<String>> validIds = {};
  final Map<_Cell, Map<String, String>> invalid = {};

  List<RunRecord> records(
    String reader,
    Scenario sc,
    String book,
    String metric,
  ) => vals[(reader, sc, book, metric)] ?? const [];

  /// Valores de todas as execuções válidas da célula.
  List<double> all(String reader, Scenario sc, String book, String metric) => [
    for (final r in records(reader, sc, book, metric)) r.value!,
  ];

  /// Os [cellRuns] primeiros valores válidos (os que entram nas estatísticas).
  List<double> cell(String reader, Scenario sc, String book, String metric) =>
      all(reader, sc, book, metric).take(cellRuns).toList();

  int count(String reader, Scenario sc, String book, String metric) =>
      records(reader, sc, book, metric).length;

  /// Tentativas (válidas + inválidas, por `run_id`) do leitor em todo o
  /// cenário/livro.
  int attempts(String reader, Scenario sc, String book) =>
      (validIds[(reader, sc, book)]?.length ?? 0) +
      (invalid[(reader, sc, book)]?.length ?? 0);

  Iterable<_Cell> get cells => {...validIds.keys, ...invalid.keys};
}

double? _medianOrNull(List<double> xs) => xs.isEmpty ? null : median(xs);

// ---------------------------------------------------------------------------

/// Uma tabela de (cenário, métrica, livro).
typedef _Group = (Scenario scenario, String metric, String book);

final class _Report {
  _Report({
    required this.info,
    required this.cfg,
    required this.idx,
    required this.details,
    required this.builds,
    required this.calibration,
    required this.day2Info,
    required this.day2Idx,
  });

  final CampaignInfo info;
  final CampaignConfig cfg;
  final _Index idx;
  final Map<String, RunDetail> details;
  final Map<String, Map<String, Object?>> builds;
  final CalibrationFile? calibration;
  final CampaignInfo? day2Info;
  final _Index? day2Idx;

  late final Thresholds th = cfg.thresholds;
  late final MarginSpec baseMargin = MarginSpec.fromConfig(cfg.stats, th);
  late MarginSpec margin = baseMargin;
  final Map<CellKey, CellComparison> cells = {};

  ReaderSpec? get galley => _spec(galleyId);
  ReaderSpec? _spec(String id) =>
      cfg.readers.where((r) => r.id == id).firstOrNull;

  List<ReaderSpec> get competitors => [
    for (final r in cfg.readers)
      if (r.id != galleyId) r,
  ];

  Set<String> get failedBuilds => {for (final f in info.buildFailures) f.host};

  bool built(ReaderSpec r) => r.enabled && !failedBuilds.contains(r.id);

  bool applicable(ReaderSpec r, Scenario sc, String book) =>
      cfg.readersFor(sc).any((x) => x.id == r.id) &&
      cfg.scenarios[sc]!.books.contains(book);

  // --- montagem ------------------------------------------------------------

  ReportOutput build() {
    final day2 = _day2();
    margin = day2.margin;
    final results = _results();
    final apk = _apkComparisons();
    final claims = allowedClaims(
      cells,
      apk,
      competitors: [for (final r in competitors) r.id],
    );
    final b = StringBuffer()
      ..writeln('# Comparativo de leitores EPUB — relatório da campanha')
      ..writeln()
      ..write(_header())
      ..write(results)
      ..write(_conditions())
      ..write(_buildFailures())
      ..write(_invalidRuns())
      ..write(_layers())
      ..write(_crossCheck())
      ..write(day2.text)
      ..write(_scrollDistance())
      ..write(_apkSection(apk))
      ..write(_claimsSection(claims));
    return ReportOutput(markdown: b.toString(), claims: claims);
  }

  // --- 1. cabeçalho ---------------------------------------------------------

  String _header() {
    final b = StringBuffer()
      ..writeln('## 1. Cabeçalho')
      ..writeln()
      ..writeln('> **Aviso:** $reportWarning.')
      ..writeln();
    final dev = info.device;
    if (dev.isNotEmpty) {
      b.writeln('- **Aparelho:** ${_kv(dev)}');
    }
    final tc = info.toolchain;
    final tcKeys = [
      'flutter',
      'dart',
      'agp',
      'gradle',
      'kotlin',
      'compileSdk',
      'minSdk',
    ];
    final tcText = [
      for (final k in tcKeys)
        if (tc[k] != null) '$k ${tc[k]}',
    ].join(', ');
    if (tcText.isNotEmpty) b.writeln('- **Toolchain:** $tcText');
    final plat = info.targetPlatform ?? tc['targetPlatform'];
    final abi = info.targetAbi ?? tc['abi'];
    if (plat != null) {
      b.writeln(
        '- **Plataforma dos APKs:** `$plat`'
        '${abi == null ? '' : ' ($abi)'}; o A13 de medição é userland de 32 '
        'bits (android-arm)',
      );
    }
    if (info.readerVersions.isNotEmpty) {
      b.writeln('- **Versões dos leitores:** ${_kv(info.readerVersions)}');
    }
    b.writeln(
      '- **Galley:** commit `${info.galleyCommit ?? dash}`, tag '
      '`${info.galleyTag ?? dash}`',
    );
    b.writeln(
      '- **Método do toque:** toque injetado por `adb shell input`, com o instante do '
      'DOWN/UP lido do trace do Perfetto (atrace `input`) e a trilha '
      'Winscope do vídeo (mapa exato vídeo ↔ aparelho)',
    );
    b.writeln(
      '- **Abertura fria:** processo frio com os dados do app já '
      'inicializados (aquecimento uniforme: `pm clear`, livro de volta e uma '
      'abertura sem medida antes de cada execução); o cache de páginas do '
      'sistema não é limpo',
    );
    b.writeln(
      '- **Memória:** `TOTAL PSS` do `dumpsys meminfo` (soma dos processos '
      'do app, inclusive o renderer de WebView; sem somar o SWAP PSS)',
    );
    final fz = info.frozen;
    b.writeln(
      '- **Limiares congelados:** sha256 '
      '`${fz?.thresholdsSha256 ?? 'não congelado'}`'
      '${fz == null ? '' : ' (commit `${fz.commit}`)'}',
    );
    // Vale o último sha gravado: a troca legítima (`analyze --reason`) grava
    // o do `campaign.yaml` novo em `thresholdOverrides`.
    final expectedSha = info.thresholdOverrides.isNotEmpty
        ? info.thresholdOverrides.last.thresholdsSha256
        : fz?.thresholdsSha256;
    if (expectedSha != null && expectedSha != cfg.thresholdsSha256()) {
      b.writeln(
        '- **Atenção:** os limiares do `campaign.yaml` atual '
        '(`${cfg.thresholdsSha256()}`) divergem dos '
        '${info.thresholdOverrides.isNotEmpty ? 'da última troca registrada' : 'congelados'} '
        '(`$expectedSha`)',
      );
    }
    if (info.thresholdOverrides.isEmpty) {
      b.writeln('- **Trocas de limiar depois do congelamento:** nenhuma');
    } else {
      b.writeln('- **Trocas de limiar depois do congelamento:**');
      for (final o in info.thresholdOverrides) {
        b.writeln(
          '  - ${o.timestamp.toUtc().toIso8601String()}: ${o.reason} '
          '(sha256 `${o.thresholdsSha256}`)',
        );
      }
    }
    if (info.sessions.isNotEmpty) {
      b
        ..writeln()
        ..writeln('Sessões de medição:')
        ..writeln();
      final rows = <List<String>>[];
      for (final s in info.sessions) {
        rows.add([
          '${s.n}',
          s.kind,
          s.startedAt.toUtc().toIso8601String(),
          s.endedAt == null ? dash : s.endedAt!.toUtc().toIso8601String(),
          s.rest == null
              ? dash
              : 'CPU ${fmtNum(s.rest!.cpuC)} °C, bateria '
                    '${fmtNum(s.rest!.battC)} °C',
          s.conditions.isEmpty ? dash : _kv(s.conditions),
        ]);
      }
      b.write(
        mdTable([
          'sessão',
          'tipo',
          'início',
          'fim',
          'repouso',
          'condições',
        ], rows),
      );
    }
    b.writeln();
    return b.toString();
  }

  String _kv(Map<String, Object?> m) {
    final keys = m.keys.toList()..sort();
    return [for (final k in keys) '$k: ${m[k]}'].join(', ');
  }

  // --- 2. resultados --------------------------------------------------------

  List<_Group> _groups() {
    final out = <_Group>[];
    final nonBaselineMetrics = <(Scenario, String), Set<String>>{};
    for (final k in idx.vals.keys) {
      final (reader, sc, book, metric) = k;
      if (reader == baselineHostId || sc == Scenario.f) continue;
      if (_sideMetrics.contains(metric) || metric.startsWith('jank-type-')) {
        continue;
      }
      nonBaselineMetrics.putIfAbsent((sc, book), () => {}).add(metric);
    }
    for (final sc in Scenario.values) {
      if (sc == Scenario.f) continue;
      for (final book in cfg.scenarios[sc]!.books) {
        final ms = nonBaselineMetrics[(sc, book)]?.toList() ?? [];
        ms.sort((a, b) {
          final ia = claimMetrics.indexOf(a), ib = claimMetrics.indexOf(b);
          final ra = ia < 0 ? 1000 : ia, rb = ib < 0 ? 1000 : ib;
          return ra != rb ? ra.compareTo(rb) : a.compareTo(b);
        });
        for (final m in ms) {
          out.add((sc, m, book));
        }
      }
    }
    return out;
  }

  String _unit(Scenario sc, String metric, String book) {
    for (final r in cfg.readers.map((r) => r.id).followedBy([baselineHostId])) {
      final rec = idx.records(r, sc, book, metric);
      if (rec.isNotEmpty) return rec.first.unit;
    }
    return '';
  }

  String _results() {
    final b = StringBuffer()
      ..writeln('## 2. Resultados por cenário, métrica e livro')
      ..writeln()
      ..writeln(
        'Cada tabela traz a mediana das 10 execuções válidas com o intervalo '
        'de ordem (2º–9º valor), a razão concorrente ÷ Galley com IC de 95% '
        '(> 1 = Galley melhor) e o veredito; margem clara = IC inteiro além '
        'da margem **e** intervalos de ordem sem sobreposição. Quadros '
        'perdidos entram como diferença das taxas em pontos percentuais '
        '(concorrente − Galley). Resolução do vídeo: ±${fmtNum(th.vsyncMs)} '
        'ms (um quadro). `turn-response`/`scroll-response` (resposta ao '
        'toque) vêm ao lado dos quadros perdidos: quem mostra quadro no '
        'DOWN e trava é punido em quadros perdidos; quem demora e anima '
        'liso só aparece na resposta.',
      )
      ..writeln();
    Scenario? current;
    for (final g in _groups()) {
      if (g.$1 != current) {
        current = g.$1;
        b
          ..writeln(
            '### Cenário ${current.cliName}: ${_scenarioTitle[current]}',
          )
          ..writeln();
      }
      b.write(_groupTable(g));
    }
    if (current == null) b.writeln('Sem medidas válidas na campanha.\n');
    return b.toString();
  }

  /// Estado de um leitor numa célula (F6).
  CellState _state(
    _Index ix,
    ReaderSpec r,
    Scenario sc,
    String book,
    String metric,
  ) => CellState(
    applicable: applicable(r, sc, book),
    built: built(r),
    validRuns: ix.count(r.id, sc, book, metric),
    comparable: _comparableGated.contains(metric)
        ? cellJankComparable(ix.all(r.id, sc, book, 'expected'), th)
        : null,
  );

  CellComparison _compare(
    _Index ix,
    Scenario sc,
    String metric,
    String book,
    ReaderSpec other,
    MarginSpec m,
  ) {
    final g = galley;
    if (g == null) return CellComparison.unavailable(Verdict.notApplicable);
    final state = CellState.combine(
      _state(ix, g, sc, book, metric),
      _state(ix, other, sc, book, metric),
    );
    return classifyCell(
      state,
      galley: ix.cell(g.id, sc, book, metric),
      other: ix.cell(other.id, sc, book, metric),
      stats: cfg.stats,
      margin: m,
      metric: metric,
    );
  }

  /// Comparação do dia 1 e, na célula repetida, o pior dos dois dias.
  CellComparison _finalCell(
    Scenario sc,
    String metric,
    String book,
    ReaderSpec other,
  ) {
    final d1 = _compare(idx, sc, metric, book, other, margin);
    final d2ix = day2Idx;
    if (d2ix != null &&
        sc == _day2Scenario &&
        metric == _day2Metric &&
        book == _day2Book) {
      final d2 = _compare(d2ix, sc, metric, book, other, margin);
      if (d2.verdict != Verdict.notApplicable &&
          d2.verdict != Verdict.failed &&
          d1.verdict != Verdict.notApplicable &&
          d1.verdict != Verdict.failed) {
        return worstOfDays(d1, d2);
      }
    }
    return d1;
  }

  String _groupTable(_Group g) {
    final (sc, metric, book) = g;
    final unit = _unit(sc, metric, book);
    final isSettle = _settleMetrics.contains(metric);
    final isRate = rateMetrics.contains(metric);
    final isDropped = _droppedFamily.contains(metric);
    final isPss = metric.startsWith('pss-');
    final video =
        unit == 'ms' &&
        (sc == Scenario.a || sc == Scenario.c || sc == Scenario.eVideo);
    final perfettoDropped = isDropped && metric != 'video-dropped-per-gesture';
    final reference = !claimMetrics.contains(metric);
    final responseMetric = (sc == Scenario.eVideo || sc == Scenario.ePerfetto)
        ? 'scroll-response'
        : 'turn-response';
    final animSc = _perfettoPair[sc];

    final header = <String>[
      'leitor',
      'mediana [2º–9º]',
      isRate ? 'diferença em p.p. [IC 95%]' : 'razão [IC 95%]',
      'veredito',
      if (video) 'resolução',
      if (isSettle) ...['animação (ms)', 'censura à direita'],
      if (isPss) 'acrescentado pelo leitor',
      if (isDropped) 'resposta (ms)',
      if (perfettoDropped) ...['apresentados/esperados', 'animação (ms)'],
    ];

    final baseMedian = isPss
        ? _medianOrNull(idx.cell(baselineHostId, sc, book, metric))
        : null;

    List<String> extras(String reader, {required bool show}) {
      String med(Scenario s, String m) {
        final v = _medianOrNull(idx.all(reader, s, book, m));
        return v == null ? dash : fmtNum(v);
      }

      return [
        if (video) '±${fmtNum(th.vsyncMs)} ms',
        if (isSettle) ...[
          animSc == null ? dash : med(animSc, 'animation-ms'),
          show ? _censorText(reader, sc, book) : dash,
        ],
        if (isPss)
          () {
            if (!show || baseMedian == null) return dash;
            final own = _medianOrNull(idx.cell(reader, sc, book, metric));
            return own == null
                ? dash
                : '${fmtSigned(own - baseMedian, decimals: 0)} kB';
          }(),
        if (isDropped) show ? med(sc, responseMetric) : dash,
        if (perfettoDropped) ...[
          if (!show) ...[
            dash,
            dash,
          ] else ...[
            () {
              final p = _medianOrNull(idx.all(reader, sc, book, 'presented'));
              final e = _medianOrNull(idx.all(reader, sc, book, 'expected'));
              return p == null || e == null
                  ? dash
                  : '${fmtNum(p)}/${fmtNum(e)}';
            }(),
            med(sc, 'animation-ms'),
          ],
        ],
      ];
    }

    final rows = <List<String>>[];
    final g0 = galley;
    if (g0 != null) {
      final ok = applicable(g0, sc, book) && built(g0);
      final n = idx.count(g0.id, sc, book, metric);
      rows.add([
        '**$galleyId**',
        ok ? _ownText(galleyId, sc, book, metric, unit) : dash,
        dash,
        !ok
            ? _naText(null, g0, sc, book)
            : n < cellRuns
            ? _failedText(n)
            : 'base da comparação',
        ...extras(galleyId, show: ok),
      ]);
    }
    for (final r in competitors) {
      final cmp = _finalCell(sc, metric, book, r);
      cells[CellKey(sc, metric, book, r.id)] = cmp;
      final shows =
          cmp.verdict != Verdict.notApplicable && cmp.verdict != Verdict.failed;
      final settleCensored =
          isSettle &&
          shows &&
          (_censoredRuns(galleyId, sc, book) > 0 ||
              _censoredRuns(r.id, sc, book) > 0);
      rows.add([
        r.id,
        applicable(r, sc, book) && built(r)
            ? _ownText(r.id, sc, book, metric, unit)
            : dash,
        _ratioText(cmp, isRate, hide: settleCensored),
        _verdictText(
          cmp,
          reference: reference,
          settleCensored: settleCensored,
          na: () => _naText(g0, r, sc, book),
          failed: () => _failedText(_minValid(sc, book, metric, r.id)),
        ),
        ...extras(r.id, show: applicable(r, sc, book) && built(r)),
      ]);
    }
    final baseline = idx.records(baselineHostId, sc, book, metric);
    if (baseline.isNotEmpty) {
      rows.add([
        baselineHostId,
        _ownText(baselineHostId, sc, book, metric, unit),
        dash,
        'referência (host sem leitor)',
        ...extras(baselineHostId, show: false),
      ]);
    }

    final b = StringBuffer()
      ..writeln(
        '#### `$metric` — livro `$book`'
        '${unitLabel(unit).isEmpty ? '' : ' (${unitLabel(unit)})'}'
        '${reference ? ' — referência, sem afirmação' : ''}',
      )
      ..writeln();
    if (isSettle) {
      b
        ..writeln(
          'Assentamento censurado à direita: a animação pode não ter parado '
          'dentro da janela, então o valor é um limite inferior ("≥ x"); '
          'nunca gera frase.',
        )
        ..writeln();
    }
    b
      ..write(mdTable(header, rows))
      ..writeln();
    return b.toString();
  }

  int _minValid(Scenario sc, String book, String metric, String other) {
    final a = idx.count(galleyId, sc, book, metric);
    final c = idx.count(other, sc, book, metric);
    return a < c ? a : c;
  }

  String _failedText(int valid) => 'falhou ($valid de $cellRuns válidas)';

  /// Motivo de "não se aplica" da célula (Galley ou o concorrente).
  String _naText(ReaderSpec? g, ReaderSpec r, Scenario sc, String book) {
    String why(ReaderSpec x) {
      if (!x.enabled) {
        return 'não compilou: ${x.disabledReason ?? 'sem motivo'}';
      }
      if (failedBuilds.contains(x.id)) return 'não compilou';
      return 'o leitor não tem este cenário';
    }

    if (g != null && !(applicable(g, sc, book) && built(g)) && g.id != r.id) {
      return 'não se aplica (Galley: ${why(g)})';
    }
    return 'não se aplica (${why(r)})';
  }

  String _ownText(
    String reader,
    Scenario sc,
    String book,
    String metric,
    String unit,
  ) {
    final xs = idx.cell(reader, sc, book, metric);
    if (xs.isEmpty) return dash;
    if (_settleMetrics.contains(metric) && xs.length == cellRuns) {
      return _settleText(reader, sc, book, unit);
    }
    if (xs.length < cellRuns) {
      return '${fmtValue(median(xs), unit)} (${xs.length} de $cellRuns)';
    }
    final s = cellStats(xs);
    return '${fmtValue(s.median, unit)} '
        '[${fmtValue(s.orderLo, unit)}–${fmtValue(s.orderHi, unit)}]';
  }

  // Assentamento censurado -------------------------------------------------

  List<({double value, bool censored})> _settleItems(
    String reader,
    Scenario sc,
    String book,
  ) {
    final metric = sc == Scenario.eVideo ? 'scroll-settle' : 'turn-settle';
    return [
      for (final r in idx.records(reader, sc, book, metric).take(cellRuns))
        (
          value: r.value!,
          censored: details[r.runId]?.extra['settleLowerBound'] == true,
        ),
    ];
  }

  int _censoredRuns(String reader, Scenario sc, String book) =>
      _settleItems(reader, sc, book).where((x) => x.censored).length;

  String _settleText(String reader, Scenario sc, String book, String unit) {
    final items = _settleItems(reader, sc, book);
    final m = censoredMedian(items);
    final sorted = [for (final x in items) x.value]..sort();
    final prefix = m.lowerBound ? '≥ ' : '';
    return '$prefix${fmtValue(m.value, unit)} '
        '[${fmtValue(sorted[1], unit)}–${fmtValue(sorted[8], unit)}]';
  }

  String _censorText(String reader, Scenario sc, String book) {
    final items = _settleItems(reader, sc, book);
    if (items.isEmpty) return dash;
    final runs = items.where((x) => x.censored).length;
    final metric = sc == Scenario.eVideo ? 'scroll-settle' : 'turn-settle';
    final fracs = [
      for (final r in idx.records(reader, sc, book, metric).take(cellRuns))
        (details[r.runId]?.extra['settleCensoredFraction'] as num?)
                ?.toDouble() ??
            0.0,
    ];
    final gesturePct = fracs.isEmpty
        ? 0.0
        : fracs.reduce((a, c) => a + c) / fracs.length * 100;
    final m = censoredMedian(items);
    return '${m.lowerBound ? 'mediana é limite inferior; ' : ''}'
        '$runs de ${items.length} execuções censuradas '
        '(${fmtNum(gesturePct)}% dos gestos, média por execução)';
  }

  // Textos de razão e veredito ----------------------------------------------

  String _ratioText(CellComparison c, bool isRate, {required bool hide}) {
    if (hide) return dash;
    switch (c.verdict) {
      case Verdict.notApplicable:
      case Verdict.notComparable:
      case Verdict.failed:
        return dash;
      case Verdict.galleyBetter:
      case Verdict.galleyWorse:
      case Verdict.noClearDifference:
        break;
    }
    if (isRate) {
      final ci = c.diffCi;
      if (ci == null) return dash;
      return '${fmtSigned(ci.point)} p.p. '
          '[${fmtSigned(ci.lower)}; ${fmtSigned(ci.upper)}]';
    }
    final ci = c.ci;
    if (ci == null || c.ratio == null) return 'sem razão (mediana 0)';
    return '${fmtNum(c.ratio!, decimals: 2)}× '
        '[${fmtNum(ci.lower, decimals: 2)}–${fmtNum(ci.upper, decimals: 2)}]';
  }

  String _verdictText(
    CellComparison c, {
    required bool reference,
    required bool settleCensored,
    required String Function() na,
    required String Function() failed,
  }) {
    final base = switch (c.verdict) {
      Verdict.notApplicable => na(),
      Verdict.failed => failed(),
      Verdict.notComparable => 'sem animação comparável',
      Verdict.noClearDifference => 'sem diferença clara',
      Verdict.galleyWorse => 'Galley pior',
      Verdict.galleyBetter =>
        c.factor == null
            ? 'Galley melhor'
            : 'Galley melhor (pelo menos ${fmtNum(c.factor!)}×)',
    };
    if (c.verdict == Verdict.notApplicable ||
        c.verdict == Verdict.failed ||
        c.verdict == Verdict.notComparable) {
      return base;
    }
    if (settleCensored) return 'referência, sem afirmação (censurado)';
    return reference ? '$base — referência, sem afirmação' : base;
  }

  // --- 3. diferenças de condição -------------------------------------------

  String _conditions() {
    final b = StringBuffer()
      ..writeln('## 3. Diferenças de condição')
      ..writeln();
    final items = <String>[
      ...info.conditionDifferences,
      for (final r in cfg.readers)
        for (final c in r.conditionDifferences) '`${r.id}`: $c',
      ..._calibrationDifferences(),
    ];

    // pm clear (I2): o prelúdio de todo host; persistsPosition torna-o
    // obrigatório.
    final cleared = <String, (int, int)>{};
    for (final d in details.values) {
      if (d.reader == baselineHostId) continue;
      final (c, n) = cleared[d.reader] ?? (0, 0);
      cleared[d.reader] = (c + (d.pmCleared ? 1 : 0), n + 1);
    }
    final ids = cleared.keys.toList()..sort();
    if (ids.isNotEmpty) {
      items.add(
        '`pm clear` antes de cada execução (prelúdio uniforme, com o livro de '
        'volta e uma abertura de aquecimento sem medida): '
        '${[for (final i in ids) '$i (${cleared[i]!.$1} de ${cleared[i]!.$2})'].join(', ')}',
      );
    }
    final persists = [
      for (final r in cfg.readers)
        if (r.persistsPosition) r.id,
    ];
    if (persists.isNotEmpty) {
      items.add(
        'Leitores que gravam a posição de leitura no próprio armazenamento '
        '(`persistsPosition`): ${persists.join(', ')}; o `pm clear` é o que '
        'impede reabrir na posição salva.',
      );
    }

    // Fonte da resposta e dos quadros perdidos quando não é a principal.
    final jankSources = <String, Set<String>>{};
    for (final d in details.values) {
      if (d.jankSource != null) {
        jankSources.putIfAbsent(d.reader, () => {}).add(d.jankSource!.name);
      }
    }
    for (final id in (jankSources.keys.toList()..sort())) {
      final s = jankSources[id]!;
      if (s.any((x) => x != 'frameTimeline')) {
        items.add(
          'Fonte dos quadros perdidos de `$id`: ${(s.toList()..sort()).join(', ')} '
          '(a principal é `frameTimeline`); a contagem não é do mesmo '
          'instrumento dos outros leitores.',
        );
      }
    }
    final respOdd = <String>{};
    for (final d in details.values) {
      final expected =
          (d.scenario == Scenario.d || d.scenario == Scenario.ePerfetto)
          ? 'perfetto'
          : (d.scenario == Scenario.c || d.scenario == Scenario.eVideo)
          ? 'video'
          : null;
      if (expected != null && d.responseSource != expected) {
        respOdd.add('${d.reader} (${d.scenario.cliName}: ${d.responseSource})');
      }
    }
    if (respOdd.isNotEmpty) {
      items.add(
        'Fonte da resposta ao toque diferente da principal: '
        '${(respOdd.toList()..sort()).join(', ')}.',
      );
    }
    if (items.isEmpty) b.writeln('Nenhuma diferença de condição registrada.');
    for (final i in items) {
      b.writeln('- $i');
    }
    b
      ..writeln()
      ..writeln('### Notas por leitor')
      ..writeln();
    for (final r in cfg.readers) {
      final notes = _readerNotes(r);
      b.writeln('- **${r.id}** (${info.readerVersions[r.id] ?? r.version})');
      if (notes.isEmpty) {
        b.writeln('  - sem observações');
      }
      for (final n in notes) {
        b.writeln('  - $n');
      }
    }
    b.writeln();
    return b.toString();
  }

  /// Diferenças que o `calibration.json` mostra sozinho: `jankSource` e
  /// `fontScale` por leitor.
  List<String> _calibrationDifferences() {
    final readers = (calibration?.json['readers'] as Map?)
        ?.cast<String, Object?>();
    if (readers == null) return const [];
    final out = <String>[];
    for (final key in ['jankSource', 'fontScale']) {
      final values = <String, String>{
        for (final r in cfg.readers)
          if ((readers[r.id] as Map?)?[key] case final v?) r.id: '$v',
      };
      if (values.values.toSet().length > 1) {
        out.add(
          '`$key` difere por leitor (calibration.json): '
          '${[for (final e in values.entries) '`${e.key}` ${e.value}'].join(', ')}'
          '${key == 'jankSource' ? '; a contagem de quadros perdidos não é do mesmo instrumento' : '; a escala da fonte não é igual entre os leitores'}.',
        );
      }
    }
    return out;
  }

  List<String> _readerNotes(ReaderSpec r) {
    final notes = <String>[];
    if (r.webviewRenderer) {
      notes.add(
        'usa WebView (renderer isolado atribuído ao app na memória); os '
        'leitores de WebView usam a WebView do sistema',
      );
    }
    final bj = builds[r.id];
    final ootb = (bj?['outOfTheBox'] as Map?)?.cast<String, Object?>();
    if (ootb != null && ootb['ok'] == false) {
      notes.add(
        '**não compila de fábrica** (com as dependências como resolvidas): '
        '${ootb['error'] ?? 'sem mensagem'}',
      );
    }
    final cons = (bj?['constraints'] as Map?)?.cast<String, Object?>();
    if (cons != null) {
      final pins = [
        for (final e in cons.entries)
          if (e.key != 'reason') '`${e.key}` ${e.value}',
      ];
      notes.add(
        'restrição de dependência transitiva (dentro da faixa declarada pelo '
        'pacote, sem override, fork ou patch): ${pins.join(', ')}'
        '${cons['reason'] == null ? '' : ' — ${cons['reason']}'}',
      );
    }
    final native = (bj?['nativeDependencies'] as Map?)?.cast<String, Object?>();
    final declared = {for (final g in r.nativeDependencies) g};
    final groups = {...declared, ...?native?.keys};
    for (final g in (groups.toList()..sort())) {
      final v = native?[g];
      notes.add(
        'dependência nativa `$g`: '
        '${v ?? 'versão desconhecida (o Gradle não resolveu)'}',
      );
    }
    notes.addAll(r.notes);
    return notes;
  }

  // --- 4. falhas de build ---------------------------------------------------

  String _buildFailures() {
    final flutter = info.toolchain['flutter'] ?? '?';
    final rows = <List<String>>[];
    final seen = <String>{};
    for (final f in info.buildFailures) {
      seen.add(f.host);
      rows.add([
        f.host,
        'não compilou com Flutter $flutter',
        f.reason,
        f.log ?? dash,
      ]);
    }
    for (final r in cfg.readers) {
      if (!r.enabled && seen.add(r.id)) {
        rows.add([
          r.id,
          'não compilou com Flutter $flutter',
          r.disabledReason ?? dash,
          dash,
        ]);
      }
    }
    final b = StringBuffer()
      ..writeln('## 4. Falhas de build')
      ..writeln();
    if (rows.isEmpty) {
      b.writeln('Nenhum host deixou de compilar.');
    } else {
      b.write(mdTable(['host', 'resultado', 'motivo', 'log'], rows));
    }
    b.writeln();
    return b.toString();
  }

  // --- 5. execuções inválidas -----------------------------------------------

  String _invalidRuns() {
    final b = StringBuffer()
      ..writeln('## 5. Execuções inválidas, gestos perdidos e censura')
      ..writeln()
      ..writeln('### Execuções inválidas')
      ..writeln();

    // Resumo por leitor.
    final readers = <String>{for (final c in idx.cells) c.$1}.toList()
      ..sort((a, c) => _readerOrder(a).compareTo(_readerOrder(c)));
    final attempts = <String, int>{};
    final validCount = <String, int>{};
    final reasons = <String, Map<String, int>>{}; // reader -> reason -> n
    for (final c in idx.cells) {
      final reader = c.$1;
      final v = idx.validIds[c]?.length ?? 0;
      final inv = idx.invalid[c] ?? const <String, String>{};
      attempts[reader] = (attempts[reader] ?? 0) + v + inv.length;
      validCount[reader] = (validCount[reader] ?? 0) + v;
      for (final reason in inv.values) {
        final m = reasons.putIfAbsent(reader, () => {});
        m[reason] = (m[reason] ?? 0) + 1;
      }
    }
    final summaryRows = [
      for (final r in readers)
        [
          r,
          '${attempts[r] ?? 0}',
          '${validCount[r] ?? 0}',
          '${(attempts[r] ?? 0) - (validCount[r] ?? 0)}',
        ],
    ];
    if (summaryRows.isNotEmpty) {
      b
        ..write(
          mdTable([
            'leitor',
            'tentativas',
            'válidas',
            'inválidas',
          ], summaryRows),
        )
        ..writeln();
    }

    // Por célula e motivo.
    final cellKeys = idx.invalid.keys.toList()
      ..sort((x, y) {
        final r = _readerOrder(x.$1).compareTo(_readerOrder(y.$1));
        if (r != 0) return r;
        final s = x.$2.index.compareTo(y.$2.index);
        return s != 0 ? s : x.$3.compareTo(y.$3);
      });
    if (cellKeys.isEmpty) {
      b.writeln('Nenhuma execução inválida.');
    } else {
      b.writeln('Por célula (leitor · cenário · livro):');
      b.writeln();
      for (final k in cellKeys) {
        final counts = <String, int>{};
        for (final reason in idx.invalid[k]!.values) {
          counts[reason] = (counts[reason] ?? 0) + 1;
        }
        final keys = counts.keys.toList()..sort();
        b.writeln(
          '- `${k.$1}` · ${k.$2.cliName} · ${k.$3} — '
          '${[for (final r in keys) '$r: ${counts[r]}'].join(', ')}',
        );
      }
    }
    b.writeln();

    // Taxa por motivo por leitor: no total e por cenário (I11).
    b.write(_rates(null));
    for (final sc in Scenario.values) {
      if (sc == Scenario.f) continue;
      if (idx.invalid.keys.any((k) => k.$2 == sc)) b.write(_rates(sc));
    }

    // Células que esgotaram as tentativas.
    final exhausted = <String>[];
    for (final c in idx.cells) {
      if (c.$2 == Scenario.f) continue;
      final v = idx.validIds[c]?.length ?? 0;
      if (v < cfg.repetitions &&
          idx.attempts(c.$1, c.$2, c.$3) >= th.maxAttemptsPerCell) {
        exhausted.add(
          '`${c.$1}` · ${c.$2.cliName} · ${c.$3}: $v de ${cfg.repetitions} '
          'válidas em ${idx.attempts(c.$1, c.$2, c.$3)} tentativas '
          '(teto ${th.maxAttemptsPerCell}, `maxAttemptsPerCell`)',
        );
      }
    }
    exhausted.sort();
    if (exhausted.isNotEmpty) {
      b.writeln('Células dadas como "falhou" por esgotar as tentativas:');
      b.writeln();
      for (final e in exhausted) {
        b.writeln('- $e');
      }
      b.writeln();
    }

    b.write(_gestureLedger(valid: true));
    b.write(_gestureLedger(valid: false));
    return b.toString();
  }

  /// Taxa de cada motivo por leitor (inválidas com o motivo ÷ tentativas do
  /// leitor), no total ([sc] nulo) ou num cenário, e o aviso de assimetria.
  String _rates(Scenario? sc) {
    final attempts = <String, int>{};
    final reasons = <String, Map<String, int>>{};
    for (final c in idx.cells) {
      if (sc != null && c.$2 != sc) continue;
      final reader = c.$1;
      final inv = idx.invalid[c] ?? const <String, String>{};
      attempts[reader] =
          (attempts[reader] ?? 0) + (idx.validIds[c]?.length ?? 0) + inv.length;
      for (final reason in inv.values) {
        final m = reasons.putIfAbsent(reader, () => {});
        m[reason] = (m[reason] ?? 0) + 1;
      }
    }
    final allReasons = {for (final m in reasons.values) ...m.keys}.toList()
      ..sort();
    final measured = [
      for (final r in attempts.keys)
        if (r != baselineHostId && attempts[r]! > 0) r,
    ]..sort((a, c) => _readerOrder(a).compareTo(_readerOrder(c)));
    final b = StringBuffer();
    if (allReasons.isEmpty || measured.isEmpty) return '';
    final where = sc == null ? 'no total' : 'no cenário ${sc.cliName}';
    b
      ..writeln(
        'Taxa por motivo e por leitor $where (inválidas com o motivo ÷ '
        'tentativas do leitor):',
      )
      ..writeln();
    double rate(String reader, String reason) =>
        100 * (reasons[reader]?[reason] ?? 0) / attempts[reader]!;
    b
      ..write(
        mdTable(
          ['motivo', ...measured],
          [
            for (final reason in allReasons)
              [
                reason,
                for (final r in measured)
                  '${fmtNum(rate(r, reason))}% '
                      '(${reasons[r]?[reason] ?? 0} de ${attempts[r]})',
              ],
          ],
        ),
      )
      ..writeln();
    final warns = <String>[];
    for (final reason in allReasons) {
      for (var i = 0; i < measured.length; i++) {
        for (var j = i + 1; j < measured.length; j++) {
          final x = rate(measured[i], reason), y = rate(measured[j], reason);
          if ((x - y).abs() >= asymmetryPp - 1e-9) {
            warns.add(
              '- **Aviso de assimetria ($where):** o motivo `$reason` difere '
              'em ${fmtNum((x - y).abs())} pontos percentuais entre '
              '`${measured[i]}` (${fmtNum(x)}%) e `${measured[j]}` '
              '(${fmtNum(y)}%); a seleção das execuções válidas pode '
              'favorecer um dos leitores.',
            );
          }
        }
      }
    }
    if (warns.isEmpty) {
      b.writeln(
        'Sem assimetria $where: nenhum motivo difere em '
        '${fmtNum(asymmetryPp, decimals: 0)} pontos percentuais ou mais '
        'entre dois leitores.',
      );
    } else {
      warns.forEach(b.writeln);
    }
    b.writeln();
    return b.toString();
  }

  int _readerOrder(String id) {
    if (id == galleyId) return 0;
    if (id == baselineHostId) return 1000;
    final i = cfg.readers.indexWhere((r) => r.id == id);
    return i < 0 ? 999 : i + 1;
  }

  String _gestureLedger({required bool valid}) {
    final tally = <String, Map<String, int>>{};
    var any = false;
    void add(String reader, String key, int n) {
      final m = tally.putIfAbsent(reader, () => {});
      m[key] = (m[key] ?? 0) + n;
    }

    final ids = details.keys.toList()..sort();
    for (final id in ids) {
      final d = details[id]!;
      if ((d.invalidReason == null) != valid) continue;
      final gs = d.gestures;
      final js = d.jank;
      if (gs != null && gs.isNotEmpty) {
        any = true;
        add(d.reader, 'runs', 1);
        add(d.reader, 'gestos', gs.length);
        var censoredRun = false;
        for (var i = 0; i < gs.length; i++) {
          final g = gs[i];
          if (g.responseLost) {
            add(d.reader, 'perdidos', 1);
          } else if (g.responseContaminated) {
            add(
              d.reader,
              i > 0 && gs[i - 1].responseLost
                  ? 'contaminados-pos-perdido'
                  : 'contaminados-roi-mudando',
              1,
            );
          } else if (g.captureDuringSettle) {
            add(d.reader, 'captura-durante-assentamento', 1);
          }
          if (!g.responseLost && g.settleCensored) {
            add(d.reader, 'assentamento-censurado', 1);
            censoredRun = true;
          }
        }
        if (d.extra['settleLowerBound'] == true || censoredRun) {
          add(d.reader, 'runs-censuradas', 1);
        }
      }
      if (js != null && js.isNotEmpty) {
        any = true;
        add(d.reader, 'runs', 1);
        add(d.reader, 'gestos', js.length);
        for (final j in js) {
          if (j.lost == GestureLoss.noInput) {
            add(d.reader, 'perdidos-sem-entrada', 1);
          }
          if (j.lost == GestureLoss.noPresentation) {
            add(d.reader, 'perdidos-sem-apresentacao', 1);
          }
        }
        final caps = d.extra['captureDuringAnimation'];
        if (caps is List) {
          add(d.reader, 'captura-durante-animacao', caps.length);
        }
      }
    }
    final b = StringBuffer()
      ..writeln(
        '### Gestos perdidos, contaminados e censurados '
        '(execuções ${valid ? 'válidas' : 'inválidas'})',
      )
      ..writeln();
    if (!any) {
      b.writeln(
        'Sem detalhes de gestos (`runs/<run_id>.json`) nas execuções '
        '${valid ? 'válidas' : 'inválidas'}.',
      );
      b.writeln();
      return b.toString();
    }
    final readers = tally.keys.toList()
      ..sort((a, c) => _readerOrder(a).compareTo(_readerOrder(c)));
    String n(String r, String k) => '${tally[r]![k] ?? 0}';
    b
      ..writeln(
        'Contados nas execuções ${valid ? 'válidas' : 'inválidas'}, por leitor (um gesto conta num '
        'motivo só; "perdido" sai de todas as medidas, "contaminado" só da '
        'resposta e, se vier de gesto perdido, do assentamento). Efeito de '
        'seleção: leitores com mais gestos fora das estatísticas medem '
        'menos gestos.',
      )
      ..writeln()
      ..write(
        mdTable(
          [
            'leitor',
            'execuções',
            'gestos',
            'perdidos',
            'perdidos (sem entrada)',
            'perdidos (sem apresentação)',
            'contaminados (após perdido)',
            'contaminados (ROI mudando)',
            'captura durante o assentamento',
            'captura durante a animação',
            'assentamentos censurados',
            'execuções com mediana censurada',
          ],
          [
            for (final r in readers)
              [
                r,
                n(r, 'runs'),
                n(r, 'gestos'),
                n(r, 'perdidos'),
                n(r, 'perdidos-sem-entrada'),
                n(r, 'perdidos-sem-apresentacao'),
                n(r, 'contaminados-pos-perdido'),
                n(r, 'contaminados-roi-mudando'),
                n(r, 'captura-durante-assentamento'),
                n(r, 'captura-durante-animacao'),
                n(r, 'assentamento-censurado'),
                n(r, 'runs-censuradas'),
              ],
          ],
        ),
      )
      ..writeln();
    return b.toString();
  }

  // --- 6. camada de conteúdo e jankSource ----------------------------------

  String _layers() {
    final b = StringBuffer()
      ..writeln('## 6. Camada de conteúdo e fonte dos quadros perdidos')
      ..writeln();
    final rows = <List<String>>[];
    final keys = <(String, Scenario)>{};
    for (final d in details.values) {
      if (d.invalidReason == null &&
          (d.scenario == Scenario.d || d.scenario == Scenario.ePerfetto)) {
        keys.add((d.reader, d.scenario));
      }
    }
    final sorted = keys.toList()
      ..sort((x, y) {
        final r = _readerOrder(x.$1).compareTo(_readerOrder(y.$1));
        return r != 0 ? r : x.$2.index.compareTo(y.$2.index);
      });
    for (final (reader, sc) in sorted) {
      final ds = [
        for (final d in details.values)
          if (d.reader == reader && d.scenario == sc && d.invalidReason == null)
            d,
      ];
      final sources = {
        for (final d in ds)
          if (d.jankSource != null) d.jankSource!.name,
      }.toList()..sort();
      final layers = <String, int>{};
      for (final d in ds) {
        if (d.contentLayer != null) {
          layers[d.contentLayer!] = (layers[d.contentLayer!] ?? 0) + 1;
        }
      }
      final layerKeys = layers.keys.toList()..sort();
      final types = <String, int>{};
      for (final d in ds) {
        for (final j in d.jank ?? const <GestureJank>[]) {
          for (final e in (j.jankTypes ?? const <String, int>{}).entries) {
            types[e.key] = (types[e.key] ?? 0) + e.value;
          }
        }
      }
      final typeKeys = types.keys.toList()..sort();
      rows.add([
        reader,
        sc.cliName,
        sources.isEmpty ? dash : sources.join(', '),
        layerKeys.isEmpty
            ? dash
            : [for (final l in layerKeys) '$l (${layers[l]})'].join(', '),
        typeKeys.isEmpty
            ? dash
            : [for (final t in typeKeys) '$t: ${types[t]}'].join(', '),
      ]);
    }
    if (rows.isEmpty) {
      b.writeln('Sem detalhes de execuções de Perfetto.');
    } else {
      b.writeln(
        '`frameTimeline` = FrameTimeline do SurfaceFlinger (a principal); '
        '`bufferTx` = contador `BufferTX` da camada, para os leitores sem '
        'FrameTimeline; os números dos dois instrumentos não são '
        'intercambiáveis. Tipos de jank: soma nos gestos medidos.',
      );
      b.writeln();
      b.write(
        mdTable([
          'leitor',
          'cenário',
          'jankSource',
          'camada de conteúdo (execuções)',
          'tipos de jank',
        ], rows),
      );
    }
    b.writeln();
    return b.toString();
  }

  // --- 7. conferência vídeo × Perfetto -------------------------------------

  String _crossCheck() {
    final b = StringBuffer()
      ..writeln('## 7. Conferência vídeo × Perfetto')
      ..writeln()
      ..writeln(
        'Quadros perdidos por gesto pelos dois instrumentos divergem se as '
        'medianas diferem em mais de 1 quadro.',
      )
      ..writeln();
    final rows = <List<String>>[];
    final diverging = <String>{};
    for (final entry in _perfettoPair.entries) {
      for (final r in cfg.readers) {
        for (final book in cfg.scenarios[entry.key]!.books) {
          final video = <int>[];
          final perfetto = <int>[];
          for (final d in details.values) {
            if (d.reader != r.id || d.book != book || d.invalidReason != null) {
              continue;
            }
            if (d.scenario == entry.key) {
              for (final g in d.gestures ?? const <GestureTiming>[]) {
                if (!g.responseLost && g.videoDropped != null) {
                  video.add(g.videoDropped!);
                }
              }
            } else if (d.scenario == entry.value) {
              for (final j in d.jank ?? const <GestureJank>[]) {
                if (j.lost == null) perfetto.add(j.dropped!);
              }
            }
          }
          if (video.isEmpty || perfetto.isEmpty) continue;
          final div = crossCheckDiverges(video, perfetto);
          if (div) diverging.add(r.id);
          rows.add([
            r.id,
            '${entry.key.cliName} × ${entry.value.cliName}',
            book,
            fmtNum(median([for (final v in video) v.toDouble()])),
            fmtNum(median([for (final v in perfetto) v.toDouble()])),
            div ? 'diverge' : 'confere',
          ]);
        }
      }
    }
    if (rows.isEmpty) {
      b.writeln('Sem pares de execuções de vídeo e Perfetto para conferir.');
    } else {
      b.write(
        mdTable([
          'leitor',
          'cenários',
          'livro',
          'mediana vídeo',
          'mediana Perfetto',
          'conferência',
        ], rows),
      );
      b.writeln();
      if (diverging.isEmpty) {
        b.writeln('Nenhum leitor diverge.');
      } else {
        b.writeln(
          'Leitores que divergem: ${(diverging.toList()..sort()).join(', ')}.',
        );
      }
    }
    b.writeln();
    return b.toString();
  }

  // --- 8. segundo dia ---------------------------------------------------------

  ({String text, MarginSpec margin}) _day2() {
    final b = StringBuffer()
      ..writeln('## 8. Reprodutibilidade do segundo dia')
      ..writeln();
    final rule = cfg.stats.day2Rule;
    final hiS = fmtNum(cfg.stats.marginHi, decimals: 2);
    final loS = fmtNum(cfg.stats.marginLo, decimals: 2);
    b
      ..writeln(
        'Regra congelada (`stats.day2Rule`): `$rule`. A abertura fria do '
        '`$_day2Book` é repetida num segundo dia; `d` é a maior divergência '
        'entre as medianas dos dois dias entre os leitores repetidos '
        '(`max(d2/d1, d1/d2)`). Se a mediana do dia 2 de algum leitor cai '
        'fora do intervalo de ordem do dia 1, a campanha não reproduziu e a '
        'margem exigida de **todas** as afirmações passa a ser '
        '`$hiS × d` (margem alta) e `$loS / d` (margem baixa); a margem dos '
        'quadros perdidos, em pontos percentuais, também é multiplicada por '
        '`d`.',
      )
      ..writeln();
    final d2 = day2Idx;
    if (d2 == null) {
      b
        ..writeln(
          'Segundo dia não fornecido (`--day2`): vale a margem do primeiro '
          'dia, $hiS / $loS.',
        )
        ..writeln();
      return (text: b.toString(), margin: baseMargin);
    }
    final info2 = day2Info;
    if (info2 != null) {
      final starts = [
        for (final s in info2.sessions) s.startedAt.toUtc().toIso8601String(),
      ];
      b.writeln(
        'Dia 2: ${info2.sessions.length} sessão(ões)'
        '${starts.isEmpty ? '' : ' (início ${starts.first})'}.',
      );
      if (info2.galleyCommit != info.galleyCommit) {
        b.writeln(
          '**Atenção:** o commit do Galley do dia 2 '
          '(`${info2.galleyCommit ?? dash}`) difere do dia 1 '
          '(`${info.galleyCommit ?? dash}`).',
        );
      }
      b.writeln();
    }
    final medians = <String, (double, double)>{};
    final rows = <List<String>>[];
    var reproduced = true;
    for (final r in cfg.readers) {
      final x1 = idx.cell(r.id, _day2Scenario, _day2Book, _day2Metric);
      final x2 = d2.cell(r.id, _day2Scenario, _day2Book, _day2Metric);
      if (x1.length < cellRuns || x2.length < cellRuns) continue;
      final s1 = cellStats(x1);
      final m2 = median(x2);
      final ok = reproduces(s1, m2);
      if (!ok) reproduced = false;
      if (s1.median > 0 && m2 > 0) medians[r.id] = (s1.median, m2);
      final dev = s1.median > 0 && m2 > 0
          ? (m2 > s1.median ? m2 / s1.median : s1.median / m2)
          : null;
      rows.add([
        r.id,
        '${fmtNum(s1.median)} [${fmtNum(s1.orderLo)}–${fmtNum(s1.orderHi)}]',
        fmtNum(m2),
        dev == null ? dash : fmtTrim(dev),
        ok ? 'sim' : 'não',
      ]);
    }
    if (medians.isEmpty) {
      b
        ..writeln(
          'Nenhum leitor com 10 execuções válidas nos dois dias na célula '
          'repetida (`$_day2Metric`, `$_day2Book`): `d` não pôde ser '
          'calculado; vale a margem do primeiro dia, $hiS / $loS.',
        )
        ..writeln();
      return (text: b.toString(), margin: baseMargin);
    }
    final d = dayDeviation(medians);
    final MarginSpec m;
    try {
      m = marginAfterDay2(baseMargin, rule: rule, reproduced: reproduced, d: d);
    } on ArgumentError catch (e) {
      b
        ..writeln('Regra do dia 2 não aplicável: ${e.message}.')
        ..writeln();
      return (text: b.toString(), margin: baseMargin);
    }
    b
      ..write(
        mdTable([
          'leitor',
          'dia 1: mediana [2º–9º]',
          'dia 2: mediana',
          'd do leitor',
          'reproduziu',
        ], rows),
      )
      ..writeln()
      ..writeln('- **d** (pior leitor): ${fmtTrim(d)}')
      ..writeln('- **Reproduziu:** ${reproduced ? 'sim' : 'não'}');
    if (reproduced) {
      b.writeln(
        '- **Margem que vale para todas as afirmações:** a do primeiro '
        'dia, ${fmtTrim(m.hi)} / ${fmtTrim(m.lo)}',
      );
    } else {
      b.writeln(
        '- **Margem que passou a valer para todas as afirmações:** '
        '${fmtTrim(m.hi)} / ${fmtTrim(m.lo)} '
        '(`$hiS × d` = ${fmtTrim(m.hi)}; `$loS / d` = ${fmtTrim(m.lo)}; '
        'quadros perdidos: ${fmtTrim(m.droppedPp ?? 0)} p.p.)',
      );
    }
    b
      ..writeln('- Na célula repetida vale o pior dos dois dias para o Galley.')
      ..writeln();
    return (text: b.toString(), margin: m);
  }

  // --- 9. distância rolada ----------------------------------------------------

  String _scrollDistance() {
    final b = StringBuffer()
      ..writeln('## 9. Distância rolada por swipe')
      ..writeln()
      ..writeln(
        'Mediana por execução da distância rolada em cada swipe (px na '
        'escala do vídeo). Referência, sem afirmação: o mesmo gesto rola '
        'quantidades diferentes de conteúdo em leitores diferentes.',
      )
      ..writeln();
    final rows = <List<String>>[];
    for (final book in cfg.scenarios[Scenario.eVideo]!.books) {
      for (final r in cfg.readers) {
        final xs = idx.cell(r.id, Scenario.eVideo, book, 'scroll-px');
        if (xs.isEmpty) continue;
        rows.add([
          r.id,
          book,
          xs.length < cellRuns
              ? '${fmtInt(median(xs))} (${xs.length} de $cellRuns)'
              : () {
                  final s = cellStats(xs);
                  return '${fmtInt(s.median)} '
                      '[${fmtInt(s.orderLo)}–${fmtInt(s.orderHi)}]';
                }(),
        ]);
      }
    }
    if (rows.isEmpty) {
      b.writeln('Sem medidas de distância rolada.');
    } else {
      b.write(mdTable(['leitor', 'livro', 'mediana [2º–9º] (px)'], rows));
    }
    b.writeln();
    return b.toString();
  }

  // --- 10. APK ------------------------------------------------------------------

  int? _apkBytes(String host, String metric) {
    final v = idx.records(host, Scenario.f, 'apk', metric);
    return v.isEmpty ? null : v.last.value!.round();
  }

  Map<String, DeterministicComparison> _apkComparisons() {
    final g = _apkBytes(galleyId, apkClaimMetric);
    if (g == null || g <= 0) return const {};
    return {
      for (final r in competitors)
        if (_apkBytes(r.id, apkClaimMetric) case final o? when o > 0)
          r.id: compareDeterministic(g, o, margin: margin),
    };
  }

  String _apkSection(Map<String, DeterministicComparison> apk) {
    final b = StringBuffer()
      ..writeln('## 10. Tamanho do APK')
      ..writeln()
      ..writeln(
        'Medida exata (um APK por host, `${info.targetAbi ?? 'armeabi-v7a'}`), '
        'sem IC. Tamanho de download (`apkanalyzer`), acréscimo sobre o '
        '`baseline` (host sem leitor) e o Galley contra cada leitor (relativo '
        'ao leitor). **Nota:** os leitores de WebView usam a WebView do '
        'sistema, que não está no APK.',
      )
      ..writeln();
    final base = _apkBytes(baselineHostId, apkClaimMetric);
    final g = _apkBytes(galleyId, apkClaimMetric);
    final hosts = [for (final r in cfg.readers) r.id, baselineHostId];
    final rows = <List<String>>[];
    String vsBase(int? x) {
      if (x == null || base == null || base <= 0) return dash;
      final d = x - base;
      return '${fmtSigned(d.toDouble(), decimals: 0)} bytes '
          '(${fmtSigned(d / base * 100)}%)';
    }

    String vsGalley(String host, int? x) {
      if (host == galleyId || host == baselineHostId) return dash;
      if (x == null || g == null || g <= 0 || x <= 0) return dash;
      final delta = g - x; // Galley − leitor
      return '${fmtSigned(delta.toDouble(), decimals: 0)} bytes '
          '(${fmtSigned(delta / x * 100)}%)';
    }

    for (final h in hosts) {
      final dl = _apkBytes(h, apkClaimMetric);
      final file = _apkBytes(h, 'apk-file-bytes');
      if (dl == null && file == null) {
        final r = _spec(h);
        rows.add([
          h,
          dash,
          dash,
          dash,
          r != null && !built(r) ? 'não compilou' : 'sem medida',
        ]);
        continue;
      }
      rows.add([
        h,
        dl == null ? dash : fmtInt(dl),
        file == null ? dash : fmtInt(file),
        h == baselineHostId ? dash : vsBase(dl),
        h == galleyId || h == baselineHostId ? dash : vsGalley(h, dl),
      ]);
    }
    b
      ..write(
        mdTable([
          'leitor',
          'download (bytes)',
          'arquivo (bytes)',
          'acréscimo sobre o baseline',
          'Galley − leitor (bytes, % do leitor)',
        ], rows),
      )
      ..writeln();
    final lightweight = [
      for (final e in apk.entries)
        if (e.value.clearForLightweight) e.key,
    ];
    b.writeln(
      lightweight.isEmpty
          ? 'Nenhum leitor com APK maior o bastante (≥ ${fmtNum(margin.hi, decimals: 2)}× o do Galley) para a palavra "leve".'
          : 'APK com margem clara para "leve" (≥ ${fmtNum(margin.hi, decimals: 2)}× o do Galley): ${lightweight.join(', ')} (a palavra só sai com a memória também).',
    );
    b.writeln();
    return b.toString();
  }

  // --- 11. afirmações ---------------------------------------------------------

  String _claimsSection(List<Claim> claims) {
    final b = StringBuffer()
      ..writeln('## 11. Afirmações permitidas')
      ..writeln()
      ..writeln(
        'Só as métricas de `claimMetrics`, só com margem clara a favor do '
        'Galley, dentro do mesmo cenário. O assentamento nunca gera frase.',
      )
      ..writeln();
    if (claims.isEmpty) {
      b.writeln('Nenhuma afirmação permitida pelos resultados.');
    }
    for (final c in claims) {
      b
        ..writeln('- **${c.pt}**')
        ..writeln('  - EN: ${c.en}')
        ..writeln('  - id: `${c.id}`')
        ..writeln('  - condições: ${c.conditions.join('; ')}');
    }
    b.writeln();
    return b.toString();
  }
}
