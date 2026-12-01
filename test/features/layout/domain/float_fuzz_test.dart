// Fuzz de floats (adotado da revisão da Task 9, rodada 2): documentos
// aleatórios com floats altos (maiores que a página) dentro e fora de
// BFC e de parágrafos, `clear` em tudo, BFC aninhados, imagens e tabelas,
// palavras longas e átomos em linha, paginados em 576 px.
//
// Invariantes, todas sem exceção: termina; a soma das fatias visíveis de
// cada float é a altura dele (até o teto de 64 páginas); imagem em float
// nunca é cortada; nenhuma linha nem imagem sobre um float; nenhum float
// sobre outro; nenhum texto duplicado; linhas dentro da página; nenhuma
// palavra partida numa linha ao lado de float.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';
const double _h = 576;
const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100), // bloco
  'OEBPS/text/f.png': ImageSize(100, 300), // float
  'OEBPS/text/g.png': ImageSize(150, 50), // float
  'OEBPS/text/i.png': ImageSize(230, 20), // átomo em linha
};

final class _Run {
  _Run(this.pages, this.tree, this.conservation, this.colors);

  final List<PageContent> pages;
  final DocumentTree tree;

  /// Paleta do capítulo (os itens não têm cor).
  final ChapterColors colors;

  /// Conservação de elementos (Task 21).
  final ConservationReport conservation;

  List<T> items<T extends PaintItem>(int page) =>
      pages[page].items.whereType<T>().toList();
}

_Run _layout(String body, double width) {
  final c = chapter(body, css: _css);
  final sink = CollectingDiagnosticSink();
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
    ),
    spineIndex: 0,
    contentWidth: width,
    fragmentainerHeight: _h,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    if (guard > 5000) throw StateError('o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return _Run(
    pages,
    c.document.tree,
    conservationOf(c, pages, sink.diagnostics),
    ChapterColors.of(c.styled, tree: c.document.tree),
  );
}

bool _overlap(LayoutRect a, LayoutRect b) =>
    math.min(a.left + a.width, b.left + b.width) - math.max(a.left, b.left) >
        0.01 &&
    math.min(a.top + a.height, b.top + b.height) - math.max(a.top, b.top) >
        0.01;

LayoutRect _visible(LayoutRect f) => LayoutRect(
  f.left,
  math.max(0.0, f.top),
  f.width,
  math.max(0.0, math.min(_h, f.top + f.height) - math.max(0.0, f.top)),
);

bool _isFloatImage(LayoutRect r) =>
    (r.width == 100 && r.height == 300) || (r.width == 150 && r.height == 50);

bool _letter(int c) => c >= 0x61 && c <= 0x7a;

String _words(math.Random rnd, int n) {
  final b = <String>[];
  for (var i = 0; i < n; i++) {
    final k = rnd.nextInt(10);
    b.add(
      k < 7
          ? 'aaaa'
          : (k < 9
                ? 'b' * (6 + rnd.nextInt(14))
                : 'c' * (25 + rnd.nextInt(30))),
    );
    if (rnd.nextInt(40) == 0) b.add('<img src="i.png"/>');
  }
  return b.join(' ');
}

String _generate(math.Random rnd, int depth, List<int> id) {
  final b = StringBuffer();
  final count = 2 + rnd.nextInt(6);
  String clear() => ['none', 'none', 'left', 'right', 'both'][rnd.nextInt(5)];
  String side() => rnd.nextBool() ? 'left' : 'right';
  for (var k = 0; k < count; k++) {
    switch (rnd.nextInt(8)) {
      case 0 || 1:
        final n = ++id[0];
        final h = 20 + rnd.nextInt(1400);
        b.write(
          '<div style="float:${side()};clear:${clear()};'
          'width:${40 + rnd.nextInt(260)}px;background-color:rgb(0,0,$n);'
          'height:${h}px;margin-top:${rnd.nextInt(30)}px"></div>',
        );
      case 2 || 3:
        final img = rnd.nextInt(3) == 0
            ? '<img style="float:${side()}" '
                  'src="${rnd.nextBool() ? 'f' : 'g'}.png"/>'
            : '';
        b.write(
          '<p style="clear:${clear()};margin-top:${rnd.nextInt(20)}px">'
          '$img${_words(rnd, 3 + rnd.nextInt(70))}</p>',
        );
      case 4:
        if (depth < 2) {
          final kind = rnd.nextBool() ? 'overflow:hidden' : 'display:flow-root';
          b.write(
            '<div style="$kind;clear:${clear()}">'
            '${_generate(rnd, depth + 1, id)}</div>',
          );
        } else {
          b.write('<p>${_words(rnd, 10)}</p>');
        }
      case 5:
        b.write(
          '<img style="display:block;clear:${clear()};'
          'width:${60 + rnd.nextInt(300)}px" src="a.png"/>',
        );
      case 6:
        b.write(
          '<table style="clear:${clear()};width:${100 + rnd.nextInt(280)}px">'
          '<tr><td>${_words(rnd, 1 + rnd.nextInt(6))}</td></tr></table>',
        );
      default:
        b.write(
          '<div style="clear:${clear()}">'
          '<p>${_words(rnd, 5 + rnd.nextInt(30))}</p></div>',
        );
    }
  }
  return b.toString();
}

