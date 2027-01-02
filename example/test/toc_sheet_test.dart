import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';
import 'package:galley_example/features/reader/presentation/toc_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/epub_builder.dart';

/// O título da entrada [i]: com [long], um de cada três não cabe numa linha, e
/// o de 40 nem em duas.
String _label(int i, {required bool long}) => [
  'Capítulo $i',
  if (long && i % 3 == 1) 'de como o viajante chegou à cidade e não a achou',
  if (long && i == 40) 'e do que mais lhe aconteceu ' * 4,
].join(' ');

/// Um livro com 60 entradas no sumário, todas no mesmo arquivo.
Uint8List _epub({required bool long}) {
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
      '<nav epub:type="toc"><ol>${[for (var i = 1; i <= 60; i++) '<li><a href="livro.xhtml#c$i">${_label(i, long: long)}</a></li>'].join()}</ol></nav>',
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
  /// Abre o sumário com a leitura na entrada [n] (0: em nenhuma) e
  /// devolve as linhas marcadas.
  Future<List<ListTile>> open(
    WidgetTester tester,
    int n, {
    bool long = false,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final book = (await tester.runAsync(
      () => EpubBook.fromBytes(_epub(long: long)),
    ))!;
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

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'títulos longos, letra do sistema em $scale: até duas linhas, e '
      'a lista abre na atual',
      (tester) async {
        for (final n in [3, 40, 60]) {
          await tester.pumpWidget(const SizedBox());
          final selected = await open(tester, n, long: true, textScale: scale);
          expect(selected, hasLength(1));
          final title = find.text(_label(n, long: true).trim());
          final tile = tester.getRect(
            find.ancestor(of: title, matching: find.byType(ListTile)),
          );
          final list = tester.getRect(find.byKey(const Key('toc-list')));
          // A linha atual inteira, com o título inteiro dentro dela.
          expect(tile.top, greaterThanOrEqualTo(list.top - 0.01));
          expect(tile.bottom, lessThanOrEqualTo(list.bottom + 0.01));
          final text = tester.getRect(title);
          expect(text.top, greaterThanOrEqualTo(tile.top));
          expect(text.bottom, lessThanOrEqualTo(tile.bottom));
          if (n == 40) {
            final paragraph = tester.renderObject<RenderParagraph>(title);
            expect(paragraph.didExceedMaxLines, isTrue);
            expect(paragraph.maxLines, 2);
            // Duas acima dela, que é onde a lista abre.
            expect(tile.top, greaterThan(list.top));
            // Controle: as alturas diferem (39 cabe numa linha com a letra 1).
            if (scale == 1) {
              final short = find.ancestor(
                of: find.text('Capítulo 39'),
                matching: find.byType(ListTile),
              );
              expect(tester.getSize(short).height, lessThan(tile.height));
            }
          }
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('antes da primeira entrada: do começo, sem marca', (
    tester,
  ) async {
    expect(await open(tester, 0), isEmpty);
    expect(find.text('Capítulo 1').hitTestable(), findsOneWidget);
  });
}
