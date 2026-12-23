# Respostas incertas na 0.3.0: #35, #39 e #40

Aprovado pelo usuário em 2026-12-22 ("vamos com suas recomendações; se forem as melhores formas, pode
implementar"). Traz também o plano: são três mudanças pequenas e independentes, um PR para cada.

## Problema e regra

O motor às vezes não sabe a resposta e entrega uma que parece certa: "não é EPUB", "100%", "não achado".
Regra: **"não sei" nunca sai com a mesma cara de "não"**. Capítulo é sempre o índice do spine; motivo é
sempre uma `GalleyException`.

## Abordagens

| Issue | Escolhida | Descartadas |
|---|---|---|
| #35 | Subtipo novo de `GalleyException` | Campo `cause` em `NotAnEpubException`: não quebra, mas o nome segue afirmando algo falso |
| #39 | Dois métodos síncronos no controller | Objeto em lote: tipo público a mais. Assíncrono e exato: um pedido ao worker por capítulo |
| #40 | Lista `skippedChapters` no resultado | Status novo: não cobre o `relocated` errado. `bool`: não diz qual capítulo |

No caso em que o capítulo da dica falhou e o trecho foi achado em outro, o lugar é entregue **com** a lista.
Esconder o lugar perderia o resultado quando o trecho mudou mesmo de capítulo.

## #35 — `BookFileUnavailableException(path, cause)`

- `path` é o caminho pedido; `cause` (`Object`) é o erro original. Precisa atravessar o isolate.
- Lançada por `FileByteSource`, em `open` e em `read` (falha do sistema de arquivos depois de aberto).
- Não muda: conteúdo que não é zip ou arquivo vazio → `NotAnEpubException`; faixa além do fim →
  `CorruptArchiveException`; livro fechado durante a leitura → `BookClosedException`; `fromBytes` nunca a
  lança.
- Quebra: arquivo ausente deixa de ser `NotAnEpubException`. Vai em "Changed" no CHANGELOG e nos guias.
- Fora: o motivo da falha quando o worker é recriado sem o arquivo (vai para PENDENCIAS).

## #39 — `progressOf` e `chapterOf` no `GalleyController`

- `double? progressOf(DocumentPosition)`: `null` sem livro, com posição fora do livro, ou enquanto não há
  estimativa do livro nem layout completo. Nunca um palpite. Mesma conta do `ReaderState.progress`.
- `ReaderChapter? chapterOf(DocumentPosition)`: não depende da paginação; `null` sem livro ou se a posição
  não é do livro.
- O `href` da posição vale mais que o índice, como em `goTo`; `href` desconhecido → `null` (sem cair no
  capítulo mais próximo, que daria o nome errado).
- Nenhum dos dois lança, navega, emite evento ou diagnóstico, nem pede algo ao worker. A chegada da
  estimativa já notifica o controller; a documentação diz para refazer a consulta então.
- Limites documentados: capítulo ainda não paginado responde pelo começo dele; na rolagem com `alignment`,
  o progresso do alvo pode ser maior que o do topo da tela.
- Fora: número da página de uma posição.

## #40 — `skippedChapters` em `AnchorResolution` e `SearchSummary`

- `List<int>`, em ordem crescente, imutável, vazia por padrão; entra em `==`, `hashCode` e `toString`.
- Âncora: os capítulos pedidos **para ela** que não puderam ser lidos até a etapa em que ela saiu. Vale para
  `notFound`, `relocated` e `ambiguous`; em `exact` é vazia.
- Busca: os capítulos que não puderam ser lidos até onde ela chegou.
- Sem pedido a mais ao worker nem repetição nova. As âncoras de uma etapa dividem as listas quando der: o
  custo não pode crescer com âncoras × capítulos.
- Falha fatal e livro fechado continuam saindo como erro.
- O dartdoc e os guias (en e pt-BR) deixam de dizer que `notFound` significa "não está no livro" e que uma
  queda isolada perde o pedido; ensinam a não gravar resultado com lista não vazia.
- Fora: o evento `ChapterUnavailable`, aproveitar na etapa C o capítulo que falhou na B, e o capítulo
  entregue vazio por tipo errado na sondagem (os dois últimos vão para PENDENCIAS).

## Entrega

Um PR por issue, na ordem #35, #40, #39, depois da 0.2.5. Em cada um: teste que falha antes, conserto,
regressão nos vizinhos, `public_usage_test`, guias en e pt-BR, CHANGELOG, format, analyze e instruções
(limite +0,5% por caso). Casos de teste: `.superpowers/release-0.3.0/levantamento-35-39-40.md`.
