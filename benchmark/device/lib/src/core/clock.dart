/// Relógio e esperas, trocáveis por um tempo falso nos testes.
library;

/// O tempo de quem mede: só o PC espera por ele.
abstract interface class Clock {
  /// Milissegundos desde um começo qualquer; nunca volta atrás.
  int get nowMs;

  /// Espera [d].
  Future<void> delay(Duration d);
}

/// O [Clock] de verdade.
final class SystemClock implements Clock {
  final Stopwatch _watch = Stopwatch()..start();

  @override
  int get nowMs => _watch.elapsedMilliseconds;

  @override
  Future<void> delay(Duration d) => Future.delayed(d);
}
