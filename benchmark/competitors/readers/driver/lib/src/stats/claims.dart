// ignore_for_file: implementation_imports

// Afirmações permitidas pelo comparativo (spec §11, Task 14).
//
// Só as métricas de [claimMetrics] geram frase, só com margem clara a favor
// do Galley (`galleyBetter`), e as regras de generalização valem dentro do
// mesmo cenário (frase de quadros perdidos nas viradas nunca usa células da
// rolagem):
// - por concorrente e livro, uma frase com o fator ("pelo menos N×") e,
//   com fator ≥ 2, também a de "várias vezes";
// - "abrir livros" (sem citar o livro) só com margem em `small` **e**
//   `large`, com o fator do mais fraco dos dois;
// - "os leitores existentes" só com margem contra **cada** concorrente
//   medido naquela célula (pelo menos dois); `notApplicable` conta como
//   ausente e a frase cita os nomes medidos; `failed` ou `notComparable`
//   bloqueiam. Sem isso, com margem contra dois ou mais, a frase cita os
//   nomes;
// - quadros perdidos (`dropped-rate`, [rateMetrics]): comparados pela
//   diferença das taxas, a frase diz os valores absolutos ("0,0% no Galley
//   contra 5,0% no x"), sem fator nem "várias vezes"; só com janela de
//   animação comparável nos dois leitores (o `notComparable` da célula);
// - APK: regra determinística, "APK X MB menor (−Y%)", sem fator nem IC;
// - "leve" só com margem em `pss-after-open` (em todos os livros medidos
//   contra o concorrente) **e** `clearForLightweight` no APK contra o mesmo
//   concorrente; senão ficam as frases de cada eixo.

import 'dart:convert';
import 'dart:math' as math;

import 'package:galley_benchmark/src/modes/stats.dart';

import '../config/campaign_config.dart';
import 'comparison.dart';

/// As únicas métricas que geram frase (I4), na ordem das frases. Ficam só no
/// relatório, sem frase: `open-cold-first-ink`, `open-warm-first-ink`,
/// `am-start-total`, `turn-settle`, `scroll-settle`,
/// `dropped-per-gesture` (contagem por gesto; a frase vem de `dropped-rate`),
/// `video-dropped-per-gesture`, `scroll-px`, `frame-interval-*`,
/// `jank-type-*`, `apk-file-bytes`, `apk-lib-bytes`, `apk-dex-bytes`,
/// `apk-delta-bytes` e tudo do `baseline`.
const List<String> claimMetrics = [
  'open-cold-text-stable',
  'open-warm-text-stable',
  'open-cpu-ms',
  'turn-response',
  'scroll-response',
  'dropped-rate',
  'cpu-ms-sequence',
  'cpu-ms-per-gesture',
  'pss-after-open',
  'pss-after-turns',
  apkClaimMetric,
];

/// Métrica do APK com frase (regra determinística, fora do mapa de células).
const String apkClaimMetric = 'apk-download-bytes';

/// Métricas de abertura: as únicas com a frase "abrir livros".
const List<String> _openMetrics = [
  'open-cold-text-stable',
  'open-warm-text-stable',
  'open-cpu-ms',
];

/// Livros exigidos para a frase sem livro.
const List<String> _generalBooks = ['small', 'large'];

/// Uma frase permitida, com o que a sustenta.
final class Claim {
  const Claim({
    required this.id,
    required this.pt,
    required this.en,
    required this.scenario,
    required this.metric,
    required this.cells,
    required this.ratio,
    required this.ci,
    required this.conditions,
    this.difference,
    this.diffCi,
  });

  final String id;
  final String pt;
  final String en;
  final Scenario scenario;
  final String metric;

  /// Células que sustentam a frase.
  final List<CellKey> cells;

  /// Razão da célula mais fraca (a do fator anunciado); no APK,
  /// `outro / galley`.
  final double? ratio;
  final RatioInterval? ci;

  /// Condições verificadas (para o relatório).
  final List<String> conditions;

