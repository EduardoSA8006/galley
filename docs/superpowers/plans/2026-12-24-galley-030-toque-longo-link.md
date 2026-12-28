# Galley — Toque longo em link (0.3.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Avisar o app, com `LinkLongPressed`, quando o leitor segura um link no livro, numa nota ou numa tabela ampliada, se o app pedir.

**Architecture:** Um reconhecedor de toque longo entra na disputa só quando o dedo desce num link válido, dentro do detector que já serve ao toque duplo. A sessão reaproveita a pergunta "é nota?" do toque simples, com evento próprio e uma conferência na chegada. Nota e tabela emitem pela base comum (`FragmentView`), com a caixa calculada na vista.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-24-galley-030-toque-longo-link-design.md` (o executor lê inteira; o plano não a repete). Achados M7 a M14: `.superpowers/release-0.3.0/specs-24-review.md`, na raiz do repo.

**Branch:** `feat/030-toque-longo-link`, um PR. `git fetch origin && git worktree add .worktrees/feat-030-toque-longo-link -b feat/030-toque-longo-link origin/main`. Linhas de código: `int/030` em 947dd445. `P/` = `lib/src/features/reader/presentation/`; `T/` = `test/features/reader/presentation/`.

## Global Constraints

- **Desligado por padrão, custo zero:** sem `LongPressTarget.link`, nenhum reconhecedor criado, nenhuma ação de semântica, nenhum pedido ao worker.
- **Instruções:** no máximo **+0,5%** por caso, meta de **+0,3%**.
- **O toque simples não muda:** `…Tapped` sai como hoje, inclusive depois de `goTo` ou `next()`.
- **O pacote não** navega, abre, vibra nem mostra menu. Botão direito e prévia de link comum ficam fora.
- **Arquitetura:** feature-first em camadas; `reading` não importa `reader`. `test/architecture/layering_test.dart` confere.
- **API pública:** dartdoc em inglês; `export` com `show` em `lib/galley.dart`; nome novo em `_required` de `tool/api_surface/test/public_surface_test.dart`; uso em `test/api/public_usage_test.dart`. Membro interno leva `@internal`.
- **Testes:** falham antes; teste de "nada acontece" tem controle positivo; textos inventados. Testes atuais passam **sem edição**, fora os de API pública e documentação.
- **Repo:** commits em pt-BR com acentos, `tipo(escopo): …`, sem Co-Authored-By nem menção a IA, sem `--no-verify`, `git stash`, `pkill` nem force-push. Implementador não faz push nem abre PR.
- **Máquina:** `flutter test -j 2` enquanto a carga estiver alta.

## Review Focus

1. **O dedo solta antes de o worker responder** (o caso comum): o evento sai mesmo assim → Task 2.
2. **`goTo` pedido antes do toque longo, que pousa durante a espera:** nenhum evento sobre a página nova → Task 1.
3. **`longPressTargets` trocado com o livro aberto ou com o dedo na tela:** nenhum evento do alvo desligado, mesma posição de leitura → Task 2.
4. **O worker falha ao procurar a nota:** sai `InternalLink` com o destino, como no toque simples, sem exceção → Task 1.
5. **"Selecionar texto" num link que fecha o capítulo:** `controller.select(link.start, link.end)` seleciona o texto do link → Task 1.

## Arquivos

| Arquivo | Papel |
|---|---|
| Novo `P/activation/reader_link.dart` | `ReaderLink` e os três subtipos |
| Novo `P/activation/link_long_press_recognizer.dart` | O reconhecedor |
| `P/activation/activation_target.dart` | `LongPressTarget`; `LinkHit` (interno) |
| `P/activation/activation_taps.dart` | Detector e semântica dos dois gestos |
| `P/reader_events.dart` | `LinkLongPressed` |
| `P/reader_session.dart` | Achar, perguntar, conferir, emitir |
| `P/galley_reader.dart`, `P/galley_paged_view.dart`, `P/scroll/galley_scroll_view.dart` | Parâmetro e ligação |
| `P/page/galley_page.dart` | Ação no nó do link |
| `P/fragment/fragment_view.dart`, `P/note/galley_note_view.dart`, `P/table/galley_table_view.dart` | Nota e tabela |

---

### Task 1: Tipos, resposta do worker e cancelamento

**Files:**
- Create: `P/activation/reader_link.dart`, `T/link_long_press_test.dart`
- Modify: `P/activation/activation_target.dart`, `P/reader_events.dart`, `P/reader_session.dart:155` (`_NoteAsk`), `:570` (`turn`), `:634` (`request`), `:1372-1407`, `:1890-2045`, `:2361` (`beginReconfigure`), `_commit`; `lib/galley.dart:70-90`
- Test: `T/reader_events_test.dart`, `test/api/public_usage_test.dart`, `tool/api_surface/test/public_surface_test.dart`

**Interfaces:**
- Produces, público: `LongPressTarget`, `LinkLongPressed`, `ReaderLink`, `ExternalLink`, `InternalLink`, `NoteLink`, com os campos da spec. Construtores `const` e nomeados; `fromNote` e `fromTable` valem `false` por padrão. `==`, `hashCode` e `toString` no molde de `ImageActivated`.
- Produces, `@internal`:

```dart
final class LinkHit {                       // activation_target.dart
  const LinkHit({required this.owner, required this.spine, required this.entry});
  final Object owner;                       // a sessão
  final int spine;
  final LinkEntry entry;
  bool isSameAs(LinkHit? other);            // owner, spine e entry.element
}

