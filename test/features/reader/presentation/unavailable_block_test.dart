// Bloco de aviso do capítulo indisponível: textos, posição, limites, cores
// e o descarte dos parágrafos.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/painting/unavailable_block.dart';

import '../../../support/paint_fixture.dart';

const String _en = 'This chapter could not be opened.';
const String _pt = 'Não foi possível abrir este capítulo.';
const LayoutRect _page = LayoutRect(24, 24, 400, 576);

/// Um parágrafo no momento em que foi desenhado.
typedef _Drawn = ({
  ui.Paragraph paragraph,
  ui.Rect ink,
  int lines,
  bool cut,
  ui.TextDirection direction,
});

/// Canvas que registra o que o bloco desenha.
final class _Canvas implements ui.Canvas {
  final List<_Drawn> texts = [];
  final List<ui.Rect> circles = [];

  @override
  void drawParagraph(ui.Paragraph p, ui.Offset o) {
    // Pelas linhas: as caixas contam também o espaço do fim da linha.
    final lines = p.computeLineMetrics();
    final left = lines.map((l) => l.left).reduce(math.min);
    final right = lines.map((l) => l.left + l.width).reduce(math.max);
    texts.add((
      paragraph: p,
      ink: ui.Rect.fromLTRB(left, 0, right, p.height).shift(o),
      lines: p.numberOfLines,
      cut: p.didExceedMaxLines,
      direction: p.getBoxesForRange(0, 1 << 20).first.direction,
    ));
  }

  @override
  void drawCircle(ui.Offset c, double radius, ui.Paint paint) => circles.add(
    ui.Rect.fromCircle(center: c, radius: radius + paint.strokeWidth / 2),
  );

  @override
  int getSaveCount() => 1;

  @override
  void noSuchMethod(Invocation invocation) {}
}

_Canvas _paint(LayoutRect clip, {String? title, String message = _pt}) {
  final c = _Canvas();
  paintUnavailableBlock(
    c,
    clip,
    title: title,
    message: message,
    textColor: 0xFF000000,
    background: 0xFFFFFFFF,
  );
  return c;
}

PageContent _content({bool unavailable = true}) => PageContent(
  paragraphs: const [],
  items: const [],
  positions: const [],
  clip: _page,
  start: const DocumentPosition(1, 0, 0),
  unavailableSpine: unavailable ? 1 : null,
);

PagePaintContext _ctx({String? title, String message = _en}) =>
    PagePaintContext(
      fallbackBackground: kPaintBackground,
      fallbackText: kPaintText,
      imageOf: (_) => null,
      onItemError: (_, _) {},
      unavailableTitle: (_) => title,
      unavailableMessage: message,
    );

/// As cores (ARGB) de uma página pintada com o bloco.
Future<Set<int>> _colorsOf(int text, int background) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(ui.Color(background), ui.BlendMode.src);
  paintUnavailableBlock(
    canvas,
    _page,
    title: 'Título',
    message: _pt,
    textColor: text,
    background: background,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(448, 624);
  picture.dispose();
  final data = (await image.toByteData())!;
  image.dispose();
  return {
    for (var i = 0; i < data.lengthInBytes; i += 4)
      0xFF000000 | data.getUint32(i) >> 8,
  };
}

