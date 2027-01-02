# Galley — Altura ao reabrir (0.4, #172, PR 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Na rolagem, o app salva a altura em que a linha estava e reabre o livro com ela no mesmo lugar.

**Architecture:** A sessão já guarda a altura pedida (`LinePlace`) e já a respeita nos saltos. O PR deixa `open` entregá-la ao primeiro pedido da sessão e publica o valor no estado. Nenhuma conta de pouso nova.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2027-01-01-galley-abertura-no-meio-design.md`, seção "Altura ao reabrir". As partes A e B da #172 **não** entram aqui.

Linhas de `origin/main` (ba3fec11), relativas a `lib/src/features/reader/`. `sessão` = `presentation/reader_session.dart`; `controller` = `presentation/galley_controller.dart`; `estado` = `domain/reader_state.dart`. As linhas vão mudar: procurar pelo nome.

| PR | Branch | Pode começar | Arquivos de produção | Modelo |
|---|---|---|---|---|
| único | `feat/040-altura-ao-reabrir` | depois que o `package:xml` sair da `main` | sessão, controller, estado | opus |

**Não começa antes de o `package:xml` sair da `main`.** A `main` está a 176 bytes do teto do `size` (3.686.224 de 3.686.400).

**Não corre junto** de outro PR que mexa na sessão, como os do nome do capítulo.

## Global Constraints

Valem as Global Constraints e o fechamento F1–F7 de `2026-12-23-galley-030-ampliar-e-sp8.md`, sem o F3, porque o layout não muda. Em especial:

- **Commits** em pt-BR com acentos, `tipo(escopo): …`, sem atribuição ao Claude nem menção a IA. Implementador não faz push nem abre PR.
- **Testes:** cada um falha antes do código; teste de "nada acontece" tem controle positivo.
- **Instruções:** no máximo **+0,5%** por caso (F4).
- **Tamanho (F4b):** de `benchmark/`, `dart run tool/bench.dart size --out <pr>/size.json`, na base e no HEAD. Acima do teto, para e pergunta.
- **Corridas pesadas** uma por vez, com `flock` na fila do repositório.
- **O JSON da posição não muda.** `DocumentPosition` não é tocado.
- **Sem `alignment`, nada muda:** os testes atuais passam sem edição, menos o falso controller da Task 2, que precisa do parâmetro.

## Review Focus

1. **Livro que mudou desde o salvamento:** a posição cai no começo do capítulo, e a altura antiga não pode ir junto → Tasks 1 e 2.
2. **Ler o estado durante a abertura, ou fechar o app antes de o texto aparecer:** o valor salvo de novo é o mesmo que entrou → Task 1.
3. **Rolar e voltar à mesma linha:** o estado muda só no alinhamento, e o app tem de ser avisado → Task 1.
4. **Abrir em páginas e trocar para a rolagem:** a altura vale na troca → Task 2.
5. **Troca de letra antes do primeiro texto:** pousa na letra nova, na altura pedida → Task 2.

**Vizinhos:** `test/features/reader/domain/reader_state_test.dart`, `test/features/reader/domain/scroll_landing_test.dart`, `test/features/reader/presentation/{galley_controller,scroll_target,position_settled,position_queries,scroll_repagination_place,book_end}_test.dart`, `test/docs`

---

### Task 1: A sessão recebe a altura, e o estado a publica

**Files:**
- Modify: estado (construtor, `copyWith`, `==`, `hashCode`, `toString`); sessão: `start` (~592), `_resolve` (~3287), publicação do estado (~3739)
- Test: `test/features/reader/domain/reader_state_test.dart`; novo `test/features/reader/presentation/open_alignment_test.dart`

**Interfaces:**
- Consumes: `normalizeAlignment` e `LinePlace.aligned` (`domain/scroll_landing.dart`); `ReaderSession.alignment`, que já existe.
- Produces:

```dart
// ReaderState
/// Where the line of [resumePosition] is asked to be on screen in
/// `ReadingMode.scroll`: 0 is the top, 1 the bottom. It is the `alignment` of
/// the `open`, `goTo` or `showSearchHit` that led there, and goes back to 0
/// when the reader moves. Save it with [resumePosition] and pass both to
/// `GalleyController.open`.
final double resumeAlignment; // padrão 0

