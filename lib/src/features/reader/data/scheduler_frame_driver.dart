/// O [FrameDriver] de produção, sobre o `SchedulerBinding` (spec §8.6).
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

/// Fatias urgentes depois de cada quadro (`addPostFrameCallback` +
/// `scheduleFrame`, uma por quadro) e ociosas por
/// `scheduleTask(…, Priority.idle)`, sem pedir quadro.
///
/// Uma fatia por vez: a próxima só é agendada quando o `Future` da anterior
/// completa. Orçamento de cada fatia: [budgetFor] da `refreshRate` da tela
/// de [view] (sem ela, a vista implícita), lida a cada fatia.
final class SchedulerFrameDriver implements FrameDriver {
  /// Driver sobre [binding] (padrão: `SchedulerBinding.instance`).
  SchedulerFrameDriver({SchedulerBinding? binding, this._view})
    : _binding = binding ?? SchedulerBinding.instance;

  final SchedulerBinding _binding;
  final ui.FlutterView? _view;

  FrameWork? _urgent;
  FrameWork? _idle;
  bool _urgentRenewed = false;
  bool _idleRenewed = false;
  bool _running = false;
  bool _frameRequested = false;
  bool _taskRequested = false;

  /// Conta os [cancel]: um callback agendado antes não roda nada.
  int _generation = 0;

  /// `min(kFrameBudgetMicros, 40% do intervalo de quadro)` para
  /// [refreshRate] Hz (3.333 µs a 120 Hz); taxa inválida (não finita ou
  /// ≤ 0) → [kFrameBudgetMicros].
  static int budgetFor(double refreshRate) {
    if (!refreshRate.isFinite || refreshRate <= 0) return kFrameBudgetMicros;
    final frame = 0.4 * Duration.microsecondsPerSecond / refreshRate;
    return math.max(1, math.min(kFrameBudgetMicros, frame.floor()));
  }

  int get _budget {
    final view = _view ?? _binding.platformDispatcher.implicitView;
    return budgetFor(view?.display.refreshRate ?? 60);
  }

  @override
  void urgent(FrameWork work) {
    _urgent = work;
    _urgentRenewed = true;
    _kick();
  }

  @override
  void idle(FrameWork work) {
    _idle = work;
    _idleRenewed = true;
    _kick();
  }

  @override
  void cancel() {
    _generation++;
    _urgent = null;
    _idle = null;
    _frameRequested = false;
    _taskRequested = false;
  }

  /// Agenda a próxima fatia (urgente antes), se nenhuma está rodando nem
  /// agendada.
  void _kick() {
    if (_running) return;
    if (_urgent != null) {
      if (_frameRequested) return;
      _frameRequested = true;
      final generation = _generation;
      _binding
        ..addPostFrameCallback((_) => _onFrame(generation))
        ..scheduleFrame();
    } else if (_idle != null) {
      if (_taskRequested) return;
      _taskRequested = true;
      final generation = _generation;
      _binding.scheduleTask<void>(() => _onIdle(generation), Priority.idle);
    }
  }

  void _onFrame(int generation) {
    if (generation != _generation) return;
    _frameRequested = false;
    _start(urgent: true);
  }

  void _onIdle(int generation) {
    if (generation != _generation) return;
    _taskRequested = false;
    // Urgente pendente tem a vez (o quadro já foi pedido).
    if (_urgent != null) {
      _kick();
      return;
    }
    // Quadro a caminho: cede (nada de duas fatias no mesmo quadro) e volta
    // depois dele.
    if (_binding.hasScheduledFrame) {
      _taskRequested = true;
      _binding.addPostFrameCallback((_) {
        if (generation != _generation) return;
        _taskRequested = false;
        _kick();
      });
      return;
    }
    _start(urgent: false);
  }

  void _start({required bool urgent}) {
    if (_running) return;
    final work = urgent ? _urgent : _idle;
    if (work == null) {
      _kick();
      return;
    }
    if (urgent) {
      _urgentRenewed = false;
    } else {
      _idleRenewed = false;
    }
    _running = true;
    final generation = _generation;
    // `Future.sync`: um `throw` síncrono da fatia vira erro do Future (sem
    // deixar `_running` preso).
    Future<bool>.sync(() => work(_budget)).then(
      (more) => _finish(work, urgent: urgent, more: more, gen: generation),
      onError: (Object e, StackTrace s) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: e,
            stack: s,
            library: 'galley',
            context: ErrorDescription('numa fatia do agendador do leitor'),
          ),
        );
        _finish(work, urgent: urgent, more: false, gen: generation);
      },
    );
  }

  void _finish(
    FrameWork work, {
    required bool urgent,
    required bool more,
    required int gen,
  }) {
    _running = false;
    if (gen == _generation && !more) {
      if (urgent && !_urgentRenewed && _urgent == work) _urgent = null;
      if (!urgent && !_idleRenewed && _idle == work) _idle = null;
    }
    _kick();
  }
}
