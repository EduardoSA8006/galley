/// O toque longo que só entra na disputa sobre um link.
library;

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:meta/meta.dart' show internal;

/// Reconhece o toque longo num link e recusa todo outro ponteiro: fora deles,
/// a seleção e os gestos do app não mudam. [T] é o achado de quem o usa.
@internal
final class LinkLongPressRecognizer<T extends Object>
    extends LongPressGestureRecognizer {
  /// Cria o reconhecedor; [hitAt] dá o link num ponto local.
  LinkLongPressRecognizer({
    required this.hitAt,
    this.alone = false,
    super.debugOwner,
  }) {
    onLongPressStart = (details) {
      final hit = _hit;
      if (hit != null) onHold?.call(hit, details.localPosition);
    };
  }

  /// O link no ponto local, ou `null` (o ponteiro é recusado). Chamado uma
  /// vez por `down` do botão principal.
  T? Function(ui.Offset localPosition) hitAt;

  /// Só vale com um dedo na vista: com dois, o gesto é o de ampliar, do app.
  /// Sem isto, o segundo dedo não tira o link do primeiro.
  final bool alone;

  /// Os dedos na vista, com [alone].
  final Set<int> _down = {};

  /// O link foi segurado até o prazo, com o dedo ainda na tela.
  void Function(T hit, ui.Offset localPosition)? onHold;

  T? _hit;

  @override
  void addPointer(PointerDownEvent event) {
    super.addPointer(event);
    if (alone && _down.add(event.pointer)) {
      GestureBinding.instance.pointerRouter.addRoute(event.pointer, _track);
    }
  }

  void _track(PointerEvent event) {
    if (event is! PointerUpEvent && event is! PointerCancelEvent) return;
    _down.remove(event.pointer);
    GestureBinding.instance.pointerRouter.removeRoute(event.pointer, _track);
  }

  @override
  void dispose() {
    for (final pointer in _down) {
      GestureBinding.instance.pointerRouter.removeRoute(pointer, _track);
    }
    _down.clear();
    super.dispose();
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    // Com um dedo já no link, o segundo é dos outros gestos.
    if (state != GestureRecognizerState.ready ||
        _down.isNotEmpty ||
        event.buttons != kPrimaryButton ||
        !super.isPointerAllowed(event)) {
      return false;
    }
    _hit = hitAt(event.localPosition);
    return _hit != null;
  }

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {
    // O `super` desiste do dedo que já segura o link. No leitor, a seleção
    // ficaria com ele.
    if (alone) super.handleNonAllowedPointer(event);
  }

  @override
  String get debugDescription => 'long press on a link';
}
