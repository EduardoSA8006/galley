/// The reader widget: measures the available area, reports it to the
/// controller, and shows the book in the layout's mode, either paged (single
/// page or side by side) or continuous scroll.
library;

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart'
    show ImageActivated, LinkLongPressed, TableActivated;
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';

/// The EPUB reader widget: shows the book opened in [controller].
///
/// It measures the space it receives (with a `LayoutBuilder`) and reports it
/// to the controller; `GalleyController.open` may complete before this first
/// measurement, and the opening then continues once the size arrives.
/// Rotation and size changes repaginate while keeping the reading position.
/// In paged mode, dragging turns the page with the [transition]; [edgeTaps] enables taps on
/// the edges (`null` disables them) and [onTap] receives the taps outside
/// them, at the local position (in continuous scroll every tap goes to
/// [onTap]). [overlays] paints the app's layers on each page, and
/// [turnDuration] is the duration of a turn triggered by a tap or by the app.
/// `rtl` books reverse the gestures, transitions, edges and the side-by-side
/// pair.
///
/// The reader paints edge to edge. In scroll mode it reads
/// `MediaQuery.paddingOf` (the system bars and display cutouts of an
/// edge-to-edge app, which is the default on Android 15+): the text scrolls
/// under the top and bottom insets, but a jump (`goTo`, the table of
/// contents, a search hit, speech) lands its line just below the top inset,
/// the reading position is the first line below it, and text under either
/// inset does not count as on screen. Inside a `SafeArea` the padding is
/// zero and nothing changes. The top margin of the first chapter is still
/// measured from the edge. The paged modes ignore the padding: wrap the
/// reader in a `SafeArea`, or use `GalleyLayout.margins` large enough for
/// the bars. Do not put app bars that come and go into the reader's
/// `MediaQuery` padding: the reading position is refined each time they
/// toggle.
///
/// The selection (`GalleyController.selection`) is drawn over the text in
/// [selectionColor] (default: the one from `DefaultSelectionStyle`, or a
/// translucent blue). [enableSelection] turns the selection gestures on; when
/// it is off, `GalleyController.select` still works, without handles.
/// Pressing and holding selects the word (dragging without releasing extends
/// it), except on a link when [longPressTargets] asks for links. The handles,
/// in a `Stack` over the pages, adjust the ends; a handle held at the edge
/// turns the page (or scrolls) without leaving the chapter. A tap while a
/// selection is active only clears it: it does not reach the highlights, the
/// edges or [onTap].
class GalleyReader extends StatefulWidget {
  /// Creates a reader that shows the book opened in [controller].
  const GalleyReader({
    super.key,
    required this.controller,
    this.transition = PageTransitions.slide,
    this.edgeTaps,
    this.onTap,
    this.overlays = const [],
    this.turnDuration = const Duration(milliseconds: 280),
    this.selectionColor,
    this.enableSelection = true,
    this.showTextPlaceholders = true,
    this.doubleTapTargets = const {},
    this.longPressTargets = const {},
    this.tableSemanticLabel,
  });

  /// The controller that owns the book and the reading state.
  final GalleyController controller;

  /// The transition used for page turns in paged mode.
  final PageTransition transition;

  /// The edge tap zones, or `null` to disable them.
  final EdgeTapZones? edgeTaps;

  /// Called with the local position of a tap outside the edge zones.
  final ValueChanged<Offset>? onTap;

  /// Layers painted on each page.
  final List<PageOverlay> overlays;

  /// The duration of a page turn triggered by a tap or by the app.
  final Duration turnDuration;

  /// The selection color, or `null` for the one from `DefaultSelectionStyle`
  /// (falling back to `Color(0x662196F3)`).
  final Color? selectionColor;

  /// Whether the selection gestures (long press and handles) are enabled.
  final bool enableSelection;

  /// Whether, in scroll mode, a strip whose text is not painted yet shows
  /// placeholder bars where its lines will be (and generic bars over the
  /// text not laid out yet: a chapter, or the rest of one), instead of the
  /// plain page background.
  ///
  /// Paged modes ignore it.
  final bool showTextPlaceholders;

