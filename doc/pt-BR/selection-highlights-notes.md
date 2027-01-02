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

Guarde o texto destacado junto com as posições: o `anchorBetween` faz isso por você, gravando o texto e um pouco do contexto num `TextAnchor`. As posições só valem para um arquivo de livro, enquanto o `TextAnchor` consegue achar o texto de novo depois que o arquivo muda.

## Re-ancorar marcações

As posições quebram quando o livro muda: uma edição nova, um arquivo corrigido, o mesmo livro de outra fonte, ou um destaque importado de outro app que só guardou o texto citado. O `TextAnchor` guarda o texto (um `TextQuote`, com alguns caracteres antes e depois) e, como dicas, as posições e o capítulo, para o Galley achá-lo de novo.

Salve uma âncora em vez das posições soltas e resolva as âncoras salvas quando o livro abrir:

<!-- snippet: selection_highlights_notes.dart#reanchor -->
```dart
Future<String> saveAnchor(GalleyController controller, Highlight h) async {
  final anchor = await controller.anchorBetween(h.start, h.end);
  return jsonEncode(anchor.toJson());
}

Future<void> restoreHighlights(
  GalleyController controller,
  Map<String, String> savedJsonById, // highlight id -> saved anchor JSON
  Map<String, HighlightStyle> styleById, // the app's own data
) async {
  // Two highlights can share the same range, so one anchor can have
  // several ids.
  final idsByAnchor = <TextAnchor, List<String>>{};
  for (final entry in savedJsonById.entries) {
    final anchor = TextAnchor.fromJson(jsonDecode(entry.value));
    (idsByAnchor[anchor] ??= []).add(entry.key);
  }
  final restored = <Highlight>[];
  await for (final result in controller.resolveAnchors(idsByAnchor.keys)) {
    final start = result.start;
    final end = result.end;
    // notFound: keep the saved anchor. If `result.skippedChapters` is empty,
    // ask the user what to do; if not, try again the next time the book opens.
    if (start == null || end == null) continue;
    // With a non-empty `result.skippedChapters` this may be another copy of
    // the text: show it, but do not call `saveAnchor` for it.
    for (final id in idsByAnchor[result.anchor]!) {
      restored.add(
        Highlight(id: id, start: start, end: end, style: styleById[id]!),
      );
    }
  }
  controller.highlights = restored;
}
```

O `resolveAnchors` busca em segundo plano e entrega um `AnchorResolution` por âncora. Os resultados chegam conforme cada etapa da busca termina (primeiro o capítulo salvo, depois os vizinhos, depois o resto do livro), **não** na ordem da entrada: o `AnchorResolution.anchor` diz a que âncora cada resultado pertence. O `resolveAnchor` faz o mesmo para uma âncora só. O que fazer com cada `status`:

- `exact`: as posições salvas ainda conferem com o texto. Use `start` e `end` como estão.
- `relocated`: o texto foi achado em outro lugar, com um único melhor casamento (mesmo no mesmo capítulo, em outro ponto). Use `start` e `end` e, se `skippedChapters` estiver vazia, salve a âncora nova (`anchorBetween(start, end)`), para a próxima resolução sair `exact`.
- `ambiguous`: o texto aparece em mais de um lugar e o contexto não decide. `start` e `end` são o lugar mais próximo do salvo; mostre o destaque ou peça ao usuário que confirme.
- `notFound`: o texto não foi achado (`start` e `end` são `null`). Guarde a âncora e, se `skippedChapters` estiver vazia, ofereça remover o destaque ou mostrar o texto citado.

Confira `skippedChapters` antes de gravar qualquer coisa. Ela traz os capítulos (índices do spine) procurados para aquela âncora que não puderam ser lidos, como um cujo arquivo falta ou passa dos limites de tamanho; em `exact`, é sempre vazia. Quando não está vazia, a resposta é incompleta, porque o texto pode estar num desses capítulos: `notFound` não quer dizer que o texto sumiu, e `relocated` ou `ambiguous` podem apontar para outra cópia dele. Você pode mostrar o lugar achado, mas mantenha a âncora salva como está e resolva de novo na próxima abertura do livro; um capítulo acima dos limites de tamanho só abre com um `ZipLimits` maior. Na primeira vez que um capítulo derruba o worker na sessão, o Galley repete o pedido; na segunda, o capítulo entra na lista.

