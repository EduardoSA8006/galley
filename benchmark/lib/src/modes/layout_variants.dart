/// Deslocamentos de código do modo `ab`.
///
/// O tempo de um laço quente pode mudar só com o endereço do código no
/// executável AOT (ver o README do benchmark, "O modo `ab`: layout do código
/// AOT"). Para o gate não confundir isso com regressão, cada lado é compilado
/// em algumas variantes que só diferem por código de enchimento: a variante
/// `v` acrescenta `v × 13` funções que nunca rodam, o que desloca o código
/// compilado depois delas. O gate compara as medianas por variante.
library;

/// Deslocamentos medidos por lado no modo `ab` (variante 0 = sem enchimento).
const List<int> kAbLayoutVariants = [0, 1, 2, 3];

/// Funções de enchimento por unidade de deslocamento.
const int layoutPadFunctionsPerVariant = 13;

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

/// Biblioteca Dart determinística com `variant × 13` funções de enchimento.
///
/// Cada função é o método `pad` de uma classe própria (`GalleyLayoutPad<v>_<i>`,
/// todas subclasses de `GalleyLayoutPad<v>`), com aritmética própria sobre o
/// argumento (constantes e número de passos diferentes), para não ser fundida
/// com outra e ter tamanho variado, e `vm:never-inline`. A lista
/// `galleyLayoutPads` tem uma instância de cada; o ponto de entrada
/// ([layoutEntrySource]) chama `pad` em todas, atrás de [layoutPadNeverFlag].
///
/// Por que métodos de instância chamados de forma polimórfica: o AOT dispõe o
/// código na ordem em que o encontra ao serializar o programa, e os alvos da
/// tabela de despacho vêm cedo, antes do código do Galley; funções de topo
/// chamadas pelo `main` (diretamente ou por uma lista de funções) ficam no
/// fim do executável e não deslocam nada.
///
/// A variante 0 não declara função. Lança [ArgumentError] se [variant] < 0.
String layoutPaddingSource(int variant) {
  if (variant < 0) {
    throw ArgumentError.value(variant, 'variant', 'deve ser ≥ 0');
  }
  final b = StringBuffer()
    ..writeln('// Gerado pelo modo ab (layout_variants.dart). Não editar.')
    ..writeln('// Enchimento da variante $variant de deslocamento de código.')
    ..writeln()
    ..writeln('// ignore_for_file: type=lint')
    ..writeln();
  final count = variant * layoutPadFunctionsPerVariant;
  if (count == 0) return b.toString();
  final base = 'GalleyLayoutPad$variant';
  b
    ..writeln('abstract class $base {')
    ..writeln('  const $base();')
    ..writeln()
    ..writeln('  int pad(int x);')
    ..writeln('}')
    ..writeln();
  final names = <String>[];
  for (var i = 0; i < count; i++) {
    final name = '${base}_$i';
    names.add(name);
    // Constantes distintas por (variante, função); passos de 3 a 9. A
    // primeira função ganha `variant` passos a mais (~24 bytes cada em x64):
    // ajuste fino para os deslocamentos não caírem no mesmo resto módulo 64
    // (linha de cache), conferido pelo teste lento de layout_variants.
    final seed = 1000003 * (variant + 1) + 7919 * (i + 1);
    final steps = 3 + (seed + i) % 7 + (i == 0 ? variant : 0);
    b
      ..writeln('final class $name extends $base {')
      ..writeln('  const $name();')
      ..writeln()
      ..writeln('  @override')
      ..writeln("  @pragma('vm:never-inline')")
      ..writeln('  int pad(int x) {')
      ..writeln('    var a = x ^ $seed;');
    for (var s = 0; s < steps; s++) {
      final mul = 2 * ((seed * (s + 3)) % 100003) + 1;
      final add = (seed * (s + 11)) % 65521;
      final shift = 1 + (seed + s) % 29;
      b
        ..writeln('    a = (a * $mul + $add) & 0x7fffffff;')
        ..writeln('    a ^= a >> $shift;');
    }
    b
      ..writeln('    return a;')
      ..writeln('  }')
      ..writeln('}')
      ..writeln();
  }
  b
    ..writeln('final List<$base> galleyLayoutPads = [')
    ..writeln([for (final n in names) '  $n(),'].join('\n'))
    ..writeln('];');
  return b.toString();
}

/// Ponto de entrada da [variant]: importa o enchimento antes do
/// `bench_runner` e chama `runner.main(args)`. O enchimento só rodaria com
/// [layoutPadNeverFlag] (nunca passado): o compilador não pode provar que o
/// ramo é morto, então o enchimento fica no executável.
String layoutEntrySource(int variant) =>
    '''
// Gerado pelo modo ab (layout_variants.dart). Não editar.
// ignore_for_file: type=lint

import 'package:galley_benchmark/src/_layout_pad_$variant.dart' as pad;

import 'bench_runner.dart' as runner;

Future<void> main(List<String> args) async {
  if (args.contains('$layoutPadNeverFlag')) {
    var sum = args.length;
    for (final p in pad.galleyLayoutPads) {
      sum = p.pad(sum);
    }
    print('layout-pad=\$sum');
    return;
  }
  await runner.main(args);
}
''';
