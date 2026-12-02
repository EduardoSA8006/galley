import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/app/app.dart';
import 'package:galley_example/features/reader/domain/reader_settings.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';

/// Abre o app com o livro de exemplo e devolve o que os testes precisam.
class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  late final EpubBook book;

  Future<void> start() async {
    book = (await tester.runAsync(
      () => EpubBook.fromBytes(File('assets/sample.epub').readAsBytesSync()),
    ))!;
    addTearDown(() async {
      // Desmonta a árvore (cancela o relógio das barras) antes do fim.
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bookProvider.overrideWith((ref) => book)],
        child: const GalleyExampleApp(),
      ),
    );
    await until(
      () => find.byKey(const Key('library-book')).evaluate().isNotEmpty,
    );
  }

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(GalleyExampleApp)));

  GalleyController get controller =>
      container.read(readerControllerProvider).requireValue;

  ReaderState get state => controller.value;

  /// Deixa o worker (isolate) e os quadros andarem até [done] valer.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done(), isTrue);
  }

  Future<void> openReader() async {
    await tester.tap(find.byKey(const Key('library-book')));
    await until(() => find.byType(GalleyReader).evaluate().isNotEmpty);
    await until(
      () =>
          container.read(readerControllerProvider).hasValue &&
          state.status is ReaderReady,
    );
  }

  /// Deixa a folha inferior (rota nova) montar e terminar de subir.
  Future<void> settleSheet() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  bool get barsVisible => container.read(barsVisibleProvider);

  Future<void> showBars() async {
    if (barsVisible) return;
    await tester.tapAt(tester.getCenter(find.byType(GalleyReader)));
    await tester.pump();
    expect(barsVisible, isTrue);
  }
}

void main() {
  // Binding "ao vivo": relógio real. O leitor usa um worker (isolate) de
  // verdade e agenda trabalho com timers de duração zero; sob o relógio
  // falso do `testWidgets` padrão, `pump` pode girar sem fim esperando uma
  // resposta do worker que só chega no laço de eventos real.
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tocar no livro abre o GalleyReader e fica ReaderReady', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    expect(find.text('3 capítulos'), findsOneWidget);
    await h.openReader();
    expect(find.byType(GalleyReader), findsOneWidget);
    expect(h.state.status, isA<ReaderReady>());
    expect(h.state.page, 1);
  });

  testWidgets('toque no centro alterna as barras, que somem após 3 s', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    expect(h.barsVisible, isTrue);
    await tester.pump(const Duration(seconds: 4));
    expect(h.barsVisible, isFalse);
    await tester.tapAt(tester.getCenter(find.byType(GalleyReader)));
    await tester.pump();
    expect(h.barsVisible, isTrue);
    expect(find.byKey(const Key('page-indicator')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(h.barsVisible, isFalse);
  });

  testWidgets('item do sumário muda o capítulo', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    expect(h.state.chapter?.spineIndex, 0);
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-toc')));
    await h.settleSheet();
    // Sumário aninhado: capítulo e seções.
    expect(find.text('Segundo capítulo'), findsOneWidget);
    expect(find.text('Seção 2.1'), findsOneWidget);
    await tester.tap(find.text('Segundo capítulo'));
    await h.until(() => h.state.chapter?.spineIndex == 1);
    expect(h.state.chapter?.spineIndex, 1);
  });

  testWidgets('mudar o tema não muda a página', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    await h.until(() => h.state.estimatedTotalPages > 2);
    unawaited(h.controller.next());
    await h.until(() => h.state.page == 2);
    final before = h.state.position;
    await h.showBars();
    await tester.tap(find.byKey(const Key('reader-preferences')));
    await h.settleSheet();
    await tester.tap(find.text('Escuro'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      h.container.read(readerSettingsProvider).themeKind,
      ReaderThemeKind.dark,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(h.state.page, 2);
    expect(h.state.position, before);
  });

  testWidgets('trocar para rolagem mantém o capítulo', (tester) async {
    final h = _Harness(tester);
    await h.start();
    await h.openReader();
    unawaited(h.controller.goToSpine(1));
    await h.until(() => h.state.chapter?.spineIndex == 1);
    h.container
        .read(readerSettingsProvider.notifier)
        .update((s) => s.copyWith(mode: ReadingMode.scroll));
    await h.until(() => h.controller.layout.mode == ReadingMode.scroll);
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(h.state.status, isA<ReaderReady>());
    expect(h.state.chapter?.spineIndex, 1);
  });

  testWidgets(
    'sair e voltar restaura a página e descarta o controller antigo',
    (tester) async {
      final h = _Harness(tester);
      await h.start();
      await h.openReader();
      await h.until(() => h.state.estimatedTotalPages > 2);
      unawaited(h.controller.next());
      await h.until(() => h.state.page == 2);
      // O salvamento vem do evento PageChanged (assíncrono).
      await h.until(() => h.container.read(savedPositionProvider).isNotEmpty);
      final old = h.controller;

      await h.showBars();
      await tester.tap(find.byKey(const Key('reader-back')));
      await h.until(() => find.byType(GalleyReader).evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      // Descartado: usar o controller antigo é erro de uso.
      expect(() => old.addListener(() {}), throwsFlutterError);

      await h.openReader();
      expect(identical(h.controller, old), isFalse);
      await h.until(() => h.state.page == 2);
      expect(h.state.status, isA<ReaderReady>());
      expect(tester.takeException(), isNull);
    },
  );
}
