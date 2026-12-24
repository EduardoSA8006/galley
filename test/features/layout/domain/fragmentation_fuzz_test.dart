// Fuzz de fragmentação (Task 11): documentos aleatórios com parágrafos de
// tamanhos variados, `orphans`/`widows`, títulos, `break-before/after/
// inside` (inclusive `avoid` maior que a página), imagens de bloco e em
// linha (algumas maiores que a página), blocos decorados, tabelas com
// muitas linhas (legenda, bordas colapsadas, linha alta) e floats
// pequenos, paginados em 576 px.
//
// Invariantes, todas sem exceção: termina; cada caractere visível de cada
// nó de texto aparece uma vez só (sem buraco nem repetição); nenhuma linha
// nem imagem passa da página (salvo com `layout.oversizedContent`);
// nenhuma página vazia; nenhuma linha sobre uma imagem em float.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';
const double _h = 576;
const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100), // bloco
  'OEBPS/text/t.png': ImageSize(800, 1600), // página inteira
  'OEBPS/text/g.png': ImageSize(150, 50), // float
  'OEBPS/text/i.png': ImageSize(30, 20), // átomo em linha
};

String _words(math.Random rnd, int n, {bool atoms = true}) {
  final b = <String>[];
  for (var i = 0; i < n; i++) {
    final k = rnd.nextInt(10);
    b.add(k < 8 ? 'aaaa' : 'b' * (6 + rnd.nextInt(14)));
    if (atoms && rnd.nextInt(60) == 0) b.add('<img src="i.png"/>');
  }
  return b.join(' ');
}

String _para(math.Random rnd, {String extra = ''}) {
  final style = StringBuffer(extra);
  if (rnd.nextInt(4) == 0) {
    style.write('orphans:${1 + rnd.nextInt(3)};widows:${1 + rnd.nextInt(3)};');
  }
  if (rnd.nextInt(3) == 0) style.write('margin:${rnd.nextInt(30)}px 0;');
  final float = rnd.nextInt(12) == 0
      ? '<img style="float:${rnd.nextBool() ? 'left' : 'right'}" '
            'src="g.png"/>'
      : '';
  final n = switch (rnd.nextInt(6)) {
    0 => 1 + rnd.nextInt(3),
    1 => 60 + rnd.nextInt(300),
    _ => 3 + rnd.nextInt(60),
  };
  return '<p style="$style">$float${_words(rnd, n)}</p>';
}

