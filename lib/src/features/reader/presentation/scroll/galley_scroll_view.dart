/// Rolagem contínua (SP6 §8.5, §8.14.6; Task 19): um `Scrollable`
/// com um sliver próprio ([RenderGalleyScrollSliver]) que empilha as faixas
/// do modo `scroll` de todos os capítulos.
///
/// - **Extensão:** cada capítulo vale a estimativa até ser paginado e a
///   altura exata depois ([ScrollExtentModel]); uma mudança acima do topo
///   visível volta como `scrollOffsetCorrection`, então o conteúdo na tela
///   não pula.
/// - **Camadas:** cada faixa visível é uma `PictureLayer` própria (sob uma
///   `OffsetLayer` guardada por `PageKey`): rolar só muda o deslocamento e
///   o raster dela é reaproveitado. As camadas do SP7 ([PageOverlay]) são
///   pintadas na gravação da faixa, por baixo e por cima do `Picture` da
///   página, com a [PageGeometry] dela; as marcações ([MarksPainter]), por
///   baixo das camadas de baixo (fundos) e por cima das de cima
///   (sublinhados, seleção). Uma notificação das camadas ou das marcações
///   regrava só a gravação da faixa, não o `Picture` da página.
/// - **Posição:** o topo visível é `positionAtPoint` na faixa do topo
///   (margem esquerda + 1 px, topo da área descoberta + 1 px) e vai para a
///   sessão (`focusScroll`) com as faixas visíveis — a sessão as monta, com
///   as vizinhas, e as pede ao agendador; o capítulo seguinte entra na
///   janela do paginador perto do fim do atual. Uma troca pedida (abertura,
///   `goTo`, repaginação) rola até a linha da âncora e informa o topo com
///   origem `program`; a rolagem do usuário, com `gesture`.
/// - **Área segura** (#88): o `MediaQuery.paddingOf` que chega à vista (a
///   barra de status e a de navegação de um app edge-to-edge sem
///   `SafeArea`) é a parte coberta da área: o texto rola por baixo dela,
///   mas o salto pousa a linha abaixo do recuo de cima, o topo visível é
///   sondado abaixo dele e a sessão não conta o que está sob os recuos como
///   na vista ([ScrollInsets]). Um app com `SafeArea` recebe padding 0.
/// - **Janela** (spec D2): cada relatório leva à sessão a janela pela
///   velocidade ([scrollWindowFor]) — a da atividade da rolagem no
///   arremesso e na rolagem programada; no arraste (cuja atividade informa
///   0), a média pesada pelo tempo dos últimos ~100 ms de quadros
///   ([ScrollVelocity]). Com só a janela mudando, `updateScrollWindow`; a
///   parada (fim da rolagem, ou o dedo parado no arraste) também gera um
///   relatório, que volta a janela ao repouso.
/// - **Destino do arremesso** (spec D6): a física da vista
///   ([_PlanPhysics]) envolve a do app e publica cada simulação nova
///   (arremesso, re-arremesso, `applyNewDimensions`); o relatório seguinte
///   a amostra ([planFling]) e classifica as faixas ([classifyFling]): a
///   sessão monta primeiro o destino (D) e a cauda lenta (T) e nunca as que
///   passam voando (S). O destino num capítulo ainda não posto é pedido
///   como urgente. O plano cai no toque (a atividade deixa de ser
///   balística) e no fim da rolagem; abaixo da velocidade de leitura fica
///   só a janela, ainda sem S.
/// - **Acessibilidade** (§8.10, Task 21): cada faixa visível é um nó de
///   semântica do sliver, com o texto de leitura dela e as imagens com
///   `alt` como filhos. As ações de rolar são da vista, não do
///   `Scrollable` (que fica com `excludeFromSemantics`): o nó de rolagem
///   ([_ScrollAccessibility]) expõe posição, extensão e `scrollUp`/
///   `scrollDown`, que rolam 80% da altura marcando a rolagem como de
///   acessibilidade — o topo dela sai com origem `accessibility`. Um
///   arraste (dedo, polegar da barra de rolagem, roda) nunca é marcado.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/container/domain/models/spine.dart'
    show PageProgressionDirection;
import 'package:galley/src/features/layout/domain/book_paginator.dart'
    show BookPaginator, kSimpleLayoutFontSize;
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/scroll_extent.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart';
import 'package:galley/src/features/reader/domain/chapter_demand.dart';
import 'package:galley/src/features/reader/domain/fling_plan.dart';
import 'package:galley/src/features/reader/domain/scroll_window.dart';
import 'package:galley/src/features/reader/presentation/content_taps.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/scroll/strip_skeleton.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:galley/src/features/reading/presentation/marks_painter.dart';

/// As faixas da rolagem de uma geração de layout: a extensão dos capítulos
/// e quantas faixas cada capítulo paginado tem.
///
/// Os números ficam com a geração: durante uma repaginação o índice do
/// paginador já é o da configuração nova, mas a tela continua desenhando
/// as faixas antigas por estes números.
@internal
final class ScrollStrips {
  /// Faixas da geração [generation], de altura [stripHeight] (a da tela) e
  /// largura [stripWidth], sobre [model].
  ScrollStrips({
    required this.model,
    required this.generation,
    required double stripHeight,
    required this.stripWidth,
  }) : stripHeight = stripHeight.isFinite && stripHeight >= 1
           ? stripHeight
           : 1.0,
       _counts = Int32List(model.chapterCount);

  /// A extensão dos capítulos.
  final ScrollExtentModel model;

  /// A geração da configuração de layout.
  final int generation;

  /// Altura de uma faixa (a última de cada capítulo é mais baixa).
  final double stripHeight;

  /// Largura das faixas.
  final double stripWidth;

  final Int32List _counts;

  /// Faixas do capítulo [spine] (0 enquanto não é exato).
  int countOf(int spine) =>
      spine >= 0 && spine < _counts.length && model.isExact(spine)
      ? _counts[spine]
      : 0;

  /// Guarda que o capítulo [spine] tem [count] faixas.
  void setCount(int spine, int count) {
    if (spine < 0 || spine >= _counts.length) return;
    _counts[spine] = math.max(0, count);
  }

  /// Onde a faixa [key] começa.
  double topOf(PageKey key) =>
      model.offsetOf(key.spine) + key.local * stripHeight;

  /// Altura da faixa [key] (a do paginador: a da tela, exceto a última do
  /// capítulo, que leva o resto).
  double heightOf(PageKey key) => math.max(
    1.0,
    math.min(stripHeight, model.extentOf(key.spine) - key.local * stripHeight),
  );

  /// As faixas que cruzam `[from, to)`, em ordem.
  List<PageKey> stripsIn(double from, double to) {
    final out = <PageKey>[];
    if (!from.isFinite || !to.isFinite || !(to > from)) return out;
    final n = model.chapterCount;
    for (var c = model.locate(from).spine; c < n; c++) {
      final start = model.offsetOf(c);
      if (start >= to) break;
      final count = countOf(c);
      if (count == 0) continue;
      final end = start + model.extentOf(c);
      if (end <= from) continue;
      final a = ((from - start) / stripHeight).floor().clamp(0, count - 1);
      final b = ((math.min(to, end) - start - 1e-6) / stripHeight)
          .floor()
          .clamp(a, count - 1);
      for (var k = a; k <= b; k++) {
        out.add(PageKey(c, k, generation));
      }
    }
    return out;
  }

  /// A faixa paginada mais perto do capítulo [spine]: a última de um
  /// capítulo antes dele ou, sem nenhuma, a primeira de um depois.
  PageKey? nearest(int spine) {
    for (var c = math.min(spine, model.chapterCount - 1); c >= 0; c--) {
      final n = countOf(c);
      if (n > 0) return PageKey(c, n - 1, generation);
    }
    for (var c = math.max(0, spine + 1); c < model.chapterCount; c++) {
      if (countOf(c) > 0) return PageKey(c, 0, generation);
    }
    return null;
  }
}

/// Uma faixa desenhada: a camada guardada e o que ela gravou.
final class _StripLayer {
  final LayerHandle<OffsetLayer> handle = LayerHandle(OffsetLayer());
  PageSnapshot? snapshot;
  ui.Picture? source;
  int overlayEpoch = -1;
  PageGeometry? geometry;

  void dispose() {
    handle.layer = null;
    snapshot = null;
    source = null;
    geometry = null;
  }
}

/// Como uma faixa (ou a área da tela sem faixa) saiu no último `paint`.
enum StripPaint {
  /// Com tinta: a camada do snapshot da faixa.
  ink,

  /// Esqueleto das linhas da faixa (o conteúdo dela já é conhecido).
  exactSkeleton,

  /// Esqueleto genérico (sem o conteúdo: capítulo ainda estimado).
  genericSkeleton,

  /// Só o fundo do tema.
  background,
}

/// O sliver da rolagem contínua: sem filhos; a extensão é a de
/// [ScrollExtentModel.totalExtent] e cada faixa visível é uma camada
/// própria.
///
/// Na `performLayout`: primeiro um salto pedido ([takeJump]); senão, a
/// correção das mudanças acima do topo ([ScrollExtentModel.takeCorrection]);
/// as duas saem como `scrollOffsetCorrection` (o viewport refaz o layout
/// com o deslocamento corrigido, antes de pintar). Depois, a âncora do
/// modelo passa a ser o capítulo do topo e [onLayout] avisa o dono.
///
/// Nada lança no `paint` nem monta parágrafos: só repete os `Picture` do
/// [PagePictureCache] (gravados dos snapshots prontos) e as camadas. Onde
/// falta tinta (faixa sem snapshot, ou área de capítulo ainda estimado sem
/// faixa), com [showPlaceholders], pinta o esqueleto das linhas
/// ([paintStripSkeleton]) no tema do fundo do quadro: exato com o conteúdo
/// da faixa ([contentOf]), genérico sem ele.
final class RenderGalleyScrollSliver extends RenderSliver {
  /// Cria o sliver.
  RenderGalleyScrollSliver({
    this._strips,
    this._snapshotOf,
    this._pictures,
    this._images,
    required PagePaintContext paint,
    this._overlays = const [],
    this._marks,
    double devicePixelRatio = 1.0,
    this.onLayout,
    this.takeJump,
    this._insets = ScrollInsets.zero,
    this._contentOf,
    this._margins = const PageInsets(),
    this._direction = TextDirection.ltr,
  }) : _ownerContext = paint,
       _dpr = devicePixelRatio;

