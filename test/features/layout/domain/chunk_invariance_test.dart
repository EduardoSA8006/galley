// F-17: as quebras de página não dependem do tamanho do pedaço em que os
// parágrafos são medidos (e, portanto, do orçamento do paginador). Cada
// capítulo gerado é paginado com pedaços de 6000, 1500, 700 e 200
// caracteres e com um pedaço aleatório por unidade, como no paginador; as
// páginas (nó, início, fim, topo e esquerda de cada posição) têm de ser
// idênticas. O gerador cobre os dois mecanismos da revisão final: a borda
// exata de um float (soma de ponto flutuante que muda com o pedaço) e
// `widows` ≥ 3 com o parágrafo medido em pedaços.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0;hyphens:auto}';

const List<String> _en = [
  'information',
  'extraordinary',
  'hyphenation',
  'responsibility',
  'international',
  'the',
  'and',
  'characteristics',
  'understanding',
  'beautiful',
  'development',
  'communication',
  'unbelievable',
  'of',
  'to',
];

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/f.png': ImageSize(100, 300),
  'OEBPS/text/g.png': ImageSize(150, 50),
  'OEBPS/text/i.png': ImageSize(230, 20),
  'OEBPS/text/t.png': ImageSize(30, 45),
};

String _side(math.Random rnd) => rnd.nextBool() ? 'left' : 'right';

String _words(math.Random rnd, int n) {
  final b = <String>[];
  for (var i = 0; i < n; i++) {
    final k = rnd.nextInt(10);
    b.add(
      k < 4
          ? _en[rnd.nextInt(_en.length)]
          : k < 7
          ? 'aaaa'
          : k < 9
          ? 'b' * (6 + rnd.nextInt(14))
          : 'c' * (25 + rnd.nextInt(30)),
    );
    if (rnd.nextInt(40) == 0) b.add('<img src="i.png"/>');
    if (rnd.nextInt(60) == 0) b.add('<img src="t.png"/>');
    if (rnd.nextInt(50) == 0) {
      b.add('<span style="font-size:${10 + rnd.nextInt(30)}px">grande</span>');
    }
    if (rnd.nextInt(90) == 0) b.add('<br/>');
    if (rnd.nextInt(120) == 0) {
      b.add(
        '<img style="float:${_side(rnd)}" '
        'src="${rnd.nextBool() ? 'f' : 'g'}.png"/>',
      );
    }
    if (rnd.nextInt(200) == 0) {
      b.add(
        '<span style="float:${_side(rnd)};width:${60 + rnd.nextInt(200)}px;'
        'height:${50 + rnd.nextInt(900)}px;background-color:blue"></span>',
      );
    }
    if (rnd.nextInt(250) == 0) {
      b.add(
        '<span style="float:left;width:150px">'
        '${List.filled(20 + rnd.nextInt(100), 'dddd').join(' ')}</span>',
      );
    }
  }
  return b.join(' ');
}

