/// Deslocamentos de código do modo `ab`.
///
/// O tempo de um laço quente pode mudar só com o endereço do código no
/// executável AOT (ver o README do benchmark, "O modo `ab`: layout do código
/// AOT"). Para o gate não confundir isso com regressão, base e head são
/// compilados nos **mesmos** deslocamentos, que cobrem todos os restos
/// módulo 64 (linha de cache) dos endereços do código: o efeito de
/// alinhamento à linha entra igual nos dois lados e se cancela. A distância
/// entre funções não é igual nos dois lados; ela só varia entre as variantes
/// ([layoutScatterSteps]).
///
/// Todas as variantes têm o mesmo programa de enchimento (mesmas classes,
/// mesmos métodos, mesmo grafo de chamadas), que nunca roda; muda apenas o
/// tamanho do corpo dos métodos. O que o AOT põe no início do código (achado
/// com `nm` na variante 0; ver [layoutPaddingSource]) cresce
/// [layoutPadStepBytes] × `v` bytes na variante `v`; os da segunda classe,
/// espalhados pelo código, e uma função estática crescem linhas de cache
/// inteiras ([layoutScatterSteps]). Assim a ordem do código não muda, e todas
/// as outras funções deslocam [layoutPadStepBytes] × `v` bytes mais um
/// múltiplo de 64. O AOT alinha cada função a 4 bytes; com 12 bytes por passo (3 × 4, ímpar em unidades de 4),
/// as variantes 0 a 15 caem nos 16 restos módulo 64.
library;

import 'dart:math';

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

/// Bytes a que os espaços de [layoutScatterSteps] são múltiplos: uma linha de
/// cache, para não mexerem no resto módulo 64 que [layoutPadStepBytes] dá.
const int layoutScatterBytes = 64;

/// Passos a mais do enchimento [pad] (os métodos da segunda classe, na ordem
/// de [layoutPadMethods], e por último a função estática) na [variant]: de 0 a
/// 21 blocos de 16 passos (192 bytes, três linhas), até ~4 KB, sorteados com
/// semente fixa (os mesmos na base e no head).
///
/// Os métodos de enchimento ficam espalhados pelo código, então cada variante
/// muda a distância entre funções que tenham um deles no meio (as de um mesmo
/// trecho continuam juntas; ver [checkLayoutShifts]). Deslocar tudo junto não basta:
/// a L1 de instruções e a cache de micro-operações escolhem o conjunto pelo
/// endereço módulo 4 KB, e duas funções que disputam um conjunto continuam
/// disputando em qualquer deslocamento comum. Foi assim que
/// `document/query-id-class` subiu 2,5 a 10% no PR #193 com as mesmas
/// instruções: tirar um pacote do programa mudou essas distâncias.
///
/// O `toString` fica com 0: ele faz uma chamada, e com mais código um salto
/// passa da forma curta para a longa (+4 bytes, fora das linhas inteiras).
int layoutScatterSteps(int variant, int pad) =>
    variant == 0 || pad == _toStringPad
    ? 0
    : 16 * Random(variant * 1009 + pad).nextInt(22);

/// Funções quentes conhecidas que [checkLayoutShifts] exige deslocadas em
/// `12 × v` módulo 64 (as que existirem no executável): o laço do `search-rare`, e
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
  'DocumentTree.elementById',
  'allocateOneByteString',
  'String.hashCode',
];

/// Fração máxima de funções (fora as do enchimento) que pode não deslocar
/// `12 × v` sem o `ab` falhar.
const double layoutMaxUnshiftedFraction = 0.005;

/// Fração máxima de funções (fora as do enchimento) num mesmo trecho: com
/// mais que isso, os enchimentos se juntaram e quase nada muda de distância
/// (no Dart 3.14.4 o maior trecho tem ~27%).
const double layoutMaxSegmentFraction = 0.5;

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

