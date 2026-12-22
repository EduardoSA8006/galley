# Galley — Fluidez da rolagem contínua, camadas 1 e 2 (0.2.4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Nenhuma faixa vazia no arremesso dentro do capítulo, fronteira de capítulo sem tela de fundo e vizinhas do paginado prontas sem gesto, em 7 PRs que saem juntos na 0.2.4.

**Architecture:** O agendador para de descartar a página ainda pedida e ganha uma faixa de "fundo" no `FrameDriver`, que nunca pede quadro. A vista informa uma janela à frente pela velocidade, montada em ordem de prioridade com teto de 8, e pinta o esqueleto das linhas onde falta tinta. O capítulo seguinte vira item com prazo, publicado em faixas parciais se o portão do PR 5 deixar, e a física do arremesso escolhe o que montar.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (benchmarks do CI em 3.47.5). Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-18-galley-fluidez-rolagem-design.md`. Insumos: `.superpowers/fluidez/medicao-interna.md` (números de hoje), `.superpowers/fluidez/experimento-E1-E2.patch` (ponto de partida, não verdade), regras em `.superpowers/otimizacao/brief-impl.md`. As linhas citadas são da `origin/main` em 8dd54175 (com o #90).

## Mapa dos PRs

| PR | Branch | Worktree | Parte de | Tarefas | Pode correr junto com |
|---|---|---|---|---|---|
| 1 `fix(reader)`: livelock | `fix/livelock-rolagem` | `.worktrees/fix-livelock` | `origin/main` | 1.1–1.4 | 5 |
| 5 `perf(layout)`: 1ª página cedo | `perf/primeira-pagina` | `.worktrees/perf-primeira-pagina` | `origin/main` | 5.1–5.3 | 1, 2, 3, 4 (merge depois do 4) |
| 2 `fix(reader)`: agenda da rolagem | `fix/agenda-rolagem` | `.worktrees/fix-agenda-rolagem` | `main` com o PR 1 | 2.1–2.6 | 5 |
| 3 `fix(reader)`: vizinha do paginado | `fix/vizinha-paginado` | `.worktrees/fix-vizinha-paginado` | `main` com o PR 2 | 3.1–3.2 | 4 (merge antes dele) |
| 4 `feat(reader)`: esqueleto e interruptor | `feat/esqueleto-rolagem` | `.worktrees/feat-esqueleto` | `main` com o PR 2 | 4.1–4.4 | 3 |
| 6 `fix(reader)`: capítulo seguinte | `fix/capitulo-seguinte` | `.worktrees/fix-capitulo-seguinte` | `main` com os PRs 4 e 5 e a decisão do portão | 6.1–6.6 | — |
| 7 `perf(reader)`: destino do arremesso | `perf/destino-arremesso` | `.worktrees/perf-destino-arremesso` | `main` com o PR 6 | 7.1–7.4 | — |

Ordem de merge (fila, depois do CI verde, fora deste plano): **1 → 2 → 3 → 4 → 5 → 6 → 7**; a 0.2.4 sai depois do 7. Criar cada worktree da raiz do repo (`/home/eduardo8006/Documentos/projetos/galley`): `git fetch origin && git worktree add .worktrees/<worktree> -b <branch> origin/main`.

## Global Constraints

Valores copiados da spec; todo task os inclui.

- **Limiar de leitura `L` = 3 alturas de tela por segundo** (2.100 px/s em 700 px). Faixa acima de `L` é "voando". Zona de leitura: quadros com velocidade < `L`, mais o repouso.
- **Janela:** `N = clamp(ceil(|v| × 0,25 s ÷ altura da faixa) + 1, 2, 4)` no sentido do movimento, mais 1 atrás; em repouso, 1 à frente e 1 atrás. Parado é `|v| < 1 px/s`. No arraste, `v` é a média de `Δdeslocamento ÷ Δtempo` dos quadros dos últimos ~100 ms; no arremesso e na rolagem programada, `position.activity.velocity`.
- **Teto: no máximo 8 faixas montadas**; acima, sai primeiro a de trás e depois as mais distantes da janela. `kMaxCachedPictures = 8` não muda.
- **Faixa de fundo do driver:** nunca pede quadro; com quadro a caminho, uma fatia logo depois dele se nesse quadro não rodou urgente; sem quadro, por `Timer`, como a ociosa. Urgente > fundo > ocioso, uma fatia por vez; com quadros desligados ou binding travado, segue os ramos da ociosa (com o app oculto e nenhum callback de quadro pendente, ela roda por `Timer`, como a ociosa de hoje). **Nada novo usa `scheduleTask`** nem consulta a `schedulingStrategy` em laço.
- **Ordem da fatia urgente:** (1) conteúdo das visíveis; (2) pintura das visíveis; (3) `step` só se o alvo não está pronto; com ele pronto, `retarget(alvo)` do paginador (foco da `MemoryWindow`, alvo e liberação, sem unidade de layout); (4) conteúdo e pintura da janela, em ordem de prioridade; (5) nada mais.
- **Capítulo seguinte:** em repouso, a ≤ 3 telas da borda → fundo; indo em direção à borda → urgente quando a distância ≤ `|v| × 0,7 s`; contra a janela, prazo mais cedo (distância ÷ `|v|`), empate → a pintura ganha.
- **Faixas parciais:** a faixa `k` sai quando o fluxo passa de `(k + 1) × altura + 1 faixa de folga`; faixa publicada é final; extensão = `max(estimativa, prefixo + 1 faixa)`.
- **Esqueleto:** um retângulo arredondado por linha (altura ~60% da linha), na cor do texto do tema mostrado a ~12% (8–16%), imagens a ~6%; genérico entre as margens, na altura de linha do corpo, com uma linha curta (~60%) a cada 6; sem título, estático, troca imediata, sem semântica, nenhum `ui.Paragraph`, nada retido além do quadro, ≤ 0,1 ms por faixa no desktop.
- **Arremesso:** amostrar a simulação a ~1 quadro até `isDone` (teto 10 s). D = faixas que cruzam `[x_end, x_end + altura da tela)`; T = do caminho com velocidade < `L`, por chegada; S = do caminho com velocidade ≥ `L`, nunca montadas no arremesso.
- **Fatias:** nenhuma fatia do trabalho novo passa de **8 ms** (2× o orçamento a 60 Hz); os estouros de `_prepare`/`_ensureResources`/`_makeFlow` são reportados, não corrigidos.
- **Bateria:** com o leitor parado, nenhum quadro pedido para adiantar trabalho; no máximo 1 quadro por mudança de extensão.
- **`goTo`, virada e repaginação** (`_request`, `beginReconfigure`/`reconfigured`) zeram a janela (volta a `kRestingWindow`), as demandas de capítulo e o plano do arremesso: o `_report` não roda com `_jump` ativo (`galley_scroll_view.dart:1320`).
- **Área segura (#90):** "visível" é a área pintada inteira, inclusive sob a barra; topo de leitura, sonda e pouso seguem `scrollLanding`.
- **Arquitetura:** domínio em Dart puro (sem `dart:ui`) em `lib/src/features/reader/domain`; a física entra só pela vista (`presentation/scroll`) como `x(t)` amostrável. Comentários em pt-BR.
- **Testes:** defeito com teste que falha antes; código mexido com regressão; teste de "nenhum evento" com controle positivo; predicados com teto, não contagem fixa de quadros; os que já passam hoje vão marcados **guarda** no corpo do PR. Teste de parede que falhar: rodar de novo isolado.
- **Tag `timing`:** o harness de fluidez e os testes de quadro por relógio real deste plano levam `@Tags(['timing'])`, ficam fora da execução padrão e rodam num job próprio do CI (Task 1.1).
- **Regras do repo:** commits em pt-BR `tipo(escopo): ...`, **sem Co-Authored-By nem menção a IA**; nunca `--no-verify`, `git stash`, force-push, nem `kill` em processo alheio; governador da CPU em `performance` (não restaurar). Implementador não faz push nem abre PR.
- **CHANGELOG** em inglês, um item curto por PR em `## Unreleased`, com os números vindos do F3 (marcadores `<F3: …>` até lá). **`docs/PENDENCIAS.md`** atualizado em todo PR, na seção `## Fluidez da rolagem (0.2.4)` criada no PR 1.
- **Vizinhos** (todo PR): `flutter test test/api/scroll_request_after_ready_test.dart test/features/reader/presentation/galley_scroll_view_test.dart test/features/reader/presentation/scroll_jump_strips_widget_test.dart test/features/reader/presentation/galley_controller_test.dart test/features/reader/presentation/pending_frame_callback_widget_test.dart test/features/reader/data/scheduler_frame_driver_test.dart test/features/layout/domain/reading_modes_test.dart test/features/reader/presentation/scroll_open_mid_section_widget_test.dart test/features/reader/presentation/continuous_animation_widget_test.dart test/features/reader/presentation/page_store_test.dart test/features/reader/presentation/galley_paged_view_test.dart test/features/reader/domain/layout_scheduler_test.dart` (#41, #42, #50, #51, #52, #53 e área segura).
- **Harness** = `test/features/reader/presentation/scroll_fling_blank_strips_widget_test.dart`. Os "longo" deixam de depender de `GALLEY_FLUIDEZ=1` no PR 2; os "fronteira", no PR 6; do PR 4 em diante, "0 quadros com *fundo*" vale nos 6.

### Fechamento padrão (F1–F7)

- **F1.** `git fetch origin && git rebase origin/main` (tudo commitado; sem stash).
- **F2.** `flutter analyze` → `No issues found!`; `dart format --set-exit-if-changed lib test` → 0; **Vizinhos** → PASS; `flutter test --exclude-tags heavy,golden,timing` → PASS; `flutter test --tags timing` → PASS.
- **F3. (controlador, um PR por vez)** `benchmark/tool/fluidez_antes_depois.sh <N> <bench>...` (Task 1.1): mede `antes` (worktree `.worktrees/fluidez-antes-pr<N>`) e `depois` (a branch), 3 rodadas intercaladas, saídas em `.superpowers/fluidez/pr<N>/`. A tabela antes/depois (medianas) vai ao PR e preenche os `<F3: …>`.
- **F4. (controlador, um PR por vez)** de `benchmark/`: `dart run tool/bench.dart instructions --base $(git merge-base origin/main HEAD) --head HEAD --counter perf --out <pr>/instr.json --report <pr>/instr.md` → nenhuma regressão > 0,5%; `dart run tool/bench.dart ab --base $(git merge-base origin/main HEAD) --head HEAD --out <pr>/ab.json` → nenhum IC 95% inteiro acima de +5%. Nunca `--base origin/main`. Regressão só com aceite do usuário, registrado no PR.
- **F5.** CHANGELOG e PENDENCIAS da tarefa; `git commit -m "docs: CHANGELOG e pendências de <tema>"`.
- **F6.** Relatório ao controlador (≤ 12 linhas: commits, teste que falhava antes/depois, ganho, vizinhos, analyze/format/testes, dúvidas).
- **F7. (controlador)** `git push -u origin <branch>`; `gh pr create` com corpo curto: problema, mudança, testes (guardas marcadas), tabela do F3, gates. Sem `Fixes #`.

## Review Focus

1. **Inversão de sentido no meio do arraste:** a janela troca de lado e as faixas além de ±1 do lado velho saem — teste na Task 2.4.
2. **Troca de fonte (repaginação) durante o arremesso:** nenhuma chave velha montada; janela, demandas e plano zerados — testes nas Tasks 2.5, 6.2 e 7.2.
3. **`goTo` durante o arremesso** (o `_report` não roda com `_jump`): janela, demandas e plano zerados; o capítulo demandado é solto — testes nas Tasks 6.2 e 7.2.
4. **Bateria com o leitor parado:** 0 quadros por fatia de fundo e ≤ 1 por mudança de extensão — testes nas Tasks 2.4 e 6.4.
5. **Laço do #198289:** ≤ 2 consultas à `schedulingStrategy` por quadro e fila do binding vazia no arremesso com animação — guarda na Task 2.5.
6. **App oculto com trabalho de fundo:** com callback de quadro pendente, espera sem `Timer` em laço e volta com os quadros; sem callback, roda por `Timer` (registrado nas PENDENCIAS) — teste na Task 2.1.
7. **Capítulos mais curtos que uma tela:** cada capítulo demandado uma vez num relatório — teste na Task 6.2.
8. **Troca de tema no arremesso com faixas em esqueleto:** esqueleto no tema novo, nenhum quadro misturado — teste na Task 4.2.
9. **CI:** o harness `timing` fora dos jobs comuns e verde no job próprio — Task 1.1.

---

## PR 1 — `fix(reader)`: livelock

Worktree `.worktrees/fix-livelock`, branch `fix/livelock-rolagem`.

### Task 1.1: Harness, benches, instrumentação, tag `timing` e script do F3

**Files:**
- Cherry-pick: `df7eafa5` (harness), `b1aeb984` (`benchmark/flutter_layout/lib/fluidez_benches.dart`, `main.dart`)
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart` (`sliceOverruns`/`maxSliceMicros` `:227-234`; `_metered` `:240-263`)
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`_startBuilder` `:499`)
- Modify: `benchmark/flutter_layout/lib/fluidez_benches.dart` (`_fling` `:422`), o harness
- Modify: `dart_test.yaml`, `.github/workflows/ci.yml` (job `analyze-test` `:37`; novo job `timing` ao lado do `heavy` `:160`)
- Create: `benchmark/tool/fluidez_antes_depois.sh`
- Modify: `docs/PENDENCIAS.md`
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/reader/presentation/page_store_test.dart`

**Interfaces:**
- Produces: `int get totalSliceMicros` e `void debugResetSliceStats()` (zera `maxSliceMicros` e `sliceOverruns`) no `LayoutScheduler`; `@visibleForTesting final Set<PageKey> debugBuiltKeys` na `PageStore`; no `_Report`, `maxMounted`, `built`, `wasted`; no `fluidez/fling`, uma linha `cpu` por caso; o script `fluidez_antes_depois.sh <N> <bench>...` (variável `ANTES` opcional com a worktree "antes").

- [ ] **Step 1: Worktree, base e cherry-pick**

```bash
git worktree add .worktrees/fix-livelock -b fix/livelock-rolagem origin/main
cd .worktrees/fix-livelock && git cherry-pick df7eafa5 b1aeb984
git tag fluidez-base $(git merge-base origin/main HEAD)   # local
```

- [ ] **Step 2: Testes que falham**

```dart
test('totalSliceMicros soma as fatias; debugResetSliceStats zera o máximo', () async {
  rig = await Rig.open();
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.driver.drain();
  final all = [...rig.driver.urgentMicros, ...rig.driver.idleMicros];
  expect(rig.scheduler.totalSliceMicros, all.fold(0, (a, b) => a + b));
  expect(rig.scheduler.maxSliceMicros, all.reduce(math.max));
  rig.scheduler.debugResetSliceStats();
  expect(rig.scheduler.maxSliceMicros, 0);
  expect(rig.scheduler.sliceOverruns, 0);
});
test('debugBuiltKeys: uma entrada por página cujo builder começou', () async {
  s = await _open();
  _want(s.rig, [..._current, _neighbors.first]);
  s.store.mount(_current, [_neighbors.first]);
  await s.rig.driver.drain();
  expect(s.store.debugBuiltKeys, {..._current, _neighbors.first});
});
```

- [ ] **Step 3:** `flutter test test/features/reader/domain/layout_scheduler_test.dart test/features/reader/presentation/page_store_test.dart` → FAIL (membros inexistentes).
- [ ] **Step 4: Implementar** (só leitura; nenhum comportamento muda). → o mesmo comando PASS.
- [ ] **Step 5: Harness e bench.** Harness: `@Tags(['timing'])` no arquivo; no `fling`, `debugBuiltKeys.clear()` no começo, `maxMounted = max(maxMounted, pages.debugMounted)` por quadro, `built`/`wasted` no fim, tudo no `toString`. Bench, por caso: `debugResetSliceStats()` antes; fatias (`totalSliceMicros` depois − antes), `maxSliceMicros`, `buildDuration` e `rasterDuration` (`addTimingsCallback`), `utime + stime` de `/proc/self/stat` (campos 14 e 15, em ticks de `getconf CLK_TCK`) do soltar até 500 ms depois de parar, montadas e desperdiçadas: `fluidez: <caso> <v>px/s cpu fatias-ms=… maior-fatia-ms=… build-ms=… raster-ms=… processo-ms=… montadas=… desperdicadas=…`.
- [ ] **Step 6: Conferir.** `GALLEY_FLUIDEZ=1 flutter test --tags timing <harness>` → os 6 casos falham como hoje e imprimem os campos novos. `cd benchmark/flutter_layout && flutter build linux --profile && ./build/linux/x64/profile/bundle/galley_flutter_layout --bench fluidez/fling --iterations 2 --timing` → linhas `cpu` presentes.
- [ ] **Step 7: Commit de instrumentação** (aplicável sozinho sobre `fluidez-base`): `git commit -m "bench(fluidez): CPU, maior fatia, faixas montadas e desperdiçadas no arremesso"`.
- [ ] **Step 8: Tag `timing` no CI.** `dart_test.yaml`: `timing:` com `timeout: 10m` e comentário no estilo do `heavy`. `ci.yml`: `--exclude-tags heavy,golden,timing` no `analyze-test`; job `timing` (cópia do `heavy` sem matriz, `timeout-minutes: 30`) com `flutter test --tags timing`. Conferir: `flutter test --exclude-tags heavy,golden,timing` não roda o harness; `flutter test --tags timing` roda. Commit `ci: tag timing para os testes de fluidez, em job próprio`.
- [ ] **Step 9: Script do F3** `benchmark/tool/fluidez_antes_depois.sh <N> <bench>...`: aborta se `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor` ≠ `performance`; "antes" = `$ANTES` ou `.worktrees/fluidez-antes-pr<N>` (cria com `git worktree add --detach`, ou faz `checkout --detach`, na `git merge-base origin/main HEAD`); `flutter build linux --profile` de `benchmark/flutter_layout` nos dois; 3 rodadas intercaladas (`antes`, `depois`) de `--bench <bench> --iterations 2 --timing`; saídas em `.superpowers/fluidez/pr<N>/<bench>-<lado>-<i>.txt`. `bash -n` → 0. Commit `bench(fluidez): script do antes e depois`.
- [ ] **Step 10: Base de CPU da meta 6.** `git worktree add --detach /home/eduardo8006/Documentos/projetos/galley/.worktrees/fluidez-cpu-base fluidez-base`; nela, `git cherry-pick df7eafa5 b1aeb984 <hash do Step 7>` → aplica sem conflito. O controlador guarda essa worktree até o PR 7.
- [ ] **Step 11: PENDENCIAS.** Criar `## Fluidez da rolagem (0.2.4)`: camada 3 fora (gravar o capítulo inteiro parado, `getThermalHeadroom`, orçamento calibrado por `FrameTiming`, ADPF); Android físico pendente (o emulador não representa); preempção do worker como limite conhecido. Commit `docs: pendências da fluidez da rolagem`.

### Task 1.2: A página ainda pedida não é descartada por foco novo

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart:279-288` (`_urgent`, laço das pedidas)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, o harness, `test/features/reader/presentation/continuous_animation_widget_test.dart`

**Interfaces:**
- Consumes: `ProbeChapterSource.holdChapter`/`chapterCalls` (`test/support/reader_fixture.dart`), `Rig`, `FakeFrameDriver.inFlight`.
- Produces: a página que volta de `preparePage` é presa se ainda está em `_wanted()`; só é descartada se não é mais pedida. A geração vale só para o resultado do `step`.

- [ ] **Step 1: Testes que falham**

```dart
test('livelock: com preparePage em voo, um focus noutra posição da mesma '
    'página e o mesmo pedido; a página volta presa e emitida', () async {
  rig = await Rig.open(chapters: 6);
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.driver.drain();
  final n = rig.paginator.index.firstPageOfChapter(4) + 1;
  expect(rig.paginator.pageIfReady(n), isNull);
  final p = rig.paginator.positionOf(n);
  final q = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
  expect(rig.paginator.pageOf(q), n);
  rig.source.holdChapter[4] = Completer<void>();
  rig.scheduler.focus(p, wantPages: [n]);
  final slice = rig.driver.pump();
  await pumpEventQueue();
  expect(rig.driver.inFlight, 1);                          // a fatia espera
  expect(rig.source.chapterCalls.last.spine, 4);           // esperando o capítulo 4
  rig.scheduler.focus(q, wantPages: [n]);
  final before = rig.changes;
  rig.source.holdChapter.remove(4)!.complete();
  await slice;
  expect(rig.scheduler.heldPages, hasLength(1));
  expect(rig.changes, greaterThan(before));
});
```

Harness, grupo **não** pulado `livelock (PR 1)`: `'capítulo longo a 8.000 px/s: nenhuma faixa nunca pintada, pior atraso ≤ 4 quadros'`, com o preparo do caso "longo" e `expect(report.neverPainted, 0); expect(report.worstLatency, lessThanOrEqualTo(4));`. Guarda em `continuous_animation_widget_test.dart`:

```dart
testWidgets('animação contínua: três viradas seguidas no paginado, a página '
    'final com snapshot em ≤ 10 quadros', (tester) async {
  final c = await _open(tester);
  final engine = readerEngineOf(c);
  for (var i = 0; i < 3; i++) { unawaited(c.nextPage()); await _frames(tester, 1); }
  await _frames(tester, 10, () => engine.pages!.snapshotOf(engine.session!.currentPage!) != null);
  expect(engine.pages!.snapshotOf(engine.session!.currentPage!), isNotNull);
  expect(engine.session!.currentPage!.local, 3);
  _expectSpinning(tester);
  await _close(tester, c);
});
```

(Usar o método de virada que o arquivo já usa nos testes do #53, se não for `nextPage`.)

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart --plain-name livelock` → FAIL (`heldPages` vazio); `flutter test --tags timing <harness> --plain-name livelock` → FAIL com `nunca-pintadas=8`, `pior-atraso=29q` (±ruído). As viradas passam (guarda).
- [ ] **Step 3: Implementar** em `_urgent`: com `generation != _generation`, `if (page != null && _wanted().contains(key) && !_held.containsKey(key)) _hold(key, page);` e `return true`.
- [ ] **Step 4:** os comandos → PASS; o harness imprime `nunca-pintadas=0`.
- [ ] **Step 5: Commit** `fix(reader): página pedida em voo não é descartada por foco novo da rolagem`.

### Task 1.3: `_stepReady` mantido no foco na mesma página

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart:136-160` (`focus`; `_stepReady = false` em `:149`)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`

**Interfaces:**
- Produces: `focus` não zera `_stepReady` quando `_paginator.pageOf(target)` é não nulo e igual ao do alvo anterior (mesma página: a `MemoryWindow` e a janela do paginador não mudam).

- [ ] **Step 1: Teste que falha**

```dart
test('_stepReady: focus na mesma página do alvo não rearma o step', () async {
  rig = await Rig.open(chapters: 6);
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.untilTargetReady();
  expect(rig.paginator.complete, isFalse);
  final p = rig.paginator.positionOf(0);
  final same = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
  expect(rig.paginator.pageOf(same), 0);
  rig.scheduler.focus(same);
  expect(rig.scheduler.targetReady, isTrue);
  final pages = rig.paginator.index.length;
  await rig.driver.urgentUpTo(1);
  expect(rig.paginator.index.length, pages);
  expect(rig.paginator.memory.current, 0);
  rig.scheduler.focus(rig.paginator.positionOf(3));
  expect(rig.scheduler.targetReady, isFalse);               // controle positivo
});
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart --plain-name _stepReady` → FAIL em `targetReady`.
- [ ] **Step 3: Implementar.** → **Step 4:** o comando e o arquivo inteiro → PASS.
- [ ] **Step 5: Commit** `fix(reader): foco na mesma página não rearma o passo do agendador`.

### Task 1.4: Fechamento do PR 1

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `ANTES=.worktrees/fluidez-cpu-base benchmark/tool/fluidez_antes_depois.sh 1 fluidez/fling`. Esperado dentro do capítulo a 8.000 px/s: nunca pintadas 7–8 → 0; quadros com faixa vazia ~95 → ~27 de 130.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed strips never painting during a fast fling in scroll mode: the page of a new strip was dropped every frame while being prepared (at 8,000 px/s, <F3: antes> → <F3: depois> of the new strips never painted)." PENDENCIAS: remover "`_focus` só com outras páginas rearma o `step`" da seção `### #42`; registrar o atraso de ~3 quadros por faixa que sobra (PR 2).
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 2 — `fix(reader)`: agenda da rolagem

Worktree `.worktrees/fix-agenda-rolagem`, branch `fix/agenda-rolagem`, de `main` com o PR 1.

### Task 2.1: Faixa de fundo no `FrameDriver`

**Files:**
- Modify: `lib/src/features/reader/domain/frame_driver.dart`
- Modify: `lib/src/features/reader/data/scheduler_frame_driver.dart` (`_kick` `:106`, `_onIdle` `:132`, `_start`, `_finish`, `cancel`)
- Modify: `test/support/fake_frame_driver.dart`
- Test: `test/features/reader/data/scheduler_frame_driver_test.dart`

**Interfaces:**
- Produces: `void background(FrameWork work)` em `FrameDriver` (dartdoc com a regra das Global Constraints; substitui o trabalho de fundo anterior; `cancel` o esquece). `FakeFrameDriver`: `background`, `int get backgroundSlices`, `bool get hasBackground`, `List<int> backgroundMicros`, `Future<void> backgroundOnly({int slices = 1})`; `pump` roda por quadro uma urgente (se há) e, sem urgente pendente depois dela, uma de fundo (se há), senão uma ociosa; `drain` inclui o fundo.

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('fundo: com um Ticker pedindo quadro, uma fatia por quadro, sem '
    'scheduleFrame; a ociosa fica parada', (tester) async {
  final ticker = Ticker((_) {})..start();
  addTearDown(ticker.dispose);
  var fundo = 0, ociosa = 0;
  final d = SchedulerFrameDriver()
    ..background((_) async { fundo++; return true; })
    ..idle((_) async { ociosa++; return true; });
  addTearDown(d.cancel);
  for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 16)); }
  expect(fundo, inInclusiveRange(19, 21));
  expect(ociosa, 0);
});
testWidgets('fundo: sem quadro a caminho, roda por Timer e não pede quadro', (tester) async {
  var fundo = 0;
  final d = SchedulerFrameDriver()..background((_) async { fundo++; return fundo < 5; });
  addTearDown(d.cancel);
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(tester.binding.hasScheduledFrame, isFalse);
  }
  expect(fundo, 5);                                          // controle positivo
});
testWidgets('fundo: urgente tem a vez; nenhum quadro roda urgente e fundo', (tester) async {
  // log de (currentFrameTimeStamp, 'u'|'f') nas duas filas, urgente com 5 fatias;
  // expect(nenhum carimbo com 'u' e 'f'); expect(primeiro 'f' depois do último 'u')
});
testWidgets('fundo: app oculto com callback de quadro pendente espera sem '
    'Timer em laço e volta com os quadros', (tester) async {
  final ticker = Ticker((_) {})..start();
  addTearDown(ticker.dispose);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  var fundo = 0;
  final d = SchedulerFrameDriver()..background((_) async { fundo++; return true; });
  addTearDown(d.cancel);
  for (var i = 0; i < 50; i++) { await tester.runAsync(() => Future<void>.delayed(Duration.zero)); }
  expect(fundo, 0);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 16));
  expect(fundo, greaterThan(0));
});
```

- [ ] **Step 2:** `flutter test test/features/reader/data/scheduler_frame_driver_test.dart` → FAIL (`background` não existe).
- [ ] **Step 3: Implementar.** Campos `_background`, `_backgroundRenewed`; no `_kick`, sem urgente e com fundo: com `_binding.hasScheduledFrame`, `addPostFrameCallback` sem `scheduleFrame`; senão `Timer(Duration.zero, …)`. No post-frame, roda só se o carimbo (`_binding.currentFrameTimeStamp`) difere do da última fatia urgente e do da última de fundo; senão espera o próximo. Binding travado e quadros desligados seguem os ramos da ociosa (`_retryLater`, `_afterFrame`). A ociosa só roda sem urgente e sem fundo.
- [ ] **Step 4:** o comando → PASS, com #36 e #51 verdes.
- [ ] **Step 5: Commit** `feat(reader): faixa de fundo no FrameDriver, sem pedir quadro`.

### Task 2.2: Agendador — ordem da fatia, `retarget`, janela e trabalho de fundo

**Files:**
- Modify: `lib/src/features/reader/domain/layout_scheduler.dart` (`focus` `:136`, `addUrgentWork` `:177`, `_urgent` `:275-317`, `_needsUrgent` `:388`, `_wanted`/`_missing`)
- Modify: `lib/src/features/layout/domain/book_paginator.dart` (`step` `:504-519`, `_window` `:1045`)
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/layout/domain/book_paginator_test.dart`

