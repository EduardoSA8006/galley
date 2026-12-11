/// A re-ancoragem por etapas (issue #18): as âncoras de texto viram
/// pedidos de citações por capítulo (`ChapterSource.matchQuotes`), do
/// capítulo da dica para os vizinhos e daí para o resto do livro. O
/// controller a usa (`GalleyController.resolveAnchors`).
library;

import 'dart:async';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';

/// Raio dos vizinhos da etapa B (D4).
const int kAnchorNeighborRadius = 2;

/// Uma âncora ainda sem resultado.
final class _Pending {
  _Pending(this.anchor, this.hint);

  final TextAnchor anchor;

  /// O capítulo da dica, ou `null` sem dica.
  final int? hint;
}

/// O capítulo da dica de [anchor]: o índice do `href` em [spineHrefs], se
/// achado; senão o `spineIndex`, se está no intervalo; senão `null`.
int? _hintOf(TextAnchor anchor, List<String> spineHrefs) {
  final href = anchor.href;
  if (href != null) {
    final i = spineHrefs.indexOf(href);
    if (i >= 0) return i;
  }
  final spine = anchor.spineIndex;
  if (spine != null && spine >= 0 && spine < spineHrefs.length) return spine;
  return null;
}

/// Os capítulos da etapa [stage] (0 = A, 1 = B, 2 = C) de uma âncora com
/// dica [hint] num livro de [count] capítulos. Sem dica, só a etapa C, com
/// o livro todo.
List<int> _chaptersOf(int stage, int? hint, int count) {
  if (hint == null) {
    return stage == 2 ? [for (var i = 0; i < count; i++) i] : const [];
  }
  bool near(int i) => (i - hint).abs() <= kAnchorNeighborRadius;
  return switch (stage) {
    0 => [hint],
    1 => [
      for (
        var i = hint - kAnchorNeighborRadius;
        i <= hint + kAnchorNeighborRadius;
        i++
      )
        if (i != hint && i >= 0 && i < count) i,
    ],
    _ => [
      for (var i = 0; i < count; i++)
        if (!near(i)) i,
    ],
  };
}

/// Re-ancora [anchors] no livro de [source] (um `href` por item do spine em
/// [spineHrefs]), por etapas:
///
/// - A: o capítulo da dica, com a conferência `exact` só se o início salvo
///   está nele;
/// - B: os vizinhos até [kAnchorNeighborRadius] capítulos da dica;
/// - C: o resto do livro (sem dica, só esta, com o livro todo).
///
/// Cada etapa é **um** `matchQuotes` com as âncoras ainda pendentes; uma
/// âncora sai ao fim da primeira etapa que lhe dá algum candidato
/// ([pickResolution]), ou `notFound` depois da C. As posições saem com o
/// `href` do item. O fluxo começa na assinatura e fecha depois da última
/// âncora.
///
/// [closed] completando (livro fechado) → erro [BookClosedException] e
/// fim; um erro do `matchQuotes` (o `dispose` da fonte, falha fatal do
/// worker) sai como erro e fecha. Cancelar a assinatura cancela o
/// `matchQuotes` em curso (os pedidos saem da fila).
Stream<AnchorResolution> resolveAnchorsWith({
  required ChapterSource source,
  required List<String> spineHrefs,
  required Iterable<TextAnchor> anchors,
  required Future<void> closed,
}) {
  // Copiadas na chamada, como as consultas do `matchQuotes`.
  final hrefs = List<String>.of(spineHrefs);
  final count = hrefs.length;
  var pending = [for (final a in anchors) _Pending(a, _hintOf(a, hrefs))];
  StreamSubscription<ChapterQuoteResult>? current;
  var finished = false;
  late final StreamController<AnchorResolution> out;
  final watch = _CloseWatch();

  void finish([Object? error]) {
    if (finished) return;
    finished = true;
    watch.onClosed = null;
    final sub = current;
    current = null;
    if (sub != null) unawaited(sub.cancel());
    if (error != null) out.addError(error);
    unawaited(out.close());
  }

  AnchorResolution withHrefs(AnchorResolution r) {
    final start = r.start;
    final end = r.end;
    if (start == null || end == null) return r;
    return AnchorResolution(
      anchor: r.anchor,
      status: r.status,
      start: start.withHref(hrefs[start.spineIndex]),
      end: end.withHref(hrefs[end.spineIndex]),
    );
  }

  void runStage(int stage) {
    if (finished) return;
    if (stage > 2) {
      // Depois da C: o que sobrou não foi achado.
      for (final p in pending) {
        out.add(
          AnchorResolution(anchor: p.anchor, status: AnchorStatus.notFound),
        );
      }
      pending = const [];
      finish();
      return;
    }
    // Capítulo → as âncoras pedidas nele, na ordem das consultas.
    final bySpine = <int, List<QuoteQuery>>{};
    final asked = <int, List<int>>{};
    for (final (i, p) in pending.indexed) {
      for (final spine in _chaptersOf(stage, p.hint, count)) {
        final a = p.anchor;
        // A conferência `exact` só no capítulo do início salvo, na etapa A.
        final check = stage == 0 && a.start?.spineIndex == spine;
        (bySpine[spine] ??= []).add(
          QuoteQuery(
            a.quote,
            start: check ? a.start : null,
            end: check ? a.end : null,
            progression: a.progression,
          ),
        );
        (asked[spine] ??= []).add(i);
      }
    }
    if (bySpine.isEmpty) {
      runStage(stage + 1);
      return;
    }
    final found = [for (final _ in pending) <(int, QuoteMatch)>[]];
    current = source
        .matchQuotes(bySpine)
        .listen(
          (result) {
            final who = asked[result.spine]!;
            for (final (k, m) in result.matches.indexed) {
              if (m != null) found[who[k]].add((result.spine, m));
            }
          },
          onError: (Object e) => finish(e),
          onDone: () {
            if (finished) return;
            current = null;
            final next = <_Pending>[];
            for (final (i, p) in pending.indexed) {
              final candidates = found[i];
              if (candidates.isEmpty) {
                next.add(p);
                continue;
              }
              // Em ordem de spine: a chegada não decide o desempate.
              candidates.sort((x, y) => x.$1.compareTo(y.$1));
              out.add(
                withHrefs(
                  pickResolution(p.anchor, candidates, hintSpine: p.hint),
                ),
              );
            }
            pending = next;
            if (pending.isEmpty) {
              finish();
            } else {
              runStage(stage + 1);
            }
          },
        );
  }

  out = StreamController<AnchorResolution>(
    onListen: () {
      watch.onClosed = () => finish(const BookClosedException());
      watch.listen(closed);
      if (pending.isEmpty) {
        finish();
      } else {
        runStage(0);
      }
    },
    onCancel: () {
      finished = true;
      watch.onClosed = null;
      final sub = current;
      current = null;
      return sub?.cancel();
    },
  );
  return out.stream;
}

/// O aviso de livro fechado de um fluxo. O `then` no futuro do livro só
/// solta a função quando o livro fecha; ela fica aqui, e o fluxo que acaba
/// antes a limpa, para não segurar as âncoras até o livro fechar.
final class _CloseWatch {
  void Function()? onClosed;

  void listen(Future<void> closed) => closed.then(_fire).ignore();

  void _fire(void _) {
    onClosed?.call();
  }
}
