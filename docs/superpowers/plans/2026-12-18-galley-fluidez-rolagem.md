# Galley — Fluidez da rolagem contínua, camadas 1 e 2 (0.2.4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Nenhuma faixa vazia no arremesso dentro do capítulo, fronteira de capítulo sem tela de fundo, vizinhas do paginado prontas sem gesto, em 7 PRs que saem juntos na 0.2.4.

**Architecture:** O agendador deixa de descartar a página ainda pedida (livelock) e ganha uma faixa de "fundo" no `FrameDriver` que nunca pede quadro. A vista mede a velocidade e informa uma janela à frente (2 a 4 faixas), montada em ordem de prioridade com teto de 8; onde falta tinta, o sliver pinta o esqueleto das linhas. O capítulo seguinte vira item com prazo (fundo em repouso, urgente perto da borda), publicado em faixas parciais se a investigação da 1ª página permitir; no arremesso, a física prevê o destino e as faixas "voando" não são montadas. As contas de política ficam em `features/reader/domain` (Dart puro); a física do Flutter entra só pela vista.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (CI dos benchmarks em 3.47.5). Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-18-galley-fluidez-rolagem-design.md` (commit cb81d5c3). Insumos: `.superpowers/fluidez/medicao-interna.md` (números de hoje), `.superpowers/fluidez/experimento-E1-E2.patch` (ponto de partida do PR 1 e da janela, não verdade), regras de implementação em `.superpowers/otimizacao/brief-impl.md`.

## Mapa dos PRs

| PR | Branch | Worktree | Parte de | Tarefas | Pode correr junto com |
|---|---|---|---|---|---|
| 1 `fix(reader)`: livelock | `fix/livelock-rolagem` | `.worktrees/fix-livelock` | `origin/main` (antes ou depois do #90) | 1.1–1.4 | 5 |
| 5 `perf(layout)`: 1ª página cedo | `perf/primeira-pagina` | `.worktrees/perf-primeira-pagina` | `origin/main` | 5.1–5.3 | 1, 2, 3, 4 (merge depois do 4) |
| 2 `fix(reader)`: agenda da rolagem | `fix/agenda-rolagem` | `.worktrees/fix-agenda-rolagem` | `main` com #90 e PR 1 | 2.1–2.6 | 5 |
| 3 `fix(reader)`: vizinha do paginado | `fix/vizinha-paginado` | `.worktrees/fix-vizinha-paginado` | `main` com PR 2 | 3.1–3.2 | 4 (merge antes dele) |
| 4 `feat(reader)`: esqueleto e interruptor | `feat/esqueleto-rolagem` | `.worktrees/feat-esqueleto` | `main` com PR 2 | 4.1–4.4 | 3 |
| 6 `fix(reader)`: capítulo seguinte | `fix/capitulo-seguinte` | `.worktrees/fix-capitulo-seguinte` | `main` com PRs 4 e 5 e a decisão do portão | 6.1–6.6 | — |
| 7 `perf(reader)`: destino do arremesso | `perf/destino-arremesso` | `.worktrees/perf-destino-arremesso` | `main` com PR 6 | 7.1–7.4 | — |

Ordem de merge (fila, depois do CI verde, fora deste plano): **1 → 2 → 3 → 4 → 5 → 6 → 7**. A 0.2.4 sai depois do 7. Criar cada worktree da raiz do repo (`/home/eduardo8006/Documentos/projetos/galley`):

```bash
git fetch origin
git worktree add .worktrees/<worktree> -b <branch> origin/main
```

Antes de criar as worktrees de 2, 4, 6 e 7: `gh pr view 90 --json state -q .state` deve dar `MERGED` (o #90 traz `domain/scroll_landing.dart` e as linhas citadas abaixo de `galley_scroll_view.dart` e `reader_session.dart`).

## Global Constraints

Valores copiados da spec; todo task os inclui.

- **Limiar de leitura `L` = 3 alturas de tela por segundo** (2.100 px/s em 700 px). Faixa acima de `L` é "voando". Zona de leitura: quadros com velocidade < `L`, mais o repouso.
- **Janela à frente:** `N = clamp(ceil(|v| × 0,25 s ÷ altura da faixa) + 1, 2, 4)` no sentido do movimento, mais 1 atrás; em repouso, 1 à frente e 1 atrás. Parado é `|v| < 1 px/s`. No arraste, `v` é a média de `Δdeslocamento ÷ Δtempo` dos quadros dos últimos ~100 ms; no arremesso e na rolagem programada, `position.activity.velocity`.
- **Teto:** no máximo **8 faixas montadas** no total; acima, corta-se primeiro a de trás e depois as mais distantes da janela. `kMaxCachedPictures = 8` não muda.
- **Faixa de fundo do driver:** nunca pede quadro; com quadro a caminho, uma fatia logo depois dele se nesse quadro não rodou urgente; sem quadro, por `Timer`, como a ociosa. Prioridade urgente > fundo > ocioso, uma fatia por vez; espera como a ociosa com quadros desligados ou binding travado. **Nada novo usa `scheduleTask`**, nem consulta a `schedulingStrategy` em laço.
- **Ordem da fatia urgente:** (1) conteúdo das visíveis; (2) pintura das visíveis; (3) `step` só se o alvo não está pronto; (4) conteúdo e pintura da janela, em ordem de prioridade; (5) nada mais.
- **Capítulo seguinte:** em repouso, a ≤ 3 telas da borda → fundo; indo em direção à borda → urgente quando a distância ≤ `|v| × 0,7 s`; disputa com a janela por prazo mais cedo (distância ÷ `|v|`), empate → a pintura ganha.
- **Faixas parciais:** a faixa `k` sai quando o fluxo passa de `(k + 1) × altura + 1 faixa de folga`; faixa publicada é final; extensão = `max(estimativa, prefixo + 1 faixa)`.
- **Esqueleto:** um retângulo arredondado por linha (altura ~60% da linha), cor do texto do tema mostrado a ~12% (faixa 8–16%), imagens ~6%; genérico entre as margens, altura de linha do corpo, linha curta (~60%) a cada 6; sem título, estático, troca imediata, sem semântica, nenhum `ui.Paragraph`, nada retido além do quadro, ≤ 0,1 ms por faixa no desktop.
- **Arremesso:** amostrar a simulação a ~1 quadro até `isDone` (teto 10 s). D = faixas que cruzam `[x_end, x_end + altura da tela)`; T = do caminho com velocidade < `L`, por chegada; S = do caminho com velocidade ≥ `L`, nunca montadas no arremesso.
- **Fatias:** nenhuma fatia do trabalho novo passa de **2× o orçamento (8 ms a 60 Hz)**; os estouros que já existem em `_prepare`/`_ensureResources`/`_makeFlow` são reportados, não corrigidos.
- **Área segura (#90):** "visível" é a área pintada inteira, inclusive sob a barra; topo de leitura, sonda e pouso seguem `scrollLanding`.
- **Arquitetura:** domínio em Dart puro (sem `dart:ui`) em `lib/src/features/reader/domain`; a física entra pela vista (`presentation/scroll`) como `x(t)` amostrável. Comentários na língua do arquivo (pt-BR).
- **Testes:** todo defeito tem teste que falha antes; código mexido ganha regressão; testes de "nenhum evento" levam controle positivo; predicados com teto, não contagem fixa de quadros; os testes que já passam hoje são marcados **guarda** no corpo do PR. Teste de tempo de parede que falhar: rodar de novo isolado antes de concluir.
- **Regras do repo:** commits em pt-BR no estilo `tipo(escopo): ...`, **sem Co-Authored-By nem menção a IA** (o hook `commit-msg` recusa); nunca `--no-verify`; nunca `git stash`; nunca force-push; nada de `pkill`/`kill` em processos alheios; governador da CPU em `performance` (não restaurar). Implementadores não fazem push nem abrem PR: o último passo de cada PR é do controlador.
- **CHANGELOG** em inglês, um item por PR em `## Unreleased`. **`docs/PENDENCIAS.md`** atualizado em todo PR, na seção `## Fluidez da rolagem (0.2.4)` criada no PR 1.
- **Vizinhos** (rodar em todo PR): `flutter test test/api/scroll_request_after_ready_test.dart test/features/reader/presentation/galley_scroll_view_test.dart test/features/reader/presentation/scroll_jump_strips_widget_test.dart test/features/reader/presentation/galley_controller_test.dart test/features/reader/presentation/pending_frame_callback_widget_test.dart test/features/reader/data/scheduler_frame_driver_test.dart test/features/layout/domain/reading_modes_test.dart test/features/reader/presentation/scroll_open_mid_section_widget_test.dart test/features/reader/presentation/continuous_animation_widget_test.dart test/features/reader/presentation/page_store_test.dart test/features/reader/presentation/galley_paged_view_test.dart test/features/reader/domain/layout_scheduler_test.dart` (#41, #42, #50, #51, #52, #53 e área segura).
- **Harness:** `test/features/reader/presentation/scroll_fling_blank_strips_widget_test.dart` ("o harness"). Casos "longo" deixam de depender de `GALLEY_FLUIDEZ=1` no PR 2; "fronteira" no PR 6; do PR 4 em diante a asserção "0 quadros com *fundo*" roda por padrão nos 6.

### Fechamento padrão (F1–F7), referido pelas tarefas de fechamento

- **F1.** `git fetch origin && git rebase origin/main` (tudo commitado antes; sem stash).
- **F2.** `flutter analyze` → `No issues found!`; `dart format --set-exit-if-changed lib test` → sai 0; o comando dos **Vizinhos** → todos passam; `flutter test --exclude-tags heavy,golden` → todos passam.
- **F3. Bench antes/depois** (governador `performance`; saídas em `/home/eduardo8006/Documentos/projetos/galley/.superpowers/fluidez/pr<N>/`):
  ```bash
  base=$(git merge-base origin/main HEAD)
  root=/home/eduardo8006/Documentos/projetos/galley
  git -C $root worktree add --detach .worktrees/fluidez-antes $base 2>/dev/null || git -C $root/.worktrees/fluidez-antes checkout --detach $base
  (cd $root/.worktrees/fluidez-antes/benchmark/flutter_layout && flutter build linux --profile)
  (cd benchmark/flutter_layout && flutter build linux --profile)
  for i in 1 2 3; do for lado in antes depois; do
    dir=$([ $lado = antes ] && echo $root/.worktrees/fluidez-antes || echo .)
    $dir/benchmark/flutter_layout/build/linux/x64/profile/bundle/galley_flutter_layout --bench fluidez/<bench> --iterations 2 --timing > $root/.superpowers/fluidez/pr<N>/<bench>-$lado-$i.txt
  done; done
  ```
  A tabela antes/depois (medianas das 3 rodadas) vai para o corpo do PR. No PR 1, "antes" é a worktree `.worktrees/fluidez-cpu-base` (Task 1.1), porque a base ainda não tem o bench.
- **F4. Gates** (de `benchmark/`): `dart run tool/bench.dart instructions --base $(git merge-base origin/main HEAD) --head HEAD --counter perf --out $root/.superpowers/fluidez/pr<N>/instr.json --report $root/.superpowers/fluidez/pr<N>/instr.md` → nenhuma regressão > 0,5%; `dart run tool/bench.dart ab --base $(git merge-base origin/main HEAD) --head HEAD --out $root/.superpowers/fluidez/pr<N>/ab.json` → nenhum IC 95% inteiro acima de +5%. **Nunca** `--base origin/main`. Regressão só passa com aceite do usuário, registrado no PR.
- **F5.** CHANGELOG e PENDENCIAS conforme a tarefa; `git commit -m "docs: CHANGELOG e pendências de <tema>"`.
- **F6.** Relatório ao controlador (≤ 12 linhas: commits, teste que falhava antes/depois numa linha, ganho medido, vizinhos, analyze/format/testes, gates, dúvidas).
- **F7. (controlador)** `git push -u origin <branch>` e `gh pr create` com corpo curto: problema, mudança, testes (os de guarda marcados), tabela do bench antes/depois, resultado dos gates. Sem `Fixes #` (não há issue).

## Review Focus

1. **Inversão de sentido no meio do arraste** (desce rápido, puxa para cima): a janela troca de lado, as faixas além de ±1 do lado velho saem, nenhuma faixa vazia na volta — teste na Task 2.4.
2. **Repaginação (fonte, rotação) durante um arremesso:** chaves da geração velha não são montadas nem pedidas, nada lança, as visíveis ganham tinta depois — teste na Task 2.5.
3. **Capítulos mais curtos que uma tela:** a janela e o capítulo seguinte atravessam várias bordas num relatório; nenhum capítulo pedido duas vezes nem esquecido — teste na Task 6.2.
4. **App oculto (quadros desligados) com trabalho de fundo pendente:** a faixa de fundo espera sem `Timer` em laço e retoma quando os quadros voltam — teste na Task 2.1.
5. **Troca de tema no meio do arremesso com faixas em esqueleto:** o esqueleto sai no tema novo, nunca no velho, e nenhum quadro mistura temas — teste na Task 4.1.

---

## PR 1 — `fix(reader)`: livelock

Worktree `.worktrees/fix-livelock`, branch `fix/livelock-rolagem`.

### Task 1.1: Harness, benches e instrumentação de CPU

**Files:**
- Cherry-pick: `df7eafa5` (harness), `b1aeb984` (`benchmark/flutter_layout/lib/fluidez_benches.dart`, `benchmark/flutter_layout/lib/main.dart`)
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart` (ao lado de `sliceOverruns`, `:227-234`; `_metered`, `:240-263`)
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`_startBuilder`, `:499`)
- Modify: `benchmark/flutter_layout/lib/fluidez_benches.dart` (`_fling`, `:422`)
- Modify: o harness (`_Report`, `_Rig.fling`)
- Modify: `docs/PENDENCIAS.md`
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/reader/presentation/page_store_test.dart`

**Interfaces:**
- Produces: `int get totalSliceMicros` no `LayoutScheduler` (soma do `meter.spent` de todas as fatias, urgentes, ociosas e, depois do PR 2, de fundo); `@visibleForTesting final Set<PageKey> debugBuiltKeys` na `PageStore` (chave de cada página cujo builder começou; quem mede faz `.clear()`); no `_Report` do harness, `int maxMounted`, `int built`, `int wasted` (construídas que nunca ficaram visíveis); no `fluidez/fling`, a linha `cpu` por caso.

- [ ] **Step 1: Worktree, base e cherry-pick**

```bash
git worktree add .worktrees/fix-livelock -b fix/livelock-rolagem origin/main
cd .worktrees/fix-livelock && git cherry-pick df7eafa5 b1aeb984
git tag fluidez-base $(git merge-base origin/main HEAD)   # local, não vai ao origin
```

- [ ] **Step 2: Testes dos contadores (falham: não existem)**

```dart
// layout_scheduler_test.dart
test('totalSliceMicros soma as fatias medidas', () async {
  rig = await Rig.open();
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.driver.drain();
  final sum = [...rig.driver.urgentMicros, ...rig.driver.idleMicros].fold(0, (a, b) => a + b);
  expect(rig.scheduler.totalSliceMicros, sum);
});
// page_store_test.dart
test('debugBuiltKeys: uma entrada por página cujo builder começou', ...);
// monta [k(0,0)] e vizinha [k(0,1)]; drena; expect(store.debugBuiltKeys, {k(0,0), k(0,1)});
```

- [ ] **Step 3:** `flutter test test/features/reader/domain/layout_scheduler_test.dart test/features/reader/presentation/page_store_test.dart` → FAIL (getters inexistentes).
- [ ] **Step 4: Implementar os dois contadores** (só leitura; nenhum comportamento muda).
- [ ] **Step 5:** o mesmo comando → PASS.
- [ ] **Step 6: Harness e bench.** No harness: limpar `engine.pages!.debugBuiltKeys` no começo do `fling`; a cada quadro, `maxMounted = max(maxMounted, pages.debugMounted)`; no fim, `built = debugBuiltKeys.length`, `wasted` = construídas fora de `seen`; tudo no `toString`. No `fluidez/fling`, por caso: soma das fatias (`readerSchedulerOf(c)!.totalSliceMicros` depois − antes), soma de `buildDuration` e de `rasterDuration` (`SchedulerBinding.instance.addTimingsCallback`), `utime + stime` de `/proc/self/stat` (campos 14 e 15, em ticks de `getconf CLK_TCK`) do soltar até 500 ms depois de parar, montadas e desperdiçadas; uma linha `fluidez: <caso> <v>px/s cpu fatias-ms=… build-ms=… raster-ms=… processo-ms=… montadas=… desperdicadas=…`.
- [ ] **Step 7: Conferir.** `GALLEY_FLUIDEZ=1 flutter test <harness>` → os 6 casos falham como hoje e imprimem `maxMounted`, `built`, `wasted`. `cd benchmark/flutter_layout && flutter build linux --profile && ./build/linux/x64/profile/bundle/galley_flutter_layout --bench fluidez/fling --iterations 2 --timing` → linhas `cpu` presentes.
- [ ] **Step 8: Commit de instrumentação (aplicável sozinho sobre `fluidez-base`)**

```bash
git add lib/src/features/reader/domain/layout_scheduler.dart lib/src/features/reader/presentation/page_store.dart benchmark/flutter_layout/lib/fluidez_benches.dart test/
git commit -m "bench(fluidez): CPU, faixas montadas e desperdiçadas no arremesso"
```

- [ ] **Step 9: Base de CPU da meta 6.** `git worktree add --detach /home/eduardo8006/Documentos/projetos/galley/.worktrees/fluidez-cpu-base fluidez-base`, e nela `git cherry-pick b1aeb984 <hash do Step 8>` → aplica sem conflito (o controlador guarda essa worktree até o PR 7).
- [ ] **Step 10: PENDENCIAS.** Criar `## Fluidez da rolagem (0.2.4)` com: camada 3 fora (gravar o capítulo inteiro parado, `getThermalHeadroom`, orçamento calibrado por `FrameTiming`, ADPF); medição em Android físico pendente (sem aparelho; o emulador não representa); preempção do worker como limite conhecido. Commit `docs: pendências da fluidez da rolagem`.

### Task 1.2: A página ainda pedida não é descartada por foco novo

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart:279-288` (`_urgent`, laço das páginas pedidas)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, o harness, `test/features/reader/presentation/continuous_animation_widget_test.dart`

**Interfaces:**
- Consumes: `ProbeChapterSource.holdChapter` (`test/support/reader_fixture.dart`), `Rig` (`test/support/scheduler_rig.dart`).
- Produces: nenhuma API. Regra: a página que volta de `preparePage` é presa se, nesse instante, ainda está em `_wanted()`; só é descartada se não é mais pedida. A geração continua valendo só para o resultado do `step`.

- [ ] **Step 1: Testes que falham**

```dart
// layout_scheduler_test.dart
test('livelock: com preparePage em voo, um focus noutra posição da mesma '
    'página e o mesmo pedido; a página volta presa e emitida', () async {
  rig = await Rig.open(chapters: 6);
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.driver.drain();
  final n = rig.paginator.index.firstPageOfChapter(4) + 1;
  expect(rig.paginator.pageIfReady(n), isNull);            // pré-condição: fora da memória
  final p = rig.paginator.positionOf(n);
  final q = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
  expect(rig.paginator.pageOf(q), n);                     // pré-condição: mesma página
  rig.source.holdChapter[4] = Completer<void>();
  rig.scheduler.focus(p, wantPages: [n]);
  final slice = rig.driver.pump();
  await pumpEventQueue();
  rig.scheduler.focus(q, wantPages: [n]);
  final before = rig.changes;
  rig.source.holdChapter.remove(4)!.complete();
  await slice;
  expect(rig.scheduler.heldPages, hasLength(1));
  expect(rig.changes, greaterThan(before));
});
// harness: grupo NÃO pulado 'livelock (PR 1)'
testWidgets('capítulo longo a 8.000 px/s: nenhuma faixa nunca pintada, pior atraso ≤ 4 quadros', ...);
// mesmo preparo do caso "longo"; expect(report.neverPainted, 0); expect(report.worstLatency, lessThanOrEqualTo(4));
// continuous_animation_widget_test.dart (guarda, D7)
testWidgets('animação contínua: três viradas seguidas no paginado, a página '
    'final com snapshot em ≤ 10 quadros', ...);
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart --plain-name livelock` → FAIL (`heldPages` vazio). Harness: `flutter test <harness> --plain-name livelock` → FAIL com `nunca-pintadas=8`, `pior-atraso=29q` (±ruído). O de viradas passa (guarda).
- [ ] **Step 3: Implementar a regra** em `_urgent`: com `generation != _generation`, se `page != null` e `_wanted().contains(key)` e `!_held.containsKey(key)`, `_hold(key, page)`; depois `return true`.
- [ ] **Step 4:** os dois comandos → PASS; o harness imprime `nunca-pintadas=0` (esperado ~20–27 quadros com faixa vazia a 8.000 px/s, E1).
- [ ] **Step 5: Commit** `fix(reader): página pedida em voo não é descartada por foco novo da rolagem`.

### Task 1.3: `_stepReady` mantido no foco na mesma página

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart:136-160` (`focus`, `_stepReady = false` em `:149`)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`

**Interfaces:**
- Produces: `focus` não zera `_stepReady` quando `_paginator.pageOf(target)` é não nulo e igual ao do alvo anterior.

- [ ] **Step 1: Teste que falha**

```dart
test('_stepReady: focus na mesma página do alvo não rearma o step', () async {
  rig = await Rig.open(chapters: 6);
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.untilTargetReady();
  expect(rig.paginator.complete, isFalse);                 // controle: há livro por pôr
  final p = rig.paginator.positionOf(0);
  final same = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
  expect(rig.paginator.pageOf(same), 0);
  rig.scheduler.focus(same);
  expect(rig.scheduler.targetReady, isTrue);
  final pages = rig.paginator.index.length;
  await rig.driver.urgentUpTo(1);
  expect(rig.paginator.index.length, pages);               // nenhum step urgente
  rig.scheduler.focus(rig.paginator.positionOf(3));        // controle positivo: outra página
  expect(rig.scheduler.targetReady, isFalse);
});
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart --plain-name _stepReady` → FAIL em `targetReady`.
- [ ] **Step 3: Implementar** a comparação de página no `focus`.
- [ ] **Step 4:** o comando → PASS; o arquivo inteiro → PASS.
- [ ] **Step 5: Commit** `fix(reader): foco na mesma página não rearma o passo do agendador`.

### Task 1.4: Fechamento do PR 1

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling`, "antes" em `.worktrees/fluidez-cpu-base`. Esperado dentro do capítulo a 8.000 px/s: nunca pintadas 8 → 0; quadros com faixa vazia ~95 → ~27 de 130; atraso da 1ª tinta ~290–440 → ~45 ms.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed strips staying blank during a fast fling in scroll mode: the page requested for a new strip was dropped every frame because the scroll report refocused the scheduler while it was being prepared. At 8,000 px/s, strips never painted during the fling go from 8 of 10 to 0." PENDENCIAS: remover o item "`_focus` só com outras páginas rearma o `step`" da seção `### #42`; registrar na seção nova o que sobra (~3 quadros de atraso por faixa, resolvido no PR 2).
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 2 — `fix(reader)`: agenda da rolagem

Worktree `.worktrees/fix-agenda-rolagem`, branch `fix/agenda-rolagem`, de `main` com #90 e PR 1.

### Task 2.1: Faixa de fundo no `FrameDriver`

**Files:**
- Modify: `lib/src/features/reader/domain/frame_driver.dart`
- Modify: `lib/src/features/reader/data/scheduler_frame_driver.dart` (`_kick`, `:96-115`; `_onIdle`; `_start`; `_finish`)
- Modify: `test/support/fake_frame_driver.dart`
- Test: `test/features/reader/data/scheduler_frame_driver_test.dart`

**Interfaces:**
- Produces: `void background(FrameWork work)` em `FrameDriver` (dartdoc: fatias de fundo até completar com `false`; depois de um quadro que já ia acontecer, se nele não rodou urgente; sem quadro a caminho, por `Timer`, sem pedir quadro; urgente > fundo > ocioso; substitui o trabalho de fundo anterior; `cancel` o esquece). `FakeFrameDriver`: `background`, `int get backgroundSlices`, `bool get hasBackground`, `List<int> backgroundMicros`, `Future<void> backgroundOnly({int slices = 1})`; `pump` roda por quadro uma urgente (se há) e, sem urgente pendente depois dela, uma de fundo (se há), senão uma ociosa; `drain` inclui o fundo.

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('fundo: com um Ticker pedindo quadro, uma fatia por quadro, sem '
    'scheduleFrame; a ociosa fica parada', (tester) async {
  // Ticker ativo; driver.background(contaFundo) e driver.idle(contaOciosa), ambos devolvem true
  // 20 × tester.pump(16 ms): expect(fundo, inInclusiveRange(19, 21)); expect(ociosa, 0);
});
testWidgets('fundo: sem quadro a caminho, roda por Timer e não pede quadro', ...);
// sem Ticker: depois de cada fatia expect(tester.binding.hasScheduledFrame, isFalse); fatias > 0 (controle)
testWidgets('fundo: urgente tem a vez; nenhum quadro roda urgente e fundo', ...);
// log por carimbo de quadro: nenhum carimbo com 'u' e 'f'
testWidgets('fundo: quadros desligados com callback pendente esperam sem '
    'Timer em laço e voltam com os quadros', ...);                         // Review Focus 4
// handleAppLifecycleStateChanged(AppLifecycleState.hidden); 50 × pump: fatias == 0 e
// tester.binding.transientCallbackCount > 0; resumed: fatias > 0
```

- [ ] **Step 2:** `flutter test test/features/reader/data/scheduler_frame_driver_test.dart` → FAIL (`background` não existe).
- [ ] **Step 3: Implementar** em `SchedulerFrameDriver`: campos `_background`, `_backgroundRenewed`; no `_kick`, sem urgente e com fundo: se `_binding.hasScheduledFrame`, `addPostFrameCallback` sem `scheduleFrame`; senão `Timer(Duration.zero, …)`. No post-frame, roda só se o carimbo do quadro (`_binding.currentFrameTimeStamp`) difere do da última fatia urgente e do da última de fundo; senão espera o próximo post-frame. Binding travado e quadros desligados seguem os mesmos ramos da ociosa (`_retryLater`, `_afterFrame`). A ociosa só roda sem urgente e sem fundo.
- [ ] **Step 4:** o comando → PASS, com os testes antigos do arquivo (#36, #51) verdes.
- [ ] **Step 5: Commit** `feat(reader): faixa de fundo no FrameDriver, sem pedir quadro`.

### Task 2.2: Agendador — janela, ordem da fatia, trabalho de fundo

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart` (`focus`, `addUrgentWork`, `_urgent` `:275-317`, `_needsUrgent` `:388`, `_wanted`/`_missing`)
- Modify: `lib/src/features/layout/domain/book_paginator.dart` (`_window` `:1044` passa a receber o alvo; novo `readyFor`)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/layout/domain/book_paginator_test.dart`

**Interfaces:**
- Consumes: `FrameDriver.background` (Task 2.1).
- Produces:
  - `void focus(DocumentPosition target, {List<int> wantPages = const [], List<int> aheadPages = const []})`: `wantPages` = visíveis; `aheadPages` = janela em ordem de prioridade, presas como as pedidas e soltas ao sair; `targetReady` continua só sobre alvo e `wantPages`.
  - `void addUrgentWork(FrameWork work, {bool ahead = false})`: `ahead: true` roda na fase 4.
  - `void addBackgroundWork(FrameWork work)`.
  - `bool readyFor(DocumentPosition target)` no `BookPaginator`: o `_window()` desse alvo não tem `job`; não muda estado.
  - `_urgent` na ordem das Global Constraints; na fase 3, com `readyFor(target)`, `_stepReady = true` e `_emit()` sem chamar `step`.

- [ ] **Step 1: Testes que falham**

```dart
test('janela pendente com o alvo pronto: nenhuma fatia urgente chama step', () async {
  // alvo pronto, livro incompleto, aheadPages com 3 páginas de outro capítulo fora da memória
  // enquanto driver.hasUrgent: urgentUpTo(1); expect(paginator.index.length, antes)
  // controle: driver.drain() completa o livro
});
test('ordem da fatia: visíveis, pintura delas, à frente em ordem', ...);
// addUrgentWork(log 'vista'), addUrgentWork(log 'frente', ahead: true), aheadPages [a, b]
// com orçamento só para a fase 1–2 na 1ª fatia: expect(log.first, 'vista');
// heldPages ganha a antes de b; expect(log, ['vista', 'frente'])
test('addBackgroundWork roda só em fatias de fundo', ...);    // driver.backgroundSlices > 0; urgentes sem ele
test('aheadPages: presas e soltas ao sair; targetReady não espera a janela', ...);
// book_paginator_test.dart
test('readyFor: true com a janela do alvo posta, false antes; o alvo do step não muda', ...);
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart test/features/layout/domain/book_paginator_test.dart` → FAIL (parâmetros e métodos inexistentes).
- [ ] **Step 3: Implementar.** `_backgroundSlice` roda `_backgroundWork` (como `_runWork`) e devolve se ainda há; registra-se com `_driver.background`. `_needsUrgent` inclui páginas da janela faltando e trabalho `ahead`.
- [ ] **Step 4:** o comando → PASS; o arquivo inteiro e `reading_modes_test` → PASS.
- [ ] **Step 5: Commit** `fix(reader): fatia urgente na ordem vista, passo só sem alvo, janela à frente`.

### Task 2.3: `PageStore` — classes de montagem e prioridade

**Files:**
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`mount` `:280`, `_Slot`, `_colorsWaiting` `:623`, `_urgentSlot` `:712`, `_schedule` `:723`, `_work` `:777`, `recolor` `:370`)
- Test: `test/features/reader/presentation/page_store_test.dart`

**Interfaces:**
- Consumes: `addUrgentWork(..., ahead: true)`, `addBackgroundWork` (Task 2.2).
- Produces:
  ```dart
  void mount(List<PageKey> current, List<PageKey> neighbors, {
    List<PageKey> urgentNeighbors = const [],      // ordem = prioridade; fase 4
    List<PageKey> backgroundNeighbors = const [],  // faixa de fundo
    Set<PageKey> farNeighbors = const {},          // ⊂ urgentNeighbors, fora da barreira de tema
  })
  enum MountLane { current, ahead, background, idle }
  @visibleForTesting Map<PageKey, MountLane> get debugLanes
  ```
  `_slots` reordenado a cada `mount` em current → urgentNeighbors → backgroundNeighbors → neighbors; `_work` percorre nessa ordem. A barreira ignora `farNeighbors`; num `recolor`, as `far` com snapshot de geração velha soltam snapshot e `Picture` e remontam depois do commit. A promoção da barreira (`_urgentSlot`) continua para vizinhas e fundo não `far`.

- [ ] **Step 1: Testes que falham**

```dart
test('urgentNeighbors montadas na ordem da lista, depois da vista', ...);
// _ClockedFactory com custo de 1 página por fatia; mount([v], [], urgentNeighbors: [c, a, b])
// ordem de debugBuiltKeys/snapshots: v, c, a, b
test('backgroundNeighbors só em fatias de fundo', ...);
// debugLanes[k] == MountLane.background; driver.idleSlices == 0; driver.backgroundSlices > 0
test('farNeighbors: a vista troca de tema sem esperá-las; elas soltam o '
    'snapshot velho e remontam no tema novo', ...);
// depois do recolor e do commit: snapshotOf(far) é null ou da geração nova; nunca a velha
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/page_store_test.dart` → FAIL.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS, com os testes do #53 e da barreira verdes.
- [ ] **Step 5: Commit** `fix(reader): PageStore monta em ordem de prioridade, com faixa de fundo`.

### Task 2.4: Janela da rolagem no domínio e na sessão

**Files:**
- Create: `lib/src/features/reader/domain/scroll_window.dart`
- Create: `test/features/reader/domain/scroll_window_test.dart`
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`focusScroll` `:609-650`, `_refreshNeighbors` `:2175`, `_mount` `:2250`, `mountedPages` `:456`)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart` (grupo `janela da rolagem`)

**Interfaces:**
- Consumes: `PageStore.mount(..., urgentNeighbors, backgroundNeighbors, farNeighbors)` e `debugLanes` (Task 2.3); `LayoutScheduler.focus(..., aheadPages)` (Task 2.2).
- Produces (domínio, sem `dart:ui`):
  ```dart
  typedef ScrollWindow = ({int ahead, int behind, int direction}); // direction: 1, -1 ou 0
  const ScrollWindow kRestingWindow = (ahead: 1, behind: 1, direction: 0);
  const int kMaxMountedStrips = 8;
  const double kReadingScreensPerSecond = 3;
  const Duration kDragVelocityWindow = Duration(milliseconds: 100);
  ScrollWindow scrollWindowFor(double velocity, {required double stripHeight});
  double readingSpeedFor(double viewportExtent);           // 3 × altura
  List<T> capStrips<T>(int visible, List<T> ahead, T? behind, {int max = kMaxMountedStrips});
  final class ScrollVelocity { void add(Duration time, double offset); double get pxPerSecond; void reset(); }
  ```
  Sessão: `focusScroll(top, visible, {required origin, required moved, PageKey? current, ScrollWindow window = kRestingWindow})`; `void updateScrollWindow(ScrollWindow window)` (só refaz janela, montagem e foco: não muda âncora, `userMoves` nem emite `PageChanged`); `@visibleForTesting List<PageKey> get scrollWindowPages` (a janela em ordem de prioridade, sem as visíveis). Em movimento: `urgentNeighbors` = janela, `farNeighbors` = janela menos ±1; em repouso: `backgroundNeighbors` = [seguinte, anterior]; paginado sem mudança. `aheadPages` do foco = janela.

- [ ] **Step 1: Testes que falham**

```dart
// scroll_window_test.dart
expect(scrollWindowFor(2000, stripHeight: 700), (ahead: 2, behind: 1, direction: 1));
expect(scrollWindowFor(5000, stripHeight: 700).ahead, 3);
expect(scrollWindowFor(8000, stripHeight: 700).ahead, 4);
expect(scrollWindowFor(50000, stripHeight: 700).ahead, 4);
expect(scrollWindowFor(100, stripHeight: 700).ahead, 2);
expect(scrollWindowFor(-8000, stripHeight: 700).direction, -1);
expect(scrollWindowFor(0.5, stripHeight: 700), kRestingWindow);
expect(readingSpeedFor(700), 2100);
expect(capStrips(2, [1, 2, 3, 4, 5, 6, 7], 0), [1, 2, 3, 4, 5, 6]);      // sai a de trás, depois a mais distante
expect(capStrips(2, [1, 2, 3, 4], 0), [1, 2, 3, 4, 0]);
// ScrollVelocity: 0→80→160 px em 0/16/32 ms → 5000 px/s; amostras com mais de 100 ms fora; 1 amostra → 0
// galley_scroll_view_test.dart, group('janela da rolagem')
testWidgets('a 8.000 px/s: 4 à frente e 1 atrás, urgentes, em ordem', ...);
// session.focusScroll(..., window: scrollWindowFor(8000, stripHeight: h)); scrollWindowPages == [v+1..v+4, v-1];
// debugLanes delas == MountLane.ahead
testWidgets('em repouso: ±1 na faixa de fundo', ...);
testWidgets('inversão de sentido: a janela troca de lado e as de além de ±1 saem', ...); // Review Focus 1
testWidgets('updateScrollWindow não emite PageChanged nem conta movimento', ...);
// controle positivo: focusScroll com topo novo emite 1 PageChanged
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/scroll_window_test.dart test/features/reader/presentation/galley_scroll_view_test.dart --plain-name "janela da rolagem"` → FAIL.
- [ ] **Step 3: Implementar** o domínio e a sessão (a janela em `_window`, calculada no `_refreshNeighbors` só na rolagem, com `_move`; `_previousView`/`_nextView` continuam ±1 para o paginado e o `urgeNeighbor`).
- [ ] **Step 4:** o comando → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): janela à frente pela velocidade na sessão, com teto de 8 faixas`.

### Task 2.5: A vista mede a velocidade e informa a janela

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_onLayout` `:1294`, `_report` `:1305-1405`, fim de rolagem)
- Modify: o harness (casos "longo" fora do `skip`, 120 Hz, custo 5×, teto por quadro)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `scrollWindowFor`, `ScrollVelocity`, `focusScroll(..., window:)`, `updateScrollWindow` (Task 2.4).
- Produces: `_report` manda a janela; relata também quando só a janela muda (degrau de `N`, sentido invertido, parada), via `updateScrollWindow`. Velocidade: `position.activity?.velocity` (`// ignore: invalid_use_of_protected_member`, como em `scheduler_frame_driver.dart`) quando a atividade não é `DragScrollActivity`; no arraste, `ScrollVelocity` alimentado com `currentFrameTimeStamp` e `layoutScrollOffset`. O relatório continua post-frame.

