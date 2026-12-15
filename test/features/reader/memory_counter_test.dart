// Tetos de memória do leitor (SP6 §8.6, §8.13; Task 25, A21): o leitor
// inteiro (controller, paginador, worker em processo e `GalleyReader`)
// navegando 200 páginas no paginado e no lado a lado e 40 telas de rolagem
// num livro com imagens. A cada passo conta:
//
// - `ui.Picture` vivos (criados e sem `dispose`, pelos ganchos do `dart:ui`:
//   os do cache de `Picture` e os das camadas do framework);
// - bytes de imagem vivos: os do cache de imagens decodificadas mais os das
//   imagens que ele já despejou e que algum `Picture` guardado ainda retém
//   (`PagePictureCache.debugDrawnImages`);
// - parágrafos vivos: os medidos (sem `dispose`) mais os de pintura (sem
//   `dispose`), inclusive os da geração anterior durante uma troca de tema.
//
// Os tetos de memória do layout (SP5) ficam em
// `test/features/layout/memory_counter_test.dart`. Os tetos aqui são o
// medido × 1,25 (arredondado para cima), com o medido no comentário; um
// aumento de mais de 25% reprova.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../support/controller_harness.dart';
import '../../support/memory_probe.dart';

/// Teto de `ui.Picture` vivos no leitor (os do cache, com teto
/// `kMaxCachedPictures` = 8, e os das camadas do framework).
///
/// Medido (2026-12-01): 9 no paginado, 17 no lado a lado (o cache cheio:
/// vista atual, anterior e seguinte), 7 na rolagem e 9 na troca de tema;
/// teto = 17 × 1,25 = 21,25 → 22.
const int kMaxLivePictures = 22;

/// Teto de bytes de imagem vivos: os do cache de imagens decodificadas mais
/// os das imagens que ele já despejou e algum `Picture` guardado ainda
/// retém.
///
/// Medido (2026-12-01): 24.240.000 no paginado (101 imagens de 300 × 200
/// em 200 páginas: o cache guarda as já vistas até `kImageCacheMaxBytes` =
/// 64 MiB, sem despejar neste roteiro), 4.236.672 no lado a lado (imagens
/// menores, na meia largura), 6.480.000 na rolagem e 4.080.000 na troca de
/// tema; teto = 24.240.000 × 1,25 = 30.300.000.
const int kMaxLiveImageBytes = 30300000;

/// Teto de parágrafos vivos: os medidos (sem `dispose`) mais os de pintura
/// (sem `dispose`), inclusive os da geração anterior durante uma troca de
/// tema.
///
/// Medido: 44 no paginado, 57 no lado a lado, 118 na rolagem (o capítulo
/// atual preso inteiro; eram 100 em 2026-12-01) e 65 na troca de tema; teto
/// = 100 × 1,25 = 125, hoje a 94% na rolagem: pouca folga.
const int kMaxControllerParagraphs = 125;

const double _w = 448;
const double _h = 624;

/// O leitor montado com as sondas.
final class _Probe {
  _Probe(this.tester, this.h, this.measurer, this.factory, this.tracker);

  final WidgetTester tester;
  final ControllerHarness h;
  final TrackingMeasurer measurer;
  final CountingPaintFactory factory;
  final NativeTracker tracker;

  int maxPictures = 0;
  int maxImageBytes = 0;
  int maxParagraphs = 0;

  /// Bytes de imagem vivos agora.
  int get imageBytes {
    final engine = h.engine;
    var bytes = engine.images?.bytes ?? 0;
    final drawn = engine.pictures?.debugDrawnImages ?? const {};
    for (final MapEntry(:key, :value) in drawn.entries) {
      // Despejada do cache de imagens, mas retida pelo `Picture`.
      if (key.debugDisposed) bytes += value;
    }
    return bytes;
  }

  int get paragraphs => measurer.live + factory.live;

  void sample() {
    final pictures = tracker.pictures.length;
    if (pictures > maxPictures) maxPictures = pictures;
    final bytes = imageBytes;
    if (bytes > maxImageBytes) maxImageBytes = bytes;
    final p = paragraphs;
    if (p > maxParagraphs) maxParagraphs = p;
  }

  /// Quadros e fatias até assentar, medindo no caminho.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      await h.drain();
      sample();
    }
    await tester.pump();
    sample();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
    tracker.uninstall();
  }
}

Future<_Probe> _open(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
  int? imageCacheMaxBytes,
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tracker = NativeTracker()..install();
  addTearDown(tracker.uninstall);
  final clock = FakeClock();
  final measurer = TrackingMeasurer(
    FakeTextMeasurer(clock: clock, microsPerChar: 1),
  );
  final factory = CountingPaintFactory();
  final h = ControllerHarness(
    layout: layout,
    measurer: measurer,
    paintFactory: factory,
    imageDecoder: SyntheticImageDecoder(),
    imageCacheMaxBytes: imageCacheMaxBytes,
  )..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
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
  unawaited(h.controller.open(book));
  for (var i = 0; i < 20000 && h.state.status is! ReaderReady; i++) {
    await tester.pump();
    await h.driver.pump();
  }
  expect(h.state.status, isA<ReaderReady>());
  final probe = _Probe(tester, h, measurer, factory, tracker);
  await probe.settle();
  return probe;
}

