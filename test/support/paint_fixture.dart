// Apoio dos testes do pintor (SP6, Task 14): páginas postas pelo
// `BookPaginator` real com o medidor real e as fontes de
// `test/fixtures/fonts/`, e a pintura de uma página num `ui.Image`.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';

import 'layout_fixture.dart';
import 'real_fonts.dart';

/// Tamanho da página dos testes do pintor (área de conteúdo 400 × 576 com
/// margens 24).
const ui.Size kPaintPageSize = ui.Size(448, 624);

/// Fundo e texto do tema dos testes (quando o capítulo não dá).
const int kPaintBackground = 0xFFFFFFFF;

/// Cor de texto do tema dos testes.
const int kPaintText = 0xFF000000;

/// Páginas de [c] pelo `BookPaginator` real (medidor real, hifenização do
/// catálogo, reservas árabe e CJK), na página 448 × 624 com margens 24;
/// [resources] dá os bytes de recursos (imagens) por caminho no EPUB. Com
/// [mode] `scroll`, as faixas da rolagem.
Future<List<PageContent>> realPages(
  TestChapter c, {
  Map<String, Uint8List> resources = const {},
  ReadingMode mode = ReadingMode.singlePage,
}) async {
  final p = BookPaginator(
    chapterCount: 1,
    provider: (_) async => ChapterInput(document: c.document, styled: c.styled),
    measurer: const FlutterTextMeasurer(),
    config: LayoutConfig(
      viewportWidth: 448,
      viewportHeight: 624,
      mode: mode,
      fonts: const FontContext(fallbackFamilies: [kArabic, kCjk]),
    ),
    resources: (path) async => resources[path],
    imageSizes: resolveImageSizes,
    hyphenators: HyphenationCatalog.forLanguage,
    bookLanguage: 'pt',
  );
  for (var i = 0; i < 100000; i++) {
    if (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ) ==
        LayoutStep.complete) {
      break;
    }
  }
  if (!p.complete) throw StateError('a paginação não termina');
  return [for (var i = 0; i < p.index.length; i++) await p.page(i)];
}

/// Paleta de [c].
ChapterColors colorsOf(TestChapter c) =>
    ChapterColors.of(c.styled, tree: c.document.tree);

/// Parágrafos de pintura de [page], montados sem limite de orçamento;
/// [continuous] para uma faixa da rolagem.
PagePaintParagraphs buildAll(
  PageContent page,
  ChapterColors colors, {
  PaintParagraphFactory factory = const FlutterPaintParagraphFactory(),
  void Function(int spine)? onJustifyFallback,
  int fallbackText = kPaintText,
  bool continuous = false,
}) {
  final b = PagePaintParagraphsBuilder(
    page,
    colors,
    fallbackText: fallbackText,
    factory: factory,
    onJustifyFallback: onJustifyFallback,
    continuous: continuous,
  );
  while (!b.step(1 << 30)) {}
  return b.result;
}

/// Grava a pintura de [page] com [paragraphs] e devolve a imagem.
Future<ui.Image> paintToImage(
  PageContent page,
  PagePaintParagraphs paragraphs,
  ChapterColors colors, {
  ui.Size size = kPaintPageSize,
  ui.Image? Function(ImageItem item)? imageOf,
  void Function(Object error, int itemIndex)? onItemError,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final ctx = PagePaintContext(
    fallbackBackground: kPaintBackground,
    fallbackText: kPaintText,
    imageOf: imageOf ?? (_) => null,
    onItemError:
        onItemError ?? (e, i) => throw StateError('item $i falhou: $e'),
  );
  paintPageBackground(canvas, size, colors, ctx);
  paintPage(canvas, page, size, paragraphs, colors, ctx);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(size.width.ceil(), size.height.ceil());
  } finally {
    picture.dispose();
  }
}

/// Pinta [page] (montando e descartando os parágrafos) e devolve a imagem.
Future<ui.Image> renderPage(
  PageContent page,
  ChapterColors colors, {
  ui.Image? Function(ImageItem item)? imageOf,
  bool continuous = false,
}) async {
  final paragraphs = buildAll(page, colors, continuous: continuous);
  try {
    return await paintToImage(page, paragraphs, colors, imageOf: imageOf);
  } finally {
    paragraphs.dispose();
  }
}

/// Pixels RGBA de [image].
final class Pixels {
  Pixels._(this.width, this.height, this._data);

  /// Lê [image] (não a descarta).
  static Future<Pixels> of(ui.Image image) async {
    final data = await image.toByteData();
    return Pixels._(image.width, image.height, data!);
  }

  /// Largura.
  final int width;

  /// Altura.
  final int height;

  final ByteData _data;

  /// ARGB do pixel ([x], [y]).
  int at(int x, int y) {
    final o = (y * width + x) * 4;
    final r = _data.getUint8(o);
    final g = _data.getUint8(o + 1);
    final b = _data.getUint8(o + 2);
    final a = _data.getUint8(o + 3);
    return a << 24 | r << 16 | g << 8 | b;
  }

  /// Pixels de [rect] (recortado pela imagem) diferentes de [background].
  Iterable<(int, int)> inkIn(ui.Rect rect, int background) sync* {
    final x0 = rect.left.floor().clamp(0, width);
    final x1 = rect.right.ceil().clamp(0, width);
    final y0 = rect.top.floor().clamp(0, height);
    final y1 = rect.bottom.ceil().clamp(0, height);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (at(x, y) != background) yield (x, y);
      }
    }
  }

  /// Quantos pixels de [rect] têm exatamente a cor [argb].
  int count(ui.Rect rect, int argb) {
    var n = 0;
    final x0 = rect.left.floor().clamp(0, width);
    final x1 = rect.right.ceil().clamp(0, width);
    final y0 = rect.top.floor().clamp(0, height);
    final y1 = rect.bottom.ceil().clamp(0, height);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (at(x, y) == argb) n++;
      }
    }
    return n;
  }
}
