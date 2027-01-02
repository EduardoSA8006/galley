import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';
import 'package:galley_example/features/reader/presentation/toc_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/epub_builder.dart';

/// Um livro com 60 entradas no sumário, todas no mesmo arquivo.
Uint8List _epub() {
  String page(String body) =>
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>t</title></head>'
      '<body>$body</body></html>';
  return buildEpub({
    'OEBPS/content.opf': opf3(
      manifest:
          '<item id="nav" href="nav.xhtml" properties="nav" '
          'media-type="application/xhtml+xml"/>'
          '<item id="a" href="livro.xhtml" '
          'media-type="application/xhtml+xml"/>',
      spine: '<itemref idref="a"/>',
    ),
    'OEBPS/livro.xhtml': page('<p>x</p>'),
    'OEBPS/nav.xhtml': page(
      '<nav epub:type="toc"><ol>${[for (var i = 1; i <= 60; i++) '<li><a href="livro.xhtml#c$i">Capítulo $i</a></li>'].join()}</ol></nav>',
    ),
  });
}

/// Um controller de que só o estado é lido.
class _Controller extends Fake implements GalleyController {
  _Controller(this.value);

  @override
  final ReaderState value;
}

void main() {
  /// Abre o sumário com a leitura na entrada [n] (0: em nenhuma) e devolve as linhas marcadas.
  Future<List<ListTile>> open(WidgetTester tester, int n) async {
    final book = (await tester.runAsync(() => EpubBook.fromBytes(_epub())))!;
    addTearDown(book.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bookProvider.overrideWith((_) => book)],
        child: MaterialApp(
          home: Scaffold(
            body: TocSheet(
              controller: _Controller(
                ReaderState(
                  chapter: ReaderChapter(
                    spineIndex: 0,
                    item: book.spine.items.single,
                    tocEntry: n == 0 ? null : book.navigation.toc[n - 1],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester
        .widgetList<ListTile>(find.byType(ListTile))
        .where((t) => t.selected)
        .toList();
  }

  for (final n in [3, 40, 60]) {
    testWidgets('abre na entrada atual ($n), a única marcada', (tester) async {
      final selected = await open(tester, n);
      expect(selected, hasLength(1));
      expect((selected.single.title! as Text).data, 'Capítulo $n');
      expect(find.text('Capítulo $n').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('antes da primeira entrada: do começo, sem marca', (
    tester,
  ) async {
    expect(await open(tester, 0), isEmpty);
    expect(find.text('Capítulo 1').hitTestable(), findsOneWidget);
  });
}
