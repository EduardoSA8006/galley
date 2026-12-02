// Golden do `GalleyNoteView` (SP7 7a, Task 16): a nota (e) — itálico, link
// e imagem — com a formatação do livro, sem o marcador nem o "↩", na
// largura 320, tema claro. Prova a decisão [U] "com a formatação do livro"
// (spec §8.5): o fragmento sai do worker com o estilo do capítulo e é
// pintado pelo mesmo `GalleyPage` das páginas.
//
// Gerado e conferido só no Linux com o Flutter 3.47.5 (como os do pintor).
// Para regerar, conferindo a imagem a olho:
//
//   flutter test --tags golden --update-goldens \
//     test/features/reader/goldens/note_view_golden_test.dart
@Tags(['golden'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/notes.dart' show subtreeEnd;
import 'package:galley/src/features/reading/presentation/reader_note.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/real_fonts.dart';

const double _w = 448;
const double _h = 624;

/// A nota (e) dos livros de notas, com a folha de corpo dos goldens e a
/// imagem de verdade no livro (40 × 24). O "1." inicial e o "↩" saem.
Future<EpubBook> _book() => readerBook(
  chapters: 1,
  css:
      'body{margin:0; font-family:"Serif"; font-size:18px} '
      'p{margin:0 0 8px}',
  extra: {'OEBPS/f.png': pngHeader(40, 24)},
  body: (_) =>
      '<p>Texto<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
      '<aside epub:type="footnote" id="n1"><p>1. Ver <i>Obra</i> em '
      '<a href="http://x">x</a>. <img src="f.png" alt=""/> '
      '<a href="#r1">↩</a></p></aside>',
);

void main() {
  setUpAll(loadRealFonts);

  testWidgets('nota.png: itálico, link e imagem, sem marcador nem ↩', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(_book))!;
    final h = ControllerHarness(
      measurer: const FlutterTextMeasurer(),
      imageDecoder: SyntheticImageDecoder(),
    )..settler = tester.pump;
    final shown = ValueNotifier<ReaderNote?>(null);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned.fill(child: GalleyReader(controller: h.controller)),
            Positioned(
              left: 0,
              top: 300,
              width: 320,
              child: RepaintBoundary(
                key: const Key('nota'),
                child: ValueListenableBuilder<ReaderNote?>(
                  valueListenable: shown,
                  builder: (context, note, _) => note == null
                      ? const SizedBox.shrink()
                      : GalleyNoteView(controller: h.controller, note: note),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await h.openReady(book);
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump();
        await h.drain();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pump();
    }

    await settle();
    expect(h.state.status, isA<ReaderReady>());
    final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
    final call = tree.elementById('r1')!;
    final rects = h.controller.rectsFor(
      DocumentPosition(0, call, 0),
      DocumentPosition(0, subtreeEnd(tree, call), 0),
    );
    await tester.tapAt(rects.reduce((a, b) => a.expandToInclude(b)).center);
    await settle();
    shown.value = h.events.whereType<NoteTapped>().single.note;
    await settle();
    // A imagem chega decodificada depois do primeiro quadro.
    await settle();

    await expectLater(
      find.byKey(const Key('nota')),
      matchesGoldenFile('nota.png'),
    );
    shown.value = null;
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}