- [ ] **Step 1: Testes que falham**

```dart
// harness: 'longo' 2.000/5.000/8.000 sem skip; novos casos
testWidgets('capítulo longo a 8.000 px/s, 120 Hz', ...);   // tester.view.display.refreshRate = 120; pump de 8 ms
testWidgets('capítulo longo a 8.000 px/s, montagem 5× mais cara', ...);
// debugGalleyController(paintFactory: _SlowPaintFactory(5)): delega a FlutterPaintParagraphFactory e
// espera (Stopwatch, ocupado) 4× o tempo da montagem
// em todos: expect(report.blankStripFrames, 0); expect(report.uncoveredFrames, 0);
//           expect(report.maxMounted, lessThanOrEqualTo(8));
// galley_scroll_view_test.dart
testWidgets('troca de tema com a janela cheia: nenhum quadro mistura temas', ...);
// arremesso a 8.000; no meio, preferences = ReaderPreferences(theme: Preference(_dark));
// a cada quadro, {snapshotOf(k)?.colorGeneration para k visíveis com snapshot} tem tamanho ≤ 1
testWidgets('guarda #198289: no arremesso com ocioso registrado e animação do '
    'app, ≤ 2 consultas à schedulingStrategy por quadro e fila vazia', ...);
// schedulingStrategy instrumentada (restaurada no tearDown); controle: paginator.complete == false;
// no fim, expect(SchedulerBinding.instance.handleEventLoopCallback(), isFalse)
testWidgets('repaginar no meio do arremesso: nenhuma chave velha montada, '
    'visíveis com tinta depois', ...);                                    // Review Focus 2
```