// ReaderSession
void start(
  DocumentPosition anchor, {
  required PageChangeOrigin origin,
  int delta = 0,
  double alignment = 0,
});
```

- [ ] **Step 1: Testes que falham, do estado.** Em `reader_state_test.dart`: dois estados que só diferem em `resumeAlignment` são diferentes e têm `hashCode` diferente; `copyWith(resumeAlignment: 0.5)` troca só ele; `copyWith()` o mantém; `copyWith(clearResumePosition: true)` o zera; `ReaderState.initial.resumeAlignment == 0`; `toString` o mostra só quando não é 0.
- [ ] **Step 2: Testes que falham, da sessão.** Em `open_alignment_test.dart`, com `GalleyReader` de 400 × 624 e `readerBook` de 3 capítulos com 100 linhas, como em `scroll_target_test.dart`. Nesta task o teste cria a sessão por `debugGalleyController` e chama `start` com `alignment`:

| `start(anchor, alignment: …)` | `resumeAlignment` |
|---|---|
| 1/3, antes do primeiro texto | 1/3 |
| 1/3, depois do pouso | 1/3 |
| −1; 2; `double.nan`; `double.infinity` | 0; 1; 0; 1 (`normalizeAlignment`) |
| 1/3, com o nó 999999 no capítulo | 0, e a linha do começo do capítulo no topo |
| 1/3, e depois arrastar 40 px | 0 |
| 1/3, e depois arrastar 40 px e voltar 40 px | 0, com um aviso do controller além dos do arraste |
| Livro sem conteúdo visível | 0 |

- [ ] **Step 3:** `flutter test test/features/reader/domain/reader_state_test.dart test/features/reader/presentation/open_alignment_test.dart` → FAIL (não compila).
- [ ] **Step 4: Implementar o estado.** Em `copyWith`:

```dart
resumeAlignment: clearResumePosition
    ? 0
    : (resumeAlignment ?? this.resumeAlignment),
