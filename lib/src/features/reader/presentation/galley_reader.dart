/// O widget público do leitor (SP6 §8.2, §8.4; Task 18): mede a área
/// disponível, informa o controller e mostra o livro no modo do layout —
/// paginado (uma página ou lado a lado) pela vista paginada; a rolagem
/// contínua é ligada pela Task 19.
library;

import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';

/// O leitor de EPUB: mostra o livro aberto em [controller].
///
/// Mede o espaço que recebe (`LayoutBuilder`) e o informa ao controller
/// (o `open` espera o primeiro tamanho; rotação e mudança de tamanho
/// repaginam mantendo a posição). No modo paginado, arrastar com o dedo
/// vira a página com a [transition]; [edgeTaps] liga o toque nas bordas
/// (`null`: desligado) e [onTap] recebe os toques fora delas, na posição
/// local. [overlays] pinta as camadas do SP7 em cada página; [turnDuration]
/// é a duração de uma virada por toque ou pelo app. Livros `rtl` invertem
/// gestos, transições, bordas e o par do lado a lado.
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

  @override
  State<GalleyReader> createState() => _GalleyReaderState();
}

class _GalleyReaderState extends State<GalleyReader> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(GalleyReader old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  /// O modo do layout pode ter mudado.
  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final engine = readerEngineOf(widget.controller);
      final dpr =
          MediaQuery.maybeDevicePixelRatioOf(context) ??
          View.maybeOf(context)?.devicePixelRatio ??
          1.0;
      // Tamanhos degenerados passam como vêm (o LayoutConfig os limita);
      // a vista recebe a área saneada.
      final biggest = constraints.biggest;
      engine.attachViewport(biggest.width, biggest.height, dpr);
      final size = Size(_finite(biggest.width), _finite(biggest.height));
      if (widget.controller.layout.mode == ReadingMode.scroll) {
        assert(
          false,
          'GalleyReader: o modo scroll (rolagem contínua) é ligado pela '
          'Task 19 do SP6.',
        );
        return SizedBox.fromSize(
          size: size,
          // O tema da página na tela (o do snapshot dela), como a moldura
          // da vista paginada.
          child: ColoredBox(
            color: Color(
              (_shownSnapshotContext(engine) ?? engine.paintContext)
                  .fallbackBackground,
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
      );
    },
  );

  static PagePaintContext? _shownSnapshotContext(ReaderEngine engine) {
    final current = engine.session?.currentPage;
    if (current == null) return null;
    return engine.pages?.snapshotOf(current)?.paintContext;
  }

  static double _finite(double v) => v.isFinite && v > 0 ? v : 0;
}
