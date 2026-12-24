/// Agendador do layout por quadro (spec §8.6, §8.14.4): leva o
/// `BookPaginator` até a página-alvo em fatias urgentes de ~4 ms e, com ela
/// pronta, o resto do livro em fatias ociosas.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/chapter_demand.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';
import 'package:meta/meta.dart';

/// Agenda o trabalho do paginador de um livro aberto.
///
/// **Fatia urgente** (uma por quadro, pelo [FrameDriver]), nesta ordem:
/// 1. `preparePage` das páginas visíveis ([focus] `wantPages`, mais a
///    página do alvo) que ainda não estão prontas;
/// 2. os trabalhos urgentes da vista ([addUrgentWork] sem `ahead`: os
///    parágrafos de pintura dela);
/// 3. só com o alvo por aprontar: `retarget(target)` do paginador (foco
///    da memória, alvo e liberação, sem layout); se a janela do alvo ainda
///    não está pronta, `step(target)` com o resto do orçamento;
/// 4. com o alvo pronto (ou o livro completo e as visíveis prontas), a
///    janela à frente do foco de agora: o resto do capítulo na tela, se o
///    leitor chega logo ao fim dele ([demandRest]); os capítulos pedidos com prazo
///    antes dela ([demandChapters] urgentes com `beforeWindow`), o
///    `preparePage` das páginas de [focus] `aheadPages`, em ordem de
///    prioridade, os trabalhos urgentes com `ahead` e os outros capítulos
///    pedidos urgentes;
/// 5. nada mais (adiantar o resto do livro é das fatias ociosas).
///
/// Cada página pedida (visível ou da janela) que chega é presa (`retain`)
/// até sair dos pedidos — é o contrato do agendador descrito em
/// `BookPaginator.step`.
///
/// **Fatia de fundo** (sem pedir quadro): os trabalhos de
/// [addBackgroundWork] e depois, alternando fatia a fatia, o resto do
/// capítulo na tela ([demandRest]) e os capítulos pedidos de fundo
/// ([demandChapters]).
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
    DiagnosticSink? sink,
  }) : _budget = math.max(1, budgetMicros),
       _clock = clock ?? StopwatchClock(),
       _sink = sink ?? const NullDiagnosticSink();

  final BookPaginator _paginator;
  final FrameDriver _driver;
  final ChapterSource _source;
  final int _budget;
  final LayoutClock _clock;

  /// Recebe `reader.layoutFailed` de um trabalho que lança.
  final DiagnosticSink _sink;

  DocumentPosition? _target;

  /// As páginas pedidas no [focus], por (capítulo, página local) — a
  /// identidade estável (§8.14.3): o número global muda quando um capítulo
  /// anterior termina.
  List<_PageKey> _want = const [];

  /// Páginas pedidas além do índice no [focus] (números globais),
  /// convertidas quando o índice chega nelas.
  List<int> _wantAhead = const [];

  /// A janela à frente ([focus] `aheadPages`), em ordem de prioridade,
  /// pela mesma identidade de [_want].
  List<_PageKey> _window = const [];

  /// Páginas da janela além do índice (números globais), como
  /// [_wantAhead].
  List<int> _windowAhead = const [];

  /// Conta os [focus] e os [invalidatePages]: uma fatia de um foco anterior
  /// não prende páginas.
  int _generation = 0;

  /// Conta só os [invalidatePages]: um "pronto" pedido antes de uma
  /// repaginação nunca vale depois dela, mesmo com o alvo na mesma página
  /// ([_stillAims]).
  int _invalidations = 0;

  /// O último `step` deste foco disse `targetReady` ou `complete`.
  bool _stepReady = false;

  /// Páginas pedidas prontas e presas: (capítulo, local) → conteúdo.
  final Map<_PageKey, PageContent> _held = {};

  /// Dono de cada página presa (o paginador prende por identidade).
  final Map<_PageKey, Object> _owners = {};

  final List<FrameWork> _urgentWork = [];
  final List<FrameWork> _aheadWork = [];
  final List<FrameWork> _backgroundWork = [];
  final List<FrameWork> _idleWork = [];

  /// Os capítulos pedidos pela vista ([demandChapters]), na ordem dela.
  List<ChapterDemand> _demands = const [];
  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );
  bool _disposed = false;

  /// Emite quando há índice novo (páginas a mais), página pedida pronta,
  /// alvo pronto ou livro completo (o último capítulo pode terminar num
  /// passo sem página nova).
  Stream<void> get changes => _changes.stream;

  /// O alvo do último [focus] (`null` antes do primeiro).
  DocumentPosition? get target => _target;

  /// As páginas pedidas prontas, presas por este agendador.
  Iterable<PageContent> get heldPages => _held.values;

  /// As páginas em volta do alvo, a página dele e as pedidas em
  /// `wantPages` estão prontas (a janela de `aheadPages` não conta).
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
  /// vista atual e o que mais o widget for pintar) e, com elas prontas, a
  /// janela [aheadPages] (em ordem de prioridade; presas e soltas como as
  /// pedidas). Solta as páginas presas que não estão mais pedidas, avisa o
  /// worker (`source.focus({capítulo do alvo, seguinte, capítulos
  /// pedidos})`) e pede fatias urgentes; a fatia seguinte já prioriza o
  /// pedido novo.
  void focus(
    DocumentPosition target, {
    List<int> wantPages = const [],
    List<int> aheadPages = const [],
  }) {
    if (_disposed) return;
    _generation++;
    // Foco na mesma página do alvo anterior não rearma o step já pronto (a
    // janela do paginador não muda; rearmá-lo pediria fatias urgentes para
    // adiantar o resto do livro, trabalho de ocioso). Vale também na
    // rolagem: o capítulo seguinte vem da demanda ([demandChapters]), não
    // do rearme.
    final previous = _target;
    final page = _paginator.pageOf(target);
    final samePage =
        previous != null && page != null && page == _paginator.pageOf(previous);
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
    _window = List.unmodifiable([
      for (final n in aheadPages)
        if (n >= 0 && n < length) _keyOf(n)!,
    ]);
    _windowAhead = List.unmodifiable([
      for (final n in aheadPages)
        if (n >= length) n,
    ]);
    if (!samePage) _stepReady = false;
    if (_paginator.publishesInParts) _keepChapters();
    final keep = {..._wanted(), ..._windowWanted()};
    for (final k in [..._held.keys]) {
      if (!keep.contains(k)) _release(k);
    }
    _focusSource();
    _driver.urgent(_urgentSlice);
  }

  /// Os capítulos ainda não postos que a vista pede com prazo
  /// ([chapterDemands]): os urgentes nas fatias urgentes, na fase 4 (com
  /// `beforeWindow`, antes da janela; sem, depois); os de fundo nas fatias
  /// de fundo, depois do trabalho de fundo. O paginador guarda o progresso
  /// deles (`keepChapters`) enquanto pedidos; o que sai da lista é solto no
  /// próximo passo dele. Lista vazia: nenhum pedido (a vista chama a cada
  /// relatório; a sessão, num pedido novo e numa repaginação).
  void demandChapters(List<ChapterDemand> demands) {
    if (_disposed) return;
    final before = _demandSpines();
    _demands = List.unmodifiable(demands);
    final spines = _demandSpines();
    _keepChapters();
    if (!_sameSet(before, spines)) _focusSource();
    if (_pendingDemands(urgent: true).isNotEmpty) {
      _driver.urgent(_urgentSlice);
    }
    if (_pendingDemands(urgent: false).isNotEmpty) {
      _driver.background(_backgroundSlice);
    }
  }

  /// O capítulo na tela ainda em montagem (rolagem em partes), ou `null`: o
  /// resto dele alterna com os capítulos de fundo, fatia a fatia, e não
  /// depende da fatia ociosa. [urgent]: o leitor chega logo ao fim do que
  /// está pronto; vai nas fatias urgentes, antes dos capítulos pedidos.
  /// [beside]: um capítulo também na tela, ainda sem faixa nenhuma; alterna
  /// com o resto urgente até ter a primeira.
  void demandRest(int? spine, {required bool urgent, int? beside}) {
    if (_disposed) return;
    final gone = spine != null && _rest != spine && _restPending;
    _rest = spine;
    _restUrgent = urgent;
    _beside = beside;
    _keepChapters();
    // O paginador só larga um capítulo ao mirar de novo.
    if (gone && _target != null) {
      _stepReady = false;
      _driver.urgent(_urgentSlice);
    }
    if (!_restPending) return;
    if (urgent) _driver.urgent(_urgentSlice);
    _driver.background(_backgroundSlice);
  }

  int? _rest;
  bool _restUrgent = false;
  int? _beside;

  /// A próxima fatia urgente do resto é de [_beside].
  bool _besideTurn = true;

  /// O capítulo da próxima fatia urgente do resto.
  int _restStep() {
    final c = _beside;
    final index = _paginator.index;
    if (c == null ||
        c < 0 ||
        c >= _paginator.chapterCount ||
        index.isComplete(c) ||
        index.pageCountOf(c) > 0) {
      return _rest!;
    }
    final turn = _besideTurn;
    _besideTurn = !turn;
    return turn ? c : _rest!;
  }

  /// A próxima fatia de fundo é do resto (senão, dos capítulos pedidos).
  bool _restTurn = true;

  bool get _restPending {
    final c = _rest;
    return c != null &&
        c >= 0 &&
        c < _paginator.chapterCount &&
        !_paginator.index.isComplete(c);
  }

  /// Os capítulos com faixa na tela agora, que podem não ser os pedidos (a
  /// tela antiga fica enquanto um salto espera).
  void showing(Set<int> spines) {
    if (_disposed || _sameSet(spines, _shown)) return;
    final gone = _shown.any(
      (c) => !spines.contains(c) && !_paginator.index.isComplete(c),
    );
    _shown = spines;
    _keepChapters();
    // O paginador só larga um capítulo ao mirar de novo.
    if (gone && _target != null) {
      _stepReady = false;
      _driver.urgent(_urgentSlice);
    }
  }

  Set<int> _shown = const {};

  /// Os capítulos que o paginador guarda além do alvo: os pedidos, o do
  /// resto e, na rolagem em partes, os incompletos com faixa pedida ou na
  /// tela (largar um deles tiraria o texto dela). O do alvo ele já guarda.
  void _keepChapters() {
    final parts = _paginator.publishesInParts;
    final target = _target?.spineIndex;
    _paginator.keepChapters({
      ..._demandSpines(),
      ?_rest,
      ?_beside,
      if (parts)
        for (final c in {..._wantSpines(), ..._shown})
          if (c != target && !_paginator.index.isComplete(c)) c,
    });
  }

  /// As demandas de agora ([demandChapters]; testes).
  @visibleForTesting
  List<ChapterDemand> get debugDemands => _demands;

  Set<int> _demandSpines() => {for (final d in _demands) d.spine};

  /// As demandas [urgent] (ou de fundo) cujo capítulo ainda não está
  /// completo (e com [beforeWindow], só as que vêm antes da janela).
  List<ChapterDemand> _pendingDemands({
    required bool urgent,
    bool? beforeWindow,
  }) {
    final count = _paginator.chapterCount;
    final index = _paginator.index;
    return [
      for (final d in _demands)
        if (d.urgent == urgent &&
            (beforeWindow == null || d.beforeWindow == beforeWindow) &&
            d.spine >= 0 &&
            d.spine < count &&
            !index.isComplete(d.spine))
          d,
    ];
  }

  /// Avisa o worker dos capítulos de agora: o do alvo, o seguinte, os das
  /// páginas pedidas e os pedidos por [demandChapters].
  void _focusSource() {
    final target = _target;
    final count = _paginator.chapterCount;
    if (target == null || count <= 0) return;
    final c = target.spineIndex.clamp(0, count - 1);
    _source.focus({
      c,
      if (c + 1 < count) c + 1,
      ..._wantSpines(),
      ..._demandSpines(),
    });
  }

  static bool _sameSet(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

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
    _invalidations++;
    if (!_disposed && _target != null) _driver.urgent(_urgentSlice);
  }

  /// Registra [work] para rodar nas fatias urgentes até ela completar com
  /// `false`: sem [ahead], é trabalho da vista (fase 2, antes do passo);
  /// com [ahead], da janela à frente (fase 4, só com o alvo pronto).
  void addUrgentWork(FrameWork work, {bool ahead = false}) {
    if (_disposed) return;
    (ahead ? _aheadWork : _urgentWork).add(work);
    _driver.urgent(_urgentSlice);
  }

  /// Registra [work] para rodar nas fatias de fundo (que não pedem
  /// quadro) até ela completar com `false`.
  void addBackgroundWork(FrameWork work) {
    if (_disposed) return;
    _backgroundWork.add(work);
    _driver.background(_backgroundSlice);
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
    if (spine == c + 1 ||
        _windowSpines().contains(spine) ||
        _demandSpines().contains(spine)) {
      return ChapterPriority.prefetch;
    }
    return ChapterPriority.background;
  }

  /// A estimativa do total mudou (o `EstimateJob` avisa por aqui): emite
  /// em [changes].
  void estimatesChanged() {
    if (!_disposed) _emit();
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
    _aheadWork.clear();
    _backgroundWork.clear();
    _idleWork.clear();
    _demands = const [];
    _rest = _beside = null;
    _shown = const {};
    _paginator.keepChapters(const {});
    unawaited(_changes.close());
  }

  // ------------------------------------------------------------- fatias

  /// Fatias que passaram do orçamento em trabalho síncrono (depuração;
  /// o benchmark da Task 24 lê).
  int get sliceOverruns => _sliceOverruns;
  int _sliceOverruns = 0;

  /// Maior trabalho síncrono de uma fatia, em µs (depuração).
  int get maxSliceMicros => _maxSliceMicros;
  int _maxSliceMicros = 0;

  /// Soma do trabalho síncrono de todas as fatias, em µs (depuração; o
  /// benchmark de fluidez lê a diferença antes e depois de um caso).
  int get totalSliceMicros => _totalSliceMicros;
  int _totalSliceMicros = 0;

  /// Zera [maxSliceMicros] e [sliceOverruns] (depuração; o benchmark
  /// chama antes de cada caso). [totalSliceMicros] segue acumulando.
  void debugResetSliceStats() {
    _maxSliceMicros = 0;
    _sliceOverruns = 0;
  }

  /// Roda [body] medindo só o trabalho síncrono da fatia: o tempo dentro
  /// dos callbacks de uma zona própria (o corpo e cada continuação depois
  /// de um `await`), sem o tempo de espera do worker entre eles. Conta o
  /// estouro de [budget].
  Future<bool> _metered(
    int budget,
    Future<bool> Function(int Function() remaining) body,
  ) async {
    final meter = _SliceMeter(_clock);
    final zone = Zone.current.fork(
      specification: ZoneSpecification(
        run: <R>(self, parent, zone, f) =>
            meter.measure(() => parent.run(zone, f)),
        runUnary: <R, T>(self, parent, zone, f, T a) =>
            meter.measure(() => parent.runUnary(zone, f, a)),
        runBinary: <R, T1, T2>(self, parent, zone, f, T1 a, T2 b) =>
            meter.measure(() => parent.runBinary(zone, f, a, b)),
      ),
    );
    try {
      return await zone.run(() => body(() => budget - meter.elapsed));
    } finally {
      // `elapsed`, não `spent`: o corpo pode terminar dentro de um
      // callback ainda medido (a continuação final roda síncrona sob o
      // `measure`), e o trecho em andamento ainda não entrou em `spent`.
      final spent = meter.elapsed;
      meter.open = false;
      _totalSliceMicros += spent;
      if (spent > _maxSliceMicros) _maxSliceMicros = spent;
      if (spent > budget) _sliceOverruns++;
    }
  }

  Future<bool> _urgentSlice(int budgetMicros) {
    final budget = math.min(budgetMicros, _budget);
    return _metered(budget, (remaining) => _urgent(budget, remaining));
  }

  Future<bool> _backgroundSlice(int budgetMicros) {
    final budget = math.min(budgetMicros, _budget);
    return _metered(budget, (remaining) async {
      if (_disposed) return false;
      await _runWork(_backgroundWork, remaining, budget);
      if (_disposed) return false;
      // Depois do trabalho de fundo: o resto do capítulo na tela numa
      // fatia, os capítulos pedidos de fundo na outra.
      final demands = _pendingDemands(urgent: false);
      if (_restPending && (_restTurn || demands.isEmpty)) {
        _restTurn = false;
        await _stepChapters([_rest!], _generation, budget, remaining);
      } else {
        _restTurn = true;
        await _stepDemands(demands, _generation, budget, remaining);
      }
      return !_disposed &&
          (_backgroundWork.isNotEmpty ||
              _restPending ||
              _pendingDemands(urgent: false).isNotEmpty);
    });
  }

  Future<bool> _idleSlice(int budgetMicros) {
    final budget = math.min(budgetMicros, _budget);
    return _metered(budget, (remaining) => _idle(budget, remaining));
  }

  Future<bool> _urgent(int budget, int Function() remaining) async {
    if (_disposed) return false;
    final generation = _generation;

    // 1. Conteúdo das páginas visíveis.
    if (await _prepare(_missing(), generation, budget, remaining)) {
      return !_disposed;
    }
    if (_disposed) return false;

    // 2. Pintura da vista.
    await _runWork(_urgentWork, remaining, budget);
    if (_disposed) return false;

    // 3. Só com o alvo por aprontar: mira o paginador e, se a janela do
    // alvo ainda não está pronta, passo em direção a ele.
    final target = _target;
    if (target != null && !_stepReady) {
      // Com a janela do alvo pronta, só `retarget` (sem layout), também na
      // rolagem: o capítulo seguinte é da demanda ([demandChapters]).
      // O resultado vale pelo alvo mirado, não pelo foco do começo da fatia:
      // na rolagem, o relatório de todo quadro refoca no meio dela, e
      // descartá-lo pulava a fase 4 quadro após quadro.
      final invalidations = _invalidations;
      if (await _paginator.retarget(target)) {
        if (_disposed) return false;
        if (_stillAims(target, invalidations)) {
          _stepReady = true;
          _emit();
        }
      } else if (!_disposed && remaining() >= _minWork(budget)) {
        final before = _paginator.index.length;
        final wasComplete = _paginator.complete;
        final step = await _paginator.step(
          target: target,
          budgetMicros: remaining(),
        );
        if (_disposed) return false;
        if (_stillAims(target, invalidations)) {
          _stepReady = step != LayoutStep.progressed;
          if (_stepReady) _emit();
        }
        if (_paginator.index.length != before ||
            _paginator.complete != wasComplete) {
          _emit();
        }
      }
      if (_disposed) return false;
    }

    // 4. Com o alvo pronto: conteúdo e pintura da janela à frente — a do
    // foco de agora. Na rolagem, o relatório de cada quadro (pós-quadro,
    // como esta fatia) refoca no meio dela e, noutra faixa depois da fase 3,
    // zera o `_stepReady`; com o livro completo a janela do paginador está
    // pronta para qualquer alvo, e a janela do foco novo ainda tem a vez
    // (senão, no arremesso, nunca).
    if (_target != null &&
        _missing().isEmpty &&
        (targetReady || _paginator.complete)) {
      final now = _generation;
      if (now != generation) {
        // O foco trocou no meio da fatia: a pintura da vista nova (2) antes
        // da janela dele (4).
        await _runWork(_urgentWork, remaining, budget);
        if (_disposed) return false;
      }
      // O leitor chega logo ao fim do que está pronto: a janela (o pouco que
      // há até ali) e o resto do capítulo, antes de qualquer outro.
      if (_restUrgent && _restPending) {
        if (await _prepare(_windowMissing(), now, budget, remaining)) {
          return !_disposed;
        }
        if (_disposed) return false;
        await _runWork(_aheadWork, remaining, budget);
        if (_disposed) return false;
        if (await _stepChapters([_restStep()], now, budget, remaining)) {
          return !_disposed;
        }
        if (_disposed) return false;
      }
      // O capítulo pedido com prazo mais cedo que o da janela vem antes
      // dela; os outros urgentes, depois.
      if (await _stepDemands(
        _pendingDemands(urgent: true, beforeWindow: true),
        now,
        budget,
        remaining,
      )) {
        return !_disposed;
      }
      if (_disposed) return false;
      if (await _prepare(_windowMissing(), now, budget, remaining)) {
        return !_disposed;
      }
      if (_disposed) return false;
      await _runWork(_aheadWork, remaining, budget);
      if (_disposed) return false;
      if (await _stepDemands(
        _pendingDemands(urgent: true, beforeWindow: false),
        now,
        budget,
        remaining,
      )) {
        return !_disposed;
      }
      if (_disposed) return false;
    }

    // 5. Nada mais.
    if (_needsUrgent()) return true;
    if (_needsIdle()) _driver.idle(_idleSlice);
    return false;
  }

  /// O que o paginador respondeu para [aimed] (com [invalidations] de então)
  /// vale para o alvo de agora: nenhuma repaginação no meio, e o alvo é o
  /// mesmo ou está na mesma página (a janela do paginador é a da página).
  bool _stillAims(DocumentPosition aimed, int invalidations) {
    if (invalidations != _invalidations) return false;
    final now = _target;
    if (now == null) return false;
    // Sem página nenhuma no livro, `pageOf` não responde nem para o mirado.
    if (now == aimed) return true;
    final page = _paginator.pageOf(now);
    // O `null` é defesa: dois alvos que ainda não se sabe onde caem.
    return page != null && page == _paginator.pageOf(aimed);
  }

  /// `preparePage` de cada página de [keys] enquanto houver orçamento,
  /// prendendo as que chegam. Devolve `true` se o foco andou durante uma
  /// espera (a fatia termina e a seguinte trabalha no pedido novo).
  Future<bool> _prepare(
    List<_PageKey> keys,
    int generation,
    int budget,
    int Function() remaining,
  ) async {
    for (final key in keys) {
      if (remaining() < _minWork(budget)) break;
      // O número global de agora (muda quando um capítulo anterior acaba).
      final n = _paginator.index.firstPageOfChapter(key.$1) + key.$2;
      final page = await _paginator.preparePage(n, budgetMicros: remaining());
      if (_disposed) return false;
      if (generation != _generation) {
        // O foco andou enquanto o worker montava (na rolagem, todo quadro
        // reporta um foco novo). A página ainda pedida fica presa; só a que
        // saiu do pedido é descartada. Sem isso, no arremesso a mesma
        // página era pedida e jogada fora quadro após quadro (livelock).
        // `_wanted()` e `_windowWanted()` não são puros: fixam as chaves
        // pedidas além do índice; não os trate como consulta sem efeito.
        if (page != null &&
            (_wanted().contains(key) || _windowWanted().contains(key)) &&
            !_held.containsKey(key)) {
          _hold(key, page);
        }
        return true;
      }
      if (page != null) _hold(key, page);
    }
    return false;
  }

  /// `stepChapter` de cada capítulo de [demands] enquanto houver
  /// orçamento. Emite quando o índice cresce (o capítulo completou).
  /// Devolve `true` se o foco andou durante o passo (a fatia termina).
  Future<bool> _stepDemands(
    List<ChapterDemand> demands,
    int generation,
    int budget,
    int Function() remaining,
  ) => _stepChapters(
    [for (final d in demands) d.spine],
    generation,
    budget,
    remaining,
  );

  Future<bool> _stepChapters(
    List<int> spines,
    int generation,
    int budget,
    int Function() remaining,
  ) async {
    for (final spine in spines) {
      if (remaining() < _minWork(budget)) break;
      final before = _paginator.index.length;
      await _paginator.stepChapter(spine, budgetMicros: remaining());
      if (_disposed) return false;
      if (_paginator.index.length != before ||
          _paginator.index.isComplete(spine)) {
        _emit();
      }
      if (generation != _generation) return true;
    }
    return false;
  }

  Future<bool> _idle(int budget, int Function() remaining) async {
    if (_disposed) return false;

    await _runWork(_idleWork, remaining, budget);
    if (_disposed) return false;

    final target = _target;
    if (target != null &&
        !_paginator.complete &&
        remaining() >= _minWork(budget)) {
      final before = _paginator.index.length;
      await _paginator.step(target: target, budgetMicros: remaining());
      if (_disposed) return false;
      // Entrou com o livro incompleto: completo agora, emite.
      if (_paginator.index.length != before || _paginator.complete) _emit();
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
      } on Object catch (e) {
        // Um trabalho que lança (não deveria) não para o agendador: sai da
        // fila com um diagnóstico (o dono o agenda de novo).
        list.remove(work);
        _reportFailure(e);
        continue;
      }
      if (_disposed) return;
      if (!more) list.remove(work);
    }
  }

  void _reportFailure(Object error) {
    try {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.readerLayoutFailed,
          message: 'A reader scheduler job failed: $error',
        ),
      );
    } on Object {
      // Um sink defeituoso não para o agendador.
    }
  }

  /// Menor resto do orçamento que vale um `preparePage` ou `step`: abaixo
  /// disso, a unidade mínima do paginador estouraria a fatia.
  static int _minWork(int budget) =>
      math.max(1, (budget * (1 - kBudgetSafetyFraction)).floor());

  bool _needsUrgent() =>
      !_disposed &&
      _target != null &&
      (_urgentWork.isNotEmpty ||
          !targetReady ||
          _aheadWork.isNotEmpty ||
          _windowMissing().isNotEmpty ||
          (_restUrgent && _restPending) ||
          _pendingDemands(urgent: true).isNotEmpty);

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
    // Uma pedida além do índice ganha a chave na primeira vez que o índice
    // chega nela, e a chave fica (o número global muda depois).
    if (_wantAhead.isNotEmpty) {
      final still = <int>[];
      final fixed = <_PageKey>[..._want];
      for (final n in _wantAhead) {
        final k = _keyOf(n);
        if (k == null) {
          still.add(n);
        } else if (!fixed.contains(k)) {
          fixed.add(k);
        }
      }
      _want = List.unmodifiable(fixed);
      _wantAhead = List.unmodifiable(still);
      for (final k in _want) {
        if (!out.contains(k)) out.add(k);
      }
    }
    return out;
  }

  /// As páginas pedidas que estão no índice e ainda não estão presas.
  List<_PageKey> _missing() => _notHeld(_wanted());

  /// As páginas da janela à frente, em ordem de prioridade, com as além
  /// do índice que ele já alcançou (a chave fica fixa, como em
  /// [_wanted]).
  List<_PageKey> _windowWanted() {
    if (_windowAhead.isNotEmpty) {
      final still = <int>[];
      final fixed = <_PageKey>[..._window];
      for (final n in _windowAhead) {
        final k = _keyOf(n);
        if (k == null) {
          still.add(n);
        } else if (!fixed.contains(k)) {
          fixed.add(k);
        }
      }
      _window = List.unmodifiable(fixed);
      _windowAhead = List.unmodifiable(still);
    }
    return _window;
  }

  /// As páginas da janela que estão no índice e ainda não estão presas.
  List<_PageKey> _windowMissing() => _notHeld(_windowWanted());

  /// As de [keys] que estão no índice e ainda não estão presas.
  List<_PageKey> _notHeld(List<_PageKey> keys) {
    final index = _paginator.index;
    return [
      for (final k in keys)
        if (k.$2 < index.pageCountOf(k.$1) && !_held.containsKey(k)) k,
    ];
  }

  Set<int> _wantSpines() => {for (final k in _want) k.$1};

  Set<int> _windowSpines() => {for (final k in _window) k.$1};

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

/// Mede o trabalho síncrono de uma fatia (ver `LayoutScheduler._metered`).
final class _SliceMeter {
  _SliceMeter(this._clock);

  final LayoutClock _clock;

  /// µs dos trechos síncronos já terminados.
  int spent = 0;

  /// A fatia ainda está aberta (callbacks depois dela não contam).
  bool open = true;

  int _depth = 0;
  int _segmentStart = 0;

  /// µs síncronos até agora, com o trecho em andamento.
  int get elapsed =>
      spent + (_depth > 0 ? _clock.elapsedMicros - _segmentStart : 0);

  R measure<R>(R Function() f) {
    if (!open || _depth > 0) {
      _depth++;
      try {
        return f();
      } finally {
        _depth--;
      }
    }
    _depth++;
    _segmentStart = _clock.elapsedMicros;
    try {
      return f();
    } finally {
      _depth--;
      spent += _clock.elapsedMicros - _segmentStart;
    }
  }
}
