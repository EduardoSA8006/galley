// Rolagem: a densidade de pixels muda sem mudar o tamanho lógico (a janela
// passa para outro monitor). As imagens são pedidas e procuradas no tamanho
// físico (caixa × densidade); as faixas montadas têm de pedi-las de novo
// no tamanho novo, senão a próxima gravação procura um tamanho que ninguém
// pediu e a faixa fica sem a imagem até ser remontada.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart' show pngHeader;
import '../../../support/reader_fixture.dart';

const double _w = 400;
const double _h = 600;

/// Decodificador que registra o tamanho de cada pedido e devolve uma imagem
/// sólida desse tamanho.
final class _RecordingDecoder implements GalleyImageDecoder {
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
    sizes.add((targetWidth, targetHeight));
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, targetWidth.toDouble(), targetHeight.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF3366AA),
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(targetWidth, targetHeight);
    } finally {
      picture.dispose();
    }
  }
}

Widget _app(ControllerHarness h, double dpr) => MediaQuery(
  data: MediaQueryData(size: const Size(_w, _h), devicePixelRatio: dpr),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: _w,
        height: _h,
        child: GalleyReader(controller: h.controller),
      ),
    ),
  ),
);

Future<EpubBook> _book(WidgetTester tester) async {
  final book = (await tester.runAsync(
    () => readerBook(
      chapters: 1,
      css: 'img{display:block; width:100px; height:50px}',
      body: (_) =>
          '<p>${wordsForLines(3)}</p><p><img src="i.png" alt=""/></p>'
          '<p>${wordsForLines(40)}</p>',
      extra: {'OEBPS/i.png': pngHeader(200, 100)},
    ),
  ))!;
  addTearDown(() => tester.runAsync(book.close));
  return book;
}

/// Abre [book] em [mode] com a densidade 1 e assenta.
Future<ControllerHarness> _open(
  WidgetTester tester,
  EpubBook book,
  _RecordingDecoder decoder,
  ReadingMode mode,
) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(
    layout: GalleyLayout(mode: mode),
    imageDecoder: decoder,
  )..settler = tester.pump;
  await tester.pumpWidget(_app(h, 1));
  unawaited(h.controller.open(book));
  for (var i = 0; i < 20000 && h.state.status is! ReaderReady; i++) {
    await tester.pump();
    await h.driver.pump();
  }
  expect(h.state.status, isA<ReaderReady>());
  await _settle(tester, h);
  return h;
}

Future<void> _settle(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox.shrink());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('rolagem: mudar a densidade pede de novo as imagens das '
      'faixas montadas, e a faixa regravada mostra a imagem', (tester) async {
    final decoder = _RecordingDecoder();
    final h = await _open(
      tester,
      await _book(tester),
      decoder,
      ReadingMode.scroll,
    );
    final pictures = h.engine.pictures!;
    // Controle: na densidade 1 a imagem foi pedida e desenhada nesse
    // tamanho.
    expect(decoder.sizes, contains((100, 50)));
    expect(pictures.debugDrawnImages.keys.map((i) => i.width), contains(100));

    await tester.pumpWidget(_app(h, 2));
    await _settle(tester, h);
    expect(
      decoder.sizes,
      contains((200, 100)),
      reason: 'a faixa montada pede a imagem no tamanho da densidade nova',
    );

    // Uma regravação da faixa (aqui, por uma troca de tema) procura a
    // imagem no tamanho novo.
    h.controller.preferences = const ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF000000, text: 0xFFFFFFFF, link: 0xFF8888FF),
      ),
    );
    await h.until(
      () => h.engine.pages!.colorGeneration > 0 && pictures.length > 0,
    );
    await _settle(tester, h);
    expect(
      pictures.debugDrawnImages.keys.map((i) => i.width),
      contains(200),
      reason: 'a faixa regravada desenha a imagem na densidade nova',
    );
    await _close(tester, h);
  });

  testWidgets('páginas: mudar a densidade decodifica a imagem uma vez só no '
      'tamanho novo (a página e a loja pedem a mesma)', (tester) async {
    final decoder = _RecordingDecoder();
    final h = await _open(
      tester,
      await _book(tester),
      decoder,
      ReadingMode.singlePage,
    );
    expect(decoder.sizes, [(100, 50)]);
    await tester.pumpWidget(_app(h, 2));
    await _settle(tester, h);
    expect(decoder.sizes, [(100, 50), (200, 100)]);
    expect(
      h.engine.pictures!.debugDrawnImages.keys.map((i) => i.width),
      contains(200),
      reason: 'a página na tela regravada com a imagem nova',
    );
    await _close(tester, h);
  });
}
