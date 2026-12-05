// ignore_for_file: implementation_imports

// Estatística por célula e "margem clara" (spec §11, Task 14).
//
// Uma célula é (cenário, métrica, livro, concorrente) com as 10 execuções
// válidas de cada leitor. Todas as métricas comparadas são "menor é melhor";
// a razão é concorrente ÷ Galley (> 1 = Galley melhor), com IC de 95% por
// bootstrap percentil (`bootstrapMedianRatio`, `base = galley`,
// `head = concorrente`), semente fixa do `campaign.yaml`.
//
// Margem clara exige as duas coisas: o IC inteiro além da margem e os
// intervalos de ordem (2º e 9º de 10) das duas medianas sem sobreposição. O
// fator anunciado é o limite inferior do IC truncado numa casa.
//
// Contagens (quadros perdidos, [rateMetrics]) não usam razão: o caso que
// importa ("0 × N quadros") não tem razão definida. Comparam a diferença das
// medianas das taxas por execução (concorrente − Galley, em pontos
// percentuais de `perdidos ÷ esperados`), com IC 95% por bootstrap percentil
// e a mesma exigência dos intervalos de ordem; a margem é
// `Thresholds.droppedMarginPp`, congelada no `campaign.yaml`.

import 'dart:math' as math;

import 'package:galley_benchmark/src/modes/stats.dart';

import '../config/campaign_config.dart';

/// Execuções válidas por célula das métricas repetidas.
const int cellRuns = 10;

/// Mediana, intervalo de ordem (2º e 9º valores ordenados), mínimo e máximo
/// das 10 execuções de uma célula.
final class CellStats {
  const CellStats({
    required this.median,
    required this.orderLo,
    required this.orderHi,
    required this.min,
    required this.max,
  });

  final double median;
  final double orderLo;
  final double orderHi;
  final double min;
  final double max;

  Map<String, Object?> toJson() => {
    'median': median,
    'orderLo': orderLo,
    'orderHi': orderHi,
    'min': min,
    'max': max,
  };
}

/// Estatística de uma célula; [xs] precisa ter exatamente [cellRuns] valores
/// finitos e não negativos (o APK não passa por aqui).
CellStats cellStats(List<double> xs) {
  if (xs.length != cellRuns) {
    throw ArgumentError.value(
      xs.length,
      'xs.length',
      'a célula precisa de $cellRuns execuções válidas',
    );
  }
  _checkValues(xs, 'xs');
  final s = List<double>.of(xs)..sort();
  return CellStats(
    median: median(s),
    orderLo: s[1],
    orderHi: s[8],
    min: s.first,
    max: s.last,
  );
}

void _checkValues(List<double> xs, String name) {
  for (final x in xs) {
    if (!x.isFinite || x < 0) {
      throw ArgumentError.value(x, name, 'valor não finito ou negativo');
    }
  }
}

/// Veredito de uma célula, do ponto de vista do Galley.
enum Verdict {
  /// Margem clara a favor do Galley.
  galleyBetter,

  /// Sem margem clara (inclui mediana zero, sem razão).
  noClearDifference,

  /// Margem clara a favor do concorrente.
  galleyWorse,

  /// O leitor não tem o cenário (ex.: `epub_view` nas viradas) ou não
  /// compilou.
  notApplicable,

  /// Quadros perdidos entre leitores cuja janela de animação não é
  /// comparável (I5).
  notComparable,

  /// Compilou, mas a célula não chegou a 10 execuções válidas.
  failed,
}

/// Margem exigida da razão concorrente ÷ Galley: `≥ hi` (Galley melhor) ou
/// `≤ lo` (Galley pior); e, nas taxas, da diferença concorrente − Galley:
/// `≥ droppedPp` ou `≤ −droppedPp`.
final class MarginSpec {
  const MarginSpec({required this.hi, required this.lo, this.droppedPp});

  /// As margens congeladas no `campaign.yaml` (1,10 / 0,91); [droppedPp] =
  /// `Thresholds.droppedMarginPp` (sem ele, [compareRateCell] recusa).
  factory MarginSpec.fromStats(StatsSpec s, {double? droppedPp}) =>
      MarginSpec(hi: s.marginHi, lo: s.marginLo, droppedPp: droppedPp);

