[English](../en/reading.md)

# Leitura

## Modos de leitura

`GalleyLayout.mode` escolhe como o livro aparece:

- `ReadingMode.singlePage`: uma página por vez (o padrão);
- `ReadingMode.spread`: duas páginas lado a lado, separadas por `spreadGap`;
- `ReadingMode.scroll`: cada capítulo numa faixa contínua, com rolagem vertical.

<!-- snippet: reading.dart#layout -->
```dart
final controller = GalleyController(
  layout: const GalleyLayout(
    mode: ReadingMode.spread,
    margins: PageInsets.all(24),
    spreadGap: 32,
  ),
);
```

Para trocar de modo durante a leitura, atribua um layout novo. O `copyWith` mantém os outros campos; o livro repagina e fica na mesma posição:

<!-- snippet: reading.dart#switch-mode -->
```dart
controller.layout = controller.layout.copyWith(mode: ReadingMode.scroll);
```

## Virar a página

O usuário vira a página arrastando (ou rolando). Pelo código:

<!-- snippet: reading.dart#navigation -->
```dart
await controller.next();
await controller.previous();
await controller.goTo(position);
await controller.goToSpine(2);
await controller.goToTocEntry(book.navigation.toc.first);
```

`next` e `previous` avançam ou voltam uma tela (duas páginas em `spread`); no começo ou no fim do livro, não fazem nada. `goToSpine` limita o índice ao spine, e `goToTocEntry` recebe uma entrada de `book.navigation.toc`. A página atual fica na tela até a pedida ficar pronta; se chegarem vários pedidos nesse meio-tempo, vale o último.

## Número da página e progresso

O `GalleyController` é um `ValueListenable<ReaderState>`. O estado traz a página na tela (`page`, a partir de 1), `estimatedTotalPages`, `progress` (de 0 a 1), `chapter`, `pagesLeftInChapter`, `isFirstPage` e `isLastPage`. O total é uma estimativa até o livro inteiro ser paginado (`layoutComplete`); `pageIsEstimate` diz se ainda é:

<!-- snippet: reading.dart#page-number -->
```dart
Widget pageNumber(GalleyController controller) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      final page = state.page;
      if (page == null) return const SizedBox.shrink();
      final total = state.pageIsEstimate
          ? '~${state.estimatedTotalPages}'
          : '${state.estimatedTotalPages}';
      return Text('$page / $total');
    },
  );
}
```

Quando uma página ou uma repaginação passa de uns 300 ms, `isRepaginating` vira `true`: é a hora de mostrar um indicador de progresso.

## Transições e toques nas bordas

<!-- snippet: reading.dart#reader-widget -->
```dart
Widget readerWidget(GalleyController controller, VoidCallback toggleBars) {
  return GalleyReader(
    controller: controller,
    transition: PageTransitions.fade,
    edgeTaps: const EdgeTapZones(fraction: 0.2),
    turnDuration: const Duration(milliseconds: 200),
    onTap: (localPosition) => toggleBars(),
  );
}
```

- `transition`: `PageTransitions.slide` (o padrão), `.fade` ou `.none`, nos modos paginados.
- `edgeTaps`: uma faixa de `fraction` da largura em cada lado vira a página (a esquerda volta, a direita avança). `null`, o padrão, desliga os toques nas bordas.
- `onTap`: recebe os toques fora das faixas, na posição local. No modo `scroll`, todo toque vem para cá.
- `turnDuration`: a duração de uma virada feita por toque ou pelo código.

Em livros da direita para a esquerda, os gestos, as bordas, o sentido da transição e o par de páginas do `spread` se invertem.

Uma transição própria estende `PageTransition` e compõe as duas páginas para um `progress` de 0 (só `outgoing`) a 1 (só `incoming`). O `build` roda a cada quadro da virada; mantenha-o barato:

<!-- snippet: reading.dart#custom-transition -->
```dart
class ZoomTransition extends PageTransition {
  const ZoomTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 1 - progress, child: outgoing),
        Opacity(
          opacity: progress,
          child: Transform.scale(scale: 0.9 + 0.1 * progress, child: incoming),
        ),
      ],
    );
  }
}
```

## Abertura e falhas

`controller.open` nunca lança. O future completa quando a primeira página fica pronta ou a abertura falha, ou na hora, se o `GalleyReader` ainda não mediu a área: a abertura continua assim que o tamanho chega. Por isso, mantenha o `GalleyReader` na árvore enquanto o livro abre e leia o resultado em `state.status`:

<!-- snippet: reading.dart#status -->
```dart
Widget statusView(
  GalleyController controller,
  Widget reader,
  Widget spinner,
  Widget Function(GalleyException error) errorView,
) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      if (state.status case ReaderFailed(:final error)) {
        return errorView(error);
      }
      return Stack(
        fit: StackFit.expand,
        children: [reader, if (state.status is ReaderOpening) spinner],
      );
    },
  );
}
```

`ReaderFailed.error` é uma `GalleyException`. Problemas que o Galley contorna (uma imagem ilegível, uma propriedade de CSS sem suporte) não derrubam o leitor; vão para o `DiagnosticSink` passado ao controller (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

`ReaderStatus` é `sealed` e pode ganhar subtipos novos numa versão menor. Um `switch` que lista todos os subtipos deixa de compilar quando surge um novo: trate os subtipos de que precisa e termine com `case _`, como abaixo. O mesmo vale para `ReaderEvent`. Veja [Estabilidade da API](stability.md).

## Eventos de página

`controller.events` entrega um `PageChanged` a cada página nova, com a origem (`origin`): `gesture`, `program`, `accessibility`, `restore` ou `speech`. `PositionSettled` chega quando a posição de leitura assenta e é o evento para salvar a posição (veja [Posição de leitura](reading-position.md#salvar)). `ReaderInteraction` é um sinal de atividade de leitura: o `kind` é `tap`, `drag`, `scroll`, `accessibility`, `select`, `speech` ou `key`. O app pode usá-lo para saber que o leitor segue ativo.

<!-- snippet: reading.dart#page-events -->
```dart
final subscription = controller.events.listen((event) {
  switch (event) {
    case PageChanged(:final origin, :final page)
        when origin == PageChangeOrigin.gesture:
      onUserTurn(page);
    case _:
  }
});
```

### Teclas e botões

O pacote não escuta teclas. O app liga a tecla à ação e a relata antes, para a tecla contar como atividade. Teclado, tecla de volume, controle e pedal são `key`; um botão na tela do próprio app é `tap`.

<!-- snippet: reading.dart#key-turn -->
```dart
controller.reportInteraction(InteractionKind.key);
await controller.next();
```

A virada chega então como `PageChanged` com origem `program`.