  /// Taxas ([rateMetrics]): diferença concorrente − Galley (pp) e o IC da
  /// célula mais fraca; `null` nas razões.
  final double? difference;
  final DiffInterval? diffCi;

  Map<String, Object?> toJson() => {
    'id': id,
    'pt': pt,
    'en': en,
    'scenario': scenario.cliName,
    'metric': metric,
    'cells': [for (final c in cells) c.toString()],
    'ratio': ratio,
    'ci': ciJson(ci),
    'conditions': conditions,
    'difference': difference,
    'diffCi': ciJson(diffCi),
  };
}

/// JSON das frases (lista, na ordem de [allowedClaims]).
String claimsJson(List<Claim> claims) =>
    const JsonEncoder.withIndent('  ')
        .convert([for (final c in claims) c.toJson()]);

/// As frases que os resultados permitem. [cells] traz as células de todas as
/// métricas (as fora de [claimMetrics] são ignoradas); [apk] é o
/// `apk-download-bytes` por concorrente; [competitors] dá a ordem das
/// frases e o conjunto de concorrentes.
List<Claim> allowedClaims(
  Map<CellKey, CellComparison> cells,
  Map<String, DeterministicComparison> apk, {
  required List<String> competitors,
}) {
  final out = <Claim>[];

  // Células agrupadas por (cenário, métrica, livro).
  final groups = <(Scenario, String, String), Map<String, CellComparison>>{};
  for (final MapEntry(key: k, value: c) in cells.entries) {
    if (!claimMetrics.contains(k.metric) || k.metric == apkClaimMetric) {
      continue;
    }
    if (!competitors.contains(k.competitor)) continue;
    groups.putIfAbsent((k.scenario, k.metric, k.book), () => {})[k.competitor] =
        c;
  }
  final keys = groups.keys.toList()
    ..sort((a, b) {
      final s = a.$1.index.compareTo(b.$1.index);
      if (s != 0) return s;
      final m = claimMetrics
          .indexOf(a.$2)
          .compareTo(claimMetrics.indexOf(b.$2));
      if (m != 0) return m;
      return a.$3.compareTo(b.$3);
    });

  for (final key in keys) {
    final (scenario, metric, book) = key;
    final group = groups[key]!;
    final better = <String>[];
    for (final c in competitors) {
      final cmp = group[c];
      if (cmp == null || cmp.verdict != Verdict.galleyBetter) continue;
      better.add(c);
      out.addAll(
        _factorClaims(
          id: '${scenario.cliName}/$metric/$book/$c',
          scenario: scenario,
          metric: metric,
          book: book,
          target: _Target.names([c]),
          support: {CellKey(scenario, metric, book, c): cmp},
          conditions: [..._cellConditions(metric)],
        ),
      );
    }
    final measured = [
      for (final c in competitors)
        if (group[c] != null && group[c]!.verdict != Verdict.notApplicable) c,
    ];
    // Concorrente sem célula não conta como ausente (só `notApplicable`
    // explícito): o portão da frase plural fica fechado.
    final blocked =
        competitors.any((c) => group[c] == null) ||
        measured.any((c) => _blocks(group[c]!.verdict));
    final support = {
      for (final c in better) CellKey(scenario, metric, book, c): group[c]!,
    };
    if (!blocked && measured.length >= 2 && better.length == measured.length) {
      out.addAll(
        _factorClaims(
          id: '${scenario.cliName}/$metric/$book/existentes',
          scenario: scenario,
          metric: metric,
          book: book,
          target: _Target.existing(measured),
          support: support,
          conditions: [
            ..._cellConditions(metric),
            'margem clara contra cada concorrente medido: ${measured.join(', ')}',
          ],
        ),
      );
    } else if (better.length >= 2) {
      out.addAll(
        _factorClaims(
          id: '${scenario.cliName}/$metric/$book/${better.join('+')}',
          scenario: scenario,
          metric: metric,
          book: book,
          target: _Target.names(better),
          support: support,
          conditions: [..._cellConditions(metric)],
        ),
      );
    }
  }

  out.addAll(_bookGeneralClaims(groups, competitors));
  out.addAll(_apkClaims(apk, competitors));
  out.addAll(_lightweightClaims(cells, apk, competitors));
  return out;
}

