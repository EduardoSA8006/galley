/// O capítulo vizinho com prazo na rolagem contínua (spec, "capítulo
/// seguinte"): quais capítulos ainda não postos a vista pede ao agendador
/// e com que urgência, pela distância até a borda e pela velocidade. Dart
/// puro.
///
/// Em repouso, o vizinho a até [kChapterRestScreens] telas da borda é
/// trabalho de fundo (sem pedir quadro). Indo em direção à borda, ele fica
/// urgente quando a distância cabe em [kChapterUrgentHorizonSeconds] de
/// movimento; contra a janela de faixas, ganha quem tem o prazo mais cedo
/// (empate: a janela, a pintura do que já está perto).
library;

/// Um capítulo pedido: [spine], se é urgente (fatias urgentes, fase 4) e,
/// sendo urgente, se vem antes da janela à frente ([beforeWindow]).
typedef ChapterDemand = ({int spine, bool urgent, bool beforeWindow});

/// Indo em direção à borda, o capítulo seguinte fica urgente quando a
/// distância até ela é no máximo `|v|` vezes isto (segundos).
const double kChapterUrgentHorizonSeconds = 0.7;

/// Em repouso, o vizinho é pedido (de fundo) a até tantas telas da borda.
const double kChapterRestScreens = 3;

/// No máximo tantos capítulos pedidos num relatório: são os que o
/// paginador guarda além da janela do alvo (`keepChapters`), cada um com
/// os parágrafos medidos até completar.
const int kMaxChapterDemands = 2;

/// Abaixo disto (px/s) a rolagem está parada (como na janela de faixas).
const double _kStillPxPerSecond = 1;

/// Os capítulos a pedir com o topo visível em [top] (px), a vista de
/// altura [viewportExtent] e a velocidade [velocity] (px/s; positiva para
/// baixo), no capítulo [spine], que vai de [chapterStart] a [chapterEnd].
///
/// - Para a frente (`velocity > 0`): o seguinte, com `d = chapterEnd −
///   (top + viewportExtent)`, urgente se `d ≤ |v| × 0,7`.
/// - Para trás: o anterior, com `d = top − chapterStart`, pela mesma regra.
/// - Em repouso: o seguinte se `d ≤ 3 telas` e o anterior se
///   `top − chapterStart < 3 telas`, ambos de fundo.
/// - Histerese: em movimento, o vizinho que não é urgente continua pedido de
///   fundo pela regra do repouso (até o leitor se afastar 3 telas da
///   borda). Sem ela, num arraste lento (`d > |v| × 0,7`) a demanda de
///   repouso caía e o capítulo pela metade era solto, recomeçando do zero
///   na parada seguinte.
///
/// Nunca um capítulo fora do livro ([chapterCount]) nem um já posto
/// ([laidOut]). Um urgente vem antes da janela se o prazo dele (`d ÷ |v|`)
/// é anterior a [windowDeadline] (os segundos até a 1ª faixa da janela sem
/// tinta; `null`: a janela está pronta).
List<ChapterDemand> chapterDemands({
  required double top,
  required double viewportExtent,
  required double velocity,
  required int spine,
  required double chapterStart,
  required double chapterEnd,
  required int chapterCount,
  required bool Function(int spine) laidOut,
  double? windowDeadline,
}) {
  bool open(int s) => s >= 0 && s < chapterCount && !laidOut(s);
  final toEnd = chapterEnd - (top + viewportExtent);
  final fromStart = top - chapterStart;
  final rest = viewportExtent * kChapterRestScreens;
  final resting = [
    if (toEnd <= rest && open(spine + 1))
      (spine: spine + 1, urgent: false, beforeWindow: false),
    if (fromStart < rest && open(spine - 1))
      (spine: spine - 1, urgent: false, beforeWindow: false),
  ];
  if (velocity.isNaN || velocity.abs() < _kStillPxPerSecond) return resting;
  final speed = velocity.abs();
  final next = velocity > 0 ? spine + 1 : spine - 1;
  final d = velocity > 0 ? toEnd : fromStart;
  if (!open(next) || d > speed * kChapterUrgentHorizonSeconds) return resting;
  final before = windowDeadline != null && d / speed < windowDeadline;
  return [
    (spine: next, urgent: true, beforeWindow: before),
    for (final r in resting)
      if (r.spine != next) r,
  ];
}

/// Os capítulos a pedir com a vista cobrindo do capítulo [firstSpine] (o do
/// topo) ao [lastSpine] (o do pé), cada um indo de `startOf(c)` a
/// `endOf(c)`: [chapterDemands] de cada um, sem repetir capítulo (o
/// primeiro pedido de cada um vale, com a urgência mais forte dos
/// repetidos), os urgentes primeiro, no máximo [kMaxChapterDemands].
///
/// Com capítulos mais curtos que a tela, os do meio da vista que ainda não
/// estão postos entram aqui (a borda deles já está na tela: `d < 0`). O
/// limite vale depois da ordenação: com 3 ou mais capítulos a pedir, os que
/// sobram entram nos relatórios seguintes (cada capítulo posto deixa de ser
/// pedido), e a vista converge em mais de um relatório.
List<ChapterDemand> chapterDemandsInView({
  required double top,
  required double viewportExtent,
  required double velocity,
  required int firstSpine,
  required int lastSpine,
  required double Function(int spine) startOf,
  required double Function(int spine) endOf,
  required int chapterCount,
  required bool Function(int spine) laidOut,
  double? windowDeadline,
}) {
  final backward = velocity < 0;
  final spines = [for (var c = firstSpine; c <= lastSpine; c++) c];
  // No sentido do movimento: o mais perto da vista primeiro.
  final order = backward ? spines.reversed : spines;
  final found = <int, ChapterDemand>{};
  for (final c in order) {
    for (final d in chapterDemands(
      top: top,
      viewportExtent: viewportExtent,
      velocity: velocity,
      spine: c,
      chapterStart: startOf(c),
      chapterEnd: endOf(c),
      chapterCount: chapterCount,
      laidOut: laidOut,
      windowDeadline: windowDeadline,
    )) {
      final seen = found[d.spine];
      found[d.spine] = seen == null
          ? d
          : (
              spine: d.spine,
              urgent: seen.urgent || d.urgent,
              beforeWindow: seen.beforeWindow || d.beforeWindow,
            );
    }
  }
  final all = found.values.toList();
  // De fundo (repouso): os da vista e o seguinte antes do anterior (a
  // leitura anda para a frente).
  final rest = all.where((d) => !d.urgent);
  return [
    ...all.where((d) => d.urgent),
    ...rest.where((d) => d.spine >= firstSpine),
    ...rest.where((d) => d.spine < firstSpine),
  ].take(kMaxChapterDemands).toList();
}
