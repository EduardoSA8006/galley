import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/features/reader/presentation/reader_status_view.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  ReaderStatus status, {
  VoidCallback? onBack,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: ReaderStatusView(status: status, onBack: onBack ?? () {}),
    ),
  ),
);

void main() {
  testWidgets('ReaderOpening mostra o indicador de progresso', (tester) async {
    await _pump(tester, const ReaderOpening());
    expect(find.byKey(const Key('reader-opening')), findsOneWidget);
    expect(find.byKey(const Key('reader-failed')), findsNothing);
  });

  testWidgets('ReaderFailed mostra o tipo e a mensagem da exceção', (
    tester,
  ) async {
    await _pump(tester, const ReaderFailed(NotAnEpubException('x')));
    expect(find.byKey(const Key('reader-failed')), findsOneWidget);
    expect(find.textContaining('NotAnEpubException'), findsOneWidget);
    expect(find.text('x'), findsOneWidget);
  });

  testWidgets('"Voltar" chama onBack uma vez', (tester) async {
    var calls = 0;
    await _pump(
      tester,
      const ReaderFailed(NotAnEpubException('x')),
      onBack: () => calls++,
    );
    await tester.tap(find.byKey(const Key('reader-back')));
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('ReaderReady não mostra nada', (tester) async {
    await _pump(tester, const ReaderReady());
    expect(find.byKey(const Key('reader-opening')), findsNothing);
    expect(find.byKey(const Key('reader-failed')), findsNothing);
  });

  testWidgets('erro que não é GalleyException mostra o toString', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderErrorView(error: StateError('quebrou'), onBack: () {}),
        ),
      ),
    );
    expect(find.byKey(const Key('reader-failed')), findsOneWidget);
    expect(find.text('Bad state: quebrou'), findsOneWidget);
  });
}
