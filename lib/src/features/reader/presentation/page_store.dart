/// A loja de páginas do leitor (SP6 §8.3, §8.6; Task 17): o que se guarda
/// e se monta para pintar. Prende no paginador cada página montada, guarda
/// a paleta de cada (capítulo, época de estilo) e monta os parágrafos de
/// pintura **pelo agendador**, em fatias (N3). Quem decide o que montar é a
/// `ReaderSession`.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:meta/meta.dart';

/// Fundo da página sem tema (ARGB).
const int kDefaultPageBackground = 0xFFFFFFFF;

/// Texto sem tema (ARGB).
const int kDefaultPageText = 0xFF000000;

ui.Image? _noImage(ImageItem _) => null;

void _ignoreItemError(Object _, int _) {}

/// Contexto de pintura sem tema (fundo branco, texto preto).
const PagePaintContext kDefaultPaintContext = PagePaintContext(
  fallbackBackground: kDefaultPageBackground,
  fallbackText: kDefaultPageText,
  imageOf: _noImage,
  onItemError: _ignoreItemError,
);

/// Por que uma página está montada ([PageStore.mount]); a ordem é a de
/// prioridade.
enum MountLane {
  /// A vista na tela e a pedida (fatias urgentes, fase 2 do agendador).
  current,

  /// A vizinha puxada por um arrasto (#53; fatias urgentes, fora da tela).
  pulled,

  /// A janela da rolagem em movimento (fatias urgentes à frente, fase 4,
  /// na ordem da lista).
  window,

  /// Vizinha: fatias de fundo (rolagem e paginado).
  neighbor,
}

/// Onde a montagem de uma página anda (o trabalho do agendador).
enum _Work {
  /// `addUrgentWork`: a vista, a puxada e as que a barreira de tema espera.
  urgent,

  /// `addUrgentWork(ahead: true)`: a janela à frente.
  ahead,

  /// `addBackgroundWork`: as vizinhas (rolagem e paginado) e a gravação
  /// das páginas fora da tela.
  background,
}

/// Uma página montada.
final class _Slot {
  _Slot(this.key);

  final PageKey key;

  /// Dono da retenção no paginador (`BookPaginator.retain`).
  final Object owner = Object();

  /// Por que está montada.
  MountLane lane = MountLane.neighbor;

  /// Da janela, mas fora da barreira de tema (`farWindow`).
  bool far = false;

  /// Vista atual ou puxada: monta nas fatias urgentes da vista.
  bool get urgent => lane == MountLane.current || lane == MountLane.pulled;

  PageContent? content;
  ui.Size pageSize = ui.Size.zero;

  /// Montagem em andamento, com a paleta da geração [builderGeneration].
  PagePaintParagraphsBuilder? builder;
  int builderGeneration = -1;
  ChapterColors? builderColors;

  /// O contexto do tema com que o builder começou (vai no snapshot).
  PagePaintContext? builderContext;

  /// O snapshot mais novo pronto (de uma geração de cor talvez antiga).
  PageSnapshot? snapshot;

  /// O snapshot trocado por último: os parágrafos dele vivem até a
  /// próxima troca (a página na tela pode ainda tê-lo até reconstruir).
  PageSnapshot? retired;

  /// Snapshot de uma geração de cor nova pronto, esperando a barreira da
  /// vista ([PageStore] troca todas as páginas montadas juntas).
  PageSnapshot? pending;

  /// O snapshot novo ainda não foi gravado no cache de `Picture` (só as
  /// vizinhas são gravadas fora da tela).
  bool needsPrerecord = false;
}

/// A paleta de uma (capítulo, época), na geração de cor [generation]
/// (`-1`: de uma geração antiga, a pedir de novo antes de usar).
final class _Palette {
  _Palette(this.colors, this.generation);

  ChapterColors colors;
  int generation;

  /// Pedido em andamento (`source.colors`), na geração [fetching].
  Future<void>? pending;
  int fetching = -1;
}

typedef _EpochKey = (int spine, int epoch);

/// Épocas entregues mais recentes protegidas da liberação.
const int _kRecentEpochs = 8;

