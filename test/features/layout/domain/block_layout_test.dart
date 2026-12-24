import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/counting_measurer.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/time_guard.dart';

const String _css = 'body{margin:0} p{margin:0}';

/// Resultado de um layout completo: as páginas e os diagnósticos.
final class _Run {
  _Run(this.pages, this.sink, this.chapter);

  final List<PageContent> pages;
  final CollectingDiagnosticSink sink;
  final TestChapter chapter;

  PageContent get page {
    expect(pages, hasLength(1));
    return pages.single;
  }

  List<T> items<T extends PaintItem>([int page = 0]) =>
      pages[page].items.whereType<T>().toList();

  int count(String code) =>
      sink.diagnostics.where((d) => d.code == code).length;
}

_Run _layout(
  String body, {
  String css = _css,
  Map<String, ImageSize?> sizes = const {},
  double width = kTestContentWidth,
  double height = double.infinity,
  TextMeasurer? measurer,
  FakeClock? clock,
  int? budget,
  int chunkChars = 6000,
  bool hyphenate = false,
  void Function(FlowStep step)? onStep,
}) {
  final c = chapter(body, css: css);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: measurer ?? FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: sizes,
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      clock: clock,
      chunkChars: chunkChars,
      bookLanguage: hyphenate ? 'en' : null,
      hyphenation: hyphenate
          ? HyphenationContext(HyphenationCatalog.forLanguage)
          : null,
    ),
    spineIndex: 3,
    contentWidth: width,
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step(budgetMicros: budget);
    onStep?.call(step);
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  expect(flow.done, isTrue);
  return _Run(pages, sink, c);
}

/// Topo (em coordenadas da página) da primeira linha do [i]-ésimo item de
/// texto.
double _lineTop(PageContent page, int i) {
  final item = page.items.whereType<TextLinesItem>().elementAt(i);
  return item.dy + page.paragraphs[item.paragraph].lineAt(item.firstLine).top;
}

/// A geometria da página, um item por entrada: texto (`T` borda esquerda,
/// topo da primeira linha, linhas), imagem (`I`) e fundo/borda (`B`) com
/// esquerda, topo, largura e altura; no fim, os `layout.contentLimited`.
List<String> _geometry(_Run r) {
  String n(double v) => v.toStringAsFixed(1).replaceFirst('.0', '');
  String rect(LayoutRect q) =>
      '${n(q.left)} ${n(q.top)} ${n(q.width)} ${n(q.height)}';
  var t = 0;
  return [
    for (final item in r.page.items)
      if (item is TextLinesItem)
        'T ${n(item.dx)} ${n(_lineTop(r.page, t++))} ${item.lineCount}'
      else if (item is ImageItem)
        'I ${rect(item.rect)}'
      else if (item is BoxDecorationItem)
        'B ${rect(item.rect)}',
    'limitados ${r.count(DiagnosticCodes.layoutContentLimited)}',
  ];
}

/// Borda esquerda do [i]-ésimo item de texto da página.
double _textLeft(PageContent page, int i) =>
    page.items.whereType<TextLinesItem>().elementAt(i).dx;

/// Parágrafo com uma imagem mais larga que a coluna.
const String _wide = '<p><img src="a.png"/></p>';

/// Conta os parágrafos medidos.
final class _CountingMeasurer implements TextMeasurer {
  final FakeTextMeasurer _inner = FakeTextMeasurer();
  int layouts = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    layouts++;
    return _inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _inner.relayout(previous, width);
}

/// Leituras de filhos das caixas ([_counted]).
final class _Reads {
  int count = 0;
}

/// Lista de filhos que conta cada leitura em [reads].
final class _CountedList extends ListBase<LayoutBox> {
  _CountedList(this._inner, this.reads);

  final List<LayoutBox> _inner;
  final _Reads reads;

  @override
  int get length => _inner.length;

  @override
  set length(int value) => throw UnsupportedError('fixa');

  @override
  LayoutBox operator [](int index) {
    reads.count++;
    return _inner[index];
  }

  @override
  void operator []=(int index, LayoutBox value) =>
      throw UnsupportedError('fixa');
}

/// A árvore de blocos [root] com as listas de filhos contadas (iterativo).
LayoutBox _counted(LayoutBox root, _Reads reads) {
  final order = <BlockBox>[];
  final stack = <LayoutBox>[root];
  while (stack.isNotEmpty) {
    final b = stack.removeLast();
    if (b is! BlockBox) continue;
    order.add(b);
    stack.addAll(b.children);
  }
  final copies = Map<LayoutBox, LayoutBox>.identity();
  for (final b in order.reversed) {
    copies[b] = BlockBox(
      node: b.node,
      style: b.style,
      kind: b.kind,
      children: _CountedList([
        for (final c in b.children) copies[c] ?? c,
      ], reads),
      markerText: b.markerText,
    );
  }
  return copies[root] ?? root;
}