  /// Content that answers a double tap with [ImageActivated] or
  /// [TableActivated]. Empty by default.
  ///
  /// A single tap on such content waits for a possible second tap (about
  /// 300 ms) before it reaches [onTap]. Taps elsewhere never wait. If the
  /// page changes during the wait, the tap is dropped.
  ///
  /// The tap is also dropped if a drag or a long press starts on the same
  /// content during the wait.
  ///
  /// A link inside the content and the [edgeTaps] zones win over the double
  /// tap, at once.
  ///
  /// The targets can also be activated by a screen reader.
  final Set<ActivationTarget> doubleTapTargets;

  /// Content that answers a long press with [LinkLongPressed]. Empty by
  /// default.
  ///
  /// With [LongPressTarget.link], pressing and holding a link no longer selects
  /// its word: the event comes with the finger still down, and releasing it
  /// does not open the link. To select the text of a link, start from a word
  /// next to it and drag the handle, or call `GalleyController.select` with the
  /// range in the event. While a selection is active, a long press selects, as
  /// everywhere else.
  ///
  /// A link wins over the [doubleTapTargets] around it and over the [edgeTaps]
  /// zones. A link that leads nowhere in the book is not a target.
  ///
  /// A screen reader can also long press the links on screen.
  final Set<LongPressTarget> longPressTargets;

  /// The name a screen reader gives to a table that can be activated and has
  /// no caption, in the language of the app: "Table", for example. Without it,
  /// the first words of the table are used.
  final String? tableSemanticLabel;

  @override
  State<GalleyReader> createState() => _GalleyReaderState();
}

