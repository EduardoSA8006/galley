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
      ..setExact(2, 200);
    expect(m.takeCorrectionAt(6100), -400);
    expect(m.anchor, 2);
    // No capítulo 1 da geometria antiga: só o 0 conta.
    final n = threeEstimated()
      ..setExact(0, 2500)
      ..setExact(1, 2999.5);
    expect(n.takeCorrectionAt(5999), -500);
    expect(n.anchor, 1);
    expect(n.takeCorrectionAt(5999), 0);
  });

  group('takeCorrectionAt: o capítulo do topo encolhe', () {
    test('o topo além da altura nova vai para a mesma proporção, junto da '
        'correção dos capítulos acima', () {
      final m = threeEstimated()
        ..setExact(0, 2500)
        ..setExact(1, 3100)
        ..setExact(2, 10);
      // 100 px dentro do 2 (de 3000) → 1/3 px dentro dele (de 10).
      final c = m.takeCorrectionAt(6100);
      expect(c, moreOrLessEquals(-400 + 100 * 10 / 3000 - 100, epsilon: 1e-9));
      expect(m.anchor, 2);
      final at = m.locate(6100 + c);
      expect(at.spine, 2);
      expect(at.y, moreOrLessEquals(1 / 3, epsilon: 1e-9));
      // Já tomada: o quadro seguinte não corrige de novo.
      expect(m.takeCorrectionAt(6100 + c), 0);

      final n = threeEstimated()
        ..setExact(0, 2500)
        ..setExact(1, 100);
      final d = n.takeCorrectionAt(5999);
      expect(d, moreOrLessEquals(-500 + 2999 / 30 - 2999, epsilon: 1e-9));
      expect(n.locate(5999 + d).spine, 1);
      expect(n.takeCorrectionAt(5999 + d), 0);
    });

    test('o topo que ainda cabe não se move; no fim exato, sim', () {
      for (final (y, moves) in [(999.0, false), (1000.0, true)]) {
        final m = threeEstimated()..setExact(1, 1000);
        final c = m.takeCorrectionAt(3000 + y);
        expect(c, moves ? moreOrLessEquals(1000 / 3 - 1000) : 0, reason: '$y');
        expect(m.locate(3000 + y + c).spine, 1, reason: '$y');
      }
    });

    test('capítulo que cresce ou que fica sem altura: só os de cima', () {
      final grown = threeEstimated()
        ..setExact(0, 2500)
        ..setExact(1, 4000);
      expect(grown.takeCorrectionAt(5999), -500);
      final empty = threeEstimated()
        ..setExact(0, 2500)
        ..setExact(1, 0);
      expect(empty.takeCorrectionAt(5999), -500);
    });

    test('duas mudanças antes do quadro contam como uma', () {
      final m = threeEstimated()
        ..setEstimate(1, 2000)
        ..setExact(1, 600);
      final c = m.takeCorrectionAt(3000 + 2500);
      expect(c, moreOrLessEquals(500 - 2500, epsilon: 1e-9));
    });

    test('último capítulo: fica nele; o seguinte ao do topo não conta', () {
      final m = threeEstimated()..setExact(2, 600);
      expect(
        m.takeCorrectionAt(6000 + 1500),
        moreOrLessEquals(300 - 1500, epsilon: 1e-9),
      );
      expect(m.anchor, 2);
      final n = threeEstimated()..setExact(2, 600);
      expect(n.takeCorrectionAt(5999), 0);
    });
  });

  test('capítulo fora do intervalo é ignorado', () {
    final m = threeEstimated()
      ..setExact(-1, 10)
      ..setExact(7, 10);
    expect(m.totalExtent, 9000);
  });

  group('capítulo parcial', () {
    /// Três capítulos de 3.000 px estimados, telas de 600.
    ScrollExtentModel partial(double published) {
      final m = threeEstimated()..setPartial(0, published, 3000);
      m.takeCorrection();
      return m;
    }

    test('a altura é a estimativa ou uma tela além do que está pronto', () {
      final m = threeEstimated();
      expect(m.publishedOf(0), 0);
      expect(m.setPartial(0, 1200, 3000), isTrue);
      expect(m.publishedOf(0), 1200);
      expect(m.extentOf(0), 3000);
      expect(m.isExact(0), isFalse);
      expect(m.setPartial(0, 1200, 3000), isFalse);
      // Só o pronto cresce: também conta como mudança.
      expect(m.setPartial(0, 1800, 3000), isTrue);
      expect(m.setPartial(0, 2700, 3000), isTrue);
      expect(m.extentOf(0), 3300);
      // Uma estimativa nova não corta o que está pronto.
      m.setEstimate(0, 1000);
      expect(m.extentOf(0), 3300);
      m.setEstimate(0, 5000);
      expect(m.extentOf(0), 5000);
      m.setExact(0, 4000);
      expect(m.publishedOf(0), 4000);
      expect(m.setPartial(0, 100, 100), isFalse);
      expect(m.extentOf(0), 4000);
    });

    test('solto e pedido de novo: a mesma altura', () {
      final m = threeEstimated()..setPartial(0, 4200, 3000);
      expect(m.extentOf(0), 4800);
      m.takeCorrection();
      m.setPartial(0, 0, 3000);
      expect(m.publishedOf(0), 0);
      expect(m.extentOf(0), 4800);
      m.setPartial(0, 600, 3000);
      expect(m.extentOf(0), 4800);
      expect(m.takeCorrectionAt(5000, viewport: 600), 0);
    });

    test('topo no texto pronto: nada se move, completando maior ou menor', () {
      for (final exact in [2000.0, 9000.0]) {
        final m = partial(1200)..setExact(0, exact);
        expect(m.takeCorrectionAt(900, viewport: 600), 0);
      }
    });

    test('topo no esqueleto: mesma distância do começo', () {
      final m = partial(1200)..setExact(0, 9000);
      expect(m.takeCorrectionAt(2000, viewport: 600), 0);
      expect(m.locate(2000), (spine: 0, y: 2000));
    });

    test('topo no esqueleto e altura final menor: a mesma proporção do '
        'trecho que faltava', () {
      // De 1.200 a 3.000, o topo em 2.100 está na metade; de 1.200 a 1.800,
      // a metade é 1.500.
      final m = partial(1200)..setExact(0, 1800);
      expect(m.takeCorrectionAt(2100, viewport: 600), -600);
      // Quase no fim: nem no texto já lido, nem no capítulo seguinte.
      final n = partial(1200)..setExact(0, 1800);
      final at = 2399 + n.takeCorrectionAt(2399, viewport: 600);
      expect(at, inExclusiveRange(1200, 1800));
    });

    test('esqueleto no topo e o capítulo seguinte na tela: o texto dele não '
        'se move', () {
      for (final exact in [2500.0, 9000.0]) {
        final m = threeEstimated()
          ..setPartial(0, 1200, 3000)
          ..setPartial(1, 1200, 3000);
        m.takeCorrection();
        // O capítulo 1 aparece 200 px abaixo do topo.
        m.setExact(0, exact);
        final at = 2800 + m.takeCorrectionAt(2800, viewport: 600);
        expect(m.offsetOf(1) - at, 200);
        expect(m.anchor, 1);
      }
      // Fora da tela, vale a distância do começo.
      final m = threeEstimated()
        ..setPartial(0, 1200, 3000)
        ..setPartial(1, 1200, 3000);
      m.takeCorrection();
      m.setExact(0, 9000);
      expect(m.takeCorrectionAt(2300, viewport: 600), 0);
    });

    test('o seguinte na tela só com esqueleto não é âncora', () {
      final m = partial(1200)..setExact(0, 9000);
      expect(m.takeCorrectionAt(2800, viewport: 600), 0);
      expect(m.anchor, 0);
    });

    test('o texto que chegou desde o último layout ainda não é âncora', () {
      final m = partial(1200);
      m
        ..setPartial(1, 1200, 3000)
        ..setExact(0, 9000);
      expect(m.takeCorrectionAt(2800, viewport: 600), 0);
    });
  });
}
