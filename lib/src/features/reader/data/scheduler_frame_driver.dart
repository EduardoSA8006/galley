/// O [FrameDriver] de produção, sobre o `SchedulerBinding` (spec §8.6).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

/// Fatias urgentes depois de cada quadro (`addPostFrameCallback` +
/// `scheduleFrame`, uma por quadro) e ociosas por um `Timer(Duration.zero, …)` próprio,
/// sem pedir quadro, só com o binding destravado, sem quadro pedido e com a
/// `schedulingStrategy` dele aceitando `Priority.idle`.
///
/// Não usa `scheduleTask`: com um callback de quadro pendente (um `Ticker`,
/// ou o `LayoutBuilder` que adia a reconstrução pedida fora do quadro) a
/// estratégia padrão recusa tarefas ociosas, e a fila do `SchedulerBinding`
/// tenta de novo com `Timer.run` até o próximo quadro — um laço ocupado (no
/// relógio falso dos testes, `pump` não volta). Aqui a ociosa recusada
/// espera o quadro (`addPostFrameCallback`; com os quadros desligados, a
/// volta deles) ou, com o binding travado ou recusada pela estratégia do app
/// sem quadro a esperar, [kIdleRetry]. Um callback de quadro pendente sem
/// quadro pedido (`scheduleNewFrame: false`) não segura a ociosa: nenhum
/// quadro viria limpá-lo, e ela roda mesmo com a estratégia recusando
/// (#51); uma estratégia do app que recuse por outro motivo nesse instante
/// não é respeitada.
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

  /// A nova tentativa de uma ociosa adiada por [kIdleRetry].
  Timer? _retry;

  /// O timer de tempo zero que dispara a ociosa; guardado para o [cancel]
  /// não deixá-lo pendente.
  Timer? _task;

  /// Espera de uma ociosa com o binding travado, ou recusada pela
  /// `schedulingStrategy` do app sem quadro a esperar.
  static const Duration kIdleRetry = Duration(milliseconds: 16);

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
    _retry?.cancel();
    _retry = null;
    _task?.cancel();
    _task = null;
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
      _task = Timer(Duration.zero, () {
        _task = null;
        _onIdle(generation);
      });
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
    // Binding travado (quadro de aquecimento, `reassemble`): a fila do
    // Flutter também não roda tarefas; tenta de novo depois de uma espera.
    // ignore: invalid_use_of_protected_member
    if (_binding.locked) {
      _retryLater(generation);
      return;
    }
    // Quadro a caminho (também o de um callback de quadro pendente, que faz
    // a estratégia recusar a ociosa): cede (nada de duas fatias no mesmo
    // quadro) e volta depois dele.
    if (_binding.hasScheduledFrame) {
      _afterFrame(generation);
      return;
    }
    if (!_binding.schedulingStrategy(
      priority: Priority.idle.value,
      scheduler: _binding,
    )) {
      // Quadros desligados (app oculto ou pausado) com um callback de quadro
      // pendente: espera os quadros voltarem (religá-los pede um quadro),
      // sem sondar.
      if (!_binding.framesEnabled) {
        _afterFrame(generation);
      } else if (_binding.transientCallbackCount > 0) {
        // Callback de quadro pendente que não pediu quadro
        // (`scheduleNewFrame: false`: flutter_riverpod 3.2/3.3,
        // `OverlayPortal`): nenhum quadro a disputar nem a esperar, e nenhum
        // virá limpar o callback; esperar seria para sempre (#51). Roda.
        _start(urgent: false);
      } else {
        // Recusada pela estratégia do app sem quadro pedido: tenta de novo
        // depois de uma espera.
        _retryLater(generation);
      }
      return;
    }
    _start(urgent: false);
  }

  /// Volta a [_kick] depois do próximo quadro.
  void _afterFrame(int generation) {
    _taskRequested = true;
    _binding.addPostFrameCallback((_) {
      if (generation != _generation) return;
      _taskRequested = false;
      _kick();
    });
  }

  /// Volta a [_kick] depois de [kIdleRetry].
  void _retryLater(int generation) {
    _taskRequested = true;
    _retry = Timer(kIdleRetry, () {
      _retry = null;
      if (generation != _generation) return;
      _taskRequested = false;
      _kick();
    });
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
