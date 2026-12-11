# Receita "tempo de leitura ativa" (issue #19) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Documentar, em EN e pt-BR, como o app mede o tempo de leitura ativa com `controller.events`, sem API nova no pacote, com o snippet compilado e exercitado nos testes.

**Architecture:** Só documentação. Uma classe de app (`ActiveReadingTime`) mora em `doc/snippets/reading_time.dart` (região `#reading-time`), é copiada para os guias por `tool/docs/sync_snippets.dart` e é executada por um teste em `test/docs/` com `testWidgets` (o relógio falso do `flutter_test` avança os `Timer`s; a medição usa um relógio monotônico injetável, porque `Stopwatch` não é falsificável). O pacote não ganha tipo público, observador de ciclo de vida nem dependência.

**Tech Stack:** Dart/Flutter, `flutter_test` (sem `fake_async` declarado), `tool/docs/sync_snippets.dart`, `tool/docs_check`.

**Spec:** `docs/superpowers/specs/2026-12-10-galley-issues-readlivra-design.md` (seção "#19"; "Resposta posterior" prevalece). Pré-requisitos já mergeados: #15 (`InteractionKind.speech`/`key`, `controller.reportInteraction`) e #16 (`ReaderState.resumePosition`, `PositionSettled`). Se qualquer um dos dois não estiver na `main`, parar: a receita depende dos nomes finais deles.

## Global Constraints

- Um PR para esta issue; versão **0.2.0** (CHANGELOG na seção da 0.2.0, linha em "Documentation").
- Sem API pública nova, sem dependência nova (nada em `pubspec.yaml`; não declarar `fake_async`). `tool/api_surface` não muda.
- EN (`doc/en`) e pt-BR (`doc/pt-BR`) no mesmo commit; paridade conferida por `test/docs/docs_parity_test.dart`.
- O bloco ```dart dos guias é cópia exata da região do snippet (`test/docs/snippets_test.dart`); nunca editar o bloco à mão, usar `dart run tool/docs/sync_snippets.dart`.
- O que conta como leitura, o tempo de ociosidade e a carência são decisões do app (spec SP6, mantido). A receita traz valores só como exemplo.
- Relógio de duração: `Stopwatch` (monotônico). Hora de parede não entra na conta.
- Nenhum observador de ciclo de vida registrado pela receita: o app repassa o estado do próprio observador.
- Dartdoc público em inglês e sem referências internas (`tool/api_surface/test/public_docs_reading_test.dart`).
- Sem gates de benchmark (nenhum código de `lib/` muda).

## Review Focus

- `PageChanged` com origem `restore` ou `program` (abertura do livro, restauração de posição) não inicia nem estende o tempo; teste na Task 1.
- Fala (TTS) com a tela parada: `ReaderInteraction(speech)` mantém o tempo correndo por mais de `idleAfter`; teste na Task 1.
- Livro trocado ou controller descartado (`events` fecha, `onDone`): o tempo para e o timer de ociosidade é cancelado, sem timer pendente; teste na Task 1.
- `paused` seguido de `resumed` sem nenhuma interação: não retoma sozinho (só nova atividade retoma); teste na Task 1.
- Vários `paused` seguidos (o SO repete) não gravam a posição duas vezes nem somam o mesmo trecho duas vezes; teste na Task 1.

---

### Task 1: Snippet `ActiveReadingTime` e testes de comportamento

**Files:**
- Create: `doc/snippets/reading_time.dart`
- Create: `test/docs/reading_time_snippet_test.dart`

**Interfaces:**
- Consumes: `GalleyController.events` (`Stream<ReaderEvent>`), `ReaderInteraction(kind)`, `PageChanged(origin)`, `PageChangeOrigin`, `ReaderState.status`/`ReaderReady`, `ReaderState.resumePosition` (#16), `DocumentPosition`.
- Produces (todos em `doc/snippets/reading_time.dart`, na região `#docregion reading-time`):
  - `final class ActiveReadingTime`
    - `ActiveReadingTime(GalleyController controller, {Duration idleAfter = const Duration(minutes: 2), void Function(DocumentPosition position)? onPause, Duration Function()? monotonic})`
    - `Duration get total` (acumulado fechado + trecho em andamento)
    - `bool get isRunning`
    - `void onLifecycleChanged(AppLifecycleState state)` (o app chama do seu `WidgetsBindingObserver`)
    - `void dispose()`
  - `monotonic` padrão: `(Stopwatch()..start()).elapsed` por closure, ou seja, `Stopwatch.elapsed`; existe só para o teste injetar tempo.

