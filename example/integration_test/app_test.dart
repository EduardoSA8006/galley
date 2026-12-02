import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/app/app.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('abre o livro, vira 3 páginas pela borda e volta', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: GalleyExampleApp()));
    // A biblioteca mostra o EPUB embutido.
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('3 capítulos').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('Livro de Exemplo do Galley'), findsOneWidget);
    expect(find.text('3 capítulos'), findsOneWidget);

    await tester.tap(find.byKey(const Key('library-book')));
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

    final reader = find.byType(GalleyReader);
    final box = tester.getRect(reader);
    // Zonas de borda: 28% da largura de cada lado (padrão do EdgeTapZones).
    final right = Offset(box.right - box.width * 0.1, box.center.dy);
    final left = Offset(box.left + box.width * 0.1, box.center.dy);

    Future<void> turn(Offset at, int expectedPage) async {
      await tester.tapAt(at);
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (controller!.value.page == expectedPage) break;
      }
      expect(controller!.value.page, expectedPage);
    }

    for (var page = 2; page <= 4; page++) {
      await turn(right, page);
    }
    for (var page = 3; page >= 1; page--) {
      await turn(left, page);
    }
    expect(controller.value.isFirstPage, isTrue);
  });
}
