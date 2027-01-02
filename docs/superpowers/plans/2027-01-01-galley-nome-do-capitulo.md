# Galley — Nome do capítulo atual e páginas que faltam nele (0.4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Num arquivo com vários capítulos, `tocEntry` dá o nome do capítulo na tela e `pagesLeftInChapter` conta até o próximo item do sumário.

**Architecture:** O PR 1 faz o worker achar o lugar de cada entrada na primeira leitura do arquivo e mandá-lo com qualquer resposta; a sessão guarda uma tabela, ainda sem uso visível. O PR 2 tira o nome dela. O PR 3 tira a contagem.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2027-01-01-galley-nome-do-capitulo-design.md`.

Linhas de `origin/main` (ba3fec11), relativas a `lib/src/features/reader/`. `sessão` = `presentation/reader_session.dart`; `controller` = `presentation/galley_controller.dart`; `supervisão` = `data/chapter_supervisor.dart`; `pipeline` = `data/chapter_pipeline.dart`. As linhas vão mudar com a saída do `package:xml`: procurar pelo nome.

| PR | Branch | Pode começar | Arquivos de produção | Modelo |
|---|---|---|---|---|
| 1 base | `feat/040-lugares-do-sumario` | depois que o `package:xml` sair da `main` | novos `domain/toc_places.dart` e `domain/toc_table.dart`; pipeline, `data/chapter_worker_protocol.dart`, supervisão, `domain/{chapter_source,estimate_job}.dart`, sessão, controller, `presentation/selection/selection_gestures.dart` | opus |
| 2 nome | `fix/040-nome-do-capitulo` | depois do merge do 1 | sessão, controller, `presentation/search/galley_search.dart`, `domain/reader_state.dart`, exemplo | opus |
| 3 contagem | `fix/040-paginas-que-faltam` | depois do merge do 2 | `domain/toc_table.dart`, sessão, `domain/reader_state.dart` | opus |

**Nada começa antes de o `package:xml` sair da `main`.** Dois motivos: os dois trabalhos mexem na leitura dos capítulos, e a `main` está a 176 bytes do teto do `size` (3.686.224 de 3.686.400).

**Os três saem juntos na 0.4.** Podem entrar na `main` em sequência: correção urgente da 0.3 sai de uma branch a partir da tag `v0.3.0`.

**Não corre junto** de outro PR que mexa na sessão ou no pipeline.

## Global Constraints

Valem as Global Constraints e o fechamento F1–F7 de `2026-12-23-galley-030-ampliar-e-sp8.md`, sem o F3, porque o layout não muda. Em especial:

- **Commits** em pt-BR com acentos, `tipo(escopo): …`, sem atribuição ao Claude nem menção a IA. Implementador não faz push nem abre PR.
- **Testes:** todo defeito tem teste que falha antes; código mexido tem regressão nos vizinhos; teste de "nada acontece" tem controle positivo.
- **Instruções:** no máximo **+0,5%** por caso (F4).
- **Tamanho (F4b), em cada PR:** de `benchmark/`, `dart run tool/bench.dart size --out <pr>/size.json`, na base e no HEAD. O relatório traz os dois números. Acima do teto, para e pergunta.
- **Corridas pesadas** uma por vez, com `flock` na fila do repositório.
- **API pública:** nenhuma assinatura muda e nenhum símbolo novo é exportado. `cd tool/api_surface && dart test` passa sem edição.
- **Camadas:** `domain` em Dart puro. Sem recursão nova sobre o sumário: pilha explícita.
- **Nenhum pedido novo ao worker**, e nenhum capítulo aberto só para achar uma entrada.
- **Livro com uma entrada por arquivo, sem âncora:** os testes atuais passam sem mudança. Um que falhe é regressão até prova em contrário.
- **KOReader:** só a ideia. O código é AGPL e não se copia.

## Review Focus

1. **Arquivo sem página com entrada no sumário:** `pageOf` cai no arquivo seguinte; o nome errado não pode aparecer lá → Tasks 1.3 e 2.1.
2. **Capítulo que derruba o worker duas vezes:** a tabela se completa, e `chapterOf` deixa de dar `null` → Task 1.4.
3. **Troca de fonte no meio do livro:** em páginas, o nome e o número não piscam enquanto a página nova não chega → Tasks 2.1 e 3.1.
4. **Busca cancelada cujo arquivo ainda não tinha sido lido:** os lugares dele não se perdem → Task 1.2.
5. **Sumário hostil, 100 mil entradas numa página:** virar a página não percorre as entradas → Tasks 1.3 e 3.1.
6. **Alça da seleção num arquivo com vários capítulos:** continua a atravessar os títulos → Tasks 1.5 e 3.1.

---

## PR 1 — Os lugares das entradas

**Vizinhos:** `test/features/reader/data`, `test/features/reader/domain`, `test/architecture`, `test/features/reader/presentation/{galley_controller,position_queries,selection_gestures,search,links,reading_cache}_test.dart`

### Task 1.0: O caso de benchmark, antes de tudo

**Files:**
- Modify: `benchmark/lib/src/suites/reading_suites.dart` (junto de `reading/worker-stats-hm`), `benchmark/README.md` (lista de casos), `benchmark/test/suites_reading_test.dart` (o id novo na lista, depois de `reading/worker-stats-hm`)

- [ ] **Step 1:** `reading/worker-stats-toc`: `_workerStats` sobre um EPUB sintético de 8 arquivos, cada um com 64 títulos `<h2 id>` e dois parágrafos depois de cada título, e um `nav` com as 512 entradas, todas com âncora. O livro é montado fora da medição.
- [ ] **Step 2:** de `benchmark/`, `dart run tool/bench.dart instructions --help` confere as opções; `dart test test/suites_reading_test.dart` → PASS.
- [ ] **Step 3: Commit** `bench(reading): estatística de livro com muitas âncoras por arquivo`. Anotar o SHA: é a base da medida da Task 1.6.

### Task 1.1: As funções puras

**Files:**
- Create: `domain/toc_places.dart`, `test/features/reader/domain/toc_places_test.dart`

**Interfaces:**
- Produces:

```dart
/// O sumário em ordem, sem as entradas que não dão nome: as sem link, fora do spine ou sem texto.
final class TocEntries {
  factory TocEntries(List<NavPoint> toc, Map<String, int> spineOfPath);
  NavPoint pointAt(int entry);
  int depthOf(int entry);
  /// As entradas do arquivo [spine], na ordem do sumário; vazia sem nenhuma.
  List<int> entriesOf(int spine);
  /// Os arquivos com entrada, em ordem crescente.
  Int32List get spines;
  /// Alguma entrada de [spine] tem âncora.
  bool hasAnchors(int spine);
}