**Interfaces:**
- Consumes: `FrameDriver.background` (Task 2.1).
- Produces:
  - `void focus(DocumentPosition target, {List<int> wantPages = const [], List<int> aheadPages = const []})`: `wantPages` = visíveis; `aheadPages` = janela em ordem de prioridade, presas e soltas como as pedidas; `targetReady` continua só sobre alvo e `wantPages`.
  - `void addUrgentWork(FrameWork work, {bool ahead = false})`: sem `ahead`, fase 2; com `ahead`, fase 4.
  - `void addBackgroundWork(FrameWork work)`: em fatias de fundo.
  - `Future<bool> retarget(DocumentPosition target)` no `BookPaginator`: dentro do `_serial`, faz `memory.focusPosition(target)`, `_target = target` e `_release(...)` como o começo do `_step`, sem unidade de layout; devolve se a janela do alvo está pronta (`_window().job == null`).
  - Fase 3 do `_urgent`: com `!_stepReady`, `if (await _paginator.retarget(target)) { _stepReady = true; _emit(); } else { step… }`.

- [ ] **Step 1: Testes que falham**

```dart
test('janela pendente com o alvo pronto: nenhuma fatia urgente chama step', () async {
  rig = await Rig.open(chapters: 6);
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.untilTargetReady();
  final last = rig.paginator.index.length - 1;
  final ahead = [last, last - 1];                              // longe do alvo
  expect(rig.paginator.pageIfReady(last), isNull);             // pré-condição: fora da memória
  rig.scheduler.focus(rig.paginator.positionOf(1), aheadPages: ahead);
  final pages = rig.paginator.index.length;
  while (rig.driver.hasUrgent) {
    await rig.driver.urgentUpTo(1);
    if (!rig.paginator.complete) expect(rig.paginator.index.length, pages);
  }
  expect(rig.scheduler.heldPages.length, 1 + ahead.length);  // alvo + janela
  await rig.driver.drain();
  expect(rig.paginator.complete, isTrue);                       // controle
});
test('10 viradas com o livro completo: memory.current acompanha o alvo', () async {
  rig = await Rig.open();                                       // kRigConfig: paginado
  rig.scheduler.focus(const DocumentPosition(0, 0, 0));
  await rig.driver.drain();
  for (var i = 1; i <= 10; i++) {
    final target = rig.paginator.positionOf(i * 3);
    rig.scheduler.focus(target, wantPages: [i * 3]);
    await rig.untilTargetReady();
    expect(rig.paginator.memory.current, i * 3, reason: 'virada $i');
  }
});
test('rolagem, capítulo de 2.500 parágrafos: memory.current acompanha 10 focos distantes', ...);
// mesmo laço com LayoutConfig(mode: ReadingMode.scroll) e body de 2.500 <p>; focos a cada 20 faixas
test('ordem da fatia: vista, pintura dela, depois a janela', () async {
  final log = <String>[];
  rig = await Rig.open();
  rig.scheduler.focus(const DocumentPosition(0, 0, 0), aheadPages: [1, 2]);
  rig.scheduler
    ..addUrgentWork((_) async { log.add('vista'); return false; })
    ..addUrgentWork((_) async { log.add('janela'); return false; }, ahead: true);
  await rig.untilTargetReady();
  await rig.driver.urgentOnly();
  expect(log, ['vista', 'janela']);
});
test('addBackgroundWork roda só em fatias de fundo', () async {
  rig = await Rig.open();
  var runs = 0;
  rig.scheduler.addBackgroundWork((_) async { runs++; return runs < 3; });
  await rig.driver.urgentOnly();
  expect(runs, 0);
  await rig.driver.drain();
  expect(runs, 3);
  expect(rig.driver.backgroundSlices, greaterThanOrEqualTo(3));
});
// book_paginator_test.dart
test('retarget: devolve false antes da janela posta e true depois; move memory.current sem layout', ...);
// index.length igual antes e depois do retarget; memory.current == pageOf(alvo novo)
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/layout_scheduler_test.dart test/features/layout/domain/book_paginator_test.dart` → FAIL (APIs inexistentes; com a fase 3 sem `retarget`, o teste das 10 viradas falha).
- [ ] **Step 3: Implementar.** `_backgroundSlice` roda a lista de fundo como `_runWork` e se registra com `_driver.background`; `_needsUrgent` inclui páginas da janela faltando e trabalho `ahead`.
- [ ] **Step 4:** o comando → PASS; o arquivo inteiro e `reading_modes_test` → PASS.
- [ ] **Step 5: Commit** `fix(reader): fatia urgente na ordem vista, passo só sem alvo, janela à frente`.

