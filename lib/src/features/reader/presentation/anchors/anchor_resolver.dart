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

/// Os capítulos da etapa [stage] (0 = A, 1 = B) de uma âncora com dica
/// [hint] num livro de [count] capítulos; sem dica, nenhum (só a etapa C,
/// com o livro todo: `_stageC`). Na C, a âncora com dica pede os capítulos
/// que não são `_near` da dica.
List<int> _chaptersOf(int stage, int? hint, int count) {
  if (hint == null) return const [];
  if (stage == 0) return [hint];
  return [
    for (
      var i = hint - kAnchorNeighborRadius;
      i <= hint + kAnchorNeighborRadius;
      i++
    )
      if (i != hint && i >= 0 && i < count) i,
  ];
}

/// `true` se [spine] está a até [kAnchorNeighborRadius] capítulos de
/// [hint] (as etapas A e B); `false` sem dica.
bool _near(int? hint, int spine) =>
    hint != null && (spine - hint).abs() <= kAnchorNeighborRadius;

/// Os pedidos da etapa C para [pending] num livro de [count] capítulos:
/// os capítulos pedidos por alguma pendente (sem dica, o livro todo; com
/// dica, os que não são `_near` dela), em ordem, todos com **a mesma**
/// lista de consultas (uma por pendente, na ordem dela, sem posições
/// salvas), montada uma vez. Assim o trecho síncrono cresce
/// com âncoras + capítulos, não com âncoras × capítulos, e o supervisor
/// copia a lista uma vez só.
///
/// Um capítulo perto da dica de uma pendente (já pedido em A ou B) recebe
/// também a consulta dela; o resultado dali é descartado na chegada, e a
/// resolução é a mesma de pedir só os capítulos de cada uma. O custo no
/// worker é desprezível: o casamento varre o capítulo uma vez para todas
/// as citações.
Map<int, List<QuoteQuery>> _stageC(List<_Pending> pending, int count) {
  final queries = List<QuoteQuery>.unmodifiable([
    for (final p in pending)
      QuoteQuery(p.anchor.quote, progression: p.anchor.progression),
  ]);
  var anyHintless = false;
  var minHint = count;
  var maxHint = -1;
  for (final p in pending) {
    final hint = p.hint;
    if (hint == null) {
      anyHintless = true;
    } else {
      if (hint < minHint) minHint = hint;
      if (hint > maxHint) maxHint = hint;
    }
  }
  return {
    for (var s = 0; s < count; s++)
      // Alguma pendente pede `s`: sem dica, ou com dica longe de `s`.
      if (anyHintless ||
          s - minHint > kAnchorNeighborRadius ||
          maxHint - s > kAnchorNeighborRadius)
        s: queries,
  };
}

/// Os capítulos que não puderam ser lidos em cada etapa, e a lista deles
/// para cada âncora (`AnchorResolution.skippedChapters`).
///
/// Os pedidos feitos para uma âncora dependem só da dica dela (a dica na A,
/// os vizinhos na B, os que não são `_near` na C), e a lista também: ela é
/// montada uma vez por dica e etapa, e as âncoras a dividem. Na C, quase
/// sempre é a mesma para todas as dicas ([_common]); só uma dica com um
/// capítulo perto dela que falhou numa etapa e não na outra tem a sua.
/// Assim o custo cresce com âncoras + capítulos, não com âncoras × capítulos
/// falhos.
final class _Skipped {
  /// Falhas por etapa (0 = A, 1 = B, 2 = C).
  final List<Set<int>> _failed = [{}, {}, {}];

  /// As listas já montadas na etapa [_stage], por dica.
  final Map<int?, List<int>> _byHint = {};
  int _stage = 0;

  /// Todas as falhas da etapa C, em ordem.
  List<int>? _common;

  void add(int stage, int spine) => _failed[stage].add(spine);

  /// A lista de uma âncora com dica [hint] que sai na etapa [stage], depois
  /// do último resultado dela: em ordem crescente e imutável.
  List<int> of(int? hint, int stage) {
    if (_failed.every((s) => s.isEmpty)) return const [];
    if (stage != _stage) {
      _stage = stage;
      _byHint.clear();
    }
    return _byHint[hint] ??= _build(hint, stage);
  }