/// Os lugares de [spine]: pares (nó, entrada) em ordem de nó, um par por lugar.
/// Sem [tree], toda âncora conta como inexistente.
Int32List placeToc(TocEntries toc, int spine, {DocumentTree? tree});
```

- [ ] **Step 1: Testes que falham.** `placeToc`, com a árvore vinda de `parseDocumentBytes`:

| Arquivo e entradas | Pares esperados |
|---|---|
| Três `<h2 id>` com texto; três entradas | Três: a 1ª em 0; as outras nos nós dos `id` |
| `<p>texto</p>` antes do primeiro `<h2 id>` | A 1ª no nó do `id`, não em 0 |
| O mesmo com `<p>&nbsp;</p>`; com `<a id></a>` vazio; com `<hr>`; com `<title>` no `head` | A 1ª em 0 |
| `<img>` antes do primeiro `<h2 id>` | No nó do `id` |
| Entrada sem âncora e entrada `#a`, com texto antes de `a` | 0 e o nó de `a` |
| "Parte I" (nível 0) e "Capítulo 1" (nível 1) em `<a id="p"></a><h2 id="c">`, depois de texto | Um par: o nó de `p`, a primeira âncora, com "Capítulo 1" |
| As duas no mesmo `id` | Um par, com "Capítulo 1" |
| Duas entradas do mesmo nível no mesmo `id` | Um par, com a primeira |
| `<h1 id>Parte I</h1><h2 id>Capítulo 1</h2>` | Dois pares |
| Âncora inexistente e outra válida | Só a válida |
| Todas inexistentes; `tree: null` | Um par em 0, com a mais funda |
| Entradas fora de ordem no sumário | Em ordem de nó |
| `id` no fim, sem nada depois | No nó dele |

  `TocEntries`: entrada sem link, fora do spine ou com nome só de espaços não entra; entrada para o **documento de fallback** de um item entra no arquivo desse item; `hidden` entra; sumário de 64 níveis (`maxNavDepth`) entra inteiro.

  **Trabalho:** `expectScalesLinearly` (`test/support/time_guard.dart`), com âncoras seguidas e sem texto entre elas, `small` 5.000 e `big` 40.000 (razão 8), etiqueta `timing`.
- [ ] **Step 2:** `flutter test test/features/reader/domain/toc_places_test.dart` → FAIL (não compila).
- [ ] **Step 3: Implementar.** Conteúdo: nó de texto com algo além de espaço, `&nbsp;` incluído nos espaços, sem criar string; ou `img`, `image`, `svg`, `math`, `video`, `audio`, `object`, `embed`, `canvas`, `iframe`. O `hr` não conta: 50 arquivos do corpus só têm um antes da primeira âncora. Só dentro do `body`. Entre duas âncoras vizinhas, parar no primeiro conteúdo.
- [ ] **Step 4:** → PASS; `test/architecture` → PASS.
- [ ] **Step 5: Commit** `feat(reader): lugar de cada entrada do sumário no arquivo`.