bool _blocks(Verdict v) => v == Verdict.failed || v == Verdict.notComparable;

List<String> _cellConditions(String metric) => [
  if (rateMetrics.contains(metric))
    'margem clara: IC 95% inteiro da diferença das taxas (concorrente − '
        'Galley) além de droppedMarginPp e intervalos de ordem sem '
        'sobreposição'
  else
    'margem clara: IC 95% inteiro da razão além da margem e intervalos de '
        'ordem sem sobreposição',
  if (rateMetrics.contains(metric))
    'janela de animação comparável (jankComparable) nos dois leitores',
];

/// "Abrir livros": margem em `small` e `large`, por concorrente e contra
/// todos os medidos.
List<Claim> _bookGeneralClaims(
  Map<(Scenario, String, String), Map<String, CellComparison>> groups,
  List<String> competitors,
) {
  final out = <Claim>[];
  for (final scenario in Scenario.values) {
    for (final metric in _openMetrics) {
      final perBook = [
        for (final b in _generalBooks) groups[(scenario, metric, b)],
      ];
      if (perBook.any((g) => g == null)) continue;
      bool betterIn(String c) =>
          perBook.every((g) => g![c]?.verdict == Verdict.galleyBetter);
      Map<CellKey, CellComparison> supportOf(List<String> cs) => {
        for (final c in cs)
          for (var i = 0; i < _generalBooks.length; i++)
            CellKey(scenario, metric, _generalBooks[i], c): perBook[i]![c]!,
      };
      final bookCondition =
          'margem clara em ${_generalBooks.join(' e ')} (fator do mais fraco)';
      final better = [
        for (final c in competitors)
          if (betterIn(c)) c,
      ];
      for (final c in better) {
        out.addAll(
          _factorClaims(
            id: '${scenario.cliName}/$metric/livros/$c',
            scenario: scenario,
            metric: metric,
            book: null,
            target: _Target.names([c]),
            support: supportOf([c]),
            conditions: [..._cellConditions(metric), bookCondition],
          ),
        );
      }
      final measured = [
        for (final c in competitors)
          if (perBook.any(
            (g) => g![c] != null && g[c]!.verdict != Verdict.notApplicable,
          ))
            c,
      ];
      final blocked = competitors.any(
        (c) => perBook.any((g) => g![c] == null || _blocks(g[c]!.verdict)),
      );
      if (!blocked && measured.length >= 2 && measured.every(better.contains)) {
        out.addAll(
          _factorClaims(
            id: '${scenario.cliName}/$metric/livros/existentes',
            scenario: scenario,
            metric: metric,
            book: null,
            target: _Target.existing(measured),
            support: supportOf(measured),
            conditions: [
              ..._cellConditions(metric),
              bookCondition,
              'margem clara contra cada concorrente medido: '
                  '${measured.join(', ')}',
            ],
          ),
        );
      }
    }
  }
  return out;
}

List<Claim> _apkClaims(
  Map<String, DeterministicComparison> apk,
  List<String> competitors,
) => [
  for (final c in competitors)
    if (apk[c] case final d? when d.verdict == Verdict.galleyBetter)
      Claim(
        id: '${Scenario.f.cliName}/$apkClaimMetric/$c',
        pt: 'APK ${_apkDelta(d, pt: true)} que o $c',
        en: 'APK ${_apkDelta(d, pt: false)} than $c',
        scenario: Scenario.f,
        metric: apkClaimMetric,
        cells: [CellKey(Scenario.f, apkClaimMetric, '', c)],
        ratio: d.relative,
        ci: null,
        conditions: const [
          'comparação direta do tamanho de download (medida exata, sem IC)',
        ],
      ),
];

