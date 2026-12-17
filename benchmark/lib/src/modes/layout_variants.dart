/// Deslocamentos de código do modo `ab`.
///
/// O tempo de um laço quente pode mudar só com o endereço do código no
/// executável AOT (ver o README do benchmark, "O modo `ab`: layout do código
/// AOT"). Para o gate não confundir isso com regressão, base e head são
/// compilados nos **mesmos** deslocamentos, que cobrem todos os restos
/// módulo 64 (linha de cache) dos endereços do código: o efeito de
/// alinhamento entra igual nos dois lados e se cancela por construção.
///
/// Todas as variantes têm o mesmo programa de enchimento (mesmas classes,
/// mesmos métodos, mesmo grafo de chamadas), que nunca roda; muda apenas o
/// tamanho do corpo de um método, que o AOT põe no início do código. Assim a
/// ordem do código não muda, e todas as outras funções deslocam exatamente
/// [layoutPadStepBytes] × `v` bytes na variante `v`. O AOT alinha cada
/// função a 4 bytes; com 12 bytes por passo (3 × 4, ímpar em unidades de 4),
/// as variantes 0 a 15 caem nos 16 restos módulo 64.
library;

/// Deslocamentos medidos por lado no modo `ab`: os 16 restos módulo 64.
const List<int> kAbLayoutVariants = [
  0,
  1,
  2,
  3,
  4,
  5,
  6,
  7,
  8,
  9,
  10,
  11,
  12,
  13,
  14,
  15,
];

/// Bytes que cada passo de enchimento acrescenta ao código em x64 (Dart
/// 3.13): `imul` + `and` com imediatos de 32 bits. Conferido a cada `ab` por
/// [checkLayoutShifts] e pelo teste lento de `layout_variants_test.dart`.
const int layoutPadStepBytes = 12;

/// Nome, no ELF de símbolos, do método cujo corpo cresce com a variante.
const String layoutPadSymbol = 'GalleyLayoutPad0.fillRange';

/// Funções quentes conhecidas que [checkLayoutShifts] exige deslocadas em
/// `12 × v` (as que existirem no executável): o laço do `search-rare`, e
/// código do SDK que domina perfis do catálogo (`fromList` no
/// `deobfuscate-idpf`, `decode16` no `build-large-1mib`).
const List<String> kLayoutHotSymbols = [
  '_pairIndexOf',
  'deobfuscateIdpf',
  'new Uint8List.fromList',
  '_Utf8Decoder.decode16',
  '_Utf8Decoder.decode8',
  'ListIterator.moveNext',
  'StringBuffer.writeCharCode',
  '_StringBase.substring',
];

/// Fração máxima de funções (fora as do enchimento) que pode não deslocar
/// `12 × v` sem o `ab` falhar.
const double layoutMaxUnshiftedFraction = 0.005;

/// Argumento do `bench_runner` que executaria o enchimento. Nunca é passado:
/// o ramo existe só para o compilador não poder provar que o enchimento é
/// morto (e removê-lo do executável).
const String layoutPadNeverFlag = '--galley-layout-pad-never';

/// Caminho, relativo ao checkout, da biblioteca de enchimento da [variant].
///
/// Cada variante tem arquivo próprio, para compilações paralelas no mesmo
/// checkout não compartilharem fontes.
String layoutPadPath(int variant) =>
    'benchmark/lib/src/_layout_pad_$variant.dart';

/// Caminho, relativo ao checkout, do ponto de entrada da [variant].
String layoutEntryPath(int variant) =>
    'benchmark/bin/bench_runner_layout_$variant.dart';

