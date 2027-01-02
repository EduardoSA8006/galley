import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/estimate_job.dart';

import '../../../support/scheduler_rig.dart';

/// Medidor que dobra a largura intrínseca (calibração de 1 em/caractere
/// no lugar dos 0,5 do medidor falso) e registra os estilos pedidos.
final class _WideMeasurer implements TextMeasurer {
  _WideMeasurer(this.inner);

  final TextMeasurer inner;
  final List<TextStyleSpec> styles = [];

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    styles.add(spec.baseStyle);
    return _Wide(inner.layout(spec, width));
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _Wide(inner.relayout((previous as _Wide).inner, width));
}

final class _Wide implements MeasuredParagraph {
  _Wide(this.inner);

  final MeasuredParagraph inner;

  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth * 2;

  @override
  ParagraphSpec get spec => inner.spec;

  @override
  int offsetAt(double x, double y) => inner.offsetAt(x, y);

  @override
  List<LayoutRect> boxesFor(int start, int end) => inner.boxesFor(start, end);

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);

  @override
  double get width => inner.width;

  @override
  double get height => inner.height;

  @override
  int get lineCount => inner.lineCount;

  @override
  LineInfo lineAt(int index) => inner.lineAt(index);

  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);

  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes => inner.paintedPlaceholderBoxes;

  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;

  @override
  void dispose() => inner.dispose();
}

/// Livro com várias chaves de calibração (família x peso x itálico).
Future<Rig> _openMultiKey() => Rig.open(
  chapters: 2,
  lines: 20,
  body: (spine) {
    final text = List.filled(400, 'palavra').join(' ');
    return '<p style="font-family:Aa">$text</p>'
        '<p style="font-family:Bb;font-weight:700">$text</p>'
        '<p style="font-family:Cc;font-style:italic">$text</p>'
        '<p style="font-family:Dd">$text</p>';
  },
);

