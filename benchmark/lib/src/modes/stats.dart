import 'dart:math';

/// Mediana de [xs] (média dos dois centrais quando o tamanho é par).
///
/// Não altera a lista. Lança [ArgumentError] se [xs] for vazia.
double median(List<double> xs) {
  if (xs.isEmpty) throw ArgumentError.value(xs, 'xs', 'lista vazia');
  final sorted = List<double>.of(xs)..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// Percentil [p] (0 a 1) de [xs] pelo método do posto mais próximo.
///
/// Não altera a lista. Lança [ArgumentError] se [xs] for vazia ou se [p]
/// estiver fora de [0, 1].
double percentile(List<double> xs, double p) {
  if (xs.isEmpty) throw ArgumentError.value(xs, 'xs', 'lista vazia');
  if (p < 0 || p > 1) throw ArgumentError.value(p, 'p', 'deve estar em [0, 1]');
  final sorted = List<double>.of(xs)..sort();
  final rank = (p * sorted.length).ceil().clamp(1, sorted.length);
  return sorted[rank - 1];
}

/// Intervalo de confiança da razão das medianas.
typedef RatioInterval = ({double lower, double point, double upper});

/// Razão `mediana(head) / mediana(base)` com intervalo por percentis de um
/// bootstrap: em cada um dos [resamples] sorteios, [base] e [head] são
/// reamostradas com reposição (cada uma com o próprio tamanho) e a razão das
/// medianas é registrada. O intervalo cobre [confidence] (padrão 95%).
///
/// Determinístico para uma mesma [seed]. Lança [ArgumentError] se alguma
/// lista for vazia, se [resamples] < 1 ou se [confidence] não estiver em
/// (0, 1).
RatioInterval bootstrapMedianRatio(
  List<double> base,
  List<double> head, {
  int resamples = 10000,
  double confidence = 0.95,
  int seed = 42,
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
  final rng = Random(seed);
  final b = List<double>.filled(base.length, 0);
  final h = List<double>.filled(head.length, 0);
  final ratios = List<double>.filled(resamples, 0);
  for (var i = 0; i < resamples; i++) {
    for (var j = 0; j < b.length; j++) {
      b[j] = base[rng.nextInt(base.length)];
    }
    for (var j = 0; j < h.length; j++) {
      h[j] = head[rng.nextInt(head.length)];
    }
    ratios[i] = median(h) / median(b);
  }
  ratios.sort();
  final tail = (1 - confidence) / 2;
  final lo = (tail * resamples).floor().clamp(0, resamples - 1);
  final hi = (((1 - tail) * resamples).ceil() - 1).clamp(0, resamples - 1);
  return (
    lower: ratios[lo],
    point: median(head) / median(base),
    upper: ratios[hi],
  );
}

/// Mediana das medianas de cada grupo de [groups] (um grupo por deslocamento
/// de código no modo `ab`).
///
/// Lança [ArgumentError] se não houver grupo ou se algum for vazio.
double medianOfMedians(List<List<double>> groups) {
  if (groups.isEmpty) {
    throw ArgumentError.value(groups, 'groups', 'sem grupos');
  }
  return median([for (final g in groups) median(g)]);
}

/// Fração aparada de cada ponta na [layoutCenter] do modo `ab`, escolhida
/// pela simulação de `tool/simulate_ab_ci.dart` (ver o README).
const double kLayoutTrim = 0.125;

/// Centro de um lado com vários deslocamentos de código: a média aparada das
/// medianas de cada grupo de [groups], tirando `floor(trim × n)` grupos de
/// cada ponta. Com [trim] ≥ 0,5 é a mediana das medianas
/// ([medianOfMedians]). Como base e head passam pelos mesmos alinhamentos, a
/// média dos grupos cancela o efeito do layout tanto quanto a mediana, e
/// varia menos com o ruído; o corte protege de um grupo estragado.
///
/// Lança [ArgumentError] se não houver grupo, se algum for vazio ou se
/// [trim] < 0.
double layoutCenter(List<List<double>> groups, {double trim = kLayoutTrim}) {
  if (trim < 0) throw ArgumentError.value(trim, 'trim', 'deve ser ≥ 0');
  if (trim >= 0.5) return medianOfMedians(groups);
  if (groups.isEmpty) {
    throw ArgumentError.value(groups, 'groups', 'sem grupos');
  }
  final centers = [for (final g in groups) median(g)]..sort();
  final cut = (trim * centers.length).floor();
  final kept = centers.sublist(cut, centers.length - cut);
  return kept.reduce((a, b) => a + b) / kept.length;
}

/// Razão `layoutCenter(head) / layoutCenter(base)` (com [trim]) e intervalo por
/// percentis de um bootstrap **de resíduos**, estratificado por grupo
/// (deslocamento de código).
///
/// Em escala log, cada amostra é o centro do seu grupo (a média dos logs)
/// mais um resíduo. Os resíduos de todos os grupos de um lado formam um
/// conjunto só, corrigido por `sqrt(n / (n − 1))` (o resíduo em torno da
/// média do grupo é menor que o ruído). Em cada um dos [resamples] sorteios,
/// cada amostra de cada grupo vira `centro + resíduo sorteado` do seu lado,
/// e a razão dos centros ([layoutCenter]) é registrada. O intervalo cobre
/// [confidence].
///
/// Por quê: com 2 amostras por grupo (o `ab` com 16 deslocamentos),
/// reamostrar dentro do grupo (o bootstrap estratificado comum) só vê 1 grau
/// de liberdade por grupo e subestima a variância: numa simulação com 3% de
/// ruído e 8% de dispersão entre layouts, o IC de 95% cobria ~85%. Juntar os
/// resíduos dos 16 grupos estima o ruído com todos eles; o centro de cada
/// grupo fica fixo, então a diferença de tempo entre layouts não vira ruído
/// do IC. Ver `tool/simulate_ab_ci.dart`.
///
/// Limite: isso só cancela o que os dois lados têm em comum (os restos
/// módulo 64). A distância entre funções é própria de cada lado, e a variação
/// que ela causa na razão **não** entra no IC: nos casos sensíveis a ela, o IC
/// de 95% cobre bem menos (ver "O que o IC não conta" no README).
///
/// Determinístico para uma mesma [seed]. Lança [ArgumentError] se algum lado
/// não tiver grupo, se algum grupo for vazio ou não positivo, se
/// [resamples] < 1 ou se [confidence] não estiver em (0, 1).
RatioInterval bootstrapLayoutRatio(
  List<List<double>> base,
  List<List<double>> head, {
  int resamples = 10000,
  double confidence = 0.95,
  int seed = 42,
  double trim = kLayoutTrim,
}) {
  if (base.isEmpty || head.isEmpty) {
    throw ArgumentError('base e head precisam de ao menos um grupo');
  }
  if ([...base, ...head].any((g) => g.isEmpty)) {
    throw ArgumentError('todo grupo precisa de ao menos uma amostra');
  }
  if ([...base, ...head].any((g) => g.any((x) => !(x > 0)))) {
    throw ArgumentError('amostras precisam ser positivas');
  }
  if (resamples < 1) {
    throw ArgumentError.value(resamples, 'resamples', 'deve ser ≥ 1');
  }
  if (confidence <= 0 || confidence >= 1) {
    throw ArgumentError.value(confidence, 'confidence', 'deve estar em (0, 1)');
  }
  final rng = Random(seed);
  final bs = _ResidualSide(base, trim);
  final hs = _ResidualSide(head, trim);
  final ratios = List<double>.filled(resamples, 0);
  for (var i = 0; i < resamples; i++) {
    ratios[i] = hs.resample(rng) / bs.resample(rng);
  }
  ratios.sort();
  final tail = (1 - confidence) / 2;
  final lo = (tail * resamples).floor().clamp(0, resamples - 1);
  final hi = (((1 - tail) * resamples).ceil() - 1).clamp(0, resamples - 1);
  return (
    lower: ratios[lo],
    point: layoutCenter(head, trim: trim) / layoutCenter(base, trim: trim),
    upper: ratios[hi],
  );
}

/// Um lado do [bootstrapLayoutRatio]: centros (média dos logs) por
/// grupo e resíduos de todos os grupos juntos.
final class _ResidualSide {
  _ResidualSide(List<List<double>> groups, this.trim)
    : sizes = [for (final g in groups) g.length],
      centers = [
        for (final g in groups) g.map(log).reduce((a, b) => a + b) / g.length,
      ] {
    for (var k = 0; k < groups.length; k++) {
      final g = groups[k];
      if (g.length < 2) continue;
      final inflate = sqrt(g.length / (g.length - 1));
      for (final x in g) {
        residuals.add((log(x) - centers[k]) * inflate);
      }
    }
    scratch = [for (final n in sizes) List<double>.filled(n, 0)];
  }

  final double trim;
  final List<int> sizes;
  final List<double> centers;
  final List<double> residuals = [];
  late final List<List<double>> scratch;

  /// Centro ([layoutCenter]) de um sorteio.
  double resample(Random rng) {
    for (var k = 0; k < sizes.length; k++) {
      final dst = scratch[k];
      for (var j = 0; j < dst.length; j++) {
        final r = residuals.isEmpty
            ? 0.0
            : residuals[rng.nextInt(residuals.length)];
        dst[j] = exp(centers[k] + r);
      }
    }
    return layoutCenter(scratch, trim: trim);
  }
}

/// Decisão do modo `ab` para um benchmark.
enum AbVerdict {
  /// O intervalo inteiro está acima de `1 + limite`: reprova.
  regressed,

  /// O intervalo inteiro está abaixo de `1 − limite`.
  improved,

  /// Sem evidência suficiente de mudança acima do limite.
  inconclusiveOrOk,

  /// Só existe no head (não reprova).
  added,

  /// Só existe na base (não reprova).
  removed,
}

/// Decide o veredito a partir do intervalo [ci] da razão head/base.
///
/// `regressed` se `ci.lower > 1 + threshold`; `improved` se
/// `ci.upper < 1 - threshold`; senão `inconclusiveOrOk`.
AbVerdict decideAb(RatioInterval ci, {double threshold = 0.05}) {
  if (ci.lower > 1 + threshold) return AbVerdict.regressed;
  if (ci.upper < 1 - threshold) return AbVerdict.improved;
  return AbVerdict.inconclusiveOrOk;
}
