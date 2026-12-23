# Galley — Ampliar imagem e tabela, e recorte do SP8 (0.3.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Abrir imagem e tabela por toque duplo, com a tabela pronta para ampliar, e mostrar como a editora fez quatro casos hoje errados (conteúdo fora da tela, contadores, atributos do HTML e `%` de coluna), em 13 PRs da 0.3.0.

**Architecture:** O layout grava na página a região das tabelas que vale a pena ampliar; um reconhecedor próprio espera o segundo toque só sobre o alvo e a sessão emite o evento. `GalleyTableView` divide com o `GalleyNoteView` a base de layout em fatias. O SP8 entra no estilo (cascata, cálculo, texto gerado) e na resolução de larguras da tabela.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (CI em 3.47.5). Sem dependência nova.

**Specs** (o executor lê a seção indicada em cada PR; o plano não a repete):
- **[A]** `docs/superpowers/specs/2026-12-23-galley-030-ampliar-imagem-tabela-design.md`
- **[B]** `docs/superpowers/specs/2026-12-23-galley-030-sp8-recorte-design.md`

Medições e sondas: `.superpowers/release-0.3.0/viabilidade-eventos-sp8.md`. Linhas de código: `origin/main` em 5b8187b5, relativas a `lib/src/features/`.

## Mapa dos PRs

| PR | Branch | Onda | Pode começar | Arquivos de produção que toca | Modelo |
|---|---|---|---|---|---|
| 1 fora da tela | `fix/030-fora-da-tela` | 1 | **hoje**, de `origin/main` | `style/domain/value_computer.dart` | sonnet; revisão opus |
| 2 #127 | `fix/127-celula-alta` | 1 | **hoje** | `layout/domain/block_layout.dart` | opus |
| 8 contadores | `feat/030-contadores` | 1 | **hoje** | `style/domain/{restyle,css_value,counters,counter_text}.dart`, `style/data/property_parser.dart`, `layout/domain/box_builder.dart` | opus |
| 9a alinhamento e letra | `feat/030-atributos-alinhamento` | 1 | **hoje** | `style/domain/cascade.dart`, `style/data/{style_document,presentational_hints}.dart` | opus |
| 3 região da tabela | `feat/030-regiao-tabela` | 2 | depois do 2 e do 8 | `layout/domain/{paint_items,table_layout,block_layout,box_builder,box_tree,book_paginator,conservation}.dart`, `reading/domain/page_semantics.dart`, `reader/presentation/{page_store,painting/page_painter,scroll/strip_skeleton,note/galley_note_view}.dart` | opus |
| 7 fim do livro | `feat/030-fim-do-livro` | 2 | depois da **#39** | `reader/presentation/{reader_session,reader_events,galley_paged_view}.dart`, `scroll/galley_scroll_view.dart` | sonnet; revisão opus |
| 5 base comum da nota | `refactor/030-base-fragmento` | 3 | depois do 3 e da **#39** | `reader/presentation/{galley_controller,note/galley_note_view}.dart`, novo `fragment/` | opus |
| 9b borda e tamanho | `feat/030-atributos-tamanho` | 3 | depois do 3 e do 9a | `style/…` do 9a, `layout/domain/block_layout.dart` (imagem) | opus |
| 4 gesto e imagem | `feat/030-toque-duplo` | 4 | depois do 3, do 5 e do 7 | `reader/presentation/{galley_reader,galley_controller,galley_paged_view,reader_session,content_taps,reader_events}.dart`, `scroll/galley_scroll_view.dart`, `page/galley_page.dart`, novo `activation/`, `reading/domain/page_semantics.dart` | opus |
| 10 `%` de coluna | `feat/030-porcentagem-tabela` | 4 | depois do 9b | `layout/domain/table_layout.dart` | opus |
| #133 `inline-block` alto | `fix/133-inline-block-celula` | própria | depois do 3 e do 9b | `layout/domain/block_layout.dart` | opus |
| 6a vista da tabela | `feat/030-vista-tabela` | 5 | depois do 5, 10, #133 e da **#40** | `reader/domain/chapter_source.dart`, `reader/data/*`, `reader/presentation/{galley_controller.dart,fragment/,table/}`, `layout/domain/{table_layout,block_layout,layout_config}.dart` | opus |
| 6b evento da tabela | `feat/030-evento-tabela` | 6 | depois do 4 e do 6a | os do 4, `reader/presentation/table/`, exemplo, guias | opus |

- **Dentro da mesma onda, nenhum par toca o mesmo arquivo de produção.** CHANGELOG, PENDENCIAS, `lib/galley.dart` e `tool/api_surface/test/public_surface_test.dart` conflitam sempre: são linhas acrescentadas, resolver no rebase.
- **A #133 é uma onda própria,** pela mesma regra: nunca junto de quem toca `block_layout.dart` (2, 3, 9b, 6a). Pode correr ao lado do 4 e do 10.
- O 5 vem antes do 4: os dois mudam `galley_controller.dart`. O 7 subiu para a onda 2: só depende da #39, e assim o 4 parte dele em `reader_session.dart`.
- O PR 3 e a #39 mexem em trechos diferentes de `book_paginator.dart`: quem entrar depois resolve no rebase.
- **A numeração é a das specs, não a ordem.** O 6 vem por último, depois do 10: os dois mexem em `table_layout.dart`, e a vista já nasce repartindo os `%`.
- Merge só com OK do usuário, um por vez. Worktree por PR, da raiz do repo: `git fetch origin && git worktree add .worktrees/<nome> -b <branch> origin/main`.

## Global Constraints

- **Desligado por padrão, custo zero:** sem `doubleTapTargets`, nenhum reconhecedor é registrado e nenhum toque espera.
- **Instruções:** no máximo **+0,5%** por caso. Capítulo sem o recurso: nada além do ruído.
- **Valores fixos:** 48 px (menor imagem-alvo); 1,5 (razão da tabela-alvo); 2,5 (teto da vista, em telas); −900 px (fora da tela); 1.000 caracteres (texto de `counters()`); tabela-alvo com ≥ 2 linhas e ≥ 2 colunas e link em menos da metade das linhas.
- **Sem recursão** sobre conteúdo do livro (layout, estilo): pilha explícita.
- **Camadas:** `style` não importa `layout`; `reading` não importa `reader`; domínio em Dart puro. `test/architecture/layering_test.dart` confere.
- **Erros:** nenhuma exceção nova. Valor de livro inválido é ignorado, sem lançar.
- **API pública:** dartdoc em inglês, `export` com `show` em `lib/galley.dart`, símbolo novo em `_required` de `tool/api_surface/test/public_surface_test.dart`, uso em `test/api/public_usage_test.dart`, linha no CHANGELOG. Membro interno leva `@internal`.
- **Documentação:** `doc/en` e `doc/pt-BR` no mesmo commit; trechos em `doc/snippets/*.dart`, sincronizados por `tool/docs/sync_snippets.dart`.
- **Testes:** todo defeito tem teste que falha antes; código mexido tem regressão nos vizinhos; teste de "nada acontece" tem controle positivo. Textos dos testes são inventados, nunca de livro.
- **Repo:** commits em pt-BR com acentos, `tipo(escopo): …`, sem Co-Authored-By nem menção a IA, sem `--no-verify`, `git stash`, `pkill` nem force-push. Implementador não faz push nem abre PR.
- **Máquina:** `flutter test -j 2` enquanto a carga estiver alta.

### Fechamento padrão (F1–F7), em todo PR

