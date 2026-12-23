import 'dart:typed_data';

import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:meta/meta.dart';

/// Os elementos de um documento que são ou contêm um link (`<a href>`).
///
/// Montar custa, no total, um passo por link e um por elemento marcado;
/// cada consulta é uma leitura. Sem link no documento, nada é alocado.
final class LinkedElements {
  /// Marca cada link de [tree] e os ancestrais dele.
  LinkedElements(DocumentTree tree) {
    for (final a in tree.elementsNamed(Namespaces.xhtml, 'a')) {
      if (tree.attribute(a, Namespaces.none, 'href') == null) continue;
      final marks = _marks ??= Uint8List(tree.nodeCount);
      debugSteps++;
      // Acima de um já marcado, todos estão.
      for (var n = a; n >= 0 && marks[n] == 0; n = tree.parentOf(n)) {
        debugSteps++;
        marks[n] = 1;
      }
    }
  }

  /// 1 em cada nó que é ou contém um link; `null` sem link nenhum.
  Uint8List? _marks;

  /// Passos dados na árvore ao marcar.
  @visibleForTesting
  int debugSteps = 0;

  /// O documento não tem link nenhum.
  bool get isEmpty => _marks == null;

  /// [element] é um link ou tem um dentro, em qualquer profundidade.
  bool contains(int element) => _marks != null && _marks![element] != 0;
}
