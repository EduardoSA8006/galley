# Galley SP7a — Base de texto, seleção, marcações e notas — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Entregar a 7a do SP7. Ela inclui:
- mapeamento posição ↔ texto exato (U+00AD do livro, `ß` → `SS`, `<br>`, bidi);
- texto em ordem de leitura por capítulo;
- seleção por capítulo, com alças e travessia de páginas;
- marcações desenhadas pelo Galley;
- links e notas de rodapé: detecção, extração, popup `GalleyNoteView` e notas semânticas fora do fluxo;
- o toque que para um fling ou pega uma virada sem chegar ao `onTap`.

**Architecture:** Feature nova `lib/src/features/reading/`:
- `domain/` (Dart puro): `ReadingText`, tabela de links, classificador e extrator de notas, índice de marcações, texto da página para a semântica.
- `presentation/`: só o que não depende do leitor — valores públicos com `Rect`, modelo da seleção, pintor de marcas.

A dependência é de mão única: `reader/` usa `reading/`, e `reading/` nunca importa `reader/`. Por isso o que precisa do `GalleyController` mora em `reader/presentation/`: eventos, `GalleyNoteView`, alças e roteador de toque.

O worker faz duas coisas por capítulo:
- Antes do casamento, uma passagem **síncrona** de links (só o próprio documento). Ela calcula as notas de rodapé semânticas referidas, que a cascata força para `display: none`, e a tabela de links. A tabela vai junto com o `ReadingText` em cada capítulo.
- **Classificar** um link como nota fica para o toque, de forma assíncrona e preguiçosa. O pedido `noteFragment` carrega o documento do alvo (mesmo arquivo ou outro), aplica a semântica e depois a heurística completa, e devolve o fragmento ou `null`.

A página passa a guardar o `SourceMap` de cada parágrafo, e o fundo da página sai do `Picture`.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47 (`dart:ui`, `widgets`, `rendering`, `gestures`, `semantics`). Runtime só com `xml`, `meta` e `flutter`. `flutter_test` para widget, semântica e goldens com a tag `golden`. `analyzer` só em `tool/api_surface/`. Benchmark Dart puro em `benchmark/` e app em `benchmark/flutter_layout/`. Exemplo com `flutter_riverpod` 3 e `go_router`.

**Spec:** `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md`. Este plano cobre **só a entrega 7a** (§9).
- Decisões [U] são inegociáveis; [A] valem.
- As adaptações forçadas pela regra de camadas estão marcadas como **Decisão do plano**.
- As decisões da revisão estão marcadas como **Decisão do coordenador**. A revisão está em `.superpowers/sp7a-plan-review.md`.
- Pai: `2026-11-24-galley-arquitetura-design.md`. Modelo de formato: `docs/superpowers/plans/2026-12-01-galley-sp6-render.md`.

## Global Constraints

- **Dart puro no núcleo.** `dart:ui`/`package:flutter` só em `layout/data/flutter_*`, `reader/data/**`, `reader/presentation/**`, `reading/presentation/**` (novo, Task 5) e `lib/galley.dart`. Sem Riverpod no pacote.
- **Camadas.** Feature-first + core + MVVM. `domain/` de qualquer feature não importa Flutter, `data/` nem `presentation/`. **Nada em `lib/src/features/reading/` importa `lib/src/features/reader/`** (regra nova, Task 5). O fecho de `lib/src/engine.dart` continua sem Flutter nem `features/reader/`, e o `engine.dart` não ganha exports novos.
- **API pública.** Só por `lib/galley.dart`, sempre com `show`. Cada task que expõe um símbolo — tipo novo ou membro público novo de `GalleyController`/`GalleyReader` — atualiza na mesma task o `_required` de `tool/api_surface/test/public_surface_test.dart`, quando é tipo, e o `test/api/public_usage_test.dart`, que exercita o membro. Nenhum tipo interno em assinatura pública.
- **Por capítulo [U].** Seleção, marcações, `textBetween` e o índice de marcações são por capítulo (item do spine); um intervalo nunca atravessa capítulos.
- **Notas fora do fluxo [U].** Saem só os elementos com `epub:type~="footnote"` ou `role="doc-footnote"` que são alvo de um link do **mesmo** documento. Ficam no fluxo: `endnote`/`rearnote`, notas só heurísticas e notas referidas de outro arquivo.
- **Ocultar ≠ classificar (Decisão do coordenador, C1/I4).**
  - Ocultar é síncrono, no `linkPass`, e só olha o mesmo arquivo.
  - Classificar é no toque, assíncrono, pelo `noteFragment` no worker: semântica primeiro, depois a heurística completa, com o documento do alvo, o `nav` e o `vertical-align` da chamada.
  - Um toque nunca bloqueia a UI: ele é consumido na hora e o evento sai quando a resposta chega. Latência visível alta vai para o relatório.
- **Detecção [U].**
  - Semântica: `noteref`/`doc-noteref` na chamada; no alvo ou num ancestral até o bloco, `footnote`/`endnote`/`rearnote`/`note`/`doc-footnote`/`doc-endnote`.
  - Heurística: soma de sinais.
  - O resto dos links internos vira `InternalLinkTapped`, e o app decide se salta.
- **Extração [U].** O conteúdo é o bloco que contém o alvo. Saem:
  - o marcador inicial (`1`, `1.`, `[1]`, `1)` ou link de volta numerado);
  - os links de volta (`epub:type="backlink"`, `role="doc-backlink"`, alvo = a chamada, ou texto `↩` `↑` `⤴` `^`);
  - os espaços de borda;
  - o número do `li` de `ol`.

  Uma nota de vários blocos leva todos.
- **Fragmento da nota [U].** Pintado com o estilo do capítulo dela pelo mesmo `RenderGalleyPage`, numa largura dada pelo app.
- **Fica com o app [U].** Menus, painéis, balão da nota, persistência e CFI. O Galley não calcula `fileHash`.
- **Marcações e toque [A].** Cores ARGB `int`. Marcações trocadas só pela lista inteira. Ordem do toque: seleção ativa (limpa) → alças → link/nota → marcação → zonas das bordas → `onTap`.
- **Pintura.** Nada regrava `Picture` nem repagina para desenhar seleção ou marcação. Nada de um widget por linha ou por trecho.
- **`ReadingText` [A].** Sem `text-transform` e sem U+00AD do livro; U+FFFC por imagem; `\n` em fronteira de bloco e em `<br>`. Posição dentro de elemento é sempre `(elemento, 0)`, inclusive `br`; um `(br, 1)` salto ou salvo é normalizado para `(br, 0)`.
- **Diagnósticos novos (Task 5).** Todos com `location` por `nodeLocation`. `reading.textCacheLimited` é da 7b.

  | Código | Severidade | Quando |
  |---|---|---|
  | `reading.linkTargetMissing` | warning | uma vez por alvo; no `linkPass` para o mesmo arquivo, no `noteFragment` para outro arquivo |
  | `reading.noteUnresolved` | warning | chamada semântica sem alvo ou com extração vazia |
  | `reading.noteHeuristic` | info | uma vez por livro |
  | `reading.positionOutOfText` | warning | uma vez por marcação ou por `select` |
- **Desempenho.**
  - Gates `instructions` (> 0,5%) e `ab` (≥ 5%) contra a `main`.
  - 4 ms por fatia do agendador; nada pesado no raiz.
  - Custo novo medido onde nasce: Tasks 2, 6 e 9, e o A/B dos `render/*` na Task 19.
  - O rótulo `perf-regression-accepted` só com aprovação do usuário: nenhuma task o aplica, e a regressão vai para o relatório.
- **Tamanho.** O job `size` já está vermelho (+2,44 MiB). A Task 19 mede o delta da 7a e o registra.
- **Acessibilidade.** A do SP6 não piora: rótulo por página, nós de imagem, ações de virar.
- **Arquivos de documentação.** `docs/PENDENCIAS.md`, `README.md` e `benchmark/README.md` só na Task 21; as outras tasks põem o texto da pendência no relatório.
- **Corpus privado (I7).** Só números agregados entram no repositório: nunca títulos, nomes de arquivo, ids anônimos ligados a livros ou trechos.
- **Goldens.** Tag `golden`, gerados e conferidos só no Linux 3.47.5, com `loadRealFonts()`.
- **Convenções.** Comentários e docs em pt-BR. Commits `tipo(escopo): descrição` em português. `dart format`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy,golden` verdes em todo commit. Medições de `instructions` rodam dentro de `benchmark/`: `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench <id> …`.

## Review Focus

1. **Posições do app que não casam mais.** Casos: marcação salva de outra edição, nó além do capítulo, `start > end`, intervalo vazio, `start` e `end` em capítulos diferentes, posição dentro de nota oculta, capítulo ainda não carregado. Esperado: sem exceção. O corte por spine é imediato. O ajuste ao próximo ponto visível acontece quando o capítulo chega, com um `reading.positionOutOfText` por marcação. `textBetween` com capítulos diferentes lança `ArgumentError` na chamada. (Tasks 10, 12 e 13.)
2. **Marcas e seleção durante repaginação, troca de tema ou rotação.** A seleção (posições) sobrevive. Os retângulos vêm da página nova, nunca de geometria velha em cache, e as alças ficam escondidas durante a transição. (Tasks 10, 13 e 14.)
3. **Notas hostis.** Casos: alvo inexistente (mesmo arquivo e outro arquivo), nota que aponta para si mesma, `aside` semântico com o capítulo inteiro dentro, nota só com o marcador e o "↩", duas chamadas para o mesmo alvo, nota de EPUB 2 em arquivo separado. Esperado: nada some do livro sem popup legível; extração vazia mantém a nota no fluxo; as duas chamadas abrem a mesma nota; um alvo ruim cai em `InternalLinkTapped`. (Tasks 5, 9 e 15.)
4. **Long-press sem texto.** Casos: margem, página em branco, imagem, entre as páginas do lado a lado, durante a virada. Esperado: nada lança; imagem seleciona o elemento; vazio não seleciona, e o gesto não vira `onTap`. (Task 14.)
5. **`dispose` com trabalho pendente.** Casos: `textBetween`, fragmento de nota, toque em link à espera do worker, `GalleyNoteView` montado depois do `dispose` do controller. Esperado: os `Future` terminam com `BookClosedException`; o evento pendente não sai; o widget mostra o `placeholder`; nenhum erro de framework. (Tasks 12, 15 e 16.)

---

## Estrutura de arquivos

```
lib/src/features/reading/
  domain/page_semantics.dart       # movido de reader/domain (Task 2); textConserved (Task 17)
  domain/chapter_links.dart        # ChapterLinks, LinkEntry, LinkKind, linkPass (Task 5)
  domain/notes.dart                # NoteDetection, classifyNote, extractNote, limiares (Tasks 5 e 8)
  domain/reading_text.dart         # ReadingText, TextRole, buildReadingText (Task 6)
  domain/chapter_reading.dart      # ChapterReading (Task 6)
  domain/highlight.dart            # Highlight, HighlightStyle (Task 11), HighlightIndex (Task 12)
  presentation/reader_selection.dart  # ReaderSelection (Task 11)
  presentation/reader_note.dart       # ReaderNote (Task 11)
  presentation/marks_painter.dart     # MarksPainter (Task 12)
  presentation/selection_model.dart   # SelectionModel (Task 13)
