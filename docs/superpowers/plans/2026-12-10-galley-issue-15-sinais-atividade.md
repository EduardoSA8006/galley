# Galley — Issue #15: sinais de atividade (fala e tecla) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tudo que conta como atividade de leitura sai em `controller.events`. A fala gera `ReaderInteraction(speech)` a cada `showSpoken`. O app relata teclas e botões com `GalleyController.reportInteraction`.

**Architecture:**
- `InteractionKind` ganha `speech` e `key`, no fim do enum.
- `ReaderSession.reportInteraction` separa duas coisas: o sinal de atividade e a invalidação do link pendente. A fala emite o sinal e **não** cancela o link pendente.
- `GalleyController` ganha `reportInteraction`, que delega à sessão. `showSpoken` passa a chamá-lo com `speech` antes de decidir se segue a fala.
- Nada de `Focus`/`Shortcuts` no pacote: o app mapeia a tecla para a ação.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (CI 3.47.5 + estável). Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-10-galley-issues-readlivra-design.md`, seção "#15". Avaliação de apoio (arquivo:linha, já conferida no código): `avaliacao-15.md` na pasta de rascunho da sessão de planejamento. Onde as duas divergem, vale o spec.

**Decisões do plano:**
- **D1. Livro falho:** `reportInteraction` com o livro em `ReaderFailed` não emite. É a mesma guarda de `showSpoken` (`_disposed || b == null || b.failed`). O spec só fala de "sem livro aberto" e de "depois de `dispose`"; um leitor falho não tem leitura para marcar como ativa.
- **D2. Abertura:** antes de a sessão existir (`_book == null`), `reportInteraction` não faz nada. Depois que a sessão existe (`ReaderOpening` com `_book` posto, ou `ReaderReady`), emite.
- **D3. `showSpoken` emite depois das validações** (livro aberto, não falho, `start.spineIndex` no spine) e antes de gravar `marks.spoken` e de `follow`. Uma chamada ignorada não emite. Uma chamada válida emite sempre: página parada, `follow: false` e o modo palavra a palavra, uma vez por chamada.
- **D4. `end` antes de `start` (pendência):** corta-se para o fim do capítulo só quando `end.spineIndex > start.spineIndex`. Com `end` num capítulo anterior, a faixa fica como veio (`start > end`) e não desenha nada, igual a `start > end` no mesmo capítulo. Sem `assert`, porque lançaria em debug num app de TTS. A chamada continua emitindo `speech` e seguindo `start`.
- **D5. `reportInteraction` não move nada:** não muda posição, página, seleção nem marcas. A receita de teclado é `reportInteraction(InteractionKind.key)` seguido de `next()`.
- **D6. Sem origem "usuário"** em `next`/`previous`/`goTo` (item 3 da issue, descartado no spec). Registrar a decisão em `docs/PENDENCIAS.md`.

## Global Constraints

- **Versão:** sai na **0.2.0**. Acrescentar valores a um enum quebra `switch` exaustivo nos apps. Entrada "Breaking" no `CHANGELOG.md`.
- **API pública nova, só esta:** `InteractionKind.speech`, `InteractionKind.key` e `void GalleyController.reportInteraction(InteractionKind kind)`. Nenhum tipo novo. `tool/api_surface` é atualizado no mesmo PR.
- **Sem dependências novas.**
- **Arquitetura:** feature-first + core. O `test/architecture/layering_test.dart` continua verde.
- **Testes:** todo defeito ou falha é provado com um teste que falha antes da correção, e os vizinhos do código mexido ganham testes de regressão.
- **Documentação:** `doc/en` e `doc/pt-BR` mudam no mesmo commit (paridade por `test/docs/docs_parity_test.dart`). Os trechos de código vêm de `doc/snippets/*.dart`, sincronizados com `dart run tool/docs/sync_snippets.dart` e conferidos por `test/docs/snippets_test.dart`.
- **Língua:** dartdoc público e guias `doc/en` em inglês; comentários `//`, de membros privados e de `reader_session.dart` (não exportado) em português. Sem jargão interno (SP, Task, spec, §, PENDENCIAS, readlivra) em dartdoc, guias e `CHANGELOG`.
- **Um PR por issue** (`feat/sinais-atividade`). Push e PR só com OK do usuário.

## Review Focus

1. **Toque em nota durante o TTS.** Com a fala ligada, uma frase nova chega a cada poucos segundos. Um toque numa nota feito no meio disso tem de abrir a nota. Teste: Task 2, `fala não descarta a resposta de nota pendente`.
2. **Relato cedo demais ou tarde demais.** O app pode ligar o listener de teclado antes de `open` ou chamar o relato depois de `dispose`. Nada pode lançar nem emitir. Teste: Task 3, grupo `sem livro`.
3. **Rolagem da fala no modo rolagem não pode parecer gesto.** Seguir a fala rola a vista; isso não pode sair como `ReaderInteraction(scroll)`. Teste: Task 4, `rolagem: faixa abaixo da viewport → [speech] e PageChanged(speech), nenhum scroll`.
4. **Palavra a palavra.** `showSpoken(..., follow: false)` por palavra emite um evento por chamada e nunca vira a página. Teste: Task 4, `três chamadas follow: false → três ReaderInteraction(speech), nenhum PageChanged`.
5. **Ordem dos eventos quando a fala vira a página.** Quem mede atividade pode tratar `PageChanged(speech)` à parte e espera o sinal antes. Teste: Task 4, `faixa na página 2 → ReaderInteraction(speech) antes de PageChanged(speech)`.

---

### Task 1: `InteractionKind` ganha `speech` e `key`; doc de estabilidade de enums

**Files:**
- Modify: `lib/src/features/reader/domain/reader_state.dart:89-124` (os dois enums e seus dartdocs)
- Modify: `lib/src/features/reader/presentation/reader_events.dart:57-74` (dartdoc de `ReaderInteraction`)
- Modify: `doc/en/stability.md`, `doc/pt-BR/stability.md`
- Modify: `CHANGELOG.md`
- Test: `test/features/reader/presentation/reader_events_test.dart:34-36`, `test/api/public_usage_test.dart:269`

**Interfaces:**
- Produces: `enum InteractionKind { tap, drag, scroll, accessibility, select, speech, key }`. A ordem é fixa: os valores novos ficam no fim.

- [ ] **Step 1: Write the failing test**

Em `reader_events_test.dart`, troque `InteractionKind tem select` por:

```dart
test('InteractionKind: select, speech e key no fim, nessa ordem', () {
  expect(InteractionKind.values, [
    InteractionKind.tap, InteractionKind.drag, InteractionKind.scroll,
    InteractionKind.accessibility, InteractionKind.select,
    InteractionKind.speech, InteractionKind.key,
  ]);
});
```

Em `public_usage_test.dart:269`, acrescente `expect(InteractionKind.speech.name, 'speech');` e `expect(InteractionKind.key.name, 'key');`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/reader/presentation/reader_events_test.dart test/api/public_usage_test.dart`
Expected: FAIL de compilação, "Member not found: 'speech'".

- [ ] **Step 3: Implement**

- `InteractionKind`: acrescente `speech` ("Speech: a `showSpoken` call, or speech the app reports.") e `key` ("A key: keyboard, volume buttons, remote control or page-turn pedal, reported by the app."). Uma linha no dartdoc de `tap`: um botão na tela do app conta como `tap`.
- Dartdoc do enum `InteractionKind`: "The kind of reading activity in a [ReaderInteraction]." Nos dois enums (`InteractionKind` e `PageChangeOrigin`), acrescente: "New values can be added in a minor version: end a `switch` with `case _`."
- Dartdoc de `ReaderInteraction`: "A reading activity signal: a user interaction (tap, drag, scroll, accessibility, selection, key) or speech. An app can use it to mark session activity." Cite `GalleyController.reportInteraction` com `[ ]` só depois da Task 3; aqui, texto simples.
- `stability.md` (en e pt-BR): nova seção `## Enums that can grow` / `## Enums que podem crescer`, logo depois de "Sealed types". O texto diz que `PageChangeOrigin` e `InteractionKind` podem ganhar valores numa versão minor, listados no changelog, e que um `switch` sobre eles deve terminar com `case _`.
- `CHANGELOG.md`: nova seção `## 0.2.0` no topo. Se outra issue já a criou, acrescente na existente. Entradas: `* **Breaking:** \`InteractionKind\` gains \`speech\` and \`key\`. A \`switch\` that lists every value needs a \`case _\`.`

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/features/reader/presentation/reader_events_test.dart test/api/public_usage_test.dart test/docs/`
Expected: PASS. O `switch exaustivo sobre ReaderEvent` continua verde.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/reader/domain/reader_state.dart lib/src/features/reader/presentation/reader_events.dart doc/en/stability.md doc/pt-BR/stability.md CHANGELOG.md test/features/reader/presentation/reader_events_test.dart test/api/public_usage_test.dart
git commit -m "feat(reader): InteractionKind ganha speech e key; estabilidade de enums"
```

---

### Task 2: a fala não descarta o link pendente

**Files:**
- Modify: `lib/src/features/reader/presentation/reader_session.dart:449-454` (comentário de `turn`), `:481-488` (`reportInteraction`)
- Test: `test/features/reader/presentation/links_test.dart`

**Interfaces:**
- Consumes: `InteractionKind.speech` (Task 1).
- Produces: `ReaderSession.reportInteraction(InteractionKind kind)` emite sempre. Chama `cancelPendingLink()` para todo `kind` **exceto** `InteractionKind.speech`.

- [ ] **Step 1: Write the failing test**

Em `links_test.dart`, depois dos testes `I1`, com o mesmo rig (`_open(tester, notesSemanticAside)`, `r.h.source.holdNote = Completer<void>()`):

```dart
testWidgets('fala não descarta a resposta de nota pendente', (tester) async {
  // toca a chamada r1; antes da resposta:
  r.h.engine.session!.reportInteraction(InteractionKind.speech);
  // hold.complete(); settle
  expect(r.events<NoteTapped>(), hasLength(1));
  expect(r.events<ReaderInteraction>().map((e) => e.kind),
      contains(InteractionKind.speech));
});

testWidgets('relato tap/key antes da resposta: nenhum NoteTapped', (tester) async {
  // mesmo roteiro, com reportInteraction(InteractionKind.key) na sessão
  expect(r.events<NoteTapped>(), isEmpty);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/reader/presentation/links_test.dart --plain-name 'fala não descarta'`
Expected: FAIL. `NoteTapped` tem 0 elementos (hoje todo relato cancela). O teste de `key` já passa: ele protege a regressão.

- [ ] **Step 3: Implement**

- Em `reportInteraction`: `if (kind != InteractionKind.speech) cancelPendingLink();`. O comentário em português explica o motivo: a fala chega a cada frase e não é um gesto. Se cancelasse, um toque em nota durante o TTS falharia em silêncio.
- Comentário de `turn` (`:449`): a virada por teclado cancela o link pendente pelo relato do app (`reportInteraction(key)` antes de `next()`), não pela origem. Só `gesture` e `accessibility` cancelam aqui.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/features/reader/presentation/links_test.dart test/features/reader/presentation/selection_gestures_test.dart test/features/reader/presentation/fling_tap_test.dart test/features/reader/presentation/content_taps_test.dart test/features/reader/presentation/galley_note_view_test.dart`
Expected: PASS. Os relatos internos (toque, seleção, rolagem, acessibilidade) continuam cancelando: os testes `I1` são a regressão.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/reader/presentation/reader_session.dart test/features/reader/presentation/links_test.dart
git commit -m "fix(reader): relato de fala não descarta a resposta de link pendente"
```

---

### Task 3: `GalleyController.reportInteraction` público e receita de teclado

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_controller.dart` (método novo perto de `clearSelection`, ~`:863`)
- Modify: `doc/en/reading.md` e `doc/pt-BR/reading.md` (§"Page events" / "Eventos de página")
- Modify: `doc/snippets/reading.dart` (região nova `key-turn`)
- Modify: `tool/api_surface/test/public_surface_test.dart`
- Modify: `CHANGELOG.md`
- Create: `test/features/reader/presentation/report_interaction_test.dart`
- Test: `test/features/reader/presentation/links_test.dart`, `test/api/public_usage_test.dart`

**Interfaces:**
- Consumes: `ReaderSession.reportInteraction` (Task 2).
- Produces: `void reportInteraction(InteractionKind kind)` em `GalleyController`. Faz `if (_disposed || b == null || b.failed) return;` e depois `b.session.reportInteraction(kind)`. Task 4 o chama de `showSpoken`.

- [ ] **Step 1: Write the failing tests**

`report_interaction_test.dart` (com `ControllerHarness`, sem widget quando possível, como `galley_controller_test.dart`):

- `reportInteraction(key) → um ReaderInteraction(key); posição, página e anchor iguais`. Depois de `openReady` e `drain`, guarde `h.state` e `h.pageChanges.length`. Faça o relato e `h.drain()`. Então `h.events.whereType<ReaderInteraction>().map((e) => e.kind).toList() == [InteractionKind.key]`, `h.state == antes` e nenhum `PageChanged` novo.
- `cada kind sai como veio`: `for (final k in InteractionKind.values)` relata `k`. Os kinds emitidos são exatamente `InteractionKind.values`.
- `receita: reportInteraction(key) + next → [ReaderInteraction(key), PageChanged(program)]`: filtra `events` pelos dois tipos e confere a ordem.
- grupo `sem livro`:
  - `antes de open: não lança e não emite`;
  - `open em curso, antes da sessão existir: não lança e não emite`. Chame `open` sem `await` e relate na mesma volta síncrona;
  - `livro falho (ReaderFailed): não emite`. O livro precisa falhar já aberto (`b.failed`). Use o roteiro de `galley_controller_test.dart:138-152`: `h.inners.single.crashForTest()` duas vezes, com `settle` entre elas. O `sourceFactory` que lança não serve, porque falha antes de `_book` existir;
  - `depois de dispose: não lança`. O stream fechado não recebe nada.

Em `links_test.dart`: `controller.reportInteraction(key) antes da resposta: nenhum NoteTapped`. Use `r.c.reportInteraction` no lugar da sessão.

Em `public_usage_test.dart`: chame `controller.reportInteraction(InteractionKind.key)` no teste de fala já existente (`:388`). Confira por `controller.events` que sai um `ReaderInteraction(kind: InteractionKind.key)`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/features/reader/presentation/report_interaction_test.dart`
Expected: FAIL de compilação, "The method 'reportInteraction' isn't defined for the type 'GalleyController'".

- [ ] **Step 3: Implement**

- O método, com dartdoc em inglês, diz:
  - relata uma interação que o app tratou (tecla, botão, o próprio TTS) e emite `ReaderInteraction(kind)` em [events];
  - não move a posição;
  - todo `kind` exceto `speech` descarta a resposta pendente de um toque em link ou nota, como um toque;
  - sem livro aberto, com o leitor falho ou depois de [dispose], não faz nada;
  - receita: `reportInteraction(InteractionKind.key)` antes de [next].
- Agora o dartdoc de `ReaderInteraction` (Task 1) pode citar `[GalleyController.reportInteraction]`.
- `public_surface_test.dart`: teste novo `atividade: reportInteraction(InteractionKind) → void, sem @experimental`. Confere o tipo de retorno `void`, os parâmetros `['kind']` (posicional, obrigatório) e a ausência de `hasExperimental`.
- `doc/snippets/reading.dart`: função `Future<void> onNextKey(GalleyController controller)` com a região `key-turn`, contendo as duas linhas da receita.
- `reading.md` (en e pt-BR), §"Page events":
  - troque "User interactions arrive as `ReaderInteraction`" por um parágrafo que trate `ReaderInteraction` como sinal de atividade e liste os kinds (`tap`, `drag`, `scroll`, `accessibility`, `select`, `speech`, `key`);
  - nova subseção `### Keys and buttons` / `### Teclas e botões`, com o trecho `key-turn`. Ela diz: teclado, volume, controle e pedal são `key`; um botão na tela do app é `tap`; o pacote não escuta teclas.
- Rode `dart run tool/docs/sync_snippets.dart`.
- `CHANGELOG.md` 0.2.0: `* \`GalleyController.reportInteraction\` reports an interaction the app handled (a key, a button, its own speech) as a \`ReaderInteraction\`.`

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/features/reader/presentation/report_interaction_test.dart test/features/reader/presentation/links_test.dart test/api/public_usage_test.dart test/docs/ && (cd tool/api_surface && dart test)`
Expected: PASS. O `api_surface` só passa no Flutter 3.47.5 (`docs/PENDENCIAS.md`, "tool/api_surface"). Se falhar localmente no 3.50.1 com o erro conhecido de `ChangeNotifier`/`ValueListenable`, quem confere é a CI do PR. `public_docs_reader_test.dart` deve passar: dartdoc em inglês e sem jargão.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/reader/presentation/galley_controller.dart lib/src/features/reader/presentation/reader_events.dart doc/en/reading.md doc/pt-BR/reading.md doc/snippets/reading.dart tool/api_surface/test/public_surface_test.dart CHANGELOG.md test/features/reader/presentation/report_interaction_test.dart test/features/reader/presentation/links_test.dart test/api/public_usage_test.dart
git commit -m "feat(reader): GalleyController.reportInteraction para teclas e botões do app"
```

---

### Task 4: `showSpoken` emite `ReaderInteraction(speech)`; `end` antes de `start`

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_controller.dart:972-1000` (`showSpoken` e seu dartdoc)
- Modify: `doc/en/text-to-speech.md`, `doc/pt-BR/text-to-speech.md`, `doc/snippets/text_to_speech.dart` (região nova `own-speech`)
- Modify: `CHANGELOG.md`, `docs/PENDENCIAS.md`, `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md:223` (nota)
- Test: `test/features/reader/presentation/spoken_test.dart`

**Interfaces:**
- Consumes: `GalleyController.reportInteraction` (Task 3).
- Produces: nada novo na API. `showSpoken` passa a emitir.

- [ ] **Step 1: Write the failing tests**

Em `spoken_test.dart`, acrescente o auxiliar `List<InteractionKind> _kinds(ControllerHarness h) => [for (final e in h.events) if (e is ReaderInteraction) e.kind];`. Conte a partir de um `before` tirado logo antes de cada `_speak`.

Paginada:
- `faixa na página 1 → um ReaderInteraction(speech), nenhum PageChanged`. Mais um `expect` no teste existente da página 1: os kinds novos são `[speech]`.
- `faixa na página 2 → ReaderInteraction(speech) antes de PageChanged(speech)`. Nos eventos novos (`h.events.skip(before)`), filtrados por `ReaderInteraction`/`PageChanged`, a sequência é `[ReaderInteraction(kind: speech), PageChanged(origin: speech, ...)]`. Compare tipo e campo; não compare `page`.
- `follow: false → um ReaderInteraction(speech)`, também como `expect` no teste existente.
- `três chamadas follow: false → três ReaderInteraction(speech), nenhum PageChanged`.
- `lado a lado: página da direita → um ReaderInteraction(speech)`, no teste existente.

Rolagem:
- `faixa já na vista → [speech]`, no teste existente.
- `rolagem: faixa abaixo da viewport → [speech] e PageChanged(speech), nenhum scroll`. Os kinds novos são exatamente `[InteractionKind.speech]`.

Chamadas ignoradas:
- `spine fora do intervalo: nenhum ReaderInteraction`, com `DocumentPosition(99, 0, 0)`;
- `depois de dispose: não lança, nenhum evento`.

Leitor de frases:
- `SentenceReader.next() repetido não emite evento`. Pegue 5 frases com `_sentences` e confira que `h.events.length` não mudou.

Aceitação (`:493`):
- conte as `ReaderInteraction(speech)`. `_kinds(h).where((k) => k == InteractionKind.speech).length == starts.length`.

`end` antes de `start` (D4):
- `end num capítulo anterior: marks.spoken fica como veio e nada é desenhado`. Abra com `start` no capítulo 1 (`goToSpine(1)` e assente) e `end = DocumentPosition(0, 0, 0)`. Então `marks.spoken == (start: start, end: end)`, e o `_RectCanvas` da página visível não tem retângulo com `spokenColor`. Ainda sai um `ReaderInteraction(speech)`. Hoje falha: `end` vira `DocumentPosition(1, 1 << 30, 0)` e o capítulo fica destacado.
- `start > end no mesmo capítulo: nada desenhado`. Regressão de algo que já funciona.
- O teste existente `fim em outro capítulo: cortado no fim do capítulo do início` continua igual. É a regressão do corte para a frente.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/features/reader/presentation/spoken_test.dart`
Expected: FAIL nos testes de contagem (0 `ReaderInteraction` em vez de 1) e no de `end` num capítulo anterior. Passam desde já, como regressão: spine fora do intervalo, `dispose`, `SentenceReader.next()` e `start > end` no mesmo capítulo.

- [ ] **Step 3: Implement**

- Em `showSpoken`, depois da validação do spine: `reportInteraction(InteractionKind.speech);`. Depois disso vêm o `clipped` e o `follow`.
- `clipped`: `end.spineIndex > spine ? DocumentPosition(spine, kUnknownChapterEnd, 0) : end`.
- Dartdoc de `showSpoken`:
  - cada chamada válida emite `ReaderInteraction` com `InteractionKind.speech`, mesmo sem virar a página; ao virar, ele vem antes do `PageChanged`;
  - um [end] num capítulo **depois** do de [start] é cortado no fim do capítulo; [end] antes de [start] não desenha nada.
- `text-to-speech.md` (en e pt-BR):
  - no tópico do `showSpoken`, cada chamada emite `ReaderInteraction(speech)`, também no modo palavra a palavra;
  - nova seção `## Speech and idle time` / `## Fala e ociosidade`. Ela diz que a fala conta como atividade (link para `reading.md#page-events`). Um app com TTS próprio que não chama `showSpoken` relata com o trecho `own-speech` (`controller.reportInteraction(InteractionKind.speech);`, numa função `void onSpeechProgress(GalleyController controller)`). Um toque em nota durante a fala continua funcionando.
- Rode `dart run tool/docs/sync_snippets.dart`.
- `CHANGELOG.md` 0.2.0: `* \`showSpoken\` emits \`ReaderInteraction(speech)\` on every call, so speech counts as reading activity.` e `* \`showSpoken\` with an \`end\` before \`start\` (also in an earlier chapter) draws nothing.`
- `docs/PENDENCIAS.md`:
  - na seção "SP7 — Busca e TTS (7b)", tire o item "`showSpoken` com `end` num capítulo anterior ao de `start`" (resolvido);
  - nova seção `## Issues do readlivra (0.2.0)` com a subseção `### #15`, registrando D6: a origem "usuário" em `next`/`goTo` foi descartada, a receita `reportInteraction(key)` + `next()` cobre o caso, e #16/#19 não precisam dela;
  - registre também D1: o leitor falho não emite.
- Spec SP7, em §8.7 "Destaque e acompanhamento": uma frase dizendo que, desde a 0.2.0, cada `showSpoken` emite `ReaderInteraction(speech)` e que isso não cria estado de "seguir".

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/features/reader/presentation/spoken_test.dart test/features/reader/presentation/sentence_reader_test.dart test/features/reader/presentation/sp7_hooks_test.dart test/api/public_usage_test.dart test/docs/`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/reader/presentation/galley_controller.dart doc/en/text-to-speech.md doc/pt-BR/text-to-speech.md doc/snippets/text_to_speech.dart CHANGELOG.md docs/PENDENCIAS.md docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md test/features/reader/presentation/spoken_test.dart
git commit -m "feat(reader): showSpoken emite ReaderInteraction(speech); end antes de start não desenha"
```

---

### Task 5: Fechamento (suíte, gates e PR)

**Files:** nenhum novo. Só correções que a suíte apontar.

- [ ] **Step 1: Formato**

Run: `dart format --output=none --set-exit-if-changed .`
Expected: sai 0. Se não sair, rode `dart format .` e faça commit de `style: dart format`.

- [ ] **Step 2: Análise**

Run: `flutter analyze --fatal-infos`
Expected: "No issues found!".

- [ ] **Step 3: Suíte**

Run: `flutter test --exclude-tags heavy,golden`
Expected: todos passam. Rode também `(cd tool/api_surface && dart test)`; vale a mesma ressalva do 3.47.5 da Task 3.

- [ ] **Step 4: Gates de benchmark**

O código mexe no leitor (`reader/presentation`), que é leitura. O spec manda passar pelos gates do bench-pr:

Run: `dart run tool/bench.dart instructions --base origin/main --head HEAD --out instr.json --report instr.md`
Expected: nenhuma regressão acima de 0,5%. O caminho quente não muda: é um evento por `showSpoken` num stream broadcast. O `ab` (`dart run tool/bench.dart ab --base origin/main --head HEAD --out ab.json`) roda no CI do PR; localmente é opcional. Rode os comandos da pasta indicada em `benchmark/README.md`.

- [ ] **Step 5: PR (só com OK do usuário)**

Branch `feat/sinais-atividade`. Peça o OK antes do push. Depois, `gh pr create` com texto curto:
- **Problema:** a fala e as teclas não geravam sinal de atividade.
- **Mudança:** `InteractionKind.speech`/`key`; `GalleyController.reportInteraction`; `showSpoken` emite `speech`; a fala não descarta o link pendente; `end` antes de `start`.
- **Breaking:** valores novos no enum (0.2.0).
- **Testes:** os arquivos novos e os alterados.
- `Fixes #15`.

Termine com as linhas de atribuição que a conversa indicar.