/// Métodos de enchimento de cada classe: nome, assinatura e fim do corpo.
const List<(String, String, String)> _padMethods = [
  ('fillRange', 'void fillRange(int start, int end, [int? fill])', 'x = a;'),
  (
    'indexWhere',
    'int indexWhere(bool Function(int) test, [int start = 0])',
    'return a;',
  ),
  (
    'lastIndexWhere',
    'int lastIndexWhere(bool Function(int) test, [int? start])',
    'return a;',
  ),
  ('insertAll', 'void insertAll(int index, Iterable<int> iterable)', 'x = a;'),
  ('setAll', 'void setAll(int index, Iterable<int> iterable)', 'x = a;'),
  ('addAll', 'void addAll(Iterable<int> iterable)', 'x = a;'),
  (
    'setRange',
    'void setRange(int start, int end, Iterable<int> iterable, '
        '[int skipCount = 0])',
    'x = a;',
  ),
  ('removeRange', 'void removeRange(int start, int end)', 'x = a;'),
  (
    'replaceRange',
    'void replaceRange(int start, int end, Iterable<int> newContents)',
    'x = a;',
  ),
  ('current', 'int get current', 'return a;'),
  ('compareTo', 'int compareTo(Object other)', 'return a;'),
  ('hashCode', 'int get hashCode', 'return a;'),
  ('toString', 'String toString()', r"return '$a';"),
];

final int _toStringPad = layoutPadMethods.indexOf('toString');

/// Nomes dos métodos de enchimento (os candidatos a crescer).
final List<String> layoutPadMethods = [for (final m in _padMethods) m.$1];

/// Método que cresce por padrão (o `ab` troca pelo que o AOT põe em
/// primeiro; ver [firstLayoutPad]).
const String defaultLayoutGrow = 'GalleyLayoutPad0.fillRange';