### Task 1.2: Do worker à fonte

**Files:**
- Modify: pipeline:1286 (`_match`) e :984 (`_spineOf`, para dividir o mapa de caminhos); `data/chapter_worker_protocol.dart:285` (`WorkerReply`) e :381 (`execute`); supervisão:1055 (`_deliver`) e o `dispose`; `domain/chapter_source.dart`
- Modify (falsos que implementam `ChapterSource`): `test/support/reader_fixture.dart:167` (`ProbeChapterSource`). Os outros têm `noSuchMethod` e não mudam
- Test: `chapter_pipeline_test.dart`, `chapter_source_contract.dart`, `in_process_chapter_source_test.dart`

**Interfaces:**
- Consumes: `TocEntries`, `placeToc` (1.1).
- Produces:

```dart
/// Os lugares do sumário num arquivo lido (`domain/toc_places.dart`).
typedef TocPlaces = ({int spine, Int32List places});

// WorkerReply
final List<TocPlaces> tocPlaces; // vazia por padrão; `withValue` a mantém

// ChapterSource: síncrono, na resposta que os trouxe, antes de o pedido completar.
Stream<TocPlaces> get tocPlaces;
```

- No pipeline: `List<TocPlaces> takeTocPlaces()`, que `execute` chama como chama `_sink.take()`, também quando o pedido falha. O conjunto dos arquivos já enviados é do pipeline.

- [ ] **Step 1: Testes que falham.**
  - `stats(0)` num arquivo com três entradas: os lugares vêm na resposta, com `spine` 0. Pedir `chapter(0)` depois: vazia. Trocar o estilo e pedir de novo: vazia.
  - Arquivo sem entrada: vazia. Controle: o arquivo vizinho, com entrada, não.
  - `noteFragment` do arquivo 0 cuja nota está no arquivo 1, ainda não lido: vêm os lugares do **1**, com esse número.
  - No contrato, nas duas fontes: quando o `Future` de `chapter(0)` completa, `tocPlaces` já emitiu o arquivo 0.
  - **Busca cancelada** com o pedido em voo: o pedido falha com `BookClosedException` e os lugares saem mesmo assim (Review Focus 4).
  - Worker derrubado e recriado: os lugares saem de novo, iguais.
- [ ] **Step 2:** `flutter test test/features/reader/data` → FAIL.
- [ ] **Step 3: Implementar.** Em `_deliver`, emitir junto dos diagnósticos, antes de olhar o erro e o tipo do pedido. Controlador de stream `broadcast(sync: true)`, como `_readings`. O sumário é agrupado uma vez por pipeline, só quando a primeira leitura precisa dele. Em `_match`, um arquivo já enviado ou sem entrada sai antes de qualquer trabalho.
- [ ] **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `feat(reader): worker manda o lugar das entradas do sumário com a resposta`.

### Task 1.3: A tabela

**Files:**
- Create: `domain/toc_table.dart`, `test/features/reader/domain/toc_table_test.dart`

**Interfaces:**
- Consumes: `TocEntries`, `placeToc` (1.1).
- Produces:

```dart
/// A página local de um lugar no arquivo dele, ou `null` enquanto não se sabe.
typedef PageOfPlace = int? Function(DocumentPosition place);

/// Até quantos lugares por arquivo as páginas são olhadas uma a uma.
const int kScannedPlaces = 64;

final class TocTable {
  TocTable(TocEntries toc);
  void put(TocPlaces places);
  /// O fim da estatística: o que falta vai para o começo do arquivo dele. `true`, uma vez só, se alguma
  /// resposta deixou de ser `null` desde a abertura: por [put] ou agora.
  bool finish();
  /// A última entrada com lugar até [p]; `null` antes da primeira, e num arquivo por ler que tenha âncora.
  NavPoint? entryAt(DocumentPosition p);
  /// A primeira entrada de [spine], na ordem do texto, cuja página está em `[first, last]`.
  NavPoint? entryStartingIn(int spine, int first, int last, PageOfPlace pageOf);
}
```

- [ ] **Step 1: Testes que falham.**

