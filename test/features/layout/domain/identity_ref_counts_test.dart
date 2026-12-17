// `IdentityRefCounts`: a contagem da janela de memória (sondagem linear,
// remoção por deslocamento para trás). O hash trocado força colisões e a
// volta no fim da tabela de forma determinística.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/identity_ref_counts.dart';

final class _Key {
  _Key(this.hash);

  final int hash;
}

/// Hash vindo da chave: todas as chaves de mesmo `hash` colidem.
final class _Forced extends IdentityRefCounts {
  @override
  int hashOf(Object key) => (key as _Key).hash;
}

void main() {
  test('soltar o que não foi contado lança StateError', () {
    final counts = IdentityRefCounts();
    final kept = Object();
    counts.increment(kept);
    expect(() => counts.decrement(Object()), throwsStateError);
    // Controle: a contagem existente não mudou.
    expect(counts.length, 1);
    expect(counts.countOf(kept), 1);
    counts.decrement(kept);
    expect(() => counts.decrement(kept), throwsStateError);
    expect(counts.length, 0);
  });

  test('colisões que dão a volta no fim: remover no meio mantém as '
      'outras', () {
    final counts = _Forced();
    const last = IdentityRefCounts.minCapacity - 1;
    // Seis chaves com lugar ideal na penúltima casa: ocupam as duas últimas
    // e as quatro primeiras; mais duas com lugar ideal na casa 1, empurradas
    // para depois da sequência.
    final wrapped = [for (var i = 0; i < 6; i++) _Key(last - 1)];
    final early = [_Key(1), _Key(1)];
    for (final k in [...wrapped, ...early]) {
      counts.increment(k);
    }
    counts.increment(wrapped[3]);
    for (final victim in [wrapped[1], wrapped[0], early[0]]) {
      counts.decrement(victim);
      expect(counts.contains(victim), isFalse);
    }
    expect(counts.countOf(wrapped[3]), 2);
    for (final k in [...wrapped.skip(2), early[1]]) {
      expect(counts.contains(k), isTrue);
    }
    expect(counts.length, 5);
  });

  test('ao acaso com poucos hashes: igual a um mapa por identidade', () {
    for (var seed = 0; seed < 20; seed++) {
      final rnd = math.Random(seed);
      final counts = _Forced();
      final model = Map<_Key, int>.identity();
      final keys = <_Key>[];
      for (var step = 0; step < 4000; step++) {
        if (model.isEmpty || rnd.nextInt(5) < 3) {
          final k = keys.isNotEmpty && rnd.nextBool()
              ? keys[rnd.nextInt(keys.length)]
              // Hashes perto do fim da tabela mínima e acima dela: colisões,
              // volta no fim e, ao crescer, outra distribuição.
              : (keys..add(_Key(240 + rnd.nextInt(40)))).last;
          counts.increment(k);
          model[k] = (model[k] ?? 0) + 1;
        } else {
          final ks = model.keys.toList();
          final k = ks[rnd.nextInt(ks.length)];
          counts.decrement(k);
          final n = model[k]! - 1;
          if (n == 0) {
            model.remove(k);
          } else {
            model[k] = n;
          }
        }
        expect(counts.length, model.length, reason: 'seed $seed');
      }
      for (final k in keys) {
        expect(counts.countOf(k), model[k] ?? 0, reason: 'seed $seed');
      }
    }
  });

  test('cresce além do mínimo e volta ao mínimo quando esvazia', () {
    final counts = IdentityRefCounts();
    final keys = [for (var i = 0; i < 1000; i++) Object()];
    keys.forEach(counts.increment);
    expect(counts.capacity, greaterThan(IdentityRefCounts.minCapacity));
    keys.forEach(counts.decrement);
    expect(counts.length, 0);
    expect(counts.capacity, IdentityRefCounts.minCapacity);
    // Controle: segue usável depois de encolher.
    counts.increment(keys.first);
    expect(counts.countOf(keys.first), 1);
  });
}
