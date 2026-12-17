import 'dart:isolate';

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

  test('idioma sem padrões é nulo e não conta como lookup sem preparo', () {
    final pool = HyphenatorPool();
    expect(pool.lookup('it'), isNull);
    expect(pool.syncBuilds, 0);
  });

  test('sem ensure, lookup não monta no isolate raiz: devolve null e pede '
      'a montagem fora dele; o ensure seguinte reaproveita', () async {
    var builds = 0;
    final pool = HyphenatorPool(
      build: (key) {
        builds++;
        return Isolate.run(() => HyphenationCatalog.buildForKey(key));
      },
    );
    final before = LiangHyphenator.buildSteps;
    expect(pool.lookup('pt'), isNull);
    expect(pool.lookup('pt-BR'), isNull);
    expect(LiangHyphenator.buildSteps, before, reason: 'nada montado no raiz');
    expect(pool.syncBuilds, 2);
    expect(builds, 1, reason: 'a montagem pedida pelo lookup não duplica');
    await pool.ensure(['pt']);
    expect(builds, 1, reason: 'o ensure espera a montagem já pedida');
    final h = pool.lookup('pt');
    expect(h, isNotNull);
    expect(
      h!.breakpoints('hifenização'),
      HyphenationCatalog.forLanguage('pt')!.breakpoints('hifenização'),
    );
    expect(pool.syncBuilds, 2);
  });

  test('montagem pedida pelo lookup que falha: lookup devolve null sem '
      'montar no raiz até um ensure dar certo', () async {
    var fail = true;
    final pool = HyphenatorPool(
      build: (key) async {
        if (fail) throw StateError('falhou');
        return HyphenationCatalog.buildForKey(key);
      },
    );
    final before = LiangHyphenator.buildSteps;
    expect(pool.lookup('fr'), isNull);
    await pumpEventQueue();
    expect(pool.lookup('fr'), isNull);
    expect(pool.syncBuilds, 1, reason: 'a chave caiu em falha');
    expect(LiangHyphenator.buildSteps, before);
    fail = false;
    await pool.ensure(['fr']);
    expect(pool.lookup('fr'), isNotNull);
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

  test('lookup durante ensure pendente devolve null, não monta no raiz e '
      'não pede outra montagem', () async {
    var builds = 0;
    final pool = HyphenatorPool(
      build: (key) {
        builds++;
        return Isolate.run(() => HyphenationCatalog.buildForKey(key));
      },
    );
    final before = LiangHyphenator.buildSteps;
    final pending = pool.ensure(['es']);
    expect(pool.lookup('es'), isNull);
    expect(LiangHyphenator.buildSteps, before, reason: 'nada montado no raiz');
    await pending;
    final h = pool.lookup('es');
    expect(h, isNotNull);
    expect(HyphenationCatalog.peek('es'), same(h));
    expect(builds, 1);
    expect(pool.syncBuilds, 1);
    expect(LiangHyphenator.buildSteps, before);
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