/// Memória e pintura das páginas montadas.
///
/// - **Retenção (I1):** cada página montada fica presa no paginador
///   (`retain` com um dono por página) enquanto montada; desmontada, é
///   solta e os parágrafos de pintura dela são descartados.
/// - **Paleta:** a de cada (capítulo, `styleEpoch`) vem no `ChapterInput`
///   ([rememberInput]) e vale para a geração de cor 0; depois de um
///   [recolor], é pedida a `source.colors(spine, época)` (prioridade
///   `target`). Página sem itens usa a paleta vazia.
/// - **Montagem (N3):** os `PagePaintParagraphsBuilder` da vista atual (e
///   da vizinha puxada) andam por `LayoutScheduler.addUrgentWork`; os da
///   janela da rolagem por `addUrgentWork(ahead: true)`, na ordem dela; os
///   das vizinhas por `addBackgroundWork` (nos dois modos: a faixa de fundo
///   anda nos quadros de uma animação contínua e não pede quadro). O
///   snapshot pronto de uma página fora da tela é gravado no cache de
///   `Picture` (`prerecord`) numa fatia de fundo. Nada é montado no
///   `paint`.
/// - **Tema ([recolor]):** até a página ter o snapshot da geração nova,
///   [snapshotOf] devolve o da antiga (o `Picture` antigo fica na tela).
///   A troca é **atômica por vista**: um snapshot novo pronto espera
///   (`pending`) até todas as páginas montadas da configuração atual (a
///   vista na tela, as faixas visíveis da rolagem e as vizinhas montadas
///   para o arraste, a janela) terem o delas; então todas trocam juntas,
///   com um aviso só em [changes]. Nenhum quadro mistura temas. As
///   distantes da janela (`farWindow`) ficam fora: o snapshot antigo delas
///   sai na hora e elas remontam no tema novo.
///
/// [changes] emite (síncrono) quando um snapshot fica pronto ou muda.
final class PageStore {
  /// Loja das páginas de [paginator]; [scheduler] roda a montagem; [source]
  /// dá as paletas depois de um [recolor]; [pictures] recebe as gravações
  /// das vizinhas e [images] os pedidos das imagens. [paintContext] dá as
  /// cores do tema (a de reserva do texto é a mesma do builder); [clock]
  /// mede as fatias (o mesmo do agendador). Épocas que saem de uso vão a
  /// [releaseEpoch] (padrão: `SupervisedChapterSource.release`, se
  /// [source] é uma).
  PageStore({
    required this._paginator,
    required ChapterSource source,
    required LayoutScheduler scheduler,
    required this._pictures,
    required this._images,
    this._factory = const FlutterPaintParagraphFactory(),
    LayoutClock? clock,
    DiagnosticSink? sink,
    PagePaintContext? paintContext,
    double devicePixelRatio = 1,
    void Function(int styleEpoch)? releaseEpoch,
  }) : _source = source,
       _scheduler = scheduler,
       _clock = clock ?? StopwatchClock(),
       _sink = sink ?? const NullDiagnosticSink(),
       _paintContext = paintContext ?? kDefaultPaintContext,
       _dpr = devicePixelRatio,
       _release =
           releaseEpoch ??
           (source is SupervisedChapterSource ? source.release : null) {
    _subscription = scheduler.changes.listen((_) => _acquireAll());
  }

  final BookPaginator _paginator;
  final ChapterSource _source;
  final LayoutScheduler _scheduler;
  final PagePictureCache _pictures;
  final DecodedImageCache _images;
  final PaintParagraphFactory _factory;
  final LayoutClock _clock;
  final DiagnosticSink _sink;
  final void Function(int styleEpoch)? _release;
  PagePaintContext _paintContext;
  double _dpr;
  PagePaintContext? _recordContext;
  late final StreamSubscription<void> _subscription;

  // A ordem de inserção é a de montagem (a vista atual antes).
  final LinkedHashMap<PageKey, _Slot> _slots = LinkedHashMap();

  /// Desmontadas na última [mount]: liberadas na seguinte (se não voltam).
  final Map<PageKey, _Slot> _leaving = {};
  final Map<_EpochKey, _Palette> _palettes = {};

  /// A época mais nova entregue de cada capítulo (a vigente do provedor:
  /// nunca liberada).
  final Map<int, int> _latestEpoch = {};

  /// As últimas épocas entregues (nunca liberadas).
  final ListQueue<int> _recentEpochs = ListQueue();

  /// Capítulos com `reader.justifyFallback` já reportado.
  final Set<int> _justifyReported = {};

  /// (capítulo, época) com falha de paleta já reportada.
  final Set<_EpochKey> _paletteFailures = {};

  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  int _colorGeneration = 0;

  /// As paletas que chegam no `ChapterInput` são do tema atual: falso
  /// depois de um [recolor] (um capítulo pedido antes da troca pode chegar
  /// depois dela), verdadeiro de novo depois de um `restyle` de métricas
  /// ([trustInputPalettes]).
  bool _trustInputs = true;

  bool _urgentQueued = false;
  bool _aheadQueued = false;
  bool _backgroundQueued = false;
  bool _disposed = false;

  /// Um aviso de [changes] está sendo entregue; [_changeAgain]: outro
  /// chegou durante a entrega.
  bool _notifying = false;
  bool _changeAgain = false;

  /// Emite quando um snapshot fica pronto ou é trocado.
  Stream<void> get changes => _changes.stream;

  /// Geração de cor atual (muda a cada [recolor]).
  int get colorGeneration => _colorGeneration;

  /// Geração da configuração de layout: só as páginas dela são buscadas
  /// no paginador (as de antes continuam com o que já têm até saírem).
  int layoutGeneration = 0;

