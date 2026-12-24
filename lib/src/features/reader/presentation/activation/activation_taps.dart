/// O toque duplo sobre alvos e o toque longo em link nas vistas do leitor: os
/// reconhecedores, o detector que os abriga e o destino do toque simples que
/// esperou.
library;

import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/link_long_press_recognizer.dart';
import 'package:galley/src/features/reader/presentation/activation/target_double_tap_recognizer.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageActivationSemantics, PageKey, PageTableNode;
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:meta/meta.dart' show internal;

/// O toque duplo e o toque longo de uma vista (uma instância por `State`).
@internal
final class ActivationTaps {
  /// Cria sobre a vista: [session] é a do livro na tela, [targets] e
  /// [longPressTargets] os alvos pedidos pelo app.
  ActivationTaps({
    required this.session,
    required this.targets,
    required this.longPressTargets,
    required this.moving,
    required this.mounted,
    this.blockedAt,
    this.stopped,
  });

  /// A sessão do livro na tela.
  final ReaderSession? Function() session;

  /// Os alvos pedidos do toque duplo.
  final Set<ActivationTarget> Function() targets;

  /// Os alvos pedidos do toque longo.
  final Set<LongPressTarget> Function() longPressTargets;

  /// A vista está em movimento (virada, arraste, rolagem).
  final bool Function() moving;

  /// A vista ainda está na árvore.
  final bool Function() mounted;

  /// Outro dono vence o alvo do toque duplo no ponto (a borda de virar). O
  /// toque longo não passa por aqui: segurar um link na borda é do link.
  final bool Function(ui.Offset position)? blockedAt;

  /// O dedo que acabou de descer parou uma rolagem.
  final bool Function()? stopped;

  TargetDoubleTapRecognizer? _recognizer;

  /// O detector em volta de [child]. Sempre presente, sem reconhecedor
  /// nenhum com os alvos vazios: pôr e tirar o widget recriaria os filhos
  /// (a rolagem perderia a posição).
  Widget detector({required Widget child}) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    // A ação do leitor de tela é a do nó de cada alvo.
    excludeFromSemantics: true,
    gestures: <Type, GestureRecognizerFactory>{
      if (targets().isNotEmpty)
        TargetDoubleTapRecognizer:
            GestureRecognizerFactoryWithHandlers<TargetDoubleTapRecognizer>(
              () => TargetDoubleTapRecognizer(hitAt: _hitAt, debugOwner: this),
              (r) {
                _recognizer = r;
                r.onActivate = _activate;
              },
            ),
      if (_holdsLinks)
        LinkLongPressRecognizer<LinkHit>:
            GestureRecognizerFactoryWithHandlers<
              LinkLongPressRecognizer<LinkHit>
            >(
              () => LinkLongPressRecognizer(hitAt: _linkAt, debugOwner: this),
              (r) => r.onHold = _hold,
            ),
    },
    child: child,
  );

  /// O que o leitor de tela pode ativar, com [label] como nome da tabela sem
  /// legenda; `null` sem alvos ou sem livro.
  PageActivationSemantics? semantics({required String? label}) {
    final s = session();
    final asked = targets();
    final links = _holdsLinks;
    if (s == null || asked.isEmpty && !links) return null;
    return _ActivationSemantics(
      s,
      images: asked.contains(ActivationTarget.image),
      tables: asked.contains(ActivationTarget.table),
      links: links,
      label: label,
    );
  }

  ActivationHit? _hitAt(ui.Offset p) {
    if (moving() || (blockedAt?.call(p) ?? false)) return null;
    return session()?.activationAt(p, targets());
  }

  void _activate(ActivationHit hit) {
    // A vista ou o pedido do app pode ter mudado com o dedo na tela.
    if (moving() || !targets().contains(hit.target)) return;
    session()?.activate(hit, via: InteractionKind.tap);
  }

  bool get _holdsLinks => longPressTargets().contains(LongPressTarget.link);

  LinkHit? _linkAt(ui.Offset p) =>
      moving() || (stopped?.call() ?? false) ? null : session()?.linkHitAt(p);

  void _hold(LinkHit hit, ui.Offset p) {
    // A vista, a página ou o pedido do app pode ter mudado com o dedo na
    // tela.
    if (moving() || !_holdsLinks) return;
    final s = session();
    if (s == null || !hit.isSameAs(s.linkHitAt(p))) return;
    s.longPressHit(hit, via: InteractionKind.tap);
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

@immutable
final class _ActivationSemantics implements PageActivationSemantics {
  const _ActivationSemantics(
    this.session, {
    required this.images,
    required this.tables,
    required this.links,
    required this.label,
  });

  final ReaderSession session;
  final bool images;
  final bool tables;
  final bool links;
  final String? label;

  @override
  VoidCallback? imageActionOf(PageKey key, int node) =>
      images ? session.imageActionOf(key, node) : null;

  @override
  List<PageTableNode> tablesOf(PageKey key) =>
      tables ? session.tableNodesOf(key, label: label) : const [];

  @override
  VoidCallback? linkLongPressOf(PageKey key, int element) =>
      links ? session.linkLongPressActionOf(key, element) : null;

  @override
  bool operator ==(Object other) =>
      other is _ActivationSemantics &&
      identical(other.session, session) &&
      other.images == images &&
      other.tables == tables &&
      other.links == links &&
      other.label == label;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(session), images, tables, links, label);
}