- [ ] **F1.** `git fetch origin && git rebase origin/main`.
- [ ] **F2.** `flutter analyze` → `No issues found!`; `dart format --set-exit-if-changed lib test` → 0; os **Vizinhos** do capítulo → PASS; `flutter test --exclude-tags heavy,golden,timing` → PASS; `cd tool/api_surface && dart test` → PASS.
- [ ] **F3. (só PRs 1, 2, 3, 8, 9a, 9b, 10 e #133)** Corpus antes e depois, em 340 × 600: páginas por capítulo **e posição do texto na página** (hash dos retângulos) dos 320 livros de `/home/eduardo8006/Documentos/projetos/galley/.corpus-cache/{dl,pg-wide}` (fica na raiz do repo, não na worktree). Todo capítulo que muda, em qualquer das duas colunas, está na lista esperada do capítulo; outro qualquer é defeito. Script: `/home/eduardo8006/Documentos/projetos/galley/.superpowers/release-0.3.0/corpus_paginas.dart`, entregue pelo autor do PR 1 (Task 1.2); os demais esperam por ele só neste passo.
- [ ] **F4. (controlador, um PR por vez)** de `benchmark/`: `dart run tool/bench.dart instructions --base $(git merge-base origin/main HEAD) --head HEAD --counter perf --out <pr>/instr.json --report <pr>/instr.md` → nenhuma regressão > 0,5%. Acima disso, só com aceite do usuário.
- [ ] **F5.** CHANGELOG (inglês, `## Unreleased`, texto dado no capítulo) e `docs/PENDENCIAS.md`. Commit `docs: CHANGELOG e pendências de <tema>`.
- [ ] **F6.** Relatório ao controlador, até 12 linhas: commits, teste que falhava, medição, dúvidas.
- [ ] **F7. (controlador)** Revisão, PR curto, CI verde, OK do usuário, merge.

**Pronto** quer dizer: F1–F6 feitos, revisão sem achado aberto e o critério do capítulo atendido.

## Review Focus

1. **Seleção começada por toque longo sobre a tabela-alvo:** o reconhecedor não pode roubar o toque longo → Task 4.2.
2. **`doubleTapTargets` trocado com o livro aberto, no meio da espera ou do capítulo:** nenhum toque perdido, nenhum evento do alvo removido, mesma posição de leitura → Task 4.2.
3. **`GalleyTableView` aberta e o app troca de livro ou descarta o controller:** `placeholder`, sem exceção, fragmento devolvido → Task 6a.3.
4. **Duas vistas da mesma tabela ao mesmo tempo** (transição de rota): fechar uma não apaga a outra → Task 6a.3.
5. **Livro hostil:** `colspan="1000"` com `%`, `counter-increment: a 2147483647`, `border="99999999"`, `width="99999999999"` → Tasks 8.2, 9b.1, 10.1.

---

## PR 1 — Conteúdo fora da tela ([B] §1)

**Vizinhos:** `test/features/style test/features/reading/domain test/features/layout/domain/box_builder_test.dart test/features/layout/domain/layout_snapshot_test.dart`

### Task 1.1: A regra no cálculo do estilo

**Files:**
- Modify: `style/domain/value_computer.dart:94` (`compute`), `:200` (`_fixUp`)
- Test: `test/features/style/domain/value_computer_test.dart`

**Interfaces:**
- Produces: `const double kOffscreenThreshold = -900;`. Nenhuma assinatura pública muda.

- [ ] **Step 1: Testes que falham.** Um grupo `fora da tela`, com `styleCss('<p id="a">x</p>', css: 'p{…}')` e o `display` calculado de `p`:

| CSS de `p` | `display` |
|---|---|
| `position:absolute;left:-999em` | `none` |
| `position:absolute;left:-9999px` | `none` |
| `position:absolute;top:-900px` | `none` |
| `position:absolute;left:-899px` | não `none` |
| `position:absolute;left:-2em` | não `none` |
| `position:relative;left:-9999px` | não `none` |
| `position:fixed;left:-9999px` | não `none` |
| `position:absolute;left:-300vw` | não `none` |
| `position:absolute;left:-400%` | não `none` |

E a escala do leitor, com `ValueComputer.compute(..., fontScale: s)` para `s` em 0,5, 1 e 3: `left:-50em` nunca é `none`; `left:-60em` é sempre `none`. Repetir com `rem`.

- [ ] **Step 2:** `flutter test test/features/style/domain/value_computer_test.dart --plain-name 'fora da tela'` → FAIL nas linhas `none`.
- [ ] **Step 3: Implementar.** Em `compute`, com o `CssLengthSpec` declarado de `left` e `top`: `px + (em × fontSize + ex × 0,5 × fontSize + rem × rem) ÷ fontScale`; `vw`, `vh` e `%` não somam. Se `position` é `absolute` e um dos dois ≤ `kOffscreenThreshold`, `display` vira `none`, depois da blocagem do `_fixUp`.
- [ ] **Step 4:** o comando → PASS.
- [ ] **Step 5: Commit** `fix(style): conteúdo jogado para fora da tela fica escondido`.

### Task 1.2: Efeito no livro e script do corpus

**Files:**
- Create: `.superpowers/release-0.3.0/corpus_paginas.dart` (não versionado)
- Test: `test/features/reading/domain/hidden_notes_coverage_test.dart`, `test/features/reader/presentation/galley_controller_test.dart`

- [ ] **Step 1: Testes** (passam com a Task 1.1; conferir que falham sem ela). Livro: `<h2 id="t" style="position:absolute;left:-999em">Oculto</h2><p>Visível</p>`.
  - O texto de leitura do capítulo não contém `Oculto`; a busca por `Oculto` tem 0 resultados; por `Visível`, 1 (controle).
  - `goTo` para `ch0.xhtml#t` pousa na página de `Visível`, sem erro.
  - `DocumentPosition` salva no nó de `Oculto` abre o livro na mesma página.
  - A semântica da página não tem `Oculto`.
- [ ] **Step 2: Script.** `dart` com entrada `<pasta> <saída.tsv>`: uma linha `livro<TAB>capítulo<TAB>páginas<TAB>hash das posições<TAB>hash da geometria` (retângulos do texto, das caixas e das imagens, arredondados a 0,01 px), com índice no lugar do título. Livro ilegível é pulado. Comparar com `diff`.
- [ ] **Step 3:** F3: só mudam capítulos dos 3 livros do Standard Ebooks. Conferir à mão os três.
- [ ] **Step 4: Commit** `test(reader): conteúdo escondido some da busca, da fala e da semântica`. Depois, F1–F7.

**CHANGELOG** (`### Fixed`): `Fixed text that a book moves far off screen (as in position: absolute; left: -999em) being shown on the page. It is hidden, as in a browser, and is also left out of search, speech and screen readers.`
**PENDENCIAS:** o leitor de tela perde o título de colofão e imprint; os casos não pegos ([B] §1). **Guias:** nenhum.
**Pronto:** os 3 livros mudam e nenhum outro.

---

## PR 2 — #127: célula alta com float ou tabela dentro ([A] "#127")

**Vizinhos:** `test/features/layout` inteiro e, uma vez no fim, `flutter test --tags heavy test/features/layout`.

### Task 2.1: Nada se perde

**Files:**
- Modify: `layout/domain/block_layout.dart:2654` (`_sliceEntry`), `:2746` (`_rawItems`), `:7492` (`_CellSlicer`), `:7770` (`_Embed`)
- Create: `test/features/layout/domain/tall_cell_embed_test.dart`

**Interfaces:**
- Produces: `_rawItems` desce em `_Embed` mais alto que a página; `_sliceEntry` devolve um `_Embed` recortado na faixa. Os PRs 3 e 9b partem daqui.

- [ ] **Step 1: Testes que falham.** Com `paginate(c.document, c.styled, width: 100, height: h)`, `h` em 200 e 600, `body{margin:0}` e 120 palavras `w000`…`w119`:

```dart
/// Palavras de [r] que não estão em nenhuma página.
Set<String> missingWords(TestChapter c, PaginatedChapter r) {
  final t = c.document.tree;
  final seen = <String>{
    for (final page in r.pages)
      for (final p in page.positions)
        if (p.end > p.start && t.kindOf(p.node) == NodeKind.text)
          ...t.textOf(p.node).substring(p.start, p.end).trim().split(' '),
  };
  return {for (var i = 0; i < 120; i++) 'w${'$i'.padLeft(3, '0')}'}
      .difference(seen);
}
```

  Casos: os dois HTML da issue #127; float com texto ao lado; tabela aninhada em dois níveis; float dentro de float na célula. Em todos: `missingWords` vazio, nenhum `layout.oversizedContent`, `conservationOf(...).exceptions` vazio.
- [ ] **Step 2:** `flutter test test/features/layout/domain/tall_cell_embed_test.dart` → FAIL (109/88 e 98/58 palavras).
- [ ] **Step 3: Implementar.** Pilha explícita. Embutido que cabe na página continua indivisível, com os mesmos cortes de hoje.
- [ ] **Step 4:** → PASS; vizinhos → PASS. Corrigir teste antigo que fixe a perda só depois de confirmar que ele descrevia o defeito.
- [ ] **Step 5: Commit** `fix(layout): célula alta com float ou tabela dentro continua na página seguinte (#127)`.

### Task 2.2: Moldura, fatias e custo

**Files:** os da 2.1; Modify `test/features/layout/domain/chunk_invariance_test.dart`, `fragmentation_fuzz_test.dart`

- [ ] **Step 1: Testes que falham.**
  - Tabela aninhada com `border:1px solid` e fundo, em 3 páginas: `BoxDecorationItem` dela em todas; borda de cima só na primeira e de baixo só na última.
  - Os casos da 2.1 com `chunkChars` em 100, 700, 1500 e 6000: posições idênticas às do layout inteiro. A issue diz que hoje diferem: **achar a causa com superpowers:systematic-debugging antes de mexer**.
  - Custo: a célula com 1.200 e com 12.000 palavras num float; `work` cresce no máximo 12×.
- [ ] **Step 2:** rodar → FAIL. **Step 3:** implementar; o recorte usa a fila do `_CellSlicer`, uma entrada por vez. **Step 4:** → PASS.
- [ ] **Step 5:** acrescentar aos geradores dos dois fuzz a célula com float e com tabela aninhada altos. → PASS com as sementes atuais.
- [ ] **Step 6: Commit** `fix(layout): moldura e fatias da tabela aninhada em célula partida`. Depois, F1–F7.

**CHANGELOG** (`### Fixed`): `Fixed a table cell taller than the page losing text when it contains a float or a nested table: the content now continues on the next page (#127).`
**PENDENCIAS:** tirar os casos resolvidos; o `inline-block` aponta para a #133.
**Pronto:** 0 palavras perdidas; o F3 só mostra capítulos com `layout.oversizedContent` antes.

---

## PR 3 — Região da tabela e nó da imagem ([A] "O que é alvo", "Região da tabela")

**Vizinhos:** `test/features/layout test/features/reading/domain/page_semantics_test.dart test/features/reader/presentation/{page_store,strip_skeleton,page_painter,galley_note_view}_test.dart`

### Task 3.1: Largura natural e critério

**Files:**
- Modify: `layout/domain/table_layout.dart:645` (perto de `intrinsicWidths`), `:691`, `:1495`; `layout/domain/box_tree.dart:176` (`TableBox.presentational`); `layout/domain/box_builder.dart`
- Test: `test/features/layout/domain/table_layout_test.dart`

**Interfaces:**
- Produces, em `TableLayouter`: `double get naturalWidth` (soma dos máximos sem larguras declaradas + bordas, padding e espaços **declarados**, não os que `resolveWidths` e `_limitInsets` já reduziram); `double get minContentWidth` (já existe). Em `TableGeometry`: `double? enlargeableWidth`, a largura natural se a tabela é alvo, senão `null`; `bool squeezed`.

- [ ] **Step 1: Testes que falham** (medidor falso, 8 px por caractere, folha `_css`):
  - `<td width>` por CSS `td{width:50px}` com 40 caracteres em uma linha possível: `naturalWidth` ≥ 320, não 50.
  - Alvo: 2×2 com razão 1,51 → sim; 1,49 → `null`; espremida com razão 1,2 → sim.
  - Não alvo: 1×3, 3×1, `role="presentation"`, `role="none"`, `table-layout:fixed` com `width:100px`.
  - Não alvo: link em ao menos metade das linhas (`TableBox.mostlyLinks`; regra em [A] "O que é alvo"). Sumário → `null`; metade exata → `null`; dados com um ou outro link, espremida ou não → sim. `rowspan`, cabeçalho e aninhada como na spec.
  - `border-spacing:60px` em área de 200 px: `naturalWidth` conta os 60 px inteiros, embora o layout os reduza; o mesmo com `padding` de célula reduzido.
  - Custo, com contador `@visibleForTesting` de passadas de `_bounds`: tabela sem nenhuma largura declarada → **uma**, a de hoje; com `td{width:50px}` → no máximo uma a mais; 1×3 e `presentational` → nenhuma a mais.
- [ ] **Step 2:** rodar → FAIL. **Step 3:** implementar. `role` vem da árvore, em `box_builder.dart`. Sair cedo se há menos de 2×2, se é `presentational` ou `fixed`. Se `_bounds(declared: true)` não achou largura em célula nem em `<col>`, somar o `_colMax` guardado: é o mesmo valor. Só nas outras chamar `_bounds(declared: false)`, com os recuos declarados. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(layout): largura natural da tabela e critério de tabela que ganha ao ampliar`.

### Task 3.2: A região na página

**Files:**
- Modify: `layout/domain/paint_items.dart`; `block_layout.dart:5937`, `:6218` e os pontos da tabela de [A] "Região da tabela"; `book_paginator.dart:2141`; `reader/presentation/{page_store.dart:656, painting/page_painter.dart:212, note/galley_note_view.dart:149}`; `reading/domain/page_semantics.dart`; `layout/domain/conservation.dart`
- Create: `test/features/layout/domain/table_region_test.dart`

**Interfaces:**
- Produces:

```dart
/// Região de uma tabela que vale ampliar; não pinta nada.
final class TableRegionItem extends PaintItem {
  const TableRegionItem({
    required this.node,
    required this.rect,
    required this.naturalWidth,
    required this.squeezed,
  });
  final int node;
  final LayoutRect rect; // com a legenda; recortado na página ou na faixa
  final double naturalWidth;
  final bool squeezed;
}
// ImageItem: `required int node`.
```

- [ ] **Step 1: Refazer a busca** por `default`, `case _` e `is ImageItem` sobre itens em `lib/`; pôr no relatório a lista e o que cada um faz. A tabela de [A] é o ponto de partida.
- [ ] **Step 2: Testes que falham.** Um por linha da tabela de [A], com o resultado escrito nela, mais: tabela sem borda, com margem, em float, com legenda (`rect` cobre a legenda), aninhada (cada alvo com a sua). Em rolagem, tabela que cruza duas faixas: os dois retângulos somam a altura dela. `ImageItem.node` é o elemento `img`, inclusive depois das faixas.
- [ ] **Step 3:** rodar → FAIL. **Step 4:** implementar. **Step 5:** → PASS; vizinhos → PASS.
- [ ] **Step 6: Guarda.** F3 → **nenhum** capítulo muda.
- [ ] **Step 7: Commit** `feat(layout): a página guarda a região das tabelas que vale ampliar`.

### Task 3.3: Bench e contagem

**Files:** Modify `benchmark/lib/src/suites/layout_suites.dart` (perto de `:333` e `:436`)

- [ ] **Step 1:** caso novo `layout/tables-many`: 200 tabelas de 8 × 5, sem `width`, texto de 12 a 40 caracteres por célula. O `layout/table-large` atual tem uma tabela só, com `width:100%`. Commit **separado e primeiro** da branch, para a base também ter o caso.
- [ ] **Step 2: F4 deste PR, duas medições.** A base do F4 comum não tem o caso novo e não o compararia. Então, além dele: `--base <commit do caso> --head HEAD --bench layout/tables-many --bench layout/table-large` → ≤ +0,5% nos dois. Depois do rebase do F1, usar o SHA novo do commit do caso.
- [ ] **Step 3:** contar alvos no corpus em 340 px, com as excluídas por motivo, em `.superpowers/release-0.3.0/alvos-tabela.md`. Depois, F1–F7.

**CHANGELOG:** nada (sem efeito visível). **Pronto:** F3 vazio, F4 no limite, contagem entregue ao usuário.

---

## PR 4 — Toque duplo e `ImageActivated` ([A] "API pública", "O que é alvo", "Comportamento")

**Vizinhos:** `test/features/reader/presentation/{fling_tap,content_taps,links,selection_gestures,galley_paged_view,galley_scroll_view,semantics,reader_events,highlights}_test.dart test/api`

### Task 4.1: Achar o alvo

**Files:**
- Create: `reader/presentation/activation/activation_target.dart`; `test/features/reader/presentation/activation_target_test.dart`
- Modify: `reader/presentation/reader_session.dart:1236`

**Interfaces:**
- Produces:

```dart
enum ActivationTarget { image }               // `table` entra no PR 6b

/// O alvo sob um ponto: o nó decide se dois toques são no mesmo.
@internal
final class ActivationHit {
  final ActivationTarget target;
  final int spine;
  final int node;
  final ui.Rect anchorRect;                    // regra de [A], linhas "partida" e "cortado"
}

// ReaderSession
@internal bool hasLinkAt(ui.Offset p);         // a parte "achar" de tapLink, sem ativar
@internal ActivationHit? activationAt(ui.Offset p, Set<ActivationTarget> targets);
@internal void activate(ActivationHit hit, {required InteractionKind via});
```

- [ ] **Step 1: Testes que falham** de `activationAt`: imagem em bloco, em linha, em célula, com moldura, SVG embrulho → alvo; `alt=""`, 47 px, dentro de link, seleção ativa, ilegível → `null`; 48 px e `alt` ausente → alvo. Página dupla: o retângulo é o da página tocada. Rolagem com a imagem cortada no topo: recortado na área do leitor. `hasLinkAt` não emite evento.
- [ ] **Step 2:** rodar → FAIL. **Step 3:** implementar. **Step 4:** → PASS; `links_test.dart` → PASS sem edição.
- [ ] **Step 5: Commit** `feat(reader): acha a imagem sob o toque`.

### Task 4.2: O reconhecedor nas duas vistas

**Files:**
- Create: `reader/presentation/activation/target_double_tap_recognizer.dart`; `test/features/reader/presentation/double_tap_test.dart`
- Modify: `galley_reader.dart` (parâmetro), `galley_paged_view.dart:560-590`, `:713`, `:1113`; `scroll/galley_scroll_view.dart:2003`

**Interfaces:**
- Consumes: `activationAt`, `activate`.
- Produces: `GalleyReader.doubleTapTargets` (assinatura e dartdoc de [A]) e

```dart
@internal
final class TargetDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  TargetDoubleTapRecognizer({required this.hitAt, super.debugOwner});
  /// O alvo no ponto global; `null` recusa o ponteiro. Chamado uma vez por
  /// `down`.
  ActivationHit? Function(ui.Offset globalPosition) hitAt;
  /// Chamado de `onDoubleTap`, que o construtor define: sem nenhum callback,
  /// `isPointerAllowed` do Flutter recusa tudo.
  void Function(ActivationHit hit)? onActivate;
}
```

  A recusa sai do `allowedButtonsFilter` do `super`, preparado em `isPointerAllowed`; recusa também quando há primeiro toque e o alvo é outro nó ou a distância passa de `kDoubleTapSlop`. 
  - **Primeiro toque guardado:** alvo, ponto e ponteiro são da subclasse, porque `_firstTap` é privado. Limpar em `rejectGesture` do ponteiro guardado (por ali passam o fim dos 300 ms, a recusa e o `dispose`) e depois de ativar: no duplo aceito, a arena não chama `rejectGesture`.
  - **Lugar na árvore:** um `RawGestureDetector` **sempre presente**, com `gestures: {}` quando desligado. Pôr e tirar o widget mudaria a profundidade do `Scrollable`, que seria recriado e perderia a rolagem. Na paginada, por dentro do `GestureDetector` de `:1113`. Na rolagem, entre o `GestureDetector` e o `Listener` de `:2028`: o `Listener`, mais fundo, já atualizou `_stoppedFling` quando `hitAt` roda.

- [ ] **Step 1: Testes que falham.** `double_tap_test.dart`, nos dois modos, com relógio (`tester.pump(Duration)`), um teste por linha da tabela "Comportamento" de [A]. Modelo:

```dart
// `openWithImage`: auxiliar do arquivo, no molde do `_Rig` de
// fling_tap_test.dart; `imageRect` vem do `ImageItem` da página.
testWidgets('dois toques no mesmo alvo a mais de 100 px: dois onTap', (t) async {
  final r = await openWithImage(t, width: 400, height: 300, targets: {ActivationTarget.image});
  final c = r.imageRect.center;
  await t.tapAt(c - const Offset(60, 0));
  await t.pump(const Duration(milliseconds: 60));
  await t.tapAt(c + const Offset(60, 0));
  await t.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
  expect(r.taps, hasLength(2));
  expect(r.h.events.whereType<ImageActivated>(), isEmpty);
  expect(t.takeException(), isNull);
});
```

  Mais: 99 px → 1 evento; alvo e depois texto → 2 toques, na ordem, sem asserção; borda com `edgeTaps` → `PageChanged` no mesmo quadro; sem `edgeTaps`, a borda da imagem abre; página que muda durante a espera (chamar `controller.next()`) → 0 `onTap`; seleção por toque longo sobre a imagem funciona; `doubleTapTargets` trocado para `{}` durante a espera → o toque chega e não há evento; toque em A, `pump` de 301 ms, duplo em B → 1 `onTap` e 1 evento, de B; o mesmo com B sendo A, a mais de 100 px do primeiro toque; dois duplos seguidos no mesmo alvo → 2 eventos; dois toques em faixas diferentes da mesma imagem → 1 evento; toque que para o arremesso não é o primeiro de um duplo; RTL em página dupla.
- [ ] **Step 2: Guardas.**
  - Com `{}`: nenhum `RawGestureDetector` da árvore registra `TargetDoubleTapRecognizer`; o `onTap` sobre a imagem vem sem `pump` de tempo.
  - Ligar e desligar no meio do capítulo, nos dois modos: mesma posição de leitura, mesmo `ScrollPosition` (identidade) na rolagem, nenhum `PageChanged` nem `PositionSettled`.
- [ ] **Step 3:** rodar → FAIL. **Step 4:** implementar. O toque que espera guarda os dois valores dele: `_stoppedFling` no `down` e `_swallowTap` no `up`, onde nasce (`_onPointerUp`, `:571`). Lidos só no `_onTapUp`, 300 ms depois, seriam os de outro ponteiro. **Step 5:** → PASS; vizinhos → PASS sem edição.
- [ ] **Step 6: Commit** `feat(reader): toque duplo sobre alvos, sem atraso fora deles`.

### Task 4.3: Evento, bytes e leitor de tela

**Files:**
- Create: `reader/presentation/activation/reader_image.dart`
- Modify: `reader_events.dart`, `reader_session.dart`, `galley_controller.dart` (o `EpubBook` da sessão), `page/galley_page.dart:639`, `scroll/galley_scroll_view.dart:641-690` (a rolagem monta os nós de imagem por conta própria), `reading/domain/page_semantics.dart:105` (`ImagePart` ganha o nó), `lib/galley.dart`
- Test: `reader_events_test.dart`, `semantics_test.dart`, `double_tap_test.dart`

**Interfaces:**
- Produces: `ImageActivated`, `ReaderImage` ([A]); `ReaderImage` tem `@internal final String? bookFingerprint` (de `EpubBook.contentFingerprint`). A impressão é `late final`: lê-la só ao criar o objeto do evento, nunca ao abrir o livro.

- [ ] **Step 1: Testes que falham.** Ordem `ReaderInteraction(tap)` → `ImageActivated`; campos (`href`, `alt`, `naturalSize`, `position` com `href`); `load()` devolve os bytes exatos do arquivo; 0 leituras antes da chamada (`CountingByteSource`); livro fechado antes e durante → `BookClosedException`; `==` igual com outro `load`, diferente com outra impressão. Semântica: imagem com `alt` ganha `SemanticsAction.tap`, que emite `ReaderInteraction(accessibility)` e o evento sem espera; com `{}`, sem ação; sem `alt`, sem nó. Tudo isso nos dois modos.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(reader): evento ImageActivated com os bytes da imagem sob pedido`.

