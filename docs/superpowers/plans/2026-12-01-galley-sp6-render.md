# Galley SP6 — Render e API pública — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Transformar as páginas do SP5 num leitor utilizável de texto corrido: worker em isolate para documento, estilo e árvore de caixas, agendamento por quadro de ~4 ms, pintura de cada página num `RenderObject` próprio gravada em `ui.Picture`, widget e controller para página única, página dupla e rolagem contínua, preferências, navegação, posição serializável, acessibilidade, ganchos do SP7, app de exemplo e benchmark de render.

**Architecture:** Nova feature `lib/src/features/reader/` em MVVM: `domain` (estado, eventos, posição salva, agendador, estimativa, extensão da rolagem e as interfaces `ChapterSource`/`FrameDriver` — Dart puro, sem `data`), `data` (worker em isolate, `SchedulerFrameDriver`, hifenizadores, imagens, montagem do paginador) e `presentation` (`GalleyController` como view model com um motor interno, `GalleyReader`, vista paginada, sliver de rolagem, `RenderGalleyPage` e pintor). **O layout não guarda cor:** itens e trechos de texto carregam a referência do estilo computado (índice em `StyledDocument.styles`), e o pintor resolve a cor pela paleta do capítulo (`ChapterColors`, por índice de estilo) da geração de cor atual, num parágrafo de pintura justificado montado a partir do medido. Os parágrafos de pintura são montados pelo agendador dentro do orçamento; trocar o tema troca a paleta e remonta por fatias, com o `Picture` antigo na tela até o novo — sem medir nada e sem estourar quadro. O isolate raiz só mede, pagina em fatias e pinta; XML, cascata, árvore de caixas, inflate do zip, SHA-1 e montagem de trie ficam fora dele.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47 (`dart:ui`, `widgets`, `rendering`, `scheduler`, `semantics`); runtime só `xml`, `meta` e `flutter`; `flutter_test` para widget, semântica e goldens; `analyzer` num pacote de ferramenta próprio (`tool/api_surface/`) para a superfície da API; exemplo com `flutter_riverpod` 3 e `go_router`; benchmark no app Linux `benchmark/flutter_layout/` (SP5).

**Spec:** `docs/superpowers/specs/2026-12-01-galley-sp6-render-design.md` (pai: `2026-11-24-galley-arquitetura-design.md`; formato: o plano e o spec do SP5). A §8.14 e a §10 são vinculantes. Revisão do plano: `.superpowers/sdd/2026-12-01-galley-sp6-render/plan-review.md`.

## Global Constraints

