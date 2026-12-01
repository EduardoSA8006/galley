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
          'A posição salva não casa com o livro ($detalhe); '
          'voltando ao início do capítulo mais próximo.',
    ),
  );

  if (spineHrefs.isEmpty) {
    const origem = DocumentPosition(0, 0, 0);
    final exact = saved == origem;
    if (!exact) mismatch('o livro não tem capítulos');
    return (position: origem, exact: exact);
  }

  final href = saved.href;
  if (href != null) {
    final found = spineHrefs.indexOf(href);
    if (found >= 0) {
      return (
        position: DocumentPosition(found, saved.node, saved.offset, href: href),
        exact: true,
      );
    }
    mismatch('item "$href" ausente');
  } else if (saved.spineIndex >= 0 && saved.spineIndex < spineHrefs.length) {
    return (
      position: saved.withHref(spineHrefs[saved.spineIndex]),
      exact: true,
    );
  } else {
    mismatch('índice ${saved.spineIndex} fora do spine');
  }

  final i = saved.spineIndex.clamp(0, spineHrefs.length - 1);
  return (
    position: DocumentPosition(i, 0, 0, href: spineHrefs[i]),
    exact: false,
  );
}