/// Problemas de [src] em [width] (vazio = todas as invariantes valem).
List<String> _check(String src, double width) {
  final problems = <String>[];
  final heights = <int, double>{};
  for (final m in RegExp(r'rgb\(0,0,(\d+)\);height:(\d+)px').allMatches(src)) {
    heights[0xFF000000 | int.parse(m.group(1)!)] = double.parse(m.group(2)!);
  }
  final floatImages = RegExp(r'float:(left|right)[^"]*" src="[fg]\.png"')
      .allMatches(src)
      .length;
  final _Run r;
  try {
    r = _layout(src, width);
  } on Object catch (e) {
    return ['exceção $e'];
  }
  final visible = <int, double>{};
  var floatImageCount = 0;
  final seen = <int, List<(int, int)>>{};
  for (var i = 0; i < r.pages.length; i++) {
    final floats = <LayoutRect>[];
    for (final b in r.items<BoxDecorationItem>(i)) {
      final bg = b.hasBackground ? r.colors.background(b.styleRef) : null;
      if (bg == null || !heights.containsKey(bg)) continue;
      final v = _visible(b.rect);
      visible[bg] = (visible[bg] ?? 0) + v.height;
      if (v.height > 0) floats.add(v);
    }
    final content = <LayoutRect>[];
    for (final im in r.items<ImageItem>(i)) {
      if (_isFloatImage(im.rect)) {
        floatImageCount++;
        floats.add(im.rect);
        if (im.rect.top < -0.01 || im.rect.top + im.rect.height > _h + 0.01) {
          problems.add('p$i imagem em float cortada ${im.rect}');
        }
      } else {
        content.add(im.rect);
      }
    }
    final lines = r.pages[i].positions.where((p) => p.end > p.start).toList();
    for (final l in lines) {
      content.add(l.rect);
      if (l.rect.top < -0.01 || l.rect.top + l.rect.height > _h + 0.01) {
        problems.add('p$i linha fora da página $l');
      }
      final spans = seen.putIfAbsent(l.node, () => []);
      for (final (s, e) in spans) {
        if (l.start < e && s < l.end) {
          problems.add('texto duplicado nó ${l.node} $s..$e e $l');
        }
      }
      spans.add((l.start, l.end));
    }
    for (final l in lines) {
      final beside = floats.any(
        (f) =>
            f.top < l.rect.top + l.rect.height - 0.01 &&
            l.rect.top < f.top + f.height - 0.01,
      );
      // Só trechos de nós de texto (um átomo em linha não tem palavra).
      if (!beside || r.tree.kindOf(l.node) != NodeKind.text) continue;
      final text = r.tree.textOf(l.node);
      if (l.end < text.length &&
          l.end > 0 &&
          _letter(text.codeUnitAt(l.end - 1)) &&
          _letter(text.codeUnitAt(l.end))) {
        problems.add('p$i palavra partida ao lado de float $l');
      }
    }
    for (final f in floats) {
      for (final c in content) {
        if (_overlap(f, c)) problems.add('p$i $c sobre o float $f');
      }
    }
    for (var a = 0; a < floats.length; a++) {
      for (var b = a + 1; b < floats.length; b++) {
        if (_overlap(floats[a], floats[b])) {
          problems.add('p$i float sobre float ${floats[a]} ${floats[b]}');
        }
      }
    }
  }
  for (final e in heights.entries) {
    final want = math.min(e.value, 64 * _h);
    if (((visible[e.key] ?? 0) - want).abs() > 1e-3) {
      problems.add('fatias ${e.key & 0xFF}: ${visible[e.key]} != $want');
    }
  }
  if (floatImageCount != floatImages) {
    problems.add('imagens em float: $floatImageCount != $floatImages');
  }
  problems.addAll(
    r.conservation.violations.take(3).map((v) => 'conservação: $v'),
  );
  return problems;
}

void main() {
  for (final seed in const [1, 2, 3]) {
    test('fuzz de floats, semente $seed: zero problemas', () {
      final rnd = math.Random(seed);
      final failures = <String>[];
      for (var round = 0; round < 400; round++) {
        final src = _generate(rnd, 0, [0]);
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
