/// Uma nota (de rodapé ou de fim) tocada no leitor (spec §8.2).
library;

import 'dart:ui' show Rect;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:meta/meta.dart';

/// Uma nota: a chamada no texto e o lugar onde está o conteúdo.
@immutable
final class ReaderNote {
  /// Cria a nota.
  const ReaderNote({
    required this.id,
    required this.referenceStart,
    required this.referenceEnd,
    required this.target,
    required this.anchorRect,
    required this.detection,
  });

  /// Identificador estável e opaco: serve para comparar e guardar, não para
  /// ser interpretado.
  final String id;

  /// Início da chamada no texto.
  final DocumentPosition referenceStart;

  /// Fim da chamada no texto.
  final DocumentPosition referenceEnd;

  /// Onde está o conteúdo da nota.
  final DocumentPosition target;

  /// Retângulo (coordenadas do leitor) da chamada, para ancorar um popup.
  final Rect anchorRect;

  /// Como a nota foi reconhecida.
  final NoteDetection detection;

  @override
  bool operator ==(Object other) =>
      other is ReaderNote &&
      other.id == id &&
      other.referenceStart == referenceStart &&
      other.referenceEnd == referenceEnd &&
      other.target == target &&
      other.anchorRect == anchorRect &&
      other.detection == detection;

  @override
  int get hashCode => Object.hash(
    id,
    referenceStart,
    referenceEnd,
    target,
    anchorRect,
    detection,
  );

  @override
  String toString() =>
      'ReaderNote($id, $referenceStart..$referenceEnd -> $target, '
      '${detection.name})';
}