### Task 2.3: `PageStore` — dois trabalhos urgentes, janela e faixa de fundo

**Files:**
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`mount` `:280`, `_Slot`, `recolor` `:370`, `_colorsWaiting` `:623`, `_urgentSlot` `:712`, `_schedule` `:723`, `_urgentWork`, `_work` `:777`)
- Test: `test/features/reader/presentation/page_store_test.dart`

**Interfaces:**
- Consumes: `addUrgentWork(..., ahead: true)`, `addBackgroundWork` (Task 2.2).
- Produces (assinatura **final**; o PR 3 não a muda):
  ```dart
  void mount(List<PageKey> current, List<PageKey> neighbors, {
    List<PageKey> urgentNeighbors = const [],  // #53: a vizinha puxada pelo arraste (inalterado)
    List<PageKey> window = const [],           // janela da rolagem em movimento; ordem = prioridade
    Set<PageKey> farWindow = const {},         // ⊂ window: fora da barreira de tema
  })
  enum MountLane { current, pulled, window, neighbor }
  @visibleForTesting Map<PageKey, MountLane> get debugLanes
  ```
  Dois trabalhos urgentes: `_urgentWork` (current, pulled e as promovidas pela barreira) com `addUrgentWork`, na fase 2; `_aheadWork` (window, na ordem da lista) com `addUrgentWork(..., ahead: true)`, na fase 4. `neighbors` (`MountLane.neighbor`): na rolagem, fatias de fundo (`addBackgroundWork`); no paginado, ociosas como hoje até o PR 3. `_slots` reordenado a cada `mount` em current → pulled → window → neighbor. A barreira ignora `farWindow`; num `recolor`, as `far` com snapshot de geração velha soltam snapshot e `Picture` na hora e remontam no tema novo.

