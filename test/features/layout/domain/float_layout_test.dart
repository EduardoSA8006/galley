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
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/b.png': ImageSize(100, 300),
  'OEBPS/text/c.png': ImageSize(150, 50),
  'OEBPS/text/d.png': ImageSize(400, 2000),
};

final class _Run {
  _Run(this.pages, this.sink);

  final List<PageContent> pages;
  final CollectingDiagnosticSink sink;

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
  return _Run(pages, sink);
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
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 1);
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
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 1);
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
