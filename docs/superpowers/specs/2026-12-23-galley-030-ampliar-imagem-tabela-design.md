# Ampliar imagem e tabela na 0.3.0

Data: 2026-12-23. Estado: **aprovado pelo usuário em 2026-12-23** (as oito decisões de base, o desenho e as
três pendências). Corrigida no mesmo dia depois da revisão. Plano:
`docs/superpowers/plans/2026-12-23-galley-030-ampliar-e-sp8.md`.

Base: `origin/main` em 5b8187b5 (0.2.5). Linhas citadas dessa revisão, relativas a `lib/src/features/`.
Números medidos em sondas descartáveis, em JIT e com a máquina carregada: valem como ordem de grandeza. Nada foi
testado em aparelho nem com leitor de tela real. **(minha)** marca escolha do autor da spec que o usuário ainda não
viu.

Spec irmã: `2026-12-23-galley-030-sp8-recorte-design.md`. A ordem dos PRs das duas está no fim desta.

## Intenção

No celular, a tabela larga e a imagem detalhada ficam pequenas. O Kindle e o Apple Books abrem a tabela numa vista
por cima do livro, com toque duplo. O Galley acha o alvo, avisa o app e entrega o conteúdo pronto; a tela, o zoom e
o fechar são do app.

## Objetivos

