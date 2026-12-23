// Esqueleto das linhas da rolagem (spec D3, Task 4.2): um retângulo
// arredondado por linha medida, na caixa dela; um retângulo cheio no lugar
// de cada imagem; sem o conteúdo, barras genéricas entre as margens. Nenhum
// `ui.Paragraph` é criado.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/scroll/strip_skeleton.dart';

import '../../../support/real_fonts.dart';
import '../../../support/time_guard.dart' show bestMicros;

/// Parágrafo medido em que só [lineCount] e [lineAt] respondem: qualquer
/// outro membro (o `spec`, de que um `ui.Paragraph` seria montado) lança.
final class _Lines implements MeasuredParagraph {
  _Lines(this.lines);

  final List<LineInfo> lines;

  @override
  int get lineCount => lines.length;

  @override
  LineInfo lineAt(int index) => lines[index];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('membro inesperado: ${invocation.memberName}');
}

/// Canvas que grava os retângulos (os arredondados e os cheios) e as tintas.
final class _RecordingCanvas implements Canvas {
  final List<RRect> rrects = [];
  final List<Paint> paints = [];
  final List<Rect> rects = [];
  final List<Paint> rectPaints = [];
  int saves = 0;

  /// As formas em ordem de pintura ([Rect] ou [RRect]).
  final List<Object> shapes = [];

  @override
  void drawRRect(RRect rrect, Paint paint) {
    shapes.add(rrect);
    rrects.add(rrect);
    paints.add(paint);
  }

  @override
  void drawRect(Rect rect, Paint paint) {
    shapes.add(rect);
    rects.add(rect);
    rectPaints.add(paint);
  }

  @override
  void save() => saves++;

  @override
  void restore() => saves--;

