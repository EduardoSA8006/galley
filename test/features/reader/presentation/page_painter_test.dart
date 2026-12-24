// Pintor de página (SP6, Task 14): parágrafo de pintura montado do medido
// (justificado, com a paleta do capítulo, inclusive nos pedaços remontados
// do hífen e nos marcadores), montagem por fatias com orçamento, queda do
// `justify` quando as quebras divergem, deslocamento pelas margens e falha
// de um item sem derrubar a página. Medidor real com as fontes de
// `test/fixtures/fonts/`.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _pt =
    'Era um dia extraordinariamente de sol, um extraordinariamente bonito '
    'momento. A responsabilidade internacional das telecomunicações exige '
    'uma interpretação constitucionalmente cuidadosa dos procedimentos '
    'administrativos, sobretudo quando as circunstâncias são '
    'extraordinariamente desfavoráveis.';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0}';

const double _margin = 24;

/// Fábrica que registra as chamadas e delega à real (ou a [build]).
final class _Recording implements PaintParagraphFactory {
  _Recording({this.clock, this.microsPerChar = 0, this.narrowJustify = false});

  final FakeClock? clock;
  final int microsPerChar;

  /// Monta o `justify` numa largura menor: quebras diferentes do medido.
  final bool narrowJustify;

  final List<bool> justifyCalls = [];
  final List<ui.Paragraph> built = [];

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    clock?.advance(spec.text.length * microsPerChar);
    justifyCalls.add(justify);
    final p = const FlutterPaintParagraphFactory().build(
      spec,
      justify && narrowJustify ? width * 0.7 : width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
    built.add(p);
    return p;
  }
}

/// Os itens de texto de [page].
List<TextLinesItem> _texts(PageContent page) => [
  for (final i in page.items)
    if (i is TextLinesItem) i,
];

/// O item do pedaço remontado de uma linha hifenizada (texto terminado em
/// `-`).
TextLinesItem _hyphenated(PageContent page) => _texts(page)
    .firstWhere((i) => page.paragraphs[i.paragraph].spec.text.endsWith('-'));

/// Faixa da linha [line] do item [item] (itens já em coordenadas da
/// página: o paginador desloca pelas margens).
ui.Rect _lineBand(PageContent page, TextLinesItem item, int line) {
  final l = page.paragraphs[item.paragraph].lineAt(line);
  return ui.Rect.fromLTWH(0, item.dy + l.top, kPaintPageSize.width, l.height);
}

/// Borda direita da tinta (último pixel com tinta + 1) em [rect], ou −1.
int _inkRight(Pixels px, ui.Rect rect, int background) {
  var right = -1;
  for (final (x, _) in px.inkIn(rect, background)) {
    if (x + 1 > right) right = x + 1;
  }
  return right;
}

const ReaderPreferences _light = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFFFFFFFF, text: 0xFFCC0000, link: 0xFF0000CC),
  ),
);

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFF000000, text: 0xFF00CC00, link: 0xFF8888FF),
  ),
);