- Toque duplo em imagem e tabela emite um evento, se o app pedir.
- `GalleyTableView` mostra a tabela inteira na largura natural, com a formatação do livro.
- Quem não liga o recurso não sente nada: nem atraso, nem trabalho, nem memória.
- A tabela ampliada não perde texto (#127).

## Não objetivos

- Tela cheia, zoom, arraste e botão de fechar no pacote. O exemplo e o guia trazem uma versão pronta.
- Seleção, busca e destaques dentro da vista (decisão 4; vai para "Fora da 0.3.0").
- `inline-block` alto dentro da célula: sai da #127 (decisão 8) e vai em PR próprio, pela issue #133.
- Imagem ou tabela como alvo dentro do `GalleyNoteView` e da própria `GalleyTableView`.
- Toque longo como gesto de ampliar.

## Decisões do usuário (2026-12-23)

1. `GalleyTableView` pronto, sobre base comum com o `GalleyNoteView`; zoom, arraste e fechar são do app.
2. Só respondem as tabelas que ganham com a vista.
3. A borda de virar vence na hora sobre a imagem que a cobre.
4. Primeira versão da vista sem seleção, busca nem destaques.
8. A #127 entra antes da vista; o `inline-block` alto na célula é a issue #133.

Decididas depois, junto da aprovação do desenho:

- A borda de virar vence também sobre a tabela. Com `edgeTaps` no padrão, ela abre pelos 44% do centro da tela.
- `BookEndReached` entra nesta spec, em PR próprio. `LinkLongPressed` vai para spec própria, ainda na 0.3.0.

Já valiam: gesto por alvo, desligado por padrão; o link vence; o toque simples só espera em cima do alvo; a vista
abre já legível. A numeração é a da lista aprovada; as decisões 5 a 7 estão na spec irmã.

## Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Gesto | Subclasse de `DoubleTapGestureRecognizer` que recusa o ponteiro fora do alvo | `onDoubleTap` no `GestureDetector`: atrasa todo toque do livro. Contar toques à mão: o primeiro já virou a página |
| Achar a tabela | Item novo na página com a região dela | União das caixas de texto: perde vãos e recuos; tabela sem borda não deixa rastro |
| Tabela para o app | Widget pronto | Só os dados: o app refaz formatação, links e acessibilidade. Imagem da tabela: mesmo layout, entrega menos |
| Opção no leitor **(minha)** | `doubleTapTargets`, um conjunto por gesto | Mapa alvo → gesto: hoje só há um gesto; outro conjunto entra depois sem quebrar |

## API pública

```dart
/// Content that can answer a gesture of the reader.
///
/// Values may be added in a minor release: end a `switch` with `case _`.
enum ActivationTarget {
  /// An image that is large enough to be worth enlarging.
  image,

  /// A table that reads better at its natural width.
  table,
}

class GalleyReader extends StatefulWidget {
  const GalleyReader({
    // ... current parameters ...
    this.doubleTapTargets = const {},
    this.tableSemanticLabel,
  });

  /// Content that answers a double tap with [ImageActivated] or
  /// [TableActivated]. Empty by default.
  ///
  /// A single tap on such content waits for a possible second tap (about
  /// 300 ms) before it reaches [onTap]. Taps elsewhere never wait. If the
  /// page changes during the wait, the tap is dropped.
  final Set<ActivationTarget> doubleTapTargets;

  /// Name read by the screen reader for a table without a caption.
  final String? tableSemanticLabel;
}

/// An image of the book was activated (double tap or screen reader action).
///
/// Only emitted when `GalleyReader.doubleTapTargets` has
/// [ActivationTarget.image].
final class ImageActivated extends ReaderEvent {
  const ImageActivated({required this.image, required this.anchorRect});

  /// The activated image.
  final ReaderImage image;

  /// Rectangle of the visible part of the image, in the local coordinates of
  /// the `GalleyReader`.
  final Rect anchorRect;
}

/// A table of the book was activated (double tap or screen reader action).
///
/// Only emitted when `GalleyReader.doubleTapTargets` has
/// [ActivationTarget.table]. Show it with a `GalleyTableView`.
final class TableActivated extends ReaderEvent {
  const TableActivated({required this.table, required this.anchorRect});

  /// The activated table.
  final ReaderTable table;

  /// Rectangle of the visible part of the table, in the local coordinates of
  /// the `GalleyReader`. When pages are shown, only the part on the tapped
  /// page.
  final Rect anchorRect;
}

/// An image of the book.
///
/// Two values are equal when they are the same place of the same book.
@immutable
final class ReaderImage {
  const ReaderImage({
    required this.href,
    required this.position,
    required this.naturalSize,
    required this.load,
    this.alt,
  });

  /// Path of the image inside the EPUB.
  final String href;

  /// Where the image is in the book.
  final DocumentPosition position;

  /// Size stored in the image file, in pixels.
  final Size naturalSize;

  /// Alternative text; `null` when the book has none.
  final String? alt;

  /// Reads the original bytes of the image. Nothing is read before the call.
  ///
  /// Throws [BookClosedException] if the book is closed. The bytes are those
  /// of the file: they do not go through `GalleyImageDecoder`.
  final Future<Uint8List> Function() load;
}

/// A table of the book.
///
/// Two values are equal when they are the same table of the same book, even if
/// the font or the page size changed in between.
@immutable
final class ReaderTable {
  const ReaderTable({
    required this.position,
    required this.naturalWidth,
    required this.isSqueezed,
  });

  /// Start of the table in the book.
  final DocumentPosition position;

  /// Width at which no cell of the table wraps, in logical pixels, when the
  /// table was activated.
  final double naturalWidth;

  /// Whether words could break because the table did not fit the page when it
  /// was activated.
  final bool isSqueezed;
}

/// The content of [table] from the book open in [controller], at a readable
/// width.
///
/// It does not zoom, pan or close: put it in an `InteractiveViewer` with
/// `constrained: false`, inside your own route. The width comes from the table
/// and from the page of the reader, not from the space around this widget; a
/// finite maximum width limits it.
///
/// Only taps on links are handled here; any other gesture is left to the app.
class GalleyTableView extends StatefulWidget {
  const GalleyTableView({
    super.key,
    required this.controller,
    required this.table,
    this.placeholder,
  });

  final GalleyController controller;
  final ReaderTable table;

  /// Shown until the table is ready.
  final Widget? placeholder;
}
```

`NoteTapped`, `InternalLinkTapped` e `ExternalLinkTapped` ganham `final bool fromTable` (padrão `false`), como o
`fromNote` de hoje **(minha)**.

- Os nomes não citam o gesto: o leitor de tela também ativa, e outro gesto pode vir depois. Seguem o padrão dos
  eventos atuais (substantivo + particípio, `final class`, `==`, `hashCode`, `toString`).
- **Identidade.** Os objetos que o leitor emite levam por dentro o `EpubBook.contentFingerprint`, por um parâmetro
  `@internal` do construtor. É a impressão do conteúdo, então fechar e reabrir o livro mantém o objeto válido.
  - `ReaderTable`: `==` e `hashCode` por impressão e `position`. Largura e `isSqueezed` ficam fora, para a mesma tabela
    reativada depois de trocar a fonte não recarregar a vista.
  - `ReaderImage`: `==` e `hashCode` por impressão, `href` e `position`. Os demais campos, `load` inclusive, ficam fora.
  - Os eventos comparam o objeto e o `anchorRect`.
- `ReaderEvent` é `sealed`: evento novo só em versão menor, com linha no CHANGELOG. `ActivationTarget` entra na
  lista de enums que podem crescer em `stability.md`.
- `lib/galley.dart` e `tool/api_surface` mudam junto.

## O que é alvo

Um ponto só tem alvo se o app o pediu em `doubleTapTargets`. A ordem, da mais forte à mais fraca:

1. Seleção ativa: o toque limpa a seleção, na hora.
2. Link ou nota: segue o link, na hora, também dentro da célula. `tapLink` (`reader_session.dart:1236`) é separado
   em "achar" e "ativar".
3. Borda de virar, com `edgeTaps` ligado: vira na hora, sobre imagem e sobre tabela.
4. Imagem.
5. Tabela.
6. O resto do toque de hoje: destaque e `onTap`.

Também não há alvo durante a virada, durante o arraste e no toque que só parou a rolagem.

Os links do capítulo podem ainda não ter chegado do worker quando a página aparece. Nesse intervalo, o toque num
link dentro da tabela conta como toque na tabela e espera; hoje ele também não abre o link. Limite aceito.

**Imagem.** Não é alvo com `alt=""` explícito, nem com o maior lado desenhado abaixo de 48 px **(minha)**. `alt`
ausente não conta como decorativa. Imagem ilegível também não é alvo: não tem tamanho natural nem o que ampliar. O corte fica no pacote porque um filtro no app só agiria depois da espera.

**Tabela.** É alvo se passa nos quatro testes **(limiares meus)**:

- *É de dados:* duas linhas e duas colunas, no mínimo, e sem `role="presentation"` nem `role="none"`.
- *Não é sumário:* menos da metade das linhas tem link **(decisão do usuário, 2026-12-23)**. Sumários e listas de
  ilustrações já se leem na página, e o toque simples esperaria neles inteiros. Exatamente metade já exclui.
  - Linha com link: a que tem `<a href>` em qualquer célula e profundidade; vários contam uma vez, `<a>` sem `href`
    não conta. O link da legenda não é de linha nenhuma.
  - `rowspan`: o link conta só na linha em que a célula começa.
  - Cabeçalho e rodapé são linhas como as outras. Linha sem célula não entra na conta.
  - Tabela aninhada: o link dela conta para a linha de fora que a contém, e ela é julgada à parte pelas próprias linhas.
- *Foi medida:* não usa `table-layout: fixed`. Ali as células não são medidas, e medir custaria em todo livro, com o
  recurso desligado. No PG, 2 de 300 livros têm a declaração.
- *Ganha com a vista:* está espremida (`squeezed`, `table_layout.dart:574`), ou a largura natural é ao menos 1,5 vez
  a largura que a tabela recebeu.

**Largura natural:** a soma dos máximos das colunas, sem as larguras declaradas (`table_layout.dart:1495`), mais as
bordas e os espaços do livro, antes de qualquer redução para caber. O `_colMax` guardado só serve quando nenhuma célula
nem `<col>` declara largura: um `<td width="50">` com texto longo daria 50. É só conta sobre o que já foi medido.

Em tabela aninhada, vale a mais de fora que passa em todos. Assim, uma tabela de diagramação de uma célula só não
esconde a de dados que está dentro dela.

Medição no Project Gutenberg (1.341 tabelas, 167 livros, área de 340 px): 460 cabem sem quebrar, 755 quebram linhas
e 126, em 41 livros, estão espremidas. Entre as que não cabem, a razão mediana é 1,5: perto de metade delas vira
alvo. Essa conta usou o máximo com `width` declarado e não
tinha o filtro de duas linhas por duas colunas. O PR 3 a refaz com a regra final e mostra as excluídas; ela é
**refeita depois do PR 10**, porque os PRs 9b e 10 mudam as larguras.

## Comportamento

| Caso | Resultado |
|---|---|
| Recurso desligado | Igual a hoje: nenhum reconhecedor registrado e nenhuma espera. Ligar ou desligar com o livro aberto não muda a posição |
| Toque simples fora do alvo | `onTap` na hora |
| Toque simples no alvo | `onTap` depois de 300 ms |
| A página mostrada muda durante a espera | O toque é descartado: sem `onTap` e sem virada **(minha)** |
| Toque duplo no alvo | Um evento; nenhum `onTap`, nenhuma virada |
| Toque duplo fora do alvo | Dois `onTap`, como hoje |
| Um toque no alvo e outro fora, ou em dois alvos | Dois toques simples, nenhum perdido |
| Dois toques no mesmo alvo, a mais de 100 px (`kDoubleTapSlop`) | Dois toques simples, nenhum perdido |
| Imagem de página inteira | O centro abre; as bordas viram na hora |
| Destaque dentro da tabela | O toque simples nele espera 300 ms |
| Tabela partida entre páginas | O retângulo é o da parte na página tocada, também em página dupla; a vista mostra a tabela inteira |
| Alvo cortado na rolagem | O retângulo é a união das faixas visíveis do alvo, recortada na área do leitor |
| Os dois toques em faixas diferentes do mesmo alvo | É toque duplo: o alvo se compara pelo nó, não pelo item pintado |
| Página dupla e livro da direita para a esquerda | Sem regra especial |
| SVG que só embrulha uma imagem | `href` e bytes da imagem de dentro |

O toque duplo e a ação do leitor de tela emitem um `ReaderInteraction` antes do evento (`tap` e `accessibility`).

**Armadilha do reconhecedor.** Recusar o segundo toque com `rejectGesture` estoura uma asserção da arena do Flutter
e perde o primeiro. A recusa vai pelo `allowedButtonsFilter`: `isPointerAllowed` então zera o estado e devolve o
primeiro toque na hora.

O mesmo filtro recusa o segundo toque **longe demais**. Sem isso, `addAllowedPointer` ignora o ponteiro a mais de
`kDoubleTapSlop` sem soltar o primeiro, que se perde; numa tabela larga isso é fácil de acontecer. A subclasse guarda o
ponto do primeiro toque e compara antes de aceitar o segundo.

As duas recusas dependem de detalhes do Flutter: testes próprios têm de falhar se eles mudarem.

## Região da tabela

`_tableFragment` e `_tableFragmentOut` (`block_layout.dart:5937`, `:6218`) gravam na página um `PaintItem` novo, que
não pinta: nó, retângulo, largura natural e se está espremida. Ele acompanha os mesmos deslocamentos e recortes dos
outros itens. A legenda faz parte da região, porque a vista a mostra **(minha)**; a largura natural não a conta. Só a
tabela que é alvo grava região.

O tipo é `sealed`, mas **o compilador não aponta todos os pontos**: vários `switch` têm `default` e descartariam o item
em silêncio. Os pontos, em `layout/domain/` salvo indicação, e o que cada um tem de fazer:

| Ponto | O que faz com a região | Teste |
|---|---|---|
| `block_layout.dart:2654`, `_sliceEntry` | recorta na faixa, como a caixa de fundo | tabela aninhada em célula partida; float alto |
| `:7533`, `_CellSlicer._extent` | dá topo e pé; hoje o `default` a tira de todas as páginas | a mesma célula, em três páginas |
| `:2624`, `_blank` | não conta: hoje qualquer entrada torna o fragmento "não vazio" | tabela sem conteúdo: mesmas páginas de antes |
| `:1290` e `:2577`, extensão dos itens | ignora; a caixa e o texto já contam | mesma extensão com e sem região |
| `:2746`, `_rawItems` | ignora; não é ponto de corte | mesmos cortes com e sem região |
| `:5053`, `_flowTallLine` | leva junto da parte certa | tabela em `inline-block` partido no fluxo |
| `book_paginator.dart:2141`, faixas da rolagem | recorta por faixa; o `ImageItem` refeito ali mantém o nó | tabela e imagem que cruzam duas faixas |
| `conservation.dart` | ignora | fuzz de conservação |
| `reader/…/scroll/strip_skeleton.dart:181` | ignora | esqueleto igual |
| `reader/…/page_store.dart:656` | página só com região não pede paleta | contador de pedidos |

O construtor refaz a busca por `default` e `case _` sobre itens antes de fechar o PR 3: a lista é de 5b8187b5, e o PR 2
mexe nos mesmos pontos.

`ImageItem` ganha o nó da imagem, como parâmetro **obrigatório**, para o compilador apontar quem o recria.

**Custo:** um objeto por tabela-alvo por página. A largura natural reaproveita os máximos já calculados; só a tabela de
dados que declara largura em célula ou `<col>` paga mais uma passada de aritmética por célula, mesmo com o recurso
desligado. Página sem tabela não paga nada.

## `GalleyTableView`

**Base comum.** Sai do `GalleyNoteView` o que serve aos dois: trabalho em fatias no agendador do livro, troca de
tema sem piscar, fontes, imagens, links, semântica e a devolução do fragmento ao worker. O primeiro PR só extrai;
o `GalleyNoteView` não muda de comportamento nem de API.

**Fragmento.** Um pedido novo ao worker, no molde de `noteFragment` (`reader/data/chapter_pipeline.dart:460`), traz
a tabela com os estilos do capítulo. Passa pelo protocolo, pelo supervisor, pela fonte em processo e pelos testes de
contrato.

**Largura.** `L = max(tela, min(máximo, max(mínimo, 2,5 × tela)))` **(2,5 é meu)**.

- `mínimo` e `máximo` são as larguras do conteúdo da tabela, sem as declaradas (`_bounds(declared: false)`), mais as
  bordas e os espaços. Nenhuma palavra parte, e um parágrafo longo quebra em linhas em vez de pedir milhares de pixels
  (na sonda, 8.010).
- **Ajuste à fórmula (coordenador, 2026-12-24):** no `mínimo`, uma imagem conta no máximo `tela`. Sem isso, uma imagem
  de 1.800 px levava `L` a 1.864 e deixava o texto ao lado com uma palavra por linha. O `máximo` não muda, nem a tabela
  sem imagem. Quem quer ver a imagem grande amplia ou dá toque duplo nela.
- `tela` é sempre a largura da área da página do leitor. O `InteractiveViewer(constrained: false)` não informa largura
  nenhuma: impõe mínimo zero.
- **Ajuste à fórmula (PR 6b, 2026-12-24):** o piso é a área de texto da página, sem as margens; o teto continua em 2,5
  páginas. Com a folga que o app dá em volta, a tabela que cabe na página passava da tela por essa folga e andava de lado.
- Contêiner com largura máxima finita limita `L`.
- **Quem mede:** a vista, numa passada própria antes do layout, uma célula por unidade de trabalho no agendador. O
  `naturalWidth` do evento não serve: vale para o momento do toque e não traz o mínimo. A passada se repete quando
  mudam estilo, fonte ou área da página, e o layout reaproveita as medidas.
- **Depois de escolhida `L`:** as larguras em px do livro continuam ignoradas, porque prenderiam a tabela no tamanho que
  se quer superar; os `%` das colunas repartem `L`, pelas regras da spec irmã. O layout da tabela precisa, portanto, de
  um modo "ignora px, respeita `%`".
- **Da própria tabela** nada disso conta: `width`, `min-width` e `max-width` (px e `%`) e margens são ignorados, senão
  `width: 50%` a espremeria de novo. `table-layout: fixed` (só chega por um `ReaderTable` criado pelo app) vale como `auto`.
- A letra tem o tamanho escolhido no leitor: a vista abre legível.

**Fundo (coordenador, 2026-12-24).** A vista pinta atrás da tabela o fundo que ela tinha no livro: o da página com os dos
ancestrais por cima. Sem isso, a letra clara de um quadro escuro sumia. É só pintura: nenhuma decisão de layout o lê.

**Estados.** `placeholder` até ficar pronta, sem livro aberto ou com o controller descartado. Mudança de tema, estilo
ou fonte mantém o conteúdo antigo até o novo ficar pronto. **(Coordenador, 2026-12-24)** O `placeholder` recebe o tamanho
da área visível. Sem ele, um indicador na cor do tema aparece depois de 300 ms e some se a tabela não puder ser mostrada.
Enquanto o conteúdo novo não vem, ou se ele falhar, o antigo pode ser arrastado sem buraco; a próxima troca de letra,
página ou tema tenta de novo.

**Falha (PR 6b, 2026-12-24).** `errorBuilder` dá ao app o que mostrar quando a tabela não vem (falha, outro livro, sem
livro aberto); sem ele, o `placeholder` fica. Com o livro abrindo, ainda é espera.

**Leitor de tela (PR 6b, 2026-12-24).** O `InteractiveViewer` não anda pelo leitor de tela. Com
`MediaQuery.accessibleNavigationOf`, a receita troca-o por duas rolagens, uma em cada direção.

**Contêiner (coordenador, 2026-12-24).** Um `InteractiveViewer` com filho menor que ele salta para uma escala maior na
primeira pinça. A receita do dartdoc dá ao filho no mínimo o tamanho da área visível e centra a tabela; o exemplo e o guia
do PR 6b usam a mesma, com uma folga em volta para o texto não encostar na borda.

**Toques.** Links emitem os mesmos eventos, com `fromTable: true`; o Galley não navega. A vista usa um
reconhecedor que **só aceita o ponteiro sobre um link**; todo o resto fica para o app. Um `GestureDetector` comum, como
o da nota, ganharia sempre do `onTap` do app em volta. Se o app põe `onDoubleTap` em volta, como no exemplo, o link
dentro da vista espera os 300 ms dele; o guia avisa.

**Exemplo.** O app de exemplo ganha a tela cheia de imagem e a de tabela, com `InteractiveViewer`, botão de fechar e
toque duplo para ampliar. O guia `reading.md` (en e pt-BR) ganha a seção "Enlarging images and tables", com trechos
testados.

## Erros

- `load()`: os mesmos erros de `EpubBook.resource`; `BookClosedException` antes ou durante a leitura. Bytes já
  entregues continuam válidos. A leitura não entra na fila dos capítulos.
- Formato que o Flutter não lê: os bytes vêm assim mesmo; o app decide.
- Falha ao preparar a tabela: fica o `placeholder` e sai um diagnóstico, como na nota. O widget não lança.
- Tabela de outro livro, ou de um livro já trocado: `placeholder`. A vista compara a impressão do livro.
- `ReaderTable` criado pelo app, sem impressão: vale se o `href` existe no livro e o nó é uma tabela; senão,
  `placeholder`.

## Leitor de tela

Só com o alvo ligado:

- O nó da imagem com `alt` ganha a ação de ativar. Imagem sem `alt` continua sem nó.
- A tabela que é alvo ganha um nó com a ação. O rótulo é a legenda; sem ela, `tableSemanticLabel`; sem os dois, o
  começo do texto da tabela **(minha)**. Nunca fica mudo.
- A ação dispara na hora, sem os 300 ms.
- O texto da tabela continua sendo lido na página.
- Dentro da vista: um nó com o texto, no idioma do livro, e um filho por link, como na nota.

Antes de publicar, conferir a ordem de foco no TalkBack e no VoiceOver, em aparelho.

## #127, pré-requisito

Célula mais alta que a página perde linhas quando tem float ou tabela dentro (109/88 e 98/58 de 120 palavras, em
páginas de 200/600 px). A vista usa o mesmo motor e perderia o mesmo texto.

- **Causa:** `_rawItems` (`block_layout.dart:2746`) conta o embutido como um item só, e `_sliceEntry` (`:2654`) o
  leva inteiro.
- **Conserto:** embutido mais alto que a página é aberto em itens e recortado na faixa. A célula de dentro informa
  topo e pé.
- Um protótipo de cerca de 20 linhas zerou a perda nos dois casos e nas duas alturas.
- **Falta para valer:** pilha no lugar da recursão, recorte sem custo conteúdo × páginas, moldura e fundo da tabela
  de dentro nas continuações, e layout inteiro igual ao fatiado em qualquer fatia. A issue diz que hoje diferem; a
  causa não foi investigada.
- **Aceite:** o da issue, mais o fuzz de conservação.

## `BookEndReached` e `LinkLongPressed`

Os dois estão na mesma seção de `docs/PENDENCIAS.md`. Decisão do usuário:

- **`BookEndReached`: entra nesta spec, em PR próprio.** Só informa, não toma gesto e é pequeno: o
  `ReaderState.isLastPage` já existe.

  ```dart
  /// The reader reached the end of the book. Emitted once per opened book.
  final class BookEndReached extends ReaderEvent {
    const BookEndReached({required this.origin});

    /// The last page change before the end was reached.
    final PageChangeOrigin origin;
  }
  ```

  - **Gatilho:** `isLastPage` verdadeiro com a vista em repouso, nos dois modos, depois do `PositionSettled` do mesmo
    movimento, e não o `PageChanged`. Repouso é sem arraste, virada nem rolagem e, na rolagem, depois da pausa do
    `PositionSettled`. Passar pelo fim e voltar sem parar não emite. O fim pode só ser conhecido depois da virada,
    quando os capítulos seguintes entram no índice; uma mudança de fonte também pode levar à última página sem
    `PageChanged`. Nos dois casos sai quando a vista, parada, volta a informar.
  - **`origin`:** a do último movimento, incluída a fala na mesma página e a rolagem de poucos px. É um registro
    próprio: o `PositionSettled` não muda. Reabrir o livro já no fim dá `restore`, e o app ignora se quiser.
  - Virada começada e desfeita não conta. Livro sem conteúdo não emite. Sem leitor na tela não sai.
  - O fim é o do último item do spine, os `linear="no"` incluídos. Nunca sai por estimativa.
  - **Repouso na rolagem:** a vista informa que está parada também depois de repaginar, sem movimento do usuário.
  - **Rolagem:** além do `isLastPage`, o fim do conteúdo tem de estar visível, não só o começo da última faixa.
  - Uma vez por livro aberto; voltar e chegar de novo ao fim não repete.
- **`LinkLongPressed`: fica na 0.3.0, em spec própria.** Toma o toque longo, que hoje inicia seleção, e a prévia
  pede o fragmento de um destino qualquer, não só de nota ou tabela. A base comum criada aqui serve a ela.
- **`ChapterChanged`:** não entra; o guia mostra a receita com `PageChanged` e `position`.

## Testes

- **Gesto,** em páginas e rolagem: cada linha da tabela de comportamento, com tempo; asserção da arena; borda com
  `edgeTaps` ligado e desligado; página dupla da direita para a esquerda; toque durante virada e arremesso; página que
  muda nos 300 ms; dois toques a 99 e a 101 px; dois toques em faixas diferentes da rolagem.
- **Desligado:** nenhum reconhecedor de toque duplo registrado; ligar e desligar no meio do capítulo mantém a posição; os testes de toque atuais passam sem mudança.
- **Região:** um teste por linha da tabela de pontos; tabela sem borda, com margem, em float, aninhada, partida, com
  legenda; nos dois modos. Páginas idênticas às de antes no corpus.
- **`anchorRect`:** página dupla, tabela partida, alvo cortado na rolagem.
- **Critério:** tabela 1×N, N×1, `role`, `fixed`, espremida, `<td width>` estreito com texto longo, razão logo abaixo e
  logo acima de 1,5.
- **Identidade:** `==` depois de trocar a fonte e de reabrir o livro; dois livros com o mesmo `href` e nó.
- **Imagem:** em linha, em bloco, em célula, com moldura, SVG embrulho, `alt` vazio e ausente, 47 e 48 px.
- **`load()`:** livro fechado antes e durante; nenhuma leitura sem a chamada.
- **Vista:** largura nos quatro ramos da fórmula, e de novo depois de trocar a fonte; célula de um parágrafo longo;
  `width` em px ignorado e `%` de coluna respeitado; `width`, `max-width`, margens e `fixed` da própria tabela ignorados; troca de tema; troca de tabela devolve o fragmento; links com `fromTable`;
  toque fora de link chega ao `onTap` do app, com `InteractiveViewer`; nenhuma palavra perdida em relação ao capítulo.
- **`BookEndReached`:** fim conhecido só depois da virada; repaginação que leva ao fim; virada desfeita; reabertura;
  uma vez só.
- **Nota:** os testes atuais do `GalleyNoteView` passam sem edição depois da extração.
- **Semântica:** rótulo nos três casos, ação, nada novo com o recurso desligado.
- `public_usage_test`, trechos do guia e teste do exemplo.

## Medição

- `bench-pr`: no máximo +0,5% de instruções por caso. Capítulo sem tabela: nenhuma diferença além do ruído.
- **Caso novo de bench, dominado por tabelas**, criado no PR 3 e medido antes e depois dele, com o recurso desligado e
  o mesmo limite de +0,5%. O custo da largura natural não foi medido até aqui.
- Memória da página em capítulo com muitas tabelas, antes e depois.
- Memória com a vista aberta. No molde da nota, o fragmento leva ao isolate principal o documento e os estilos do
  capítulo inteiro. Se pesar, o fragmento passa a levar só a subárvore da tabela.
- Tempo até a vista, em AOT, com 180×10, 600×3, 1.800×1 e 20×7. Em JIT, no celular de 340 px, a maior levou 965 ms,
  e 451 ms na largura máxima; a pior unidade ficou entre 4 e 77 ms.
- **Portão:** se em AOT alguma unidade passar de um quadro (16 ms) ou a tabela de 1.800 linhas pesar demais em
  memória, a vista passa a montar só as faixas visíveis antes do merge.

## Divisão em PRs

Ordem das duas specs juntas. "Irmã" indica o PR descrito na outra.

| PR | Conteúdo | Depende de |
|---|---|---|
| 1 | Irmã: conteúdo fora da tela | — |
| 2 | #127 | — |
| 3 | Região da tabela e nó da imagem na página, sem API | 2, 8 |
| 4 | Gesto, `doubleTapTargets` e `ImageActivated` | 3, 5, 7; #39 integrada |
| 5 | Base comum extraída do `GalleyNoteView`, sem mudança de comportamento | 3; #39 integrada |
| 6a | Fragmento, largura, `GalleyTableView` sem publicar, medição em AOT com o portão | 2, 5, 10, #133; #40 integrada |
| 6b | `TableActivated`, `fromTable`, exemplo e guia | 4, 6a |
| 7 | `BookEndReached` | #39 integrada |
| 8 | Irmã: contadores | — |
| 9a | Irmã: atributos de alinhamento e letra | — |
| 9b | Irmã: atributos de borda e tamanho | 3, 9a |
| 10 | Irmã: `%` em célula e coluna; recontagem dos alvos | 3, 9b |
| #133 | `inline-block` alto dentro da célula | 3, 9b |

- A #39 mexe em `galley_controller.dart` e `reader_session.dart`; a #40, no supervisor e na fonte de capítulos.
- Os números não são a ordem: o 5 e o 7 vêm antes do 4, e o 6 por último. As ondas estão no plano.
- `ActivationTarget.table` só entra no PR 6b: o PR 4 não publica valor que nada faz.
- Os PRs 1, 2, 8 e 9a podem andar em paralelo; 2, 3, 9b, #133 e 6a tocam `block_layout.dart` e vão em sequência.
- Cada PR: teste que falha antes, regressão nos vizinhos, guias en e pt-BR, CHANGELOG, `tool/api_surface`, format,
  analyze e instruções.

## A critério do construtor

- Nomes internos, do item de página e da base comum, e o formato do pedido ao worker.
- Como o reconhecedor recebe o alvo, desde que o ponto seja avaliado uma vez por toque.
- Como a base comum se divide em arquivos, dentro das regras de `layering_test.dart`.
- O visual das telas do exemplo.
- O limite exato do rótulo tirado do texto da tabela.
- Como o modo "ignora px, respeita `%`" chega ao layout da tabela.
