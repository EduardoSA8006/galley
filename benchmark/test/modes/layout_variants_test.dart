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
    test('variante v: o método escolhido cresce v; a classe 1, linhas', () {
      // 13 métodos por classe, 1 passo cada, mais v no que cresce e os
      // espaços da classe 1 (menos no que cresce) e da função estática.
      final n = 2 * layoutPadMethods.length + 1;
      int scatter(int v, {String? except}) => [
        for (var k = 0; k < layoutPadMethods.length; k++)
          if (layoutPadMethods[k] != except) layoutScatterSteps(v, k),
        layoutScatterSteps(v, layoutPadMethods.length),
      ].fold(0, (a, b) => a + b);
      expect(_steps(layoutPaddingSource(0)), n);
      expect(_steps(layoutPaddingSource(5)), n + 5 + scatter(5));
      expect(
        _steps(layoutPaddingSource(15, grow: 'GalleyLayoutPad1.addAll')),
        n + 15 + scatter(15, except: 'addAll'),
      );
      // Na variante 0, o método que cresce não importa.
      expect(
        layoutPaddingSource(0, grow: 'GalleyLayoutPad0.addAll'),
        layoutPaddingSource(0),
      );
    });
    test('espaços: linhas inteiras, até 4 KB, diferentes por variante', () {
      for (var k = 0; k <= layoutPadMethods.length; k++) {
        final steps = [
          for (final v in kAbLayoutVariants) layoutScatterSteps(v, k),
        ];
        expect(steps.first, 0);
        for (final s in steps) {
          expect(s * layoutPadStepBytes % layoutScatterBytes, 0);
          expect(s * layoutPadStepBytes, inInclusiveRange(0, 4096));
        }
        final isToString =
            k < layoutPadMethods.length && layoutPadMethods[k] == 'toString';
        expect(steps.toSet().length, isToString ? 1 : greaterThan(6));
      }
    });
    test('método de enchimento inválido lança ArgumentError', () {
      expect(
        () => layoutPaddingSource(1, grow: 'GalleyLayoutPad0.sort'),
        throwsArgumentError,
      );
      expect(
        () => layoutPaddingSource(1, grow: 'GalleyLayoutPad2.addAll'),
        throwsArgumentError,
      );
    });
    test('mesmo esqueleto em todas as variantes', () {
      final skeletons = {
        for (final v in kAbLayoutVariants) _skeleton(layoutPaddingSource(v)),
      };
      expect(skeletons, hasLength(1));
      expect(skeletons.single, contains('extends NativeFieldWrapperClass1'));
      expect(skeletons.single, contains('with ListMixin<int>'));
      expect(skeletons.single, contains('void fillRange('));
      expect(skeletons.single, contains('void addAll('));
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

  group('parseCodeSymbols', () {
    test('só código, só nomes únicos', () {
      const nm =
          '0000000000160000 T _kDartSnapshotText\n'
          '0000000000170010 t GalleyLayoutPad1.current\n'
          '0000000000170000 t GalleyLayoutPad0.addAll\n'
          '0000000000180000 b algum dado\n'
          '0000000000170040 t new Uint8List.fromList\n'
          '0000000000170080 t repetido\n'
          '0000000000170090 t repetido\n';
      expect(parseCodeSymbols(nm), {
        '_kDartSnapshotText': 0x160000,
        'GalleyLayoutPad1.current': 0x170010,
        'GalleyLayoutPad0.addAll': 0x170000,
        'new Uint8List.fromList': 0x170040,
      });
    });
  });

  group('firstLayoutPad', () {
    test('primeira função depois do cabeçalho', () {
      expect(
        firstLayoutPad({
          '_kDartSnapshotText': 0x160000,
          'GalleyLayoutPad1.addAll': 0x1600a0,
          'GalleyLayoutPad0.addAll': 0x160080,
          'ListBase.insertAll': 0x160100,
        }),
        'GalleyLayoutPad0.addAll',
      );
    });
    test('null se a primeira não é do enchimento', () {
      expect(
        firstLayoutPad({
          '_kDartSnapshotText': 0x160000,
          'ListBase.indexWhere': 0x160080,
          'GalleyLayoutPad0.addAll': 0x1600a0,
        }),
        isNull,
      );
      expect(
        firstLayoutPad({
          '_kDartSnapshotText': 0x160000,
          'GalleyLayoutPad0.moveNext': 0x160080,
        }),
        isNull,
      );
    });
  });

  group('checkLayoutShifts', () {
    Map<String, int> variant(int v, {int hotShift = 12, int others = 200}) => {
      '_kDartSnapshotText': 0x160000,
      'GalleyLayoutPad0.addAll': 0x160080,
      // Um espaço de 3 linhas por variante separa `_pairIndexOf` e metade
      // das outras do resto.
      '_pairIndexOf': 0x170000 + hotShift * v + 192 * v,
      'new Uint8List.fromList': 0x170100 + 12 * v,
      for (var i = 0; i < others; i++)
        'f$i': 0x180000 + 64 * i + 12 * v + (i.isEven ? 192 * v : 0),
    };
    test('tudo deslocando 12 × v passa', () {
      final r = checkLayoutShifts([for (var v = 0; v < 16; v++) variant(v)]);
      expect(r.problem, isNull);
      expect(r.hot, ['_pairIndexOf', 'new Uint8List.fromList']);
      expect(r.shifted, r.total);
    });
    test('linhas inteiras a mais passam; meia linha falha', () {
      List<Map<String, int>> vs(int extra) => [
        for (var v = 0; v < 16; v++)
          variant(v)..update('_pairIndexOf', (a) => a + extra * v),
      ];
      expect(checkLayoutShifts(vs(192)).problem, isNull);
      expect(checkLayoutShifts(vs(32)).problem, contains('_pairIndexOf'));
    });
    test('distância igual entre as quentes em toda variante falha', () {
      // O `_pairIndexOf` anda junto com o `fromList`; as outras, não.
      final r = checkLayoutShifts([
        for (var v = 0; v < 16; v++)
          variant(v)..update('_pairIndexOf', (a) => a - 192 * v),
      ]);
      expect(r.problem, contains('distância entre as funções quentes'));
    });
    test('enchimentos juntos: quase todo o código num trecho só falha', () {
      final r = checkLayoutShifts([
        for (var v = 0; v < 16; v++)
          {
            ...variant(v),
            for (var i = 0; i < 200; i++) 'f$i': 0x180000 + 64 * i + 12 * v,
          },
      ]);
      expect(r.problem, contains('mesmo trecho'));
    });
    test('conta os trechos e lista as quentes que nunca se separam', () {
      final r = checkLayoutShifts([
        for (var v = 0; v < 16; v++)
          variant(v, others: 201)..['_Utf8Decoder.decode8'] = 0x170200 + 12 * v,
      ]);
      expect(r.problem, isNull);
      expect(r.segments, 2);
      expect(r.together, [
        ['new Uint8List.fromList', '_Utf8Decoder.decode8'],
      ]);
    });
    test('símbolo quente ausente vai para missing', () {
      final vs = [for (var v = 0; v < 16; v++) variant(v)];
      final r = checkLayoutShifts(vs, hot: ['_pairIndexOf', 'sumiu']);
      expect(r.problem, isNull);
      expect(r.missing, ['sumiu']);
    });
    test('símbolo quente parado falha', () {
      final r = checkLayoutShifts([
        for (var v = 0; v < 16; v++) variant(v, hotShift: 0),
      ]);
      expect(r.problem, contains('_pairIndexOf'));
    });
    test('mais de 0,5% das funções paradas falha', () {
      final vs = [for (var v = 0; v < 16; v++) variant(v)];
      for (var v = 0; v < 16; v++) {
        vs[v]['f0'] = 0x180000;
        vs[v]['f1'] = 0x180040;
      }
      expect(checkLayoutShifts(vs).problem, contains('não deslocaram'));
    });
  });

  test(
    'compileRunner: as 16 variantes deslocam todo o código 12 × v módulo 64',
    () async {
      final work = await Directory.systemTemp.createTemp('galley-layout-');
      final root = await repoRoot();
      final checkout = await prepareCheckout('HEAD', work, repo: root);
      try {
        final symbols = List<Map<String, int>?>.filled(16, null);
        Future<void> compile(int v, String grow) async {
          final exe = await compileRunner(
            checkout: checkout,
            outPath: '${work.path}/runner-$v',
            layoutVariant: v,
            layoutGrow: grow,
            debugInfoPath: '${work.path}/runner-$v.sym',
          );
          symbols[v] = await _symbols('${work.path}/runner-$v.sym');
          if (v == 0 || v == 15) {
            final run = await Process.run(exe.path, ['--list']);
            expect(run.exitCode, 0, reason: '${run.stderr}');
          }
        }

        // Como no `ab`: a variante 0 diz qual método cresce.
        await compile(0, defaultLayoutGrow);
        final grow = firstLayoutPad(symbols[0]!);
        expect(grow, isNotNull, reason: 'enchimento não é a primeira função');
        var next = 1;
        Future<void> worker() async {
          while (next < 16) {
            await compile(next++, grow!);
          }
        }

        await Future.wait([
          for (var i = 0; i < compileParallelism(); i++) worker(),
        ]);
        final s0 = symbols[0]!;
        // 12 bytes por variante, mais as linhas inteiras dos espaços.
        for (var v = 1; v < 16; v++) {
          final sv = symbols[v]!;
          final common = s0.keys.where(sv.containsKey).toList();
          final shifted = common
              .where(
                (k) => (sv[k]! - s0[k]! - layoutPadStepBytes * v) % 64 == 0,
              )
              .length;
          final fixed = common.where((k) => sv[k] == s0[k]).length;
          // Só o cabeçalho e o próprio enchimento ficam parados: o
          // enchimento é a primeira função do código.
          expect(shifted + fixed, common.length, reason: 'variante $v');
          expect(fixed, lessThanOrEqualTo(2), reason: 'variante $v');
        }
        expect(checkLayoutShifts(symbols.cast()).problem, isNull);
        // A distância entre duas funções longe uma da outra muda: é o que
        // desfaz disputas de conjunto de cache (endereço módulo 4 KB).
        expect(
          {
            for (final s in symbols)
              (s!['_pairIndexOf']! - s['_Utf8Decoder.decode16']!) % 4096,
          }.length,
          greaterThan(6),
        );
        // Funções quentes conhecidas passam pelos 16 restos módulo 64.
        for (final name in kLayoutHotSymbols) {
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