// ReaderSession
bool takesLink(LinkEntry entry);            // o `_takesTap` de hoje
LinkHit? linkHitAt(ui.Offset viewportPoint);  // null com seleção ativa ou link que não toma o gesto
void longPressHit(LinkHit hit, {required InteractionKind via});
bool longPressLink(int spine, LinkEntry entry, {
  required String text,
  required ui.Rect? Function() anchorRect,  // lida ao emitir; null: não emite
  required InteractionKind via,
  bool fromNote = false, bool fromTable = false,
});
```

**Decisões:**
- `longPressLink` chama `reportInteraction(via)` **antes** de pedir: depois, o relato cancelaria a própria resposta (`:649-657`).
- `_NoteAsk` ganha o texto e a função da caixa, nulos no toque simples. O pedido passa pelos mesmos `_linkToken`, `_askNote` e cache de notas; `_emitNote` e `_emitInternalLink` escolhem o evento. Em `_emitInternalLink`, a caixa é lida **depois** do `await` de `nodeOfId`.
- A conferência do leitor fica na função que `longPressHit` passa: um contador, `_viewChanges`, guardado no gesto, mais `unionRect` do link. Contador diferente ou caixa vazia → `null`. Ele sobe em `turn`, `request`, `beginReconfigure` **e** `_commit`; só este último pega o salto pedido antes do gesto.
- `text` vem de `_linkLabel`; `start` e `end`, de `_linkRange`.

- [ ] **Step 1: Testes que falham.** Tipos em `reader_events_test.dart`: igualdade, diferença em cada campo e `toString`. Em `link_long_press_test.dart`, direto na sessão, com livros no molde de `links_test.dart` e a espera por `ProbeChapterSource.holdNote`:

```dart
testWidgets('goTo pedido antes do toque longo e pousado na espera: nada', (t) async {
  // Controle no mesmo arquivo: sem o goTo, sai 1 evento.
  final hold = r.probe.holdNote = Completer<void>();
  unawaited(r.c.goTo(longe));                      // capítulo ainda sem layout
  r.session.longPressHit(r.hitOf('r1'), via: InteractionKind.tap);
  await r.untilOnScreen(longe);
  hold.complete();
  await r.settle();
  expect(r.events<LinkLongPressed>(), isEmpty);
});
```

| Caso | Asserção |
|---|---|
| Externo | `[ReaderInteraction(tap), LinkLongPressed]` sem `pump`; `ExternalLink.uri`; 0 `noteCalls` |
| Interno comum | `InternalLink.target` igual ao de `InternalLinkTapped` do mesmo link |
| Nota | `NoteLink.note == NoteTapped.note` do mesmo link; `GalleyNoteView` a mostra |
| Texto, trecho, caixa | `text`; `start` e `end` com `href`; `anchorRect` = união de `c.rectsFor(start, end)`. Repetir com link em duas linhas e em `dir="rtl"` |
| Link só com imagem | `text` = o `alt`; sem `alt`, `''` |
| `goTo`, `next()`, troca de fonte, `showSpoken` em outra página, um de cada vez, na espera | 0 `LinkLongPressed`; o mesmo com `tapLink` → 1 `…Tapped`, como hoje |
| `showSpoken` à vista, na espera | 1 evento |
| `noteError` | `InternalLink` com o destino; sem exceção |
| Toque simples em outro link, na espera | só o `…Tapped` |
| `dispose` na espera | nada; sem exceção |
| Link fora do spine | `linkHitAt` → `null`; `longPressLink` → `false`, sem `ReaderInteraction` |
| Seleção ativa | `linkHitAt` → `null` |
| Link no fim do capítulo | `controller.select(link.start, link.end)` → `selection.value!.text == link.text` |

- [ ] **Step 2:** `flutter test T/link_long_press_test.dart T/reader_events_test.dart` (com `T/` expandido) → FAIL, nomes não definidos.
- [ ] **Step 3: Implementar.** Exportar os seis nomes e pô-los em `_required`; em `public_usage_test.dart`, um `switch` exaustivo sobre `ReaderLink`.
- [ ] **Step 4:** o comando → PASS; `T/links_test.dart` e `T/galley_note_view_test.dart` → PASS sem edição; `flutter test test/api` e `cd tool/api_surface && dart test` → PASS.
- [ ] **Step 5: Commit** `feat(reader): evento LinkLongPressed e resposta do worker`.

### Task 2: Gesto no leitor

**Files:**
- Create: `P/activation/link_long_press_recognizer.dart`
- Modify: `P/activation/activation_taps.dart:19-73`, `P/galley_reader.dart:78-135`, `:320-365`, `P/galley_paged_view.dart:98`, `:181`; `P/scroll/galley_scroll_view.dart:1196`, `:1268`
- Test: `T/link_long_press_test.dart`

**Interfaces:**
- Consumes: `linkHitAt`, `longPressHit`, `LinkHit.isSameAs`.
- Produces: `GalleyReader.longPressTargets` (`Set<LongPressTarget>`, `const {}`), repassado às duas vistas, e

```dart
@internal
final class LinkLongPressRecognizer<T extends Object> extends LongPressGestureRecognizer {
  LinkLongPressRecognizer({required this.hitAt, super.debugOwner});
  T? Function(ui.Offset localPosition) hitAt;   // null recusa o ponteiro; 1 vez por down
  void Function(T hit, ui.Offset localPosition)? onHold;
}
```

  `T` é `LinkHit` no leitor e o achado da vista em nota e tabela (Task 3). `ActivationTaps` ganha `longPressTargets` e `bool Function()? stopped`.

**Decisões:**
- **Lugar:** no `RawGestureDetector` que `ActivationTaps.detector` já põe sempre na árvore. Ele fica por dentro do da seleção (`galley_reader.dart:283`): os dois têm 500 ms, e vence o mais fundo.
- **Na descida,** `hitAt` devolve `null` se `moving()` ou `stopped()`. Na rolagem, `stopped` é `_stoppedFling`; na paginada, não há. **Não usar `blockedAt`:** na paginada ele é a borda de virar, e segurar um link na borda é do link.
- **No disparo,** confere `moving()`, o alvo ainda ligado e `linkHitAt(p)` igual ao da descida. Senão, nada sai, e o gesto continua tomado.

- [ ] **Step 1: Testes que falham,** em páginas e rolagem, com `startGesture` e `pump(kLongPressTimeout + 50 ms)`. Um teste por linha da tabela "Comportamento" da spec que é do leitor:

| Caso | Asserção |
|---|---|
| Dedo e mouse sobre o link | 1 evento com o dedo ainda na tela; `selection.value == null`; arrastar e soltar depois: 0 `…Tapped`, 0 `PageChanged` |
| Soltar antes da resposta (`holdNote`) | 1 evento quando ela chega |
| Fora do link | palavra selecionada, 0 eventos |
| Seleção ativa | a seleção muda para a palavra do link |
| Link dentro de imagem-alvo e de tabela-alvo, com `doubleTapTargets` | 1 `LinkLongPressed`, 0 ativações |
| `enableSelection: false` | no link, 1 evento; fora, segurar e soltar → 1 `onTap` |
| Link na faixa de `edgeTaps` | 1 evento, 0 `PageChanged` |
| Descida durante a virada; toque que para o arremesso | 0 eventos |
| `controller.next()` com o dedo na tela, antes dos 500 ms | 0 eventos |
| Link fora do spine | seleciona a palavra |
| Botão direito | 0 eventos |

- [ ] **Step 2: Guardas.** Com `{}`: nenhum `RawGestureDetector` registra `LinkLongPressRecognizer`, e segurar o link seleciona. Trocar `{}` ↔ `{link}` no meio do capítulo: mesma posição, mesmo `ScrollPosition` (identidade), 0 `PageChanged`. Desligar com o dedo na tela: 0 eventos, sem exceção.
- [ ] **Step 3:** `flutter test T/link_long_press_test.dart` → FAIL. **Step 4:** implementar → PASS.
- [ ] **Step 5:** `T/{double_tap,fling_tap,selection_gestures,content_taps,links}_test.dart` → PASS sem edição.
- [ ] **Step 6: Commit** `feat(reader): toque longo em link, opcional no GalleyReader`.

### Task 3: Nota e tabela

**Files:**
- Modify: `P/fragment/fragment_view.dart:80-125`, `:608-643`, `:716-775`; `P/note/galley_note_view.dart:50-85`, `:135`; `P/table/galley_table_view.dart:62-90`, `:139`, `:260`
- Test: `T/galley_note_view_test.dart`, `T/galley_table_view_test.dart` (só acréscimos)

**Interfaces:**
- Consumes: `longPressLink`, `takesLink`, `LinkLongPressRecognizer`.
- Produces: `longPressTargets` em `GalleyNoteView`, `GalleyTableView` e `FragmentView`; em `FragmentSource`:

```dart
void onLinkLongPress(NoteLayoutKit kit, int spine, LinkEntry entry, {
  required String text, required ui.Rect? Function() anchorRect, required InteractionKind via,
});
```

**Decisões:**
- A caixa é a união das caixas do link em todas as faixas do fragmento, nas coordenadas da vista (descontado `layout.top`).
- A função da caixa devolve `null` se a vista saiu da árvore, se `source.identity` ou o `kit` mudou, ou se não há conteúdo na tela. Mudar a largura ou a letra não cancela: ela lê o layout do momento.
- `text` vem do `_linkLabel` **da vista** (`:720`), não do da sessão: o texto de leitura do capítulo deixa de fora as notas escondidas.
- Fora de um link, o reconhecedor não entra: na tabela, o gesto continua do app. Um arremesso da rolagem do app já não entrega o toque à vista.

- [ ] **Step 1: Testes que falham,** nas duas vistas, com dedo e mouse:

```dart
final e = r.events<LinkLongPressed>().single;
expect(e.fromNote, isTrue);
expect((e.link as InternalLink).target, DocumentPosition(0, r.byId(0, 's2'), 0));
expect(e.link.text, 'seção dois');
// Coordenadas da vista, não do leitor.
expect(e.anchorRect.shift(r.box.localToGlobal(Offset.zero)).contains(link), isTrue);
```

  Mais: nota dentro da nota → `NoteLink`, com `fromNote`; link externo; tabela → `fromTable`, também dentro de um `InteractiveViewer` com escala 2; link quebrado em duas linhas; soltar depois não emite `…Tapped`; fechar a vista, trocar `note` ou `table` e trocar de livro na espera → 0 eventos, sem exceção; na tabela, segurar fora do link chega a um `onLongPress` do app em volta; link fora do spine → 0 eventos.
- [ ] **Step 2: Guarda.** Com `{}`: nenhum `LinkLongPressRecognizer`; segurar e soltar um link emite `…Tapped`, como hoje.
- [ ] **Step 3:** `flutter test T/galley_note_view_test.dart T/galley_table_view_test.dart` → FAIL. **Step 4:** implementar → PASS.
- [ ] **Step 5: Commit** `feat(reader): toque longo em link na nota e na tabela`.

### Task 4: Leitor de tela

**Files:**
- Modify: `P/page/galley_page.dart:706-770`, `:1238`; `P/scroll/galley_scroll_view.dart:703`; `P/activation/activation_taps.dart:77-88` e `_ActivationSemantics`; `P/reader_session.dart:2104-2143`; `P/fragment/fragment_view.dart:697-712`
- Test: `T/semantics_test.dart`, `T/galley_note_view_test.dart`, `T/galley_table_view_test.dart` (só acréscimos)

**Interfaces:**
- Consumes: `longPressHit`, `takesLink`, `FragmentSource.onLinkLongPress`.
- Produces: `PageLinkNode` ganha `int element`; `PageActivationSemantics.linkLongPressOf(PageKey key, int element) → VoidCallback?`; `ReaderSession.linkLongPressActionOf(PageKey key, int element) → VoidCallback?`, `null` se o link não toma o gesto; `pageLinkNodes(…, {VoidCallback? Function(int element)? longPressOf})`.

**Decisão:** a ação vem de `PageActivationSemantics`, que é de cada vista, e não de `linkSemantics`, que é da sessão e não sabe do parâmetro. `ActivationTaps.semantics` deixa de ser `null` também com só o alvo de link, e o alvo entra no `==`: ligar ou desligar refaz os nós.

- [ ] **Step 1: Testes que falham,** em páginas, rolagem, nota e tabela: com o alvo, o nó tem `SemanticsAction.longPress`, e executá-la dá `[ReaderInteraction(accessibility), LinkLongPressed]`. Link fora do spine: só `tap`. Com `{}`: sem `longPress`. Ligar com o livro aberto: a ação aparece sem virar a página. O `tap` continua a emitir `…Tapped`.
- [ ] **Step 2:** `flutter test T/semantics_test.dart T/galley_note_view_test.dart T/galley_table_view_test.dart` → FAIL. **Step 3:** implementar → PASS; `T/activation_semantics_test.dart` → PASS sem edição.
- [ ] **Step 4: Commit** `feat(reader): ação de toque longo nos links para o leitor de tela`.

### Task 5: Exemplo, guias e fechamento

**Files:**
- Create: `example/lib/features/reader/presentation/link_sheet.dart`
- Modify: `example/lib/features/reader/presentation/{reader_page,note_sheet,table_viewer_page}.dart`, `example/test/reader_page_test.dart`, `doc/snippets/selection_highlights_notes.dart`, `doc/{en,pt-BR}/{selection-highlights-notes,stability}.md`, `CHANGELOG.md`, `docs/PENDENCIAS.md:2693`, `:2720`, `:2731`; dartdoc de `GalleyReader`, `GalleyNoteView` e `GalleyTableView`

- [ ] **Step 1: Teste do exemplo** → FAIL. Segurar a nota abre a folha da nota; segurar o link externo abre a folha com o endereço, e "Copiar endereço" o põe na área de transferência; segurar um link interno mostra "Ir para", que navega e fecha a folha.
- [ ] **Step 2: Implementar.** `showLinkSheet(BuildContext context, {required ReaderLink link, required ValueChanged<DocumentPosition> onGoTo})`. `NoteLink` usa o `_showNote` que já existe. O alvo é ligado no leitor, na nota e na tabela. `Feedback.forLongPress(context)` ao receber o evento. → PASS.
- [ ] **Step 3: Guias,** pt e en no mesmo commit. Subseção "Long press on a link" / "Toque longo num link" em "Taps on highlights, notes and links", com o trecho `#docregion link-long-press`. Dizer: como ligar nos três widgets; que nada navega; `anchorRect` é do widget que recebeu o gesto, e `note.anchorRect`, do leitor; "selecionar texto" com `controller.select(link.start, link.end)`; para selecionar um link com o dedo, começar por uma palavra vizinha e puxar a alça.
- [ ] **Step 4: Estabilidade,** pt e en: `LongPressTarget` nos enums que podem crescer; `ReaderLink` nos tipos `sealed` **(escolha do plano)**.
- [ ] **Step 5: Dartdoc.** `GalleyTableView`: "Only taps on links are handled here" passa a citar o toque longo, se pedido; `GalleyReader`: "Pressing and holding selects the word" ganha a exceção; `GalleyNoteView`: "Links".
- [ ] **Step 6:** `dart run tool/docs/sync_snippets.dart && flutter test test/docs` → PASS. Commit `docs: toque longo em link no exemplo e nos guias`.
- [ ] **Step 7: CHANGELOG** (`### Added`) e PENDENCIAS. Commit `docs: CHANGELOG e pendências do toque longo em link`.

