/// O toque duplo que só entra na disputa sobre um alvo.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:meta/meta.dart' show internal;

/// O portão do [TargetDoubleTapRecognizer]: o `super` só aceita o ponteiro
/// com ele aberto. Separado porque o filtro vai no construtor do `super`.
final class _Gate {
  bool open = false;

  bool allows(int buttons) => open && buttons == kPrimaryButton;
}

/// Um ponteiro aceito: o alvo e onde tocou, na tela e na vista.
typedef _TargetTap = ({ActivationHit hit, ui.Offset position, ui.Offset local});

/// Reconhece o toque duplo em cima de um alvo e recusa todo outro ponteiro:
/// fora dos alvos, o toque simples não espera nada.
///
/// A recusa sai do filtro de botões, não de `rejectGesture`: com o filtro, o
/// `isPointerAllowed` do Flutter zera o estado e devolve o primeiro toque na
/// hora, antes de o reconhecedor de toque simples ver o segundo ponteiro
/// (depois, ele já teria esquecido o primeiro). O segundo toque noutro alvo,
/// ou a mais de [kDoubleTapSlop] do primeiro, é recusado assim: sem isto, o
/// `addAllowedPointer` o ignoraria e perderia o primeiro.
@internal
final class TargetDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  /// Cria o reconhecedor; [hitAt] dá o alvo num ponto local.
  TargetDoubleTapRecognizer({
    required ActivationHit? Function(ui.Offset localPosition) hitAt,
    Object? debugOwner,
  }) : this._(_Gate(), hitAt, debugOwner);

  TargetDoubleTapRecognizer._(this._gate, this.hitAt, Object? debugOwner)
    : super(debugOwner: debugOwner, allowedButtonsFilter: _gate.allows) {
    // Sem callback nenhum, o `isPointerAllowed` do Flutter recusa tudo.
    onDoubleTap = _onDoubleTap;
  }

  final _Gate _gate;

  /// O alvo no ponto local, ou `null` (o ponteiro é recusado). Chamado uma
  /// vez por `down` do botão principal.
  ActivationHit? Function(ui.Offset localPosition) hitAt;

  /// O toque duplo se completou sobre este alvo.
  void Function(ActivationHit hit)? onActivate;

  /// Os ponteiros aceitos e ainda na disputa: o primeiro toque (também
  /// enquanto espera o segundo) e os seguintes.
  final Map<int, _TargetTap> _taps = {};

  ActivationHit? _candidate;
  _TargetTap? _released;

  /// O alvo do toque simples em [localPosition], se ele é o que o
  /// reconhecedor acabou de devolver; `null` se não esperou (ou é de outro
  /// dedo). Uma consulta por toque.
  ActivationHit? takeReleased(ui.Offset localPosition) {
    final tap = _released;
    _released = null;
    return tap != null && (tap.local - localPosition).distance <= kTouchSlop
        ? tap.hit
        : null;
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    // Um toque que esperou e não virou nada (o segundo virou arraste) não
    // marca o seguinte.
    _released = null;
    final hit = event.buttons == kPrimaryButton
        ? hitAt(event.localPosition)
        : null;
    _candidate = hit;
    _gate.open =
        hit != null &&
        _taps.values.every(
          (t) =>
              t.hit.isSameAs(hit) &&
              (t.position - event.position).distance <= kDoubleTapSlop,
        );
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // O `super` pode devolver o primeiro toque aqui (segundo rápido demais).
    super.addAllowedPointer(event);
    _taps[event.pointer] = (
      hit: _candidate!,
      position: event.position,
      local: event.localPosition,
    );
  }

  @override
  void rejectGesture(int pointer) {
    // Por aqui passam o fim da espera, a recusa e o `dispose`, sempre antes
    // de o toque simples ganhar a arena.
    final tap = _taps.remove(pointer);
    if (tap != null) {
      _released = tap;
      // A arena entrega o toque simples no mesmo passo. O que ninguém pegou
      // até o fim dele perdeu para outro gesto (arraste, toque longo) ou
      // ainda tem o dedo na tela: não esperou. Limpar só no `down` seguinte
      // não basta: com os alvos desligados, este reconhecedor não o vê.
      scheduleMicrotask(() {
        if (identical(_released, tap)) _released = null;
      });
    }
    super.rejectGesture(pointer);
  }

  void _onDoubleTap() {
    // No duplo aceito, a arena não chama `rejectGesture`.
    final hit = _taps.values.last.hit;
    _taps.clear();
    _released = null;
    onActivate?.call(hit);
  }

  @override
  String get debugDescription => 'double tap on a target';
}