void main() {
  // A imagem encolhe até a coluna: a largura natural dela não é uma largura
  // mínima que o bloco tenha de abrir (as margens ficam).
  group('imagem mais larga que a coluna não tira as margens do bloco', () {
    const sizes = {'OEBPS/text/a.png': ImageSize(1200, 600)};
    for (final (name, css) in [
      ('sem max-width', ''),
      ('max-width:100%', 'img{max-width:100%}'),
    ]) {
      for (final (image, body) in [
        ('em linha', '<p>antes</p><p><img src="a.png"/></p><p>depois</p>'),
        (
          'bloco',
          '<p>antes</p><img style="display:block" src="a.png"/><p>depois</p>',
        ),
      ]) {
        test('$name, $image: margem do body', () {
          final r = _layout(
            body,
            css: 'body{margin:0 10%} p{margin:0} $css',
            sizes: sizes,
          );
          expect(_textLeft(r.page, 0), closeTo(40, 1e-6));
          expect(_textLeft(r.page, 1), closeTo(40, 1e-6));
          final image = r.items<ImageItem>().single.rect;
          expect(image.left, closeTo(40, 1e-6));
          expect(image.width, closeTo(320, 1e-6));
          expect(image.height, closeTo(160, 1e-6));
          expect(r.count(DiagnosticCodes.layoutContentLimited), 0);
        });
        test('$name, $image: margem do blockquote', () {
          final r = _layout(
            '<blockquote>$body</blockquote>',
            css: 'body{margin:0} p{margin:0} blockquote{margin:0 40px} $css',
            sizes: sizes,
          );
          expect(_textLeft(r.page, 0), closeTo(40, 1e-6));
          expect(r.items<ImageItem>().single.rect.width, closeTo(320, 1e-6));
        });
      }
    }

    // A palavra larga quebra na coluna dela (#109): a margem fica.
    test('palavra mais larga que a coluna não tira a margem', () {
      final r = _layout(
        '<p>${'a' * 60}</p>',
        css: 'body{margin:0 10%} p{margin:0}',
      );
      expect(_geometry(r), ['T 40 0 2', 'limitados 0']);
    });

    // Vizinhos: a geometria anotada em f86999fb, antes do conserto.
    const all = {
      ...sizes,
      'OEBPS/text/i.png': ImageSize(32, 32),
      'OEBPS/text/m.png': ImageSize(200, 100),
      'OEBPS/text/o.png': ImageSize(300, 150),
      'OEBPS/text/q.png': ImageSize(360, 180),
    };
    _Run run(String body, String css) =>
        _layout(body, css: 'body{margin:0} p{margin:0} $css', sizes: all);
    for (final (name, css, body, geometry) in [
      (
        'float com imagem larga',
        '.f{float:left;background:#eee}',
        '<div class="f"><img src="a.png"/></div><p>depois</p>',
        [
          'B 0 0 400 204.8',
          'T 0 0 1',
          'I 0 0 400 200',
          'T 0 204.8 1',
          'limitados 0',
        ],
      ),
      (
        'float com width e imagem larga',
        '.f{float:left;background:#eee;width:150px}',
        '<div class="f"><img src="a.png"/></div><p>depois</p>',
        [
          'B 0 0 150 79.8',
          'T 0 0 1',
          'I 0 0 150 75',
          'T 150 0 1',
          'limitados 0',
        ],
      ),
      (
        'inline-block com imagem larga',
        '.f{display:inline-block;background:#eee}',
        '<p>a <span class="f"><img src="a.png"/></span> b</p>',
        [
          'T 0 0 3',
          'B 0 19.2 400 204.8',
          'T 0 19.2 1',
          'I 0 19.2 400 200',
          'limitados 0',
        ],
      ),
      (
        'imagem menor que a coluna, com margem, borda e padding',
        'body{margin:0 10%} img{margin:0 5px;border:2px solid;padding:3px}',
        '<p>a <img src="m.png"/></p><p>depois</p>',
        [
          'T 40 0 1',
          'B 61 0 210 110',
          'I 66 5 200 100',
          'T 40 114.8 1',
          'limitados 0',
        ],
      ),
      (
        'margens aninhadas e percentuais, imagem que cabe',
        'body{margin:0 5%} blockquote{margin:0 5%} div{margin:0 10px}',
        '<blockquote><div><p><img src="i.png"/></p></div></blockquote>',
        ['T 48 0 1', 'I 48 0 32 32', 'limitados 0'],
      ),
      (
        'margem negativa e imagem que cabe',
        'body{margin:0 10%} img{display:block;margin:0 -20px}',
        '<p>a</p><img src="m.png"/>',
        ['T 40 0 1', 'I 20 19.2 200 100', 'limitados 0'],
      ),
      (
        'direita para a esquerda, imagem que cabe',
        'body{margin:0 10%;direction:rtl}',
        '<p><img src="i.png"/></p><p>depois</p>',
        ['T 40 0 1', 'I 328 0 32 32', 'T 40 36.8 1', 'limitados 0'],
      ),
      (
        'imagens pequenas numa linha sem quebra',
        'body{margin:0 10%} p{white-space:nowrap}',
        '<p>${'<img src="i.png"/>' * 11}</p>',
        [
          'T 40 0 2',
          'I 40 0 32 32',
          'I 72 0 32 32',
          'I 104 0 32 32',
          'I 136 0 32 32',
          'I 168 0 32 32',
          'I 200 0 32 32',
          'I 232 0 32 32',
          'I 264 0 32 32',
          'I 296 0 32 32',
          'I 328 0 32 32',
          'I 40 36.8 32 32',
          'limitados 0',
        ],
      ),
      (
        'imagem que cabe, colada a uma palavra',
        'body{margin:0 10%}',
        '<p><img src="o.png"/>\u00a0aaaa</p>',
        ['T 40 0 2', 'I 40 0 300 150', 'limitados 0'],
      ),
      (
        'imagem de tamanho desconhecido',
        'body{margin:0 10%}',
        '<p>a <img src="nada.png" alt="alt"/></p><img style="display:block" src="nada.png" alt="alt"/>',
        ['T 40 0 1', 'T 40 19.2 1', 'limitados 0'],
      ),
    ]) {
      test(
        'não muda: $name',
        () => expect(_geometry(run(body, css)), geometry),
      );
    }

    // A margem fica: a imagem encolhe e a palavra quebra na coluna.
    for (final (name, css, body, geometry) in [
      (
        'tabela com imagem larga numa célula',
        'body{margin:0 10%} td{border:1px solid;padding:0}',
        '<table><tr><td><img src="a.png"/></td><td>bb</td></tr></table><p>depois</p>',
        [
          'B 42 2 296 153.8',
          'B 340 2 18 153.8',
          'T 43 3 1',
          'I 43 3 294 147',
          'T 341 69.3 1',
          'T 40 157.8 1',
          'limitados 1',
        ],
      ),
      (
        'tabela com imagem larga dentro de blockquote',
        'blockquote{margin:0 40px} td{border:1px solid;padding:0}',
        '<blockquote><p>antes</p><table><tr><td><img src="a.png"/></td><td>bb</td></tr></table></blockquote>',
        [
          'T 40 0 1',
          'B 42 21.2 296 153.8',
          'B 340 21.2 18 153.8',
          'T 43 22.2 1',
          'I 43 22.2 294 147',
          'T 341 88.5 1',
          'limitados 1',
        ],
      ),
      (
        'tabela com imagem larga ao lado de parágrafo com imagem larga',
        'body{margin:0 10%} td{border:1px solid;padding:0}',
        '<table><tr><td><img src="a.png"/></td><td>bb</td></tr></table><p><img src="a.png"/></p>',
        [
          'B 42 2 296 153.8',
          'B 340 2 18 153.8',
          'T 43 3 1',
          'I 43 3 294 147',
          'T 341 69.3 1',
          'T 40 157.8 1',
          'I 40 157.8 320 160',
          'limitados 1',
        ],
      ),
      (
        'palavra larga da direita para a esquerda',
        'body{margin:0 10%;direction:rtl}',
        '<p>${'a' * 60}</p>',
        ['T 40 0 2', 'limitados 0'],
      ),
      (
        'palavra um pouco maior que a coluna, com imagem pequena',
        'body{margin:0 10%}',
        '<p><img src="i.png"/> ${'a' * 45}</p>',
        ['T 40 0 3', 'I 40 0 32 32', 'limitados 0'],
      ),
      (
        'imagem larga e palavra mais larga que a coluna',
        'body{margin:0 10%}',
        '<p><img src="a.png"/> ${'a' * 60}</p>',
        ['T 40 0 3', 'I 40 0 320 160', 'limitados 0'],
      ),
      (
        'bloco com width e imagem larga, em body com margem',
        'body{margin:0 10%} div{width:200px;background:#eee}',
        '<div><img src="a.png"/></div><p>depois</p>',
        [
          'B 40 0 200 104.8',
          'T 40 0 1',
          'I 40 0 200 100',
          'T 40 104.8 1',
          'limitados 0',
        ],
      ),
      (
        'width explícito na imagem',
        'body{margin:0 10%}',
        '<p>a</p><p><img style="width:600px" src="i.png"/></p>',
        ['T 40 0 1', 'T 40 19.2 1', 'I 40 19.2 320 320', 'limitados 0'],
      ),
      (
        'imagem larga e palavra um pouco maior que a coluna',
        'body{margin:0 10%}',
        '<p><img src="a.png"/> ${'a' * 45}</p>',
        ['T 40 0 3', 'I 40 0 320 160', 'limitados 0'],
      ),
      (
        'imagem larga com margem, borda e padding',
        'body{margin:0 10%} img{margin:0 5px;border:2px solid;padding:3px}',
        '<p><img src="a.png"/></p><p>depois</p>',
        [
          'T 40 0 1',
          'B 45 0 310 160',
          'I 50 5 300 150',
          'T 40 164.8 1',
          'limitados 0',
        ],
      ),
      (
        'margens aninhadas e percentuais, imagem larga',
        'body{margin:0 5%} blockquote{margin:0 5%} div{margin:0 10px}',
        '<p>a</p><blockquote><div><p><img src="a.png"/></p></div></blockquote>',
        ['T 20 0 1', 'T 48 19.2 1', 'I 48 19.2 304 152', 'limitados 0'],
      ),
      (
        'imagem larga que sangra com margem negativa',
        'body{margin:0 10%} img{display:block;margin:0 -40px}',
        '<p>a</p><img src="a.png"/>',
        ['T 40 0 1', 'I 0 19.2 400 200', 'limitados 0'],
      ),
      (
        'direita para a esquerda, imagem larga',
        'body{margin:0 10%;direction:rtl}',
        '<p><img src="a.png"/></p><p>depois</p>',
        ['T 40 0 1', 'I 40 0 320 160', 'T 40 164.8 1', 'limitados 0'],
      ),
      (
        'float com imagem larga em body com margem',
        'body{margin:0 10%} .f{float:left;border:1px solid}',
        '<div class="f"><img src="a.png"/></div><p>depois</p>',
        [
          'B 40 0 320 165.8',
          'T 41 1 1',
          'I 41 1 318 159',
          'T 40 165.8 1',
          'limitados 0',
        ],
      ),
      (
        'inline-block com imagem larga em body com margem',
        'body{margin:0 10%} .f{display:inline-block;border:1px solid}',
        '<p>a <span class="f"><img src="a.png"/></span> b</p>',
        [
          'T 40 0 3',
          'B 40 19.2 320 165.8',
          'T 41 20.2 1',
          'I 41 20.2 318 159',
          'limitados 0',
        ],
      ),
      (
        'float com borda, width e imagem larga',
        '.f{float:left;border:1px solid;width:150px}',
        '<div class="f"><img src="a.png"/></div><p>depois</p>',
        [
          'B 0 0 152 81.8',
          'T 1 1 1',
          'I 1 1 150 75',
          'T 152 0 1',
          'limitados 0',
        ],
      ),
      (
        'float com margem própria e imagem larga',
        '.f{float:left;margin:0 20px;border:1px solid}',
        '<div class="f"><img src="a.png"/></div><p>depois</p>',
        [
          'B 20 0 360 185.8',
          'T 21 1 1',
          'I 21 1 358 179',
          'T 0 185.8 1',
          'limitados 0',
        ],
      ),
      (
        'imagem que cabe na página, mas não entre as margens',
        'body{margin:0 10%}',
        '<p>a</p><p><img src="q.png"/></p>',
        ['T 40 0 1', 'T 40 19.2 1', 'I 40 19.2 320 160', 'limitados 0'],
      ),
      (
        'blockquote dentro de célula com imagem larga',
        'blockquote{margin:0 20px} td{border:1px solid;padding:0}',
        '<table><tr><td><blockquote><p>a</p><img src="a.png"/></blockquote></td><td>bb</td></tr></table>',
        [
          'B 2 2 376 193',
          'B 380 2 18 193',
          'T 23 3 1',
          'T 23 22.2 1',
          'I 23 22.2 334 167',
          'T 381 88.9 1',
          'limitados 0',
        ],
      ),
    ]) {
      test('margem fica: $name', () {
        expect(_geometry(run(body, css)), geometry);
      });
    }

    // Cada parte da medida encolhida, e a imagem que sangra.
    for (final (name, css, body, geometry) in [
      (
        'margens do bloco entre a imagem e o body',
        'body{margin:0 10%} div{margin:0 30px}',
        '<div><p>a</p><p><img src="o.png"/></p></div>',
        ['T 70 0 1', 'T 70 19.2 1', 'I 70 19.2 260 130', 'limitados 0'],
      ),
      (
        'padding do bloco entre a imagem e o body',
        'body{margin:0 10%} div{padding:0 30px}',
        '<div><p>a</p><p><img src="o.png"/></p></div>',
        ['T 70 0 1', 'T 70 19.2 1', 'I 70 19.2 260 130', 'limitados 0'],
      ),
      (
        'padding da imagem mais largo que a coluna',
        'body{margin:0 10%} img{padding:0 170px}',
        '<p>a</p><p><img src="a.png"/></p>',
        ['T 40 0 1'],
      ),
      (
        'margens do bloco mais largas que a coluna',
        'body{margin:0 10%} div{margin:0 170px}',
        '<p>a</p><div><img src="a.png"/></div>',
        ['T 40 0 1'],
      ),
      (
        'bloco com width, padding e imagem ao lado de imagem larga',
        'body{margin:0 10%} div{width:340px;padding:0 5px}',
        '<p>a</p><div><img src="a.png"/></div><p><img src="a.png"/></p>',
        ['T 40 0 1'],
      ),
      (
        'a área nunca fica menor que 1em',
        'body{margin:0 50%}',
        '<p><img src="a.png"/></p>',
        ['T 184 0 1', 'I 184 6.4 16 8', 'limitados 1'],
      ),
      (
        'padding de bloco com width:100%',
        'div{width:100%;padding:0 20px}',
        '<div><p>a</p><img src="a.png"/></div>',
        ['T 20 0 1', 'T 20 19.2 1', 'I 20 19.2 360 180'],
      ),
      (
        'sangria só à esquerda',
        'body{margin:0 10%} img{display:block;margin-left:-12.5%;width:125%}',
        '<p>a</p><img src="a.png"/>',
        ['T 40 0 1', 'I 0 19.2 400 200', 'limitados 0'],
      ),
      (
        'sangria dos dois lados em linha',
        'body{margin:0 10%} img{margin:0 -40px}',
        '<p>a</p><p><img src="a.png"/></p>',
        ['T 40 0 1', 'T 40 19.2 1', 'I 0 19.2 400 200', 'limitados 0'],
      ),
      (
        'sangria só à esquerda em linha',
        'body{margin:0 10%} img{margin-left:-12.5%;width:125%}',
        '<p>a</p><p><img src="a.png"/></p>',
        ['T 40 0 1', 'T 40 19.2 1', 'I 0 19.2 400 200', 'limitados 0'],
      ),
      (
        'sangria só à direita',
        'body{margin:0 10%} img{display:block;margin-right:-12.5%;width:125%}',
        '<p>a</p><img src="a.png"/>',
        ['T 40 0 1', 'I 40 19.2 360 180', 'limitados 0'],
      ),
      (
        'margem negativa que não chega à borda da página',
        'body{margin:0 10%} img{display:block;margin-left:-10px}',
        '<p>a</p><img src="a.png"/>',
        ['T 40 0 1', 'I 30 19.2 330 165', 'limitados 0'],
      ),
    ]) {
      test('imagem larga: $name', () {
        expect(
          _geometry(run(body, css)).take(geometry.length).toList(),
          geometry,
        );
      });
    }

    // Até onde vai a imagem que sangra à esquerda (a largura dela).
    for (final (name, css, body, width) in [
      (
        'bloco com width, sangria sem width na imagem',
        'div{margin-left:20px;width:150px} img{display:block;margin-left:-20px}',
        '<div><img src="a.png"/></div>',
        170.0,
      ),
      (
        'bloco com width, sangria em linha',
        'div{margin-left:20px;width:150px} img{margin-left:-20px}',
        '<div><p><img src="a.png"/></p></div>',
        150.0,
      ),
      (
        'bloco com max-width, sangria sem width na imagem',
        'div{margin-left:20px;max-width:150px} img{display:block;margin-left:-20px}',
        '<div><p>a</p><img src="a.png"/></div>',
        170.0,
      ),
      (
        'bloco com width, imagem com width',
        'div{margin-left:20px;width:150px} img{display:block;margin-left:-20px;width:300px}',
        '<div><img src="a.png"/></div>',
        300.0,
      ),
      (
        'bloco com width:100%, sangria',
        'body{margin:0 10%} div{width:100%} img{display:block;margin-left:-40px}',
        '<div><img src="a.png"/></div>',
        400.0,
      ),
      (
        'float com width e sangria em linha',
        '.f{float:left;width:200px;padding-left:40px} img{margin-left:-40px;width:150%}',
        '<div class="f"><p><img src="a.png"/></p></div>',
        200.0,
      ),
      (
        'float com width e sangria em bloco',
        '.f{float:left;width:200px;padding-left:40px} img{display:block;margin-left:-40px;width:150%}',
        '<div class="f"><img src="a.png"/></div>',
        240.0,
      ),
      (
        'sangria à esquerda com margem à direita',
        'body{margin:0 10%} img{display:block;margin:0 30px 0 -40px}',
        '<p>a</p><img src="a.png"/>',
        370.0,
      ),
    ]) {
      test('sangria: $name', () {
        final image = run(body, css).items<ImageItem>().single.rect;
        expect(image.width, closeTo(width, 1e-6));
      });
    }

    // Quantos parágrafos foram medidos (o caminho quente: a margem de um
    // bloco não mede o conteúdo dele antes de o abrir, #111).
    int layouts(String body, String css) {
      final m = _CountingMeasurer();
      _layout(
        body,
        css: 'body{margin:0} p{margin:0} $css',
        sizes: all,
        measurer: m,
      );
      return m.layouts;
    }

    // O maior número de parágrafos medidos num só passo do fluxo.
    int worstStep(String body, String css) {
      final m = _CountingMeasurer();
      var worst = 0;
      var last = 0;
      final r = _layout(
        body,
        css: 'body{margin:0} p{margin:0} $css',
        sizes: all,
        measurer: m,
        clock: FakeClock(),
        budget: 0,
        onStep: (_) {
          worst = math.max(worst, m.layouts - last);
          last = m.layouts;
        },
      );
      expect(r.page.items.whereType<ImageItem>(), isNotEmpty);
      return worst;
    }

    test('com imagem larga e margem, cada parágrafo é medido uma vez', () {
      final body =
          '$_wide${'<p>a <img src="i.png"/> b</p>' * 10}<p>palavra</p>';
      expect(layouts(body, 'body{margin:0 10%}'), 12);
    });

    for (final (name, body) in [
      ('ícones', (int n) => _wide + '<p>a <img src="i.png"/> b</p>' * n),
      ('todas largas', (int n) => _wide * n),
      (
        'com espaçamento limitado',
        (int n) => '<p style="letter-spacing:-5em">aa bb</p>${_wide * n}',
      ),
      (
        'blockquote com margem dentro do body',
        (int n) => '<blockquote>${_wide * n}</blockquote>',
      ),
    ]) {
      test('o pior passo não cresce com os parágrafos: $name', () {
        const css = 'body{margin:0 10%} blockquote{margin:0 20px}';
        expect(worstStep(body(100), css), lessThanOrEqualTo(4));
        expect(worstStep(body(400), css), lessThanOrEqualTo(4));
      });
    }

    test('sem imagem mais larga que a coluna, nada é medido a mais', () {
      const css = 'body{margin:0 10%}';
      const small = '<p>a <img src="i.png"/> b</p>';
      expect(layouts(small * 5, css), 5);
      expect(layouts('${small * 5}<p>${'a' * 60}</p>', css), 6);
      expect(layouts('<p><img src="i.png"/> ${'a' * 45}</p>', css), 1);
    });

    test('numa coluna de menos de 4em, só é medido de novo o que decide se a '
        'margem cede', () {
      const css = 'div{margin:0 180px}';
      const wide = '<p><img src="a.png"/></p>';
      // Cada parágrafo uma vez, mais o primeiro: a palavra dele já basta.
      expect(layouts('<div>${'<p>aaaaaaaaaa</p>' * 10}</div>', css), 11);
      // A imagem encolhida não pede largura; a palavra seguinte sim.
      expect(layouts('<div>$wide<p>aaaaaaaaaa</p></div>', css), 4);
      final nested = '<blockquote>' * 30 + wide + '</blockquote>' * 30;
      expect(layouts(nested, 'blockquote{margin:0 2px}'), 1);
    });
  });

  // Mais largo que a coluna: o texto quebra nela; só a tabela avança sobre as
  // margens, até a página (#109). A página tem 400 px e a coluna, 320.
  group('conteúdo mais largo que a coluna', () {
    const sizes = {
      'OEBPS/text/a.png': ImageSize(1200, 600),
      'OEBPS/text/i.png': ImageSize(32, 32),
    };
    _Run run(String body, String css) => _layout(
      body,
      css:
          'body{margin:0 40px} p{margin:0} td{padding:0} '
          'table{border-spacing:0} $css',
      sizes: sizes,
    );

    // Linhas de texto da página: borda esquerda e direita.
    List<(double, double)> lines(_Run r) => [
      for (final item in r.items<TextLinesItem>())
        for (var l = 0; l < item.lineCount; l++)
          () {
            final line = r.page.paragraphs[item.paragraph].lineAt(
              item.firstLine + l,
            );
            final x = item.dx + line.left;
            return (x, x + line.width);
          }(),
    ];

    String table(int a, int b, [String attributes = '']) =>
        '<table $attributes><tr><td>${'a' * a}</td><td>${'b' * b}</td></tr>'
        '</table>';

    final word = 'a' * 45;
    for (final (name, body) in [
      ('parágrafo', '<p>a</p><p>$word</p><p>a</p>'),
      ('título', '<h2>${'b' * 30}</h2><p>a</p>'),
      ('texto solto no body', '$word<p>a</p>'),
      ('item de lista', '<ul><li>$word</li></ul><p>a</p>'),
      ('legenda', '<figure><figcaption>$word</figcaption></figure><p>a</p>'),
      ('float', '<div style="float:left">$word</div><p>a</p>'),
      ('inline-block', '<p><b style="display:inline-block">$word</b> a</p>'),
    ]) {
      for (final (side, css) in [
        ('margem', ''),
        ('padding', 'body{margin:0;padding:0 40px}'),
        ('html com margem', 'html{margin:0 30px;padding:0 10px}'),
        ('direita para a esquerda', 'body{direction:rtl}'),
      ]) {
        test('palavra larga não sai da coluna: $name, $side', () {
          final r = run(body, css);
          for (final (left, right) in lines(r)) {
            expect(left, greaterThanOrEqualTo(40 - 1e-6));
            expect(right, lessThanOrEqualTo(360 + 1e-6));
          }
          expect(r.count(DiagnosticCodes.layoutContentLimited), 0);
        });
      }
    }

    // As células da tabela (borda esquerda da 1ª, direita da 2ª) e quantas
    // linhas; os vizinhos ficam na coluna.
    for (final (name, css, a, b, left, right, count) in [
      ('avança no fim da linha', '', 21, 21, 40, 376, 2),
      ('depois também no começo', '', 24, 24, 16, 400, 2),
      ('maior que a página: na coluna', '', 26, 26, 40, 360, 4),
      ('direita para a esquerda', 'body{direction:rtl}', 21, 21, 24, 360, 2),
      (
        'direita para a esquerda, também no fim',
        'body{direction:rtl}',
        24,
        24,
        0,
        384,
        2,
      ),
      (
        'as margens dela cedem antes',
        'table{margin:0 30px}',
        18,
        18,
        70,
        358,
        2,
      ),
      ('margens dela e as de fora', 'table{margin:0 30px}', 21, 21, 40, 376, 2),
      ('centralizada', 'table{margin:0 auto}', 21, 21, 40, 376, 2),
      (
        'centralizada, dos dois lados',
        'table{margin:0 auto}',
        24,
        24,
        16,
        400,
        2,
      ),
      ('float: na coluna', 'table{float:left}', 21, 21, 40, 352, 4),
      ('com margem negativa', 'table{margin:0 -20px}', 24, 24, 16, 400, 2),
      ('width:100%', 'table{width:100%}', 21, 21, 40, 376, 2),
    ]) {
      test('tabela: $name', () {
        final r = run('<p>c</p>${table(a, b)}<p>c</p>', css);
        final cells = [
          for (final (x0, x1) in lines(r))
            if (x1 - x0 > 8 + 1e-6) (x0, x1),
        ];
        expect(cells, hasLength(count));
        expect(
          cells.map((c) => c.$1).reduce(math.min),
          closeTo(left.toDouble(), 1e-6),
        );
        expect(
          cells.map((c) => c.$2).reduce(math.max),
          closeTo(right.toDouble(), 1e-6),
        );
        final rtl = css.contains('rtl');
        for (final (x0, x1) in lines(r)) {
          if (x1 - x0 > 8 + 1e-6) continue;
          expect(rtl ? x1 : x0, closeTo(rtl ? 360 : 40, 1e-6));
        }
      });
    }

    // Avançar cobriria o vizinho ou atravessaria a moldura: a tabela fica
    // no espaço dela, com as colunas reduzidas.
    for (final (name, css, body, left, right) in [
      (
        'float, com texto depois do bloco dele',
        'body{margin:0} div{margin:0 80px} table{float:left}',
        '<div>${table(22, 22)}</div><p>${'cc ' * 40}</p>',
        80.0,
        320.0,
      ),
      (
        'float de fora do bloco dela',
        'body{margin:0} .f{float:right;width:60px} '
            'div{margin:0 100px 0 40px}',
        '<p class="f">ff</p><div>${table(20, 20)}</div>',
        40.0,
        300.0,
      ),
      (
        'float ao lado do bloco de contexto próprio',
        'body{margin:0} .f{float:left;width:100px} '
            'div{overflow:hidden;width:200px}',
        '<p class="f">${'ffff ' * 5}</p><div>${table(21, 21)}</div>',
        100.0,
        300.0,
      ),
      (
        'marcador da lista',
        'body{margin:0} ul{margin:0;padding:0 0 0 40px}',
        '<ul><li>${table(24, 24)}</li></ul>',
        40.0,
        400.0,
      ),
      (
        'borda da citação',
        'body{margin:0} blockquote{margin:0 40px;padding-left:10px;'
            'border-left:3px solid}',
        '<blockquote>${table(22, 22)}</blockquote>',
        53.0,
        360.0,
      ),
      (
        'fundo do bloco',
        'div{background:#eee}',
        '<div>${table(21, 21)}</div>',
        40.0,
        360.0,
      ),
      (
        'as margens dela ainda cedem',
        'div{background:#eee} table{margin:0 30px}',
        '<div>${table(18, 18)}</div>',
        40.0,
        360.0,
      ),
    ]) {
      test('tabela larga não avança: $name', () {
        for (final (clock, budget, chunk) in [
          (null, null, 6000),
          (FakeClock(), 0, 200),
        ]) {
          final r = _layout(
            body,
            css:
                'body{margin:0 40px} p{margin:0} td{padding:0} '
                'table{border-spacing:0} $css',
            clock: clock,
            budget: budget,
            chunkChars: chunk,
          );
          var cells = 0;
          for (final item in r.items<TextLinesItem>()) {
            final m = r.page.paragraphs[item.paragraph];
            if (!RegExp(r'^[ab]+$').hasMatch(m.spec.text)) continue;
            for (var l = 0; l < item.lineCount; l++) {
              final line = m.lineAt(item.firstLine + l);
              final x = item.dx + line.left;
              expect(x, greaterThanOrEqualTo(left - 1e-6));
              expect(x + line.width, lessThanOrEqualTo(right + 1e-6));
              cells++;
            }
          }
          expect(cells, greaterThanOrEqualTo(2));
        }
      });
    }

    test('o fundo do body, que é o da página, não segura a tabela', () {
      final r = run(table(21, 21), 'body{background:#eee}');
      expect(lines(r).last.$2, closeTo(376, 1e-6));
    });

    test('depois do fim do float a tabela avança', () {
      final r = run(
        '<p class="f">ff</p><p>c<br/>c</p>${table(21, 21)}',
        '.f{float:right;width:60px}',
      );
      expect(lines(r).last.$2, closeTo(376, 1e-6));
    });

    // A largura declarada não é conteúdo: cede antes de a tabela avançar ou
    // de uma palavra se partir.
    for (final (name, body) in [
      (
        'da tabela',
        '<table style="width:380px"><tr><td>aa</td><td>bb</td></tr></table>',
      ),
      (
        'da tabela, centralizada',
        '<table style="width:380px;margin:0 auto"><tr><td>aa</td><td>bb</td>'
            '</tr></table>',
      ),
      (
        'das células',
        '<table><tr><td style="width:190px">aa</td>'
            '<td style="width:190px">bb</td></tr></table>',
      ),
      (
        'de uma célula, com palavra grande na outra',
        '<table><tr><td style="width:300px">aa</td>'
            '<td>${'b' * 25}</td></tr></table>',
      ),
      (
        'das colunas',
        '<table><col style="width:190px"/><col style="width:190px"/>'
            '<tr><td>aa</td><td>bb</td></tr></table>',
      ),
    ]) {
      test('tabela com largura declarada maior que a coluna: $name', () {
        final r = run(body, 'table{background:#eee}');
        final box = r.items<BoxDecorationItem>().first.rect;
        expect(box.left, closeTo(40, 1e-6));
        expect(box.right, closeTo(360, 1e-6));
        expect(lines(r), hasLength(2));
      });
    }

    // A largura mínima do conteúdo é pedida ao abrir a caixa: medida em
    // unidades, um parágrafo por vez.
    final rows = '<tr><td>aaa bbb</td><td>ccc ddd</td></tr>' * 100;
    final ps = '<p>aaa bbb ccc</p>' * 100;
    final pics = '<p>aaa bbb <img src="i.png"/> ccc</p>' * 100;
    for (final body in ['', 'body{margin:0} ']) {
      for (final (name, html, css) in [
        ('tabela com borda', '<table>$rows</table>', 'table{border:1px solid}'),
        ('tabela com padding', '<table>$rows</table>', 'table{padding:4px}'),
        ('div float', '<div>$ps</div><p>x</p>', 'div{float:left}'),
        (
          'overflow ao lado de float',
          '<p class="f">x</p><div>$ps</div>',
          '.f{float:left} div{overflow:hidden}',
        ),
        (
          'inline-block',
          '<section>x <div>$ps</div></section>',
          'div{display:inline-block}',
        ),
        (
          'inline-block com margem e imagem larga',
          '<section>x <div>$pics</div></section>',
          'div{display:inline-block;margin:0 8px}',
        ),
        (
          'inline-block com imagem ilegível',
          '<section>x <div>${pics.replaceAll('i.png', 'x.png')}</div>'
              '</section>',
          'div{display:inline-block}',
        ),
        ('célula grande', '<table><tr><td>$ps</td></tr></table>', ''),
        (
          'inline-table com borda',
          '<section>x <table>$rows</table></section>',
          'table{display:inline-table;border:1px solid}',
        ),
      ]) {
        test('largura mínima medida em unidades: $name, "$body"', () {
          final m = CountingMeasurer();
          final c = chapter(html, css: '$body$css');
          final flow = FlowLayouter(
            c.boxes(),
            c.document,
            c.styled,
            LayoutContext(
              measurer: m,
              fonts: const FontContext(),
              imageSizes: const {'OEBPS/text/i.png': ImageSize(1200, 600)},
              viewportWidth: 448,
              viewportHeight: 624,
              sink: CollectingDiagnosticSink(),
            ),
            spineIndex: 0,
            contentWidth: kTestContentWidth,
            fragmentainerHeight: kTestContentHeight,
          );
          var most = 0;
          while (!flow.done) {
            final before = m.calls;
            flow.unit();
            most = math.max(most, m.calls - before);
          }
          expect(most, lessThanOrEqualTo(3));
        });
      }
    }

    test('float com margens maiores que a coluna não sai letra a letra', () {
      for (final side in ['left', 'right']) {
        final r = run(
          '<div><section>aaaaa bbbbb</section></div>',
          'body{margin:0} div{margin-left:300px} '
              'section{float:$side;margin:0 40px 0 150px}',
        );
        expect(lines(r), hasLength(2));
        for (final (left, right) in lines(r)) {
          expect(right - left, closeTo(40, 1e-6));
          expect(right, lessThanOrEqualTo(400 + 1e-6));
        }
      }
    });

    test('coluna estreita: o piso conta a fonte do título de dentro', () {
      final r = run(
        '<div><h1>${'b' * 7} ${'b' * 8}</h1><p>aa</p></div>',
        'body{margin:0} div{margin:0 160px} h1{font-size:48px;margin:0}',
      );
      // 4em do título: 192 px, em que cada palavra cabe em duas linhas.
      expect(r.items<TextLinesItem>().first.lineCount, lessThanOrEqualTo(4));
      expect(lines(r).first.$2 - lines(r).first.$1, greaterThan(80));
    });

    test('tabela dentro de célula não avança sobre a célula vizinha', () {
      final r = run(
        '<table><tr><td>${table(16, 16)}</td><td>${table(16, 16)}</td></tr>'
            '</table>',
        '',
      );
      final all = lines(r);
      for (final (left, right) in all) {
        expect(left, greaterThanOrEqualTo(40 - 1e-6));
        expect(right, lessThanOrEqualTo(360 + 1e-6));
      }
      final middle = all.where((l) => l.$1 < 200 - 1e-6);
      for (final (_, right) in middle) {
        expect(right, lessThanOrEqualTo(200 + 1e-6));
      }
    });

    // Uma coluna de menos de 4em (64 px) sairia letra a letra: as margens
    // cedem até a palavra caber ou a coluna chegar a isso.
    for (final (name, css, body, width) in [
      (
        'bloco em volta',
        'div{margin:0 180px}',
        '<div><p>${'a' * 12}</p></div>',
        64.0,
      ),
      ('o próprio bloco', 'p{margin:0 180px}', '<p>${'a' * 12}</p>', 64.0),
      (
        'aninhados',
        'div{margin:0 100px}',
        '<div><div><p>${'a' * 12}</p></div></div>',
        64.0,
      ),
      ('palavra de 48 px', 'p{margin:0 180px}', '<p>${'a' * 6}</p>', 48.0),
      ('palavra que cabe', 'p{margin:0 180px}', '<p>${'a' * 4}</p>', 32.0),
      (
        'direita para a esquerda',
        'p{margin:0 180px;direction:rtl}',
        '<p>${'a' * 12}</p>',
        64.0,
      ),
    ]) {
      test('coluna estreita: $name', () {
        final r = run(body, 'body{margin:0} $css');
        expect(
          lines(r).map((l) => l.$2 - l.$1).reduce(math.max),
          closeTo(width, 1e-6),
        );
      });
    }

    test(
      'coluna estreita só com imagem ou enfeite fica onde o livro a pôs',
      () {
        final r = run(
          '<div><p>***</p><p><img src="i.png"/></p><p><img src="a.png"/></p>'
              '<hr/></div>',
          'body{margin:0} div{margin:0 180px}',
        );
        for (final item in r.items<TextLinesItem>()) {
          expect(item.dx, closeTo(180, 1e-6));
        }
        expect(r.items<ImageItem>()[1].rect.width, closeTo(40, 1e-6));
        expect(r.count(DiagnosticCodes.layoutContentLimited), 0);
      },
    );

    // O piso da coluna é em em; com a fonte do bloco quase a zero ele
    // também seria zero, e o conteúdo de dentro, de outro tamanho, sumiria.
    for (final font in ['1e-9px', '0', '1px', '4px']) {
      test('coluna sem largura, bloco com fonte $font: o conteúdo de dentro '
          'aparece', () {
        final r = run(
          '<div><p>${'a' * 12}</p><p><img src="i.png"/></p></div>',
          'body{margin:0} div{font-size:$font;padding-left:120%} '
              'p{font-size:16px}',
        );
        final texts = lines(r);
        expect(texts.map((l) => l.$2 - l.$1).reduce(math.max), closeTo(64, 1));
        final image = r.items<ImageItem>().single.rect;
        expect(image.width, closeTo(32, 1e-6));
        for (final (left, right) in [...texts, (image.left, image.right)]) {
          expect(left, greaterThanOrEqualTo(-1e-6));
          expect(right, lessThanOrEqualTo(400 + 1e-6));
        }
      });
    }

    test('coluna sem largura só com imagem, bloco com fonte 1e-9px: a imagem '
        'aparece', () {
      final r = run(
        '<div><p><img src="a.png"/></p></div>',
        'body{margin:0} div{font-size:1e-9px;border-left:5000px solid}',
      );
      expect(r.items<ImageItem>().single.rect.width, greaterThanOrEqualTo(16));
    });

    // Decidir se a coluna estreita cede olha um começo limitado do bloco: o
    // capítulo inteiro numa unidade só não deixaria o paginador pausar.
    for (final (name, body) in [
      ('muitos parágrafos', '<p>aa bb</p>' * 1000),
      ('um parágrafo longo', '<p>${'aa bb ' * 2000}</p>'),
      ('tabela', '<table>${'<tr><td>aa</td></tr>' * 500}</table>'),
      (
        'inline-block',
        '<p><b style="display:inline-block">${'<i>aa</i><br/>' * 500}</b></p>',
      ),
    ]) {
      test('coluna estreita, custo de abrir o bloco: $name', () {
        final m = CountingMeasurer();
        final c = chapter(
          '<div>$body</div>',
          css: 'body{margin:0} p{margin:0} div{margin:0 180px}',
        );
        final flow = FlowLayouter(
          c.boxes(),
          c.document,
          c.styled,
          LayoutContext(
            measurer: m,
            fonts: const FontContext(),
            imageSizes: const {},
            viewportWidth: 448,
            viewportHeight: 624,
            sink: CollectingDiagnosticSink(),
          ),
          spineIndex: 0,
          contentWidth: kTestContentWidth,
          fragmentainerHeight: kTestContentHeight,
        );
        // A raiz já está aberta; as unidades seguintes abrem o div.
        flow.unit();
        expect(m.chars, lessThanOrEqualTo(kMinChunkChars));
      });
    }

    test(
      'coluna estreita e tabela larga: a mesma página em qualquer fatia',
      () {
        final body =
            '<div>${'<p>aa bb</p>' * 10}<p>${'aa bb ' * 100}</p>'
            '<p>${'a' * 30}</p></div>${table(24, 24)}<p>c</p>';
        _Run at({FakeClock? clock, int? budget, int chunk = 6000}) => _layout(
          body,
          css:
              'body{margin:0 40px} p{margin:0} td{padding:0} '
              'table{border-spacing:0} div{margin:0 140px}',
          clock: clock,
          budget: budget,
          chunkChars: chunk,
        );
        // Por linha: um parágrafo em pedaços sai em mais de um item.
        List<double> tops(_Run r) => [
          for (final item in r.items<TextLinesItem>())
            for (var l = 0; l < item.lineCount; l++)
              item.dy +
                  r.page.paragraphs[item.paragraph]
                      .lineAt(item.firstLine + l)
                      .top,
        ];
        final whole = at();
        final sliced = at(clock: FakeClock(), budget: 0, chunk: 200);
        expect(lines(sliced), lines(whole));
        expect(tops(sliced), [for (final y in tops(whole)) closeTo(y, 1e-6)]);
      },
    );

    test('coluna estreita: o trabalho não multiplica pelo aninhamento', () {
      // Nenhuma palavra larga: cada div, ao abrir, pergunta ao conteúdo.
      int reads(int depth) {
        final c = chapter(
          '<div>${'<div>' * depth}<p>aa</p>${'</div>' * depth}</div>',
          css: 'body{margin:0 175px} p{margin:0} div{padding-left:.02px}',
        );
        final boxes = c.boxes();
        final counter = _Reads();
        final flow = FlowLayouter(
          BoxTree(
            root: _counted(boxes.root, counter),
            boxCount: boxes.boxCount,
            imagePaths: boxes.imagePaths,
          ),
          c.document,
          c.styled,
          LayoutContext(
            measurer: FakeTextMeasurer(),
            fonts: const FontContext(),
            imageSizes: const {},
            viewportWidth: 448,
            viewportHeight: 624,
            sink: CollectingDiagnosticSink(),
          ),
          spineIndex: 0,
          contentWidth: kTestContentWidth,
          fragmentainerHeight: double.infinity,
        );
        while (flow.step() is! FlowEnd) {}
        return counter.count;
      }

      final small = reads(300);
      expect(reads(1200), lessThanOrEqualTo(5 * small), reason: '300: $small');
    });

    // A largura mínima com as imagens encolhidas é pedida pelo inline-block:
    // o aninhamento vem do livro e não pode estourar a pilha.
    test('100.000 blocos aninhados em volta de uma imagem larga', () {
      const n = 100000;
      for (final css in [
        '.f{display:inline-block;margin:0 20px}',
        '.f{margin:0 185px}',
      ]) {
        final r = run(
          '<div class="f">${'<div>' * n}<p><img src="a.png"/></p>'
          '${'</div>' * n}</div>',
          css,
        );
        expect(r.items<ImageItem>(), hasLength(1));
      }
    });
  });

  group('colapso de margens', () {
    test('irmãos adjacentes: positivas → a maior', () {
      final r = _layout(
        '<div style="margin-bottom:20px">a</div>'
        '<p style="margin-top:30px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 + 30, 1e-6));
    });

    test('irmãos adjacentes: mistas → soma', () {
      final r = _layout(
        '<div style="margin-bottom:20px">a</div>'
        '<p style="margin-top:-10px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 + 10, 1e-6));
    });

    test('negativas → a mais negativa', () {
      final r = _layout(
        '<div style="margin-bottom:-4px">a</div>'
        '<p style="margin-top:-10px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 - 10, 1e-6));
    });

    test('pai e primeiro filho', () {
      final r = _layout(
        '<div style="margin-top:10px"><p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(25, 1e-6));
    });

    test('bloco vazio colapsa através', () {
      final r = _layout(
        '<div style="margin:10px 0"></div><p style="margin-top:5px">x</p>',
      );
      expect(_lineTop(r.page, 0), closeTo(10, 1e-6));
    });

    test('padding separa pai e filho', () {
      final r = _layout(
        '<div style="padding-top:1px;margin-top:10px">'
        '<p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(36, 1e-6));
    });

    test('pai e último filho; o fundo do pai acaba no conteúdo', () {
      final r = _layout(
        '<div style="background-color:red">'
        '<p style="margin-bottom:30px">a</p></div>'
        '<p style="margin-top:10px">b</p>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.height, closeTo(19.2, 1e-6));
      expect(_lineTop(r.page, 1), closeTo(19.2 + 30, 1e-6));
    });

    test('flow-root não colapsa com os filhos', () {
      final r = _layout(
        '<div style="display:flow-root;margin-top:10px">'
        '<p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(35, 1e-6));
    });

    test('height vale como mínimo e não corta', () {
      final r = _layout(
        '<div style="height:100px;background-color:red">a</div>'
        '<div style="height:10px;background-color:red">'
        '${wordsForLines(2)}</div><p>b</p>',
      );
      final boxes = r.items<BoxDecorationItem>();
      expect(boxes[0].rect.height, 100);
      expect(boxes[1].rect.height, closeTo(38.4, 1e-6));
      expect(_lineTop(r.page, 2), closeTo(100 + 38.4, 1e-6));
    });
  });

  group('larguras', () {
    test('width % e margens auto centralizam', () {
      final r = _layout(
        '<p style="width:50%;margin:0 auto">${wordsForLines(1)}</p>',
      );
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 100);
      expect(r.page.paragraphs[item.paragraph].width, 200);
    });

    test('largura auto desconta margens, bordas e padding', () {
      final r = _layout(
        '<div style="margin:0 10px;border:2px solid;padding:0 8px">'
        '${wordsForLines(1)}</div>',
      );
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 20);
      expect(r.page.paragraphs[item.paragraph].width, 400 - 20 - 4 - 16);
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.left, 10);
      expect(box.rect.width, 380);
    });

    test('box-sizing e max-width', () {
      final r = _layout(
        '<div style="width:200px;padding:0 10px;box-sizing:border-box;'
        'background-color:red">a</div>'
        '<div style="max-width:100px;background-color:red">b</div>',
      );
      final boxes = r.items<BoxDecorationItem>();
      expect(boxes[0].rect.width, 200);
      expect(boxes[1].rect.width, 100);
    });
  });

  group('listas', () {
    test('marcador outside fora da caixa, na linha de base do texto', () {
      final r = _layout(
        '<ul style="padding-left:40px"><li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.text, '•');
      expect(marker.x, lessThan(40));
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 40);
      final line = r.page.paragraphs[item.paragraph].lineAt(0);
      expect(marker.baseline, closeTo(item.dy + line.baseline, 1e-6));
    });

    test('marcador de item com parágrafo dentro vai na primeira linha', () {
      final r = _layout(
        '<ol style="padding-left:40px"><li><p style="margin-top:7px">a</p>'
        '</li></ol>',
        css: '$_css ol{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.text, '1.');
      final item = r.items<TextLinesItem>().single;
      final line = r.page.paragraphs[item.paragraph].lineAt(0);
      expect(marker.baseline, closeTo(item.dy + line.baseline, 1e-6));
      expect(item.dy, closeTo(7, 1e-6));
    });

    test('marcador inside entra no texto da primeira linha', () {
      final r = _layout(
        '<ul style="padding-left:40px;list-style-position:inside">'
        '<li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      expect(r.items<ListMarkerItem>(), isEmpty);
      final item = r.items<TextLinesItem>().single;
      // "• a": 3 caracteres de 8 px.
      expect(r.page.paragraphs[item.paragraph].lineAt(0).width, 24);
    });

    test('rtl: marcador à direita da caixa', () {
      final r = _layout(
        '<ul style="padding-right:40px;padding-left:0;direction:rtl">'
        '<li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.x, greaterThanOrEqualTo(360));
    });
  });

  group('imagens', () {
    const sizes = {'OEBPS/text/a.png': ImageSize(800, 600)};

    test('largura auto limitada à disponível, proporção mantida', () {
      final r = _layout('<img src="a.png"/>', sizes: sizes);
      final image = r.items<ImageItem>().single;
      expect(image.path, 'OEBPS/text/a.png');
      expect(image.rect.width, 400);
      expect(image.rect.height, 300);
    });

    test('width CSS com a altura pela proporção', () {
      final r = _layout('<img src="a.png" style="width:100px"/>', sizes: sizes);
      final image = r.items<ImageItem>().single;
      expect(image.rect.width, 100);
      expect(image.rect.height, 75);
    });

    test('imagem em bloco limitada à altura do fragmentador', () {
      final r = _layout(
        '<img src="a.png" style="display:block"/>',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 1600)},
        height: 576,
      );
      final image = r.items<ImageItem>().single;
      expect(image.rect.height, 576);
      expect(image.rect.width, 288);
    });

    test('tamanho ilegível → alt como texto e diagnóstico', () {
      final r = _layout(
        '<p><img src="b.png" alt="Mapa"/></p>',
        sizes: const {'OEBPS/text/b.png': null},
      );
      expect(r.items<ImageItem>(), isEmpty);
      final item = r.items<TextLinesItem>().single;
      expect(r.page.paragraphs[item.paragraph].lineAt(0).width, 32);
      expect(r.count(DiagnosticCodes.layoutImageUnreadable), 1);
    });

    test('ilegível sem alt e em bloco → nada', () {
      final r = _layout(
        '<img src="b.png" style="display:block"/><p>x</p>',
        sizes: const {'OEBPS/text/b.png': null},
      );
      expect(r.items<ImageItem>(), isEmpty);
      expect(r.items<TextLinesItem>(), hasLength(1));
      expect(r.count(DiagnosticCodes.layoutImageUnreadable), 1);
    });
  });

  group('atributos de tamanho da imagem', () {
    const sizes = {
      'OEBPS/text/a.png': ImageSize(600, 800),
      'OEBPS/text/x.png': null,
    };

    ImageItem image(
      String attributes, {
      String css = '',
      double width = kTestContentWidth,
      double height = double.infinity,
    }) => _layout(
      '<div><img src="a.png" $attributes/></div>',
      css: '$_css $css',
      sizes: sizes,
      width: width,
      height: height,
    ).items<ImageItem>().single;

    (double, double) size(LayoutRect r) => (r.width, r.height);

    test('os dois, um só e em %', () {
      expect(size(image('width="300" height="400"').rect), (300, 400));
      expect(size(image('width="300"').rect), (300, 400));
      expect(size(image('height="400"').rect), (300, 400));
      final half = image('width="50%"').rect;
      expect(half.width, closeTo(200, 1e-6));
      expect(half.height, closeTo(200 * 4 / 3, 1e-6));
      // Altura em % não tem base: vale a proporção.
      expect(size(image('width="300" height="100%"').rect), (300, 400));
    });

    test('com width do livro em CSS, a proporção fica', () {
      final r = image(
        'width="300" height="400" style="width:100%"',
        width: 200,
      ).rect;
      expect(r.width, closeTo(200, 1e-6));
      expect(r.height, closeTo(200 * 4 / 3, 1e-6));
    });

    test('max-width do livro encolhe os dois lados', () {
      final r = image(
        'width="300" height="400"',
        css: 'img{max-width:100%}',
        width: 200,
      ).rect;
      expect(r.width, closeTo(200, 1e-6));
      expect(r.height, closeTo(200 * 4 / 3, 1e-6));
    });

    test('max-width:100% e height:auto do livro: vale o width', () {
      const css = 'img{max-width:100%;height:auto}';
      for (final attributes in ['width="90"', 'width="90" height="500"']) {
        expect(size(image(attributes, css: css).rect), (90, 120));
      }
      expect(size(image('width="900"', css: css, width: 300).rect), (300, 400));
      expect(size(image('height="120"', css: 'img{width:auto}').rect), (
        90,
        120,
      ));
    });

    test('maior que a página: encolhe na proporção', () {
      final r = image('width="6000" height="8000"', height: 576).rect;
      expect(r.width, lessThanOrEqualTo(400));
      expect(r.height, lessThanOrEqualTo(576));
      expect(r.width / r.height, closeTo(0.75, 1e-6));
    });

    test('proporção diferente da do arquivo: entra inteira, sem distorcer', () {
      final item = image('width="300" height="300"');
      expect(size(item.rect), (300, 300));
      expect(item.objectFit, CssKeywords.contain);
    });

    _Run unreadable(
      String attributes, {
      double height = double.infinity,
      String wrap = 'div',
    }) => _layout(
      '<$wrap><img src="x.png" $attributes/></$wrap><p>depois</p>',
      sizes: sizes,
      height: height,
    );

    test('ilegível sem alt: ocupa o espaço, sem pintar', () {
      for (final attributes in [
        'width="100" height="100"',
        'width="100" height="100" style="display:block"',
        'style="width:100px;height:100px"',
      ]) {
        final r = unreadable(attributes);
        expect(r.items<ImageItem>(), isEmpty, reason: attributes);
        expect(
          r.count(DiagnosticCodes.layoutImageUnreadable),
          1,
          reason: attributes,
        );
        final last = r.items<TextLinesItem>().last;
        final top = last.dy + r.page.paragraphs[last.paragraph].lineAt(0).top;
        expect(top, greaterThanOrEqualTo(100), reason: attributes);
      }
    });

    test('ilegível sem alt em float: o texto contorna o espaço', () {
      final r = _layout(
        '<img src="x.png" width="100" height="100" style="float:left"/>'
        '<p>texto</p>',
        sizes: sizes,
      );
      expect(r.items<ImageItem>(), isEmpty);
      expect(_textLeft(r.page, 0), 100);
      expect(r.count(DiagnosticCodes.layoutImageUnreadable), 1);
    });

    test('ilegível: sem os dois lados em px, ou com alt, como antes', () {
      for (final attributes in [
        'width="100"',
        'height="100"',
        'width="100" height="50%"',
        'width="50%" height="100"',
        'width="100" height="0"',
        'width="0" height="100"',
        'width="0" height="0"',
        // Imagem declarada decorativa: some, como nos navegadores.
        'alt="" width="100" height="100"',
      ]) {
        final r = unreadable(attributes);
        // A linha de "depois", a última: a da imagem fica antes dela.
        final texts = r.items<TextLinesItem>().length;
        expect(_lineTop(r.page, texts - 1), lessThan(40), reason: attributes);
        expect(
          r.count(DiagnosticCodes.layoutImageUnreadable),
          1,
          reason: attributes,
        );
      }
      final alt = unreadable('alt="x" width="100" height="100"');
      expect(alt.items<TextLinesItem>(), hasLength(2));
      expect(_lineTop(alt.page, 1), lessThan(40));
    });

    test('ilegível enorme: encolhe para a página', () {
      for (final style in ['', 'style="display:block"']) {
        final r = unreadable('width="5000" height="5000" $style', height: 576);
        expect(r.pages.length, lessThanOrEqualTo(2), reason: style);
        for (final page in r.pages) {
          for (final p in page.positions) {
            expect(p.rect.width, lessThanOrEqualTo(400.01), reason: style);
            expect(p.rect.bottom, lessThanOrEqualTo(576.01), reason: style);
          }
        }
      }
    });
  });

  group('tabela com align do HTML', () {
    LayoutRect box(String align) => _layout(
      '<table align="$align" border="1" width="100"><tr><td>a</td></tr>'
      '</table><p>texto</p>',
    ).items<BoxDecorationItem>().first.rect;

    test('center fica no meio; right, no fim, com o texto ao lado', () {
      expect(box('').left, 0);
      expect(box('center').left, 150);
      expect(box('left').left, 0);
      expect(box('right').left, 300);
      final r = _layout(
        '<table align="left" width="100"><tr><td>a</td></tr></table>'
        '<p>texto</p>',
      );
      expect(_textLeft(r.page, 1), 100);
    });
  });

  test('inline-block: shrink-to-fit vira placeholder com as bordas', () {
    final r = _layout(
      '<p>x <span style="display:inline-block;border:1px solid">'
      'aa aaaa</span></p>',
    );
    final box = r.items<BoxDecorationItem>().single;
    expect(box.rect.width, 58);
    // O placeholder do parágrafo de fora tem a largura da caixa de borda.
    final outer = r.items<TextLinesItem>().firstWhere(
      (i) => r.page.paragraphs[i.paragraph].placeholderBoxes.isNotEmpty,
    );
    final placeholder =
        r.page.paragraphs[outer.paragraph].placeholderBoxes.single;
    expect(placeholder.width, 58);
    expect(box.rect.left, closeTo(outer.dx + placeholder.left, 1e-6));
  });

  test('fundo e bordas viram BoxDecorationItem', () {
    final r = _layout(
      '<div style="background-color:red;border-top:2px solid blue">x</div>',
    );
    final box = r.items<BoxDecorationItem>().single;
    final colors = ChapterColors.of(
      r.chapter.styled,
      tree: r.chapter.document.tree,
    );
    expect(box.hasBackground, isTrue);
    expect(colors.background(box.styleRef), 0xFFFF0000);
    expect(box.sides[0].width, 2);
    expect(colors.borderColor(box.sides[0].styleRef, 0), 0xFF0000FF);
    expect(box.sides[1].width, 0);
    expect(box.rect, const LayoutRect(0, 0, 400, 21.2));
    expect(_lineTop(r.page, 0), 2);
  });

  test('positions: um PositionSpan por linha cobrindo o texto', () {
    final r = _layout('<p>${wordsForLines(3)}</p>');
    final spans = r.page.positions;
    expect(spans, hasLength(3));
    expect(spans.map((s) => s.node).toSet(), hasLength(1));
    expect(spans[0].start, 0);
    expect(spans[0].end, 50);
    expect(spans[1].start, 50);
    expect(spans[1].end, 100);
    expect(spans[2].start, 100);
    // A última linha não tem o espaço final: 49 caracteres.
    expect(spans[2].end, 149);
    expect(spans[1].rect.top, closeTo(19.2, 1e-6));
    final tree = r.chapter.document.tree;
    expect(tree.kindOf(spans[0].node), NodeKind.text);
    expect(r.page.start, DocumentPosition(3, spans[0].node, 0));
  });

  group('F-17: linhas remontadas', () {
    // 9 palavras (45 caracteres) e "bbbb­cccc": a primeira linha
    // termina no U+00AD (49 caracteres + hífen = 400 px) e é remontada.
    final text =
        '${List.filled(9, 'aaaa').join(' ')} bbbb&#173;cccc '
        '${wordsForLines(2)}';

    test('um item por sequência não remontada, próprios para as '
        'remontadas, sem pintar duas vezes', () {
      final r = _layout('<p style="text-align:justify">$text</p>');
      final page = r.page;
      final items = r.items<TextLinesItem>();
      final painted = <(int, int)>{};
      var lines = 0;
      for (final item in items) {
        for (var k = 0; k < item.lineCount; k++) {
          expect(
            painted.add((item.paragraph, item.firstLine + k)),
            isTrue,
            reason: 'linha pintada duas vezes',
          );
        }
        lines += item.lineCount;
      }
      final spans = page.positions;
      expect(lines, spans.length);
      // A primeira linha é remontada (pedaço de uma linha com o hífen).
      expect(items.first.lineCount, 1);
      final remounted = page.paragraphs[items.first.paragraph];
      expect(remounted.lineCount, 1);
      expect(remounted.lineAt(0).width, 400);
      // As demais vêm do pedaço base, numa sequência contígua só.
      expect(items, hasLength(2));
      expect(items[1].firstLine, 1);
      expect(items[1].lineCount, lines - 1);
      // Cobertura sem buraco nem repetição.
      for (var i = 1; i < spans.length; i++) {
        expect(spans[i].start, spans[i - 1].end);
      }
    });
  });

  group('fix round 1', () {
    /// Spans de todas as páginas: contíguos no mesmo nó, sem sobreposição,
    /// cobrindo o texto inteiro; devolve quantas linhas partem palavra.
    int checkSpans(_Run r, String text) {
      final spans = [for (final p in r.pages) ...p.positions];
      expect(spans.first.start, 0);
      var split = 0;
      for (var i = 1; i < spans.length; i++) {
        expect(spans[i].node, spans[0].node);
        expect(spans[i].start, spans[i - 1].end, reason: 'linha $i');
        final k = spans[i].start;
        if (text.codeUnitAt(k - 1) != 0x20 && text.codeUnitAt(k) != 0x20) {
          split++;
        }
      }
      expect(spans.last.end, text.length);
      return split;
    }

    final text = List.filled(60, 'representation').join(' ');

    test('hyphens:auto: spans das linhas hifenizadas sem sobreposição', () {
      final r = _layout('<p style="hyphens:auto">$text</p>', hyphenate: true);
      expect(checkSpans(r, text), greaterThan(0));
    });

    test('hyphens:auto: palavra partida entre páginas', () {
      final r = _layout(
        '<p style="hyphens:auto">$text</p>',
        hyphenate: true,
        height: 19.2 * 2,
      );
      expect(r.pages.length, greaterThan(5));
      // Alguma página começa no meio de uma palavra hifenizada.
      final midWord = r.pages.skip(1).where((p) {
        final k = p.positions.first.start;
        return text.codeUnitAt(k - 1) != 0x20;
      });
      expect(midWord, isNotEmpty);
      checkSpans(r, text);
    });

    test('U+FFFC do livro não troca a caixa do placeholder', () {
      final r = _layout(
        '<p>a&#xFFFC;b <img src="a.png" style="width:20px"/></p>',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 600)},
      );
      final item = r.items<TextLinesItem>().single;
      final paragraph = r.page.paragraphs[item.paragraph];
      final box = paragraph.placeholderBoxes.single;
      expect(box.width, 20);
      final image = r.items<ImageItem>().single;
      expect(image.rect.left, closeTo(item.dx + box.left, 1e-6));
      expect(image.rect.left, 32);
      expect(r.page.positions.first.end, 4);
    });

    test('margens auto em inline-block valem 0', () {
      final r = _layout(
        '<p><span style="display:inline-block;width:50px;margin:0 auto">'
        'a</span>b</p>',
      );
      final outer = r.items<TextLinesItem>().firstWhere(
        (i) => r.page.paragraphs[i.paragraph].placeholderBoxes.isNotEmpty,
      );
      final paragraph = r.page.paragraphs[outer.paragraph];
      expect(paragraph.placeholderBoxes.single.width, 50);
      expect(paragraph.lineCount, 1);
      expect(paragraph.lineAt(0).width, 58);
    });

    test('1.000 listas aninhadas: um marcador por nível; o layout é '
        'quadrático na profundidade (pendência), o teto só pega pior', () {
      // NÃO é tempo linear: o laço do `FlowLayouter.step` custa O(d²) na
      // profundidade d (2,9 / 9,7 / 29,4 / 124 G instruções para d = 750 /
      // 1.500 / 3.000 / 6.000), ver "Layout de listas aninhadas quadrático na
      // profundidade" em docs/PENDENCIAS.md. Com d = 3.000 o teto antigo de
      // 10 s ficava a 1,2–2,5× do custo numa máquina livre. Com d = 1.000
      // (~0,4 s livre) o teto de 10 s só reprova uma regressão grosseira
      // (cúbica, ou um fator de ~20× sobre o quadrático); a regressão
      // original dos marcadores (descer a pilha inteira a cada parágrafo,
      // O(d²)) fica escondida pelo quadrático do laço até ele ser resolvido,
      // e aí este teste volta a ser uma razão linear (`expectScalesLinearly`).
      const depth = 1000;
      late _Run r;
      final micros = bestMicros(
        () => r = _layout(
          '${'<ul><li>t' * depth}${'</li></ul>' * depth}',
          css: '$_css ul{margin:0;padding-left:0}',
        ),
        runs: 2,
      );
      expect(r.items<ListMarkerItem>(), hasLength(depth));
      expect(micros, lessThan(10 * 1000 * 1000));
    });
  });

  test('ruby: base e anotação centralizadas no placeholder', () {
    final r = _layout('<p><ruby>漢字<rt>かんじかんじ</rt></ruby></p>');
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(3));
    final outer = items.first;
    final box = r.page.paragraphs[outer.paragraph].placeholderBoxes.single;
    final annotation = items[1];
    final base = items[2];
    final annotationWidth =
        r.page.paragraphs[annotation.paragraph].maxIntrinsicWidth;
    final baseWidth = r.page.paragraphs[base.paragraph].maxIntrinsicWidth;
    expect(
      annotation.dx,
      closeTo(outer.dx + box.left + (box.width - annotationWidth) / 2, 1e-6),
    );
    expect(
      base.dx,
      closeTo(outer.dx + box.left + (box.width - baseWidth) / 2, 1e-6),
    );
    expect(annotation.dy, lessThan(base.dy));
  });

  test('custo: a paginação de ruby e inline-block em linha justificada '
      'esticada não usa as consultas de geometria (boxesFor, offsetAt)', () {
    // As consultas de geometria são da seleção e do toque. Se a paginação
    // as usa, o programa que só pagina passa a precisar da grade de avanços
    // do medidor falso (que o AOT descartava): cada parágrafo a retém e o
    // GC copia mais (+3,2% de instruções em `layout/table-large`, sem
    // justificado nenhum).
    final m = _QueryCounting();
    final r = _layout(
      '<p style="text-align:justify">aaaa <ruby>漢字<rt>かんじ</rt></ruby> '
      '<span style="display:inline-block;width:30px">b</span> '
      '${wordsForLines(3)}</p>',
      measurer: m,
    );
    final outer = r.items<TextLinesItem>().first;
    final p = r.page.paragraphs[outer.paragraph];
    expect(p.lineCount, greaterThan(1), reason: 'a 1ª linha é esticada');
    expect(p.spec.placeholders.map((s) => s.kind), [
      PlaceholderKind.ruby,
      PlaceholderKind.inlineBlock,
    ]);
    expect(p.lineNumberAt(p.spec.text.indexOf('\u{FFFC}')), 0);
    // O lugar pintado vem das caixas de placeholder da pintura.
    expect(m.painted, greaterThan(0));
    expect(m.boxesFor, 0);
    expect(m.offsetAt, 0);
  });

  test('tabela: células lado a lado e o fluxo continua abaixo', () {
    final r = _layout(
      '<table><tr><td>a</td><td>b</td></tr></table><p>c</p>',
      css: '$_css table{border-spacing:0} td{padding:0}',
    );
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(3));
    expect(items[0].dx, 0);
    expect(items[1].dx, 8);
    expect(_lineTop(r.page, 2), closeTo(19.2, 1e-6));
  });

  test('fragmentador finito: páginas de 30 linhas, sem perder nem repetir', () {
    final r = _layout('<p>${wordsForLines(100)}</p>', height: 576);
    expect(r.pages, hasLength(4));
    final counts = [
      for (final p in r.pages)
        p.items.whereType<TextLinesItem>().fold(0, (s, i) => s + i.lineCount),
    ];
    expect(counts, [30, 30, 30, 10]);
    // A página 2 começa no topo com a linha 31 do parágrafo (o fluxo é
    // contínuo: o corte desloca a origem em −576).
    expect(_lineTop(r.pages[1], 0), closeTo(0, 1e-6));
    expect(r.pages[1].positions.first.start, 30 * 50);
    expect(r.pages[1].clip, const LayoutRect(0, 0, 400, 576));
    // União das linhas = o parágrafo inteiro, sem repetir.
    final spans = [for (final p in r.pages) ...p.positions];
    expect(spans, hasLength(100));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
    }
    expect(spans.last.end, 100 * 50 - 1);
    expect(r.pages[1].start.offset, 30 * 50);
  });

  test('orçamento: pausa e retoma com o mesmo resultado', () {
    final body = [for (var i = 0; i < 20; i++) '<p>${wordsForLines(3)}</p>'];
    final whole = _layout(body.join());
    final clock = FakeClock();
    var paused = 0;
    final sliced = _layout(
      body.join(),
      measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
      clock: clock,
      budget: 300,
      onStep: (s) {
        if (s is FlowPaused) paused++;
      },
    );
    expect(paused, greaterThan(5));
    expect(sliced.page.items.length, whole.page.items.length);
    expect(sliced.page.positions.length, whole.page.positions.length);
  });

  test('parágrafo grande: pausa entre pedaços e retoma sem perder linhas', () {
    final clock = FakeClock();
    var paused = 0;
    final r = _layout(
      '<p>${wordsForLines(40)}</p>',
      measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
      clock: clock,
      budget: 200,
      chunkChars: 200,
      onStep: (s) {
        if (s is FlowPaused) paused++;
      },
    );
    expect(paused, greaterThan(5));
    final spans = r.page.positions;
    expect(spans, hasLength(40));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
      expect(spans[i].rect.top, closeTo(i * 19.2, 1e-6));
    }
  });

  test('bloco partido entre páginas: um fundo por página, sem a borda do '
      'corte', () {
    final r = _layout(
      '<div style="background-color:red;border:2px solid">'
      '${wordsForLines(40)}</div>',
      height: 576,
    );
    expect(r.pages, hasLength(2));
    final first = r.items<BoxDecorationItem>(0).single;
    final second = r.items<BoxDecorationItem>(1).single;
    expect(first.sides[0].width, 2);
    expect(first.sides[2].width, 0);
    expect(first.rect.top, 0);
    expect(second.sides[0].width, 0);
    expect(second.sides[2].width, 2);
    expect(second.rect.top, 0);
    expect(
      ChapterColors.of(
        r.chapter.styled,
        tree: r.chapter.document.tree,
      ).pageBackground,
      isNull,
    );
  });

  test('vertical-align: super pintado dentro do placeholder', () {
    final r = _layout('<p>a<sup>2</sup></p>');
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(2));
    final box = r.page.paragraphs[items[0].paragraph].placeholderBoxes.single;
    expect(items[1].dx, closeTo(items[0].dx + box.left, 1e-6));
    expect(items[1].dy, closeTo(items[0].dy + box.top, 1e-6));
  });

  test('tabela em linha, legenda e bordas colapsadas', () {
    final r = _layout(
      '<p>x <span style="display:inline-table;border-collapse:collapse">'
      '<span style="display:table-row">'
      '<span style="display:table-cell;border:1px solid">a</span>'
      '<span style="display:table-cell;border:3px solid">b</span>'
      '</span></span></p>'
      '<table style="margin:0 auto"><caption>cap</caption>'
      '<tr><td>c</td></tr></table>',
      css: '$_css table{border-spacing:0} td{padding:0}',
    );
    final texts = r.items<TextLinesItem>();
    expect(texts.length, 5);
    final borders = r.items<BoxDecorationItem>();
    expect(borders.any((b) => b.sides[3].width == 3), isTrue);
    // A tabela de bloco (largura 8: a legenda não alarga a tabela)
    // centralizada, com a legenda em cima (pintada depois das células).
    final cell = texts[3];
    final caption = texts[4];
    expect(caption.dx, closeTo((400 - 8) / 2, 1e-6));
    expect(cell.dx, closeTo((400 - 8) / 2, 1e-6));
    expect(cell.dy, greaterThan(caption.dy));
  });

  test('página do body: fundo propagado e documento SVG', () {
    final r = _layout('<p>a</p>', css: '$_css body{background-color:#00ff00}');
    expect(
      ChapterColors.of(
        r.chapter.styled,
        tree: r.chapter.document.tree,
      ).pageBackground,
      0xFF00FF00,
    );
    expect(r.items<BoxDecorationItem>(), isEmpty);
  });

  group('Revisão 3: área degenerada', () {
    for (final width in [0.0, -5.0, double.nan, 1.0]) {
      test('contentWidth $width termina sem exceção', () {
        final r = _layout(
          '<p>abcd</p><p>${wordsForLines(2)}</p>',
          width: width,
        );
        expect(r.pages, hasLength(1));
      });
    }

    test('com 1 px, cada linha tem 1 caractere', () {
      final r = _layout('<p>abcd</p>', width: 1);
      final spans = r.page.positions;
      expect(spans, hasLength(4));
      for (final s in spans) {
        expect(s.end - s.start, 1);
      }
    });

    test('altura NaN ou 0 termina', () {
      for (final h in [double.nan, 0.0, -1.0]) {
        final r = _layout('<p>${wordsForLines(3)}</p>', height: h);
        expect(r.pages, isNotEmpty);
      }
    });
  });

  test('documento vazio → nenhuma página', () {
    final r = _layout('');
    expect(r.pages, isEmpty);
  });

  test('aninhamento profundo sem recursão', () {
    const depth = 3000;
    final r = _layout(
      '${'<div>' * depth}x${'</div>' * depth}'
      '${'<span style="display:inline-block">' * 300}y'
      '${'</span>' * 300}',
    );
    expect(r.items<TextLinesItem>().length, greaterThanOrEqualTo(2));
  });

  test('pathOf: caminho por índices de filhos', () {
    final c = chapter('<p>a</p><p>b<em>c</em></p>');
    final tree = c.document.tree;
    var em = -1;
    for (var n = 0; n < tree.nodeCount; n++) {
      if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == 'em') {
        em = n;
      }
    }
    final path = pathOf(tree, em);
    var n = tree.documentNode;
    for (final index in path) {
      n = tree.firstChildOf(n);
      for (var k = 0; k < index; k++) {
        n = tree.nextSiblingOf(n);
      }
    }
    expect(n, em);
    expect(pathOf(tree, tree.documentNode), isEmpty);
    expect(
      const DocumentPosition(
        1,
        5,
        2,
      ).compareTo(const DocumentPosition(1, 6, 0)),
      lessThan(0),
    );
  });
}

