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

  @override
  void drawRRect(RRect rrect, Paint paint) {
    rrects.add(rrect);
    paints.add(paint);
  }

  @override
  void drawRect(Rect rect, Paint paint) {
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

Image? _noImage(ImageItem _) => null;
void _ignore(Object _, int _) {}

void main() {
  setUpAll(loadRealFonts);

  const m = PageInsets(top: 30, right: 24, bottom: 30, left: 24);
  const strip = Rect.fromLTWH(0, 0, 400, 700);
  const dx = 24.0;
  const dy = 40.0;
  const image = ImageItem('a.png', LayoutRect(24, 120, 200, 100), 0);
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
      expect(rec.paints[i].color.a, inInclusiveRange(0.08, 0.16));
      expect(rec.paints[i].color.withValues(alpha: 1).toARGB32(), 0xFF202020);
    }
    // Imagem: retângulo cheio, mais claro.
    expect(rec.rects.single, const Rect.fromLTWH(24, 120, 200, 100));
    expect(rec.rectPaints.single.color.a, inInclusiveRange(0.03, 0.09));
    expect(rec.saves, 0, reason: 'save e restore pareados');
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
    expect(rec.paints.first.color.a, inInclusiveRange(0.08, 0.16));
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
