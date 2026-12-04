import 'package:baseline/bench_shell.dart';
import 'package:baseline/reader_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _canal = MethodChannel('galleybench/launch');
const _fundo = Color(0xFFFFFFFF);
const _textoDelay = 'Calibração 500 ms';

/// Simula o canal da activity com os argumentos dados.
void _simulaCanal({
  String? mode,
  bool autoOpen = false,
  String filesDir = '/x',
}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_canal, (call) async {
        expect(call.method, 'launchArgs');
        return <String, Object?>{
          'book': 'small',
          'mode': mode,
          'autoOpen': autoOpen,
          'filesDir': filesDir,
        };
      });
}

Future<void> _abre(WidgetTester tester) async {
  final launch = (await tester.runAsync(readLaunch))!;
  await tester.pumpWidget(
    BenchApp(
      background: _fundo,
      launch: launch,
      reader: (l) => BaselineReaderPage(launch: l, background: _fundo),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_canal, null);
  });

  testWidgets('autoOpen false: botão Abrir na tela inicial, sem leitor', (
    tester,
  ) async {
    _simulaCanal();
    await _abre(tester);
    expect(find.byKey(const Key('abrir')), findsOneWidget);
    expect(find.byType(BaselineReaderPage), findsNothing);
    expect(tester.getSize(find.byKey(const Key('abrir'))), const Size(240, 64));

    await tester.tap(find.byKey(const Key('abrir')));
    await tester.pumpAndSettle();
    expect(find.byType(BaselineReaderPage), findsOneWidget);
  });

  testWidgets('autoOpen true: leitor depois do primeiro pump', (tester) async {
    _simulaCanal(autoOpen: true);
    await _abre(tester);
    await tester.pump();
    expect(find.byType(BaselineReaderPage), findsOneWidget);
  });

  testWidgets('abrir: rota sem transição e leitor no primeiro quadro', (
    tester,
  ) async {
    _simulaCanal();
    await _abre(tester);
    await tester.tap(find.byKey(const Key('abrir')));
    await tester.pump(); // um único pump, sem pumpAndSettle
    expect(find.byType(BaselineReaderPage), findsOneWidget);

    final rota = ModalRoute.of(
      tester.element(find.byType(BaselineReaderPage)),
    )!;
    expect(rota.transitionDuration, Duration.zero);
    expect(rota.reverseTransitionDuration, Duration.zero);
    expect(rota.opaque, isTrue);
    // A tela inicial fica fora de cena (não construída/pintada).
    expect(find.byKey(const Key('abrir')), findsNothing);
    expect(find.byKey(const Key('abrir'), skipOffstage: false), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(BaselineReaderPage), findsNothing);
  });

  testWidgets('modo inválido falha alto', (tester) async {
    _simulaCanal(mode: 'paginado');
    final erro = await tester.runAsync(() async {
      try {
        await readLaunch();
        return null;
      } on ArgumentError catch (e) {
        return e;
      }
    });
    expect(erro, isA<ArgumentError>());
  });

  testWidgets('mode delay: texto ausente aos 499 ms e presente aos 500 ms', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BaselineReaderPage(
          launch: const BenchLaunch(
            book: 'small',
            mode: BenchMode.delay,
            autoOpen: false,
            filesDir: '/x',
          ),
          background: _fundo,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 499));
    expect(find.text(_textoDelay), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text(_textoDelay), findsOneWidget);
  });

  testWidgets('voltar retorna à tela inicial', (tester) async {
    _simulaCanal();
    await _abre(tester);
    await tester.tap(find.byKey(const Key('abrir')));
    await tester.pumpAndSettle();
    expect(find.byType(BaselineReaderPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BaselineReaderPage), findsNothing);
    expect(find.byKey(const Key('abrir')), findsOneWidget);
  });

  testWidgets('bookPath e modo vêm do canal', (tester) async {
    _simulaCanal(mode: 'scroll', filesDir: '/x');
    final launch = (await tester.runAsync(readLaunch))!;
    expect(launch.bookPath, '/x/books/small.epub');
    expect(launch.mode, BenchMode.scroll);
    expect(launch.autoOpen, isFalse);
  });
}