- [ ] **Step 2:** `flutter test <harness>` → FAIL nos "longo" com o PR 1 só (8–20 quadros sem tinta a 5.000 e 8.000). Os três de `galley_scroll_view_test` rodam antes da mudança: o do #198289 passa (guarda); os de tema e de repaginação, se passarem antes, também vão como guarda no PR.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** `flutter test <harness>` → os "longo" (5 casos) PASS sem `GALLEY_FLUIDEZ`; os "fronteira" continuam pulados, com a razão "até o PR 6 (capítulo seguinte)"; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): rolagem informa a janela pela velocidade; nenhuma faixa vazia no capítulo`.

### Task 2.6: Fechamento do PR 2

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling` e `fluidez/memory`. Esperado dentro do capítulo: 0 quadros com faixa vazia nas 3 velocidades (com o PR 1: ~12–27); montadas ≤ 8; maior fatia do trabalho novo ≤ 8 ms; p90 de build e raster sem piora além do ruído. Guardar as linhas `cpu` do caso "longo 8.000" como a coluna **PR 2** da meta 6 (`.superpowers/fluidez/pr2/cpu-pr2.txt`). RSS do `fluidez/memory` reportado.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed the strip entering the screen during a fling in scroll mode showing only the background for about 3 frames: strips ahead are now prepared before they appear, 2 to 4 depending on the speed (at most 8 strips mounted, about 1.5 MB more), and the strips next to the screen at rest are prepared without requesting frames. Within a chapter, blank frames at 2,000–8,000 px/s go from up to 27 to 0." PENDENCIAS: registrar "o resto do livro continua no ocioso, faminto durante animações do app".
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 3 — `fix(reader)`: vizinha do paginado na faixa de fundo

Worktree `.worktrees/fix-vizinha-paginado`, branch `fix/vizinha-paginado`, de `main` com o PR 2.

### Task 3.1: Vizinhas do paginado e pré-gravação na faixa de fundo

**Files:**
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`mount`, `_schedule`, `_work`, `_swap` `:613`)
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`_mount`)
- Modify: `lib/src/features/reader/presentation/page/galley_page.dart` (`PagePictureCache`)
- Test: `test/features/reader/presentation/page_store_test.dart`, `test/features/reader/presentation/continuous_animation_widget_test.dart`

**Interfaces:**
- Consumes: `FrameDriver.background`, `LayoutScheduler.addBackgroundWork`.
- Produces: `mount(List<PageKey> current, List<PageKey> neighbors, {List<PageKey> urgentNeighbors = const [], Set<PageKey> farNeighbors = const {}})` — o posicional `neighbors` passa a ser a **faixa de fundo**; o nomeado `backgroundNeighbors` sai (a sessão passa as vizinhas de repouso da rolagem e as do paginado em `neighbors`); `MountLane.idle` sai. A pré-gravação (`needsPrerecord`) roda em fatias de fundo nos dois modos. `@visibleForTesting bool debugContains(PageKey key)` no `PagePictureCache` (algum `Picture` guardado da página, de qualquer geração de cor). O `urgeNeighbor` do #53 fica como reserva.

- [ ] **Step 1: Testes que falham**

```dart
// continuous_animation_widget_test.dart (paginado e lado a lado, com _Spinner)
testWidgets('animação contínua: vizinhas com snapshot e Picture em ≤ 30 '
    'quadros depois da página pronta, sem gesto', ...);