Future<EpubBook> _book(WidgetTester tester) async =>
    (await tester.runAsync(memoryBook))!;

/// Navega [views] vistas para a frente, uma por vez, medindo.
Future<void> _forward(_Probe p, int views) async {
  for (var i = 0; i < views; i++) {
    await p.h.run(() => p.h.controller.next());
    await p.settle();
  }
}

void _check(String what, _Probe p) {
  // ignore: avoid_print
  print(
    '$what: Picture vivos ${p.maxPictures}, bytes de imagem '
    '${p.maxImageBytes}, parágrafos ${p.maxParagraphs}',
  );
  expect(p.maxPictures, lessThanOrEqualTo(kMaxLivePictures), reason: what);
  expect(p.maxImageBytes, lessThanOrEqualTo(kMaxLiveImageBytes), reason: what);
  expect(
    p.maxParagraphs,
    lessThanOrEqualTo(kMaxControllerParagraphs),
    reason: what,
  );
}

/// Teto do cache de imagens no roteiro com despejo (F9).
const int _evictCap = 2 * 1024 * 1024;

/// Bytes de uma imagem do livro de teste (300 × 200 px, RGBA).
const int _imageBytes = 240000;

/// Folga sobre o teto: imagens já despejadas que `Picture` guardados ainda
/// retêm (até 8 imagens; medido: 0 retidas depois do despejo).
const int _evictSlack = 8 * _imageBytes;

void main() {
  testWidgets('paginado com despejo: bytes de imagem vivos <= teto do cache '
      '+ os retidos pelos Picture guardados', (tester) async {
    final p = await _open(
      tester,
      await _book(tester),
      imageCacheMaxBytes: _evictCap,
    );
    var maxCache = 0;
    var maxRetained = 0;
    for (var i = 0; i < 200; i++) {
      await p.h.run(() => p.h.controller.next());
      await p.settle();
      final cache = p.h.engine.images?.bytes ?? 0;
      if (cache > maxCache) maxCache = cache;
      final retained = p.imageBytes - cache;
      if (retained > maxRetained) maxRetained = retained;
    }
    // ignore: avoid_print
    print(
      'despejo: cache máx $maxCache, retidos por Picture máx $maxRetained, '
      'vivos máx ${p.maxImageBytes}',
    );
    // Controle positivo: o roteiro carregou imagens a ponto de encher o cache
    // (sem despejo chegaria a 24.240.000 B), senão o teto passaria em vão.
    expect(maxCache, greaterThan(_evictCap - _imageBytes));
    expect(maxCache, lessThanOrEqualTo(_evictCap));
    expect(p.maxImageBytes, lessThanOrEqualTo(_evictCap + _evictSlack));
    await p.close();
  });

  testWidgets('paginado: 200 páginas para a frente', (tester) async {
    final p = await _open(tester, await _book(tester));
    await _forward(p, 200);
    expect(p.h.globalPage, 200);
    _check('paginado', p);
    await p.close();
  });

  testWidgets('lado a lado: 200 páginas (100 vistas) para a frente', (
    tester,
  ) async {
    final p = await _open(
      tester,
      await _book(tester),
      layout: const GalleyLayout(mode: ReadingMode.spread),
    );
    await _forward(p, 100);
    expect(p.h.globalPage, greaterThanOrEqualTo(190));
    _check('lado a lado', p);
    await p.close();
  });

  testWidgets('rolagem: 40 telas', (tester) async {
    final p = await _open(
      tester,
      await _book(tester),
      layout: const GalleyLayout(mode: ReadingMode.scroll),
    );
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    for (var i = 0; i < 40; i++) {
      final position = scrollable.position;
      position.jumpTo(position.pixels + _h);
      await p.settle();
    }
    expect(scrollable.position.pixels, greaterThan(30 * _h));
    _check('rolagem', p);
    await p.close();
  });

  testWidgets('troca de tema no meio: parágrafos das duas gerações', (
    tester,
  ) async {
    final p = await _open(tester, await _book(tester));
    await _forward(p, 20);
    for (var i = 0; i < 6; i++) {
      p.h.controller.preferences = ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            // Dois temas claros: só cor (sem repaginar).
            background: i.isEven ? 0xFFF4ECD8 : 0xFFFFFFF0,
            text: i.isEven ? 0xFF332211 : 0xFF111111,
            link: 0xFF0000AA,
          ),
        ),
      );
      // Sem assentar: a geração anterior ainda está viva enquanto a nova
      // monta (fatia a fatia).
      for (var k = 0; k < 3; k++) {
        await tester.pump();
        await p.h.driver.pump();
        p.sample();
      }
      await _forward(p, 2);
    }
    _check('troca de tema', p);
    await p.close();
  });
}
