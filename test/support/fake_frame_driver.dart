import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

/// [FrameDriver] determinístico dos testes: as fatias só rodam por [pump]
/// e [drain], uma de cada vez (uma chamada feita enquanto outra roda
/// espera a anterior). Com [clock], mede cada fatia.
final class FakeFrameDriver implements FrameDriver {
  /// Driver com orçamento [budgetMicros] por fatia; [clock] mede as
  /// fatias em [urgentMicros] e [idleMicros].
  FakeFrameDriver({this.clock, this.budgetMicros = kFrameBudgetMicros});

  /// Relógio das medidas (opcional).
  final FakeClock? clock;

  /// Orçamento passado a cada fatia.
  final int budgetMicros;

  FrameWork? _urgent;
  FrameWork? _idle;
  bool _urgentRenewed = false;
  bool _idleRenewed = false;
  Future<void> _tail = Future.value();

  int _urgentSlices = 0;
  int _idleSlices = 0;
  int _inFlight = 0;
  int _maxInFlight = 0;

  /// Fatias urgentes começadas.
  int get urgentSlices => _urgentSlices;

  /// Fatias ociosas começadas.
  int get idleSlices => _idleSlices;

  /// Maior número de fatias em andamento ao mesmo tempo (deve ser 1).
  int get maxInFlight => _maxInFlight;

  /// Fatias em andamento agora.
  int get inFlight => _inFlight;

  /// Há trabalho urgente registrado.
  bool get hasUrgent => _urgent != null;

  /// Há trabalho ocioso registrado.
  bool get hasIdle => _idle != null;

  /// Duração (pelo [clock]) de cada fatia urgente terminada.
  final List<int> urgentMicros = [];

  /// Duração (pelo [clock]) de cada fatia ociosa terminada.
  final List<int> idleMicros = [];

  @override
  void urgent(FrameWork work) {
    _urgent = work;
    _urgentRenewed = true;
  }

  @override
  void idle(FrameWork work) {
    _idle = work;
    _idleRenewed = true;
  }

  @override
  void cancel() {
    _urgent = null;
    _idle = null;
  }

  /// Simula [frames] quadros: em cada um, uma fatia urgente (se há); sem
  /// urgente pendente depois dela, uma fatia ociosa (se há).
  Future<void> pump({int frames = 1}) => _serial(() async {
    for (var f = 0; f < frames; f++) {
      if (_urgent != null) await _run(urgent: true);
      if (_urgent == null && _idle != null) await _run(urgent: false);
    }
  });

  /// Só fatias ociosas, [slices] delas (as urgentes ficam esperando).
  Future<void> idleOnly({int slices = 1}) => _serial(() async {
    for (var i = 0; i < slices && _idle != null; i++) {
      await _run(urgent: false);
    }
  });

  /// Só fatias urgentes, até não haver mais (as ociosas ficam esperando);
  /// falha depois de [maxSlices].
  Future<void> urgentOnly({int maxSlices = 100000}) => _serial(() async {
    for (var i = 0; _urgent != null; i++) {
      if (i >= maxSlices) {
        throw StateError('urgentOnly: mais de $maxSlices fatias');
      }
      await _run(urgent: true);
    }
  });

  /// Até [slices] fatias urgentes (as ociosas ficam esperando); para antes
  /// se não há mais urgente.
  Future<void> urgentUpTo(int slices) => _serial(() async {
    for (var i = 0; i < slices && _urgent != null; i++) {
      await _run(urgent: true);
    }
  });

  /// Roda fatias (urgentes antes) até não haver trabalho; falha depois de
  /// [maxSlices].
  Future<void> drain({int maxSlices = 100000}) => _serial(() async {
    for (var i = 0; _urgent != null || _idle != null; i++) {
      if (i >= maxSlices) {
        throw StateError('drain: mais de $maxSlices fatias');
      }
      await _run(urgent: _urgent != null);
    }
  });

  Future<void> _run({required bool urgent}) async {
    final work = urgent ? _urgent! : _idle!;
    if (urgent) {
      _urgentSlices++;
      _urgentRenewed = false;
    } else {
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
    if (urgent) {
      urgentMicros.add(dt);
      if (!more && !_urgentRenewed && _urgent == work) {
        _urgent = null;
      }
    } else {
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
