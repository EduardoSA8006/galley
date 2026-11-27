import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';

import '../../../support/real_fonts.dart';

void main() {
  setUpAll(loadRealFonts);

  test('calibração com o medidor real: valor plausível e independente do '
      'tamanho', () {
    final small = calibrate(FlutterTextMeasurer(), [realStyle(fontSize: 12)]);
    final large = calibrate(FlutterTextMeasurer(), [realStyle(fontSize: 30)]);
    final em = small.emPerCharFor(kSerif, 400, false);
    expect(em, inInclusiveRange(0.35, 0.65));
    expect(large.emPerCharFor(kSerif, 400, false), closeTo(em, 0.02));
  });
}
