# Galley — #16 Posição assentada (`PositionSettled` + `ReaderState.resumePosition`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dar ao app um evento de "a posição assentou" (fim da virada, fim da rolagem, depois dos saltos; com dedup) e uma posição de retomada que não recua entre aberturas.

**Architecture:**
- A sessão (`ReaderSession`) já guarda a âncora de leitura (`_anchor`): a posição pedida até o usuário mover, depois o início da página. Ela passa a ser publicada como `ReaderState.resumePosition`.
- Só a vista sabe quando a virada ou a rolagem terminou. As duas vistas avisam a sessão (`viewSettled()`, interno) quando ficam em repouso. A sessão faz o dedup num lugar só e emite `PositionSettled` com a origem da última troca.
- `PageChanged` não muda: continua sendo "página na tela" (anúncio de acessibilidade, número de página), inclusive na abertura.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-10-galley-issues-readlivra-design.md`, seção "#16". Avaliação detalhada (arquivo:linha) em `avaliacao-16.md` da sessão de planejamento; onde ela propunha o snapshot, vale o spec (snapshot fora).

**Decisões do plano:**
- **D1. `resumePosition` é `DocumentPosition?`.** O spec escreve `DocumentPosition get resumePosition`, mas `ReaderState.initial` não tem livro; o campo segue `position` (nulo sem livro, sempre com `href` com livro). O `PositionSettled.position` é não nulo.
- **D2. `PositionSettled.progress` = `value.progress` no instante da emissão** (progresso do início da página na tela, como hoje). Não se cria um segundo cálculo de progresso.
- **D3. Virada desfeita.** Quando uma virada (pedido sem `base`) volta à vista que contém a última posição assentada, a âncora volta a ser essa posição, não o início da página. Sem isso, "pegar a virada e voltar" mudaria a âncora de X (meio da página) para P (início) e emitiria, contrariando o spec.
- **D4. Quem chama `viewSettled`.** Paginado: no fim de `_sync`, quando a vista está em repouso (`!_dragging && _turn == null && _rest.isNotEmpty`) — cobre `_settled`, o ramo `_instant` e a troca seca. Rolagem: em `_report`, sempre que `!_scrolling` (depois de `focusScroll` ou do retorno por topo igual), e `ScrollEndNotification` agenda um `_report` pós-quadro.
- **D5. `viewSettled` não publica estado.** Só lê e emite; assim pode ser chamado dentro do `setState` da vista sem reentrância.

## Global Constraints

- **Ordem (spec):** #15 ∥ #17 → #18 (PR 1, PR 2) → **#16** → #19. Este PR parte da `main` com as quatro já mergeadas; rebase antes de começar.
- **Consome da #15:** `InteractionKind.speech`/`key` e `GalleyController.reportInteraction`; a ordem `ReaderInteraction(speech)` → `PageChanged(speech)` no `showSpoken` (o `PositionSettled(speech)` vem depois dos dois, no fim da virada); a seção `## 0.2.0` do `CHANGELOG.md` e a seção de enums do `stability.md`. `PageChangeOrigin` **não muda** na #15 (a origem `speech` já existe desde a 7b; a origem "usuário" foi descartada), então o `origin` do evento novo usa o enum como está.
- **Consome da #17:** `EpubBook.contentFingerprint`, usado na receita do guia (gravar a posição junto com a impressão; comparar antes de restaurar).
- **Consome da #18 (PR 1):** `DocumentPosition.fromJson` já rejeita `v: 1.0` (o spec põe o item nas duas issues; quem chega primeiro faz). Também o nome `TextAnchor`, motivo de a âncora pública se chamar `resumePosition`. A #18 mexe em `reader_session.dart`/`galley_controller.dart`; conferir conflitos no rebase.
- **Versão:** sai na **0.2.0**. Adicionar subtipo a `ReaderEvent` (`sealed`) é permitido numa minor (doc da classe).
- **Tipos públicos novos:** só `PositionSettled` e o campo `ReaderState.resumePosition`. Fora: `ReadingSnapshot`, `snapshot()`, `progressIsStale`, `settleDelay`, `open(book, from:)`, reemitir por mudança de progresso.
- **Comportamento (spec, literal):** "Uma virada desfeita no meio do gesto não emite, e a mesma posição não sai duas vezes seguidas." "A abertura (`open` com ou sem `at`) não emite `PositionSettled`. O `PageChanged(restore/program)` da abertura continua saindo." "Repaginar em segundo plano (fonte, tamanho) não emite."
- **Testes:** todo defeito provado por teste que falha antes da correção; vizinhos do código mexido ganham regressão. Os testes atuais de `PageChanged` (`reader_events_test`, `galley_paged_view_test`, `galley_scroll_view_test`, `fling_tap_test`, `semantics_test`, `spoken_test`, `test/api/public_usage_test`) passam sem mudança de asserção.
- **Docs:** `doc/en` e `doc/pt-BR` no mesmo commit; `CHANGELOG.md` (0.2.0); `docs/PENDENCIAS.md`; `tool/api_surface` (`_required`).
- **Camadas:** `ReaderState` fica em `reader/domain` (Dart puro); a lógica nova fica na sessão (`reader/presentation`), não no controller.

