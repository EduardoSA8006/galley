/// O widget público do leitor (SP6 §8.2, §8.4; Task 18): mede a área
/// disponível, informa o controller e mostra o livro no modo do layout —
/// paginado (uma página ou lado a lado) pela vista paginada e rolagem
/// contínua pela vista de rolagem (Task 19).
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';

/// O leitor de EPUB: mostra o livro aberto em [controller].
///
/// Mede o espaço que recebe (`LayoutBuilder`) e o informa ao controller
/// (o `open` espera o primeiro tamanho; rotação e mudança de tamanho
/// repaginam mantendo a posição). No modo paginado, arrastar com o dedo
/// vira a página com a [transition]; [edgeTaps] liga o toque nas bordas
/// (`null`: desligado) e [onTap] recebe os toques fora delas, na posição
/// local (na rolagem contínua, todo toque vai ao [onTap]). [overlays]
/// pinta as camadas do SP7 em cada página; [turnDuration] é a duração de
/// uma virada por toque ou pelo app. Livros `rtl` invertem gestos,
/// transições, bordas e o par do lado a lado.
///
/// A seleção (`GalleyController.selection`) é desenhada por cima do texto
/// na [selectionColor] (padrão: a do `DefaultSelectionStyle`, ou um azul
/// translúcido); [enableSelection] liga os gestos de seleção (desligados,
/// `GalleyController.select` continua valendo, sem alças): segurar o dedo
/// seleciona a palavra (arrastando sem soltar, estende), e as alças, num
/// `Stack` sobre as páginas, ajustam as pontas — a alça parada na borda
/// vira a página (ou rola), sem sair do capítulo. Um toque com seleção
/// ativa só a limpa: não chega às marcações, às bordas nem ao [onTap].
class GalleyReader extends StatefulWidget {
  /// Leitor de [controller].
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
  });

  /// O controller do leitor.
  final GalleyController controller;

  /// A transição das viradas de página.
  final PageTransition transition;

  /// As zonas de toque nas bordas (`null`: desligadas).
  final EdgeTapZones? edgeTaps;

  /// Toque fora das zonas das bordas, na posição local.
  final ValueChanged<Offset>? onTap;

  /// Camadas pintadas em cada página.
  final List<PageOverlay> overlays;

  /// Duração de uma virada por toque ou pelo app.
  final Duration turnDuration;

  /// Cor da seleção (`null`: a do `DefaultSelectionStyle`, ou
  /// `Color(0x662196F3)`).
  final Color? selectionColor;

  /// Liga os gestos de seleção (long-press e alças).
  final bool enableSelection;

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

  void _listen(GalleyController c) {
    c.addListener(_onChange);
    readerEngineOf(c).addListener(_onChange);
  }

  void _unlisten(GalleyController c) {
    c.removeListener(_onChange);
    readerEngineOf(c).removeListener(_onChange);
  }

  /// O modo da vista na tela pode ter mudado (no meio do `build` de outro
  /// widget, depois do quadro).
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
    setState(() {});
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
      listenable: Listenable.merge([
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
      );
    },
  );

  static double _finite(double v) => v.isFinite && v > 0 ? v : 0;
}