void main() {
  test('mensagem: pt e pt-BR → português; o resto e nenhum → inglês', () {
    expect(unavailableChapterMessage(const ui.Locale('pt')), _pt);
    expect(unavailableChapterMessage(const ui.Locale('pt', 'BR')), _pt);
    expect(unavailableChapterMessage(const ui.Locale('pt', 'PT')), _pt);
    expect(unavailableChapterMessage(const ui.Locale('en')), _en);
    expect(unavailableChapterMessage(const ui.Locale('fr')), _en);
    expect(unavailableChapterMessage(null), _en);
  });

  test('ícone, título e mensagem, nesta ordem, centrados no recorte', () {
    final c = _paint(_page, title: 'Capítulo 2');
    expect(c.texts, hasLength(2));
    final icon = c.circles.first;
    final [title, message] = c.texts;
    expect(icon.bottom, lessThan(title.ink.top));
    expect(title.ink.bottom, lessThan(message.ink.top));
    for (final r in [icon, title.ink, message.ink]) {
      expect(r.center.dx, closeTo(224, 1));
    }
    expect((icon.top + message.ink.bottom) / 2, closeTo(312, 1));
  });

  test('sem título (ou vazio): ícone e mensagem', () {
    for (final title in [null, '']) {
      final c = _paint(_page, title: title);
      expect(c.texts, hasLength(1));
      expect(c.circles, isNotEmpty);
      expect(
        (c.circles.first.top + c.texts.single.ink.bottom) / 2,
        closeTo(312, 1),
      );
    }
  });

  test('título longo: no máximo 3 linhas, com reticências', () {
    final c = _paint(_page, title: 'palavra ' * 60);
    expect(c.texts.first.lines, 3);
    expect(c.texts.first.cut, isTrue);
    // Uma palavra só, sem onde quebrar.
    final word = _paint(_page, title: 'x' * 400);
    expect(word.texts.first.lines, lessThanOrEqualTo(3));
    expect(word.texts.first.ink.width, lessThanOrEqualTo(400));
  });

  test('qualquer tamanho de página: nada passa do recorte, a mensagem é a '
      'última a sair, e nenhum parágrafo fica vivo', () {
    var full = 0;
    for (final w in [0.0, 1.0, 40.0, 90.0, 160.0, 320.0, 400.0]) {
      for (final h in [0.0, 1.0, 20.0, 30.0, 60.0, 100.0, 160.0, 576.0]) {
        for (final title in [null, 'Curto', 'palavra ' * 60]) {
          final c = _paint(LayoutRect(24, 10, w, h), title: title);
          final box = ui.Rect.fromLTWH(24, 10, w, h).inflate(0.5);
          final reason = '$w × $h, título ${title?.length}';
          for (final r in [...c.circles, for (final t in c.texts) t.ink]) {
            expect(r.top, greaterThanOrEqualTo(box.top), reason: reason);
            expect(r.bottom, lessThanOrEqualTo(box.bottom), reason: reason);
            expect(r.left, greaterThanOrEqualTo(box.left), reason: reason);
            expect(r.right, lessThanOrEqualTo(box.right), reason: reason);
          }
          for (final t in c.texts) {
            expect(t.paragraph.debugDisposed, isTrue, reason: reason);
          }
          if (w >= 40 && h >= 30) expect(c.texts, isNotEmpty, reason: reason);
          if (c.texts.length == 2 && c.circles.isNotEmpty) full++;
        }
      }
    }
    expect(full, greaterThan(0));
  });

  test('título em árabe sai da direita para a esquerda, a mensagem não', () {
    final c = _paint(_page, title: '«الفصل الثاني»');
    expect(c.texts.first.direction, ui.TextDirection.rtl);
    expect(c.texts.last.direction, ui.TextDirection.ltr);
    expect(c.texts.first.ink.center.dx, closeTo(224, 1));
  });

  test('cores: a mensagem na do texto, ícone e título a 60% dela sobre o '
      'fundo, no claro e no escuro', () async {
    final light = await _colorsOf(0xFF000000, 0xFFFFFFFF);
    expect(light, containsAll([0xFF000000, 0xFFFFFFFF, 0xFF666666]));
    final dark = await _colorsOf(0xFFFFFFFF, 0xFF000000);
    expect(dark, containsAll([0xFF000000, 0xFFFFFFFF, 0xFF999999]));
  });

  test('paintPage: a página indisponível recebe o bloco com o título do '
      'item dela; a vazia comum, nada', () {
    final asked = <int>[];
    void paint(PageContent page, _Canvas c) => paintPage(
      c,
      page,
      kPaintPageSize,
      buildAll(page, ChapterColors.empty()),
      ChapterColors.empty(),
      _ctx().copyWith(
        unavailableTitle: (s) {
          asked.add(s);
          return 'Capítulo 2';
        },
      ),
    );
    final block = _Canvas();
    paint(_content(), block);
    expect(block.texts, hasLength(2));
    expect(asked, [1]);
    final blank = _Canvas();
    paint(_content(unavailable: false), blank);
    expect(blank.texts, isEmpty);
    expect(blank.circles, isEmpty);
    expect(asked, [1]);
  });

  test('cache de Picture: outro texto regrava a página indisponível; o mesmo '
      'texto, não', () {
    final cache = PagePictureCache();
    addTearDown(cache.dispose);
    PageSnapshot snapshot(int spine, PageContent c) => PageSnapshot(
      key: PageKey(spine, 0, 0),
      colorGeneration: 0,
      content: c,
      colors: ChapterColors.empty(),
      paragraphs: buildAll(c, ChapterColors.empty()),
      pageSize: kPaintPageSize,
    );
    final s = snapshot(1, _content());
    // A gravação fora da tela não sabe o idioma do app.
    cache.prerecord(s, _ctx());
    expect(cache.recordCount, 1);
    final shown = _ctx(title: 'Capítulo 2', message: _pt);
    final picture = cache.pictureFor(s, shown);
    expect(cache.recordCount, 2);
    expect(cache.length, 1);
    expect(
      cache.pictureFor(s, _ctx(title: 'Capítulo 2', message: _pt)),
      same(picture),
    );
    expect(cache.recordCount, 2);
    // Guarda: a página comum não depende desses textos.
    final plain = snapshot(0, _content(unavailable: false));
    cache
      ..pictureFor(plain, _ctx())
      ..pictureFor(plain, shown);
    expect(cache.recordCount, 3);
  });
}