| Estado | Consulta | Esperado |
|---|---|---|
| Arquivo 0 com lugares 0, 40 e 80 | `entryAt` nos nós 0, 39, 40 e 200 | 1ª, 1ª, 2ª, 3ª |
| Arquivo 1 sem entrada | `entryAt` nele | A 3ª do arquivo 0 |
| Primeira entrada no nó 10 do arquivo 2 | `entryAt` no arquivo 0 e no nó 9 do 2 | `null` nos dois |
| Arquivo 3 por ler, entradas sem âncora | `entryAt` nele | A mais funda |
| Arquivo 3 por ler, com âncora | `entryAt` nele | `null`; depois de `finish()`, a mais funda |
| Arquivo 4 sem entrada, herda do 3 por ler | `entryAt` no 4 | A última do 3 na ordem do sumário |
| `finish()` e depois `put` do 3 | `entryAt` nele | O lugar real |
| `put` de todos os arquivos com âncora, depois `finish()` | | `true`: foram os `put` que responderam |
| Segundo `finish()`; livro sem âncoras | | `false` |
| Páginas 5, 5 e 6 | `entryStartingIn(0, 5, 5)` e `(0, 7, 7)` | A 1ª; `null` |
| Linha de tabela com duas células altas: páginas 0, 0, 1, 2, 0, 0, 1, 2 | `entryStartingIn(0, 1, 1)` e `(0, 2, 2)` | A 3ª e a 4ª, da primeira célula |
| `pageOf` dá `null` para as duas últimas | `entryStartingIn` na página da 1ª | A 1ª |

  **Sumário hostil:** 100 mil lugares na página 5, com `pageOf` que conta chamadas: `entryStartingIn` faz no máximo 40. Com 64 lugares, no máximo 64 (Review Focus 5).
- [ ] **Step 2:** `flutter test test/features/reader/domain/toc_table_test.dart` → FAIL.
- [ ] **Step 3: Implementar** com busca binária sobre `spines` e sobre os pares em `entryAt`. Por página, até `kScannedPlaces` lugares no arquivo, olhar todos: a página pode descer de um lugar para o seguinte (células lado a lado, floats). Acima disso, busca binária, que nesses casos pode errar o nome. `null` de `pageOf` conta como "depois".
- [ ] **Step 4:** → PASS. **Step 5: Commit** `feat(reader): tabela dos lugares do sumário`.

### Task 1.4: A sessão guarda a tabela

**Files:**
- Modify: sessão (construtor e `dispose`); `domain/estimate_job.dart:225` (`_gather`); controller:630 (`EstimateJob`)
- Test: `estimate_job_test.dart`, novo `test/features/reader/presentation/toc_entry_test.dart`

**Interfaces:**
- Consumes: `ChapterSource.tocPlaces` (1.2), `TocTable` (1.3).
- Produces: `EstimateJob(..., void Function()? onStatsDone)`, chamado no fim de uma coleta que não foi superada nem falhou, antes de `_apply`. `ReaderSession.tocStatsDone()` chama `finish()`. **Sem aviso aos ouvintes neste PR.** `@visibleForTesting TocTable get tocTable`.
- `_deepestTocEntries` e o nome publicado **ainda não mudam**.

- [ ] **Step 1: Testes que falham.**
  - `onStatsDone` sai uma vez por coleta; não sai da coleta superada por `restart(recollectStats: true)`, e sai da nova; não sai com o worker fechado.
  - Livro de 3 arquivos com âncoras, aberto com `ControllerHarness`: depois de `drain`, `tocTable.entryAt` responde nos três.
  - **Arquivo que derruba o worker:** com `raw: true`, derrubar duas vezes com um pedido do arquivo 1 em voo (`crashForTest(duringRequest: true)`). Depois de `drain`, `entryAt` no arquivo 1 dá a entrada dele (Review Focus 2). O mesmo com um arquivo acima do teto do `ZipLimits`.
  - **Nada visível:** num livro com âncoras, o número de avisos do controller, da abertura até `drain`, é o medido na base antes da mudança e fixado no teste. Controle: a tabela responde.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. A sessão assina `tocPlaces` no construtor, antes do primeiro pedido de capítulo.
- [ ] **Step 4:** → PASS; vizinhos → PASS, sem mudar teste.
- [ ] **Step 5: Commit** `feat(reader): a sessão guarda os lugares do sumário`.

### Task 1.5: A seleção deixa de usar a contagem

**Files:**
- Modify: sessão; `presentation/selection/selection_gestures.dart:396`
- Test: `selection_gestures_test.dart`, junto de "última página do capítulo: não vira"

**Interfaces:**
- Produces: `bool get atFileEnd` na sessão: a vista mostra a última página do arquivo, com ele todo paginado. Mesmo valor de `pagesLeftInChapter == 0` de hoje.

- [ ] **Step 1: Teste de guarda.** Arquivo de 4 páginas com uma entrada do sumário começando na 3ª. Arrastar a alça até a borda na 2ª página e esperar: vira para a 3ª, e a seleção continua. Na 4ª: não vira. **Ele passa já hoje**: protege do PR 3. Para provar que serve, trocar à mão a condição por "a próxima página tem outra entrada" → FAIL; desfazer.
- [ ] **Step 2: Implementar** e rodar `selection_gestures_test.dart` → PASS.
- [ ] **Step 3: Commit** `refactor(reader): alça na borda usa o fim do arquivo`.

### Task 1.6: Medida e fechamento