void main() {
  late Rig rig;

  tearDown(() async => rig.close());

  EstimateJob job({
    TextMeasurer? measurer,
    FontContext? fonts,
    void Function()? onEstimate,
    void Function()? onStatsDone,
  }) => EstimateJob(
    source: rig.source,
    paginator: rig.paginator,
    measurer: measurer ?? rig.measurer,
    config: () => rig.paginator.config,
    fonts: () => fonts ?? const FontContext(),
    schedule: rig.scheduler.addIdleWork,
    onEstimate: onEstimate,
    onStatsDone: onStatsDone,
  );

  test('estimativa antes da primeira página: total > 0 com o capítulo-alvo '
      'atrasado', () async {
    rig = await Rig.open();
    final hold = Completer<void>();
    rig.source.holdChapter[0] = hold;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    final slice = rig.driver.pump();
    await job().start();
    expect(rig.scheduler.targetReady, isFalse);
    expect(rig.paginator.index.length, 0);
    expect(rig.paginator.estimatedTotalPages, greaterThan(0));
    hold.complete();
    await slice;
  });

  test('calibração: uma chave por fatia ociosa, refaz setEstimates; '
      'completo → exato', () async {
    rig = await Rig.open();
    final wide = _WideMeasurer(rig.measurer);
    final j = job(
      measurer: wide,
      fonts: const FontContext(fallbackFamilies: ['Reserva']),
    );
    await j.start();
    final before = rig.paginator.estimatedTotalPages;
    expect(before, greaterThan(0));
    expect(j.pendingKeys, isNotEmpty);
    final keys = j.pendingKeys.length;
    // Só a fatia de calibração, sem layout: o total sobe (1 em/caractere).
    var more = true;
    var slices = 0;
    while (more) {
      more = await j.calibrationSlice(4000);
      slices++;
    }
    expect(slices, keys);
    expect(wide.styles, hasLength(keys));
    expect(wide.styles.first.fontSize, 16);
    expect(wide.styles.first.fontFamilies.last, 'Reserva');
    expect(j.calibration.emPerChar.values.first, closeTo(1, 1e-9));
    expect(rig.paginator.estimatedTotalPages, greaterThan(before));
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    expect(rig.paginator.estimatedTotalPages, rig.paginator.index.length);
  });

  group('setEstimates só quando a fila de calibração esvazia', () {
    test('K chaves: 1 setEstimates na coleta + 1 no fim da fila (não 1 + K); '
        'a estimativa só muda no fim', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final j = job(
        measurer: _WideMeasurer(rig.measurer),
        onEstimate: () => applies++,
      );
      await j.start();
      expect(applies, 1);
      final keys = j.pendingKeys.length;
      // Controle positivo: há mais de uma chave, senão o teste não prova.
      expect(keys, greaterThan(1));
      final before = rig.paginator.estimatedTotalPages;
      for (var i = 0; i < keys - 1; i++) {
        expect(await j.calibrationSlice(4000), isTrue);
        expect(applies, 1, reason: 'fila ainda não esvaziou');
        expect(rig.paginator.estimatedTotalPages, before);
      }
      expect(await j.calibrationSlice(4000), isFalse);
      expect(applies, 2);
      expect(rig.paginator.estimatedTotalPages, greaterThan(before));
    });

    test('fila vazia: a fatia não aplica nada', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final j = job(onEstimate: () => applies++);
      await j.start();
      while (await j.calibrationSlice(4000)) {}
      final done = applies;
      expect(await j.calibrationSlice(4000), isFalse);
      expect(applies, done);
    });

    test('erro numa chave: as demais valem e o fim da fila aplica uma vez '
        '(inclusive se a última é a que falha)', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final flaky = _FlakyMeasurer(rig.measurer);
      final j = job(measurer: flaky, onEstimate: () => applies++);
      await j.start();
      final keys = j.pendingKeys.length;
      expect(keys, greaterThan(1));
      flaky.failFrom = keys; // falha só na última chamada
      while (await j.calibrationSlice(4000)) {}
      expect(flaky.calls, keys);
      expect(j.calibration.emPerChar, hasLength(keys - 1));
      expect(applies, 2);
    });

    test('só falhas: nada medido, nenhum setEstimates extra', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final j = job(measurer: _ThrowingMeasurer(), onEstimate: () => applies++);
      await j.start();
      while (await j.calibrationSlice(4000)) {}
      expect(applies, 1);
    });

    test('restart com a fila a meio: aplica na hora com a calibração '
        'parcial, e o fim da fila aplica de novo', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final j = job(
        measurer: _WideMeasurer(rig.measurer),
        onEstimate: () => applies++,
      );
      await j.start();
      expect(await j.calibrationSlice(4000), isTrue);
      expect(applies, 1);
      j.restart(recollectStats: false);
      expect(applies, 2);
      while (await j.calibrationSlice(4000)) {}
      expect(applies, 3);
    });

    test('recoleta no meio da fila (livro/estilo novo): uma aplicação por '
        'coleta, e a fila restante termina em uma', () async {
      rig = await _openMultiKey();
      var applies = 0;
      final j = job(
        measurer: _WideMeasurer(rig.measurer),
        onEstimate: () => applies++,
      );
      await j.start();
      expect(await j.calibrationSlice(4000), isTrue);
      j.restart(recollectStats: true);
      await pumpEventQueue();
      await j.idle;
      expect(applies, 2);
      while (await j.calibrationSlice(4000)) {}
      expect(applies, 3);
      expect(j.pendingKeys, isEmpty);
    });
  });

  test('start agenda a calibração no idle pelo schedule', () async {
    rig = await Rig.open();
    final j = job();
    await j.start();
    expect(rig.driver.hasIdle, isTrue);
    await rig.driver.idleOnly(slices: 50);
    expect(j.pendingKeys, isEmpty);
    expect(j.calibration.emPerChar, isNotEmpty);
  });

  test('restart(recollectStats: true) pede stats() de novo; false só '
      'refaz a conta', () async {
    rig = await Rig.open();
    final j = job();
    await j.start();
    expect(rig.source.statsCalls, 1);
    j.restart(recollectStats: false);
    expect(rig.source.statsCalls, 1);
    j.restart(recollectStats: true);
    await pumpEventQueue();
    await j.idle;
    expect(rig.source.statsCalls, 2);
    expect(rig.paginator.estimatedTotalPages, greaterThan(0));
  });

  test('restart(recollectStats: false) depois de mudar o tamanho refaz a '
      'estimativa na hora', () async {
    rig = await Rig.open();
    final j = job();
    await j.start();
    final before = rig.paginator.estimatedTotalPages;
    await rig.paginator.reconfigure(
      config: const LayoutConfig(viewportWidth: 248, viewportHeight: 324),
      keep: const DocumentPosition(0, 0, 0),
    );
    j.restart(recollectStats: false);
    expect(rig.paginator.estimatedTotalPages, greaterThan(before * 2));
  });

  group('onStatsDone', () {
    test('uma vez por coleta, antes da estimativa; refazer só a conta não o '
        'chama', () async {
      rig = await Rig.open();
      final calls = <String>[];
      final j = job(
        onStatsDone: () => calls.add('fim'),
        onEstimate: () => calls.add('estimativa'),
      );
      await j.start();
      expect(calls, ['fim', 'estimativa']);
      j.restart(recollectStats: false);
      expect(calls, ['fim', 'estimativa', 'estimativa']);
      j.restart(recollectStats: true);
      await j.idle;
      expect(calls.where((c) => c == 'fim'), hasLength(2));
    });

    test('a coleta superada não o chama; a nova, sim', () async {
      rig = await Rig.open();
      final hold = rig.source.holdStats = Completer<void>();
      var done = 0;
      final j = job(onStatsDone: () => done++);
      final first = j.start();
      j.restart(recollectStats: true);
      hold.complete();
      await first;
      await j.idle;
      expect(rig.source.statsCalls, 2);
      expect(done, 1);
    });

    test('com o worker fechado, não é chamado', () async {
      rig = await Rig.open();
      var done = 0;
      var applies = 0;
      final j = job(onStatsDone: () => done++, onEstimate: () => applies++);
      await rig.inner.dispose();
      await j.start();
      expect((done, applies), (0, 0));
    });
  });

  group('calibrationStyleOf', () {
    test("'A|B|400|false' → família 'A|B', peso 400, sem itálico", () {
      final s = calibrationStyleOf(
        'A|B|400|false',
        const FontContext(fallbackFamilies: ['X']),
      )!;
      expect(s.fontFamilies, ['A|B', 'X']);
      expect(s.fontWeight, 400);
      expect(s.italic, isFalse);
      expect(s.fontSize, 16);
    });

    test('itálico e chave inválida', () {
      expect(
        calibrationStyleOf('serif|700|true', const FontContext())!.italic,
        isTrue,
      );
      expect(calibrationStyleOf('semPeso', const FontContext()), isNull);
      expect(calibrationStyleOf('a|x|true', const FontContext()), isNull);
      expect(calibrationStyleOf('a|400|talvez', const FontContext()), isNull);
    });
  });

  test('calibrate que lança: a fatia não lança, pula a chave e termina '
      '(nada fica preso)', () async {
    rig = await Rig.open();
    var scheduled = 0;
    final j = EstimateJob(
      source: rig.source,
      paginator: rig.paginator,
      measurer: _ThrowingMeasurer(),
      config: () => rig.paginator.config,
      fonts: () => const FontContext(),
      schedule: (_) => scheduled++,
    );
    await j.start();
    expect(scheduled, 1);
    final keys = j.pendingKeys.length;
    var slices = 0;
    while (await j.calibrationSlice(4000)) {
      slices++;
    }
    expect(slices + 1, keys);
    expect(j.pendingKeys, isEmpty);
    expect(j.calibration.emPerChar, isEmpty);
    expect(rig.paginator.estimatedTotalPages, greaterThan(0));
  });
}

final class _ThrowingMeasurer implements TextMeasurer {
  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      throw StateError('medidor quebrado');

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      throw StateError('medidor quebrado');
}

/// Falha a partir da [failFrom]-ésima chamada de `layout` (1-based).
final class _FlakyMeasurer implements TextMeasurer {
  _FlakyMeasurer(this.inner);

  final TextMeasurer inner;
  int failFrom = 1 << 30;
  int calls = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    if (++calls >= failFrom) throw StateError('medidor quebrado');
    return inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}
