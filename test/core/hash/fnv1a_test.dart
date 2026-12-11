import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/hash/fnv1a.dart';

void main() {
  test('fnv1a32Hex: vetores de referência', () {
    expect(fnv1a32Hex(const []), '811c9dc5');
    expect(fnv1a32Hex(utf8.encode('a')), 'e40c292c');
    expect(fnv1a32Hex(utf8.encode('foobar')), 'bf9cf968');
  });

  test('fnv1a64Hex: vetores de referência (bit 63 ligado em "a")', () {
    expect(fnv1a64Hex(const []), 'cbf29ce484222325');
    expect(fnv1a64Hex(utf8.encode('a')), 'af63dc4c8601ec8c');
    expect(fnv1a64Hex(utf8.encode('foobar')), '85944171f73967e8');
  });

  test('Fnv1a64: addUint32/addUint64 = bytes little-endian', () {
    final a = Fnv1a64()
      ..addUint32(0x01020304)
      ..addUint64(0x0A0B0C0D0E0F1011);
    final b = Fnv1a64()
      ..addBytes([4, 3, 2, 1, 0x11, 0x10, 0x0F, 0x0E, 0x0D, 0x0C, 0x0B, 0x0A]);
    expect(a.toHex(), b.toHex());
  });

  test('Fnv1a64: addByte byte a byte = addBytes', () {
    final a = Fnv1a64();
    for (final b in utf8.encode('foobar')) {
      a.addByte(b);
    }
    expect(a.toHex(), '85944171f73967e8');
  });

  test('Fnv1a64: addUint64 com bit alto ligado (int negativo)', () {
    final a = Fnv1a64()..addUint64(-1);
    final b = Fnv1a64()..addBytes(List.filled(8, 0xFF));
    expect(a.toHex(), b.toHex());
  });

  test('Fnv1a64: addBytes usa só os 8 bits baixos de cada valor', () {
    final a = Fnv1a64()..addBytes([0x161, -1]);
    final b = Fnv1a64()
      ..addByte(0x61)
      ..addByte(0xFF);
    expect(a.toHex(), b.toHex());
  });
}
