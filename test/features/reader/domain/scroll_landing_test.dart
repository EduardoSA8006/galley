// A conta do pouso de um salto na rolagem (#88): o alinhamento do alvo.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart';

void main() {
  double land(
    double alignment, {
    double top = 40,
    double bottom = 20,
    double lineHeight = 20,
    double chapterTop = double.negativeInfinity,
  }) => scrollLanding(
    1000,
    ScrollInsets(top: top, bottom: bottom),
    alignment: alignment,
    lineHeight: lineHeight,
    viewport: 600,
    chapterTop: chapterTop,
  );

  test('topo, um terço, meio e base da área descoberta', () {
    expect(land(0), 960);
    expect(land(1 / 3), closeTo(786.67, 0.01));
    expect(land(0.5), 700);
    expect(land(1), 440);
    expect(land(1, top: 0, bottom: 0), 420);
    expect(scrollLanding(1000, ScrollInsets(top: 40)), 960);
  });

  test('linha mais alta que a área: o topo', () {
    expect(land(1, lineHeight: 600), 960);
    expect(land(0.5, lineHeight: 5000), 960);
  });

  test('não sobe além do começo do capítulo', () {
    expect(land(1, chapterTop: 900), 860);
    expect(land(1, chapterTop: 1000), 960);
    expect(land(1, chapterTop: 0), 440);
  });

  test('normalizeAlignment', () {
    expect(normalizeAlignment(-1), 0);
    expect(normalizeAlignment(2), 1);
    expect(normalizeAlignment(double.nan), 0);
    expect(normalizeAlignment(double.infinity), 1);
    expect(normalizeAlignment(double.negativeInfinity), 0);
    expect(normalizeAlignment(0.25), 0.25);
  });
}