String _table(math.Random rnd) {
  final rows = 1 + rnd.nextInt(30);
  final cols = 1 + rnd.nextInt(3);
  final style = StringBuffer();
  if (rnd.nextBool()) style.write('border-collapse:collapse;');
  if (rnd.nextBool()) style.write('border:${1 + rnd.nextInt(3)}px solid;');
  final b = StringBuffer('<table style="$style">');
  if (rnd.nextInt(3) == 0) b.write('<caption>${_words(rnd, 3)}</caption>');
  for (var r = 0; r < rows; r++) {
    final tall = rnd.nextInt(25) == 0
        ? ' style="height:${300 + rnd.nextInt(900)}px"'
        : '';
    b.write('<tr$tall>');
    for (var c = 0; c < cols; c++) {
      final n = rnd.nextInt(8) == 0 ? 20 + rnd.nextInt(120) : rnd.nextInt(6);
      b.write(
        '<td style="border:1px solid">'
        '${n == 0 ? '' : _words(rnd, n, atoms: false)}</td>',
      );
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return b.toString();
}

String _generate(math.Random rnd, int depth) {
  final b = StringBuffer();
  final count = 3 + rnd.nextInt(10);
  for (var k = 0; k < count; k++) {
    switch (rnd.nextInt(14)) {
      case 0:
        b.write(
          '<h2 style="margin:${rnd.nextInt(20)}px 0;font-size:16px">'
          '${_words(rnd, 1 + rnd.nextInt(12), atoms: false)}</h2>',
        );
      case 1:
        b.write(
          _para(
            rnd,
            extra: [
              'break-before:page;',
              'page-break-after:always;',
              'break-after:avoid;',
              'break-before:avoid;',
              'break-before:right;',
            ][rnd.nextInt(5)],
          ),
        );
      case 2:
        b.write('<div style="break-inside:avoid">');
        for (var i = 0, n = 1 + rnd.nextInt(3); i < n; i++) {
          b.write(_para(rnd));
        }
        b.write('</div>');
      case 3:
        b.write(
          '<img style="display:block;width:${60 + rnd.nextInt(300)}px" '
          'src="a.png"/>',
        );
      case 4:
        b.write(
          rnd.nextBool()
              ? '<img style="display:block" src="t.png"/>'
              : '<p style="margin:${rnd.nextInt(20)}px 0">'
                    '<img src="t.png"/></p>',
        );
      case 5:
        b.write(_table(rnd));
      case 6:
        if (depth < 2) {
          b.write(
            '<div style="border:${rnd.nextInt(4)}px solid;'
            'padding:${rnd.nextInt(10)}px;background-color:#eee">'
            '${_generate(rnd, depth + 1)}</div>',
          );
        } else {
          b.write(_para(rnd));
        }
      case 7:
        b.write('<div style="page-break-before:always"></div>');
      default:
        b.write(_para(rnd));
    }
  }
  return b.toString();
}

/// Célula mais alta que a página com o conteúdo num float ou numa tabela
/// aninhada (#127), com texto ao lado ou não. Gerador à parte: os
/// documentos das sementes de antes não mudam.
String _tallCell(math.Random rnd) {
  final size = 9 + rnd.nextInt(12);
  final text = _words(rnd, 200 + rnd.nextInt(300), atoms: false);
  final inside = rnd.nextBool()
      ? '<div style="float:${rnd.nextBool() ? 'left' : 'right'};'
            'width:${60 + rnd.nextInt(120)}px;margin:${rnd.nextInt(12)}px;'
            'font-size:${size}px;border:1px solid">$text</div>'
      : '<table style="border:1px solid"><tr><td style="font-size:${size}px">'
            '$text</td><td>${_words(rnd, rnd.nextInt(60), atoms: false)}</td></tr></table>';
  return '<table><tr><td>$inside<p>${_words(rnd, rnd.nextInt(90), atoms: false)}</p></td>'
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
      '${_words(rnd, 100 + rnd.nextInt(200), atoms: false)}</div>';
  return '<table dir="${rnd.nextBool() ? 'rtl' : 'ltr'}"><tr><td>'
      '<div>${block()}${rnd.nextBool() ? ' ${block()}' : ''}</div>'
      '<p>${_words(rnd, rnd.nextInt(90), atoms: false)}</p></td><td>aaaa</td></tr></table>';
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
          : _words(
              rnd,
              rnd.nextInt(rnd.nextInt(5) == 0 ? 90 : 8),
              atoms: false,
            );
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

bool _space(int c) => c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D;

bool _overlap(LayoutRect a, LayoutRect b) =>
    math.min(a.right, b.right) - math.max(a.left, b.left) > 0.01 &&
    math.min(a.bottom, b.bottom) - math.max(a.top, b.top) > 0.01;

/// Problemas de [src] em [width] (vazio = todas as invariantes valem).
List<String> _check(String src, double width) {
  final problems = <String>[];
  final c = chapter(src, css: _css);
  final sink = CollectingDiagnosticSink();
  final pages = <PageContent>[];
  try {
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
        sink: sink,
        chunkChars: 1500,
      ),
      spineIndex: 0,
      contentWidth: width,
      fragmentainerHeight: _h,
    );
    for (var guard = 0; ; guard++) {
      if (guard > 20000) return ['o fluxo não termina'];
      final step = flow.step();
      if (step is FlowPage) pages.add(step.page);
      if (step is FlowEnd) break;
    }
  } on Object catch (e, st) {
    return ['exceção $e $st'];
  }
  final oversized = sink.diagnostics.any(
    (d) => d.code == DiagnosticCodes.layoutOversizedContent,
  );
  final tree = c.document.tree;
  final seen = <int, List<(int, int)>>{};
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    if (page.items.isEmpty && page.positions.isEmpty) {
      problems.add('p$i página vazia');
    }
    final floats = <LayoutRect>[];
    for (final im in page.items.whereType<ImageItem>()) {
      final r = im.rect;
      if (r.width == 150 && r.height == 50) floats.add(r);
      if (!oversized && (r.top < -0.01 || r.bottom > _h + 0.01)) {
        problems.add('p$i imagem cortada $r');
      }
    }
    for (final l in page.positions) {
      if (l.end <= l.start) continue;
      if (!oversized && (l.rect.top < -0.01 || l.rect.bottom > _h + 0.01)) {
        problems.add('p$i linha fora da página $l');
      }
      for (final f in floats) {
        if (_overlap(f, l.rect)) problems.add('p$i $l sobre o float $f');
      }
      if (tree.kindOf(l.node) != NodeKind.text) continue;
      final spans = seen.putIfAbsent(l.node, () => []);
      for (final (s, e) in spans) {
        if (l.start < e && s < l.end) {
          problems.add('p$i texto repetido nó ${l.node} $s..$e e $l');
        }
      }
      spans.add((l.start, l.end));
    }
  }
  // Sem buraco: todo caractere visível de cada nó de texto do corpo está
  // em alguma linha.
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    final text = tree.textOf(n);
    var parent = tree.parentOf(n);
    var inBody = false;
    while (parent >= 0) {
      if (tree.kindOf(parent) == NodeKind.element &&
          tree.localNameOf(parent) == 'body') {
        inBody = true;
        break;
      }
      parent = tree.parentOf(parent);
    }
    if (!inBody) continue;
    final spans = [...?seen[n]]..sort((a, b) => a.$1.compareTo(b.$1));
    var at = 0;
    for (final (s, e) in spans) {
      for (var k = at; k < s && k < text.length; k++) {
        if (!_space(text.codeUnitAt(k))) {
          problems.add('buraco no nó $n em $k ($at..$s)');
          break;
        }
      }
      if (e > at) at = e;
    }
    for (var k = at; k < text.length; k++) {
      if (!_space(text.codeUnitAt(k))) {
        problems.add('fim do nó $n faltando a partir de $k');
        break;
      }
    }
  }
  // Conservação de elementos (Task 21): nada visível some.
  final kept = conservationOf(c, pages, sink.diagnostics);
  problems.addAll(kept.violations.take(3).map((v) => 'conservação: $v'));
  return problems;
}

void main() {
  for (final seed in const [1, 2, 3]) {
    test('fuzz de fragmentação, semente $seed: zero problemas', () {
      final rnd = math.Random(seed);
      final failures = <String>[];
      for (var round = 0; round < 120; round++) {
        final src =
            '${_generate(rnd, 0)}'
            '${_tallCell(math.Random(seed * 1000 + round))}'
            '${_percentTable(math.Random(seed * 2000 + round))}'
            '${_tallBlocks(math.Random(seed * 3000 + round))}<p>fim</p>';
        final width = rnd.nextInt(4) == 0 ? 340.0 : 400.0;
        final problems = _check(src, width);
        if (problems.isNotEmpty) {
          failures.add('[$round, $width] ${problems.first} :: $src');
        }
      }
      expect(failures, isEmpty, reason: failures.take(3).join('\n'));
    });
  }
}