Lista vazia quer dizer que nenhum capítulo consultado falhou ao ser lido. Não prova que o texto sumiu: um arquivo danificado que ainda abre conta como lido, e parte do texto dele pode faltar. Por isso, nunca apague um destaque só por causa de um `notFound`; deixe o usuário decidir.

A citação ignora espaços extras e hifens opcionais, atravessa parágrafos e imagens em linha e, quando não é achada como foi escrita, ignora também maiúsculas e acentos. Uma citação muito curta e comum (uma palavra só, por exemplo) que aparece mais de 64 vezes num capítulo sai `ambiguous`. Se o meio da citação foi editado (um trecho longo com uma palavra corrigida), ela não é achada: o Galley casa a citação inteira.

O `TextAnchor.toJson` é um formato estável, salvo com `"v": 1`; veja [Estabilidade da API](stability.md). O `TextAnchor` é só um valor de dados; apenas o controlador lê o livro.

### Migrar destaques por deslocamento

Se o app salvou destaques como posição inicial e tamanho (ou só o texto), monte uma âncora com o texto, resolva e transforme o resultado numa âncora completa:

<!-- snippet: selection_highlights_notes.dart#migrate -->
```dart
enum Migration {
  /// Save the new anchor in place of the old highlight.
  found,

  /// Not found in any chapter: keep the old highlight and ask the user.
  notFound,

  /// Some chapters could not be read, so there is no answer yet: keep the old
  /// highlight and migrate it the next time the book opens.
  unknown,
}

/// The anchor is null unless the result is [Migration.found].
Future<(Migration, TextAnchor?)> migrateOffsetHighlight(
  GalleyController controller, {
  required String savedText,
  String before = '',
  String after = '',
  int? spineIndex,
}) async {
  final found = await controller.resolveAnchor(
    TextAnchor.fromQuote(
      TextQuote(savedText, prefix: before, suffix: after),
      spineIndex: spineIndex,
    ),
  );
  // First of all: even a place that was found may be the wrong one.
  if (found.skippedChapters.isNotEmpty) return (Migration.unknown, null);
  final start = found.start;
  if (start == null) return (Migration.notFound, null);
  // Check `found.status` before saving: `ambiguous` is only the closest of
  // several places.
  final end = await controller.positionAfter(start, savedText.length);
  return (Migration.found, await controller.anchorBetween(start, end));
}
```

O resultado separa os três casos, e nenhum deles apaga o destaque antigo: troque-o em `found`, pergunte ao usuário em `notFound` e não mexa nele em `unknown`.

O `TextAnchor.fromQuote` não tem posições, então o primeiro passo pula a conferência `exact` e busca direto; `spineIndex`, `href` e `progression` (o ponto dentro do capítulo, de 0 a 1) são dicas opcionais. O `positionAfter` conta os caracteres do texto de leitura: imagens não contam, uma quebra de parágrafo conta um e a troca de capítulo não conta. Num trecho longo, a contagem do seu formato antigo pode divergir dessas, e o fim do destaque pode cair um pouco antes ou depois do original; confira os trechos longos se o fim exato importar.

## Trocar marcações com outros leitores

Um `TextAnchor` pode ser exportado e importado em dois formatos comuns: o Locator do Readium (`toReadiumLocator`, `TextAnchor.fromReadiumLocator`) e o alvo de uma Web Annotation do W3C (`toWebAnnotationTarget`, `TextAnchor.fromWebAnnotationTarget`). Nas duas direções entram e saem mapas JSON simples, então `jsonEncode` e `jsonDecode` ficam com você.

<!-- snippet: selection_highlights_notes.dart#interop -->
```dart
Map<String, Object?> exportForOtherReaders(TextAnchor anchor) {
  // Needs an anchor with `href`, as `anchorBetween` makes. For a Web
  // Annotation, use `anchor.toWebAnnotationTarget(source: chapterUri)`.
  return anchor.toReadiumLocator(title: 'Chapter 3', totalProgression: 0.42);
}

Stream<AnchorResolution> importFromOtherReader(
  GalleyController controller,
  String json,
) {
  // Throws `InvalidPositionException` if the JSON is not a usable Locator.
  final anchor = TextAnchor.fromReadiumLocator(jsonDecode(json));
  // The imported anchor has no positions: resolve it before using it.
  return controller.resolveAnchors([anchor]);
}
```

