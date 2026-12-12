[English](../en/reading-position.md)

# Posição de leitura

Um `DocumentPosition` aponta um lugar do livro. `controller.value.position` é o início da página na tela (no modo `scroll`, o topo da área visível). Guarde a posição em JSON e devolva-a ao `open` para retomar a leitura.

## Salvar

Cada evento `PageChanged` traz a posição nova:

<!-- snippet: reading_position.dart#save -->
```dart
final subscription = controller.events.listen((event) {
  if (event case PageChanged(:final position)) {
    store(jsonEncode(position.toJson()));
  }
});
```

Para ler a posição a qualquer momento, por exemplo quando o app vai para segundo plano:

<!-- snippet: reading_position.dart#current -->
```dart
final position = controller.value.position;
return position == null ? null : jsonEncode(position.toJson());
```

## Restaurar

<!-- snippet: reading_position.dart#restore -->
```dart
DocumentPosition? position;
if (saved != null) {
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
