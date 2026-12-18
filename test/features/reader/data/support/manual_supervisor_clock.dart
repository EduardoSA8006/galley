/// Relógio manual da supervisão (testes do vigia): o tempo só anda com
/// [ManualSupervisorClock.advance], sem tempo de parede.
library;

import 'dart:async';

import 'package:galley/src/features/reader/data/worker_watchdog.dart';

/// Um [SupervisorClock] cujo tempo anda só por [advance].
final class ManualSupervisorClock implements SupervisorClock {
  Duration _now = Duration.zero;
  int _nextOrder = 0;
  final List<_ManualTimer> _timers = [];

  /// O tempo decorrido desde a criação.
  Duration get now => _now;

  /// Timers armados que ainda não dispararam nem foram cancelados.
  int get pending => _timers.where((t) => t.isActive).length;

  @override
  Timer timer(Duration after, void Function() onFire) {
    final t = _ManualTimer(_now + after, _nextOrder++, onFire);
    _timers.add(t);
    return t;
  }

  /// Anda [by] e dispara, em ordem de vencimento (e de criação, no empate),
  /// os timers que vencem até lá, inclusive os armados durante o disparo.
  void advance(Duration by) {
    final target = _now + by;
    while (true) {
      _timers.removeWhere((t) => !t.isActive);
      _ManualTimer? next;
      for (final t in _timers) {
        if (t.due > target) continue;
        if (next == null ||
            t.due < next.due ||
            (t.due == next.due && t.order < next.order)) {
          next = t;
        }
      }
      if (next == null) break;
      _now = next.due;
      next.fire();
    }
    _now = target;
  }
}

final class _ManualTimer implements Timer {
  _ManualTimer(this.due, this.order, this._onFire);

  final Duration due;
  final int order;
  final void Function() _onFire;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _onFire();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _active ? 0 : 1;
}