/// `2,0 MB menor (−20,0%)` / `2.0 MB smaller (−20.0%)`: delta absoluto em MB
/// decimais e relativo ao concorrente.
/// Abaixo de 0,1 MB, em kB inteiros (não sai "0,0 MB").
String _apkDelta(DeterministicComparison d, {required bool pt}) {
  final size = d.deltaBytes < 100000
      ? '${(d.deltaBytes / 1e3).round()} kB'
      : '${_num(d.deltaBytes / 1e6, pt: pt)} MB';
  final pct = _num(d.deltaBytes / d.otherBytes * 100, pt: pt);
  return pt ? '$size menor (−$pct%)' : '$size smaller (−$pct%)';
}

/// "Leve": margem em todo `pss-after-open` medido contra o concorrente e
/// APK com `clearForLightweight`.
List<Claim> _lightweightClaims(
  Map<CellKey, CellComparison> cells,
  Map<String, DeterministicComparison> apk,
  List<String> competitors,
) {
  final out = <Claim>[];
  final pssBooks = {
    for (final k in cells.keys)
      if (k.metric == 'pss-after-open') (k.scenario, k.book),
  };
  for (final c in competitors) {
    final d = apk[c];
    if (d == null ||
        d.verdict != Verdict.galleyBetter ||
        !d.clearForLightweight) {
      continue;
    }
    final pss = {
      for (final MapEntry(key: k, value: v) in cells.entries)
        if (k.metric == 'pss-after-open' &&
            k.competitor == c &&
            v.verdict != Verdict.notApplicable)
          k: v,
    };
    // Todo livro com PSS medido (contra qualquer concorrente) precisa de
    // célula deste concorrente: falta bloqueia; só `notApplicable` explícito
    // conta como ausente.
    final missingBook = pssBooks.any(
      (b) => !cells.keys.any(
        (k) =>
            k.metric == 'pss-after-open' &&
            k.competitor == c &&
            k.scenario == b.$1 &&
            k.book == b.$2,
      ),
    );
    if (missingBook ||
        pss.isEmpty ||
        pss.values.any((v) => v.verdict != Verdict.galleyBetter)) {
      continue;
    }
    final weakest = _weakest(pss);
    out.add(
      Claim(
        id: 'leve/$c',
        pt:
            'É mais leve que o $c: usa menos memória depois de abrir os '
            'livros medidos e o APK é ${_apkDelta(d, pt: true)}',
        en:
            'Lighter than $c: uses less memory after opening the measured '
            'books and its APK is ${_apkDelta(d, pt: false)}',
        scenario: weakest.key.scenario,
        metric: 'pss-after-open',
        cells: [...pss.keys, CellKey(Scenario.f, apkClaimMetric, '', c)],
        ratio: weakest.value.ratio,
        ci: weakest.value.ci,
        conditions: [
          ..._cellConditions('pss-after-open'),
          'margem clara em pss-after-open em todos os livros medidos',
          'APK de download ≥ margem (clearForLightweight)',
        ],
      ),
    );
  }
  return out;
}

/// A célula de menor `ci.lower` (a do fator anunciado).
MapEntry<CellKey, CellComparison> _weakest(
  Map<CellKey, CellComparison> support,
) => support.entries.reduce(
  (a, b) => b.value.ci!.lower < a.value.ci!.lower ? b : a,
);

/// Frase com fator e, com fator ≥ 2, a de "várias vezes".
List<Claim> _factorClaims({
  required String id,
  required Scenario scenario,
  required String metric,
  required String? book,
  required _Target target,
  required Map<CellKey, CellComparison> support,
  required List<String> conditions,
}) {
  if (rateMetrics.contains(metric)) {
    return [
      _rateClaim(
        id: id,
        scenario: scenario,
        metric: metric,
        book: book!,
        target: target,
        support: support,
        conditions: conditions,
      ),
    ];
  }
  final factor = support.values.map((c) => c.factor!).reduce(math.min);
  final weakest = _weakest(support);
  Claim make(String suffix, _Amount amount, List<String> extra) {
    final s = _sentence(metric, scenario, book, amount, target);
    return Claim(
      id: '$id$suffix',
      pt: s.pt,
      en: s.en,
      scenario: scenario,
      metric: metric,
      cells: List.unmodifiable(support.keys),
      ratio: weakest.value.ratio,
      ci: weakest.value.ci,
      conditions: List.unmodifiable([
        ...conditions,
        'fator = limite inferior do IC truncado: ${factor.toStringAsFixed(1)}',
        ...extra,
      ]),
    );
  }

  return [
    make('', _Amount.factor(factor), const []),
    if (factor >= 2)
      make(':varias-vezes', const _Amount.several(), const [
        '"várias vezes" só com fator ≥ 2',
      ]),
  ];
}

