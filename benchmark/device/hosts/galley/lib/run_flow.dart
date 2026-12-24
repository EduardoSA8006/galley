/// Uma execução: a abertura fria, as quentes e o resultado para o PC.
library;

import 'open_mark.dart';

/// O que o PC pediu ao abrir o app.
final class LaunchRequest {
  const LaunchRequest({
    required this.run,
    required this.hold,
    required this.book,
  });

  /// Lê os extras do `am start`; valor fora do padrão lança
  /// [FormatException].
  factory LaunchRequest.parse(Map<String, Object?> extras) {
    final run = extras['run'];
    final mode = extras['mode'];
    final book = extras['book'] ?? 'large';
    final hold = mode == 'hold';
    if (!hold && mode != 'run') throw FormatException('mode inválido', mode);
    if (!(hold && run == null) &&
        !(run is String && RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(run))) {
      throw FormatException('run inválido', run);
    }
    if (book is! String) throw FormatException('book inválido', book);
    return LaunchRequest(run: run as String?, hold: hold, book: book);
  }

  /// Nome da execução e do arquivo de resultado; só o `hold` pode vir sem.
  final String? run;

  /// Só mostrar a página vazia, sem medir.
  final bool hold;

  /// `small` ou `large`.
  final String book;
}

/// Um pedido de abertura do app, com o que só o sistema sabe. Os instantes
/// são do relógio [monotonicUs].
typedef Launch = ({
  Map<String, Object?> extras,
  String filesDir,
  int processStartUs,

  /// Quando a tela do app foi criada.
  int activityUs,

  /// Se foi este pedido que criou a tela: só então há abertura fria.
  bool firstActivity,
});

/// Teto entre o início do processo e a criação da tela.
///
/// O sistema pode criar o processo antes, sem tela (o `ProfileInstallReceiver`
/// do app, por exemplo), e a conta da fria somaria essa espera. Num aparelho
/// de entrada, o `am start` inteiro levou ~0,6 s; 2 s dão folga a outros três
/// vezes mais lentos. O valor medido vai no resultado (`processToActivityMs`).
const int maxActivityDelayUs = 2000000;

/// Por que [launch] não serve para medir uma abertura fria, ou `null`.
String? coldRefusal(Launch launch, {required bool hasBook}) =>
    !launch.firstActivity ||
        launch.activityUs - launch.processStartUs > maxActivityDelayUs
    ? 'processo-antigo'
    : hasBook
    ? null
    : 'livro-ausente';

/// Uma abertura em andamento.
abstract interface class Opening {
  /// Instante em que o app mandou abrir, em [monotonicUs].
  int get calledUs;

  /// A marca ou o motivo de não haver uma.
  Future<OpenMark> get mark;

  /// Tira a página da tela e fecha o livro e o controller.
  Future<void> close();
}

/// Mede uma execução e devolve o `cold` e o `warm` do resultado. A última
/// página fica aberta, para o PC ler a memória.
///
/// [open] abre com livro e controller novos e observa a página por `observe`;
/// [firstFrameUs] é o fim do primeiro quadro do app.
Future<Map<String, Object?>> measureRun({
  required int processStartUs,
  required int? Function() firstFrameUs,
  required Opening Function(Duration observe) open,
  required Future<void> Function(Duration) wait,
  required int warmOpens,
  required Duration observation,
  required Duration blankPage,
}) async {
  var opening = open(observation);
  final mark = await opening.mark;
  final cold = _entry(
    mark,
    since: processStartUs,
    calledUs: opening.calledUs,
    firstFrameUs: firstFrameUs(),
  );
  final warm = <Map<String, Object?>>[];
  if (cold['invalid'] == null) {
    for (var i = 0; i < warmOpens; i++) {
      await opening.close();
      await wait(blankPage);
      opening = open(i == 0 ? observation : Duration.zero);
      warm.add(_entry(await opening.mark, since: opening.calledUs));
    }
  }
  return {'cold': cold, 'warm': warm};
}

/// O `cold` de uma execução que nem chegou a abrir o livro.
Map<String, Object?> refusedCold(String reason) =>
    _entry(OpenMark.invalid(reason), since: 0, calledUs: 0);

/// Uma abertura no formato do resultado; com [calledUs], a fria.
Map<String, Object?> _entry(
  OpenMark mark, {
  required int since,
  int? calledUs,
  int? firstFrameUs,
}) {
  final at = mark.rasterFinishUs;
  // Marca antes do começo, da chamada ou do primeiro quadro: os relógios não
  // batem, e o número não vale.
  final incoherent =
      at != null &&
      (at <= since ||
          (calledUs != null && (calledUs < since || at <= calledUs)) ||
          (firstFrameUs != null && firstFrameUs > at));
  final valid = at != null && !incoherent;
  double? ms(int? to, int from) =>
      valid && to != null ? (to - from) / 1000 : null;
  return {
    'markMonoUs': valid ? at : null,
    'ms': ms(at, since),
    if (calledUs != null) ...{
      'openToMarkMs': ms(at, calledUs),
      'firstFrameMs': ms(firstFrameUs, since),
      // Negativo: o foco veio antes da marca.
      'focusAfterMarkMs': ms(mark.focusedSinceUs, at ?? 0),
    },
    'changedAfterMs': ms(mark.changedAtUs, at ?? 0),
    'invalid': incoherent ? 'marca-ausente' : mark.invalid,
  };
}