String _gen(math.Random rnd, int depth) {
  final b = StringBuffer();
  final count = 3 + rnd.nextInt(8);
  String clear() =>
      const ['none', 'none', 'none', 'left', 'both'][rnd.nextInt(5)];
  for (var k = 0; k < count; k++) {
    switch (rnd.nextInt(9)) {
      case 0 || 1:
        b.write(
          '<div style="float:${_side(rnd)};width:${40 + rnd.nextInt(200)}px;'
          'height:${20 + rnd.nextInt(700)}px;background-color:red"></div>',
        );
      case 2:
        b.write(
          '<img style="float:${_side(rnd)}" '
          'src="${rnd.nextBool() ? 'f' : 'g'}.png"/>',
        );
      case 3 || 4 || 5:
        final al = const ['left', 'justify', 'center', 'right'][rnd.nextInt(4)];
        final lh = rnd.nextInt(3) == 0
            ? 'line-height:${1 + rnd.nextInt(20) / 10};'
            : '';
        final fs = rnd.nextInt(3) == 0
            ? 'font-size:${10 + rnd.nextInt(20)}px;'
            : '';
        final ind = rnd.nextInt(3) == 0
            ? 'text-indent:${rnd.nextInt(60) - 20}px;'
            : '';
        // `widows`/`orphans` de 1 a 6 (o padrão é 2).
        final wo = rnd.nextInt(2) == 0
            ? 'widows:${1 + rnd.nextInt(6)};orphans:${1 + rnd.nextInt(6)};'
            : '';
        final fl = rnd.nextInt(4) == 0
            ? '<img style="float:${_side(rnd)}" '
                  'src="${rnd.nextBool() ? 'f' : 'g'}.png"/>'
            : '';
        final n = 20 + rnd.nextInt(rnd.nextInt(5) == 0 ? 2500 : 400);
        b.write(
          '<p style="clear:${clear()};text-align:$al;$lh$fs$ind$wo">'
          '$fl${_words(rnd, n)}</p>',
        );
      case 6:
        if (depth < 2) {
          b.write(
            '<div style="display:flow-root">${_gen(rnd, depth + 1)}</div>',
          );
        } else {
          b.write('<p>${_words(rnd, 50)}</p>');
        }
      case 7:
        b.write(
          '<div style="float:${_side(rnd)};width:${80 + rnd.nextInt(150)}px">'
          '<p>${_words(rnd, 10 + rnd.nextInt(200))}</p></div>',
        );
      default:
        b.write(
          '<table style="width:${100 + rnd.nextInt(280)}px"><tr><td>'
          '${_words(rnd, 1 + rnd.nextInt(60))}</td></tr></table>',
        );
    }
  }
  return b.toString();
}

/// Célula mais alta que a página com o conteúdo num float ou numa tabela
/// aninhada (#127), com texto ao lado ou não. Gerador à parte: os
/// documentos das sementes de antes não mudam.
String _tallCell(math.Random rnd) {
  final size = 9 + rnd.nextInt(12);
  final text = _words(rnd, 200 + rnd.nextInt(300));
  final inside = rnd.nextBool()
      ? '<div style="float:${rnd.nextBool() ? 'left' : 'right'};'
            'width:${60 + rnd.nextInt(120)}px;margin:${rnd.nextInt(12)}px;'
            'font-size:${size}px;border:1px solid">$text</div>'
      : '<table style="border:1px solid"><tr><td style="font-size:${size}px">'
            '$text</td><td>${_words(rnd, rnd.nextInt(60))}</td></tr></table>';
  return '<table><tr><td>$inside<p>${_words(rnd, rnd.nextInt(90))}</p></td>'
      '<td>aaaa</td></tr></table>';
}

/// Célula mais alta que a página com uma linha só de `inline-block` altos
/// (#133), um ou dois lado a lado, nas duas direções. Gerador à parte, como
/// [_tallCell].
String _tallBlocks(math.Random rnd) {
  String block() =>
      '<div style="display:inline-block;width:${60 + rnd.nextInt(90)}px;'
      'font-size:${9 + rnd.nextInt(12)}px;margin:${rnd.nextInt(12)}px 0;'
      '${rnd.nextBool() ? 'vertical-align:top;' : ''}'
      '${rnd.nextBool() ? 'border:1px solid;' : ''}">'
      '${_words(rnd, 100 + rnd.nextInt(200))}</div>';
  return '<table dir="${rnd.nextBool() ? 'rtl' : 'ltr'}"><tr><td>'
      '<div>${block()}${rnd.nextBool() ? ' ${block()}' : ''}</div>'
      '<p>${_words(rnd, rnd.nextInt(90))}</p></td><td>aaaa</td></tr></table>';
}

