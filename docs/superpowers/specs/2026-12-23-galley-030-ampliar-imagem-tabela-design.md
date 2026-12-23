# Ampliar imagem e tabela na 0.3.0

Data: 2026-12-23. Estado: **as oito decisões de base foram aprovadas pelo usuário em 2026-12-23**; o desenho
completo, aqui, ainda espera a aprovação dele. Nenhum código antes disso.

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
- `inline-block` alto dentro da célula (decisão 8; issue própria).
- Toque longo como gesto de ampliar.

## Decisões do usuário (2026-12-23)

1. `GalleyTableView` pronto, sobre base comum com o `GalleyNoteView`; zoom, arraste e fechar são do app.
2. Só respondem as tabelas que ganham com a vista.
3. A borda de virar vence na hora sobre a imagem que a cobre.
4. Primeira versão da vista sem seleção, busca nem destaques.
8. A #127 entra antes da vista; o `inline-block` alto na célula é issue própria.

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
  /// 300 ms) before it reaches [onTap]. Taps elsewhere never wait.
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

  /// Rectangle of the image on the page, in the local coordinates of the
  /// `GalleyReader`.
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
  /// the `GalleyReader`.
  final Rect anchorRect;
}

/// An image of the book.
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
@immutable
final class ReaderTable {
  const ReaderTable({
    required this.position,
    required this.naturalWidth,
    required this.isSqueezed,
  });

  /// Start of the table in the book.
  final DocumentPosition position;

  /// Width at which no cell of the table wraps, in logical pixels.
  final double naturalWidth;

  /// Whether a word is broken because the table does not fit the page.
  final bool isSqueezed;
}

/// The content of [table] from the book open in [controller], at a readable
/// width.
///
/// It does not zoom, pan or close: put it in an `InteractiveViewer` with
/// `constrained: false`, inside your own route.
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
- `==` de `ReaderImage` ignora `load`.
- `ReaderEvent` é `sealed`: evento novo só em versão menor, com linha no CHANGELOG. `ActivationTarget` entra na
  lista de enums que podem crescer em `stability.md`.
- `lib/galley.dart` e `tool/api_surface` mudam junto.

## O que é alvo

Um ponto só tem alvo se o app o pediu em `doubleTapTargets`. A ordem, da mais forte à mais fraca:

1. Seleção ativa: o toque limpa a seleção, na hora.
2. Link ou nota: segue o link, na hora, também dentro da célula. `tapLink` (`reader_session.dart:1236`) é separado
   em "achar" e "ativar".
3. Borda de virar, com `edgeTaps` ligado: vira na hora. Vale também para a tabela, que quase sempre ocupa a
   largura toda **(minha: a decisão 3 falava só de imagem)**.
4. Imagem.
5. Tabela.
6. O resto do toque de hoje: destaque e `onTap`.

Também não há alvo durante a virada, durante o arraste e no toque que só parou a rolagem.

**Imagem.** Não é alvo com `alt=""` explícito, nem com o maior lado desenhado abaixo de 48 px **(minha)**. `alt`
ausente não conta como decorativa. O corte fica no pacote porque um filtro no app só agiria depois da espera.

**Tabela.** É alvo se passa nos dois testes **(limiares meus)**:

- *É de dados:* duas linhas e duas colunas, no mínimo, e sem `role="presentation"` nem `role="none"`.
- *Ganha com a vista:* está espremida (`squeezed`, `table_layout.dart:574`), ou a largura sem quebra é ao menos
  1,5 vez a largura dada.

Em tabela aninhada, vale a mais de fora que passa nos dois. Assim, uma tabela de diagramação de uma célula só não
esconde a de dados que está dentro dela.

Medição no Project Gutenberg (1.341 tabelas, 167 livros, área de 340 px): 460 cabem sem quebrar, 755 quebram linhas
e 126, em 41 livros, estão espremidas. Entre as que não cabem, a razão mediana é 1,5: perto de metade delas vira
alvo. O filtro de duas linhas por duas colunas não foi medido; o PR 3 refaz a conta e mostra a lista das excluídas.

## Comportamento

