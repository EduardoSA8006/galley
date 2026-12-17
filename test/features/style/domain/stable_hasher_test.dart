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

    test('diferenças estruturais em palavras seguidas não se cancelam', () {
      // Com só `h * primo; h ^= h >> 15` por palavra, um bit 31 diferente
      // vira exatamente 0x80010000 no estado, e uma segunda palavra que
      // difere por 0x80010000 desfaz a diferença: colisão sempre.
      for (final (a, b) in [(0, 0), (0x12345678, 0x9ABCDEF0), (1, 2)]) {
        expect(
          _hashOf(
            (h) => h
              ..addInt32(a)
              ..addInt32(b),
          ),
          isNot(
            _hashOf(
              (h) => h
                ..addInt32(a ^ 0x80000000)
                ..addInt32(b ^ 0x80010000),
            ),
          ),
          reason: 'a=$a b=$b',
        );
      }
      // O mesmo vale para o sinal de um double (bit 31 da palavra alta).
      expect(
        _hashOf(
          (h) => h
            ..addDouble(-1.5)
            ..addInt32(0x80010000),
        ),
        isNot(
          _hashOf(
            (h) => h
              ..addDouble(1.5)
              ..addInt32(0),
          ),
        ),
      );
    });

    test('avalanche: 1 bit trocado na última palavra muda ~metade do hash', () {
      int popcount(int x) {
        var n = 0;
        for (; x != 0; x &= x - 1) {
          n++;
        }
        return n;
      }

      // Num hash ideal, cada flip muda Binomial(32, 1/2) bits: ≤ 7 sai em
      // ~0,1% dos casos, então o piso por flip é 4 e a média por posição
      // (64 amostras, desvio ~0,35) tem de ficar perto de 16.
      final r = Random(23);
      final samples = [
        for (var s = 0; s < 64; s++) (r.nextInt(1 << 32), r.nextInt(1 << 32)),
      ];
      for (var bit = 0; bit < 32; bit++) {
        var total = 0;
        for (final (prefix, last) in samples) {
          final base = _hashOf(
            (h) => h
              ..addInt32(prefix)
              ..addInt32(last),
          );
          final flipped = _hashOf(
            (h) => h
              ..addInt32(prefix)
              ..addInt32(last ^ (1 << bit)),
          );
          final changed = popcount(base ^ flipped);
          expect(
            changed,
            greaterThanOrEqualTo(4),
            reason: 'prefixo $prefix, última $last, bit $bit',
          );
          total += changed;
        }
        expect(
          total / samples.length,
          greaterThanOrEqualTo(14),
          reason: 'bit $bit',
        );
      }
    });

    test('a multiplicação em duas parcelas (web) bate com a direta', () {
      final r = Random(31);
      const constants = [0xCC9E2D51, 0x1B873593, 0x85EBCA6B, 0xC2B2AE35];
      const edges = [0, 1, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF];
      for (var i = 0; i < 2000; i++) {
        final x = i < edges.length ? edges[i] : r.nextInt(1 << 32);
        for (final c in constants) {
          expect(
            StableHasher.mul32Split(x, c),
            (x * c) & 0xFFFFFFFF,
            reason: 'x=$x c=$c',
          );
        }
      }
    });

    test('addByte é o FNV-1a de 32 bits, seguido do fmix32 em value', () {
      // Referência direta: na VM os produtos (até 2^64, com o resto módulo
      // 2^64) dão os mesmos 32 bits baixos.
      int fmix32(int h) {
        h ^= h >> 16;
        h = (h * 0x85EBCA6B) & 0xFFFFFFFF;
        h ^= h >> 13;
        h = (h * 0xC2B2AE35) & 0xFFFFFFFF;
        return h ^ (h >> 16);
      }

      int fnv(List<int> bytes) {
        var h = 0x811C9DC5;
        for (final b in bytes) {
          h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
        }
        return fmix32(h);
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
