/// O instante em que a página certa acabou de ser desenhada.
library;

import 'dart:async';
import 'dart:developer';
import 'dart:ui';

import 'page_probe.dart';

/// Versão da definição da marca: resultados com versões diferentes não se
/// comparam.
const int markVersion = 1;

/// O relógio do medidor, em µs: o mesmo monotônico do [FrameTiming]. Outro
/// (`DateTime`, `Stopwatch`) tem outra origem e daria tempos errados.
int monotonicUs() => Timeline.now;

/// Quanto se espera o foco depois da marca numa abertura sem observação, ou
/// com uma mais curta. No Android ele só vem depois do primeiro desenho da
/// janela, e recusar na hora descartaria as aberturas mais rápidas. O prazo é
/// o mesmo em toda versão e não entra no tempo medido.
const Duration focusGrace = Duration(milliseconds: 500);

/// O resultado de uma abertura: um instante ou o motivo de não haver um.
final class OpenMark {
  const OpenMark.at(
    int this.rasterFinishUs, {
    this.changedAtUs,
    this.focusedSinceUs,
  }) : invalid = null;

  const OpenMark.invalid(String this.invalid)
    : rasterFinishUs = null,
      changedAtUs = null,
      focusedSinceUs = null;

  /// Fim da rasterização do primeiro quadro com a página, em [monotonicUs].
  final int? rasterFinishUs;

  /// Última troca de conteúdo vista depois da marca.
  final int? changedAtUs;

  /// Desde quando a janela tem o foco.
  final int? focusedSinceUs;

  /// `marca-ausente`, `pagina-errada`, `capitulo-indisponivel`,
  /// `falha-de-pintura`, `sem-foco`, `nunca-teve-foco` ou
  /// `relogios-diferentes`.
  final String? invalid;
}

/// Acompanha os quadros de uma abertura até ter o [OpenMark] dela.
final class MarkRecorder {
  /// Começa a contar o [deadline] já.
  MarkRecorder({
    required this._inspect,
    required this._frameNumber,
    required this._nowUs,
    this._observe = const Duration(seconds: 2),
    Duration deadline = const Duration(seconds: 20),
  }) {
    _timer = Timer(deadline, () => _invalid('marca-ausente'));
  }

  /// Folga entre montar o quadro e o fim dele: acima disso, os relógios não
  /// são o mesmo.
  static const int _maxFrameEndLagUs = 1000000;

  final PageHit Function() _inspect;
  final int Function() _frameNumber;
  final int Function() _nowUs;
  final Duration _observe;

  final Completer<OpenMark> _result = Completer();
  late Timer _timer;
  final Map<int, FrameTiming> _timings = {};
  PageHit? _hit;
  int _hitFrame = 0;
  int _hitUs = 0;
  int? _markUs;
  int? _changedAtUs;
  int? _focusedSinceUs;
  bool _waitingFocus = false;

  /// A marca, depois da observação, ou o motivo de não haver uma.
  Future<OpenMark> get result => _result.future;

  /// Chamar no fim de cada quadro.
  void onFrameEnd() {
    if (_result.isCompleted) return;
    final hit = _hit;
    if (hit != null) return _watch(hit);
    final found = _inspect();
    switch (found.verdict) {
      case PageVerdict.none:
        break;
      case PageVerdict.wrongPage:
        _invalid('pagina-errada');
      case PageVerdict.unavailable:
        _invalid('capitulo-indisponivel');
      case PageVerdict.ok:
        _hit = found;
        _hitFrame = _frameNumber();
        _hitUs = _nowUs();
        _match();
    }
  }

  /// Uma repaginação pode trocar o conteúdo da página ou a página inteira.
  void _watch(PageHit hit) {
    final page = hit.page!;
    if (page.attached && identical(contentOf(page), hit.content)) return;
    final found = _inspect();
    switch (found.verdict) {
      case PageVerdict.wrongPage:
        return _invalid('pagina-errada');
      case PageVerdict.unavailable:
        return _invalid('capitulo-indisponivel');
      case PageVerdict.ok:
        _hit = found;
      case PageVerdict.none:
        break;
    }
    _changedAtUs = _nowUs();
  }

  /// Recebe os tempos dos quadros, em lote e em qualquer ordem com o fim
  /// deles.
  void onTimings(List<FrameTiming> timings) {
    if (_result.isCompleted || _markUs != null) return;
    for (final t in timings) {
      _timings[t.frameNumber] = t;
    }
    _match();
  }

  void _match() {
    final timing = _hit == null ? null : _timings[_hitFrame];
    if (timing == null) return;
    final built = timing.timestampInMicroseconds(FramePhase.buildFinish);
    if (_hitUs < timing.timestampInMicroseconds(FramePhase.buildStart) ||
        _hitUs - built > _maxFrameEndLagUs) {
      return _invalid('relogios-diferentes');
    }
    final mark = _markUs = timing.timestampInMicroseconds(
      FramePhase.rasterFinish,
    );
    _timings.clear();
    _timer.cancel();
    final left = mark + _observe.inMicroseconds - _nowUs();
    if (left <= 0) return _finish();
    _timer = Timer(Duration(microseconds: left), _finish);
  }

  /// Recebe o código de cada diagnóstico do leitor.
  void onDiagnostic(String code) {
    if (code == 'reader.paintFailed') _invalid('falha-de-pintura');
  }

  /// A janela tem o foco desde [sinceUs], ou o perdeu (`null`).
  void onFocus(int? sinceUs) {
    if (sinceUs == null) return _invalid('sem-foco');
    _focusedSinceUs = sinceUs;
    if (_waitingFocus && !_result.isCompleted) _finish();
  }

  /// A abertura falhou: não haverá página.
  void onOpenFailed() => _invalid('marca-ausente');

  /// Uma janela que nunca ganha foco pode estar por baixo de um diálogo do
  /// sistema.
  void _finish() {
    final mark = _markUs!;
    final focused = _focusedSinceUs;
    if (focused != null) {
      return _complete(
        OpenMark.at(mark, changedAtUs: _changedAtUs, focusedSinceUs: focused),
      );
    }
    final left = mark + focusGrace.inMicroseconds - _nowUs();
    if (left <= 0) return _invalid('nunca-teve-foco');
    _waitingFocus = true;
    _timer = Timer(Duration(microseconds: left), _finish);
  }

  void _invalid(String reason) => _complete(OpenMark.invalid(reason));

  void _complete(OpenMark mark) {
    if (_result.isCompleted) return;
    _timer.cancel();
    _result.complete(mark);
  }
}