| Caso | Resultado |
|---|---|
| Recurso desligado | Igual a hoje; o reconhecedor nem entra na árvore |
| Toque simples fora do alvo | `onTap` na hora |
| Toque simples no alvo | `onTap` depois de 300 ms |
| Toque duplo no alvo | Um evento; nenhum `onTap`, nenhuma virada |
| Toque duplo fora do alvo | Dois `onTap`, como hoje |
| Um toque no alvo e outro fora, ou em dois alvos | Dois toques simples, nenhum perdido |
| Imagem de página inteira | O centro abre; as bordas viram na hora |
| Destaque dentro da tabela | O toque simples nele espera 300 ms |
| Tabela partida entre páginas | O retângulo é o da parte tocada; a vista mostra a tabela inteira |
| Página dupla e livro da direita para a esquerda | Sem regra especial |
| SVG que só embrulha uma imagem | `href` e bytes da imagem de dentro |

O toque duplo e a ação do leitor de tela emitem um `ReaderInteraction` antes do evento (`tap` e `accessibility`).

**Armadilha do reconhecedor.** Recusar o segundo toque com `rejectGesture` estoura uma asserção da arena do Flutter
e perde o primeiro. A recusa vai pelo `allowedButtonsFilter`, que devolve o primeiro toque na hora. Isso depende de um
detalhe do Flutter: um teste próprio tem de falhar se ele mudar.

## Região da tabela

`_tableFragment` e `_tableFragmentOut` (`block_layout.dart:5937`, `:6218`) gravam na página um `PaintItem` novo, que
não pinta: nó, retângulo, largura natural e se está espremida. Ele acompanha os mesmos deslocamentos e recortes dos
outros itens. O tipo é `sealed`, então o compilador aponta cada `switch`.

`ImageItem` ganha o nó da imagem. Custo: um objeto por tabela por página, e nada em página sem tabela.

## `GalleyTableView`

**Base comum.** Sai do `GalleyNoteView` o que serve aos dois: trabalho em fatias no agendador do livro, troca de
tema sem piscar, fontes, imagens, links, semântica e a devolução do fragmento ao worker. O primeiro PR só extrai;
o `GalleyNoteView` não muda de comportamento nem de API.

**Fragmento.** Um pedido novo ao worker, no molde de `noteFragment` (`reader/data/chapter_pipeline.dart:460`), traz
a tabela com os estilos do capítulo. Passa pelo protocolo, pelo supervisor, pela fonte em processo e pelos testes de
contrato.

**Largura.** `L = max(tela, min(máximo, max(mínimo, 2,5 × tela)))` **(2,5 é meu)**.

- `mínimo` e `máximo` são as larguras intrínsecas da tabela. Nenhuma palavra parte, e um parágrafo longo quebra em
  linhas em vez de pedir milhares de pixels (na sonda, 8.010).
- `tela` é a largura mínima que o contêiner impõe; sem ela, a da área da página.
- Contêiner com largura máxima finita limita `L`.
- `width` em px do livro não vale aqui: prenderia a tabela na largura que se quer superar. `table-layout: fixed` é
  tratado como `auto`. Os `%` das colunas repartem `L`.
- A letra tem o tamanho escolhido no leitor: a vista abre legível.

**Estados.** `placeholder` até ficar pronta, sem livro aberto ou com o controller descartado. Mudança de tema, estilo
ou fonte mantém o conteúdo antigo até o novo ficar pronto.

**Toques.** Links emitem os mesmos eventos, com `fromTable: true`; o Galley não navega. Fora de link, a vista
**não** consome o toque, ao contrário da nota: o app precisa dele para mostrar o botão de fechar ou ampliar
**(minha)**.

**Exemplo.** O app de exemplo ganha a tela cheia de imagem e a de tabela, com `InteractiveViewer`, botão de fechar e
toque duplo para ampliar. O guia `reading.md` (en e pt-BR) ganha a seção "Enlarging images and tables", com trechos
testados.

## Erros

- `load()`: os mesmos erros de `EpubBook.resource`; `BookClosedException` antes ou durante a leitura. Bytes já
  entregues continuam válidos. A leitura não entra na fila dos capítulos.
- Formato que o Flutter não lê: os bytes vêm assim mesmo; o app decide.
- Falha ao preparar a tabela: fica o `placeholder` e sai um diagnóstico, como na nota. O widget não lança.
- Tabela de outro livro, ou de um livro já trocado: `placeholder`.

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

