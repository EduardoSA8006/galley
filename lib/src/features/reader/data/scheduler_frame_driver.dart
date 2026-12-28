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
/// Fatias de fundo também nunca pedem quadro: com um quadro a caminho
/// (`hasScheduledFrame`), uma logo depois dele (`addPostFrameCallback`) se
/// nesse quadro não rodou urgente (pelo `currentFrameTimeStamp`); sem
/// quadro, pelo mesmo `Timer(Duration.zero, …)` da ociosa, sem consultar a
/// `schedulingStrategy`. Com o binding travado, ou com os quadros
/// desligados e um callback de quadro pendente, esperam como a ociosa; com
/// o app oculto e nenhum callback pendente, rodam pelo `Timer`. A ociosa só
/// roda sem urgente e sem fundo.
///
/// Um quadro pedido pode demorar: num Galaxy A13 sem toque na tela, os de uma
/// animação do app saíam a cada ~380 ms, e uma fatia por quadro não chegava ao
/// fim de um capítulo longo. Passados [kFrameWait] sem o quadro, a urgente (ou,
/// sem ela, a de fundo) roda por um `Timer`, uma a cada [kIdleRetry], até ele
/// chegar. Com os quadros desligados, espera a volta deles.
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
  FrameWork? _background;
  FrameWork? _idle;
  bool _urgentRenewed = false;
  bool _backgroundRenewed = false;
  bool _idleRenewed = false;
  bool _running = false;
  bool _frameRequested = false;
  bool _taskRequested = false;

  /// Há um callback pós-quadro do fundo registrado (sem pedir quadro).
  bool _backgroundRequested = false;

  /// Carimbos (`currentFrameTimeStamp`) dos quadros depois dos quais rodaram
  /// a última fatia urgente e a última de fundo: o fundo não divide quadro.
  Duration? _lastUrgentStamp;
  Duration? _lastBackgroundStamp;

  /// A nova tentativa de uma ociosa adiada por [kIdleRetry].
  Timer? _retry;

  /// O timer de tempo zero que dispara a ociosa; guardado para o [cancel]
  /// não deixá-lo pendente.
  Timer? _task;

  /// Espera de uma ociosa com o binding travado, ou recusada pela
  /// `schedulingStrategy` do app sem quadro a esperar.
  static const Duration kIdleRetry = Duration(milliseconds: 16);

  /// Quanto a urgente e a de fundo esperam um quadro pedido: três quadros a
  /// 60 Hz. Menos que isso poria fatias entre os quadros de uma rolagem.
  static const Duration kFrameWait = Duration(milliseconds: 50);

  /// O prazo do quadro que uma fatia espera.
  Timer? _late;

  /// O quadro esperado já passou do prazo.
  bool _isLate = false;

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
  void background(FrameWork work) {
    _background = work;
    _backgroundRenewed = true;
    // Uma ociosa esperando [kIdleRetry] não segura o fundo: reavalia já (com
    // o binding ainda travado, volta a esperar).
    if (_retry != null) {
      _retry!.cancel();
      _retry = null;
      _taskRequested = false;
    }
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
    _background = null;
    _idle = null;
    _frameRequested = false;
    _taskRequested = false;
    _backgroundRequested = false;
    _retry?.cancel();
    _retry = null;
    _task?.cancel();
    _task = null;
    _frameArrived();
  }

  /// Agenda a próxima fatia (urgente > fundo > ociosa), se nenhuma está
  /// rodando nem agendada.
  void _kick() {
    if (_running) return;
    if (_urgent != null) {
      _awaitFrame();
      if (_frameRequested) return;
      _frameRequested = true;
      final generation = _generation;
      _binding
        ..addPostFrameCallback((_) => _onFrame(generation))
        ..scheduleFrame();
    } else if (_background != null || _idle != null) {
      if (_backgroundRequested) _awaitFrame();
      if (_taskRequested || _backgroundRequested) return;
      final generation = _generation;
      // Fundo com quadro a caminho: logo depois dele, sem pedir outro.
      if (_background != null && _binding.hasScheduledFrame) {
        _backgroundAfterFrame(generation);
        return;
      }
      _taskRequested = true;
      _task = Timer(Duration.zero, () {
        _task = null;
        _onTask(generation);
      });
    }
  }

  /// Arma o prazo do quadro pedido.
  void _awaitFrame() {
    _late ??= Timer(_isLate ? kIdleRetry : kFrameWait, _onLate);
  }

  void _frameArrived() {
    _late?.cancel();
    _late = null;
    _isLate = false;
  }

  /// O quadro não chegou: uma fatia sem ele. O pedido continua de pé.
  void _onLate() {
    _late = null;
    // Rodando, o fim da fatia volta a [_kick]; com os quadros desligados, a
    // volta deles traz o quadro.
    if (_running || !_binding.framesEnabled) return;
    _isLate = true;
    // ignore: invalid_use_of_protected_member
    if (_binding.locked) {
      _awaitFrame();
    } else if (_urgent != null) {
      _start(_Lane.urgent);
    } else if (_backgroundRequested) {
      _start(_Lane.background);
    }
  }

  void _onFrame(int generation) {
    if (generation != _generation) return;
    _frameArrived();
    _frameRequested = false;
    if (!_running && _urgent != null) {
      _lastUrgentStamp = _binding.currentFrameTimeStamp;
    }
    _start(_Lane.urgent);
  }

  /// Roda uma fatia de fundo depois do próximo quadro, sem pedi-lo.
  void _backgroundAfterFrame(int generation) {
    _backgroundRequested = true;
    _awaitFrame();
    _binding.addPostFrameCallback((_) => _onBackgroundFrame(generation));
  }

  void _onBackgroundFrame(int generation) {
    if (generation != _generation) return;
    _backgroundRequested = false;
    _frameArrived();
    // Urgente pendente ou fatia rodando (a urgente deste quadro): cede; o
    // fim dela agenda de novo.
    if (_running || _urgent != null || _background == null) {
      _kick();
      return;
    }
    // ignore: invalid_use_of_protected_member
    if (_binding.locked) {
      _retryLater(generation);
      return;
    }
    final stamp = _binding.currentFrameTimeStamp;
    if (stamp == _lastUrgentStamp || stamp == _lastBackgroundStamp) {
      // Este quadro já teve a sua fatia: o próximo quadro (se há um a
      // caminho) ou o `Timer`.
      _kick();
      return;
    }
    _lastBackgroundStamp = stamp;
    _start(_Lane.background);
  }

  void _onTask(int generation) {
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
    if (_background != null) {
      // Quadro pedido depois do `Timer`: logo depois dele.
      if (_binding.hasScheduledFrame) {
        _backgroundAfterFrame(generation);
      } else if (!_binding.framesEnabled &&
          _binding.transientCallbackCount > 0) {
        // Quadros desligados com um callback de quadro pendente: espera os
        // quadros voltarem, sem sondar (como a ociosa).
        _afterFrame(generation);
      } else {
        // Sem quadro a caminho (também com o app oculto e nenhum callback
        // pendente): roda já, sem consultar a estratégia.
        _start(_Lane.background);
      }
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
        _start(_Lane.idle);
      } else {
        // Recusada pela estratégia do app sem quadro pedido: tenta de novo
        // depois de uma espera.
        _retryLater(generation);
      }
      return;
    }
    _start(_Lane.idle);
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

  void _start(_Lane lane) {
    if (_running) return;
    final work = switch (lane) {
      _Lane.urgent => _urgent,
      _Lane.background => _background,
      _Lane.idle => _idle,
    };
    if (work == null) {
      _kick();
      return;
    }
    switch (lane) {
      case _Lane.urgent:
        _urgentRenewed = false;
      case _Lane.background:
        _backgroundRenewed = false;
      case _Lane.idle:
        _idleRenewed = false;
    }
    _running = true;
    final generation = _generation;
    // `Future.sync`: um `throw` síncrono da fatia vira erro do Future (sem
    // deixar `_running` preso).
    Future<bool>.sync(() => work(_budget)).then(
      (more) => _finish(work, lane: lane, more: more, gen: generation),
      onError: (Object e, StackTrace s) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: e,
            stack: s,
            library: 'galley',
            context: ErrorDescription('in a slice of the reader scheduler'),
          ),
        );
        _finish(work, lane: lane, more: false, gen: generation);
      },
    );
  }

  void _finish(
    FrameWork work, {
    required _Lane lane,
    required bool more,
    required int gen,
  }) {
    _running = false;
    if (gen == _generation && !more) {
      switch (lane) {
        case _Lane.urgent:
          if (!_urgentRenewed && _urgent == work) _urgent = null;
        case _Lane.background:
          if (!_backgroundRenewed && _background == work) _background = null;
        case _Lane.idle:
          if (!_idleRenewed && _idle == work) _idle = null;
      }
    }
    _kick();
  }
}

/// A fila de uma fatia.
enum _Lane { urgent, background, idle }