### Task 4.4: Exemplo e guias

**Files:** Create `example/lib/features/reader/presentation/image_viewer_page.dart`; Modify `example/lib/features/reader/presentation/reader_page.dart:80`, `example/test/reader_page_test.dart`, `doc/snippets/reading.dart`, `doc/{en,pt-BR}/reading.md`, `doc/{en,pt-BR}/stability.md` (`ActivationTarget` em "Enums that can grow")

- [ ] **Step 1:** teste do exemplo: toque duplo abre a página; o botão de fechar volta. → FAIL. **Step 2:** implementar com `InteractiveViewer`. → PASS.
- [ ] **Step 3:** seção "Enlarging images and tables" (só imagem por ora): ligar, ouvir, mostrar; os 300 ms; a borda vence; `load()` não passa pelo `GalleyImageDecoder`. Trecho `#docregion image-activated`. `flutter test test/docs` → PASS.
- [ ] **Step 4: Commit** `docs: ampliar imagens no exemplo e nos guias`. Depois, F1–F7.

**CHANGELOG** (`### Added`): `Added GalleyReader.doubleTapTargets: a double tap on an image emits ImageActivated, with the image path, its alternative text, its rectangle and load() for the original bytes. Off by default; when on, only a tap on an image waits for a possible second tap.`
**Pronto:** testes de toque antigos sem edição; F4 no limite. **Falta aparelho:** TalkBack e VoiceOver, antes do release.

