import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

void main() {
  group('GalleyLayout.copyWith', () {
    const base = GalleyLayout();

    test('sem argumentos é igual ao original', () {
      expect(base.copyWith(), base);
    });

    test('cada campo trocado sozinho muda só ele', () {
      final mode = base.copyWith(mode: ReadingMode.spread);
      expect(mode.mode, ReadingMode.spread);
      expect(mode.margins, base.margins);
      expect(mode.spreadGap, base.spreadGap);
      expect(mode.fallbackFamilies, base.fallbackFamilies);

      final margins = base.copyWith(margins: const PageInsets.all(40));
      expect(margins.margins, const PageInsets.all(40));
      expect(margins.mode, base.mode);
      expect(margins.spreadGap, base.spreadGap);
      expect(margins.fallbackFamilies, base.fallbackFamilies);

      final gap = base.copyWith(spreadGap: 8);
      expect(gap.spreadGap, 8);
      expect(gap.mode, base.mode);
      expect(gap.margins, base.margins);
      expect(gap.fallbackFamilies, base.fallbackFamilies);

      final fonts = base.copyWith(fallbackFamilies: ['serif']);
      expect(fonts.fallbackFamilies, ['serif']);
      expect(fonts.mode, base.mode);
      expect(fonts.margins, base.margins);
      expect(fonts.spreadGap, base.spreadGap);
    });

    test('o original não muda', () {
      base.copyWith(fallbackFamilies: ['serif']);
      expect(base.fallbackFamilies, isEmpty);
    });
  });
}