  /// [fromStats] com a margem das taxas de [t].
  factory MarginSpec.fromConfig(StatsSpec s, Thresholds t) =>
      MarginSpec.fromStats(s, droppedPp: t.droppedMarginPp);

  final double hi;
  final double lo;

  /// Margem da diferença das taxas, em pontos percentuais.
  final double? droppedPp;

  Map<String, Object?> toJson() => {'hi': hi, 'lo': lo, 'droppedPp': droppedPp};
}

/// Métricas de contagem comparadas pela diferença das taxas (pontos
/// percentuais), não pela razão.
const Set<String> rateMetrics = {'dropped-rate'};

/// Taxa de quadros perdidos de uma execução em pontos percentuais:
/// `100 × perdidos ÷ esperados`, com as somas dos gestos medidos da
/// sequência (o `expected` do Perfetto, Task 11). [expected] ≤ 0 →
/// `ArgumentError`.
double droppedRatePp(num dropped, num expected) {
  if (!(expected > 0)) {
    throw ArgumentError.value(expected, 'expected', 'precisa ser > 0');
  }
  if (dropped < 0) {
    throw ArgumentError.value(dropped, 'dropped', 'negativo');
  }
  return 100 * dropped / expected;
}

/// Intervalo de confiança da diferença das medianas (`head − base`).
typedef DiffInterval = ({double lower, double point, double upper});

/// Resultado de uma célula. [ratio], [ci] e [factor] nunca são NaN nem ∞:
/// quando não há razão definida ficam `null`.
final class CellComparison {
  const CellComparison._({
    required this.verdict,
    this.ratio,
    this.ci,
    this.factor,
    this.difference,
    this.diffCi,
    this.galley,
    this.other,
  });

  /// Célula sem comparação (F6): só [Verdict.notApplicable],
  /// [Verdict.notComparable] ou [Verdict.failed].
  factory CellComparison.unavailable(Verdict v) {
    if (v != Verdict.notApplicable &&
        v != Verdict.notComparable &&
        v != Verdict.failed) {
      throw ArgumentError.value(v, 'v', 'veredito com comparação');
    }
    return CellComparison._(verdict: v);
  }

  final Verdict verdict;

  /// Razão das medianas concorrente ÷ Galley.
  final double? ratio;
  final RatioInterval? ci;

  /// Fator anunciável ("pelo menos N×"): só com [Verdict.galleyBetter].
  final double? factor;

  /// Taxas ([rateMetrics]): diferença das medianas concorrente − Galley (pp)
  /// e o IC dela; `null` nas razões.
  final double? difference;
  final DiffInterval? diffCi;

  /// Estatísticas de cada lado (valores absolutos do relatório); `null` nas
  /// células sem comparação.
  final CellStats? galley;
  final CellStats? other;

  Map<String, Object?> toJson() => {
    'verdict': verdict.name,
    'ratio': ratio,
    'ci': ciJson(ci),
    'factor': factor,
    'difference': difference,
    'diffCi': ciJson(diffCi),
    'galley': galley?.toJson(),
    'other': other?.toJson(),
  };
}

/// IC como mapa JSON (`null` sem IC).
Map<String, Object?>? ciJson(RatioInterval? ci) => ci == null
    ? null
    : {'lower': ci.lower, 'point': ci.point, 'upper': ci.upper};

/// Compara as 10 execuções do Galley com as do concorrente numa métrica em
/// que menor é melhor.
///
/// Mediana zero (decisão do plano): se alguma mediana é 0 ou se alguma
/// reamostragem pode dar mediana 0 (algum valor 0 de um dos lados: com
/// valores ≥ 0, basta sortear 6 zeros de 10, o que nas 10.000 reamostragens
/// acontece na prática), não há razão: `ratio`/`ci` nulos e
/// [Verdict.noClearDifference], sem fator; o relatório mostra os valores
/// absolutos. Mais conservador que inventar suavização. Uma razão não finita
/// também cai aqui (guarda).
CellComparison compareCell(
  List<double> galley,
  List<double> other,
  StatsSpec s, {
  required MarginSpec margin,
}) {
  final g = cellStats(galley);
  final o = cellStats(other);
  CellComparison noRatio() =>
      CellComparison._(verdict: Verdict.noClearDifference, galley: g, other: o);
  if (galley.contains(0) || other.contains(0)) return noRatio();
  final ci = bootstrapMedianRatio(
    galley,
    other,
    resamples: s.resamples,
    seed: s.seed,
  );
  if (!ci.lower.isFinite || !ci.point.isFinite || !ci.upper.isFinite) {
    return noRatio();
  }
  final Verdict verdict;
  if (ci.lower >= margin.hi && g.orderHi < o.orderLo) {
    verdict = Verdict.galleyBetter;
  } else if (ci.upper <= margin.lo && o.orderHi < g.orderLo) {
    verdict = Verdict.galleyWorse;
  } else {
    verdict = Verdict.noClearDifference;
  }
  return CellComparison._(
    verdict: verdict,
    ratio: ci.point,
    ci: ci,
    factor: verdict == Verdict.galleyBetter
        ? (ci.lower * 10).floorToDouble() / 10
        : null,
    galley: g,
    other: o,
  );
}

