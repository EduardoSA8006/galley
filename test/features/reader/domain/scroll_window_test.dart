// Janela da rolagem (spec D2, Task 2.4): quantas faixas à frente e atrás
// pela velocidade, o teto de faixas montadas e a velocidade do arraste.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/domain/scroll_window.dart';

void main() {
  group('scrollWindowFor', () {
    test('N pela velocidade, de 2 a 4, mais 1 atrás', () {
      expect(scrollWindowFor(2000, stripHeight: 700), (
        ahead: 2,
        behind: 1,
        direction: 1,
      ));
      expect(scrollWindowFor(5000, stripHeight: 700).ahead, 3);
      expect(scrollWindowFor(8000, stripHeight: 700).ahead, 4);
      expect(scrollWindowFor(50000, stripHeight: 700).ahead, 4);
      expect(scrollWindowFor(100, stripHeight: 700).ahead, 2);
    });

    test('o sentido vem do sinal', () {
      expect(scrollWindowFor(-8000, stripHeight: 700).direction, -1);
      expect(scrollWindowFor(-8000, stripHeight: 700).ahead, 4);
      expect(scrollWindowFor(-8000, stripHeight: 700).behind, 1);
    });

    test('parado (|v| < 1 px/s): em repouso', () {
      expect(scrollWindowFor(0.5, stripHeight: 700), kRestingWindow);
      expect(scrollWindowFor(-0.5, stripHeight: 700), kRestingWindow);
      expect(scrollWindowFor(0, stripHeight: 700), kRestingWindow);
      expect(kRestingWindow, (ahead: 1, behind: 1, direction: 0));
    });

    test('velocidade ou altura degeneradas: em repouso ou o máximo', () {
      expect(scrollWindowFor(double.nan, stripHeight: 700), kRestingWindow);
      expect(scrollWindowFor(double.infinity, stripHeight: 700).ahead, 4);
      expect(scrollWindowFor(2000, stripHeight: 0).ahead, 4);
    });
  });

  test('readingSpeedFor: 3 telas por segundo', () {
    expect(readingSpeedFor(700), 2100);
    expect(kReadingScreensPerSecond, 3);
  });

  group('capStrips', () {
    test('acima do teto: sai a de trás, depois as mais distantes', () {
      expect(capStrips(2, [1, 2, 3, 4, 5, 6, 7], 0), [1, 2, 3, 4, 5, 6]);
      expect(capStrips(2, [1, 2, 3, 4, 5, 6], 0), [1, 2, 3, 4, 5, 6]);
      expect(capStrips(7, [1, 2], 0), [1]);
      expect(capStrips(8, [1, 2], 0), isEmpty);
      expect(capStrips(9, [1, 2], 0), isEmpty);
    });

    test('dentro do teto: a janela e a de trás, nessa ordem', () {
      expect(capStrips(2, [1, 2, 3, 4], 0), [1, 2, 3, 4, 0]);
      expect(capStrips(2, [1, 2, 3, 4], null), [1, 2, 3, 4]);
      expect(capStrips(1, [1, 2], 0, max: 3), [1, 2]);
      expect(kMaxMountedStrips, 8);
    });
  });

  group('ScrollVelocity', () {
    test('média dos últimos ~100 ms; amostras velhas saem', () {
      final v = ScrollVelocity()
        ..add(Duration.zero, 0)
        ..add(const Duration(milliseconds: 16), 80)
        ..add(const Duration(milliseconds: 32), 160);
      expect(v.pxPerSecond, closeTo(5000, 1));
      v.add(const Duration(milliseconds: 300), 160);
      expect(v.pxPerSecond, 0);
      expect(kDragVelocityWindow, const Duration(milliseconds: 100));
    });

    test('para trás é negativa; uma amostra só ou reset: 0', () {
      final v = ScrollVelocity()..add(Duration.zero, 500);
      expect(v.pxPerSecond, 0);
      v.add(const Duration(milliseconds: 50), 400);
      expect(v.pxPerSecond, closeTo(-2000, 1));
      v.reset();
      expect(v.pxPerSecond, 0);
      v.add(const Duration(milliseconds: 60), 0);
      expect(v.pxPerSecond, 0);
    });

    test('tempo que não anda não divide por zero', () {
      final v = ScrollVelocity()
        ..add(const Duration(milliseconds: 10), 0)
        ..add(const Duration(milliseconds: 10), 50);
      expect(v.pxPerSecond.isFinite, isTrue);
    });
  });
}
