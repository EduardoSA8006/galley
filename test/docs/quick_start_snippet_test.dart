// O quick start do README mora em doc/snippets; importar por caminho
// relativo é a forma de exercitá-lo, como em reading_time_snippet_test.dart.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../../doc/snippets/quick_start.dart';
import '../support/epub_builder.dart';

const _chapter =
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title></head>'
    '<body><p>Texto.</p></body></html>';

Widget _app(Widget child) =>
    Directionality(textDirection: TextDirection.ltr, child: child);

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('quick_start_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String validBook() {
    final path = '${tmp.path}/livro.epub';
    File(path).writeAsBytesSync(
      buildEpub({
        'OEBPS/content.opf': opf3(
          manifest:
              '<item id="c" href="c.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c"/>',
        ),
        'OEBPS/c.xhtml': _chapter,
      }),
    );
    return path;
  }

  /// Deixa a abertura do livro (E/S de verdade) terminar: a E/S anda fora do
  /// relógio falso e cada continuação dela só roda num pump. Com o leitor
  /// na tela, para quando o carregamento sai; descartado, dá tempo de sobra.
  Future<void> settleOpening(WidgetTester tester) async {
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
      if (find.byType(BookReader).evaluate().isNotEmpty &&
          find.text('Opening…').evaluate().isEmpty) {
        await tester.pump();
        return;
      }
    }
  }

  testWidgets('mostra o carregamento enquanto o livro abre', (tester) async {
    await tester.pumpWidget(_app(BookReader(path: validBook())));
    expect(find.text('Opening…'), findsOneWidget);
    expect(find.byType(GalleyReader), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settleOpening(tester);
  });

  testWidgets('livro aberto: mostra o GalleyReader', (tester) async {
    await tester.pumpWidget(_app(BookReader(path: validBook())));
    await settleOpening(tester);
    expect(find.byType(GalleyReader), findsOneWidget);
    expect(find.text('Opening…'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settleOpening(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('erro na abertura: mostra o erro, sem erro solto', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(BookReader(path: '${tmp.path}/nao-existe.epub')),
    );
    await settleOpening(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(GalleyReader), findsNothing);
    expect(find.textContaining('BookFileUnavailableException'), findsOneWidget);
  });

  testWidgets('descartado antes de abrir: nada lança', (tester) async {
    await tester.pumpWidget(_app(BookReader(path: validBook())));
    await tester.pumpWidget(const SizedBox());
    await settleOpening(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('descartado antes de um erro na abertura: nada lança', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(BookReader(path: '${tmp.path}/nao-existe.epub')),
    );
    await tester.pumpWidget(const SizedBox());
    await settleOpening(tester);
    expect(tester.takeException(), isNull);
  });
}
