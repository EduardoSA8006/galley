// Renderiza as cenas de vitrine com o motor real do Galley (só a API
// pública) e grava um PNG 800 × 1280 de cada uma.
//
// Ambiente:
// - SHOWCASE_FONTS: pasta das fontes do sistema (padrão `/usr/share/fonts`);
// - SHOWCASE_OUT: pasta de saída dos PNG (padrão `build/showcase`).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:showcase/epub.dart';
import 'package:showcase/scenes.dart';

final String _fontsDir =
    Platform.environment['SHOWCASE_FONTS'] ?? '/usr/share/fonts';
final String _outDir = Platform.environment['SHOWCASE_OUT'] ?? 'build/showcase';

/// Arquivos (relativos a [_fontsDir]) de cada família registrada.
const Map<String, List<String>> _fontFiles = {
  kSerifFamily: [
    'noto/NotoSerif-Regular.ttf',
    'noto/NotoSerif-Italic.ttf',
    'noto/NotoSerif-Bold.ttf',
  ],
  kArabicFamily: ['noto/NotoNaskhArabic-Regular.ttf'],
  kHebrewFamily: ['noto/NotoSerifHebrew-Regular.ttf'],
  // O motor de texto do Flutter carrega a primeira fonte da coleção (JP).
  kCjkFamily: ['noto-cjk/NotoSerifCJK-Regular.ttc'],
};

/// Tamanho lógico da página (o PNG sai com o dobro).
const Size _page = Size(400, 640);

/// Margens da página.
const PageInsets _margins = PageInsets(
  top: 36,
  right: 32,
  bottom: 36,
  left: 32,
);

/// Fundo da página quando a cena não tem tema.
const Color _paper = Color(0xFFFFFFFF);

/// Registra as fontes de [_fontFiles] com o `FontLoader` do Flutter, como
/// um app faz com as suas.
Future<void> _registerFonts() async {
  for (final MapEntry(key: family, value: files) in _fontFiles.entries) {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File('$_fontsDir/$f');
      if (!file.existsSync()) {
        throw StateError('fonte ausente: ${file.path} (ver SHOWCASE_FONTS)');
      }
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// Renderiza [scene] e devolve o caminho do PNG gravado.
Future<String> _render(WidgetTester tester, ShowcaseScene scene) async {
  tester.view
    ..physicalSize = Size(_page.width * 2, _page.height * 2)
    ..devicePixelRatio = 2;
  addTearDown(tester.view.reset);

  final book = (await tester.runAsync(
    () => EpubBook.fromBytes(buildSceneEpub(scene)),
  ))!;
  final sink = CollectingDiagnosticSink();
  final controller = GalleyController(
    layout: GalleyLayout(
      margins: _margins,
      fallbackFamilies: scene.fallbackFamilies,
    ),
    preferences: scene.preferences,
    diagnostics: sink,
  );
  var disposed = false;
  addTearDown(() async {
    if (!disposed) controller.dispose();
    await tester.runAsync(book.close);
  });

  final background = scene.preferences.theme?.value.background;
  final boundary = GlobalKey();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: _page, devicePixelRatio: 2),
        // A página tem sempre o tamanho de [_page], caiba ou não na tela
        // do binding (a captura é do `RepaintBoundary`, não da tela).
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: _page.width,
          maxWidth: _page.width,
          minHeight: _page.height,
          maxHeight: _page.height,
          child: RepaintBoundary(
            key: boundary,
            child: ColoredBox(
              color: background == null ? _paper : Color(background),
              child: GalleyReader(controller: controller),
            ),
          ),
        ),
      ),
    ),
  );

  // Deixa o worker (isolate) e os quadros andarem até a condição valer.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done(), isTrue);
  }

  final opening = controller.open(book);
  await until(() => controller.value.status is ReaderReady);
  await tester.runAsync(() => opening);
  await until(() => !controller.value.isRepaginating);

  if (scene.name == 'highlights') {
    final found = <Highlight>[];
    for (final (i, h) in kHighlights.indexed) {
      // Espera a busca terminar (a seguinte cancelaria esta no meio).
      final hits = <SearchHit>[];
      var finished = false;
      controller
          .search(h.query)
          .results
          .listen(hits.add, onDone: () => finished = true);
      await until(() => finished);
      expect(hits, isNotEmpty, reason: h.query);
      found.add(
        Highlight(
          id: 'h$i',
          start: hits.first.start,
          end: hits.first.end,
          style: h.style,
        ),
      );
    }
    controller.highlights = found;
  }
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 16));

  expect(
    sink.diagnostics.where((d) => d.severity == DiagnosticSeverity.error),
    isEmpty,
  );

  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final path = '$_outDir/${scene.name}.png';
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });

  // Desmonta e descarta ainda no corpo do teste.
  await tester.pumpWidget(const SizedBox.shrink());
  controller.dispose();
  disposed = true;
  return path;
}

/// Confere o PNG: 800 × 1280 e mais de uma cor (amostra de pixels).
Future<void> _checkPng(WidgetTester tester, String path) async {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: path);
  await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    final image = frame.image;
    expect(image.width, 800);
    expect(image.height, 1280);
    final data = (await image.toByteData())!;
    final colors = <int>{};
    for (var y = 0; y < image.height; y += 7) {
      for (var x = 0; x < image.width; x += 7) {
        colors.add(data.getUint32((y * image.width + x) * 4));
      }
    }
    image.dispose();
    codec.dispose();
    expect(colors.length, greaterThan(1), reason: 'PNG de cor única: $path');
  });
}

void main() {
  // Tempo real, não o falso do `testWidgets`: no tempo falso, depois de
  // uma busca, um `pump` com duração podia não voltar (as fatias ociosas
  // do agendador do leitor se reagendam a tempo zero esperando o worker).
  LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  setUpAll(_registerFonts);

  for (final scene in kScenes) {
    testWidgets('cena ${scene.name}', (tester) async {
      await _checkPng(tester, await _render(tester, scene));
    });
  }
}