/// Tabela com `%` em células e colunas, com outra dentro ou não. Gerador à
/// parte, como [_tallCell]. A tabela em float fica de fora: mais alta
/// que a página, é recortada no meio de uma linha, com `%` ou sem.
String _percentTable(math.Random rnd, {int depth = 0}) {
  String width() {
    final w = const [
      '',
      '5%',
      '20%',
      '33.3%',
      '50%',
      '80%',
      '120%',
      '90px',
      '300px',
    ][rnd.nextInt(9)];
    return w.isEmpty ? '' : 'width:$w;';
  }

  final cols = 2 + rnd.nextInt(3);
  final b = StringBuffer(
    '<table style="${rnd.nextBool() ? 'width:100%;' : ''}'
    '${rnd.nextInt(3) == 0 ? 'direction:rtl;' : ''}'
    '${rnd.nextBool() ? 'border-collapse:collapse;' : ''}">',
  );
  if (rnd.nextBool()) b.write('<col style="${width()}"/>');
  for (var r = 1 + rnd.nextInt(6); r > 0; r--) {
    b.write('<tr>');
    for (var c = 0; c < cols; c++) {
      final span = rnd.nextInt(6) == 0 ? ' colspan="2"' : '';
      final inside = depth == 0 && rnd.nextInt(8) == 0
          ? _percentTable(rnd, depth: 1)
          : _words(rnd, rnd.nextInt(rnd.nextInt(5) == 0 ? 90 : 8));
      b.write(
        '<td$span style="${width()}padding:0 ${rnd.nextInt(9)}px;'
        'border:1px solid">$inside</td>',
      );
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return '$b';
}

/// Posições de cada página: nó, início, fim, topo e esquerda.
typedef _Pages = List<List<(int, int, int, double, double)>>;

/// Folga das coordenadas: topos somados de modos diferentes (pedaço
/// grande ou pequeno) diferem em ~1e-13; uma quebra diferente muda o
/// topo em uma linha inteira.
const double _tolerance = 0.05;

_Pages _sig(List<PageContent> pages) => [
  for (final p in pages)
    [
      for (final s in p.positions)
        (s.node, s.start, s.end, s.rect.top, s.rect.left),
    ],
];

/// A primeira diferença entre [a] e [b] (nó, início e fim exatos; topo e
/// esquerda com a folga [_tolerance]), ou `null`.
String? _diff(_Pages a, _Pages b) {
  if (a.length != b.length) return 'páginas: ${a.length} vs ${b.length}';
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.length != y.length) {
      return 'página $i: ${x.length} vs ${y.length} posições';
    }
    for (var j = 0; j < x.length; j++) {
      final (n, s, e, t, l) = x[j];
      final (n2, s2, e2, t2, l2) = y[j];
      if (n != n2 ||
          s != s2 ||
          e != e2 ||
          (t - t2).abs() > _tolerance ||
          (l - l2).abs() > _tolerance) {
        return 'página $i, posição $j: $n:$s-$e@$t,$l vs $n2:$s2-$e2@$t2,$l2';
      }
    }
  }
  return null;
}

/// Pagina [src] com o pedaço de [chunk] (consultado antes de cada
/// unidade, como o paginador recalibra entre passos).
_Pages _run(String src, int Function() chunk) {
  final c = chapter(src, css: _css);
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: _sizes,
      viewportWidth: 448,
      viewportHeight: 624,
      sink: CollectingDiagnosticSink(),
      chunkChars: chunk(),
      hyphenation: HyphenationContext(HyphenationCatalog.forLanguage),
      bookLanguage: 'en',
    ),
    spineIndex: 0,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    if (guard > 1000000) throw StateError('o fluxo não termina');
    flow.chunkChars = chunk();
    final s = flow.unit();
    if (s is FlowPage) pages.add(s.page);
    if (s is FlowEnd) break;
  }
  return _sig(pages);
}

/// Sementes de [from] a [to] (exclusivo): páginas idênticas às do pedaço
/// de 6000 com cada tamanho de pedaço.
void _expectInvariant(int from, int to) {
  final bad = <String>[];
  for (var seed = from; seed < to; seed++) {
    final src =
        '${_gen(math.Random(seed), 0)}'
        '${_tallCell(math.Random(seed * 31 + 5))}'
        '${_percentTable(math.Random(seed * 37 + 3))}'
        '${_tallBlocks(math.Random(seed * 41 + 7))}<p>fim</p>';
    final ref = _run(src, () => 6000);
    final rnd = math.Random(seed * 7 + 1);
    final variants = <String, int Function()>{
      '200': () => 200,
      '700': () => 700,
      '1500': () => 1500,
      'aleatório': () => 200 + rnd.nextInt(5800),
    };
    for (final MapEntry(key: name, value: chunk) in variants.entries) {
      final diff = _diff(ref, _run(src, chunk));
      if (diff != null) bad.add('semente $seed, $name: $diff');
    }
  }
  expect(bad, isEmpty, reason: bad.take(5).join('\n'));
}