> `Added longPressTargets to GalleyReader, GalleyNoteView and GalleyTableView: with LongPressTarget.link, a long press on a link emits LinkLongPressed, with the kind of link (ExternalLink, InternalLink or NoteLink), its text, its range and its rectangle, instead of selecting the word. Off by default. A switch that lists every ReaderEvent subtype needs the new case.`

  PENDENCIAS: marcar `LinkLongPressed` como feito; ficam a prévia de link comum, o botão direito, a conferência em aparelho (TalkBack e VoiceOver) e a linha do `switch` no guia de migração 0.2 → 0.3, que ainda não existe.
- [ ] **Step 8: Fechamento.** `git fetch origin && git rebase origin/main`; `flutter analyze` → `No issues found!`; `dart format --set-exit-if-changed lib test example` → 0; `flutter test --exclude-tags heavy,golden,timing` → PASS; `cd example && flutter test` → PASS; `cd tool/api_surface && dart test` → PASS.
- [ ] **Step 9: (controlador)** de `benchmark/`: `dart run tool/bench.dart instructions --base $(git merge-base origin/main HEAD) --head HEAD --counter perf --out <pr>/instr.json --report <pr>/instr.md` → nenhum caso acima de +0,5%; acima de +0,3%, explicar no PR. Depois: revisão, PR curto, CI verde, merge.

**Pronto:** os testes atuais de seleção e de toque sem edição, a tabela "Comportamento" coberta nas Tasks 1 a 4 e as instruções no limite. **Falta aparelho:** TalkBack, VoiceOver e o toque longo em Android e iOS, antes do release.
