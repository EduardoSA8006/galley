import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/app/app.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';
import 'package:integration_test/integration_test.dart';

/// Abre o app, passa da biblioteca aos detalhes do livro, toca em "Ler" e
/// devolve o controller já pronto.
Future<GalleyController> _openReader(WidgetTester tester) async {
  await tester.pumpWidget(const ProviderScope(child: GalleyExampleApp()));
  // A biblioteca lista o EPUB embutido (título vindo de EpubBook.readInfo).
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byKey(const Key('library-book')).evaluate().isNotEmpty) break;
  }
  expect(find.byKey(const Key('library-book')), findsOneWidget);
  expect(find.textContaining('Livro de Exemplo do Galley'), findsWidgets);

  // Biblioteca -> detalhes -> "Ler" -> leitor.
  await tester.tap(find.byKey(const Key('library-book')));
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byKey(const Key('book-read')).evaluate().isNotEmpty) break;
  }
  expect(find.byKey(const Key('book-read')), findsOneWidget);
  await tester.ensureVisible(find.byKey(const Key('book-read')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('book-read')));
  final container = ProviderScope.containerOf(
    tester.element(find.byType(GalleyExampleApp)),
  );
  GalleyController? controller;
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    controller = container.read(readerControllerProvider).value;
    if (controller?.value.status is ReaderReady) break;
  }
  expect(controller?.value.status, isA<ReaderReady>());
  expect(controller!.value.page, 1);
  return controller;
}

/// O retângulo de [node] em pixels lógicos da tela.
Rect _globalRect(WidgetTester tester, SemanticsNode node) {
  var rect = node.rect;
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    final transform = n.transform;
    if (transform != null) rect = MatrixUtils.transformRect(transform, rect);
  }
  final ratio = tester.view.devicePixelRatio;
  return Rect.fromLTRB(
    rect.left / ratio,
    rect.top / ratio,
    rect.right / ratio,
    rect.bottom / ratio,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('abre o livro, vira 3 páginas pela borda e volta', (
    tester,
  ) async {
    final controller = await _openReader(tester);

    final reader = find.byType(GalleyReader);
    final box = tester.getRect(reader);
    // Zonas de borda: 28% da largura de cada lado (padrão do EdgeTapZones).
    final right = Offset(box.right - box.width * 0.1, box.center.dy);
    final left = Offset(box.left + box.width * 0.1, box.center.dy);

    Future<void> turn(Offset at, int expectedPage) async {
      await tester.tapAt(at);
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (controller.value.page == expectedPage) break;
      }
      expect(controller.value.page, expectedPage);
      // A página muda no início da animação de virada. O próximo toque
      // espera a virada terminar, para conferir uma página por toque (os
      // toques rápidos, que acumulam pelo spec §8.2f, têm teste de widget).
      await tester.pumpAndSettle();
      expect(controller.value.page, expectedPage);
    }

    for (var page = 2; page <= 4; page++) {
      await turn(right, page);
    }
    for (var page = 3; page >= 1; page--) {
      await turn(left, page);
    }
    expect(controller.value.isFirstPage, isTrue);
  });

  testWidgets('toque na chamada de nota abre o popup da nota', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = await _openReader(tester);
    final events = <ReaderEvent>[];
    final sub = controller.events.listen(events.add);
    addTearDown(sub.cancel);

    // A chamada `<sup><a epub:type="noteref" href="#n1">1</a></sup>` do 1º
    // parágrafo do capítulo 1: o nó de link dela dá onde tocar.
    final noteref = find.semantics.byPredicate(
      (n) => n.flagsCollection.isLink && n.label == '1',
      describeMatch: (_) => 'link da chamada de nota "1"',
    );
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (noteref.evaluate().isNotEmpty) break;
    }
    expect(noteref, findsOne);
    await tester.tapAt(_globalRect(tester, noteref.evaluate().single).center);
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byKey(const Key('note-view')).evaluate().isNotEmpty) break;
    }

    expect(events.whereType<NoteTapped>(), hasLength(1));
    expect(events.whereType<InternalLinkTapped>(), isEmpty);
    expect(find.byKey(const Key('note-view')), findsOneWidget);
    expect(controller.value.page, 1);
    semantics.dispose();
  });
}
