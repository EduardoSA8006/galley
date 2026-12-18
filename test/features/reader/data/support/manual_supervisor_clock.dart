/// Relógio manual da supervisão (testes do vigia): o tempo só anda com
/// [ManualSupervisorClock.advanceAsync], sem tempo de parede.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart' show pumpEventQueue;

import 'package:galley/src/features/reader/data/worker_watchdog.dart';

/// Um [SupervisorClock] cujo tempo anda só por [advanceAsync].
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

  /// Anda [by] de timer em timer: dispara, em ordem de vencimento (e de
  /// criação, no empate), cada timer que vence até lá, inclusive os
  /// armados durante o avanço, e drena a fila de eventos
  /// (`pumpEventQueue`) depois de cada disparo e no fim. Assim, uma
  /// resposta que sai de um timer chega à supervisão antes do próximo
  /// vencimento: um avanço longo vale o mesmo que vários curtos.
  ///
  /// Não há versão síncrona: disparar vários timers sem drenar entre eles
  /// deixaria o prazo vencer antes de uma resposta já pronta (falso
  /// `reader.workerTimedOut`).
  Future<void> advanceAsync(Duration by) async {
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
      await pumpEventQueue();
    }
    _now = target;
    await pumpEventQueue();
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