A região contém só a classe (sem `main`, sem funções auxiliares fora dela), para o bloco dos guias ficar curto. Regras de contagem, que a classe implementa e os testes pinam:

- conta atividade: qualquer `ReaderInteraction` (todo `kind`, inclusive `speech` e `key`) e `PageChanged` com origem `gesture`, `accessibility` ou `speech`;
- não conta: `PageChanged` com origem `restore` ou `program`;
- atividade com o relógio parado abre um trecho e arma `Timer(idleAfter, _stop)`; atividade com o relógio rodando só rearma o timer;
- ao disparar a ociosidade o trecho fecha e inclui a janela `idleAfter` (o tempo em que o leitor lia a página sem tocar na tela); o app que prefere não contá-la subtrai `idleAfter`;
- `AppLifecycleState.paused`: fecha o trecho, cancela o timer e, se `controller.value.status is ReaderReady` e houve trecho aberto, chama `onPause(controller.value.resumePosition)`; `paused` repetido sem trecho aberto não chama `onPause` nem soma de novo; `resumed` não faz nada;
- `events` fechando (`onDone`): fecha o trecho como em `paused`, sem `onPause`;
- `dispose` cancela a assinatura e o timer.

- [ ] **Step 1: Escrever os testes que falham** em `test/docs/reading_time_snippet_test.dart`. Importar a classe por caminho relativo (`../../doc/snippets/reading_time.dart`, com `// ignore_for_file: avoid_relative_lib_imports`, como `test/docs/snippets_test.dart`). Usar `testWidgets` e `tester.pump(Duration)` para avançar os `Timer`s. Fonte de eventos: um `GalleyController` real sem livro aberto não emite eventos; usar um `GalleyController` e injetar o `Stream` não é possível, então o teste cria o controller e empurra eventos por um **controller falso mínimo**: `class _FakeController implements GalleyController` com `events` (`StreamController<ReaderEvent>.broadcast`) e `value` (`ReaderState` com `status: ReaderReady(...)` e `resumePosition` fixos, montados como em `test/features/reader/`). Relógio injetado: `var now = Duration.zero; ... monotonic: () => now;` e cada teste avança `now` junto com `tester.pump`. Testes (nomes e asserções):
  - `'ReaderInteraction de qualquer kind inicia o trecho'`: para cada `InteractionKind.values`, `isRunning` vira `true`.
  - `'PageChanged gesture, accessibility e speech contam; restore e program não'`: `restore` e `program` deixam `isRunning == false` e `total == Duration.zero`.
  - `'ociosidade fecha o trecho e inclui a janela idleAfter'`: atividade em `t=0`, `idleAfter: 90s`, avança 90s: `isRunning == false`, `total == 90s`.
  - `'atividade rearma a ociosidade'`: atividade em `0`, outra em `60s`, avança até `149s`: ainda `isRunning`; em `150s`: parou, `total == 150s`.
  - `'fala por 10 minutos com a tela parada mantém ativo'`: `ReaderInteraction(speech)` a cada 30s por 10 min, `idleAfter: 90s`: `isRunning` o tempo todo e `total == 10min` no fim.
  - `'paused fecha o trecho e grava resumePosition uma vez'`: `onPause` chamado com `controller.value.resumePosition`; um segundo `paused` não chama de novo e `total` não muda.
  - `'resumed sozinho não retoma; nova atividade retoma'`: depois de `paused` e `resumed`, `isRunning == false`; uma interação reabre e `total` continua do acumulado.
  - `'paused sem status ReaderReady não chama onPause'` (status `ReaderOpening`).
  - `'fechar o stream de events fecha o trecho sem onPause e sem timer pendente'`: depois de `close()`, `tester.pump(1h)` não muda `total`; o teste termina sem "Timer still pending".
  - `'dispose cancela assinatura e timer'`: eventos depois do `dispose` não mudam `total`.
  - `'total inclui o trecho em andamento'`: atividade em `0`, `now = 20s` sem pump: `total == 20s`.

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/docs/reading_time_snippet_test.dart`
Expected: FAIL (`doc/snippets/reading_time.dart` não existe).

- [ ] **Step 3: Implementar `ActiveReadingTime` em `doc/snippets/reading_time.dart`**, dentro de `// #docregion reading-time` ... `// #enddocregion reading-time`, com os imports (`dart:async`, `package:flutter/widgets.dart` para `AppLifecycleState`, `package:galley/galley.dart`) fora da região. Estado: `Duration _closed`, `Duration? _runningSince`, `Timer? _idle`, `StreamSubscription<ReaderEvent> _subscription`. Comentários na classe em inglês, curtos, dizendo que os números são exemplo e que o app decide.