lib/src/features/reader/
  presentation/reader_events.dart     # ReaderEvent e subclasses (Task 11)
  presentation/reading_cache.dart     # ChapterReading por spine no raiz, clampToChapter (Task 10)
  presentation/selection/selection_gestures.dart, selection_handles.dart  # (Task 14)
  presentation/content_taps.dart      # roteador do toque (Task 14; etapa de link/nota na 15)
  presentation/note/galley_note_view.dart  # GalleyNoteView (Task 16)
test/support/notes_fixture.dart        # EPUBs de notas feitos à mão (Task 5)
benchmark/lib/src/suites/reading_suites.dart  # reading/* (Tasks 6 e 19)
benchmark/tool/calibrate_notes.dart    # calibração no corpus privado (Task 8)
```

**Convenções de teste.** As mesmas do SP6:
- `ControllerHarness`: `FakeTextMeasurer` + `FakeClock` + `FakeFrameDriver` + `InProcessChapterSource`.
- `readerBook(...)` com página 448×624 e margens 24.
- Tinta e goldens com `FlutterTextMeasurer` + `loadRealFonts()`.

"Step 2: FAIL" significa: falha de compilação (símbolo inexistente) ou asserção, com a mensagem indicada no passo.

---

### Task 1: Toque que para um fling e toque na virada

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (`_listener`, `viewportBuilder`, ~1205–1260); `lib/src/features/reader/presentation/galley_paged_view.dart` (`_onTapUp`, `_onDragStart`, `_finish`, `_settled`, `_release`)
- Test: `test/features/reader/presentation/fling_tap_test.dart`

**Interfaces:**
- **Rolagem.** Um `Listener(onPointerDown:)` **dentro** do `viewportBuilder`, em volta do `Viewport`. Ele é descendente do `RawGestureDetector` do `Scrollable`, então vê o down antes do `position.hold()`.
  - No down, guarda `bool _stoppedFling = position.activity is BallisticScrollActivity || (position.activity?.isScrolling ?? false)`.
  - O `onTapUp` com `_stoppedFling` só reporta `InteractionKind.scroll`, sem `onTap`.
  - O próximo down reseta o flag.
- **Paginada: detecção.** O toque durante a virada é detectado por `Listener.onPointerDown` (imediato, sem `kPressTimeout`) com `_turn != null`. Esse ponteiro é marcado e o `onTapUp` dele é ignorado: não vai às bordas nem ao `onTap`.
- **Paginada: `void _settleNearest()`.** Para a animação e anima até a página mais próxima em `kSettleDuration = Duration(milliseconds: 150)`. `p = _anim.value` é o progresso em direção à `incoming`; `dir = turn.forward ? 1 : -1` (já no sentido lógico; o RTL já está em `forward`).

  | `turn.completing` | `p ≥ 0,5` | assenta em | chamada na sessão |
  |---|---|---|---|
  | `true` (sessão na `incoming`) | sim | `incoming` | nenhuma |
  | `true` | não | `outgoing` | `session.turn(-dir, PageChangeOrigin.gesture)` |
  | `false` (sessão na `outgoing`) | sim | `incoming` | `session.turn(dir, PageChangeOrigin.gesture)` |
  | `false` | não | `outgoing` | nenhuma |

  `PageChanged(gesture)` só sai nas duas linhas com chamada, ou seja, quando a página atual muda.
- **Arraste que começa no meio da virada** (`_onDragStart` com `_turn != null`): parte da posição atual. `_dragOut = turn.outgoing` e `_drag = p × largura` com o sinal de `dir`. Se `turn.completing`, chama antes `session.turn(-dir, gesture)` para a sessão voltar à `outgoing`. Esse `PageChanged` é legítimo, porque a página atual mudou; o `_release` seguinte decide como hoje.

- [ ] **Step 1: Testes que falham** (`ControllerHarness`, `readerBook(chapters: 2)`)
  - **Rolagem:**
    - `tester.fling(find.byType(GalleyScrollView), Offset(0, -800), 3000)`, `pump(16 ms)`, `tapAt(Offset(224, 312))` → `onTap` 0 vezes; eventos com `ReaderInteraction(kind: InteractionKind.scroll)`; depois `position.activity` é `IdleScrollActivity`.
    - Toque com a rolagem parada → `onTap` 1 vez.
  - **Paginada, partindo da página 1:**
    - `next()`, `pump(60 ms)` (de 280 ms), toque → `onTap` 0. Depois de `pumpAndSettle`: `state.page == 1` e exatamente um `PageChanged(origin: gesture, page: 1)`.
    - `next()`, `pump(200 ms)`, toque → `state.page == 2`, nenhum `PageChanged(gesture)`.
  - **`completing: false`:** arrastar 300 px, soltar com velocidade 0 (volta animando), `pump(30 ms)`, toque → `state.page == 1`, nenhum `PageChanged(gesture)`. Arrastar 300 px e soltar a 50 px/s, `pump(10 ms)`, toque com progresso ≥ 0,5 → `state.page == 2` e um `PageChanged(gesture)`.
  - Toque na borda direita no meio da virada → só assenta, não vira outra.
  - Arraste que começa com `next()` a 60 ms → o deslocamento inicial da página é o da animação (±2 px), não 0 nem a página cheia.
  - FAIL esperado: `onTap` chamado 1 vez; `kSettleDuration` inexistente.
- [ ] **Step 2:** FAIL (`flutter test test/features/reader/presentation/fling_tap_test.dart`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS, mais `flutter test test/features/reader/presentation`.
- [ ] **Step 5: Commit** `fix(reader): toque que para o fling ou pega a virada não chega ao onTap`

---

### Task 2: Geometria e semântica exatas pelo `SourceMap`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/layout/domain/`: `paint_items.dart` (`PageContent`, `ParagraphSource`), `block_layout.dart` (`_LayoutSpan`, `_Out`, `_pagePositions`/`_emitPage`), `inline_paragraph.dart` (`SourceMap.sourceEndAt`, `offsetOf`), `page_geometry.dart`, `book_paginator.dart` (`_blankPage`), `document_position.dart` (`normalizeElementOffset`)
  - `lib/src/features/reader/presentation/reader_session.dart` (`request`)
  - imports de `page_semantics.dart` em `lib/src/features/reader/presentation/page/galley_page.dart`, `scroll/galley_scroll_view.dart` e `test/features/reader/presentation/semantics_test.dart`
- Move: `lib/src/features/reader/domain/page_semantics.dart` → `lib/src/features/reading/domain/page_semantics.dart` (`git mv`), e o teste para `test/features/reading/domain/page_semantics_test.dart`
- Test: `test/features/layout/domain/page_geometry_test.dart`, `test/features/reading/domain/page_semantics_test.dart`, `test/features/layout/memory_counter_test.dart`, `test/features/reader/presentation/sp7_hooks_test.dart`

**Interfaces:**
- **`ParagraphSource`** em `paint_items.dart`: `final class ParagraphSource { const ParagraphSource(this.map, this.delta); final SourceMap map; final int delta; }`. O deslocamento `t` no texto do `MeasuredParagraph` corresponde a `t - delta` no `SourceMap` (é o `textOffset` que hoje vai a `_lineSpans`).
- **`PageContent.sources`**: `final List<ParagraphSource?> sources`, paralela a `paragraphs` (`null` = parágrafo sem mapa, ex.: marcador). Construtor com `sources = const []` (vazio = todos `null`). `_LayoutSpan` leva o `ParagraphSource`; `_Out.paragraph` registra o par.
- **`br`**: `SourceMap.sourceEndAt` trata `br` como elemento: fim = primeiro nó depois da subárvore, deslocamento 0. `offsetOf(elemento, k ≠ 0)` vale `offsetOf(elemento, 0)`.
- **`normalizeElementOffset`**: `DocumentPosition normalizeElementOffset(DocumentPosition p, DocumentTree tree)` em `document_position.dart`. Elemento com deslocamento ≠ 0 vira `(elemento, 0)`; texto além do fim é limitado. `ReaderSession.request` normaliza assim que tem o capítulo, e a posição publicada é a normalizada.
- **`page_geometry.dart`**: `positionAtPoint` e `rectsForRange` usam `fromDocument`, `nodeAt`, `nodeOffsetAt`, `offsetOf` e `sourceEndAt` do mapa.
  - Caractere inserido vale o seguinte do documento.
  - Ponto no meio de uma expansão cai no início dela.
  - O fim de um intervalo que toca uma expansão é o `sourceEndAt` dela.
  - Elemento → `(elemento, 0)`.
  - `isInsertedText`, `nodeOffsetForTextOffset` e `textOffsetForNodeOffset` saem, junto com os testes deles.
- **`reading/domain/page_semantics.dart`**: mesmas funções públicas de hoje. `TextPart` ganha `final bool fromDocument`: `false` para marcador de lista, texto gerado (`::before`/`::after`, `alt` de imagem ilegível) e U+00AD/U+FFFC inseridos. O rótulo continua sendo o texto pintado.

- [ ] **Step 1: Testes que falham** (medidor falso; `chapter(...)`/`paginate(...)` de `layout_fixture.dart`)
  - **`hyphens: manual`:** `<p>extra­ordinário</p>`. `positionAtPoint` no centro de `o` → `(nó, 6)`. `rectsForRange((nó, 0), (nó, 6))` cobre `extra` + U+00AD.
  - **`text-transform: uppercase` com `straße`:** ponto no segundo `S` → `(nó, 4)`. `rectsForRange((nó, 4), (nó, 5))` cobre os dois `S`; `((nó, 0), (nó, 4))` não inclui nenhum `S`.
  - **`<p>um<br/>dois</p>`:** nenhum ponto devolve `(br, 1)`. O início de `dois` → `(nóDeDois, 0)`. `sourceEndAt` do `br` = `(nóDeDois, 0)`.
  - **`(br, 1)` salvo:** `controller.goTo((0, br, 1))` → `state.position == (0, br, 0)` e a mesma página que `goTo((0, br, 0))` (em `sp7_hooks_test.dart`).
  - **Ruby:** `<ruby>漢<rt>かん</rt></ruby>字` → ponto no centro de `字` devolve o nó de `字`; `rectsForRange` do `漢` não cobre o `rt`.
  - **Propriedade** (3 parágrafos de `wordsForLines(3)`, `hyphens:auto` pt): para cada caractere visível, `positionAtPoint(centro)` = a posição dele e `rectsForRange(p, p+1)` contém o centro.
  - **Semântica:** `extra­ordinário` manual → rótulo `extraordinário`; `straße` maiúsculo → `STRASSE`; marcador `1.` de `<ol>` → `TextPart(fromDocument: false)`.
  - **`memory_counter_test`:** o teto inclui os `SourceMap` retidos; teto = medido × 1,25, com o medido no comentário.
  - FAIL esperado: `sources` e `normalizeElementOffset` inexistentes.
