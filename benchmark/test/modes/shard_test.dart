import 'dart:io';

import 'package:galley_benchmark/src/catalog.dart';
import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:test/test.dart';

void main() {
  group('Shard.parse', () {
    test('aceita i/n com 1 ≤ i ≤ n', () {
      final s = Shard.parse('2/4');
      expect(s.index, 2);
      expect(s.count, 4);
      expect(Shard.parse('1/1').count, 1);
    });
    test('rejeita formatos e faixas inválidos', () {
      for (final bad in [
        '',
        '1',
        '0/4',
        '5/4',
        '1/0',
        'a/b',
        '-1/2',
        '1/2/3',
      ]) {
        expect(() => Shard.parse(bad), throwsFormatException, reason: bad);
      }
    });
  });

  group('Shard.select', () {
    const ids = ['e', 'a', 'd', 'b', 'c'];
    test('reparte os ids ordenados em rodízio', () {
      expect(const Shard(1, 2).select(ids), ['a', 'c', 'e']);
      expect(const Shard(2, 2).select(ids), ['b', 'd']);
    });
    test('as fatias cobrem tudo sem repetir', () {
      final all = [for (var i = 1; i <= 3; i++) ...Shard(i, 3).select(ids)]
        ..sort();
      expect(all, [...ids]..sort());
    });
    test('1/1 devolve todos, ordenados', () {
      expect(Shard.all.select(ids), ['a', 'b', 'c', 'd', 'e']);
    });
    test('fatia além da quantidade de ids fica vazia', () {
      expect(const Shard(3, 3).select(['a', 'b']), isEmpty);
    });
  });

  group('Shard.select com custos', () {
    test('o mais caro primeiro, sempre na fatia menos carregada', () {
      const costs = ShardCosts({'e': 10, 'a': 4, 'b': 3}, fallback: 2);
      const ids = ['e', 'a', 'd', 'b', 'c'];
      // e=10 | a=4, b=3, c=2, d=2.
      expect(const Shard(1, 2).select(ids, costs: costs), ['e']);
      expect(const Shard(2, 2).select(ids, costs: costs), ['a', 'b', 'c', 'd']);
    });

    test('a ordem e a repetição dos ids não mudam a divisão', () {
      const costs = ShardCosts({'b': 5}, fallback: 1);
      for (var i = 1; i <= 3; i++) {
        expect(
          Shard(i, 3).select(['d', 'b', 'a', 'c', 'b'], costs: costs),
          Shard(i, 3).select(['a', 'b', 'c', 'd'], costs: costs),
        );
      }
    });
  });

  group('fatias do ab no catálogo de verdade', () {
    final ids = [
      for (final b in Catalog.all())
        if (!b.id.startsWith('harness/')) b.id,
    ];
    int seconds(Iterable<String> ids) =>
        ids.fold(0, (sum, id) => sum + abShardCosts.of(id));

    // O catálogo, com casos novos (sem custo medido) e sem um dos medidos.
    final catalogs = {
      'de hoje': ids,
      'com casos novos': [...ids, 'novo/a', 'layout/tables-many-2', 'zz/b'],
      'sem um caso medido': [...ids]..remove('layout/tables-many'),
    };
    for (final MapEntry(key: name, value: catalog) in catalogs.entries) {
      test('$name: cada caso roda exatamente uma vez, de 1 a 8 fatias', () {
        for (var n = 1; n <= 8; n++) {
          final all = [
            for (var i = 1; i <= n; i++)
              ...Shard(i, n).select(catalog, costs: abShardCosts),
          ];
          expect(all..sort(), [...catalog]..sort(), reason: '$n fatias');
        }
      });
    }

    test('com 4 fatias, a mais cara fica a menos de 10% da média', () {
      final loads = [
        for (var i = 1; i <= 4; i++)
          seconds(Shard(i, 4).select(ids, costs: abShardCosts)),
      ];
      final mean = seconds(ids) / 4;
      for (final load in loads) {
        expect(load, lessThan(mean * 1.1), reason: '$loads');
      }
    });

    test('todo custo medido é de um caso do catálogo', () {
      expect(
        abShardCosts.measured.keys.toSet().difference(ids.toSet()),
        isEmpty,
      );
    });
  });

  group('CLI --shard', () {
    for (final mode in ['instructions', 'ab']) {
      test('$mode: --shard inválido sai com 64', () async {
        final r = await Process.run(Platform.resolvedExecutable, [
          'run',
          'tool/bench.dart',
          mode,
          '--base',
          'HEAD',
          '--head',
          'HEAD',
          '--shard',
          '3/2',
        ]);
        expect(r.exitCode, 64, reason: '${r.stderr}');
        expect('${r.stderr}', contains('shard'));
      });
    }
  });
}