class _GalleyReaderState extends State<GalleyReader>
    with SingleTickerProviderStateMixin {
  bool _changeQueued = false;
  final GlobalKey _areaKey = GlobalKey();
  late final SelectionGestures _selection = SelectionGestures(
    vsync: this,
    engine: () => readerEngineOf(widget.controller),
    toLocal: (global) {
      final box = _areaKey.currentContext?.findRenderObject();
      return box is RenderBox && box.attached
          ? box.globalToLocal(global)
          : global;
    },
    area: () {
      final box = _areaKey.currentContext?.findRenderObject();
      return box is RenderBox && box.hasSize ? box.size : Size.zero;
    },
  );

  @override
  void initState() {
    super.initState();
    _listen(widget.controller);
  }

  @override
  void didUpdateWidget(GalleyReader old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      _unlisten(old.controller);
      _listen(widget.controller);
    }
  }

  @override
  void dispose() {
    _unlisten(widget.controller);
    _selection.dispose();
    super.dispose();
  }

  late ReaderEngine _engine;
  PageStore? _pages;
  StreamSubscription<void>? _pagesSub;

  void _listen(GalleyController c) {
    c.addListener(_onChange);
    _engine = readerEngineOf(c)..addListener(_onEngine);
    _subscribePages();
  }

  void _unlisten(GalleyController c) {
    c.removeListener(_onChange);
    _engine.removeListener(_onEngine);
    unawaited(_pagesSub?.cancel());
    _pagesSub = null;
    _pages = null;
  }

  /// Os snapshots: o fundo da rolagem é o do snapshot da página atual, que
  /// troca (tema novo) sem aviso do controller nem do engine.
  void _subscribePages() {
    final pages = _engine.pages;
    if (identical(pages, _pages)) return;
    unawaited(_pagesSub?.cancel());
    _pages = pages;
    _pagesSub = pages?.changes.listen((_) => _onChange());
  }

  void _onEngine() {
    _subscribePages();
    _onChange();
  }

  /// O modo da vista na tela, a sessão ou o fundo da rolagem podem ter
  /// mudado (no meio do `build` de outro widget, depois do quadro).
  void _onChange() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_changeQueued) return;
      _changeQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _changeQueued = false;
        _onChange();
      });
      return;
    }
    // Só o que o build lê: o modo mostrado, a sessão (as alças) e, na
    // rolagem, o fundo da página atual. Um topo novo na rolagem não muda
    // nenhum deles.
    if (_token() == _built) return;
    setState(() {});
  }

  Object? _built;

  (ReadingMode, ReaderSession?, int?) _token() {
    final engine = _engine;
    final mode = _shownMode(engine);
    int? background;
    if (mode == ReadingMode.scroll) {
      final key = engine.session?.currentPage;
      final own = key == null
          ? null
          : engine.pages?.snapshotOf(key)?.paintContext;
      background = (own ?? engine.paintContext).fallbackBackground;
    }
    return (mode, engine.session, background);
  }

  /// O modo da vista na tela: o da geração mostrada, que só troca quando a
  /// página da configuração nova fica pronta (§8.14.4); sem livro, o do
  /// layout pedido.
  ReadingMode _shownMode(ReaderEngine engine) =>
      engine.shownLayoutConfig?.mode ?? widget.controller.layout.mode;

  /// Cor da seleção quando nem o widget nem o `DefaultSelectionStyle` dão
  /// uma.
  static const Color _fallbackSelectionColor = Color(0x662196F3);

  @override
  Widget build(BuildContext context) {
    final color =
        widget.selectionColor ??
        DefaultSelectionStyle.of(context).selectionColor ??
        _fallbackSelectionColor;
    _built = _token();
    final engine = readerEngineOf(widget.controller)
      ..selectionColor = color.toARGB32()
      ..enableSelection = widget.enableSelection;
    // A vista recebe as restrições como vinham (passthrough); as alças
    // ficam por cima, na mesma área.
    return Stack(
      key: _areaKey,
      alignment: Alignment.topLeft,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        _longPress(_layout(engine)),
        Positioned.fill(child: _handles(engine, color.withAlpha(0xFF))),
      ],
    );
  }

  /// O long-press que seleciona (só com [GalleyReader.enableSelection];
  /// fora da semântica: não vira ação de acessibilidade).
  Widget _longPress(Widget view) {
    final on = widget.enableSelection;
    final s = _selection;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onLongPressStart: on ? (d) => s.longPressStart(d.localPosition) : null,
      onLongPressMoveUpdate: on
          ? (d) => s.longPressMove(d.localPosition)
          : null,
      onLongPressEnd: on ? (_) => s.longPressEnd() : null,
      onLongPressCancel: on ? s.longPressEnd : null,
      child: view,
    );
  }

  /// As alças sobre as vistas.
  Widget _handles(ReaderEngine engine, Color color) {
    final session = engine.session;
    final on = widget.enableSelection;
    return SelectionHandles(
      gestures: _selection,
      // O controller: `layoutPending` (repaginação) esconde as alças, e o
      // leitor só reconstrói quando muda o que o build lê.
      listenable: Listenable.merge([
        if (!readerControllerDisposed(widget.controller)) widget.controller,
        _selection,
        ?session?.selection,
        ?session?.geometryChanges,
      ]),
      color: color,
      active: () => on && (engine.session?.selection.isActive ?? false),
    );
  }

  Widget _layout(ReaderEngine engine) => LayoutBuilder(
    builder: (context, constraints) {
      final dpr =
          MediaQuery.maybeDevicePixelRatioOf(context) ??
          View.maybeOf(context)?.devicePixelRatio ??
          1.0;
      // Tamanhos degenerados passam como vêm (o LayoutConfig os limita);
      // a vista recebe a área saneada.
      final biggest = constraints.biggest;
      engine.attachViewport(biggest.width, biggest.height, dpr);
      final size = Size(_finite(biggest.width), _finite(biggest.height));
      if (_shownMode(engine) == ReadingMode.scroll) {
        // Fundo do tema mostrado por baixo das faixas: nenhum quadro com o
        // fundo do app enquanto uma faixa ainda não tem snapshot.
        final key = engine.session?.currentPage;
        final own = key == null
            ? null
            : engine.pages?.snapshotOf(key)?.paintContext;
        final background = (own ?? engine.paintContext).fallbackBackground;
        return SizedBox.fromSize(
          size: size,
          child: ColoredBox(
            color: Color(background),
            child: GalleyScrollView(
              controller: widget.controller,
              overlays: widget.overlays,
              onTap: widget.onTap,
              selection: _selection,
              showTextPlaceholders: widget.showTextPlaceholders,
              doubleTapTargets: widget.doubleTapTargets,
              longPressTargets: widget.longPressTargets,
              tableSemanticLabel: widget.tableSemanticLabel,
            ),
          ),
        );
      }
      return GalleyPagedView(
        controller: widget.controller,
        size: size,
        transition: widget.transition,
        edgeTaps: widget.edgeTaps,
        onTap: widget.onTap,
        overlays: widget.overlays,
        turnDuration: widget.turnDuration,
        selection: _selection,
        doubleTapTargets: widget.doubleTapTargets,
        longPressTargets: widget.longPressTargets,
        tableSemanticLabel: widget.tableSemanticLabel,
      );
    },
  );

  static double _finite(double v) => v.isFinite && v > 0 ? v : 0;
}
