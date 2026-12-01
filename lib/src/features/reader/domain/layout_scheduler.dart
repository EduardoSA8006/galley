/// Agendador do layout por quadro (spec §8.6, §8.14.4): leva o
/// `BookPaginator` até a página-alvo em fatias urgentes de ~4 ms e, com ela
/// pronta, o resto do livro em fatias ociosas.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

/// Agenda o trabalho do paginador de um livro aberto.
///
/// **Fatia urgente** (uma por quadro, pelo [FrameDriver]): primeiro
/// `preparePage` das páginas pedidas ([focus] `wantPages`, mais a página
/// do alvo) que ainda não estão prontas; depois os trabalhos urgentes
/// registrados ([addUrgentWork]: os parágrafos de pintura da vista atual);
/// depois `step(target)` com o resto do orçamento. Cada página pedida que
/// chega é presa (`retain`) até sair dos pedidos — é o contrato do
/// agendador descrito em `BookPaginator.step`.
///
/// **Fatia ociosa** (com o alvo pronto): os trabalhos ociosos registrados
/// ([addIdleWork]: a calibração da estimativa) e `step(target)` com o
/// resto, até o livro estar completo.
///
/// Interação mais rápida que o layout: vale o último [focus]. Uma fatia em
/// andamento quando chega outro foco termina sem prender o que pediu (a
/// página velha fica solta no paginador e sai no próximo foco dele); a
/// fatia seguinte já trabalha no pedido novo.
///
/// Amarração com o paginador (Task 17): o paginador precisa do [priorityOf]
/// deste agendador, e este precisa do paginador. O dono declara
/// `late final LayoutScheduler scheduler`, monta o paginador com
/// `priorityOf: (s) => scheduler.priorityOf(s)` e atribui `scheduler` logo
/// depois, antes de qualquer [focus] (o fechamento só é lido quando o
/// primeiro capítulo é pedido).
///
/// Épocas de estilo: o agendador não libera nenhuma. Quem guarda as
/// paletas por época (o controller) confere `paginator.liveEpochs`, as
/// páginas que ele mesmo segura e [heldPages] antes de liberar uma época
/// antiga no worker — nunca a vigente do provedor (`liveEpochs` pode vir
/// vazio logo depois de um `recolor`).
final class LayoutScheduler {
  /// Agendador de [paginator] pelas fatias de [driver]; [source] recebe o
  /// `focus` dos capítulos. Cada fatia usa até `min(orçamento do driver,
  /// budgetMicros)` µs, medidos por [clock] (sem ele, um cronômetro real;
  /// nos testes, o mesmo relógio do paginador).
  LayoutScheduler({
    required this._paginator,
    required this._driver,
    required this._source,
    int budgetMicros = kFrameBudgetMicros,
    LayoutClock? clock,
  }) : _budget = math.max(1, budgetMicros),
       _clock = clock ?? StopwatchClock();

  final BookPaginator _paginator;
  final FrameDriver _driver;
  final ChapterSource _source;
  final int _budget;
  final LayoutClock _clock;

  DocumentPosition? _target;

  /// As páginas pedidas no [focus], por (capítulo, página local) — a
  /// identidade estável (§8.14.3): o número global muda quando um capítulo
  /// anterior termina.
  List<_PageKey> _want = const [];

  /// Páginas pedidas além do índice no [focus] (números globais),
  /// convertidas quando o índice chega nelas.
  List<int> _wantAhead = const [];

  /// Conta os [focus]: uma fatia de um foco anterior não prende páginas.
  int _generation = 0;

  /// O último `step` deste foco disse `targetReady` ou `complete`.
  bool _stepReady = false;

  /// Páginas pedidas prontas e presas: (capítulo, local) → conteúdo.
  final Map<_PageKey, PageContent> _held = {};

  /// Dono de cada página presa (o paginador prende por identidade).
  final Map<_PageKey, Object> _owners = {};

