[English](../en/search.md)

# Busca

`controller.search` procura no livro inteiro, do primeiro capítulo ao último, em segundo plano: uma virada de página espera no máximo um capítulo da busca.

## Começar uma busca

<!-- snippet: search.dart#start -->
```dart
final search = controller.search(
  query,
  options: const SearchOptions(maxResults: 200, highlightAll: true),
);
search.results.listen(hits.add, onError: showError);
```

`SearchOptions`:

- `matchCase` e `matchDiacritics`, ambos `false` por padrão: "acao" acha "ação" e "ABC" acha "abc". Com qualquer opção, aspas e apóstrofos retos e tipográficos casam entre si ("don't" acha "don’t"), as simples e as duplas seguem distintas, e os caracteres invisíveis U+200B, U+2060 e U+FEFF são ignorados;
- `maxResults` (1000 por padrão): só os primeiros resultados, na ordem do livro, ficam;
- `highlightAll`: pinta todos os resultados nas páginas visíveis, mais fracos que o escolhido.

Uma busca nova cancela a anterior do mesmo controller.

## Resultados

`results` é um stream de assinatura única com buffer: ouvir depois de começar a busca não perde nada. Os resultados chegam na ordem do livro. Cada `SearchHit` traz o intervalo achado (`start`, `end`), o capítulo (`chapter`) e um trecho (`excerpt`) de uns 120 caracteres, com o achado entre `matchStart` e `matchEnd`:

<!-- snippet: search.dart#hit -->
```dart
Widget hitTile(SearchHit hit) {
  final excerpt = hit.excerpt;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(hit.chapter.tocEntry?.label ?? ''),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: excerpt.substring(0, hit.matchStart)),
            TextSpan(
              text: excerpt.substring(hit.matchStart, hit.matchEnd),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: excerpt.substring(hit.matchEnd)),
          ],
        ),
      ),
    ],
  );
}
```

O `hit.chapter` é o capítulo do começo do resultado; por isso, dois resultados no mesmo arquivo podem ter capítulos diferentes. Para agrupar por arquivo, use o `hit.spineIndex`.

Para mostrar a que altura do livro está um resultado, use `controller.progressOf(hit.start)`: veja [Capítulo e progresso de uma posição qualquer](reading-position.md#capítulo-e-progresso-de-uma-posição-qualquer).

Se o usuário sai do leitor no meio da busca, `results` fecha sem erro. Só uma falha do processamento em segundo plano ou do leitor chega ao `onError`.

## Progresso

`progress` se atualiza a cada capítulo varrido:

<!-- snippet: search.dart#progress -->
```dart
Widget progressLine(GalleySearch search) {
  return ValueListenableBuilder<SearchProgress>(
    valueListenable: search.progress,
    builder: (context, progress, _) => Text(
      '${progress.chaptersDone}/${progress.chaptersTotal} · ${progress.found}',
    ),
  );
}
```

`done` completa com um `SearchSummary` quando a busca termina: `total` de resultados, `truncated` quando havia mais que `maxResults`, `cancelled` quando ela foi interrompida. Se o livro fecha antes, `done` falha com `BookClosedException`; depois de uma falha, com o mesmo erro que `results` entregou ao `onError`:

<!-- snippet: search.dart#done -->
```dart
final SearchSummary summary;
try {
  summary = await search.done;
} on GalleyException {
  return;
}
report(summary.total, summary.truncated);
```

Ninguém precisa ouvir o `done`; o erro dele nunca aparece como não tratado.

Um capítulo que não pode ser lido não para a busca. `summary.skippedChapters` traz esses capítulos (índices do spine), entre os que a busca alcançou antes de terminar. Se não estiver vazia, `total` pode ser menor que o que o livro tem: avise isso em vez de "nenhum resultado". Lista vazia quer dizer que nenhum deles falhou ao ser lido; um arquivo danificado que ainda abre conta como lido, mesmo que falte parte do texto.

## Mostrar um resultado

`showSearchHit` destaca o resultado e vai até a página dele, se não estiver à vista; completa quando a página está na tela:

<!-- snippet: search.dart#show -->
```dart
await controller.showSearchHit(hit, alignment: 1 / 3);
```

No modo `scroll`, o [`alignment`](reading.md#virar-a-página) diz em que altura da tela o resultado pousa; sem ele, pousa no topo. Um resultado já à vista não se move.

Quando o usuário fecha a busca:

<!-- snippet: search.dart#close -->
```dart
search.cancel();
controller.clearSearchHighlight();
```

As cores do destaque derivam do tema; `ReaderTheme.searchHighlight` as substitui (veja [Temas e preferências](themes-and-preferences.md)).