/// Biblioteca Dart determinística do enchimento da [variant].
///
/// Duas classes, `GalleyLayoutPad0` e `GalleyLayoutPad1`, estendem
/// `NativeFieldWrapperClass1` com `ListMixin<int>` e implementam
/// `Iterator<int>` e `Comparable<Object>`. Sobrescrevem os
/// [layoutPadMethods] (`fillRange`, `addAll`, `insertAll` e outros de `List`,
/// `current`, `compareTo`, `hashCode`, `toString`), todos
/// `vm:never-inline`, sem chamadas, com passos de aritmética sobre um campo
/// mutável (que o compilador não pode dobrar). O método [grow]
/// (`GalleyLayoutPad<i>.<método>`) tem `1 + variant` passos; os outros de
/// `GalleyLayoutPad1`, um mais [layoutScatterSteps]; os demais, um. Na
/// variante 0 todos têm um, então o programa é
/// o mesmo seja qual for [grow].
///
/// Por que assim: o AOT dispõe o código na ordem em que o serializador o
/// encontra, a partir das entradas da tabela de despacho, da última para a
/// primeira (índice = deslocamento da linha do seletor + id da classe). Os
/// ids são renumerados por busca em profundidade na hierarquia, e uma
/// subclasse recebe o id logo depois da superclasse; os de
/// `NativeFieldWrapperClass1` estão entre os mais altos do programa, e as
/// linhas dos métodos de `List` ficam no fim da tabela. Qual linha fica por
/// último muda com a versão do Dart e com o programa (`fillRange`, `addAll`,
/// `setAll`, `current`...), então a classe sobrescreve vários, e o `ab`
/// compila a variante 0,
/// acha com `nm` qual método de enchimento é a primeira função do código
/// ([firstLayoutPad]) e faz esse crescer nas outras variantes. Com uma
/// classe comum com `Iterator.current`, ~350 funções do SDK ficavam paradas
/// antes do enchimento, quentes em vários benchmarks
/// (`Uint8List.fromList`, `_Utf8Decoder.decode16`).
///
/// Lança [ArgumentError] se [variant] < 0 ou se [grow] não é um método de
/// enchimento.
String layoutPaddingSource(int variant, {String grow = defaultLayoutGrow}) {
  if (variant < 0) {
    throw ArgumentError.value(variant, 'variant', 'deve ser ≥ 0');
  }
  final match = RegExp(r'^GalleyLayoutPad([01])\.(\w+)$').firstMatch(grow);
  if (match == null || !layoutPadMethods.contains(match[2])) {
    throw ArgumentError.value(grow, 'grow', 'não é um método de enchimento');
  }
  final growClass = int.parse(match[1]!);
  final growMethod = match[2]!;
  final b = StringBuffer()
    ..writeln('// Gerado pelo modo ab (layout_variants.dart). Não editar.')
    ..writeln('// Enchimento da variante $variant de deslocamento de código.')
    ..writeln()
    ..writeln('// ignore_for_file: type=lint')
    ..writeln()
    ..writeln("import 'dart:collection';")
    ..writeln("import 'dart:nativewrappers';")
    ..writeln();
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
      ..writeln();
    for (var k = 0; k < _padMethods.length; k++) {
      final (method, signature, end) = _padMethods[k];
      final steps = i == growClass && method == growMethod
          ? 1 + variant
          : 1 + (i == 1 ? layoutScatterSteps(variant, k) : 0);
      b
        ..writeln('  @override')
        ..writeln("  @pragma('vm:never-inline')")
        ..writeln('  $signature {')
        ..writeln('    var a = x ^ ${0x10000000 + 7919 * (i + 1) + k};');
      // Imediatos de 32 bits em todos os passos: mesmo tamanho por passo.
      for (var s = 0; s < steps; s++) {
        b.writeln(
          '    a = (a * ${0x10001 + 2 * i + 2 * k + 2 * s}) & 0x7fffffff;',
        );
      }
      b
        ..writeln('    $end')
        ..writeln('  }')
        ..writeln();
    }
    b
      ..writeln('}')
      ..writeln();
  }
  // Uma função estática: o AOT a põe depois dos métodos, antes de funções do
  // SDK que os espaços deles não separam.
  b
    ..writeln("@pragma('vm:never-inline')")
    ..writeln('int layoutPadStatic(int a) {');
  for (
    var s = 0;
    s < 1 + layoutScatterSteps(variant, _padMethods.length);
    s++
  ) {
    b.writeln('  a = (a * ${0x10101 + 2 * s}) & 0x7fffffff;');
  }
  b
    ..writeln('  return a;')
    ..writeln('}')
    ..writeln();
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
    ..writeln('    final l = p as List<int>;')
    ..writeln('    l.fillRange(0, 1, sum);')
    ..writeln(
      '    sum += l.indexWhere((e) => e > 0) + l.lastIndexWhere((e) => e > 0);',
    )
    ..writeln('    l.insertAll(0, l);')
    ..writeln('    l.setAll(0, l);')
    ..writeln('    l.addAll(l);')
    ..writeln('    l.setRange(0, 1, l);')
    ..writeln('    l.removeRange(0, 1);')
    ..writeln('    l.replaceRange(0, 1, l);')
    ..writeln('    sum += l[0] + (p as Comparable<Object>).compareTo(p);')
    ..writeln('    sum += p.hashCode + p.toString().length;')
    ..writeln('  }')
    ..writeln('  return layoutPadStatic(sum);')
    ..writeln('}');
  return b.toString();
}

/// O método de enchimento que é a primeira função do código, nos símbolos
/// [symbols] ([parseCodeSymbols]) da variante 0, ou `null` se a primeira
/// função (fora o cabeçalho `_kDartSnapshotText`) não é do enchimento.
String? firstLayoutPad(Map<String, int> symbols) {
  String? first;
  int? at;
  for (final e in symbols.entries) {
    if (e.key == '_kDartSnapshotText') continue;
    if (at == null || e.value < at) {
      at = e.value;
      first = e.key;
    }
  }
  final match = first == null
      ? null
      : RegExp(r'^GalleyLayoutPad[01]\.(\w+)$').firstMatch(first);
  return match != null && layoutPadMethods.contains(match[1]) ? first : null;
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
  List<String> missing,
  int segments,
  List<List<String>> together,
});