- [ ] **Step 2:** FAIL (`flutter test test/features/layout/domain/page_geometry_test.dart test/features/reading`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Conferência real dos instantâneos (I8).**
  - Rodar `flutter test test/features/layout/domain/layout_snapshot_test.dart test/features/layout/domain/book_paginator_positions_test.dart`.
  - Se algum instantâneo mudar (esperado só onde uma linha termina em `br`: `hm-typography.txt`, poema), rodar `SNAPSHOT_UPDATE=1` e conferir com `git diff --stat test/fixtures/layout_snapshot` que só esses arquivos mudaram.
  - No relatório, colar o diff resumido e explicar cada mudança: o fim de linha `(br, 1)` → `(próximoNó, 0)`; quebras de página iguais.
  - Uma quebra de página que mude reprova a task e volta ao revisor.
- [ ] **Step 5: Custo (I6b).** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench layout/chapter-large-256kib --bench layout/repaginate-font-size --bench layout/fragment-many-breaks --bench layout/steps-4ms` e anotar os deltas no relatório (gate > 0,5%).
- [ ] **Step 6:** PASS (`flutter test test/features/layout test/features/reading test/features/reader`).
- [ ] **Step 7: Commit** `fix(layout): geometria e semântica pelo SourceMap (U+00AD do livro, ß, br)`

---

### Task 3: Bidi na geometria e palavra sob o ponto

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/layout/domain/`: `text_measurer.dart` (`MeasuredParagraph`), `fake_text_measurer.dart`, `book_paginator.dart` (`_Owned`, `_FlowMeasurer`), `page_geometry.dart`
  - `lib/src/features/layout/data/flutter_text_measurer.dart`
  - implementadores de teste e benchmark: `test/features/layout/domain/line_layout_test.dart`, `reading_modes_test.dart`, `sliced_paginator_test.dart`, `test/features/reader/domain/estimate_job_test.dart`, `test/support/memory_probe.dart`, `benchmark/lib/src/modes/wide_paginate.dart`
- Test: `test/features/layout/domain/page_geometry_bidi_test.dart`, `test/features/layout/data/flutter_geometry_test.dart`, `test/features/layout/domain/fake_text_measurer_test.dart`

**Interfaces:**
- Consumes: `ParagraphSource` (Task 2).
- Produces:
  - **`MeasuredParagraph.wordBoundaryAt(int offset) → ({int start, int end})`.** Real: `ui.Paragraph.getWordBoundary`. Falso: a maior faixa de letras/dígitos (`\p{L}\p{N}`, com `'` entre letras) que contém `offset`, ou `(offset, offset + 1)` fora de palavra. Os delegadores repassam.
  - **`FakeTextMeasurer({…, bool bidi = false})`.** Com `bidi`, cada faixa máxima de U+0590–U+08FF é disposta da direita para a esquerda dentro do espaço dela; `offsetAt` e `boxesFor` seguem a ordem visual.
  - **Agrupamento por deslocamento lógico.** Em `page_geometry.dart`, o trecho da linha é escolhido pelo deslocamento lógico de `offsetAt` (busca no `SourceMap`), nunca pela posição horizontal do trecho.
  - **`({DocumentPosition start, DocumentPosition end})? wordRangeAtPoint(PageContent page, double x, double y)`.** Imagem → `((img, 0), sourceEndAt)`. Sem trecho ou palavra só de espaço → `null`.

- [ ] **Step 1: Testes que falham**
  - **Falso bidi** com `<p>abc שלום def</p>`: o centro da caixa visual mais à esquerda de `שלום` → deslocamento lógico 8; `rectsForRange` de `[4, 6)` fica à direita de `[6, 8)`.
  - **Medidor real** (`flutter_geometry_test.dart`): árabe `<p dir="rtl">` e linha mista `en + he`, com a propriedade de ida e volta da Task 2.
  - **`wordRangeAtPoint`:**
    - `"pão-de-ló, d'água"` no falso → toque em `ó` dá `ló`; `d'água` sai inteiro;
    - CJK `漢字かな` no real → `start < end` e o intervalo contém o ponto;
    - margem → `null`.
  - FAIL esperado: `wordBoundaryAt` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/layout`; `cd benchmark && dart test -x slow test/modes/wide_test.dart`).
- [ ] **Step 5: Commit** `feat(layout): geometria bidi-ciente e palavra sob o ponto`

---

### Task 4: Fundo da página fora do `Picture`

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Modify:
  - `lib/src/features/reader/presentation/painting/page_painter.dart` (`paintPage`)
  - `lib/src/features/reader/presentation/page/galley_page.dart` (`RenderGalleyPage.paint`; `_background` do `PagePictureCache`, ~339, o reserva de falha)
  - `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart` (pintura das faixas, ~570–640)
  - `test/support/paint_fixture.dart` (~99, onde os goldens chamam `paintPage`)
- Test: `test/features/reader/presentation/galley_page_test.dart`, `page_store_test.dart`, `galley_scroll_view_test.dart`

**Interfaces:**
- `paintPage` deixa de pintar o fundo. Entra `void paintPageBackground(ui.Canvas canvas, ui.Size pageSize, ChapterColors colors, PagePaintContext ctx)` no mesmo arquivo.
- `RenderGalleyPage.paint` e a faixa da rolagem pintam: fundo → camadas `aboveText: false` → `Picture` → camadas de cima.
- O `Picture` reserva de falha (`_background`) vira um `Picture` vazio; o fundo vem do render.
- `BoxDecorationItem` continua no `Picture` e cobre um destaque por baixo dele (pendência no relatório).

- [ ] **Step 1: Testes que falham**
  - Camada `aboveText: false` com retângulo vermelho cheio: `toImage` da página → pixel no meio de uma linha, sem tinta de texto, é vermelho.
  - Ordem `[fundo, baixo, picture, cima]` num canvas que grava as chamadas; na rolagem, a mesma ordem por faixa.
  - Os testes de `page_store_test`/`galley_page_test` que conferem o pixel de fundo **no `Picture`** passam a conferir na página composta.
  - Goldens: `paint_fixture.dart` chama `paintPageBackground` antes de `paintPage`, e os 8 PNG ficam **idênticos** (sem `--update-goldens`).
  - FAIL esperado: pixel é o fundo, não vermelho.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader`; `flutter test --tags golden test/features/reader/goldens`).
- [ ] **Step 5: Commit** `fix(reader): fundo da página fora do Picture para camadas por baixo do texto`

---

### Task 5: Feature `reading`, tabela de links, classificação e extração de notas

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/chapter_links.dart`, `lib/src/features/reading/domain/notes.dart`, `test/support/notes_fixture.dart`
- Modify: `test/architecture/layering_test.dart`, `lib/src/core/diagnostics/diagnostic_codes.dart`
- Test: `test/features/reading/domain/chapter_links_test.dart`, `test/features/reading/domain/notes_test.dart`, `test/architecture/layering_test.dart`

**Interfaces:**
- **Camadas** (import novo entre features e ajuste da allowlist):
  - o `allowed` do teste de Flutter ganha `RegExp(r'^lib/src/features/reading/presentation/')`;
  - teste novo: nada em `lib/src/features/reading/` importa `features/reader/`;
  - o fecho do `engine.dart` continua igual.
- **Códigos:** `DiagnosticCodes.readingLinkTargetMissing = 'reading.linkTargetMissing'`, `readingNoteUnresolved = 'reading.noteUnresolved'`, `readingNoteHeuristic = 'reading.noteHeuristic'`, `readingPositionOutOfText = 'reading.positionOutOfText'`.
- **`enum LinkKind { internal, external }`** e **`enum NoteDetection { semantic, heuristic }`** (`NoteDetection` fica público na Task 11).
- **`LinkEntry`:** `final class LinkEntry { final int element; final int subtreeEnd; final LinkKind kind; final String? targetPath; final String? targetId; final Uri? external; final bool semanticRef; }`.
  - `element`/`subtreeEnd` são nós em pré-ordem; o intervalo do link é `[(element, 0), (subtreeEnd, 0))`.
  - `semanticRef`: a chamada tem `noteref`/`doc-noteref`.
- **`ChapterLinks`** (só o que é síncrono; **Decisão do coordenador**): `final class ChapterLinks { final List<LinkEntry> entries; final Int32List hiddenNotes; LinkEntry? linkAt(int node); }`.
  - `entries` ordenadas por `element`.
  - `hiddenNotes`: elementos fora do fluxo, crescentes.
  - `linkAt(node)`: o link cujo intervalo contém `node`.
- **`linkPass`:** `ChapterLinks linkPass(DocumentTree tree, {required String path, DiagnosticSink? sink})`.
  - Roda antes da cascata, sobre a árvore crua.
  - Resolve o `href` relativo ao item (`targetPath` normalizado, `#id` → `path` do próprio item).
  - Valida só `id`s do próprio documento. Inexistente → `reading.linkTargetMissing` (uma vez por alvo); se a chamada é `semanticRef`, sai `reading.noteUnresolved` no lugar.
  - `id`s de outro arquivo não são validados aqui (sem `idExists`).
- **`hiddenNotes`:** para cada alvo de chamada do **mesmo** documento, sobe do elemento do `id` até o bloco procurando o elemento com `footnote`/`doc-footnote`. Esse **ancestral semântico** é o que se esconde (ex.: o `aside` inteiro, mesmo que o `id` esteja num `p` dentro dele).
  - Só entra se `extractNote` dá texto não vazio.
  - Não entra se a chamada está dentro da própria nota.
  - Extração vazia de chamada semântica → `reading.noteUnresolved`.
- **`extractNote`:** `final class NoteExtraction { final int block; final List<int> blocks; final List<({int node, int start, int end})> skip; }` (`end == -1` = elemento inteiro) e `NoteExtraction? extractNote(DocumentTree tree, int target, {String? callId})`. Devolve `null` se não sobra nada.
- **Classificação** (pura; chamada pelo worker no `noteFragment`, Task 9):

  ```dart
  NoteDetection? classifyNote({
    required DocumentTree callTree, required int callElement, required bool callSuperscript,
    required DocumentTree targetTree, required int targetElement,
    required bool targetIsNavTarget, required bool sameDocument,
  })
  ```

  1. **Semântica:** chamada `semanticRef`, ou alvo (ou ancestral até o bloco) com `epub:type` `footnote`/`endnote`/`rearnote`/`note` ou `role` `doc-footnote`/`doc-endnote` → `semantic`.
  2. **Heurística**, só se o resto falha:
     - **texto curto (obrigatório):** ≤ `kNoteMaxRefChars` caracteres depois de tirar `[]()`, casando `^(\d+|[a-zA-Z]|[ivxlcdmIVXLCDM]+|\*+|†|‡)$`;
     - **sinais fortes:** `callSuperscript` (`<sup>` ancestral ou `vertical-align: super` no estilo calculado, passado pelo raiz) e link de volta (um `<a>` dentro do bloco do alvo com `href` para o `id` da chamada);
     - **alvo pequeno (obrigatório):** bloco ≤ `kNoteMaxTargetChars`, não `h1`–`h6`, não o primeiro bloco do `body`, `!targetIsNavTarget`;
     - **sinal fraco:** `class` com `note`/`footnote`/`endnote`.

     Nota = curto **e** alvo pequeno **e** (≥ 1 forte, ou o sinal fraco).
  3. Senão, `null`.

  Limiares iniciais `kNoteMaxRefChars = 4` e `kNoteMaxTargetChars = 1500`; a Task 8 calibra.
- **Fixtures** (`notes_fixture.dart`, cada uma como EPUB via `buildEpub`):
  - (a) `aside` EPUB 3 semântico;
  - (b) notas de fim em arquivo próprio, `<ol><li id>`;
  - (c) EPUB 2 com `<sup><a href="#n1">1</a></sup>` e `<p id="n1"><a href="#r1">1</a> Texto. <a href="#r1">↩</a></p>` no mesmo arquivo;
  - (d) **EPUB 2 com a nota em `notas.xhtml` separado**: `<sup><a href="notas.xhtml#n1" id="r1">1</a></sup>` e `<p id="n1">1. Texto da nota. <a href="cap1.xhtml#r1">↩</a></p>`;
  - (e) nota com `<i>`, `<a href="http://x">` e `<img>`;
  - (f) `aside` com três `p`;
  - (g) falsos positivos: sumário interno `<a href="#cap3">Capítulo 3</a>`, "ver capítulo 3", índice remissivo `<a href="#p12">12</a>` com alvo `h2`, link curto `<a href="cap2.xhtml#c2">2</a>` para o primeiro bloco de `cap2` e alvo do `nav`.