  List<int> _build(int? hint, int stage) {
    // Até a B: a dica e os vizinhos, cada um na etapa em que foi pedido.
    final near = [
      if (hint != null)
        for (
          var s = hint - kAnchorNeighborRadius;
          s <= hint + kAnchorNeighborRadius;
          s++
        )
          if (s == hint
              ? _failed[0].contains(s)
              : stage > 0 && _failed[1].contains(s))
            s,
    ];
    final rest = _failed[2];
    if (stage < 2 || rest.isEmpty) {
      return near.isEmpty ? const [] : List.unmodifiable(near);
    }
    final common = _common ??= List.unmodifiable(rest.toList()..sort());
    if (hint == null) return common;
    // Na C, um capítulo perto da dica foi pedido por outra âncora: vale o
    // que aconteceu na A ou na B.
    final before = near.toSet();
    var same = true;
    for (
      var s = hint - kAnchorNeighborRadius;
      s <= hint + kAnchorNeighborRadius;
      s++
    ) {
      if (rest.contains(s) != before.contains(s)) same = false;
    }
    if (same) return common;
    return List.unmodifiable(
      [
        ...near,
        for (final s in common)
          if (!_near(hint, s)) s,
      ]..sort(),
    );
  }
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
/// ([pickResolution], feito aos poucos pelo [ResolutionPicker]), ou
/// `notFound` depois da C. As posições saem com o `href` do item, e cada
/// resultado com os capítulos pedidos para a âncora que não puderam ser
/// lidos ([_Skipped]). O fluxo começa na assinatura e fecha depois da última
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
  final skipped = _Skipped();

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

  /// O resultado [r] como sai: posições com `href` e os capítulos pulados.
  AnchorResolution complete(AnchorResolution r, List<int> skippedChapters) {
    final start = r.start;
    final end = r.end;
    return AnchorResolution(
      anchor: r.anchor,
      status: r.status,
      start: start?.withHref(hrefs[start.spineIndex]),
      end: end?.withHref(hrefs[end.spineIndex]),
      skippedChapters: skippedChapters,
    );
  }

  void runStage(int stage) {
    if (finished) return;
    if (stage > 2) {
      // Depois da C: o que sobrou não foi achado.
      for (final p in pending) {
        out.add(
          AnchorResolution(
            anchor: p.anchor,
            status: AnchorStatus.notFound,
            skippedChapters: skipped.of(p.hint, 2),
          ),
        );
      }
      pending = const [];
      finish();
      return;
    }
    // Capítulo → as consultas pedidas nele e, para cada uma, a âncora
    // (índice em `pending`); `null` na etapa C (ver `_stageC`).
    final Map<int, List<QuoteQuery>> bySpine;
    Map<int, List<int>>? asked;
    if (stage == 2) {
      bySpine = _stageC(pending, count);
    } else {
      bySpine = {};
      asked = {};
      for (final (i, p) in pending.indexed) {
        for (final spine in _chaptersOf(stage, p.hint, count)) {
          final a = p.anchor;
          // A conferência `exact` só no capítulo do início salvo, na
          // etapa A.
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
    }
    if (bySpine.isEmpty) {
      runStage(stage + 1);
      return;
    }
    // A escolha de cada pendente feita a cada resultado, em ordem de
    // spine (a chegada não decide o desempate): o `onDone` não cresce com
    // âncoras × capítulos.
    final picks = List<ResolutionPicker?>.filled(pending.length, null);
    void add(int i, int spine, QuoteMatch m) {
      final p = pending[i];
      (picks[i] ??= ResolutionPicker(
        p.anchor,
        hintSpine: p.hint,
      )).add(spine, m, order: spine);
    }

    current = source
        .matchQuotes(bySpine)
        .listen(
          (result) {
            final spine = result.spine;
            final byQuery = asked;
            if (result.failed) skipped.add(stage, spine);
            if (byQuery == null) {
              // Etapa C: a lista é a de todas as pendentes, e o capítulo
              // perto da dica (já visto em A ou B) não conta.
              for (final (k, m) in result.matches.indexed) {
                if (m != null && !_near(pending[k].hint, spine)) {
                  add(k, spine, m);
                }
              }
              return;
            }
            // Etapas A e B: um resultado de capítulo não pedido viola o
            // protocolo da fonte; o fluxo sai com o erro e fecha.
            final who = byQuery[spine];
            if (who == null) {
              finish(StateError('resultado do capítulo $spine, não pedido'));
              return;
            }
            for (final (k, m) in result.matches.indexed) {
              if (m != null) add(who[k], spine, m);
            }
          },
          onError: (Object e) => finish(e),
          onDone: () {
            if (finished) return;
            current = null;
            final next = <_Pending>[];
            for (final (i, p) in pending.indexed) {
              final pick = picks[i];
              if (pick == null) {
                next.add(p);
              } else {
                out.add(complete(pick.resolution, skipped.of(p.hint, stage)));
              }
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