/// Confere, com os símbolos de cada variante ([byVariant], índice =
/// variante; ver [parseCodeSymbols]), que as funções deslocam
/// `layoutPadStepBytes × v` mais um múltiplo de [layoutScatterBytes] da
/// variante 0 à `v`: as de [hot] presentes na
/// variante 0 todas, e as outras (fora o enchimento e o cabeçalho
/// `_kDartSnapshotText`) com no máximo [layoutMaxUnshiftedFraction] de
/// exceções. `problem` é `null` se passou; `shifted`/`total` contam a pior
/// variante; `hot` lista os símbolos quentes conferidos.
///
/// Confere também que as distâncias mudam. Um trecho é o conjunto de funções
/// sem enchimento que cresce entre elas: deslocam o mesmo em todas as
/// variantes, então a distância entre duas do mesmo trecho nunca muda. Falha
/// se todas as de [hot] estão num trecho só ou se algum trecho tem mais de
/// [layoutMaxSegmentFraction] das funções. `segments` é o número de trechos;
/// `together`, os grupos de símbolos quentes que dividem um trecho (o limite
/// conhecido do desenho; ver o README).
LayoutShiftCheck checkLayoutShifts(
  List<Map<String, int>> byVariant, {
  List<String> hot = kLayoutHotSymbols,
}) {
  final s0 = byVariant.first;
  final present = [
    for (final h in hot)
      if (s0.containsKey(h)) h,
  ];
  final missing = [
    for (final h in hot)
      if (!s0.containsKey(h)) h,
  ];
  var worstShifted = 0;
  var worstTotal = 0;
  double? worstFraction;
  for (var v = 1; v < byVariant.length; v++) {
    final sv = byVariant[v];
    final want = layoutPadStepBytes * v;
    for (final h in present) {
      final got = sv[h] == null ? null : sv[h]! - s0[h]!;
      if (got == null || (got - want) % layoutScatterBytes != 0) {
        return (
          problem:
              '$h deslocou ${got ?? 'sumiu'} bytes na variante $v (esperado '
              '$want mais um múltiplo de $layoutScatterBytes)',
          shifted: 0,
          total: 0,
          hot: present,
          missing: missing,
          segments: 0,
          together: const [],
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
      if ((a - e.value - want) % layoutScatterBytes == 0) {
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
            '(mais um múltiplo de $layoutScatterBytes) na variante $v (ex.: ${odd.join(', ')})',
        shifted: shifted,
        total: total,
        hot: present,
        missing: missing,
        segments: 0,
        together: const [],
      );
    }
    if (worstFraction == null || fraction > worstFraction) {
      worstFraction = fraction;
      worstShifted = shifted;
      worstTotal = total;
    }
  }
  final segments = _layoutSegments(byVariant);
  final hotGroups = [
    for (final s in segments)
      [
        for (final h in present)
          if (s.contains(h)) h,
      ],
  ].where((g) => g.isNotEmpty).toList();
  final largest = segments.fold(0, (m, s) => max(m, s.length));
  final all = segments.fold(0, (m, s) => m + s.length);
  String? problem;
  if (byVariant.length > 1) {
    if (present.length > 1 && hotGroups.length < 2) {
      problem =
          'a distância entre as funções quentes (${present.join(', ')}) é a '
          'mesma em todas as variantes';
    } else if (largest > layoutMaxSegmentFraction * all) {
      problem =
          '$largest de $all funções ficam no mesmo trecho, sem enchimento que '
          'cresça entre elas';
    }
  }
  return (
    problem: problem,
    shifted: worstShifted,
    total: worstTotal,
    hot: present,
    missing: missing,
    segments: segments.length,
    together: hotGroups.where((g) => g.length > 1).toList(),
  );
}

/// Trechos do código (ver [checkLayoutShifts]): as funções presentes em todas
/// as variantes de [byVariant], fora o enchimento e o cabeçalho, agrupadas
/// pelos deslocamentos desde a variante 0.
List<Set<String>> _layoutSegments(List<Map<String, int>> byVariant) {
  final groups = <String, Set<String>>{};
  for (final e in byVariant.first.entries) {
    if (e.key == '_kDartSnapshotText' || e.key.startsWith('GalleyLayoutPad')) {
      continue;
    }
    if (byVariant.any((s) => !s.containsKey(e.key))) continue;
    final shifts = [for (final s in byVariant) s[e.key]! - e.value].join(',');
    (groups[shifts] ??= {}).add(e.key);
  }
  return groups.values.toList();
}
