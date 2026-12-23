# Galley — Rolagem que mostra o texto conforme fica pronto (0.3.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Na rolagem, mostrar o texto assim que a posição de leitura está montada, sem esperar o capítulo inteiro (#134, #115), em 2 PRs.

**Architecture:** O fluxo sem páginas informa a altura assentada e entrega os itens uma vez; um cortador com estado os põe nas faixas; o paginador publica as faixas inteiras. A vista ganha o capítulo parcial (começo exato, resto estimado) e o agendador, uma fase para o resto do capítulo.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec [R]:** `docs/superpowers/specs/2026-12-23-galley-030-rolagem-progressiva-design.md`. O executor lê a seção indicada em cada task; o plano não a repete.

Protótipo e sondas: `.superpowers/release-0.3.0/inv-134/`. O protótipo é referência de onde mexer, **não** ponto de partida: 10 dos 17 testes que ele quebra são defeito dele ([R] §9). Linhas: `origin/main` em b00d16f4, relativas a `lib/src/features/`.

**Não começar antes da aprovação do desenho pelo usuário.**

## Mapa dos PRs

| PR | Branch | Pode começar | Arquivos de produção | Tamanho (estimado) | Modelo |
|---|---|---|---|---|---|
| R1 layout | `feat/030-rolagem-layout` | depois da #39, do 2 (#127) e do 3 | `layout/domain/{block_layout,book_paginator,memory_window}.dart`, novo `layout/domain/strip_cutter.dart`, `benchmark/lib/src/suites/layout_suites.dart` | ~550 linhas + ~700 de teste | opus |
| R2 leitor | `feat/030-rolagem-progressiva` | depois do R1 e do 7; antes do 4 | `layout/domain/book_paginator.dart`, `reader/domain/{scroll_extent,layout_scheduler}.dart`, `reader/presentation/{reader_session,scroll/galley_scroll_view}.dart` | ~350 linhas + ~800 de teste | opus |