  @override
  void clipRect(
    Rect rect, {
    ClipOp clipOp = ClipOp.intersect,
    bool doAntiAlias = true,
  }) {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('chamada inesperada: ${invocation.memberName}');
}

LineInfo _line(int i, double left, double width) => LineInfo(
  start: i * 10,
  end: i * 10 + 10,
  top: i * 20.0,
  height: 20,
  baseline: i * 20.0 + 16,
  left: left,
  width: width,
  hardBreak: false,
);

const PagePaintContext _light = PagePaintContext(
  fallbackBackground: 0xFFFFFFFF,
  fallbackText: 0xFF202020,
  imageOf: _noImage,
  onItemError: _ignore,
);

/// A cor do texto de [theme] a [alpha] sobre o fundo dele, já misturada.
Color _over(PagePaintContext theme, double alpha) => Color.alphaBlend(
  Color(theme.fallbackText).withValues(alpha: alpha),
  Color(theme.fallbackBackground),
);

PagePaintContext _theme(int background, int text) => PagePaintContext(
  fallbackBackground: background,
  fallbackText: text,
  imageOf: _noImage,
  onItemError: _ignore,
);

/// Os pixels de [paint] sobre [background], na densidade [dpr].
Future<List<int>> _pixels(
  int background,
  double dpr,
  void Function(Canvas canvas) paint,
) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawPaint(Paint()..color = Color(background))
    ..scale(dpr);
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage((400 * dpr).round(), (300 * dpr).round());
  final data = (await image.toByteData())!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

Image? _noImage(ImageItem _) => null;
void _ignore(Object _, int _) {}

void main() {
  setUpAll(loadRealFonts);

  const m = PageInsets(top: 30, right: 24, bottom: 30, left: 24);
  const strip = Rect.fromLTWH(0, 0, 400, 700);
  const dx = 24.0;
  const dy = 40.0;
  const image = ImageItem('a.png', LayoutRect(24, 120, 200, 100), 0, node: 1);
  PageContent page(MeasuredParagraph p) => PageContent(
    paragraphs: [p],
    items: [const TextLinesItem(0, 0, 3, dx, dy), image],
    positions: const [],
    clip: const LayoutRect(24, 30, 352, 640),
    start: const DocumentPosition(0, 0, 0),
  );
  final content = page(
    _Lines([_line(0, 20, 300), _line(1, 0, 340), _line(2, 0, 120)]),
  );

  test('esqueleto exato: um rrect por linha, na caixa dela', () {
    final rec = _RecordingCanvas();
    paintStripSkeleton(
      rec,
      strip,
      content,
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    final rr = rec.rrects;
    expect(rr, hasLength(3));
    for (var i = 0; i < 3; i++) {
      final l = content.paragraphs[0].lineAt(i);
      expect(rr[i].left, closeTo(dx + l.left, 0.01));
      expect(rr[i].width, closeTo(l.width, 0.01));
      expect(rr[i].height / l.height, inInclusiveRange(0.5, 0.7));
      expect(
        rr[i].center.dy,
        inInclusiveRange(dy + l.top, dy + l.top + l.height),
      );
      expect(
        rec.paints[i].color,
        isSameColorAs(_over(_light, kSkeletonLineAlpha)),
      );
    }
    // Imagem: retângulo cheio, mais claro.
    expect(rec.rects.single, const Rect.fromLTWH(24, 120, 200, 100));
    expect(
      rec.rectPaints.single.color,
      isSameColorAs(_over(_light, kSkeletonImageAlpha)),
    );
    expect(kSkeletonImageAlpha, lessThan(kSkeletonLineAlpha));
    expect(rec.saves, 0, reason: 'save e restore pareados');
  });

  test('esqueleto exato: a região de uma tabela não pinta nada', () {
    void paint(Canvas canvas, List<PaintItem> more) => paintStripSkeleton(
      canvas,
      strip,
      PageContent(
        paragraphs: content.paragraphs,
        items: [...more, ...content.items],
        positions: const [],
        clip: content.clip,
        start: content.start,
      ),
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    final plain = _RecordingCanvas();
    final region = _RecordingCanvas();
    paint(plain, const []);
    paint(region, const [
      TableRegionItem(
        node: 1,
        rect: LayoutRect(24, 40, 300, 200),
        naturalWidth: 900,
        squeezed: false,
      ),
    ]);
    expect(region.rrects, plain.rrects);
    expect(region.rects, plain.rects);
  });

  test('esqueleto exato: a faixa deslocada leva as caixas junto', () {
    final rec = _RecordingCanvas();
    paintStripSkeleton(
      rec,
      strip.shift(const Offset(5, 1000)),
      content,
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    expect(rec.rrects.first.left, closeTo(5 + dx + 20, 0.01));
    expect(rec.rrects.first.top, greaterThanOrEqualTo(1000 + dy));
    expect(rec.rects.single, const Rect.fromLTWH(29, 1120, 200, 100));
  });

  test('esqueleto exato: linha fora da área de conteúdo fica de fora', () {
    final rec = _RecordingCanvas();
    // A 1ª linha acima do recorte (a linha cortada da faixa anterior).
    final cut = PageContent(
      paragraphs: [
        _Lines([_line(0, 0, 300), _line(1, 0, 300)]),
      ],
      items: const [TextLinesItem(0, 0, 2, 24, 0)],
      positions: const [],
      clip: const LayoutRect(24, 25, 352, 640),
      start: const DocumentPosition(0, 0, 0),
    );
    paintStripSkeleton(
      rec,
      strip,
      cut,
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    expect(rec.rrects, hasLength(1));
  });

  test('genérico: barras entre as margens; a 6ª de cada grupo com ~60% da '
      'largura', () {
    final rec = _RecordingCanvas();
    paintStripSkeleton(
      rec,
      strip,
      null,
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    final full = strip.width - m.left - m.right;
    expect(rec.rrects.length, greaterThan(12));
    expect(
      rec.rrects.every(
        (r) => r.left >= m.left && r.right <= strip.width - m.right,
      ),
      isTrue,
    );
    expect(rec.rrects[5].width / full, closeTo(0.6, 0.1));
    expect(rec.rrects[11].width / full, closeTo(0.6, 0.1));
    expect(rec.rrects[0].width, closeTo(full, 0.01));
    expect(rec.rrects[6].width, closeTo(full, 0.01));
    // Uma por linha, na altura de linha dada, dentro das margens de cima e
    // de baixo.
    expect(rec.rrects[1].top - rec.rrects[0].top, closeTo(20, 0.01));
    expect(rec.rrects.first.top, greaterThanOrEqualTo(m.top));
    expect(rec.rrects.last.bottom, lessThanOrEqualTo(strip.height - m.bottom));
    expect(rec.rrects[0].height / 20, inInclusiveRange(0.5, 0.7));
    expect(
      rec.paints.first.color,
      isSameColorAs(_over(_light, kSkeletonLineAlpha)),
    );
  });

  test('genérico RTL: a barra curta presa à direita', () {
    final ltr = _RecordingCanvas();
    final rtl = _RecordingCanvas();
    for (final (rec, dir) in [
      (ltr, TextDirection.ltr),
      (rtl, TextDirection.rtl),
    ]) {
      paintStripSkeleton(
        rec,
        strip,
        null,
        theme: _light,
        margins: m,
        lineHeight: 20,
        textDirection: dir,
      );
    }
    final right = strip.width - m.right;
    // Cheias: iguais nas duas direções.
    expect(rtl.rrects[0].left, closeTo(m.left, 0.01));
    expect(rtl.rrects[0].right, closeTo(right, 0.01));
    // A curta: à esquerda no LTR, à direita no RTL.
    expect(ltr.rrects[5].left, closeTo(m.left, 0.01));
    expect(rtl.rrects[5].right, closeTo(right, 0.01));
    expect(rtl.rrects[5].left, greaterThan(m.left + 1));
    expect(rtl.rrects[5].width, closeTo(ltr.rrects[5].width, 0.01));
  });

  test('esqueleto exato: linha alinhada à direita (medidor real) usa o '
      'left e a largura dela', () {
    final p = const FlutterTextMeasurer().layout(
      realParagraph('curta', align: TextAlignSpec.right),
      300,
    );
    addTearDown(p.dispose);
    final l = p.lineAt(0);
    expect(l.left, greaterThan(100), reason: 'controle: alinhada à direita');
    final rec = _RecordingCanvas();
    paintStripSkeleton(
      rec,
      strip,
      PageContent(
        paragraphs: [p],
        items: const [TextLinesItem(0, 0, 1, dx, dy)],
        positions: const [],
        clip: const LayoutRect(24, 30, 352, 640),
        start: const DocumentPosition(0, 0, 0),
      ),
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    final rr = rec.rrects.single;
    expect(rr.left, closeTo(dx + l.left, 0.01));
    expect(rr.width, closeTo(l.width, 0.01));
    expect(rr.right, closeTo(dx + 300, 1));
  });

  test('altura do genérico: a do corpo, não a de um título', () {
    LineInfo tall(int i) => LineInfo(
      start: i,
      end: i + 1,
      top: i * 40.0,
      height: 40,
      baseline: i * 40.0 + 32,
      left: 0,
      width: 300,
      hardBreak: false,
    );
    final titled = PageContent(
      paragraphs: [
        _Lines([tall(0), tall(1)]),
        _Lines([for (var i = 0; i < 5; i++) _line(i, 0, 340)]),
      ],
      items: const [
        TextLinesItem(0, 0, 2, 24, 30),
        TextLinesItem(1, 0, 5, 24, 120),
      ],
      positions: const [],
      clip: const LayoutRect(24, 30, 352, 640),
      start: const DocumentPosition(0, 0, 0),
    );
    expect(bodyLineHeightOf(titled), 20);
    expect(bodyLineHeightOf(content), 20);
  });

  // #117: uma barra translúcida faz o rasterizador misturar cada pixel dela
  // com o fundo em todo quadro composto, mesmo sem repintura. A cor já
  // misturada dá os mesmos pixels sem essa conta.
  group('cor já misturada ao fundo', () {
    const area = Rect.fromLTWH(0, 0, 400, 300);

    LineInfo box(
      double top,
      double height, {
      double left = 0,
      double w = 300,
    }) => LineInfo(
      start: 0,
      end: 1,
      top: top,
      height: height,
      baseline: top + height * 0.8,
      left: left,
      width: w,
      hardBreak: false,
    );

    PageContent of(List<LineInfo> lines, [List<PaintItem> more = const []]) =>
        PageContent(
          paragraphs: [_Lines(lines)],
          items: [TextLinesItem(0, 0, lines.length, 24, 10), ...more],
          positions: const [],
          clip: const LayoutRect(24, 0, 352, 300),
          start: const DocumentPosition(0, 0, 0),
        );

    final contents = <String, PageContent?>{
      'genérico': null,
      'exato': of([for (var i = 0; i < 8; i++) box(i * 23.7, 23.7)]),
      'imagem depois das linhas': of(
        [box(0, 24), box(24, 24)],
        const [ImageItem('a.png', LayoutRect(24, 80, 200, 100), 0, node: 1)],
      ),
      'imagem na linha': of(
        [box(0, 60), box(60, 24)],
        const [ImageItem('a.png', LayoutRect(100, 12, 40, 50), 0, node: 1)],
      ),
      'linhas sobrepostas': of([
        for (var i = 0; i < 8; i++) box(i * 9.3, 24, left: i * 5),
      ]),
      'linhas lado a lado': of([
        box(0, 24, w: 100),
        box(24, 24, w: 100),
        box(0, 24, left: 150, w: 100),
        box(24, 24, left: 150, w: 100),
      ]),
      'barras no mesmo pixel': of([box(0, 20), box(12.3, 20), box(24.9, 20)]),
    };

    void paint(Canvas c, PageContent? content, PagePaintContext theme) =>
        paintStripSkeleton(
          c,
          area.shift(const Offset(0, 0.37)),
          content,
          theme: theme,
          margins: const PageInsets(left: 24, right: 24),
          lineHeight: 23.7,
        );

    test('genérico e exato sem sobreposição: nenhuma tinta translúcida', () {
      for (final name in ['genérico', 'exato', 'imagem depois das linhas']) {
        final rec = _RecordingCanvas();
        paint(rec, contents[name], _light);
        expect(rec.shapes, isNotEmpty);
        expect(
          [...rec.paints, ...rec.rectPaints].where((p) => p.color.a < 1),
          isEmpty,
          reason: name,
        );
      }
    });

    test(
      'mesmos pixels da cor translúcida, em cada tema e densidade',
      () async {
        const themes = [
          (0xFFFFFFFF, 0xFF202020),
          (0xFFF4ECD8, 0xFF5B4636),
          (0xFF000000, 0xFFFFFFFF),
          (0xFF121212, 0xFFE0E0E0),
          (0xFF103050, 0xFFFFD0A0),
        ];
        for (final MapEntry(key: name, value: content) in contents.entries) {
          for (final (background, text) in themes) {
            final theme = _theme(background, text);
            for (final dpr in [1.0, 2.75]) {
              final rec = _RecordingCanvas();
              paint(rec, content, theme);
              final expected = await _pixels(background, dpr, (c) {
                final color = Color(text);
                for (final shape in rec.shapes) {
                  switch (shape) {
                    case final RRect r:
                      c.drawRRect(
                        r,
                        Paint()
                          ..color = color.withValues(alpha: kSkeletonLineAlpha),
                      );
                    case final Rect r:
                      c.drawRect(
                        r,
                        Paint()
                          ..color = color.withValues(
                            alpha: kSkeletonImageAlpha,
                          ),
                      );
                  }
                }
              });
              final actual = await _pixels(
                background,
                dpr,
                (c) => paint(c, content, theme),
              );
              var different = 0;
              for (var i = 0; i < expected.length; i++) {
                if (expected[i] != actual[i]) different++;
              }
              expect(
                different,
                0,
                reason: '$name, fundo ${background.toRadixString(16)}, $dpr×',
              );
            }
          }
        }
      },
    );

    test('tema de fundo translúcido: a cor continua a do texto a 12%', () {
      final rec = _RecordingCanvas();
      paint(rec, null, _theme(0x80FFFFFF, 0xFF202020));
      expect(
        rec.paints.first.color,
        isSameColorAs(
          const Color(0xFF202020).withValues(alpha: kSkeletonLineAlpha),
        ),
      );
    });
  });

  test('nenhum ui.Paragraph criado', () {
    final rec = _RecordingCanvas();
    // `_Lines` lança em tudo menos lineAt/lineCount (o `spec` de que um
    // parágrafo seria montado, inclusive).
    expect(
      () => paintStripSkeleton(
        rec,
        strip,
        content,
        theme: _light,
        margins: m,
        lineHeight: 20,
      ),
      returnsNormally,
    );
    expect(bodyLineHeightOf(content), 20);
  });

  test('custo: ≤ 0,1 ms por faixa (40 linhas)', () {
    final lines = [for (var i = 0; i < 40; i++) _line(i, 0, 340)];
    final dense = PageContent(
      paragraphs: [_Lines(lines)],
      items: const [TextLinesItem(0, 0, 40, 24, 30)],
      positions: const [],
      clip: const LayoutRect(24, 30, 352, 900),
      start: const DocumentPosition(0, 0, 0),
    );
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const runs = 200;
    void run() => paintStripSkeleton(
      canvas,
      strip,
      dense,
      theme: _light,
      margins: m,
      lineHeight: 20,
    );
    void batch() {
      for (var i = 0; i < runs; i++) {
        run();
      }
    }

    batch(); // aquece
    // O melhor de 10 lotes: a carga da máquina só soma tempo, e um pico
    // não pega todos; um custo maior de fato aparece em cada um.
    final perStrip = bestMicros(batch, runs: 10) / runs;
    recorder.endRecording().dispose();
    // ignore: avoid_print
    print('esqueleto: ${perStrip.toStringAsFixed(2)} µs por faixa');
    expect(perStrip, lessThanOrEqualTo(100));
  }, tags: 'timing');
}
