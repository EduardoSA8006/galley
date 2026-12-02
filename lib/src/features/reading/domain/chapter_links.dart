import 'dart:math' as math;
import 'dart:typed_data';

import '../../../core/diagnostics/diagnostic.dart';
import '../../../core/diagnostics/diagnostic_codes.dart';
import '../../../core/diagnostics/diagnostic_sink.dart';
import '../../../core/path/epub_path.dart';
import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../../layout/domain/node_location.dart';
import 'notes.dart';

/// Para onde um link leva.
enum LinkKind {
  /// Para um item do livro (o próprio documento ou outro arquivo).
  internal,

  /// Para fora do livro (`http:`, `mailto:`, …).
  external,
}

/// Um `<a href>` do capítulo.
final class LinkEntry {
  /// Cria a entrada.
  const LinkEntry({
    required this.element,
    required this.subtreeEnd,
    required this.kind,
    this.targetPath,
    this.targetId,
    this.external,
    this.semanticRef = false,
  });

  /// O elemento `<a>` (nó em pré-ordem).
  final int element;

  /// O primeiro nó depois da subárvore do link: o intervalo do link é
  /// `[(element, 0), (subtreeEnd, 0))`.
  final int subtreeEnd;

  /// Interno ou externo.
  final LinkKind kind;

  /// Caminho normalizado do item no zip (só [LinkKind.internal]).
  final String? targetPath;

  /// O `id` do alvo (fragmento sem `#`), ou `null` para o item inteiro.
  final String? targetId;

  /// O endereço (só [LinkKind.external]).
  final Uri? external;

  /// A chamada tem `noteref`/`doc-noteref` ([isSemanticNoteRef]).
  final bool semanticRef;
}

/// A tabela de links de um capítulo e as notas que saem do fluxo.
final class ChapterLinks {
  /// Cria a tabela; [entries] em ordem crescente de [LinkEntry.element] e
  /// [hiddenNotes] crescente.
  ChapterLinks(List<LinkEntry> entries, this.hiddenNotes)
    : entries = List.unmodifiable(entries),
      _maxEnd = _prefixMaxEnd(entries);

  /// Os links, em ordem de [LinkEntry.element].
  final List<LinkEntry> entries;

  /// Elementos de nota de rodapé semântica referidos por chamada no mesmo
  /// documento, que saem do fluxo (crescentes).
  final Int32List hiddenNotes;

  /// Por entrada: o maior `subtreeEnd` até ela (para parar a busca cedo).
  final Int32List _maxEnd;

  static Int32List _prefixMaxEnd(List<LinkEntry> entries) {
    final out = Int32List(entries.length);
    var max = 0;
    for (var i = 0; i < entries.length; i++) {
      max = math.max(max, entries[i].subtreeEnd);
      out[i] = max;
    }
    return out;
  }

  /// O link (o mais interno) cujo intervalo contém o nó [node], ou `null`.
  LinkEntry? linkAt(int node) {
    // Última entrada com element <= node.
    var lo = 0;
    var hi = entries.length - 1;
    var i = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].element <= node) {
        i = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    for (; i >= 0 && _maxEnd[i] > node; i--) {
      if (entries[i].subtreeEnd > node) return entries[i];
    }
    return null;
  }
}

final RegExp _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:');
final RegExp _nonWhitespace = RegExp(r'\S');