## Review Focus

1. **Fling longo na rolagem que termina por um toque** (`_stoppedFling`): espera-se 1 `PositionSettled`, não 0 — teste na Task 5.
2. **Troca de livro com uma animação de virada em curso:** o `_settled` tardio da vista não pode emitir pela sessão nova com a posição do livro antigo — teste na Task 4.
3. **`goTo` para outra posição na mesma página (paginado):** a âncora muda sem troca de página; espera-se 1 `PositionSettled(program)` com a posição nova — teste na Task 3.
4. **Rotação/redimensionar no meio de uma virada animada:** a repaginação não emite e o `PositionSettled` da virada sai uma vez, depois — teste na Task 4.
5. **Relayout da rolagem sem gesto depois de uma repaginação** (origem herdada `_lastOrigin`): 0 `PageChanged(gesture)` e 0 `PositionSettled` — teste na Task 5.

---

### Task 1: `ReaderState.resumePosition` publicado pela sessão

**Files:**
- Modify: `lib/src/features/reader/domain/reader_state.dart` (doc da classe `:166-178`, campos, `copyWith`, `==`, `hashCode`, `toString`)
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`_computeState`, `:2034`)
- Modify: `lib/src/features/reader/presentation/galley_controller.dart` (dartdoc de `value`, se cita `position` como "onde salvar")
- Test: `test/features/reader/domain/reader_state_test.dart` (novo), `test/features/reader/presentation/galley_paged_view_test.dart`, `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Produces: `ReaderState.resumePosition` (`DocumentPosition?`); `copyWith({DocumentPosition? resumePosition, bool clearResumePosition = false})`. A sessão publica `resumePosition: _started ? _anchor : null`.

- [ ] **Step 1: Testes que falham**

```dart
// reader_state_test.dart
test('resumePosition entra em ==, hashCode e copyWith', () {
  const p = DocumentPosition(1, 2, 3);
  const a = ReaderState(resumePosition: p);
  expect(a, isNot(const ReaderState()));
  expect(a.copyWith(clearResumePosition: true), const ReaderState());
  expect(const ReaderState().copyWith(resumePosition: p), a);
});

// galley_paged_view_test.dart, group('resumePosition')
testWidgets('abrir com at no meio da página: position é o início, '
    'resumePosition é o at', ...);
// at = posição de uma linha do meio da 1ª página do capítulo 1 (lines: 100)
expect(rig.c.value.position, isNot(at));            // prova do recuo
expect(rig.c.value.resumePosition, at.withHref(rig.c.value.position!.href)); // mesmo capítulo
testWidgets('repaginar (fonte maior) sem virar mantém resumePosition == at', ...);
testWidgets('depois de virar, resumePosition == position (início da página)', ...);

// galley_scroll_view_test.dart
testWidgets('rolagem: resumePosition == position depois de rolar', ...);
```

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/reader/domain/reader_state_test.dart test/features/reader/presentation/galley_paged_view_test.dart --plain-name resumePosition`
Expected: FAIL (não compila: `resumePosition` não existe).