// predicado: snapshotOf e pictures.debugContains das vizinhas; teto 30 quadros (hoje nunca)
testWidgets('animação contínua: arraste e virada por toque logo depois: 0 '
    'quadros de vizinha sem snapshot; urgeNeighbor sem efeito', ...);
// recordCount antes da virada == recordCount no 1º quadro dela
testWidgets('sem animação: o trabalho das vizinhas não pede quadro', ...);   // guarda
// a cada passo, expect(tester.binding.hasScheduledFrame, isFalse); controle: vizinhas ficam prontas
testWidgets('animação contínua: troca de tema sem impasse e sem quadro de '
    'página em branco', ...);
// page_store_test.dart
test('vizinhas: montadas e gravadas em fatias de fundo; urgentes só na barreira', ...);
// substitui 'vizinhas: no ocioso em regime normal; urgentes só enquanto a troca'
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/continuous_animation_widget_test.dart test/features/reader/presentation/page_store_test.dart` → FAIL nos novos (vizinhas nunca prontas com a animação).
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS; os testes do #53 (vizinha desconhecida e caducada) e "troca de tema presa na barreira" verdes; harness: os "longo" do PR 2 sem mudança.
- [ ] **Step 5: Commit** `fix(reader): vizinhas do paginado e pré-gravação na faixa de fundo`.

### Task 3.2: Fechamento do PR 3

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling`: esperado igual ao fim do PR 2 (a rolagem não muda). A meta 9 é provada pelos testes da Task 3.1, com os quadros até as vizinhas prontas no corpo do PR.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed the previous and next pages in paged and spread modes never being prepared while the app ran a continuous animation, so a drag started on a page without its content: they are now prepared right after frames the app already draws (within 30 frames), without requesting frames of their own." PENDENCIAS: procurar "#53" e "faminta" e remover o item da vizinha faminta; sem item, nada a remover.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 4 — `feat(reader)`: esqueleto e interruptor

