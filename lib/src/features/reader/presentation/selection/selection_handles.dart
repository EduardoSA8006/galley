/// As alças da seleção (SP7 7a, spec §8.3): dois widgets num `Stack` sobre
/// as páginas, um em cada ponta, com alvo de toque de [kHandleTarget] px.
///
/// O reconhecedor de cada alça ganha a arena no `down`: arrastar uma alça
/// nunca vira a página nem rola. Escondidas (fora da tela, sem tirar o
/// reconhecedor de um arraste em curso) durante o long-press, uma virada
/// de página ou uma repaginação, e a ponta fora das páginas na tela.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:meta/meta.dart' show internal;

/// Lado do alvo de toque de uma alça (px).
const double kHandleTarget = 48;

/// Raio do botão desenhado de uma alça (px).
const double _knobRadius = 7;

/// Reconhecedor de arraste de uma alça: aceita o ponteiro já no `down`
/// (ganha a arena) e repassa o movimento até soltar.
final class _HandleDragRecognizer extends OneSequenceGestureRecognizer {
  _HandleDragRecognizer({super.debugOwner});

  ValueChanged<Offset>? onStart;
  ValueChanged<Offset>? onUpdate;
  VoidCallback? onEnd;

  int? _pointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    resolve(GestureDisposition.accepted);
    onStart?.call(event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      onUpdate?.call(event.position);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _finish();
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) _finish();
    super.rejectGesture(pointer);
  }

  void _finish() {
    if (_pointer == null) return;
    _pointer = null;
    onEnd?.call();
  }

  @override
  void didStopTrackingLastPointer(int pointer) => _finish();

  /// A alça saiu da árvore com o dedo nela (a seleção ou o livro acabou): o
  /// fim do arraste avisa as alças e o app, o que não pode acontecer com a
  /// árvore sendo finalizada; fica para depois do quadro.
  @override
  void dispose() {
    if (_pointer != null) {
      _pointer = null;
      final end = onEnd;
      SchedulerBinding.instance.addPostFrameCallback((_) => end?.call());
    }
    super.dispose();
  }

  @override
  String get debugDescription => 'selection handle';
}

/// Uma alça da seleção: o botão sob a ponta, num alvo de [kHandleTarget] ×
/// [kHandleTarget] px cujo topo central fica na base da linha da ponta.
@internal
class SelectionHandle extends StatelessWidget {
  /// Alça de [isStart] (início) ou de fim, na cor [color].
  const SelectionHandle({
    super.key,
    required this.isStart,
    required this.color,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  /// A alça do início (`false`: a do fim).
  final bool isStart;

  /// Cor do botão.
  final Color color;

  /// O dedo pegou a alça (posição global).
  final ValueChanged<Offset> onStart;

  /// O dedo andou (posição global).
  final ValueChanged<Offset> onUpdate;

  /// O dedo soltou ou o gesto acabou.
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        _HandleDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_HandleDragRecognizer>(
              () => _HandleDragRecognizer(debugOwner: this),
              (r) => r
                ..onStart = onStart
                ..onUpdate = onUpdate
                ..onEnd = onEnd,
            ),
      },
      child: SizedBox.square(
        dimension: kHandleTarget,
        child: CustomPaint(painter: _KnobPainter(color)),
      ),
    );
  }
}

/// O botão: uma haste curta da base da linha até um círculo.
final class _KnobPainter extends CustomPainter {
  _KnobPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final cx = size.width / 2;
    canvas
      ..drawRect(Rect.fromLTWH(cx - 1, 0, 2, _knobRadius), paint)
      ..drawCircle(Offset(cx, _knobRadius * 2), _knobRadius, paint);
  }

  @override
  bool shouldRepaint(_KnobPainter old) => old.color != color;
}

/// As duas alças sobre as páginas (preenche a área do leitor; fora delas,
/// o toque passa às vistas).
@internal
class SelectionHandles extends StatelessWidget {
  /// Alças de [gestures], na [color].
  const SelectionHandles({
    super.key,
    required this.gestures,
    required this.listenable,
    required this.color,
    required this.active,
  });

  /// Os gestos (estado e arraste).
  final SelectionGestures gestures;

  /// O que muda as alças: a seleção, a geometria na tela, os gestos.
  final Listenable listenable;

  /// Cor das alças.
  final Color color;

  /// Há seleção e os gestos estão ligados.
  final bool Function() active;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        if (!active()) return const SizedBox.shrink();
        final hidden = gestures.handlesHidden;
        final carets = gestures.caretRects();
        return Stack(
          alignment: Alignment.topLeft,
          clipBehavior: Clip.none,
          children: [
            _handle(true, carets.start, hidden),
            _handle(false, carets.end, hidden),
          ],
        );
      },
    );
  }

  Widget _handle(bool isStart, Rect? caret, bool hidden) {
    // O cursor já vem na borda lógica da ponta (largura zero).
    final x = caret?.left ?? 0.0;
    final y = caret?.bottom ?? 0.0;
    final off = hidden || caret == null || !x.isFinite || !y.isFinite;
    return Positioned(
      // As pontas trocam de papel no arraste: a chave fica com a alça
      // (o reconhecedor do dedo segue vivo).
      key: ValueKey(isStart),
      left: off ? 0 : x - kHandleTarget / 2,
      top: off ? 0 : y,
      width: kHandleTarget,
      height: kHandleTarget,
      child: Offstage(
        offstage: off,
        child: SelectionHandle(
          isStart: isStart,
          color: color,
          onStart: (g) => gestures.handleStart(isStart: isStart, global: g),
          onUpdate: gestures.handleUpdate,
          onEnd: gestures.handleEnd,
        ),
      ),
    );
  }
}