- [ ] **Step 3: Implementar**

Campo + `copyWith`/`==`/`hashCode`/`toString`. Dartdoc (EN): "The position to save to resume reading here (with an `href`): the position requested on open or `goTo` until the user moves, then the start of the page (scroll: the top of the viewport). Stays put across repaginations. `null` without a book." A doc de `position` passa a dizer só "start of the page (or view) on screen"; a de `progress` ganha "an estimate while [pageIsEstimate]". Na sessão, `_computeState` acrescenta `resumePosition`.

- [ ] **Step 4: Rodar os testes novos e os vizinhos**

Run: `flutter test test/features/reader/ test/api/`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(reader): ReaderState.resumePosition publica a âncora de leitura"
```

### Task 2: `_samePage` considera a geração (pendência `PENDENCIAS.md:576`)

**Files:**
- Modify: `lib/src/features/reader/presentation/reader_session.dart` (`_commit`, `:1738`)
- Test: `test/features/reader/presentation/galley_paged_view_test.dart` (ou o teste de sessão que já cobre repaginação com pedido fundido)

**Interfaces:**
- Produces: em `_commit`, `changed = previous == null || !_samePage(previous, key) || (request.origin != null && previous.generation != key.generation)`. `_toward` (`:1683`) não muda: lá a geração já é conferida.

- [ ] **Step 1: Teste que falha**

`testWidgets('next() fundido durante a repaginação emite PageChanged mesmo com (capítulo, local) igual ao antigo')`: abrir na página local 1 do capítulo 0; `beginReconfigure` via mudança de preferência que faça a página seguinte da geração nova ter o mesmo `(spine, local)` da antiga (ex.: fonte maior, de modo que `next()` a partir da âncora caia em local 1); chamar `controller.next()` antes do `reconfigured`; esperar.
Asserção: `rig.changes.last.origin == PageChangeOrigin.program` e `rig.changes.length == antes + 1`; o `Future<bool>` do `next()` completa `true`.

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/reader/presentation/galley_paged_view_test.dart --plain-name "fundido durante a repaginação"`
Expected: FAIL (nenhum `PageChanged`; `next()` completa `false`).

- [ ] **Step 3: Implementar** a condição de `changed` acima.

- [ ] **Step 4: Regressão e suíte da sessão**

Acrescentar: `testWidgets('repaginação sem pedido não emite PageChanged')` (mudar fonte, 0 eventos novos). Run: `flutter test test/features/reader/`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git commit -am "fix(reader): troca de página compara também a geração (next fundido na repaginação)"
```

### Task 3: Evento `PositionSettled` e `ReaderSession.viewSettled()`

**Files:**
- Modify: `lib/src/features/reader/presentation/reader_events.dart` (novo subtipo depois de `PageChanged`)
- Modify: `lib/src/features/reader/presentation/reader_session.dart`
- Modify: `lib/galley.dart` (`show PositionSettled`)
- Modify: `tool/api_surface/test/public_surface_test.dart` (`_required`: `'PositionSettled'`)
- Modify: `test/support/controller_harness.dart` (`List<PositionSettled> get settles`)
- Test: `test/features/reader/presentation/reader_events_test.dart`, `test/features/reader/presentation/position_settled_test.dart` (novo, sessão via harness, sem vista)

**Interfaces:**
- Produces:
  - `final class PositionSettled extends ReaderEvent { const PositionSettled({required PageChangeOrigin origin, required DocumentPosition position, required double progress}); }` com `==`, `hashCode`, `toString() => 'PositionSettled(${origin.name}, $position, $progress)'`.
  - `void ReaderSession.viewSettled()` — a vista está em repouso.
  - Estado novo na sessão: `DocumentPosition? _lastSettled`, `PageChangeOrigin? _moveOrigin`.
- Regras (o que a assinatura não determina):
  - `viewSettled` retorna sem emitir se `_disposed || _paused || _request != null || _status is! ReaderReady || _moveOrigin == null || _anchor == _lastSettled`. Senão `_lastSettled = _anchor` e emite `PositionSettled(origin: _moveOrigin!, position: _anchor, progress: _state.progress)`. Não chama `_publish` (D5).
  - `_commit` com `!wasReady` (abertura): `_lastSettled = _anchor`, `_moveOrigin = null`.
  - `_commit` com `changed && request.origin != null`: `_moveOrigin = request.origin`. `_toward` no ramo "já na tela" com `base != null && delta == 0` e âncora diferente: `_moveOrigin = request.origin` (`goTo` na mesma página).
  - `focusScroll`: se `_withHref(top) != _anchor`, `_moveOrigin = origin`.
  - D3: em `_toward`, antes de escolher `target`, se `request.base == null && _lastSettled != null && _viewKeyOf(_lastSettled!) == key` (mesma geração), `target = _lastSettled!`. Helper: `PageKey? _viewKeyOf(DocumentPosition p)` = `_paginator.pageOf(p)` → `_viewStart(_keyOfGlobal(n))`, `null` se a página não existe.
  - Pedidos com `origin == null` (repaginação) não mudam `_moveOrigin` nem `_lastSettled`.

- [ ] **Step 1: Testes que falham**

```dart
// reader_events_test.dart
test('PositionSettled: igualdade por valor e toString', ...);
// o teste existente 'switch exaustivo sobre ReaderEvent com os 6 casos' passa a 7 casos.