  ScrollStrips? _strips;
  PageSnapshot? Function(PageKey key)? _snapshotOf;
  PagePictureCache? _pictures;
  DecodedImageCache? _images;
  PagePaintContext _ownerContext;
  List<PageOverlay> _overlays;

  /// Os `repaint` ligados por [_listenOverlays], guardados para desligar
  /// exatamente esses: o getter pode devolver um objeto novo a cada leitura.
  List<Listenable> _repaints = const [];
  MarksPainter? _marks;
  double _dpr;
  PagePaintContext? _effective;
  StreamSubscription<String>? _arrivals;
  int _overlayEpoch = 0;

  final Map<PageKey, _StripLayer> _layers = {};
  final Map<PageKey, StripPaint> _stripPaint = {};
  StripPaint? _uncoveredPaint;
  PageContent? Function(PageKey key)? _contentOf;
  bool _showPlaceholders = true;
  PageInsets _margins;
  TextDirection _direction;

  /// A altura de linha do esqueleto genérico: a do corpo
  /// ([bodyLineHeightOf]) da última faixa com conteúdo pintada (só o
  /// número fica, não o conteúdo).
  double _lineHeight = kSimpleLayoutFontSize * 1.5;
  List<PageKey> _visible = const [];
  double _scrollOffset = 0;
  double _viewportExtent = 0;

  String? _language;

  /// A semântica de cada faixa (guardada pelo conteúdo de que veio) e os
  /// nós das faixas e das imagens delas.
  final Map<PageKey, (PageContent, PageSemanticsData?)> _semantics = {};
  final Map<PageKey, SemanticsNode> _stripNodes = {};
  final Map<PageKey, List<SemanticsNode>> _imageNodes = {};
  final Map<PageKey, List<SemanticsNode>> _linkNodes = {};
  PageLinkSemantics? _links;

  /// Chamado ao fim de cada layout (as faixas visíveis mudaram ou não).
  VoidCallback? onLayout;

  /// O deslocamento de um salto pedido (consumido), ou `null` sem salto.
  double? Function()? takeJump;

  /// As faixas da geração na tela.
  ScrollStrips? get strips => _strips;
  set strips(ScrollStrips? value) {
    if (identical(value, _strips)) return;
    _strips = value;
    markNeedsLayout();
  }

  /// O snapshot de cada faixa (o da loja).
  set snapshotOf(PageSnapshot? Function(PageKey key)? value) {
    if (value == _snapshotOf) return;
    _snapshotOf = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  /// O conteúdo de cada faixa (o do slot montado ou o pronto no
  /// paginador), para o esqueleto exato: lido no `paint`, nunca guardado.
  set contentOf(PageContent? Function(PageKey key)? value) {
    if (value == _contentOf) return;
    _contentOf = value;
    markNeedsPaint();
  }

  /// Pinta o esqueleto das linhas onde falta tinta (padrão); desligado, só
  /// o fundo. Trocar só repinta.
  bool get showPlaceholders => _showPlaceholders;
  set showPlaceholders(bool value) {
    if (value == _showPlaceholders) return;
    _showPlaceholders = value;
    markNeedsPaint();
  }

  /// A direção do livro: a barra curta do esqueleto genérico fica do lado
  /// em que a linha começa.
  set textDirection(TextDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsPaint();
  }

  /// As margens da configuração (as do esqueleto genérico).
  set margins(PageInsets value) {
    if (value == _margins) return;
    _margins = value;
    markNeedsPaint();
  }

  /// Cache dos `Picture` das faixas.
  set pictures(PagePictureCache? value) {
    if (identical(value, _pictures)) return;
    _pictures = value;
    _clearLayers();
    markNeedsPaint();
  }

  /// Cache das imagens.
  set images(DecodedImageCache? value) {
    if (identical(value, _images)) return;
    if (attached) _unlistenImages();
    _images = value;
    _effective = null;
    if (attached) _listenImages();
    markNeedsPaint();
  }

  /// Contexto de pintura do dono (tema).
  set paintContext(PagePaintContext value) {
    if (identical(value, _ownerContext)) return;
    _ownerContext = value;
    _effective = null;
    markNeedsPaint();
  }

  /// Camadas do SP7.
  set overlays(List<PageOverlay> value) {
    if (listEquals(value, _overlays)) return;
    if (attached) _unlistenOverlays();
    _overlays = value;
    if (attached) _listenOverlays();
    _overlaysChanged();
  }

  /// Marcações e seleção.
  set marks(MarksPainter? value) {
    if (identical(value, _marks)) return;
    if (attached) _marks?.removeListener(_overlaysChanged);
    _marks = value;
    if (attached) _marks?.addListener(_overlaysChanged);
    _overlaysChanged();
  }

  /// A área coberta pelo sistema no topo e no pé (#88): o capítulo do
  /// topo **visível**, abaixo do recuo de cima, é a âncora das correções
  /// de extensão. Uma mudança refaz o layout (e o topo informado), sem
  /// mover o conteúdo.
  ScrollInsets get insets => _insets;
  ScrollInsets _insets;
  set insets(ScrollInsets value) {
    if (value == _insets) return;
    _insets = value;
    markNeedsLayout();
  }

  /// Densidade de pixels (tamanho em que as imagens são procuradas).
  set devicePixelRatio(double value) {
    if (value == _dpr) return;
    _dpr = value;
    _effective = null;
    markNeedsPaint();
  }

  /// Os links das faixas na semântica.
  set links(PageLinkSemantics? value) {
    if (identical(value, _links)) return;
    if (attached) _links?.removeListener(markNeedsSemanticsUpdate);
    _links = value;
    if (attached) _links?.addListener(markNeedsSemanticsUpdate);
    markNeedsSemanticsUpdate();
  }

  /// Idioma do livro (o do rótulo das faixas).
  set language(String? value) {
    if (value == _language) return;
    _language = value;
    markNeedsSemanticsUpdate();
  }

  /// As faixas visíveis no último layout, em ordem.
  List<PageKey> get visibleStrips => _visible;

  /// O deslocamento de rolagem do último layout.
  double get layoutScrollOffset => _scrollOffset;

  /// A altura visível do último layout.
  double get viewportExtent => _viewportExtent;

  /// Como cada faixa visível saiu no último `paint`, em ordem.
  @visibleForTesting
  Map<PageKey, StripPaint> get debugStripPaint => Map.of(_stripPaint);

  /// Como saiu, no último `paint`, a área pintada que nenhuma faixa cobre
  /// (capítulo ainda estimado), ou `null` sem essa área. A área pintada é
  /// a inteira, inclusive a que fica sob as barras do sistema (#90).
  @visibleForTesting
  StripPaint? get debugUncoveredPaint => _uncoveredPaint;

  /// Os retângulos das faixas visíveis na área da vista.
  List<(PageKey, Rect)> get visibleRects {
    final s = _strips;
    if (s == null) return const [];
    return [
      for (final k in _visible)
        (
          k,
          Rect.fromLTWH(
            0,
            s.topOf(k) - _scrollOffset,
            s.stripWidth,
            s.heightOf(k),
          ),
        ),
    ];
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenImages();
    _listenOverlays();
    _links?.addListener(markNeedsSemanticsUpdate);
  }

  @override
  void detach() {
    _unlistenImages();
    _unlistenOverlays();
    _links?.removeListener(markNeedsSemanticsUpdate);
    super.detach();
  }

  @override
  void dispose() {
    _clearLayers();
    super.dispose();
  }

  void _listenImages() {
    _arrivals = _images?.arrivals.listen(_onArrival);
  }

  void _unlistenImages() {
    unawaited(_arrivals?.cancel());
    _arrivals = null;
  }

  void _listenOverlays() {
    _repaints = [for (final o in _overlays) ?o.repaint];
    for (final r in _repaints) {
      r.addListener(_overlaysChanged);
    }
    _marks?.addListener(_overlaysChanged);
  }

  void _unlistenOverlays() {
    for (final r in _repaints) {
      r.removeListener(_overlaysChanged);
    }
    _repaints = const [];
    _marks?.removeListener(_overlaysChanged);
  }

  void _overlaysChanged() {
    _overlayEpoch++;
    markNeedsPaint();
  }

  /// Uma imagem chegou: os `Picture` com ela saem do cache; a próxima
  /// pintura regrava só as faixas que a usam.
  void _onArrival(String path) {
    try {
      _pictures?.invalidateImage(path);
    } on Object {
      // Cache já descartado.
    }
    markNeedsPaint();
  }

  PagePaintContext get _context {
    final images = _images;
    final owner = _ownerContext;
    if (images == null) return owner;
    return _effective ??= PagePaintContext(
      fallbackBackground: owner.fallbackBackground,
      fallbackText: owner.fallbackText,
      imageOf: pageImageLookup(images, _dpr, owner.imageOf),
      onItemError: owner.onItemError,
    );
  }

  @override
  void performLayout() {
    final s = _strips;
    final constraints = this.constraints;
    if (s == null) {
      _visible = const [];
      _scrollOffset = constraints.scrollOffset;
      _viewportExtent = constraints.remainingPaintExtent;
      geometry = SliverGeometry.zero;
      onLayout?.call();
      return;
    }
    final model = s.model;
    final jump = takeJump?.call();
    if (jump != null) {
      // O salto já conta com a extensão atual: correções antigas não valem.
      model.takeCorrection();
      final max = math.max(
        0.0,
        model.totalExtent - constraints.viewportMainAxisExtent,
      );
      final target = jump.isFinite ? jump.clamp(0.0, max) : 0.0;
      final c = target - constraints.scrollOffset;
      if (c.abs() > 1e-6) {
        geometry = SliverGeometry(scrollOffsetCorrection: c);
        return;
      }
    } else {
      // A âncora vem do deslocamento deste quadro (o usuário pode ter
      // rolado para outro capítulo desde o último layout), no topo
      // visível: o que está sob a barra de status pode ser de um capítulo
      // ainda estimado (o anterior ao do salto), e a mudança dele não pode
      // mover a linha que o leitor vê.
      final c = model.takeCorrectionAt(
        constraints.scrollOffset + _visibleTop(constraints),
      );
      if (c.isFinite && c != 0) {
        // Nunca antes do início.
        final fixed = math.max(c, -constraints.scrollOffset);
        if (fixed.abs() > 1e-9) {
          geometry = SliverGeometry(scrollOffsetCorrection: fixed);
          return;
        }
      }
    }
    final total = model.totalExtent;
    final paintExtent = calculatePaintOffset(constraints, from: 0, to: total);
    final cacheExtent = calculateCacheOffset(constraints, from: 0, to: total);
    geometry = SliverGeometry(
      scrollExtent: total,
      paintExtent: paintExtent,
      maxPaintExtent: total,
      cacheExtent: cacheExtent,
      hasVisualOverflow: true,
    );
    final from = constraints.scrollOffset;
    _scrollOffset = from;
    _viewportExtent = constraints.remainingPaintExtent;
    model.anchor = model.locate(from + _visibleTop(constraints)).spine;
    _visible = s.stripsIn(from, from + paintExtent);
    // As faixas andaram (ou um snapshot chegou): os nós delas mudam.
    markNeedsSemanticsUpdate();
    onLayout?.call();
  }

  /// O topo da área descoberta, abaixo do recuo de cima.
  double _visibleTop(SliverConstraints constraints) =>
      _insets.within(constraints.viewportMainAxisExtent).top;

  // ---------------------------------------------------------- semântica

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true;
  }

