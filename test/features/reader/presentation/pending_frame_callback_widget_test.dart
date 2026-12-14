// #51: o leitor de produção (worker em isolate e `SchedulerFrameDriver`)
// sob um widget que imita o flutter_riverpod 3.3.1: a cada build ele
// registra um callback de quadro com `scheduleNewFrame: false`, que dá
// `setState` e se registra de novo no build seguinte. Sem quadro pedido,
// o callback fica pendente e a estratégia padrão recusa a ociosa; o resto
// do livro e as vizinhas do modo Páginas (só montadas no ocioso) nunca
// vinham: `layoutComplete` ficava false e o arrasto não virava.
import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../../../support/reader_fixture.dart';
import '../../../support/spin_guard.dart';

String _body(int c) => [
  for (var i = 0; i < 120; i++)
    '<p id="p$i">Cap $c, parágrafo $i. ${'palavra ' * 40}</p>',
].join();

/// Imita o flutter_riverpod 3.3.1: callback de quadro sem pedir quadro.
class _RiverpodLike extends StatefulWidget {
  const _RiverpodLike({required this.child});

  final Widget child;

  @override
  State<_RiverpodLike> createState() => _RiverpodLikeState();
}

class _RiverpodLikeState extends State<_RiverpodLike> {
  @override
  Widget build(BuildContext context) {
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      if (mounted) setState(() {});
    }, scheduleNewFrame: false);
    return widget.child;
  }
}

Future<GalleyController> _open(WidgetTester tester, ReadingMode mode) async {
  tester.view
    ..physicalSize = const Size(400, 700)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final book = (await tester.runAsync(
    () => readerBook(chapters: 3, body: _body),
  ))!;
  addTearDown(() => tester.runAsync(book.close));
  final controller = GalleyController()..layout = GalleyLayout(mode: mode);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: _RiverpodLike(child: GalleyReader(controller: controller)),
    ),
  );
  unawaited(controller.open(book));
  await _frames(tester, 500, () => controller.value.status is ReaderReady);
  expect(controller.value.status, isA<ReaderReady>());
  return controller;
}

/// O worker anda no tempo real; os quadros, no falso.
Future<void> _frames(
  WidgetTester tester,
  int n, [
  bool Function()? done,
]) async {
  for (var i = 0; i < n && !(done?.call() ?? false); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _close(WidgetTester tester, GalleyController c) async {
  await tester.pumpWidget(const SizedBox.shrink());
  c.dispose();
  await tester.pump(const Duration(seconds: 1));
}

/// Controle: o imitador vale (callback pendente, nenhum quadro pedido).
void _expectMimic(WidgetTester tester) {
  expect(tester.binding.transientCallbackCount, greaterThan(0));
  expect(tester.binding.hasScheduledFrame, isFalse);
}

void main() {
  testWidgets('callback de quadro sem quadro pedido: o layout do livro '
      'completa (#51)', (tester) async {
    final spin = SpinGuard();
    final c = await _open(tester, ReadingMode.singlePage);
    await _frames(tester, 600, () => c.value.layoutComplete);
    await tester.pump(const Duration(milliseconds: 16));
    _expectMimic(tester);
    expect(c.value.layoutComplete, isTrue);
    expect(c.value.pageIsEstimate, isFalse);
    expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
    await _close(tester, c);
  });

  testWidgets('callback de quadro sem quadro pedido: o arrasto em Páginas '
      'vira (#51)', (tester) async {
    final c = await _open(tester, ReadingMode.singlePage);
    await _frames(tester, 60);
    _expectMimic(tester);
    final before = c.value.page!;
    await tester.timedDrag(
      find.byType(GalleyReader),
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await _frames(tester, 60);
    expect(c.value.page, before + 1);
    await _close(tester, c);
  });
}
