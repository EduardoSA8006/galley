/// O toque duplo sobre alvos nas vistas do leitor: o reconhecedor, o
/// detector que o abriga e o destino do toque simples que esperou.
library;

import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/target_double_tap_recognizer.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageImageAction;
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:meta/meta.dart' show internal;

/// O toque duplo de uma vista (uma instância por `State`).
@internal
final class ActivationTaps {
  /// Cria sobre a vista: [session] é a do livro na tela, [targets] os
  /// alvos pedidos pelo app.
  ActivationTaps({
    required this.session,
    required this.targets,
    required this.moving,
    required this.mounted,
    this.blockedAt,
  });

  /// A sessão do livro na tela.
  final ReaderSession? Function() session;

  /// Os alvos pedidos.
  final Set<ActivationTarget> Function() targets;

  /// A vista está em movimento (virada, arraste, rolagem).
  final bool Function() moving;

  /// A vista ainda está na árvore.
  final bool Function() mounted;

  /// Outro dono vence o alvo no ponto (a borda de virar).
  final bool Function(ui.Offset position)? blockedAt;

  TargetDoubleTapRecognizer? _recognizer;

  /// O detector em volta de [child]. Sempre presente, sem reconhecedor
  /// nenhum com os alvos vazios: pôr e tirar o widget recriaria os filhos
  /// (a rolagem perderia a posição).
  Widget detector({required Widget child}) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    // A ação do leitor de tela é a do nó de cada alvo.
    excludeFromSemantics: true,
    gestures: targets().isEmpty
        ? const <Type, GestureRecognizerFactory>{}
        : <Type, GestureRecognizerFactory>{
            TargetDoubleTapRecognizer:
                GestureRecognizerFactoryWithHandlers<TargetDoubleTapRecognizer>(
                  () => TargetDoubleTapRecognizer(
                    hitAt: _hitAt,
                    debugOwner: this,
                  ),
                  (r) {
                    _recognizer = r;
                    r.onActivate = _activate;
                  },
                ),
          },
    child: child,
  );

  /// A ação do leitor de tela para as imagens; `null` se elas não são alvo.
  PageImageAction? get imageAction => targets().contains(ActivationTarget.image)
      ? session()?.imageActionOf
      : null;

  ActivationHit? _hitAt(ui.Offset p) {
    if (moving() || (blockedAt?.call(p) ?? false)) return null;
    return session()?.activationAt(p, targets());
  }

  void _activate(ActivationHit hit) {
    // A vista ou o pedido do app pode ter mudado com o dedo na tela.
    if (moving() || !targets().contains(hit.target)) return;
    session()?.activate(hit, via: InteractionKind.tap);
  }

  /// O toque simples em [p]: [deliver] já, se não esperou por um segundo.
  /// O que esperou só é entregue se o alvo dele ainda está sob o ponto; se
  /// a página mudou, conta só como interação.
  void route(
    ui.Offset p, {
    required void Function({required bool waited}) deliver,
  }) {
    final hit = _recognizer?.takeReleased(p);
    if (hit == null) return deliver(waited: false);
    void finish() {
      if (!mounted()) return;
      final s = session();
      if (s == null || !identical(s, hit.owner)) return;
      if (moving() || !s.isStillAt(hit, p)) {
        s.reportInteraction(InteractionKind.tap);
        return;
      }
      deliver(waited: true);
    }

    // Os alvos desligados (ou a vista desmontada) devolvem o toque no meio
    // de um build: o app só o recebe depois do quadro.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => finish());
    } else {
      finish();
    }
  }
}