- [ ] **Step 4: Rodar e ver passar**

Run: `flutter test test/docs/reading_time_snippet_test.dart && flutter analyze --fatal-infos doc/snippets test/docs`
Expected: PASS; análise sem avisos.

- [ ] **Step 5: Commit**

```bash
git add doc/snippets/reading_time.dart test/docs/reading_time_snippet_test.dart
git commit -m "docs(reading): snippet ActiveReadingTime com testes de comportamento (#19)"
```

---

### Task 2: Guias EN e pt-BR, dartdoc e sincronização do snippet

**Files:**
- Modify: `doc/en/reading.md`, `doc/pt-BR/reading.md` (nova seção depois de "Page events" / "Eventos de página")
- Modify: `doc/en/reading-position.md`, `doc/pt-BR/reading-position.md` (uma frase e link para a receita, na parte de gravar ao ir para segundo plano reescrita pela #16)
- Modify: `lib/src/features/reader/presentation/reader_events.dart` (dartdoc de `ReaderInteraction`)
- Test: `test/docs/snippets_test.dart`, `test/docs/docs_parity_test.dart` (existentes, sem edição), `tool/api_surface/test/public_docs_reading_test.dart`

**Interfaces:**
- Consumes: `ActiveReadingTime` e a região `reading-time` (Task 1).
- Produces: seção "Active reading time" / "Tempo de leitura ativa" nos dois guias.

- [ ] **Step 1: Escrever a seção EN** em `doc/en/reading.md`, com `<!-- snippet: reading_time.dart#reading-time -->` seguido de um bloco ```dart vazio, e o texto: (a) tudo que conta como leitura sai em `controller.events` (`ReaderInteraction` de qualquer `kind`, inclusive `speech` e `key`; `PageChanged` com `gesture`, `accessibility` ou `speech`), e `restore`/`program` não contam; teclas e botões do app entram com `controller.reportInteraction`; (b) a duração é medida com `Stopwatch`, nunca com a hora de parede; (c) ociosidade: o app escolhe `idleAfter`, o padrão é só exemplo, e a janela de ociosidade entra na conta; (d) ciclo de vida: o app repassa o estado do seu `WidgetsBindingObserver` para `onLifecycleChanged`; em `paused` a receita grava `value.resumePosition` (link para [Reading position](reading-position.md)); (e) o pacote não tem relógio de leitura de propósito: a política é do app. Mesma seção em pt-BR, com o mesmo snippet e links para `reading-position.md` do pt-BR.

- [ ] **Step 2: Sincronizar o bloco**

Run: `dart run tool/docs/sync_snippets.dart`
Expected: `sync_snippets: 2 arquivo(s) atualizado(s)`, sem problemas listados.

- [ ] **Step 3: Link em `reading-position.md`** (EN e pt-BR): uma frase em "Save" dizendo que, para somar tempo de leitura junto com a posição, ver "Active reading time" em `reading.md`. Dartdoc de `ReaderInteraction`: acrescentar a frase "See the active reading time recipe in the Reading guide." e citar que `speech` e `key` também chegam aqui (conforme o enum final da #15). Inglês, sem `[símbolo interno]`.

- [ ] **Step 4: Rodar as guardas**

Run: `flutter test test/docs && (cd tool/api_surface && dart test test/public_docs_reading_test.dart test/public_docs_coverage_test.dart) && (cd tool/docs_check && dart run docs_check)`
Expected: PASS (paridade EN/pt-BR, blocos iguais às regiões, dartdoc em inglês).

- [ ] **Step 5: Commit**

```bash
git add doc lib/src/features/reader/presentation/reader_events.dart
git commit -m "docs(reading): receita de tempo de leitura ativa em EN e pt-BR (#19)"
```

---

### Task 3: PENDENCIAS e CHANGELOG

**Files:**
- Modify: `docs/PENDENCIAS.md`
- Modify: `CHANGELOG.md` (seção 0.2.0; criá-la se a #15/#16 ainda não a criaram, no formato da 0.1.0)

**Interfaces:**
- Consumes: texto final da seção (Task 2).
- Produces: decisão registrada.

- [ ] **Step 1: Em `docs/PENDENCIAS.md`**, na parte "Produto e readlivra" (perto da recomendação de persistência da posição, hoje em torno das linhas 762-764), registrar: "**Relógio de leitura ativa fica no app (#19, 2026-12-10):** o pacote não tem `ReadingClock`; a receita está em `doc/en/reading.md` ('Active reading time'). Motivo: política de sessão é do app (SP6) e a API congelaria na 1.0. Reabrir só se o readlivra pedir; a versão mínima recebe o `Stream<ReaderEvent>`, sem observador de ciclo de vida e sem tick." Atualizar a recomendação de persistência vizinha para citar `value.resumePosition` e a receita. Conferir o item "Ordem da migração do readlivra" e acrescentar uma linha de que a sessão de leitura segue a receita, em vez de `ReadingSessionService` acoplado.

- [ ] **Step 2: Em `CHANGELOG.md`**, sob "Documentation" da 0.2.0: "Recipe for active reading time with `controller.events` (guide `reading.md`, EN and pt-BR)."

- [ ] **Step 3: Verificar**

Run: `grep -n "Relógio de leitura ativa" docs/PENDENCIAS.md && grep -n "active reading time" CHANGELOG.md`
Expected: uma linha em cada.

- [ ] **Step 4: Commit**

```bash
git add docs/PENDENCIAS.md CHANGELOG.md
git commit -m "docs: registra que o relógio de leitura fica no app (#19)"
```

---

### Task 4: Fechamento

**Files:** nenhum arquivo novo.

- [ ] **Step 1: Suíte e análise**

Run: `flutter test --exclude-tags heavy,golden && flutter analyze --fatal-infos && flutter analyze --fatal-infos doc/snippets && dart format --set-exit-if-changed lib test doc/snippets`
Expected: tudo verde.

- [ ] **Step 2: Ferramentas de docs** (CI `docs`)

Run: `(cd tool/docs_check && dart analyze --fatal-infos && dart test && dart run docs_check)`
Expected: sem erros.

- [ ] **Step 3: Sem gates de benchmark.** Confirmar com `git diff origin/main --stat` que nenhum arquivo de `lib/` além do dartdoc mudou (comentário apenas); não rodar `instructions` nem `ab`.

- [ ] **Step 4: PR** (um por issue, texto curto: problema, mudança, testes, `Fixes #19`). Mencionar que a #19 vira receita e não API, e a decisão em `docs/PENDENCIAS.md`. **Push e PR só com OK do usuário.**

---

## Self-review

- Cobertura do spec: escutar `events` e contar com `Stopwatch` (Task 1), pausar por ociosidade definida pelo app (`idleAfter`, Task 1), `AppLifecycleState.paused` com `value.resumePosition` (Task 1), EN + pt-BR com snippet compilado nos testes (Tasks 1-2), decisão em PENDENCIAS (Task 3). Sem lacunas.
- Tipos: `ActiveReadingTime`, `idleAfter`, `onPause`, `monotonic`, `onLifecycleChanged`, `total`, `isRunning` iguais nas Tasks 1 e 2.
- Ponto em aberto: `value.resumePosition` e `InteractionKind.speech/key` vêm das #15/#16; conferir os nomes finais na `main` antes de começar (Task 1, Step 3). O controller falso do teste depende de como `ReaderState` é construído hoje; se a construção for restrita, usar um `GalleyController` real com `open` de livro de `test/support/epub_builder.dart` e `tester.runAsync`.
