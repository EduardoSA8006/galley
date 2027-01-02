import 'package:galley_benchmark/src/catalog.dart';
import 'package:galley_benchmark/src/suites/reading_suites.dart';
import 'package:test/test.dart';

/// Formato dos ids do catálogo (o mesmo que o `bench-pr-upload` valida).
final _idFormat = RegExp(r'^[a-z0-9][a-z0-9/._-]{0,127}$');

void main() {
  const ids = <String>[
    'reading/worker-open-hm',
    'reading/worker-open-hm-base',
    'reading/worker-restyle-hm',
    'reading/worker-restyle-hm-base',
    'reading/worker-restyle-hm-reuse',
    'reading/text-build-large',
    'reading/notes-detect',
    'reading/worker-stats-hm',
    'reading/worker-stats-toc',
    'reading/normalize-large',
    'reading/search-common',
    'reading/search-rare',
    'reading/search-rare-cold',
    'reading/sentences-large',
    'reading/quotes-1m-500-mix',
    'reading/quotes-8k-batch',
    'reading/image-sizes-large-x10',
    'reading/font-digest-1mib-x2000',
  ];

  test('os ids da leitura existem no catálogo, são únicos e bem formados', () {
    final all = [for (final b in Catalog.all()) b.id];
    expect(all.toSet().length, all.length);
    expect(all, containsAll(ids));
    for (final id in ids) {
      expect(_idFormat.hasMatch(id), isTrue, reason: id);
    }
  });

  for (final id in ids) {
    test('$id: 2 execuções dão o mesmo checksum diferente de 0', () async {
      final bench = Catalog.byId(id);
      await bench.setUp();
      try {
        final first = await bench.run();
        final second = await bench.run();
        expect(second, first);
        expect(first, isNot(0));
      } finally {
        await bench.tearDown();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('os checksums das buscas são os resultados esperados', () async {
    for (final (id, expected) in [
      ('reading/search-common', 1001),
      ('reading/search-rare', 4),
      ('reading/search-rare-cold', 4),
    ]) {
      final bench = Catalog.byId(id);
      await bench.setUp();
      try {
        expect(await bench.run(), expected, reason: id);
      } finally {
        await bench.tearDown();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  // O gate de instruções divide a diferença entre execuções por 3
  // iterações; com pouco trabalho por iteração, o ruído do processo
  // (~4 mil instruções) vira dezenas de por cento. Estes benchmarks
  // repetem o pedido para a iteração ficar na casa dos milhões.
  test('os benchmarks de recursos repetem o pedido por iteração', () async {
    expect(kFontDigestRepeats, greaterThanOrEqualTo(1000));
    expect(kImageSizesRepeats, greaterThanOrEqualTo(8));
    for (final (id, expected) in [
      // `<crc32 em hex de 8>-1048576`: 16 caracteres por digest.
      ('reading/font-digest-1mib-x2000', 16 * kFontDigestRepeats),
      // 1600 × 1200: 16001200 por pedido.
      ('reading/image-sizes-large-x10', 16001200 * kImageSizesRepeats),
    ]) {
      final bench = Catalog.byId(id);
      await bench.setUp();
      try {
        expect(await bench.run(), expected, reason: id);
      } finally {
        await bench.tearDown();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'reading/worker-restyle-hm-reuse dá o mesmo texto que refazer',
    () async {
      Future<Object?> run(String id) async {
        final bench = Catalog.byId(id);
        await bench.setUp();
        try {
          return await bench.run();
        } finally {
          await bench.tearDown();
        }
      }

      expect(
        await run('reading/worker-restyle-hm-reuse'),
        await run('reading/worker-restyle-hm'),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