void main() {
  test('borda exata de float (caso mínimo da revisão, hifenizado)', () {
    // Com pedaços pequenos, o topo de uma linha somava 1194.4 ou
    // 1194.3999999999999 e a faixa ao lado do float dava 83 px ou 0.
    const src =
        '<div style="float:right;width:177px;height:407px;'
        'background-color:red"></div><p style="text-align:right">'
        '<img style="float:left" src="g.png"/><img src="i.png"/>'
        'cccccccccccccccccccccccccccccccccccccccccccccc<img src="t.png"/>'
        'bbbbbbbbbbbbbbbbb<span style="float:left;width:167px;height:777px;'
        'background-color:blue"></span>bbbbbbbbbbbbb<span style="float:left;'
        'width:150px">dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd dddd</span> bbbbbbbbbbbbbbbbb<span style="float:left;'
        'width:150px">dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd dddd '
        'dddd dddd</span>bbbbbbbbbbbbbbbb bbbbbbbbbbbbbbb'
        'informationbbbbbbbbbbbbbbbbbbbbtheinternationalbbbbbbbbbbbbbbbb'
        'cccccccccccccccccccccccccccccccc<span style="font-size:18px">grande'
        '</span>ccccccccccccccccccccccccccccccccccccccccccccinternational'
        'bbbbbbbbbbbbbbbbbb<img src="i.png"/><br/><br/>'
        '<img style="float:left" src="f.png"/>ccccccccccccccccccccccccccccc'
        'cofaaaa<img style="float:right" src="f.png"/>aaaaaaaadevelopment'
        'bbbbbbbaaaa<img src="t.png"/>aaaa <span style="font-size:17px">'
        'grande</span> to <img src="t.png"/> aaaa the<img src="i.png"/>'
        '<img style="float:right" src="g.png"/><img src="t.png"/>'
        '<span style="float:left;width:150px"></span><img src="i.png"/>'
        '<img src="i.png"/><img style="float:right" src="f.png"/>'
        '<img src="i.png"/></p>';
    final ref = _run(src, () => 6000);
    for (final chunk in const [100, 150, 200, 700]) {
      expect(
        _diff(ref, _run(src, () => chunk)),
        isNull,
        reason: 'pedaço $chunk',
      );
    }
  });

  test('widows: 3 com o parágrafo medido em pedaços', () {
    for (var lines = 25; lines < 40; lines++) {
      final src = '<p style="widows:3;orphans:1">${wordsForLines(lines)}</p>';
      final ref = _run(src, () => 6000);
      for (var chunk = 200; chunk < 2000; chunk += 23) {
        expect(
          _diff(ref, _run(src, () => chunk)),
          isNull,
          reason: '$lines linhas, pedaço $chunk',
        );
      }
    }
  });

  test('widows grande (maior que as linhas de um pedaço)', () {
    for (final widows in const [5, 12, 40]) {
      final src =
          '<p style="widows:$widows;orphans:1">${wordsForLines(70)}</p>';
      final ref = _run(src, () => 6000);
      for (final chunk in const [60, 200, 500, 1300]) {
        expect(
          _diff(ref, _run(src, () => chunk)),
          isNull,
          reason: 'widows $widows, pedaço $chunk',
        );
      }
    }
  });

  test('capítulos gerados: páginas idênticas entre tamanhos de pedaço', () {
    _expectInvariant(0, 40);
  });

  test(
    'capítulos gerados, mais sementes (pesado)',
    () {
      _expectInvariant(1000, 1300);
    },
    tags: 'heavy',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