- [ ] **Step 1:** F1, F2 e o F4 comum.
- [ ] **Step 2:** o caso novo não existe na base do F4. Medir à parte: `dart run tool/bench.dart instructions --base <SHA da Task 1.0> --head HEAD --bench reading/worker-stats-toc --bench reading/worker-stats-hm --counter perf` → ≤ +0,5% nos dois. Depois do rebase, usar o SHA novo. Acima disso, parar e mostrar ao controlador.
- [ ] **Step 3:** F4b, F6 e F7. Sem CHANGELOG: nada visível.

---

## PR 2 — O nome

**Vizinhos:** `test/features/reader/presentation`, `test/features/reader/domain/{reader_state,search_types}_test.dart`, `test/api`, `test/docs`, `example/test`

**Livro dos testes** (`toc_entry_test.dart`): `tocBook(...)`, acrescentado a `test/support/reader_fixture.dart`, monta arquivos com corpo livre e um `nav` livre. Base: a prova `provas/prova_toc_test.dart` em `.superpowers/release-0.4.0`.

### Task 2.1: O nome na tela

**Files:**
- Modify: sessão:3721 (`_computeState`), :1344 (`chapterOf`), :3787 (`_deepestTocEntries` sai)
- Test: `toc_entry_test.dart`

**Interfaces:**
- Consumes: `TocTable.entryAt`, `entryStartingIn` (1.3).
- Produces, na sessão:
  - `ReaderChapter chapterAtPosition(DocumentPosition p)`: o arquivo de `p` e `entryAt(p)`; `chapterAt` e o estado passam a usá-la. `chapterOf(int spine)` **fica** até a Task 2.3, que tira os dois usos restantes (controller:1540 e `search_test.dart:902`).
  - Uma consulta privada da página local de um lugar: `index.localPageOf`, só com `index.isComplete` ou `index.isDetermined`; senão, `null`. É a condição de `BookPaginator.pageOf`, sem ir ao arquivo seguinte quando o do lugar não tem página. Nunca `localPageOf` sem a condição: ele devolve a última página pronta.
  - O aviso da tabela: `tocStatsDone()` guarda o resultado de `finish()`, e a publicação que `_apply` já provoca (`estimatesChanged` → `_publish`) avisa os ouvintes se o estado não mudou, no mesmo ramo de `becameKnown`.

- [ ] **Step 1: Testes que falham**, pelo nome em `state.chapter?.tocEntry?.label`:

| Caso | Esperado |
|---|---|
| Três capítulos de 60 linhas num arquivo; `next()` até o fim | O nome muda na página em que cada um começa. Hoje: "Capítulo 1" em todas |
| Capítulo 2 começa no meio da página | "Capítulo 2" nessa página |
| "Parte I" e "Capítulo 1" na mesma página, com texto entre eles | "Parte I"; na seguinte, "Capítulo 1" |
| Arquivo sem entrada; texto antes da primeira entrada do arquivo | O nome do arquivo anterior |
| Abrir nele com `at:`, antes da estatística | O mesmo nome, já na primeira publicação com página |
| Páginas antes da primeira entrada do livro | `null` |
| **Arquivo 1 vazio, ou só `display:none`, com entrada; arquivo 2 com entrada no começo** | Na 1ª página do 2, a entrada do 2, nunca a do 1 |
| O mesmo, com o arquivo 2 sem entrada | A entrada do 1, herdada |
| Arquivo 1 vazio com entrada; arquivo 2 com texto e, na mesma página, um capítulo | O capítulo do 2 |
| Lado a lado, com um capítulo começando só na página da direita | O nome dele |
| Rolagem: título a meia tela | O nome anterior; muda quando a linha dele chega ao topo |
| Entrada para o documento de fallback | O nome dela |
| Linha de tabela com duas células altas, quatro capítulos em cada | Em cada página, o primeiro da primeira célula que começa nela; sem nenhum, o da posição |

  **Repaginação (Review Focus 3):** em páginas e lado a lado, trocar a letra; em todo estado publicado até a página nova, o nome é o de antes. Na rolagem, rolar as faixas antigas durante a espera até outro capítulo: o nome acompanha `position`.

  **Aviso:** livro com âncoras, estatística retida e depois solta: um aviso só, o mesmo que já sai quando `progressOf` passa a responder, e nele `chapterOf` já dá o nome. O número de avisos é o de hoje. Controle: antes dele, `chapterOf` dá `tocEntry` nulo.
- [ ] **Step 2:** `flutter test test/features/reader/presentation/toc_entry_test.dart` → FAIL.
- [ ] **Step 3: Implementar.** Em páginas, `entryStartingIn` com a primeira e a última página da vista; sem nenhuma, `entryAt` do começo da vista. Na rolagem, só `entryAt` da posição publicada. Em páginas, com a página da tela de outra geração ou a sessão em pausa, o capítulo publicado não é refeito. Sem cache: são poucas consultas por publicação. O custo é medido na Task 2.5.
- [ ] **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `fix(reader): nome do capítulo certo quando o arquivo tem vários`.

