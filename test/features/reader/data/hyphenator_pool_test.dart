import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';

void main() {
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
}
