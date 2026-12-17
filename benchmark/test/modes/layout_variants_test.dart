import 'dart:io';

import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/build.dart';
import 'package:galley_benchmark/src/modes/layout_variants.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:test/test.dart';

/// Passos de aritmética declarados em [source].
int _steps(String source) =>
    RegExp(r'a = \(a \* \d+\) & 0x7fffffff;').allMatches(source).length;

/// [source] sem as linhas de passo: o esqueleto (classes, métodos, chamadas).
String _skeleton(String source) => source
    .split('\n')
    .where((l) => !l.contains('a = (a *') && !l.startsWith('// Enchimento'))
    .join('\n');

/// Endereços dos símbolos de código únicos no ELF de símbolos [debugInfo].
Future<Map<String, int>> _symbols(String debugInfo) async {
  final r = await Process.run('nm', [debugInfo]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
  final all = <String, List<int>>{};
  for (final line in (r.stdout as String).split('\n')) {
    final parts = line.split(' ');
    if (parts.length < 3 || (parts[1] != 't' && parts[1] != 'T')) continue;
    (all[parts.sublist(2).join(' ')] ??= []).add(
      int.parse(parts[0], radix: 16),
    );
  }
  return {
    for (final e in all.entries)
      if (e.value.length == 1) e.key: e.value.single,
  };
}

void main() {
  test('dezesseis deslocamentos por padrão, duas rodadas por deslocamento', () {
    expect(kAbLayoutVariants, List.generate(16, (v) => v));
    expect(defaultLayoutVariants, kAbLayoutVariants.length);
    expect(defaultRounds, 2 * defaultLayoutVariants);
    expect(checkAbRounds(defaultRounds, defaultLayoutVariants), isNull);
    expect(checkAbRounds(34, 17), isNotNull);
  });

  test('passo de 12 bytes cobre os 16 restos módulo 64', () {
    expect({
      for (final v in kAbLayoutVariants) v * layoutPadStepBytes % 64,
    }, hasLength(16));
  });

  group('layoutPaddingSource', () {
    test('variante v: 1 + v passos no primeiro método, 1 no segundo', () {
      expect(_steps(layoutPaddingSource(0)), 2);
      expect(_steps(layoutPaddingSource(5)), 7);
      expect(_steps(layoutPaddingSource(15)), 17);
    });
    test('mesmo esqueleto em todas as variantes', () {
      final skeletons = {
        for (final v in kAbLayoutVariants) _skeleton(layoutPaddingSource(v)),
      };
      expect(skeletons, hasLength(1));
      expect(skeletons.single, contains('implements Iterator<int>'));
      expect(skeletons.single, contains('int get current'));
    });
    test('determinística', () {
      expect(layoutPaddingSource(2), layoutPaddingSource(2));
      expect(layoutEntrySource(3), layoutEntrySource(3));
    });
    test('variante negativa lança ArgumentError', () {
      expect(() => layoutPaddingSource(-1), throwsArgumentError);
    });
    test('ponto de entrada: enchimento só atrás do ramo que nunca roda', () {
      final src = layoutEntrySource(2);
      expect(src, contains('_layout_pad_2.dart'));
      expect(src, contains("args.contains('$layoutPadNeverFlag')"));
      expect(src, contains('runner.main(args)'));
    });
    test('arquivos próprios por variante', () {
      expect(layoutPadPath(1), isNot(layoutPadPath(2)));
      expect(layoutEntryPath(1), isNot(layoutEntryPath(2)));
    });
  });

  group('layoutPadSize', () {
    test('distância até o símbolo de código seguinte', () {
      const nm =
          '0000000000160000 T _kDartSnapshotText\n'
          '0000000000170010 t GalleyLayoutPad1.current\n'
          '0000000000170000 t $layoutPadSymbol\n'
          '0000000000180000 b algum dado\n'
          '0000000000170040 t Outro.metodo\n';
      expect(layoutPadSize(nm), 0x10);
    });
    test('sem o símbolo devolve null', () {
      expect(layoutPadSize('0000000000160000 T _kDartSnapshotText\n'), isNull);
    });
  });

  group('checkLayoutShifts', () {
    test('passos de 12 bytes: 16 restos distintos', () {
      expect(
        checkLayoutShifts([for (var v = 0; v < 16; v++) 20 + 12 * v]),
        isNull,
      );
    });
    test('passos de 16 bytes repetem restos', () {
      expect(
        checkLayoutShifts([for (var v = 0; v < 16; v++) 20 + 16 * v]),
        contains('só 4 restos'),
      );
    });
  });

  test(
    'compileRunner: as 16 variantes deslocam o código em 12 bytes por passo',
    () async {
      final work = await Directory.systemTemp.createTemp('galley-layout-');
      final root = await repoRoot();
      final checkout = await prepareCheckout('HEAD', work, repo: root);
      try {
        final symbols = List<Map<String, int>?>.filled(16, null);
        var next = 0;
        Future<void> worker() async {
          while (next < 16) {
            final v = next++;
            final exe = await compileRunner(
              checkout: checkout,
              outPath: '${work.path}/runner-$v',
              layoutVariant: v,
              debugInfoPath: '${work.path}/runner-$v.sym',
            );
            symbols[v] = await _symbols('${work.path}/runner-$v.sym');
            if (v == 0 || v == 15) {
              final run = await Process.run(exe.path, ['--list']);
              expect(run.exitCode, 0, reason: '${run.stderr}');
            }
          }
        }

        await Future.wait([
          for (var i = 0; i < compileParallelism(); i++) worker(),
        ]);
        final s0 = symbols[0]!;
        // O enchimento cresce 12 bytes por variante.
        for (var v = 1; v < 16; v++) {
          final sv = symbols[v]!;
          final common = s0.keys.where(sv.containsKey).toList();
          final shifted = common
              .where((k) => sv[k]! - s0[k]! == layoutPadStepBytes * v)
              .length;
          final fixed = common.where((k) => sv[k] == s0[k]).length;
          // Nada fora desses dois grupos: a ordem do código não muda.
          expect(shifted + fixed, common.length, reason: 'variante $v');
          // Quase todo o código vem depois do enchimento.
          expect(
            shifted / common.length,
            greaterThan(0.9),
            reason: 'variante $v',
          );
        }
        // Funções quentes conhecidas passam pelos 16 restos módulo 64.
        for (final name in ['_pairIndexOf', 'deobfuscateIdpf']) {
          expect(
            {for (final s in symbols) s![name]! % 64},
            hasLength(16),
            reason: name,
          );
        }
      } finally {
        await removeCheckout(checkout, repo: root);
        await work.delete(recursive: true);
      }
    },
    tags: ['slow'],
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