Worktree `.worktrees/feat-esqueleto`, branch `feat/esqueleto-rolagem`, de `main` com o PR 2 (desenvolve junto com o PR 3; rebase depois do merge dele).

### Task 4.1: Esqueleto no sliver e estado por faixa

**Files:**
- Create: `lib/src/features/reader/presentation/scroll/strip_skeleton.dart`
- Create: `test/features/reader/presentation/strip_skeleton_test.dart`
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`RenderGalleyScrollSliver.paint` `:607-648`, setters, `_GalleyScrollSliver`, `_sliver` `:1624`)
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`contentOf`)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Produces:
  ```dart
  // strip_skeleton.dart
  void paintStripSkeleton(Canvas canvas, Rect strip, PageContent? content, {
    required PagePaintContext theme, required PageInsets margins, required double lineHeight});
  // galley_scroll_view.dart
  enum StripPaint { ink, exactSkeleton, genericSkeleton, background }
  // RenderGalleyScrollSliver
  set contentOf(PageContent? Function(PageKey key)? value);
  set showPlaceholders(bool value);           // só markNeedsPaint
  @visibleForTesting Map<PageKey, StripPaint> get debugStripPaint;   // do último paint
  @visibleForTesting StripPaint? get debugUncoveredPaint;            // null sem área sem faixa
  // PageStore
  PageContent? contentOf(PageKey key);        // o conteúdo do slot montado, ou null
  ```
  A vista passa `contentOf: (k) => pages.contentOf(k) ?? _pageOf(k)`, `margins: paginator.config.margins`; `lineHeight` = a da 1ª linha da última faixa com conteúdo pintada pelo sliver, ou `kSimpleLayoutFontSize × 1,5` sem nenhuma. Tema do esqueleto = o `shown` do `paint` atual.

- [ ] **Step 1: Testes que falham**