/// Biblioteca Dart determinística do enchimento da [variant].
///
/// Duas classes, `GalleyLayoutPad0` e `GalleyLayoutPad1`, estendem
/// `NativeFieldWrapperClass1` com `ListMixin<int>` e implementam
/// `Iterator<int>` e `Comparable<Object>`. Os métodos sobrescritos
/// (`fillRange`, `current`, `compareTo`, `hashCode`, `toString`) são
/// `vm:never-inline` e fazem passos de aritmética sobre um campo mutável
/// (que o compilador não pode dobrar). Só o `fillRange` de
/// `GalleyLayoutPad0` muda entre variantes: `1 + variant` passos.
///
/// Por que assim: o AOT dispõe o código na ordem em que o serializador o
/// encontra, a partir das entradas da tabela de despacho, da última para a
/// primeira (índice = deslocamento da linha do seletor + id da classe). Os
/// ids são renumerados por busca em profundidade na hierarquia, e uma
/// subclasse recebe o id logo depois da superclasse; os de
/// `NativeFieldWrapperClass1` estão entre os mais altos do programa, e as
/// linhas dos métodos de `List` (como `fillRange`) ficam no fim da tabela.
/// Com as duas coisas, a entrada do `fillRange` do enchimento é a última e o
/// método cai em primeiro no código: todas as outras funções deslocam
/// (conferido com `nm` na base e no head do #77 e na `main`). Uma classe
/// comum com `Iterator.current` deixava ~350 funções do SDK paradas antes
/// do enchimento, quentes em vários benchmarks (`Uint8List.fromList`,
/// `_Utf8Decoder.decode16`); estender `Duration` ou `DateTime` resolvia num
/// programa e não noutro.
///
/// Lança [ArgumentError] se [variant] < 0.
String layoutPaddingSource(int variant) {
  if (variant < 0) {
    throw ArgumentError.value(variant, 'variant', 'deve ser ≥ 0');
  }
  final b = StringBuffer()
    ..writeln('// Gerado pelo modo ab (layout_variants.dart). Não editar.')
    ..writeln('// Enchimento da variante $variant de deslocamento de código.')
    ..writeln()
    ..writeln('// ignore_for_file: type=lint')
    ..writeln()
    ..writeln("import 'dart:collection';")
    ..writeln("import 'dart:nativewrappers';")
    ..writeln();
  // Corpo de um método de enchimento: `steps` passos com imediatos de 32
  // bits (mesmo tamanho por passo), sobre o campo mutável `x`.
  void body(int i, int k, int steps) {
    b.writeln('    var a = x ^ ${0x10000000 + 7919 * (i + 1) + k};');
    for (var s = 0; s < steps; s++) {
      b.writeln(
        '    a = (a * ${0x10001 + 2 * i + 2 * k + 2 * s}) & 0x7fffffff;',
      );
    }
  }

  for (var i = 0; i < 2; i++) {
    final name = 'GalleyLayoutPad$i';
    b
      ..writeln('final class $name extends NativeFieldWrapperClass1')
      ..writeln('    with ListMixin<int>')
      ..writeln('    implements Iterator<int>, Comparable<Object> {')
      ..writeln('  $name(this.x);')
      ..writeln()
      ..writeln('  int x;')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  int get length => 1;')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  set length(int n) {}')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  int operator [](int i) => x;')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  void operator []=(int i, int value) {')
      ..writeln('    x = value;')
      ..writeln('  }')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  bool moveNext() => ++x < 3;')
      ..writeln()
      ..writeln('  @override')
      ..writeln("  @pragma('vm:never-inline')")
      ..writeln('  void fillRange(int start, int end, [int? fill]) {');
    // Só este corpo muda entre variantes.
    body(i, 1, i == 0 ? 1 + variant : 1);
    b
      ..writeln('    x = a;')
      ..writeln('  }')
      ..writeln();
    for (final (k, signature, result) in [
      (0, 'int get current', 'a'),
      (2, 'int compareTo(Object other)', 'a'),
      (3, 'int get hashCode', 'a'),
      (4, 'String toString()', r"'$a'"),
    ]) {
      b
        ..writeln('  @override')
        ..writeln("  @pragma('vm:never-inline')")
        ..writeln('  $signature {');
      body(i, k, 1);
      b
        ..writeln('    return $result;')
        ..writeln('  }')
        ..writeln();
    }
    b
      ..writeln('}')
      ..writeln();
  }
  b
    ..writeln('/// Percorre o enchimento (nunca chamado nas medições).')
    ..writeln('int runLayoutPads(int seed) {')
    ..writeln('  var sum = seed;')
    ..writeln(
      '  final pads = [GalleyLayoutPad0(seed), GalleyLayoutPad1(seed + 1)];',
    )
    ..writeln('  for (final Object p in pads) {')
    ..writeln('    final it = p as Iterator<int>;')
    ..writeln('    while (it.moveNext()) {')
    ..writeln('      sum += it.current;')
    ..writeln('    }')
    ..writeln('    final list = p as List<int>;')
    ..writeln('    list.fillRange(0, 1, sum);')
    ..writeln('    sum += list[0] + (p as Comparable<Object>).compareTo(p);')
    ..writeln('    sum += p.hashCode + p.toString().length;')
    ..writeln('  }')
    ..writeln('  return sum;')
    ..writeln('}');
  return b.toString();
}

