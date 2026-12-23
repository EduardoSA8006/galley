import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/open_mark.dart';
import '../lib/page_probe.dart';
import 'support/timings.dart';

/// Página falsa, com os nomes que o [contentOf] lê.
final class _Page extends RenderBox {
  _Page(Object content) : snapshot = (content: content);
  ({Object content}) snapshot;
}

void main() {
  const none = (verdict: PageVerdict.none, page: null, content: null);
  late int now;
  late int frame;
  late int inspections;
  late PageHit shown;
  late MarkRecorder recorder;
  OpenMark? mark;

  void start({
    Duration observe = const Duration(seconds: 2),
    int? focusedSinceUs = 0,
  }) {
    recorder = MarkRecorder(
      inspect: () {
        inspections++;
        return shown;
      },
      frameNumber: () => frame,
      nowUs: () => now,
      observe: observe,
    );
    if (focusedSinceUs != null) recorder.onFocus(focusedSinceUs);
    recorder.result.then((m) => mark = m);
  }

  setUp(() {
    now = 0;
    frame = 0;
    inspections = 0;
    shown = none;
    mark = null;
  });

  _Page attachedPage(Object content) {
    final page = _Page(content)..attach(PipelineOwner());
    addTearDown(() {
      if (page.attached) page.detach();
    });
    return page;
  }

  PageHit hitOf(_Page page, [PageVerdict verdict = PageVerdict.ok]) =>
      (verdict: verdict, page: page, content: page.snapshot.content);

  /// O quadro [number] termina 1 ms depois de montado, em [at] µs.
  void endFrame(int number, {required int at}) {
    frame = number;
    now = at + 1000;
    recorder.onFrameEnd();
  }

  /// Avança o relógio do medidor junto com o dos temporizadores.
  Future<void> advance(WidgetTester tester, Duration d) async {
    now += d.inMicroseconds;
    await tester.pump(d);
  }

  for (final timingsFirst in [false, true]) {
    testWidgets('a marca é a do quadro da página, com os tempos '
        '${timingsFirst ? 'antes' : 'depois'} dela', (tester) async {
      start();
      final batch = [
        for (final n in [6, 7, 8]) frameTiming(n, at: n * 16000),
      ];
      endFrame(6, at: 6 * 16000);
      shown = hitOf(attachedPage('p'));
      if (timingsFirst) recorder.onTimings(batch);
      endFrame(7, at: 7 * 16000);
      endFrame(8, at: 8 * 16000);
      if (!timingsFirst) recorder.onTimings(batch);
      await advance(tester, const Duration(milliseconds: 2100));
      expect(mark!.rasterFinishUs, 7 * 16000 + 8000);
      expect(mark!.changedAtUs, isNull);
      expect(mark!.invalid, isNull);
      expect(inspections, 2, reason: 'não procura mais depois de achar');
    });
  }

  testWidgets('só completa depois da observação', (tester) async {
    start();
    shown = hitOf(attachedPage('p'));
    endFrame(1, at: 0);
    recorder.onTimings([frameTiming(1, at: 0)]);
    await advance(tester, const Duration(milliseconds: 1990));
    expect(mark, isNull);
    await advance(tester, const Duration(milliseconds: 20));
    expect(mark!.rasterFinishUs, 8000);
  });

  testWidgets('sem observação, completa com os tempos', (tester) async {
    start(observe: Duration.zero);
    shown = hitOf(attachedPage('p'));
    endFrame(1, at: 0);
    await tester.pump();
    expect(mark, isNull);
    now = 9000;
    recorder.onTimings([frameTiming(1, at: 0)]);
    await tester.pump();
    expect(mark!.rasterFinishUs, 8000);
  });

  testWidgets('conteúdo trocado depois da marca', (tester) async {
    start();
    final page = attachedPage('p');
    shown = hitOf(page);
    endFrame(1, at: 0);
    recorder.onTimings([frameTiming(1, at: 0)]);
    page.snapshot = (content: 'outro');
    shown = hitOf(page);
    endFrame(2, at: 299000);
    endFrame(3, at: 400000);
    await advance(tester, const Duration(milliseconds: 2100));
    expect(mark!.rasterFinishUs, 8000);
    expect(mark!.changedAtUs, 300000);
  });

  testWidgets('página substituída por outra conta como troca', (tester) async {
    start();
    final page = attachedPage('p');
    shown = hitOf(page);
    endFrame(1, at: 0);
    recorder.onTimings([frameTiming(1, at: 0)]);
    page.detach();
    shown = hitOf(attachedPage('nova'));
    endFrame(2, at: 299000);
    endFrame(3, at: 400000);
    await advance(tester, const Duration(milliseconds: 2100));
    expect(mark!.changedAtUs, 300000);
  });

  testWidgets('página errada e aviso encerram na hora', (tester) async {
    for (final (verdict, reason) in [
      (PageVerdict.wrongPage, 'pagina-errada'),
      (PageVerdict.unavailable, 'capitulo-indisponivel'),
    ]) {
      mark = null;
      start();
      shown = hitOf(attachedPage('p'), verdict);
      endFrame(1, at: 0);
      await tester.pump();
      expect(mark!.invalid, reason);
      expect(mark!.rasterFinishUs, isNull);
    }
  });

  testWidgets('página que vira aviso ou outra na observação invalida', (
    tester,
  ) async {
    for (final (verdict, reason) in [
      (PageVerdict.wrongPage, 'pagina-errada'),
      (PageVerdict.unavailable, 'capitulo-indisponivel'),
    ]) {
      mark = null;
      start();
      final page = attachedPage('p');
      shown = hitOf(page);
      endFrame(1, at: 0);
      recorder.onTimings([frameTiming(1, at: 0)]);
      page.snapshot = (content: 'outro');
      shown = hitOf(page, verdict);
      endFrame(2, at: 300000);
      await tester.pump();
      expect(mark!.invalid, reason);
    }
  });

  /// Abre com a marca em 8 ms, sem a janela ter ganho o foco ainda.
  void markWithoutFocus({required Duration observe}) {
    mark = null;
    start(observe: observe, focusedSinceUs: null);
    shown = hitOf(attachedPage('p'));
    endFrame(1, at: 0);
    now = 9000;
    recorder.onTimings([frameTiming(1, at: 0)]);
  }

  testWidgets('foco: vale até o fim da observação', (tester) async {
    const observe = Duration(seconds: 2);
    markWithoutFocus(observe: observe);
    await advance(tester, const Duration(milliseconds: 1900));
    recorder.onFocus(now);
    await advance(tester, const Duration(milliseconds: 200));
    expect(mark!.rasterFinishUs, 8000);

    markWithoutFocus(observe: observe);
    await advance(tester, const Duration(milliseconds: 2100));
    expect(mark!.invalid, 'nunca-teve-foco');

    markWithoutFocus(observe: observe);
    recorder.onFocus(now);
    await advance(tester, const Duration(milliseconds: 100));
    recorder.onFocus(null);
    await tester.pump();
    expect(mark!.invalid, 'sem-foco');
  });

  testWidgets('foco sem observação: espera até o prazo fixo', (tester) async {
    markWithoutFocus(observe: Duration.zero);
    await advance(tester, const Duration(milliseconds: 400));
    expect(mark, isNull);
    recorder.onFocus(now);
    await tester.pump();
    expect(mark!.rasterFinishUs, 8000);

    markWithoutFocus(observe: Duration.zero);
    await advance(tester, const Duration(milliseconds: 600));
    expect(mark!.invalid, 'nunca-teve-foco');

    markWithoutFocus(observe: Duration.zero);
    recorder.onFocus(null);
    await tester.pump();
    expect(mark!.invalid, 'sem-foco');
  });

  testWidgets('falha de pintura na observação invalida; outro aviso não', (
    tester,
  ) async {
    for (final (code, reason) in [
      ('reader.paintFailed', 'falha-de-pintura'),
      ('style.unknownProperty', null),
    ]) {
      mark = null;
      start();
      shown = hitOf(attachedPage('p'));
      endFrame(1, at: 0);
      recorder.onTimings([frameTiming(1, at: 0)]);
      recorder.onDiagnostic(code);
      await advance(tester, const Duration(milliseconds: 2100));
      expect(mark!.invalid, reason);
    }
  });

  testWidgets('sem página ou sem os tempos do quadro: marca-ausente', (
    tester,
  ) async {
    for (final page in [none, hitOf(attachedPage('p'))]) {
      mark = null;
      start();
      shown = page;
      endFrame(1, at: 0);
      recorder.onTimings([frameTiming(2, at: 0)]);
      await advance(tester, const Duration(milliseconds: 19900));
      expect(mark, isNull);
      await advance(tester, const Duration(milliseconds: 200));
      expect(mark!.invalid, 'marca-ausente');
    }
  });

  testWidgets('perda de foco e abertura que falha', (tester) async {
    start();
    recorder.onFocus(null);
    await tester.pump();
    expect(mark!.invalid, 'sem-foco');

    start();
    recorder.onOpenFailed();
    await tester.pump();
    expect(mark!.invalid, 'marca-ausente');
  });

  testWidgets('relógio com outra origem: a abertura não vale', (tester) async {
    for (final offset in [
      // `DateTime.now()`, muito à frente, e um `Stopwatch`, que começa em 0.
      DateTime(2026).microsecondsSinceEpoch,
      -5000000,
    ]) {
      mark = null;
      start();
      shown = hitOf(attachedPage('p'));
      frame = 1;
      now = 5001000 + offset;
      recorder.onFrameEnd();
      recorder.onTimings([frameTiming(1, at: 5000000)]);
      await tester.pump();
      expect(mark!.invalid, 'relogios-diferentes');
    }
  });
}
