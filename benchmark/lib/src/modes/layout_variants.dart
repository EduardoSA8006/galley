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
/// mesmos métodos, mesmo grafo de chamadas), que só nunca roda; muda apenas o
/// tamanho do corpo de um método. Assim a ordem do código no executável não
/// muda, e tudo o que vem depois do enchimento desloca exatamente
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
/// 3.13): `imul` + `and` com imediatos de 32 bits. Conferido pelo teste lento
/// de `layout_variants_test.dart` e, a cada `ab`, por [checkLayoutShifts].
const int layoutPadStepBytes = 12;

/// Alinhamento das funções no código AOT (`kBarePayloadAlignment` em x64).
const int layoutCodeAlignment = 4;

/// Linha de cache cujos restos os deslocamentos cobrem.
const int layoutCacheLine = 64;

/// Nome, no ELF de símbolos, do método cujo corpo cresce com a variante.
const String layoutPadSymbol = 'GalleyLayoutPad0.current';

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
/// Duas classes, `GalleyLayoutPad0` e `GalleyLayoutPad1`, implementam
/// `Iterator<int>`; o getter `current` de cada uma é `vm:never-inline` e faz
/// passos de aritmética sobre um campo mutável (que o compilador não pode
/// dobrar). O de `GalleyLayoutPad0` tem `1 + variant` passos; o de
/// `GalleyLayoutPad1`, um. Só esse tamanho muda entre variantes.
///
/// Por que `Iterator.current`: o AOT dispõe o código na ordem em que o
/// serializador o encontra, a partir das entradas da tabela de despacho, da
/// última para a primeira. A linha do seletor `current` fica no fim da
/// tabela, então o enchimento cai no início do código (antes de ~95% das
/// funções, conferido com `nm`); um método com seletor próprio caía no meio
/// (só ~40% das funções deslocavam). Acrescentar funções em vez de crescer
/// uma (o desenho anterior) mudava a tabela e embaralhava a ordem do código,
/// sem deslocamento uniforme.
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
    ..writeln();
  for (final (i, steps) in [(0, 1 + variant), (1, 1)]) {
    final name = 'GalleyLayoutPad$i';
    b
      ..writeln('final class $name implements Iterator<int> {')
      ..writeln('  $name(this.x);')
      ..writeln()
      ..writeln('  int x;')
      ..writeln()
      ..writeln('  @override')
      ..writeln("  @pragma('vm:never-inline')")
      ..writeln('  int get current {')
      ..writeln('    var a = x ^ ${0x10000000 + 7919 * (i + 1)};');
    // Imediatos de 32 bits em todos os passos: mesmo tamanho por passo.
    for (var s = 0; s < steps; s++) {
      b.writeln('    a = (a * ${0x10001 + 2 * s + 2 * i}) & 0x7fffffff;');
    }
    b
      ..writeln('    return a;')
      ..writeln('  }')
      ..writeln()
      ..writeln('  @override')
      ..writeln('  bool moveNext() => ++x < 3;')
      ..writeln('}')
      ..writeln();
  }
  b
    ..writeln('/// Percorre o enchimento (nunca chamado nas medições).')
    ..writeln('int runLayoutPads(int seed) {')
    ..writeln('  var sum = seed;')
    ..writeln('  for (final p in <Iterator<int>>[')
    ..writeln('    GalleyLayoutPad0(seed),')
    ..writeln('    GalleyLayoutPad1(seed + 1),')
    ..writeln('  ]) {')
    ..writeln('    while (p.moveNext()) {')
    ..writeln('      sum += p.current;')
    ..writeln('    }')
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

/// Tamanho, em bytes, do método de enchimento num executável: do endereço
/// de [layoutPadSymbol] ao do símbolo de código seguinte, na saída de `nm`
/// do ELF de símbolos ([nmOutput]). `null` se o símbolo não aparece.
int? layoutPadSize(String nmOutput) {
  final addresses = <int>[];
  int? pad;
  for (final line in nmOutput.split('\n')) {
    final parts = line.split(' ');
    if (parts.length < 3 || (parts[1] != 't' && parts[1] != 'T')) continue;
    final address = int.tryParse(parts[0], radix: 16);
    if (address == null) continue;
    addresses.add(address);
    if (parts.sublist(2).join(' ') == layoutPadSymbol) pad = address;
  }
  if (pad == null) return null;
  final after = addresses.where((a) => a > pad!);
  if (after.isEmpty) return null;
  return after.reduce((a, b) => a < b ? a : b) - pad;
}

/// Confere que os deslocamentos [padSizes] (tamanho do enchimento por
/// variante, índice = variante) cobrem restos distintos módulo
/// [layoutCacheLine]: com 16 variantes, todos os restos múltiplos de
/// [layoutCodeAlignment]. Devolve a mensagem do problema ou `null`.
String? checkLayoutShifts(List<int> padSizes) {
  if (padSizes.length < 2) return null;
  final residues = <int>{};
  for (final size in padSizes) {
    final shift = size - padSizes.first;
    residues.add(shift % layoutCacheLine);
  }
  if (residues.length == padSizes.length) return null;
  return 'os ${padSizes.length} deslocamentos de código caem em só '
      '${residues.length} restos módulo $layoutCacheLine (tamanhos do '
      'enchimento: ${padSizes.join(', ')}); o compilador mudou o tamanho do '
      'passo de enchimento (layoutPadStepBytes = $layoutPadStepBytes)';
}