- Flutter ≥ 3.47 (mínimo do pubspec), matriz do CI com 3.47.5 e a estável; o contorno do hífen do SP5 continua até o mínimo ser ≥ 3.51.
- `dart:ui` só no isolate raiz (flutter/flutter#30604): medição e pintura lá. XML, cascata, árvore de caixas, `chapterStats`, `layoutStyleHash`, inflate de recursos, SHA-1 e montagem de trie **nunca** no raiz (§8.14.1).
- Sem Riverpod dentro do pacote: estado por `ChangeNotifier`/`ValueListenable`. O exemplo usa Riverpod 3 + go_router.
- `lib/galley.dart` é a única API pública e só a Task 22 o edita. Nenhum tipo interno aparece em assinatura pública (construtores, membros, parâmetros): ganchos de teste e o motor ficam em funções de biblioteca de `lib/src` não exportadas, com `@visibleForTesting`/`@internal` (§5 anti-meta).
- Feature-first + core + MVVM: `lib/src/features/reader/{domain,data,presentation}`. `domain/` de qualquer feature não importa `package:flutter`, `dart:ui`, `data/` nem `presentation/`; as interfaces que o domain consome (`ChapterSource`, `FrameDriver`) moram no domain e as implementações em `data`.
- `dart:ui`/`package:flutter` só em `layout/data/flutter_*`, `reader/data/` e `reader/presentation/`. O `benchmark/` (CLI, `dart compile exe`) não alcança nenhum deles nem `lib/galley.dart`.
- Dependências de runtime do pacote: **só `xml`, `meta` e `flutter`**; o `analyzer` só entra no pacote de ferramenta `tool/api_surface/` (Task 22), nunca no `pubspec` raiz.
- Parágrafos de pintura são montados por fatias do agendador, nunca no `paint`; a troca de tema mantém o `Picture` antigo até o novo ficar pronto.
- Orçamento de **4 ms** por quadro (`kFrameBudgetMicros = 4000`, limitado a 40% do intervalo de quadro da tela); a página atual fica na tela até a alvo ficar pronta; `isRepaginating` só depois de **300 ms** — para `next`, `previous`, `goTo`, `goToSpine` e `goToTocEntry` (§8.14.4).
- Identidade de página interna = **(spine, página local)** (`PageKey`, com a geração da configuração); o número global só existe no estado exibido (`ReaderState.page`, §8.14.3).
- Toque nas bordas: fração padrão **0,28** (`EdgeTapZones(fraction: 0.28)`), desligado com `null`.
- Posição de leitura = `DocumentPosition` (spine, nó em pré-ordem, deslocamento UTF-16) + `href`; JSON `v: 1` (§8.9). O estado sempre traz a posição com `href`.
- Lado a lado: pares **por capítulo**; `rtl` do OPF inverte gestos, transições, bordas e a ordem do par.
- Só `GalleyException` escapa; recuperáveis viram `Diagnostic` (20 por código + resumo). Nada some em silêncio: item que falha na pintura gera `reader.paintFailed`.
- `MeasuredParagraph`, parágrafos de pintura, `ui.Picture` e `ui.Image` têm dono e `dispose`; páginas montadas ficam presas (`BookPaginator.retain`, pelo `PageStore`) enquanto montadas; `dispose` do controller libera tudo.
- Cor: nenhum item do layout carrega cor; a cor sai de `ChapterColors` pelo índice de estilo e pela época de estilo da página.
- `docs/PENDENCIAS.md` só é editado pela Task 26; as outras tasks põem o texto da pendência no relatório delas.
- Goldens com a tag `golden`, gerados e conferidos só no job Linux 3.47.5 do CI, com as fontes de `test/fixtures/fonts/` (`loadRealFonts`).
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português; `dart format`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy,golden` verdes em todo commit; gates do SP2 valem.

## Review Focus

1. **Tamanho de tela degenerado ou mudando no meio do trabalho** (`open` antes de haver tamanho, 0×0, NaN, rotação durante a abertura ou durante um `reconfigure`): nada lança, a página atual continua na tela, a posição se mantém, o estilo do worker acompanha o tamanho novo (`@media`, `vw`) e o leitor termina pronto (Tasks 17 e 18).
2. **Interação mais rápida que o layout** (50 `next()` antes de a página existir, `goTo` longe durante repaginação, três trocas de preferência seguidas, `dispose` no meio do `open`, o ocioso terminando capítulos anteriores durante um arraste): sem exceção, vazamento ou `StateError`, vale o último pedido, a página arrastada é a mesma e cada mudança real gera um `pageChanged` só (Tasks 17 e 18).
3. **Bordas do livro e capítulos vazios** (próxima na última página, anterior na primeira, livro sem página legível, capítulo de 0 páginas no meio, capítulo ímpar no lado a lado, worker que morre): sem `RangeError`, `isFirstPage`/`isLastPage` corretos, o arraste resiste e volta, worker morto duas vezes → `ReaderFailed` (Tasks 13, 17 e 18).
4. **Posição salva que não casa** (outro livro, JSON de outra versão, tipos errados, números negativos ou enormes, nó além do capítulo): início do capítulo mais próximo com `reader.positionMismatch`, ou `InvalidPositionException` no JSON malformado (Tasks 5 e 17).
5. **Imagem ou parágrafo hostil na pintura** (bytes corrompidos, 10000×10000, AVIF sem gancho, gancho lento, parágrafo descartado, índice inválido): espaço reservado, um diagnóstico por caminho ou página, sem tela vermelha, cache dentro do teto (Tasks 8, 14 e 15).

---

## Estrutura de arquivos

```
lib/src/engine.dart                                   # barril interno puro para o benchmark (Task 1)
lib/src/features/container/domain/epub_origin.dart    # origem do livro para o worker (Task 3)
lib/src/features/style/domain/preference_validation.dart  # NaN/∞ com diagnóstico (Task 4)
lib/src/features/layout/domain/chapter_colors.dart    # paleta do capítulo por elemento (Task 2)
lib/src/features/layout/domain/page_geometry.dart     # positionAtPoint, rectsForRange (Task 9)
lib/src/features/reader/
  domain/chapter_source.dart      # ChapterSource, ChapterPriority, RestyleKind (Task 13)
  domain/frame_driver.dart        # FrameDriver, FrameWork, kFrameBudgetMicros (Task 16)
  domain/document_languages.dart  # idiomas de um documento (Task 6)
  domain/saved_position.dart      # resolveSavedPosition (Task 5)
  domain/reader_state.dart        # ReaderState, ReaderStatus, eventos (Task 17)
  domain/galley_layout.dart       # GalleyLayout → LayoutConfig (Task 17)
  domain/layout_scheduler.dart    # fatias por quadro sobre o paginador (Task 16)
  domain/estimate_job.dart        # estatísticas → setEstimates (Task 16)
  domain/scroll_extent.dart       # ScrollExtentModel (Task 19)
  domain/page_semantics.dart      # texto de leitura da página (Task 21)
  data/chapter_pipeline.dart      # documento + estilo + caixas por capítulo (Task 13)
  data/isolate_chapter_source.dart  # worker de longa duração (Task 13)
  data/hyphenator_pool.dart       # tries montadas em isolate (Task 6)
  data/image_cache.dart           # GalleyImageDecoder, DecodedImageCache (Task 8)
  data/scheduler_frame_driver.dart  # SchedulerFrameDriver (Task 16)
  data/paginator_factory.dart     # buildPaginator, chapterProviderOver (Task 16)
  presentation/painting/page_painter.dart   # paintPage, PagePaintParagraphsBuilder (Task 14)
  presentation/page/galley_page.dart        # PageKey, PageSnapshot, PagePictureCache, RenderGalleyPage, PageOverlay (Task 15)
  presentation/page_store.dart              # retenção, paletas, parágrafos de pintura por fatias (Task 17)
  presentation/reader_session.dart          # estado, navegação, eventos em PageKey (Task 17)
  presentation/reader_engine.dart           # fachada interna para os widgets (Task 17)
  presentation/galley_controller.dart       # view model público (Task 17)
  presentation/page_transition.dart         # PageTransition, slide/fade/none (Task 18)
  presentation/galley_paged_view.dart       # swipe, bordas, RTL, lado a lado (Task 18)
  presentation/galley_reader.dart           # widget público (Task 18; ramo de rolagem na 19)
  presentation/scroll/galley_scroll_view.dart  # RenderGalleyScrollSliver (Task 19)
test/support/fake_frame_driver.dart, test/support/reader_fixture.dart  # Tasks 16/17
test/features/reader/goldens/                 # goldens (Task 14)
example/lib/{app,features/library,features/reader}/  # leitor de exemplo (Task 23)
benchmark/flutter_layout/lib/render_benches.dart     # FPS/jank, RSS, abertura, recepção, troca de tema (Task 24)
tool/api_surface/                                    # pacote de ferramenta: superfície da API com analyzer (Task 22)
```

**Convenções de teste.** Controller e widgets usam `FakeTextMeasurer` + `FakeClock(microsPerChar)` + `FakeFrameDriver` + `InProcessChapterSource` (mesmo código do worker, sem isolate), injetados pelo construtor de teste `debugGalleyController` (Task 17), sobre livros do `buildEpub` (`test/support/reader_fixture.dart`: `Future<EpubBook> readerBook({int chapters = 3, int linesPerChapter = 100, String css = '', Map<String, Object> extra = const {}})` com `wordsForLines`), página 448×624 e margens 24 do SP5 (30 linhas por página). Com o medidor falso o pintor não desenha texto (só `FlutterMeasuredParagraph` tem métricas que o parágrafo de pintura reproduz); goldens e testes de tinta usam `FlutterTextMeasurer` + `loadRealFonts()`.

---

### Task 1: Fronteira puro/Flutter, códigos e exceções do leitor

**Modelo sugerido:** sonnet · **Onda A0** (sozinha, antes de todas: cria os códigos e exceções que as Tasks 4, 5, 13, 14 e 17 consomem)

**Files:**
- Create: `lib/src/engine.dart`, `test/architecture/layering_test.dart`
- Modify: todo arquivo de `benchmark/lib`, `benchmark/bin`, `benchmark/tool` e `benchmark/test` que importa `package:galley/galley.dart` (inclusive `benchmark/lib/src/modes/wide_paginate.dart`); `lib/src/core/diagnostics/diagnostic_codes.dart`; `lib/src/core/errors/galley_exception.dart`; `benchmark/test/suites_layout_test.dart`
- Test: `test/architecture/layering_test.dart`, `benchmark/test/suites_layout_test.dart`

**Interfaces:**
- Produces:
  - `lib/src/engine.dart`: reexporta, com os mesmos `show`, tudo o que `lib/galley.dart` exporta hoje, mais o que o benchmark usa de `lib/src` (o implementador lista pelos imports). Interno; existe para o `benchmark/` compilar com `dart compile exe` depois que `galley.dart` exportar widgets.
  - `DiagnosticCodes` (todos os do SP6 aqui): `readerInvalidPreference = 'reader.invalidPreference'` (warning), `readerPositionMismatch = 'reader.positionMismatch'` (warning), `readerWorkerRestarted = 'reader.workerRestarted'` (warning), `readerWorkerFailed = 'reader.workerFailed'` (error), `readerPaintFailed = 'reader.paintFailed'` (error), `readerJustifyFallback = 'reader.justifyFallback'` (info: parágrafo justificado pintado alinhado ao início porque as quebras do parágrafo de pintura divergiram).
  - `GalleyException`: `final class WorkerFailedException extends GalleyException { WorkerFailedException(String message, {this.fatal = true}); final bool fatal; }` (`fatal: false` = só o capítulo em execução caiu com o worker) e `final class InvalidPositionException extends GalleyException`, com mensagens em pt-BR como as irmãs.

- [ ] **Step 1: Testes que falham**
  - `layering_test.dart`: nenhum arquivo em `lib/src/features/*/domain/` importa `package:flutter/`, `dart:ui`, nem um arquivo de `data/` ou `presentation/`; `dart:ui`/`package:flutter` só aparecem em `layout/data/flutter_*.dart`, `reader/data/**`, `reader/presentation/**` e `lib/galley.dart`; o fecho transitivo dos imports de `lib/src/engine.dart` (percorrido pelo teste) não contém `dart:ui`, `package:flutter/` nem `features/reader/`.
  - `suites_layout_test.dart` ganha: nenhum arquivo do `benchmark/` (fora `benchmark/flutter_layout/` e `benchmark/size/`) importa `package:galley/galley.dart`, `package:flutter/`, `dart:ui` ou `features/reader/`.
  - `DiagnosticCodes` novos com os valores acima; `WorkerFailedException('x') is GalleyException` e `fatal` padrão `true`.
- [ ] **Step 2:** FAIL (`flutter test test/architecture`; `cd benchmark && dart test test/suites_layout_test.dart`).
- [ ] **Step 3:** Criar `engine.dart`, trocar os imports do benchmark, acrescentar códigos e exceções.
- [ ] **Step 4:** PASS (`flutter test test/architecture`; `cd benchmark && dart test -x slow && dart compile exe bin/bench_runner.dart -o /tmp/bench_runner`).
- [ ] **Step 5: Commit** `chore(sp6): benchmark sem galley.dart, regra de camadas e códigos e exceções do leitor`

---

### Task 2: SP5 — itens de pintura com referência de estilo e paleta do capítulo

**Modelo sugerido:** opus · **Onda A** (depois da 1)

**Files:**
- Create: `lib/src/features/layout/domain/chapter_colors.dart`
- Modify: `lib/src/features/layout/domain/paint_items.dart`, `text_measurer.dart`, `fake_text_measurer.dart`, `block_layout.dart`, `inline_paragraph.dart`, `table_layout.dart`, `conservation.dart`, `book_paginator.dart` (`_strips`, `_Owned`, `_FlowMeasurer`, `_blankPage`), `lib/src/features/layout/data/flutter_text_measurer.dart`; **todos os implementadores de `MeasuredParagraph`/`TextMeasurer`**: `test/support/counting_measurer.dart`, `test/support/conservation.dart`, `test/features/layout/domain/line_layout_test.dart` (`_Tracked`), `test/features/layout/domain/reading_modes_test.dart` (`_Tracked`, `_Frozen`), `test/features/layout/domain/book_paginator_test.dart`, `benchmark/lib/src/modes/wide_paginate.dart` (`_Frozen`; a Task 1 já trocou o import dele), `benchmark/test/modes/wide_test.dart`
- Test: `test/features/layout/domain/paint_data_test.dart`, `test/features/layout/domain/chapter_colors_test.dart`, `test/features/layout/data/flutter_text_measurer_test.dart`

**Interfaces:**
- Consumes: `StyledDocument` (`styles`, `elementStyles`, `pseudoStyleOf`, `pageBackground`), `PropertyId`, `PseudoElement` (SP4); `FontContext`, `TextStyleSpec` (SP5).
- Produces — **nenhum item de pintura, trecho de texto ou `PageContent` carrega cor** (N2, opção (b): "sem cor" literal; a cor não muda nenhuma métrica, já está fora de `layoutHash` e de `kLayoutProperties`, então cache e `ChapterLayoutKey` não mudam):
  - **Referência de estilo** (`styleRef`) = índice em `StyledDocument.styles` do estilo **computado** que dá a cor (N1): o do elemento, o de `::before`/`::after`/`::first-letter`/`::first-line` (`pseudoStyleOf`) ou o do marcador; −1 = sem estilo (layout simples) → cor padrão do tema.
  - `TextStyleSpec`: sai o campo `color`; entra `int styleRef = -1` (em `==`/`hashCode`, fora de `layoutHash`). O medidor real monta o parágrafo de medição na cor padrão (irrelevante para métricas). `decorationLines`/`decorationStyle` ficam; a cor da decoração vem do `styleRef`.
  - `ListMarkerItem(String text, int style, double x, double baseline, {required TextStyleSpec textStyle})` — `style` já é um índice de estilo; `textStyle.styleRef == style`.
  - `BorderSide(double width, int style, {int styleRef = -1})` — sai `color`; `styleRef` = estilo dono da cor do lado (o do bloco; nas bordas colapsadas, o da célula ou tabela vencedora).
  - `BoxDecorationItem(LayoutRect rect, bool hasBackground, List<BorderSide> sides, List<double> radii, {required int node, required int styleRef})` — sai a cor do fundo; `hasBackground` = fundo com alfa > 0 no layout.
  - `PageContent`: sai `background`; entra `int styleEpoch` (identidade do `StyledDocument` com que a página foi posta — vem de `ChapterInput.styleEpoch`, Task 10; páginas de um capítulo postas com estilos diferentes têm épocas diferentes).
  - `ImageItem(String path, LayoutRect rect, int objectFit, {String? alt})`.
  - `PositionSpan(LayoutRect rect, int node, int start, int end, {int paragraph = -1, int textStart = -1})` — `paragraph` indexa `PageContent.paragraphs` (−1 em imagem); `textStart` = deslocamento no texto do parágrafo que corresponde a `start`.
  - `MeasuredParagraph` ganha `ParagraphSpec get spec`, `int offsetAt(double x, double y)` (como `getPositionForOffset`) e `List<LayoutRect> boxesFor(int start, int end)` (como `getBoxesForRange`). O falso pela grade dele; `_Owned`, `_FlowMeasurer` e os de teste/benchmark delegam.
  - `final class ChapterColors { factory ChapterColors.of(StyledDocument s); factory ChapterColors.remap(StyledDocument layoutStyles, StyledDocument current); int textColor(int styleRef); int decorationColor(int styleRef); int? background(int styleRef); int borderColor(int styleRef, int side); int? get pageBackground; }` — tabela **por índice de estilo** (`color`, `background-color`, 4 bordas com `currentcolor` resolvido, `text-decoration-color`) em arranjos tipados, transferível. `of` = cores do próprio documento. `remap` dá, **no espaço de índices de `layoutStyles`**, as cores de `current` (o mesmo capítulo restilizado): para cada estilo de `layoutStyles`, um representante — o primeiro elemento em pré-ordem com aquele estilo ou, se nenhum, o primeiro (elemento, pseudo) das tabelas de pseudo-elementos — e a cor do estilo desse representante em `current` (o `StyleInterner` pode renumerar estilos quando o tema funde cores). `styleRef` −1 ou fora da tabela → preto / transparente (o pintor usa o tema).
  - `@visibleForTesting final class StyleRepresentatives { factory StyleRepresentatives.of(StyledDocument s); }` (o que `remap` usa; o worker guarda isso por época, Task 13).
  - **Conservação** (`conservation.dart`, `test/support/conservation.dart`): onde comparava ARGB de fundo e de borda, passa a resolver pela `ChapterColors.of(styled)` do capítulo (`background(item.styleRef)` contra o `background-color` calculado do nó, `borderColor(side.styleRef, lado)` contra a borda calculada) — mesma checagem, por outro caminho.
- Limitação (relatório → Task 26): `BoxDecorationItem` só existe para caixa com fundo ou borda no layout; um tema não cria fundo de caixa (os temas do SP4 não mexem nisso).

- [ ] **Step 1: Testes que falham** (`styledChapter`, medidor falso salvo indicação)
  - `<p style="color:#f00">a<em style="color:#00f">b</em></p>` → `ChapterColors.of(styled).textColor(run.style.styleRef)` dá vermelho e azul.
  - N1, cada caso com tema claro e escuro (`ReaderPreferences(theme:)`) e conferindo `ChapterColors.remap(claro, escuro)` nos `styleRef` da página do claro: `p::before{content:"«";color:red}` → o trecho `«` com vermelho, e no escuro a cor que o tema dá a ele; `p::first-line{color:gray}` → os trechos da linha 0 com cinza, os da linha 1 com a cor do `p`; `li::marker`/`li{color:#f00}` → `ListMarkerItem.textStyle.styleRef` com a cor certa nos dois temas.
  - `<div style="color:blue;border:1px solid">x</div>` → `borderColor(sides[i].styleRef, i) == 0xFF0000FF` (currentcolor); borda colapsada com cor da célula → `styleRef` da célula.
  - N2: o mesmo capítulo com tema claro e escuro dá `PageContent`s iguais item a item — geometria, textos, `TextStyleSpec` sem cor — com os `styleRef` comparados pelo representante (`StyleRepresentatives`: o mesmo nó/pseudo nos dois temas); nenhum item tem campo de cor.
  - `<img src="a.png" alt="Mapa">` legível → `ImageItem.alt == 'Mapa'`. `wordsForLines(3)`: `PositionSpan` da linha 1 com `paragraph` válido e `textStart == 50`; de imagem, `paragraph == -1`.
  - Falso: `offsetAt(9, 1) == 1`, `offsetAt(9, 20) == 51` em `wordsForLines(2)`; `boxesFor(0, 4) == [LayoutRect(0, 0, 32, 19.2)]`. Real (`loadRealFonts`): iguais a `getPositionForOffset`/`getBoxesForRange`.
  - Conservação continua reprovando um fundo de cor errada (teste com `ChapterColors` adulterada).
  - Fuzz do SP5: o número de linhas por página não muda com o `styleRef` no `==` (trechos vizinhos de mesma fonte e cores diferentes deixam de se fundir).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout`, inclusive conservação e fuzz; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `feat(layout): itens de pintura sem cor, referência ao estilo computado e paleta do capítulo`

---

### Task 3: Container — origem do livro para o worker

**Modelo sugerido:** sonnet · **Onda A**

**Files:**
- Create: `lib/src/features/container/domain/epub_origin.dart`
- Modify: `lib/src/features/container/domain/epub_book.dart`
- Test: `test/features/container/epub_origin_test.dart`

**Interfaces:**
- Produces:
  - `sealed class EpubOrigin`; `final class EpubFileOrigin extends EpubOrigin { const EpubFileOrigin(this.path); final String path; }`; `final class EpubBytesOrigin extends EpubOrigin { const EpubBytesOrigin(this.bytes); final Uint8List bytes; }`.
  - `EpubBook`: `@internal EpubOrigin? get origin` (por `open` e `fromBytes`; `null` em `fromSource`) e `@internal Future<Uint8List> readAllBytes()` (lê a `ByteSource` inteira; livro fechado → `BookClosedException`).

- [ ] **Step 1: Testes que falham:** `open(arquivo)` → `EpubFileOrigin(path)`; `fromBytes(b)` → `EpubBytesOrigin` com `identical(bytes, b)`; `fromSource` → `null` e `readAllBytes()` igual aos bytes; depois de `close` → `BookClosedException`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/container`).
- [ ] **Step 5: Commit** `feat(container): origem do livro (caminho ou bytes) para o worker`

---

### Task 4: Preferências — igualdade, cópia tipada, diferença só de cor e validação

**Modelo sugerido:** sonnet · **Onda A** (depois da 1)

**Files:**
- Create: `lib/src/features/style/domain/preference_validation.dart`
- Modify: `lib/src/features/style/domain/reader_preferences.dart`
- Test: `test/features/style/domain/reader_preferences_test.dart`

**Interfaces:**
- Consumes: `DiagnosticCodes.readerInvalidPreference` (Task 1).
- Produces:
  - `ReaderPreferences`: `operator ==`/`hashCode` (`genericFamilies` por conteúdo).
  - `enum ReaderPreferenceField { fontFamily, fontSize, lineHeight, paragraphSpacing, textIndent, textAlign, hyphenation, wordSpacing, letterSpacing, theme }` e `ReaderPreferences copyWith({Preference<String>? fontFamily, bool? preserveHeadingFonts, Preference<double>? fontSize, …, Preference<ReaderTheme>? theme, Map<String, String>? genericFamilies, Set<ReaderPreferenceField> clear = const {}})` — tipado; `clear` limpa campos.
  - `bool ReaderPreferences.onlyColorsDiffer(ReaderPreferences other)` — `true` se a única diferença é `theme`.
  - `ReaderPreferences sanitizePreferences(ReaderPreferences p, DiagnosticSink sink)` — `double` não finito, e `fontSize`/`lineHeight` ≤ 0, viram `null` com um `reader.invalidPreference` por campo (mensagem com o nome do campo).
- Pendência resolvida (relatório → Task 26): SP4 "Sem diagnóstico para preferências não finitas".

- [ ] **Step 1: Testes que falham:** instâncias iguais com mapas distintos de mesmo conteúdo são `==` e têm o mesmo `hashCode`; `copyWith(clear: {ReaderPreferenceField.fontSize})` limpa só `fontSize`; `copyWith(lineHeight: Preference(1.5))` muda só ela; `onlyColorsDiffer`: claro × escuro → `true`, tema + `fontSize` → `false`, iguais → `false`; `sanitizePreferences` com `fontSize` NaN e `letterSpacing` ∞ → ambos `null`, 2 diagnósticos, `lineHeight` válido mantido.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/style`).
- [ ] **Step 5: Commit** `feat(style): igualdade, cópia tipada e validação das preferências do leitor`

---

### Task 5: Posição de leitura em JSON e resolução da posição salva

**Modelo sugerido:** sonnet · **Onda A** (depois da 1)

**Files:**
- Create: `lib/src/features/reader/domain/saved_position.dart`
- Modify: `lib/src/features/layout/domain/document_position.dart`
- Test: `test/features/layout/domain/document_position_json_test.dart`, `test/features/reader/domain/saved_position_test.dart`

**Interfaces:**
- Consumes: `InvalidPositionException`, `DiagnosticCodes.readerPositionMismatch` (Task 1).
- Produces:
  - `DocumentPosition(int spineIndex, int node, int offset, {String? href})` — `href` **fora** de `==`, `hashCode` e `compareTo`; `DocumentPosition withHref(String? href)`.
  - `static const int jsonVersion = 1`; `Map<String, Object?> toJson()` → `{'v': 1, 'spine': s, 'href': h, 'node': n, 'offset': o}`; `static DocumentPosition fromJson(Object? json)` — mapa com `v == 1`, inteiros ≥ 0 em `spine`/`node`/`offset`, `href` `String` ou ausente; senão `InvalidPositionException`.
  - `({DocumentPosition position, bool exact}) resolveSavedPosition(DocumentPosition saved, List<String> spineHrefs, {DiagnosticSink? sink})` (§8.14.9): `href` achado → aquele índice com nó e deslocamento; `href` ausente no livro → índice limitado, `(i, 0, 0)` e `reader.positionMismatch`; sem `href` → índice limitado; spine vazio → `(0, 0, 0)`. O resultado leva o `href` do item escolhido. Nó além do capítulo: Task 17.

- [ ] **Step 1: Testes que falham**
  - Ida e volta por `jsonEncode`/`jsonDecode` com e sem `href`; `DocumentPosition(1, 2, 3, href: 'a') == DocumentPosition(1, 2, 3)`.
  - `fromJson`: `{'v': 2, …}`, `'node': -1`, `'spine': '1'`, `'offset': 1.5`, `null`, `[]` → `InvalidPositionException`.
  - `resolveSavedPosition` com spine `['a.xhtml', 'b.xhtml', 'c.xhtml']`: salvo `(0, 9, 4, href: 'b.xhtml')` → `(1, 9, 4, href: 'b.xhtml')`, sem diagnóstico; `href: 'x.xhtml'` com índice 7 → `(2, 0, 0)` e 1 `reader.positionMismatch`; sem `href`, índice −3 → `(0, 9, 4)`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): posição de leitura em JSON versionado e resolução da posição salva`

---

### Task 6: Hifenizadores fora do quadro

**Modelo sugerido:** sonnet · **Onda A**

**Files:**
- Create: `lib/src/features/reader/data/hyphenator_pool.dart`, `lib/src/features/reader/domain/document_languages.dart`
- Modify: `lib/src/features/layout/data/hyphenation/hyphenation_catalog.dart`
- Test: `test/features/reader/data/hyphenator_pool_test.dart`, `test/features/reader/domain/document_languages_test.dart`

**Interfaces:**
- Produces:
  - `HyphenationCatalog.buildForKey(String key)` (o `_build` atual, público) e `HyphenationCatalog.adopt(String key, Hyphenator h)`.
  - `final class HyphenatorPool { HyphenatorPool({Future<Hyphenator?> Function(String key)? build}); Future<void> ensure(Iterable<String> languageTags); Hyphenator? lookup(String tag); int get syncBuilds; }` — `build` padrão `Isolate.run(() => HyphenationCatalog.buildForKey(key))` (volta pelo `Isolate.exit`); cache por processo, adotado no catálogo; `lookup` de chave conhecida e não montada monta na hora (rede de segurança) e conta `syncBuilds`.
  - `Set<String> documentLanguages(ParsedDocument d, {String? bookLanguage})` — `lang`/`xml:lang` de todos os elementos, o do `<html>` e `bookLanguage`, sem vazios.
- Pendências resolvidas com a Task 16 (relatório → Task 26): SP6 "Hifenizadores ao paginador", SP5 "Montagem do hifenizador dentro de um passo".

- [ ] **Step 1: Testes que falham**
  - `ensure(['de-CH', 'de-1901'])` com `build` que conta → 1 montagem; `lookup('de')` devolve o mesmo objeto; `syncBuilds == 0`.
  - `build` padrão: depois de `ensure(['de'])`, `LiangHyphenator.buildSteps` do isolate do teste não mudou e `lookup('de').breakpoints('Silbentrennung')` é igual ao do catálogo local.
  - `lookup('it')` → `null`; `lookup('pt')` sem `ensure` → monta e `syncBuilds == 1`.
  - `documentLanguages` de `<html lang="pt"><p xml:lang="en">a</p><p lang="">b</p></html>` com `bookLanguage: 'fr'` → `{'pt', 'en', 'fr'}`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): hifenizadores montados em isolate e reaproveitados no processo`

---

### Task 7: Fontes do livro registradas uma vez por processo, por hash

**Modelo sugerido:** sonnet · **Onda A**

**Files:**
- Modify: `lib/src/features/layout/domain/font_registry.dart`
- Test: `test/features/layout/domain/font_registry_test.dart`

**Interfaces:**
- Produces:
  - `final class FontLoadCache { bool contains(String family, String digest); void add(String family, String digest); static final FontLoadCache process; }` — chave (família interna, SHA-1 hex dos bytes).
  - `FontRegistry(FontLoader loader, ResourceBytes read, {DiagnosticSink? sink, FontLoadCache? cache, Future<String?> Function(String path)? digest})` — com `cache` e `digest`: pede o `digest` **antes** de ler; (família, digest) no cache → nem lê nem carrega; carga bem-sucedida entra no cache. Sem `digest`, SHA-1 dos bytes lidos. O worker (Task 13) fornece o `digest`.
- Pendência resolvida (relatório → Task 26): SP6 "Fontes registradas no motor nunca saem".

- [ ] **Step 1: Testes que falham** (carregador falso): dois registros com o mesmo cache e o mesmo livro → `load` 1 vez e, no segundo, `read` 0 vezes; mesma família com bytes diferentes (regular e negrito) → 2 cargas; carga `false` não entra no cache; sem `cache`, testes atuais passam.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): fontes do livro registradas uma vez por processo, por hash dos bytes`

---

### Task 8: Imagens — decodificação no tamanho de destino, gancho do app e cache

**Modelo sugerido:** sonnet · **Onda A**

**Files:**
- Create: `lib/src/features/reader/data/image_cache.dart`
- Test: `test/features/reader/data/image_cache_test.dart`

**Interfaces:**
- Consumes: `ResourceBytes` (SP5), `DiagnosticCodes.layoutImageUnreadable`/`layoutUnsupported`.
- Produces:
  - `abstract interface class GalleyImageDecoder { bool handles(String? mediaType); Future<ui.Image?> decode(Uint8List bytes, {required String path, String? mediaType, required int targetWidth, required int targetHeight}); }` — público (Task 22). Só tipos com `handles` vão ao gancho (AVIF no readlivra); os outros vão direto ao Flutter, sem atraso de um gancho lento.
  - `const int kImageCacheMaxBytes = 64 * 1024 * 1024;` (inicial; Task 25 mede) e `const int kMaxDecodeSide = 4096;`
  - `final class DecodedImageCache { DecodedImageCache({required ResourceBytes read, GalleyImageDecoder? decoder, String? Function(String path)? mediaTypeOf, DiagnosticSink? sink, int maxBytes = kImageCacheMaxBytes}); ui.Image? lookup(String path, int width, int height); Future<ui.Image?> request(String path, int width, int height); Stream<String> get arrivals; int get bytes; void clear(); void dispose(); }` — chave (caminho, px físicos, lado ≤ `kMaxDecodeSide` com a proporção); padrão `ui.instantiateImageCodec(bytes, targetWidth:, targetHeight:)`; gancho que lança ou devolve `null` → Flutter tenta; LRU por bytes (`w × h × 4`) com `dispose` do despejado; pedidos iguais compartilham o `Future`; falha → `null` e `layout.imageUnreadable` uma vez por caminho; SVG → `null` e `layout.unsupported` uma vez, sem decodificar (§8.8); `arrivals` emite o caminho de cada imagem que entrou. Imagem despejada continua viva dentro dos `Picture` que a desenharam (limitado pelo teto de `Picture`, Task 15).

- [ ] **Step 1: Testes que falham** (codec real; PNGs montados no teste)
  - PNG 2×2 pedido em 1×1 → `ui.Image` 1×1; `lookup` depois devolve a mesma.
  - Gancho com `handles('image/avif')` que devolve 3×3 → usada; PNG não chega ao gancho (contador 0); gancho que lança para AVIF → Flutter tenta, falha, 1 `layout.imageUnreadable`.
  - Bytes corrompidos pedidos 2 vezes → `null` e 1 diagnóstico.
  - Teto 10 MB e 3 imagens de 4 MB → a primeira despejada e descartada, `bytes ≤ 10 MB`.
  - Dois `request` simultâneos da mesma chave → `read` 1 vez. SVG → `null`, 1 `layout.unsupported`.
  - Review Focus 5: cabeçalho 10000×10000 pedido inteiro → lado ≤ 4096; `dispose()` com pedido em andamento → o resultado tardio é descartado, sem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): imagens decodificadas no tamanho de destino, gancho do app por tipo e cache LRU`

---

### Task 9: Geometria da página — posição sob um ponto e caixas de um intervalo

**Modelo sugerido:** opus · **Onda B** (depois da 2)

**Files:**
- Create: `lib/src/features/layout/domain/page_geometry.dart`
- Test: `test/features/layout/domain/page_geometry_test.dart`

**Interfaces:**
- Consumes: `PositionSpan.paragraph`/`textStart`, `MeasuredParagraph.spec`/`offsetAt`/`boxesFor` (Task 2).
- Produces (coordenadas da página; itens deslocados por `(clip.left, clip.top)`):
  - `DocumentPosition? positionAtPoint(PageContent page, double x, double y)` — o trecho cuja caixa contém o ponto (senão o da linha mais próxima na vertical e, nela, o mais próximo na horizontal); em texto, `offsetAt` convertido para o nó a partir de `textStart`, pulando U+00AD e U+FFFC de `spec.text`; imagem → `(nó, 0)`; sem trechos → `null`; `spineIndex` de `page.start`.
  - `List<LayoutRect> rectsForRange(PageContent page, DocumentPosition start, DocumentPosition end)` — trechos inteiros → a caixa; parciais → `boxesFor` do intervalo convertido; vazio fora da página.
- Limitação (relatório → Task 26): U+00AD original (`hyphens: manual`) contado como inserido; `@experimental` (§8.11).

- [ ] **Step 1: Testes que falham** (medidor falso, `wordsForLines(3)`)
  - Ponto no meio da 2ª palavra da linha 1 → `(spine, nóDoTexto, 55)` ±1; à esquerda da margem na linha 2 → offset 100; abaixo do texto → fim da última linha.
  - `rectsForRange((nó, 10), (nó, 60))` → linha 0 de x 80 a 392 e linha 1 de 0 a 80 (mais a margem 24).
  - Parágrafo `hyphens:auto` pt: ida e volta `positionAtPoint` ↔ `rectsForRange` no mesmo deslocamento do nó.
  - Imagem: ponto dentro → `(nó do img, 0)`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): posição sob um ponto e caixas de um intervalo na página`

---

### Task 10: SP5 — pares por capítulo, extensão da rolagem, resumo e entrada pré-montada

**Modelo sugerido:** sonnet · **Onda B** (depois da 2). Cadeia 10 → 11 → 12 no `book_paginator.dart`.

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`, `lib/src/features/layout/domain/page_index.dart`
- Test: `test/features/layout/domain/reading_modes_test.dart`, `test/features/layout/domain/book_paginator_test.dart`

**Interfaces:**
- Produces:
  - `Spread BookPaginator.spreadOf(int page)` (§8.14.3) — pares pela página **local**: local par abre a vista, a seguinte do mesmo capítulo fecha; capítulo ímpar termina com o outro lado `null`; `rtl` espelha. O par de uma página nunca muda.
  - `final class ChapterSummary { const ChapterSummary({required int styleHash, required int nodeCount, required PageMargins? pageMargins, required double rootFontSize}); factory ChapterSummary.of(ChapterInput input); }`; `typedef ChapterSummaryProvider = Future<ChapterSummary> Function(int spineIndex);` — substitui o `_Known`.
  - `ChapterInput({required ParsedDocument document, required StyledDocument styled, BoxTree? boxes, ChapterSummary? summary, ChapterColors? colors, int styleEpoch = 0})` — com `boxes`/`summary` prontos (o worker manda), o paginador **não** chama `buildBoxTree` nem `layoutStyleHash` no raiz; sem eles, calcula como hoje. `colors` é a paleta do próprio `styled` (vai junto, sem segunda ida ao worker); `styleEpoch` identifica esse `StyledDocument` e é copiada para `PageContent.styleEpoch` (Task 2) de toda página posta com ele.
  - `int? nodeCountOf(int spine)`; `double? scrollExtentOf(int spine)` (rolagem: altura exata da faixa do capítulo, margens e `kScrollChapterGap` incluídos; `null` antes de completar; 0 sem páginas); `double scrollStripHeightOf(int page)`.
  - `int estimatedPageNumberOf(int page)` — páginas para exibir antes do capítulo (mesma conta de `estimatedTotalPages`) + página local.

- [ ] **Step 1: Testes que falham**
  - Capítulos de 3, 2 e 5 páginas, `ltr`: `spreadOf(2) == (2, null)`, `spreadOf(3) == (3, 4)`, `spreadOf(5) == (5, 6)`; `rtl`: `spreadOf(3) == (left: 4, right: 3)`; paginação incremental não muda o par de nenhuma página existente.
  - `styleEpoch` 7 na entrada → todas as páginas do capítulo com `styleEpoch == 7`.
  - `ChapterInput` com `boxes` e `summary` pré-montados → `buildBoxTree` e `layoutStyleHash` não chamados (contadores `@visibleForTesting`) e as páginas iguais às sem eles.
  - `scroll`, capítulos de 100 e 45 linhas: `scrollExtentOf(0)` igual à altura do capítulo 0 do teste atual; última faixa = resto; capítulo vazio → 0. `nodeCountOf` igual a `tree.nodeCount` depois de carregado.
  - Estimativas `[10, 10, 10]`, capítulo 0 com 12 páginas → primeira página do capítulo 1 tem `estimatedPageNumberOf == 12`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar (testes antigos de pares globais atualizados). **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): pares por capítulo, extensão da rolagem e capítulo com caixas e resumo pré-montados`

---

### Task 11: SP5 — `reconfigure` e `page(n)` fatiados, páginas retidas

**Modelo sugerido:** opus · **Depois da 10**

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`, `memory_window.dart`; chamadores de `reconfigure`/`page` em `test/`, `benchmark/lib/src/suites/layout_suites.dart`, `benchmark/flutter_layout/lib/`
- Test: `test/features/layout/domain/sliced_paginator_test.dart`

**Interfaces:**
- Consumes: `ChapterSummary`, `ChapterSummaryProvider` (Task 10).
- Produces (§8.14.4):
  - `BookPaginator({…, ChapterSummaryProvider? summaries})` — com provedor novo, o `reconfigure` pede **resumos** dos itens antes do de `keep`.
  - `Future<void> reconfigure({LayoutConfig? config, ChapterProvider? provider, required DocumentPosition keep})` — zera, restaura do cache, ajusta `keep` (Revisão 4) e mira nele; **não mede**. A página sai pelos `step(target: keep)` seguintes.
  - `@visibleForTesting Future<int> reconfigureNow({…})` — comportamento antigo, para testes e benchmark.
  - `PageContent? pageIfReady(int n)` e `Future<PageContent?> preparePage(int n, {int budgetMicros = 4000})` (refaz dentro do orçamento; `null` enquanto não). `page(n)` continua, sem orçamento.
  - `void retain(Object owner, PageContent? page)` — prende a página para `owner` (sobre `MemoryWindow.pin`): os parágrafos dela não recebem `dispose` por `step`, `preparePage`, `reconfigure`, `recolor` nem `clear` até `retain(owner, null)` (resolve a pendência "`page(n)` pode devolver parágrafos que um `step` posterior descarta").
  - `const double kBudgetSafetyFraction = 0.9;` — `step` e `preparePage` param quando a previsão da próxima unidade passa de 90% do orçamento.

- [ ] **Step 1: Testes que falham** (`FakeClock`, `FakeTextMeasurer(microsPerChar: 1)`, 5 capítulos de 300 linhas)
  - Depois de `await reconfigure(config: fonte 24, keep: p)` com cache vazio, `layoutCalls` igual; `step(target: p, budgetMicros: 4000)` repetido → cada passo ≤ 4.000 µs no relógio e, ao fim, a página de `p` contém `p`.
  - `preparePage(200)` fora da janela em fatias → cada chamada ≤ 4.000 µs; mesmos `TextLinesItem` que `page(200)` num paginador gêmeo.
  - Com `summaries`: `reconfigure(provider: novo, keep: início do capítulo 4)` → resumos 0–3 pedidos, provedor de capítulo 0 vezes.
  - `retain`: 6 páginas retidas, 50 passos ociosos e um `reconfigure` → `spec`, `lineAt` e `boxesFor` de todos os parágrafos delas funcionam (sem `StateError`); depois de soltar, o próximo passo os descarta (contador de `dispose`).
  - Folga: 100 blocos de 500 caracteres, orçamento 4.000 → `budgetOverruns == 0`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar e trocar os chamadores. **Step 4:** PASS (`flutter test test/features/layout`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `feat(layout): reconfigure e page(n) fatiados pelo orçamento e páginas retidas por dono`

---

### Task 12: SP5 — caminho "só cor"

**Modelo sugerido:** opus · **Depois da 11**

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`
- Test: `test/features/layout/domain/recolor_test.dart`

**Interfaces:**
- Produces (§8.14.5):
  - `Future<bool> BookPaginator.recolor({required ChapterProvider provider, ChapterSummaryProvider? summaries})` — confere pelo resumo novo (ou pelo capítulo, sem `summaries`) o `styleHash` dos capítulos com estado em memória; algum diferente → `false` sem mudar nada (o chamador cai no `reconfigure`). Senão troca o provedor e **mantém índice, caches e páginas guardadas** — como o layout não tem cor (Task 2), nada é medido de novo; as páginas guardadas mantêm a `styleEpoch` delas e a cor nova chega ao pintor pela paleta remapeada para essa época (`ChapterSource.colors`, Task 13; `PageStore`, Task 17). Páginas postas depois vêm com a época nova.
  - `int get recolorMismatches` — capítulo carregado depois cujo `styleHash` não bate: zerado no índice e repaginado (e conta).

- [ ] **Step 1: Testes que falham** (provedor de `styledChapter` com `ReaderPreferences(theme:)`)
  - Claro → escuro: `true`; `startOf` de todas as páginas igual; `layoutCalls` **inalterado** e as `PageContent` guardadas são os mesmos objetos.
  - Tema **e** fonte 1,2 → `false`, índice e páginas intactos.
  - Capítulo fora da memória que muda de hash → `recolorMismatches == 1` e as páginas dele refeitas.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): caminho só cor — tema novo sem repaginar nem medir`

---

### Task 13: Worker em isolate — `ChapterSource`

**Modelo sugerido:** opus · **Onda C** (depois de 3, 4, 6 e 10; com 11, 12, 14, 15)

**Files:**
- Create: `lib/src/features/reader/domain/chapter_source.dart`, `lib/src/features/reader/data/chapter_pipeline.dart`, `lib/src/features/reader/data/isolate_chapter_source.dart`
- Test: `test/features/reader/data/chapter_source_contract.dart`, `test/features/reader/data/in_process_chapter_source_test.dart`, `test/features/reader/data/isolate_chapter_source_test.dart`

**Interfaces:**
- Consumes: `EpubOrigin`, `readAllBytes` (3); `onlyColorsDiffer` (4); `documentLanguages` (6); `ChapterSummary.of`, `ChapterInput(boxes:, summary:, colors:, styleEpoch:)` (10); `ChapterColors.of`/`remap`, `StyleRepresentatives` (2); `parseDocument`, `BookStyleContext`, `matchDocument`, `restyle`, `MatchedDocument.isValidFor`, `buildBoxTree`, `chapterStats`, `resolveImageSizes`, `sha1`.
- Produces (§8.14.1):
  - `domain/chapter_source.dart` (Dart puro): `enum ChapterPriority { target, prefetch, background }`; `enum RestyleKind { colorsOnly, metrics }`; `abstract interface class ChapterSource { Future<ChapterInput> chapter(int spine, {ChapterPriority priority = ChapterPriority.target}); void focus(Set<int> spines); Future<ChapterSummary> summary(int spine); Future<ChapterColors> colors(int spine, int styleEpoch); Stream<(int, ChapterStats)> stats(); Future<Set<String>> languages(int spine); Future<int?> nodeOfId(int spine, String id); Future<Map<String, ImageSize?>> imageSizes(List<String> paths); Future<Uint8List?> resource(String path); Future<String?> digest(String path); Future<RestyleKind> restyle(ReaderPreferences preferences, StyleEnvironment environment); Stream<Diagnostic> get diagnostics; Future<void> dispose(); }`.
  - `const int kRetainedMatchedChapters = 8;` (LRU de `MatchedDocument` para o `restyle`; decide a pendência "retenção do `MatchedDocument`"); `isValidFor(env)` falso → casa de novo.
  - `final class ChapterPipeline` (Dart puro, mesma superfície): `start` pré-carrega as folhas `text/css` do manifest (o `BookStyleContext` resolve síncrono; folha fora do manifest → `css.missingStyleSheet`, já existente); `bookKey` = identificador único + `|` + caminho do OPF; `chapter` devolve `ChapterInput` com `boxes` (`buildBoxTree`) e `summary` prontos; `chapter` também traz `colors` (`ChapterColors.of`) e uma `styleEpoch` nova por `StyledDocument` enviado; o worker guarda as `StyleRepresentatives` de cada (capítulo, época) viva (descarta as épocas anteriores ao último `restyle` de métricas); `colors(spine, epoch)` = `ChapterColors.remap` das representantes daquela época contra o estilo **atual** do capítulo (N1: índices de estilo podem mudar entre temas), atendido com prioridade `target`; `stats` percorre o spine em `background` e chama `BookStyleContext.flush` no fim; `restyle` → `colorsOnly` se `onlyColorsDiffer`, o ambiente não invalida os casamentos e o `layoutStyleHash` dos guardados não muda; senão `metrics`.
  - `final class InProcessChapterSource implements ChapterSource` (testes) e `final class IsolateChapterSource implements ChapterSource { static Future<IsolateChapterSource> spawn(EpubBook book, {required ReaderPreferences preferences, required StyleEnvironment environment}); @visibleForTesting void crashForTest({bool duringRequest = false}); }`.
- **Protocolo do worker** (decisões):
  - Bytes do livro uma vez: `EpubFileOrigin` → caminho; senão bytes enviados em pedaços de 4 MiB, um por evento, para a cópia não caber num quadro só.
  - Fila por prioridade (FIFO dentro dela). `focus(spines)`: pedidos `target` na fila de capítulos fora de `spines` são **rebaixados** a `background` (não cancelados: o paginador continua esperando por eles). Cancelamento de verdade só no `dispose`.
  - Respostas: objetos copiados pelo `SendPort`; recursos por `TransferableTypedData`; a `GalleyException` do worker volta como o **próprio objeto** (preserva `path`, `algorithms`).
  - Worker morto: o pedido em execução falha com `WorkerFailedException(fatal: false)` (capítulo venenoso não é repetido); o worker é recriado uma vez (`reader.workerRestarted`) e os pendentes reenviados. Segunda morte: todos os pendentes e futuros falham com `WorkerFailedException(fatal: true)` e sai `reader.workerFailed` (o controller vira `ReaderFailed`, Task 17).
  - `dispose` com pendentes: todos completam com `BookClosedException` (ninguém fica pendurado) e o isolate encerra.
- Pendências resolvidas (relatório → Task 26): SP6 "Chamar `BookStyleContext.flush`" e "Decidir a retenção do `MatchedDocument`".

- [ ] **Step 1: Testes que falham** (contrato nas duas implementações; livro `buildEpub` de 3 capítulos com CSS, PNG, `@font-face` ofuscada, `id="nota"`, e `@media (min-width: 600px) { p { font-size: 30px } }`)
  - `chapter(1)`: documento, estilos e `boxes` iguais ao cálculo direto; `summary.styleHash == layoutStyleHash(direto)`; `colors` igual a `ChapterColors.of(direto)`; duas chamadas dão épocas diferentes.
  - Depois de `restyle` só tema: `colors(1, épocaAntiga)` igual a `ChapterColors.remap(estiloAntigo, estiloNovo)`; com `p::before`, `::first-line` e `li::marker` coloridos, cada `styleRef` da época antiga dá a cor nova certa.
  - `stats()` = `chapterStats` direto nos 3; `languages`, `nodeOfId(2, 'nota')`, `imageSizes`, `resource` (fonte desofuscada), `digest` corretos.
  - `restyle` só tema → `colorsOnly`; `fontSize` → `metrics`; ambiente 448 → 800 de largura → `metrics` e o `chapter(1)` seguinte com `font-size` 30.
  - Capítulo cujo arquivo falta → `ResourceNotFoundException` no raiz com o mesmo `path`.
  - Só isolate: `boxes` chega intacta pelo `SendPort` (se a `BoxTree` não for transferível, parar e voltar ao controlador: o plano B é fatiar `buildBoxTree` pelo orçamento no raiz); 10 `background` na fila e um `target` → o `target` antes dos `background` restantes; `focus({4})` com `target` antigos do capítulo 1 na fila → o pedido novo do 4 completa antes deles; `crashForTest(duringRequest: true)` → aquele pedido falha `fatal: false`, o seguinte funciona, 1 `reader.workerRestarted`; segunda vez → `fatal: true` e 1 `reader.workerFailed`; `dispose` com 3 pendentes → os 3 completam com `BookClosedException`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader/data`).
- [ ] **Step 5: Commit** `feat(reader): worker em isolate para documento, estilo e caixas, com prioridade, rebaixamento e recuperação`

---

### Task 14: Pintor de página, parágrafo de pintura e goldens

**Modelo sugerido:** opus · **Onda B** (depois da 2)

**Files:**
- Create: `lib/src/features/reader/presentation/painting/page_painter.dart`, `test/features/reader/goldens/page_painter_golden_test.dart`, `test/features/reader/presentation/page_painter_test.dart`
- Modify: `dart_test.yaml` (tag `golden`), `.github/workflows/ci.yml`

**Interfaces:**
- Consumes: itens com `styleRef` e `ChapterColors` (Task 2); `FlutterMeasuredParagraph` (SP5); `LayoutClock`; `DiagnosticCodes.readerPaintFailed`/`readerJustifyFallback` (Task 1).
- Produces (C1: o `ui.Paragraph` de medição é `justify` medido como `start` e não tem cor; ele **não** é pintado):
  - `abstract interface class PaintParagraphFactory { ui.Paragraph build(ParagraphSpec spec, double width, ChapterColors colors, {required bool justify}); }` e `final class FlutterPaintParagraphFactory implements PaintParagraphFactory` — monta do `spec` com a cor de cada trecho por `colors.textColor(styleRef)`/`decorationColor(styleRef)`, na largura medida; `justify` → `TextAlign.justify` (o motor não justifica a última linha nem as terminadas em `\n`).
  - `final class PagePaintParagraphs { void dispose(); }` e `final class PagePaintParagraphsBuilder { PagePaintParagraphsBuilder(PageContent page, ChapterColors colors, {PaintParagraphFactory factory = const FlutterPaintParagraphFactory(), LayoutClock? clock, void Function(int spine)? onJustifyFallback}); bool step(int budgetMicros); bool get done; PagePaintParagraphs get result; void dispose(); }` — monta **um parágrafo por vez**, parando quando o orçamento acaba (N3: quem chama é o agendador, nunca o `paint`); para cada `FlutterMeasuredParagraph` da página: parágrafo comum com `justify` quando o spec é `justify`; **pedaço remontado** (hífen, `wordSpacing` próprio) também remontado do `spec` com a paleta, mantendo alinhamento e `wordSpacing` dele (N4); as quebras conferidas com as `LineInfo` do medido e, se divergirem, remonta com `start` e chama `onJustifyFallback` (→ `reader.justifyFallback` uma vez por capítulo); marcadores de lista: parágrafo de uma linha do `textStyle`.
  - `final class PagePaintContext { const PagePaintContext({required int fallbackBackground, required int fallbackText, required ui.Image? Function(ImageItem item) imageOf, required void Function(Object error, int itemIndex) onItemError}); }`
  - `void paintPage(ui.Canvas canvas, PageContent page, ui.Size pageSize, PagePaintParagraphs paragraphs, ChapterColors colors, PagePaintContext ctx)` — só grava (parágrafos já prontos); fundo da página inteira (`colors.pageBackground ?? fallbackBackground`); `clipRect(clip)`; desloca por `(clip.left, clip.top)`; cada item num `try`: exceção → `onItemError(e, i)` e segue:
    - `TextLinesItem`: o parágrafo de pintura correspondente, com a **faixa vertical**: o lado de cima é a borda da caixa da `firstLine` se a linha anterior do parágrafo existe e cai dentro do clip (pintada por outro item — a remontada do hífen); senão o clip. O mesmo embaixo. Acentos vazam até o clip nas bordas livres (§8.3).
    - `BoxDecorationItem`: fundo (se `hasBackground`) com `colors.background(styleRef)` e raios (`RRect`); bordas com largura e estilo do item e cor `colors.borderColor(side.styleRef, lado)`; `solid`, `dashed`, `dotted`, `double`; `groove`/`ridge`/`inset`/`outset` como `solid` (aproximação, relatório → Task 26).
    - `ListMarkerItem`: o parágrafo do marcador, base na `baseline`.
    - `ImageItem`: `imageOf(item)` com `object-fit` (`fill`, `contain`, `cover`, `none`, `scaleDown`); `null` → espaço reservado.
- CI: `flutter test --exclude-tags heavy,golden` na matriz; `flutter test --tags golden` só na entrada `3.47.5`. Cabeçalho do teste de golden com o comando para regerar.

- [ ] **Step 1: Testes que falham**
  - `page_painter_test.dart` (medidor real, `loadRealFonts`):
    - **justify**: parágrafo pt `text-align: justify` em 300 px → a tinta de cada linha não final termina em `margem + 300 ± 0,5` e a da última não; nenhum `reader.justifyFallback`.
    - **hífen**: `justify` + `hyphens:auto` em 202,93 px → nenhuma tinta à direita de `margem + 202,93 + 0,5`; a faixa da linha remontada igual à de pintar só o pedaço remontado (o base não aparece), nas duas versões do CI.
    - **cor** (N4): a mesma `PageContent` com `ChapterColors` claro e escuro → pixels do texto com as duas cores, **inclusive na linha hifenizada** (pedaço remontado) e no marcador.
    - **orçamento**: `PagePaintParagraphsBuilder` com uma fábrica falsa que avança um `FakeClock` por caractere → cada `step(4000)` ≤ 4.000 µs (exceto um parágrafo que sozinho passa, que roda só e conta); `done` ao fim.
    - **queda**: fábrica falsa que devolve quebras diferentes → parágrafo `start` e 1 `reader.justifyFallback` para 2 páginas do mesmo capítulo.
    - Decoração em (0, 0) do conteúdo aparece em (24, 24); `imageOf` `null` deixa o fundo.
    - **falha**: parágrafo descartado de propósito → `onItemError` uma vez, os outros itens pintados, nada sai de `paintPage`.
  - Goldens (`@Tags(['golden'])`, `BookPaginator` real): `texto.png`, `justify.png`, `imagem.png`, `decoracao.png`, `marcador.png` (`ul` e `ol start="3"`), `hifen.png`, `rtl.png` (Noto Sans Arabic), `tema-escuro.png` (com linha hifenizada, `::before` colorido e marcador).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; gerar os goldens no Linux 3.47.5 e conferir cada imagem a olho. **Step 4:** PASS (`flutter test test/features/reader/presentation`; `flutter test --tags golden`).
- [ ] **Step 5: Commit** `feat(reader): pintor com parágrafo de pintura justificado e com paleta, montado por fatias, e goldens`

---

### Task 15: `RenderGalleyPage`, cache de `Picture` e camadas do SP7

**Modelo sugerido:** opus · **Onda C** (depois de 8, 9 e 14)

**Files:**
- Create: `lib/src/features/reader/presentation/page/galley_page.dart`
- Test: `test/features/reader/presentation/galley_page_test.dart`

**Interfaces:**
- Consumes: `paintPage`, `PagePaintParagraphs`, `PagePaintContext` (14); `DecodedImageCache` (8); `positionAtPoint`, `rectsForRange` (9); `ChapterColors` (2).
- Produces (§8.3, §8.11):
  - `final class PageKey { const PageKey(int spine, int local, int generation); }` (igualdade por valor; `generation` = geração da configuração).
  - `final class PageSnapshot { const PageSnapshot({required PageKey key, required int colorGeneration, required PageContent content, required ChapterColors colors, required PagePaintParagraphs paragraphs, required ui.Size pageSize}); }` — só existe com os parágrafos de pintura **prontos** (montados pelo agendador, Task 17); gravar o `Picture` a partir dele não mede nada.
  - `const int kMaxCachedPictures = 8;` (inicial; Task 25 mede). `final class PagePictureCache { PagePictureCache({int maxPictures = kMaxCachedPictures, DiagnosticSink? sink}); ui.Picture pictureFor(PageSnapshot s, PagePaintContext ctx); void prerecord(PageSnapshot s, PagePaintContext ctx); void invalidate(PageKey key); void invalidateImage(String path); void clear(); void dispose(); int get length; @visibleForTesting int get recordCount; }` — por (chave, `colorGeneration`); LRU com `dispose` do despejado (o `Picture`; os parágrafos de pintura são do dono do snapshot, Task 17); `prerecord` serve às vizinhas fora da tela; `onItemError` → `reader.paintFailed` **uma vez por (página, geração)**.
  - `@experimental abstract interface class PageGeometry { Rect get contentRect; DocumentPosition get start; DocumentPosition? positionAt(Offset pagePoint); List<Rect> rectsFor(DocumentPosition start, DocumentPosition end); }` e `PageGeometry pageGeometryOf(PageContent page)` (sobre a Task 9).
  - `@experimental abstract class PageOverlay { const PageOverlay({this.aboveText = true}); final bool aboveText; void paint(Canvas canvas, Size pageSize, PageGeometry geometry); Listenable? get repaint => null; }`
  - `final class RenderGalleyPage extends RenderBox` — `isRepaintBoundary`, ocupa `constraints.biggest`; pinta camadas de baixo, o `Picture`, camadas de cima; exceção ao gravar ou numa camada → fundo, `reader.paintFailed` uma vez por (página, geração), sem `FlutterError` na tela; ouve `arrivals` e regrava só se a página tem `ImageItem` daquele caminho (regravar só reusa os parágrafos prontos); pede as imagens (retângulo × `devicePixelRatio`) ao receber o snapshot. Troca de snapshot de outra `colorGeneration` só acontece quando o dono já tem o novo pronto: até lá, o `Picture` antigo fica na tela (N3).
  - `class GalleyPage extends LeafRenderObjectWidget { const GalleyPage({super.key, required PageSnapshot? snapshot, required PagePictureCache pictures, required DecodedImageCache images, required PagePaintContext paint, List<PageOverlay> overlays = const []}); }` — `snapshot == null` pinta só o fundo.

- [ ] **Step 1: Testes que falham** (widget tests; parágrafos de pintura com fábrica falsa que conta)
  - Três repinturas → `recordCount == 1` e a fábrica não é chamada no `paint`; snapshot com `colorGeneration` nova → 2.
  - `prerecord` de página fora da tela → ao montá-la, `recordCount` não sobe.
  - Duas páginas, imagem da segunda chega → só a segunda regrava, sem montar parágrafos.
  - Camadas registram a ordem `[baixo, picture, cima]`; `repaint` repinta sem regravar; `geometry.rectsFor` = `rectsForRange`.
  - Falha: snapshot com parágrafo já descartado → fundo e os outros itens, 1 `reader.paintFailed` (repintar não repete), `tester.takeException()` nulo.
  - `dispose()` descarta todos os `Picture`; a 9ª página despeja a menos usada.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): RenderGalleyPage com Picture em cache, falha diagnosticada e camadas do SP7`

---

### Task 16: Agendador por quadro, estimativa e montagem do paginador

**Modelo sugerido:** opus · **Onda D** (depois de 6, 7, 12 e 13)

**Files:**
- Create: `lib/src/features/reader/domain/frame_driver.dart`, `domain/layout_scheduler.dart`, `domain/estimate_job.dart`, `lib/src/features/reader/data/scheduler_frame_driver.dart`, `data/paginator_factory.dart`, `test/support/fake_frame_driver.dart`
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/reader/domain/estimate_job_test.dart`, `test/features/reader/data/scheduler_frame_driver_test.dart`, `test/features/reader/data/paginator_factory_test.dart`

**Interfaces:**
- Consumes: `BookPaginator` com `summaries`, `preparePage`, `pageIfReady`, `retain`, `recolor` (10–12); `ChapterSource` (13); `HyphenatorPool` (6); `FontRegistry`/`FontLoadCache` (7); `WorkerFailedException` (1); `calibrate`, `calibrationKey`, `estimatePageCount`, `CharWidthCalibration` (SP5).
- Produces (§8.6, §8.14.2):
  - `domain/frame_driver.dart` (puro): `const int kFrameBudgetMicros = 4000;` `typedef FrameWork = Future<bool> Function(int budgetMicros);` `abstract interface class FrameDriver { void urgent(FrameWork work); void idle(FrameWork work); void cancel(); }` — **uma fatia em andamento por vez** (a próxima só depois de o `Future` da anterior completar, mesmo que ele espere o worker).
  - `data/scheduler_frame_driver.dart`: `final class SchedulerFrameDriver implements FrameDriver` — `urgent`: uma fatia por quadro em `addPostFrameCallback` + `scheduleFrame()`; `idle`: uma fatia por `scheduleTask(…, Priority.idle)`; orçamento = `min(kFrameBudgetMicros, 0,4 × intervalo do quadro)` pela `refreshRate` da tela (3.333 µs a 120 Hz).
  - `test/support/fake_frame_driver.dart`: `final class FakeFrameDriver implements FrameDriver { Future<void> pump({int frames = 1}); Future<void> drain(); int get urgentSlices; int get idleSlices; }`.
  - `domain/layout_scheduler.dart`: `final class LayoutScheduler { LayoutScheduler({required BookPaginator paginator, required FrameDriver driver, required ChapterSource source, int budgetMicros = kFrameBudgetMicros}); void focus(DocumentPosition target, {List<int> wantPages = const []}); void addUrgentWork(FrameWork work); void addIdleWork(FrameWork work); bool get targetReady; ChapterPriority priorityOf(int spine); Stream<void> get changes; void dispose(); }` — fatia urgente: `preparePage` das `wantPages` ausentes, depois o trabalho urgente registrado (parágrafos de pintura da vista atual, Task 17), depois `step(target)` com o resto do orçamento; alvo pronto → resto do livro em `idle` até `complete`; `focus` chama `source.focus({capítulo do alvo, seguinte})` e prioriza de novo na fatia seguinte; `priorityOf`: capítulo do alvo (e os da janela) `target`, o seguinte `prefetch`, os outros `background`; `changes` emite com índice novo, página pedida pronta ou estimativa nova.
  - `domain/estimate_job.dart`: `final class EstimateJob { EstimateJob({required ChapterSource source, required BookPaginator paginator, required TextMeasurer measurer, required LayoutConfig Function() config, required FontContext Function() fonts}); Future<void> start(); FrameWork get calibrationSlice; void restart({required bool recollectStats}); }` — recolhe `stats()`; com todas, `setEstimates` com `CharWidthCalibration({})` (0,5 em) **antes** da primeira página; depois calibra **uma chave por fatia ociosa**: a chave `família|peso|itálico` (lida pelos **dois últimos** `|`, porque a família pode conter `|`) vira `TextStyleSpec(fontFamilies: [família, ...fonts().fallbackFamilies], fontSize: 16, fontWeight: peso, italic: itálico)` para `calibrate`; `setEstimates` de novo. `restart(recollectStats: true)` depois de `restyle` de métricas (as estatísticas dependem do estilo); `false` depois de só tamanho/modo.
  - `data/paginator_factory.dart`: `ChapterProvider chapterProviderOver(ChapterSource source, HyphenatorPool pool, {required ChapterPriority Function(int spine) priorityOf, required void Function(WorkerFailedException error) onFatal})` — pede `source.chapter(i, priority: priorityOf(i))` e `pool.ensure(await source.languages(i))`; quando um capítulo `target` chega, já pede o seguinte com `prefetch` e guarda até 2 `Future` pré-buscados (§8.14.1 "pré-busca do seguinte"); `WorkerFailedException(fatal: true)` vai ao `onFatal` (o controller vira `ReaderFailed`) e é relançada.
  - `BookPaginator buildPaginator({required EpubBook book, required ChapterSource source, required HyphenatorPool pool, required LayoutConfig config, required TextMeasurer measurer, required ChapterPriority Function(int) priorityOf, DiagnosticSink? sink, LayoutClock? clock})` — `resources: source.resource`, `imageSizes: (paths, _) => source.imageSizes(paths.toList())`, `summaries: source.summary`, `hyphenators: pool.lookup`, `bookLanguage` de `dc:language`, `direction` do spine, `fonts: FontRegistry(const FlutterFontLoader(), source.resource, cache: FontLoadCache.process, digest: source.digest)`.
  - **Amarração** (o paginador precisa do `priorityOf` do agendador, e o agendador precisa do paginador): o dono (Task 17) declara `late final LayoutScheduler scheduler`, monta o paginador com `priorityOf: (s) => scheduler.priorityOf(s)` (fechamento lido só quando o primeiro capítulo é pedido, depois do primeiro `focus`) e atribui `scheduler` logo em seguida, antes de qualquer `focus`.

- [ ] **Step 1: Testes que falham** (`FakeFrameDriver`, `FakeClock(microsPerChar: 1)`, `FakeTextMeasurer`, `InProcessChapterSource`, 5 capítulos de 300 linhas)
  - `focus(início)` → cada fatia urgente ≤ 4.000 µs até `targetReady`; depois só `idle` até `complete`.
  - `focus` no capítulo 4 no meio → a página dele pronta antes de o 3 terminar; `source.focus({4, 5})` chamado.
  - `wantPages: [n]` fora da janela → `pageIfReady(n)` não nulo depois de fatias ≤ 4.000 µs.
  - Prioridade e pré-busca: com o alvo no capítulo 2, o provedor pede o 2 como `target` e, assim que ele chega, o 3 como `prefetch`, antes de o paginador pedir o 3; capítulos ociosos saem como `background`.
  - Uma fatia que espera o worker (provedor atrasado) → `FakeFrameDriver` não começa outra antes de ela completar.
  - Chave de calibração `'A|B|400|false'` → família `A|B`, peso 400.
  - `addUrgentWork`: o trabalho registrado roda na fatia urgente antes do `step`, no mesmo orçamento.
  - Estimativa: `estimatedTotalPages > 0` enquanto `!targetReady` (capítulo-alvo atrasado de propósito); calibração refaz `setEstimates`; completo → exato; `restart(recollectStats: true)` pede `stats()` de novo.
  - `HyphenatorPool.syncBuilds == 0` num livro `lang="de"` com `hyphens:auto`.
  - `SchedulerFrameDriver` (widget test): uma fatia urgente por quadro; ociosa roda sem quadro novo; com `refreshRate` 120, orçamento 3.333.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader`; `flutter test test/architecture`).
- [ ] **Step 5: Commit** `feat(reader): agendador por quadro, prioridade e pré-busca no worker, estimativa antes da primeira página`

---

### Task 17: `GalleyController` — estado, eventos, navegação, preferências

**Modelo sugerido:** opus · **Onda E** (depois de 5, 15 e 16)

**Files:**
- Create: `lib/src/features/reader/domain/reader_state.dart`, `domain/galley_layout.dart`, `lib/src/features/reader/presentation/page_store.dart`, `presentation/reader_session.dart`, `presentation/reader_engine.dart`, `presentation/galley_controller.dart`, `test/support/reader_fixture.dart`
- Test: `test/features/reader/presentation/page_store_test.dart`, `test/features/reader/presentation/galley_controller_test.dart`, `test/features/reader/presentation/app_font_test.dart`

**Interfaces:**
- Consumes: Tasks 2, 4, 5, 8, 11, 12, 13, 14, 15, 16.
- Produces (§8.2, §8.6, §8.7, §8.14):
  - `domain/reader_state.dart`: `sealed class ReaderStatus` — `ReaderIdle`, `ReaderOpening`, `ReaderReady`, `ReaderFailed(GalleyException error)`; `enum PageChangeOrigin { gesture, program, accessibility, restore }`; `enum InteractionKind { tap, drag, scroll, accessibility }`; `sealed class ReaderEvent` — `PageChanged({required PageChangeOrigin origin, required int page, required DocumentPosition position})`, `ReaderInteraction({required InteractionKind kind})`; `final class ReaderChapter { const ReaderChapter({required int spineIndex, required SpineItem item, NavPoint? tocEntry}); }` (`tocEntry` = a entrada mais funda do sumário com o `path` do item); `final class ReaderState { const ReaderState({…}); final ReaderStatus status; final DocumentPosition? position; final ReaderChapter? chapter; final int? page; final int estimatedTotalPages; final bool pageIsEstimate; final double progress; final int? pagesLeftInChapter; final bool isFirstPage, isLastPage, layoutComplete, isRepaginating; static const ReaderState initial; ReaderState copyWith({…}); }` — `position` sempre com `href`; `page` = `estimatedPageNumberOf` (só exibição); `pageIsEstimate = !layoutComplete`; `pagesLeftInChapter` exato com o capítulo completo, senão `null`; `progress` = `progressOf`.
  - `domain/galley_layout.dart`: `final class GalleyLayout { const GalleyLayout({ReadingMode mode = ReadingMode.singlePage, PageInsets margins = const PageInsets.all(24), double spreadGap = 0, List<String> fallbackFamilies = const []}); LayoutConfig toConfig(double width, double height); }` (`==`/`hashCode`).
  - `const Duration kRepaginatingDelay = Duration(milliseconds: 300);`
  - **Motor dividido em dois colaboradores** (Minor 6; o corte natural é "o que se lê" × "o que se guarda e se monta"):
    - `presentation/page_store.dart` — `final class PageStore { PageStore({required BookPaginator paginator, required ChapterSource source, required LayoutScheduler scheduler, required PagePictureCache pictures, required DecodedImageCache images, PaintParagraphFactory factory = const FlutterPaintParagraphFactory(), LayoutClock? clock, DiagnosticSink? sink}); void mount(List<PageKey> current, List<PageKey> neighbors); PageSnapshot? snapshotOf(PageKey key); Future<void> recolor(int colorGeneration); int get colorGeneration; Stream<void> get changes; void dispose(); }` — memória e pintura: **retém** cada página montada (`paginator.retain(slot, página)`; sai da lista → solta) (I1); guarda a paleta de cada (capítulo, `styleEpoch`) — a que veio no `ChapterInput` ou, depois de um `recolor`, `source.colors(spine, epoch)` com prioridade `target`; monta os `PagePaintParagraphsBuilder` **pelo agendador** (`LayoutScheduler.addUrgentWork` para as páginas `current`, `addIdleWork` para as vizinhas, depois `pictures.prerecord`) (N3); `recolor(g)`: pede as paletas novas e remonta por fatias, e **até cada página ter o snapshot da geração nova, `snapshotOf` devolve o da antiga** (o `Picture` antigo fica na tela); `dispose` solta retenções e descarta parágrafos de pintura.
    - `presentation/reader_session.dart` — `final class ReaderSession` — estado, navegação e eventos, tudo em `PageKey` (I2): `PageKey? get currentPage`; `({PageKey? left, PageKey? right}) get currentView`; `List<PageKey> get mountedPages` (vistas anterior, atual e seguinte; repassa ao `PageStore.mount`); `Future<bool> turn(int deltaViews, PageChangeOrigin origin)`; `void reportInteraction(InteractionKind kind)`; `void focusScroll(DocumentPosition top, List<PageKey> visible)`; `void setViewGeometry(List<(PageKey page, Rect rectInViewport)> pages)`; `ReaderState get state`; `Stream<ReaderEvent> get events`. O número global só é calculado na hora de chamar o paginador (`firstPageOfChapter(spine) + local`).
    - `presentation/reader_engine.dart` — `final class ReaderEngine { ReaderSession get session; PageStore get pages; PagePictureCache get pictures; DecodedImageCache get images; PagePaintContext get paintContext; PageProgressionDirection get direction; String? get bookLanguage; void attachViewport(double width, double height, double devicePixelRatio); }` — fachada que os widgets recebem; monta e substitui sessão e loja a cada `open`.
  - `presentation/galley_controller.dart` (público, sem tipo interno na assinatura): `class GalleyController extends ChangeNotifier implements ValueListenable<ReaderState> { GalleyController({GalleyLayout layout = const GalleyLayout(), ReaderPreferences preferences = ReaderPreferences.none, DiagnosticSink? diagnostics, GalleyImageDecoder? imageDecoder}); ReaderState get value; Stream<ReaderEvent> get events; Future<void> open(EpubBook book, {DocumentPosition? at}); Future<void> next(); Future<void> previous(); Future<void> goTo(DocumentPosition position); Future<void> goToTocEntry(NavPoint entry); Future<void> goToSpine(int index); ReaderPreferences preferences; GalleyLayout layout; void dispose(); }`. No mesmo arquivo, não exportados: `@visibleForTesting GalleyController debugGalleyController({GalleyLayout layout, ReaderPreferences preferences, DiagnosticSink? diagnostics, GalleyImageDecoder? imageDecoder, TextMeasurer? measurer, FrameDriver? driver, PaintParagraphFactory? paintFactory, Future<ChapterSource> Function(EpubBook, ReaderPreferences, StyleEnvironment)? sourceFactory, LayoutClock? clock})` e `@internal ReaderEngine readerEngineOf(GalleyController c)`.
- Regras:
  - `open`: `opening`; resolve `at` (Task 5); sem tamanho, pendente até o primeiro `attachViewport` (§8.14.7); cria o source (`IsolateChapterSource.spawn` ou o `sourceFactory`), e então paginador, agendador e estimativa com a amarração da Task 16; alvo pronto **e** parágrafos de pintura da vista atual prontos → `ready` e `PageChanged(restore)` se havia `at`, senão `program`. Nó além de `nodeCountOf` → início do capítulo + `reader.positionMismatch`. Erro do `open` (`GalleyException`) → `ReaderFailed`. `WorkerFailedException(fatal: true)` (pelo `onFatal`) → `ReaderFailed`, agendador parado. `open` de outro livro descarta o anterior.
  - Navegação: `next`/`previous` ±1 vista; `goTo`, `goToSpine` (índice limitado) e `goToTocEntry` (`path` → item; `fragment` → `nodeOfId`; ausentes → início do item). Em todos: alvo não pronto → a página atual fica, o alvo vira o foco, `isRepaginating` só depois de `kRepaginatingDelay`; pedidos antes de ficar pronto se acumulam (vale o último). Na borda do livro, nada.
  - `preferences =`: `sanitizePreferences`; pedidos em sequência se fundem; `source.restyle(prefs, env)` → `colorsOnly` → `paginator.recolor` → `true`: `PageStore.recolor(g + 1)` (nada medido, parágrafos de pintura por fatias, `Picture` antigo na tela até o novo); `false` ou `metrics` → `reconfigure` mantendo `position` e `EstimateJob.restart(recollectStats: true)`.
  - `layout =` e `attachViewport` com tamanho novo (I6): `StyleEnvironment(pageWidth: config.pageWidth, pageHeight: config.pageHeight, colorScheme: dark se a luminância do fundo do tema < 0,5)` — no lado a lado, a largura de **uma** página; ambiente mudou → `source.restyle(prefs, envNovo)` antes; depois `reconfigure` mantendo `position` e `EstimateJob.restart(recollectStats: kind == metrics)`. 0×0/NaN passam pelo `LayoutConfig` (Revisão 3).
  - Diagnósticos: `LimitedDiagnosticSink` sobre o do app, mais os do worker.

- [ ] **Step 1: Testes que falham** (`debugGalleyController` com os fakes; `fakeAsync` onde há tempo)
  - `page_store_test.dart`:
    - N3: lado a lado com 6 páginas montadas, fábrica de pintura falsa que avança o `FakeClock` por caractere → `recolor` faz todo o trabalho em fatias do `FakeFrameDriver` de no máximo 4.000 µs (`kFrameBudgetMicros`); durante as fatias, `snapshotOf` da página atual devolve a geração antiga e, ao fim, a nova; o medidor de layout não é chamado.
    - I1: 6 páginas montadas, 50 fatias ociosas, depois `pictures.invalidateImage`, `rectsForRange` e `pageSemanticsParts` sobre os snapshots → sem `StateError`; depois de `dispose`, `snapshotOf` → `null`, retenções soltas e nada lança.
    - Paleta: a primeira montagem usa a paleta do `ChapterInput` (nenhuma chamada a `source.colors`).
  - `galley_controller_test.dart`:
    - Estados `idle → opening → ready`; sem `attachViewport` fica em `opening`; `sourceFactory` que lança `NotAnEpubException` → `ReaderFailed` com ela; `crashForTest` duas vezes durante a leitura → `ReaderFailed(WorkerFailedException)` e 1 `reader.workerFailed`.
    - `open(at:)` → `PageChanged(restore)`; `next()` → `PageChanged(program)` com `page` +1 e `position` com `href`; última página → sem evento e `isLastPage`.
    - Lado a lado (capítulos de 3 e 2 páginas): `next()` vai de `(0,1)` a `(2,·)` e depois `(3,4)` (como `PageKey`).
    - `layout =` margens 40 → posição mantida, `generation` +1.
    - Tema claro → escuro: `layoutCalls` **inalterado**, geração de cor +1, o snapshot atual passa à paleta nova; `fontSize` 1,2 → `reconfigure`.
    - `fontSize` NaN → 1 `reader.invalidPreference` e layout igual.
    - `isRepaginating`: alvo lento → `false` aos 299 ms, `true` aos 301 ms, `false` quando pronto — para `next`, `goTo` longe e `goToTocEntry`.
    - `goToTocEntry(NavPoint(path: 'c2.xhtml', fragment: 'nota'))` → página que mostra o elemento.
    - I2: abrir no último capítulo e deixar o ocioso terminar os anteriores → `currentPage` continua o mesmo `PageKey` e `state.page` cresce.
    - I6: livro com `@media (min-width: 600px) { p { font-size: 30px } }`; `attachViewport(448, 624)` e depois `(800, 624)` → `restyle` com `pageWidth` 800 e linhas com `font-size` 30; lado a lado com 1.600 de tela → ambiente com a largura de uma página.
    - Review Focus 2: 50 `next()` antes de pronto → página 50 (ou a última), um `PageChanged` por mudança efetiva; três `preferences =` seguidos → só o último; `dispose()` durante `open` → sem exceção, worker encerrado, o `Future` do `open` completa.
    - Review Focus 1: `attachViewport(0, 0)`, `(NaN, 600)`, `(448, 624)` → `ready`; mudar o tamanho durante um `reconfigure` mantém a posição.
    - Review Focus 3: todo capítulo lança `GalleyException` → `ready`, `estimatedTotalPages == 0`, `isFirstPage && isLastPage`, `next()` sem efeito.
    - Review Focus 4: `open(at: DocumentPosition(1, 999999, 0, href: 'c2.xhtml'))` → início do capítulo 1 e 1 `reader.positionMismatch`.
  - `app_font_test.dart` (§8.7, medidor real): Noto Serif registrada como `AppSerif` e `fontFamily: Preference('AppSerif', policy: force)` → larguras iguais às da família `Serif` (mesmos bytes) e diferentes das da fonte padrão do teste.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader`; `flutter test test/architecture`).
- [ ] **Step 5: Commit** `feat(reader): GalleyController com sessão e loja de páginas, retenção, paleta por geração e troca de tema dentro do orçamento`

---

### Task 18: Vista paginada — swipe, transições, bordas, RTL e lado a lado

**Modelo sugerido:** opus · **Onda F** (com a 19), depois da 17

**Files:**
- Create: `lib/src/features/reader/presentation/page_transition.dart`, `galley_paged_view.dart`, `galley_reader.dart`
- Test: `test/features/reader/presentation/galley_paged_view_test.dart`, `test/features/reader/presentation/page_transition_test.dart`

**Interfaces:**
- Consumes: `ReaderEngine` (`session`, `pages`) (17); `GalleyPage`, `PageOverlay` (15).
- Produces (§8.4):
  - `enum PageTurnDirection { forward, backward }`; `abstract class PageTransition { const PageTransition(); Widget build(BuildContext context, {required Widget outgoing, required Widget incoming, required PageTurnDirection direction, required double progress}); }` (`progress` em `[0, 1]`; direção já trocada em `rtl`); `abstract final class PageTransitions { static const PageTransition slide; static const PageTransition fade; static const PageTransition none; }`; `final class EdgeTapZones { const EdgeTapZones({this.fraction = 0.28}); final double fraction; }`.
  - `class GalleyReader extends StatefulWidget { const GalleyReader({super.key, required GalleyController controller, PageTransition transition = PageTransitions.slide, EdgeTapZones? edgeTaps, ValueChanged<Offset>? onTap, List<PageOverlay> overlays = const [], Duration turnDuration = const Duration(milliseconds: 280)}); }` — `LayoutBuilder` → `attachViewport`; `singlePage`/`spread` → `GalleyPagedView` (interno); `scroll` → ligado pela 19 (até lá, `assert` com mensagem).
- Regras: monta as vistas de `mountedPages` por `PageKey` (cada `GalleyPage` sob `RepaintBoundary`), e guarda `PageKey`, nunca número global, durante arraste e animação; chama `engine.session.setViewGeometry` a cada layout e quadro de animação. Arraste horizontal com o dedo; soltar: velocidade ≥ `kMinFlingVelocity` no sentido ou progresso ≥ 0,5 → completa, senão volta; animação por `SpringSimulation` com a mola do `ScrollPhysics` (`SpringDescription.withDampingRatio(mass: 0.5, stiffness: 100, ratio: 1.1)`); na borda do livro, ou vizinha sem snapshot, resiste (`0,15 × tanh(arraste/largura)`) e volta — sem tela branca; `rtl` inverte arraste, transição, zonas e par; lado a lado = `Row` das duas páginas com `spreadGap`, lado vazio com o fundo. Toque nas zonas vira a página; fora delas, `onTap(posição local)`. Todo toque e arraste → `reportInteraction`; virada por gesto → `PageChanged(gesture)`.

- [ ] **Step 1: Testes que falham** (widget tests com `debugGalleyController`)
  - Arrastar 60% e soltar devagar → próxima, `PageChanged(gesture)`; 20% devagar → fica; `fling` de 10% a 2.000 px/s → próxima.
  - Última página, arrastar para a esquerda → fica, sem evento; primeira, para a direita → fica.
  - `EdgeTapZones()` em 448: x 100 → anterior em `ltr`, próxima em `rtl`; x 224 → `onTap(Offset(224, y))`; `edgeTaps: null` → todo toque ao `onTap`.
  - `none` troca em um quadro; `fade` no meio ≈ 0,5 de opacidade; transição do app recebe `progress` crescente e `forward` (`backward` em `rtl` com o mesmo gesto).
  - Lado a lado com capítulo ímpar → última vista com uma página e o fundo do outro lado.
  - I2: abrir no último capítulo, começar a arrastar, o ocioso termina os capítulos anteriores durante o arraste → ao soltar, a página mostrada é a mesma `PageKey` de antes e a de entrada é a vizinha certa.
  - `setViewGeometry` recebe os retângulos das páginas da vista (lado a lado: a direita em `pageWidth + spreadGap`).
  - Review Focus 1: mudar o tamanho do pai (rotação) → `attachViewport` chamado, posição mantida, página atual desenhada durante a repaginação.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): GalleyReader paginado com swipe, transições plugáveis, toque nas bordas e RTL`

---

### Task 19: Rolagem contínua — sliver próprio

**Modelo sugerido:** opus · **Onda F** (com a 18); o último passo (ligar no `GalleyReader`) depois de integrar a 18

**Files:**
- Create: `lib/src/features/reader/domain/scroll_extent.dart`, `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart`
- Modify: `lib/src/features/reader/presentation/galley_reader.dart` (ramo `scroll`)
- Test: `test/features/reader/domain/scroll_extent_test.dart`, `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `scrollExtentOf`, `scrollStripHeightOf` (10); `positionAtPoint`/`rectsForRange` (9); `ReaderEngine` (17); `PageOverlay`, `pageGeometryOf`, `PagePictureCache` (15).
- Produces (§8.5, §8.14.6):
  - `final class ScrollExtentModel { ScrollExtentModel({required int chapterCount, required double viewportHeight}); void setEstimate(int spine, double extent); void setExact(int spine, double extent); double offsetOf(int spine); double get totalExtent; ({int spine, double y}) locate(double offset); double takeCorrection(); }` — `takeCorrection` devolve a soma das mudanças de extensão de capítulos **acima** da âncora (capítulo do topo visível) desde a última chamada, para `SliverGeometry.scrollOffsetCorrection`.
  - `final class RenderGalleyScrollSliver extends RenderSliver` — sem filhos; extensão = `totalExtent`; cada faixa visível entra como **`PictureLayer` própria** (`context.addLayer`), o equivalente ao `RepaintBoundary` por página do §8.3 (o raster de uma faixa é reaproveitado ao rolar); aceita `List<PageOverlay>` e as pinta por faixa com `pageGeometryOf` (destaques do SP7 também na rolagem); aplica a correção sem mexer no conteúdo visível; pede as faixas visíveis e uma viewport à frente (`wantPages`), e o capítulo seguinte quando faltar menos de uma viewport para o fim do atual; chama `engine.session.setViewGeometry` com as faixas visíveis e `engine.session.focusScroll` com o topo.
  - `class GalleyScrollView extends StatefulWidget` (interno) — `CustomScrollView` com o sliver; posição = `positionAt` do ponto no topo visível (margem esquerda + 1 px); `open(at:)` rola até `rectsFor(at)`; troca da faixa do topo → `PageChanged(gesture)` (rolagem do usuário) ou `program`; rolar → `reportInteraction(scroll)`; faixas guardadas por `PageKey` e retidas como na Task 17.

- [ ] **Step 1: Testes que falham**
  - `ScrollExtentModel`: 3 capítulos estimados em 3.000, âncora no 2 → `setExact(0, 2500)` dá `takeCorrection() == -500` e `offsetOf(2) == 5500`; mudança abaixo da âncora → 0.
  - Widget: rolar 300 px → `state.position` vira o nó da linha no topo; pixel monotônico ao atravessar o fim do capítulo 0; o capítulo 1 começa a ser paginado antes de a rolagem chegar ao fim do 0.
  - Restaurar `open(at: meio do capítulo 1)` → depois de `pumpAndSettle`, mesmo nó e deslocamento na mesma linha no topo.
  - Correção acima da viewport durante a leitura → a linha do topo no mesmo pixel (± 0,5).
  - Overlay de teste pinta um retângulo sobre `rectsFor` → é pintado na faixa certa (registro de chamadas).
  - Review Focus 3: capítulo de 0 páginas no meio → a rolagem passa sem faixa vazia nem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** Depois de integrar a 18, ligar `ReadingMode.scroll` no `GalleyReader` e trocar o `assert` por teste: `layout = GalleyLayout(mode: scroll)` em execução mantém a posição. **Step 5:** PASS.
- [ ] **Step 6: Commit** `feat(reader): rolagem contínua com sliver próprio, camadas por faixa e extensão corrigida acima da viewport`

---

### Task 20: Ganchos do SP7 no controller

**Modelo sugerido:** sonnet · **Onda G** (depois de 18 e 19; com a 21)

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_controller.dart`, `reader_session.dart`
- Test: `test/features/reader/presentation/sp7_hooks_test.dart`

**Interfaces:**
- Consumes: a geometria que as vistas (18, 19) registram em `ReaderSession.setViewGeometry`; `pageGeometryOf` (15).
- Produces (§8.11): `@experimental DocumentPosition? positionAt(Offset viewportPoint)` e `@experimental List<Rect> rectsFor(DocumentPosition start, DocumentPosition end)` no `GalleyController`, em coordenadas da área do `GalleyReader`, pela última geometria registrada na `ReaderSession`. Fora de página → `null`; intervalo fora das visíveis → `[]`.

- [ ] **Step 1: Testes que falham:** página única: `positionAt(Offset(33, 25))` = `positionAtPoint(conteúdo, 33, 25)`; lado a lado: ponto na página da direita usa a página certa e `rectsFor` vem deslocado por `pageWidth + spreadGap`; ponto entre as páginas → `null`; rolagem: ponto a 300 px do topo depois de rolar 1.000 px cai na faixa certa.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS. **Step 5: Commit** `feat(reader): positionAt e rectsFor experimentais para o SP7`

---

### Task 21: Acessibilidade

**Modelo sugerido:** opus · **Onda G** (depois de 18 e 19; com a 20)

**Files:**
- Create: `lib/src/features/reader/domain/page_semantics.dart`
- Modify: `lib/src/features/reader/presentation/page/galley_page.dart`, `galley_paged_view.dart`, `scroll/galley_scroll_view.dart`
- Test: `test/features/reader/domain/page_semantics_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `MeasuredParagraph.spec`, `LineInfo`, `ImageItem.alt` (2).
- Produces (§8.10):
  - `sealed class SemanticsPart`; `final class TextPart extends SemanticsPart { final String text; final bool rtl; }`; `final class ImagePart extends SemanticsPart { final String? alt; }`; `List<SemanticsPart> pageSemanticsParts(PageContent page)` — na ordem dos itens: texto das linhas sem U+00AD e U+FFFC; linha remontada sem o `-` final e unida à seguinte sem espaço; imagens com `alt` (sem `alt`, omitida).
  - `RenderGalleyPage.describeSemanticsConfiguration`: nó por página com `attributedLabel` (`LocaleStringAttribute` do idioma do livro) e `textDirection` da parte dominante; imagens como filhos com o `alt`.
  - Paginado: `Semantics` da vista com `onScrollLeft`/`onScrollRight` (trocados em `rtl`) → `turn(±1, accessibility)` e `reportInteraction(accessibility)`; depois de virar por acessibilidade, `SemanticsService.announce` com o início do texto da página nova (direção do livro). Rolagem: as ações do `CustomScrollView`; troca de faixa vinda delas → `PageChanged(accessibility)`; cada faixa visível é um nó de semântica do sliver.

- [ ] **Step 1: Testes que falham**
  - `pageSemanticsParts` de `<p lang="pt" style="hyphens:auto">` hifenizado → sem U+00AD, `extraordinariamente` inteiro; `<img alt="Mapa">` → `ImagePart('Mapa')` no lugar certo.
  - `tester.getSemantics(find.byType(GalleyPage))` → rótulo começa com a primeira linha da página, atributo de idioma `pt`.
  - Ação `scrollLeft` → próxima página, `PageChanged(accessibility)` e um anúncio (`tester.binding.defaultBinaryMessenger` captura `SemanticsService.announce`); em `rtl`, `scrollRight` avança.
  - Rolagem: nós de semântica das faixas visíveis com o texto delas.
  - Asserções explícitas de rótulo e ações (as diretrizes `meetsGuideline` rodam, mas um `RenderBox` próprio pode passar nelas sem verificação real: não são a prova).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(reader): semântica das páginas, virada e anúncio por acessibilidade`

---

### Task 22: API pública em `lib/galley.dart`

**Modelo sugerido:** sonnet (revisão por opus) · **Onda H** (depois de 20 e 21)

**Files:**
- Create: `tool/api_surface/pubspec.yaml` (pacote de ferramenta, `publish_to: none`, dependência `analyzer`), `tool/api_surface/test/public_surface_test.dart`
- Modify: `lib/galley.dart`, `.pubignore` (`tool/`), `.github/workflows/ci.yml` (passo `cd tool/api_surface && dart pub get && dart test`, só na entrada `3.47.5`), `README.md` (seção "Uso")
- Test: `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`

**Decisão (Minor 2 da re-revisão):** o `analyzer` não entra no `pubspec` raiz. Ele teria de resolver junto com as versões que o `flutter_test` fixa nas duas entradas da matriz (3.47.5 e estável), e esse risco não se confere sem rodar as duas. Por isso o teste de superfície mora num pacote próprio em `tool/api_surface/`, como o `benchmark/`: analisa `lib/galley.dart` pelo `package_config.json` do pacote raiz (exige `flutter pub get` na raiz antes) e roda só no job 3.47.5. O `public_usage_test` continua no pacote raiz (só `flutter_test`).

**Interfaces:**
- Produces — `lib/galley.dart` acrescenta, sempre com `show`: leitor `GalleyController`, `GalleyReader`, `GalleyLayout`, `ReaderState`, `ReaderStatus`, `ReaderIdle`, `ReaderOpening`, `ReaderReady`, `ReaderFailed`, `ReaderEvent`, `PageChanged`, `ReaderInteraction`, `PageChangeOrigin`, `InteractionKind`, `ReaderChapter`, `PageTransition`, `PageTransitions`, `PageTurnDirection`, `EdgeTapZones`, `GalleyImageDecoder`, `PageOverlay`, `PageGeometry`; layout `ReadingMode`, `PageInsets`, `DocumentPosition`; estilo `ReaderPreferences`, `ReaderPreferenceField`, `Preference`, `PreferencePolicy`, `ReaderTheme`, `ReaderTextAlign`; erros `WorkerFailedException`, `InvalidPositionException` (via `galley_exception.dart`).

- [ ] **Step 1: Testes que falham**
  - `tool/api_surface/test/public_surface_test.dart` (`AnalysisContextCollection` sobre a raiz do repositório, resolvendo `lib/galley.dart`): para cada elemento exportado, todo tipo que aparece numa assinatura pública (construtores, campos, getters, métodos, parâmetros, supertipos) é exportado por `galley.dart` ou vem de `dart:`/`package:flutter`/`package:meta`; nenhum exportado é `BookPaginator`, `PageContent`, `PaintItem`, `MeasuredParagraph`, `TextMeasurer`, `PageSnapshot`, `PagePictureCache`, `ChapterSource`, `LayoutConfig`, `ReaderEngine`, `ReaderSession`, `PageStore`, `ChapterColors`, nem anotado `@internal`/`@visibleForTesting`; todo `export` tem `show`.
  - `public_usage_test.dart` importa **só** `package:galley/galley.dart` (e `flutter_test`): monta o exemplo da §8.2 com um EPUB do `buildEpub` aberto por `EpubBook.fromBytes`, worker e medidor reais (`tester.runAsync` para o isolate), `GalleyReader` com `PageTransitions.slide` e `EdgeTapZones(fraction: 0.28)`, `next`, `goTo`, `preferences =`, `layout =`, `toJson`/`fromJson`; chega a `ReaderReady`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; README com o trecho de uso da §8.2 e a nota de fontes do app pelo nome da família (§8.7). **Step 4:** PASS (`flutter test test/api`; `cd tool/api_surface && dart pub get && dart test`; `flutter analyze --fatal-infos`).
- [ ] **Step 5: Commit** `feat(api): API pública do leitor em lib/galley.dart`

---

### Task 23: App de exemplo — leitor com Riverpod 3 e go_router

**Modelo sugerido:** sonnet · **Onda I** (com 24 e 25)

**Files:**
- Create: `example/lib/app/{app.dart,router.dart}`, `example/lib/features/library/presentation/library_page.dart`, `example/lib/features/reader/{data/book_repository.dart,domain/reader_settings.dart,presentation/{reader_page.dart,reader_providers.dart,toc_sheet.dart,preferences_sheet.dart,reader_bars.dart}}`, `example/test/reader_page_test.dart`
- Modify: `example/lib/main.dart`, `example/pubspec.yaml` (`flutter_riverpod` ^3 e `go_router` na estável atual, por `flutter pub add`), `example/integration_test/app_test.dart`, `example/README.md`

**Interfaces:**
- Consumes: só `package:galley/galley.dart`.
- Produces (§8.12; feature-first + core + MVVM, Riverpod 3):
  - Rotas `/` (biblioteca com o EPUB embutido) e `/reader`.
  - Provedores: `bookProvider` (`FutureProvider<EpubBook>`, fecha no `onDispose`); `readerSettingsProvider` (`NotifierProvider` com `ReaderPreferences`, `GalleyLayout` e tema, mudanças por `copyWith`); `savedPositionProvider` (JSON em memória); `readerControllerProvider` (cria o `GalleyController`, `open(book, at:)`, aplica as configurações, `dispose` no `onDispose`, salva `position.toJson()` em cada `PageChanged`).
  - Leitor: barras que somem após 3 s e alternam com toque no centro, `EdgeTapZones()`, sumário com recuo (`goToTocEntry`), painel com as faixas do readlivra (tamanho 12–28 px forçado, entrelinha 1,1–2,2, letras −0,5–3, parágrafo 0–36, margem 8–44, alinhamento, temas claro/sépia/escuro/personalizado de 3 cores, família do sistema ou serifa), seletor dos três modos, indicador com `isRepaginating`, "página ~N de ~T" com `pageIsEstimate`.

- [ ] **Step 1: Testes que falham** (`example/test`): tocar no livro → `GalleyReader` e `ReaderReady`; toque no centro mostra as barras; item do sumário muda `chapter`; mudar o tema não muda `page`; trocar para rolagem mantém o capítulo. `integration_test/app_test.dart`: abre, vira 3 páginas por toque na borda, volta.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`).
- [ ] **Step 5: Commit** `feat(example): leitor de exemplo com Riverpod 3, go_router, sumário, preferências e três modos`

---

### Task 24: Benchmark de render — FPS/jank, abertura, recepção, RSS e tamanho

**Modelo sugerido:** sonnet · **Onda I**

**Files:**
- Create: `benchmark/flutter_layout/lib/render_benches.dart`
- Modify: `benchmark/flutter_layout/lib/main.dart`, `benchmark/flutter_layout/pubspec.yaml`, `benchmark/lib/src/modes/flutter_layout.dart`, `.github/workflows/bench-flutter-layout.yml`, `benchmark/size/with_galley/lib/main.dart`, `benchmark/README.md`
- Test: `benchmark/test/modes/flutter_layout_test.dart`, `benchmark/flutter_layout/test/render_benches_test.dart`

**Interfaces:**
- Consumes: API pública (22).
- Produces (§8.13, §8.14.8; I5):
  - Benchmarks do app (`flutter build linux --profile`, `xvfb-run`), com o livro grande sintético do SP5:
    - `render/first-page` — do `open` ao primeiro quadro com a página pintada (µs);
    - `render/open-jank` — quadros acima do intervalo de quadro e p99 de build/raster do `open` até `stats()` terminar (worker percorrendo o livro, GC do grupo de isolates incluída);
    - `render/chapter-receive` — para capítulos de 100 KiB e 1 MiB de XHTML: tempo do pedido à resposta no raiz menos o tempo de cálculo que o worker informa (cópia + desserialização), e o maior quadro durante a recepção;
    - `render/page-turn` — 60 viradas `slide`; p50/p90/p99 de build e raster em µs (`addTimingsCallback`) e quadros com jank;
    - `render/scroll` — rolagem animada de 20 telas, mesmas medidas;
    - `render/theme-switch` — 20 trocas claro ↔ escuro no lado a lado (6 páginas montadas): quadros com jank, maior quadro e tempo até a geração nova estar toda na tela (N3);
    - `render/rss` — `ProcessInfo.currentRss` depois de abrir e depois de 100 viradas, e `maxRss`.
  - Saída `metric=<id>/<medida> value=<n> unit=<us|count|bytes>`; `parseTimedRun` lê; BMF `first-page-us`, `open-jank-frames`, `chapter-receive-us`, `theme-switch-max-frame-us`, `frame-build-p90-us`, `frame-raster-p90-us`, `jank-frames`, `rss-bytes`. Informativo (sai 0).
  - `with_galley` monta `GalleyController` + `GalleyReader` (o tree-shaking deixa de tirar o layout).
  - `benchmark/README.md`: checklist manual de aparelho físico (Android e iOS, `flutter run --profile`): livro grande do corpus público, abertura, 100 viradas e 20 telas de rolagem, jank (overlay/DevTools), RSS (`adb shell dumpsys meminfo` / Instruments), tempo até a primeira página, o mesmo livro no leitor atual do readlivra como referência; tabela com data, aparelho e commit.

- [ ] **Step 1: Testes que falham:** `parseTimedRun` lê as linhas `metric=`; jank acima da base marca `regressed` e sai 0; `render_benches_test.dart` roda `render/page-turn` com 5 viradas e `render/chapter-receive` com um capítulo pequeno e devolve as chaves esperadas; `render/theme-switch` com 2 trocas devolve maior quadro e jank.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; rodar local (`dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`), anotar os números no README e, no relatório, se `chapter-receive` ou `open-jank` passam do orçamento (decide a pendência da Task 26); medir o job `size` local e anotar o delta (teto 2 MiB). **Step 4:** PASS (`cd benchmark && dart test -x slow`; `cd benchmark/flutter_layout && flutter test`).
- [ ] **Step 5: Commit** `feat(benchmark): FPS/jank, abertura, recepção de capítulos, RSS e app de tamanho com o leitor`

---

### Task 25: Robustez, tetos de memória e fuzz do controller

**Modelo sugerido:** opus · **Onda I**

**Files:**
- Modify: `test/features/layout/memory_counter_test.dart`; `kImageCacheMaxBytes` (8) e `kMaxCachedPictures` (15) se a medição pedir; donos das falhas encontradas
- Test: `test/features/reader/controller_fuzz_test.dart`, `test/features/reader/lifecycle_test.dart`, `test/features/layout/memory_counter_test.dart`

**Interfaces:**
- Produces: `kMaxLivePictures`, `kMaxLiveImageBytes`, `kMaxControllerParagraphs` em `memory_counter_test.dart`, calibradas (medido × 1,25, com o medido no comentário). `kMaxLiveImageBytes` conta as imagens do cache **e** as retidas pelos `Picture` vivos (registro de imagens desenhadas por entrada do `PagePictureCache`).

- [ ] **Step 1: Testes que falham**
  - Tetos: navegar 200 páginas (paginado e lado a lado) e 40 telas de rolagem → `pictures.length ≤ kMaxLivePictures`, bytes de imagem vivos ≤ `kMaxLiveImageBytes`, parágrafos medidos + de pintura (inclusive os da geração anterior durante uma troca de tema) vivos ≤ `kMaxControllerParagraphs`.
  - Ciclo de vida: `dispose` do controller → zero `Picture`, `ui.Image`, parágrafos e retenções; worker encerrado; reabrir o mesmo livro 5 vezes → `FontLoader.load` uma vez por face.
  - Fuzz `Random(42)`, 500 operações por semente, 4 sementes (`heavy` acima de 1): `next`, `previous`, `goTo` aleatório (inclusive fora do livro), `goToSpine(-1)`/`(999)`, preferências aleatórias (inclusive NaN), `layout` nos três modos, `attachViewport` com 0×0, NaN e aleatórios, `dispose`/`open` no meio → sem exceção, sem diagnóstico `error`, e no fim, com `engine.session.currentPage`, `positionOf(firstPageOfChapter(spine) + local) ≤ state.position` (índice interno, não o número exibido).
  - O fuzz do SP5 continua verde.
- [ ] **Step 2:** FAIL (ou passa: fica como guarda). **Step 3:** Corrigir nas tasks donas, com teste de regressão lá; calibrar. **Step 4:** PASS (`flutter test --exclude-tags heavy,golden`; `flutter test --tags heavy test/features/reader`).
- [ ] **Step 5: Commit** `test(reader): tetos de memória do leitor, ciclo de vida e fuzz do controller`

---

### Task 26: Pendências, README e fechamento

**Modelo sugerido:** sonnet · **Onda J** (depois de 23–25)

**Files:**
- Modify: `docs/PENDENCIAS.md`, `README.md`, `benchmark/README.md`

- [ ] **Step 1: `docs/PENDENCIAS.md`** (única task que o edita; junta os textos dos relatórios):
  - §8.15: na entrada "Remover o contorno do hífen", a correção do `LineMetrics.width` foi enviada como Skia CL 1444996 (flutter/flutter#197467); reescrever "Migrar `xml` 6.6.1 → 7.x": a 7.1.0 é de 2026-09-27 e não traz dart-xml #222/#224/#225; o mantenedor promete release antes do fim do ano.
  - Remover os resolvidos: SP4 "preferências não finitas" (4); SP6 "Hifenizadores ao paginador" e SP5 "Montagem do hifenizador dentro de um passo" (6/16); SP6 "Fontes registradas nunca saem" (7); SP6 "`flush`" e "retenção do `MatchedDocument`" (13); SP6 "Pintor e o hífen do U+00AD" (14); SP5 "`page(n)` pode devolver parágrafos que um `step` descarta" e "previsão do passo sem folga" (11); Benchmark "Teto de memória do documento… RSS no SP6" e "Job `size` e o layout" (24).
  - Seção `## SP6 — Render e API` com o que ficou: números de aparelho físico pendentes (checklist); cache de layout em disco fora do SP6 (chamada 6: 64 bits + versão do motor); U+00AD original contado como inserido no `positionAt`/`rectsFor` (`@experimental`, SP7); custo de receber capítulos do worker e da troca de tema conforme a Task 24 (se passou do orçamento: arranjos tipados por `TransferableTypedData`); `BoxDecorationItem` só com fundo/borda do layout (tema não cria fundo de caixa); bordas `groove`/`ridge`/`inset`/`outset` como `solid`; itens `linear="no"` do spine lidos na ordem do spine (não tratados); curl fora do pacote (decisão); **compatibilidade visual** com Chromium (pai §6 e §8) não entrou no SP6 — fica para o subprojeto de benchmark seguinte; SP4 "folha padrão reindexada por capítulo" e "Fundo e `list-style-image` no tema" revistos com o golden `tema-escuro` (manter ou remover conforme o resultado).
- [ ] **Step 2:** `README.md`: `| 6. Render e API pública | ✅ concluído |` (entra com o merge); `benchmark/README.md`: SP6 `[x]` (ids `render/*`, checklist manual, `with_galley`).
- [ ] **Step 3:** Verificação final: `dart format --output=none --set-exit-if-changed .`; `flutter analyze --fatal-infos`; `flutter test --exclude-tags heavy,golden`; `flutter test --tags golden`; `cd example && flutter test`; `cd benchmark && dart test -x slow`.
- [ ] **Step 4: Commit** `docs(sp6): pendências, README e checklist do benchmark`

---

## Notas de execução

- Branch `sp6/render` (já criada, com o spec). A `main` exige PR e os checks `instructions` e `ab`.
- **Ondas** (tasks da mesma onda em worktrees separados; integrar na ordem do número):
  - **A0:** 1 (códigos, exceções, `engine.dart` e imports do benchmark — base de 2, 4, 5 e da troca no `wide_paginate.dart`).
  - **A:** 2, 3, 4, 5, 6, 7, 8 — arquivos disjuntos (o `PENDENCIAS.md` fica para a 26).
  - **B:** 9, 10, 14 (dependem só da 2).
  - **C:** 11 → 12 (cadeia no `book_paginator.dart`) em paralelo com 13 (3, 4, 6, 10) e 15 (8, 9, 14).
  - **D:** 16 (6, 7, 12, 13). **E:** 17 (5, 15, 16).
  - **F:** 18 e 19 em paralelo (a 19 liga o ramo `scroll` depois de integrar a 18).
  - **G:** 20 e 21 em paralelo (ambas dependem de 18 e 19; a 20 lê a geometria que as vistas registram).
  - **H:** 22. **I:** 23, 24, 25 em paralelo. **J:** 26.
- Conflitos esperados e pequenos: a 2 toca o `_strips` e o `_blankPage` do `book_paginator.dart` (a 10 parte dela); 20 e 21 tocam arquivos diferentes do leitor, exceto `galley_page.dart` (só a 21).
- Revisão: tasks de opus (2, 9, 11–19, 21, 25) com revisor opus; as de sonnet com revisor sonnet, exceto a 22 (superfície pública), revisada por opus.
- Ao fechar, conferir o job `size` do noturno (teto de 2 MiB).

## Minors da revisão

Rodada 1 — corrigidos: 1 (adaptador de `imageSizes`, Task 16), 2 (exceção enviada como objeto, Task 13), 3 (justificativa da Task 2 refeita com a C2), 4 (bytes do livro em pedaços de 4 MiB, Task 13), 5 (folha fora do manifest → `css.missingStyleSheet`, Task 13), 6 (`copyWith` tipado com `ReaderPreferenceField`, Task 4), 7 (`position` sempre com `href`, Tasks 5 e 17), 8 (`prerecord` das vizinhas, Tasks 15 e 17), 9 (uma fatia por vez e orçamento por taxa de quadro, Task 16), 10 (regra do alvo não pronto para todos os saltos, Task 17), 11 (chave → estilo e `restart(recollectStats:)`, Task 16), 12 (gancho só por `handles`, Task 8), 13 (imagens retidas por `Picture` contadas, Task 25), 14 (anúncio da página nova e diretrizes não usadas como prova, Task 21), 15 (bordas aproximadas registradas, Tasks 14 e 26), 16 (`linear="no"` registrado, Task 26), 17 (compatibilidade visual registrada, Task 26), 18 (checagem transitiva do `engine.dart`, Task 1).

Re-revisão — Important: N1 (cor por índice de estilo, `ChapterColors` por estilo e `remap` por época: Tasks 2, 10, 13), N2 (itens sem campo de cor, conservação pela `ChapterColors`: Task 2), N3 (parágrafos de pintura por fatias do agendador, `Picture` antigo na tela, teste de orçamento e `render/theme-switch`: Tasks 14, 15, 16, 17, 24) e N4 (pedaço remontado com a paleta, teste e golden: Task 14). Minors: 1 (paleta no `ChapterInput`; `colors` só no `recolor`: Tasks 10, 13, 17), 2 (`analyzer` isolado em `tool/api_surface/`: Task 22), 3 (`onFatal` na assinatura e amarração tardia: Task 16), 4 (chave de calibração pelos dois últimos `|`: Task 16), 5 (`reader.justifyFallback`: Tasks 1 e 14), 6 (`ReaderEngine` dividido em `ReaderSession` e `PageStore`, com fachada: Task 17).

Não corrigidos: nenhum.