```dart
// strip_skeleton_test.dart
test('esqueleto exato: um rrect por linha, na caixa da linha', ...);
// content com TextLinesItem de 3 linhas: expect(canvas, paints..rrect()..rrect()..rrect());
// cada rrect: left == dx + line.left, width == line.width, altura em [0,5; 0,7] × line.height,
// centro vertical dentro da linha; cor = theme.fallbackText com alpha em [0,08; 0,16]
test('imagem: um retângulo cheio na caixa, alpha ~6%', ...);
test('esqueleto genérico: barras entre as margens, uma curta (~60%) a cada 6', ...);
test('custo: nenhum ui.Paragraph criado', ...);   // content com parágrafos que lançam se tocados além de lineAt
// galley_scroll_view_test.dart
testWidgets('faixa visível sem snapshot: debugStripPaint == exactSkeleton e '
    'paints com os rrects das linhas', ...);       // hoje: só o retângulo do fundo
testWidgets('área de capítulo estimado: debugUncoveredPaint == genericSkeleton', ...);
testWidgets('tema escuro: cor do esqueleto vem do tema mostrado', ...);
testWidgets('faixa em esqueleto não ganha nó de semântica', ...);
testWidgets('troca de tema no arremesso: esqueleto no tema novo, sem mistura', ...);   // Review Focus 5
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/strip_skeleton_test.dart test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL.
- [ ] **Step 3: Implementar.** Nada lido no `paint` é guardado além do quadro; troca para a tinta imediata.
- [ ] **Step 4:** o comando → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `feat(reader): esqueleto das linhas onde a faixa ainda não tem tinta`.

### Task 4.2: Interruptor `GalleyReader.showTextPlaceholders`

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_reader.dart` (construtor `:61-71`, campos, `GalleyScrollView(` `:307`)
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`GalleyScrollView.showTextPlaceholders`)
- Modify: `tool/api_surface/test/public_surface_test.dart`, `doc/en/reading.md`, `doc/pt-BR/reading.md`
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`, `test/features/reader/presentation/galley_paged_view_test.dart`

**Interfaces:**
- Consumes: `RenderGalleyScrollSliver.showPlaceholders` (Task 4.1).
- Produces: `final bool showTextPlaceholders` (padrão `true`), com o dartdoc **exato** da spec:
  ```dart
  /// Whether, in scroll mode, a strip whose text is not painted yet shows
  /// placeholder bars where its lines will be (and generic bars over chapters
  /// not laid out yet), instead of the plain page background.
  ///
  /// Paged modes ignore it.
  final bool showTextPlaceholders;
  ```

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('showTextPlaceholders: false → faixa sem snapshot só com o fundo (paints de hoje)', ...);
// debugStripPaint == background; debugUncoveredPaint == background
testWidgets('trocar showTextPlaceholders em execução só repinta', ...);
// mesma session.generation, mesmo pages.debugMounted e debugLanes, nenhum focus novo
// (contar via scheduler.target idêntico e changes); controle: debugStripPaint muda
testWidgets('paginado: pintura idêntica com true e false', ...);   // guarda
// public_surface_test.dart
test('showTextPlaceholders no GalleyReader: bool, padrão true, estável', ...);
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/galley_scroll_view_test.dart test/features/reader/presentation/galley_paged_view_test.dart` e `(cd tool/api_surface && dart test)` → FAIL.
- [ ] **Step 3: Implementar**; docs: um parágrafo em `doc/en/reading.md` e `doc/pt-BR/reading.md` sobre o esqueleto na rolagem rápida e o interruptor. `doc/stability.md` não muda.
- [ ] **Step 4:** os comandos → PASS.
- [ ] **Step 5: Commit** `feat(reader): GalleyReader.showTextPlaceholders liga o esqueleto da rolagem`.

### Task 4.3: Harness pelo estado do sliver

