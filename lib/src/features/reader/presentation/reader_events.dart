/// Os eventos do leitor (spec §8.2): troca de página, interação, toque em
/// marcação, em nota e em link. Ficam na `presentation` porque alguns
/// carregam `Rect` (`dart:ui`), proibido no `domain`.
library;

import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:meta/meta.dart';

/// Evento do leitor: página trocada, interação, toque em marcação, nota ou
/// link.
@immutable
sealed class ReaderEvent {
  const ReaderEvent();
}

/// A página (ou vista) na tela mudou.
final class PageChanged extends ReaderEvent {
  /// Cria o evento.
  const PageChanged({
    required this.origin,
    required this.page,
    required this.position,
  });

  /// De onde veio a troca.
  final PageChangeOrigin origin;

  /// Número da página para exibir (base 1; provisório até o layout
  /// completo — ver [ReaderState.pageIsEstimate]).
  final int page;

  /// O início da página (ou vista) nova, com `href`.
  final DocumentPosition position;

  @override
  bool operator ==(Object other) =>
      other is PageChanged &&
      other.origin == origin &&
      other.page == page &&
      other.position == position;

  @override
  int get hashCode => Object.hash(origin, page, position);

  @override
  String toString() => 'PageChanged(${origin.name}, $page, $position)';
}

/// Interação do usuário (toque, arraste, rolagem, acessibilidade, seleção):
/// o app a usa para marcar atividade da sessão.
final class ReaderInteraction extends ReaderEvent {
  /// Cria o evento.
  const ReaderInteraction({required this.kind});

  /// O tipo da interação.
  final InteractionKind kind;

  @override
  bool operator ==(Object other) =>
      other is ReaderInteraction && other.kind == kind;

  @override
  int get hashCode => kind.hashCode;

  @override
  String toString() => 'ReaderInteraction(${kind.name})';
}

/// Toque numa ou mais marcações (as que se sobrepõem no ponto tocado).
final class HighlightTapped extends ReaderEvent {
  /// Cria o evento.
  HighlightTapped({required List<String> ids, required this.anchorRect})
    : ids = List.unmodifiable(ids);

  /// Ids das marcações tocadas, não modificável, na ordem inversa de
  /// `controller.highlights` (a marcação mais recente primeiro).
  final List<String> ids;

  /// Retângulo (coordenadas do leitor) onde ancorar um menu.
  final Rect anchorRect;

  @override
  bool operator ==(Object other) =>
      other is HighlightTapped &&
      listEquals(other.ids, ids) &&
      other.anchorRect == anchorRect;

  @override
  int get hashCode => Object.hash(Object.hashAll(ids), anchorRect);

  @override
  String toString() => 'HighlightTapped($ids, $anchorRect)';
}

/// Toque numa chamada de nota.
final class NoteTapped extends ReaderEvent {
  /// Cria o evento. [fromNote] é `true` quando o toque veio de dentro de uma
  /// nota já aberta.
  const NoteTapped({required this.note, this.fromNote = false});

  /// A nota tocada.
  final ReaderNote note;

  /// Se o toque veio de dentro de uma nota.
  final bool fromNote;

  @override
  bool operator ==(Object other) =>
      other is NoteTapped && other.note == note && other.fromNote == fromNote;

  @override
  int get hashCode => Object.hash(note, fromNote);

  @override
  String toString() => 'NoteTapped($note, fromNote: $fromNote)';
}

/// Toque num link interno que não é nota.
final class InternalLinkTapped extends ReaderEvent {
  /// Cria o evento.
  const InternalLinkTapped({required this.target, this.fromNote = false});

  /// O destino no livro.
  final DocumentPosition target;

  /// Se o toque veio de dentro de uma nota.
  final bool fromNote;

  @override
  bool operator ==(Object other) =>
      other is InternalLinkTapped &&
      other.target == target &&
      other.fromNote == fromNote;

  @override
  int get hashCode => Object.hash(target, fromNote);

  @override
  String toString() => 'InternalLinkTapped($target, fromNote: $fromNote)';
}

/// Toque num link externo (o app decide se abre).
final class ExternalLinkTapped extends ReaderEvent {
  /// Cria o evento.
  const ExternalLinkTapped({required this.uri, this.fromNote = false});

  /// O endereço.
  final Uri uri;

  /// Se o toque veio de dentro de uma nota.
  final bool fromNote;

  @override
  bool operator ==(Object other) =>
      other is ExternalLinkTapped &&
      other.uri == uri &&
      other.fromNote == fromNote;

  @override
  int get hashCode => Object.hash(uri, fromNote);

  @override
  String toString() => 'ExternalLinkTapped($uri, fromNote: $fromNote)';
}
