import 'package:galley_bench_readers/src/device/device.dart';

/// Relógio manual (F14): [delay] avança [nowMs] sem esperar.
final class FakeClock implements Clock {
  FakeClock([this._now = 0]);

  int _now;

  /// Cada espera pedida, em ordem.
  final List<Duration> delays = [];

  @override
  int nowMs() => _now;

  @override
  Future<void> delay(Duration d) async {
    delays.add(d);
    _now += d.inMilliseconds;
  }

  void advance(Duration d) => _now += d.inMilliseconds;
}