// position_settled_test.dart (harness: h.openReady(book, at: x); session = h.engine.session!)
test('abertura com e sem at: 0 PositionSettled; PageChanged(restore/program) continua', ...);
test('viewSettled depois de next(): 1 PositionSettled(program) com position == value.resumePosition', ...);
test('viewSettled duas vezes sem mover: 1 evento só', ...);
test('viewSettled com pedido pendente ou durante beginReconfigure: 0', ...);
test('repaginação (setPreferences) + viewSettled: 0 eventos, resumePosition igual', ...);
test('goTo para outra posição na mesma página + viewSettled: 1 PositionSettled(program) com a posição nova', ...); // Review Focus 3
test('goTo para a mesma posição + viewSettled: 0', ...);
test('virada desfeita: next() e previous() antes do viewSettled: 0 eventos e resumePosition == at', ...); // D3
test('progress do evento == value.progress no instante', ...);
test('depois de dispose, viewSettled não emite nem lança', ...);
```

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/reader/presentation/position_settled_test.dart test/features/reader/presentation/reader_events_test.dart`
Expected: FAIL (não compila: `PositionSettled`/`viewSettled` não existem).

- [ ] **Step 3: Implementar** o evento, as regras acima, o export e o `_required`.

- [ ] **Step 4: Rodar**

Run: `flutter test test/features/reader/ test/api/` e `cd tool/api_surface && dart test` (passa só no 3.47.5; localmente no 3.50.1 a falha conhecida da PENDENCIAS é aceita, o CI confere).
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(reader): evento PositionSettled com dedup na sessão"
```

### Task 4: Vista paginada avisa o repouso

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_paged_view.dart` (`_sync`, `:317-378`)
- Test: `test/features/reader/presentation/galley_paged_view_test.dart` (`group('PositionSettled')`), `test/features/reader/presentation/spoken_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `ReaderSession.viewSettled()` (Task 3).
- Produces: `_sync` termina com `if (!_dragging && _turn == null && _rest.isNotEmpty) session.viewSettled();` em todos os caminhos de repouso (D4). Nenhuma chamada em `_finish` nem durante o arraste.

- [ ] **Step 1: Testes que falham** (`settles` = `rig.h.settles`)

```dart
testWidgets('arraste 60% → nenhum PositionSettled antes do fim da animação; 1 depois, origin gesture, position == value.resumePosition', ...);
testWidgets('pegar a virada e voltar: 2 PageChanged (como hoje) e 0 PositionSettled; resumePosition == at', ...);
testWidgets('ir e voltar com duas viradas completas: 2 PositionSettled', ...);
testWidgets('transition: PageTransitions.none → 1 PositionSettled por virada', ...);
testWidgets('goToSpine(2) (troca seca) → 1 PositionSettled(program)', ...);
testWidgets('goToTocEntry → 1 PositionSettled(program)', ...);
testWidgets('spread e rtl (spineAttrs page-progression-direction rtl): 1 por virada', ...);
testWidgets('mudar preferências sem mover: 0 PositionSettled', ...);
testWidgets('redimensionar no meio de uma virada animada: 1 PositionSettled, depois da repaginação', ...); // Review Focus 4
testWidgets('abrir outro livro com virada em curso: nenhum PositionSettled do livro anterior', ...);      // Review Focus 2
// semantics_test.dart
testWidgets('ação de rolar da acessibilidade: 1 PositionSettled(accessibility)', ...);
// spoken_test.dart
testWidgets('showSpoken(follow: true) que vira: ReaderInteraction(speech), PageChanged(speech), PositionSettled(speech), nessa ordem', ...);
testWidgets('showSpoken sem virar: 0 PositionSettled', ...);
```

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/reader/presentation/galley_paged_view_test.dart --plain-name PositionSettled`
Expected: FAIL (0 eventos: a vista ainda não chama `viewSettled`).