/// Bootstrap percentil da diferença das medianas `median(head) −
/// median(base)`: em cada reamostragem, [base] e [head] são reamostradas com
/// reposição (cada uma com o próprio tamanho), na mesma ordem de sorteio do
/// `bootstrapMedianRatio`. Determinístico para uma mesma [seed].
DiffInterval bootstrapMedianDifference(
  List<double> base,
  List<double> head, {
  required int resamples,
  required int seed,
  double confidence = 0.95,
}) {
  if (base.isEmpty || head.isEmpty) {
    throw ArgumentError('base e head precisam de ao menos uma amostra');
  }
  if (resamples < 1) {
    throw ArgumentError.value(resamples, 'resamples', 'deve ser ≥ 1');
  }
  if (confidence <= 0 || confidence >= 1) {
    throw ArgumentError.value(confidence, 'confidence', 'deve estar em (0, 1)');
  }
  final rng = math.Random(seed);
  final b = List<double>.filled(base.length, 0);
  final h = List<double>.filled(head.length, 0);
  final diffs = List<double>.filled(resamples, 0);
  for (var i = 0; i < resamples; i++) {
    for (var j = 0; j < b.length; j++) {
      b[j] = base[rng.nextInt(base.length)];
    }
    for (var j = 0; j < h.length; j++) {
      h[j] = head[rng.nextInt(head.length)];
    }
    diffs[i] = median(h) - median(b);
  }
  diffs.sort();
  final tail = (1 - confidence) / 2;
  final lo = (tail * resamples).floor().clamp(0, resamples - 1);
  final hi = (((1 - tail) * resamples).ceil() - 1).clamp(0, resamples - 1);
  return (
    lower: diffs[lo],
    point: median(head) - median(base),
    upper: diffs[hi],
  );
}

/// Compara as taxas por execução (pontos percentuais, menor é melhor) pela
/// diferença das medianas concorrente − Galley: `galleyBetter` ⇔
/// `diffCi.lower ≥ droppedPp` e intervalos de ordem separados
/// (`galley.orderHi < other.orderLo`); `galleyWorse` simétrico. Sem fator: a
/// frase diz os valores absolutos. `margin.droppedPp` nulo →
/// `ArgumentError`.
CellComparison compareRateCell(
  List<double> galleyPp,
  List<double> otherPp,
  StatsSpec s, {
  required MarginSpec margin,
}) {
  final m = margin.droppedPp;
  if (m == null) {
    throw ArgumentError.value(margin, 'margin', 'sem droppedPp');
  }
  final g = cellStats(galleyPp);
  final o = cellStats(otherPp);
  final ci = bootstrapMedianDifference(
    galleyPp,
    otherPp,
    resamples: s.resamples,
    seed: s.seed,
  );
  final Verdict verdict;
  if (ci.lower >= m && g.orderHi < o.orderLo) {
    verdict = Verdict.galleyBetter;
  } else if (ci.upper <= -m && o.orderHi < g.orderLo) {
    verdict = Verdict.galleyWorse;
  } else {
    verdict = Verdict.noClearDifference;
  }
  return CellComparison._(
    verdict: verdict,
    difference: ci.point,
    diffCi: ci,
    galley: g,
    other: o,
  );
}

/// Estado de uma célula antes da comparação (F6).
final class CellState {
  const CellState({
    required this.applicable,
    required this.built,
    required this.validRuns,
    this.comparable,
  });