  /// Cores do tema e falhas da pintura. Os builders criados daqui em
  /// diante usam a reserva de texto dele, e cada snapshot leva o contexto
  /// com que foi montado: tema e paleta são sempre da mesma geração (a
  /// gravação do `Picture` usa o do snapshot). Trocar o tema = trocar este
  /// contexto **antes** do [recolor].
  PagePaintContext get paintContext => _paintContext;
  set paintContext(PagePaintContext value) {
    if (identical(value, _paintContext)) return;
    _paintContext = value;
    _recordContext = null;
  }

  /// Densidade de pixels (tamanho em que as imagens são pedidas). Mudá-la
  /// pede de novo as imagens das páginas montadas no tamanho novo (a
  /// gravação as procura nele; a chegada regrava as que as usam).
  double get devicePixelRatio => _dpr;
  set devicePixelRatio(double value) {
    if (value == _dpr) return;
    _dpr = value;
    _recordContext = null;
    if (_disposed) return;
    for (final slot in _slots.values) {
      final page = slot.content;
      if (page != null) _requestImages(page);
    }
  }

  /// Páginas presas no paginador por esta loja.
  @visibleForTesting
  int get debugRetained => [
    ..._slots.values,
    ..._leaving.values,
  ].where((s) => s.content != null).length;

  /// Páginas montadas agora (sem as que estão saindo).
  @visibleForTesting
  int get debugMounted => _slots.length;

  /// Chaves cujo builder de pintura começou (depuração; o harness de
  /// fluidez limpa antes de um arremesso e compara com as que chegaram à
  /// tela).
  @visibleForTesting
  final Set<PageKey> debugBuiltKeys = {};

  /// Quantas vezes o builder de cada chave começou (depuração; mais de uma
  /// é remontagem ou recolor).
  @visibleForTesting
  final Map<PageKey, int> debugBuildCount = {};

  /// Por que cada página montada está montada (na ordem de prioridade).
  @visibleForTesting
  Map<PageKey, MountLane> get debugLanes => {
    if (!_disposed)
      for (final s in _slots.values) s.key: s.lane,
  };

  /// O snapshot de [key] (o da geração de cor antiga até o novo ficar
  /// pronto), ou `null` se a página não está montada ou ainda não tem. Uma
  /// página desmontada na última [mount] ainda serve o dela até a próxima
  /// (a vista pode tê-la na tela: a que sai numa transição ou a arrastada
  /// quando o app salta).
  PageSnapshot? snapshotOf(PageKey key) {
    if (_disposed) return null;
    return (_slots[key] ?? _leaving[key])?.snapshot;
  }

  /// O conteúdo de [key] (o do slot montado, ou o de uma página desmontada
  /// na última [mount] que ainda serve o snapshot), ou `null` se não está
  /// montada ou ainda não tem conteúdo. É o do esqueleto exato da rolagem:
  /// quem lê não o guarda além do quadro.
  PageContent? contentOf(PageKey key) {
    if (_disposed) return null;
    return (_slots[key] ?? _leaving[key])?.content;
  }

  /// Só testes: segura a montagem dos parágrafos de pintura (as fatias não
  /// andam; nenhum snapshot novo fica pronto). Ao soltar, a montagem
  /// retoma.
  @visibleForTesting
  bool get debugHoldBuilds => _debugHoldBuilds;
  bool _debugHoldBuilds = false;
  @visibleForTesting
  set debugHoldBuilds(bool value) {
    if (value == _debugHoldBuilds) return;
    _debugHoldBuilds = value;
    if (!value) _schedule();
  }