- [ ] **Step 1: Testes que falham**

```dart
test('window: montada na ordem da lista, depois da vista, na fase à frente', () async {
  s = await _open(config: _scroll);                       // LayoutConfig de rolagem, 3 capítulos
  final w = [_k(0, 3), _k(0, 1), _k(0, 2)];
  _want(s.rig, [_k(0, 0), ...w]);
  s.store.mount([_k(0, 0)], const [], window: w);
  final order = <PageKey>[];
  s.store.changes.listen((_) { for (final k in [_k(0, 0), ...w]) {
    if (s.store.snapshotOf(k) != null && !order.contains(k)) order.add(k); } });
  await s.rig.driver.drain();
  expect(order, [_k(0, 0), ...w]);
  expect({for (final k in w) s.store.debugLanes[k]}, {MountLane.window});
});
test('neighbors na rolagem: só em fatias de fundo', () async {
  s = await _open(config: _scroll);
  _want(s.rig, [_k(0, 1), _k(0, 0), _k(0, 2)]);
  s.store.mount([_k(0, 1)], [_k(0, 0), _k(0, 2)]);
  await s.rig.driver.drain();
  expect(s.rig.driver.backgroundSlices, greaterThan(0));
  expect(s.rig.driver.idleSlices, 0);
  expect(s.store.snapshotOf(_k(0, 2)), isNotNull);
});
test('farWindow: solta o snapshot velho no recolor e remonta no tema novo; '
    'a vista troca sem esperá-la', () async {
  s = await _open(config: _scroll);
  final far = _k(0, 3);
  _want(s.rig, [_k(0, 0), _k(0, 1), far]);
  s.store.mount([_k(0, 0)], const [], window: [_k(0, 1), far], farWindow: {far});
  await s.rig.driver.drain();
  final old = s.store.colorGeneration;
  await s.store.recolor(old + 1);
  expect(s.store.snapshotOf(far), isNull);
  await s.rig.driver.urgentUpTo(1);                       // fases 1–2 primeiro
  expect(s.store.snapshotOf(_k(0, 0))!.colorGeneration, old + 1);
  await s.rig.driver.drain();
  expect(s.store.snapshotOf(far)!.colorGeneration, old + 1);
});
```

(`_scroll` = um `LayoutConfig` de rolagem no topo do arquivo, ao lado de `_spread`, com `body` que dê ≥ 4 faixas ao capítulo 0; `s` é o `_Setup` do teste.)

- [ ] **Step 2:** `flutter test test/features/reader/presentation/page_store_test.dart` → FAIL.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS, com os testes do #53 e da barreira verdes.
- [ ] **Step 5: Commit** `fix(reader): PageStore monta a janela em ordem, à parte da vista, e vizinhas da rolagem no fundo`.

### Task 2.4: Janela no domínio e na sessão

**Files:**
- Create: `lib/src/features/reader/domain/scroll_window.dart`, `test/features/reader/domain/scroll_window_test.dart`
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`mountedPages` `:456`, `turn`/`request` `:482-548`, `focusScroll` `:609-650`, `beginReconfigure` `:1693`, `reconfigured` `:1712`, `_refreshNeighbors` `:2175`, `_mount` `:2252`)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart` (grupo `janela da rolagem`)

**Interfaces:**
- Consumes: `PageStore.mount(..., window:, farWindow:)` e `debugLanes` (Task 2.3); `focus(..., aheadPages:)` (Task 2.2).
- Produces (domínio):
  ```dart
  typedef ScrollWindow = ({int ahead, int behind, int direction}); // direction 1, -1 ou 0
  const ScrollWindow kRestingWindow = (ahead: 1, behind: 1, direction: 0);
  const int kMaxMountedStrips = 8;
  const double kReadingScreensPerSecond = 3;
  const Duration kDragVelocityWindow = Duration(milliseconds: 100);
  ScrollWindow scrollWindowFor(double velocity, {required double stripHeight});
  double readingSpeedFor(double viewportExtent);
  List<T> capStrips<T>(int visible, List<T> ahead, T? behind, {int max = kMaxMountedStrips});
  final class ScrollVelocity { void add(Duration time, double offset); double get pxPerSecond; void reset(); }
  ```
  Sessão: `focusScroll(top, visible, {required origin, required moved, PageKey? current, ScrollWindow window = kRestingWindow})`; `void updateScrollWindow(ScrollWindow window)` (refaz janela, montagem e foco; não mexe em âncora, `userMoves` nem `PageChanged`); `@visibleForTesting List<PageKey> get scrollWindowPages`. Em movimento: `window` = `capStrips(...)` da janela, `farWindow` = ela menos ±1; em repouso: ±1 em `neighbors`. `turn`, `request` e `beginReconfigure` voltam a janela a `kRestingWindow`. `aheadPages` do foco = a janela.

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
expect(capStrips(2, [1, 2, 3, 4, 5, 6, 7], 0), [1, 2, 3, 4, 5, 6]);
expect(capStrips(2, [1, 2, 3, 4], 0), [1, 2, 3, 4, 0]);
final v = ScrollVelocity()
  ..add(Duration.zero, 0)..add(const Duration(milliseconds: 16), 80)..add(const Duration(milliseconds: 32), 160);
expect(v.pxPerSecond, closeTo(5000, 1));
v.add(const Duration(milliseconds: 300), 160);
expect(v.pxPerSecond, 0);                                  // amostras velhas fora
// galley_scroll_view_test.dart, group('janela da rolagem'), com o rig do arquivo (capítulo longo, parado)
testWidgets('a 8.000 px/s: 4 à frente e 1 atrás, na janela, em ordem', (tester) async {
  final s = session(tester); final v = s.currentPage!;
  s.focusScroll(s.anchor, [v], origin: PageChangeOrigin.gesture, moved: true, current: v,
      window: scrollWindowFor(8000, stripHeight: 700));
  expect(s.scrollWindowPages.map((k) => k.local), [v.local + 1, v.local + 2, v.local + 3, v.local + 4, v.local - 1]);
  expect({for (final k in s.scrollWindowPages) pages(tester).debugLanes[k]}, {MountLane.window});
});
testWidgets('em repouso: ±1 como vizinhas (fundo)', ...);
// scrollWindowPages.map(local) == [v+1, v-1]; debugLanes == MountLane.neighbor
testWidgets('inversão de sentido: a janela troca de lado', ...);            // Review Focus 1
// com window de −8.000: scrollWindowPages.map(local) == [v-1, v-2, v-3, v-4, v+1];
// e debugLanes não tem mais v+2..v+4
testWidgets('updateScrollWindow não emite PageChanged nem conta movimento', ...);
// eventos.whereType<PageChanged>() inalterado e userMoves inalterado;
// controle: focusScroll com topo novo emite 1 PageChanged
testWidgets('goTo e virada voltam a janela ao repouso', ...);
// depois de window 8.000, controller.goTo(...): scrollWindowPages.length <= 2
testWidgets('bateria: rolagem parada, 0 quadros pedidos pelas fatias de fundo', (tester) async {
  // depois de parar, com as ±1 ainda sem snapshot:
  var frames = 0;
  for (var i = 0; i < 200 && !neighborsReady(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    if (tester.binding.hasScheduledFrame) { frames++; await tester.pump(); }
  }
  expect(neighborsReady(), isTrue);                       // controle: o fundo andou
  expect(frames, 0);
});
```

(`session(tester)`/`pages(tester)` = `readerEngineOf(controller).session!`/`.pages!` do rig do arquivo; `neighborsReady()` = as duas de `scrollWindowPages` com snapshot. `_RecordingCanvas` da Task 4.2 e `openLong`/`fling`/`frames`/`lastFlingTargets` das Tasks 2.5 e 7.2 são helpers de teste no próprio arquivo.)

- [ ] **Step 2:** `flutter test test/features/reader/domain/scroll_window_test.dart test/features/reader/presentation/galley_scroll_view_test.dart --plain-name "janela da rolagem"` → FAIL.
- [ ] **Step 3: Implementar** (a janela em `_window`, no `_refreshNeighbors` só na rolagem, com `_move`; `_previousView`/`_nextView` continuam ±1 para o paginado e o `urgeNeighbor`). Se a bateria acusar quadro, achar quem pede (ex.: a vista reagindo a `changes` de faixa fora da tela) e cortar.
- [ ] **Step 4:** o comando → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): janela à frente pela velocidade na sessão, com teto de 8 faixas`.

### Task 2.5: A vista mede a velocidade e informa a janela

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_onLayout` `:1294`, `_report` `:1305-1405`, fim de rolagem)
- Modify: o harness (casos "longo" fora do `skip`, 120 Hz, custo 5×, teto por quadro)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `scrollWindowFor`, `ScrollVelocity`, `focusScroll(..., window:)`, `updateScrollWindow` (Task 2.4).
- Produces: `_report` manda a janela; com só a janela mudando (degrau de `N`, sentido, parada), chama `updateScrollWindow`; a parada também agenda um `_report`. Velocidade: `position.activity?.velocity` (`// ignore: invalid_use_of_protected_member`, como em `scheduler_frame_driver.dart`) fora do arraste; no arraste, `ScrollVelocity` com `currentFrameTimeStamp` e `layoutScrollOffset`. O relatório continua post-frame.

- [ ] **Step 1: Testes que falham.** Harness (tag `timing`): os 3 "longo" sem `skip`, mais `'capítulo longo a 8.000 px/s, 120 Hz'` (`tester.view.display.refreshRate = 120`, `addTearDown(tester.view.display.resetRefreshRate)`, pump de 8 ms) e `'capítulo longo a 8.000 px/s, montagem 5× mais cara'` (`debugGalleyController(paintFactory: _SlowPaintFactory(5))`: delega a `FlutterPaintParagraphFactory` e espera ocupado 4× o tempo medido). Em todos: `expect(report.blankStripFrames, 0); expect(report.uncoveredFrames, 0); expect(report.maxMounted, lessThanOrEqualTo(8));`.

```dart
// galley_scroll_view_test.dart
testWidgets('troca de tema com a janela cheia: nenhum quadro mistura temas', (tester) async {
  final r = await openLong(tester);
  await r.fling(8000, onFrame: (i) {
    if (i == 10) r.controller.preferences = const ReaderPreferences(theme: Preference(_dark));
    final gens = {for (final k in r.sliver.visibleStrips) r.pages.snapshotOf(k)?.colorGeneration}..remove(null);
    expect(gens.length, lessThanOrEqualTo(1), reason: 'quadro $i');
  });
  expect(r.pages.colorGeneration, greaterThan(0));         // controle: a troca aconteceu
});
testWidgets('guarda #198289: ≤ 2 consultas à schedulingStrategy por quadro e fila vazia', (tester) async {
  final binding = SchedulerBinding.instance;
  final original = binding.schedulingStrategy;
  addTearDown(() => binding.schedulingStrategy = original);
  var calls = 0;
  binding.schedulingStrategy = ({required int priority, required SchedulerBinding scheduler}) {
    calls++; return original(priority: priority, scheduler: scheduler); };
  final r = await openLong(tester, spin: true);             // com _Spinner
  expect(r.paginator.complete, isFalse);                   // controle: há ocioso registrado
  await r.fling(8000, onFrame: (_) { expect(calls, lessThanOrEqualTo(2)); calls = 0; });
  expect(binding.handleEventLoopCallback(), isFalse);
});
testWidgets('troca de fonte no meio do arremesso: nenhuma chave velha montada, '
    'janela zerada, visíveis com tinta depois', (tester) async {
  final r = await openLong(tester);
  final g0 = r.session.generation;
  await r.fling(8000, onFrame: (i) {
    if (i == 10) r.controller.preferences = const ReaderPreferences(fontSize: Preference(22));
  });
  expect(r.session.generation, greaterThan(g0));
  expect(r.pages.debugLanes.keys.every((k) => k.generation == r.session.generation), isTrue);
  expect(r.session.scrollWindowPages.length, lessThanOrEqualTo(2));
  await r.frames(60);
  expect(r.sliver.visibleStrips.every((k) => r.pages.snapshotOf(k) != null), isTrue);
});
```