  /// Estado do par a partir do de cada leitor: aplicável e compilado só se
  /// os dois; execuções válidas = as do lado com menos; `comparable` = os
  /// dois comparáveis (`null` quando a métrica não usa a regra).
  factory CellState.combine(CellState galley, CellState other) => CellState(
    applicable: galley.applicable && other.applicable,
    built: galley.built && other.built,
    validRuns: galley.validRuns < other.validRuns
        ? galley.validRuns
        : other.validRuns,
    comparable: galley.comparable == null && other.comparable == null
        ? null
        : (galley.comparable ?? false) && (other.comparable ?? false),
  );

  /// O leitor tem o cenário.
  final bool applicable;

  /// Compilou e está habilitado (`enabled: true`).
  final bool built;
  final int validRuns;

  /// Janela de animação comparável (só quadros perdidos; `null` nas demais).
  final bool? comparable;
}

/// Classifica a célula: não compilou ou sem o cenário → `notApplicable`;
/// menos de 10 válidas → `failed`; `comparable == false` → `notComparable`
/// (nas [rateMetrics], também `comparable == null`: o portão do
/// `jankComparable` fica fechado sem a verificação);
/// senão [compareRateCell] para [metric] em [rateMetrics], ou [compareCell].
/// Vale para o par (use [CellState.combine]): o Galley
/// `failed` numa célula a deixa `failed`.
CellComparison classifyCell(
  CellState s, {
  required List<double> galley,
  required List<double> other,
  required StatsSpec stats,
  required MarginSpec margin,
  required String metric,
}) {
  if (!s.built || !s.applicable) {
    return CellComparison.unavailable(Verdict.notApplicable);
  }
  if (s.validRuns < cellRuns) return CellComparison.unavailable(Verdict.failed);
  // Nas taxas, o portão do jankComparable fica fechado por padrão: sem a
  // verificação (`null`) a célula não é comparável.
  final rate = rateMetrics.contains(metric);
  if (s.comparable == false || (rate && s.comparable != true)) {
    return CellComparison.unavailable(Verdict.notComparable);
  }
  if (rate) return compareRateCell(galley, other, stats, margin: margin);
  return compareCell(galley, other, stats, margin: margin);
}

/// A regra do `jankComparable` (Task 11) aplicada à célula: mediana dos
/// `expectedMedian` das execuções ≥ `t.minAnimationFrames`. Sem execução →
/// `false`.
bool cellJankComparable(List<double> expectedMedianPerRun, Thresholds t) =>
    expectedMedianPerRun.isNotEmpty &&
    median(expectedMedianPerRun) >= t.minAnimationFrames;

/// Chave da célula (F3): a mesma métrica existe em mais de um cenário
/// (`dropped-per-gesture` em D e E-perfetto) e as células nunca se misturam.
final class CellKey {
  const CellKey(this.scenario, this.metric, this.book, this.competitor);

  final Scenario scenario;
  final String metric;
  final String book;
  final String competitor;

  @override
  bool operator ==(Object other) =>
      other is CellKey &&
      other.scenario == scenario &&
      other.metric == metric &&
      other.book == book &&
      other.competitor == competitor;

  @override
  int get hashCode => Object.hash(scenario, metric, book, competitor);

  @override
  String toString() => '${scenario.cliName}/$metric/$book/$competitor';
}

/// Comparação de uma medida determinística (tamanho do APK, I3): um valor
/// exato por host, sem IC nem intervalo de ordem.
final class DeterministicComparison {
  const DeterministicComparison({
    required this.galleyBytes,
    required this.otherBytes,
    required this.deltaBytes,
    required this.relative,
    required this.verdict,
    required this.clearForLightweight,
  });

  final int galleyBytes;
  final int otherBytes;

  /// `other − galley` (> 0 = Galley menor).
  final int deltaBytes;

  /// `other / galley`.
  final double relative;
  final Verdict verdict;

  /// `relative ≥ margin.hi`: só isso libera a palavra "leve".
  final bool clearForLightweight;

  Map<String, Object?> toJson() => {
    'galleyBytes': galleyBytes,
    'otherBytes': otherBytes,
    'deltaBytes': deltaBytes,
    'relative': relative,
    'verdict': verdict.name,
    'clearForLightweight': clearForLightweight,
  };
}