---

## PR 5 — Base comum com o `GalleyNoteView` ([A] "`GalleyTableView`", base comum)

**Vizinhos:** `test/features/reader/presentation/{galley_note_view,links,semantics}_test.dart test/api/dispose_timers_test.dart test/features/reader/lifecycle_test.dart`

### Task 5.1: Extrair sem mudar

**Files:**
- Create: `reader/presentation/fragment/fragment_view.dart`, `fragment/fragment_job.dart`
- Modify: `reader/presentation/note/galley_note_view.dart:93-770`, `reader/presentation/galley_controller.dart:180` (`NoteLayoutKit`)

**Interfaces:**
- Muda: `NoteLayoutKit.paginatorFor(ChapterInput input, int spine, LayoutConfig config)`, no lugar do que recebe `NoteFragment`.
- Produces, para o PR 6a (tudo `@internal`):

```dart
/// De onde vem o fragmento e com que largura é montado.
abstract interface class FragmentSource {
  Object get identity;                                  // muda → recarrega
  int get spine;                                        // paleta, links, PageKey, hifenização
  ChapterInput? cached(NoteLayoutKit kit);
  Future<ChapterInput?> load(NoteLayoutKit kit);
  void release(NoteLayoutKit kit);
  LayoutConfig configFor(NoteLayoutKit kit, BoxConstraints constraints, ChapterInput input);
  void onLink(NoteLayoutKit kit, int spine, LinkEntry entry);
}

/// Monta, pinta e dá semântica ao fragmento; tamanho = o do conteúdo.
class FragmentView extends StatefulWidget {
  const FragmentView({super.key, required this.controller, required this.source,
      required this.placeholder});
}
```

