import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/float_layout.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/b.png': ImageSize(100, 300),
  'OEBPS/text/c.png': ImageSize(150, 50),
  'OEBPS/text/d.png': ImageSize(400, 2000),
  'OEBPS/text/i.png': ImageSize(230, 20),
};

final class _Run {
  _Run(this.pages, this.sink, this.colors);

  final List<PageContent> pages;
  final CollectingDiagnosticSink sink;

  /// Paleta do capítulo (os itens não têm cor).
  final ChapterColors colors;

  /// Fundo que [b] pinta (ARGB), ou `null`.
  int? background(BoxDecorationItem b) =>
      b.hasBackground ? colors.background(b.styleRef) : null;

  List<T> items<T extends PaintItem>([int page = 0]) =>
      pages[page].items.whereType<T>().toList();

  int count(String code) =>
      sink.diagnostics.where((d) => d.code == code).length;
}

_Run _layout(
  String body, {
  String css = _css,
  double height = double.infinity,
  double width = kTestContentWidth,
}) {
  final c = chapter(body, css: css);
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
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(10000), reason: 'o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return _Run(pages, sink, ChapterColors.of(c.styled, tree: c.document.tree));
}

/// Linhas de texto da página (um trecho por linha: um nó de texto só).
List<PositionSpan> _lines(PageContent page) =>
    page.positions.where((p) => p.end > p.start).toList()
      ..sort((a, b) => a.rect.top.compareTo(b.rect.top));

FloatBox _box({bool right = false}) => FloatBox(
  node: 1,
  style: -1,
  content: ImageBox(
    node: 1,
    style: -1,
    path: 'x',
    alt: null,
    inline: false,
    svgCover: false,
  ),
  right: right,
);

