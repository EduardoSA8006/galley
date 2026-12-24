/// O que a vista da tabela mostra enquanto a tabela não vem.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

/// Quanto a espera dura antes de o [TableSpinner] aparecer: a tabela pequena
/// vem antes, e nada pisca.
const Duration _kDelay = Duration(milliseconds: 300);

/// O [placeholder] do app, ou um [TableSpinner] enquanto [loading], no tamanho
/// da área visível: num `InteractiveViewer` ou numa rolagem a vista não tem
/// limite, e o `Center` e o `SizedBox.expand` do app precisam de um.
@internal
class TableWaiting extends StatefulWidget {
  /// A espera com as cores do tema do leitor.
  const TableWaiting({
    super.key,
    required this.loading,
    required this.color,
    required this.background,
    this.placeholder,
  });

  /// A tabela está vindo; `false` se falhou ou se não há de onde vir.
  final bool loading;

  /// A cor do texto do tema.
  final Color color;

  /// A cor do fundo do tema.
  final Color background;

  /// O que o app dá.
  final Widget? placeholder;

  @override
  State<TableWaiting> createState() => _TableWaitingState();
}

class _TableWaitingState extends State<TableWaiting> {
  Timer? _delay;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(TableWaiting oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  void _sync() {
    if (!widget.loading || widget.placeholder != null) {
      _delay?.cancel();
      _delay = null;
      _late = false;
    } else {
      _delay ??= Timer(_kDelay, () => setState(() => _late = true));
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SizedBox.fromSize(
      size: _visibleSize(context, constraints),
      child:
          widget.placeholder ??
          (_late
              ? Center(
                  child: TableSpinner(
                    color: widget.color,
                    background: widget.background,
                  ),
                )
              : null),
    ),
  );
}

/// O maior tamanho em [constraints]; no eixo sem limite, o do primeiro
/// ancestral que tem um (a tela do `InteractiveViewer`, a janela da rolagem).
Size _visibleSize(BuildContext context, BoxConstraints constraints) {
  // Sem depender da tela, girá-la não refaria a espera.
  final screen = MediaQuery.maybeSizeOf(context) ?? Size.zero;
  var width = constraints.maxWidth;
  var height = constraints.maxHeight;
  for (
    var node = context.findRenderObject()?.parent;
    node != null && !(width.isFinite && height.isFinite);
    node = node.parent
  ) {
    if (node is! RenderBox) continue;
    final BoxConstraints(:maxWidth, :maxHeight) = node.constraints;
    if (!width.isFinite) width = maxWidth;
    if (!height.isFinite) height = maxHeight;
  }
  return constraints.constrain(
    Size(
      width.isFinite ? width : screen.width,
      height.isFinite ? height : screen.height,
    ),
  );
}

/// Um arco que gira, na cor do texto do tema sobre um disco da cor do fundo:
/// legível também com o app de outra cor em volta. A cor vai inteira, porque
/// translúcida o contraste cai abaixo de 3:1 no sépia. Parado se o sistema
/// pede sem animações.
@internal
class TableSpinner extends StatefulWidget {
  /// Um indicador de [color] sobre [background].
  const TableSpinner({
    super.key,
    required this.color,
    required this.background,
  });

  /// A cor do arco.
  final Color color;

  /// A cor do disco.
  final Color background;

  @override
  State<TableSpinner> createState() => _TableSpinnerState();
}

class _TableSpinnerState extends State<TableSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      unawaited(_turn.repeat());
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(40),
      painter: _SpinnerPainter(_turn, widget.color, widget.background),
    ),
  );
}

final class _SpinnerPainter extends CustomPainter {
  _SpinnerPainter(this.turn, this.color, this.background)
    : super(repaint: turn);

  final Animation<double> turn;
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas
      ..drawCircle(center, size.shortestSide / 2, Paint()..color = background)
      ..drawArc(
        Rect.fromCircle(center: center, radius: 10),
        2 * math.pi * turn.value - math.pi / 2,
        1.5 * math.pi,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
  }

  @override
  bool shouldRepaint(_SpinnerPainter old) =>
      old.color != color || old.background != background;
}