- [ ] **Step 3: Implementar** a chamada no fim de `_sync` (D4).

- [ ] **Step 4: Rodar a vista e os vizinhos**

Run: `flutter test test/features/reader/presentation/ test/features/reader/lifecycle_test.dart test/features/reader/controller_fuzz_test.dart`
Expected: PASS, sem mudança nas asserções de `PageChanged` existentes.

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(reader): vista paginada avisa a sessão quando a virada assenta"
```

### Task 5: Vista de rolagem avisa o repouso

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_report`, `:1197-1258`; `ScrollEndNotification`, `:1327`)
- Test: `test/features/reader/presentation/galley_scroll_view_test.dart` (`group('PositionSettled')`), `test/features/reader/presentation/fling_tap_test.dart`

**Interfaces:**
- Consumes: `ReaderSession.viewSettled()`.
- Produces: em `_report`, depois dos guardas de geração e de `ReaderReady`, `if (!_scrolling) session.viewSettled()` tanto depois do `focusScroll` quanto no retorno por `top == _reported` (D4). No `ScrollEndNotification`, além do que já faz, agendar `_onLayout()` (relatório pós-quadro), para o repouso sair mesmo sem relayout.

- [ ] **Step 1: Testes que falham**

```dart
testWidgets('fling longo: N > 1 PageChanged(gesture) e exatamente 1 PositionSettled(gesture), depois do ScrollEnd', ...);
testWidgets('rolar 300 px devagar e soltar: 1 PositionSettled, position == value.resumePosition == value.position', ...);
testWidgets('goTo (salto, sem notificação de rolagem): 1 PositionSettled(program)', ...);
testWidgets('abertura com at: 0 PositionSettled', ...);
testWidgets('repaginação sem gesto depois de uma rolagem: 0 PageChanged(gesture) e 0 PositionSettled', ...); // Review Focus 5
// fling_tap_test.dart
testWidgets('fling parado por um toque: 1 PositionSettled', ...); // Review Focus 1
```

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/reader/presentation/galley_scroll_view_test.dart --plain-name PositionSettled`
Expected: FAIL nos testes de emissão (0 eventos). O de repaginação sem gesto pode já passar; se falhar por `PageChanged(gesture)` herdado, é um defeito: corrigir em `_report` (relayout sem interação não informa topo novo com origem `gesture`; mantém a `keep`) e manter o teste como prova.

- [ ] **Step 3: Implementar** as chamadas acima.

- [ ] **Step 4: Rodar a vista e os vizinhos**

Run: `flutter test test/features/reader/presentation/ test/features/reader/domain/scroll_extent_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(reader): rolagem avisa a sessão no fim da rolagem e dos saltos"
```

### Task 6: Guia, CHANGELOG e pendências

**Files:**
- Modify: `doc/en/reading-position.md`, `doc/pt-BR/reading-position.md` (reescrita de "Save")
- Modify: `doc/snippets/reading_position.dart` (regiões `save`, `current`; nova `flush`)
- Modify: `doc/en/reading.md`, `doc/pt-BR/reading.md` ("Page events": `PositionSettled`)
- Modify: `CHANGELOG.md` (`## 0.2.0`), `docs/PENDENCIAS.md` (`:576`, `:517`, `:761-764`)
- Modify: `docs/superpowers/specs/2026-12-01-galley-sp6-render-design.md` (§8.2, nota de uma linha: evento `PositionSettled` na 0.2.0)
- Test: `test/docs/snippets_test.dart`, `test/docs/docs_parity_test.dart` (existentes), `test/features/layout/domain/document_position_json_test.dart`

