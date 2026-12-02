import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';

void main() {
  setUp(HyphenationCatalog.resetForTest);

  test(
    'ensure monta uma vez por chave e lookup devolve o mesmo objeto',
    () async {
      var builds = 0;
      final pool = HyphenatorPool(
        build: (key) async {
          builds++;
          return HyphenationCatalog.buildForKey(key);
        },
      );
      await pool.ensure(['de-CH', 'de-1901']);
      expect(builds, 1);
      final a = pool.lookup('de');
      expect(a, isNotNull);
      expect(pool.lookup('de-CH'), same(a));
      expect(pool.syncBuilds, 0);
    },
  );

  test('build padrão monta fora do isolate do teste', () async {
    final pool = HyphenatorPool();
    final before = LiangHyphenator.buildSteps;
    await pool.ensure(['de']);
    expect(LiangHyphenator.buildSteps, before);
    final h = pool.lookup('de')!;
    expect(
      h.breakpoints('Silbentrennung'),
      HyphenationCatalog.forLanguage('de')!.breakpoints('Silbentrennung'),
    );
    expect(pool.syncBuilds, 0);
  });

  test('idioma sem padrões é nulo; sem ensure monta na hora', () {
    final pool = HyphenatorPool();
    expect(pool.lookup('it'), isNull);
    expect(pool.lookup('pt'), isNotNull);
    expect(pool.syncBuilds, 1);
  });

  test('chave que falhou: lookup devolve null (sem montar no quadro) até '
      'um ensure dar certo', () async {
    var fail = true;
    final pool = HyphenatorPool(
      build: (key) async {
        if (fail) throw StateError('falhou');
        return HyphenationCatalog.buildForKey(key);
      },
    );
    await expectLater(pool.ensure(['fr']), throwsStateError);
    expect(pool.lookup('fr'), isNull);
    expect(pool.syncBuilds, 0);
    fail = false;
    await pool.ensure(['fr']);
    expect(pool.lookup('fr'), isNotNull);
    expect(pool.syncBuilds, 0);
  });

  test(
    'falha do build propaga, limpa o pendente e permite nova tentativa',
    () async {
      var fail = true;
      final pool = HyphenatorPool(
        build: (key) async {
          if (fail) throw StateError('falhou');
          return HyphenationCatalog.buildForKey(key);
        },
      );
      await expectLater(pool.ensure(['fr']), throwsStateError);
      fail = false;
      await pool.ensure(['fr']);
      expect(HyphenationCatalog.peek('fr'), isNotNull);
      expect(pool.syncBuilds, 0);
    },
  );

  test('lookup durante ensure pendente devolve a mesma instância', () async {
    final pool = HyphenatorPool(
      build: (key) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return HyphenationCatalog.buildForKey(key);
      },
    );
    final pending = pool.ensure(['es']);
    final early = pool.lookup('es');
    await pending;
    expect(pool.lookup('es'), same(early));
    expect(HyphenationCatalog.peek('es'), same(early));
    expect(pool.syncBuilds, 1);
  });

  test('segundo pool e forLanguage reaproveitam o catálogo', () async {
    final h = HyphenationCatalog.forLanguage('pt');
    var builds = 0;
    final pool = HyphenatorPool(
      build: (key) async {
        builds++;
        return HyphenationCatalog.buildForKey(key);
      },
    );
    await pool.ensure(['pt']);
    expect(builds, 0);
    expect(pool.lookup('pt'), same(h));
    expect(pool.syncBuilds, 0);
  });
}