- [ ] **Step 1: Guarda.** `galley_note_view_test.dart` verde antes, e o número de testes anotado.
- [ ] **Step 2: Mover** em commits pequenos: (a) `_NoteLayout`, `_NoteJob` e `_NoteShown` para `fragment_job.dart`; (b) o estado para `fragment_view.dart`; (c) `GalleyNoteView` vira um `FragmentSource`. Depois de cada um: vizinhos → PASS **sem editar teste**.
- [ ] **Step 3:** `git diff origin/main -- test` → só acréscimos. O `tool/api_surface` não muda.
- [ ] **Step 4: Commit** `refactor(reader): base comum para mostrar um fragmento do livro`. Depois, F1–F7.

**CHANGELOG:** nada. **Pronto:** nenhum teste editado, F4 sem diferença.

---

## PR 6a — Vista da tabela, sem publicar ([A] "`GalleyTableView`", "Medição")

Nada sai em `lib/galley.dart` nem em `tool/api_surface`: o portão de medição pode mudar a vista por dentro.

**Vizinhos:** `test/features/layout`, `test/features/reader/data` e os do PR 5.

**Encaixe na base comum** (conclusão da revisão do PR 5, provada em protótipo):

- A `FragmentSource` não muda. A fonte da tabela pede o fragmento e mede as células dentro de `load`, em fatias (`kit.scheduler.addUrgentWork`), guarda mínimo e máximo e só então devolve o fragmento. `configFor` só calcula a largura com o que está guardado: mudar a largura não mede de novo.
- Ela guarda o próprio fragmento, então confere em `cached` que ele veio do mesmo `kit` e devolve o que chegar depois de `release`.
- No `NoteLayoutKit` (`galley_controller.dart`) entram três coisas: medir as células e passar as medidas ao layout; um sinal de estilo novo (hoje só o cache de notas sabe que o fragmento venceu); e o texto do diagnóstico de falha, que hoje diz "note".

### Task 6a.1: O fragmento da tabela no worker

**Files:**
- Modify: `reader/domain/chapter_source.dart:157`, `reader/data/{chapter_pipeline.dart:460, chapter_worker_protocol.dart:82 e :397, chapter_supervisor.dart:428, in_process_chapter_source.dart}`, `test/support/reader_fixture.dart` (`ProbeChapterSource`)
- Test: `test/features/reader/data/chapter_source_contract.dart` (vale para as duas fontes)

**Interfaces:**
- Produces: `Future<ChapterInput?> tableFragment(int spine, int tableElement)` em `ChapterSource`: caixas só da tabela (`BoxFragment(root: tableElement)`), estilo e paleta do capítulo, `styleEpoch` própria; `null` se o nó não é `table`.

- [ ] **Step 1: Testes que falham** no contrato: tabela simples; aninhada (só a pedida); nó que não é tabela, nó fora da faixa → `null`; `spine` inválido → `InvalidPositionException`; `restyle` no meio; queda do worker durante o pedido → mesmo tratamento de `noteFragment`; fonte descartada → `BookClosedException`.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar no molde de `noteFragment`. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(reader): fragmento de tabela no worker`.

### Task 6a.2: Largura da vista

**Files:**
- Create: `reader/presentation/table/table_width.dart`; `test/features/reader/presentation/table_width_test.dart`
- Modify: `layout/domain/table_layout.dart`, `block_layout.dart` (repassa o modo), `layout_config.dart`

**Interfaces:**
- Produces: `double tableViewWidth({required double page, required double min, required double max, double maxConstraint = double.infinity})` = `min(maxConstraint, max(page, min(max, max(min, 2.5 * page))))`; `TableLayouter(..., bool enlarged = false)`, que vale só para a tabela raiz do fragmento. Com `enlarged`, contam apenas os `%` de coluna e célula; são ignorados as larguras em px delas, `width`, `min-width` e `max-width` da própria tabela (px e `%`), as margens dela e o `table-layout: fixed`, tratado como `auto` (as células são medidas).

- [ ] **Step 1: Testes que falham.** Com `page` 340: `(min 100, max 200)` → 340; `(100, 600)` → 600; `(100, 8010)` → 850; `(1000, 8010)` → 1000; `maxConstraint: 500` com `(100, 600)` → 500. `enlarged`, um teste para cada: `table{width:50%}`, `table{width:200px}`, `table{max-width:50%}` e `table{margin:0 25%}` dão as mesmas colunas que sem a declaração; `table-layout:fixed` com `width:100px` dá as mesmas de `auto`, com as células medidas; coluna `width:50px` ignorada; coluna `40%` numa vista de 600 dá 240 (menos bordas e espaços); tabela aninhada mantém o próprio px.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar; a medida das células corre dentro do `load` da fonte (ver "Encaixe na base comum"), uma célula por unidade, e o layout reaproveita os valores. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(layout): largura natural para a tabela ampliada`.

### Task 6a.3: O widget

**Files:**
- Create: `reader/presentation/table/{galley_table_view,reader_table}.dart`; `test/features/reader/presentation/galley_table_view_test.dart`
- Modify: `fragment/fragment_view.dart` (entra `consumeTaps`: `true` na nota; com `false`, reconhecedor só de link)

**Interfaces:**
- Consumes: `FragmentSource`, `tableFragment`, `tableViewWidth`. O pedido vai por `NoteLayoutKit.source`, sem mudar `reader_session.dart`.
- Produces: `GalleyTableView`, `ReaderTable` ([A]), com `@internal final String? bookFingerprint`.

