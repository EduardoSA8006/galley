// Goldens do pintor de página (SP6, Task 14): páginas postas pelo
// `BookPaginator` real (medidor real, fontes de `test/fixtures/fonts/`),
// com os parágrafos de pintura montados e gravadas por `paintPage`.
//
// Gerados e conferidos só no Linux com o Flutter 3.50.4 (o job
// `flutter-fixo` do CI; a rasterização de texto muda entre versões e sistemas).
// Para regerar (no Linux, Flutter 3.50.4), conferindo cada imagem a olho:
//
//   flutter test --tags golden --update-goldens test/features/reader/goldens/
@Tags(['golden'])
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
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
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0 0 8px}';

Uint8List _be32(int v) =>
    Uint8List.fromList([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);

/// Cabeçalho PNG (assinatura + IHDR) de [w] × [h]: o layout só lê as
/// dimensões.
Uint8List _png(int w, int h) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, ...'IHDR'.codeUnits, ..._be32(w), ..._be32(h), 8, 2, 0, 0, 0,
]);

/// Imagem de teste [w] × [h]: quadriculado de 20 px com uma diagonal.
Future<ui.Image> _checker(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (var y = 0; y < h; y += 20) {
    for (var x = 0; x < w; x += 20) {
      canvas.drawRect(
        ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 20, 20),
        ui.Paint()
          ..color = ui.Color(
            (x ~/ 20 + y ~/ 20).isEven ? 0xFF3366CC : 0xFFFFCC33,
          ),
      );
    }
  }
  canvas.drawLine(
    ui.Offset.zero,
    ui.Offset(w.toDouble(), h.toDouble()),
    ui.Paint()
      ..color = const ui.Color(0xFFCC0000)
      ..strokeWidth = 4,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(w, h);
  } finally {
    picture.dispose();
  }
}

/// Primeira página de [c] pintada com as cores [colors] (padrão: as do
/// próprio capítulo).
Future<ui.Image> _first(
  WidgetTester tester,
  TestChapter c, {
  ChapterColors? colors,
  Map<String, Uint8List> resources = const {},
  ui.Image? Function(ImageItem item)? imageOf,
}) async {
  final image = await tester.runAsync(() async {
    final page = (await realPages(c, resources: resources)).first;
    return renderPage(page, colors ?? colorsOf(c), imageOf: imageOf);
  });
  addTearDown(image!.dispose);
  return image;
}

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFF1E1E1E, text: 0xFFE0E0E0, link: 0xFF8AB4F8),
  ),
);

