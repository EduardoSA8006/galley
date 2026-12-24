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
  LinkLongPressRecognizer({required this.hitAt, super.debugOwner}) {
    onLongPressStart = (details) {
      final hit = _hit;
      if (hit != null) onHold?.call(hit, details.localPosition);
    };
  }

  /// O link no ponto local, ou `null` (o ponteiro é recusado). Chamado uma
  /// vez por `down` do botão principal.
  T? Function(ui.Offset localPosition) hitAt;

  /// O link foi segurado até o prazo, com o dedo ainda na tela.
  void Function(T hit, ui.Offset localPosition)? onHold;

  T? _hit;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    // Com um dedo já no link, o segundo é dos outros gestos.
    if (state != GestureRecognizerState.ready ||
        event.buttons != kPrimaryButton ||
        !super.isPointerAllowed(event)) {
      return false;
    }
    _hit = hitAt(event.localPosition);
    return _hit != null;
  }

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {
    // O `super` desistiria do dedo que já segura o link, e a seleção ficaria
    // com ele.
  }

  @override
  String get debugDescription => 'long press on a link';
}
