import 'dart:io';

import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/build.dart';
import 'package:galley_benchmark/src/modes/layout_variants.dart';
import 'package:test/test.dart';

/// Métodos de enchimento com corpo declarados em [source].
int _padFunctions(String source) =>
    RegExp(r'int pad\(int x\) \{').allMatches(source).length;

/// Endereço do símbolo `deobfuscateIdpf` no ELF de símbolos [debugInfo].
Future<int> _deobfuscateAddress(String debugInfo) async {
  final r = await Process.run('nm', [debugInfo]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
  final line = (r.stdout as String)
      .split('\n')
      .firstWhere(
        (l) => l.contains('deobfuscateIdpf'),
        orElse: () => fail('nm sem o símbolo deobfuscateIdpf'),
      );
  return int.parse(line.split(' ').first, radix: 16);
}

void main() {
  test('quatro deslocamentos por padrão', () {
    expect(kAbLayoutVariants, [0, 1, 2, 3]);
    expect(defaultLayoutVariants, kAbLayoutVariants.length);
    expect(defaultRounds % defaultLayoutVariants, 0);
  });

  group('layoutPaddingSource', () {
    test('variante 0 não declara função', () {
      final src = layoutPaddingSource(0);
      expect(_padFunctions(src), 0);
      expect(src, isNot(contains('class ')));
    });
    test('variante 2 declara 26 funções', () {
      expect(_padFunctions(layoutPaddingSource(2)), 26);
    });
    test('determinística', () {
      expect(layoutPaddingSource(2), layoutPaddingSource(2));
      expect(layoutEntrySource(3), layoutEntrySource(3));
    });
    test('variantes 1–3 distintas', () {
      final srcs = {
        for (final v in [1, 2, 3]) layoutPaddingSource(v),
      };
      expect(srcs, hasLength(3));
    });
    test('variante negativa lança ArgumentError', () {
      expect(() => layoutPaddingSource(-1), throwsArgumentError);
    });
    test('ponto de entrada: enchimento só atrás do ramo que nunca roda', () {
      final src = layoutEntrySource(2);
      expect(src, contains('_layout_pad_2.dart'));
      expect(src, contains("args.contains('$layoutPadNeverFlag')"));
      expect(src, contains('runner.main(args)'));
      expect(
        src.indexOf('_layout_pad_2.dart'),
        lessThan(src.indexOf('bench_runner.dart')),
      );
    });
    test('arquivos próprios por variante', () {
      expect(layoutPadPath(1), isNot(layoutPadPath(2)));
      expect(layoutEntryPath(1), isNot(layoutEntryPath(2)));
    });
  });

  test(
    'compileRunner: variantes 0 e 2 deslocam o código do Galley',
    () async {
      final work = await Directory.systemTemp.createTemp('galley-layout-');
      final root = await repoRoot();
      final checkout = await prepareCheckout('HEAD', work, repo: root);
      try {
        final addresses = <int, int>{};
        await Future.wait([
          for (final v in [0, 2])
            compileRunner(
              checkout: checkout,
              outPath: '${work.path}/runner-$v',
              layoutVariant: v,
              debugInfoPath: '${work.path}/runner-$v.debug',
            ).then((exe) async {
              addresses[v] = await _deobfuscateAddress(
                '${work.path}/runner-$v.debug',
              );
              // O enchimento continua no binário (não foi provado morto).
              final syms = await Process.run('nm', [
                '${work.path}/runner-$v.debug',
              ]);
              final pads = RegExp(r'GalleyLayoutPad\d+_\d+\.pad')
                  .allMatches(syms.stdout as String)
                  .length;
              expect(pads, v * layoutPadFunctionsPerVariant);
              // O executável da variante funciona.
              final run = await Process.run(exe.path, ['--list']);
              expect(run.exitCode, 0, reason: '${run.stderr}');
            }),
        ]);
        expect(addresses[0], isNot(addresses[2]));
        expect(addresses[0]! % 64, isNot(addresses[2]! % 64));
      } finally {
        await removeCheckout(checkout, repo: root);
        await work.delete(recursive: true);
      }
    },
    tags: ['slow'],
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