  /// A semântica da faixa [key], ou `null` (sem snapshot ou falha).
  PageSemanticsData? _semanticsOf(PageKey key) {
    final content = _snapshotOf?.call(key)?.content;
    if (content == null) return null;
    final cached = _semantics[key];
    if (cached != null && identical(cached.$1, content)) return cached.$2;
    final data = pageSemanticsDataOf(content);
    _semantics[key] = (content, data);
    return data;
  }

  /// Os links de [key] (vazia se a consulta falha: a faixa fica com o nó,
  /// o texto e as imagens).
  List<PageLinkNode> _linksOf(PageKey key) {
    try {
      return _links?.linksOf(key) ?? const [];
    } on Object {
      return const [];
    }
  }

  @override
  void assembleSemanticsNode(
    SemanticsNode node,
    SemanticsConfiguration config,
    Iterable<SemanticsNode> children,
  ) {
    final strips = <SemanticsNode>[];
    final s = _strips;
    final shown = <PageKey>{};
    if (s != null) {
      final locale = localeOfLanguageTag(_language);
      for (final key in _visible) {
        try {
          final data = _semanticsOf(key);
          if (data == null) continue;
          final top = s.topOf(key) - _scrollOffset;
          final strip = _stripNodes[key] ??= SemanticsNode();
          final images = pageImageNodes(
            data,
            locale,
            _imageNodes[key] ?? const [],
            origin: Offset(0, top),
          );
          _imageNodes[key] = images;
          final links = pageLinkNodes(
            _linksOf(key),
            locale,
            data.textDirection,
            _linkNodes[key] ?? const [],
            origin: Offset(0, top),
          );
          _linkNodes[key] = links;
          final stripConfig = SemanticsConfiguration();
          describePageSemantics(stripConfig, data, locale);
          strip
            ..rect = Rect.fromLTWH(0, top, s.stripWidth, s.heightOf(key))
            ..updateWith(
              config: stripConfig,
              childrenInInversePaintOrder: [...images, ...links],
            );
          strips.add(strip);
          shown.add(key);
        } on Object {
          // Nada lança na semântica: a faixa fica sem nó.
        }
      }
    }
    // As faixas que saíram soltam os nós e a semântica guardada.
    _stripNodes.removeWhere((k, _) => !shown.contains(k));
    _imageNodes.removeWhere((k, _) => !shown.contains(k));
    _linkNodes.removeWhere((k, _) => !shown.contains(k));
    _semantics.removeWhere((k, _) => !shown.contains(k));
    node.updateWith(
      config: config,
      childrenInInversePaintOrder: [...children, ...strips],
    );
  }

  @override
  void clearSemantics() {
    super.clearSemantics();
    _stripNodes.clear();
    _imageNodes.clear();
    _linkNodes.clear();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final s = _strips;
    final extent = geometry?.paintExtent ?? 0;
    final used = <PageKey>{};
    _stripPaint.clear();
    _uncoveredPaint = null;
    if (s != null && extent > 0) {
      // O tema da faixa na tela (durante uma troca de tema, as faixas ainda
      // com o snapshot antigo não se misturam com o novo): o do fundo e o
      // do esqueleto.
      var theme = _ownerContext;
      try {
        for (final key in _visible) {
          final shown = _snapshotOf?.call(key)?.paintContext;
          if (shown != null) {
            theme = shown;
            break;
          }
        }
        context.canvas.drawRect(
          offset & Size(constraints.crossAxisExtent, extent),
          Paint()..color = Color(theme.fallbackBackground),
        );
      } on Object {
        // Nada escapa do `paint`.
      }
      // A parte da área pintada coberta pelas faixas visíveis, e os vãos
      // sem faixa (em ordem: as faixas visíveis vêm de cima para baixo).
      final top = _scrollOffset;
      final bottom = top + extent;
      var covered = 0.0;
      var cursor = top;
      final gaps = <(double, double)>[];
      for (final key in _visible) {
        _stripPaint[key] = StripPaint.background;
        try {
          final stripTop = s.topOf(key);
          final stripBottom = stripTop + s.heightOf(key);
          final from = math.max(top, stripTop);
          final to = math.min(bottom, stripBottom);
          if (to > from) covered += to - from;
          if (stripTop > cursor) gaps.add((cursor, math.min(stripTop, bottom)));
          cursor = math.max(cursor, stripBottom);
          final at = offset + Offset(0, stripTop - _scrollOffset);
          final snapshot = _snapshotOf?.call(key);
          final layer = snapshot == null ? null : _layerFor(key, snapshot);
          if (layer != null) {
            used.add(key);
            layer.offset = at;
            context.addLayer(layer);
            _stripPaint[key] = StripPaint.ink;
            _learnLineHeight(snapshot!.content);
            continue;
          }
          if (!_showPlaceholders) continue;
          final content = snapshot?.content ?? _contentOf?.call(key);
          paintStripSkeleton(
            context.canvas,
            at & Size(s.stripWidth, s.heightOf(key)),
            content,
            theme: theme,
            margins: _margins,
            lineHeight: _lineHeight,
            textDirection: _direction,
          );
          _stripPaint[key] = content == null
              ? StripPaint.genericSkeleton
              : StripPaint.exactSkeleton;
          if (content != null) _learnLineHeight(content);
        } on Object {
          // Uma faixa que falha fica com o fundo.
        }
      }
      if (cursor < bottom) gaps.add((cursor, bottom));
      if (extent - covered > 0.5) {
        _uncoveredPaint = StripPaint.background;
        if (_showPlaceholders) {
          try {
            for (final (from, to) in gaps) {
              _paintGap(context.canvas, offset, from, to, theme);
            }
            _uncoveredPaint = StripPaint.genericSkeleton;
          } on Object {
            // O vão que falha fica com o fundo.
          }
        }
      }
    }
    // As faixas que saíram da tela soltam a camada.
    for (final key in [..._layers.keys]) {
      if (!used.contains(key)) _layers.remove(key)!.dispose();
    }
  }

  /// A altura da 1ª linha de [content] passa a ser a do esqueleto
  /// genérico.
  void _learnLineHeight(PageContent content) {
    try {
      final h = bodyLineHeightOf(content);
      if (h != null) _lineHeight = h;
    } on Object {
      // Fica a anterior.
    }
  }

  /// O esqueleto genérico no vão sem faixa `[from, to)` (deslocamentos de
  /// rolagem): as barras ficam presas ao conteúdo (a grade dos grupos de
  /// barras parte do início da rolagem), não à tela, e o vão as recorta.
  void _paintGap(
    Canvas canvas,
    Offset offset,
    double from,
    double to,
    PagePaintContext theme,
  ) {
    if (to - from <= 0.5) return;
    final group = _lineHeight * kSkeletonGroup;
    final start = group > 0 && group.isFinite
        ? (from / group).floorToDouble() * group
        : from;
    final width = constraints.crossAxisExtent;
    final clip = Rect.fromLTRB(
      offset.dx,
      offset.dy + from - _scrollOffset,
      offset.dx + width,
      offset.dy + to - _scrollOffset,
    );
    canvas
      ..save()
      ..clipRect(clip);
    try {
      paintStripSkeleton(
        canvas,
        Rect.fromLTRB(
          offset.dx,
          offset.dy + start - _scrollOffset,
          offset.dx + width,
          clip.bottom,
        ),
        null,
        theme: theme,
        margins: PageInsets(left: _margins.left, right: _margins.right),
        lineHeight: _lineHeight,
        textDirection: _direction,
      );
    } finally {
      canvas.restore();
    }
  }