- [ ] **Step 1: Testes que falham.**
  - Todas as palavras da tabela aparecem, inclusive na de célula alta com float (#127).
  - Largura conforme a Task 6a.2, dentro de `InteractiveViewer(constrained: false)`; muda depois de trocar a fonte.
  - `GestureDetector(onTap:)` do app em volta recebe o toque fora de link; no link, sai `InternalLinkTapped` e o `onTap` do app não (`fromTable` entra no 6b).
  - `placeholder`: antes de pronta, sem livro, controller descartado, livro trocado com a mesma `position`, `ReaderTable` do app com `href` inexistente ou nó que não é tabela; nunca uma exceção.
  - Trocar o tema mantém o conteúdo até o novo ficar pronto.
  - Duas vistas da mesma tabela: fechar uma não devolve o fragmento da outra; fechar as duas devolve (contar `releaseStyleEpoch`).
  - Livro fechado durante o carregamento: `placeholder`, sem exceção solta.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(reader): GalleyTableView mostra a tabela na largura natural`.

### Task 6a.4: Medição, com portão

**Files:** Modify `benchmark/flutter_layout/lib/` (caso `table_view`)

- [ ] **Step 1:** em AOT (`flutter build linux --profile`), com 180×10, 600×3, 1.800×1 e 20×7: tempo até pronta, pior unidade e memória com a vista aberta. Números em `.superpowers/release-0.3.0/vista-tabela.md`.
- [ ] **Step 2: Portão de [A].** Unidade acima de 16 ms, ou memória demais na tabela de 1.800 linhas → montar só as faixas visíveis (Task 6a.3) antes do merge. Fragmento do capítulo inteiro mais pesado que a própria vista → mandar só a subárvore (Task 6a.1). O 6b só começa com o portão respondido.
- [ ] **Step 3: Commit** `test(bench): vista da tabela em AOT`. Depois, F1–F7.

**CHANGELOG:** nada (interno). **Pronto:** portão respondido com números; a vista de 3 livros conferida a olho, em imagem.

---

## PR 6b — `TableActivated`, links e guias ([A])

**Vizinhos:** os dos PRs 4 e 6a.

### Task 6b.1: Evento, origem dos links e leitor de tela

**Files:** Modify `activation/activation_target.dart` (`table`), `reader_events.dart` (`TableActivated`; `fromTable` em `NoteTapped`, `InternalLinkTapped`, `ExternalLinkTapped`), `reader_session.dart`, `galley_reader.dart` (`tableSemanticLabel`), `page/galley_page.dart`, `scroll/galley_scroll_view.dart`, `reading/domain/page_semantics.dart`, `table/galley_table_view.dart` (passa `fromTable: true`), `lib/galley.dart`

- [ ] **Step 1: Testes que falham.** `activationAt` com tabela: link em célula → `null`; imagem em célula → a imagem, se pedida, senão a tabela; aninhada → a de fora que é alvo; de diagramação por fora → a de dentro; partida em página dupla → o retângulo da página tocada. `fromTable` padrão `false` e em `==`; `true` nos três eventos de link saídos da vista. `ReaderTable`: `==` depois de trocar a fonte e de reabrir o mesmo livro; diferente com outro livro de mesmo `href` e nó. Semântica: rótulo pela legenda, por `tableSemanticLabel`, pelo começo do texto; ação sem espera; com o alvo desligado, nenhum nó.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `feat(reader): evento TableActivated`.

### Task 6b.2: Exemplo e guias

**Files:** Create `example/lib/features/reader/presentation/table_viewer_page.dart`; Modify os arquivos de documentação da Task 4.4, `doc/{en,pt-BR}/performance.md` (os números da Task 6a.4)

- [ ] **Step 1:** exemplo e teste como na 4.4, com toque duplo para ampliar dentro da página. Guia: tabela, `fromTable`, o que não há na vista (seleção, busca, destaques), o link que espera se o app usa `onDoubleTap`.
- [ ] **Step 2: Commit** `docs: ampliar tabelas no exemplo e nos guias`. Depois, F1–F7.

**CHANGELOG** (`### Added`): `Added TableActivated and GalleyTableView: a double tap on a table that is squeezed or wraps on the page can open it at its natural width, with the book's formatting and links. The app provides the screen around it, zoom and the close button.` e `Added fromTable to NoteTapped, InternalLinkTapped and ExternalLinkTapped.`
**PENDENCIAS** ("Fora da 0.3.0"): seleção, busca e destaques na vista; tabela `fixed` não é alvo.
**Pronto:** toque duplo, vista, links e fechar funcionando no exemplo, nos dois modos.

---

## PR 7 — `BookEndReached` ([A] "`BookEndReached` e `LinkLongPressed`")

**Vizinhos:** `test/features/reader/presentation/{position_settled,reader_events,galley_controller,scroll_repagination_place}_test.dart`

### Task 7.1: O evento

**Files:** Modify `reader_events.dart`, `reader_session.dart` (`_publish`, `:2058`), `galley_paged_view.dart:461`, `scroll/galley_scroll_view.dart:1795-1832`, `lib/galley.dart`; Create `test/features/reader/presentation/book_end_test.dart`; Modify `doc/snippets/reading.dart`, `doc/{en,pt-BR}/reading.md`

**Interfaces:** Produces `BookEndReached({required PageChangeOrigin origin})` e, em `ReaderSession`, `@internal void reportRest({required bool atRest, required bool endVisible})` e `noteUserMove(origin)`.

**Três pontos que o código de hoje não dá de graça:**
- **`restore` na abertura.** `viewSettled` não serve: na abertura, `_moveOrigin` fica `null` e `_lastSettled` já é a âncora, e ele sai cedo. A conferência do fim é um método à parte, sem essas saídas, e a origem é a do último movimento do fim (`_endOrigin ?? _openOrigin`), um registro separado: inclui a fala na mesma página e a rolagem que não troca a linha do topo, e não muda o `PositionSettled`.
- **Repouso nos dois modos.** O evento sai com a vista em repouso, depois do `PositionSettled`. A paginada chama `reportRest` no mesmo lugar em que chama `viewSettled`, com `endVisible: true`; a rolagem, em **todo** relatório com o topo exato, com `atRest` falso enquanto rola ou a pausa do repouso não acabou.
- **Sem leitor na tela, nada sai.** Só `reportRest` confere o fim (nunca `_publish`): o capítulo que completa muda o estado, e a vista montada informa de novo.

- [ ] **Step 1: Testes que falham**, nos dois modos: chegar por gesto → 1 evento, `origin` `gesture`, depois do `PageChanged`; voltar e chegar de novo → nenhum; capítulo seguinte vazio que só completa depois da virada → sai quando completa; fonte menor que leva à última página → sai; virada desfeita → nenhum; reabrir no fim → `restore`, sem nenhum movimento; rolagem parada que chega ao fim só por fonte menor, ou porque o capítulo seguinte vazio completou → sai, sem gesto; livro vazio → nenhum; livro de uma página → 1; rolagem com o topo na última faixa e o fim fora da tela → nenhum até o fim aparecer; outro livro no mesmo controller → sai de novo.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar com um `bool` por sessão, zerado ao abrir outro livro. **Step 4:** → PASS.
- [ ] **Step 5:** guia: o evento, e a receita de mudança de capítulo com `PageChanged` e `position`.
- [ ] **Step 6: Commit** `feat(reader): evento BookEndReached`. Depois, F1–F7.

**CHANGELOG** (`### Added`): `Added BookEndReached, emitted once per opened book when the reader reaches its end.`
**PENDENCIAS:** `ChapterChanged` dispensado; `LinkLongPressed` com spec própria.

---

## PR 8 — Contadores ([B] §2)

**Vizinhos:** `test/features/style test/features/layout/domain/box_builder_test.dart test/features/reading/domain/hidden_notes_coverage_test.dart test/features/reader/presentation/galley_note_view_test.dart`

### Task 8.1: Leitura do CSS e texto do número

**Files:**
- Create: `style/domain/counter_text.dart`
- Modify: `style/data/property_parser.dart:1092-1170`, `style/domain/css_value.dart:326`, `layout/domain/box_builder.dart:1635-1690`
- Test: `property_parser_test.dart`, `box_builder_test.dart`, Create `test/features/style/domain/counter_text_test.dart`

**Interfaces:**
- Produces: `String counterText(int style, int n)` (sem ponto; `none` → `''`); `ContentCounter(String name, int style, {String? separator})`, em que `separator` não nulo é `counters()`; `separator` entra em `==`, `hashCode` e `toString`, porque os estilos são internados por valor. `listMarker` passa a usar `counterText` e não muda de resultado.

- [ ] **Step 1: Testes que falham.** `counter(n, xyz)` e `counter(n, thai)` → decimal; `counter(n, 3)` → inválido; `counters(n, ".")`, `counters(n, ".", upper-roman)`; `counters(n)` → inválido. Duas regras que só diferem no separador (`"."` e `"-"`) → valores diferentes, e os dois elementos geram textos diferentes. `counterText`: 1 → `1`, `a`, `I`; 27 em `lower-alpha` → `aa`; 0 e −3 em romano e alfabético → decimal; 4000 em romano → `4000`.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS; os testes de `listMarker` sem edição.
- [ ] **Step 5: Commit** `feat(style): lê counters() e estilos de contador desconhecidos`.

### Task 8.2: Escopo e geração

**Files:**
- Create: `style/domain/counters.dart`
- Modify: `style/domain/restyle.dart:399-540`
- Test: Create `test/features/style/domain/counters_test.dart`

**Interfaces:**
- Produces: `final class CounterState` com `void open(int element, {resets, increments})`, `void close()`, `int valueOf(String name)`, `List<int> valuesOf(String name)`; valores saturados em 32 bits; criado só se algum conjunto do capítulo tem `ContentCounter`.

- [ ] **Step 1: Testes que falham**, pelo texto gerado de `styleCss(...)`:

```dart
test('increment sem reset: o irmão continua, a lista seguinte recomeça', () {
  final s = styleCss(
    '<ol><li>a</li><li>b</li></ol><ol><li>c</li></ol>',
    css: 'li{counter-increment:n} li:before{content:"(" counter(n) ") "}',
  );
  // `generatedOf`: auxiliar do arquivo, os `generatedTexts` não nulos.
  expect(generatedOf(s), ['(1) ', '(2) ', '(1) ']);
});
```

  Mais: `reset` no pai, no irmão e no próprio elemento; aninhado com `counters(n, ".")` → `1`, `1.1`, `1.2`, `2`; `display:none` do livro (com filhos) não conta; nó de `hiddenNodes` conta; `hiddenNodes` que também é `display:none` no livro não conta; `position:absolute;left:-999em` conta (o PR 1 pode não estar na base: então o teste entra no rebase); `::before` com `content:none` não conta; `::after` conta no fechamento; `counter(x)` sem contador → `0`; `counter(list-item)` e `counters(list-item, ".")` → texto vazio, dentro e fora de lista, com o resto do `content` (a folha padrão tem `counter-reset: list-item`: sem exceção pelo nome, sairia `0`); `counter(n, none)` → vazio, com o resto do `content`; incremento de 2147483647 duas vezes não estoura; 600 níveis de `counters()` → 1.000 caracteres.
- [ ] **Step 2: Guarda de custo.** Capítulo com 200 `ol` e nenhum `counter`: `CounterState` não é criado (contador `@visibleForTesting`).
- [ ] **Step 3:** → FAIL. **Step 4:** implementar na passada que já existe, com a pilha dela. O estado do livro (`display:none` da editora) sai do conjunto antes da variante de `_withHiddenVariants`. **Step 5:** → PASS.
- [ ] **Step 6:** nota numerada por contador no `GalleyNoteView`: mesmo número do livro. Reestilizar por tema e fonte: mesmo texto.
- [ ] **Step 7: Commit** `feat(style): gera counter() e counters()`. Depois, F1–F7 (F3: 1 livro muda).

**CHANGELOG** (`### Fixed`): `Fixed numbers generated with CSS counters (counter() and counters()) being left out, as in lists numbered "(1)", "(2)" that showed "()".`
**PENDENCIAS:** `counter-set`, `counter(list-item)`, `@counter-style`. **Pronto:** as listas do livro medido, conferidas a olho.

---

## PR 9a — Atributos de alinhamento e letra ([B] §3)

**Vizinhos:** `test/features/style test/features/layout/domain/layout_snapshot_test.dart`

### Task 9a.1: A camada e os atributos

**Files:**
- Create: `style/data/presentational_hints.dart`; `test/features/style/data/presentational_hints_test.dart`
- Modify: `style/domain/cascade.dart:36`, `:80`, `:276` (`run`), `style/data/style_document.dart:209-228`

**Interfaces:**
- Produces: `typedef HintsOf = List<Declaration>? Function(int element);`, parâmetro `HintsOf? hints` em `cascadeDocument` e `run(sorted, pseudo, inline, hints)`; `HintsOf? presentationalHints(DocumentTree tree)`, `null` se o documento não tem nenhum dos nomes de atributo; `double? parseLegacyDimension(String text)` e a forma com `%`, para o 9b.

- [ ] **Step 1: Testes que falham** (`matchCss(..., defaultSheet: true)`), pela tabela de conversão de [B]: `td`/`th`/`tr`/`tbody` `align` e `valign`; `middle` em célula e `div` → `center`, em `p` → ignorado; `ALIGN="RIGHT"`; `p`, `h1`–`h6`; `font size` 1–7, `+1` dentro de letra grande → `large`, `+9` → `xxx-large`, `-5` → `x-small`, `abc` → nada.
- [ ] **Step 2: Precedência:** perde para `*{text-align:left}`, `td{…}`, `.c{…}` e `style=`; vence a folha padrão; elemento SVG não recebe; `!important` do livro vence.
- [ ] **Step 3: Custo:** documento sem os nomes → `presentationalHints` é `null`; 1.000 células `align="right"` → 1 conjunto novo em `MatchedDocument.sets`.
- [ ] **Step 4:** → FAIL. **Step 5:** implementar: camada entre `_pass(userAgent: true, …)` e `_pass(userAgent: false, …)`; declarações internadas por (atributo, valor). **Step 6:** → PASS.
- [ ] **Step 7: Commit** `feat(style): atributos de alinhamento e letra do HTML valem como CSS fraco`.

### Task 9a.2: A regra do `th`

**Files:** Modify `style/domain/cascade.dart`; Test `test/features/style/domain/cascade_test.dart`

Resolvida na cascata, não no `restyle`: ali só existe o valor da editora, e a preferência do leitor não interfere ([B], "`th`").

- [ ] **Step 1: Testes que falham:** `th` sem nada → centro; `<tr align="right">`, `body{text-align:justify}`, `table{text-align:left}` → o do pai; `body{text-align:start}` e `initial` → centro; `<center>` ou `div align="center"` em volta → centro; `th{text-align:left}` → esquerda; `<th align="right">` → direita; `ReaderTextAlign.justify` nas preferências → o `th` centralizado continua no centro.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar com uma pilha paralela à de `open`: "o `text-align` calculado é o inicial"; quando não é e o vencedor do `th` é o da folha padrão, a declaração sai. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `fix(style): cabeçalho de tabela segue o alinhamento do pai, como na norma`. Depois, F1–F7.

**F3:** a posição do texto só muda em capítulo com `align`, `valign`, `font size` ou `th` com pai alinhado: cerca de 43 livros pelo `align`, até 27 pelo `valign` e até 10 pelo `th`. O número de páginas só pode mudar em capítulo com `valign` ou `font size`.
**CHANGELOG** (`### Changed`): `The HTML attributes align, valign and font size are now applied, with less weight than any CSS of the book: columns of numbers aligned with align="right" are now on the right. A table header is no longer centered when the element around it sets another alignment, as in browsers.`
**Pronto:** 5 livros antes e depois, em imagem, para o usuário.

---

## PR 9b — Atributos de borda e tamanho ([B] §3)

**Vizinhos:** os do 9a, mais `test/features/layout/domain/{table_layout,block_layout,float_layout,conservation}_test.dart`

### Task 9b.1: Tabela

**Files:** Modify `style/data/presentational_hints.dart`; Test `presentational_hints_test.dart`, `table_layout_test.dart`

- [ ] **Step 1: Testes que falham.** `border="1"`: tabela 1 px `outset`, células 1 px `inset`; `"3"` → 3 e 1; `"0"` → nada; `""` e `"abc"` → 1 px; `"3.5"` → 3 px; `"-5"` → 1 px; tabela aninhada sem `border` → nada nela; `td{border:none}` do livro vence. `width="50%"`, `"200"`, `"600px"`, `"0"`, `"-5"`, `"99999999999"` (não estoura; a tabela cabe na página). `<col width="20%">`. `align="center"` → margens `auto`; `right` → `float`. `cellpadding="4"` → 4 px nos quatro lados das células da própria tabela; `"0"` tira o 1 px padrão; `"3.5"` → 3 px; `"-5"` e `"abc"` → nada; `"50%"` → nada (a norma leria 50; desvio de [B]); `td{padding:2px}` vence. `cellspacing="0"` → `border-spacing: 0`; `border-collapse: collapse` do livro continua valendo.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar; `border`, `cellpadding` e `cellspacing` usam a regra de inteiro não negativo da norma, não a de comprimento; a célula acha a sua tabela pela pilha de ancestrais da cascata. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(style): border, width, cellpadding e cellspacing do HTML`.

### Task 9b.2: Imagem

**Files:** Modify `presentational_hints.dart`, `style/domain/cascade.dart` (descarta os dois se o livro declara `width` ou `height`), `layout/domain/block_layout.dart:2965`, `:2987`, `:5601`; Test `block_layout_test.dart`, `presentational_hints_test.dart`

- [ ] **Step 1: Testes que falham.** Imagem 600×800: `width="300" height="400"` → 300×400; só `width="300"` → 300×400; `width="300" height="400" style="width:100%"` em 200 px → 200 × 267; com `max-width:100%` em 200 px → proporção mantida; `width="50%"`. Ilegível sem `alt`, 100×100 → ocupa 100×100, sem pintar e com `layout.imageUnreadable`; ilegível com `alt="x"` → sai o texto, como hoje; ilegível 5000×5000 → encolhe para a página.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `feat(layout): width e height da imagem no HTML`. Depois, F1–F7.

**F3:** esperado: livros da tabela de [B] com `border` > 0, `cellpadding`, `cellspacing` e `img`; também `<col width>` em px (4 dos 115 casos) e `%` em tabela `fixed`, que já o respeita. O resto não muda.
**CHANGELOG** (`### Changed`): `The HTML attributes border, width, cellpadding, cellspacing and align of tables, and width and height of images, are now applied, with less weight than any CSS of the book. Books that use them can change in appearance and number of pages.`
**PENDENCIAS:** fechar o item do SP5 e a linha I1 das ideias; blocos dentro de `div align` não centralizam.
**Pronto:** as dez maiores mudanças, em imagem, para o usuário.

---

## PR 10 — `%` em célula e coluna ([B] §4)

**Vizinhos:** `test/features/layout` inteiro, mais `flutter test --tags heavy test/features/layout` uma vez.

### Task 10.1: As nove regras

**Files:** Modify `layout/domain/table_layout.dart:645`, `:691`, `:1439-1495`; Test Create `test/features/layout/domain/table_percent_test.dart`

**Interfaces:** Produces `Float64List? _percents` (por coluna, já cortado em 100; `null` sem `%`). `intrinsicWidths` não muda de contrato (regra 9).

- [ ] **Step 1: Testes que falham.** Medidor falso, `border-spacing:0`, `padding:0`, tabela `width:400px`:

| Regra | Tabela (8 px por caractere) | Colunas |
|---|---|---|
| 1, 4, 5 | `25%`, `75%`; `a` em cada | 100, 300 |
| 2 | `colspan=2` `50%` com `a`; abaixo, `aaaa aaaaa` (máximo 80) e `aaaa aaaa aaaa aaaa aaaa aaaaa` (30 caracteres, máximo 240); terceira livre com `a` | 50, 150, 200 |
| 3 e 6 | `60%`, `60%`, sem `%`; todas com `aaaa` (mínimo 32) | 220,2; 147,8; 32 |
| 6 | `50%` com uma palavra de 5 letras, `50%` com uma de 35 (mínimos 40 e 280) | 120, 280 |
| 7 | `20%`, `30%`; `a` em cada | 160, 240 |
| 8 | sem `width`, área 400: `50%` com `aaaa aaaaa` (máximo 80), outra com `aaaaa` (40) | 80, 80 (tabela 160) |
| 8 | sem `width`: `100%` com `a` e outra com `aaaa` | tabela 400 |
| 9 | a penúltima (160) dentro de célula `auto` | a célula de fora pede só a soma dos máximos (120) |

  A linha "3 e 6" fecha assim: a segunda coluna cai para 40%; 240 + 160 + 32 passa de 400; dos 304 px acima dos mínimos, as duas recebem na proporção de 208 e 128. **Conferir cada linha à mão pela norma e no Chromium e no Firefox antes de fixar os números;** divergência vai ao controlador, não se ajusta o teste ao código.
  Mais: `<col width="30%">` contra célula `40%` → 40%; `max-width` em `%`; `border-spacing:10px` e `padding` (regra 4); RTL; `fixed` sem mudança; espremida sem mudança; `colspan="1000"` com `%`; nenhum `%` → `_percents` `null` e larguras bit a bit iguais.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5:** `%` nos geradores de `fragmentation_fuzz_test.dart` e `chunk_invariance_test.dart` → PASS.
- [ ] **Step 6: Commit** `feat(layout): largura em % de célula e coluna`.

### Task 10.2: Portão visual e recontagem

- [ ] **Step 1:** imagens antes e depois dos capítulos que mudam, em 340 e 600 px. **Nenhuma tabela passa a `squeezed`.** As dez maiores mudanças vão ao usuário.
- [ ] **Step 2:** refazer `alvos-tabela.md` (Task 3.3) e comparar. Se o número de alvos mudar muito, levar ao usuário antes do PR 6b. Depois, F1–F7.

**CHANGELOG** (`### Changed`): `Percentage widths of table cells and columns are now respected in every table, as in browsers; before, they only had an effect with table-layout: fixed. Tables that use them can change in appearance and number of pages.`
**Pronto:** portão visual aceito pelo usuário.

---

## #133 — `inline-block` alto dentro da célula ([A] "Não objetivos", decisão 8; texto da issue)

**Vizinhos:** `test/features/layout` inteiro, com `tall_inline_block_test.dart` e `tall_cell_embed_test.dart`, mais `flutter test --tags heavy test/features/layout` uma vez.

### Task 133.1: A linha alta continua

**Files:** Modify `layout/domain/block_layout.dart` (`_rawItems`, `_sliceEntry`, `_CellSlicer`; `_flowTallLine` como referência); Test: `test/features/layout/domain/tall_cell_embed_test.dart`, `chunk_invariance_test.dart`, `fragmentation_fuzz_test.dart`

**Interfaces:** Consumes o embutido que se abre em itens (Task 2.1). Não muda assinaturas.

- [ ] **Step 1: Testes que falham,** com `missingWords` da Task 2.1, em 200 e 600 px: o HTML da issue; `inline-block` com fundo e borda (moldura em todas as páginas); `inline-block` com tabela-alvo dentro (a região aparece em cada página, na parte certa). Em todos, `missingWords` vazio e o mesmo resultado com `chunkChars` 100, 700, 1500 e 6000. Controle: `inline-block` que cabe na página continua inteiro, com as mesmas páginas de antes.
- [ ] **Step 2:** → FAIL (109 e 88 palavras). **Step 3:** implementar só para a linha feita de `inline-block` altos, a mesma condição do `_flowTallLine`. **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5:** acrescentar o caso aos geradores dos dois fuzz → PASS.
- [ ] **Step 6: Commit** `fix(layout): inline-block alto na célula continua na página seguinte (#133)`. Depois, F1–F7.

**F3:** só mudam capítulos com `layout.oversizedContent` antes.
**CHANGELOG** (`### Fixed`): `Fixed a table cell losing text when it contains an inline-block taller than the page (#133).`
**PENDENCIAS:** tirar o caso da célula; ficam o `inline-block` em outro `inline-block`, em float, em legenda e em parágrafo com texto ao lado.

---

## Antes do release

- [ ] TalkBack e VoiceOver em aparelho: ordem de foco da imagem e da tabela, ação de ativar, vista aberta.
- [ ] Livro real, em celular: imagem de página inteira, tabela partida, virar pela borda, vista com zoom.
- [ ] Conferir "Fora da 0.3.0" em `docs/PENDENCIAS.md` contra as duas specs.