(`openLong`/`fling`/`frames` = um rig pequeno no arquivo, copiado do harness, com `onFrame`; usar os nomes reais de `ReaderPreferences` para fonte e tema.)

- [ ] **Step 2:** `flutter test --tags timing <harness>` → FAIL nos "longo" a 5.000 e 8.000 (8–20 quadros sem tinta com só o PR 1). Em `galley_scroll_view_test`, o #198289 passa (guarda); tema e fonte vão como guarda se passarem antes.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** `flutter test --tags timing <harness>` → os 5 "longo" PASS sem `GALLEY_FLUIDEZ`; os "fronteira" pulados com a razão "até o PR 6"; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): rolagem informa a janela pela velocidade; nenhuma faixa vazia no capítulo`.

### Task 2.6: Fechamento do PR 2

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling fluidez/memory`. Esperado dentro do capítulo: 0 quadros com faixa vazia nas 3 velocidades; montadas ≤ 8; `maior-fatia-ms` ≤ 8; p90 de build e raster sem piora além do ruído. Guardar as linhas `cpu` de "longo 8.000" como a coluna **PR 2** da meta 6 (`.superpowers/fluidez/pr2/cpu-pr2.txt`). RSS reportado.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed blank strips for a few frames during a fling in scroll mode: 2 to 4 strips ahead are prepared by speed (at most 8 mounted), and the strips next to the screen at rest without requesting frames (blank frames within a chapter: <F3: antes> → <F3: depois>)." PENDENCIAS: o resto do livro continua no ocioso, faminto com animações; com o app oculto e sem callback de quadro, a faixa de fundo roda por `Timer`, como a ociosa.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 3 — `fix(reader)`: vizinha do paginado na faixa de fundo

Worktree `.worktrees/fix-vizinha-paginado`, branch `fix/vizinha-paginado`, de `main` com o PR 2.

### Task 3.1: Vizinhas do paginado e pré-gravação na faixa de fundo

**Files:**
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`_schedule`, `_work`, `_swap` `:613`)
- Modify: `lib/src/features/reader/presentation/page/galley_page.dart` (`PagePictureCache` `:154`)
- Test: `test/features/reader/presentation/page_store_test.dart`, `test/features/reader/presentation/continuous_animation_widget_test.dart`

**Interfaces:**
- Consumes: `mount` final (Task 2.3), `addBackgroundWork`.
- Produces: `neighbors` vai à faixa de fundo também no paginado; a pré-gravação (`needsPrerecord`) roda em fatias de fundo nos dois modos; `@visibleForTesting bool debugContains(PageKey key)` no `PagePictureCache`. O `urgeNeighbor` do #53 fica como reserva. Assinatura de `mount` inalterada.

- [ ] **Step 1: Testes que falham** (`continuous_animation_widget_test.dart`, paginado e lado a lado, com `_Spinner`)

```dart
for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
  testWidgets('animação contínua ($mode): vizinhas com snapshot e Picture em '
      '≤ 30 quadros depois da página pronta, sem gesto', (tester) async {
    final c = await _open(tester, mode: mode, width: mode == ReadingMode.spread ? 900 : 400,
        at: const DocumentPosition(1, 20, 0));
    final e = readerEngineOf(c);
    List<PageKey> nb() => [...e.session!.mountedPages]..removeWhere(
        (k) => k == e.session!.currentView.left || k == e.session!.currentView.right);
    bool ready() => nb().isNotEmpty && nb().every((k) =>
        e.pages!.snapshotOf(k) != null && e.pictures.debugContains(k));
    await _frames(tester, 30, ready);
    expect(ready(), isTrue);                               // hoje: nunca
    _expectSpinning(tester);
    await _close(tester, c);
  });
}
testWidgets('animação contínua: virada por toque logo depois não grava nem '
    'mostra vizinha sem snapshot', (tester) async {
  // após ready(): final rec = e.pictures.recordCount; toque na borda direita; 1 quadro:
  expect(e.pictures.recordCount, rec);
  expect(e.pages!.snapshotOf(e.session!.currentPage!), isNotNull);
  // arraste: expect(e.session!.urgeNeighbor(forward: true), isTrue) sem mudar debugLanes
});
testWidgets('sem animação: o trabalho das vizinhas não pede quadro', (tester) async {   // guarda
  final c = await _open(tester, spin: false);
  final e = readerEngineOf(c);
  var frames = 0;
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    if (tester.binding.hasScheduledFrame) { frames++; await tester.pump(); }
  }
  expect(ready(), isTrue);
  expect(frames, 0);
  await _close(tester, c);
});
testWidgets('animação contínua: troca de tema sem impasse nem quadro de página em branco', ...);
// _switchThemes(spin: true, mode: singlePage) verde e, a cada quadro, snapshotOf(currentPage) != null
// page_store_test.dart: substitui 'vizinhas: no ocioso em regime normal; urgentes só enquanto a troca'
test('vizinhas do paginado: montadas e gravadas em fatias de fundo; urgentes só na barreira', () async {
  s = await _open();                                       // _spread
  _want(s.rig, [..._current, ..._neighbors]);
  s.store.mount(_current, _neighbors);
  await s.rig.driver.drain();
  expect(s.rig.driver.idleSlices, 0);
  expect(_neighbors.every((k) => s.pictures.debugContains(k)), isTrue);
});
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/continuous_animation_widget_test.dart test/features/reader/presentation/page_store_test.dart` → FAIL nos novos.
- [ ] **Step 3: Implementar.**
- [ ] **Step 4:** o comando → PASS; #53 (vizinha desconhecida e caducada) e "troca de tema presa na barreira" verdes; `flutter test --tags timing <harness>` sem mudança nos "longo".
- [ ] **Step 5: Commit** `fix(reader): vizinhas do paginado e pré-gravação na faixa de fundo`.

### Task 3.2: Fechamento do PR 3

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling` (igual ao fim do PR 2). A meta 9 é provada pela Task 3.1; os quadros até as vizinhas prontas vão ao corpo do PR.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed the previous and next pages in paged and spread modes never being prepared while the app animated; they are now ready within 30 frames, without requesting frames." PENDENCIAS: procurar "#53" e "faminta" e remover o item da vizinha faminta, se houver.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 4 — `feat(reader)`: esqueleto e interruptor

Worktree `.worktrees/feat-esqueleto`, branch `feat/esqueleto-rolagem`, de `main` com o PR 2 (em paralelo com o 3; rebase depois do merge dele).

### Task 4.1: Estado por faixa no sliver e harness por ele

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`RenderGalleyScrollSliver.paint` `:607-648`)
- Modify: o harness (`observe`)

**Interfaces:**
- Consumes: `readingSpeedFor` (Task 2.4).
- Produces:
  ```dart
  enum StripPaint { ink, exactSkeleton, genericSkeleton, background }
  @visibleForTesting Map<PageKey, StripPaint> get debugStripPaint;   // do último paint
  @visibleForTesting StripPaint? get debugUncoveredPaint;            // null sem área sem faixa
  ```
  Nesta tarefa o `paint` ainda só produz `ink` e `background`. `_Report` ganha `backgroundFrames`, `inklessFrames`, `inklessReadingFrames` (velocidade do quadro < `readingSpeedFor(_h)`), `skeletonFrames`, `uncoveredFrames`.

- [ ] **Step 1: Teste do estado** em `galley_scroll_view_test.dart`: `'debugStripPaint: ink com snapshot, background sem'` (salto para capítulo estimado: `debugUncoveredPaint == StripPaint.background`) → FAIL (getter inexistente).
- [ ] **Step 2: Implementar o estado** e trocar o `observe` do harness para ele. → o teste PASS.
- [ ] **Step 3: Asserção nova.** Nos 6 casos, `expect(report.backgroundFrames, 0)` atrás de `if (fluidez)` (ainda falha). `GALLEY_FLUIDEZ=1 flutter test --tags timing <harness>` → os "fronteira" **FAIL** em `backgroundFrames` (> 0): é o teste que a Task 4.2 faz passar.
- [ ] **Step 4: Commit** `test(scroll): estado por faixa no sliver; harness conta fundo, tinta e esqueleto`.

### Task 4.2: Esqueleto das linhas

**Files:**
- Create: `lib/src/features/reader/presentation/scroll/strip_skeleton.dart`, `test/features/reader/presentation/strip_skeleton_test.dart`
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`paint`, setters, `_GalleyScrollSliver`, `_sliver` `:1624`)
- Modify: `lib/src/features/reader/presentation/page_store.dart` (`contentOf`)
- Modify: o harness (tira o `if (fluidez)` de `backgroundFrames`), `test/features/reader/presentation/scroll_jump_strips_widget_test.dart`
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `StripPaint`, `debugStripPaint` (Task 4.1).
- Produces:
  ```dart
  void paintStripSkeleton(Canvas canvas, Rect strip, PageContent? content, {
    required PagePaintContext theme, required PageInsets margins, required double lineHeight});
  // RenderGalleyScrollSliver
  set contentOf(PageContent? Function(PageKey key)? value);
  set showPlaceholders(bool value);     // só markNeedsPaint; padrão true
  // PageStore
  PageContent? contentOf(PageKey key);  // o conteúdo do slot montado, ou null
  ```
  A vista passa `contentOf: (k) => pages.contentOf(k) ?? _pageOf(k)`, `margins: paginator.config.margins`; `lineHeight` = a da 1ª linha da última faixa com conteúdo pintada, ou `kSimpleLayoutFontSize × 1,5` sem nenhuma. Tema = o `shown` do `paint`.

- [ ] **Step 1: Testes que falham**