/// Ponto de entrada da [variant]: importa o enchimento e chama
/// `runner.main(args)`. O enchimento só rodaria com [layoutPadNeverFlag]
/// (nunca passado): o compilador não pode provar que o ramo é morto, então o
/// enchimento fica no executável.
String layoutEntrySource(int variant) =>
    '''
// Gerado pelo modo ab (layout_variants.dart). Não editar.
// ignore_for_file: type=lint

import 'package:galley_benchmark/src/_layout_pad_$variant.dart' as pad;

import 'bench_runner.dart' as runner;

Future<void> main(List<String> args) async {
  if (args.contains('$layoutPadNeverFlag')) {
    print('layout-pad=\${pad.runLayoutPads(args.length)}');
    return;
  }
  await runner.main(args);
}
''';

/// Símbolos de código de nome único (`t`/`T`) da saída de `nm` ([nmOutput])
/// de um ELF de símbolos, com o endereço.
Map<String, int> parseCodeSymbols(String nmOutput) {
  final all = <String, int>{};
  final repeated = <String>{};
  for (final line in nmOutput.split('\n')) {
    final parts = line.split(' ');
    if (parts.length < 3 || (parts[1] != 't' && parts[1] != 'T')) continue;
    final address = int.tryParse(parts[0], radix: 16);
    if (address == null) continue;
    final name = parts.sublist(2).join(' ');
    if (all.containsKey(name)) repeated.add(name);
    all[name] = address;
  }
  return {
    for (final e in all.entries)
      if (!repeated.contains(e.key)) e.key: e.value,
  };
}

/// Resultado de [checkLayoutShifts].
typedef LayoutShiftCheck = ({
  String? problem,
  int shifted,
  int total,
  List<String> hot,
});

/// Confere, com os símbolos de cada variante ([byVariant], índice =
/// variante; ver [parseCodeSymbols]), que as funções deslocam exatamente
/// `layoutPadStepBytes × v` da variante 0 à `v`: as de [hot] presentes na
/// variante 0 todas, e as outras (fora o enchimento e o cabeçalho
/// `_kDartSnapshotText`) com no máximo [layoutMaxUnshiftedFraction] de
/// exceções. `problem` é `null` se passou; `shifted`/`total` contam a pior
/// variante; `hot` lista os símbolos quentes conferidos.
LayoutShiftCheck checkLayoutShifts(
  List<Map<String, int>> byVariant, {
  List<String> hot = kLayoutHotSymbols,
}) {
  final s0 = byVariant.first;
  final present = [
    for (final h in hot)
      if (s0.containsKey(h)) h,
  ];
  var worstShifted = 0;
  var worstTotal = 0;
  double? worstFraction;
  for (var v = 1; v < byVariant.length; v++) {
    final sv = byVariant[v];
    final want = layoutPadStepBytes * v;
    for (final h in present) {
      final got = sv[h] == null ? null : sv[h]! - s0[h]!;
      if (got != want) {
        return (
          problem:
              '$h deslocou ${got ?? 'sumiu'} bytes na variante $v (esperado '
              '$want)',
          shifted: 0,
          total: 0,
          hot: present,
        );
      }
    }
    var shifted = 0;
    var total = 0;
    final odd = <String>[];
    for (final e in s0.entries) {
      if (e.key == '_kDartSnapshotText' ||
          e.key.startsWith('GalleyLayoutPad')) {
        continue;
      }
      final a = sv[e.key];
      if (a == null) continue;
      total++;
      if (a - e.value == want) {
        shifted++;
      } else if (odd.length < 5) {
        odd.add(e.key);
      }
    }
    final fraction = total == 0 ? 1.0 : (total - shifted) / total;
    if (total == 0 || fraction > layoutMaxUnshiftedFraction) {
      return (
        problem:
            '${total - shifted} de $total funções não deslocaram $want bytes '
            'na variante $v (ex.: ${odd.join(', ')})',
        shifted: shifted,
        total: total,
        hot: present,
      );
    }
    if (worstFraction == null || fraction > worstFraction) {
      worstFraction = fraction;
      worstShifted = shifted;
      worstTotal = total;
    }
  }
  return (
    problem: null,
    shifted: worstShifted,
    total: worstTotal,
    hot: present,
  );
}
