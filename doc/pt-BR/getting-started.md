[English](../en/getting-started.md)

# Primeiros passos

O Galley mostra um EPUB dentro de um widget do Flutter: você abre o arquivo como `EpubBook`, entrega o livro a um `GalleyController` e põe um `GalleyReader` na tela.

## Instalar

```sh
flutter pub add galley
```

O Galley roda em Android, iOS, Linux, macOS e Windows. A web não é suportada.

## Abrir um livro

No `State` da tela de leitura, crie o controller, abra o arquivo e entregue o livro ao controller:

<!-- snippet: getting_started.dart#open -->
```dart
final _controller = GalleyController();
late final Future<EpubBook> _book;
GalleyException? _error;

@override
void initState() {
  super.initState();
  _book = EpubBook.open(widget.path);
  unawaited(_open());
}

Future<void> _open() async {
  try {
    await _controller.open(await _book);
  } on GalleyException catch (error) {
    if (mounted) setState(() => _error = error);
  }
}
```

`EpubBook.open` lança uma `GalleyException` quando o arquivo não é um EPUB legível (`BookFileUnavailableException`, `NotAnEpubException`, `DrmProtectedException`, ...); a tela guarda o erro em `_error` e o mostra no lugar do leitor. Para bytes que já estão na memória, use `EpubBook.fromBytes`. Depois que o livro está no controller, as falhas não lançam mais: chegam pelo estado, como explica o guia de [Leitura](reading.md).

## Mostrar

<!-- snippet: getting_started.dart#show -->
```dart
@override
Widget build(BuildContext context) {
  final error = _error;
  if (error != null) return Center(child: Text('$error'));
  return GalleyReader(controller: _controller);
}
```

O `GalleyReader` ocupa o espaço que recebe, mede esse espaço e o informa ao controller. O livro é paginado para esse tamanho; girar a tela ou redimensionar repagina sem perder a posição de leitura.

## Fechar

<!-- snippet: getting_started.dart#close -->
```dart
@override
void dispose() {
  _controller.dispose();
  unawaited(_book.then((book) => book.close(), onError: (_) {}));
  super.dispose();
}
```

O controller libera o leitor; o livro é do app, então feche-o depois de descartar o controller. Se o livro nem chegou a abrir, não há o que fechar e o erro é ignorado.

## Próximos passos

- [Leitura](reading.md): modos, virada de página, transições e falhas.
- [Posição de leitura](reading-position.md): voltar de onde o leitor parou.
- [Temas e preferências](themes-and-preferences.md): cores, fontes e ajustes de texto.
- [Seleção, destaques e notas](selection-highlights-notes.md).
- [Busca](search.md).
- [Diagnósticos e erros](diagnostics-and-errors.md): o que pode falhar e como saber.
- [Testes](testing.md): testes de widget com o leitor.