```dart
// strip_skeleton_test.dart (conteúdo com TextLinesItem de 3 linhas e um ImageItem)
test('esqueleto exato: um rrect por linha, na caixa dela', () {
  final rec = _RecordingCanvas();
  paintStripSkeleton(rec, strip, content, theme: light, margins: m, lineHeight: 20);
  final rr = rec.rrects;
  expect(rr, hasLength(3));
  for (var i = 0; i < 3; i++) {
    final l = content.paragraphs[0].lineAt(i);
    expect(rr[i].rect.left, closeTo(dx + l.left, 0.01));
    expect(rr[i].rect.width, closeTo(l.width, 0.01));
    expect(rr[i].rect.height / l.height, inInclusiveRange(0.5, 0.7));
    expect(rr[i].rect.center.dy, inInclusiveRange(dy + l.top, dy + l.top + l.height));
    expect(rec.paints[i].color.a, inInclusiveRange(0.08, 0.16));
    expect(rec.paints[i].color.withValues(alpha: 1), Color(light.fallbackText).withValues(alpha: 1));
  }
  expect(rec.rects.single, image.rect.toRect());          // imagem: retângulo cheio
  expect(rec.rectPaints.single.color.a, inInclusiveRange(0.03, 0.09));
});
test('genérico: barras entre as margens; a 6ª de cada grupo com ~60% da largura', () {
  paintStripSkeleton(rec, strip, null, theme: light, margins: m, lineHeight: 20);
  final full = strip.width - m.left - m.right;
  expect(rec.rrects.every((r) => r.rect.left >= m.left && r.rect.right <= strip.width - m.right), isTrue);
  expect(rec.rrects[5].rect.width / full, closeTo(0.6, 0.1));
  expect(rec.rrects[0].rect.width, closeTo(full, 0.01));
});
test('nenhum ui.Paragraph criado', () {
  // parágrafos de teste cujo único membro que não lança é lineAt/lineCount
  expect(() => paintStripSkeleton(rec, strip, throwingContent, theme: light, margins: m, lineHeight: 20), returnsNormally);
});
// galley_scroll_view_test.dart
testWidgets('faixa visível sem snapshot: exactSkeleton e os rrects das linhas', (tester) async {
  final r = await openLong(tester, holdPaint: true);       // paintFactory que nunca termina
  expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.exactSkeleton));
  expect(r.sliver, paints..rect()..rrect());                // hoje: só o rect do fundo
});
testWidgets('área de capítulo estimado: genericSkeleton', (tester) async {
  // salto para capítulo ainda estimado, 1º quadro
  expect(r.sliver.debugUncoveredPaint, StripPaint.genericSkeleton);
});
testWidgets('tema escuro: cor do esqueleto vem do tema mostrado', (tester) async {
  // preferences tema _dark; faixa sem snapshot:
  expect(r.sliver, paints..rect(color: const Color(0xFF000000))
      ..rrect(color: const Color(0xFFFFFFFF).withValues(alpha: 0.12)));   // alpha conforme a escolha, 8–16%
});
testWidgets('faixa em esqueleto não ganha nó de semântica', (tester) async {
  expect(find.semantics.byLabel(RegExp('parágrafo')), findsNothing);
  // controle: com snapshot, o nó existe
});
testWidgets('troca de tema no arremesso: esqueleto no tema novo, nenhum quadro misturado', (tester) async {
  // Review Focus 8: a cada quadro, faixas em esqueleto pintadas com a cor do texto do tema
  // do `shown`, e {colorGeneration das visíveis com snapshot}.length <= 1
});
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/strip_skeleton_test.dart test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL.
- [ ] **Step 3: Implementar** (nada lido no `paint` é guardado; troca para a tinta imediata). No harness, `backgroundFrames == 0` passa a rodar sem `if (fluidez)`; no teste do #42, o quadro sem faixa do salto passa a exigir `genericSkeleton`.
- [ ] **Step 4:** o comando → PASS; `flutter test --tags timing <harness>` → os 6 com `backgroundFrames == 0` (os "fronteira" que falhavam na Task 4.1 agora passam); **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `feat(reader): esqueleto das linhas onde a faixa ainda não tem tinta`.

### Task 4.3: Interruptor `GalleyReader.showTextPlaceholders`

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_reader.dart` (`:61-96`, `GalleyScrollView(` `:307`), `galley_scroll_view.dart` (`GalleyScrollView.showTextPlaceholders`)
- Modify: `tool/api_surface/test/public_surface_test.dart`, `doc/en/reading.md`, `doc/pt-BR/reading.md` (`doc/en/stability.md` e `doc/pt-BR/stability.md` não mudam)
- Modify: o harness (caso "interruptor desligado")
- Test: `galley_scroll_view_test.dart`, `galley_paged_view_test.dart`

**Interfaces:**
- Consumes: `showPlaceholders` (Task 4.2).
- Produces: `final bool showTextPlaceholders` (padrão `true`) com o dartdoc exato da spec (D3).

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('showTextPlaceholders: false → faixa sem snapshot só com o fundo', (tester) async {
  final r = await openLong(tester, holdPaint: true, placeholders: false);
  expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.background));
  expect(r.sliver, isNot(paints..rrect()));
});
testWidgets('trocar o interruptor em execução só repinta', (tester) async {
  final r = await openLong(tester, holdPaint: true);
  final g = r.session.generation, lanes = {...r.pages.debugLanes}, target = r.scheduler.target;
  await r.rebuild(placeholders: false);
  expect(r.session.generation, g);
  expect(r.pages.debugLanes, lanes);
  expect(r.scheduler.target, target);
  expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.background));   // controle
});
testWidgets('paginado: pintura idêntica com true e false', ...);   // guarda: bytes de toImage do RepaintBoundary do leitor iguais
// public_surface_test.dart
test('showTextPlaceholders no GalleyReader: bool, padrão true, estável', () {
  final f = (exported['GalleyReader']! as InterfaceElement).fields.firstWhere((f) => f.name == 'showTextPlaceholders');
  expect(f.type.getDisplayString(), 'bool');
  expect(f.metadata.hasExperimental, isFalse);
});
```

Harness: `'interruptor desligado: faixa sem tinta fica no fundo'` (`GalleyReader(showTextPlaceholders: false)`, fronteira 8.000: `expect(report.backgroundFrames, greaterThan(0))`).

- [ ] **Step 2:** os comandos acima e `(cd tool/api_surface && dart test)` → FAIL.
- [ ] **Step 3: Implementar**; um parágrafo em `doc/en/reading.md` e `doc/pt-BR/reading.md` sobre o esqueleto e o interruptor.
- [ ] **Step 4:** os comandos → PASS.
- [ ] **Step 5: Commit** `feat(reader): GalleyReader.showTextPlaceholders liga o esqueleto da rolagem`.

### Task 4.4: Fechamento do PR 4

- [ ] **Step 1:** F1–F2; `(cd tool/api_surface && dart test)` → PASS.
- [ ] **Step 2:** acrescentar ao `fluidez/strip-costs` uma linha `esqueleto` (custo de `paintStripSkeleton` por faixa num `PictureRecorder`); F3 com `fluidez/strip-costs fluidez/fling`: esqueleto ≤ 0,1 ms por faixa; 0 quadros com *fundo* na fronteira.
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Added`: "`GalleyReader.showTextPlaceholders` (default `true`)." `### Changed`: "Scroll mode shows placeholder bars at the real line positions while a strip's text is being prepared, instead of the plain background." PENDENCIAS: esqueleto no paginado como candidato da 0.3.0.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 5 — `perf(layout)`: 1ª página cedo

Worktree `.worktrees/perf-primeira-pagina`, branch `perf/primeira-pagina`, de `origin/main`; começa junto com o PR 1; rebase em `main` antes de abrir.

### Task 5.1: Teste e investigação dos 35%

**Files:**
- Create: `test/features/layout/domain/first_page_early_test.dart`
- Leitura: `lib/src/features/layout/domain/block_layout.dart` (`FlowLayouter` `:217`, `unit` `:453`, `_emitPage` `:2173`, `_warmStep` `:6226`), `book_paginator.dart` (`_load` `:1144`, `_ensureResources` `:1284`, `_runUnits` `:1447`)

**Interfaces:**
- Consumes: `CountingMeasurer` (`test/support/counting_measurer.dart`), `buildPaginator`, `readerBook`, `InProcessChapterSource` (como em `test/support/scheduler_rig.dart`).
- Produces: a causa (arquivo:linha, com prova) e a classificação do portão: **local** ou **parar**.

- [ ] **Step 1: Teste que falha**

```dart
test('paginado: a 1ª página entra no índice com ≤ 2× as medições dos '
    'parágrafos dela (60.000 palavras, medidor falso)', () async {
  // 1 capítulo de 1.500 <p> de 40 palavras; passos de 1.000 µs no FakeClock
  var callsAtFirst = -1;
  while (callsAtFirst < 0) {
    await paginator.step(target: const DocumentPosition(0, 0, 0), budgetMicros: 1000);
    if (paginator.index.pageCountOf(0) >= 1) callsAtFirst = measurer.calls;
  }
  final first = await paginator.page(0);
  expect(callsAtFirst, lessThanOrEqualTo(2 * first.paragraphs.length),
      reason: 'medições até a 1ª página: $callsAtFirst');
});
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/first_page_early_test.dart` → FAIL (~35% das medições do capítulo).
- [ ] **Step 3: Investigar** com sonda temporária fora do commit: medições e tempo por fase até a 1ª página (carga, `_ensureResources`, `_makeFlow`, aquecimento de intrínsecas, unidades), nos modos paginado e rolagem (na rolagem, até o fluxo passar da 1ª faixa). Isolar a causa com um contador ou teste.
- [ ] **Step 4: Entregável** em `docs/PENDENCIAS.md` (`### 1ª página cedo (D4)`): medições e tempo por fase nos dois modos, a causa com arquivo:linha e a prova, a correção proposta. Commit `docs: investigação da 1ª página cedo`, com o teste `skip: 'até a correção do PR 5'`.
- [ ] **Step 5: PORTÃO — parar e reportar ao controlador.** **Local** = correção no fluxo ou no paginador sem mudar quebra; **parar** = reestrutura o `FlowLayouter` ou muda quebra. Com "parar", o controlador leva os números ao usuário, a Task 5.2 não roda, o PR 5 sai só com o entregável e o PR 6 pula as Tasks 6.3 e 6.4 (meta 2 só para capítulos até ~15.000 palavras).

### Task 5.2: Oráculo e correção local (só com o portão em "local")

**Files:**
- Modify: `benchmark/lib/src/modes/wide_paginate.dart` (checksum do índice por livro no BMF: `wide/index-checksum`, mesma conta de `indexChecksum` de `benchmark/flutter_layout/lib/paging.dart:179`, duplicada com um comentário que aponta a outra: o app Linux não depende do pacote `benchmark`)
- Modify: os arquivos apontados na Task 5.1
- Test: `first_page_early_test.dart` (sem `skip`), `test/features/reader/presentation/continuous_animation_widget_test.dart`

- [ ] **Step 1: Oráculo primeiro.** Implementar `wide/index-checksum`; commit `bench(wide): checksum do índice por livro`. O controlador prepara `.worktrees/fluidez-antes-pr5` na `git merge-base origin/main HEAD` e faz nela `git cherry-pick <esse commit>`; de `benchmark/` em cada worktree, `dart run tool/bench.dart wide --out <pr5>/wide-<lado>.json`. Antes da correção, os dois lados dão o mesmo checksum.
- [ ] **Step 2: Guarda** `'paginado: virada para o capítulo longo seguinte, ainda não paginado, chega à página 1 dele'` (com `_Spinner`, até 300 quadros: `currentPage == PageKey(2, 0, g)` e snapshot).
- [ ] **Step 3:** tirar o `skip`; `flutter test test/features/layout/domain/first_page_early_test.dart` → FAIL.
- [ ] **Step 4: Implementar a correção.**
- [ ] **Step 5: Conferir.** `first_page_early_test` → PASS; `flutter test test/features/layout` → PASS sem mudar asserção; `wide` de novo na head → `wide/index-checksum` e `wide/pages` iguais aos da base. **Se o oráculo diferir, o portão vira "parar"** (volta ao Step 5 da Task 5.1, reverte a correção).
- [ ] **Step 6: Commit** `perf(layout): 1ª página entra no índice sem medir um terço do capítulo`.