**Files:**
- Modify: o harness (`observe` lê `debugStripPaint`/`debugUncoveredPaint`; contadores *fundo*, sem *tinta*, sem *tinta* na zona de leitura, esqueleto e área sem faixa)
- Modify: `test/features/reader/presentation/scroll_jump_strips_widget_test.dart` (#42)

**Interfaces:**
- Consumes: `StripPaint`, `debugStripPaint`, `debugUncoveredPaint`, `readingSpeedFor` (Task 2.4).
- Produces: `_Report` com `backgroundFrames`, `inklessFrames`, `inklessReadingFrames` (velocidade do quadro < `readingSpeedFor(_h)`), `skeletonFrames`, `uncoveredFrames`.

- [ ] **Step 1: Testes que falham.** Nos 6 casos, `expect(report.backgroundFrames, 0)` roda **por padrão**; nos "fronteira", as outras asserções ficam sob `if (fluidez)` até o PR 6. Caso novo: `'interruptor desligado: faixa sem tinta fica no fundo, como hoje'` (`GalleyReader(showTextPlaceholders: false)`, fronteira 8.000: `backgroundFrames > 0`). No teste do #42: o quadro sem faixa do salto mostra `genericSkeleton`, não fundo.
- [ ] **Step 2:** `flutter test <harness>` antes da troca do `observe` → os "fronteira" FAIL em `backgroundFrames` (hoje > 0).
- [ ] **Step 3: Trocar o `observe`** para o estado do sliver.
- [ ] **Step 4:** `flutter test <harness> test/features/reader/presentation/scroll_jump_strips_widget_test.dart` → PASS.
- [ ] **Step 5: Commit** `test(scroll): harness conta fundo, esqueleto e tinta pelo estado do sliver`.

### Task 4.4: Fechamento do PR 4

- [ ] **Step 1:** F1–F2; `(cd tool/api_surface && dart test)` → PASS.
- [ ] **Step 2:** F3 com `fluidez/strip-costs` acrescido de uma linha `esqueleto` (custo de `paintStripSkeleton` por faixa, num `PictureRecorder`): esperado ≤ 0,1 ms por faixa; e `fluidez/fling`: 0 quadros com *fundo* nos casos de fronteira.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Added`: "`GalleyReader.showTextPlaceholders` (default `true`): in scroll mode, a strip whose text is not painted yet shows placeholder bars where its lines will be; set it to `false` to keep the plain page background." `### Changed`: "Scroll mode shows placeholder bars at the real line positions, instead of the plain background, while a strip's text is being prepared during a fast fling or at a chapter boundary; the text appears in place, without reflow." PENDENCIAS: esqueleto no paginado como candidato da 0.3.0.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 5 — `perf(layout)`: 1ª página cedo

Worktree `.worktrees/perf-primeira-pagina`, branch `perf/primeira-pagina`, de `origin/main`; começa junto com o PR 1; rebase em `main` antes de abrir (merge depois do 4).

### Task 5.1: Teste e investigação dos 35%

**Files:**
- Create: `test/features/layout/domain/first_page_early_test.dart`
- Leitura: `lib/src/features/layout/domain/block_layout.dart` (`FlowLayouter`, `:217`; `unit` `:453`; `_emitPage` `:2173`; `_warmStep` `:6226`), `lib/src/features/layout/domain/book_paginator.dart` (`_runUnits` `:1447`, `_ensureResources` `:1284`, `_load` `:1144`)

**Interfaces:**
- Consumes: `CountingMeasurer` (`test/support/counting_measurer.dart`, `calls`), `buildPaginator`, `readerBook`, `InProcessChapterSource` (como em `test/support/scheduler_rig.dart`).
- Produces: o achado (causa no código, com prova) e a classificação do portão: **local** (correção no fluxo ou no paginador sem mudar quebra) ou **parar** (reestrutura o `FlowLayouter` ou muda quebra).

- [ ] **Step 1: Teste que falha**

```dart
test('paginado: a 1ª página entra no índice com ≤ 2× as medições dos '
    'parágrafos dela (60.000 palavras, medidor falso)', () async {
  // 1 capítulo, 1.500 parágrafos de 40 palavras; passos de 1.000 µs no FakeClock
  // até index.pageCountOf(0) >= 1; callsAtFirst = measurer.calls
  final first = await paginator.page(0);
  expect(callsAtFirst, lessThanOrEqualTo(2 * first.paragraphs.length),
      reason: 'medições até a 1ª página: $callsAtFirst de ${measurer.calls}');
});
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/first_page_early_test.dart` → FAIL (~35% das medições do capítulo).
- [ ] **Step 3: Investigar.** Sonda temporária, fora do commit: medições e tempo por fase até a 1ª página (carga, `_ensureResources`, `_makeFlow`, aquecimento de intrínsecas, unidades do fluxo), nos modos paginado e rolagem (na rolagem, até o fluxo passar da 1ª faixa). Isolar a causa com um contador ou teste.
- [ ] **Step 4: Rascunho do entregável** em `docs/PENDENCIAS.md` (`### 1ª página cedo (D4)`): medições e tempo por fase nos dois modos, a causa com arquivo:linha e a prova, a correção proposta e o que ela muda. Commit `docs: investigação da 1ª página cedo` (com o teste marcado `skip: 'até a correção do PR 5'`).
- [ ] **Step 5: PORTÃO — parar e reportar ao controlador** a classificação. Com **parar**, o controlador leva os números ao usuário; ele decide se as faixas parciais ficam na 0.2.4. Nesse caso a Task 5.2 não roda, o PR 5 sai só com o entregável, e o PR 6 pula as Tasks 6.3–6.4 (meta 2 só para capítulos até ~15.000 palavras, escrito na PENDENCIAS e no PR).

### Task 5.2: Correção local e oráculo (só com o portão em "local")

**Files:**
- Modify: os arquivos apontados na Task 5.1
- Modify: `benchmark/lib/src/modes/wide_paginate.dart` (checksum do índice por livro no BMF: `wide/index-checksum`, mesma conta de `indexChecksum` de `benchmark/flutter_layout/lib/paging.dart:179`, duplicada com um comentário apontando a outra: o app Linux não depende do pacote `benchmark`)
- Test: `first_page_early_test.dart` (tira o `skip`), `test/features/reader/presentation/continuous_animation_widget_test.dart`

**Interfaces:**
- Produces: nenhuma API; índice e quebras idênticos.

- [ ] **Step 1: Teste de regressão (guarda)** `'paginado: virada para o capítulo longo seguinte, ainda não paginado, chega à página 1 dele'`.
- [ ] **Step 2:** tirar o `skip`; `flutter test test/features/layout/domain/first_page_early_test.dart` → FAIL.
- [ ] **Step 3: Implementar a correção.**
- [ ] **Step 4: Oráculo.** `flutter test test/features/layout` → PASS sem mudar asserção. De `benchmark/`, `dart run tool/bench.dart wide --out wide-<lado>.json` na head e numa worktree da merge-base → `wide/index-checksum` e `wide/pages` iguais. O `first_page_early_test` → PASS.
- [ ] **Step 5: Commit** `perf(layout): 1ª página entra no índice sem medir um terço do capítulo` e `bench(wide): checksum do índice por livro`.

### Task 5.3: Fechamento do PR 5

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/strip-costs`: medições até a 1ª página (60.000 palavras: 536 de 1.550 → ≤ 2× as da página) e tempo da 1ª página no paginado (124–288 ms → esperado poucos ms).
- [ ] **Step 3:** F4 (o `instructions` cobre `layout/*`; nenhum > +0,5%).
- [ ] **Step 4: F5.** CHANGELOG `### Changed`: "The first page of a long chapter not laid out yet is ready much sooner: it no longer waits for about a third of the chapter to be measured (60,000 words: from 536 measurements and <antes> ms to <depois> and <depois> ms)", com os números do Step 2. PENDENCIAS: a seção `### 1ª página cedo (D4)` passa a "resolvido", com os números.
- [ ] **Step 5:** F6 (o corpo do PR leva o entregável da investigação); **F7 (controlador)**.

---

## PR 6 — `fix(reader)`: capítulo seguinte

Worktree `.worktrees/fix-capitulo-seguinte`, branch `fix/capitulo-seguinte`, de `main` com os PRs 4 e 5. Se o portão da Task 5.1 parou, pular as Tasks 6.3 e 6.4.

### Task 6.1: `BookPaginator.stepChapter`

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart` (`_step` `:512`, `_release` `:1106`)
- Test: `test/features/layout/domain/reading_modes_test.dart`

**Interfaces:**
- Produces: `Future<LayoutStep> stepChapter(int spine, {int budgetMicros = 4000})`: avança o layout do capítulo `spine` (carrega se preciso) sem mudar o alvo; devolve `complete` quando ele fica completo, `progressed` antes. O capítulo entra no conjunto que `_release` mantém até completar ou até outro `stepChapter`. Serial com `step`/`preparePage` (`_serial`).

- [ ] **Step 1: Testes que falham**

```dart
test('stepChapter: põe o capítulo pedido sem mudar o alvo; um step no meio não o solta', ...);
// alvo no fim do capítulo 0 pronto; stepChapter(1) em passos de 1.000 µs, intercalado com step(alvo);
// no fim, index.isComplete(1); o índice do capítulo 1 igual ao de um paginador que o pôs pelo step
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/reading_modes_test.dart` → FAIL.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS; `flutter test test/features/layout` → PASS.
- [ ] **Step 5: Commit** `feat(layout): passo do paginador num capítulo pedido, sem mudar o alvo`.

### Task 6.2: Capítulo seguinte com prazo — domínio, agendador, sessão e vista

**Files:**
- Create: `lib/src/features/reader/domain/chapter_demand.dart`
- Create: `test/features/reader/domain/chapter_demand_test.dart`
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart`, `lib/src/features/reader/presentation/reader_session.dart`, `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_report`)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, o harness

**Interfaces:**
- Consumes: `stepChapter` (Task 6.1); `ScrollWindow`, `readingSpeedFor` (Task 2.4).
- Produces:
  ```dart
  typedef ChapterDemand = ({int spine, bool urgent, bool beforeWindow});
  const double kChapterUrgentHorizonSeconds = 0.7;
  const double kChapterRestScreens = 3;
  List<ChapterDemand> chapterDemands({
    required double top, required double viewportExtent, required double velocity,
    required int spine, required double chapterStart, required double chapterEnd,
    required int chapterCount, required bool Function(int spine) laidOut,
    double? windowDeadline,   // s até a 1ª faixa da janela sem tinta; null = janela pronta
  });
  // LayoutScheduler
  void demandChapters(List<ChapterDemand> demands);
  // ReaderSession
  void demandChapters(List<ChapterDemand> demands);   // repassa sem repetir lista igual
  ```
  Regras: indo para a frente, o seguinte com `d = chapterEnd − (top + viewportExtent)`, urgente se `d ≤ |v| × 0,7`; para trás, o anterior com `d = top − chapterStart`; em repouso, o seguinte se `d ≤ 3 telas` e o anterior se `top − chapterStart < 3 telas`, ambos de fundo; nunca um capítulo já posto. `beforeWindow = windowDeadline != null && d / |v| < windowDeadline` (empate → a janela). No agendador: urgente na fase 4, antes da janela com `beforeWindow`, depois sem; de fundo, nas fatias de fundo depois do trabalho de fundo; `source.focus` inclui os capítulos pedidos.

- [ ] **Step 1: Testes que falham**

```dart
// chapter_demand_test.dart
expect(chapterDemands(top: 0, viewportExtent: 700, velocity: 0, spine: 1, chapterStart: 0,
    chapterEnd: 2000, chapterCount: 3, laidOut: (_) => false),
    [(spine: 2, urgent: false, beforeWindow: false), (spine: 0, urgent: false, beforeWindow: false)]);
// a 8.000 px/s com d = 5.000 → urgente (5.000 ≤ 5.600); com d = 6.000 → nada
// para trás a −8.000 com top − start = 1.000 → anterior urgente
// windowDeadline 0,2 e d/|v| 0,1 → beforeWindow true; empate → false
// capítulos de 300 px (mais curtos que a tela) — Review Focus 3: um relatório pede cada capítulo uma vez
// layout_scheduler_test.dart
test('demanda urgente com beforeWindow: o passo do capítulo antes da janela; sem ele, depois', ...);
test('demanda de fundo: só em fatias de fundo, sem nenhuma urgente', ...);
// harness (com animação do app)
testWidgets('parado a 1 faixa da borda: a 1ª faixa do seguinte em ≤ 60 quadros, '
    'e o capítulo inteiro pronto sem rolar', ...);   // hoje não sai
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/chapter_demand_test.dart test/features/reader/domain/layout_scheduler_test.dart` e o caso do harness → FAIL.
- [ ] **Step 3: Implementar** (a vista calcula `windowDeadline` pela 1ª faixa da janela sem snapshot e chama `session.demandChapters` a cada relatório e a cada mudança de janela).
- [ ] **Step 4:** os comandos → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): capítulo seguinte com prazo, de fundo em repouso e urgente perto da borda`.

### Task 6.3: Faixas parciais (só com o portão em "local")

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart` (`_runUnits` `:1447`, `_addScroll` `:1569`, `_deliverScroll` `:1587`, `_strips` `:1740`), `lib/src/features/layout/domain/block_layout.dart` (o que a Task 5.1 apontou para expor o y assentado), `lib/src/features/layout/domain/memory_window.dart` (`offer` `:424`)
- Modify: `benchmark/lib/src/modes/wide_paginate.dart` (passada de rolagem: cada faixa publicada comparada com a final; BMF `wide/scroll-partial-mismatch`)
- Create: `test/features/layout/domain/partial_strips_test.dart`

**Interfaces:**
- Produces: na rolagem, durante o layout de um capítulo, `index.pageCountOf(spine)` cresce com as faixas publicadas (regra das Global Constraints), `index.isComplete(spine)` só no fim; cada faixa publicada vai à `MemoryWindow` uma a uma (`offer`); ao completar, valem as regras de hoje (capítulo inteiro preso se ≤ 2.000 parágrafos). `_window()` não muda no paginado.

- [ ] **Step 1: Testes que falham**

```dart
// partial_strips_test.dart — oráculo: cada faixa publicada == a mesma faixa do capítulo completo
// (start, positions, items, clip), e nenhuma é republicada
for (final caso in ['margem negativa', 'float', 'tabela', 'imagem cruzando a borda', 'longo'])
  test('faixas parciais idênticas às do capítulo inteiro: $caso', ...);
test('a 1ª faixa sai antes de o capítulo completar (passos de 1.000 µs)', ...);
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/partial_strips_test.dart` → FAIL (nada sai antes do fim).
- [ ] **Step 3: Implementar**, de preferência pela página infinita cortada no "y assentado" (A6, opção 2, com o mesmo `_strips`); outra forma só se o oráculo do Step 1 der o mesmo resultado. O fragmentainer finito (A6, opção 1) está descartado.
- [ ] **Step 4:** o comando → PASS; `flutter test test/features/layout` → PASS; `dart run tool/bench.dart wide --out wide.json` (de `benchmark/`) → `wide/scroll-partial-mismatch` = 0.
- [ ] **Step 5: Commit** `fix(layout): rolagem publica as faixas do capítulo em layout assim que assentam`.

### Task 6.4: Extensão com prefixo exato (só com o portão em "local")

**Files:**
- Modify: `lib/src/features/reader/domain/scroll_extent.dart` (`ScrollExtentModel`), `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_sync` `:1121`, `ScrollStrips.setCount` `:107`)
- Test: `test/features/reader/domain/scroll_extent_test.dart`, `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: faixas parciais no índice (Task 6.3).
- Produces: `bool setPrefix(int spine, double prefix)` no `ScrollExtentModel` (extensão = `max(estimativa, prefix + 1 faixa)`, `isExact` falso); `setExact` continua ao completar. Correção ao completar: abaixo da tela se o leitor está no prefixo; senão `scrollOffsetCorrection` pela âncora, como hoje.

- [ ] **Step 1: Testes que falham**

```dart
test('setPrefix: max(estimativa, prefixo + 1 faixa); não exato', ...);
testWidgets('completar com o leitor no prefixo: a correção cai abaixo da tela, conteúdo visível parado', ...);
testWidgets('completar: nenhuma faixa já pintada é remontada', ...);   // debugBuiltKeys sem repetição
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/scroll_extent_test.dart test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS; **Vizinhos** → PASS (se o quadro sem faixa do #42 zerou, apertar a asserção dele para 0).
- [ ] **Step 5: Commit** `fix(reader): capítulo em layout entra na rolagem com o prefixo exato`.

### Task 6.5: Harness da fronteira

**Files:**
- Modify: o harness (tira `GALLEY_FLUIDEZ`; "fronteira" com todas as asserções), `benchmark/flutter_layout/lib/fluidez_benches.dart` (caso "parado a 1 faixa da borda": tempo até a 1ª faixa do capítulo seguinte)

- [ ] **Step 1:** nos 3 casos "fronteira", `expect(report.uncoveredFrames, lessThanOrEqualTo(2)); expect(report.backgroundFrames, 0)`, e caso novo `'arremesso em direção à borda: a 1ª faixa do seguinte existe antes de a borda entrar na tela'`.
- [ ] **Step 2:** `flutter test <harness>` → PASS em todos, sem variável de ambiente (hoje 19–28 quadros sem faixa a 5.000 e 8.000). Sem a Task 6.3, valer só com capítulos ≤ ~15.000 palavras (os do harness são de 200 parágrafos).
- [ ] **Step 3: Commit** `test(scroll): fronteira de capítulo no harness padrão`.

### Task 6.6: Fechamento do PR 6

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling` (fronteira, livro de 3.000/60.000 palavras alternados) e o caso "parado": esperado 0 quadros com *fundo*, ≤ 2 sem faixa; o seguinte posto sem rolar (hoje estimado depois de 21 s); estouros de fatia do trabalho novo ≤ 8 ms (os de `_prepare`/`_makeFlow` reportados).
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed the next chapter in scroll mode staying unlaid (the screen showing only the background, for seconds or indefinitely while the app animated) when the reader stopped near a chapter end or flung across it: it is now laid out ahead without requesting frames at rest, urgently when the reader heads toward the edge, and its strips appear as soon as they are laid out." PENDENCIAS: fechar a ideia "emitir as faixas em fatias" da seção `### #52`; com o portão parado, registrar a meta 2 só para capítulos curtos.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 7 — `perf(reader)`: destino do arremesso

Worktree `.worktrees/perf-destino-arremesso`, branch `perf/destino-arremesso`, de `main` com o PR 6.

### Task 7.1: Plano do arremesso no domínio

**Files:**
- Create: `lib/src/features/reader/domain/fling_plan.dart`
- Create: `test/features/reader/domain/fling_plan_test.dart`

**Interfaces:**
- Produces:
  ```dart
  final class FlingPlan { double get start; double get end; List<({double t, double x})> get samples; }
  FlingPlan planFling({required double start, required double Function(double t) x,
      required bool Function(double t) isDone, double frame = 1 / 60, double maxSeconds = 10});
  typedef StripSpan = ({double top, double bottom});
  typedef FlingClasses = ({List<int> destination, List<int> tail, Set<int> flying});
  FlingClasses classifyFling(FlingPlan plan, List<StripSpan> strips,
      {required double viewportExtent, required double readingSpeed});
  ```
  Velocidade de uma faixa = a menor `|Δx/Δt|` entre amostras em que ela cruza `[x, x + viewportExtent)`; D, T e S pelas Global Constraints; índices em `strips`.

- [ ] **Step 1: Testes que falham**

```dart
test('Clamping a 8.000 px/s: destino ~7.186 px; cauda pela forma fechada', () {
  final sim = ClampingScrollSimulation(position: 0, velocity: 8000);
  final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
  expect(plan.end, closeTo(7186, 5));
  // tL = bisseção em sim.dx(t) = 2.100; a 1ª faixa de T contém sim.x(tL) (± 1 faixa de 700 px)
});
test('Bouncing: o mesmo contrato', ...);
test('faixas de S nunca em D nem T; D cruza [end, end + 700)', ...);
test('teto de 10 s numa simulação que não acaba', ...);
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/fling_plan_test.dart` → FAIL.
- [ ] **Step 3: Implementar** (domínio sem `dart:ui`; o teste importa a física do Flutter).
- [ ] **Step 4:** o comando → PASS.
- [ ] **Step 5: Commit** `feat(reader): plano do arremesso amostrado da simulação`.

### Task 7.2: Física da vista, montagem pelo plano e queda para a janela

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`Scrollable(` `:1596`: `physics:`; `_report`)
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`focusScroll`, `updateScrollWindow`, `_mount`)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `planFling`, `classifyFling` (Task 7.1); `chapterDemands`/`demandChapters` (Task 6.2); `capStrips` (Task 2.4).
- Produces:
  - `ScrollPhysics` privada da vista com `applyTo` e `createBallisticSimulation` que chama o `super` e publica a simulação (com o `position.pixels`); instalada em `Scrollable(physics: ...)` sobre a física do `ScrollConfiguration`, que não muda. Toda simulação nova substitui o plano.
  - `typedef FlingTargets = ({List<PageKey> destination, List<PageKey> tail, Set<PageKey> flying});` em `reader_session.dart`; `focusScroll(..., FlingTargets? fling)`, `updateScrollWindow(window, {FlingTargets? fling})`; `@visibleForTesting FlingTargets? get flingTargets`.
  - Montagem com plano: visíveis, D, T, a janela fora de S e 1 atrás, nessa prioridade, com `capStrips`. Destino noutro capítulo: `(spine: <capítulo de D>, urgent: true, beforeWindow: true)` em `session.demandChapters`, junto com as demandas de `chapterDemands`.
  - O plano cai para a janela quando a atividade deixa de ser `BallisticScrollActivity` (toque), quando `|v| < L` ou no fim da rolagem; as faixas de D soltas contam como desperdiçadas.

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('arremesso a 8.000: flingTargets com D no destino; S nunca em debugBuiltKeys', ...);
testWidgets('toque no meio do arremesso: plano nulo e visíveis com tinta em ≤ 2 quadros', ...);
testWidgets('re-arremesso: plano refeito para o destino novo', ...);
testWidgets('correção de extensão no arremesso (applyNewDimensions): plano refeito', ...);
testWidgets('repouso: PositionSettled no mesmo quadro de hoje ou antes', ...);   // guarda
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL nos novos.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `perf(reader): arremesso monta o destino primeiro e pula as faixas voando`.

### Task 7.3: Harness do PR 7

**Files:**
- Modify: o harness

- [ ] **Step 1: Asserções novas.** "longo" 5.000 e 8.000 passam a exigir `backgroundFrames == 0`, `inklessReadingFrames == 0` e tinta faltando só em faixas de `session.flingTargets!.flying`; 2.000 sem mudança. A 8.000: `built ≤ |D| + |T| + 2` (com o PR 2 eram ~14) e D com tinta antes da chegada. Casos novos: toque no meio do arremesso, re-arremesso, correção de extensão durante o arremesso (fronteira estimada).
- [ ] **Step 2:** `flutter test <harness>` → PASS em todos.
- [ ] **Step 3: Commit** `test(scroll): harness do destino do arremesso`.

### Task 7.4: Fechamento do PR 7 e meta de CPU

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2: Meta 6 (CPU), método.** Três builds `flutter build linux --profile` de `benchmark/flutter_layout`: **main** = `.worktrees/fluidez-cpu-base` (Task 1.1, Step 9); **PR 2** = worktree destacada no merge do PR 2 em `main`; **PR 7** = esta branch. Governador `performance`. 5 processos por lado, intercalados (main, PR 2, PR 7, …), cada um `--bench fluidez/fling --iterations 2 --timing`; do caso "longo 8.000" (dentro do capítulo), as medianas de: fatias-ms (montagem), fatias + build-ms (UI), raster-ms, processo-ms (`utime + stime`, resolução de 1 tick), montadas, desperdiçadas e nunca-pintadas. Saídas em `.superpowers/fluidez/pr7/cpu-<lado>-<i>.txt`; tabela no corpo do PR.
- [ ] **Step 3: Conferir as metas.** Obrigatória: fatias-ms do PR 7 < PR 2, e processo-ms do PR 7 ≤ PR 2. Meta do usuário: processo-ms do PR 7 < main. Se essa falhar só porque `main` tem `nunca-pintadas > 0`, não forçar: reportar os números ao usuário.
- [ ] **Step 4:** F3 (`fluidez/fling`, `fluidez/memory`): p90 de build e raster sem piora além do ruído contra `main`; maior fatia nova ≤ 8 ms. F4.
- [ ] **Step 5: F5.** CHANGELOG `### Changed`: "During a long fling in scroll mode, the strips where the fling will stop are prepared first, from the scroll physics, and the strips that pass too fast to read are not prepared: at 8,000 px/s, <antes>→<depois> strips prepared and <antes>→<depois> ms of layout work per fling", com os números do Step 2 (PR 2 → PR 7). PENDENCIAS: a tabela de CPU da meta 6; um só shaping por parágrafo (R4/E8), soltar os parágrafos depois do `Picture` (E9), shaping em isolates (#30604) e indicador de posição (E13) como fora do escopo.
- [ ] **Step 6:** F6; **F7 (controlador)**. Depois do merge, a 0.2.4 segue a esteira de lançamento (fora deste plano).
