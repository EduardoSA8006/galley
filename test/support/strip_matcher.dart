import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import 'strip_description.dart';

export 'strip_description.dart';

/// Confere que [actual] mostra o mesmo que [expected], faixa a faixa.
void expectSameStrips(
  List<PageContent> actual,
  List<PageContent> expected, {
  String? reason,
  double tolerance = 0,
}) {
  final why = reason == null ? '' : '$reason: ';
  expect(actual.length, expected.length, reason: '${why}strip count');
  for (var k = 0; k < expected.length; k++) {
    final a = describeStrip(actual[k]);
    final b = describeStrip(expected[k]);
    // Só a primeira diferença: a faixa inteira não se lê.
    final i = firstDifference(a, b, tolerance: tolerance);
    if (i >= 0) {
      expect(
        i < a.length ? a[i] : '(none)',
        i < b.length ? b[i] : '(none)',
        reason: '${why}strip $k, line $i',
      );
    }
  }
}