void main() {
  setUpAll(loadRealFonts);

  test('justify: linhas não finais terminam na borda (300 px), a última '
      'não; nenhuma queda', () async {
    final c = chapter(
      '<p lang="pt">$_pt $_pt</p>',
      css: '$_base p{margin-right:100px; text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final colors = colorsOf(c);
    var fallbacks = 0;
    final paragraphs = buildAll(
      page,
      colors,
      onJustifyFallback: (_) => fallbacks++,
    );
    addTearDown(paragraphs.dispose);
    final image = await paintToImage(page, paragraphs, colors);
    addTearDown(image.dispose);
    final px = await Pixels.of(image);
    const edge = _margin + 300;
    final items = _texts(page);
    var lines = 0;
    var finals = 0;
    for (final item in items) {
      final m = page.paragraphs[item.paragraph];
      for (var i = item.firstLine; i < item.firstLine + item.lineCount; i++) {
        final l = m.lineAt(i);
        lines++;
        // Só a faixa do olho das letras (acima da linha de base): sem as
        // descendentes da linha de cima.
        final band = ui.Rect.fromLTRB(
          0,
          item.dy + l.baseline - 8,
          kPaintPageSize.width,
          item.dy + l.baseline,
        );
        final right = _inkRight(px, band, kPaintBackground);
        final last = identical(item, items.last) && i == m.lineCount - 1;
        // Uma linha de uma palavra só não tem onde esticar (como no CSS).
        final words = m.spec.text.substring(l.start, l.end).trim();
        if (!last && !words.contains(' ')) continue;
        if (!last) {
          // A tinta é a do pixel: por dentro, o lado direito do último
          // glifo (≈ 1 px na Noto Serif de 18 px) fica entre ela e o
          // avanço, que é o que encosta na borda.
          expect(right, lessThanOrEqualTo(edge + 0.5), reason: '$item, $i');
          expect(right, greaterThanOrEqualTo(edge - 1.5), reason: '$item, $i');
        } else {
          finals++;
          expect(right, lessThan(edge - 10), reason: 'última linha');
        }
      }
    }
    expect(lines, greaterThan(10));
    expect(finals, 1);
    expect(fallbacks, 0);
  });

  test('hífen: nenhuma tinta à direita da borda (202,93 px); a faixa da '
      'linha remontada é só a do pedaço remontado', () async {
    const slot = 202.93;
    final c = chapter(
      '<p lang="pt">$_pt</p>',
      css:
          '$_base p{margin-right:${400 - slot}px; text-align:justify; '
          'hyphens:auto}',
    );
    final page = (await realPages(c)).first;
    final colors = colorsOf(c);
    var fallbacks = 0;
    final paragraphs = buildAll(
      page,
      colors,
      onJustifyFallback: (_) => fallbacks++,
    );
    addTearDown(paragraphs.dispose);
    final image = await paintToImage(page, paragraphs, colors);
    addTearDown(image.dispose);
    final px = await Pixels.of(image);
    final right = _inkRight(
      px,
      const ui.Rect.fromLTWH(0, 0, 448, 624),
      kPaintBackground,
    );
    expect(right, lessThanOrEqualTo(_margin + slot + 0.5));
    expect(right, greaterThan(_margin + slot - 8), reason: 'há tinta perto');
    expect(fallbacks, 0);

    // Só o pedaço remontado, no mesmo lugar.
    final hyphen = _hyphenated(page);
    final alone = PageContent(
      paragraphs: page.paragraphs,
      items: [hyphen],
      positions: const [],
      clip: page.clip,
      start: page.start,
    );
    final aloneImage = await paintToImage(alone, paragraphs, colors);
    addTearDown(aloneImage.dispose);
    final alonePx = await Pixels.of(aloneImage);
    final band = _lineBand(page, hyphen, 0);
    expect(px.inkIn(band, kPaintBackground), isNotEmpty);
    for (var y = band.top.ceil(); y < band.bottom.floor(); y++) {
      for (var x = 0; x < 448; x++) {
        expect(px.at(x, y), alonePx.at(x, y), reason: '($x, $y)');
      }
    }
  });

  test('cor (N4): a mesma página com a paleta clara e a escura, inclusive '
      'na linha hifenizada e no marcador', () async {
    const body = '<p lang="pt">$_pt</p><ul><li>item</li></ul>';
    const css =
        '$_base p{margin-right:197.07px; text-align:justify; hyphens:auto}';
    final light = chapter(body, css: css, prefs: _light);
    final dark = chapter(body, css: css, prefs: _dark);
    final page = (await realPages(light)).first;
    final lightColors = colorsOf(light);
    final darkColors = ChapterColors.remap(
      light.styled,
      dark.styled,
      tree: light.document.tree,
    );
    final hyphen = _hyphenated(page);
    final marker = page.items.whereType<ListMarkerItem>().single;
    final hyphenBand = _lineBand(page, hyphen, 0);
    final markerBand = ui.Rect.fromLTWH(marker.x, marker.baseline - 14, 30, 14);
    for (final (colors, text, other, bg) in [
      (lightColors, 0xFFCC0000, 0xFF00CC00, 0xFFFFFFFF),
      (darkColors, 0xFF00CC00, 0xFFCC0000, 0xFF000000),
    ]) {
      final image = await renderPage(page, colors);
      addTearDown(image.dispose);
      final px = await Pixels.of(image);
      expect(px.at(2, 2), bg, reason: 'fundo da página');
      for (final (name, band) in [
        ('hífen', hyphenBand),
        ('marcador', markerBand),
        ('página', const ui.Rect.fromLTWH(0, 0, 448, 624)),
      ]) {
        expect(px.count(band, text), greaterThan(3), reason: name);
        expect(px.count(band, other), 0, reason: name);
      }
    }
  });

  test('orçamento: cada step(4000) ≤ 4.000 µs, salvo um parágrafo que '
      'sozinho passa (roda só); done no fim', () async {
    final short = [for (var i = 0; i < 8; i++) '<p>Parágrafo curto $i.</p>'];
    final c = chapter(
      '${short.take(4).join()}<p>${'palavra ' * 80}</p>${short.skip(4).join()}',
      css: _base,
    );
    final page = (await realPages(c)).first;
    final clock = FakeClock();
    final factory = _Recording(clock: clock, microsPerChar: 10);
    final b = PagePaintParagraphsBuilder(
      page,
      colorsOf(c),
      fallbackText: kPaintText,
      factory: factory,
      clock: clock,
    );
    addTearDown(b.dispose);
    var steps = 0;
    var alone = 0;
    var many = 0;
    while (!b.done) {
      final t0 = clock.elapsedMicros;
      final n0 = factory.built.length;
      b.step(4000);
      steps++;
      final spent = clock.elapsedMicros - t0;
      final built = factory.built.length - n0;
      expect(built, greaterThan(0));
      if (spent > 4000) {
        expect(built, 1, reason: 'passo $steps: só o parágrafo grande');
        alone++;
      } else if (built > 1) {
        many++;
      }
      expect(steps, lessThan(100));
    }
    expect(alone, 1);
    expect(many, greaterThan(0));
    expect(factory.built.length, _texts(page).length);
    final result = b.result;
    addTearDown(result.dispose);
  });

  test('queda: quebras diferentes → parágrafo start e o callback, uma '
      'chamada por página (2 páginas do mesmo capítulo → 2)', () async {
    final c = chapter('<p>x</p>', css: _base);
    final measured = const FlutterTextMeasurer().layout(
      realParagraph('$_pt $_pt', align: TextAlignSpec.justify),
      300,
    );
    addTearDown(measured.dispose);
    final n = measured.lineCount;
    expect(n, greaterThan(4));
    final half = n ~/ 2;
    final pages = [
      for (final (first, count) in [(0, half), (half, n - half)])
        PageContent(
          paragraphs: [measured],
          items: [TextLinesItem(0, first, count, 24, 24)],
          positions: const [],
          clip: const LayoutRect(24, 24, 400, 576),
          start: const DocumentPosition(3, 0, 0),
        ),
    ];
    final spines = <int>[];
    for (final page in pages) {
      final factory = _Recording(narrowJustify: true);
      final paragraphs = buildAll(
        page,
        colorsOf(c),
        factory: factory,
        onJustifyFallback: spines.add,
      );
      addTearDown(paragraphs.dispose);
      expect(factory.justifyCalls, [true, false]);
      // O que ficou é o `start`: as quebras são as do medido.
      expect(factory.built.last.computeLineMetrics().length, n);
      expect(factory.built.first.debugDisposed, isTrue);
    }
    expect(spines, [3, 3]);

    // Com a fábrica real, as quebras batem: nenhuma queda.
    buildAll(pages.first, colorsOf(c), onJustifyFallback: spines.add).dispose();
    expect(spines, [3, 3]);
  });

  test('texto e marcador sem estilo (styleRef −1, layout simples) pintam '
      'com a cor do tema, não preto, no tema escuro', () async {
    final dark = chapter('<p>x</p>', css: _base, prefs: _dark);
    final colors = colorsOf(dark);
    expect(colors.pageBackground, 0xFF000000);
    final measured = const FlutterTextMeasurer().layout(
      realParagraph('Texto sem estilo na paleta.'),
      400,
    );
    addTearDown(measured.dispose);
    expect(measured.spec.baseStyle.styleRef, -1);
    final page = PageContent(
      paragraphs: [measured],
      items: [
        const TextLinesItem(0, 0, 1, 24, 24),
        ListMarkerItem('3.', -1, 24, 100, textStyle: realStyle()),
      ],
      positions: const [],
      clip: const LayoutRect(24, 24, 400, 576),
      start: const DocumentPosition(0, 0, 0),
    );
    const theme = 0xFF00CC00;
    final paragraphs = buildAll(page, colors, fallbackText: theme);
    addTearDown(paragraphs.dispose);
    final image = await paintToImage(page, paragraphs, colors);
    addTearDown(image.dispose);
    final px = await Pixels.of(image);
    const text = ui.Rect.fromLTWH(0, 24, 448, 30);
    const marker = ui.Rect.fromLTWH(24, 84, 30, 18);
    for (final (name, band) in [('texto', text), ('marcador', marker)]) {
      expect(px.count(band, theme), greaterThan(3), reason: name);
    }
    // Nenhum pixel preto de glifo: o fundo é preto, então o texto preto
    // seria invisível; confere-se que toda a tinta é da cor do tema.
    for (final (x, y) in px.inkIn(text, 0xFF000000)) {
      final c = px.at(x, y);
      expect(c >> 16 & 0xFF, 0, reason: '($x, $y) sem vermelho');
      expect(c & 0xFF, 0, reason: '($x, $y) sem azul');
    }
  });

  test('callback de queda que lança não vaza o parágrafo; onItemError que '
      'lança não sai de paintPage', () async {
    final c = chapter('<p>x</p>', css: _base);
    final measured = const FlutterTextMeasurer().layout(
      realParagraph('$_pt $_pt', align: TextAlignSpec.justify),
      300,
    );
    addTearDown(measured.dispose);
    final page = PageContent(
      paragraphs: [measured],
      items: [TextLinesItem(0, 0, measured.lineCount, 24, 24)],
      positions: const [],
      clip: const LayoutRect(24, 24, 400, 576),
      start: const DocumentPosition(0, 0, 0),
    );
    final factory = _Recording(narrowJustify: true);
    final paragraphs = buildAll(
      page,
      colorsOf(c),
      factory: factory,
      onJustifyFallback: (_) => throw StateError('callback'),
    );
    addTearDown(paragraphs.dispose);
    expect(factory.built.length, 2);
    expect(factory.built.every((p) => p.debugDisposed), isTrue);
    var calls = 0;
    final image = await paintToImage(
      page,
      paragraphs,
      colorsOf(c),
      onItemError: (e, i) {
        calls++;
        expect(e, isStateError);
        throw StateError('quem reporta falhou');
      },
    );
    addTearDown(image.dispose);
    expect(calls, 1);
    final px = await Pixels.of(image);
    expect(px.at(2, 2), kPaintBackground);
  });

  test('decoração em (0, 0) do conteúdo aparece em (24, 24)', () async {
    final c = chapter(
      '<div style="background:#0000ff; width:10px; height:10px"></div>',
      css: _base,
    );
    final page = (await realPages(c)).first;
    expect(page.items.whereType<BoxDecorationItem>(), isNotEmpty);
    final image = await renderPage(page, colorsOf(c));
    addTearDown(image.dispose);
    final px = await Pixels.of(image);
    expect(px.at(24, 24), 0xFF0000FF);
    expect(px.at(33, 33), 0xFF0000FF);
    expect(px.at(23, 23), kPaintBackground);
    expect(px.at(34, 34), kPaintBackground);
  });

  test('a região de uma tabela não pinta nada', () async {
    final c = chapter('<p>x</p>', css: _base);
    final image = await renderPage(
      PageContent(
        paragraphs: const [],
        items: const [
          TableRegionItem(
            node: 1,
            rect: LayoutRect(24, 24, 200, 200),
            naturalWidth: 900,
            squeezed: true,
          ),
        ],
        positions: const [],
        clip: const LayoutRect(24, 24, 400, 576),
        start: const DocumentPosition(0, 0, 0),
      ),
      colorsOf(c),
    );
    addTearDown(image.dispose);
    final px = await Pixels.of(image);
    expect(
      px.inkIn(const ui.Rect.fromLTWH(0, 0, 448, 624), kPaintBackground),
      isEmpty,
    );
  });

  group('imagem', () {
    PageContent imagePage(int fit) => PageContent(
      paragraphs: const [],
      items: [
        ImageItem(
          'OEBPS/a.png',
          const LayoutRect(24, 24, 50, 50),
          fit,
          node: 1,
        ),
      ],
      positions: const [],
      clip: const LayoutRect(24, 24, 400, 576),
      start: const DocumentPosition(0, 0, 0),
    );

    test('imageOf null deixa o fundo', () async {
      final c = chapter('<p>x</p>', css: _base);
      final image = await renderPage(
        imagePage(CssKeywords.contain),
        colorsOf(c),
      );
      addTearDown(image.dispose);
      final px = await Pixels.of(image);
      expect(
        px.inkIn(const ui.Rect.fromLTWH(0, 0, 448, 624), kPaintBackground),
        isEmpty,
      );
    });

    test('contain: 10 × 20 numa caixa 50 × 50 → 25 × 50 centrada', () async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(
        const ui.Rect.fromLTWH(0, 0, 10, 20),
        ui.Paint()..color = const ui.Color(0xFFFF0000),
      );
      final picture = recorder.endRecording();
      final red = await picture.toImage(10, 20);
      picture.dispose();
      addTearDown(red.dispose);
      final c = chapter('<p>x</p>', css: _base);
      final image = await renderPage(
        imagePage(CssKeywords.contain),
        colorsOf(c),
        imageOf: (_) => red,
      );
      addTearDown(image.dispose);
      final px = await Pixels.of(image);
      // Caixa (24, 24)–(74, 74); imagem em x 36,5–61,5.
      expect(px.at(49, 49), 0xFFFF0000);
      expect(px.at(38, 26), 0xFFFF0000);
      expect(px.at(30, 49), kPaintBackground);
      expect(px.at(68, 49), kPaintBackground);
    });
  });

  test('falha: parágrafo descartado de propósito → onItemError uma vez, os '
      'outros itens pintados, nada sai de paintPage', () async {
    final c = chapter(
      '<p>Primeiro parágrafo.</p><p>Segundo parágrafo.</p>',
      css: _base,
    );
    final page = (await realPages(c)).first;
    final texts = _texts(page);
    expect(texts.length, 2);
    final factory = _Recording();
    final paragraphs = buildAll(page, colorsOf(c), factory: factory);
    expect(factory.built.length, 2);
    // Só detectado em debug (o `assert` de `drawParagraph`; os testes rodam
    // com asserts): em release não há essa conferência.
    factory.built.first.dispose();
    // Os outros são liberados à mão (o descartado não pode ser de novo).
    addTearDown(() => factory.built.last.dispose());
    final errors = <(Object, int)>[];
    final image = await paintToImage(
      page,
      paragraphs,
      colorsOf(c),
      onItemError: (e, i) => errors.add((e, i)),
    );
    addTearDown(image.dispose);
    expect(errors.length, 1);
    expect(errors.single.$2, page.items.indexOf(texts.first));
    final px = await Pixels.of(image);
    final second = texts.last;
    final l = page.paragraphs[second.paragraph].lineAt(0);
    expect(
      px.inkIn(
        ui.Rect.fromLTWH(0, second.dy + l.top, 448, l.height),
        kPaintBackground,
      ),
      isNotEmpty,
    );
  });

  test('construtor: dispose sem entregar o resultado libera; result antes '
      'de done lança', () async {
    final c = chapter('<p>a</p><p>b</p>', css: _base);
    final page = (await realPages(c)).first;
    final factory = _Recording();
    final b = PagePaintParagraphsBuilder(
      page,
      colorsOf(c),
      fallbackText: kPaintText,
      factory: factory,
    );
    expect(() => b.result, throwsStateError);
    b.step(1 << 30);
    expect(b.done, isTrue);
    b.dispose();
    expect(factory.built.every((p) => p.debugDisposed), isTrue);
    expect(() => b.step(1), throwsStateError);
  });

  /// Pinta [c] como o `RenderGalleyPage`: fundo da página, uma camada de
  /// baixo verde na página inteira e o `Picture`.
  Future<Pixels> overGreen(TestChapter c, int background, int text) async {
    final page = (await realPages(c)).first;
    final colors = colorsOf(c);
    final paragraphs = buildAll(page, colors, fallbackText: text);
    addTearDown(paragraphs.dispose);
    final ctx = PagePaintContext(
      fallbackBackground: background,
      fallbackText: text,
      imageOf: _noImage,
      onItemError: _rethrow,
    );
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    paintPageBackground(canvas, kPaintPageSize, colors, ctx);
    canvas.drawRect(
      ui.Offset.zero & kPaintPageSize,
      ui.Paint()..color = const ui.Color(0xFF00FF00),
    );
    paintPage(canvas, page, kPaintPageSize, paragraphs, colors, ctx);
    final picture = recorder.endRecording();
    final image = await picture.toImage(448, 624);
    picture.dispose();
    addTearDown(image.dispose);
    return Pixels.of(image);
  }

  test('tema escuro explícito: o fundo do body (cor da página) fica fora '
      'do Picture e não cobre a camada de baixo', () async {
    const dark = ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF1E1E1E, text: 0xFFE0E0E0, link: 0xFF8AB4F8),
      ),
    );
    // Sem fundo no livro, o tema não cria caixa; com fundo no `html` e no
    // `body`, a do `body` existe, na cor da página.
    for (final (css, boxes) in [
      (_base, 0),
      ('$_base html{background:#fff} body{background:#eee}', 1),
    ]) {
      final c = chapter('<p>Texto da página.</p>', css: css, prefs: dark);
      expect(colorsOf(c).pageBackground, 0xFF1E1E1E);
      final page = (await realPages(c)).first;
      expect(page.items.whereType<BoxDecorationItem>(), hasLength(boxes));
      final px = await overGreen(c, 0xFF1E1E1E, 0xFFE0E0E0);
      expect(px.at(445, 621), 0xFF00FF00);
      for (final box in page.items.whereType<BoxDecorationItem>()) {
        final b = box.rect;
        expect(
          px.at((b.right - 3).floor(), (b.bottom - 3).floor()),
          0xFF00FF00,
        );
      }
    }
  });

  test('caixa de outra cor continua cobrindo; caixa opaca na cor da página '
      'não; cor da página com transparência continua', () async {
    final c = chapter(
      '<p>Texto.</p>'
      '<div class="r">vermelho</div>'
      '<div class="m">mesma cor</div>'
      '<div class="t">translúcida</div>',
      css:
          '$_base body{background:#fafafa} div{margin:0; height:60px}'
          '.r{background:#cc0000} .m{background:#fafafa}'
          '.t{background:rgba(250,250,250,0.5)}',
    );
    final colors = colorsOf(c);
    expect(colors.pageBackground, 0xFFFAFAFA);
    final page = (await realPages(c)).first;
    final boxes = page.items.whereType<BoxDecorationItem>().toList();
    LayoutRect last(bool Function(int argb) test) =>
        boxes.lastWhere((b) => test(colors.background(b.styleRef) ?? 0)).rect;
    final red = last((c) => c == 0xFFCC0000);
    final same = last((c) => c == 0xFFFAFAFA);
    final translucent = last((c) => c != 0 && c >>> 24 < 0xFF);
    final px = await overGreen(c, kPaintBackground, kPaintText);
    int corner(LayoutRect r) =>
        px.at((r.right - 3).floor(), (r.bottom - 3).floor());
    expect(corner(red), 0xFFCC0000);
    expect(corner(same), 0xFF00FF00);
    expect(corner(translucent), isNot(0xFF00FF00));
  });

  test('caixa da cor da página dentro de caixa colorida continua pintada; '
      'a de fora, sobre a página, não', () async {
    final c = chapter(
      '<p>Texto.</p>'
      '<div class="callout"><div class="card">cartão</div></div>'
      '<div class="solta">solta</div>',
      css:
          '$_base body{background:#fff} div{margin:0}'
          '.callout{background:#eee; padding:20px}'
          '.card{background:#fff; height:60px}'
          '.solta{background:#fff; height:60px}',
    );
    final colors = colorsOf(c);
    expect(colors.pageBackground, 0xFFFFFFFF);
    final page = (await realPages(c)).first;
    final boxes = page.items.whereType<BoxDecorationItem>().toList();
    final callout = boxes
        .firstWhere((b) => colors.background(b.styleRef) == 0xFFEEEEEE)
        .rect;
    final whites = [
      for (final b in boxes)
        if (colors.background(b.styleRef) == 0xFFFFFFFF) b.rect,
    ];
    final card = whites.firstWhere(
      (r) => r.top >= callout.top && r.bottom <= callout.bottom,
    );
    final loose = whites.lastWhere((r) => r.top >= callout.bottom);
    final px = await overGreen(c, kPaintBackground, kPaintText);
    int corner(LayoutRect r) =>
        px.at((r.right - 3).floor(), (r.bottom - 3).floor());
    // O cartão branco cobre o quadro cinza (e a camada de baixo).
    expect(corner(card), 0xFFFFFFFF);
    // O quadro cinza, fora do cartão.
    expect(
      px.at((callout.left + 5).floor(), (callout.bottom - 5).floor()),
      0xFFEEEEEE,
    );
    // A caixa branca solta, sobre a página: não cobre a camada.
    expect(corner(loose), 0xFF00FF00);
  });
}

ui.Image? _noImage(ImageItem _) => null;

void _rethrow(Object e, int i) => throw StateError('item $i falhou: $e');
