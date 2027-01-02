[English](../en/reading-position.md)

# Posição de leitura

Um `DocumentPosition` aponta um lugar do livro. Guarde a posição em JSON e devolva-a ao `open` para retomar a leitura.

Dois valores guardam uma posição, para dois fins. `controller.value.resumePosition` é o lugar para retomar: a posição pedida no `open` ou no `goTo` até o leitor se mexer, depois o início da página (no modo `scroll`, o topo da tela). Ele continua firme quando a página é repaginada, então uma troca de fonte ou de tamanho nunca o joga de volta ao início de uma página. No modo `scroll`, o texto do topo da tela também fica onde estava; ao lado de uma imagem com texto ao lado, o `resumePosition` pode ser a linha desse texto. Lido na pausa, dá o lugar atual; o `PositionSettled` é o momento de salvá-lo. `controller.value.position` é o que está na tela agora (o início da página; no modo `scroll`, o topo da área visível), para exibir. Salve `resumePosition` para retomar a leitura; `position` é para exibir.

Depois de um `goTo` com [`alignment`](reading.md#virar-a-página), no modo `scroll`, os dois diferem até o leitor se mexer: `resumePosition` é a posição pedida, e `position`, o topo da tela, acima dela. O mesmo acontece depois de qualquer salto perto do fim do livro, onde a rolagem para antes de a linha chegar ao topo. A altura na tela não faz parte da posição, nem do JSON dela. `controller.value.resumeAlignment` é essa altura: o `alignment` do salto até o leitor se mexer, depois 0. Salve-a ao lado da posição, como nos trechos abaixo, e devolva-a ao `open`. Sem ela, o livro abre com a linha no topo.

## Salvar

Salve no evento `PositionSettled`. Ele sai quando a posição de leitura assenta: no fim de uma virada de página, 200 ms depois de a rolagem parar e quando um salto (`goTo`, uma entrada do sumário, a fala chegando a outra página) pousa. Traz a `position` a salvar. Guarde junto o `contentFingerprint` do livro, para nunca aplicar uma posição a outra edição.

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PositionSettled(:final position)) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      controller.value.resumeAlignment,
    );
  }
});
```

Não grave o `value.progress`, nem o `progress` do evento: eles só consideram o livro inteiro depois que chega a estimativa de páginas dele, logo após a abertura; antes disso podem valer 0 no meio do livro, ou ficar longe do certo. Para gravar até onde o leitor chegou, de 0 a 1, pergunte ao `progressOf`, que devolve `null` até lá:

<!-- snippet: reading_position.dart#progress -->
```dart
void save() {
  // `null` until the estimate of the whole book arrives: store nothing.
  final position = controller.value.position;
  final progress = position == null ? null : controller.progressOf(position);
  if (progress != null) store(progress);
}

final subscription = controller.events.listen((event) {
  if (event is PositionSettled) save();
});
```

É o progresso do começo da página, por isso não chega a 1 no fim do livro. Para marcar um livro como concluído, use o `BookEndReached` (veja [O fim do livro](reading.md#o-fim-do-livro)), e não o `progress` ou o `isLastPage`.

Não salve no `PageChanged`. Ele informa a página na tela, então também sai quando o livro abre (com a posição que o app passou) e a cada página por onde uma rolagem passa, e uma posição salva a partir dele pode levar o leitor ao início da página em vez de onde ele estava. O `PositionSettled` não sai na abertura, na repaginação em segundo plano (troca de fonte ou de tamanho), numa virada desfeita antes de terminar, nem duas vezes seguidas para a mesma posição, mesmo que só o `resumeAlignment` tenha mudado; salvar na pausa e ao fechar, abaixo, cobre esse caso. Se o app grava em disco ou num servidor, o debounce das gravações fica com o app.

Salve também quando o app vai para segundo plano, porque o leitor pode estar no meio de um gesto, e quando a tela de leitura fecha, antes do `dispose()` do controller: um `goTo` para a mesma posição com outro `alignment` muda o `resumeAlignment` sem emitir `PositionSettled`. Leia o `resumePosition` e o `resumeAlignment` nesses momentos; para o progresso, chame também o `save` do trecho acima. Guarde o `AppLifecycleListener` e chame o `dispose()` dele quando não precisar mais. Para somar o tempo de leitura junto com a posição, veja [Tempo de leitura ativa](reading.md#tempo-de-leitura-ativa). No desktop o app é ocultado em vez de pausado, então trate `onPause` e `onHide`:

<!-- snippet: reading_position.dart#flush -->
```dart
void save() {
  final position = controller.value.resumePosition;
  if (position != null) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      controller.value.resumeAlignment,
    );
  }
}