/// Frase de taxa com os valores absolutos (medianas das taxas por execução),
/// sem fator.
Claim _rateClaim({
  required String id,
  required Scenario scenario,
  required String metric,
  required String book,
  required _Target target,
  required Map<CellKey, CellComparison> support,
  required List<String> conditions,
}) {
  final weakest = support.entries.reduce(
    (a, b) => b.value.diffCi!.lower < a.value.diffCi!.lower ? b : a,
  );
  final scroll = scenario == Scenario.eVideo || scenario == Scenario.ePerfetto;
  String pct(double x, bool pt) => '${_num(x, pt: pt)}%';
  final galley = support.values.first.galley!.median;
  final othersPt = _list([
    for (final e in support.entries)
      '${pct(e.value.other!.median, true)} no ${e.key.competitor}',
  ], 'e');
  final othersEn = _list([
    for (final e in support.entries)
      '${pct(e.value.other!.median, false)} in ${e.key.competitor}',
  ], 'and');
  final existingPt = target.existing ? ' (os leitores existentes)' : '';
  final existingEn = target.existing ? ' (the existing readers)' : '';
  return Claim(
    id: id,
    pt:
        'Quadros perdidos nas ${scroll ? 'rolagens' : 'viradas'} do livro '
        '$book: ${pct(galley, true)} no Galley contra $othersPt$existingPt',
    en:
        'Dropped frames during ${scroll ? 'scrolls' : 'page turns'} in the '
        '$book book: ${pct(galley, false)} in Galley vs $othersEn$existingEn',
    scenario: scenario,
    metric: metric,
    cells: List.unmodifiable(support.keys),
    ratio: null,
    ci: null,
    difference: weakest.value.difference,
    diffCi: weakest.value.diffCi,
    conditions: List.unmodifiable([
      ...conditions,
      'taxa = 100 × perdidos ÷ esperados por execução; valores = medianas',
    ]),
  );
}

/// Quanto: "pelo menos 2,3×" ou "várias vezes".
///
/// Nas frases de "menos" (CPU, memória), "N× menos" só com fator ≥ 2; abaixo
/// disso, "X% menos" com `X = ⌊100 × (1 − 1/fator)⌋` (limite inferior, como
/// o fator): "1,1× menos" leria como "quase nada" ou "90% menos".
final class _Amount {
  _Amount.factor(double f)
    : pt = 'pelo menos ${_num(f, pt: true)}×',
      en = 'at least ${_num(f, pt: false)}×',
      lessPt = f >= 2
          ? 'pelo menos ${_num(f, pt: true)}×'
          : 'pelo menos ${_lessPercent(f)}%',
      lessEn = f >= 2
          ? 'at least ${_num(f, pt: false)}×'
          : 'at least ${_lessPercent(f)}%';

  const _Amount.several()
    : pt = 'várias vezes',
      en = 'several times',
      lessPt = 'várias vezes',
      lessEn = 'several times';

  /// "Mais rápido".
  final String pt;
  final String en;

  /// "Menos" (CPU, memória).
  final String lessPt;
  final String lessEn;
}

/// Redução percentual garantida por um fator (`⌊100 × (1 − 1/f)⌋`).
int _lessPercent(double f) => (100 * (1 - 1 / f) + 1e-9).floor();