/// Passagem de links sobre a árvore crua do capítulo [path], antes da
/// cascata.
///
/// Para cada `<a href>`: resolve o `href` relativo ao item (`#id` aponta
/// para o próprio [path]) ou o lê como `Uri` externa. Valida só os `id`s
/// do próprio documento: inexistente → `reading.linkTargetMissing` (uma vez
/// por alvo), ou `reading.noteUnresolved` se a chamada é semântica.
///
/// Esconde ([ChapterLinks.hiddenNotes]) o ancestral com marca de nota de
/// rodapé ([semanticNoteAncestor]) de cada alvo de chamada do mesmo
/// documento, se a chamada não está dentro da própria nota, a extração
/// ([extractNote]) não é vazia e as extrações das chamadas cobrem todo o
/// texto dele (senão ele fica no fluxo). Extração vazia de chamada
/// semântica, ou de alvo com marca de nota de rodapé, →
/// `reading.noteUnresolved`.
ChapterLinks linkPass(
  DocumentTree tree, {
  required String path,
  DiagnosticSink? sink,
}) {
  final entries = <LinkEntry>[];
  final reported = <String>{};
  final covered = <int, List<int>>{};

  void report(String code, String key, int node, String message) {
    if (sink == null || !reported.add('$code\u0000$key')) return;
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: code,
        message: message,
        location: nodeLocation(path, node),
      ),
    );
  }

  for (final a in tree.elementsNamed(Namespaces.xhtml, 'a')) {
    final raw = tree.attribute(a, Namespaces.none, 'href');
    if (raw == null) continue;
    final href = raw.trim();
    final end = subtreeEnd(tree, a);
    final semanticRef = isSemanticNoteRef(tree, a);

    if (_scheme.hasMatch(href)) {
      final uri = Uri.tryParse(href);
      if (uri == null) continue;
      entries.add(
        LinkEntry(
          element: a,
          subtreeEnd: end,
          kind: LinkKind.external,
          external: uri,
          semanticRef: semanticRef,
        ),
      );
      continue;
    }

    final resolved = resolveHref(path, href);
    if (resolved == null) {
      report(
        DiagnosticCodes.readingLinkTargetMissing,
        href,
        a,
        'link para fora do livro ($href)',
      );
      continue;
    }
    final id = resolved.fragment == null || resolved.fragment!.isEmpty
        ? null
        : resolved.fragment;
    entries.add(
      LinkEntry(
        element: a,
        subtreeEnd: end,
        kind: LinkKind.internal,
        targetPath: resolved.path,
        targetId: id,
        semanticRef: semanticRef,
      ),
    );
    if (resolved.path != path || id == null) continue;

    final target = tree.elementById(id);
    if (target == null) {
      if (semanticRef) {
        report(
          DiagnosticCodes.readingNoteUnresolved,
          id,
          a,
          'chamada de nota para id inexistente (#$id)',
        );
      } else {
        report(
          DiagnosticCodes.readingLinkTargetMissing,
          id,
          a,
          'link para id inexistente (#$id)',
        );
      }
      continue;
    }

    final note = semanticNoteAncestor(tree, target, footnoteOnly: true);
    if (!semanticRef && note < 0) continue;
    if (note >= 0 && a >= note && a < subtreeEnd(tree, note)) continue;
    final extraction = extractNote(
      tree,
      target,
      callId: callIdOf(tree, a),
      callLabel: textContentOf(tree, a),
    );
    if (extraction == null) {
      report(
        DiagnosticCodes.readingNoteUnresolved,
        id,
        a,
        'nota sem conteúdo legível (#$id)',
      );
      continue;
    }
    if (note >= 0) (covered[note] ??= []).addAll(extraction.blocks);
  }

  final hidden = [
    for (final MapEntry(key: note, value: blocks) in covered.entries)
      if (_coversText(tree, note, blocks)) note,
  ]..sort();
  return ChapterLinks(entries, Int32List.fromList(hidden));
}

/// `true` se todo texto não-branco de [note] está na subárvore de algum
/// dos [blocks] (o que as extrações mostram).
bool _coversText(DocumentTree tree, int note, List<int> blocks) {
  final ranges = [for (final b in blocks) (b, subtreeEnd(tree, b))];
  final end = subtreeEnd(tree, note);
  for (var n = note + 1; n < end; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    if (!_nonWhitespace.hasMatch(tree.textOf(n))) continue;
    if (!ranges.any((r) => n > r.$1 && n < r.$2)) return false;
  }
  return true;
}