Esses quatro métodos são **experimentais** (`@experimental`): podem mudar em qualquer versão, inclusive nas de correção, e ainda não foram conferidos com exportações de outros leitores. Veja [Estabilidade da API](stability.md).

O que viaja: o texto citado com prefixo e sufixo e, no Locator, o `href` do capítulo e a progressão dentro do capítulo (e a progressão no livro todo, se você a passar). O que não viaja: as posições. O outro app conta os caracteres do jeito dele, então a âncora importada vem sem posições (como `TextAnchor.fromQuote`), e o `href` exportado é o que a âncora tem, que pode não casar com o nome dos capítulos no outro app. Na Web Annotation, `source` é o endereço do capítulo na outra ferramenta e quem o informa é você; o modelo espera um IRI absoluto. Na importação, `source` não é lido, então a âncora fica sem `href`.

Resolva as âncoras importadas com `resolveAnchors` (ou `resolveAnchor`), como em [Re-ancorar marcações](#re-ancorar-marcações): a citação acha o texto, e o `href` e a progressão servem de dica. Entrada inválida lança `InvalidPositionException`; exportar como Locator uma âncora sem `href` lança `StateError`.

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
- `InternalLinkTapped`: um link para outro ponto do livro; chame `goTo` se quiser segui-lo. O número que abre uma nota e volta ao texto também chega por aqui, a não ser que não dê para saber qual dos dois é a nota: aí ele também é um `NoteTapped`.
- `ExternalLinkTapped`: um link para fora do livro.

Os eventos que vêm de dentro de uma nota aberta têm `fromNote: true`, e os de uma tabela ampliada (veja [Leitura](reading.md#tabelas)) têm `fromTable: true`. Um toque com uma seleção ativa só limpa a seleção.

### Toque longo num link

Por padrão, segurar um link seleciona a palavra, como em qualquer texto. Para mostrar aonde o link leva antes de o leitor sair da página, peça o `LinkLongPressed`:

<!-- snippet: selection_highlights_notes.dart#link-long-press -->
```dart
Widget readerWithLinkMenu(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    longPressTargets: const {LongPressTarget.link},
  );
}

StreamSubscription<ReaderEvent> listenToHeldLinks(
  GalleyController controller, {
  required void Function(ReaderNote note) showNote,
  required void Function(Uri uri, Rect anchorRect) showAddressMenu,
  required void Function(DocumentPosition target, Rect anchorRect) showGoTo,
}) {
  return controller.events.listen((event) {
    if (event case LinkLongPressed(:final link, :final anchorRect)) {
      switch (link) {
        case NoteLink(:final note):
          showNote(note);
        case ExternalLink(:final uri):
          showAddressMenu(uri, anchorRect);
        case InternalLink(:final target):
          showGoTo(target, anchorRect);
      }
    }
  });
}
```

O evento sai com o dedo ainda na tela, e soltar não abre o link. O Galley não navega, não abre e não mostra nada: o menu, o balão e a vibração são do seu app. `GalleyNoteView` e `GalleyTableView` têm o mesmo `longPressTargets`, e cada widget só responde se você ligar nele; os eventos deles têm `fromNote: true` ou `fromTable: true`.

- `link.text` é o texto do link ou, sem texto, o texto alternativo das imagens dele. Pode ser vazio.
- `anchorRect` está nas coordenadas do widget que recebeu o gesto. O `anchorRect` de uma `ReaderNote` está sempre nas do `GalleyReader`; para posicionar algo junto do link, use o do evento.
- Para oferecer "Selecionar texto", chame `controller.select(link.start, link.end)`.
- Para selecionar o texto de um link com o dedo, o leitor começa por uma palavra vizinha e puxa a alça. Com uma seleção ativa, segurar um link seleciona, como antes.
- O leitor de tela ganha a ação de toque longo nos links.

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
