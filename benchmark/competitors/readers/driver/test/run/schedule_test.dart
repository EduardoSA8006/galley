import 'package:galley_bench_readers/src/run/schedule.dart';
import 'package:test/test.dart';

/// Contagens de posição (leitor → posição → vezes) e de pares ordenados
/// consecutivos nas rodadas 1..[rounds].
({Map<String, Map<int, int>> pos, Map<(String, String), int> pairs}) tally(
  List<String> readers,
  int rounds,
) {
  final pos = {for (final r in readers) r: <int, int>{}};
  final pairs = <(String, String), int>{
    for (final a in readers)
      for (final b in readers)
        if (a != b) (a, b): 0,
  };
  for (var round = 1; round <= rounds; round++) {
    final o = roundOrder(readers, round);
    expect(o.toSet(), readers.toSet(), reason: 'rodada $round');
    expect(o, hasLength(readers.length));
    for (var i = 0; i < o.length; i++) {
      pos[o[i]]![i] = (pos[o[i]]![i] ?? 0) + 1;
    }
    for (var i = 1; i < o.length; i++) {
      pairs[(o[i - 1], o[i])] = pairs[(o[i - 1], o[i])]! + 1;
    }
  }
  return (pos: pos, pairs: pairs);
}

void main() {
  test('2 leitores alternam', () {
    expect(
      [
        for (var r = 1; r <= 4; r++) roundOrder(['a', 'b'], r),
      ],
      [
        ['a', 'b'],
        ['b', 'a'],
        ['a', 'b'],
        ['b', 'a'],
      ],
    );
  });

  test('3 leitores: quadrado e espelho', () {
    expect(
      [
        for (var r = 1; r <= 6; r++) roundOrder(['a', 'b', 'c'], r),
      ],
      [
        ['a', 'b', 'c'],
        ['b', 'c', 'a'],
        ['c', 'a', 'b'],
        ['c', 'b', 'a'],
        ['a', 'c', 'b'],
        ['b', 'a', 'c'],
      ],
    );
  });

  test('rodada < 1 ou lista vazia → ArgumentError', () {
    expect(() => roundOrder(['a', 'b'], 0), throwsArgumentError);
    expect(() => roundOrder(const [], 1), throwsArgumentError);
  });

  test('equilíbrio para k = 2..5 e R = 1..20', () {
    for (var k = 2; k <= 5; k++) {
      final readers = [for (var i = 0; i < k; i++) 'r$i'];
      final l = k.isEven ? k : 2 * k;
      for (var rounds = 1; rounds <= 20; rounds++) {
        final t = tally(readers, rounds);
        final lo = rounds ~/ k;
        final hi = (rounds + k - 1) ~/ k;
        for (final r in readers) {
          for (var p = 0; p < k; p++) {
            expect(
              t.pos[r]![p] ?? 0,
              inInclusiveRange(lo, hi),
              reason: 'k=$k R=$rounds $r na posição $p',
            );
          }
        }
        for (final e in t.pairs.entries) {
          final why = 'k=$k R=$rounds par ${e.key}';
          if (rounds % l == 0) {
            expect(e.value, rounds ~/ k, reason: why);
          } else if (k.isEven) {
            expect(e.value, inInclusiveRange(lo, hi), reason: why);
          } else {
            expect((e.value - rounds / k).abs(), lessThan(2), reason: why);
          }
        }
      }
    }
  });

  test('no plano (R = 10)', () {
    List<String> ids(int k) => [for (var i = 0; i < k; i++) 'r$i'];
    Set<int> posValues(int k) {
      final t = tally(ids(k), 10);
      return {
        for (final m in t.pos.values)
          for (var p = 0; p < k; p++) m[p] ?? 0,
      };
    }

    Set<int> pairValues(int k) => tally(ids(k), 10).pairs.values.toSet();

    expect(posValues(2), {5});
    expect(pairValues(2), {5});
    expect(posValues(5), {2});
    expect(pairValues(5), {2});
    expect(posValues(4), everyElement(inInclusiveRange(2, 3)));
    expect(pairValues(4), everyElement(inInclusiveRange(2, 3)));
    expect(posValues(3), everyElement(inInclusiveRange(3, 4)));
    expect(pairValues(3), everyElement(inInclusiveRange(2, 4)));
  });
}