- [ ] **Step 1: Testes que falham**
  - **`linkPass`:**
    - (a) → 2 entradas com `semanticRef`, `hiddenNotes == [nóDoAside1, nóDoAside2]`;
    - `id` num `p` dentro do `aside` → esconde o `aside`;
    - (d) → entrada `internal`, `targetPath == 'OEBPS/notas.xhtml'`, `targetId == 'n1'`, `hiddenNotes` vazio, nenhum diagnóstico;
    - `href="#nada"` 3 vezes → um `reading.linkTargetMissing`;
    - `noteref` para `#nada` → um `reading.noteUnresolved`, nenhum `linkTargetMissing`.
  - **`classifyNote`:**
    - (a) → `semantic`;
    - (b) com `endnote` → `semantic` (fica no fluxo, sem `hiddenNotes`);
    - (c) e (d) com `callSuperscript: true` → `heuristic`;
    - (d) com `callSuperscript: false` e sem link de volta → `null`;
    - (g): sumário interno, índice remissivo (`h2`) e o link para o primeiro bloco/alvo do `nav` → `null`.
  - **`extractNote`:**
    - `1. O rio foi desviado no século XIX. Voltar` → texto restante `O rio foi desviado no século XIX.`;
    - `li` de `ol` → sem número;
    - (f) → `blocks.length == 3`;
    - nota só com `1` e `↩` → `null`, fora de `hiddenNotes`, um `reading.noteUnresolved`.
  - **Notas hostis:**
    - `aside` que aponta para si mesmo → fora de `hiddenNotes`;
    - `aside` semântico com o capítulo inteiro (> 1.500 caracteres) → entra, com todos os blocos;
    - duas chamadas para o mesmo alvo → duas entradas, o alvo uma vez.
  - **Camadas:** o teste novo reprova um texto de import `package:galley/src/features/reader/...` em `reading/domain` (unidade sobre `_uris` de uma string).
  - FAIL esperado: `linkPass` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading test/architecture`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reading): tabela de links, classificação e extração de notas`

---

