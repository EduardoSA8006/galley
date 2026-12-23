// Página na tela (SP6, Task 15): `RenderGalleyPage` com o `Picture` da
// página em cache (`PagePictureCache`), regravação só na chegada de imagem
// da própria página, camadas do SP7 (`PageOverlay`) e falha diagnosticada
// sem tela vermelha. Páginas reais (paginador e medidor reais, fontes de
// `test/fixtures/fonts/`), montadas fora do `FakeAsync`.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/overlay_listeners.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0}';

/// Fábrica que conta as montagens e guarda os parágrafos montados.
final class _Counting implements PaintParagraphFactory {
  int calls = 0;
  final List<ui.Paragraph> built = [];

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    calls++;
    final p = const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
    built.add(p);
    return p;
  }
}

/// Gancho de decodificação que devolve uma cópia de [image].
final class _Decoder implements GalleyImageDecoder {
  _Decoder(this.image);
  final ui.Image image;
  int calls = 0;
  final List<(int, int)> sizes = [];

  @override
  bool handles(String? mediaType) => true;

  @override
  Future<ui.Image?> decode(
    Uint8List bytes, {
    required String path,
    String? mediaType,
    required int targetWidth,
    required int targetHeight,
  }) async {
    calls++;
    sizes.add((targetWidth, targetHeight));
    return image.clone();
  }
}

/// Camada que registra a ordem em [log] e pode lançar.
final class _Layer extends PageOverlay {
  _Layer(this.name, this.log, {super.aboveText, this.notifier});
  final String name;
  final List<String> log;
  final Listenable? notifier;
  bool fail = false;
  PageGeometry? geometry;
  int paints = 0;

  @override
  Listenable? get repaint => notifier;

  @override
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry) {
    paints++;
    this.geometry = geometry;
    log.add(name);
    if (fail) throw StateError('camada $name falhou');
  }
}

/// Camada opaca que cobre a página inteira com [argb], por baixo do texto.
final class _Fill extends PageOverlay {
  _Fill(this.argb) : super(aboveText: false);
  final int argb;

  @override
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry) {
    canvas.drawRect(Offset.zero & pageSize, Paint()..color = Color(argb));
  }
}

late PageContent _textPage;
late ChapterColors _colors;
late ui.Image _red;

PagePaintContext _ctx({
  ui.Image? Function(ImageItem item)? imageOf,
  void Function(Object e, int i)? onItemError,
}) => PagePaintContext(
  fallbackBackground: kPaintBackground,
  fallbackText: kPaintText,
  imageOf: imageOf ?? (_) => null,
  onItemError: onItemError ?? (_, _) {},
);

/// A página de texto com uma imagem 50 × 50 em [path] no fim.
PageContent _withImage(String path) => PageContent(
  paragraphs: _textPage.paragraphs,
  items: [
    ..._textPage.items,
    ImageItem(
      path,
      const LayoutRect(24, 400, 50, 50),
      CssKeywords.contain,
      node: 1,
    ),
  ],
  positions: _textPage.positions,
  clip: _textPage.clip,
  start: _textPage.start,
  styleEpoch: _textPage.styleEpoch,
);

PageSnapshot _snapshot(
  PageContent page,
  PagePaintParagraphs paragraphs, {
  PageKey key = const PageKey(0, 0, 0),
  int colorGeneration = 0,
}) => PageSnapshot(
  key: key,
  colorGeneration: colorGeneration,
  content: page,
  colors: _colors,
  paragraphs: paragraphs,
  pageSize: kPaintPageSize,
);

Widget _host(Widget page) => Center(
  child: SizedBox(
    width: kPaintPageSize.width,
    height: kPaintPageSize.height,
    child: page,
  ),
);

/// Imagens com bytes falsos (o gancho decodifica); `OEBPS/ausente.png`
/// não existe (nunca chega).
DecodedImageCache _images({GalleyImageDecoder? decoder}) => DecodedImageCache(
  read: (path) async =>
      path == 'OEBPS/ausente.png' ? null : Uint8List.fromList([1, 2, 3]),
  decoder: decoder,
);