```

- [ ] **Step 5: Implementar a sessão.** Em `start`, guardar a altura já, para o estado publicado durante a abertura ser o que o app passou:

```dart
final place = LinePlace.aligned(normalizeAlignment(alignment));
_anchor = _withHref(anchor);
_linePlace = place;
_request = _Request(_anchor, delta, origin, place: place);
```

  Em `_resolve`, no ramo do nó além do capítulo, logo depois de `request.base = pos;`:

```dart
// A altura era a de outra linha.
request.place = LinePlace.top;
```

  Esse ramo também atende `goTo`: um alvo que não existe passa a pousar no topo. Na publicação, junto de `resumePosition: _started ? _anchor : null`: `resumeAlignment: _started ? alignment : 0`.

- [ ] **Step 6:** o comando do Step 3 e os Vizinhos → PASS, sem mudar teste. Se `scroll_target_test` tiver um caso de `goTo` com nó inexistente e alinhamento, parar e perguntar.
- [ ] **Step 7: Commit** `feat(reader): a sessão abre na altura pedida e o estado a publica (#172)`.

### Task 2: `open(alignment:)`

**Files:**
- Modify: controller: `open` (~468), `_start` (~501), doc de `goTo` (~1587); `test/docs/reading_time_snippet_test.dart:15` (o falso controller)
- Test: `open_alignment_test.dart`

**Interfaces:**
- Consumes: `ReaderSession.start(…, alignment:)` e `ReaderState.resumeAlignment` (Task 1).
- Produces: `Future<void> open(EpubBook book, {DocumentPosition? at, double alignment = 0});`

- [ ] **Step 1: Testes que falham.** `h` é a altura da linha do alvo na área descoberta, medida como em `scroll_target_test.dart`:

| Caso | Esperado |
|---|---|
| `open(at: alvo, alignment: 0 \| 1/3 \| 1/2 \| 1)` | O mesmo `h` que `goTo(alvo, alignment: …)` dá, a menos de 1 px |
| `goTo(alvo, alignment: 1/3)`, ler os dois valores, fechar e reabrir com eles | `h` igual, a menos de 1 px |
| Controle: reabrir só com `at` | No topo, como hoje |
| Fechar antes do primeiro texto, com os valores lidos ali | São os que entraram |
| `open(alignment: 1/3)` sem `at` | O começo do livro no topo; `resumeAlignment` 0 |
| `at` com `href` que o livro não tem; nó além do capítulo | No começo do capítulo, no topo; `resumeAlignment` 0 |
| Páginas: com e sem `alignment` | A mesma página; `resumeAlignment` 1/3 |
| Páginas com 1/3, e depois `layout` de rolagem | A 1/3 |
| Letra 1,3 logo depois do `open`, antes do texto | A 1/3, na letra nova |
| Tela de 624 → 900 → 624 px depois de abrir | A 1/3 nas três |
| Área do leitor ainda sem tamanho no `open` | A 1/3 quando o tamanho chega |
| Último parágrafo do livro, com 0 | A rolagem no fim; `resumeAlignment` 0 |
| No instante do `PositionSettled` de um `goTo` com 1/3 | `controller.value.resumeAlignment` já é 1/3 |
| `jsonEncode(resumePosition)` com e sem alinhamento | Byte a byte igual |

- [ ] **Step 2:** `flutter test test/features/reader/presentation/open_alignment_test.dart` → FAIL (não compila).
- [ ] **Step 3: Implementar.** Em `open`:

```dart
var place = 0.0;
if (at != null) {
  final saved = resolveSavedPosition(at, hrefs, sink: _sink);
  anchor = saved.position;
  // Outro lugar do livro: a altura era a da linha que não existe mais.
  if (saved.exact) place = normalizeAlignment(alignment);
} else {
  anchor = DocumentPosition(0, 0, 0, href: hrefs.firstOrNull);
}
```

  O `ReaderState` da abertura continua sem `resumePosition` e sem altura. `_start` recebe `double alignment` e passa a `b.session.start(anchor, origin: origin, alignment: alignment)`.

- [ ] **Step 4: Docs da API.** Em `open`, um parágrafo: `[alignment]` é o `ReaderState.resumeAlignment` salvo, com as regras de [goTo]; ignorado sem `[at]` ou se a posição não existe mais. Em `goTo`, trocar "but the height is not saved: opening the book at `resumePosition` puts the line at the top" por: "`ReaderState.resumeAlignment` is that height; pass it to [open] with `resumePosition` to get the line back in the same place."
- [ ] **Step 5:** o comando do Step 2 e os Vizinhos → PASS; `cd tool/api_surface && dart test` → PASS.
- [ ] **Step 6: Commit** `feat(reader): open com alignment (#172)`.

### Task 3: Exemplo e guias

**Files:**
- Modify: `example/lib/features/reader/presentation/reader_providers.dart` (`SavedPositionNotifier` e quem o chama); `doc/snippets/reading_position.dart`; `doc/{en,pt-BR}/reading-position.md`; `CHANGELOG.md`; `docs/PENDENCIAS.md`
- Test: os do exemplo e `test/docs`

- [ ] **Step 1: Teste que falha, no exemplo:** saltar para um resultado da busca, sair do livro e voltar. A linha fica na mesma altura. Hoje volta ao topo.
- [ ] **Step 2: Exemplo.** O mapa salvo guarda os dois valores, sem mexer no JSON da posição: `{"position": {…}, "alignment": 0.33}`. `load` devolve os dois. Está só em memória: não há formato antigo a ler.
- [ ] **Step 3: Guias.** `#docregion save` e `#docregion flush` salvam também `controller.value.resumeAlignment`, e a abertura o passa. No texto, a frase "The height on the screen is not part of the position: opening the book at `resumePosition` puts the line at the top" vira: a altura não faz parte da posição; salve `resumeAlignment` ao lado; sem ele, a linha abre no topo. Igual em pt-BR. Sincronizar com `tool/docs/sync_snippets.dart`.
- [ ] **Step 4:** `flutter test test/docs` e, em `example/`, `flutter test` → PASS.
- [ ] **Step 5: Commit** `docs: altura ao reabrir no exemplo e nos guias`. Depois, F1, F2 e F4–F7. O PR leva `Refs #172`, não `Fixes`.

**CHANGELOG**, em `## Unreleased`:

- `### Added`: `` `GalleyController.open` takes an `alignment`, and `ReaderState.resumeAlignment` is the value to save for it, so that a book reopened in scroll mode shows the line where it was, for example a third of the way down after a search result. Without it the line opens at the top, as before. The JSON of `DocumentPosition` does not change. Scroll mode only; paged modes ignore it (#172). ``
- `### Changed`: `` Only for a class that implements or extends `GalleyController`, such as a fake in a test: `open` needs the new `alignment` parameter. ``
- `### Fixed`: `` In scroll mode, `goTo` with an `alignment` to a position that the book no longer has now puts the start of the chapter at the top, instead of at that height. ``

**PENDENCIAS:** sai a nota de que reabrir depois de um salto com alinhamento põe o alvo no topo, se estiver lá.

**Pronto:** F1–F6 feitos, revisão sem achado aberto, tamanho abaixo do teto.

## Não verificado

- Nada foi prototipado: o plano vem da leitura do código.
- **A altura só volta depois de um salto.** Quem rolou e parou com a linha cortada reabre com ela no topo, como hoje. Foi o que o usuário aprovou: 0 depois de rolar.
- Com a letra ou a tela mudadas entre fechar e abrir, a fração é a mesma, e a altura em px, outra.