  /// A camada da faixa [key] com [snapshot]: a guardada, se nada mudou
  /// (mesmo snapshot, mesmo `Picture` no cache, camadas do SP7 iguais);
  /// senão, regravada.
  OffsetLayer? _layerFor(PageKey key, PageSnapshot snapshot) {
    final pictures = _pictures;
    if (pictures == null) return null;
    final entry = _layers[key] ??= _StripLayer();
    ui.Picture? source;
    try {
      source = pictures.pictureFor(snapshot, _context);
    } on Object catch (e) {
      _report(snapshot, e, 'gravação');
    }
    final layer = entry.handle.layer!;
    if (source != null &&
        identical(entry.snapshot, snapshot) &&
        identical(entry.source, source) &&
        entry.overlayEpoch == _overlayEpoch) {
      return layer;
    }
    final geometry = identical(entry.snapshot?.content, snapshot.content)
        ? entry.geometry ??= pageGeometryOf(snapshot.content)
        : pageGeometryOf(snapshot.content);
    final size = snapshot.pageSize;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    try {
      canvas.clipRect(Offset.zero & size);
      paintPageBackground(
        canvas,
        size,
        snapshot.colors,
        snapshot.paintContext ?? _ownerContext,
      );
      _paintMarks(canvas, snapshot, below: true);
      _paintOverlays(canvas, snapshot, geometry, above: false);
      if (source != null) canvas.drawPicture(source);
      _paintOverlays(canvas, snapshot, geometry, above: true);
      _paintMarks(canvas, snapshot, below: false);
    } on Object catch (e) {
      _report(snapshot, e, 'faixa');
    }
    final picture = recorder.endRecording();
    final pictureLayer = PictureLayer(Offset.zero & size)
      ..picture = picture
      ..isComplexHint = true;
    layer
      ..removeAllChildren()
      ..append(pictureLayer);
    entry
      ..snapshot = snapshot
      ..source = source
      ..overlayEpoch = _overlayEpoch
      ..geometry = geometry;
    return layer;
  }

  void _paintOverlays(
    Canvas canvas,
    PageSnapshot s,
    PageGeometry geometry, {
    required bool above,
  }) {
    for (final o in _overlays) {
      if (o.aboveText != above) continue;
      final depth = canvas.getSaveCount();
      canvas.save();
      try {
        o.paint(canvas, s.pageSize, geometry);
      } on Object catch (e) {
        _report(s, e, 'camada ${o.runtimeType}');
      } finally {
        canvas.restoreToCount(depth);
      }
    }
  }

  void _paintMarks(Canvas canvas, PageSnapshot s, {required bool below}) {
    final marks = _marks;
    if (marks == null) return;
    final depth = canvas.getSaveCount();
    canvas.save();
    try {
      final range = drawnRangeOf(s.content);
      if (range == null) return;
      marks.paint(canvas, s.content, range.start, range.end, below: below);
    } on Object catch (e) {
      _report(s, e, 'marcações');
    } finally {
      canvas.restoreToCount(depth);
    }
  }

  void _report(PageSnapshot s, Object error, String where) {
    try {
      _pictures?.reportPaintFailure(
        s.key,
        s.colorGeneration,
        error,
        where: where,
      );
    } on Object {
      // Reportar não derruba a pintura.
    }
  }

  void _clearLayers() {
    for (final l in _layers.values) {
      l.dispose();
    }
    _layers.clear();
  }
}

/// O nó de semântica da rolagem: o `_RenderScrollSemantics` do
/// `Scrollable` sem o arraste simulado — as ações chamam [onScroll]
/// (`true` = para a frente), que sabe que a rolagem é de acessibilidade.
class _ScrollAccessibility extends SingleChildRenderObjectWidget {
  const _ScrollAccessibility({
    super.key,
    required this.position,
    required this.onScroll,
    super.child,
  });

  final ScrollPosition position;
  final void Function(ScrollPosition position, bool forward) onScroll;

  @override
  _RenderScrollAccessibility createRenderObject(BuildContext context) =>
      _RenderScrollAccessibility(position, onScroll);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderScrollAccessibility renderObject,
  ) {
    renderObject
      ..position = position
      ..onScroll = onScroll;
  }
}

final class _RenderScrollAccessibility extends RenderProxyBox {
  _RenderScrollAccessibility(this._position, this.onScroll) {
    _position.addListener(markNeedsSemanticsUpdate);
  }

  ScrollPosition _position;
  set position(ScrollPosition value) {
    if (identical(value, _position)) return;
    _position.removeListener(markNeedsSemanticsUpdate);
    _position = value;
    _position.addListener(markNeedsSemanticsUpdate);
    markNeedsSemanticsUpdate();
  }

  void Function(ScrollPosition position, bool forward) onScroll;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
    final p = _position;
    if (!p.hasPixels || !p.haveDimensions) return;
    config
      ..scrollPosition = p.pixels
      ..scrollExtentMax = p.maxScrollExtent
      ..scrollExtentMin = p.minScrollExtent;
    // Eixo para baixo: `scrollUp` avança (o mapeamento do `ScrollPosition`).
    if (p.pixels < p.maxScrollExtent) {
      config.onScrollUp = () => onScroll(p, true);
    }
    if (p.pixels > p.minScrollExtent) {
      config.onScrollDown = () => onScroll(p, false);
    }
  }

  @override
  void dispose() {
    _position.removeListener(markNeedsSemanticsUpdate);
    super.dispose();
  }
}

/// Testes: o salto e o topo de [state] (de uma [GalleyScrollView]) passam
/// a não achar (ou voltam a achar) o conteúdo da faixa.
@visibleForTesting
void debugHideStripContent(State<GalleyScrollView> state, bool hide) {
  (state as _GalleyScrollViewState)
    .._debugHideContent = hide
    // O conteúdo da tela muda: o próximo aviso da loja refaz o layout.
    .._shown = const [];
}

/// Testes: a loja avisou que um snapshot ficou pronto.
@visibleForTesting
void debugPagesChanged(State<GalleyScrollView> state) {
  (state as _GalleyScrollViewState)._onPages();
}

/// O widget do sliver.
class _GalleyScrollSliver extends LeafRenderObjectWidget {
  const _GalleyScrollSliver({
    super.key,
    required this.strips,
    required this.snapshotOf,
    required this.pictures,
    required this.images,
    required this.paint,
    required this.overlays,
    required this.marks,
    required this.onLayout,
    required this.takeJump,
    required this.language,
    required this.links,
    required this.insets,
    required this.contentOf,
    required this.margins,
    required this.textDirection,
    required this.showPlaceholders,
  });

  final ScrollStrips? strips;
  final PageSnapshot? Function(PageKey key) snapshotOf;
  final PageContent? Function(PageKey key) contentOf;
  final PageInsets margins;
  final TextDirection textDirection;
  final bool showPlaceholders;
  final PagePictureCache? pictures;
  final DecodedImageCache? images;
  final PagePaintContext paint;
  final List<PageOverlay> overlays;
  final MarksPainter? marks;
  final VoidCallback onLayout;
  final double? Function() takeJump;
  final String? language;
  final PageLinkSemantics? links;
  final ScrollInsets insets;

  @override
  RenderGalleyScrollSliver createRenderObject(BuildContext context) =>
      RenderGalleyScrollSliver(
          strips: strips,
          snapshotOf: snapshotOf,
          pictures: pictures,
          images: images,
          paint: paint,
          overlays: overlays,
          marks: marks,
          devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
          onLayout: onLayout,
          takeJump: takeJump,
          insets: insets,
          contentOf: contentOf,
          margins: margins,
          direction: textDirection,
        )
        ..language = language
        ..links = links
        ..showPlaceholders = showPlaceholders;

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGalleyScrollSliver renderObject,
  ) {
    renderObject
      ..strips = strips
      ..snapshotOf = snapshotOf
      ..pictures = pictures
      ..images = images
      ..paintContext = paint
      ..overlays = overlays
      ..marks = marks
      ..devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0
      ..onLayout = onLayout
      ..takeJump = takeJump
      ..language = language
      ..links = links
      ..insets = insets
      ..contentOf = contentOf
      ..margins = margins
      ..textDirection = textDirection
      ..showPlaceholders = showPlaceholders;
  }
}

/// A vista de rolagem contínua do [controller] (interna: o `GalleyReader`
/// a usa no modo `scroll`). Não mede a área (quem a usa chama
/// `attachViewport`).
@internal
class GalleyScrollView extends StatefulWidget {
  /// Cria a vista.
  const GalleyScrollView({
    super.key,
    required this.controller,
    this.overlays = const [],
    this.onTap,
    this.selection,
    this.showTextPlaceholders = true,
  });

  /// O controller do livro.
  final GalleyController controller;

  /// Os gestos de seleção do leitor: a vista lhes dá a posição de rolagem
  /// (a autorrolagem da alça).
  final SelectionGestures? selection;

  /// Camadas do SP7, pintadas em cada faixa.
  final List<PageOverlay> overlays;

  /// Toque na vista, na posição local (o app decide barras e menus).
  final ValueChanged<Offset>? onTap;

  /// O esqueleto das linhas onde falta tinta
  /// (`GalleyReader.showTextPlaceholders`): trocar só repinta.
  final bool showTextPlaceholders;

  @override
  State<GalleyScrollView> createState() => _GalleyScrollViewState();
}

