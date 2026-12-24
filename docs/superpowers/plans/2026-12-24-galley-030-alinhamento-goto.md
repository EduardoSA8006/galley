# Galley — Alinhamento do `goTo` (0.3.0, #88) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Na rolagem, o lugar salvo depois de um salto é o trecho pedido, e o app escolhe a altura em que ele aparece.

**Architecture:** O PR 1 separa, na sessão, o lugar salvo do topo visível, e faz a sessão e a vista acharem a linha do alvo pela mesma função. O PR 2 acrescenta `alignment` ao pedido e à conta do pouso, que já é uma só.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-24-galley-030-alinhamento-goto-design.md`. Provas no código: `.superpowers/release-0.3.0/specs-24-review.md`.

Linhas de `fix/030-rolagem-erro` (123f22c4), relativas a `lib/src/features/reader/`. `sessão` = `presentation/reader_session.dart`; `vista` = `presentation/scroll/galley_scroll_view.dart`.

| PR | Branch | Pode começar | Arquivos de produção | Modelo |
|---|---|---|---|---|
| 1 alvo do salto | `fix/030-alvo-do-salto` | depois do merge da R3 | sessão, vista, novo `domain/scroll_line.dart` | opus |
| 2 alinhamento | `feat/030-alinhamento-goto` | depois do merge do 1 | os do 1, `domain/scroll_landing.dart`, `presentation/galley_controller.dart` | opus |

**Não corre junto** de outro PR que mexa na sessão ou na vista: o toque longo em link e o resto da #113.

## Global Constraints

Valem as Global Constraints e o fechamento F1–F7 de `2026-12-23-galley-030-ampliar-e-sp8.md`, sem o F3, porque o layout não muda. Em especial:

- **Commits** em pt-BR com acentos, `tipo(escopo): …`, sem atribuição ao Claude nem menção a IA.
- **Testes:** todo defeito tem teste que falha antes; teste de "nada acontece" tem controle positivo.
- **Instruções:** no máximo **+0,5%** por caso, com meta de **+0,3%**.
- **Nenhum quadro em branco no salto:** `blankFrames` (`galley_scroll_view_test.dart`, grupo `faixa de baixo depois de um salto (#42)`) dá 0.
- **Com o padrão, os testes atuais passam sem mudança**, e nenhum fixava o defeito (Task 1.3). Um que falhe é regressão até prova em contrário.
- **Modo de páginas e lado a lado:** nada muda para o leitor.

## Review Focus

1. **`goTo` num capítulo ainda sem texto, com a tela em arremesso:** o salto chega; hoje a inércia cancela o pedido → Task 1.4.
2. **Tela que muda de tamanho antes de a repaginação começar** (giro, teclado, janela): o lugar salvo não anda nesse intervalo → Task 1.2.
3. **`previous()` e `next()` logo depois de um salto perto do fim do livro ou com alinhamento:** andam a partir do que está na tela → Tasks 1.3 e 2.2.
4. **`goTo` com alinhamento e troca de letra antes de ele pousar:** pousa na letra nova, na altura pedida → Task 2.2.
5. **Giro que muda a área segura** (a barra de status some): o alvo volta à mesma fração da área nova → Task 2.2.

---

## PR 1 — Guardar o alvo

**Vizinhos:** `test/features/reader/presentation/{galley_scroll_view,position_settled,book_end,spoken,search,fling_tap,scroll_partial_chapter,scroll_repagination_place,scroll_jump_strips_widget,selection_gestures,links}_test.dart`

**Testes novos** em `test/features/reader/presentation/scroll_target_test.dart`: `GalleyReader` de 400 × 624, `readerBook` de 3 capítulos com 100 linhas, `kRigCss`, `tester.view.physicalSize` de 800 × 1200 (na tela padrão de teste, 1.100 px de altura seriam cortados). `alvo` = `positionOf(index.length - 1)`, o começo da última faixa do livro.

### Task 1.1: Uma função só para achar a linha

**Files:**
- Create: `domain/scroll_line.dart` (Dart puro), `test/features/reader/domain/scroll_line_test.dart`
- Modify: vista:1611-1668 (`_leads`, `_lineTop`, `_lineRects` saem daqui), vista:2153 (`_topAt`), sessão:2579-2603 (`_scrollView`)

**Interfaces:**
- Produces:

```dart
/// As caixas da linha de [p] em [page]; vazia se ela não aparece ali.
List<LayoutRect> scrollLineRects(PageContent page, DocumentPosition p, {bool lead = false});

/// A linha de [p] na faixa: topo e altura; `null` se ela não aparece ali.
({double top, double height})? scrollLineOf(PageContent page, DocumentPosition p, {bool lead = false});

/// [p] vem antes de todo o conteúdo de [page], a faixa em que ele é mostrado.
bool leadsStrip(PageContent page, DocumentPosition p, {required bool shownHere});

/// A posição no topo visível, [y] px abaixo do topo da faixa: [keep], se a linha dele é a do topo.
DocumentPosition? scrollTopPosition(PageContent page, double y, {DocumentPosition? keep, bool lead = false});
```

- [ ] **Step 1: Testes que falham.** Caractere no meio de um parágrafo: a caixa dele. Fim de nó e `<h2>` com texto: a primeira linha do resto. Posição de uma página anterior: vazia, e com `lead`, a primeira linha da página. `keep` na linha do topo é devolvido; uma linha abaixo, não.
- [ ] **Step 2:** `flutter test test/features/reader/domain/scroll_line_test.dart` → FAIL (não compila).
- [ ] **Step 3: Implementar** movendo o corpo da vista, sem mudar a regra. Na sessão, "qualquer ponto da faixa" (`hi = height(key)`) fica só para a faixa ainda sem conteúdo.
- [ ] **Step 4:** o comando e os vizinhos → PASS, sem mudar teste.
- [ ] **Step 5: Commit** `refactor(reader): a linha do salto é achada por uma função só`.

### Task 1.2: O lugar salvo só muda por pedido ou pelo leitor

**Files:**
- Modify: sessão:734 (`focusScroll`), `:807` (`landings`), `:2403` (`_toward`); vista:1544 (`_sync`), `:1876` (`_report`), `:2236-2255` (notificações)
- Test: `scroll_target_test.dart`

**Interfaces:**
- Produces, em `ReaderSession`:
  - `focusScroll(..., {required bool moved, bool scrolled = false, bool refine = false, ...})`: `position` acompanha sempre o topo; `anchor` só muda com `scrolled` ou `refine`.
  - `void releaseTarget(PageChangeOrigin origin)`: o lugar salvo passa a ser o topo visível, sem novo `focusScroll`.
  - `int get landings`: sobe também quando o pedido cai na faixa já na tela.
- `anchor` continua a ser o lugar salvo e a base da repaginação; `_scrollTop`, o topo visível.

| Sinal | Valor |
|---|---|
| `scrolled` | Houve `ScrollUpdateNotification` desde o último relatório e não foi um salto. `ScrollStart` não basta: arrastar preso no fim do livro também o emite |
| `refine` | O relatório anterior saiu sem o texto do topo (`_topInexact`) |
| Armar o salto | `landings` mudou desde o último, ou a geração é nova. Nunca `anchor != _reported` |

- [ ] **Step 1: Testes que falham.** `goTo(alvo)`, e em cada linha o lugar salvo (`resumePosition`) e o último `PositionSettled`:

| Depois do `goTo(alvo)` | Lugar salvo |
|---|---|
| Nada | `alvo`; `position` é antes dele; `PositionSettled(program, alvo)` uma vez |
| Tela de 624 → 1.100 → 624 px | `alvo` nas três |
| Letra 1 → 1,3 → 1; margem 8 → 44 → 8; rolagem → páginas → rolagem | `alvo` em todas |
| Arrastar 100 px para cima, preso no fim | `alvo`; nenhum evento |
| Toque sem mover; `showSearchHit` e `showSpoken` de um trecho à vista | `alvo` |
| Arrastar 40 px para baixo; roda; `ScrollAction` por tecla; ação de rolar da semântica; alça da seleção na borda | `position`; `PositionSettled` com ela |
| Arrastar 1 px, com o topo na mesma linha | `position` |
| `goTo` para outro lugar; `showSpoken` fora da vista | O novo |

  E, sem `goTo`: rolar até 20 px do fim, 624 → 1.100 → 624 px: lugar salvo igual nas três (Review Focus 2). Abrir com `at: alvo`: lugar salvo `alvo`, nenhum `PositionSettled`.
- [ ] **Step 2:** `flutter test test/features/reader/presentation/scroll_target_test.dart` → FAIL no fim do livro e no giro.
- [ ] **Step 3: Implementar** pela tabela de sinais. `_topAt` continua a receber `keep: anchor`, para o lugar salvo ficar exato quando a linha dele é a do topo.
- [ ] **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `fix(reader): lugar salvo é o trecho pedido até o leitor se mexer`.

### Task 1.3: Um `PageChanged` por salto

**Files:**
- Modify: sessão:2496 (`_commit`), `:2564` (`_scrollView`), `:3082` (`_visiblePosition`); vista:1578 (`_takeJump`), `:1876` (`_report`)
- Test: `scroll_target_test.dart`

**Interfaces:**
- Consumes: `scrollLineOf`, `scrollTopPosition` (1.1).
- Produces: `PageKey? get targetStrip` na sessão, a faixa do alvo, que `_takeJump` usa no lugar de `currentPage`. `_scrollView` devolve também a faixa e a posição do topo no pouso. `currentPage` passa a ser a do topo já no `_commit`.

- [ ] **Step 1: Testes que falham.**
  - `goTo(alvo)`: **um** `PageChanged(program)`, com `position` e `page` iguais às de `controller.value` depois de assentar. Hoje saem dois.
  - Repetir `goTo(alvo)`: nenhum evento.
  - `next()` até a última vista e mais uma vez: um `PageChanged` por vista que muda, nenhum na última chamada. `previous()` logo depois de `goTo(alvo)`: a tela sobe, um evento (Review Focus 3).
  - Abrir com `at: alvo`: um `PageChanged(restore)`.
  - Girar de 624 para 1.100 px no fim do livro, sem tocar: nenhum `PageChanged`; controle: arrastar 700 px emite.
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3: Implementar.** Um salto que não troca a faixa do topo segue as regras do atalho de hoje (sessão:2413-2431): a origem conta para o `PositionSettled`, e a fala não assenta. Com a vista de altura diferente da das faixas (`viewportExtent` ≠ `stripHeight`) e sem rolagem do leitor, `_report` não informa topo: a repaginação está para começar.
- [ ] **Step 4:** → PASS; vizinhos → PASS.
- [ ] **Step 5: Commit** `fix(reader): salto na rolagem emite um PageChanged só`.

**Testes atuais que fixavam o defeito: nenhum.** Com as Tasks 1.2 e 1.4 em protótipo, os mais de 1.100 testes de `test/features/reader/presentation` e os de `test/api` passam sem mudança. O segundo `PageChanged` sai hoje em cinco cenários deles, e nenhum o conta: em `book_end_test`, "reabrir no fim" e "salto do app para o fim" (rolagem); em `galley_scroll_view_test`, os dois saltos da #42 com o livro no fim ("livro mais baixo que a tela", "última faixa do livro") e "livro que acaba menor que a tela". Conferir estes primeiro.

### Task 1.4: O salto para a inércia

**Files:**
- Modify: sessão:617 (`request`), `:568` (`turn`); vista (`_bind`, `_unbind`)
- Test: `scroll_target_test.dart`

**Interfaces:**
- Produces: `void Function()? onProgramRequest` na sessão, chamado em `request` e `turn` com origem `program`, **antes** de resolver o pedido. A vista o liga em `_bind`, solta em `_unbind` e, se a atividade é inércia ou animação, a encerra com `goIdle`.

- [ ] **Step 1: Testes que falham.** Arremesso de 3.000 px/s; 66 ms depois, `goTo`:
  - alvo 200 caracteres adiante, na mesma faixa: `resumePosition` é o alvo e `pixels` não muda nos 20 quadros seguintes;
  - alvo no começo do capítulo 2, ainda sem texto, só com fatias urgentes: a linha dele no topo, lugar salvo `(2, 0, 0)` (Review Focus 1);
  - o mesmo com `next()` e `goToTocEntry`.
  - **O dedo vence:** com um arraste em curso, `goTo`; o dedo anda 60 px depois do pouso → lugar salvo é `position`. Pedido pendente e arremesso **depois** dele → o pedido cai, como hoje.
  - `showSpoken` fora da vista não para a inércia: a fala é automática, e o leitor que arremessou quis sair dali.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar; a parada é no pedido, não no pouso, senão a inércia cancela o pedido pendente (`focusScroll`). **Step 4:** → PASS; `book_end_test` (`goTo com o dedo na tela e 1 px depois`) → PASS.
- [ ] **Step 5: Commit** `fix(reader): salto pedido pelo app para o arremesso em curso`. Depois, F1, F2 e F4–F7.

**CHANGELOG** (`### Fixed`):
- `Fixed, in scroll mode, resumePosition moving away from the requested position after a jump near the end of the book, and two PageChanged events for one jump. It also no longer moves when the screen is rotated there (#88).`
- `Fixed a jump asked by the app (goTo, a search hit, the table of contents, next()) being lost, or drifting away, when the text was still moving from a fling. The jump now stops it; a finger dragging still wins.`

**PENDENCIAS:** sai "Girar para uma tela mais alta no fim do livro"; a inércia na repaginação fica.
**Dartdoc:** `resumePosition` e `position` em `domain/reader_state.dart:216-226`: perto do fim do livro os dois diferem.

### O que o PR 1 resolve da #113

`.superpowers/release-0.3.0/inv-113-final.md` ainda não existia; isto vem das sondas em `inv-113-sondas/` (`agora.jsonl` e `fim-agora.jsonl`).

| Caso | Hoje | Com o PR 1 |
|---|---|---|
| Fim do livro: girar e voltar | 432 a 641 px fora, lugar salvo perdido | **Deve resolver:** a menos de uma linha |
| Fim do livro: letra ou entrelinha menor, tela mais alta, e voltar | 65 a 534 px fora, lugar salvo perdido | **Deve resolver**, idem |
| Fim do livro: a ida, com menos texto a rolar | Até 428 px | Fica: o livro acaba, e não há o que rolar |
| Linha cortada no topo sobe inteira | Até uma linha | **Não resolve** |
| Topo num vão entre parágrafos ou na margem de um título | Até 94 px | **Não resolve** |
| Imagem alta ou float cortado no topo | Até 780 px | **Não resolve** |

O que fica pede guardar onde a linha estava em relação ao topo, em px. É trabalho da #113, **depois** deste PR e sobre ele: mexe em `_takeJump` e `_scrollView`, e a parte do conserto-sonda que segura o lugar sem rolagem (`still`) deixa de ser precisa.

---

## PR 2 — `alignment`

**Vizinhos:** os do PR 1, `test/api/public_usage_test.dart` e `test/docs`.

### Task 2.1: A conta e a espera

**Files:**
- Modify: `domain/scroll_landing.dart:62`; sessão (`_Request`, `request`, `_toward`, `_scrollView`, `_commit`); vista (`_takeJump`)
- Create: `test/features/reader/domain/scroll_landing_test.dart`
- Test: `scroll_target_test.dart`, `galley_scroll_view_test.dart` (grupo da #42)

**Interfaces:**
- Produces:

```dart
/// De 0 a 1; `NaN` vale 0.
double normalizeAlignment(double value);

double scrollLanding(double lineTop, ScrollInsets insets, {
  double alignment = 0, double lineHeight = 0, double viewport = 0, double chapterTop = double.negativeInfinity,
});
```

- `ReaderSession.request(DocumentPosition position, PageChangeOrigin origin, {double alignment = 0})` e `double get alignment`, o do lugar salvo: volta a 0 quando ele é solto, numa virada (também na desfeita) e num salto sem alinhamento.

- [ ] **Step 1: Testes da conta que falham.** `lineTop` 1000, recuos 40 e 20, `lineHeight` 20, `viewport` 600:

| `alignment` | Outro valor | Resultado |
|---|---|---|
| 0 | | 960 |
| 1/3 | | 786,67 (± 0,01) |
| 0,5 | | 700 |
| 1 | | 440 |
| 1 | recuos 0 e 0 | 420 |
| 1 | `lineHeight` 600 | 960 |
| 1 | `chapterTop` 900 | 860 |

  `normalizeAlignment`: −1 → 0; 2 → 1; `NaN` → 0; infinito → 1.
- [ ] **Step 2: Testes da tela que falham**, com `session.request(..., alignment: a)`, para `a` em 0, 1/3, 1/2 e 1, sem recuo e com 48 px em cima e 24 embaixo:
  - a linha do alvo fica na altura da conta, ± 0,5 px;
  - `blankFrames` dá 0 com o alvo em outro capítulo, na faixa vizinha e na faixa já na tela;
  - o mesmo alvo com 0 e depois 1/2 rola de novo;
  - um `PageChanged` por salto, com a faixa do topo.
- [ ] **Step 3:** `flutter test test/features/reader/domain/scroll_landing_test.dart test/features/reader/presentation/scroll_target_test.dart` → FAIL.
- [ ] **Step 4: Implementar.** O atalho da "mesma faixa" em `_toward` só vale se a faixa do topo no pouso é a atual e todas as que aparecem têm snapshot; senão, o pedido espera como os outros. Com alinhamento, um alvo antes de todo o conteúdo da faixa usa a linha de `scrollLineOf(lead: true)`; sem ele, o topo da faixa, como hoje. Capítulo com aviso (`content.unavailable`) usa 0.
- [ ] **Step 5:** → PASS; vizinhos → PASS sem mudar teste.
- [ ] **Step 6: Commit** `feat(reader): pouso do salto aceita um alinhamento`.

### Task 2.2: API e casos

**Files:**
- Modify: `presentation/galley_controller.dart:1546` (`showSearchHit`), `:1568` (`goTo`)
- Test: `scroll_target_test.dart`, `test/api/public_usage_test.dart`

**Interfaces:**
- Consumes: `ReaderSession.request(..., alignment:)`.
- Produces: `Future<void> goTo(DocumentPosition position, {double alignment = 0})` e `Future<void> showSearchHit(SearchHit hit, {double alignment = 0})`. Os outros saltos não mudam. A dartdoc diz: só na rolagem; 0, 0,5 e 1; valor limitado; o alvo pode ficar mais alto no começo do capítulo e mais baixo no fim do livro; `resumePosition` é o alvo, e a altura não é salva.

- [ ] **Step 1: Testes que falham**, com `alignment: 1/3` se não disser outro:

| Caso | Esperado |
|---|---|
| Segunda linha do capítulo 1, com 1 | O topo do capítulo no topo da área visível |
| Último parágrafo do livro, com 0 | A rolagem no fim; o alvo mais baixo |
| Imagem mais alta que a tela, com 0,5 | O topo dela no topo |
| Destaque de 20 linhas | A primeira linha a 1/3 |
| `showSearchHit` à vista e fora dela | `pixels` igual; a 1/3 |
| Capítulo que não carrega | O aviso no topo; lugar salvo é o alvo |
| `goToTocEntry`, `showSpoken` fora da vista | No topo |
| Letra 1 → 1,3 → 1, margem e giro | A 1/3 em todas; lugar salvo igual |
| Giro que troca o recuo de 48 para 0 px | A 1/3 da área nova (Review Focus 5) |
| `goTo` e, antes do pouso, letra 1,3 | A 1/3, na letra nova (Review Focus 4) |
| `goTo` em páginas, depois rolagem | A mesma página que sem alinhamento; na rolagem, a 1/3 |
| `next()` e `previous()` logo depois | Andam uma vista a partir da faixa do topo (Review Focus 3) |
| Rolar 40 px e trocar a letra | A linha do topo no topo |
| Fechar e reabrir com `at: resumePosition` | O alvo no topo |

- [ ] **Step 2:** → FAIL (não compila). **Step 3:** implementar. **Step 4:** → PASS; `cd tool/api_surface && dart test` → PASS.
- [ ] **Step 5: Commit** `feat(reader): goTo e showSearchHit com alignment (#88)`.

### Task 2.3: Exemplo e guias

**Files:**
- Modify: `example/lib/features/reader/presentation/{search_sheet.dart:73,note_sheet.dart:70}`; `doc/snippets/{reading,search}.dart`; `doc/{en,pt-BR}/{reading,reading-position,search}.md`; `CHANGELOG.md`; `docs/PENDENCIAS.md:2120`
- Test: os do exemplo e `test/docs`

- [ ] **Step 1:** busca e "ir para a nota" com `alignment: 1 / 3`. O exemplo **não tem lista de destaques** de onde saltar; nada é criado para isso.
- [ ] **Step 2:** guias: quando usar 0 e 1/3, o que acontece nas bordas, e que `resumePosition` é o alvo e `position` é o topo da tela. Sincronizar com `tool/docs/sync_snippets.dart`.
- [ ] **Step 3:** `flutter test test/docs` e, em `example/`, `flutter test` → PASS.
- [ ] **Step 4: Commit** `docs: alinhamento do goTo no exemplo e nos guias`. Depois, F1, F2 e F4–F7. O PR leva `Fixes #88`.

**CHANGELOG:**
- `### Added`: `GalleyController.goTo and showSearchHit take an alignment, from 0 (the default, the top of the screen) to 1 (the bottom), so that a highlight or a search result can appear with some text above it. Scroll mode only; paged modes ignore it (#88).`
- `### Changed`: `**Breaking** only for a class that implements or extends GalleyController, such as a fake in a test: goTo and showSearchHit need the new alignment parameter.`

**PENDENCIAS:** sai "Alinhamento do alvo (0.3.0)". Entra, para o lançamento: o guia de migração 0.2 → 0.3, que ainda não existe, cita o parâmetro novo.

## Não verificado

- Nada foi testado em aparelho nem com leitor de tela.
- As Tasks 1.2 e 1.4 foram provadas num protótipo descartado. A 1.1, a 1.3 e o PR 2 não; o custo em instruções não foi medido.