/// Compara dois tamanhos exatos: menor é melhor, sem margem para o veredito;
/// a margem só entra em `clearForLightweight`.
DeterministicComparison compareDeterministic(
  int galleyBytes,
  int otherBytes, {
  required MarginSpec margin,
}) {
  if (galleyBytes <= 0 || otherBytes <= 0) {
    throw ArgumentError('tamanhos precisam ser positivos');
  }
  final relative = otherBytes / galleyBytes;
  return DeterministicComparison(
    galleyBytes: galleyBytes,
    otherBytes: otherBytes,
    deltaBytes: otherBytes - galleyBytes,
    relative: relative,
    verdict: galleyBytes < otherBytes
        ? Verdict.galleyBetter
        : galleyBytes > otherBytes
        ? Verdict.galleyWorse
        : Verdict.noClearDifference,
    clearForLightweight: relative >= margin.hi,
  );
}

/// Única regra aceita em `stats.day2Rule`.
const String day2RuleScaleByDeviation = 'scale-by-deviation';

/// Divergência entre os dois dias: o maior `max(d2/d1, d1/d2)` entre os
/// leitores repetidos (mapa leitor → (mediana do dia 1, do dia 2)).
double dayDeviation(Map<String, (double day1Median, double day2Median)> m) {
  if (m.isEmpty) throw ArgumentError.value(m, 'm', 'sem leitor repetido');
  var worst = 1.0;
  for (final MapEntry(key: reader, value: (d1, d2)) in m.entries) {
    if (!(d1 > 0) || !(d2 > 0) || !d1.isFinite || !d2.isFinite) {
      throw ArgumentError.value((d1, d2), reader, 'medianas precisam ser > 0');
    }
    final d = d2 > d1 ? d2 / d1 : d1 / d2;
    if (d > worst) worst = d;
  }
  return worst;
}

/// Margem depois do segundo dia (I14, regra congelada `scale-by-deviation`):
/// reproduziu → [base]; senão `hi = base.hi × d`, `lo = base.lo / d`, para
/// todas as células e afirmações da campanha (o relatório declara `d`); a
/// margem das taxas vira `droppedPp × d`. O `d` vem do [dayDeviation] da
/// célula repetida (abertura fria do `large`, §11: medianas > 0); aplicá-lo à
/// margem absoluta das taxas é a leitura congelada de "a margem exigida passa
/// a ser a do pior dos dois dias" para as células não repetidas.
MarginSpec marginAfterDay2(
  MarginSpec base, {
  required String rule,
  required bool reproduced,
  required double d,
}) {
  if (rule != day2RuleScaleByDeviation) {
    throw ArgumentError.value(rule, 'rule', 'regra do dia 2 desconhecida');
  }
  if (!d.isFinite || d < 1) {
    throw ArgumentError.value(d, 'd', 'divergência precisa ser ≥ 1');
  }
  if (reproduced) return base;
  final pp = base.droppedPp;
  return MarginSpec(
    hi: base.hi * d,
    lo: base.lo / d,
    droppedPp: pp == null ? null : pp * d,
  );
}

/// Mediana do dia 2 dentro do intervalo de ordem do dia 1.
bool reproduces(CellStats day1, double day2Median) =>
    day2Median >= day1.orderLo && day2Median <= day1.orderHi;

/// Quanto o veredito favorece o Galley (menor = menos favorável).
int _favor(Verdict v) => switch (v) {
  Verdict.galleyWorse => 0,
  Verdict.notApplicable || Verdict.notComparable || Verdict.failed => 1,
  Verdict.noClearDifference => 2,
  Verdict.galleyBetter => 3,
};

/// O dia menos favorável ao Galley na célula repetida: o veredito pior; no
/// empate, o de menor limite inferior (`ci.lower` ou, nas taxas,
/// `diffCi.lower`; sem IC conta como o menor).
CellComparison worstOfDays(CellComparison d1, CellComparison d2) {
  final f1 = _favor(d1.verdict);
  final f2 = _favor(d2.verdict);
  if (f1 != f2) return f1 < f2 ? d1 : d2;
  final l1 = d1.ci?.lower ?? d1.diffCi?.lower ?? double.negativeInfinity;
  final l2 = d2.ci?.lower ?? d2.diffCi?.lower ?? double.negativeInfinity;
  return l2 < l1 ? d2 : d1;
}
