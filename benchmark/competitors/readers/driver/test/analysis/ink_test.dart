import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

import '../support/frames.dart';

void main() {
  InkMask mask(Screen s) => inkMask(s.at(0), roi, luminanceThreshold: inkLum);

  group('iou', () {
    test('máscaras iguais → 1,0', () {
      expect(iou(mask(finalText()), mask(finalText())), 1.0);
    });

    test('máscaras disjuntas → 0,0', () {
      expect(iou(mask(finalText()), mask(provisionalText())), 0.0);
    });

    test('vazia × vazia → 1,0; vazia × com tinta → 0,0', () {
      expect(iou(mask(windowScreen()), mask(windowScreen())), 1.0);
      expect(iou(mask(windowScreen()), mask(finalText())), 0.0);
      expect(iou(mask(finalText()), mask(windowScreen())), 0.0);
    });

    test('sobreposição parcial', () {
      final a = mask(Screen()..fill(const Rect(2, 10, 10, 10), 0));
      final b = mask(Screen()..fill(const Rect(7, 10, 10, 10), 0));
      // 50 em comum, 150 na união.
      expect(iou(a, b), closeTo(50 / 150, 1e-9));
    });
  });

  test('inkFraction conta só a ROI e respeita exclude', () {
    final s = Screen()
      ..fill(const Rect(2, 10, 10, 5), 0) // 50 pixels na ROI
      ..fill(const Rect(0, 0, 54, 6), 0); // barra de status, fora da ROI
    final m = inkMask(s.at(0), roi, luminanceThreshold: inkLum);
    expect(inkFraction(m), closeTo(50 / 5000, 1e-12));
    final ex = inkMask(
      s.at(0),
      roi,
      luminanceThreshold: inkLum,
      exclude: const [Rect(2, 10, 5, 5)],
    );
    // 25 pixels de tinta sobre 4.975 elegíveis.
    expect(inkFraction(ex), closeTo(25 / 4975, 1e-12));
  });

  test('inkDiffFraction respeita exclude', () {
    final a = mask(finalText());
    final b = mask(finalText()..fill(const Rect(2, 55, 50, 12), 0));
    expect(inkDiffFraction(a, a), 0.0);
    expect(inkDiffFraction(a, b), greaterThan(0.05));
    expect(inkDiffFraction(a, b, exclude: const [band]), 0.0);
  });

  test('inkDiffFraction: denominador só com a ROI dentro do quadro', () {
    // ROI passando 20 linhas da borda de baixo: 50 × 110 pixels existem.
    const tall = Rect(2, 10, 50, 120);
    final a = inkMask(Screen().at(0), tall, luminanceThreshold: inkLum);
    final b = inkMask(
      (Screen()..fill(const Rect(2, 10, 55 ~/ 5, 5), 0)).at(0),
      tall,
      luminanceThreshold: inkLum,
    );
    expect(inkDiffFraction(a, b), closeTo(55 / 5500, 1e-12));
  });

  test('rowProfile: tinta por linha da ROI', () {
    final s = Screen()..fill(const Rect(4, 12, 7, 2), 0);
    final prof = rowProfile(mask(s));
    expect(prof.length, 100);
    expect(prof[2], 7);
    expect(prof[3], 7);
    expect(prof.where((v) => v != 0).length, 2);
  });

  test('meanAbsDiff na região, com exclude', () {
    final a = Screen().at(0);
    final b = (Screen()..fill(const Rect(2, 10, 10, 10), 155)).at(0);
    expect(meanAbsDiff(a, b, roi), closeTo(100 * 100 / 5000, 1e-9));
    expect(meanAbsDiff(a, b, roi, exclude: const [Rect(0, 0, 54, 20)]), 0.0);
  });

  group('touchPresent', () {
    test('200 pixels cinza-médios na caixa e minPixels 150 → true', () {
      final f = (Screen()..touch(syncBox)).at(0);
      expect(touchPresent(f, syncBox, touchSignature), isTrue);
    });

    test('texto preto na caixa → false', () {
      final f = (Screen()..fill(syncBox, 0)).at(0);
      expect(touchPresent(f, syncBox, touchSignature), isFalse);
    });

    test('texto cinza antisserrilhado fora da caixa (na faixa) → false', () {
      // Faixa inteira com cinza 160 (bordas antisserrilhadas do texto
      // deslizando), mas a caixa do toque fica limpa.
      final f = (Screen()..fill(band, 160)).at(0);
      expect(touchPresent(f, syncBox, touchSignature), isFalse);
      expect(touchPresent(f, buttonBox, touchSignature), isFalse);
    });
  });

  group('summarizeFrames', () {
    test(
      'mudança só dentro da faixa: changed sim, fora da faixa não',
      () async {
        final base = finalText();
        final inBand = base.copy()..fill(const Rect(2, 55, 50, 12), 0);
        final outBand = inBand.copy()..fill(const Rect(2, 80, 50, 12), 0);
        final fs = await summarizeFrames(
          streamOf([base.at(0), inBand.at(100), outBand.at(200)]),
          geometryWithBand,
          thresholds,
          inkLuminance: inkLum,
        );
        expect(fs.map((f) => f.tMs), [0, 100, 200]);
        expect(fs[1].changed, isTrue);
        expect(fs[1].changedOutsideBand, isFalse);
        expect(fs[2].changed, isTrue);
        expect(fs[2].changedOutsideBand, isTrue);
      },
    );

    test('uma linha de texto nova conta como mudança (I1)', () async {
      final base = finalText();
      // Linha curta e cinza: média de |Δ| abaixo do limiar, tinta trocada
      // em 0,8% da ROI.
      final line = base.copy()..fill(const Rect(4, 109, 20, 1), 100);
      final line2 = line.copy()..fill(const Rect(24, 109, 20, 1), 100);
      expect(meanAbsDiff(base.at(0), line2.at(0), roi), lessThan(2.0));
      final fs = await summarizeFrames(
        streamOf([base.at(0), line2.at(100)]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
      );
      expect(fs[1].changed, isTrue);
    });

    test('ruído do codec não é mudança', () async {
      final base = finalText();
      // Bordas antisserrilhadas perto do limiar (127) e ruído de ±3 níveis.
      base.fill(const Rect(48, 18, 1, 3), 127);
      final noisy = base.copy();
      for (var i = 0; i < noisy.pixels.length; i++) {
        final v = noisy.pixels[i] + (i % 7) - 3;
        noisy.pixels[i] = v.clamp(0, 255);
      }
      // 3 pixels cruzam o limiar (127 → 129): 0,06% da ROI.
      noisy.fill(const Rect(48, 18, 1, 3), 129);
      expect(
        inkDiffFraction(
          inkMask(base.at(0), roi, luminanceThreshold: inkLum),
          inkMask(noisy.at(0), roi, luminanceThreshold: inkLum),
        ),
        closeTo(3 / 5000, 1e-12),
      );
      final fs = await summarizeFrames(
        streamOf([base.at(0), noisy.at(100)]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
      );
      expect(fs[1].changed, isFalse);
    });

    test('sem faixa, changedOutsideBand igual a changed', () async {
      final base = finalText();
      final inBand = base.copy()..fill(const Rect(2, 55, 50, 12), 0);
      final fs = await summarizeFrames(
        streamOf([base.at(0), inBand.at(100)]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
      );
      expect(fs[1].changed, isTrue);
      expect(fs[1].changedOutsideBand, isTrue);
    });

    test('mudança só nas barras: changedOutsideBars falso', () async {
      final a = homeScreen();
      final b = a.copy()..fill(statusBar, 0);
      final fs = await summarizeFrames(
        streamOf([a.at(0), b.at(100)]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
      );
      expect(fs[1].changedOutsideBars, isFalse);
      expect(fs[1].changed, isFalse);
    });

    test('touchIn com assinatura; vazio sem ela', () async {
      final f = (homeScreen()..touch(syncBox)).at(0);
      final com = await summarizeFrames(
        streamOf([f]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
        touch: touchSignature,
      );
      expect(com.single.touchIn, {'sync'});
      final sem = await summarizeFrames(
        streamOf([f]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
      );
      expect(sem.single.touchIn, isEmpty);
    });
  });
}
