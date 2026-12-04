import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/domain/highlight_colors.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

const _claro = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF1A1A1A,
  link: 0xFF1E66D0,
);
const _escuro = ReaderTheme(
  background: 0xFF121212,
  text: 0xFFE0E0E0,
  link: 0xFF8AB4F8,
);

double _lum(int argb) {
  double ch(int v) {
    final c = v / 255;
    return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4) * 1.0;
  }

  return 0.2126 * ch((argb >> 16) & 0xFF) +
      0.7152 * ch((argb >> 8) & 0xFF) +
      0.0722 * ch(argb & 0xFF);
}

int _over(int bg, int fg) {
  final a = ((fg >>> 24) & 0xFF) / 255;
  int mix(int s) {
    final f = (fg >> s) & 0xFF;
    final b = (bg >> s) & 0xFF;
    return (f * a + b * (1 - a)).round();
  }

  return 0xFF000000 | (mix(16) << 16) | (mix(8) << 8) | mix(0);
}

double _contrast(int a, int b) {
  final la = _lum(a);
  final lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  test('tema claro', () {
    final c = highlightColorsFor(_claro);
    expect(c.searchHit, 0x661E66D0);
    expect(c.searchOther, 0x291E66D0);
    expect(c.spoken, 0x241A1A1A);
  });

  test('tema escuro', () {
    final c = highlightColorsFor(_escuro);
    expect(c.searchHit, 0x668AB4F8);
    expect(c.searchOther, 0x298AB4F8);
    expect(c.spoken, 0x24E0E0E0);
  });

  test('contraste do texto sobre os destaques é >= 4,5:1', () {
    for (final t in [_claro, _escuro]) {
      final c = highlightColorsFor(t);
      expect(
        _contrast(t.text, _over(t.background, c.searchHit)),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(t.text, _over(t.background, c.spoken)),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('cores explícitas do tema valem; a outra deriva do searchHit', () {
    final c = highlightColorsFor(
      const ReaderTheme(
        background: 0xFFFFFFFF,
        text: 0xFF1A1A1A,
        link: 0xFF1E66D0,
        searchHighlight: 0x80FF0000,
        speechHighlight: 0x4000FF00,
      ),
    );
    expect(c.searchHit, 0x80FF0000);
    expect(c.searchOther, 0x33FF0000);
    expect(c.spoken, 0x4000FF00);
  });

  test('sem tema, os valores do claro', () {
    expect(highlightColorsFor(null), highlightColorsFor(_claro));
  });
}