### Task 2.2: A entrada tocada

**Files:**
- Modify: controller:1644 (`goToTocEntry`); sessão (`request`, `_Request`, `_commit`, `_toward`, e o ramo `refine` de `focusScroll`)
- Test: `toc_entry_test.dart`

**Interfaces:**
- Produces: `ReaderSession.request(..., {double alignment = 0, NavPoint? tocEntry})`. A entrada viaja no `_Request` e só vai para a sessão, com o destino, no pouso (`_commit` ou o atalho da mesma página em `_toward`). Ela vale enquanto `_anchor` for esse destino.

| O que pousa | A entrada guardada |
|---|---|
| Salto do sumário, sem virada somada | A dele |
| Qualquer outro salto (`goTo`, `goToSpine`, busca, fala fora da vista), mesmo para o mesmo destino | Apagada |
| Salto do sumário com `next()` somado antes do pouso (`delta != 0`) | Apagada |
| Virada | Fica, mas não vale: a âncora é outra. É o que deixa a virada desfeita devolvê-la |
| Repaginação (pedido sem origem) | Fica |

- [ ] **Step 1: Testes que falham**, com "A" e "B" começando na mesma página:

| Depois de `goToTocEntry(B)` | Nome |
|---|---|
| Nada | "B" |
| Com a página já na tela | "B", com um aviso aos ouvintes e sem `PageChanged` |
| Duas entradas no mesmo `id`, tocando a segunda | A segunda |
| Âncora inexistente num arquivo com outra válida | A tocada |
| Letra, margem, modo e giro, ida e volta | "B" |
| `viewSettled()`, `next()`, `viewSettled()`, `previous()`: a virada assentou | "A" |
| `viewSettled()`, `next()`, `previous()`: a virada foi desfeita | "B", com `resumePosition` no destino |
| `next()` antes de o salto pousar | O da página em que pousa |
| `goToSpine` para o mesmo destino, com "A" e "B" no mesmo lugar e sem âncora | A da regra, não a tocada |
| Rolagem: rolar uma linha | O da regra da rolagem |
| `goTo` para outro lugar e volta à página | "A" |
| Enquanto o salto espera | O de antes |
| `goToTocEntry(A)` depois | "A" |

  Na `ControllerHarness`, sem vista, quem chama `viewSettled()` é o teste (como `_settle` em `position_settled_test`). Com `GalleyReader`, é a vista: não chamar. Virada por gesto desfeita: um teste de widget, com a vista paginada.

  **`refine`:** na rolagem, um salto que pousa antes de o texto da faixa chegar; quando a âncora passa para o texto da linha, o nome continua "B". Nos dois casos: com o salto já assentado e ainda não.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. No ramo `refine` de `focusScroll`, o destino guardado vai para `place` **sempre** que a âncora vai, fora do `if (_anchor == _lastSettled)`.
- [ ] **Step 4:** → PASS; `scroll_target_test`, `scroll_held_line_test`, `position_settled_test` → PASS sem edição.
- [ ] **Step 5: Commit** `fix(reader): entrada tocada no sumário dá o nome até o leitor se mexer`.

### Task 2.3: `chapterOf` e busca

**Files:**
- Modify: `presentation/search/galley_search.dart:156` e `:185`; controller:1540; sessão:1344 (`chapterOf(int)` sai)
- Test: `position_queries_test.dart`, `search_test.dart` (:902 passa a `session.chapterAtPosition(p)`)

**Interfaces:**
- Consumes: `chapterAtPosition` (2.1).
- Produces: `startSearch(..., required ReaderChapter Function(DocumentPosition position) chapterOf)`, chamada com o começo de cada resultado.

- [ ] **Step 1: Testes que falham.**
  - `chapterOf` no alto da página em que o capítulo 2 começa: "Capítulo 1", com `state.chapter` em "Capítulo 2".
  - Antes da estatística: arquivo por ler com âncora → capítulo com `tocEntry` nulo; sem âncora → o nome. Depois: o nome nos dois.
  - Três resultados em três capítulos do mesmo arquivo: três nomes, e `hits[0].chapter != hits[1].chapter`. Dois no mesmo capítulo: iguais.
  - **Busca antes do fim da estatística** (`stats` retida, como em `position_queries_test`): os nomes já saem certos.
  - "nenhuma das duas navega… ou pede ao worker": passa sem edição, com um livro de âncoras acrescentado.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `fix(reader): chapterOf e busca com o capítulo do trecho`.

### Task 2.4: Exemplo, guias e CHANGELOG

**Files:**
- Modify: `example/lib/features/reader/presentation/toc_sheet.dart` e teste novo em `example/test`; `doc/{en,pt-BR}/{reading,reading-position,search}.md`; `doc/snippets/reading.dart`; dartdoc de `tocEntry` e `ReaderState.chapter` (`domain/reader_state.dart`), `chapterOf` e `goToTocEntry`; `CHANGELOG.md`; `docs/PENDENCIAS.md`