/// [FakeTextMeasurer] que conta as consultas de geometria dos parágrafos
/// e as de [MeasuredParagraph.paintedPlaceholderBoxes].
final class _QueryCounting implements TextMeasurer {
  final FakeTextMeasurer _inner = FakeTextMeasurer();
  int boxesFor = 0;
  int offsetAt = 0;
  int painted = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      _Counted(this, _inner.layout(spec, width));

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _Counted(this, _inner.relayout((previous as _Counted).inner, width));
}

final class _Counted implements MeasuredParagraph {
  _Counted(this.owner, this.inner);

  final _QueryCounting owner;
  final MeasuredParagraph inner;

  @override
  ParagraphSpec get spec => inner.spec;
  @override
  int offsetAt(double x, double y) {
    owner.offsetAt++;
    return inner.offsetAt(x, y);
  }

  @override
  List<LayoutRect> boxesFor(int start, int end) {
    owner.boxesFor++;
    return inner.boxesFor(start, end);
  }

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);
  @override
  double get width => inner.width;
  @override
  double get height => inner.height;
  @override
  int get lineCount => inner.lineCount;
  @override
  LineInfo lineAt(int index) => inner.lineAt(index);
  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes {
    owner.painted++;
    return inner.paintedPlaceholderBoxes;
  }

  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth;
  @override
  void dispose() => inner.dispose();
}