- [ ] **Step 1: Conferir o JSON da posição (da #18)**

Run: `grep -n "1.0\|NaN" test/features/layout/domain/document_position_json_test.dart`
Expected: há teste de `v: 1.0` rejeitado. O que a #18 não fechou do item `PENDENCIAS.md:517` (inteiro enorme, `NaN`, spine vazio com `href`) entra aqui como teste; se algum falhar, corrigir `DocumentPosition.fromJson` com o teste como prova.

- [ ] **Step 2: Snippet**

`save`: `controller.events.listen` com `if (event case PositionSettled(:final position, :final progress))` gravando `position.toJson()` e `progress` junto com `book.contentFingerprint` (#17). `current` vira `controller.value.resumePosition`. `flush` (nova): `AppLifecycleListener(onPause: ...)` gravando `value.resumePosition`. Debounce fica com o app (uma frase no guia, sem código).

- [ ] **Step 3: Guia EN + pt-BR**

"Save" diz: grave no `PositionSettled` e no `paused`; `value.position` é o início da página e recua a posição se for gravado; não grave o `PageChanged` da abertura (repete o que o app passou). "Restore": compare a impressão gravada com `book.contentFingerprint` antes de passar `at`. Rodar `dart run tool/docs/sync_snippets.dart`.

- [ ] **Step 4: CHANGELOG e PENDENCIAS**

CHANGELOG `0.2.0`: "`PositionSettled` event and `ReaderState.resumePosition` (#16)"; "Fixed: a `next()` merged into a repagination could skip `PageChanged`". PENDENCIAS: riscar `:576` (e `:517` se fechado); reescrever `:761-764` com a recomendação nova (gravar no `PositionSettled` e no `paused` com `resumePosition` + `contentFingerprint`); registrar as decisões de não fazer do spec (snapshot, `progressIsStale`, reemitir por progresso).

- [ ] **Step 5: Rodar**

Run: `flutter test test/docs/ test/features/layout/domain/document_position_json_test.dart`
Expected: PASS (paridade EN/pt-BR e trechos sincronizados).

- [ ] **Step 6: Commit**

```bash
git commit -am "docs(reader): receita de posição com PositionSettled e resumePosition"
```

### Task 7: Fechamento

- [ ] **Step 1: Suíte**

Run: `flutter test --exclude-tags heavy,golden && flutter analyze --fatal-infos && dart format --output=none --set-exit-if-changed .`
Expected: tudo verde, 0 issues, nada a formatar.

- [ ] **Step 2: Gates de benchmark** (toca leitura: sessão e vistas)

Run (de `benchmark/`): `dart run tool/bench.dart instructions --base origin/main --head HEAD --out instr.json --report instr.md` e `dart run tool/bench.dart ab --base origin/main --head HEAD --out ab.json`
Expected: `instructions` sem regressão > 0,5%; `ab` sem IC inteiro acima de +5%. `viewSettled` só roda em repouso, não por quadro; layout e pintura não mudam.

- [ ] **Step 3: PR (só com OK do usuário para push/PR)**

Branch `feat/posicao-assentada`. Título: `feat(reader): PositionSettled e ReaderState.resumePosition`. Corpo curto: problema (posição salva recua; eventos demais para gravar), mudança (evento com dedup, `resumePosition`, `_samePage` com geração), testes, `Fixes #16`.