- [ ] **Step 1: Teste do exemplo que falha:** abrir o sumário no capítulo 3 → só a linha dele tem `selected: true`, e está visível numa lista de 60 entradas.
- [ ] **Step 2:** marcar com `identical(entry, controller.value.chapter?.tocEntry)` e abrir a lista nela.
- [ ] **Step 3: Guias:** como marcar a entrada atual; `chapterOf` é o capítulo do texto exato e pode ser o anterior ao da tela; `tocEntry` nulo logo depois de abrir; `spineIndex` para saber se o arquivo mudou e para agrupar resultados de busca por arquivo. Sincronizar com `tool/docs/sync_snippets.dart`.
- [ ] **Step 4:** `flutter test test/docs test/api`; em `example/`, `flutter test` → PASS.
- [ ] **Step 5: Commit** `docs: nome do capítulo no exemplo, nos guias e no CHANGELOG`. Depois, a Task 2.5.

**CHANGELOG** (`## Unreleased`):
- `### Fixed`: `Fixed the chapter name staying the same through a whole file in books that put several chapters in one file, as most Project Gutenberg books do. ReaderState.chapter, chapterOf and search results now give the table-of-contents entry of the place: in paged modes, the first one that starts on the page, or else the last one passed; in scroll mode, the last one that reached the top of the screen. After goToTocEntry it is the entry asked for, until the reader moves. A file with no entry keeps the previous one.`
- `### Changed`: `ReaderChapter.tocEntry now changes inside a file, and its path can be of an earlier file. Compare spineIndex to know whether the file changed. It is null before the first entry of the book and, from chapterOf, can be null for a moment after opening. chapterOf(value.position!) can differ from value.chapter when a chapter starts in the middle of the page. SearchHit.chapter is no longer equal for every result in a file: group by spineIndex to group by file.`

**PENDENCIAS:** sai da linha "Navegação" a parte do `tocEntry` e da lista de `NavPoint` a "entrada atual". Entra: `goToTocEntry` ainda vai ao worker com o lugar já conhecido; link do texto para um capítulo não vale como entrada tocada.

### Task 2.5: Medida e fechamento

- [ ] **Step 1:** medir o nome sem cache, com um teste descartável no PC: tempo de 10.000 publicações num arquivo de 64 entradas, antes e depois do PR, três corridas de cada. Anotar a diferença por publicação. Acima de 20 µs, parar e mostrar ao controlador: é o sinal de que o cache faz falta.
- [ ] **Step 2:** F1, F2, F4, F4b, F6 e F7.

---

## PR 3 — As páginas que faltam

**Vizinhos:** os do PR 2, com atenção a `book_end_test`, `scroll_partial_chapter_test`, `scroll_target_test` e `selection_gestures_test`, que leem `pagesLeftInChapter`.

### Task 3.1: A conta

**Files:**
- Modify: `domain/toc_table.dart`; sessão:3721 (`_computeState`)
- Test: `toc_table_test.dart`, novo `test/features/reader/presentation/pages_left_test.dart`

**Interfaces:**
- Produces, em `TocTable`:

```dart
/// Onde começa a primeira entrada depois da vista: com [after], depois dessa posição (rolagem); senão,
/// a da menor página depois de [last]. `known: false` se ela está num arquivo por ler. Sem entrada, `place` nulo.
({DocumentPosition? place, bool known}) nextStart(int spine, int last, PageOfPlace pageOf, {DocumentPosition? after});
```

- Na sessão, `int? _pagesLeft()`: soma o resto do arquivo da **última** página da vista (`_view.last`; na rolagem, a vista pode começar num arquivo e acabar no seguinte), os do meio e a página local do próximo lugar. Lugar no começo do arquivo: 0 páginas nele, sem esperar a paginação. Arquivo sem página dá 0 sem regra própria, porque a página é local. Parcela desconhecida: `null`. Nunca negativo. Com `TocEntries.spines` vazio, até o fim do arquivo, como hoje.
- **A página do próximo lugar só vale com o arquivo dele todo paginado** (`index.isComplete`). Com ele em andamento, `isDetermined` não basta: numa linha de tabela com duas células altas, a sonda viu o 3º e o 4º títulos dados na página 0 e depois nas páginas 1 e 2.

- [ ] **Step 1: Testes que falham.**