  /// Monta [current] (a vista na tela e a pedida, em fatias urgentes),
  /// [urgentNeighbors] (vizinhas em fatias urgentes: a que um arrasto puxa,
  /// #53), [window] (a janela da rolagem em movimento, em fatias urgentes
  /// à frente, na ordem da lista) e [neighbors] (vizinhas: na rolagem, em
  /// fatias de fundo, nos dois modos); desmonta o resto. Uma chave
  /// em mais de uma lista fica na de maior prioridade (nessa ordem).
  ///
  /// [farWindow] (⊂ [window]) fica fora da barreira de tema: num
  /// [recolor], o snapshot antigo dela sai na hora (com o `Picture`) e ela
  /// remonta no tema novo sem a vista esperá-la.
  void mount(
    List<PageKey> current,
    List<PageKey> neighbors, {
    List<PageKey> urgentNeighbors = const [],
    List<PageKey> window = const [],
    Set<PageKey> farWindow = const {},
  }) {
    if (_disposed) return;
    // Da menor prioridade para a maior: a maior sobrescreve.
    final lanes = <PageKey, MountLane>{
      for (final k in neighbors) k: MountLane.neighbor,
      for (final k in window) k: MountLane.window,
      for (final k in urgentNeighbors) k: MountLane.pulled,
      for (final k in current) k: MountLane.current,
    };
    // A ordem de montagem: vista, puxadas, janela (na ordem da lista),
    // vizinhas.
    final wanted = <PageKey, MountLane>{
      for (final lane in MountLane.values)
        for (final k in [
          ...current,
          ...urgentNeighbors,
          ...window,
          ...neighbors,
        ])
          if (lanes[k] == lane) k: lane,
    };
    // As que saíram na montagem anterior e não voltaram: agora sim.
    for (final slot in [..._leaving.values]) {
      if (!wanted.containsKey(slot.key)) _drop(slot);
    }
    for (final slot in [..._slots.values]) {
      if (wanted.containsKey(slot.key)) continue;
      // Sai: fica presa e com os parágrafos até a próxima montagem (a
      // página que sai numa transição ainda pode ser regravada).
      _slots.remove(slot.key);
      slot.builder?.dispose();
      slot.pending?.paragraphs.dispose();
      slot
        ..builder = null
        ..pending = null
        ..needsPrerecord = false;
      _leaving[slot.key] = slot;
    }
    // Reordena: as fatias percorrem as páginas nesta ordem.
    final kept = Map.of(_slots);
    _slots.clear();
    for (final MapEntry(:key, :value) in wanted.entries) {
      final slot = kept[key] ?? _leaving.remove(key) ?? _Slot(key);
      _slots[key] = slot;
      slot
        ..lane = value
        ..far = value == MountLane.window && farWindow.contains(key);
      // A de uma configuração anterior não remonta (fica com o que tem).
      if (slot.far && slot.key.generation == layoutGeneration) {
        _dropStaleColors(slot);
      }
    }
    for (final slot in [..._slots.values]) {
      _acquire(slot);
    }
    // Uma página que saiu pode ter sido a última que a barreira esperava.
    _commitColors();
    _schedule();
    _collectEpochs();
  }

  /// Guarda a paleta de [input] (do capítulo [spine]) pela época dele.
  void rememberInput(int spine, ChapterInput input) {
    if (_disposed) return;
    final key = (spine, input.styleEpoch);
    // A mais nova (as épocas crescem a cada pedido; uma pré-busca antiga
    // pode chegar depois de uma mais nova).
    final latest = _latestEpoch[spine];
    if (latest == null || input.styleEpoch > latest) {
      _latestEpoch[spine] = input.styleEpoch;
    }
    // Entregue agora, talvez ainda a caminho do paginador (fora de
    // `liveEpochs` até ele guardar o capítulo).
    _recentEpochs.add(input.styleEpoch);
    if (_recentEpochs.length > _kRecentEpochs) _recentEpochs.removeFirst();
    if (_palettes.containsKey(key)) return;
    final ChapterColors colors;
    try {
      colors =
          input.colors ??
          ChapterColors.of(input.styled, tree: input.document.tree);
    } on Object {
      return;
    }
    _palettes[key] = _Palette(colors, _trustInputs ? _colorGeneration : -1);
  }

  /// Depois de um `restyle` de métricas: as épocas antigas foram
  /// descartadas pelo worker e as paletas que chegam nos capítulos novos são
  /// do tema atual.
  void trustInputPalettes() {
    if (_disposed) return;
    _trustInputs = true;
    _collectEpochs();
  }

  /// Troca a geração de cor para [colorGeneration]: pede as paletas novas
  /// das páginas montadas (da configuração atual) e remonta os parágrafos
  /// de pintura em fatias; até cada página ter o snapshot novo,
  /// [snapshotOf] devolve o antigo. Completa quando as paletas chegaram
  /// (a montagem segue pelas fatias).
  Future<void> recolor(int colorGeneration) async {
    if (_disposed) return;
    _colorGeneration = colorGeneration;
    _trustInputs = false;
    _recordContext = null;
    final pending = <Future<void>>[];
    for (final slot in [..._slots.values]) {
      // Um snapshot que esperava a barreira da geração anterior não vale
      // mais.
      slot.pending?.paragraphs.dispose();
      slot.pending = null;
      if (slot.key.generation != layoutGeneration) continue;
      // Fora da barreira: o tema antigo sai já, e ela remonta no novo.
      if (slot.far) _dropStaleColors(slot);
      slot.builder?.dispose();
      slot.builder = null;
      final f = _ensureBuild(slot);
      if (f != null) pending.add(f);
    }
    _schedule();
    await Future.wait(pending);
    _collectEpochs();
  }

  /// O pintor caiu no alinhamento do medido num parágrafo `justify` do
  /// capítulo [spine]: um `reader.justifyFallback` por capítulo.
  void reportJustifyFallback(int spine) {
    if (!_justifyReported.add(spine)) return;
    _report(
      DiagnosticCodes.readerJustifyFallback,
      DiagnosticSeverity.info,
      'The text engine broke a justified paragraph of chapter '
      '$spine into different lines; it is painted with the measured alignment.',
    );
  }

