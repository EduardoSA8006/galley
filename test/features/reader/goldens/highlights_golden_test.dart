// Goldens das marcações (Task 12): fundo `0x66FFEB3B` por baixo do texto e
// sublinhado `0xFF1E88E5` por cima, em claro e escuro, e marcação sobre uma
// `<img>` — na ordem do `RenderGalleyPage`: fundo da página → fundos das
// marcações → `Picture` da página → sublinhados.
//
// Gerados e conferidos só no Linux com o Flutter 3.47.5 (como os do
// pintor). Para regerar, conferindo cada imagem a olho:
//
//   flutter test --tags golden --update-goldens \
//     test/features/reader/goldens/highlights_golden_test.dart
@Tags(['golden'])
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/presentation/marks_painter.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _pt =
    'Era um dia extraordinariamente de sol, um extraordinariamente bonito '
    'momento. A responsabilidade internacional das telecomunicações exige '
    'uma interpretação constitucionalmente cuidadosa dos procedimentos '
    'administrativos.';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0 0 8px}';

const String _body =
    '<p lang="pt">$_pt</p>'
    '<p lang="pt">Segundo parágrafo, com <em>itálico</em> e um trecho '
    'sublinhado pela leitora no meio da frase.</p>';

const int _yellow = 0x66FFEB3B;
const int _blue = 0xFF1E88E5;

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFF1E1E1E, text: 0xFFE0E0E0, link: 0xFF8AB4F8),
  ),
);

Uint8List _be32(int v) =>
    Uint8List.fromList([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);

/// Cabeçalho PNG de [w] × [h] (o layout só lê as dimensões).
Uint8List _png(int w, int h) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, ...'IHDR'.codeUnits, ..._be32(w), ..._be32(h), 8, 2, 0, 0, 0,
]);

/// Imagem meio transparente: faixas verticais verdes sobre transparente.
Future<ui.Image> _stripes(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (var x = 0; x < w; x += 20) {
    canvas.drawRect(
      ui.Rect.fromLTWH(x.toDouble(), 0, 10, h.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF2E7D32),
    );
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(w, h);
  } finally {
    picture.dispose();
  }
}

int _textNode(DocumentTree tree, String prefix) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix)) {
      return n;
    }
  }
  throw StateError('nó "$prefix" não encontrado');
}

int _element(DocumentTree tree, String name) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == name) {
      return n;
    }
  }
  throw StateError('<$name> não encontrado');
}

/// O pintor de [c] com [highlights] já ajustadas ao texto do capítulo.
MarksPainter _marks(TestChapter c, List<Highlight> highlights) {
  final tree = c.document.tree;
  final text = buildReadingText(
    0,
    tree,
    c.styled,
    linkPass(tree, path: 'OEBPS/text/ch.xhtml'),
  );
  final index = HighlightIndex(highlights)
    ..adjust(0, text, (h) => fail('ajuste inesperado: ${h.id}'));
  return MarksPainter(highlights: index);
}

/// A primeira página de [c] pintada como o `RenderGalleyPage` a pinta.
Future<ui.Image> _render(
  WidgetTester tester,
  TestChapter c,
  MarksPainter marks, {
  ChapterColors? colors,
  int background = kPaintBackground,
  int text = kPaintText,
  Map<String, Uint8List> resources = const {},
  ui.Image? Function(ImageItem item)? imageOf,
}) async {
  final image = await tester.runAsync(() async {
    final page = (await realPages(c, resources: resources)).first;
    final palette = colors ?? colorsOf(c);
    final paragraphs = buildAll(page, palette, fallbackText: text);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final ctx = PagePaintContext(
      fallbackBackground: background,
      fallbackText: text,
      imageOf: imageOf ?? (_) => null,
      onItemError: (e, i) => throw StateError('item $i falhou: $e'),
    );
    try {
      final range = drawnRangeOf(page)!;
      paintPageBackground(canvas, kPaintPageSize, palette, ctx);
      marks.paint(canvas, page, range.start, range.end, below: true);
      paintPage(canvas, page, kPaintPageSize, paragraphs, palette, ctx);
      marks.paint(canvas, page, range.start, range.end, below: false);
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(
          kPaintPageSize.width.ceil(),
          kPaintPageSize.height.ceil(),
        );
      } finally {
        picture.dispose();
      }
    } finally {
      paragraphs.dispose();
    }
  });
  addTearDown(image!.dispose);
  return image;
}

