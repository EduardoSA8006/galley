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

### Barras do sistema e área segura

O `GalleyReader` pinta de borda a borda. Um app que desenha por baixo das barras do sistema (edge-to-edge, o padrão no Android 15+) tem duas opções:

- Envolver o leitor num `SafeArea`. Vale em todos os modos: o texto fica fora das barras, e atrás delas aparece o fundo do app.
- Deixar o leitor de borda a borda. No `ReadingMode.scroll`, o leitor lê `MediaQuery.paddingOf(context)`: o texto rola por baixo das barras, mas um salto (`goTo`, uma entrada do sumário, um resultado de busca, a fala) pousa a linha logo abaixo da barra de cima (ou mais embaixo, com o [`alignment`](#virar-a-página)), `position` e `resumePosition` são a primeira linha abaixo dela, e o texto sob a barra de cima ou a de baixo não conta como na tela. A margem de cima do primeiro capítulo continua medida da borda. Os modos paginados ignoram o padding: a primeira linha fica em `margins.top`, sob uma barra de status alta, então use margens que caibam as barras.

Os recuos laterais (um recorte em paisagem) não entram em nenhum modo. Deixe as barras do app que aparecem e somem fora do padding do `MediaQuery` do leitor: a posição de leitura seria refinada a cada vez que elas alternam.

### Esqueleto durante a rolagem rápida

No `ReadingMode.scroll`, a faixa cujo texto ainda não foi pintado (um arremesso rápido, um salto para longe) mostra barras claras onde as linhas dela vão ficar, na cor do texto do tema, e barras genéricas sobre o texto ainda não posto (um capítulo, ou o resto de um), em vez do fundo da página. O texto as substitui assim que fica pronto, sem transição. `GalleyReader(showTextPlaceholders: false)` desliga o esqueleto: a faixa mostra só o fundo até o texto chegar. Trocar o valor só repinta; os modos paginados o ignoram.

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

`next` e `previous` avançam ou voltam uma tela (duas páginas em `spread`); no começo ou no fim do livro, não fazem nada. `goToSpine` limita o índice ao spine, e `goToTocEntry` recebe uma entrada de `book.navigation.toc`. A lista traz todas as entradas do sumário do livro, inclusive as que o documento de navegação marca com o atributo `hidden` do HTML (a EPUB 3.3 pede isso no sumário do próprio leitor); `NavPoint.hidden` diz quais são, se o app quiser a lista curta que o livro mostra no conteúdo. A página atual fica na tela até a pedida ficar pronta; se chegarem vários pedidos nesse meio-tempo, vale o último. Enquanto o `goToTocEntry` procura o fragmento de uma entrada, um gesto que move a leitura (virada, arraste ou rolagem, pelo toque ou pela acessibilidade) também vence: o salto é largado.

No `ReadingMode.scroll`, um pedido do app para o arremesso em curso: `next`, `previous`, `goTo`, `goToSpine`, `goToTocEntry` e `showSearchHit`. O dedo que arrasta o texto vence o salto. O `showSpoken` não para a rolagem.

No `ReadingMode.scroll`, `goTo` e `showSearchHit` aceitam um `alignment`: onde a linha pousa na área entre as barras do sistema, de 0 (o topo, o padrão) a 1 (a base). Fique com 0 nos lugares onde a leitura começa, como um marcador ou um capítulo; use perto de 1/3 num destaque, numa nota ou num resultado de busca, para o leitor ver o que vem antes:

<!-- snippet: reading.dart#alignment -->
```dart
// A third of the way down the screen, with the text before it in view.
await controller.goTo(highlight, alignment: 1 / 3);
```

Os modos paginados mostram a página da posição e ignoram o `alignment`. A linha pousa mais no alto perto do começo de um capítulo, porque o salto não mostra nada do capítulo anterior, e mais embaixo perto do fim do livro, onde a rolagem para. Ela mantém a altura quando a fonte, as margens ou o tamanho da tela mudam, até o leitor se mexer.

## Número da página e progresso

O `GalleyController` é um `ValueListenable<ReaderState>`. O estado traz a página na tela (`page`, a partir de 1), `estimatedTotalPages`, `progress` (de 0 a 1), `chapter`, `pagesLeftInChapter`, `isFirstPage` e `isLastPage`. O `progress` é o do começo da página e, antes de chegar a estimativa do livro inteiro, só conta o que já foi paginado (veja [Salvar](reading-position.md#salvar)). Sobre o `pagesLeftInChapter`, veja [Páginas que faltam no capítulo](#páginas-que-faltam-no-capítulo). O total é uma estimativa até o livro inteiro ser paginado (`layoutComplete`); `pageIsEstimate` diz se ainda é:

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

Para o capítulo e o progresso de uma posição fora da tela (um marcador, um destaque), veja [Capítulo e progresso de uma posição qualquer](reading-position.md#capítulo-e-progresso-de-uma-posição-qualquer).

Quando uma página ou uma repaginação passa de uns 300 ms, `isRepaginating` vira `true`: é a hora de mostrar um indicador de progresso.

### O capítulo atual

O `value.chapter` é o capítulo na tela: o arquivo dele (`spineIndex`, `item`) e a entrada no sumário (`tocEntry`). Para marcar a entrada atual numa lista de `book.navigation.toc`, compare com `identical`:

<!-- snippet: reading.dart#toc-current -->
```dart
return ValueListenableBuilder<ReaderState>(
  valueListenable: controller,
  builder: (context, state, _) {
    final current = identical(entry, state.chapter?.tocEntry);
    return Semantics(
      selected: current,
      child: Text(
        entry.label,
        style: current ? const TextStyle(fontWeight: FontWeight.bold) : null,
      ),
    );
  },
);
```

- Nos modos paginados, é a primeira entrada que começa na página (em qualquer das duas, no `spread`); se nenhuma começa ali, a última que passou. No modo `scroll`, é a última que chegou ao topo da tela.
- Depois do `goToTocEntry`, é a entrada pedida, até o leitor se mexer. Uma entrada de `book.navigation.pageList` ou `landmarks` navega do mesmo jeito, mas não vira o capítulo.
- Um arquivo sem entrada fica com a anterior. O `tocEntry` é `null` antes da primeira entrada do livro e num livro sem sumário. Ele também pode ser `null` enquanto o livro abre, antes de a primeira página aparecer.
- Vários capítulos podem estar num arquivo só; por isso, o `tocEntry` muda sem o `spineIndex` mudar. Para saber se o arquivo mudou, compare o `spineIndex`.

### Páginas que faltam no capítulo

O `value.pagesLeftInChapter` é o número de páginas depois da que está na tela e antes da página em que começa a próxima entrada do sumário, de qualquer nível: uma seção dentro do capítulo também conta. Com 0, uma entrada começa na próxima página, ou o livro acaba.

- Ele pode passar do fim de um arquivo, se o seguinte não tem entrada. A última entrada conta até o fim do livro.
- Nunca é uma estimativa: fica `null` enquanto alguma dessas páginas não é conhecida; nesse caso, não mostre nada. Na última entrada, isso dura até o resto do livro ser paginado.
- Depois de trocar a fonte ou as margens, fica o número de antes até a página nova aparecer. Na rolagem, ele vira `null` se o leitor rola até outro capítulo nessa espera.
- Em `spread`, conta páginas, não telas.
- Na rolagem, conta telas a partir da última visível; a precisão é de uma tela. É 0 quando a próxima entrada já está na tela. Em células de tabela lado a lado, a próxima é a seguinte no texto, como no `tocEntry`, mesmo que outra mais adiante apareça antes.
- Num livro sem sumário, conta até o fim do arquivo.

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

## Ampliar imagens e tabelas

No celular, um mapa ou um diagrama costuma ficar pequeno demais na página. O leitor pode avisar do toque duplo na imagem, e o app a mostra numa tela própria, com zoom e botão de fechar:

<!-- snippet: reading.dart#image-activated -->
```dart
Widget readerWithImages(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image},
  );
}

StreamSubscription<ReaderEvent> openImages(
  GalleyController controller,
  void Function(Future<Uint8List> bytes, String? label) showImage,
) {
  return controller.events.listen((event) {
    switch (event) {
      case ImageActivated(:final image):
        showImage(image.load(), image.alt);
      case _:
    }
  });
}
```

- `doubleTapTargets` é vazio por padrão, e aí nada muda nos toques. Ponha nele `ActivationTarget.image`, `ActivationTarget.table` ou os dois.
- `ImageActivated` traz a `image` (o `href` no livro, o texto `alt`, o `naturalSize` e a `position`) e o `anchorRect`, a parte da imagem na tela, nas coordenadas do leitor, para animar a partir dela.
- Com um alvo ligado, o toque simples numa imagem espera um possível segundo toque, cerca de 300 ms, antes de chegar ao `onTap`. Se a página muda nesse meio-tempo, o toque é descartado. Os toques no resto da página nunca esperam.
- As faixas de `edgeTaps` vencem: o toque ali vira a página na hora, mesmo sobre uma imagem. Uma imagem dentro de um link continua sendo link. Imagens com menos de 48 px no lado maior e as marcadas como enfeite (`alt=""`) não são alvo.
- O leitor de tela consegue ativar uma imagem que tem texto `alt`, com o mesmo evento.
- `load()` lê os bytes originais quando é chamado, e o Galley não guarda cópia. Eles não passam pelo `GalleyImageDecoder` nem por limite de tamanho: decodifique uma imagem grande no tamanho de que precisa (`ResizeImage`). Com o livro fechado, lança `BookClosedException`.

### Tabelas

Uma tabela larga demais para a página fica esmagada, com as palavras partidas. O toque duplo pode abri-la na largura natural, com a formatação do livro:

<!-- snippet: reading.dart#table-activated -->
```dart
Widget readerWithTables(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image, ActivationTarget.table},
    tableSemanticLabel: 'Table',
  );
}

StreamSubscription<ReaderEvent> openTables(
  GalleyController controller, {
  required void Function(ReaderTable table) showTable,
  required VoidCallback closeTable,
}) {
  return controller.events.listen((event) {
    switch (event) {
      case TableActivated(:final table):
        showTable(table);
      case InternalLinkTapped(:final target, :final fromTable):
        if (fromTable) closeTable();
        unawaited(controller.goTo(target));
      case _:
    }
  });
}
```

O `GalleyTableView` desenha a tabela. Ele não tem zoom, não anda e não fecha: ponha-o numa rota sua, com um botão de fechar.

<!-- snippet: reading.dart#table-view -->
```dart
Widget enlargedTable(GalleyController controller, ReaderTable table) {
  return LayoutBuilder(
    builder: (context, viewport) {
      final content = ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: viewport.maxWidth,
          minHeight: viewport.maxHeight,
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GalleyTableView(
              controller: controller,
              table: table,
              errorBuilder: (_) => const Text('This table cannot be shown.'),
            ),
          ),
        ),
      );
      if (MediaQuery.accessibleNavigationOf(context)) {
        return SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          ),
        );
      }
      return InteractiveViewer(constrained: false, maxScale: 8, child: content);
    },
  );
}
```

- Só é alvo a tabela que ganha com isso: a que ficou esmagada na página e a que teria menos quebras de linha com mais largura. A que já cabe não é alvo, nem a que tem link em metade das linhas ou mais, como um sumário.
- `TableActivated` traz a `table` e o `anchorRect`, como na imagem. O que foi dito acima sobre os toques vale também para as tabelas. Uma imagem dentro da tabela é um alvo à parte, e um link dentro da tabela continua sendo link.
- Os links funcionam na vista e emitem os mesmos eventos da página, com `fromTable: true`. Num link para outro ponto do livro, o que inclui o número que abre uma nota e volta ao texto (`InternalLinkTapped`), feche a sua tela antes do `goTo`. Se o app tratar `onDoubleTap` em volta da vista, para dar zoom, por exemplo, o toque num link espera cerca de 300 ms, como o Flutter faz com qualquer toque.
- Seleção de texto, destaques e resultados de busca não aparecem na vista.
- O `placeholder` aparece enquanto a tabela é preparada, e o `errorBuilder`, quando ela não pode ser mostrada. Sem `errorBuilder`, o placeholder fica.
- Mantenha a folga em volta, para o texto não encostar na borda da tela, e o tamanho mínimo: um `InteractiveViewer` com um filho menor que ele salta de escala na primeira pinça. A folga dos lados não deve passar da margem lateral do leitor: com margem 8 e folga 16, uma tabela pequena, que cabe na página, anda de lado.
- O leitor de tela consegue ativar a tabela. O nome dela é a legenda; sem legenda, o `tableSemanticLabel`; sem os dois, o começo do texto. O leitor de tela não move um `InteractiveViewer`, por isso o trecho usa duas rolagens quando `accessibleNavigationOf` é verdadeiro; por elas ele chega a todos os links.

Uma tabela muito grande demora um pouco a aparecer: veja [Desempenho](performance.md#tabelas-ampliadas).

O app de exemplo tem visualizadores completos, com zoom por toque duplo, em `image_viewer_page.dart` e `table_viewer_page.dart`.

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

### Capítulos que não abrem

Um capítulo que não pode ser carregado não derruba o livro: o leitor segue `ReaderReady` e mostra um aviso no lugar do capítulo, com um ícone, o título do capítulo pelo sumário (quando houver) e uma mensagem curta, nas cores do tema. A mensagem sai em português quando o idioma do `Localizations` do app é `pt`, e em inglês nos outros casos. Nos modos paginados, o aviso ocupa uma página; em `ReadingMode.scroll`, ocupa uma tela. Uma posição salva dentro do capítulo abre no aviso, e o `resumePosition` a mantém enquanto o aviso está na tela.

Um capítulo que deixa de carregar depois de já paginado mantém a numeração: o aviso sai em cada página (ou faixa) dele que não pode ser carregada de novo.

O app fica sabendo pelo diagnóstico `layout.chapterUnavailable` (veja [Diagnósticos e erros](diagnostics-and-errors.md#capítulos-mostrados-como-aviso)).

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

### O fim do livro

`BookEndReached` chega uma vez por livro aberto, quando o leitor para na última página ou, na rolagem, com o fim do texto na tela, depois do `PositionSettled` desse movimento; passar pelo fim e sair sem parar não conta. Na rolagem, o `isLastPage` pode ser `true` com texto ainda por rolar: use este evento para marcar o livro como concluído. O fim é o do último item do spine, os `linear="no"` incluídos. Ele espera o fim ser conhecido: enquanto os últimos capítulos ainda estão sendo paginados, nada sai. Uma virada desfeita não conta. Um livro que abre já mostrando o fim (um curto, ou uma posição salva ali) emite o evento com a origem da abertura (`restore` ou `program`), que o app pode ignorar. Para reagir à mudança de arquivo, compare o `position.spineIndex` de cada `PageChanged`; para a de capítulo, que pode acontecer dentro de um arquivo, ouça o `value.chapter` ([O capítulo atual](#o-capítulo-atual)).

<!-- snippet: reading.dart#book-end -->
```dart
var chapter = -1;
final subscription = controller.events.listen((event) {
  switch (event) {
    case PageChanged(:final position) when position.spineIndex != chapter:
      chapter = position.spineIndex;
      onChapter(chapter);
    case BookEndReached(:final origin)
        when origin != PageChangeOrigin.restore:
      onBookEnd();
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

## Tempo de leitura ativa

Para somar quanto tempo o leitor passa lendo, conte os eventos de `controller.events` que indicam que ele está ali. São todos os `ReaderInteraction`, seja qual for o `kind` (fala e teclas inclusas; veja [Eventos de página](#eventos-de-página) e [Teclas e botões](#teclas-e-botões)), e o `PageChanged` com origem `gesture`, `accessibility` ou `speech`. O `PageChanged` com origem `restore` ou `program` (abertura do livro, restauração de posição, `goTo`) não conta. O `PositionSettled` serve para salvar a posição, não para medir atividade: ele também sai nos saltos que o próprio app faz.

A classe abaixo guarda o tempo de um livro. Crie uma instância por livro aberto e chame `dispose()` nela antes de abrir outro. O tempo de ociosidade é só um exemplo: o app decide o que conta como leitura e por quanto tempo. Sem atividade por `idleAfter`, o trecho fecha, e a janela de ociosidade entra no total. A duração vem de um `Stopwatch`, nunca da hora de parede, então mudar o relógio do aparelho não altera o total.

<!-- snippet: reading_time.dart#reading-time -->
```dart
/// Measures active reading time for one book. The numbers are examples; the
/// app decides what counts as reading. Create one instance per open book and
/// call [dispose] before opening another.
final class ActiveReadingTime {
  ActiveReadingTime(
    this.controller, {
    this.idleAfter = const Duration(minutes: 2),
    this.onPause,
    Duration Function()? monotonic,
  }) : _now = monotonic ?? _stopwatchClock() {
    _subscription = controller.events.listen(_onEvent, onDone: _stop);
  }

  final GalleyController controller;

  /// Without activity for this long the span closes, window included.
  final Duration idleAfter;

  /// Called when the app goes to the background after a span was open, with
  /// the total so far and the position to resume from. It is not called when
  /// no span was open (an idle close already ended it), so it cannot be the
  /// only place the total is saved: also persist [total] wherever the app
  /// saves the position unconditionally (see the reading position guide), and
  /// read it before [dispose].
  final void Function(Duration total, DocumentPosition position)? onPause;

  final Duration Function() _now;
  late final StreamSubscription<ReaderEvent> _subscription;
  Duration _closed = Duration.zero;
  Duration? _runningSince;
  Timer? _idle;

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Closed spans plus the one in progress.
  Duration get total {
    final since = _runningSince;
    return since == null ? _closed : _closed + (_now() - since);
  }

  bool get isRunning => _runningSince != null;

  void _onEvent(ReaderEvent event) {
    final active = switch (event) {
      ReaderInteraction() => true,
      PageChanged(:final origin) =>
        origin != PageChangeOrigin.restore &&
            origin != PageChangeOrigin.program,
      _ => false,
    };
    if (!active) return;
    _runningSince ??= _now();
    _idle?.cancel();
    _idle = Timer(idleAfter, _stop);
  }

  void _stop() {
    _idle?.cancel();
    _idle = null;
    final since = _runningSince;
    if (since == null) return;
    _closed += _now() - since;
    _runningSince = null;
  }

  /// Forward the state from your `AppLifecycleListener(onStateChange: ...)`.
  void onLifecycleChanged(AppLifecycleState state) {
    // `inactive` is transient (a dialog, a call, a mid-gesture app switch):
    // the reader may still be looking at the page, so it keeps counting.
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive) {
      return;
    }
    if (!isRunning) return;
    _stop();
    final position = controller.value.resumePosition;
    if (controller.value.status is ReaderReady && position != null) {
      onPause?.call(_closed, position);
    }
  }

  void dispose() {
    _subscription.cancel();
    _stop();
  }
}
```

O pacote não observa o ciclo de vida do app. Repasse-o do `AppLifecycleListener` que o app já tem, e guarde e descarte esse listener:

<!-- snippet: reading_time.dart#reading-time-use -->
```dart
final time = ActiveReadingTime(controller, onPause: saveTotal);
final lifecycle = AppLifecycleListener(
  onStateChange: time.onLifecycleChanged,
);
// When the book changes: lifecycle.dispose(); time.dispose();
```

Em `paused`, `hidden` ou `detached` o trecho aberto fecha e o `onPause` recebe o total e o `resumePosition`. Ele só é chamado se havia trecho aberto, então é uma conveniência para esse caso, não o lugar que grava algo sozinho: o tempo acumulado antes de um fechamento por ociosidade, ou antes do `dispose()` na troca de livro, nunca chega a ele. Grave `time.total` onde o app já salva a posição sempre (em `PositionSettled` e ao pausar, como em [Posição de leitura](reading-position.md#salvar)) e leia `total` antes de chamar `dispose()`. `inactive` e `resumed` são ignorados; só nova atividade abre um trecho de novo.

O pacote não tem relógio de leitura de propósito: quanto tempo é ocioso, o que conta como leitura e onde o tempo fica guardado são decisões do app.