  /// As páginas do capítulo [spine] mudaram na mesma geração (o layout dele
  /// falhou): as montadas perdem o conteúdo, e o novo entra quando o paginador
  /// o tiver.
  void forgetChapter(int spine) {
    if (_disposed) return;
    for (final slot in [..._slots.values, ..._leaving.values]) {
      final key = slot.key;
      if (key.spine != spine || key.generation != layoutGeneration) continue;
      if (identical(_leaving[key], slot)) {
        _drop(slot);
      } else {
        _empty(slot);
      }
    }
    // Uma delas pode ter sido a última que a barreira do tema esperava.
    _commitColors();
    _collectEpochs();
  }

  /// Solta as retenções e descarta os parágrafos de pintura
  /// (idempotente). Depois dele, [snapshotOf] devolve `null`.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_subscription.cancel());
    for (final slot in [..._slots.values, ..._leaving.values]) {
      _drop(slot);
    }
    _slots.clear();
    _leaving.clear();
    _palettes.clear();
    unawaited(_changes.close());
  }

  // ---------------------------------------------------------- páginas

  void _acquireAll() {
    if (_disposed) return;
    var any = false;
    for (final slot in [..._slots.values]) {
      if (slot.content != null || !identical(_slots[slot.key], slot)) continue;
      _acquire(slot);
      any = true;
    }
    if (any) _schedule();
  }

  /// Busca o conteúdo da página de [slot] (se é da configuração atual e
  /// está pronta) e a prende; depois garante a montagem.
  void _acquire(_Slot slot) {
    if (slot.content == null) {
      final key = slot.key;
      if (key.generation != layoutGeneration) return;
      final n = _globalOf(key);
      if (n == null) return;
      final page = _scheduler.readyPage(n) ?? _paginator.pageIfReady(n);
      if (page == null) return;
      _paginator.retain(slot.owner, page);
      slot
        ..content = page
        ..pageSize = _sizeOf(n);
      _requestImages(page);
    }
    _ensureBuild(slot);
  }

  /// Página distante da janela ([PageStore.mount] `farWindow`) com o
  /// snapshot de uma geração de cor antiga: solta o snapshot e o `Picture`
  /// (ela está fora da tela e não entra na barreira); um novo pronto à
  /// espera da barreira passa a valer.
  void _dropStaleColors(_Slot slot) {
    final pending = slot.pending;
    if (pending != null) {
      slot.pending = null;
      if (pending.colorGeneration == _colorGeneration) {
        _swap(slot, pending);
        return;
      }
      pending.paragraphs.dispose();
    }
    final shown = slot.snapshot;
    if (shown == null || shown.colorGeneration == _colorGeneration) return;
    shown.paragraphs.dispose();
    slot.retired?.paragraphs.dispose();
    slot
      ..snapshot = null
      ..retired = null
      ..needsPrerecord = false;
    try {
      _pictures.invalidate(slot.key);
    } on Object {
      // Cache já descartado.
    }
  }

  void _requestImages(PageContent page) {
    try {
      requestPageImages(page, _images, _dpr);
    } on Object {
      // Pedir imagem não derruba a montagem (o cache já diagnostica).
    }
  }

  int? _globalOf(PageKey key) {
    final index = _paginator.index;
    if (key.spine < 0 || key.spine >= _paginator.chapterCount) return null;
    if (key.local < 0 || key.local >= index.pageCountOf(key.spine)) {
      return null;
    }
    return index.firstPageOfChapter(key.spine) + key.local;
  }

  ui.Size _sizeOf(int n) {
    final config = _paginator.config;
    final height = config.mode == ReadingMode.scroll
        ? _paginator.scrollStripHeightOf(n)
        : config.pageHeight;
    return ui.Size(config.pageWidth, height);
  }

  /// Começa a montagem de [slot] na geração de cor atual, se falta; devolve
  /// o pedido de paleta em andamento, se houver.
  Future<void>? _ensureBuild(_Slot slot) {
    final content = slot.content;
    if (content == null) return null;
    final generation = _colorGeneration;
    if (slot.builder != null && slot.builderGeneration == generation) {
      return null;
    }
    // Pronto, esperando a barreira da vista.
    if (slot.pending?.colorGeneration == generation) return null;
    final snapshot = slot.snapshot;
    if (snapshot != null) {
      // Páginas de uma configuração anterior ficam com o que têm até sair.
      if (slot.key.generation != layoutGeneration) return null;
      if (snapshot.colorGeneration == generation) return null;
    }
    final palette = _paletteOf(content);
    if (palette is Future<void>) return palette;
    _startBuilder(slot, palette as ChapterColors, generation);
    return null;
  }

  void _startBuilder(_Slot slot, ChapterColors colors, int generation) {
    slot.builder?.dispose();
    debugBuiltKeys.add(slot.key);
    debugBuildCount.update(slot.key, (n) => n + 1, ifAbsent: () => 1);
    final builder = PagePaintParagraphsBuilder(
      slot.content!,
      colors,
      fallbackText: _paintContext.fallbackText,
      factory: _factory,
      clock: _clock,
      onJustifyFallback: reportJustifyFallback,
      continuous: _paginator.config.mode == ReadingMode.scroll,
    );
    slot
      ..builder = builder
      ..builderGeneration = generation
      ..builderColors = colors
      ..builderContext = _paintContext;
    // Página sem parágrafos: pronta já.
    if (builder.done) _finish(slot);
  }

  /// A paleta da página na geração atual, ou o `Future` do pedido dela.
  Object _paletteOf(PageContent page) {
    // Nada a pintar: a região de tabela só marca o lugar dela.
    if (page.items.every((i) => i is TableRegionItem)) return _emptyPalette;
    final key = (page.start.spineIndex, page.styleEpoch);
    final generation = _colorGeneration;
    final known = _palettes[key];
    if (known != null && known.generation == generation) return known.colors;
    if (known != null && known.fetching == generation) return known.pending!;
    final entry = known ?? (_palettes[key] = _Palette(_emptyPalette, -2));
    entry.fetching = generation;
    final f = _fetch(key, entry, generation);
    entry.pending = f;
    return f;
  }

  static final ChapterColors _emptyPalette = ChapterColors.empty();

  Future<void> _fetch(_EpochKey key, _Palette entry, int generation) async {
    ChapterColors? colors;
    Object? error;
    try {
      colors = await _source.colors(key.$1, key.$2);
    } on Object catch (e) {
      error = e;
    }
    if (_disposed) return;
    if (entry.fetching == generation) {
      entry
        ..fetching = -1
        ..pending = null;
    }
    if (colors != null) {
      entry
        ..colors = colors
        ..generation = generation;
    } else {
      // Sem a paleta nova: a antiga (do ChapterInput ou de outra geração)
      // serve, e a falha não some em silêncio (salvo o worker fechado ou
      // morto, que o leitor já trata).
      entry.generation = generation;
      final quiet =
          error is BookClosedException ||
          (error is WorkerFailedException && error.fatal);
      if (!quiet && _paletteFailures.add(key)) {
        _report(
          DiagnosticCodes.readerPaintFailed,
          DiagnosticSeverity.warning,
          'Failed to read the palette of chapter ${key.$1} (epoch ${key.$2}) '
          '($error); the pages use the previous one.',
        );
      }
    }
    if (generation != _colorGeneration) return;
    for (final slot in [..._slots.values]) {
      final c = slot.content;
      if (c == null || c.start.spineIndex != key.$1) continue;
      if (c.styleEpoch != key.$2) continue;
      _ensureBuild(slot);
    }
    _schedule();
  }

  void _finish(_Slot slot) {
    final builder = slot.builder!;
    final paragraphs = builder.result;
    slot.builder = null;
    final fresh = PageSnapshot(
      key: slot.key,
      colorGeneration: slot.builderGeneration,
      content: slot.content!,
      colors: slot.builderColors!,
      paragraphs: paragraphs,
      pageSize: slot.pageSize,
      paintContext: slot.builderContext,
    );
    // Troca de tema com outra página montada ainda na geração antiga: o
    // novo espera a barreira (a vista troca inteira). A distante da janela
    // não entra nela: troca já.
    if (!slot.far && (slot.snapshot != null || _colorsWaiting(except: slot))) {
      slot.pending?.paragraphs.dispose();
      slot.pending = fresh;
      _commitColors();
      // Com a barreira armada, as vizinhas que ela espera passam a urgentes.
      _schedule();
      return;
    }
    _swap(slot, fresh);
    // Era a última que a barreira esperava (página nova sem snapshot, que
    // não entra na barreira): solta as que esperavam.
    if (_anyPending()) {
      _commitColors();
      if (!_anyPending()) return;
    }
    _notifyChange();
  }

  void _swap(_Slot slot, PageSnapshot fresh) {
    slot.retired?.paragraphs.dispose();
    slot
      ..retired = slot.snapshot
      ..snapshot = fresh
      // Só a vista na tela não é gravada fora dela.
      ..needsPrerecord = slot.lane != MountLane.current;
  }

  /// Alguma página montada da configuração atual (além de [except]) ainda
  /// mostra uma geração de cor antiga sem ter a nova pronta.
  bool _colorsWaiting({_Slot? except}) {
    for (final slot in _slots.values) {
      if (identical(slot, except) || slot.far) continue;
      if (slot.key.generation != layoutGeneration) continue;
      if (slot.content == null) continue;
      final shown = slot.snapshot;
      if (shown == null) {
        // Página nova ainda montando enquanto outras trocam de tema: entra
        // na barreira (senão apareceria já no tema novo ao lado das
        // antigas).
        if (slot.builder != null && _anyPending(except: slot)) return true;
        continue;
      }
      if (shown.colorGeneration == _colorGeneration) continue;
      if (slot.pending?.colorGeneration == _colorGeneration) continue;
      return true;
    }
    return false;
  }

  bool _anyPending({_Slot? except}) =>
      _slots.values.any((s) => !identical(s, except) && s.pending != null);

  /// Troca de uma vez os snapshots que esperavam a barreira, se nenhuma
  /// página montada falta; um aviso só.
  void _commitColors() {
    if (_disposed || !_anyPending()) return;
    if (_colorsWaiting()) return;
    for (final slot in [..._slots.values]) {
      final fresh = slot.pending;
      if (fresh == null) continue;
      slot.pending = null;
      if (fresh.colorGeneration != _colorGeneration) {
        fresh.paragraphs.dispose();
        continue;
      }
      _swap(slot, fresh);
    }
    _schedule();
    _notifyChange();
  }

  /// Emite em [changes] (síncrono). Quem ouve pode montar de dentro do
  /// aviso, e uma página sem parágrafos fica pronta na hora: o aviso dela
  /// sai logo depois do atual, não dentro dele (o `StreamController`
  /// síncrono não entrega um evento durante outro; Task 25).
  void _notifyChange() {
    if (_changes.isClosed) return;
    if (_notifying) {
      _changeAgain = true;
      return;
    }
    _notifying = true;
    try {
      do {
        _changeAgain = false;
        _changes.add(null);
      } while (_changeAgain && !_changes.isClosed);
    } finally {
      _notifying = false;
    }
  }

  void _drop(_Slot slot) {
    if (identical(_slots[slot.key], slot)) _slots.remove(slot.key);
    if (identical(_leaving[slot.key], slot)) _leaving.remove(slot.key);
    _empty(slot);
  }

  /// Solta o que [slot] tem: conteúdo, parágrafos de pintura e `Picture`.
  void _empty(_Slot slot) {
    if (slot.content != null) _paginator.retain(slot.owner, null);
    slot.builder?.dispose();
    slot.builder = null;
    slot.snapshot?.paragraphs.dispose();
    slot.retired?.paragraphs.dispose();
    slot.pending?.paragraphs.dispose();
    slot
      ..snapshot = null
      ..retired = null
      ..pending = null
      ..content = null
      ..needsPrerecord = false;
    try {
      _pictures.invalidate(slot.key);
    } on Object {
      // Cache já descartado.
    }
  }

  // ---------------------------------------------------------- fatias

  /// Onde a montagem de [s] anda: a vista e a puxada nas urgentes; numa
  /// troca de tema, também as páginas que já mostram a geração de cor
  /// antiga (a barreira espera por elas), salvo as distantes da janela; a
  /// janela nas urgentes à frente; as vizinhas no fundo, nos dois modos
  /// (no ocioso, uma animação contínua do app as seguraria, #53). `null`:
  /// nada a montar.
  _Work? _workOf(_Slot s) {
    if (s.builder == null) return null;
    if (s.urgent) return _Work.urgent;
    if (!s.far && s.key.generation == layoutGeneration) {
      final shown = s.snapshot;
      // Página ainda sem snapshot: entra na barreira se alguma espera.
      if (shown != null
          ? shown.colorGeneration != _colorGeneration
          : _anyPending(except: s)) {
        return _Work.urgent;
      }
    }
    // Janela ou vizinha de uma configuração anterior (o conteúdo já preso
    // segue montando): só no fundo, que não pede quadro.
    if (s.key.generation != layoutGeneration) return _Work.background;
    if (s.lane == MountLane.window) return _Work.ahead;
    return _Work.background;
  }

  void _schedule() {
    if (_disposed || _debugHoldBuilds) return;
    final needed = <_Work>{};
    for (final s in _slots.values) {
      final work = _workOf(s);
      if (work != null) {
        needed.add(work);
      } else if (s.builder == null && s.needsPrerecord) {
        needed.add(_Work.background);
      }
    }
    if (needed.contains(_Work.urgent) && !_urgentQueued) {
      _urgentQueued = true;
      _scheduler.addUrgentWork(_urgentWork);
    }
    if (needed.contains(_Work.ahead) && !_aheadQueued) {
      _aheadQueued = true;
      _scheduler.addUrgentWork(_aheadWork, ahead: true);
    }
    if (needed.contains(_Work.background) && !_backgroundQueued) {
      _backgroundQueued = true;
      _scheduler.addBackgroundWork(_backgroundWork);
    }
  }

  // Cada trabalho decide na hora, pelas páginas montadas agora, o que é
  // dele (`_workOf`): um que ficou na fila do agendador depois de uma
  // [mount] (o foco andou), de uma repaginação ou do [dispose] não monta
  // página que saiu, não busca página no índice novo (só `_acquire` busca,
  // e só na geração atual) e completa com `false` quando não há mais nada
  // dele.
  //
  // Se a fatia lança, o agendador a tira da fila (com `reader.layoutFailed`):
  // a marca de "na fila" cai junto, e o próximo `_schedule` a põe de volta
  // (senão a montagem pararia de vez; Fix round 1 da Task 25).
  Future<bool> _urgentWork(int budgetMicros) async {
    var more = false;
    try {
      more = _work(budgetMicros, _Work.urgent);
    } finally {
      if (!more) _urgentQueued = false;
    }
    // Uma página fora da tela que ficou pronta aqui espera a gravação no
    // fundo; uma que a barreira soltou volta ao trabalho dela.
    _schedule();
    return more;
  }

  Future<bool> _aheadWork(int budgetMicros) async {
    var more = false;
    try {
      // Depois da vista: o agendador roda a fase à frente (4) só depois da
      // da vista (2), com o que sobrou da fatia.
      more = _work(budgetMicros, _Work.ahead);
    } finally {
      if (!more) _aheadQueued = false;
    }
    _schedule();
    return more;
  }

  Future<bool> _backgroundWork(int budgetMicros) async {
    var more = false;
    try {
      more = _work(budgetMicros, _Work.background);
    } finally {
      if (!more) _backgroundQueued = false;
    }
    _schedule();
    return more;
  }

  /// Uma fatia: monta parágrafos das páginas de [kind] (e, nas de fundo,
  /// grava as que estão fora da tela e prontas) até [budget]; a primeira
  /// unidade sempre roda. Devolve se ainda há trabalho deste tipo.
  bool _work(int budget, _Work kind) {
    if (_disposed || _debugHoldBuilds) return false;
    final start = _clock.elapsedMicros;
    var ran = false;
    int left() => budget - (_clock.elapsedMicros - start);
    bool room() => !ran || left() > budget ~/ 4;

    for (final slot in [..._slots.values]) {
      if (_workOf(slot) != kind) continue;
      if (!identical(_slots[slot.key], slot)) continue;
      if (!room()) break;
      final done = slot.builder!.step(math.max(1, left()));
      ran = true;
      if (done) _finish(slot);
      if (_disposed) return false;
    }
    final background = kind == _Work.background;
    if (background) {
      for (final slot in [..._slots.values]) {
        if (!slot.needsPrerecord || slot.builder != null) continue;
        if (!identical(_slots[slot.key], slot)) continue;
        if (!room()) break;
        slot.needsPrerecord = false;
        final s = slot.snapshot;
        if (s != null) {
          try {
            _pictures.prerecord(s, _recordingContext);
          } on Object {
            // A gravação reporta as falhas dela; nada sobe da fatia.
          }
        }
        ran = true;
      }
    }
    // A gravação é sempre do fundo, também a das páginas fora da tela
    // montadas nas urgentes (puxada, janela).
    return _slots.values.any(
      (s) =>
          _workOf(s) == kind ||
          (background && s.builder == null && s.needsPrerecord),
    );
  }

  /// O contexto das gravações fora da tela: a mesma busca de imagem da
  /// página na tela (`pageImageLookup`).
  PagePaintContext get _recordingContext => _recordContext ??= _paintContext
      .copyWith(imageOf: pageImageLookup(_images, _dpr, _paintContext.imageOf));

  // ---------------------------------------------------------- épocas

  Set<_EpochKey> _usedEpochs() => {
    for (final s in [..._slots.values, ..._leaving.values]) ...[
      if (s.content case final c?) (c.start.spineIndex, c.styleEpoch),
      if (s.snapshot?.content case final c?) (c.start.spineIndex, c.styleEpoch),
      if (s.retired?.content case final c?) (c.start.spineIndex, c.styleEpoch),
      if (s.pending?.content case final c?) (c.start.spineIndex, c.styleEpoch),
    ],
  };

  /// Libera no worker as épocas que ninguém mais usa: fora de
  /// `paginator.liveEpochs`, das páginas desta loja (inclusive as que
  /// estão saindo) e das presas pelo agendador, e que não são a mais nova
  /// de cada capítulo (a vigente do provedor) nem uma das últimas
  /// entregues (que podem ainda não ter chegado ao paginador).
  void _collectEpochs() {
    if (_disposed) return;
    final release = _release;
    final live = <int>{
      ..._paginator.liveEpochs,
      for (final (_, e) in _usedEpochs()) e,
      for (final p in _scheduler.heldPages) p.styleEpoch,
      ..._latestEpoch.values,
      ..._recentEpochs,
    };
    final gone = [
      for (final k in _palettes.keys)
        if (!live.contains(k.$2) && _palettes[k]!.pending == null) k,
    ];
    for (final k in gone) {
      _palettes.remove(k);
      release?.call(k.$2);
    }
  }

  void _report(String code, DiagnosticSeverity severity, String message) {
    try {
      _sink.report(
        Diagnostic(severity: severity, code: code, message: message),
      );
    } on Object {
      // Um sink defeituoso não derruba a montagem.
    }
  }
}