/// Fundo de "dia … sol," e sublinhado de "sublinhado pela leitora".
List<Highlight> _textHighlights(DocumentTree tree) {
  final first = _textNode(tree, 'Era um dia');
  final second = _textNode(tree, ' e um trecho');
  return [
    Highlight(
      id: 'fundo',
      start: DocumentPosition(0, first, 7),
      end: DocumentPosition(0, first, 38),
      style: const HighlightStyle.background(_yellow),
    ),
    Highlight(
      id: 'sublinhado',
      start: DocumentPosition(0, second, 13),
      end: DocumentPosition(0, second, 36),
      style: const HighlightStyle.underline(_blue),
    ),
  ];
}

void main() {
  setUpAll(loadRealFonts);

  testWidgets('highlights-claro.png', (tester) async {
    final c = chapter(_body, css: _base);
    final marks = _marks(c, _textHighlights(c.document.tree));
    await expectLater(
      await _render(tester, c, marks),
      matchesGoldenFile('highlights-claro.png'),
    );
  });

  testWidgets('highlights-escuro.png', (tester) async {
    final light = chapter(_body, css: _base);
    final dark = chapter(_body, css: _base, prefs: _dark);
    final colors = ChapterColors.remap(
      light.styled,
      dark.styled,
      tree: light.document.tree,
    );
    // Como o `tema-escuro.png`: as páginas do layout claro com a paleta do
    // tema escuro (a troca só de cor). Com o livro aberto já num tema, o
    // `body` ganha um `BoxDecorationItem` com o fundo do tema dentro do
    // `Picture`, que cobre os fundos das marcações (limitação do fundo de
    // bloco, ver o relatório da Task 12).
    final marks = _marks(light, _textHighlights(light.document.tree));
    await expectLater(
      await _render(
        tester,
        light,
        marks,
        colors: colors,
        background: 0xFF1E1E1E,
        text: 0xFFE0E0E0,
      ),
      matchesGoldenFile('highlights-escuro.png'),
    );
  });

  testWidgets('highlights-imagem.png', (tester) async {
    final c = chapter(
      '<p>Antes da imagem.</p>'
      '<img src="../images/a.png" style="display:block; width:200px; '
      'height:120px"/>'
      '<p>Depois da imagem.</p>',
      css: _base,
    );
    final tree = c.document.tree;
    final before = _textNode(tree, 'Antes');
    final img = _element(tree, 'img');
    final after = _textNode(tree, 'Depois');
    final marks = _marks(c, [
      // Fundo do texto até depois da imagem: a imagem (meio transparente)
      // fica por cima do fundo.
      Highlight(
        id: 'fundo',
        start: DocumentPosition(0, before, 6),
        end: DocumentPosition(0, after, 6),
        style: const HighlightStyle.background(_yellow),
      ),
      // Sublinhado só da imagem: por cima dela, na base da caixa.
      Highlight(
        id: 'sublinhado',
        start: DocumentPosition(0, img, 0),
        end: DocumentPosition(0, img + 1, 0),
        style: const HighlightStyle.underline(_blue),
      ),
    ]);
    final stripes = (await tester.runAsync(() => _stripes(160, 100)))!;
    addTearDown(stripes.dispose);
    await expectLater(
      await _render(
        tester,
        c,
        marks,
        resources: {'OEBPS/images/a.png': _png(160, 100)},
        imageOf: (item) => item.path == 'OEBPS/images/a.png' ? stripes : null,
      ),
      matchesGoldenFile('highlights-imagem.png'),
    );
  });
}