return AppLifecycleListener(onPause: save, onHide: save);
```

Para ler a posição a salvar em qualquer outro momento:

<!-- snippet: reading_position.dart#current -->
```dart
final position = controller.value.resumePosition;
return position == null ? null : jsonEncode(position.toJson());
```

## Restaurar

Compare a impressão salva com `book.contentFingerprint` antes de passar `at`; se diferirem, abra no início.

<!-- snippet: reading_position.dart#restore -->
```dart
DocumentPosition? position;
if (saved != null && savedFingerprint == book.contentFingerprint) {
  try {
    position = DocumentPosition.fromJson(jsonDecode(saved));
  } on FormatException {
    position = null;
  } on InvalidPositionException {
    position = null;
  }
}
await controller.open(book, at: position, alignment: savedAlignment);
```

`DocumentPosition.fromJson` lança `InvalidPositionException` se o JSON não for uma posição válida; `jsonDecode` lança `FormatException` com texto corrompido. Nos dois casos, o trecho abre no início.

`savedAlignment` é o `resumeAlignment` guardado com a posição; passe 0 para uma posição salva sem ele. É uma fração da tela: noutro tamanho de tela ou de letra, a linha abre na mesma fração, não à mesma distância em pixels. Só tem efeito no modo `scroll`, e o `open` o ignora sem `at` ou quando o livro não tem mais o capítulo ou o elemento da posição. Um deslocamento além do fim do texto vira o fim dele, e a altura continua valendo.

O `open` confere a posição com o livro pelo `href` do capítulo. Se o capítulo não está mais no spine (outra edição do livro, por exemplo), o leitor abre no início do capítulo mais próximo e emite o diagnóstico `reader.positionMismatch` (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

## Capítulo e progresso de uma posição qualquer

Uma lista de marcadores, destaques ou resultados de busca pode mostrar o capítulo e o progresso de cada item sem ir até ele. O `chapterOf` dá o capítulo com a entrada do sumário, e o `progressOf`, o progresso no livro, de 0 a 1, pela mesma conta do `controller.value.progress`:

<!-- snippet: reading_position.dart#places -->
```dart
Widget bookmarkList(
  GalleyController controller,
  List<DocumentPosition> bookmarks,
) {
  // Rebuilds when the page estimate arrives and when the layout completes.
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) => ListView(
      children: [
        for (final bookmark in bookmarks)
          Text(
            [
              controller.chapterOf(bookmark)?.tocEntry?.label ?? '',
              if (controller.progressOf(bookmark) case final progress?)
                '${(progress * 100).floor()}%',
            ].join(' · '),
          ),
      ],
    ),
  );
}
```

Os dois devolvem `null` enquanto não há resposta, salvo no palpite descrito no terceiro item:

- O `progressOf` é `null` até chegar a estimativa de páginas do livro todo, logo depois de abrir. O controller avisa os ouvintes nessa hora e de novo quando o livro todo está paginado (`layoutComplete`): refaça a consulta nos dois momentos, como no trecho. Entre um e outro, `pageIsEstimate` é `true` e o valor é uma estimativa, que pode ficar mais precisa sem aviso; uma lista na tela pode ficar um pouco atrasada até a paginação terminar.
- O `chapterOf` não espera a paginação: responde assim que o livro abre. O `tocEntry` dele pode ser `null` por um momento depois disso, num arquivo cujas entradas têm fragmento (`capitulo.xhtml#parte2`) e que ainda não foi lido. O controller avisa os ouvintes quando todos os arquivos foram lidos. Se o leitor falhar antes disso, ele continua `null` nos arquivos não lidos.
- Um arquivo sem entrada fica com a última do arquivo anterior mais próximo que tenha alguma. Enquanto esse arquivo não foi lido, o `chapterOf` dá um palpite, não `null`: a última entrada dele na ordem do sumário. Se essa ordem não for a do texto, o nome pode estar errado até o arquivo ser lido, ou de vez, se o leitor falhar antes. Quando o livro abre num arquivo desses, o mesmo vale para o `value.chapter`.
- Os dois são `null` sem livro aberto, enquanto um livro abre e para uma posição que não é do livro. O `href` da posição vale mais que o índice, como no `goTo`; um `href` desconhecido dá `null`, não o capítulo mais próximo.

O `chapterOf` dá o capítulo do texto exato da posição. Para `value.position`, o alto da página, ele pode ser o capítulo anterior ao `value.chapter`, que é o que começa na página: veja [O capítulo atual](reading.md#o-capítulo-atual).

O que esperar do número:

- A precisão é de uma página (uma tela no modo `scroll`). A última página fica abaixo de 1, porque a conta é das páginas *antes* da posição; um capítulo vazio no fim do livro dá a última página.
- Toda posição num capítulo ainda não paginado dá o progresso do começo dele. A diferença aparece quando o capítulo é paginado em segundo plano.
- Com o leitor parado, `progressOf(value.position!)` é igual a `value.progress`. No modo `spread`, esse é o da primeira página do par: uma posição na segunda dá uma página a mais. No modo `scroll`, o `value.progress` é o do topo da tela; por isso, o alvo de um salto que não pôde chegar ao topo dá um pouco mais.

Nenhum dos dois navega, emite eventos ou carrega capítulo.

## O formato

```json
{"v": 1, "spine": 4, "href": "text/chapter4.xhtml", "node": 118, "offset": 37}
```

`v` é a versão do formato, `spine` o índice do capítulo no spine, `node` um nó da árvore do documento do capítulo e `offset` um deslocamento no texto desse nó, em unidades UTF-16. A posição continua valendo para o mesmo arquivo do livro, qualquer que seja o tamanho da página, a fonte ou o tema. Depois de uma atualização do Galley, veja [Estabilidade da API](stability.md).

Uma posição é exata para um arquivo de livro. Para guardar um destaque ou um lugar que precisa sobreviver a uma edição nova do livro, salve um `TextAnchor` (o texto citado com contexto), que o Galley consegue achar de novo: veja [Re-ancorar marcações](selection-highlights-notes.md#re-ancorar-marcações).

O mesmo tipo serve ao `goTo`, ao `InternalLinkTapped.target` e às pontas de seleções e destaques.