/// Contra quem: um ou mais nomes, ou "os leitores existentes (nomes)".
final class _Target {
  _Target.names(List<String> cs)
    : pt = _list([for (final c in cs) 'o $c'], 'e'),
      en = _list(cs, 'and'),
      existing = false;

  _Target.existing(List<String> cs)
    : pt = 'os leitores existentes (${_list(cs, 'e')})',
      en = 'the existing readers (${_list(cs, 'and')})',
      existing = true;

  final String pt;
  final String en;

  /// Contra todos os concorrentes medidos.
  final bool existing;
}

String _list(List<String> xs, String and) => xs.length == 1
    ? xs.single
    : '${xs.sublist(0, xs.length - 1).join(', ')} $and ${xs.last}';

/// Número com uma casa (vírgula em pt).
String _num(double x, {required bool pt}) {
  final s = x.toStringAsFixed(1);
  return pt ? s.replaceAll('.', ',') : s;
}

/// Monta a frase de [metric]. [book] `null` = "livros" (só abertura).
({String pt, String en}) _sentence(
  String metric,
  Scenario scenario,
  String? book,
  _Amount amount,
  _Target target,
) {
  final a = amount;
  final t = target;
  final bookPt = book == null ? 'livros' : 'o livro $book';
  final bookEn = book == null ? 'books' : 'the $book book';
  final inPt = 'no livro $book';
  final inEn = 'in the $book book';
  // Viradas (C, D) ou rolagem (E).
  final scroll =
      metric == 'scroll-response' ||
      scenario == Scenario.eVideo ||
      scenario == Scenario.ePerfetto;
  final gPt = scroll ? 'rolagem' : 'virada';
  final gsPt = scroll ? 'rolagens' : 'viradas';
  final gEn = scroll ? 'scroll' : 'page turn';
  final gsEn = scroll ? 'scrolls' : 'page turns';
  return switch (metric) {
    'open-cold-text-stable' => (
      pt: 'Abre $bookPt ${a.pt} mais rápido que ${t.pt}',
      en: 'Opens $bookEn ${a.en} faster than ${t.en}',
    ),
    'open-warm-text-stable' => (
      pt: 'Reabre $bookPt (abertura quente) ${a.pt} mais rápido que ${t.pt}',
      en: 'Reopens $bookEn (warm start) ${a.en} faster than ${t.en}',
    ),
    'open-cpu-ms' => (
      pt: 'Gasta ${a.lessPt} menos CPU que ${t.pt} para abrir $bookPt',
      en: 'Uses ${a.lessEn} less CPU than ${t.en} to open $bookEn',
    ),
    'turn-response' || 'scroll-response' => (
      pt: 'Responde à $gPt $inPt ${a.pt} mais rápido que ${t.pt}',
      en: 'Responds to a $gEn $inEn ${a.en} faster than ${t.en}',
    ),
    'cpu-ms-sequence' => (
      pt: 'Gasta ${a.lessPt} menos CPU que ${t.pt} numa sequência de $gsPt $inPt',
      en: 'Uses ${a.lessEn} less CPU than ${t.en} over a sequence of $gsEn $inEn',
    ),
    'cpu-ms-per-gesture' => (
      pt: 'Gasta ${a.lessPt} menos CPU por $gPt que ${t.pt} $inPt',
      en: 'Uses ${a.lessEn} less CPU per $gEn than ${t.en} $inEn',
    ),
    'pss-after-open' => (
      pt:
          'Usa menos memória que ${t.pt} depois de abrir $bookPt (${a.lessPt} '
          'menos)',
      en: 'Uses less memory than ${t.en} after opening $bookEn (${a.lessEn} less)',
    ),
    'pss-after-turns' => (
      pt:
          'Usa menos memória que ${t.pt} depois de uma sequência de $gsPt '
          '$inPt (${a.lessPt} menos)',
      en:
          'Uses less memory than ${t.en} after a sequence of $gsEn $inEn '
          '(${a.lessEn} less)',
    ),
    _ => throw ArgumentError.value(metric, 'metric', 'métrica sem frase'),
  };
}
