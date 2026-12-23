/// Resolução da posição de leitura salva contra o spine do livro aberto
/// (spec §8.9 e §8.14.9).
library;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';

/// Resolve [saved] contra [spineHrefs] (os hrefs do spine, em ordem).
///
/// - `href` achado: usa aquele índice, com o nó e o deslocamento salvos.
/// - `href` que não existe no livro, ou índice fora do intervalo: cai no
///   início `(i, 0, 0)` do capítulo mais próximo (índice limitado) e reporta
///   um `reader.positionMismatch` em [sink]; `exact` é `false`.
/// - Sem `href` e índice válido: mantém índice, nó e deslocamento.
/// - Nó ou deslocamento negativo (no item achado): o início `(i, 0, 0)`
///   dele, com `reader.positionMismatch`; `exact` é `false`.
/// - Spine vazio: `(0, 0, 0)`, com diagnóstico se [saved] não era isso.
///
/// A posição resultante leva o `href` do item escolhido. Se o nó existe no
/// capítulo não é verificado aqui (depende da árvore do documento).
({DocumentPosition position, bool exact}) resolveSavedPosition(
  DocumentPosition saved,
  List<String> spineHrefs, {
  DiagnosticSink? sink,
}) {
  void mismatch(String detalhe) => sink?.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.readerPositionMismatch,
      message:
          'The saved position does not match the book ($detalhe); '
          'going back to the start of the nearest chapter.',
    ),
  );

  if (spineHrefs.isEmpty) {
    const origem = DocumentPosition(0, 0, 0);
    final exact = saved == origem;
    if (!exact) mismatch('the book has no chapters');
    return (position: origem, exact: exact);
  }

  final href = saved.href;
  int? index;
  if (href != null) {
    final found = spineHrefs.indexOf(href);
    if (found >= 0) {
      index = found;
    } else {
      mismatch('missing item "$href"');
    }
  } else if (saved.spineIndex >= 0 && saved.spineIndex < spineHrefs.length) {
    index = saved.spineIndex;
  } else {
    mismatch('index ${saved.spineIndex} outside the spine');
  }
  if (index != null) {
    if (saved.node >= 0 && saved.offset >= 0) {
      return (
        position: DocumentPosition(
          index,
          saved.node,
          saved.offset,
          href: spineHrefs[index],
        ),
        exact: true,
      );
    }
    mismatch('node ${saved.node} or offset ${saved.offset} is negative');
    return (
      position: DocumentPosition(index, 0, 0, href: spineHrefs[index]),
      exact: false,
    );
  }

  final i = saved.spineIndex.clamp(0, spineHrefs.length - 1);
  return (
    position: DocumentPosition(i, 0, 0, href: spineHrefs[i]),
    exact: false,
  );
}

/// O capítulo de [p] em [spineHrefs] (os hrefs do spine, em ordem), ou
/// `null` se a posição não é do livro (#39). O `href` vale mais que o
/// índice, como em [resolveSavedPosition]; sem o capítulo mais próximo: um
/// `href` desconhecido não tem capítulo. Com o mesmo arquivo mais de uma
/// vez no spine, vale o índice da posição, se é um deles.
int? spineIndexOf(DocumentPosition p, List<String> spineHrefs) {
  final i = p.spineIndex;
  final inside = i >= 0 && i < spineHrefs.length;
  final href = p.href;
  if (href == null) return inside ? i : null;
  if (inside && spineHrefs[i] == href) return i;
  final found = spineHrefs.indexOf(href);
  return found < 0 ? null : found;
}
