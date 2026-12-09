[English](../en/selection-highlights-notes.md)

# Seleção, destaques e notas

## Seleção

Os gestos são do Galley: pressionar e segurar seleciona uma palavra, arrastar estende a seleção, e as alças ajustam as pontas (segurar uma alça na borda vira a página). `GalleyReader(enableSelection: false)` desliga os gestos.

A seleção atual é `controller.selection`, um `ValueListenable<ReaderSelection?>` com `start`, `end`, `text`, `anchorRect` e `isAdjusting` (`true` enquanto uma alça é arrastada). Uma seleção nunca atravessa capítulos e sobrevive à repaginação; fechar o livro a limpa.

Pelo código:

<!-- snippet: selection_highlights_notes.dart#select -->
```dart
controller.select(start, end);
controller.clearSelection();
```

## Posicionar um menu

O `anchorRect` está nas coordenadas locais do `GalleyReader`. Ponha o leitor num `Stack` com `Positioned.fill`, para que essas coordenadas sejam as do `Stack`, e posicione o menu no mesmo `Stack`:

<!-- snippet: selection_highlights_notes.dart#menu -->
```dart
Widget readerWithMenu(
  GalleyController controller,
  Widget Function(ReaderSelection selection) menu,
) {
  return Stack(
    children: [
      Positioned.fill(child: GalleyReader(controller: controller)),
      ValueListenableBuilder<ReaderSelection?>(
        valueListenable: controller.selection,
        builder: (context, selection, _) {
          if (selection == null ||
              selection.isAdjusting ||
              selection.anchorRect == Rect.zero) {
            return const SizedBox.shrink();
          }
          final rect = selection.anchorRect;
          return Positioned(
            left: rect.left,
            top: rect.bottom + 8,
            child: menu(selection),
          );
        },
      ),
    ],
  );
}
```

O `anchorRect` é a união das caixas visíveis da seleção, ou `Rect.zero` quando nada dela está na tela. Se o leitor não ocupa o `Stack` inteiro, desloque o retângulo pela posição do leitor. O mesmo vale para `HighlightTapped.anchorRect` e `ReaderNote.anchorRect`.

Para outras camadas, `controller.positionAt(point)` dá a posição do livro sob um ponto e `controller.rectsFor(start, end)` as caixas de um intervalo, ambos nas mesmas coordenadas.

## Destaques

Os destaques são do app: ele os guarda e entrega ao Galley a lista inteira, que o Galley pinta. `controller.highlights` é substituída, nunca editada no lugar; para pôr ou tirar um destaque, atribua uma lista nova:

<!-- snippet: selection_highlights_notes.dart#highlights -->
```dart
void addHighlight(GalleyController controller, ReaderSelection selection) {
  controller.highlights = [
    ...controller.highlights,
    Highlight(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      start: selection.start,
      end: selection.end,
      style: const HighlightStyle.background(0x66FFEB3B),
    ),
  ];
  controller.clearSelection();
}

void removeHighlight(GalleyController controller, String id) {
  controller.highlights = [
    for (final highlight in controller.highlights)
      if (highlight.id != id) highlight,
  ];
}
```

- O `id` é seu; os eventos de toque o devolvem.
- `HighlightStyle.background(argb)` pinta o fundo do texto, `HighlightStyle.underline(argb)` o sublinha.
- O último destaque da lista fica por cima.
- Um destaque vive no capítulo do seu início; um fim em outro capítulo é cortado no fim desse capítulo.

Atribuir a lista só repinta, sem repaginar.

Guarde o texto destacado junto com as posições. Se o arquivo do livro pode ter mudado, compare com `textBetween`:

<!-- snippet: selection_highlights_notes.dart#check -->
```dart
Future<bool> stillMatches(
  GalleyController controller,
  Highlight saved,
  String savedText,
) async {
  final text = await controller.textBetween(saved.start, saved.end);
  return text == savedText;
}
```

## Toques em destaques, notas e links

O Galley não age sobre os toques; ele os informa em `controller.events`, e o app decide:

<!-- snippet: selection_highlights_notes.dart#events -->
```dart
final subscription = controller.events.listen((event) {
  switch (event) {
    case HighlightTapped(:final ids, :final anchorRect):
      showHighlightMenu(ids, anchorRect);
    case NoteTapped(:final note):
      showNote(note);
    case InternalLinkTapped(:final target):
      unawaited(controller.goTo(target));
    case ExternalLinkTapped(:final uri):
      openExternal(uri);
    case _:
  }
});
```

- `HighlightTapped`: os `ids` de todos os destaques sob o toque, o de cima primeiro, e um `anchorRect` para um menu.
- `NoteTapped`: a chamada de uma nota, com a `ReaderNote`.
- `InternalLinkTapped`: um link para outro ponto do livro; chame `goTo` se quiser segui-lo.
- `ExternalLinkTapped`: um link para fora do livro.

Os eventos que vêm de dentro de uma nota aberta têm `fromNote: true`. Um toque com uma seleção ativa só limpa a seleção.

## Notas

O `GalleyNoteView` mostra o conteúdo da nota no estilo do livro, na largura que o app der. Ponha-o no seu próprio contêiner (uma folha que sobe de baixo, um balão):

<!-- snippet: selection_highlights_notes.dart#note-view -->
```dart
Widget noteContent(GalleyController controller, ReaderNote note) {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: GalleyNoteView(controller: controller, note: note),
  );
}
```

O widget assume a altura do conteúdo, então dê a ela um pai com rolagem para notas longas. Um toque fora de um link é consumido pelo widget; para fechar um balão, use uma barreira atrás dele. Para ir até a nota no texto, chame `controller.goTo(note.target)`.

As notas são reconhecidas pela marcação (`epub:type="noteref"`, `role="doc-noteref"` e parecidas) ou, em livros sem ela, por uma heurística (uma chamada curta em sobrescrito ou um link de volta); `note.detection` diz qual. Uma nota de rodapé marcada e referida no mesmo arquivo sai do fluxo do texto e só aparece no `GalleyNoteView`.
