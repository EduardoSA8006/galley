[English](../en/migrating-to-0-3.md)

# Da 0.2 para a 0.3

Daqui em diante, só a 0.3.x recebe correções; uma 0.2.6 só sairia para algo grave. A maioria dos apps precisa, no máximo, dos dois primeiros passos abaixo; posições de leitura, destaques e dados da estante salvos com a 0.2 continuam valendo.

```sh
flutter pub add galley:^0.3.0
```

## O que mudar

### Arquivo que não pode ser lido tem exceção própria

Aqui o compilador não avisa. Um arquivo que não existe, ou que o app não tem permissão de ler, era `NotAnEpubException`. Agora é `BookFileUnavailableException`. Se você trata `NotAnEpubException`, acrescente o tipo novo:

```diff
 try {
   return await EpubBook.open(path);
+} on BookFileUnavailableException {
+  // Não existe, mudou de lugar ou falta permissão: o livro pode estar bom.
+  askToLocateAgain(path);
 } on NotAnEpubException {
   offerToRemove(path);
 }
```

Vale também para `EpubBook.readInfo` e para o `error` de `ReaderFailed`. Um disco que falha durante a leitura do livro também dá o tipo novo; antes era `CorruptArchiveException`. Se você captura `GalleyException`, nada quebra.

### Um `switch` que lista todos os eventos

`ReaderEvent` ganhou quatro subtipos: `BookEndReached`, `ImageActivated`, `TableActivated` e `LinkLongPressed`. Um `switch` que lista todos deixa de compilar. Termine com `case _`:

```diff
 switch (event) {
   case PageChanged(:final page):
     showPage(page);
   case NoteTapped(:final note):
     showNote(note);
-  case PositionSettled():
-  case ReaderInteraction():
-  case HighlightTapped():
-  case InternalLinkTapped():
-  case ExternalLinkTapped():
+  case _:
     break;
 }
```

Vale também para um `switch` que lista todas as `GalleyException`.

### Um controller falso nos seus testes

`goTo` e `showSearchHit` têm um parâmetro opcional novo, `alignment`. As chamadas não mudam. Uma classe que estende ou implementa `GalleyController` e os sobrescreve precisa do parâmetro:

```diff
 class FakeController extends GalleyController {
   DocumentPosition? requested;

   @override
-  Future<void> goTo(DocumentPosition position) async {
+  Future<void> goTo(DocumentPosition position, {double alignment = 0}) async {
     requested = position;
   }
 }
```

Uma classe que implementa `GalleyController` também precisa dos métodos novos `progressOf` e `chapterOf`. Mocks feitos por gerador de código só precisam ser gerados de novo.

### Um nome que agora também é do Galley

Se outro arquivo do seu app declara um dos nomes novos, como `ReaderImage` ou `ExternalLink`, e você importa os dois, o compilador acusa nome ambíguo. Esconda o que não usa:

```diff
-import 'package:galley/galley.dart';
+import 'package:galley/galley.dart' hide ReaderImage;
```

## O que muda sozinho

- **Números de página.** Tabelas, imagens com tamanho declarado, recuos, notas e temas de cores são montados melhor, então alguns livros mudam de número de páginas. As posições salvas apontam para o mesmo texto; uma salva com tema de cores logo depois de uma tabela pode abrir uma página antes. Se você guarda números de página, guarde posições.
- **Rolagem.** O texto aparece assim que a posição de leitura está pronta, e não depois do capítulo inteiro. Rolar além do texto pronto mostra barras de espera até ele chegar.
- **Saltos perto do fim do livro, na rolagem.** O livro acaba antes de a linha pedida chegar ao topo. O `resumePosition` agora é o lugar que você pediu, e o `position` continua sendo o topo da tela. Para saber aonde um salto levou, use `resumePosition`.
- **Letra, margens e giro, na rolagem.** O texto do topo da tela fica onde estava; antes, voltava um pouco. Ao lado de uma imagem flutuante, o `resumePosition` pode ser a linha do texto ao lado dela.
- **Saltos durante um arremesso.** `goTo`, `next()`, o sumário e um resultado de busca agora o param. O dedo que arrasta o texto continua a vencer.
- **`goTo` para o que já está no topo, na rolagem.** Se a linha estava cortada ali, nada acontecia. Agora ela aparece inteira.
- **Texto que o livro esconde.** O texto que o livro joga para longe da tela não é mais mostrado, buscado nem falado. Um destaque salvo nele não é desenhado.
- **Toques.** Nada muda enquanto você não ligar `doubleTapTargets` ou `longPressTargets`.

As novidades estão nos guias: [ampliar imagens e tabelas, `alignment`, o fim do livro](reading.md), [progresso e capítulo de qualquer posição](reading-position.md#capítulo-e-progresso-de-uma-posição-qualquer), [toque longo em link e `skippedChapters`](selection-highlights-notes.md). O [changelog](../../CHANGELOG.md) tem todas as mudanças.
