import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

/// [FrameDriver] determinístico dos testes: as fatias só rodam por [pump]
/// e [drain], uma de cada vez (uma chamada feita enquanto outra roda
/// espera a anterior). Com [clock], mede cada fatia.
final class FakeFrameDriver implements FrameDriver {
  /// Driver com orçamento [budgetMicros] por fatia; [clock] mede as
  /// fatias em [urgentMicros], [backgroundMicros] e [idleMicros].
  FakeFrameDriver({this.clock, this.budgetMicros = kFrameBudgetMicros});

  /// Relógio das medidas (opcional).
  final FakeClock? clock;

  /// Orçamento passado a cada fatia.
  final int budgetMicros;

  FrameWork? _urgent;
  FrameWork? _background;
  FrameWork? _idle;
  bool _urgentRenewed = false;
  bool _backgroundRenewed = false;
  bool _idleRenewed = false;
  Future<void> _tail = Future.value();

  int _urgentSlices = 0;
  int _backgroundSlices = 0;
  int _idleSlices = 0;
  int _inFlight = 0;
  int _maxInFlight = 0;

  /// Fatias urgentes começadas.
  int get urgentSlices => _urgentSlices;

  /// Fatias de fundo começadas.
  int get backgroundSlices => _backgroundSlices;

  /// Fatias ociosas começadas.
  int get idleSlices => _idleSlices;

  /// Maior número de fatias em andamento ao mesmo tempo (deve ser 1).
  int get maxInFlight => _maxInFlight;

  /// Fatias em andamento agora.
  int get inFlight => _inFlight;

  /// Há trabalho urgente registrado.
  bool get hasUrgent => _urgent != null;

  /// Há trabalho de fundo registrado.
  bool get hasBackground => _background != null;

  /// Há trabalho ocioso registrado.
  bool get hasIdle => _idle != null;

  /// Duração (pelo [clock]) de cada fatia urgente terminada.
  final List<int> urgentMicros = [];

  /// Duração (pelo [clock]) de cada fatia de fundo terminada.
  final List<int> backgroundMicros = [];

  /// Duração (pelo [clock]) de cada fatia ociosa terminada.
  final List<int> idleMicros = [];

  @override
  void urgent(FrameWork work) {
    _urgent = work;
    _urgentRenewed = true;
  }

  @override
  void background(FrameWork work) {
    _background = work;
    _backgroundRenewed = true;
  }

  @override
  void idle(FrameWork work) {
    _idle = work;
    _idleRenewed = true;
  }

  @override
  void cancel() {
    _urgent = null;
    _background = null;
    _idle = null;
  }

  /// Simula [frames] quadros: em cada um, uma fatia urgente (se há); sem
  /// urgente pendente depois dela, uma de fundo (se há), senão uma ociosa
  /// (se há).
  Future<void> pump({int frames = 1}) => _serial(() async {
    for (var f = 0; f < frames; f++) {
      if (_urgent != null) await _run(_Lane.urgent);
      if (_urgent != null) continue;
      if (_background != null) {
        await _run(_Lane.background);
      } else if (_idle != null) {
        await _run(_Lane.idle);
      }
    }
  });

  /// Só fatias ociosas, até [slices] delas. Como no driver de produção,
  /// nenhuma roda com urgente ou de fundo pendente.
  Future<void> idleOnly({int slices = 1}) => _serial(() async {
    for (
      var i = 0;
      i < slices && _idle != null && _urgent == null && _background == null;
      i++
    ) {
      await _run(_Lane.idle);
    }
  });

  /// Só fatias de fundo, até [slices] delas (as ociosas ficam esperando).
  /// Como no driver de produção, nenhuma roda com urgente pendente.
  Future<void> backgroundOnly({int slices = 1}) => _serial(() async {
    for (var i = 0; i < slices && _background != null && _urgent == null; i++) {
      await _run(_Lane.background);
    }
  });

  /// Só fatias urgentes, até não haver mais (as ociosas ficam esperando);
  /// falha depois de [maxSlices].
  Future<void> urgentOnly({int maxSlices = 100000}) => _serial(() async {
    for (var i = 0; _urgent != null; i++) {
      if (i >= maxSlices) {
        throw StateError('urgentOnly: mais de $maxSlices fatias');
      }
      await _run(_Lane.urgent);
    }
  });

  /// Até [slices] fatias urgentes (as ociosas ficam esperando); para antes
  /// se não há mais urgente.
  Future<void> urgentUpTo(int slices) => _serial(() async {
    for (var i = 0; i < slices && _urgent != null; i++) {
      await _run(_Lane.urgent);
    }
  });

  /// Roda fatias (urgente > fundo > ociosa) até não haver trabalho; falha
  /// depois de [maxSlices].
  Future<void> drain({int maxSlices = 100000}) => _serial(() async {
    for (
      var i = 0;
      _urgent != null || _background != null || _idle != null;
      i++
    ) {
      if (i >= maxSlices) {
        throw StateError('drain: mais de $maxSlices fatias');
      }
      await _run(
        _urgent != null
            ? _Lane.urgent
            : _background != null
            ? _Lane.background
            : _Lane.idle,
      );
    }
  });

  Future<void> _run(_Lane lane) async {
    final work = switch (lane) {
      _Lane.urgent => _urgent!,
      _Lane.background => _background!,
      _Lane.idle => _idle!,
    };
    switch (lane) {
      case _Lane.urgent:
        _urgentSlices++;
        _urgentRenewed = false;
      case _Lane.background:
        _backgroundSlices++;
        _backgroundRenewed = false;
      case _Lane.idle:
        _idleSlices++;
        _idleRenewed = false;
    }
    _inFlight++;
    if (_inFlight > _maxInFlight) _maxInFlight = _inFlight;
    final t0 = clock?.elapsedMicros ?? 0;
    final bool more;
    try {
      more = await work(budgetMicros);
    } finally {
      _inFlight--;
    }
    final dt = (clock?.elapsedMicros ?? 0) - t0;
    switch (lane) {
      case _Lane.urgent:
        urgentMicros.add(dt);
        if (!more && !_urgentRenewed && _urgent == work) _urgent = null;
      case _Lane.background:
        backgroundMicros.add(dt);
        if (!more && !_backgroundRenewed && _background == work) {
          _background = null;
        }
      case _Lane.idle:
        idleMicros.add(dt);
        if (!more && !_idleRenewed && _idle == work) _idle = null;
    }
  }

  Future<void> _serial(Future<void> Function() f) {
    final result = _tail.then((_) => f());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// A fila de uma fatia.
enum _Lane { urgent, background, idle }
