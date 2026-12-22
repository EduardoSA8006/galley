[English](../en/testing.md)

# Testes

## O relógio falso

O `testWidgets` roda num relógio falso: timers e futures só andam quando o teste bombeia quadros (`pump`). O leitor do Galley depende de coisas fora desse relógio, como o isolate do worker e a leitura de arquivos. Um teste que só espera `controller.open` ou `controller.next` fica aguardando uma resposta que nunca chega, e trava.

São necessárias duas coisas:

- rodar o que mexe com arquivos ou com o worker dentro de `tester.runAsync`, que usa o relógio real;
- bombear quadros enquanto espera: `next` e `goToSpine`, por exemplo, só completam com quadros bombeados.

## Esperar uma condição

Este auxiliar alterna uma espera real curta e um quadro até a condição valer:

<!-- snippet: testing.dart#pump-until -->
```dart
Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue);
}
```

## Um teste do leitor

<!-- snippet: testing.dart#reader-test -->
```dart
testWidgets('opens the book and turns the page', (tester) async {
  final book = (await tester.runAsync(
    () => EpubBook.open('test/assets/book.epub'),
  ))!;
  final controller = GalleyController();
  addTearDown(() async {
    controller.dispose();
    await tester.runAsync(book.close);
  });

  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: GalleyReader(controller: controller),
    ),
  );
  unawaited(controller.open(book));
  await pumpUntil(tester, () => controller.value.status is ReaderReady);

  unawaited(controller.next());
  await pumpUntil(tester, () => controller.value.page == 2);
});
```

- O livro é aberto e fechado dentro do `runAsync`.
- `open` e `next` não são aguardados; o teste espera o estado a que eles levam.
- O controller é descartado antes de o livro ser fechado, como num app.
- Até o Flutter 3.47, o `flutter_test` confere os timers pendentes antes de rodar os `addTearDown`. Nessas versões, descarte o controller também no fim do corpo do teste (depois de `await tester.pumpWidget(const SizedBox())`), senão uma fatia de layout ainda agendada, ou um pedido ainda em voo no worker, faz o teste falhar com "A Timer is still pending".

## O binding real

Chamar `LiveTestWidgetsFlutterBinding.ensureInitialized()` no início do `main` roda os testes no relógio real, como nos testes de integração. Os passos que completam com quadros ainda precisam deles, então o `pumpUntil` continua útil.

## Sem widgets

O `EpubBook`, os metadados, o `readInfo` e o JSON do `EpubInfo` são Dart puro e não precisam do relógio falso nem de widget:

<!-- snippet: testing.dart#metadata-test -->
```dart
test('reads the title without a widget', () async {
  final info = await EpubBook.readInfo('test/assets/book.epub');
  expect(info.metadata.title, isNotEmpty);
});
```