### Task 5.3: Fechamento do PR 5

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/strip-costs`: medições até a 1ª página (60.000 palavras: 536 de 1.550 → ≤ 2× as da página) e tempo da 1ª página no paginado (124–288 ms hoje).
- [ ] **Step 3:** F4 (o `instructions` cobre `layout/*`).
- [ ] **Step 4: F5.** CHANGELOG `### Changed`: "The first page of a long chapter not laid out yet is ready sooner (60,000 words: <F3: antes> → <F3: depois> ms)." PENDENCIAS: a seção `### 1ª página cedo (D4)` passa a "resolvido", com os números.
- [ ] **Step 5:** F6 (o corpo do PR leva o entregável); **F7 (controlador)**.

---

## PR 6 — `fix(reader)`: capítulo seguinte

Worktree `.worktrees/fix-capitulo-seguinte`, branch `fix/capitulo-seguinte`, de `main` com os PRs 4 e 5. Com o portão em "parar", pular as Tasks 6.3 e 6.4.

### Task 6.1: `stepChapter` e `keepChapters` no paginador

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart` (`_step` `:512`, `_release` `:1106`)
- Test: `test/features/layout/domain/reading_modes_test.dart`

**Interfaces:**
- Produces: `Future<LayoutStep> stepChapter(int spine, {int budgetMicros = 4000})` (serial; avança o capítulo `spine`, carregando se preciso, sem mudar o alvo; `complete` quando ele completa, `progressed` antes); `void keepChapters(Set<int> spines)` (os capítulos que `_release` mantém além da janela; vazio solta).

- [ ] **Step 1: Teste que falha**

```dart
test('stepChapter: põe o capítulo pedido sem mudar o alvo; keepChapters o protege do step', () async {
  final p = scrollPaginator(chapters: 3);                  // helper do arquivo, rolagem
  await untilReady(p, const DocumentPosition(0, 0, 0));
  final current = p.memory.current;
  p.keepChapters({1});
  while (await p.stepChapter(1, budgetMicros: 1000) != LayoutStep.complete) {
    await p.step(target: const DocumentPosition(0, 0, 0), budgetMicros: 1000);
  }
  expect(p.index.isComplete(1), isTrue);
  expect(p.memory.current, current);
  final ref = scrollPaginator(chapters: 3);
  await untilComplete(ref);
  expect(p.index.pageCountOf(1), ref.index.pageCountOf(1));
  p.keepChapters({});
  await p.step(target: const DocumentPosition(0, 0, 0));  // controle: solto, sai da memória
  expect(p.memory.lookup(1, 0), isNull);
});
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/reading_modes_test.dart` → FAIL.
- [ ] **Step 3: Implementar.** → **Step 4:** o comando e `flutter test test/features/layout` → PASS.
- [ ] **Step 5: Commit** `feat(layout): passo do paginador num capítulo pedido, sem mudar o alvo`.

### Task 6.2: Capítulo seguinte com prazo

**Files:**
- Create: `lib/src/features/reader/domain/chapter_demand.dart`, `test/features/reader/domain/chapter_demand_test.dart`
- Modify: `layout_scheduler.dart`, `reader_session.dart` (`turn`/`request`, `beginReconfigure`), `galley_scroll_view.dart` (`_report`)
- Test: `layout_scheduler_test.dart`, `galley_scroll_view_test.dart`, o harness

**Interfaces:**
- Consumes: `stepChapter`, `keepChapters` (Task 6.1); `readingSpeedFor` (Task 2.4).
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
  void LayoutScheduler.demandChapters(List<ChapterDemand> demands);   // e keepChapters
  void ReaderSession.demandChapters(List<ChapterDemand> demands);     // repassa sem repetir
  ```
  Regras: para a frente, `d = chapterEnd − (top + viewportExtent)`, urgente se `d ≤ |v| × 0,7`; para trás, o anterior com `d = top − chapterStart`; em repouso, o seguinte se `d ≤ 3 telas` e o anterior se `top − chapterStart < 3 telas`, ambos de fundo; nunca um capítulo já posto. `beforeWindow = windowDeadline != null && d / |v| < windowDeadline`. Agendador: urgente na fase 4, antes da janela com `beforeWindow`, depois sem; de fundo, nas fatias de fundo depois do trabalho de fundo; `source.focus` inclui os capítulos demandados; `keepChapters` = os demandados (demanda que cai solta o capítulo). `turn`, `request` e `beginReconfigure` chamam `demandChapters(const [])`.

- [ ] **Step 1: Testes que falham**

```dart
// chapter_demand_test.dart
List<ChapterDemand> at(double top, double v, {double? wd, double end = 20000, int count = 3}) =>
    chapterDemands(top: top, viewportExtent: 700, velocity: v, spine: 1, chapterStart: 10000,
        chapterEnd: end, chapterCount: count, laidOut: (_) => false, windowDeadline: wd);
expect(at(17500, 0), [(spine: 2, urgent: false, beforeWindow: false)]);     // a 1.800 da borda
expect(at(10500, 0), [(spine: 0, urgent: false, beforeWindow: false)]);     // a 500 do início
expect(at(14300, 8000), [(spine: 2, urgent: true, beforeWindow: false)]);   // d 5.000 ≤ 5.600
expect(at(13300, 8000), isEmpty);                                           // d 6.000
expect(at(11000, -8000), [(spine: 0, urgent: true, beforeWindow: false)]);
expect(at(18500, 8000, wd: 0.2).single.beforeWindow, isTrue);               // 800/8000 = 0,1 < 0,2
expect(at(18500, 8000, wd: 0.1).single.beforeWindow, isFalse);              // empate → janela
// Review Focus 7: capítulos de 300 px, um relatório: nenhum spine repetido
// layout_scheduler_test.dart
test('urgente com beforeWindow: o capítulo antes da janela; sem, depois', ...);
// log de stepChapter (via changes e index.pageCountOf) contra o trabalho 'janela' (addUrgentWork ahead)
test('de fundo: só em fatias de fundo, nenhuma urgente', () async {
  rig.scheduler.demandChapters([(spine: 2, urgent: false, beforeWindow: false)]);
  await rig.driver.urgentOnly();
  expect(rig.paginator.index.isComplete(2), isFalse);
  await rig.driver.drain();
  expect(rig.paginator.index.isComplete(2), isTrue);
});
test('demanda que cai solta o capítulo', ...);
// demandChapters([d]); alguns passos; demandChapters([]); step do alvo: memory.lookup(2, 0) == null
// galley_scroll_view_test.dart
testWidgets('goTo no arremesso: demandas zeradas e capítulo solto', (tester) async {   // Review Focus 3
  // no quadro 10 do arremesso a 8.000 rumo à borda: controller.goTo(outro capítulo);
  // depois do salto: expect(r.scheduler.debugDemands, isEmpty) — getter @visibleForTesting
});
testWidgets('troca de fonte no arremesso: demandas zeradas', ...);              // Review Focus 2
// harness (timing)
for (final spin in [true, false])
  testWidgets('parado a 1 faixa da borda (animação: $spin): a 1ª faixa do seguinte '
      'em ≤ 60 quadros e o capítulo inteiro sem rolar', (tester) async {
    // spin: com _Spinner; sem: laço de bateria (pump só com hasScheduledFrame, frames == 0)
    expect(firstStripOfNext, lessThanOrEqualTo(60));
    expect(paginator.index.isComplete(next), isTrue);
  });
```

`LayoutScheduler` ganha `@visibleForTesting List<ChapterDemand> get debugDemands`.

- [ ] **Step 2:** `flutter test test/features/reader/domain/chapter_demand_test.dart test/features/reader/domain/layout_scheduler_test.dart test/features/reader/presentation/galley_scroll_view_test.dart` e `flutter test --tags timing <harness> --plain-name "parado a 1 faixa"` → FAIL.
- [ ] **Step 3: Implementar** (a vista calcula `windowDeadline` pela 1ª faixa da janela sem snapshot e chama `session.demandChapters` a cada relatório e mudança de janela).
- [ ] **Step 4:** os comandos → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `fix(reader): capítulo seguinte com prazo, de fundo em repouso e urgente perto da borda`.

### Task 6.3: Faixas parciais (só com o portão em "local")

**Files:**
- Modify: `book_paginator.dart` (`_runUnits` `:1447`, `_addScroll` `:1569`, `_deliverScroll` `:1587`, `_strips` `:1740`), `block_layout.dart` (o que a Task 5.1 apontou para expor o y assentado), `memory_window.dart` (`offer` `:424`)
- Modify: `benchmark/lib/src/modes/wide_paginate.dart` (passada de rolagem: cada faixa publicada contra a final; BMF `wide/scroll-partial-mismatch`)
- Create: `test/features/layout/domain/partial_strips_test.dart`

**Interfaces:**
- Produces: na rolagem, `index.pageCountOf(spine)` cresce com as faixas publicadas e `isComplete` só no fim; publicadas vão à `MemoryWindow` uma a uma; ao completar, valem as regras de hoje (≤ 2.000 parágrafos: capítulo inteiro preso). `_window()` não muda no paginado.

- [ ] **Step 1: Testes que falham**

```dart
for (final caso in ['margem negativa', 'float', 'tabela', 'imagem cruzando a borda', 'longo']) {
  test('faixas parciais idênticas às do capítulo inteiro: $caso', () async {
    final published = <int, PageContent>{};
    // passos de 1.000 µs; a cada passo, guardar pageIfReady(k) das faixas novas e conferir
    // que nenhuma já guardada some ou muda
    final whole = await layoutWhole(caso);                 // paginador de referência
    for (final MapEntry(:key, :value) in published.entries) {
      expect(value.start, whole[key].start);
      expect(value.positions, whole[key].positions);
      expect(value.items.length, whole[key].items.length);
      expect(value.clip, whole[key].clip);
    }
    expect(published.length, whole.length);
  });
}
test('a 1ª faixa sai antes de o capítulo completar', ...);
// expect(index.pageCountOf(0) >= 1 && !index.isComplete(0)) em algum passo
```

- [ ] **Step 2:** `flutter test test/features/layout/domain/partial_strips_test.dart` → FAIL (nada sai antes do fim).
- [ ] **Step 3: Implementar**, de preferência pela página infinita cortada no "y assentado" com o mesmo `_strips` (A6, opção 2); outra forma só se o oráculo der o mesmo resultado.
- [ ] **Step 4:** o comando e `flutter test test/features/layout` → PASS; `dart run tool/bench.dart wide --out <pr6>/wide.json` (de `benchmark/`) → `wide/scroll-partial-mismatch` = 0 e `wide/index-checksum` igual ao da base.
- [ ] **Step 5: Commit** `fix(layout): rolagem publica as faixas do capítulo em layout assim que assentam`.

### Task 6.4: Extensão com prefixo exato e bateria (só com o portão em "local")

**Files:**
- Modify: `lib/src/features/reader/domain/scroll_extent.dart` (`ScrollExtentModel`), `layout_scheduler.dart` (`_emit` agrupado por fatia), `galley_scroll_view.dart` (`_sync` `:1121`, `ScrollStrips.setCount` `:107`)
- Test: `test/features/reader/domain/scroll_extent_test.dart`, `galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: faixas parciais (Task 6.3).
- Produces: `bool setPrefix(int spine, double prefix)` no `ScrollExtentModel` (extensão = `max(estimativa, prefix + 1 faixa)`, `isExact` falso); `setExact` ao completar. As faixas publicadas numa fatia saem num só `_emit` → um `_sync`/`setCount` → no máximo um quadro. Correção ao completar: abaixo da tela com o leitor no prefixo; senão `scrollOffsetCorrection` pela âncora, como hoje.

- [ ] **Step 1: Testes que falham**

```dart
test('setPrefix: max(estimativa, prefixo + 1 faixa), não exato', () {
  final m = ScrollExtentModel(...)..setEstimate(1, 5000);
  expect(m.setPrefix(1, 1400), isFalse);                  // 1.400 + 700 < 5.000
  expect(m.extentOf(1), 5000);
  expect(m.setPrefix(1, 4900), isTrue);
  expect(m.extentOf(1), 5600);
  expect(m.isExact(1), isFalse);
});
testWidgets('completar com o leitor no prefixo: o conteúdo visível não se move', (tester) async {
  // parado na 1ª faixa do capítulo em layout; até isComplete:
  final y0 = r.sliver.visibleRects.first.$2.top;
  // a cada quadro: expect(r.sliver.visibleRects.first.$2.top, y0) e visibleStrips igual
});
testWidgets('completar: nenhuma faixa já pintada é remontada', (tester) async {
  final built = <PageKey>[];   // ordem de debugBuiltKeys a cada quadro; no fim:
  expect(built.toSet().length, built.length);
});
testWidgets('bateria: rolagem parada, ≤ 1 quadro por mudança de extensão', (tester) async {
  var frames = 0, changes = 0;
  r.model.addListener(() => changes++);                    // ou contar setPrefix/setExact que devolvem true
  for (var i = 0; i < 400 && !r.paginator.index.isComplete(next); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    if (tester.binding.hasScheduledFrame) { frames++; await tester.pump(); }
  }
  expect(r.paginator.index.isComplete(next), isTrue);
  expect(frames, lessThanOrEqualTo(changes));
});
```

(Se o `ScrollExtentModel` não for `Listenable`, contar as mudanças por um contador `@visibleForTesting int debugChanges` nele.)

- [ ] **Step 2:** `flutter test test/features/reader/domain/scroll_extent_test.dart test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL.
- [ ] **Step 3: Implementar.** → **Step 4:** o comando → PASS; **Vizinhos** → PASS (se o quadro sem faixa do #42 zerou, apertar a asserção dele para 0).
- [ ] **Step 5: Commit** `fix(reader): capítulo em layout entra na rolagem com o prefixo exato, um quadro por mudança`.

### Task 6.5: Harness da fronteira

**Files:**
- Modify: o harness (tira `GALLEY_FLUIDEZ`), `benchmark/flutter_layout/lib/fluidez_benches.dart` (caso "parado a 1 faixa da borda": tempo até a 1ª faixa do seguinte)

- [ ] **Step 1:** nos 3 "fronteira", `expect(report.uncoveredFrames, lessThanOrEqualTo(2)); expect(report.backgroundFrames, 0);`; caso novo `'arremesso em direção à borda: a 1ª faixa do seguinte existe antes de a borda entrar na tela'` (`index.pageCountOf(next) > 0` no primeiro quadro em que `top + viewport ≥ início do seguinte`).
- [ ] **Step 2:** `flutter test --tags timing <harness>` → PASS em todos, sem variável de ambiente (hoje 19–28 quadros sem faixa a 5.000 e 8.000). Sem a Task 6.3, vale com os capítulos do harness (200 parágrafos).
- [ ] **Step 3: Commit** `test(scroll): fronteira de capítulo no harness`.

### Task 6.6: Fechamento do PR 6

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2:** F3 com `fluidez/fling` (fronteira; livro de 3.000/60.000 palavras alternados; caso "parado"): 0 quadros com *fundo*, ≤ 2 sem faixa, o seguinte posto sem rolar (hoje estimado depois de 21 s), `maior-fatia-ms` ≤ 8 no trabalho novo (os de `_prepare`/`_makeFlow` reportados).
- [ ] **Step 3:** F4.
- [ ] **Step 4: F5.** CHANGELOG `### Fixed`: "Fixed the next chapter in scroll mode staying unlaid near a chapter end, showing only the background for seconds while the app animated: it is laid out ahead, without requesting frames at rest, and shown strip by strip." PENDENCIAS: fechar "emitir as faixas em fatias" da seção `### #52`; com o portão parado, a meta 2 só para capítulos curtos.
- [ ] **Step 5:** F6; **F7 (controlador)**.

---

## PR 7 — `perf(reader)`: destino do arremesso

Worktree `.worktrees/perf-destino-arremesso`, branch `perf/destino-arremesso`, de `main` com o PR 6.

### Task 7.1: Plano do arremesso no domínio

**Files:**
- Create: `lib/src/features/reader/domain/fling_plan.dart`, `test/features/reader/domain/fling_plan_test.dart`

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
  Velocidade de uma faixa = a menor `|Δx/Δt|` entre amostras em que ela cruza `[x, x + viewportExtent)`; índices em `strips`.

- [ ] **Step 1: Testes que falham**

```dart
final strips = [for (var k = 0; k < 20; k++) (top: k * 700.0, bottom: (k + 1) * 700.0)];
test('Clamping a 8.000 px/s: destino ~7.186 px; cauda pela forma fechada', () {
  final sim = ClampingScrollSimulation(position: 0, velocity: 8000);
  final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
  expect(plan.end, closeTo(7186, 5));
  final c = classifyFling(plan, strips, viewportExtent: 700, readingSpeed: 2100);
  expect(c.destination, [10, 11]);                         // [7.186, 7.886)
  final tL = bisect((t) => sim.dx(t) - 2100);
  expect(c.tail.first, inInclusiveRange((sim.x(tL) ~/ 700) - 1, (sim.x(tL) ~/ 700) + 2));
  expect(c.flying.intersection({...c.destination, ...c.tail}), isEmpty);
  expect(c.flying, contains(3));
});
test('Bouncing: o mesmo contrato', ...);   // BouncingScrollSimulation(spring: SpringDescription.withDampingRatio(mass: 0.5, stiffness: 100), position: 0, velocity: 8000, leadingExtent: 0, trailingExtent: 20000): destination contém end ~/ 700
test('teto de 10 s numa simulação que não acaba', () {
  final plan = planFling(start: 0, x: (t) => t * 100, isDone: (_) => false);
  expect(plan.samples.last.t, lessThanOrEqualTo(10 + 1 / 60));
});
```

- [ ] **Step 2:** `flutter test test/features/reader/domain/fling_plan_test.dart` → FAIL.
- [ ] **Step 3: Implementar** (domínio sem `dart:ui`; o teste importa a física do Flutter). → **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): plano do arremesso amostrado da simulação`.

### Task 7.2: Física da vista e montagem pelo plano

**Files:**
- Modify: `galley_scroll_view.dart` (`Scrollable(` `:1596`: `physics:`; `_report`), `reader_session.dart` (`focusScroll`, `updateScrollWindow`, `_mount`, `turn`/`request`, `beginReconfigure`)
- Test: `galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `planFling`, `classifyFling` (Task 7.1); `chapterDemands`/`demandChapters` (Task 6.2); `capStrips` (Task 2.4).
- Produces:
  - `ScrollPhysics` privada da vista (`applyTo`; `createBallisticSimulation` chama o `super` e publica a simulação com `position.pixels`), em `Scrollable(physics: ...)`; a física do `ScrollConfiguration` não muda; toda simulação nova substitui o plano.
  - `typedef FlingTargets = ({List<PageKey> destination, List<PageKey> tail, Set<PageKey> flying});` em `reader_session.dart`; `focusScroll(..., FlingTargets? fling)`, `updateScrollWindow(window, {FlingTargets? fling})`; `@visibleForTesting FlingTargets? get flingTargets`.
  - Montagem com plano: `window` = `capStrips(visíveis, [...D, ...T, ...janela fora de S], 1 atrás)`. Destino noutro capítulo: `(spine: <capítulo de D>, urgent: true, beforeWindow: true)` junto com as demandas de `chapterDemands`.
  - O plano cai quando a atividade deixa de ser `BallisticScrollActivity` (toque), quando `|v| < L`, no fim da rolagem, e em `turn`, `request` e `beginReconfigure`. D soltas contam como desperdiçadas.

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('arremesso a 8.000: D no destino; S nunca construída', (tester) async {
  final r = await openLong(tester);
  r.pages.debugBuiltKeys.clear();
  await r.fling(8000);
  final t = r.lastFlingTargets!;                            // guardado no 1º quadro com plano
  expect(t.flying, isNotEmpty);
  expect(r.pages.debugBuiltKeys.intersection(t.flying), isEmpty);
  expect(t.destination.every((k) => r.sliver.visibleStrips.contains(k)), isTrue);   // parou lá
});
testWidgets('toque no meio do arremesso: plano nulo e visíveis com tinta em ≤ 2 quadros', (tester) async {
  // quadro 10: down/up no centro
  expect(r.session.flingTargets, isNull);
  await r.frames(2);
  expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
});
testWidgets('re-arremesso: plano refeito para o destino novo', (tester) async {
  // fling(8000), no quadro 10 fling(5000): destination do 2º != do 1º, e coerente com o 2º end
});
testWidgets('correção de extensão no arremesso (applyNewDimensions): plano refeito', (tester) async {
  // arremesso para capítulo estimado que completa no meio: flingTargets muda depois da correção
});
testWidgets('goTo no arremesso: plano nulo, demandas zeradas', (tester) async {   // Review Focus 3
  expect(r.session.flingTargets, isNull);
  expect(r.scheduler.debugDemands, isEmpty);
});
testWidgets('troca de fonte no arremesso: plano nulo', (tester) async {         // Review Focus 2
  expect(r.session.flingTargets, isNull);
});
testWidgets('repouso: PositionSettled no mesmo quadro de hoje ou antes', ...);   // guarda
```

- [ ] **Step 2:** `flutter test test/features/reader/presentation/galley_scroll_view_test.dart` → FAIL nos novos.
- [ ] **Step 3: Implementar.** → **Step 4:** o comando → PASS; **Vizinhos** → PASS.
- [ ] **Step 5: Commit** `perf(reader): arremesso monta o destino primeiro e pula as faixas voando`.

### Task 7.3: Harness do PR 7

**Files:**
- Modify: o harness

- [ ] **Step 1:** "longo" 5.000 e 8.000 passam a exigir `backgroundFrames == 0`, `inklessReadingFrames == 0` e tinta faltando só em `session.flingTargets!.flying`; 2.000 sem mudança. A 8.000: `built ≤ |D| + |T| + 2` (com o PR 2 eram ~14) e D com tinta antes da chegada. Casos novos: toque no meio, re-arremesso, correção de extensão no arremesso.
- [ ] **Step 2:** `flutter test --tags timing <harness>` → PASS em todos.
- [ ] **Step 3: Commit** `test(scroll): harness do destino do arremesso`.

### Task 7.4: Fechamento do PR 7 e meta de CPU

- [ ] **Step 1:** F1–F2.
- [ ] **Step 2: Meta 6 (CPU), método (controlador).** Três builds `flutter build linux --profile` de `benchmark/flutter_layout`: **main** = `.worktrees/fluidez-cpu-base` (Task 1.1, Step 10); **PR 2** = worktree destacada no merge do PR 2 em `main`; **PR 7** = esta branch. Governador `performance`. 5 processos por lado, intercalados, cada um `--bench fluidez/fling --iterations 2 --timing`; de "longo 8.000", as medianas de fatias-ms (montagem), fatias + build-ms (UI), raster-ms, processo-ms (`utime + stime`, resolução de 1 tick), `maior-fatia-ms`, montadas, desperdiçadas e nunca-pintadas. Saídas em `.superpowers/fluidez/pr7/cpu-<lado>-<i>.txt`; tabela no PR.
- [ ] **Step 3: Conferir.** Obrigatória: fatias-ms PR 7 < PR 2 e processo-ms PR 7 ≤ PR 2. Do usuário: processo-ms PR 7 < main; se falhar só porque `main` tem `nunca-pintadas > 0`, reportar os números ao usuário, sem forçar.
- [ ] **Step 4:** F3 (`fluidez/fling fluidez/memory`): p90 de build e raster sem piora além do ruído; `maior-fatia-ms` ≤ 8. F4.
- [ ] **Step 5: F5.** CHANGELOG `### Changed`: "During a long fling in scroll mode, the strips where it will stop are prepared first and the ones passing too fast to read are skipped (at 8,000 px/s: <F3: antes> → <F3: depois> strips prepared)." PENDENCIAS: a tabela da meta 6; fora do escopo: um só shaping por parágrafo (R4/E8), soltar os parágrafos depois do `Picture` (E9), shaping em isolates (#30604), indicador de posição (E13).
- [ ] **Step 6:** F6; **F7 (controlador)**.