  final List<FrameWork> _urgentWork = [];
  final List<FrameWork> _idleWork = [];
  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );
  bool _disposed = false;

  /// Emite quando há índice novo (páginas a mais), página pedida pronta ou
  /// alvo pronto.
  Stream<void> get changes => _changes.stream;

  /// O alvo do último [focus] (`null` antes do primeiro).
  DocumentPosition? get target => _target;

  /// As páginas pedidas prontas, presas por este agendador.
  Iterable<PageContent> get heldPages => _held.values;

  /// As páginas em volta do alvo, a página dele e as pedidas estão
  /// prontas.
  bool get targetReady {
    if (_target == null || !_stepReady) return false;
    return _missing().isEmpty;
  }

  /// A página [n] para pintar: a presa por este agendador, ou a guardada no
  /// paginador; `null` enquanto não está pronta.
  PageContent? readyPage(int n) {
    final key = _keyOf(n);
    if (key == null) return null;
    return _held[key] ?? _paginator.pageIfReady(n);
  }

  /// Mira em [target] e pede as páginas [wantPages] (números globais: a
  /// vista atual e o que mais o widget for pintar). Solta as páginas
  /// presas que não estão mais pedidas, avisa o worker
  /// (`source.focus({capítulo do alvo, seguinte, capítulos pedidos})`) e
  /// pede fatias urgentes; a fatia seguinte já prioriza o pedido novo.
  void focus(DocumentPosition target, {List<int> wantPages = const []}) {
    if (_disposed) return;
    _generation++;
    _target = target;
    final length = _paginator.index.length;
    _want = List.unmodifiable([
      for (final n in wantPages)
        if (n >= 0 && n < length) _keyOf(n)!,
    ]);
    _wantAhead = List.unmodifiable([
      for (final n in wantPages)
        if (n >= length) n,
    ]);
    _stepReady = false;
    final keep = _wanted().toSet();
    for (final k in [..._held.keys]) {
      if (!keep.contains(k)) _release(k);
    }
    final count = _paginator.chapterCount;
    if (count > 0) {
      final c = target.spineIndex.clamp(0, count - 1);
      _source.focus({c, if (c + 1 < count) c + 1, ..._wantSpines()});
    }
    _driver.urgent(_urgentSlice);
  }

  /// Solta todas as páginas presas e volta a esperar o alvo: chamar logo
  /// depois de um `reconfigure` (os números de página mudaram; a página que
  /// a tela mostra deve estar presa pelo próprio widget) e antes do novo
  /// [focus].
  void invalidatePages() {
    for (final k in [..._held.keys]) {
      _release(k);
    }
    _stepReady = false;
    _generation++;
    if (!_disposed && _target != null) _driver.urgent(_urgentSlice);
  }

  /// Registra [work] para rodar nas fatias urgentes, antes do `step`, até
  /// ela completar com `false`.
  void addUrgentWork(FrameWork work) {
    if (_disposed) return;
    _urgentWork.add(work);
    _driver.urgent(_urgentSlice);
  }

  /// Registra [work] para rodar nas fatias ociosas, antes do `step`, até
  /// ela completar com `false`.
  void addIdleWork(FrameWork work) {
    if (_disposed) return;
    _idleWork.add(work);
    _driver.idle(_idleSlice);
  }

  /// Prioridade do pedido do capítulo [spine] ao worker: o do alvo e os
  /// das páginas pedidas, `target`; o seguinte ao do alvo, `prefetch`; os
  /// outros (e todos antes do primeiro [focus]), `background`.
  ChapterPriority priorityOf(int spine) {
    final t = _target;
    final count = _paginator.chapterCount;
    if (t == null || count <= 0) return ChapterPriority.background;
    final c = t.spineIndex.clamp(0, count - 1);
    if (spine == c || _wantSpines().contains(spine)) {
      return ChapterPriority.target;
    }
    if (spine == c + 1) return ChapterPriority.prefetch;
    return ChapterPriority.background;
  }

  /// Para de agendar e solta as páginas presas. Idempotente.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _driver.cancel();
    for (final k in [..._held.keys]) {
      _release(k);
    }
    _urgentWork.clear();
    _idleWork.clear();
    unawaited(_changes.close());
  }

  // ------------------------------------------------------------- fatias

  Future<bool> _urgentSlice(int budgetMicros) async {
    if (_disposed) return false;
    final budget = math.min(budgetMicros, _budget);
    final start = _clock.elapsedMicros;
    int remaining() => budget - (_clock.elapsedMicros - start);
    final generation = _generation;

    // 1. Páginas pedidas.
    for (final key in _missing()) {
      if (remaining() < _minWork(budget)) break;
      // O número global de agora (muda quando um capítulo anterior acaba).
      final n = _paginator.index.firstPageOfChapter(key.$1) + key.$2;
      final page = await _paginator.preparePage(n, budgetMicros: remaining());
      if (_disposed) return false;
      if (generation != _generation) return true;
      if (page != null) _hold(key, page);
    }

    // 2. Trabalho urgente registrado.
    await _runWork(_urgentWork, remaining, budget);
    if (_disposed) return false;

    // 3. Passo em direção ao alvo.
    final target = _target;
    if (target != null && !_stepReady && remaining() >= _minWork(budget)) {
      final before = _paginator.index.length;
      final step = await _paginator.step(
        target: target,
        budgetMicros: remaining(),
      );
      if (_disposed) return false;
      if (generation == _generation) {
        _stepReady = step != LayoutStep.progressed;
        if (_stepReady) _emit();
      }
      if (_paginator.index.length != before) _emit();
    }

    if (_needsUrgent()) return true;
    if (_needsIdle()) _driver.idle(_idleSlice);
    return false;
  }

  Future<bool> _idleSlice(int budgetMicros) async {
    if (_disposed) return false;
    final budget = math.min(budgetMicros, _budget);
    final start = _clock.elapsedMicros;
    int remaining() => budget - (_clock.elapsedMicros - start);

    await _runWork(_idleWork, remaining, budget);
    if (_disposed) return false;

    final target = _target;
    if (target != null &&
        !_paginator.complete &&
        remaining() >= _minWork(budget)) {
      final before = _paginator.index.length;
      await _paginator.step(target: target, budgetMicros: remaining());
      if (_disposed) return false;
      if (_paginator.index.length != before) _emit();
    }

    // O índice cresceu até uma página pedida, ou chegou outro foco.
    if (_needsUrgent()) {
      _driver.urgent(_urgentSlice);
      return _needsIdle();
    }
    return _needsIdle();
  }

  /// Roda cada trabalho de [list] uma vez (enquanto houver orçamento);
  /// os que completam com `false` saem.
  Future<void> _runWork(
    List<FrameWork> list,
    int Function() remaining,
    int budget,
  ) async {
    for (final work in [...list]) {
      final left = remaining();
      if (left <= 0) break;
      final bool more;
      try {
        more = await work(left);
      } on Object {
        // Um trabalho que lança (não deveria) não para o agendador.
        list.remove(work);
        continue;
      }
      if (_disposed) return;
      if (!more) list.remove(work);
    }
  }

  /// Menor resto do orçamento que vale um `preparePage` ou `step`: abaixo
  /// disso, a unidade mínima do paginador estouraria a fatia.
  static int _minWork(int budget) =>
      math.max(1, (budget * (1 - kBudgetSafetyFraction)).floor());

  bool _needsUrgent() =>
      !_disposed && _target != null && (_urgentWork.isNotEmpty || !targetReady);

  bool _needsIdle() =>
      !_disposed &&
      (_idleWork.isNotEmpty || (_target != null && !_paginator.complete));

  // ------------------------------------------------------------- páginas

  /// (capítulo, página local) da página global [n], ou `null` fora do
  /// índice.
  _PageKey? _keyOf(int n) {
    final index = _paginator.index;
    if (n < 0 || n >= index.length) return null;
    final spine = index.spineOf(n);
    return (spine, n - index.firstPageOfChapter(spine));
  }

  /// As páginas que este foco pede: a do alvo (quando já se sabe), as de
  /// [focus] e as pedidas além do índice que ele já alcançou, sem repetir.
  List<_PageKey> _wanted() {
    final out = <_PageKey>[];
    final t = _target;
    if (t != null) {
      final p = _paginator.pageOf(t);
      final key = p == null ? null : _keyOf(p);
      if (key != null) out.add(key);
    }
    for (final k in _want) {
      if (!out.contains(k)) out.add(k);
    }
    for (final n in _wantAhead) {
      final k = _keyOf(n);
      if (k != null && !out.contains(k)) out.add(k);
    }
    return out;
  }

  /// As páginas pedidas que estão no índice e ainda não estão presas.
  List<_PageKey> _missing() {
    final index = _paginator.index;
    return [
      for (final k in _wanted())
        if (k.$2 < index.pageCountOf(k.$1) && !_held.containsKey(k)) k,
    ];
  }

  Set<int> _wantSpines() => {for (final k in _want) k.$1};

  void _hold(_PageKey key, PageContent page) {
    _held[key] = page;
    _paginator.retain(_owners.putIfAbsent(key, Object.new), page);
    _emit();
  }

  void _release(_PageKey key) {
    _held.remove(key);
    final owner = _owners.remove(key);
    if (owner != null) _paginator.retain(owner, null);
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }
}

/// Identidade de uma página: (item do spine, página local no capítulo).
typedef _PageKey = (int, int);