Os dois estão na mesma seção de `docs/PENDENCIAS.md`. **Proposta (minha); o usuário decide:**

- **`BookEndReached`: entra nesta spec, em PR próprio.** Só informa, não toma gesto e é pequeno: o
  `ReaderState.isLastPage` já existe.

  ```dart
  /// The reader reached the end of the book. Emitted once per opened book.
  final class BookEndReached extends ReaderEvent {
    const BookEndReached({required this.origin});

    /// What brought the reader to the end.
    final PageChangeOrigin origin;
  }
  ```

  Sai depois do `PageChanged` da última página, quando não há vista seguinte. Reabrir o livro já no fim emite com
  `origin` `restore`, para o app ignorar se quiser. Livro sem conteúdo não emite. Na rolagem, vale o fim da rolagem,
  não a primeira linha da última faixa.
- **`LinkLongPressed`: fica na 0.3.0, em spec própria.** Toma o toque longo, que hoje inicia seleção, e a prévia
  pede o fragmento de um destino qualquer, não só de nota ou tabela. A base comum criada aqui serve a ela.
- **`ChapterChanged`:** não entra; o guia mostra a receita com `PageChanged` e `position`.

## Testes

- **Gesto,** em páginas e rolagem: cada linha da tabela de comportamento, com tempo; asserção da arena; borda com
  `edgeTaps` ligado e desligado; página dupla da direita para a esquerda; toque durante virada e arremesso; `onTap`
  adiado não lê estado velho.
- **Desligado:** o reconhecedor não está na árvore; os testes de toque atuais passam sem mudança.
- **Região:** tabela sem borda, com margem, em float, aninhada, partida, com legenda; nos dois modos.
- **Critério:** tabela 1×N, N×1, `role`, espremida, razão logo abaixo e logo acima de 1,5.
- **Imagem:** em linha, em bloco, em célula, com moldura, SVG embrulho, `alt` vazio e ausente, 47 e 48 px.
- **`load()`:** livro fechado antes e durante; nenhuma leitura sem a chamada.
- **Vista:** largura nos quatro ramos da fórmula; célula de um parágrafo longo; troca de tema; troca de tabela
  devolve o fragmento; links com `fromTable`; nenhuma palavra perdida em relação ao capítulo.
- **Nota:** os testes atuais do `GalleyNoteView` passam sem edição depois da extração.
- **Semântica:** rótulo nos três casos, ação, nada novo com o recurso desligado.
- `public_usage_test`, trechos do guia e teste do exemplo.

## Medição

- `bench-pr`: no máximo +0,5% de instruções por caso. Capítulo sem tabela: nenhuma diferença além do ruído.
- Memória da página em capítulo com muitas tabelas, antes e depois.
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
| 3 | Região da tabela e nó da imagem na página, sem API | 2 |
| 4 | Gesto, `doubleTapTargets` e `ImageActivated` | 3; #39 integrada |
| 5 | Base comum extraída do `GalleyNoteView`, sem mudança de comportamento | #39 integrada |
| 6 | `TableActivated`, `GalleyTableView`, exemplo e guia | 2, 4, 5; #40 integrada |
| 7 | `BookEndReached`, se aprovado | #39 integrada |
| 8 | Irmã: contadores | — |
| 9 | Irmã: atributos de apresentação | — |
| 10 | Irmã: `%` em célula e coluna | 3, 9 |

- A #39 mexe em `galley_controller.dart` e `reader_session.dart`; a #40, no supervisor e na fonte de capítulos.
- `ActivationTarget.table` só entra no PR 6: o PR 4 não publica valor que nada faz.
- Os PRs 1, 2, 5, 8 e 9 podem andar em paralelo; 2 e 3 tocam o mesmo arquivo e vão em sequência.
- Cada PR: teste que falha antes, regressão nos vizinhos, guias en e pt-BR, CHANGELOG, `tool/api_surface`, format,
  analyze e instruções.

## A critério do construtor

- Nomes internos, do item de página e da base comum, e o formato do pedido ao worker.
- Como o reconhecedor recebe o alvo, desde que o ponto seja avaliado uma vez por toque.
- Como a base comum se divide em arquivos, dentro das regras de `layering_test.dart`.
- O visual das telas do exemplo.
- O limite exato do rótulo tirado do texto da tabela.
