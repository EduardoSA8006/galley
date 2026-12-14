import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

int _hashOf(void Function(StableHasher h) add) {
  final h = StableHasher();
  add(h);
  return h.value;
}

/// Uma amostra de valores de todos os tipos que o hash codifica.
List<int> _sampleHashes() => [
  _hashOf((h) => h.addValue(const CssKeyword(3))),
  _hashOf((h) => h.addValue(const CssLength(px: 12.5, percent: 3))),
  _hashOf((h) => h.addValue(const CssNumber(-1e30))),
  _hashOf((h) => h.addValue(const CssColor(0xFF123456))),
  _hashOf((h) => h.addValue(const CssString('ação 漢字 🙂'))),
  _hashOf((h) => h.addInt64(0x7FFFFFFFFFFFFFFF)),
  _hashOf((h) => h.addInt64(-1)),
];

void main() {
  group('StableHasher', () {
    test('mesmo valor, mesmo hash; valores diferentes, hashes diferentes', () {
      expect(
        _hashOf((h) => h.addValue(const CssLength(px: 10))),
        _hashOf((h) => h.addValue(const CssLength(px: 10))),
      );
      expect(
        _hashOf((h) => h.addValue(const CssLength(px: 10))),
        isNot(_hashOf((h) => h.addValue(const CssLength(px: 11)))),
      );
    });

    test('-0.0 e 0.0 dão o mesmo hash (coerente com ==)', () {
      expect(
        _hashOf((h) => h.addDouble(-0.0)),
        _hashOf((h) => h.addDouble(0.0)),
      );
      // Controle: outros doubles próximos de zero não colapsam.
      expect(
        _hashOf((h) => h.addDouble(double.minPositive)),
        isNot(_hashOf((h) => h.addDouble(0.0))),
      );
    });

    test('as duas palavras do double entram no hash', () {
      // 1.0 e 1.0 + ulp diferem só na palavra baixa; 1.0 e 2.0, só na alta.
      final one = _hashOf((h) => h.addDouble(1.0));
      expect(_hashOf((h) => h.addDouble(1.0000000000000002)), isNot(one));
      expect(_hashOf((h) => h.addDouble(2.0)), isNot(one));
    });

    test('textos que diferem só no byte alto dão hashes diferentes', () {
      expect(
        _hashOf((h) => h.addString('Ā')),
        isNot(_hashOf((h) => h.addString('\u0001'))),
      );
    });

    test('o tamanho separa textos concatenados', () {
      expect(
        _hashOf(
          (h) => h
            ..addString('ab')
            ..addString('c'),
        ),
        isNot(
          _hashOf(
            (h) => h
              ..addString('a')
              ..addString('bc'),
          ),
        ),
      );
    });

    test('o valor fica em 32 bits sem sinal', () {
      final r = Random(7);
      for (var i = 0; i < 1000; i++) {
        final v = _hashOf((h) => h.addInt64(r.nextInt(1 << 32) << 31));
        expect(v, inInclusiveRange(0, 0xFFFFFFFF));
      }
    });

    test('mesmo hash dentro e fora de um isolate', () async {
      expect(await Isolate.run(_sampleHashes), _sampleHashes());
    });

    test('addByte é o FNV-1a de 32 bits (multiplicação em duas parcelas)', () {
      // Referência direta: na VM o produto de 56 bits é exato.
      int fnv(List<int> bytes) {
        var h = 0x811C9DC5;
        for (final b in bytes) {
          h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
        }
        return h;
      }

      final r = Random(11);
      for (var n = 0; n < 200; n++) {
        final bytes = [for (var i = 0; i < n % 17; i++) r.nextInt(256)];
        expect(
          _hashOf((h) => bytes.forEach(h.addByte)),
          fnv(bytes),
          reason: '$bytes',
        );
      }
    });
  });
}