| Caso | `pagesLeftInChapter` |
|---|---|
| Três capítulos num arquivo; cada página | Até a página antes do próximo. Hoje: até o fim do arquivo |
| Última página antes do capítulo 2 | 0 |
| Capítulo dividido em três arquivos | Atravessa os três; `null` enquanto um do meio não está paginado |
| Próximo arquivo por ler, entrada com âncora | `null`; depois de lido, o número |
| Próximo arquivo por paginar, entrada no começo dele | O número |
| Próximo arquivo por paginar, texto antes da entrada | `null` até ele terminar |
| Arquivo ainda em paginação, próxima entrada já posta | `null`, como hoje; o número quando ele termina |
| Linha de tabela com duas células altas (títulos nas páginas 0, 1, 0, 3) | Na página 0: 0, não 2. Durante a paginação: `null`, nunca um número que depois muda |
| Rolagem com o fim do arquivo 0 e o começo do 1 na tela | Contado a partir da última faixa, a do arquivo 1 |
| Próxima entrada num arquivo **sem página** | Até o fim do arquivo anterior a ele |
| Última entrada do livro | Até o fim do livro; `null` até estar todo paginado |
| Antes da primeira entrada | Até ela |
| Livro sem sumário | Até o fim do arquivo, como hoje |
| Lado a lado, próxima na página da direita da vista seguinte | 1, e a virada seguinte já muda o nome |
| Rolagem, próximo título já na tela | 0 |

  **Invariante**, em páginas e lado a lado, num livro sorteado (semente fixa) de 12 arquivos com páginas e de 0 a 5 entradas, com floats e tabelas: com número conhecido, zero **se, e só se,** uma entrada começa na **página** seguinte à última da vista, ou o livro acaba. Contada por página, e não por vista, vale também lado a lado. O teste acha as páginas das entradas por conta própria, percorrendo todas, e não pela `TocTable`. A entrada tocada não entra: muda o nome, não a contagem.

  **Repaginação (Review Focus 3):** em páginas, trocar a letra: o número fica o de antes até a página nova. Na rolagem, com as faixas antigas: fica o de antes, e vira `null` se o nome muda nessa espera.

  **Sumário hostil (Review Focus 5):** `nextStart` com 100 mil lugares na página da vista: no máximo 40 consultas.

  **Seleção (Review Focus 6):** o teste de guarda da Task 1.5 passa.
- [ ] **Step 2:** `flutter test test/features/reader/domain/toc_table_test.dart test/features/reader/presentation/pages_left_test.dart` → FAIL.
- [ ] **Step 3: Implementar**, com a mesma regra de `kScannedPlaces`. Sem cache.
- [ ] **Step 4:** → PASS; vizinhos → PASS. Um teste atual que mude de número tem de ser de livro com arquivo sem entrada; anotar qual e por quê.
- [ ] **Step 5: Commit** `fix(reader): páginas que faltam contam até o próximo item do sumário`.

### Task 3.2: Guias e fechamento

**Files:**
- Modify: dartdoc de `pagesLeftInChapter` (campo e lista da classe); `doc/{en,pt-BR}/reading.md`; `CHANGELOG.md`

- [ ] **Step 1:** dartdoc e guia: até o próximo item do sumário, de qualquer nível; 0 quer dizer que uma entrada começa na próxima página; quando é `null`; sem sumário, até o fim do arquivo; na rolagem, precisão de uma tela.
- [ ] **Step 2:** `flutter test test/docs test/api` → PASS.
- [ ] **Step 3: Commit** `docs: páginas que faltam até o próximo item do sumário`. Depois, F1, F2, F4, F4b, F6 e F7.

**CHANGELOG** (`### Changed`): `ReaderState.pagesLeftInChapter now counts the pages before the next table-of-contents entry, of any level, instead of the end of the file: 0 means that an entry starts on the next page, or that the book ends. It can go past the end of a file when the next one has no entry, and the last entry counts to the end of the book. It is null while any of those pages is not known. In a book without a table of contents it still counts to the end of the file.`

## Antes do lançamento da 0.4

- [ ] Os três PRs na `main`. Sem o 3, a 0.4 não sai com o 2.
- [ ] Em aparelho: um livro do Gutenberg e um com um capítulo por arquivo, em páginas e na rolagem. O nome, a contagem e a marca no sumário do exemplo.

## Não verificado

- Nada foi prototipado. O custo em instruções e o tamanho são previsões.
- **Provado por sonda** (tela de 448 × 624, medidor falso): numa linha com duas células altas, as páginas dos títulos são 0, 0, 1, 2, 0, 0, 1, 2; com float, 0, 1, 2, 3, 0, 0, 1, 2. Nos 320 livros, 1 par de lugares vizinhos em 10.640 desce de página (141 → 138), e o arquivo com mais lugares tem 60: todos ficam abaixo de `kScannedPlaces`.
- Acima de 64 lugares num arquivo com células ou floats assim, o nome e a contagem podem errar. Não há caso no corpus.
- O nome, com o arquivo ainda em paginação dentro de uma linha dessas, pode errar até ele terminar.
- Quais testes atuais mudam de número no PR 3.
- As opções do `bench.dart` foram tiradas do plano da 0.3.0 e do README, não executadas.