void main() {
  setUpAll(() async {
    await loadRealFonts();
    final c = chapter(
      '<p>Primeiro parágrafo da página.</p><p>Segundo parágrafo.</p>',
      css: _base,
    );
    _textPage = (await realPages(c)).first;
    _colors = colorsOf(c);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 10, 10),
      ui.Paint()..color = const ui.Color(0xFFFF0000),
    );
    final picture = recorder.endRecording();
    _red = await picture.toImage(10, 10);
    picture.dispose();
  });

  tearDownAll(() => _red.dispose());

  test('PageKey: igualdade por valor', () {
    expect(const PageKey(1, 2, 3), const PageKey(1, 2, 3));
    expect(const PageKey(1, 2, 3).hashCode, const PageKey(1, 2, 3).hashCode);
    expect(const PageKey(1, 2, 3) == const PageKey(1, 2, 4), isFalse);
  });

  testWidgets('três repinturas gravam uma vez e não montam parágrafos; '
      'colorGeneration nova grava de novo', (tester) async {
    final factory = _Counting();
    final paragraphs = buildAll(_textPage, _colors, factory: factory);
    addTearDown(paragraphs.dispose);
    final built = factory.calls;
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final s0 = _snapshot(_textPage, paragraphs);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: s0,
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    final render = tester.renderObject<RenderGalleyPage>(
      find.byType(GalleyPage),
    );
    expect(render.isRepaintBoundary, isTrue);
    expect(render.size, kPaintPageSize);
    expect(pictures.recordCount, 1);
    for (var i = 0; i < 3; i++) {
      render.markNeedsPaint();
      await tester.pump();
    }
    expect(pictures.recordCount, 1);
    expect(factory.calls, built);
    final old = pictures.pictureFor(s0, _ctx());
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: _snapshot(_textPage, paragraphs, colorGeneration: 1),
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    expect(pictures.recordCount, 2);
    expect(factory.calls, built);
    // A geração de cor antiga da mesma página sai do cache.
    expect(old.debugDisposed, isTrue);
    expect(pictures.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('snapshot nulo pinta só o fundo, sem gravar', (tester) async {
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: null,
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    expect(pictures.recordCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prerecord de página fora da tela: ao montá-la não grava de '
      'novo', (tester) async {
    final paragraphs = buildAll(_textPage, _colors);
    addTearDown(paragraphs.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final s = _snapshot(_textPage, paragraphs, key: const PageKey(0, 1, 0));
    pictures.prerecord(s, _ctx());
    expect(pictures.recordCount, 1);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: s,
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    expect(pictures.recordCount, 1);
  });

  testWidgets('duas páginas, a imagem da segunda chega: só a segunda '
      'regrava, sem montar parágrafos', (tester) async {
    final factory = _Counting();
    // As duas com imagem: a da primeira nunca chega.
    final page1 = _withImage('OEBPS/ausente.png');
    final p1 = buildAll(page1, _colors, factory: factory);
    addTearDown(p1.dispose);
    final page2 = _withImage('OEBPS/b.png');
    final p2 = buildAll(page2, _colors, factory: factory);
    addTearDown(p2.dispose);
    final built = factory.calls;
    final decoder = _Decoder(_red);
    final images = _images(decoder: decoder);
    addTearDown(images.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    // Cada gravação consulta a imagem da sua página: o registro diz quem
    // gravou.
    final recorded = <String>[];
    PagePaintContext logging() => _ctx(
      imageOf: (item) {
        recorded.add(item.path);
        return null;
      },
    );
    final s1 = _snapshot(page1, p1, key: const PageKey(0, 0, 0));
    final s2 = _snapshot(page2, p2, key: const PageKey(0, 1, 0));
    await tester.pumpWidget(
      Row(
        textDirection: TextDirection.ltr,
        children: [
          for (final s in [s1, s2])
            SizedBox(
              width: 300,
              height: 600,
              child: GalleyPage(
                snapshot: s,
                pictures: pictures,
                images: images,
                paint: logging(),
              ),
            ),
        ],
      ),
    );
    expect(recorded, ['OEBPS/ausente.png', 'OEBPS/b.png']);
    // A decodificação (gancho), a chegada e a repintura.
    await tester.pump();
    await tester.pump();
    expect(decoder.calls, 1);
    expect(recorded, ['OEBPS/ausente.png', 'OEBPS/b.png', 'OEBPS/b.png']);
    expect(pictures.recordCount, 3);
    expect(factory.calls, built);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a imagem é pedida no tamanho físico (retângulo × dpr) e '
      'entra na gravação seguinte', (tester) async {
    final page = _withImage('OEBPS/c.png');
    final paragraphs = buildAll(page, _colors);
    addTearDown(paragraphs.dispose);
    final decoder = _Decoder(_red);
    final images = _images(decoder: decoder);
    addTearDown(images.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final side = (50 * tester.view.devicePixelRatio).ceil();
    final seen = <ui.Image?>[];
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: _snapshot(page, paragraphs),
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(decoder.sizes, [(side, side)]);
    expect(pictures.recordCount, 2);
    // A busca da página: a do contexto, senão o cache no tamanho físico.
    final lookup = pageImageLookup(
      images,
      tester.view.devicePixelRatio,
      (_) => null,
    );
    seen.add(lookup(page.items.whereType<ImageItem>().single));
    expect(seen.single, isNotNull);
  });

  testWidgets('camadas: ordem [baixo, picture, cima]; repaint repinta sem '
      'regravar; geometry.rectsFor = rectsForRange', (tester) async {
    final page = _withImage('OEBPS/d.png');
    final paragraphs = buildAll(page, _colors);
    addTearDown(paragraphs.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final log = <String>[];
    final notifier = ChangeNotifier();
    addTearDown(notifier.dispose);
    final below = _Layer('baixo', log, aboveText: false);
    final above = _Layer('cima', log, notifier: notifier);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: _snapshot(page, paragraphs),
          pictures: pictures,
          images: images,
          paint: _ctx(
            imageOf: (_) {
              log.add('picture');
              return null;
            },
          ),
          overlays: [above, below],
        ),
      ),
    );
    expect(log, ['baixo', 'picture', 'cima']);
    expect(pictures.recordCount, 1);
    notifier.notifyListeners();
    await tester.pump();
    expect(above.paints, 2);
    expect(below.paints, 2);
    expect(pictures.recordCount, 1);
    final span = page.positions.firstWhere((s) => s.end > s.start);
    final a = DocumentPosition(page.start.spineIndex, span.node, span.start);
    final b = DocumentPosition(page.start.spineIndex, span.node, span.end);
    final expected = [
      for (final r in rectsForRange(page, a, b))
        Rect.fromLTWH(r.left, r.top, r.width, r.height),
    ];
    expect(expected, isNotEmpty);
    expect(above.geometry!.rectsFor(a, b), expected);
    expect(above.geometry!.start, page.start);
    expect(
      above.geometry!.contentRect,
      Rect.fromLTWH(page.clip.left, page.clip.top, 400, 576),
    );
    final r = expected.first;
    expect(
      above.geometry!.positionAt(r.center),
      positionAtPoint(page, r.center.dx, r.center.dy),
    );
    expect(tester.takeException(), isNull);
  });

  group('repaint das camadas: desliga o mesmo Listenable que ligou', () {
    Future<Widget Function(List<PageOverlay>)> page(WidgetTester tester) async {
      final paragraphs = buildAll(_textPage, _colors);
      addTearDown(paragraphs.dispose);
      final images = _images();
      addTearDown(images.dispose);
      final pictures = PagePictureCache();
      addTearDown(pictures.dispose);
      final snapshot = _snapshot(_textPage, paragraphs);
      return (List<PageOverlay> overlays) => _host(
        GalleyPage(
          snapshot: snapshot,
          pictures: pictures,
          images: images,
          paint: _ctx(),
          overlays: overlays,
        ),
      );
    }

    testWidgets('getter que devolve um Listenable novo a cada leitura: '
        'trocar e desmontar não deixam ouvinte pendurado', (tester) async {
      final host = await page(tester);
      final a = CountingOverlay(fresh: true);
      final b = CountingOverlay(fresh: true);
      await tester.pumpWidget(host([a]));
      // Controle: ligou um ouvinte e ele repinta a camada.
      expect(a.ledger.live, 1);
      final before = a.paints;
      a.ledger.notify();
      await tester.pump();
      expect(a.paints, before + 1);
      await tester.pumpWidget(host([b]));
      expect(a.ledger.live, 0);
      expect(b.ledger.live, 1);
      await tester.pumpWidget(const SizedBox());
      expect(b.ledger.live, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('repaint estável continua repintando; trocar a camada religa '
        'na nova e solta a antiga', (tester) async {
      final host = await page(tester);
      final a = CountingOverlay(fresh: false);
      final b = CountingOverlay(fresh: false);
      await tester.pumpWidget(host([a]));
      expect(a.ledger.live, 1);
      for (var i = 1; i <= 2; i++) {
        final before = a.paints;
        a.ledger.notify();
        await tester.pump();
        expect(a.paints, before + 1);
      }
      await tester.pumpWidget(host([b]));
      expect(a.ledger.live, 0);
      expect(b.ledger.live, 1);
      final paintsA = a.paints;
      final paintsB = b.paints;
      a.ledger.notify();
      await tester.pump();
      expect(b.paints, paintsB, reason: 'a antiga não repinta mais');
      b.ledger.notify();
      await tester.pump();
      expect(b.paints, paintsB + 1);
      expect(a.paints, paintsA);
      await tester.pumpWidget(const SizedBox());
      expect(b.ledger.live, 0);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('camada por baixo do texto fica sobre o fundo e sob o texto: '
      'pixel de uma linha sem tinta é o da camada', (tester) async {
    final paragraphs = buildAll(_textPage, _colors);
    addTearDown(paragraphs.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final key = GlobalKey();
    final texts = _textPage.items.whereType<TextLinesItem>().toList();
    final line = _textPage.paragraphs[texts.first.paragraph].lineAt(0);
    final y = (texts.first.dy + line.top + line.height / 2).round();
    await tester.pumpWidget(
      _host(
        RepaintBoundary(
          key: key,
          child: GalleyPage(
            snapshot: _snapshot(_textPage, paragraphs),
            pictures: pictures,
            images: images,
            paint: _ctx(),
            overlays: [_Fill(0xFFFF0000)],
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final px = await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        return await Pixels.of(image);
      } finally {
        image.dispose();
      }
    });
    expect(px!.at(2, y), 0xFFFF0000);
    expect(px.at(2, 2), 0xFFFF0000);
    // O texto continua por cima da camada.
    final band = Rect.fromLTWH(
      0,
      texts.first.dy + line.top,
      kPaintPageSize.width,
      line.height,
    );
    expect(px.inkIn(band, 0xFFFF0000), isNotEmpty);
    // O Picture em si não tem fundo.
    final raw = await tester.runAsync(() async {
      final image = await pictures
          .pictureFor(_snapshot(_textPage, paragraphs), _ctx())
          .toImage(kPaintPageSize.width.ceil(), kPaintPageSize.height.ceil());
      try {
        return await Pixels.of(image);
      } finally {
        image.dispose();
      }
    });
    expect(raw!.at(2, 2) >> 24, 0);
  });

  testWidgets('falha: parágrafo descartado → fundo e os outros itens, um '
      'reader.paintFailed, repintar não repete, sem exceção', (tester) async {
    final factory = _Counting();
    final paragraphs = buildAll(_textPage, _colors, factory: factory);
    expect(factory.built.length, 2);
    factory.built.first.dispose();
    addTearDown(() => factory.built.last.dispose());
    final sink = CollectingDiagnosticSink();
    final pictures = PagePictureCache(sink: sink);
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final errors = <int>[];
    final notifier = ChangeNotifier();
    addTearDown(notifier.dispose);
    final s = _snapshot(_textPage, paragraphs);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: s,
          pictures: pictures,
          images: images,
          paint: _ctx(onItemError: (_, i) => errors.add(i)),
          overlays: [_Layer('cima', [], notifier: notifier)],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(errors, [_textPage.items.indexWhere((i) => i is TextLinesItem)]);
    List<String> failed() => [
      for (final d in sink.diagnostics)
        if (d.code == DiagnosticCodes.readerPaintFailed) d.code,
    ];
    expect(failed().length, 1);
    // O `Picture` guardado: o fundo e o segundo parágrafo pintados.
    final texts = _textPage.items.whereType<TextLinesItem>().toList();
    final second = texts.last;
    final line = _textPage.paragraphs[second.paragraph].lineAt(0);
    final band = Rect.fromLTWH(
      0,
      second.dy + line.top,
      kPaintPageSize.width,
      line.height,
    );
    final px = await tester.runAsync(() async {
      final image = await pictures
          .pictureFor(s, _ctx())
          .toImage(kPaintPageSize.width.ceil(), kPaintPageSize.height.ceil());
      try {
        return await Pixels.of(image);
      } finally {
        image.dispose();
      }
    });
    // Fundo fora do Picture: o guardado é transparente, só com o texto.
    expect(px!.at(2, 2) >> 24, 0);
    expect(px.inkIn(band, 0x00000000), isNotEmpty);
    // Regrava (invalidada) e repinta: a falha não é reportada de novo.
    pictures.invalidate(s.key);
    notifier.notifyListeners();
    await tester.pump();
    expect(pictures.recordCount, 2);
    expect(errors.length, 2);
    expect(failed().length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('índice de parágrafo inválido: um paintFailed, sem '
      'exceção', (tester) async {
    final page = PageContent(
      paragraphs: _textPage.paragraphs,
      items: [..._textPage.items, const TextLinesItem(99, 0, 1, 24, 24)],
      positions: _textPage.positions,
      clip: _textPage.clip,
      start: _textPage.start,
    );
    final paragraphs = buildAll(page, _colors);
    addTearDown(paragraphs.dispose);
    final sink = CollectingDiagnosticSink();
    final pictures = PagePictureCache(sink: sink);
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: _snapshot(page, paragraphs),
          pictures: pictures,
          images: images,
          paint: _ctx(),
        ),
      ),
    );
    expect(
      sink.diagnostics.where(
        (d) => d.code == DiagnosticCodes.readerPaintFailed,
      ),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('falha numa camada: fundo e texto seguem, um paintFailed por '
      '(página, geração), sem exceção', (tester) async {
    final paragraphs = buildAll(_textPage, _colors);
    addTearDown(paragraphs.dispose);
    final sink = CollectingDiagnosticSink();
    final pictures = PagePictureCache(sink: sink);
    addTearDown(pictures.dispose);
    final images = _images();
    addTearDown(images.dispose);
    final notifier = ChangeNotifier();
    addTearDown(notifier.dispose);
    final layer = _Layer('cima', [], notifier: notifier)..fail = true;
    await tester.pumpWidget(
      _host(
        GalleyPage(
          snapshot: _snapshot(_textPage, paragraphs),
          pictures: pictures,
          images: images,
          paint: _ctx(),
          overlays: [layer],
        ),
      ),
    );
    notifier.notifyListeners();
    await tester.pump();
    expect(layer.paints, 2);
    expect(
      sink.diagnostics.where(
        (d) => d.code == DiagnosticCodes.readerPaintFailed,
      ),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  test('dispose descarta todos os Picture; a 9ª página despeja a menos '
      'usada', () {
    final paragraphs = buildAll(_textPage, _colors);
    addTearDown(paragraphs.dispose);
    final pictures = PagePictureCache();
    final all = <ui.Picture>[];
    for (var i = 0; i < kMaxCachedPictures; i++) {
      final s = _snapshot(_textPage, paragraphs, key: PageKey(0, i, 0));
      all.add(pictures.pictureFor(s, _ctx()));
    }
    // Usa a primeira: a menos usada passa a ser a segunda.
    pictures.pictureFor(
      _snapshot(_textPage, paragraphs, key: const PageKey(0, 0, 0)),
      _ctx(),
    );
    expect(pictures.length, kMaxCachedPictures);
    pictures.prerecord(
      _snapshot(_textPage, paragraphs, key: const PageKey(0, 99, 0)),
      _ctx(),
    );
    expect(pictures.length, kMaxCachedPictures);
    expect(all[1].debugDisposed, isTrue);
    expect(all[0].debugDisposed, isFalse);
    pictures.dispose();
    expect(pictures.length, 0);
    for (final p in all) {
      expect(p.debugDisposed, isTrue);
    }
  });

  test('invalidateImage só tira as páginas com aquele caminho', () {
    final page = _withImage('OEBPS/e.png');
    final p1 = buildAll(_textPage, _colors);
    addTearDown(p1.dispose);
    final p2 = buildAll(page, _colors);
    addTearDown(p2.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    final a = pictures.pictureFor(_snapshot(_textPage, p1), _ctx());
    final b = pictures.pictureFor(
      _snapshot(page, p2, key: const PageKey(0, 1, 0)),
      _ctx(),
    );
    pictures.invalidateImage('OEBPS/e.png');
    expect(pictures.length, 1);
    expect(a.debugDisposed, isFalse);
    expect(b.debugDisposed, isTrue);
    pictures.clear();
    expect(pictures.length, 0);
    expect(a.debugDisposed, isTrue);
  });

  test('Task 25: debugDrawnImages registra as imagens que os Picture '
      'guardados desenharam (uma vez cada), e as esquece com eles', () {
    final p1 = buildAll(_withImage('OEBPS/f.png'), _colors);
    addTearDown(p1.dispose);
    final p2 = buildAll(_withImage('OEBPS/f.png'), _colors);
    addTearDown(p2.dispose);
    final pictures = PagePictureCache();
    addTearDown(pictures.dispose);
    expect(pictures.debugDrawnImages, isEmpty);
    final ctx = _ctx(imageOf: (_) => _red);
    pictures
      ..pictureFor(_snapshot(_withImage('OEBPS/f.png'), p1), ctx)
      ..pictureFor(
        _snapshot(_withImage('OEBPS/f.png'), p2, key: const PageKey(0, 1, 0)),
        ctx,
      );
    expect(pictures.debugDrawnImages, hasLength(1));
    expect(pictures.debugDrawnImages[_red], 10 * 10 * 4);
    pictures.invalidate(const PageKey(0, 0, 0));
    expect(pictures.debugDrawnImages, hasLength(1));
    pictures.invalidateImage('OEBPS/f.png');
    expect(pictures.debugDrawnImages, isEmpty);
  });
}