void main() {
  setUpAll(loadRealFonts);

  testWidgets('texto.png', (tester) async {
    final c = chapter(
      '<h1>Capítulo um</h1><p lang="pt">$_pt</p>'
      '<p lang="pt"><em>Itálico</em>, <strong>negrito</strong>, '
      '<u>sublinhado</u> e <span style="color:#b00">vermelho</span>.</p>',
      css: '$_base h1{font-size:28px; margin:0 0 12px}',
    );
    await expectLater(await _first(tester, c), matchesGoldenFile('texto.png'));
  });

  testWidgets('justify.png', (tester) async {
    final c = chapter(
      '<p lang="pt">$_pt $_pt</p>',
      css: '$_base p{margin-right:100px; text-align:justify}',
    );
    await expectLater(
      await _first(tester, c),
      matchesGoldenFile('justify.png'),
    );
  });

  testWidgets('imagem.png', (tester) async {
    final c = chapter(
      '<p>Imagem em bloco (contain, cover, fill):</p>'
      '<img src="../images/a.png" style="display:block; width:200px; '
      'height:120px; object-fit:contain; background:#eee"/>'
      '<img src="../images/a.png" style="display:block; width:200px; '
      'height:120px; object-fit:cover"/>'
      '<img src="../images/a.png" style="display:block; width:200px; '
      'height:120px; object-fit:fill"/>'
      '<p>Sem imagem decodificada:</p>'
      '<img src="../images/falta.png" style="display:block; width:100px; '
      'height:40px"/>',
      css: _base,
    );
    final checker = (await tester.runAsync(() => _checker(160, 100)))!;
    addTearDown(checker.dispose);
    final image = await _first(
      tester,
      c,
      resources: {
        'OEBPS/images/a.png': _png(160, 100),
        'OEBPS/images/falta.png': _png(100, 40),
      },
      imageOf: (item) => item.path == 'OEBPS/images/a.png' ? checker : null,
    );
    await expectLater(image, matchesGoldenFile('imagem.png'));
  });

  testWidgets('decoracao.png', (tester) async {
    final c = chapter(
      '<div class="a">Fundo e borda sólida</div>'
      '<div class="b">Tracejada</div>'
      '<div class="c">Pontilhada</div>'
      '<div class="d">Dupla</div>'
      '<div class="e">Cantos arredondados</div>'
      '<div class="f">Lados de cores diferentes</div>',
      css:
          '$_base div{margin:0 0 12px; padding:6px}'
          '.a{background:#fde; border:2px solid #c06}'
          '.b{border:3px dashed #06c}'
          '.c{border:4px dotted #090}'
          '.d{border:6px double #630}'
          '.e{background:#def; border:3px solid #036; border-radius:12px}'
          '.f{border-style:solid; border-width:2px 6px 10px 4px; '
          'border-color:#c00 #0a0 #00c #aa0}',
    );
    await expectLater(
      await _first(tester, c),
      matchesGoldenFile('decoracao.png'),
    );
  });

  testWidgets('marcador.png', (tester) async {
    final c = chapter(
      '<ul><li>Primeiro item</li><li>Segundo item</li></ul>'
      '<ol start="3"><li>Terceiro</li><li>Quarto</li></ol>',
      css: '$_base ul, ol{margin:0 0 12px; padding-left:32px}',
    );
    await expectLater(
      await _first(tester, c),
      matchesGoldenFile('marcador.png'),
    );
  });

  testWidgets('hifen.png', (tester) async {
    final c = chapter(
      '<p lang="pt">$_pt</p>',
      css:
          '$_base p{margin-right:197.07px; text-align:justify; '
          'hyphens:auto; border-right:1px solid #f00}',
    );
    await expectLater(await _first(tester, c), matchesGoldenFile('hifen.png'));
  });

  testWidgets('rtl.png', (tester) async {
    final c = chapter(
      '<p dir="rtl" lang="ar">مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم '
      'مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم</p>'
      '<p dir="rtl" lang="ar" style="text-align:justify">'
      'مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم '
      'مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم مرحبا</p>'
      '<p>Ontem ele disse مرحبا بالعالم e saiu ontem.</p>',
      css: '$_base p{margin-right:150px}',
    );
    await expectLater(await _first(tester, c), matchesGoldenFile('rtl.png'));
  });

  // O tema impõe a cor do texto (e a dos links) a tudo, inclusive ao
  // `::before` com cor da editora: o que se confere é que o pseudo-elemento,
  // o pedaço remontado do hífen e o marcador seguem a paleta (N4).
  testWidgets('tema-escuro.png', (tester) async {
    const body =
        '<p lang="pt" class="nota">$_pt</p>'
        '<ul><li>Item do tema</li><li>Outro item com <a href="#x">link</a>'
        '</li></ul>';
    const css =
        '$_base p{margin-right:197.07px; text-align:justify; hyphens:auto}'
        '.nota::before{content:"Nota: "; color:#e91e63}'
        'ul{padding-left:32px}';
    final light = chapter(body, css: css);
    final dark = chapter(body, css: css, prefs: _dark);
    final colors = ChapterColors.remap(
      light.styled,
      dark.styled,
      tree: light.document.tree,
    );
    await expectLater(
      await _first(tester, light, colors: colors),
      matchesGoldenFile('tema-escuro.png'),
    );
  });
}
