// Extensão da rolagem contínua (SP6 §8.5, §8.14.6; Task 19): capítulos
// estimados e exatos, deslocamentos, localização e a correção aplicada só
// pelas mudanças acima da âncora.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/domain/scroll_extent.dart';

void main() {
  ScrollExtentModel threeEstimated() {
    final m = ScrollExtentModel(chapterCount: 3, viewportHeight: 600);
    for (var c = 0; c < 3; c++) {
      m.setEstimate(c, 3000);
    }
    // As estimativas iniciais (âncora 0) não corrigem nada.
    expect(m.takeCorrection(), 0);
    return m;
  }

  test('sem estimativa, cada capítulo vale uma viewport', () {
    final m = ScrollExtentModel(chapterCount: 3, viewportHeight: 600);
    expect(m.totalExtent, 1800);
    expect(m.offsetOf(2), 1200);
    expect(m.isExact(0), isFalse);
  });

  test('mudança acima da âncora vira correção; offsetOf acompanha', () {
    final m = threeEstimated();
    expect(m.totalExtent, 9000);
    m.anchor = 2;
    m.setExact(0, 2500);
    expect(m.takeCorrection(), -500);
    expect(m.offsetOf(2), 5500);
    expect(m.isExact(0), isTrue);
    // Já tomada.
    expect(m.takeCorrection(), 0);
  });

  test('mudança na âncora ou abaixo dela → 0', () {
    final m = threeEstimated()..anchor = 1;
    m
      ..setExact(1, 1000)
      ..setExact(2, 100);
    expect(m.takeCorrection(), 0);
    expect(m.offsetOf(2), 4000);
    expect(m.totalExtent, 4100);
  });

  test('as mudanças acima se somam até serem tomadas', () {
    final m = threeEstimated()..anchor = 2;
    m
      ..setEstimate(0, 3200)
      ..setExact(1, 2000)
      ..setExact(0, 2900);
    expect(m.takeCorrection(), -1100);
  });

  test('estimativa não sobrescreve a exata; exata repetida não corrige', () {
    final m = threeEstimated()..anchor = 2;
    m.setExact(0, 2500);
    m.takeCorrection();
    m
      ..setEstimate(0, 9999)
      ..setExact(0, 2500);
    expect(m.offsetOf(1), 2500);
    expect(m.takeCorrection(), 0);
  });

  test('locate: capítulo e altura dentro dele; capítulo vazio é pulado', () {
    final m = ScrollExtentModel(chapterCount: 4, viewportHeight: 600)
      ..setExact(0, 1000)
      ..setExact(1, 0)
      ..setExact(2, 500)
      ..setEstimate(3, 600);
    expect(m.locate(0), (spine: 0, y: 0.0));
    expect(m.locate(999), (spine: 0, y: 999.0));
    expect(m.locate(1000), (spine: 2, y: 0.0));
    expect(m.locate(1499), (spine: 2, y: 499.0));
    expect(m.locate(1500), (spine: 3, y: 0.0));
    // Fora da faixa: preso nas bordas.
    expect(m.locate(-10), (spine: 0, y: 0.0));
    expect(m.locate(5000), (spine: 3, y: 600.0));
  });

  test('valores degenerados não quebram as contas', () {
    final m = ScrollExtentModel(chapterCount: 2, viewportHeight: double.nan)
      ..setEstimate(0, double.infinity)
      ..setExact(1, -5);
    expect(m.totalExtent.isFinite, isTrue);
    expect(m.totalExtent, greaterThanOrEqualTo(0));
    expect(m.locate(double.nan).spine, inInclusiveRange(0, 1));
    final empty = ScrollExtentModel(chapterCount: 0, viewportHeight: 600);
    expect(empty.totalExtent, 0);
    expect(empty.locate(100), (spine: 0, y: 0.0));
    expect(empty.takeCorrection(), 0);
  });

  test('takeCorrectionAt: a âncora sai do deslocamento na geometria de '
      'antes das mudanças', () {
    // O topo rolou para o capítulo 2 (deslocamento 6100) desde o último
    // layout (âncora ainda 0); o 0 e o 1 mudam antes do quadro.
    final m = threeEstimated()
      ..setExact(0, 2500)
      ..setExact(1, 3100)
      ..setExact(2, 10);
    expect(m.takeCorrectionAt(6100), -400);
    expect(m.anchor, 2);
    // No capítulo 1 da geometria antiga: só o 0 conta.
    final n = threeEstimated()
      ..setExact(0, 2500)
      ..setExact(1, 100);
    expect(n.takeCorrectionAt(5999), -500);
    expect(n.anchor, 1);
    expect(n.takeCorrectionAt(5999), 0);
  });

  test('capítulo fora do intervalo é ignorado', () {
    final m = threeEstimated()
      ..setExact(-1, 10)
      ..setExact(7, 10);
    expect(m.totalExtent, 9000);
  });
}
