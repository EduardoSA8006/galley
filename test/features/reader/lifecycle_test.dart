// Ciclo de vida do leitor (SP6 §8.6; Task 25): o `dispose` do controller
// libera tudo — `ui.Picture`, `ui.Image`, parágrafos medidos e de pintura,
// retenções no paginador — e encerra o worker; reabrir o mesmo livro não
// registra as fontes de novo.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../support/controller_harness.dart';
import '../../support/memory_probe.dart';
import '../../support/reader_fixture.dart';
import '../../support/real_fonts.dart';

/// [FontLoader] que só conta os registros, por família interna.
final class _CountingLoader implements FontLoader {
  final Map<String, int> loads = {};

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    loads.update(internalFamily, (n) => n + 1, ifAbsent: () => 1);
    return true;
  }
}

const double _w = 448;
const double _h = 624;

final class _Rig {
  _Rig(this.h, this.measurer, this.factory, this.tracker);
  final ControllerHarness h;
  final TrackingMeasurer measurer;
  final CountingPaintFactory factory;
  final NativeTracker tracker;
}

Future<_Rig> _open(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tracker = NativeTracker()..install();
  addTearDown(tracker.uninstall);
  final measurer = TrackingMeasurer(
    FakeTextMeasurer(clock: FakeClock(), microsPerChar: 1),
  );
  final factory = CountingPaintFactory();
  final h = ControllerHarness(
    layout: layout,
    measurer: measurer,
    paintFactory: factory,
    imageDecoder: SyntheticImageDecoder(),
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
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    await h.drain();
  }
  return _Rig(h, measurer, factory, tracker);
}

/// Lê algumas vistas (com imagens decodificadas e vizinhas gravadas) e
/// troca o tema no meio (duas gerações de cor vivas).
Future<void> _read(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 8; i++) {
    await h.run(() => h.controller.next());
    await tester.pump();
    await h.drain();
    await tester.pump();
  }
  h.controller.preferences = const ReaderPreferences(
    theme: Preference(
      ReaderTheme(background: 0xFFF4ECD8, text: 0xFF332211, link: 0xFF0000AA),
    ),
  );
  await tester.pump();
  await h.driver.pump();
  await tester.pump();
}

void main() {
  test('reabrir o mesmo livro 5 vezes: FontLoader.load uma vez por '
      'face', () async {
    final book = await readerBook(
      css:
          '@font-face{font-family:"Livro";src:url(fonts/a.ttf)}'
          '@font-face{font-family:"Outra";src:url(fonts/b.ttf)}'
          'body{margin:0} p{margin:0;font-family:"Livro"}'
          'p.o{font-family:"Outra"}',
      body: (i) => '<p>${wordsForLines(20)}</p><p class="o">fim</p>',
      extra: {
        'OEBPS/fonts/a.ttf': fixtureFontBytes(kRealFontFiles[kSerif]!),
        'OEBPS/fonts/b.ttf': fixtureFontBytes(kRealFontFiles[kArabic]!),
      },
    );
    final loader = _CountingLoader();
    final cache = FontLoadCache();
    for (var i = 0; i < 5; i++) {
      final h = ControllerHarness(fontLoader: loader, fontCache: cache);
      await h.openReady(book);
      await h.drain();
      await h.run(() => h.controller.goToSpine(2));
      expect(h.state.status, isA<ReaderReady>());
      await h.close();
    }
    expect(loader.loads, hasLength(2));
    expect(loader.loads.values, everyElement(1));
  });

  for (final mode in ReadingMode.values) {
    testWidgets('dispose no ${mode.name}: zero Picture, Image, parágrafos e '
        'retenções; worker encerrado', (tester) async {
      final book = (await tester.runAsync(memoryBook))!;
      final r = await _open(tester, book, layout: GalleyLayout(mode: mode));
      final h = r.h;
      await _read(tester, h);
      final store = h.engine.pages!;
      final pictures = h.engine.pictures!;
      final images = h.engine.images!;
      final inner = h.inners.single;
      expect(r.tracker.pictures, isNotEmpty);
      expect(r.tracker.images, isNotEmpty);
      expect(r.measurer.live, greaterThan(0));
      expect(r.factory.live, greaterThan(0));
      expect(store.debugRetained, greaterThan(0));

      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(store.debugRetained, 0, reason: 'retenções');
      expect(pictures.length, 0);
      expect(images.bytes, 0);
      expect(r.factory.live, 0, reason: 'parágrafos de pintura');
      expect(r.tracker.images, isEmpty, reason: 'ui.Image');
      expect(r.tracker.pictures, isEmpty, reason: 'ui.Picture');
      expect(h.source.disposed, isTrue);
      await expectLater(inner.summary(0), throwsA(isA<BookClosedException>()));
      expect(r.measurer.live, 0, reason: 'parágrafos medidos');
    });
  }
}
