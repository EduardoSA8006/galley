[English](../en/reading-position.md)

# Posição de leitura

Um `DocumentPosition` aponta um lugar do livro. Guarde a posição em JSON e devolva-a ao `open` para retomar a leitura.

Dois valores guardam uma posição, para dois fins. `controller.value.resumePosition` é o lugar para retomar: a posição pedida no `open` ou no `goTo` até o leitor se mexer, depois o início da página (no modo `scroll`, o topo da tela). Ele continua firme quando a página é repaginada, então uma troca de fonte ou de tamanho nunca o joga de volta ao início de uma página. Lido na pausa, dá o lugar atual; o `PositionSettled` é o momento de salvá-lo. `controller.value.position` é o que está na tela agora (o início da página; no modo `scroll`, o topo da área visível), para exibir. Salve `resumePosition` para retomar a leitura; `position` é para exibir.

## Salvar

Salve no evento `PositionSettled`. Ele sai quando a posição de leitura assenta: no fim de uma virada de página, 200 ms depois de a rolagem parar e quando um salto (`goTo`, uma entrada do sumário, a fala chegando a outra página) pousa. Traz a `position` a salvar e o `progress` do livro, de 0 a 1. Guarde junto o `contentFingerprint` do livro, para nunca aplicar uma posição a outra edição.

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PositionSettled(:final position, :final progress)) {
    store(book.contentFingerprint, jsonEncode(position.toJson()), progress);
  }
});
```

Não salve no `PageChanged`. Ele informa a página na tela, então também sai quando o livro abre (com a posição que o app passou) e a cada página por onde uma rolagem passa, e uma posição salva a partir dele pode levar o leitor ao início da página em vez de onde ele estava. O `PositionSettled` não sai na abertura, na repaginação em segundo plano (troca de fonte ou de tamanho), numa virada desfeita antes de terminar, nem duas vezes seguidas para a mesma posição. Se o app grava em disco ou num servidor, o debounce das gravações fica com o app.

Salve também quando o app vai para segundo plano, porque o leitor pode estar no meio de um gesto. Leia o `resumePosition` nesse momento. Guarde o `AppLifecycleListener` e chame o `dispose()` dele quando não precisar mais. Para somar o tempo de leitura junto com a posição, veja [Tempo de leitura ativa](reading.md#tempo-de-leitura-ativa). No desktop o app é ocultado em vez de pausado, então trate `onPause` e `onHide`:

<!-- snippet: reading_position.dart#flush -->
```dart
void save() {
  final state = controller.value;
  final position = state.resumePosition;
  if (position != null) {
    store(
      book.contentFingerprint,
      jsonEncode(position.toJson()),
      state.progress,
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
await controller.open(book, at: position);
```

`DocumentPosition.fromJson` lança `InvalidPositionException` se o JSON não for uma posição válida; `jsonDecode` lança `FormatException` com texto corrompido. Nos dois casos, o trecho abre no início.

O `open` confere a posição com o livro pelo `href` do capítulo. Se o capítulo não está mais no spine (outra edição do livro, por exemplo), o leitor abre no início do capítulo mais próximo e emite o diagnóstico `reader.positionMismatch` (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

## O formato

```json
{"v": 1, "spine": 4, "href": "text/chapter4.xhtml", "node": 118, "offset": 37}
```

`v` é a versão do formato, `spine` o índice do capítulo no spine, `node` um nó da árvore do documento do capítulo e `offset` um deslocamento no texto desse nó, em unidades UTF-16. A posição continua valendo para o mesmo arquivo do livro, qualquer que seja o tamanho da página, a fonte ou o tema. Depois de uma atualização do Galley, veja [Estabilidade da API](stability.md).

Uma posição é exata para um arquivo de livro. Para guardar um destaque ou um lugar que precisa sobreviver a uma edição nova do livro, salve um `TextAnchor` (o texto citado com contexto), que o Galley consegue achar de novo: veja [Re-ancorar marcações](selection-highlights-notes.md#re-ancorar-marcações).

O mesmo tipo serve ao `goTo`, ao `InternalLinkTapped.target` e às pontas de seleções e destaques.
