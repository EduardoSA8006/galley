import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/identifier_view.dart';

/// A forma antiga, com `RegExp`: a referência do laço de `_isbnDigits`.
String? _reference(String raw) {
  final s = raw
      .trim()
      .replaceFirst(RegExp('^(?:urn:)?isbn:', caseSensitive: false), '')
      .replaceAll(RegExp(r'[\s-]'), '');
  if (!RegExp(r'^(?:\d{13}|\d{9}[\dXx])$').hasMatch(s)) return null;
  final digits = s.toUpperCase();
  int check13(String body) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(body[i]) * (i.isEven ? 1 : 3);
    }
    return (10 - sum % 10) % 10;
  }

  if (digits.length == 10) {
    var sum = 0;
    for (var i = 0; i < 10; i++) {
      sum += (digits[i] == 'X' ? 10 : int.parse(digits[i])) * (10 - i);
    }
    if (sum % 11 != 0) return null;
    final body = '978${digits.substring(0, 9)}';
    return '$body${check13(body)}';
  }
  if (!digits.startsWith('978') && !digits.startsWith('979')) return null;
  return digits.endsWith('${check13(digits.substring(0, 12))}') ? digits : null;
}

void main() {
  test('isbn13From dá o mesmo que a forma com RegExp', () {
    final random = Random(182);
    const junk = ['-', ' ', '\u00A0', '\uFEFF', '\n', 'X', 'x', '0', '9', 'a'];
    const seeds = [
      '9788535914849',
      '9791234567896',
      '0306406152',
      '080442957X',
      '080442957x',
      'galley-hm-fonts-idpf-0001',
      '',
    ];
    const prefixes = ['', 'isbn:', 'URN:ISBN:', 'urn:isbn: ', 'isbn'];
    var valid = 0;
    for (var n = 0; n < 40000; n++) {
      final chars = seeds[random.nextInt(seeds.length)].split('');
      for (var k = random.nextInt(4); k > 0; k--) {
        final at = random.nextInt(chars.length + 1);
        if (random.nextInt(4) == 0 && at < chars.length) {
          chars.removeAt(at);
        } else {
          chars.insert(at, junk[random.nextInt(junk.length)]);
        }
      }
      final raw = prefixes[random.nextInt(prefixes.length)] + chars.join();
      final expected = _reference(raw);
      if (expected != null) valid++;
      expect(isbn13From(raw), expected, reason: raw.codeUnits.toString());
    }
    expect(valid, greaterThan(5000));
  });
}
