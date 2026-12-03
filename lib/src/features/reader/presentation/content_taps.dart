/// O roteamento do toque no conteúdo (SP7 7a, spec §8.4): a ordem de
/// prioridade de quem fica com um toque no texto.
///
/// Ordem do spec: seleção ativa (limpa) → alças → link/nota → marcação →
/// zonas das bordas → `onTap` do app. As alças ficam fora do roteador:
/// ganham a arena no `down` e o toque nem chega às vistas. As bordas e o
/// `onTap` são das vistas, depois de [ContentTaps.handle] devolver `false`.
library;

import 'dart:ui' as ui;

import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:meta/meta.dart' show internal;

/// Um estágio do roteador: `true` se ficou com o toque em [viewportPoint]
/// (coordenadas da área do leitor).
typedef ContentTapStage = bool Function(ui.Offset viewportPoint);

/// Os estágios de toque do conteúdo, em ordem: o primeiro que fica com o
/// toque encerra a rota.
@internal
final class ContentTaps {
  /// Roteador sobre [stages], nesta ordem.
  ContentTaps(List<ContentTapStage> stages)
    : _stages = List.unmodifiable(stages);

  final List<ContentTapStage> _stages;

  /// Passa o toque em [p] pelos estágios; `true` se algum ficou com ele
  /// (a vista não aplica as bordas nem chama o `onTap`). Um estágio que
  /// lança não fica com o toque.
  bool handle(ui.Offset p) {
    for (final stage in _stages) {
      try {
        if (stage(p)) return true;
      } on Object {
        // Um estágio com defeito não derruba o toque.
      }
    }
    return false;
  }
}

/// Os estágios de toque do leitor sobre [session], na ordem do spec:
/// 1. com seleção ativa, o toque só a limpa;
/// 2. link/nota ([links]; padrão: [ReaderSession.tapLink]);
/// 3. marcação desenhada ([ReaderSession.tapHighlight]).
@internal
ContentTaps readerContentTaps(
  ReaderSession session, {
  List<ContentTapStage>? links,
}) => ContentTaps([
  (_) => clearActiveSelection(session),
  ...(links ?? [session.tapLink]),
  session.tapHighlight,
]);

/// Limpa a seleção de [session] se há uma; `true` se limpou.
@internal
bool clearActiveSelection(ReaderSession session) {
  if (!session.selection.isActive) return false;
  session.clearSelection();
  return true;
}