### Task 6: `ReadingText` e o custo no worker

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/reading_text.dart`, `lib/src/features/reading/domain/chapter_reading.dart`, `benchmark/lib/src/suites/reading_suites.dart`
- Modify: `benchmark/lib/src/catalog.dart`, `benchmark/lib/src/suites/layout_suites.dart` (`_largeChapter` → `largeStyledChapter`, público)
- Test: `test/features/reading/domain/reading_text_test.dart`, `benchmark/test/suites_reading_test.dart`

**Interfaces:**
- Consumes: `ChapterLinks`, `linkPass` (Task 5); `StyledDocument` (`display`, `visibility`, `white-space`, `vertical-align`).
- Produces:
  - **`enum TextRole { noteRef, noteBody, rubyAnnotation, link }`.**
  - **`ReadingText`:**

    ```dart
    final class ReadingText {
      final int spine; final String text;
      final Int32List pieceStart; final Int32List pieceNode; final Int32List pieceOffset; // −1 = elemento
      final Map<int, String> imageAlts; final List<({int start, int end, TextRole role})> roles;
      DocumentPosition positionAt(int offset); int offsetOf(DocumentPosition p);
      String textBetween(DocumentPosition a, DocumentPosition b);
      DocumentPosition get end; int get retainedBytes;
    }
    ```

    - `end` = `(spine, nodeCount, 0)`: o fim do capítulo.
    - `textBetween` com spine diferente → `ArgumentError`; `a > b` → troca; tira U+FFFC.
  - **`buildReadingText(int spine, DocumentTree tree, StyledDocument styled, ChapterLinks links) → ReadingText`:**
    - percorre em pré-ordem e pula `display: none` (inclui as notas ocultas), `visibility: hidden` e `links.hiddenNotes`;
    - colapsa espaço conforme `white-space` (`pre`, `pre-wrap`, `break-spaces` preservam);
    - `\n` em fronteira de bloco (um só entre blocos seguidos, nenhum no início) e em `br`;
    - U+00AD do livro fora; U+FFFC por `img`/`svg`/`image`; sem `text-transform`.
  - **Papéis** (síncronos, sem mudar `ChapterLinks`, I4):
    - `noteRef`: chamada `semanticRef` **ou** chamada com o texto curto da heurística e `<sup>`/`vertical-align: super`;
    - `noteBody`: alvos semânticos que ficam no fluxo (`endnote`, nota referida de outro arquivo);
    - `rubyAnnotation`: `rt`;
    - `link`: os demais links.

    É uma marcação de leitura (para TTS/busca da 7b); a classificação que decide o evento é a do toque (Task 9).
  - **`ChapterReading`:** `final class ChapterReading { const ChapterReading(this.text, this.links); final ReadingText text; final ChapterLinks links; int get spine; }`.
  - **Custo (I6):** benchmarks Dart puro em `reading_suites.dart`, sobre os 10 livros `hm/*` (`kHandmadeSpineBooks` sem `malformed-*`):
    - `reading/worker-open-hm`: parse + `linkPass` + `matchDocument` + `restyle` + `buildReadingText` em todo o spine;
    - `reading/worker-open-hm-base`: o mesmo sem `linkPass` e `buildReadingText` (o worker da `main`);
    - `reading/worker-restyle-hm`: `restyle` + `buildReadingText`;
    - `reading/worker-restyle-hm-base`: só `restyle`;
    - `reading/text-build-large`: `linkPass` + `buildReadingText` no capítulo de 1 MiB (`largeStyledChapter(1 << 20)`).

    Checksum = soma de `text.length` + nº de links.

- [ ] **Step 1: Testes que falham**
  - `<h1>Título</h1><p>Um  <b>dois</b>\n três</p>` → `text == 'Título\nUm dois três'`, `positionAt(7) == (spine, nóDeUm, 0)`, `offsetOf((spine, nóDeDois, 1)) == 11`.
  - `<p>extra­ordinário</p>` → `extraordinário`; `positionAt(5) == (nó, 6)`.
  - `<p style="text-transform:uppercase">straße</p>` → `straße`.
  - `<p>um<br/>dois</p>` → `um\ndois`; `positionAt(2) == (br, 0)`.
  - `<p>a<img alt="Mapa"/>b</p>` → `a￼b`, `imageAlts[1] == 'Mapa'`, `textBetween` → `ab`.
  - `<pre>a  b</pre>` → `a  b`. `display:none`, `visibility:hidden` e o `aside` oculto ficam fora.
  - Ruby `<ruby>漢<rt>かん</rt></ruby>` → `rubyAnnotation` em `かん`.
  - Fixture (d) → `noteRef` em `1`; sumário interno → `link`.
  - Ida e volta: para todo `i` em `[0, text.length)` com caractere ≠ `\n`, `offsetOf(positionAt(i)) == i`.
  - `textBetween((0,…), (1,…))` → `ArgumentError`.
  - `suites_reading_test`: os 5 ids no catálogo, com checksum igual em 2 execuções.
  - FAIL esperado: `buildReadingText` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Medição contra a `main` (I6, Decisão do coordenador).** Em `benchmark/`:
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/worker-open-hm --bench reading/worker-open-hm-base --bench reading/worker-restyle-hm --bench reading/worker-restyle-hm-base --bench style/spine-hm-typography`;
  - no relatório: a razão `open/open-base` e `restyle/restyle-base` (o custo que a 7a acrescenta à passagem de abertura e ao restyle) e o delta do `style/*` contra a `main` (esperado ≈ 0).
- [ ] **Step 5:** PASS (`flutter test test/features/reading`; `cd benchmark && dart test -x slow`).
- [ ] **Step 6: Commit** `feat(reading): texto em ordem de leitura por capítulo e medição no worker`

---

### Task 7: Notas de rodapé semânticas fora do fluxo

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/style/data/style_document.dart` (`matchDocument`)
  - `lib/src/features/style/domain/matched_document.dart`
  - `lib/src/features/style/domain/restyle.dart` (`_restyle` e o reserva `_restyle(reserve, …)` de `guardRestyle`)
  - `test/features/layout/domain/layout_snapshot_test.dart` (`_bookDump`), `test/features/layout/domain/conservation_corpus_test.dart`, `test/fixtures/layout_snapshot/hm-notes.txt`
  - `benchmark/lib/src/suites/layout_suites.dart` (`_spineInput`), `benchmark/test/suites_layout_test.dart`
- Test: `test/features/style/domain/hidden_notes_test.dart`, `test/features/reading/domain/hidden_notes_coverage_test.dart`

**Interfaces:**
- Consumes: `linkPass`, `hiddenNotes`, `extractNote` (Task 5).
- Produces:
  - `matchDocument(…, {Int32List? hiddenNodes})` → `MatchedDocument.hiddenNodes` (`Int32List`, vazio por padrão).
  - `_restyle`, inclusive o reserva do `guardRestyle`, força `display: none` nesses elementos depois da cascata (vence `!important`). Vale entre `restyle`s, e a conservação do SP5 os isenta sozinha.
  - Testes e benchmark de paginação vão pelo caminho da produção: `hiddenNodes: linkPass(...).hiddenNotes` (o `benchmark/` importa `reading/domain` direto, sem export no `engine.dart`).
  - Benchmark: `layout/spine-hm-notes` → `layout/spine-hm-notes-v2`; `style/spine-hm-*` sem mudança.

- [ ] **Step 1: Testes que falham**
  - **`hidden_notes_test`:**
    - `aside epub:type="footnote"` com chamada → `display: none`;
    - com `aside { display: block !important }` da editora → `none`;
    - `endnote`, nota heurística e nota de outro arquivo → o `display` da folha.
  - **`hidden_notes_coverage_test`:** em `notes_fixture.dart` e `corpus/handmade/notes`, todo elemento de `hiddenNotes` tem chamada no mesmo documento e `extractNote` não nulo.
  - **Instantâneos:** `SNAPSHOT_UPDATE=1 flutter test test/features/layout/domain/layout_snapshot_test.dart`. Depois, `git diff --stat test/fixtures/layout_snapshot` mostra **só** `hm-notes.txt`, e no diff só as páginas de `cap1.xhtml` mudam. Qualquer outro arquivo reprova a task.
  - **`suites_layout_test`:** tem `layout/spine-hm-notes-v2` e não tem `layout/spine-hm-notes`.
  - FAIL esperado: `hiddenNodes` parâmetro inexistente.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar; regenerar só o `hm-notes.txt`.
- [ ] **Step 4:** PASS (`flutter test test/features/style test/features/layout test/features/reading`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Custo.** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench layout/spine-hm-typography --bench layout/spine-hm-tables --bench style/spine-hm-notes`. Deltas no relatório; esperado ≈ 0.
- [ ] **Step 6: Commit** `feat(style): notas de rodapé semânticas referidas saem do fluxo`

---

### Task 8: Calibração da heurística no corpus privado

**Modelo sugerido:** sonnet (revisão opus)

**Decisão do coordenador (I7):** a calibração entra na entrega, rodada nesta máquina.

**Files:**
- Create: `benchmark/tool/calibrate_notes.dart`
- Modify: `lib/src/features/reading/domain/notes.dart` (constantes e comentário com os agregados)
- Test: `benchmark/test/tool/calibrate_notes_test.dart`

**Interfaces:**
- Consumes: `listPrivateCorpus` (variável `GALLEY_PRIVATE_CORPUS`), `linkPass`, `classifyNote`, `extractNote` (Task 5).
- Produces:
  - **`calibrate_notes.dart`**: para cada livro do corpus privado, toma as chamadas cujo alvo é **semântico** (o rótulo verdadeiro) e as roda pela heurística com `semanticRef` ignorado e a semântica do alvo apagada. Também conta como negativos os links internos sem nenhuma marca semântica que caem em `h1`–`h6` ou no `nav`.
  - Saída em stdout, **só agregados**: nº de livros, de chamadas positivas e de negativos, e precisão e revocação para uma grade (`kNoteMaxRefChars` ∈ {3, 4, 5}; `kNoteMaxTargetChars` ∈ {800, 1500, 3000}).
  - Sem título, caminho, id ou trecho na saída nem em arquivo.
  - Os limiares escolhidos (maior F1; empate → os menores) vão para `notes.dart`, com um comentário de 3 linhas: data, nº de livros e precisão/revocação agregadas.

- [ ] **Step 1: Teste que falha:** `calibrate_notes_test` roda a função `calibrate(List<EpubBook>)` sobre os EPUBs de `notes_fixture.dart`-equivalentes em `benchmark/test/support/mini_epub.dart`.
  - Asserções: o relatório tem as chaves `books`, `positives`, `negatives` e `grid`, e nenhuma string do relatório contém `.xhtml`, `.epub` ou texto das fixtures.
  - FAIL esperado: `calibrate` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Rodar local:** `cd benchmark && GALLEY_PRIVATE_CORPUS=<dir local> dart run tool/calibrate_notes.dart`. Fixar as constantes e colar os agregados no relatório. Sem a variável, o script sai com código 2 e uma mensagem; isso não é falha do CI.
- [ ] **Step 5:** PASS (`cd benchmark && dart test -x slow test/tool`; `flutter test test/features/reading`, com os testes da Task 5 verdes sob os limiares novos).
- [ ] **Step 6: Commit** `feat(reading): limiares da heurística de notas calibrados no corpus privado (agregados)`

---

### Task 9: Worker — texto de leitura com o capítulo e `noteFragment`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/reader/domain/chapter_source.dart`
  - `lib/src/features/reader/data/`: `chapter_pipeline.dart` (`_match`, `chapter`, `restyle`), `chapter_worker_protocol.dart`, `isolate_chapter_source.dart`, `in_process_chapter_source.dart`, `chapter_supervisor.dart`
  - `lib/src/features/layout/domain/box_builder.dart`
  - `test/support/reader_fixture.dart` (`ProbeChapterSource`)
- Test: `test/features/reader/data/chapter_source_contract.dart`, `test/features/layout/domain/box_builder_test.dart`

**Interfaces:**
- Consumes: `linkPass`, `classifyNote`, `extractNote` (Task 5); `buildReadingText`, `ChapterReading` (Task 6); `matchDocument(hiddenNodes:)` (Task 7).
- **Pipeline:**
  - `_match` roda `linkPass` sobre a árvore crua e passa `hiddenNodes`, inclusive nas passagens `stats()`/`summary()`. Essas passagens precisam disso para a estimativa bater com a paginação; o custo está medido na Task 6.
  - `ChapterLinks` fica guardado em `_Chapter`.
  - `chapter()` monta o `ChapterReading`, guardado por `(spine, styleEpoch)`. Um `restyle` `colorsOnly` **não** refaz o `ReadingText`, que depende só de `display`/`visibility`/`white-space`.
  - O pipeline lê uma vez por livro o conjunto `navTargets: Set<(String path, String id)>` da navegação do `EpubBook` (nav e NCX).
- **`ChapterSource`:**
  - `Stream<ChapterReading> get readings`: emite o que chega com cada resposta de `chapter`, numa ida só.
  - `Future<ChapterReading> reading(int spine, {ChapterPriority priority = ChapterPriority.background})`.
  - `Future<NoteFragment?> noteFragment(int spine, int callElement, {required bool callSuperscript, ChapterPriority priority = ChapterPriority.target})`.
- **`NoteFragment`:** `final class NoteFragment { final ChapterInput input; final DocumentPosition target; final NoteDetection detection; }` em `chapter_source.dart`.
- **O que `noteFragment` faz no worker:**
  1. Resolve `targetPath` → spine (fora do spine → `reading.linkTargetMissing`, `null`).
  2. Carrega o documento do alvo pelo mesmo LRU (`_load`) e acha o `id`; inexistente → `reading.linkTargetMissing` uma vez por alvo, `null`.
  3. `classifyNote(...)`; `null` → `null`.
  4. `extractNote`; vazio → `null`, e `reading.noteUnresolved` se a chamada era semântica.
  5. Monta `buildBoxTree(..., fragment:)` com o estilo do capítulo do **alvo**.
  6. Na primeira nota `heuristic` do livro, `reading.noteHeuristic` (info, uma vez por livro).

  `target = (spineDoAlvo, nóDoAlvo, 0)`. O pedido `ReadingRequest` e o `NoteFragmentRequest` só acrescentam ao protocolo; a 7b acrescenta `search`.
- **`BoxFragment`:** `final class BoxFragment { const BoxFragment({required this.root, this.skip = const []}); final int root; final List<({int node, int start, int end})> skip; }` e `buildBoxTree(document, styled, {required DiagnosticSink sink, BoxFragment? fragment})`. Monta só a subárvore de `root`, com:
  - `display` da raiz forçado a `block` se for `none`;
  - `visibility: hidden` da raiz (e o herdado por ela) forçado a `visible`;
  - elementos de `skip` com `end == -1` omitidos e texto cortado nos demais;
  - `list-style-type: none` na raiz.

- [ ] **Step 1: Testes que falham** (o contrato roda nas duas fontes)
  - **`readings`:** `chapter(1)` faz `readings` emitir `spine == 1` **antes** de o `Future` completar. `reading(1)` não faz pedido extra (contador do protocolo igual).
  - **Prioridade:** `reading(2)` sem `chapter(2)` → texto do capítulo 2, atrás de um `target` (ordem registrada).
  - **Restyle:** `restyle` só de cor → o `ChapterReading` emitido é o mesmo objeto (`identical`).
  - **`noteFragment`:**
    - (a) → `detection == semantic`; `boxes` com `O rio foi desviado no século XIX.` e sem `Voltar`; aside escondido por CSS da editora (inclusive `visibility: hidden`) aparece.
    - (d), com o alvo em `notas.xhtml` e `callSuperscript: true` → `heuristic`, `target.spineIndex` = o de `notas.xhtml`, texto `Texto da nota.`.
    - Sumário interno → `null`.
    - `href="notas.xhtml#nada"` → `null` + um `reading.linkTargetMissing`.
    - Duas notas heurísticas → um `reading.noteHeuristic`.
  - **`box_builder_test`:** `BoxFragment(root: p, skip: [(node: t, start: 0, end: 3)])` sobre `<p>1. Texto</p>` → só `Texto`.
  - FAIL esperado: `readings` não definido em `ChapterSource`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Custo de cópia (I6a).** Em `benchmark/`, rodar `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD` e anotar `render/first-page`, `render/open-jank`, `render/chapter-receive` e `render/rss` no relatório.
- [ ] **Step 5:** PASS (`flutter test test/features/reader/data test/features/layout/domain/box_builder_test.dart`).
- [ ] **Step 6: Commit** `feat(reader): worker entrega texto de leitura e links e classifica notas no fragmento`

---

### Task 10: Sessão — geometria em cache, páginas visíveis e intervalo por capítulo

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/reading_cache.dart`
- Modify:
  - `lib/src/features/reader/presentation/`: `reader_session.dart`, `reader_engine.dart`, `galley_controller.dart` (`positionAt`/`rectsFor` sem `@experimental`), `galley_paged_view.dart` e `scroll/galley_scroll_view.dart` (limpar a geometria no `dispose`)
  - `tool/api_surface/test/public_surface_test.dart`
- Test: `test/features/reader/presentation/sp7_hooks_test.dart`, `test/features/reader/presentation/reading_cache_test.dart`

**Interfaces:**
- Consumes: `readings`/`reading` (Task 9); geometria das Tasks 2 e 3.
- Produces:
  - **`VisiblePage`:** `final class VisiblePage { final PageKey key; final ui.Rect rect; final DocumentPosition start; final DocumentPosition end; }`.
    - `end` = início da página seguinte no `PageIndex`; na última página do capítulo, `(spine, nodeCount do documento, 0)`.
    - `ReaderSession.visiblePages → List<VisiblePage>`.
    - `ReaderSession.clearViewGeometry()`, chamado no `dispose` das vistas.
  - **Cache de geometria:** `PageGeometry geometryOf(PageKey key)` interno, em cache por `PageKey` e invalidado quando o snapshot da chave muda ou sai da loja.
  - **`ReaderSession.wordAt(ui.Offset p) → ({DocumentPosition start, DocumentPosition end})?`.**
  - **`ReadingCache`:** `final class ReadingCache { ReadingCache(ChapterSource source, {int capacity = kReadingCacheChapters}); ChapterReading? peek(int spine); Future<ChapterReading> get(int spine); Stream<int> get arrived; void dispose(); }` com `const int kReadingCacheChapters = 8`. O 8 é o mesmo teto de capítulos casados que o worker retém (`kRetainedMatchedChapters`): o raiz guarda o texto de leitura dos capítulos que o worker mantém quentes, LRU por spine. Ouve `source.readings`; `arrived` emite o spine.
  - **`clampToChapter`:** `({DocumentPosition start, DocumentPosition end, bool adjusted}) clampToChapter(DocumentPosition a, DocumentPosition b, ReadingText text)` em `reading_cache.dart`.
    - Ordena as pontas.
    - `end` em outro capítulo → `text.end`.
    - Posição fora do texto → próximo ponto visível.
    - Quem chama emite o diagnóstico.
  - **API estável:** `GalleyController.positionAt`/`rectsFor` sem `@experimental`; `PageOverlay`/`PageGeometry` seguem `@experimental`.

- [ ] **Step 1: Testes que falham**
  - **Lado a lado** (896×624): intervalo da metade da página esquerda até a metade da direita → caixas nas duas, as da direita com `left ≥ 448 + spreadGap`.
  - **Rolagem:** intervalo que cruza duas faixas do mesmo capítulo → caixas nas duas, `top` crescente.
  - **`visiblePages`:** `end == start` da página 2; na última do capítulo, `end == (spine, nodeCount, 0)`.
  - **Cache:** 50 `positionAt` na mesma página → 1 construção de geometria (contador `@visibleForTesting`); depois de `preferences = fontSize maior` → reconstrói.
  - **Saída da árvore:** desmontar o `GalleyReader` → `positionAt` é `null`.
  - **`clampToChapter`:** `((1,…), (2,…))` → `end == text.end`, `adjusted == true`.
  - **Surface:** `positionAt`/`rectsFor` sem `@experimental`; `PageOverlay`/`PageGeometry` com.
  - FAIL esperado: `visiblePages` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(reader): geometria em cache, páginas visíveis e positionAt/rectsFor estáveis`

---

### Task 11: Tipos e eventos públicos da 7a

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `lib/src/features/reader/presentation/reader_events.dart`, `lib/src/features/reading/presentation/reader_selection.dart`, `lib/src/features/reading/presentation/reader_note.dart`, `lib/src/features/reading/domain/highlight.dart`
- Modify:
  - `lib/src/features/reader/domain/reader_state.dart`: sai a hierarquia `ReaderEvent`; entra `InteractionKind.select`
  - `lib/src/features/reader/presentation/`: `reader_session.dart`, `galley_controller.dart`, `galley_paged_view.dart` (imports)
  - `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/reader_events_test.dart`

**Decisão do plano:** os valores com `anchorRect` usam `Rect` (`dart:ui`), proibido em `domain/`. Como `ReaderEvent` é sealed (subclasses no mesmo arquivo), a hierarquia sai para `reader/presentation/reader_events.dart`. Os enums continuam no domain.

**Interfaces** (igualdade por valor e `toString` em todos):
- `enum InteractionKind { tap, drag, scroll, accessibility, select }`.
- `HighlightStyle`: `const HighlightStyle.background(int argb)`, `const HighlightStyle.underline(int argb)`, `bool get isBackground`, `int get color`.
- `Highlight({required String id, required DocumentPosition start, required DocumentPosition end, required HighlightStyle style})`.
- `ReaderSelection({required DocumentPosition start, required DocumentPosition end, required String text, required Rect anchorRect, required bool isAdjusting})`.
- `ReaderNote({required String id, required DocumentPosition referenceStart, required DocumentPosition referenceEnd, required DocumentPosition target, required Rect anchorRect, required NoteDetection detection})`, com `id = '$spine:$elementoDaChamada'`.
- Eventos: `HighlightTapped({required List<String> ids, required Rect anchorRect})`, `NoteTapped({required ReaderNote note, bool fromNote = false})`, `InternalLinkTapped({required DocumentPosition target, bool fromNote = false})`, `ExternalLinkTapped({required Uri uri, bool fromNote = false})`.
- `galley.dart` exporta `ReaderSelection`, `Highlight`, `HighlightStyle`, `ReaderNote`, `NoteDetection`, `HighlightTapped`, `NoteTapped`, `InternalLinkTapped`, `ExternalLinkTapped`; os eventos antigos passam a vir pelo arquivo novo.

- [ ] **Step 1: Testes que falham**
  - igualdade e `hashCode` de cada tipo;
  - `switch` exaustivo sobre `ReaderEvent` com os 6 casos compila;
  - os 9 nomes em `_required`;
  - `public_usage_test` constrói um de cada.
  - FAIL esperado: os nomes não existem.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/api test/features/reader test/architecture`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(api): tipos e eventos de seleção, marcações, links e notas`

---

### Task 12: Marcações — índice, pintura, toque e `textBetween`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/presentation/marks_painter.dart`
- Modify:
  - `lib/src/features/reading/domain/highlight.dart`
  - `lib/src/features/reader/presentation/`: `page/galley_page.dart`, `scroll/galley_scroll_view.dart`, `galley_paged_view.dart`, `reader_session.dart`, `galley_controller.dart`
  - `test/api/public_usage_test.dart`
- Test: `test/features/reading/domain/highlight_index_test.dart`, `test/features/reader/presentation/highlights_test.dart`, `test/features/reader/goldens/highlights_golden_test.dart`

**Interfaces:**
- Consumes: `Highlight`, `HighlightTapped` (Task 11); `visiblePages`, `clampToChapter`, `ReadingCache.arrived` (Task 10); fundo fora do `Picture` (Task 4).
- Produces:
  - **`HighlightIndex`** (Decisão do coordenador, I5): `final class HighlightIndex { HighlightIndex(List<Highlight> all); List<Highlight> crossing(int spine, DocumentPosition from, DocumentPosition to); void adjust(int spine, ReadingText text, void Function(Highlight h) onAdjusted); }`.
    - Guarda as marcações **na hora** em que a lista chega, com o corte por spine imediato: `end` em outro capítulo vira `(spine de start, 1 << 30, 0)`, sem texto.
    - Quando o `ChapterReading` do spine chega (`ReadingCache.arrived`, ou já está no `peek` no momento do setter), `adjust` aplica `clampToChapter` às marcações daquele spine e refaz a parte dele.
    - `onAdjusted` emite `reading.positionOutOfText` uma vez por `id` em toda a vida da lista.
    - Busca: por spine, ordenado por início, busca binária mais o maior `end` acumulado por prefixo.
  - **`MarksPainter`:** `final class MarksPainter extends ChangeNotifier { HighlightIndex highlights; ({DocumentPosition start, DocumentPosition end})? selection; int selectionColor; void paint(Canvas canvas, PageContent page, DocumentPosition pageStart, DocumentPosition pageEnd, {required bool below}); }`.
    - `below`: fundos das marcações.
    - Acima: sublinhados, com espessura `max(1.5, altura × 0.06)` e topo em `rect.bottom − espessura`, e a seleção.
    - Usa `rectsForRange`.
  - **Pintura na página:** `RenderGalleyPage` e a faixa da rolagem ganham `MarksPainter? marks` e pintam fundo → `marks(below: true)` → camadas de baixo → `Picture` → camadas de cima → `marks(below: false)`.
    - Uma notificação do `MarksPainter` repinta só as camadas.
    - Na rolagem, incrementa `_overlayEpoch` (`galley_scroll_view.dart:199/355`) para invalidar o `Picture` das camadas da faixa.
  - **`GalleyController`:**
    - `List<Highlight> get highlights` e `set highlights(List<Highlight> value)`;
    - `Future<String> textBetween(DocumentPosition start, DocumentPosition end)`: capítulos diferentes → lança `ArgumentError` **na chamada**, de forma síncrona; capítulo fora do cache → `ReadingCache.get`; controller descartado ou livro fechado, antes ou durante → `BookClosedException`.
  - **Toque:** `bool ReaderSession.tapHighlight(ui.Offset p)` → `HighlightTapped(ids: as que contêm o ponto, mais recentes na lista primeiro, anchorRect: união das caixas visíveis da primeira)`. Devolve `true` se consumiu.

- [ ] **Step 1: Testes que falham**
  - **Índice:** 5.000 marcações em 3 capítulos; `crossing` = filtro ingênuo para 200 janelas `Random(7)`; construção < 50 ms (`Stopwatch`).
  - **Toque sobreposto:** em `h1` e `h2` (lista `[h1, h2]`) → `HighlightTapped(ids: ['h2', 'h1'])`, `onTap` 0; fora → `onTap` 1.
  - **Ajuste preguiçoso:**
    - marcação no capítulo 2 (não carregado) com nó 99999 → nenhum diagnóstico no setter;
    - `goToSpine(2)` → desenhada ajustada e exatamente 1 `reading.positionOutOfText`;
    - voltar e ir de novo ao capítulo 2 → nenhum novo.
  - **Casos de borda:**
    - `end` no capítulo seguinte → desenhada até o fim do capítulo de `start`;
    - `start == end` → nada desenhado, sem diagnóstico;
    - início dentro do `aside` oculto → ajustado + 1 diagnóstico.
  - **`textBetween`:**
    - `((0, nóDeUm, 0), (0, nóDeTres, 4))` = `'Um dois três'`;
    - capítulo fora do cache → pede `reading`;
    - capítulos diferentes → `expect(() => c.textBetween(a, b), throwsArgumentError)`;
    - depois do `dispose` → `BookClosedException`.
  - **Sem regravar:** trocar `highlights` não muda `recordCount`; na rolagem, a faixa repinta com a marcação nova.
  - **`public_usage_test`:** `highlights =` e `textBetween`.
  - **Goldens (`golden`):** fundo `0x66FFEB3B` por baixo do texto e sublinhado `0xFF1E88E5`, claro e escuro, e marcação sobre `<img>` → `highlights-claro.png`, `highlights-escuro.png`, `highlights-imagem.png`.
  - FAIL esperado: `highlights` não é membro de `GalleyController`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/features/reader test/api`; `--update-goldens` só para os 3 PNG novos).
- [ ] **Step 5: Commit** `feat(reader): marcações desenhadas pelo Galley, toque e textBetween`

---

### Task 13: Seleção — estado, API e desenho

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/presentation/selection_model.dart`
- Modify: `galley_controller.dart`, `galley_reader.dart` (`selectionColor`, `enableSelection`), `reader_session.dart`, `reader_engine.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/selection_state_test.dart`

**Interfaces:**
- Consumes: `MarksPainter` (Task 12); `ReaderSelection`, `InteractionKind.select` (Task 11); `ReadingCache`, `clampToChapter`, `visiblePages` (Task 10).
- Produces:
  - **`SelectionModel`:** `final class SelectionModel extends ChangeNotifier { DocumentPosition? get start; DocumentPosition? get end; bool get isAdjusting; void set(DocumentPosition a, DocumentPosition b, {required bool adjusting}); void clear(); }`. Ordena as pontas.
  - **`GalleyController.selection → ValueListenable<ReaderSelection?>`:**
    - `text` pelo `ReadingText.textBetween`;
    - `anchorRect` = união das caixas visíveis em coordenadas do `GalleyReader`, ou `Rect.zero` fora da vista.
  - **`select(DocumentPosition start, DocumentPosition end)`** passa por `clampToChapter`, com `reading.positionOutOfText` se ajustou. Com o capítulo fora do cache, publica depois do `get`.
  - **`clearSelection()`.**
  - **`GalleyReader({…, Color? selectionColor, bool enableSelection = true})`:** cor padrão `DefaultSelectionStyle.of(context).selectionColor ?? const Color(0x662196F3)`.
  - As posições sobrevivem a `reconfigure`, tema e rotação; o `anchorRect` é recalculado quando `visiblePages` muda.

- [ ] **Step 1: Testes que falham**
  - `select((0, n, 3), (0, n, 13))` → `text == wordsForLines(1).substring(3, 13)`, `isAdjusting == false`, `anchorRect` = união de `rectsFor`.
  - `select(b, a)` → `start == a`.
  - `preferences = fontSize 24` → mesmas posições; `anchorRect` igual ao `rectsFor` novo depois do `pumpAndSettle`.
  - `layout = scroll` → mantida; rotação 624×448 ↔ 448×624 → mantida.
  - `clearSelection()` → `null`. `enableSelection: false` → `select` continua funcionando.
  - Pixel com o medidor real: a cor da seleção aparece dentro da caixa.
  - A seleção não muda o rótulo de semântica da página.
  - `public_usage_test`: `selection`, `select`, `clearSelection`, `selectionColor`, `enableSelection`.
  - FAIL esperado: `selection` não é membro.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader test/api`).
- [ ] **Step 5: Commit** `feat(reader): seleção por capítulo com estado para o app e desenho em camada`

---

### Task 14: Seleção — gestos, alças, travessia e roteamento do toque

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/selection/selection_gestures.dart`, `selection/selection_handles.dart`, `lib/src/features/reader/presentation/content_taps.dart`
- Modify: `galley_reader.dart` (`Stack` com as alças sobre as vistas), `galley_paged_view.dart`, `scroll/galley_scroll_view.dart`, `reader_session.dart`
- Test: `test/features/reader/presentation/selection_gestures_test.dart`, `test/features/reader/presentation/content_taps_test.dart`

**Interfaces:**
- Consumes: `wordAt`, `visiblePages` (Task 10); `SelectionModel` e a API (Task 13); `tapHighlight` (Task 12); Task 1.
- Produces:
  - **Roteador de toque:** `typedef ContentTapStage = bool Function(ui.Offset viewportPoint);` e `final class ContentTaps { ContentTaps(List<ContentTapStage> stages); bool handle(ui.Offset p); }`.
    - Os estágios, nesta ordem: limpar a seleção ativa → link/nota (vazio até a Task 15) → `tapHighlight`.
    - As vistas chamam `handle` primeiro; só se ele devolve `false` aplicam as bordas e depois o `onTap`.
    - As alças ficam fora do roteador e ganham a arena.
  - **Long-press:** `LongPressGestureRecognizer` padrão, que vence o arraste horizontal pela arena. Seleciona `wordAt`.
    - Segurar e arrastar estende (`isAdjusting`); soltar mostra as alças.
    - Imagem → seleciona o elemento.
    - Sem palavra → nada, sem `onTap`.
  - **Alças:** `class SelectionHandle extends StatelessWidget` (uma por ponta), alvo de 48×48 px.
    - Reconhecedor próprio que ganha a arena no `down` (`resolve(GestureDisposition.accepted)` no `addAllowedPointer`).
    - Escondidas enquanto a paginada anima ou a sessão repagina.
  - **Travessia:**
    - `const double kHandleEdgeBand = 24` e `const Duration kHandleEdgeDwell = Duration(milliseconds: 500)`: a página vira (`PageChangeOrigin.gesture`) e a alça continua.
    - No lado a lado, as duas páginas são uma área.
    - Na última (primeira) página do capítulo, não vira, e a alça para em `text.end` (no início do capítulo).
    - Rolagem: `kAutoScrollZone = 48` px, velocidade `1500 × (1 − d / 48)` px/s, para na fronteira do capítulo.
  - Cada gesto de seleção → `ReaderInteraction(kind: InteractionKind.select)`.

- [ ] **Step 1: Testes que falham**
  - **Long-press:** latino → `selection.text == 'aaaa'` e evento `select`; CJK e hebraico (medidor real) → a palavra do ICU contém o ponto.
  - **Estender:** long-press + arrastar 200 px → estende, `isAdjusting` `true` até soltar.
  - **Troca de papéis:** alça de início além da de fim → pontas trocadas.
  - **Travessia na paginada:**
    - alça a 10 px da borda direita por 600 ms → `page` +1, e a seleção começa na página anterior;
    - última página do capítulo → não vira, `end == text.end`;
    - lado a lado: alça da esquerda para a direita sem virar.
  - **Autorrolagem:** alça a 10 px do fim por 500 ms → `pixels` cresce; `end.spineIndex` não muda.
  - **Arraste horizontal antes do long-press** → vira, sem seleção.
  - **Toque com seleção ativa:** limpa, `onTap` 0, sem virar pela borda; o toque seguinte → `onTap` 1.
  - **Long-press sem texto:** na margem, entre as páginas do lado a lado e durante a virada → sem seleção, sem exceção, `onTap` 0. Numa `<img>` → `(img, 0)`…`sourceEndAt`, texto vazio.
  - **Alças escondidas:** durante a animação de `next()` e durante `isRepaginating`, `find.byType(SelectionHandle)` → nada; depois → 2.
  - **`content_taps_test`:** com seleção ativa sobre uma marcação, o toque só limpa; sem seleção → `HighlightTapped`, sem borda nem `onTap`.
  - FAIL esperado: `SelectionHandle` não encontrado.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): gestos de seleção, alças, travessia de páginas e roteamento do toque`

---

### Task 15: Links e notas no leitor — toque assíncrono e semântica

**Modelo sugerido:** opus

**Files:**
- Modify: `reader_session.dart` (estágio de link/nota), `page/galley_page.dart` e `scroll/galley_scroll_view.dart` (nós de semântica de link), `galley_controller.dart`
- Test: `test/features/reader/presentation/links_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `ChapterLinks.linkAt` via `ReadingCache.peek`, `noteFragment` (Task 9); eventos e `ReaderNote` (Task 11); `ContentTaps` (Task 14).
- Produces — estágio `tapLink(ui.Offset p)` (Decisão do coordenador, C1/I4):
  1. `positionAt` → `linkAt(node)` sobre o `ChapterReading` do cache. Capítulo ausente → não consome (segue para marcação, bordas e `onTap`) e pede o `get` para o próximo toque.
  2. `external` → `ExternalLinkTapped(uri)` na hora.
  3. `internal`:
     - **consome o toque na hora**, sem bloquear;
     - calcula `callSuperscript` pelo `ChapterInput.styled` do capítulo no raiz (`vertical-align: super` na chamada ou num ancestral até o bloco, ou um `sup` ancestral);
     - chama `noteFragment(spine, entry.element, callSuperscript:)`.
     - Quando a resposta chega:
       - com fragmento → `NoteTapped(ReaderNote(referenceStart: (spine, element, 0), referenceEnd: (spine, subtreeEnd, 0), target: frag.target, anchorRect: caixa da chamada, detection: frag.detection))`;
       - com `null` → `InternalLinkTapped(target: (spineDoAlvo, nodeOfId ?? 0, 0))`.
     - O fragmento fica num cache `(spine, element) → NoteFragment?` (8 entradas) para o `GalleyNoteView` e para o próximo toque.
     - Um toque novo ou o `dispose` descarta a resposta pendente: só o último toque emite, e nada sai depois do `dispose`.
     - O Galley nunca salta sozinho.
- **Semântica:** cada link visível vira nó filho (como `pageImageNodes`), com rótulo = texto do link, `rect` = união das caixas e ação `tap` que segue o mesmo caminho. O rótulo da página não muda.

- [ ] **Step 1: Testes que falham** (livros de `notes_fixture.dart` no harness)
  - (a) toque em `1` → depois de `pump`, `NoteTapped` com `semantic`, `target` = nó do `aside`; `onTap` 0 já no quadro do toque.
  - (d), **nota de EPUB 2 em `notas.xhtml`** → `NoteTapped` com `heuristic` e `target.spineIndex` de `notas.xhtml`.
  - Sumário interno → `InternalLinkTapped`, `state.page` igual. `http://x` → `ExternalLinkTapped(Uri.parse('http://x'))` no mesmo quadro.
  - `notas.xhtml#nada` → `InternalLinkTapped`.
  - Dois toques seguidos em notas diferentes antes da resposta → um só `NoteTapped`, o do segundo. Toque e `dispose` antes da resposta → nenhum evento, sem exceção.
  - Durante a espera, `tester.binding.hasScheduledFrame` não trava; nenhum quadro acima de 16 ms no `FakeFrameDriver`.
  - **Semântica:** filho com rótulo `1` e ação `tap`; `performAction(id, SemanticsAction.tap)` → `NoteTapped`; rótulo da página igual; `meetsGuideline(androidTapTargetGuideline)` e `labeledTapTargetGuideline` antes e depois.
  - FAIL esperado: nenhum `NoteTapped` emitido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): toque assíncrono e semântica de links e chamadas de nota`

---

### Task 16: `GalleyNoteView`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/note/galley_note_view.dart`
- Modify: `galley_controller.dart`, `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/galley_note_view_test.dart`, `test/features/reader/goldens/note_view_golden_test.dart`

**Decisão do plano:** o widget recebe `GalleyController` e por isso mora em `reader/presentation/`, não em `reading/presentation/` como diz o §8.1: a regra `reading ↛ reader` impede.

**Interfaces:**
- Consumes: o cache de fragmentos e `noteFragment` (Tasks 9 e 15); `ReaderNote` (Task 11); `RenderGalleyPage`, `paintPageBackground` (Task 4).
- Produces:
  - `class GalleyNoteView extends StatefulWidget { const GalleyNoteView({super.key, required GalleyController controller, required ReaderNote note, Widget? placeholder}); }`.
    - Usa a largura das restrições.
    - Pagina o fragmento num `BookPaginator` de um capítulo só: `ReadingMode.scroll`, margens 0, largura = `constraints.maxWidth`, pelo agendador do livro.
    - Dimensiona-se pela altura do conteúdo e pinta com `GalleyPage` e o tema atual.
    - `placeholder` (padrão `SizedBox.shrink`) até o fragmento ficar pronto, ou com o controller descartado.
  - Links dentro da nota → os eventos da Task 15 com `fromNote: true`.
  - Semântica: um nó com o texto da nota, com o idioma do livro.
  - `galley.dart` exporta `GalleyNoteView`.

- [ ] **Step 1: Testes que falham**
  - `SizedBox(width: 300)` → altura > 0 e igual à soma das linhas; rótulo `O rio foi desviado no século XIX.`.
  - Nota (e) → link interno dentro dela → `InternalLinkTapped(fromNote: true)`.
  - Nota oculta com `aside { display: none }` da editora → abre com o texto completo.
  - `dispose` do controller antes do fragmento → `placeholder`, `tester.takeException()` nulo.
  - **Golden `nota.png`** (largura 320, claro) com a nota (e): itálico, link e imagem, sem marcador nem "↩". Prova a decisão [U] "com a formatação do livro".
  - `_required` e `public_usage_test` com `GalleyNoteView`.
  - FAIL esperado: `GalleyNoteView` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader test/api`; `cd tool/api_surface && dart test`; golden novo só `nota.png`).
- [ ] **Step 5: Commit** `feat(reader): GalleyNoteView com o fragmento da nota no estilo do livro`

---

### Task 17: Conservação de texto e invariante de geometria no fuzz

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `test/features/reading/text_conservation_test.dart`
- Modify: `lib/src/features/reading/domain/page_semantics.dart` (`textConserved`), `benchmark/lib/src/modes/wide_paginate.dart`, `benchmark/test/modes/wide_test.dart`, `test/features/layout/fuzz_test.dart`

**Interfaces** — regra determinística (Decisão do coordenador, I3):

`@internal ({bool ok, int at, String expected, String actual}) textConserved(List<PageContent> pages, ReadingText text, DocumentTree tree)` compara normalizando os dois lados:

| Lado | O que entra |
|---|---|
| Páginas | Só os `TextPart` com `fromDocument: true` (sem marcadores de lista, conteúdo gerado nem inserções). Saem também os caracteres cujo nó (`ParagraphSource.map.nodeAt`) é descendente de `rt`. |
| `ReadingText` | `text` sem U+FFFC e sem as faixas `rubyAnnotation`. |

Nos dois lados: toda sequência de brancos e `\n` vira um espaço; aparas nas bordas; `toUpperCase()` (assim `text-transform` e `ß` ≡ `SS` batem). As notas ocultas ficam fora dos dois lados por construção. `at` = primeiro índice divergente.

- [ ] **Step 1: Testes que falham**
  - Os 10 livros `corpus/handmade` (`kHandmadeSpineBooks` sem `malformed-*`) em 400×576 e 250×320 → `ok` em todo capítulo; falha mostra ±40 caracteres em volta de `at`.
  - Asserções explícitas: `typography/cap1.xhtml` (listas `<ul>`/`<ol>`) passa sem os marcadores; `cjk/cap1.xhtml` (`<ruby>`) passa sem `rt`; parágrafo `text-transform: uppercase` com `straße` passa.
  - `wide`: `ChapterCheckResult` ganha `textFailures`; `wide_test` com o mini-EPUB → 0.
  - Fuzz do SP5: depois de cada paginação, 20 caracteres visíveis sorteados → `positionAtPoint(centro)` = a posição do caractere.
  - FAIL esperado: `textConserved` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/features/layout/fuzz_test.dart`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `test(reading): conservação do texto de leitura e invariante de geometria`

---

### Task 18: App de exemplo — seleção, cores de destaque e popup de nota

**Modelo sugerido:** sonnet

**Files:**
- Create: `example/lib/features/reader/presentation/selection_menu.dart`, `note_sheet.dart`, `example/lib/features/reader/domain/saved_highlight.dart`
- Modify: `example/lib/features/reader/presentation/reader_page.dart`, `reader_providers.dart`, `example/test/reader_page_test.dart`, `example/README.md`

**Interfaces:**
- Consumes: só `package:galley/galley.dart`.
- Produces:
  - Menu de seleção acima do `anchorRect` (escondido com `isAdjusting`), com Copiar (`Clipboard`), 4 cores de fundo (`0x66FFEB3B`, `0x6681C784`, `0x6664B5F6`, `0x66F06292`) e sublinhado.
  - `highlightsProvider` (`NotifierProvider<List<SavedHighlight>>`, em memória) aplicado em `controller.highlights`.
  - Toque em destaque → folha com "Remover".
  - `NoteTapped` → bottom sheet com `GalleyNoteView` e "Ir para a nota" (`goTo(note.target)`).
  - `InternalLinkTapped` → `goTo`. `ExternalLinkTapped` → `SnackBar` com a URL.
- [ ] **Step 1: Testes que falham**
  - Para cada modo (paginada, lado a lado, rolagem): long-press numa palavra mostra o menu; tocar numa cor cria um destaque (`controller.highlights.length == 1`); tocar nele mostra "Remover".
  - No livro embutido com nota: tocar a chamada abre a folha com `GalleyNoteView`.
  - FAIL esperado: menu não encontrado.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`).
- [ ] **Step 5: Commit** `feat(example): seleção, destaques e popup de nota no leitor de exemplo`

---

### Task 19: Benchmarks da 7a e A/B dos `render/*`

**Modelo sugerido:** sonnet

**Files:**
- Modify: `benchmark/lib/src/suites/reading_suites.dart`, `benchmark/flutter_layout/lib/render_benches.dart`, `benchmark/size/with_galley/lib/main.dart`
- Test: `benchmark/test/suites_reading_test.dart`, `benchmark/flutter_layout/test/render_benches_test.dart`

**Interfaces:**
- Produces:
  - **`reading/notes-detect`:** capítulo sintético com 500 notas (250 `aside` semânticos, 250 `<sup><a>` com link de volta) → `linkPass` + `classifyNote` + `extractNote` de cada chamada. Checksum = nº de notas + soma dos tamanhos extraídos.
  - **App, informativos:**
    - `render/selection-drag`: 60 quadros de arraste de alça; µs por quadro de `positionAt` + `rectsFor` + repintura das camadas; meta < 1 ms.
    - `render/note-open`: do toque na chamada ao fragmento pintado, µs. Isso mede a latência visível da classificação preguiçosa; acima de 100 ms vai para o relatório.
  - **`with_galley`:** usa seleção e `GalleyNoteView`.
- [ ] **Step 1: Testes que falham**
  - `reading/notes-detect` no catálogo, com checksum `500` notas estável em 2 execuções;
  - `render_benches_test` roda `render/selection-drag` com 5 quadros e `render/note-open` uma vez, e devolve as chaves.
  - FAIL esperado: id ausente do catálogo.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: A/B antes da documentação (I6, Decisão do coordenador).** Em `benchmark/`:
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD` (catálogo inteiro);
  - `dart run tool/bench.dart ab --base origin/main --head HEAD`;
  - `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD` (todos os `render/*`);
  - o job `size` local.

  No relatório: tabelas com os deltas, os gates vermelhos com a causa (§8.2a/§8.2d, worker) e o delta de tamanho. **Não** aplicar `perf-regression-accepted`.
- [ ] **Step 5:** PASS (`cd benchmark && dart test -x slow`; `cd benchmark/flutter_layout && flutter test`).
- [ ] **Step 6: Commit** `feat(benchmark): reading/notes-detect, render/selection-drag e render/note-open`

---

### Task 20: Corpus — livro de notas EPUB 2 em arquivo separado

**Modelo sugerido:** sonnet

**Files:**
- Create: `corpus/handmade/notes-epub2/{cap1.xhtml,notas.xhtml,style.css}`, `test/fixtures/layout_snapshot/hm-notes-epub2.txt`
- Modify: `benchmark/lib/src/corpus/handmade.dart` (`_Spec`), `benchmark/lib/src/suites/document_suites.dart` (`kHandmadeSpineBooks`), `test/features/layout/domain/layout_snapshot_test.dart` (`_books`), `test/features/layout/domain/conservation_corpus_test.dart` (`_books`), `test/features/reading/text_conservation_test.dart`, `benchmark/test/corpus/handmade_test.dart`

**Interfaces:**
- Produces:
  - Livro `notes-epub2`: a fixture (d) da Task 5 como livro do corpus. Chamadas `<sup><a href="notas.xhtml#nK">K</a></sup>` em `cap1.xhtml`; as notas em `notas.xhtml` com `↩`.
  - Entra nas listas de livros `hm/*`, de modo que `wide`/conservação/instantâneo o veem. Os ids `*/spine-hm-notes-epub2` são novos (`added`).
- [ ] **Step 1: Testes que falham:** o instantâneo `hm-notes-epub2` ausente; `handmade_test` conta 1 livro a mais; conservação de texto e de elementos verdes nele; nenhuma nota oculta (é EPUB 2, sem semântica).
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Criar e gerar o instantâneo **só** desse livro (`git diff --stat` sem outros `.txt`).
- [ ] **Step 4:** PASS (`flutter test test/features/layout test/features/reading`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `test(corpus): livro de notas EPUB 2 com as notas em arquivo separado`

---

### Task 21: Documentação e verificação final

**Modelo sugerido:** sonnet

**Files:**
- Modify: `docs/PENDENCIAS.md`, `README.md`, `benchmark/README.md`

- [ ] **Step 1: `docs/PENDENCIAS.md`** (junta os textos dos relatórios):
  - **Remover de "Geometria e ganchos do SP7" os itens resolvidos:**
    - U+00AD original;
    - `ß` → `SS`;
    - `(br, 1)`, agora normalizado;
    - bidi/RTL sem teste;
    - intervalo em duas páginas;
    - geometria velha;
    - `pageGeometryOf` sem cache.
  - **Manter, com o motivo:** `inline-block` aninhado por área; faixa da rolagem mais estreita; só translada.
  - **Remover das "Vistas"** o "pegar a página no meio da animação salta para o fim".
  - **Acrescentar:**
    - destaque coberto por `BoxDecorationItem`;
    - seleção e marcação por leitor de tela;
    - nota referida só de outro arquivo fica no fluxo;
    - a classificação de notas no toque: latência medida em `render/note-open`, e os papéis `noteRef` do `ReadingText` são aproximados para a 7b;
    - os agregados da calibração (Task 8);
    - o que as Tasks 2, 6, 7, 9 e 19 registraram de desempenho e tamanho;
    - na "Política de estabilidade da API": `positionAt`/`rectsFor` estáveis; `PageOverlay`/`PageGeometry` `@experimental` até o readlivra provar a forma.
- [ ] **Step 2:** Atualizar README e checklist do benchmark.
  - **`README.md`:**
    - linha do SP7 → `| 7. Recursos de leitura (seleção, marcações, notas, busca, TTS) | 7a concluída; 7b planejada |`;
    - seção "Uso" com `selection`, `highlights`, `NoteTapped` + `GalleyNoteView`;
    - frase da linha 87: só `PageOverlay`/`PageGeometry` seguem `@experimental`.
  - **`benchmark/README.md`, item SP7:**
    - ids da 7a: `reading/worker-open-hm[-base]`, `reading/worker-restyle-hm[-base]`, `reading/text-build-large`, `reading/notes-detect`, `render/selection-drag`, `render/note-open`;
    - `layout/spine-hm-notes` → `-v2`;
    - livro `notes-epub2`;
    - o script `tool/calibrate_notes.dart` (só agregados);
    - checklist de PR: gates; regressão aceita só pelo usuário.
- [ ] **Step 3: Verificação**, todos com saída 0:
  - `dart format --output=none --set-exit-if-changed .`
  - `flutter analyze --fatal-infos`
  - `flutter test --exclude-tags heavy,golden`
  - `flutter test --tags golden`
  - `cd tool/api_surface && dart pub get && dart test`
  - `cd example && flutter analyze --fatal-infos && flutter test`
  - `cd benchmark && dart analyze --fatal-infos && dart test -x slow`
  - `cd benchmark/flutter_layout && flutter test`
- [ ] **Step 4: Commit** `docs(sp7a): pendências, README e checklist do benchmark`

---

## Ordem e paralelismo

Até 3 tasks por onda, em worktrees separados, integradas na ordem do número. Nenhum par de uma onda edita o mesmo arquivo.

| Onda | Tasks (dependências) |
|---|---|
| 1 | 1 (vistas: gestos); 2 (layout: `SourceMap` na página, semântica movida, `request`); 5 (`reading/domain` de links e notas, camadas, códigos) |
| 2 | 3 (medidores, `page_geometry`; depois da 2); 4 (pintor, `galley_page`, rolagem, `paint_fixture`; depois da 1); 6 (`ReadingText`, `reading_suites`, `layout_suites`; depois da 5) |
| 3 | 7 (estilo, instantâneos, `_spineInput`; depois da 5 e da 6, que também mexe em `layout_suites.dart`, então a 7 integra depois); 8 (calibração: `notes.dart`, `benchmark/tool`; depois da 5); 11 (tipos e eventos; depois da 5) |
| 4 | 9 (worker; depois de 6, 7 e 8); 17 (conservação de texto; depois de 2, 6 e 7) |
| 5 | 10 (sessão; depois de 2, 3 e 9); 20 (corpus `notes-epub2`; depois de 17) |
| 6 | 12 (marcações; depois de 4, 10 e 11) |
| 7 | 13 |
| 8 | 14 (depois de 1, 3 e 13) |
| 9 | 15 |
| 10 | 16 |
| 11 | 18 e 19 em paralelo |
| 12 | 21 |

- **Conflitos possíveis:**
  - Na onda 3, a 7 e a 6 tocam `layout_suites.dart` em ondas diferentes, sem choque.
  - Na onda 5, a 20 toca os `_books` dos testes de layout; a 10 só o leitor.
  - `galley_controller.dart`, `reader_session.dart` e `galley_page.dart` são tocados por 10–16, em ondas sequenciais.
  - `lib/galley.dart` só nas Tasks 11 e 16.
- **Revisão:**
  - tasks de opus com revisor opus;
  - 4, 8, 11 e 17 com revisor opus, apesar de sonnet na implementação;
  - 18, 19, 20 e 21 com revisor sonnet.
- **PR da 7a:** registra as mudanças de paginação (`hm-notes`, e o `hm-typography` se a Task 2 mostrou mudança só de fim de linha) e o `-v2`. O rótulo `perf-regression-accepted` só se o usuário decidir.