- **R1 nunca corre junto** de quem toca `block_layout.dart` (9b, #133, 6a).
- **R1 não muda nada para o leitor:** `BookPaginator(progressiveScroll: false)` é o padrão. O R2 liga e **remove** a opção.
- Merge só com OK do usuário, um por vez.

## Global Constraints

Valem as do plano `2026-12-23-galley-030-ampliar-e-sp8.md`, com estas diferenças:

- **Instruções:** no máximo **+0,3%** por caso, novo ou antigo (o CI barra em +0,5%).
- **Fechamento F1–F7** igual, com **F3 obrigatório nos dois PRs** e também em modo rolagem (Task R1.5).
- **Faixa publicada é imutável:** a mesma instância de `PageContent` até sair da memória.
- **Nada depende do orçamento:** o resultado é igual com qualquer tamanho de fatia.
- Sem API pública nova. Se aparecer uma necessidade, parar e perguntar.

## Review Focus

1. Item que cai numa faixa já publicada → R1.1, R1.2, R1.5.
2. Parágrafo solto da memória que o fluxo ou uma faixa aberta ainda usa → R1.4.
3. Fim provisório tratado como fim (posição, repouso, `isLastPage`, `BookEndReached`, progresso 1) → R2.3.
4. Texto visível que se move sem o leitor rolar → R2.2.
5. Erro interno com faixas na tela → R2.5.
6. Arremesso: o resto do capítulo tomando a vez da pintura ou do vizinho → R2.1.

---

## PR R1 — Layout em partes ([R] §§1, 2, 6)

**Vizinhos:** `test/features/layout/domain/{reading_modes,book_paginator,book_paginator_positions,chunk_invariance,float_layout,float_fuzz,extreme_styles,conservation,memory_window_batch,chapter_cache,recolor,sliced_paginator,tall_inline_block,table_layout}_test.dart`

### Task R1.0: Benchmark, primeiro commit

**Files:** Modify `benchmark/lib/src/suites/layout_suites.dart:420`, `benchmark/test/suites_layout_test.dart`, `benchmark/README.md`

- [ ] **Step 1:** Dois `PreparedBench`, com capítulo de 800 parágrafos em `ReadingMode.scroll` e os passos simulados de `layout/steps-4ms`: `layout/scroll-chapter-800` (até completar) e `layout/scroll-first-window` (até `LayoutStep.targetReady` no começo). Só API que a base já tem.
- [ ] **Step 2:** o teste das suítes conhece os dois ids → PASS.
- [ ] **Step 3: Commit** `test(benchmark): casos de rolagem num capítulo longo`. Fica **sozinho e primeiro**. No F4 deste PR a base é este commit, não o `merge-base`.

### Task R1.1: Limite de subida e altura assentada

**Files:** Modify `layout/domain/block_layout.dart` (`FlowLayouter`, `_resolve` `:1616`, `_intoPageV` `:1188`, `_tryPlaceFloat` `:3488`, `_placeBlockFragment`, `shift()` `:4664`, `_closeBlock`); Create `test/features/layout/domain/settled_flow_test.dart`

**Interfaces:**
- Consumes: `riseLimit` (altura da tela; `infinity` = desligado), passado por `_makeFlow` só na rolagem.
- Produces: `double get settledY`, com as barreiras de [R] §1, sem descontar a folga da altura.

- [ ] **Step 1: Testes que falham.** Um por linha da tabela de [R] §1. A cada unidade do fluxo, guardar `settledY`; no fim, nenhum item posto depois daquele ponto começa acima dele:

| Caso | Esperado |
|---|---|
| Margem `-300px`, tela de 600 | posição igual à de hoje |
| Margem `-5000px` depois de 10 telas | sobe 600 px; um `layout.contentLimited` |
| 50 blocos vazios de `overflow:hidden` com `margin-top:-100px` | a soma respeita o limite |
| Float com margem interna `-3000px`; célula; `inline-block`; os três aninhados | nada acima de `settledY` |
| `<li>` só com imagens, 5 telas | `settledY` ≤ topo do item até ele fechar |
| Caixa com `border-radius:9999px` | barreira até altura ≥ 2 × largura |
| Caixa com borda lateral `dashed` | barreira até fechar; com `solid`, não (controle) |
| Só borda de cima `dashed` | não é barreira |
| Texto ao lado de float de 10 telas | `settledY` segue o texto |

  E a invariância: as mesmas posições com `chunkChars` 1, 7, 200 e 6.000.
- [ ] **Step 2:** `flutter test -j 2 test/features/layout/domain/settled_flow_test.dart` → FAIL.
- [ ] **Step 3: Implementar.** `_high` = maior `_rootCtx.y`, atualizado em `_resolve` e na leitura de `settledY`. O teto de `_intoPageV` e dos pontos listados passa a ser um só: `_pageTop` com páginas; `max(_pageTop, _high − riseLimit)` sem. `_Ctx` ganha `rise`, atualizado em `_resolve` e ao embutir (`max(rise, riseDoFilho − dy)`). Barreiras: lista das caixas abertas da raiz com marcador pendente, raio ou borda lateral tracejada; consulta O(barreiras abertas), sem varrer `_stack` a cada unidade.
- [ ] **Step 4:** → PASS. Vizinhos → PASS **sem mudar nenhum**.
- [ ] **Step 5: Commit** `feat(layout): o fluxo sem páginas informa a altura assentada`.

### Task R1.2: Cortador com estado

**Files:** Create `layout/domain/strip_cutter.dart`, `test/features/layout/domain/strip_cutter_test.dart`; Modify `layout/domain/book_paginator.dart` (`_strips` `:2037` sai; `_addScroll`, `_deliverReplayed` e `_runSimple` usam o cortador)

**Interfaces:**
```dart
final class StripCutter {
  StripCutter({required double stripHeight, required LayoutRect clip, required int styleEpoch});
  int get published;
  void add(int order, PaintItem item, MeasuredParagraph? paragraph, ParagraphSource? source);
  void addPosition(PositionSpan span, MeasuredParagraph? paragraph);
  List<PageContent> takeUntil(double y, List<(int order, BoxDecorationItem item)> open);
  List<PageContent> finish(double extent);
}
```

- [ ] **Step 1: Testes que falham.** `finish` direto igual ao `_strips` de hoje, em: linha cortada na borda, imagem de 3 faixas, caixa de 3 faixas, marcador na borda, item além do fim, capítulo vazio, posição sem parágrafo. `takeUntil` em cada altura possível + `finish` = `finish` direto, campo a campo. Caixa aberta entra **antes** dos filhos na ordem de pintura e com altura além do pé da faixa. Item numa faixa publicada → `AssertionError`.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar, levando os casos de `_strips` **como estiverem na main**, inclusive o `TableRegionItem` do PR 3. Marcadores esperam as linhas até a altura fechada. Cada item é visitado uma vez.
- [ ] **Step 4:** → PASS; `reading_modes_test.dart` → PASS sem mudança.
- [ ] **Step 5: Commit** `refactor(layout): corte das faixas numa passada com estado`.

### Task R1.3: Entrega em partes e publicação

**Files:** Modify `layout/domain/block_layout.dart` (`_emitPage`, `_finish` `:489`), `layout/domain/book_paginator.dart` (`_runUnits` `:1742`, `_addScroll` `:1864`, `_window` `:1170`, `scrollStripHeightOf` `:524`); Create `test/features/layout/domain/progressive_scroll_test.dart`

**Interfaces:** Produces, em `FlowLayouter`, `drainSettled(StripCutter)`; em `BookPaginator`, `progressiveScroll` (padrão `false`) e `({int strips, double extent})? partialScrollOf(int spine)`.

- [ ] **Step 1: Testes que falham**, com `progressiveScroll: true`:
  - medições até `targetReady` no começo: iguais com 300, 800, 1.600 e 3.000 parágrafos; no meio, ≤ até o alvo + 6 telas;
  - em `targetReady`: o capítulo **não** está completo, o alvo e as 2 faixas seguintes estão no índice;
  - fatias de 1 unidade, 200 µs, 4 ms e sem limite: `PageIndex`, altura e itens idênticos aos de `progressiveScroll: false`;
  - as faixas publicadas são `identical` às de depois de completar;
  - `X ≥ P + h` em todo ponto; `scrollExtentOf` é `null` até completar; o cache só guarda completo;
  - `progressiveScroll: false`: nada publicado antes do fim (controle).
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3: Implementar.** Publicar quando a unidade faz `settledY − h` passar do pé da próxima faixa: uma comparação por unidade, nada mais. As entradas entregues viram `null` no lugar (os índices reservados continuam válidos) e `_finish` lembra que houve conteúdo. `_window` na rolagem: pronto com `isDetermined` e 2 faixas depois da do alvo, ou completo. Com a janela pronta, `step` não monta mais nada.
- [ ] **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `feat(layout): publica as faixas da rolagem conforme ficam prontas`.

### Task R1.4: Memória

**Files:** Modify `layout/domain/memory_window.dart` (`hold` `:299`), `book_paginator.dart` (`_deliverScroll`); Test `progressive_scroll_test.dart`, `memory_window_batch_test.dart`

**Interfaces:** `memory.holdStrip(int spine, PageContent strip)` e `memory.releaseHold(int spine)`, este ao passar de `kScrollHoldMaxParagraphs`.

- [ ] **Step 1: Testes que falham** ([R] §6): 2.000 parágrafos em partes → vivos iguais aos de hoje no fim, tudo preso; 2.001 e 4.000 → vivos nunca acima de `kScrollHoldMaxParagraphs + 4 × 34`, inclusive **durante** a montagem; parágrafo de 3 telas que atravessa a última faixa pronta não é descartado; visitas ≤ 4 × parágrafos; capítulo largado no meio → 0 vivos. O medidor de teste acusa uso depois do descarte.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar; a faixa aberta do cortador fica presa por `pin(flow, …)`. **Step 4:** → PASS.
- [ ] **Step 5:** rodar os casos 13 a 17 de [R] §9 com `progressiveScroll: true` por parâmetro do grupo → PASS sem mudar expectativa.
- [ ] **Step 6: Commit** `feat(layout): memória das faixas publicadas em partes`.

### Task R1.5: Sorteio, corpus e custo

**Files:** Create `test/features/layout/domain/progressive_scroll_fuzz_test.dart`; Modify `.superpowers/release-0.3.0/corpus_paginas.dart` (não versionado)

- [ ] **Step 1:** Sorteio com semente fixa: capítulos com floats, tabelas, listas, `inline-block`, margens negativas, raios e bordas. Em partes = de uma vez; nenhuma faixa muda. 300 capítulos na suíte normal, 20.000 com a tag `heavy`. Conferir que falha tirando o limite de subida.
- [ ] **Step 2:** Corpus dos 320 livros em rolagem, 340 × 600: geometria igual à da base (limite de subida não age) e em partes = de uma vez, com o hash incluindo raios e bordas. Diferença esperada: nenhuma.
- [ ] **Step 3:** F4. Qualquer caso acima de +0,3%: perfilar antes de seguir.
- [ ] **Step 4: Commit** `test(layout): sorteio da rolagem em partes`. Depois, F1–F7.

**CHANGELOG:** nenhum. **PENDENCIAS:** nada.
**Pronto:** igualdade nos 320 livros, custo na meta, nenhum teste existente alterado.

---

## PR R2 — O leitor mostra o capítulo parcial ([R] §§3–5, 7–9)

**Vizinhos:** `test/features/reader/domain` e, em `test/features/reader/presentation/`, `{galley_scroll_view,scroll_open_mid_section_widget,scroll_repagination_place,scroll_jump_strips_widget,scroll_fling_blank_strips_widget,fling_tap,idle_slices_widget,position_settled,reader_events,highlights,selection_gestures,selection_state,search,spoken,semantics,links,rebuild_budget,continuous_animation_widget}_test.dart`

### Task R2.1: Agendador

**Files:** Modify `reader/domain/layout_scheduler.dart` (`_backgroundSlice` `:425`, `_urgent` fase 4), `reader/presentation/reader_session.dart`; Test `layout_scheduler_test.dart`

**Interfaces:** `LayoutScheduler.demandRest(int? spine, {required bool urgent})`. `chapterDemands` **não muda**.

- [ ] **Step 1: Testes que falham:** com a janela pronta, o resto completa só com `backgroundOnly`, sem fatia ociosa; com o app animando sem parar, também; urgente → completa com `urgentOnly`, depois da pintura da janela e antes dos vizinhos urgentes; capítulo com faixa na tela não é largado ao pedir 2 vizinhos; sem rolagem, nada muda (controle).
- [ ] **Step 2:** → FAIL. **Step 3:** implementar, somando o capítulo ao `keepChapters`. **Step 4:** → PASS; `chapter_demand_test.dart` intacto → PASS.
- [ ] **Step 5: Commit** `feat(reader): fase do agendador para o resto do capítulo na tela`.

### Task R2.2: Altura parcial

**Files:** Modify `reader/domain/scroll_extent.dart`, `scroll/galley_scroll_view.dart` (`countOf` `:126`, `_sync` `:1405`, `_takeJump` `:1481`, layout do sliver `:555-615`); Test `scroll_extent_test.dart`, novo `scroll_partial_chapter_test.dart`

**Interfaces:** `bool setPartial(int spine, double published, double extent)`, `double publishedOf(int spine)`, `takeCorrectionAt(double offset, {double viewport})`.

- [ ] **Step 1: Testes que falham.** Cada linha da tabela de [R] §3, no modelo e, nas que têm tela, no widget: por quadro, o retângulo da linha de cima muda só pelo rolado. Incluir: último capítulo com o topo no fim de `P`; esqueleto no topo com o capítulo seguinte embaixo; capítulo solto e pedido de novo mantém a altura; estimativa nova no meio.
- [ ] **Step 2:** → FAIL. **Step 3:** ligar `progressiveScroll`, tirar a opção e implementar. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(reader): rolagem mostra o capítulo ainda em montagem`.

### Task R2.3: Posição, progresso e fim

**Files:** Modify `scroll/galley_scroll_view.dart` (`_topAt` `:1880`, relatório `:1780-1832`), `reader_session.dart`, `book_paginator.dart` (`_pagesFor`); Test `scroll_partial_chapter_test.dart`

- [ ] **Step 1: Testes que falham.** Um por linha da tabela de [R] §4, com o alvo 5 telas além de `P`. E, no fim provisório do **último** capítulo: `isLastPage` falso, `progress < 1`, `pagesLeftInChapter` `null`, nenhum `PositionSettled`, nenhum `BookEndReached`, `resumePosition` inalterada; ao completar com o fim na tela, `BookEndReached` sai uma vez (controle).
- [ ] **Step 2:** → FAIL. **Step 3:** `_topAt` sem posição exata no esqueleto; `reportRest(endVisible: false)` com capítulo parcial; `_pagesFor` = `max(estimativa, feitas + 1)` se parcial. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `fix(reader): fim provisório do capítulo não conta como fim`.

### Task R2.4: Preferência, giro e abertura (#115, #134)

**Files:** Modify `reader_session.dart` (`_toward`, `_scrollView` `:2081`); Create `test/features/reader/presentation/scroll_first_text_test.dart`

- [ ] **Step 1: Testes que falham.** Quadros até o texto com 300, 800, 1.600 e 3.000 parágrafos: iguais e ≤ 6 no começo (hoje 14/32/62/114), abrindo e trocando margem, fonte e tamanho da tela. Em **todo** quadro da troca, a tela tem o texto antigo inteiro ou o novo inteiro: nunca branco nem esqueleto. Troca com o capítulo parcial; duas trocas seguidas; troca com o topo no esqueleto → volta à última posição exata.
- [ ] **Step 2:** → FAIL. **Step 3:** `_scrollView` numa faixa ainda sem resposta (`unknown`) faz o pedido esperar. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `fix(reader): troca de preferência não espera o capítulo inteiro`.

### Task R2.5: Erro, cancelamento, tema

**Files:** Modify `book_paginator.dart` (`_runUnits` `:1757`, `_release`), `reader_session.dart`; Test `scroll_partial_chapter_test.dart`

- [ ] **Step 1: Testes que falham** ([R] §7): medidor que lança no parágrafo 200, com faixas na tela → texto antigo até o novo, mesma âncora, um diagnóstico; o mesmo sem nada publicado → como hoje; `goTo` longe e volta; tema trocado no meio → cor nova em todas as faixas, mesma posição; `close` no meio → 0 parágrafos vivos.
- [ ] **Step 2:** → FAIL. **Step 3:** o paginador avisa que o capítulo publicado recomeçou; a sessão trata como repaginação. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `fix(reader): erro no meio do capítulo mantém o texto na tela`.

### Task R2.6: Testes que mudam de preparo

- [ ] **Step 1:** Ajustar **só** os 7 casos marcados "muda" em [R] §9 (1, 2, 3, 4, 5, 6 e 12), como descrito lá. No 2, confirmar primeiro a causa, marcada como inferida; se for outra, parar e relatar. No 12, trocar `isComplete(1)` por "publicada e ainda incompleta".
- [ ] **Step 2:** Conferir que cada um ainda pega o defeito original: desfazer à mão a correção que ele guarda → FAIL.
- [ ] **Step 3:** Os outros 10 → PASS sem edição (`git diff` não os mostra).
- [ ] **Step 4: Commit** `test(reader): preparo dos testes com capítulo em montagem`. Depois, F1–F7. No F2, os vizinhos de arremesso rodam 3 vezes.

**CHANGELOG** (`### Fixed`):
- `Fixed scroll mode showing nothing until a whole chapter was laid out. Text now appears as soon as the reading position is ready, however long the chapter is (#134).`
- `Fixed a change of font, margins or screen size in scroll mode waiting for the whole chapter. The previous text stays on screen until the new one is ready (#115).`

**Guias:** em `doc/{en,pt-BR}/reading.md`, uma frase: na rolagem, `pagesLeftInChapter` fica `null` enquanto o capítulo é montado.

**PENDENCIAS:** apagar "Na rolagem, a 1ª faixa só sai no fim do capítulo". Em "Fora da 0.3.0":

> - **Começar a montar o capítulo na posição de leitura** (opção b da #134). Abrir no meio, ou trocar preferência ali,
>   ainda monta tudo o que vem antes: a espera cresce com a distância, na rolagem e nas páginas (#111). Na sonda,
>   4.004 de 4.004 capítulos deram o mesmo resultado a partir de um ponto de corte seguro; 394 não têm nenhum. Pede
>   spec própria: a altura do trecho de cima é estimada e a posição precisa ficar parada quando ele chega.
> - **Fatia de 12 ms na abertura** (opção c): só depois de medir em aparelho. Na sonda, o meio cai de 17 para 7 quadros.
> - **#66** (texto em duas etapas): some desde a 0.2.3 nas sondas; falta conferir em aparelho.
> - **Tabela, float ou `inline-block` que ocupa o capítulo inteiro** ainda aparece só quando pronto.
> - **Subir para um capítulo anterior ainda incompleto:** guardar a distância do fim, não a do começo.

**Pronto:** quadros iguais nos quatro tamanhos, os 10 testes intactos, arremesso sem faixa em branco nova.