void main() {
  _fixRound1();
  _fixRound2();
  group('FloatContext', () {
    test('slot ao lado de left e right; clearY; faixa abaixo inteira', () {
      final f = FloatContext()
        ..place(_box(), 100, 100, 0, containerWidth: 400)
        ..place(_box(right: true), 100, 50, 0, containerWidth: 400);
      expect(f.slotAt(0, 19.2, 400), const LineSlot(100, 200));
      expect(f.slotAt(60, 19.2, 400), const LineSlot(100, 300));
      expect(f.slotAt(100, 19.2, 400), const LineSlot(0, 400));
      expect(f.clearY(CssKeywords.left), 100);
      expect(f.clearY(CssKeywords.right), 50);
      expect(f.clearY(CssKeywords.both), 100);
      expect(f.clearY(CssKeywords.none), double.negativeInfinity);
      expect(f.bandEnd(0, 10), 50);
    });

    test('borda de float com a folga comum (F-17): o mesmo resultado com '
        'a soma de ponto flutuante de um lado ou do outro da borda', () {
      final f = FloatContext()
        ..place(_box(), 100, 1194.4, 0, containerWidth: 400)
        ..place(_box(right: true), 100, 300, 1194.4, containerWidth: 400);
      // 1194.3999999999999 (pedaço grande) e 1194.4 (pedaço pequeno).
      const below = 1194.4 - 3e-13;
      expect(below, isNot(1194.4));
      expect(f.slotAt(below, 19.2, 400), f.slotAt(1194.4, 19.2, 400));
      expect(f.slotAt(below, 19.2, 400), const LineSlot(0, 300));
      expect(f.bandEnd(below, 19.2), f.bandEnd(1194.4, 19.2));
      // Uma linha que termina a menos da folga do topo do float de baixo
      // não o cruza.
      expect(
        f.slotAt(1194.4 - 19.2 + 1e-9, 19.2, 400),
        f.slotAt(1194.4 - 19.2, 19.2, 400),
      );
      // Uma faixa de altura ~0 no topo de um float ainda o cruza.
      expect(f.slotAt(1194.4, 0, 400), const LineSlot(0, 300));
    });

    test('slot em coordenadas do contêiner deslocado', () {
      final f = FloatContext()
        ..place(_box(), 100, 100, 0, containerLeft: 20, containerWidth: 300);
      expect(f.slotAt(0, 10, 300, containerLeft: 20), const LineSlot(100, 200));
      expect(f.slotAt(0, 10, 360, containerLeft: 0), const LineSlot(120, 240));
    });

    test('floats empilham lado a lado e descem quando não cabem', () {
      final f = FloatContext();
      final a = f.place(_box(), 150, 50, 0, containerWidth: 400);
      final b = f.place(_box(), 150, 50, 0, containerWidth: 400);
      final c = f.place(_box(), 150, 50, 0, containerWidth: 400);
      expect((a.left, a.top), (0, 0));
      expect((b.left, b.top), (150, 0));
      expect((c.left, c.top), (0, 50));
      // O topo nunca sobe acima do de um float anterior.
      final d = f.place(_box(right: true), 10, 10, 0, containerWidth: 400);
      expect(d.top, 50);
      expect(d.left, 390);
    });

    test('float mais largo que o contêiner fica abaixo dos que cruzam', () {
      final f = FloatContext()..place(_box(), 100, 40, 0, containerWidth: 400);
      final wide = f.place(_box(), 500, 10, 0, containerWidth: 400);
      expect((wide.left, wide.top), (0, 40));
      final wideRight = f.place(
        _box(right: true),
        500,
        10,
        0,
        containerWidth: 400,
      );
      expect((wideRight.left, wideRight.top), (0, 50));
    });

    test('fit: caixa que não cabe ao lado desce', () {
      final f = FloatContext()..place(_box(), 100, 100, 0, containerWidth: 400);
      expect(f.fit(0, 250, 50, containerWidth: 400), (
        y: 0.0,
        slot: const LineSlot(100, 300),
      ));
      expect(f.fit(0, 350, 50, containerWidth: 400), (
        y: 100.0,
        slot: const LineSlot(0, 400),
      ));
    });

    test('release poda os floats acima do piso', () {
      final f = FloatContext()..place(_box(), 100, 100, 0, containerWidth: 400);
      expect(f.isEmpty, isFalse);
      f.release(100);
      expect(f.isEmpty, isTrue);
      expect(f.slotAt(50, 10, 400), const LineSlot(0, 400));
    });

    test('muitos floats empilhados: posição e consulta seguem certas', () {
      final f = FloatContext();
      const n = 20000;
      for (var i = 0; i < n; i++) {
        final p = f.place(_box(), 400, 10, 0, containerWidth: 400);
        expect(p.top, i * 10.0);
      }
      // Texto depois deles desce faixa a faixa, podando o que passou.
      var y = 0.0;
      var steps = 0;
      while (f.slotAt(y, 19.2, 400).width < 16) {
        y = f.bandEnd(y, 19.2);
        f.release(y);
        steps++;
      }
      expect(y, n * 10.0);
      expect(steps, lessThanOrEqualTo(n));
      expect(f.isEmpty, isTrue);
    });

    test('entradas não finitas não lançam', () {
      final f = FloatContext()
        ..place(
          _box(),
          double.nan,
          double.infinity,
          double.nan,
          containerWidth: double.nan,
        );
      expect(f.slotAt(double.nan, double.nan, double.infinity).width, 0);
    });
  });

  group('texto contornando', () {
    test('float left 100×100: 6 linhas estreitas, depois largura cheia', () {
      final r = _layout(
        '<p><img style="float:left" src="a.png"/>${wordsForLines(10)}</p>',
      );
      final image = r.items<ImageItem>().single;
      expect(image.rect, const LayoutRectMatcher(0, 0, 100, 100));
      final lines = _lines(r.pages.single);
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (i <= 5) {
          expect(l.rect.left, 100, reason: 'linha $i');
          expect(l.rect.width, lessThanOrEqualTo(300), reason: 'linha $i');
          expect(l.end - l.start, lessThanOrEqualTo(38), reason: 'linha $i');
        } else if (i < lines.length - 1) {
          expect(l.rect.left, 0, reason: 'linha $i');
          expect(l.end - l.start, 50, reason: 'linha $i');
        }
      }
      // Nada perdido nem repetido.
      expect(lines.first.start, 0);
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].start, lines[i - 1].end);
      }
      expect(lines.last.end, wordsForLines(10).length);
    });

    test('left 100 e right 100: linhas entre eles com largura 200', () {
      final r = _layout(
        '<p><img style="float:left" src="a.png"/>'
        '<img style="float:right" src="a.png"/>${wordsForLines(4)}</p>',
      );
      final images = r.items<ImageItem>();
      expect(images[0].rect.left, 0);
      expect(images[1].rect.left, 300);
      final lines = _lines(r.pages.single);
      for (var i = 0; i <= 5; i++) {
        expect(lines[i].rect.left, 100, reason: 'linha $i');
        expect(lines[i].rect.width, lessThanOrEqualTo(200), reason: 'linha $i');
      }
      expect(lines[6].rect.left, 0);
    });

    test('clear:left desce para baixo do float', () {
      final r = _layout(
        '<img style="float:left" src="a.png"/><p style="clear:left">x</p>',
      );
      final line = _lines(r.pages.single).single;
      expect(line.rect.top, greaterThanOrEqualTo(100));
      expect(line.rect.left, 0);
    });

    test('clear:right não desce por float left', () {
      final r = _layout(
        '<img style="float:left" src="a.png"/><p style="clear:right">x</p>',
      );
      final line = _lines(r.pages.single).single;
      expect(line.rect.top, 0);
      expect(line.rect.left, 100);
    });

    test('três floats left de 150: o terceiro desce', () {
      final r = _layout(
        '<p><img style="float:left" src="c.png"/>'
        '<img style="float:left" src="c.png"/>'
        '<img style="float:left" src="c.png"/>x</p>',
      );
      final images = r.items<ImageItem>();
      expect(images.map((i) => (i.rect.left, i.rect.top)), [
        (0, 0),
        (150, 0),
        (0, 50),
      ]);
    });

    test('float de bloco: largura shrink-to-fit e margens', () {
      final r = _layout(
        '<div style="float:right;margin:0 10px;background-color:red">'
        'aaaa</div><p>${wordsForLines(1)}</p>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.left, 400 - 10 - 32);
      expect(box.rect.width, 32);
      final first = _lines(r.pages.single).first;
      expect(first.rect.left, 0);
      expect(first.rect.left + first.rect.width, lessThanOrEqualTo(400 - 52));
    });

    test('flow-root não se sobrepõe ao float: fica ao lado', () {
      final r = _layout(
        '<img style="float:left" src="a.png"/>'
        '<div style="display:flow-root;background-color:red">x</div>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.left, 100);
      expect(box.rect.width, 300);
      expect(box.rect.top, 0);
    });

    test('overflow:hidden de largura fixa que não cabe desce', () {
      final r = _layout(
        '<img style="float:left" src="a.png"/>'
        '<div style="overflow:hidden;width:350px;background-color:red">x'
        '</div>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.top, 100);
      expect(box.rect.left, 0);
    });

    test('imagem de bloco que não cabe ao lado desce', () {
      final r = _layout(
        '<img style="float:left" src="a.png"/>'
        '<img style="display:block" src="b.png"/>'
        '<img style="display:block;width:350px" src="a.png"/>',
      );
      final images = r.items<ImageItem>();
      expect((images[1].rect.left, images[1].rect.top), (100, 0));
      expect((images[2].rect.left, images[2].rect.top), (0, 300));
    });

    test('flow-root contém os seus floats', () {
      final r = _layout(
        '<div style="display:flow-root;background-color:red">'
        '<img style="float:left" src="a.png"/>x</div><p>y</p>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.height, 100);
      final lines = _lines(r.pages.single);
      expect(lines.last.rect.top, 100);
      expect(lines.last.rect.left, 0);
    });

    test('float dentro de inline-block fica no contexto dele', () {
      final r = _layout(
        '<p><span style="display:inline-block;width:200px">'
        '<img style="float:left" src="a.png"/>aaaa</span></p>'
        '<p>${wordsForLines(1)}</p>',
      );
      final lines = _lines(r.pages.single);
      // A linha do segundo parágrafo não contorna o float de dentro.
      expect(lines.last.rect.left, 0);
      expect(lines.last.end - lines.last.start, 49);
    });

    test('faixa estreita demais: a linha desce para baixo dos floats', () {
      final r = _layout(
        '<p><img style="float:left;width:200px;height:40px" src="a.png"/>'
        '<img style="float:right;width:195px;height:40px" src="a.png"/>'
        '${wordsForLines(1)}</p>',
      );
      final lines = _lines(r.pages.single);
      expect(lines.first.rect.top, 40);
      expect(lines.first.rect.left, 0);
    });
  });

  group('rtl', () {
    test('float:left num parágrafo rtl: texto encosta à direita', () {
      final r = _layout(
        '<p dir="rtl"><img style="float:left" src="a.png"/>'
        '${wordsForLines(2)}</p>',
      );
      expect(r.items<ImageItem>().single.rect.left, 0);
      final first = _lines(r.pages.single).first;
      expect(first.rect.left, greaterThanOrEqualTo(100));
      expect(first.rect.left + first.rect.width, closeTo(400, 8.01));
    });

    test('float:right num parágrafo rtl: texto termina antes dele', () {
      final r = _layout(
        '<p dir="rtl"><img style="float:right" src="a.png"/>'
        '${wordsForLines(2)}</p>',
      );
      expect(r.items<ImageItem>().single.rect.left, 300);
      final first = _lines(r.pages.single).first;
      expect(first.rect.left + first.rect.width, lessThanOrEqualTo(300));
    });

    test('inline-start num bloco rtl vai para a direita', () {
      final r = _layout(
        '<div dir="rtl"><img style="float:inline-start" src="a.png"/>'
        '<p>x</p></div>',
      );
      expect(r.items<ImageItem>().single.rect.left, 300);
    });
  });

  group('páginas', () {
    test('float que não cabe no resto da página vai para a próxima', () {
      final r = _layout(
        '<p style="line-height:20px">${wordsForLines(20)}</p>'
        '<p><img style="float:left" src="b.png"/>${wordsForLines(12)}</p>',
        height: 576,
      );
      expect(r.pages, hasLength(2));
      expect(r.items<ImageItem>(0), isEmpty);
      final image = r.items<ImageItem>(1).single;
      expect(image.rect, const LayoutRectMatcher(0, 0, 100, 300));
      // O texto seguinte continua na página atual, na largura cheia.
      final page1 = _lines(r.pages[0]).where((l) => l.rect.top >= 400);
      expect(page1, isNotEmpty);
      for (final l in page1) {
        expect(l.rect.left, 0);
        expect(l.end - l.start, 50);
      }
      // Na página seguinte, contorna o float.
      final page2 = _lines(r.pages[1]);
      expect(page2, isNotEmpty);
      for (final l in page2) {
        expect(l.rect.left, 100);
        expect(l.rect.width, lessThanOrEqualTo(300));
      }
      // Nada perdido nem repetido entre as páginas.
      final second = [...page1, ...page2];
      for (var i = 1; i < second.length; i++) {
        expect(second[i].start, second[i - 1].end);
      }
      expect(second.last.end, wordsForLines(12).length);
    });

    test('vários floats adiados ficam em ordem nas páginas seguintes', () {
      final r = _layout(
        '<p style="line-height:20px">${wordsForLines(20)}</p>'
        '<p><img style="float:left" src="b.png"/>'
        '<img style="float:left;width:350px;height:300px" src="b.png"/>'
        'x</p>',
        height: 576,
      );
      expect(r.pages, hasLength(3));
      expect(r.items<ImageItem>(1).single.rect.top, 0);
      expect(r.items<ImageItem>(2).single.rect.top, 0);
    });

    test('Revisão 2: float de 2000 px é cortado em páginas e termina', () {
      final r = _layout(
        '<div style="float:left;height:2000px;background-color:red">x</div>'
        '<p>${wordsForLines(3)}</p>',
        height: 576,
      );
      expect(r.pages.length, 4);
      // Partido entre páginas sem perder nada: `layout.contentLimited`, não
      // `oversizedContent` de faixa vazia (onda final A, T21b).
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
      expect(r.count(DiagnosticCodes.layoutContentLimited), 1);
      for (var i = 0; i < 4; i++) {
        expect(r.items<BoxDecorationItem>(i), hasLength(1), reason: 'pág. $i');
      }
      // A soma das fatias visíveis é a altura do float.
      var visible = 0.0;
      for (var i = 0; i < 4; i++) {
        final box = r.items<BoxDecorationItem>(i).single.rect;
        final top = box.top < 0 ? 0 : box.top;
        final bottom = box.top + box.height > 576 ? 576 : box.top + box.height;
        visible += bottom - top;
      }
      expect(visible, closeTo(2000, 1e-6));
    });

    test('Revisão 2: imagem 400×2000 em float é reduzida para 115,2×576', () {
      final r = _layout(
        '<p><img style="float:left" src="d.png"/>${wordsForLines(3)}</p>',
        height: 576,
      );
      final image = r.items<ImageItem>().single;
      expect(image.rect.width, closeTo(115.2, 1e-9));
      expect(image.rect.height, closeTo(576, 1e-9));
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
    });

    test('float enorme não gera milhões de páginas', () {
      final r = _layout(
        '<div style="float:left;height:100000000px">x</div><p>y</p>',
        height: 576,
      );
      expect(r.pages.length, lessThan(200));
      // O que passa do teto é só espaço vazio (sem fundo nem borda): nada
      // se perde, só `layout.contentLimited` (onda final A, T21b).
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
      expect(r.count(DiagnosticCodes.layoutContentLimited), 1);
    });

    test('muitos floats: sem laço, texto abaixo deles, tempo linear', () {
      const img = '<img style="float:left" src="a.png"/>';
      final sw = Stopwatch()..start();
      final small = _layout('<p>${img * 1000}x</p>');
      final t1 = sw.elapsedMicroseconds;
      sw.reset();
      final big = _layout('<p>${img * 4000}x</p>');
      final t4 = sw.elapsedMicroseconds;
      expect(_lines(small.pages.single).single.rect.top, 250 * 100);
      expect(_lines(big.pages.single).single.rect.top, 1000 * 100);
      // 4× os floats: longe de 16× (quadrático); folga para ruído.
      expect(t4, lessThan(10 * t1 + 200000), reason: '$t1 µs → $t4 µs');
    });

    test('muitos floats paginados: 20 por página, em ordem', () {
      const img = '<img style="float:left" src="a.png"/>';
      final r = _layout('<p>${img * 400}${wordsForLines(2)}</p>', height: 576);
      var count = 0;
      for (var i = 0; i < r.pages.length; i++) {
        final images = r.items<ImageItem>(i);
        count += images.length;
        for (final image in images) {
          expect(image.rect.top + image.rect.height, lessThanOrEqualTo(576));
        }
      }
      expect(count, 400);
      expect(r.pages.length, 20);
    });

    test('altura ilimitada: o float só é posto, a página o contém', () {
      final r = _layout(
        '<div style="float:left;height:2000px">x</div><p>y</p>',
      );
      expect(r.pages, hasLength(1));
      expect(r.pages.single.clip.height, 2000);
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
    });
  });
}

/// Soma, em todas as páginas, da parte visível (dentro de `[0, altura)`)
/// das decorações com o fundo [argb].
double _visible(_Run r, int argb, double height) {
  var visible = 0.0;
  for (var i = 0; i < r.pages.length; i++) {
    for (final b in r.items<BoxDecorationItem>(i)) {
      if (r.background(b) != argb) continue;
      final top = math.max(0.0, b.rect.top);
      final bottom = math.min(height, b.rect.top + b.rect.height);
      if (bottom > top) visible += bottom - top;
    }
  }
  return visible;
}

/// Retângulos (visíveis) com área em comum maior que um épsilon.
bool _overlap(LayoutRect a, LayoutRect b) =>
    math.min(a.left + a.width, b.left + b.width) - math.max(a.left, b.left) >
        0.01 &&
    math.min(a.top + a.height, b.top + b.height) - math.max(a.top, b.top) >
        0.01;

/// Nenhuma linha de texto nem imagem de bloco sobre um float (os floats
/// são as decorações com fundo em [floatColors] e as imagens com
/// [floatImageWidth] na página).
void _expectNoOverlap(
  _Run r,
  Set<int> floatColors, {
  double height = 576,
  Set<LayoutRect> Function(PageContent)? floatImages,
}) {
  for (var i = 0; i < r.pages.length; i++) {
    final page = r.pages[i];
    final floats = <LayoutRect>[
      for (final b in r.items<BoxDecorationItem>(i))
        if (floatColors.contains(r.background(b))) b.rect,
      ...?floatImages?.call(page),
    ];
    final content = <LayoutRect>[
      for (final l in _lines(page)) l.rect,
      for (final im in r.items<ImageItem>(i))
        if (!(floatImages?.call(page).contains(im.rect) ?? false)) im.rect,
    ];
    for (final f in floats) {
      final visible = LayoutRect(
        f.left,
        math.max(0.0, f.top),
        f.width,
        math.max(0.0, math.min(height, f.top + f.height) - math.max(0, f.top)),
      );
      for (final c in content) {
        expect(
          _overlap(visible, c),
          isFalse,
          reason: 'página $i: $c sobre o float $visible',
        );
      }
    }
  }
}

const int _red = 0xFFFF0000;

void _fixRound1() {
  group('fix round 1', () {
    const tall =
        '<div style="float:left;width:300px;height:1000px;'
        'background-color:red"></div>';

    test('C1: clear depois de float cortado — nenhuma fatia perdida', () {
      final r = _layout(
        '<div style="float:left;width:100px;height:1000px;'
        'background-color:red">x</div>'
        '<p>${wordsForLines(3)}</p>'
        '<p style="clear:both">${wordsForLines(3)}</p>',
        height: 576,
      );
      expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
    });

    test('C1: faixa estreita depois de float cortado', () {
      final r = _layout(
        '<div style="float:left;width:395px;height:1000px;'
        'background-color:red"></div><p>${wordsForLines(3)}</p>',
        height: 576,
      );
      expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
      _expectNoOverlap(r, {_red});
    });

    test('C1: imagem de bloco que desce para baixo do float cortado', () {
      final r = _layout(
        '$tall<img style="display:block;width:350px" src="a.png"/>',
        height: 576,
      );
      expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
      _expectNoOverlap(r, {_red});
    });

    test('C1: tabela que desce para baixo do float cortado', () {
      final r = _layout(
        '$tall<table style="width:350px"><tr><td>x</td></tr></table>',
        height: 576,
      );
      expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
      _expectNoOverlap(r, {_red});
    });

    test('C1: BFC que desce para baixo do float cortado', () {
      final r = _layout(
        '$tall<div style="overflow:hidden;width:350px">x</div>',
        height: 576,
      );
      expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
      _expectNoOverlap(r, {_red});
    });

    test('I1: float adiado dentro de BFC que fecha antes do corte', () {
      final r = _layout(
        '<p style="line-height:20px">${wordsForLines(20)}</p>'
        '<div style="overflow:hidden">'
        '<img style="float:left" src="b.png"/>x</div>'
        '<p>${wordsForLines(30)}</p>',
        height: 576,
      );
      final page = r.pages.indexWhere(
        (p) => r.items<ImageItem>(r.pages.indexOf(p)).isNotEmpty,
      );
      expect(page, greaterThan(0));
      final image = r.items<ImageItem>(page).single.rect;
      for (final l in _lines(r.pages[page])) {
        expect(_overlap(l.rect, image), isFalse, reason: '$l');
      }
    });

    test('I2: clear enxerga o float adiado', () {
      final r = _layout(
        '<p style="line-height:20px">${wordsForLines(20)}</p>'
        '<p><img style="float:left" src="b.png"/>x</p>'
        '<p style="clear:both">${wordsForLines(30)}</p>',
        height: 576,
      );
      final page = r.pages.indexWhere(
        (p) => p.items.whereType<ImageItem>().isNotEmpty,
      );
      expect(page, greaterThan(0));
      final image = r.items<ImageItem>(page).single.rect;
      for (var i = 0; i < r.pages.length; i++) {
        for (final l in _lines(r.pages[i])) {
          // Nenhuma linha contorna o float: todas na largura cheia.
          expect(l.rect.left, 0, reason: 'página $i: $l');
          if (i == page) expect(_overlap(l.rect, image), isFalse);
        }
      }
    });

    test('I3: float de 300 px numa área de 360 px — palavras não cabem', () {
      final word = List.filled(10, 'a').join();
      final r = _layout(
        '<p><img style="float:left;width:300px;height:100px" src="a.png"/>'
        '${List.filled(20, word).join(' ')}</p>',
        width: 360,
      );
      final lines = _lines(r.pages.single);
      expect(lines.first.rect.top, 100);
      for (final l in lines) {
        expect(l.rect.left, 0);
        // Nenhuma palavra partida.
        expect((l.end - l.start) % 11, anyOf(0, 10), reason: '$l');
      }
    });

    test('I3: palavras que cabem na faixa ficam ao lado', () {
      final r = _layout(
        '<p><img style="float:left;width:300px;height:100px" src="a.png"/>'
        '${wordsForLines(2)}</p>',
        width: 360,
      );
      final first = _lines(r.pages.single).first;
      expect(first.rect.top, 0);
      expect(first.rect.left, 300);
      expect(first.end - first.start, 5);
    });

    test('fuzz: floats altos, clear e BFC — sem sobreposição, sem fatia '
        'perdida, termina', () {
      final random = math.Random(9);
      for (var round = 0; round < 120; round++) {
        final heights = <int, double>{};
        final body = StringBuffer();
        final count = 2 + random.nextInt(7);
        for (var k = 0; k < count; k++) {
          switch (random.nextInt(5)) {
            case 0 || 1:
              final id = heights.length + 1;
              final h = 20.0 + random.nextInt(1500);
              heights[0xFF000000 | id] = h;
              body.write(
                '<div style="float:${random.nextBool() ? 'left' : 'right'};'
                'width:${50 + random.nextInt(200)}px;height:${h}px;'
                'background-color:rgb(0,0,$id)"></div>',
              );
            case 2:
              final clear = [
                'none',
                'left',
                'right',
                'both',
              ][random.nextInt(4)];
              body.write(
                '<p style="clear:$clear">'
                '${wordsForLines(1 + random.nextInt(8))}</p>',
              );
            case 3:
              body.write(
                '<div style="overflow:hidden">'
                '<p>${wordsForLines(1 + random.nextInt(4))}</p></div>',
              );
            default:
              body.write(
                '<img style="display:block;width:${100 + random.nextInt(250)}'
                'px" src="a.png"/>',
              );
          }
        }
        final source = body.toString();
        final r = _layout(source, height: 576);
        for (final entry in heights.entries) {
          expect(
            _visible(r, entry.key, 576),
            closeTo(entry.value, 1e-6),
            reason: 'rodada $round: $source',
          );
        }
        _expectNoOverlap(r, heights.keys.toSet());
      }
    });
  });
}

/// Floats de fundo `rgb(0,0,n)` visíveis em cada página: nenhum sobre
/// outro.
void _expectFloatsApart(_Run r, Set<int> colors) {
  for (var i = 0; i < r.pages.length; i++) {
    final floats = [
      for (final b in r.items<BoxDecorationItem>(i))
        if (colors.contains(r.background(b)))
          LayoutRect(
            b.rect.left,
            math.max(0.0, b.rect.top),
            b.rect.width,
            math.max(
              0.0,
              math.min(576, b.rect.top + b.rect.height) -
                  math.max(0.0, b.rect.top),
            ),
          ),
      for (final im in r.items<ImageItem>(i)) im.rect,
    ];
    for (var a = 0; a < floats.length; a++) {
      for (var b = a + 1; b < floats.length; b++) {
        expect(
          _overlap(floats[a], floats[b]),
          isFalse,
          reason: 'página $i: ${floats[a]} e ${floats[b]}',
        );
      }
    }
  }
}

/// (página, topo) do primeiro item que satisfaz [test], para ordenar no
/// fluxo.
(int, double) _where(_Run r, bool Function(PageContent, Object) test) {
  for (var i = 0; i < r.pages.length; i++) {
    final page = r.pages[i];
    for (final l in _lines(page)) {
      if (test(page, l)) return (i, l.rect.top);
    }
    for (final im in page.items.whereType<ImageItem>()) {
      if (test(page, im)) return (i, im.rect.top);
    }
  }
  return (-1, 0);
}

void _fixRound2() {
  group('fix round 2', () {
    const blue1 = 0xFF000001;
    const blue2 = 0xFF000002;

    test('N1: BFC com clear descarrega o adiado com as páginas do meio', () {
      final r = _layout(
        '<div style="float:right;width:95px;height:1296px;'
        'background-color:rgb(0,0,1)"></div>'
        '<div style="overflow:hidden;clear:both">'
        '<div style="float:left;width:266px;height:977px;'
        'background-color:rgb(0,0,2)"></div></div>',
        height: 576,
      );
      expect(_visible(r, blue1, 576), closeTo(1296, 1e-6));
      expect(_visible(r, blue2, 576), closeTo(977, 1e-6));
      _expectFloatsApart(r, {blue1, blue2});
    });

    for (final (name, open, close) in const [
      ('p com clear', '<p style="clear:left">', '</p>'),
      ('BFC com clear', '<div style="overflow:hidden;clear:left">', '</div>'),
    ]) {
      test('N2: float adiado não sobe acima do seu bloco ($name)', () {
        final r = _layout(
          '<div style="float:left;width:300px;height:1000px;'
          'background-color:red"></div>'
          '$open<img style="float:right" src="b.png"/>texto$close',
          height: 576,
        );
        final text = _where(r, (_, o) => o is PositionSpan);
        final image = _where(r, (_, o) => o is ImageItem);
        expect(text.$1, greaterThanOrEqualTo(0));
        expect(image.$1, greaterThanOrEqualTo(0));
        // O float fica na página do texto (ou depois), não acima dele.
        expect(
          image.$1 > text.$1 || (image.$1 == text.$1 && image.$2 >= text.$2),
          isTrue,
          reason: 'texto $text, float $image',
        );
        expect(_visible(r, _red, 576), closeTo(1000, 1e-6));
        _expectNoOverlap(r, {_red});
      });
    }

    test('I1: BFC com clear:left também descarrega adiado à direita', () {
      final r = _layout(
        '<p style="line-height:20px">${wordsForLines(20)}</p>'
        '<div style="float:right;width:200px;height:300px;'
        'background-color:rgb(0,0,1)"></div>'
        '<div style="overflow:hidden;clear:left">'
        '<div style="float:right;width:150px;height:100px;'
        'background-color:rgb(0,0,2)"></div>x</div>',
        height: 576,
      );
      expect(_visible(r, blue1, 576), closeTo(300, 1e-6));
      expect(_visible(r, blue2, 576), closeTo(100, 1e-6));
      _expectFloatsApart(r, {blue1, blue2});
      _expectNoOverlap(r, {blue1, blue2});
    });

    test('I3: átomo em linha mais largo que a faixa desce do float', () {
      final r = _layout(
        '<p><img style="float:right" src="c.png"/>aaaa aaaa'
        '<img src="i.png"/></p>',
        width: 340,
      );
      final images = r.items<ImageItem>();
      final float = images.firstWhere((i) => i.rect.width == 150).rect;
      final atom = images.firstWhere((i) => i.rect.width == 230).rect;
      expect(_overlap(float, atom), isFalse, reason: '$atom sobre $float');
      expect(atom.top, greaterThanOrEqualTo(50));
    });
  });
}

/// Compara um [LayoutRect] por valor (com tolerância).
final class LayoutRectMatcher extends Matcher {
  const LayoutRectMatcher(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;

  @override
  bool matches(Object? item, Map<dynamic, dynamic> matchState) =>
      item is LayoutRect &&
      (item.left - left).abs() < 1e-6 &&
      (item.top - top).abs() < 1e-6 &&
      (item.width - width).abs() < 1e-6 &&
      (item.height - height).abs() < 1e-6;

  @override
  Description describe(Description description) =>
      description.add('LayoutRect($left, $top, $width, $height)');
}