/// A física da vista (spec D6): a do app (o pai, pelo [applyTo]), que só
/// publica em [onSimulation] cada simulação balística que cria, com a
/// posição de onde ela parte (`null` sem simulação). Chamada também no
/// layout (`applyNewDimensions`): quem ouve só guarda.
final class _PlanPhysics extends ScrollPhysics {
  const _PlanPhysics({super.parent, required this.onSimulation});

  final void Function(Simulation? simulation, ScrollMetrics position)
  onSimulation;

  @override
  _PlanPhysics applyTo(ScrollPhysics? ancestor) =>
      _PlanPhysics(parent: buildParent(ancestor), onSimulation: onSimulation);

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final simulation = super.createBallisticSimulation(position, velocity);
    onSimulation(simulation, position);
    return simulation;
  }
}

/// Uma simulação nova a planejar: ela e a posição e os limites da rolagem
/// no instante em que foi criada.
typedef _PendingFling = ({
  Simulation simulation,
  double start,
  double min,
  double max,
});

/// O plano do arremesso em chaves, com a velocidade de leitura com que foi
/// classificado e os capítulos do destino.
typedef _ViewPlan = ({
  FlingTargets targets,
  double readingSpeed,
  List<int> destinationSpines,
});

/// A pausa sem rolagem nova depois do fim de uma rolagem do usuário até a
/// posição assentar: a roda do mouse, a repetição de tecla e a
/// autorrolagem da alça notificam um início e um fim por passo, e cada
/// passo não pode virar um `PositionSettled`.
const Duration _kScrollSettleDelay = Duration(milliseconds: 200);

class _GalleyScrollViewState extends State<GalleyScrollView> {
  late ReaderEngine _engine;
  ReaderSession? _session;
  StreamSubscription<void>? _pagesSub;
  StreamSubscription<void>? _layoutSub;
  final GlobalKey _sliverKey = GlobalKey();
  final GlobalKey _semanticsKey = GlobalKey();

  ScrollStrips? _strips;

  /// Um salto até a âncora da sessão está pedido.
  bool _jump = false;

  /// O próximo topo informado vem de um salto (origem `program`).
  bool _program = false;

  /// A rolagem em curso (ou a última) veio de uma ação de acessibilidade.
  bool _accessibility = false;

  /// Uma rolagem está em curso (entre o início e o fim notificados).
  bool _scrolling = false;

  /// O último toque parou uma rolagem em andamento (arremesso ou
  /// animação): o toque dele só para, não chega ao `onTap`.
  bool _stoppedFling = false;

  /// Uma rolagem em andamento acabou na entrega do evento de ponteiro em
  /// curso (o `hold` do toque que a parou). Vale só até o fim dessa
  /// entrega (microtarefa): o fim natural de um arremesso, num quadro, não
  /// chega ao toque seguinte.
  bool _endedNow = false;

  /// O usuário rolou (início ou passo de rolagem notificado) desde o
  /// último topo informado.
  bool _userMoved = false;

  /// A origem do último topo informado: um relayout sem interação (um
  /// capítulo ficando exato, a área mudando) que refina a posição herda a
  /// origem do movimento que a causou, em vez de inventar um gesto.
  PageChangeOrigin _lastOrigin = PageChangeOrigin.program;

  /// Uma ação de rolar da semântica está rolando agora (o início de
  /// rolagem notificado dentro dela é de acessibilidade).
  bool _semanticsScroll = false;

  /// Um repouso a assentar (a pausa depois de uma rolagem do usuário, ou
  /// um salto): o próximo relatório fora de rolagem e com o topo exato (a
  /// faixa do topo com conteúdo) assenta a posição.
  bool _settleDue = false;

  /// A pausa depois da última rolagem do usuário ([_kScrollSettleDelay]).
  Timer? _settleTimer;

  /// A pausa acabou com a alça da seleção segura: o repouso sai ao soltar.
  bool _settleHeld = false;

  /// A velocidade do arraste pelos quadros (a `DragScrollActivity`
  /// informa 0).
  final ScrollVelocity _dragVelocity = ScrollVelocity();

  /// Arraste sem quadro novo (o dedo parado): a velocidade não envelhece
  /// sem amostra, então depois de [kDragVelocityWindow] sem relatório ela
  /// é zerada e sai um relatório (a janela volta ao repouso).
  Timer? _dragStillTimer;

  /// A física da vista (a do app envolvida): publica as simulações.
  late final _PlanPhysics _physics = _PlanPhysics(onSimulation: _onSimulation);

  /// A simulação nova ainda não planejada (o relatório seguinte a planeja).
  _PendingFling? _pendingFling;

  /// O plano do arremesso em curso, ou `null`.
  _ViewPlan? _plan;

  /// O último topo e as faixas informados à sessão.
  DocumentPosition? _reported;
  List<PageKey> _reportedKeys = const [];
  bool _reportScheduled = false;

  /// Testes: o salto e o topo não acham o conteúdo da faixa (como um
  /// capítulo que voltou do cache sem página pronta).
  bool _debugHideContent = false;

  /// A área segura do `MediaQuery` (lida a cada build): o recuo de cima e o
  /// de baixo da área, cobertos pelo sistema.
  ScrollInsets _insets = ScrollInsets.zero;

  /// A posição de rolagem do `Scrollable` (a que os gestos de seleção
  /// receberam).
  ScrollPosition? _position;

  RenderGalleyScrollSliver? get _render =>
      _sliverKey.currentContext?.findRenderObject()
          as RenderGalleyScrollSliver?;

  @override
  void initState() {
    super.initState();
    _attach();
    widget.selection?.addListener(_onSelection);
  }

