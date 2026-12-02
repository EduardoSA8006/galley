/// O estado da seleção de texto do leitor (SP7 7a, spec §8.3): o par de
/// posições, já cortado ao capítulo por quem o põe, e se o usuário ainda o
/// ajusta.
library;

import 'package:flutter/foundation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';

/// A seleção corrente: [start] ≤ [end] no mesmo capítulo, ou nenhuma.
///
/// Só guarda posições: elas sobrevivem a repaginação, tema e rotação (quem
/// desenha e quem publica recalcula as caixas). Notifica a cada mudança.
final class SelectionModel extends ChangeNotifier {
  DocumentPosition? _start;
  DocumentPosition? _end;
  bool _adjusting = false;

  /// O início, ou `null` sem seleção.
  DocumentPosition? get start => _start;

  /// O fim, ou `null` sem seleção.
  DocumentPosition? get end => _end;

  /// `true` enquanto uma alça ou o long-press estão em curso.
  bool get isAdjusting => _adjusting;

  /// `true` se há seleção.
  bool get isActive => _start != null;

  /// Seleciona de [a] a [b] (em qualquer ordem: as pontas são ordenadas).
  void set(DocumentPosition a, DocumentPosition b, {required bool adjusting}) {
    if (a > b) (a, b) = (b, a);
    if (a == _start &&
        b == _end &&
        a.href == _start?.href &&
        b.href == _end?.href &&
        adjusting == _adjusting) {
      return;
    }
    _start = a;
    _end = b;
    _adjusting = adjusting;
    notifyListeners();
  }

  /// Sem seleção.
  void clear() {
    if (_start == null && !_adjusting) return;
    _start = null;
    _end = null;
    _adjusting = false;
    notifyListeners();
  }
}
