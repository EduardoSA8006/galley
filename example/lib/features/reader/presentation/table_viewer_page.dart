import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_providers.dart';

/// Abre [table] em tela cheia, por cima do livro.
Future<void> showTableViewer(
  BuildContext context, {
  required GalleyController controller,
  required ReaderTable table,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => TableViewerPage(controller: controller, table: table),
  ),
);

/// A transformação de um `InteractiveViewer` que mostra um filho de tamanho
/// [child] numa área [viewport], levada de [current] à escala [scale] sem
/// mover o ponto [focus] da área, a não ser para não deixar vão na borda.
@visibleForTesting
Matrix4 zoomAbout(
  Matrix4 current,
  double scale, {
  required Offset focus,
  required Size viewport,
  required Size child,
}) {
  final ratio = scale / current.getMaxScaleOnAxis();
  final from = current.getTranslation();
  double axis(double focus, double from, double viewport, double child) {
    final least = viewport - child * scale;
    // `least` só é positivo com o filho menor que a área.
    return (focus - (focus - from) * ratio).clamp(least < 0 ? least : 0, 0);
  }

  return Matrix4.identity()
    ..translateByDouble(
      axis(focus.dx, from.x, viewport.width, child.width),
      axis(focus.dy, from.y, viewport.height, child.height),
      0,
      1,
    )
    ..scaleByDouble(scale, scale, 1, 1);
}

/// Uma tabela do livro na largura natural, em tela cheia: pinça ou toque
/// duplo para ampliar, arraste para mover. Os links dela chegam pelos eventos
/// do controller, como os da página.
class TableViewerPage extends ConsumerStatefulWidget {
  /// Cria a página.
  const TableViewerPage({
    super.key,
    required this.controller,
    required this.table,
  });

  /// Controller do leitor.
  final GalleyController controller;

  /// A tabela ativada no leitor.
  final ReaderTable table;

  @override
  ConsumerState<TableViewerPage> createState() => _TableViewerPageState();
}

class _TableViewerPageState extends ConsumerState<TableViewerPage> {
  /// Ampliação do toque duplo.
  static const double _zoom = 2.5;

  /// Folga de cima: o botão de fechar (48 px) não cobre a tabela.
  static const double _top = 56;

  final TransformationController _transform = TransformationController();
  final GlobalKey _content = GlobalKey();
  Offset _tap = Offset.zero;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom(Size viewport) {
    final child = _content.currentContext?.size;
    if (child == null) return;
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    _transform.value = zoomAbout(
      _transform.value,
      zoomed ? 1 : _zoom,
      focus: _tap,
      viewport: viewport,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(readerSettingsProvider.select((s) => s.colors));
    // Folga maior que a margem do leitor faria a tabela que cabe na página
    // andar de lado.
    final side = ref.watch(
      readerSettingsProvider.select((s) => math.min(16.0, s.margin)),
    );
    return Scaffold(
      key: const Key('table-viewer'),
      backgroundColor: Color(colors.background),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, viewport) => _pan(
                  context,
                  viewport.biggest,
                  // O mínimo é a área toda: um filho menor que o
                  // `InteractiveViewer` salta de escala na primeira pinça.
                  ConstrainedBox(
                    key: _content,
                    constraints: BoxConstraints(
                      minWidth: viewport.maxWidth,
                      minHeight: viewport.maxHeight,
                    ),
                    child: Center(
                      key: const Key('table-content'),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(side, _top, side, 16),
                        child: GalleyTableView(
                          controller: widget.controller,
                          table: widget.table,
                          longPressTargets: const {LongPressTarget.link},
                          placeholder: const Center(
                            child: CircularProgressIndicator(),
                          ),
                          errorBuilder: (_) => Center(
                            child: Text(
                              'Não foi possível mostrar a tabela',
                              style: TextStyle(color: Color(colors.text)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.topEnd,
              child: IconButton.filledTonal(
                key: const Key('table-viewer-close'),
                tooltip: 'Fechar',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pan(BuildContext context, Size viewport, Widget child) {
    // O leitor de tela não move um `InteractiveViewer`; duas rolagens, sim,
    // e por elas chega a todos os links.
    if (MediaQuery.accessibleNavigationOf(context)) {
      return SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: child,
        ),
      );
    }
    return GestureDetector(
      onDoubleTapDown: (d) => _tap = d.localPosition,
      onDoubleTap: () => _toggleZoom(viewport),
      child: InteractiveViewer(
        transformationController: _transform,
        constrained: false,
        maxScale: 8,
        child: child,
      ),
    );
  }
}