  @override
  void didUpdateWidget(GalleyScrollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _detach();
      _attach();
    }
    if (!identical(oldWidget.selection, widget.selection)) {
      oldWidget.selection?.removeListener(_onSelection);
      widget.selection?.addListener(_onSelection);
      _onSelection();
    }
  }

  @override
  void dispose() {
    // Fora da árvore: nada desta vista segue na tela para os ganchos.
    _session?.clearViewGeometry();
    final selection = widget.selection;
    if (selection != null && identical(selection.scrollPosition, _position)) {
      selection.scrollPosition = null;
    }
    selection?.removeListener(_onSelection);
    _detach();
    super.dispose();
  }

  void _attach() {
    _engine = readerEngineOf(widget.controller);
    _engine.addListener(_onEngine);
    widget.controller.addListener(_sync);
    _bind();
  }

  void _detach() {
    _engine.removeListener(_onEngine);
    widget.controller.removeListener(_sync);
    _unbind();
  }

  void _unbind() {
    unawaited(_pagesSub?.cancel());
    unawaited(_layoutSub?.cancel());
    _pagesSub = _layoutSub = null;
    _session = null;
    _strips = null;
    _jump = _program = _accessibility = _scrolling = _userMoved = false;
    _cancelSettle();
    _resetVelocity();
    _dropPlan();
    _lastOrigin = PageChangeOrigin.program;
    _reported = null;
    _reportedKeys = const [];
  }

  /// Liga a vista à sessão do livro aberto (ou a nenhuma).
  void _bind() {
    final session = _engine.session;
    if (identical(session, _session)) return;
    _unbind();
    _session = session;
    session?.scrollInsets = _insets;
    final pages = _engine.pages;
    if (session != null && pages != null) {
      _pagesSub = pages.changes.listen((_) => _onPages());
      _layoutSub = _engine.layoutChanges.listen((_) => _sync());
    }
    _sync();
  }

  void _onEngine() {
    if (!mounted) return;
    _bind();
    // Caches e contexto de pintura vão no widget do sliver.
    setState(() {});
  }

  void _onPages() {
    _sync();
    // Um snapshot da tela mudou: repinta e refaz o topo (o conteúdo da
    // faixa do topo pode ter chegado agora). Uma faixa fora da tela (a
    // janela, as ±1 montadas no fundo com o leitor parado) não pede
    // quadro: só entra no layout de quando aparecer.
    final render = _render;
    if (render == null) return;
    if (_jump || _shownChanged(render)) render.markNeedsLayout();
  }

  /// Os snapshots das faixas pintadas no último layout (a área inteira,
  /// inclusive sob a barra de status, #90).
  List<(PageKey, PageSnapshot?)> _shown = const [];

  void _recordShown(RenderGalleyScrollSliver render) {
    final pages = _engine.pages;
    _shown = [for (final k in render.visibleStrips) (k, pages?.snapshotOf(k))];
  }

  /// Alguma faixa pintada ganhou ou trocou de snapshot desde o último
  /// layout (sem faixa pintada, como só capítulos estimados na tela: sim).
  bool _shownChanged(RenderGalleyScrollSliver render) {
    if (_shown.isEmpty || render.visibleStrips.isEmpty) return true;
    final pages = _engine.pages;
    for (final (k, snapshot) in _shown) {
      if (!identical(pages?.snapshotOf(k), snapshot)) return true;
    }
    return false;
  }

  /// Lê a extensão do paginador para o modelo da geração atual e percebe
  /// as trocas pedidas (abertura, `goTo`, repaginação).
  void _sync() {
    if (!mounted) return;
    _bind();
    final session = _session;
    final paginator = _engine.paginator;
    final pages = _engine.pages;
    if (session == null || paginator == null || pages == null) {
      if (_strips != null) {
        _strips = null;
        _render?.strips = null;
      }
      return;
    }
    // Repaginando: o índice já é o da configuração nova; a tela fica com
    // as faixas antigas até a sessão trocar de geração.
    if (pages.layoutGeneration != session.generation) return;
    // Trocando de modo (paginado → rolagem): espera a geração da rolagem.
    if (paginator.config.mode != ReadingMode.scroll) return;
    var strips = _strips;
    var changed = false;
    var fresh = false;
    if (strips == null || strips.generation != session.generation) {
      final config = paginator.config;
      strips = _strips = ScrollStrips(
        model: ScrollExtentModel(
          chapterCount: paginator.chapterCount,
          viewportHeight: config.pageHeight,
        ),
        generation: session.generation,
        stripHeight: config.pageHeight,
        stripWidth: config.pageWidth,
      );
      _reported = null;
      _reportedKeys = const [];
      // O plano é das faixas da geração velha.
      _dropPlan();
      changed = true;
      fresh = true;
      _render?.strips = strips;
    }
    final model = strips.model;
    final index = paginator.index;
    final count = math.min(model.chapterCount, paginator.chapterCount);
    for (var c = 0; c < count; c++) {
      final exact = paginator.scrollExtentOf(c);
      if (exact != null) {
        strips.setCount(c, index.pageCountOf(c));
        changed = model.setExact(c, exact) || changed;
      } else {
        final estimate = paginator.estimatedPagesOf(c);
        if (estimate > 0) {
          changed =
              model.setEstimate(c, estimate * strips.stripHeight) || changed;
        }
      }
    }
    // O preenchimento do modelo novo não é mudança da tela: sem correção no
    // primeiro layout da geração.
    if (fresh) model.takeCorrection();
    // Uma troca pedida: a âncora não é mais o topo que esta vista informou.
    final current = session.currentPage;
    if (current != null &&
        current.generation == strips.generation &&
        session.anchor != _reported &&
        !_jump) {
      _jump = true;
      _reported = session.anchor;
      _reportedKeys = const [];
      // O salto não é arraste: a velocidade medida até aqui não vale mais;
      // o destino do arremesso também não (o salto refaz a simulação).
      _resetVelocity();
      _dropPlan();
      changed = true;
    }
    if (changed) _render?.markNeedsLayout();
  }

  /// O deslocamento do salto pedido (a linha da âncora no topo da área
  /// descoberta, [scrollLanding]), ou `null` sem salto (ou sem a página da
  /// âncora ainda).
  double? _takeJump() {
    if (!_jump) return null;
    final session = _session;
    final strips = _strips;
    final pages = _engine.pages;
    if (session == null || strips == null || pages == null) return null;
    final key = session.currentPage;
    if (key == null || key.generation != strips.generation) return null;
    if (!strips.model.isExact(key.spine)) return null;
    final content = _debugHideContent
        ? null
        : pages.snapshotOf(key)?.content ?? _pageOf(key);
    // Sem o conteúdo da faixa ainda (capítulo que voltou do cache): o
    // salto espera — `_onPages` refaz o layout quando o snapshot chega.
    if (content == null) return null;
    _jump = false;
    _program = true;
    final top = strips.topOf(key);
    final insets = _insets.within(strips.stripHeight);
    // Antes de todo o conteúdo da faixa (o começo da seção, um elemento no
    // vão entre duas faixas): o topo dela, com a margem de cima.
    if (_leads(content, key, session.anchor)) {
      return scrollLanding(top, insets);
    }
    final line = _lineTop(content, session.anchor);
    return scrollLanding(line == null ? top : top + line, insets);
  }

  /// [p] vem antes de todo o conteúdo de [page] (a faixa [key]) e é dela —
  /// a página que o mostra é a da próxima posição mostrada: o começo da
  /// seção (nós sem texto antes do primeiro) ou um elemento no vão entre
  /// esta faixa e a anterior. Não vale para uma posição mostrada numa
  /// faixa anterior (o resto de um parágrafo que atravessa faixas).
  bool _leads(PageContent page, PageKey key, DocumentPosition p) {
    if (p.spineIndex != key.spine || !(p < page.start)) return false;
    final paginator = _engine.paginator;
    if (paginator == null) return false;
    final global = paginator.index.firstPageOfChapter(key.spine) + key.local;
    return paginator.pageOf(p) == global;
  }

  /// O topo da linha de [p] em [page], ou `null` se ela não aparece ali.
  static double? _lineTop(PageContent page, DocumentPosition p) {
    final rects = _lineRects(page, p);
    if (rects.isEmpty) return null;
    return rects.map((r) => r.top).reduce(math.min);
  }

  /// As caixas de [p] em [page]: as do caractere em [p] ou, sem caixa
  /// própria (fim do nó, espaço colapsado), as da primeira linha do resto
  /// do nó — só se [p] não vem antes da página: de uma página anterior do
  /// mesmo nó, o resto dele cobriria cada linha desta. Num nó de elemento
  /// (sem texto próprio: o texto dele é dos nós seguintes) ou com [lead]
  /// ([p] antes de todo o conteúdo da página, ver [_leads]), as da
  /// primeira linha do conteúdo depois de [p] na página.
  static List<LayoutRect> _lineRects(
    PageContent page,
    DocumentPosition p, {
    bool lead = false,
  }) {
    final spine = p.spineIndex;
    final rects = rectsForRange(
      page,
      p,
      DocumentPosition(spine, p.node, p.offset + 1),
    );
    if (rects.isNotEmpty || (p < page.start && !lead)) return rects;
    var rest = rectsForRange(page, p, DocumentPosition(spine, p.node + 1, 0));
    if (rest.isEmpty && (p.offset == 0 || lead)) {
      rest = rectsForRange(page, p, DocumentPosition(spine + 1, 0, 0));
    }
    if (rest.isEmpty) return rest;
    // Só a linha de cima: o resto inteiro casaria com qualquer linha dele.
    final first = rest.reduce((a, b) => b.top < a.top ? b : a);
    return [
      for (final r in rest)
        if (r.top < first.bottom && r.bottom > first.top) r,
    ];
  }

  PageContent? _pageOf(PageKey key) {
    final paginator = _engine.paginator;
    if (paginator == null) return null;
    final index = paginator.index;
    if (key.spine < 0 || key.spine >= paginator.chapterCount) return null;
    if (key.local < 0 || key.local >= index.pageCountOf(key.spine)) {
      return null;
    }
    try {
      return paginator.pageIfReady(
        index.firstPageOfChapter(key.spine) + key.local,
      );
    } on Object {
      return null;
    }
  }

  PageSnapshot? _snapshotOf(PageKey key) => _engine.pages?.snapshotOf(key);

  /// O conteúdo de [key] para o esqueleto exato: o do slot montado ou o
  /// pronto no paginador (lido no `paint`, nunca guardado).
  PageContent? _contentOf(PageKey key) =>
      _debugHideContent ? null : _engine.pages?.contentOf(key) ?? _pageOf(key);

  void _onLayout() {
    final render = _render;
    if (render != null) _recordShown(render);
    if (_reportScheduled) return;
    _reportScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _reportScheduled = false;
      if (mounted) _report();
    });
  }

  /// A atividade da rolagem agora (arraste, arremesso, animação, parada).
  ScrollActivity? get _activity {
    final position = _position;
    if (position == null || !position.hasPixels) return null;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    return position.activity;
  }

  /// A janela pela velocidade da rolagem agora (positiva para baixo): a
  /// da atividade fora do arraste; no arraste, a média dos últimos quadros,
  /// com a amostra deste (o deslocamento do último layout).
  ({ScrollWindow window, double velocity}) _windowNow(
    RenderGalleyScrollSliver render,
    ScrollStrips strips,
  ) {
    final activity = _activity;
    if (activity is! DragScrollActivity) {
      _resetVelocity();
      final velocity = activity?.velocity ?? 0;
      return (
        window: scrollWindowFor(velocity, stripHeight: strips.stripHeight),
        velocity: velocity,
      );
    }
    _dragVelocity.add(
      SchedulerBinding.instance.currentFrameTimeStamp,
      render.layoutScrollOffset,
    );
    final velocity = _dragVelocity.pxPerSecond;
    final window = scrollWindowFor(velocity, stripHeight: strips.stripHeight);
    _dragStillTimer?.cancel();
    // Só em movimento: parado, o relatório do dedo parado não arma outro
    // (senão um quadro a cada intervalo com o dedo pousado).
    _dragStillTimer = window == kRestingWindow
        ? null
        : Timer(kDragVelocityWindow, _onDragStill);
    // Parado (o dedo pousado): velocidade 0, como a janela.
    return (
      window: window,
      velocity: window == kRestingWindow ? 0.0 : velocity,
    );
  }

  /// A física criou uma simulação (ou nenhuma): ela substitui o plano.
  /// Pode vir no layout: só guarda; o próximo relatório planeja.
  void _onSimulation(Simulation? simulation, ScrollMetrics position) {
    _plan = null;
    _pendingFling = simulation == null || !position.hasPixels
        ? null
        : (
            simulation: simulation,
            start: position.pixels,
            min: position.minScrollExtent,
            max: position.maxScrollExtent,
          );
  }

  void _dropPlan() {
    _plan = null;
    _pendingFling = null;
  }

  /// O plano do arremesso para a sessão agora: com a atividade balística,
  /// o da simulação vigente (planejada aqui na 1ª vez); abaixo da
  /// velocidade de leitura, só S (a janela da D2 fora das faixas que
  /// passaram voando). Fora da inércia (toque, arraste, parada), nenhum.
  FlingTargets? _flingNow(
    RenderGalleyScrollSliver render,
    ScrollStrips strips,
    double velocity,
  ) {
    if (_activity is! BallisticScrollActivity) {
      _dropPlan();
      return null;
    }
    final pending = _pendingFling;
    if (pending != null) {
      _pendingFling = null;
      _plan = _planOf(pending, render, strips);
    }
    final plan = _plan;
    if (plan == null) return null;
    if (velocity.abs() < plan.readingSpeed) {
      return (
        destination: const <PageKey>[],
        tail: const <PageKey>[],
        flying: plan.targets.flying,
      );
    }
    return plan.targets;
  }

  /// Amostra [fling] e classifica as faixas do caminho (só as dos
  /// capítulos exatos: a área estimada não tem faixa).
  _ViewPlan? _planOf(
    _PendingFling fling,
    RenderGalleyScrollSliver render,
    ScrollStrips strips,
  ) {
    final extent = render.viewportExtent;
    if (!(extent > 0)) return null;
    final simulation = fling.simulation;
    final FlingPlan plan;
    try {
      plan = planFling(
        start: fling.start,
        x: simulation.x,
        isDone: simulation.isDone,
        minExtent: math.min(fling.min, fling.max),
        maxExtent: fling.max,
      );
    } on Object {
      return null;
    }
    final lo = math.min(plan.start, plan.end);
    final hi = math.max(plan.start, plan.end) + extent;
    final keys = strips.stripsIn(lo, hi);
    final spans = [
      for (final k in keys)
        (top: strips.topOf(k), bottom: strips.topOf(k) + strips.heightOf(k)),
    ];
    final speed = readingSpeedFor(extent);
    final c = classifyFling(
      plan,
      spans,
      viewportExtent: extent,
      readingSpeed: speed,
    );
    final model = strips.model;
    final first = model.locate(plan.end).spine;
    final last = math.max(
      first,
      model.locate(math.max(plan.end, plan.end + extent - 1e-6)).spine,
    );
    return (
      targets: (
        destination: List.unmodifiable([
          for (final i in c.destination) keys[i],
        ]),
        tail: List.unmodifiable([for (final i in c.tail) keys[i]]),
        flying: Set.unmodifiable({for (final i in c.flying) keys[i]}),
      ),
      readingSpeed: speed,
      destinationSpines: [for (var s = first; s <= last; s++) s],
    );
  }

  /// Pede à sessão os capítulos ainda não postos perto da vista
  /// ([chapterDemandsInView]): o topo em [offset] (a área pintada inteira,
  /// #90) e a velocidade [velocity]; o prazo da janela é o da 1ª faixa
  /// dela sem snapshot no sentido do movimento.
  void _demandChapters(
    ReaderSession session,
    RenderGalleyScrollSliver render,
    ScrollStrips strips,
    BookPaginator paginator,
    double offset,
    double velocity,
  ) {
    final model = strips.model;
    final extent = render.viewportExtent;
    final count = math.min(model.chapterCount, paginator.chapterCount);
    if (count <= 0 || extent <= 0) return;
    final first = model.locate(offset).spine;
    final last = math.max(
      first,
      model.locate(math.max(offset, offset + extent - 1e-6)).spine,
    );
    final near = chapterDemandsInView(
      top: offset,
      viewportExtent: extent,
      velocity: velocity,
      firstSpine: first,
      lastSpine: math.min(last, count - 1),
      startOf: model.offsetOf,
      endOf: (c) => model.offsetOf(c) + model.extentOf(c),
      chapterCount: count,
      laidOut: paginator.index.isComplete,
      windowDeadline: _windowDeadline(
        session,
        strips,
        offset,
        extent,
        velocity,
      ),
    );
    // O destino do arremesso num capítulo ainda não posto: urgente, antes
    // da janela (spec D5), junto com os da vista — também quando a vista
    // já chegou nele (só a área estimada na tela).
    final plan = _plan;
    final destination = [
      if (plan != null)
        for (final c in plan.destinationSpines)
          if (c < count && !paginator.index.isComplete(c))
            (spine: c, urgent: true, beforeWindow: true),
    ];
    session.demandChapters(
      destination.isEmpty
          ? near
          : [
              ...destination,
              for (final d in near)
                if (!destination.any((e) => e.spine == d.spine)) d,
            ].take(kMaxChapterDemands).toList(),
    );
  }

  /// Os segundos até a 1ª faixa da janela sem snapshot entrar na tela no
  /// sentido de [velocity]; `null` com a janela pronta (ou parado).
  double? _windowDeadline(
    ReaderSession session,
    ScrollStrips strips,
    double offset,
    double extent,
    double velocity,
  ) {
    final speed = velocity.abs();
    if (!speed.isFinite || speed < 1) return null;
    double? best;
    for (final k in session.scrollWindowPages) {
      if (k.generation != strips.generation || _snapshotOf(k) != null) {
        continue;
      }
      final top = strips.topOf(k);
      final d = velocity > 0
          ? top - (offset + extent)
          : offset - (top + strips.heightOf(k));
      // Atrás do movimento: não entra na tela.
      if (d < -strips.heightOf(k)) continue;
      final t = math.max(0.0, d) / speed;
      if (best == null || t < best) best = t;
    }
    return best;
  }

  /// O dedo ficou parado no arraste (sem quadro novo): zera a velocidade e
  /// informa a janela de repouso no próximo quadro.
  void _onDragStill() {
    _dragStillTimer = null;
    if (!mounted || _activity is! DragScrollActivity) return;
    _dragVelocity.reset();
    _onLayout();
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _resetVelocity() {
    _dragVelocity.reset();
    _dragStillTimer?.cancel();
    _dragStillTimer = null;
  }

  /// Informa à sessão o topo visível, as faixas visíveis e a janela pela
  /// velocidade (fora do layout: a sessão notifica o controller).
  void _report() {
    final session = _session;
    final strips = _strips;
    final render = _render;
    final pages = _engine.pages;
    final paginator = _engine.paginator;
    if (session == null ||
        strips == null ||
        render == null ||
        pages == null ||
        paginator == null) {
      return;
    }
    // Só depois de a sessão trocar para a geração destas faixas (antes,
    // um topo informado cancelaria a troca pedida pela repaginação).
    if (_jump ||
        pages.layoutGeneration != strips.generation ||
        session.generation != strips.generation ||
        session.currentPage?.generation != strips.generation) {
      return;
    }
    session.setViewGeometry(render.visibleRects);
    if (render.viewportExtent <= 0) return;
    if (session.state.status is! ReaderReady) return;
    final offset = render.layoutScrollOffset;
    final (:window, :velocity) = _windowNow(render, strips);
    final fling = _flingNow(render, strips, velocity);
    // Enquanto a linha da âncora (o último topo informado ou a posição
    // pedida num salto) é a do topo, a posição fica nela, exata — senão
    // cada salto (abertura, `goTo`, rotação) recuaria ao começo da linha.
    final (top, exact) = _topAt(strips, offset, keep: session.anchor);
    var keys = render.visibleStrips;
    if (keys.isEmpty) {
      // Só capítulos ainda estimados na tela (rolagem mais rápida que o
      // layout): a sessão mira no topo e fica com a faixa pronta mais
      // perto.
      final near = strips.nearest(
        strips.model
            .locate(offset + _insets.within(strips.stripHeight).top)
            .spine,
      );
      if (near == null) return;
      keys = [near];
    }
    final interaction = _program || _userMoved || _scrolling;
    // Com um pedido do app esperando, só a rolagem do usuário informa o
    // topo (o usuário vence): um relayout sem interação (um capítulo
    // vizinho ficando exato, a área mudando antes do reconfigure) ou o
    // salto de um pedido anterior (o da abertura, feito depois de o app
    // pedir outro, #41) não é um topo real, e informá-lo cancelaria o
    // `goTo`. O salto descartado não conta: o pedido novo arma o dele.
    if (!(_userMoved || _scrolling) && session.hasPendingRequest) {
      _program = false;
      return;
    }
    final origin = _program
        ? PageChangeOrigin.program
        : _accessibility
        ? PageChangeOrigin.accessibility
        : interaction
        ? PageChangeOrigin.gesture
        : _lastOrigin;
    // Só a rolagem do usuário move a leitura: o salto já foi contado pelo
    // pedido que o causou (ou, de propósito, não: a fala na mesma faixa, a
    // repaginação), e um relayout sem gesto só refina o topo.
    final moved = !_program && (_userMoved || _scrolling);
    // O salto assenta já (não há notificação de rolagem); a rolagem do
    // usuário assenta depois da pausa ([_settleAfterScroll]). Um relayout
    // sem interação nunca assenta por si: `_settleDue` só nasce de uma
    // interação. É defesa em profundidade sobre a regra da sessão (que
    // não arma no relayout): sem ela, um relayout tardio soltaria um
    // repouso recusado com uma origem velha.
    if (_program) _settleDue = true;
    final settled = !_scrolling && _settleDue;
    _program = false;
    if (!_scrolling) {
      // A rolagem terminou: o topo dela já foi informado.
      _accessibility = false;
      _userMoved = false;
    }
    if (top != _reported || !listEquals(keys, _reportedKeys)) {
      _reported = top;
      _reportedKeys = keys;
      _lastOrigin = origin;
      // `focusScroll` publica antes: o evento leva o progresso novo.
      session.focusScroll(
        top,
        keys,
        origin: origin,
        moved: moved,
        current: _currentStrip(render, strips),
        window: window,
        fling: fling,
      );
    } else {
      // Só a janela (degrau de `N`, sentido, parada) ou o plano podem ter
      // mudado; a sessão ignora os iguais.
      session.updateScrollWindow(window, fling: fling);
    }
    _demandChapters(session, render, strips, paginator, offset, velocity);
    if (!settled) return;
    // Sem o conteúdo da faixa do topo ainda, o topo é o início dela: o
    // repouso espera o relatório com a linha exata (o conteúdo chegando
    // refaz o layout), senão a posição assentada recuaria até uma tela.
    if (!exact) return;
    _settleDue = false;
    session.viewSettled();
  }

  /// Solta o plano e devolve a montagem à janela de repouso (fora do
  /// layout: o toque que parou o arremesso).
  void _stopPlan() {
    _dropPlan();
    final session = _session;
    if (session == null || _activity is DragScrollActivity) return;
    session.updateScrollWindow(kRestingWindow);
  }

  /// A faixa do topo visível: a primeira que passa do recuo de cima da
  /// área segura (as de cima dela ficam sob a barra de status, #88), ou
  /// `null` sem faixa na tela.
  PageKey? _currentStrip(RenderGalleyScrollSliver render, ScrollStrips strips) {
    final inset = _insets.within(strips.stripHeight).top;
    for (final (key, rect) in render.visibleRects) {
      if (rect.bottom > inset) return key;
    }
    return null;
  }

  /// A pausa depois da última rolagem do usuário acabou: assenta, ou
  /// espera a alça da seleção ser solta (a autorrolagem dela é um gesto
  /// só).
  void _settleAfterScroll() {
    _settleTimer = null;
    if (!mounted) return;
    if (widget.selection?.dragging ?? false) {
      _settleHeld = true;
      return;
    }
    _releaseSettle();
  }

  void _onSelection() {
    if (!_settleHeld || (widget.selection?.dragging ?? false)) return;
    _settleHeld = false;
    _releaseSettle();
  }

  /// O repouso sai no próximo relatório (depois do quadro).
  void _releaseSettle() {
    _settleDue = true;
    _onLayout();
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _cancelSettle() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _settleDue = _settleHeld = false;
  }

  /// A posição no topo visível (deslocamento [offset]; abaixo do recuo de
  /// cima da área segura, #88): `positionAtPoint` na faixa do topo — ou
  /// [keep], se a linha dele é a do topo (com [keep] antes de todo o
  /// conteúdo da faixa, ver [_leads], também a margem de cima: o salto pôs
  /// o topo da faixa no topo; no começo do livro, também uma linha acima
  /// do topo, sob o recuo: a rolagem não a desce mais); num capítulo ainda
  /// estimado, o início dele. `exact` é falso quando o topo
  /// é só o início do capítulo ou da faixa (sem o conteúdo dela).
  (DocumentPosition, bool exact) _topAt(
    ScrollStrips strips,
    double offset, {
    DocumentPosition? keep,
  }) {
    final model = strips.model;
    final inset = _insets.within(strips.stripHeight).top;
    final loc = model.locate(offset + inset);
    final count = strips.countOf(loc.spine);
    if (count == 0) return (DocumentPosition(loc.spine, 0, 0), false);
    final h = strips.stripHeight;
    final local = (loc.y / h).floor().clamp(0, count - 1);
    final key = PageKey(loc.spine, local, strips.generation);
    final content = _debugHideContent
        ? null
        : _snapshotOf(key)?.content ?? _pageOf(key);
    final paginator = _engine.paginator!;
    final global = paginator.index.firstPageOfChapter(loc.spine) + local;
    if (content == null) return (paginator.positionOf(global), false);
    final y = loc.y - local * h + 1;
    if (keep != null && keep.spineIndex == loc.spine) {
      // Antes de todo o conteúdo da faixa, a margem de cima dela também é
      // a linha de [keep] (o salto pôs o topo da faixa no topo).
      final lead = _leads(content, key, keep);
      final rects = _lineRects(content, keep, lead: lead);
      if (rects.any((r) => (lead || r.top <= y) && y < r.bottom)) {
        return (keep, true);
      }
      // No começo do livro, a rolagem não desce a linha de [keep] para
      // baixo do recuo (a margem de cima do livro é medida da borda): ela é
      // o topo que o salto alcança, e a abertura sem lugar salvo fica em
      // (0,0,0).
      if (inset > 0 && offset <= 0 && rects.any((r) => r.top < y)) {
        return (keep, true);
      }
    }
    final hit = positionAtPoint(content, content.clip.left + 1, y);
    return (hit ?? paginator.positionOf(global), true);
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    // A área segura que sobrou para o leitor (#88). O `padding`, não o
    // `viewPadding`: é o que o pai ainda não tratou (`SafeArea`,
    // `MediaQuery.removePadding` e o `Scaffold` o zeram), e com o teclado
    // aberto o pé já não é da barra de navegação. O `viewInsets` (o
    // teclado) fica de fora: o leitor não reflui com ele.
    final padding = MediaQuery.paddingOf(context);
    final insets = ScrollInsets(top: padding.top, bottom: padding.bottom);
    if (insets != _insets) {
      _insets = insets;
      _session?.scrollInsets = insets;
    }
    return NotificationListener<ScrollMetricsNotification>(
      // A extensão mudou sem rolar (capítulo paginado, estimativa): as
      // ações e a extensão do nó de rolagem mudam.
      onNotification: (n) {
        if (n.depth == 0) {
          _semanticsKey.currentContext
              ?.findRenderObject()
              ?.markNeedsSemanticsUpdate();
        }
        return false;
      },
      child: _listener(engine),
    );
  }

  Widget _listener(ReaderEngine engine) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth != 0) return false;
        if (n is ScrollStartNotification) {
          // Os saltos e correções desta vista não geram notificação: toda
          // rolagem que começa é do usuário — pela acessibilidade, se vem
          // de uma ação de rolar da semântica ([_semanticScroll]).
          _scrolling = true;
          _userMoved = true;
          // Uma rolagem nova: o repouso é o do fim dela.
          _cancelSettle();
          _accessibility = _semanticsScroll;
          // A autorrolagem da alça rola um passo por quadro: um relato só.
          if (widget.selection?.shouldReportScroll() ?? true) {
            _session?.reportInteraction(
              _accessibility
                  ? InteractionKind.accessibility
                  : InteractionKind.scroll,
            );
          }
        } else if (n is ScrollUpdateNotification) {
          _userMoved = true;
        } else if (n is ScrollEndNotification) {
          _scrolling = false;
          _endedNow = true;
          scheduleMicrotask(() => _endedNow = false);
          // O topo do fim sai num relatório depois do quadro, mesmo sem
          // relayout; o repouso, depois da pausa sem rolagem nova.
          _onLayout();
          SchedulerBinding.instance.ensureVisualUpdate();
          _settleTimer?.cancel();
          _settleTimer = Timer(_kScrollSettleDelay, _settleAfterScroll);
        }
        return false;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // Como na vista paginada: o toque na área inteira não é um alvo
        // de acessibilidade (sem rótulo); os links são nós próprios.
        excludeFromSemantics: true,
        onTapUp: (d) {
          if (_stoppedFling) {
            // O toque só parou a rolagem; com seleção ativa, também a limpa
            // (como o que assenta uma virada, ruling F22).
            final session = _session;
            session?.reportInteraction(InteractionKind.scroll);
            if (session != null) clearActiveSelection(session);
            return;
          }
          final session = _session;
          session?.reportInteraction(InteractionKind.tap);
          // Seleção ativa, link/nota e marcação ficam com o toque antes do
          // app (spec §8.4).
          if (session != null &&
              readerContentTaps(session).handle(d.localPosition)) {
            return;
          }
          widget.onTap?.call(d.localPosition);
        },
        // O `RawGestureDetector` do `Scrollable` (mais fundo) recebe o
        // toque antes deste `Listener`: o `hold` dele já parou a rolagem
        // em andamento, e o fim dela foi notificado nesta mesma entrega
        // ([_endedNow]). Um `Listener` dentro do `viewportBuilder` não
        // serve: durante o arremesso, o `IgnorePointer` do `Scrollable`
        // tira a vista do teste de acerto.
        child: Listener(
          onPointerDown: (_) {
            _stoppedFling = _endedNow;
            _endedNow = false;
            // O toque parou o arremesso: as visíveis voltam a ser a
            // prioridade já (sem esperar o relatório do quadro).
            if (_stoppedFling && _plan != null) _stopPlan();
          },
          child: Scrollable(
            physics: _physics,
            // As ações de rolar são as do `_ScrollAccessibility`: as do
            // `Scrollable` (arraste simulado) não diriam a origem.
            excludeFromSemantics: true,
            viewportBuilder: (context, offset) {
              final viewport = Viewport(
                offset: offset,
                slivers: [_sliver(engine)],
              );
              if (offset is ScrollPosition) {
                _position = offset;
                widget.selection?.scrollPosition = offset;
              }
              return offset is ScrollPosition
                  ? _ScrollAccessibility(
                      key: _semanticsKey,
                      position: offset,
                      onScroll: _semanticScroll,
                      child: viewport,
                    )
                  : viewport;
            },
          ),
        ),
      ),
    );
  }

  Widget _sliver(ReaderEngine engine) => _GalleyScrollSliver(
    key: _sliverKey,
    strips: _strips,
    snapshotOf: _snapshotOf,
    pictures: engine.pictures,
    images: engine.images,
    paint: engine.paintContext,
    overlays: widget.overlays,
    marks: engine.session?.marks,
    onLayout: _onLayout,
    takeJump: _takeJump,
    language: engine.bookLanguage,
    links: engine.session?.linkSemantics,
    insets: _insets,
    contentOf: _contentOf,
    margins: engine.paginator?.config.margins ?? const PageInsets(),
    textDirection: engine.direction == PageProgressionDirection.rtl
        ? TextDirection.rtl
        : TextDirection.ltr,
    showPlaceholders: widget.showTextPlaceholders,
  );

  /// Ação de rolar da semântica: 80% da altura para a frente ou para trás
  /// (como o arraste simulado do `Scrollable`), num salto marcado como de
  /// acessibilidade.
  void _semanticScroll(ScrollPosition p, bool forward) {
    if (!p.hasPixels || !p.haveDimensions) return;
    final delta = p.viewportDimension * 0.8;
    final target = (p.pixels + (forward ? delta : -delta)).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if (target == p.pixels) return;
    _semanticsScroll = true;
    try {
      p.jumpTo(target);
    } finally {
      _semanticsScroll = false;
    }
  }
}
