# Galley SP6 — Render e API pública — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Transformar as páginas do SP5 num leitor utilizável de texto corrido: worker em isolate para documento e estilo, agendamento por quadro de ~4 ms, pintura de cada página num `RenderObject` próprio gravada em `ui.Picture`, widget e controller para página única, página dupla e rolagem contínua, preferências, navegação, posição serializável, acessibilidade, ganchos do SP7, app de exemplo e benchmark de render.

**Architecture:** Nova feature `lib/src/features/reader/` em MVVM: `domain` (estado, eventos, posição salva, agendador, extensão da rolagem — Dart puro), `data` (worker em isolate atrás de `ChapterSource`, `FrameDriver` sobre o `SchedulerBinding`, hifenizadores, imagens decodificadas, montagem do paginador) e `presentation` (`GalleyController` como view model; `GalleyReader`, vista paginada, sliver de rolagem, `RenderGalleyPage` e pintor). O SP5 ganha, em tasks próprias e cedo, os dados de pintura que faltavam, os pares de página dupla por capítulo, o `reconfigure`/`page(n)` fatiados e o caminho "só cor". O isolate raiz só mede, pagina em fatias e pinta; XML, cascata, inflate do zip e montagem de trie ficam fora dele.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47 (`dart:ui`, `widgets`, `rendering`, `scheduler`, `semantics`); runtime só `xml`, `meta` e `flutter`; `flutter_test` para widget, semântica e goldens; exemplo com `flutter_riverpod` 3 e `go_router`; benchmark no app Linux `benchmark/flutter_layout/` (SP5).

**Spec:** `docs/superpowers/specs/2026-12-01-galley-sp6-render-design.md` (pai: `2026-11-24-galley-arquitetura-design.md`; formato e convenções: `2026-11-26-galley-sp5-layout-design.md` e o plano do SP5). A §8.14 (respostas à checagem) e a §10 (chamadas) são vinculantes.

## Global Constraints

- Flutter ≥ 3.47 (mínimo do pubspec), matriz do CI com 3.47.5 e a estável; o contorno do hífen do SP5 continua até o mínimo ser ≥ 3.51.
- `dart:ui` só no isolate raiz (flutter/flutter#30604): medição e pintura lá; XML, cascata, `chapterStats`, inflate de recursos e montagem de trie **nunca** no raiz (§8.14.1).
- Sem Riverpod dentro do pacote: estado por `ChangeNotifier`/`ValueListenable`. O exemplo usa Riverpod 3 + go_router.
- `lib/galley.dart` é a única API pública e só a Task 22 o edita. Ficam internos: `BookPaginator`, `PageContent`, `PaintItem`, `MeasuredParagraph`, `TextMeasurer` (§8.2).
- Feature-first + core + MVVM: `lib/src/features/reader/{domain,data,presentation}`; o controller é o view model, o widget só renderiza. `domain/` de qualquer feature não importa `package:flutter` nem `dart:ui`.
- `dart:ui`/`package:flutter` só em: `layout/data/flutter_*`, `reader/data/` e `reader/presentation/`. O `benchmark/` (CLI, `dart compile exe`) não alcança nenhum deles nem `lib/galley.dart` (Task 1).
- Dependências de runtime do pacote: **só `xml`, `meta` e `flutter`** (nenhuma nova).
- Orçamento de **4 ms** por quadro (`kFrameBudgetMicros = 4000`); a página atual fica na tela até a alvo ficar pronta; `isRepaginating` só depois de **300 ms** (§8.14.4).
- Toque nas bordas: fração padrão **0,28** de cada lado (`EdgeTapZones(fraction: 0.28)`), desligado com `null`.
- Posição de leitura = `DocumentPosition` (spine, nó em pré-ordem, deslocamento UTF-16) + `href` do item; JSON versionado `v: 1` (§8.9). Nunca número de página.
- Lado a lado: pares **por capítulo** (cada capítulo abre vista nova); `rtl` do OPF inverte gestos, transições, bordas e a ordem do par.
- Só `GalleyException` escapa; recuperáveis viram `Diagnostic` (limite 20 por código + resumo, `LimitedDiagnosticSink`).
- `MeasuredParagraph`, `ui.Picture` e `ui.Image` têm dono e `dispose`; `dispose` do controller libera tudo; `open` de outro livro descarta o anterior.
- Goldens com a tag `golden`, gerados e conferidos só no job Linux 3.47.5 do CI, com as fontes de `test/fixtures/fonts/` (`loadRealFonts`).
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português; `dart format`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy` verdes em todo commit; gates do SP2 valem.

## Review Focus

1. **Tamanho de tela degenerado ou mudando no meio do trabalho** (`open` antes de haver tamanho, 0×0, NaN, rotação durante a abertura, redimensionar durante um `reconfigure` em andamento): nada lança, a página atual continua na tela, a posição se mantém e o leitor termina pronto (Tasks 17 e 18).
2. **Interação mais rápida que o layout** (50 `next()` antes de a página existir, `goTo` durante repaginação, três trocas de preferência seguidas, `dispose` no meio do `open`): sem exceção nem vazamento, vale o último pedido, termina na página certa e cada mudança real gera um `pageChanged` só (Task 17).
3. **Bordas do livro e capítulos vazios** (próxima na última página, anterior na primeira, livro sem nenhuma página legível, capítulo de 0 páginas no meio, capítulo de páginas ímpares no lado a lado): sem `RangeError`, `isFirstPage`/`isLastPage` corretos, o arraste resiste e volta (Tasks 17 e 18).
4. **Posição salva que não casa** (outro livro, JSON de outra versão, tipos errados, números negativos ou enormes, nó além do capítulo): cai no início do capítulo mais próximo com `reader.positionMismatch`, ou `InvalidPositionException` no `fromJson` malformado (Tasks 5 e 17).
5. **Imagem hostil** (bytes corrompidos, 10000×10000, AVIF sem gancho, gancho que lança ou responde depois de a página sair): o espaço fica reservado, um diagnóstico por caminho, nenhum quadro perdido e o cache nunca passa do teto (Tasks 8 e 15).

---

## Estrutura de arquivos

```
lib/src/engine.dart                              # barril interno puro para o benchmark (Task 1)
lib/src/features/container/domain/epub_origin.dart   # origem do livro para o worker (Task 3)
lib/src/features/style/domain/preference_validation.dart  # NaN/∞ com diagnóstico (Task 4)
lib/src/features/layout/domain/page_geometry.dart    # positionAtPoint, rectsForRange (Task 9)
lib/src/features/reader/
  domain/document_languages.dart  # idiomas de um documento (Task 6)
  domain/saved_position.dart      # resolveSavedPosition (Task 5)
  domain/reader_state.dart        # ReaderState, ReaderStatus, eventos (Task 17)
  domain/galley_layout.dart       # GalleyLayout → LayoutConfig (Task 17)
  domain/layout_scheduler.dart    # fatias por quadro sobre o paginador (Task 16)
  domain/estimate_job.dart        # estatísticas do worker → setEstimates (Task 16)
  domain/scroll_extent.dart       # ScrollExtentModel (Task 19)
  domain/page_semantics.dart      # texto de leitura da página (Task 21)
  data/chapter_source.dart        # ChapterSource, ChapterPriority, RestyleKind (Task 13)
  data/chapter_pipeline.dart      # documento + estilo por capítulo, Dart puro (Task 13)
  data/isolate_chapter_source.dart  # worker de longa duração (Task 13)
  data/hyphenator_pool.dart       # tries montadas em isolate (Task 6)
  data/image_cache.dart           # GalleyImageDecoder, DecodedImageCache (Task 8)
  data/frame_driver.dart          # FrameDriver, SchedulerFrameDriver (Task 16)
  data/paginator_factory.dart     # buildPaginator, chapterProviderOver (Task 16)
  presentation/painting/page_painter.dart   # paintPage (Task 14)
  presentation/page/galley_page.dart        # PageSnapshot, PagePictureCache, RenderGalleyPage, PageOverlay (Task 15)
  presentation/galley_controller.dart       # view model (Task 17)
  presentation/page_transition.dart         # PageTransition, slide/fade/none (Task 18)
  presentation/galley_paged_view.dart       # swipe, bordas, RTL, lado a lado (Task 18)
  presentation/galley_reader.dart           # widget público (Task 18; ramo de rolagem na 19)
  presentation/scroll/galley_scroll_view.dart  # RenderGalleyScrollSliver (Task 19)
test/support/fake_frame_driver.dart, test/support/reader_fixture.dart  # Task 16/17
test/features/reader/goldens/                 # goldens (Task 14)
example/lib/{app,features/library,features/reader}/  # leitor de exemplo (Task 23)
benchmark/flutter_layout/lib/render_benches.dart     # FPS/jank, RSS, 1ª página (Task 24)
```

**Convenções de teste.** Controller e widgets usam `FakeTextMeasurer` + `FakeClock(microsPerChar)` + `FakeFrameDriver` + `InProcessChapterSource` (mesmo código do worker, sem isolate) sobre livros do `buildEpub` (`test/support/reader_fixture.dart`, Task 17: `Future<EpubBook> readerBook({int chapters = 3, int linesPerChapter = 100, String css = '', Map<String, Object> extra = const {}})` com `wordsForLines`), página 448×624 e margens 24 do SP5 (30 linhas por página). Com o medidor falso o pintor não desenha texto (só `FlutterMeasuredParagraph` é pintável); goldens e testes de tinta usam `FlutterTextMeasurer` + `loadRealFonts()`.

---

### Task 1: Fronteira puro/Flutter, códigos e exceções do leitor, pendências da §8.15

**Modelo sugerido:** sonnet · **Paralelo:** onda A (com 2–8)

**Files:**
- Create: `lib/src/engine.dart`, `test/architecture/layering_test.dart`
- Modify: todo arquivo de `benchmark/lib`, `benchmark/bin`, `benchmark/tool` e `benchmark/test` que importa `package:galley/galley.dart`; `lib/src/core/diagnostics/diagnostic_codes.dart`; `lib/src/core/errors/galley_exception.dart`; `benchmark/test/suites_layout_test.dart`; `docs/PENDENCIAS.md`
- Test: `test/architecture/layering_test.dart`, `benchmark/test/suites_layout_test.dart`

**Interfaces:**
- Produces:
  - `lib/src/engine.dart`: reexporta, com os mesmos `show`, tudo o que `lib/galley.dart` exporta hoje, mais o que o benchmark já usa de `lib/src` (o implementador lista pelos imports). É interno (não é API); existe para o `benchmark/` continuar compilando com `dart compile exe` depois que `galley.dart` exportar widgets.
  - `DiagnosticCodes`: `readerInvalidPreference = 'reader.invalidPreference'` (warning), `readerPositionMismatch = 'reader.positionMismatch'` (warning), `readerWorkerRestarted = 'reader.workerRestarted'` (warning). Todos os códigos novos do SP6 entram aqui, para as tasks paralelas não colidirem no arquivo.
  - `GalleyException`: `final class WorkerFailedException extends GalleyException` (worker morreu duas vezes) e `final class InvalidPositionException extends GalleyException` (JSON de posição malformado), com mensagem em pt-BR como as irmãs.

- [ ] **Step 1: Testes que falham**
  - `layering_test.dart`: nenhum arquivo em `lib/src/features/*/domain/` importa `package:flutter/` ou `dart:ui`; `dart:ui`/`package:flutter` só aparecem em `lib/src/features/layout/data/flutter_*.dart`, `lib/src/features/reader/data/**` e `lib/src/features/reader/presentation/**` (e em `lib/galley.dart`).
  - `suites_layout_test.dart` ganha: nenhum arquivo do `benchmark/` (fora `benchmark/flutter_layout/` e `benchmark/size/`) importa `package:galley/galley.dart`, `package:flutter/`, `dart:ui` ou `features/reader/`.
  - `DiagnosticCodes` novos com os valores acima; `WorkerFailedException('x') is GalleyException`.
- [ ] **Step 2:** FAIL (`flutter test test/architecture`; `cd benchmark && dart test test/suites_layout_test.dart`).
- [ ] **Step 3:** Criar `engine.dart`, trocar os imports do benchmark, acrescentar códigos e exceções.
- [ ] **Step 4: `docs/PENDENCIAS.md` (§8.15).** Na entrada "Remover o contorno do hífen", trocar a frase sobre a branch local por: a correção do `LineMetrics.width` foi enviada como Skia CL 1444996 (flutter/flutter#197467). Reescrever "Migrar `xml` 6.6.1 → 7.x": a 7.1.0 é de 2026-09-27 e **não** traz dart-xml #222/#224/#225; o mantenedor promete release antes do fim do ano; migrar quando sair a versão com os três.
- [ ] **Step 5:** PASS (`flutter test test/architecture`; `cd benchmark && dart test -x slow && dart compile exe bin/bench_runner.dart -o /tmp/bench_runner`).
- [ ] **Step 6: Commit** `chore(sp6): benchmark sem galley.dart, códigos e exceções do leitor e pendências da §8.15`

---

### Task 2: SP5 — dados de pintura completos

**Modelo sugerido:** opus · **Paralelo:** onda A

**Files:**
- Modify: `lib/src/features/layout/domain/paint_items.dart`, `text_measurer.dart`, `fake_text_measurer.dart`, `block_layout.dart`, `book_paginator.dart` (`_strips`, `_Owned`, `_FlowMeasurer`), `lib/src/features/layout/data/flutter_text_measurer.dart`, `test/support/counting_measurer.dart`
- Test: `test/features/layout/domain/paint_data_test.dart`, `test/features/layout/data/flutter_text_measurer_test.dart`

**Interfaces:**
- Consumes: `StyledDocument` (SP4), `FontContext`, `TextStyleSpec` (SP5).
- Produces:
  - `ListMarkerItem(String text, int style, double x, double baseline, {required TextStyleSpec textStyle})` — `textStyle` resolvido no layout (famílias pelo `FontContext`, cor do elemento): o pintor não precisa do `StyledDocument`, que fica no worker.
  - `BorderSide.color` nunca é −1 numa `PageContent`: o layout resolve `currentcolor` pela `color` calculada do elemento `node` do `BoxDecorationItem` (§8.3).
  - `ImageItem(String path, LayoutRect rect, int objectFit, {String? alt})` — `alt` do `ImageBox`.
  - `PositionSpan(LayoutRect rect, int node, int start, int end, {int paragraph = -1, int textStart = -1})` — `paragraph` indexa `PageContent.paragraphs` (−1 em imagem); `textStart` é o deslocamento no texto do parágrafo que corresponde a `start`.
  - `MeasuredParagraph` ganha `String get text` (o texto do `ParagraphSpec`, com U+00AD e U+FFFC), `int offsetAt(double x, double y)` (deslocamento UTF-16 mais próximo, como `getPositionForOffset`) e `List<LayoutRect> boxesFor(int start, int end)` (como `getBoxesForRange`). O falso implementa pela grade dele; `_Owned` e `CountingMeasurer` delegam.

- [ ] **Step 1: Testes que falham** (`styledChapter`, medidor falso salvo indicação)
  - `<ul style="color:#f00"><li>a</li></ul>` → o `ListMarkerItem` tem `textStyle.color == 0xFFFF0000` e `textStyle.fontSize == 16`.
  - `<div style="color:blue;border:1px solid">x</div>` → os 4 lados com `color == 0xFF0000FF`; no corpus do `end_to_end_test` nenhum `BorderSide.color == -1` em nenhuma página dos três modos.
  - `<img src="a.png" alt="Mapa">` com tamanho legível → `ImageItem.alt == 'Mapa'`.
  - `wordsForLines(3)`: o `PositionSpan` da linha 1 tem `paragraph` válido e `textStart == 50`; o de uma imagem tem `paragraph == -1`.
  - Falso: `wordsForLines(2)` em 400 → `offsetAt(9, 1) == 1`, `offsetAt(9, 20) == 51`; `boxesFor(0, 4) == [LayoutRect(0, 0, 32, 19.2)]`.
  - Real (`flutter_text_measurer_test.dart`, `loadRealFonts`): `offsetAt`/`boxesFor` iguais a `getPositionForOffset`/`getBoxesForRange` do `ui.Paragraph` em 3 pontos e 2 intervalos; `text` igual ao do spec.
  - As modificações em `_strips` preservam os campos novos (faixa de rolagem com marcador e imagem).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout`, inclusive conservação e fuzz).
- [ ] **Step 5: Commit** `feat(layout): itens de pintura autossuficientes (estilo do marcador, currentcolor, alt, deslocamentos no parágrafo)`

---

### Task 3: Container — origem do livro para o worker

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Create: `lib/src/features/container/domain/epub_origin.dart`
- Modify: `lib/src/features/container/domain/epub_book.dart`
- Test: `test/features/container/epub_origin_test.dart`

**Interfaces:**
- Produces:
  - `sealed class EpubOrigin`; `final class EpubFileOrigin extends EpubOrigin { const EpubFileOrigin(this.path); final String path; }`; `final class EpubBytesOrigin extends EpubOrigin { const EpubBytesOrigin(this.bytes); final Uint8List bytes; }`.
  - `EpubBook`: `@internal EpubOrigin? get origin` (preenchido por `open` e `fromBytes`; `null` em `fromSource`) e `@internal Future<Uint8List> readAllBytes()` (lê a `ByteSource` inteira; usado quando `origin == null`; livro fechado → `BookClosedException`).

- [ ] **Step 1: Testes que falham:** `EpubBook.open(arquivo)` → `EpubFileOrigin(path)` com o mesmo caminho; `fromBytes(b)` → `EpubBytesOrigin` com `identical(bytes, b)`; `fromSource` → `null` e `readAllBytes()` igual aos bytes; `readAllBytes` depois de `close` → `BookClosedException`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/container`).
- [ ] **Step 5: Commit** `feat(container): origem do livro (caminho ou bytes) para o worker`

---

### Task 4: Preferências — igualdade, diferença só de cor e validação

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Create: `lib/src/features/style/domain/preference_validation.dart`
- Modify: `lib/src/features/style/domain/reader_preferences.dart`, `docs/PENDENCIAS.md`
- Test: `test/features/style/domain/reader_preferences_test.dart`

**Interfaces:**
- Produces:
  - `ReaderPreferences`: `operator ==`/`hashCode` (inclui `genericFamilies` por conteúdo); `ReaderPreferences copyWith({Object? fontFamily = _keep, Object? fontSize = _keep, … um por campo})` — sentinela privada `_keep`; passar `null` limpa o campo.
  - `bool ReaderPreferences.onlyColorsDiffer(ReaderPreferences other)` — `true` se a única diferença é `theme` (cores ou política).
  - `ReaderPreferences sanitizePreferences(ReaderPreferences p, DiagnosticSink sink)` — campos `double` não finitos, e `fontSize`/`lineHeight` ≤ 0, viram `null` com um `reader.invalidPreference` por campo (mensagem com o nome do campo); o resto intacto.

- [ ] **Step 1: Testes que falham:** duas instâncias com os mesmos valores (mapas distintos de mesmo conteúdo) são `==` e têm o mesmo `hashCode`; `copyWith(fontSize: null)` limpa só `fontSize`; `onlyColorsDiffer`: tema claro × escuro → `true`, tema + `fontSize` → `false`, iguais → `false`; `sanitizePreferences` com `fontSize: Preference(double.nan)` e `letterSpacing: Preference(double.infinity)` → os dois `null`, 2 diagnósticos, `lineHeight` válido mantido.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; remover de `docs/PENDENCIAS.md` (SP4) "Sem diagnóstico para preferências não finitas". **Step 4:** PASS (`flutter test test/features/style`).
- [ ] **Step 5: Commit** `feat(style): igualdade, copyWith e validação das preferências do leitor`

---

### Task 5: Posição de leitura em JSON e resolução da posição salva

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Create: `lib/src/features/reader/domain/saved_position.dart`
- Modify: `lib/src/features/layout/domain/document_position.dart`
- Test: `test/features/layout/domain/document_position_json_test.dart`, `test/features/reader/domain/saved_position_test.dart`

**Interfaces:**
- Produces:
  - `DocumentPosition(int spineIndex, int node, int offset, {String? href})` — `href` é só conferência: **fora** de `==`, `hashCode` e `compareTo`; `DocumentPosition withHref(String? href)`.
  - `static const int jsonVersion = 1`; `Map<String, Object?> toJson()` → `{'v': 1, 'spine': s, 'href': h, 'node': n, 'offset': o}`; `static DocumentPosition fromJson(Object? json)` — mapa com `v == 1`, inteiros ≥ 0 em `spine`/`node`/`offset`, `href` `String` ou ausente; qualquer outra coisa → `InvalidPositionException` (Task 1).
  - `({DocumentPosition position, bool exact}) resolveSavedPosition(DocumentPosition saved, List<String> spineHrefs, {DiagnosticSink? sink})` (§8.14.9): `href` presente e achado → aquele índice com nó e deslocamento mantidos (`exact` se o índice era o mesmo); `href` ausente no livro → índice limitado a `[0, length − 1]`, início do item (`node 0, offset 0`), `reader.positionMismatch`; sem `href` → índice limitado; spine vazio → `DocumentPosition(0, 0, 0)`. O nó além do capítulo é tratado pelo controller (Task 17).

- [ ] **Step 1: Testes que falham**
  - Ida e volta por `jsonEncode`/`jsonDecode` com e sem `href`; `DocumentPosition(1, 2, 3, href: 'a') == DocumentPosition(1, 2, 3)`.
  - `fromJson`: `{'v': 2, …}`, `'node': -1`, `'spine': '1'`, `'offset': 1.5`, `null`, `[]` → `InvalidPositionException`.
  - `resolveSavedPosition`: spine `['a.xhtml', 'b.xhtml', 'c.xhtml']`; salvo `(0, 9, 4, href: 'b.xhtml')` → `(1, 9, 4)`, sem diagnóstico; `href: 'x.xhtml'` com índice 7 → `(2, 0, 0)` e 1 `reader.positionMismatch`; sem `href`, índice −3 → `(0, 9, 4)`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout/domain/document_position_json_test.dart test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): posição de leitura em JSON versionado e resolução da posição salva`

---

### Task 6: Hifenizadores fora do quadro

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Create: `lib/src/features/reader/data/hyphenator_pool.dart`, `lib/src/features/reader/domain/document_languages.dart`
- Modify: `lib/src/features/layout/data/hyphenation/hyphenation_catalog.dart`
- Test: `test/features/reader/data/hyphenator_pool_test.dart`, `test/features/reader/domain/document_languages_test.dart`

**Interfaces:**
- Consumes: `HyphenationCatalog`, `LiangHyphenator.buildSteps` (SP5).
- Produces:
  - `HyphenationCatalog.buildForKey(String key)` (o `_build` atual, público) e `HyphenationCatalog.adopt(String key, Hyphenator h)` (o `forLanguage` passa a devolver o adotado).
  - `final class HyphenatorPool { HyphenatorPool({Future<Hyphenator?> Function(String key)? build}); Future<void> ensure(Iterable<String> languageTags); Hyphenator? lookup(String tag); int get syncBuilds; }` — `build` padrão `Isolate.run(() => HyphenationCatalog.buildForKey(key))` (a trie volta pelo `Isolate.exit`, sem cópia); cache **por processo** (`static`), adotado no catálogo; `lookup` de chave conhecida e ainda não montada monta na hora (rede de segurança) e conta `syncBuilds`.
  - `Set<String> documentLanguages(ParsedDocument d, {String? bookLanguage})` — `lang`/`xml:lang` de todos os elementos, o idioma do `<html>` e `bookLanguage`, sem vazios.

- [ ] **Step 1: Testes que falham**
  - `ensure(['de-CH', 'de-1901'])` com `build` falso que conta → 1 montagem (`de-1996`); `lookup('de')` devolve o mesmo objeto; `syncBuilds == 0`.
  - Com o `build` padrão (isolate real): depois de `ensure(['de'])`, `LiangHyphenator.buildSteps` **do isolate do teste** não mudou e `lookup('de').breakpoints('Silbentrennung')` é igual ao do catálogo montado localmente.
  - `lookup('it')` → `null`; `lookup('pt')` sem `ensure` → monta e `syncBuilds == 1`.
  - `documentLanguages` de `<html lang="pt"><p xml:lang="en">a</p><p lang="">b</p></html>` com `bookLanguage: 'fr'` → `{'pt', 'en', 'fr'}`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader test/features/layout/data/hyphenator_test.dart`).
- [ ] **Step 5: Commit** `feat(reader): hifenizadores montados em isolate e reaproveitados no processo`

---

### Task 7: Fontes do livro registradas uma vez por processo, por hash

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Modify: `lib/src/features/layout/domain/font_registry.dart`, `docs/PENDENCIAS.md`
- Test: `test/features/layout/domain/font_registry_test.dart`

**Interfaces:**
- Produces:
  - `final class FontLoadCache { bool contains(String family, String digest); void add(String family, String digest); static final FontLoadCache process; }` — chave (família interna, SHA-1 hex dos bytes).
  - `FontRegistry(FontLoader loader, ResourceBytes read, {DiagnosticSink? sink, FontLoadCache? cache, Future<String?> Function(String path)? digest})` — com `cache` e `digest`: pede o `digest` **antes** de ler os bytes; (família, digest) já no cache → nem lê nem carrega; carga bem-sucedida entra no cache. Sem `digest`, calcula o SHA-1 dos bytes lidos (`container/data/crypto/sha1.dart`). O worker (Task 13) fornece o `digest`, para o SHA-1 não rodar no raiz.

- [ ] **Step 1: Testes que falham** (carregador falso): dois `FontRegistry` com o mesmo `FontLoadCache` e o mesmo livro → `load` 1 vez e, no segundo, `read` 0 vezes; mesma família com bytes diferentes (regular e negrito) → 2 cargas; carga que devolve `false` não entra no cache (a próxima tenta de novo); sem `cache`, comportamento igual ao do SP5 (testes atuais passam).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; remover de `docs/PENDENCIAS.md` (SP6) "Fontes registradas no motor nunca saem". **Step 4:** PASS (`flutter test test/features/layout`).
- [ ] **Step 5: Commit** `feat(layout): fontes do livro registradas uma vez por processo, por hash dos bytes`

---

### Task 8: Imagens — decodificação no tamanho de destino, gancho do app e cache

**Modelo sugerido:** sonnet · **Paralelo:** onda A

**Files:**
- Create: `lib/src/features/reader/data/image_cache.dart`
- Test: `test/features/reader/data/image_cache_test.dart`

**Interfaces:**
- Consumes: `ResourceBytes` (SP5), `DiagnosticSink`, `DiagnosticCodes.layoutImageUnreadable`/`layoutUnsupported`.
- Produces:
  - `abstract interface class GalleyImageDecoder { Future<ui.Image?> decode(Uint8List bytes, {required String path, String? mediaType, required int targetWidth, required int targetHeight}); }` — público (Task 22). Tentado **primeiro**; `null` → decodificador do Flutter.
  - `const int kImageCacheMaxBytes = 64 * 1024 * 1024;` (valor inicial; a Task 25 mede e ajusta) e `const int kMaxDecodeSide = 4096;`
  - `final class DecodedImageCache { DecodedImageCache({required ResourceBytes read, GalleyImageDecoder? decoder, String? Function(String path)? mediaTypeOf, DiagnosticSink? sink, int maxBytes = kImageCacheMaxBytes}); ui.Image? lookup(String path, int width, int height); Future<ui.Image?> request(String path, int width, int height); Stream<String> get arrivals; int get bytes; void clear(); void dispose(); }` — chave (caminho, largura, altura em px físicos, cada lado limitado a `kMaxDecodeSide` mantendo a proporção); padrão `ui.instantiateImageCodec(bytes, targetWidth:, targetHeight:)`; LRU por bytes (`w × h × 4`), o despejado recebe `dispose`; pedidos iguais em andamento compartilham o `Future`; falha → `null` e `layout.imageUnreadable` **uma vez por caminho**; SVG (tipo `image/svg+xml` ou bytes começando por `<svg`/`<?xml`) → `null`, `layout.unsupported` uma vez, sem chamar decodificador (§8.8); `arrivals` emite o caminho de cada imagem que entrou.

- [ ] **Step 1: Testes que falham** (`flutter test`, codec real; PNGs montados no teste)
  - PNG 2×2 pedido em 1×1 → `ui.Image` 1×1; `lookup` depois devolve a mesma.
  - Gancho que devolve uma imagem 3×3 para `image/avif` → usada; para PNG devolve `null` → decodificação padrão; gancho que lança → tratado como `null`.
  - Bytes corrompidos pedidos 2 vezes → `null` e 1 `layout.imageUnreadable`.
  - Teto 10 MB e 3 imagens de 4 MB → a primeira despejada (`lookup` `null`, `dispose` chamado), `bytes ≤ 10 MB`.
  - Dois `request` simultâneos da mesma chave → `read` chamado 1 vez.
  - SVG → `null`, 1 `layout.unsupported`, decodificador não chamado.
  - Review Focus 5: PNG de cabeçalho 10000×10000 pedido em 10000×10000 → decodificado em ≤ 4096 de lado; `dispose()` com pedido em andamento → o resultado que chega depois é descartado (`dispose` da imagem), sem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader/data`).
- [ ] **Step 5: Commit** `feat(reader): imagens decodificadas no tamanho de destino, gancho do app e cache LRU`

---

### Task 9: Geometria da página — posição sob um ponto e caixas de um intervalo

**Modelo sugerido:** opus · **Paralelo:** onda B (depois da 2; com 10 e 14)

**Files:**
- Create: `lib/src/features/layout/domain/page_geometry.dart`
- Test: `test/features/layout/domain/page_geometry_test.dart`

**Interfaces:**
- Consumes: `PositionSpan.paragraph`/`textStart`, `MeasuredParagraph.text`/`offsetAt`/`boxesFor` (Task 2).
- Produces (coordenadas da página, origem no canto da página; os itens estão em coordenadas do conteúdo e são deslocados por `(clip.left, clip.top)`):
  - `DocumentPosition? positionAtPoint(PageContent page, double x, double y)` — o `PositionSpan` cuja caixa contém o ponto (senão o da linha mais próxima na vertical e, nela, o mais próximo na horizontal); em texto, `offsetAt` do parágrafo convertido para o nó contando a partir de `textStart` e pulando U+00AD e U+FFFC do texto do parágrafo; em imagem, `(nó, 0)`; página sem trechos → `null`. O `spineIndex` vem de `page.start`.
  - `List<LayoutRect> rectsForRange(PageContent page, DocumentPosition start, DocumentPosition end)` — trechos inteiramente dentro → a caixa do trecho; parciais → `boxesFor` do parágrafo no intervalo convertido; vazio se nada da página está no intervalo.
- Limitação registrada (Task 26): U+00AD **original** do texto (`hyphens: manual`) é contado como inserido — erro de 1 unidade por U+00AD original; aceitável enquanto `@experimental` (§8.11).

- [ ] **Step 1: Testes que falham** (medidor falso, `wordsForLines(3)`)
  - Ponto no meio da 2ª palavra da linha 1 → `DocumentPosition(spine, nóDoTexto, 55)` ±1.
  - Ponto à esquerda da margem na altura da linha 2 → início da linha 2 (offset 100); abaixo do texto → fim da última linha.
  - `rectsForRange` de (nó, 10) a (nó, 60) → 2 caixas: linha 0 de x 80 a 392 e linha 1 de 0 a 80 (deslocadas pela margem 24).
  - Parágrafo `hyphens:auto` (pt, `extraordinariamente`): a ida e volta `positionAtPoint` ↔ `rectsForRange` cai no mesmo deslocamento do nó (os U+00AD inseridos não contam).
  - Imagem: ponto dentro → `(nó do img, 0)`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout/domain/page_geometry_test.dart`).
- [ ] **Step 5: Commit** `feat(layout): posição sob um ponto e caixas de um intervalo na página`

---

### Task 10: SP5 — pares por capítulo, extensão da rolagem, resumo do capítulo

**Modelo sugerido:** sonnet · **Paralelo:** onda B (depois da 2; com 9 e 14). Cadeia 10 → 11 → 12 no `book_paginator.dart`.

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`, `lib/src/features/layout/domain/page_index.dart`
- Test: `test/features/layout/domain/reading_modes_test.dart`, `test/features/layout/domain/book_paginator_test.dart`

**Interfaces:**
- Produces:
  - `Spread BookPaginator.spreadOf(int page)` (§8.14.3) — pares pela página **local** do capítulo: local par abre a vista, a seguinte do mesmo capítulo fecha; última página de capítulo ímpar fica com o outro lado `null`; `rtl` espelha (local par à direita). O par de uma página não muda depois que ela existe.
  - `final class ChapterSummary { const ChapterSummary({required int styleHash, required int nodeCount, required PageMargins? pageMargins, required double rootFontSize}); factory ChapterSummary.of(ChapterInput input); }` e `typedef ChapterSummaryProvider = Future<ChapterSummary> Function(int spineIndex);` — substitui o `_Known` interno (mesmos campos).
  - `int? nodeCountOf(int spine)` (do resumo conhecido); `double? scrollExtentOf(int spine)` (modo `scroll`: altura exata da faixa do capítulo, margens e `kScrollChapterGap` incluídos, guardada no `PageIndex` ao completar; `null` antes; 0 para capítulo sem páginas); `double scrollStripHeightOf(int page)` (= `viewportHeight`, exceto a última faixa do capítulo).
  - `int estimatedPageNumberOf(int page)` — páginas para exibir antes do capítulo de `page` (exatas nos completos, estimadas nos outros, a mesma conta do `estimatedTotalPages`) + página local.

- [ ] **Step 1: Testes que falham**
  - Capítulos de 3, 2 e 5 páginas, `ltr`: `spreadOf(2) == Spread(left: 2, right: null)`, `spreadOf(3) == (3, 4)`, `spreadOf(5) == (5, 6)`; `rtl`: `spreadOf(3) == (left: 4, right: 3)`.
  - Paginação incremental (passos de 1.000 µs): o `spreadOf` de toda página já existente é igual antes e depois de cada passo seguinte.
  - `scroll` com capítulos de 100 e 45 linhas: `scrollExtentOf(0)` igual à altura total do capítulo 0 do teste atual de rolagem, `scrollStripHeightOf` da última faixa = resto; capítulo vazio → 0.
  - `nodeCountOf` igual a `document.tree.nodeCount` depois de carregado; `null` antes.
  - Estimativas `[10, 10, 10]`, só o capítulo 0 paginado com 12 páginas, página 0 do capítulo 1 ainda não paginada → `estimatedPageNumberOf` da primeira página dele quando existir = 12.
  - Testes antigos de pares globais atualizados para a regra nova.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout`).
- [ ] **Step 5: Commit** `feat(layout): pares do lado a lado por capítulo, extensão da rolagem e resumo do capítulo`

---

### Task 11: SP5 — `reconfigure` e `page(n)` fatiados

**Modelo sugerido:** opus · **Depois da 10**

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`; chamadores de `reconfigure`/`page` em `test/`, `benchmark/lib/src/suites/layout_suites.dart`, `benchmark/flutter_layout/lib/`
- Test: `test/features/layout/domain/sliced_paginator_test.dart`

**Interfaces:**
- Consumes: `ChapterSummary`, `ChapterSummaryProvider` (Task 10).
- Produces (§8.14.4):
  - `BookPaginator({…, ChapterSummaryProvider? summaries})` — com `summaries`, o `reconfigure` com provedor novo pede **resumos** (não capítulos) dos itens antes do de `keep`.
  - `Future<void> reconfigure({LayoutConfig? config, ChapterProvider? provider, required DocumentPosition keep})` — só zera, restaura do cache, ajusta `keep` (Revisão 4) e passa a mirar nele; **não mede nada**. A página de `keep` sai pelos `step(target: keep)` seguintes (`pageOf(keep) != null`).
  - `@visibleForTesting Future<int> reconfigureNow({…})` — o comportamento antigo (reconfigura e pagina até `keep` sem orçamento), para testes e benchmark.
  - `PageContent? pageIfReady(int n)` (síncrono, da janela) e `Future<PageContent?> preparePage(int n, {int budgetMicros = 4000})` — refaz o capítulo de `n` dentro do orçamento e devolve a página quando pronta, `null` enquanto não (chamar de novo no próximo quadro). `page(n)` continua, sem orçamento.
  - `const double kBudgetSafetyFraction = 0.9;` — `step` e `preparePage` param ao prever que a próxima unidade passa de 90% do orçamento (pendência do SP5 "a previsão do passo não tem folga").

- [ ] **Step 1: Testes que falham** (`FakeClock`, `FakeTextMeasurer(microsPerChar: 1)`, livro de 5 capítulos de 300 linhas)
  - Depois de `await reconfigure(config: fonte 24, keep: p)` com cache vazio, `layoutCalls` não mudou; `step(target: p, budgetMicros: 4000)` repetido → cada passo avança o relógio ≤ 4.000 µs e, ao fim, a página de `p` contém `p`.
  - `preparePage(200)` fora da janela, em fatias de 4.000 µs → cada chamada ≤ 4.000 µs no relógio; a página final tem os mesmos `TextLinesItem` que `page(200)` num paginador gêmeo.
  - Com `summaries`: `reconfigure(provider: novo, keep: início do capítulo 4)` chama o resumo dos capítulos 0–3 e o provedor de capítulo 0 vezes durante o `reconfigure`.
  - Folga: 100 blocos de 500 caracteres com orçamento 4.000 → `budgetOverruns == 0` e nenhum passo > 4.000.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; trocar os chamadores para `reconfigureNow` ou para o laço de passos. **Step 4:** PASS (`flutter test test/features/layout`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `feat(layout): reconfigure e page(n) fatiados pelo orçamento do quadro`

---

### Task 12: SP5 — caminho "só cor"

**Modelo sugerido:** opus · **Depois da 11**

**Files:**
- Modify: `lib/src/features/layout/domain/book_paginator.dart`
- Test: `test/features/layout/domain/recolor_test.dart`

**Interfaces:**
- Produces (§8.14.5):
  - `Future<bool> BookPaginator.recolor({required ChapterProvider provider, required DocumentPosition keep})` — pede ao provedor novo os capítulos com estado em memória e compara `ChapterSummary.styleHash`; algum diferente → devolve `false` sem mudar nada (o chamador cai no `reconfigure`). Senão troca o provedor, **mantém índice e caches**, descarta as páginas guardadas (parágrafos com `dispose`: a cor está no `ui.Paragraph`) e as da janela são refeitas pelo `step`/`preparePage` seguintes.
  - `int get recolorMismatches` — capítulo carregado depois cujo `styleHash` não bate com o conhecido: o capítulo é zerado no índice e repaginado (e conta).

- [ ] **Step 1: Testes que falham** (provedor de `styledChapter` com `ReaderPreferences(theme: …)`)
  - Claro → escuro: `recolor` devolve `true`; `startOf` de todas as páginas igual; refazer a janela mede no máximo os parágrafos das páginas dela; o `ListMarkerItem.textStyle.color` e a borda `currentcolor` trazem a cor nova.
  - Provedor com tema **e** fonte 1,2 → `false`, índice e páginas guardadas intactos.
  - Capítulo fora da memória que muda de hash → `recolorMismatches == 1` e as páginas dele refeitas.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout`).
- [ ] **Step 5: Commit** `feat(layout): caminho só cor — tema novo sem repaginar`

---

### Task 13: Worker em isolate — `ChapterSource`

**Modelo sugerido:** opus · **Paralelo:** onda C (depois de 3, 4 e 10; com 11, 12, 14, 15)

**Files:**
- Create: `lib/src/features/reader/data/chapter_source.dart`, `chapter_pipeline.dart`, `isolate_chapter_source.dart`
- Modify: `docs/PENDENCIAS.md`
- Test: `test/features/reader/data/chapter_source_contract.dart` (contrato compartilhado), `test/features/reader/data/in_process_chapter_source_test.dart`, `test/features/reader/data/isolate_chapter_source_test.dart`

**Interfaces:**
- Consumes: `EpubOrigin`, `EpubBook.readAllBytes` (Task 3); `ReaderPreferences.onlyColorsDiffer` (Task 4); `documentLanguages` (Task 6); `ChapterSummary.of` (Task 10); `parseDocument`, `BookStyleContext`, `matchDocument`, `restyle`, `MatchedDocument.isValidFor`, `chapterStats`, `resolveImageSizes`, `sha1`.
- Produces (§8.14.1):
  - `enum ChapterPriority { target, prefetch, background }`; `enum RestyleKind { colorsOnly, metrics }`.
  - `abstract interface class ChapterSource { Future<ChapterInput> chapter(int spine, {ChapterPriority priority = ChapterPriority.target}); Future<ChapterSummary> summary(int spine); Stream<(int, ChapterStats)> stats(); Future<Set<String>> languages(int spine); Future<int?> nodeOfId(int spine, String id); Future<Map<String, ImageSize?>> imageSizes(List<String> paths); Future<Uint8List?> resource(String path); Future<String?> digest(String path); Future<RestyleKind> restyle(ReaderPreferences preferences, StyleEnvironment environment); Stream<Diagnostic> get diagnostics; Future<void> dispose(); }` — `resource` desofusca (`EpubBook.resource`); `digest` é o SHA-1 hex dos bytes; `stats` percorre o spine inteiro em `background` e, no fim, chama `BookStyleContext.flush`.
  - `const int kRetainedMatchedChapters = 8;` — `MatchedDocument` guardados (LRU) para o `restyle` (decide a pendência do SP6 "retenção do `MatchedDocument`"); `isValidFor(env)` falso → casa de novo.
  - `final class ChapterPipeline { ChapterPipeline(EpubBook book, {required ReaderPreferences preferences, required StyleEnvironment environment, required DiagnosticSink sink}); Future<void> start(); … }` — Dart puro, mesma superfície do `ChapterSource`; `start` pré-carrega as folhas CSS do manifest num mapa (o `BookStyleContext` resolve de forma síncrona); `bookKey` = identificador único + `|` + caminho do OPF.
  - `RestyleKind` de `restyle`: `colorsOnly` se `preferences.onlyColorsDiffer(anterior)`, o ambiente não invalida os casamentos guardados e o `layoutStyleHash` dos capítulos guardados não muda; senão `metrics`.
  - `final class InProcessChapterSource implements ChapterSource` (pipeline no mesmo isolate; testes) e `final class IsolateChapterSource implements ChapterSource { static Future<IsolateChapterSource> spawn(EpubBook book, {required ReaderPreferences preferences, required StyleEnvironment environment}); @visibleForTesting void crashForTest(); }` — bytes do livro uma vez (`EpubFileOrigin` → caminho; senão bytes por `TransferableTypedData`); fila do worker por prioridade (FIFO dentro dela); recursos voltam por `TransferableTypedData`; `GalleyException` do worker volta como o **mesmo tipo** (tipo + mensagem); worker morto → recria uma vez (`reader.workerRestarted`) e repete os pedidos pendentes; segunda morte → pendentes e futuros falham com `WorkerFailedException`.

- [ ] **Step 1: Testes que falham** (contrato rodado nas duas implementações, livro `buildEpub` de 3 capítulos com CSS, imagem PNG, `@font-face`, `id="nota"`)
  - `chapter(1)`: `dumpTree` do documento e os estilos iguais a parse + `styleDocument` direto; `summary(1).styleHash == layoutStyleHash(direto)`.
  - `stats()` emite 3 pares iguais a `chapterStats` direto; `languages(0)` igual a `documentLanguages`; `nodeOfId(2, 'nota')` = índice do elemento; `imageSizes`/`resource`/`digest` corretos (fonte ofuscada desofuscada).
  - `restyle` com só o tema → `colorsOnly`; com `fontSize` → `metrics`; `chapter(1)` depois traz as preferências novas.
  - Capítulo cujo arquivo falta → `ResourceNotFoundException` no raiz (tipo preservado).
  - Só no isolate: 10 pedidos `background` na fila e um `target` → o `target` completa antes dos `background` restantes (ordem registrada pelo worker); `crashForTest()` → o pedido seguinte funciona e há 1 `reader.workerRestarted`; segunda vez → `WorkerFailedException`; `dispose` encerra o isolate (porta de saída recebe).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; remover de `docs/PENDENCIAS.md` (SP6) "Chamar `BookStyleContext.flush`" e "Decidir a retenção do `MatchedDocument`". **Step 4:** PASS (`flutter test test/features/reader/data`).
- [ ] **Step 5: Commit** `feat(reader): worker em isolate para documento e estilo com fila por prioridade`

---

### Task 14: Pintor de página e goldens

**Modelo sugerido:** opus · **Paralelo:** onda B (depois da 2; com 9 e 10)

**Files:**
- Create: `lib/src/features/reader/presentation/painting/page_painter.dart`, `test/features/reader/goldens/page_painter_golden_test.dart`, `test/features/reader/presentation/page_painter_test.dart`
- Modify: `dart_test.yaml` (tag `golden`), `.github/workflows/ci.yml`
- Test: os dois acima

**Interfaces:**
- Consumes: itens da Task 2; `FlutterMeasuredParagraph.paragraph` (SP5).
- Produces:
  - `final class PagePaintContext { const PagePaintContext({required int fallbackBackground, required int fallbackText, required ui.Image? Function(ImageItem item) imageOf}); }`
  - `void paintPage(ui.Canvas canvas, PageContent page, ui.Size pageSize, PagePaintContext ctx)` — fundo da página inteira (`page.background ?? fallbackBackground`); `clipRect(clip)`; desloca por `(clip.left, clip.top)`; itens na ordem:
    - `TextLinesItem`: só `FlutterMeasuredParagraph` é pintado (os outros são ignorados). **Faixa vertical**: o lado de cima é a borda da caixa da `firstLine` se a linha anterior do parágrafo existe e cai dentro do clip da página (então é pintada por outro item — a remontada do hífen); senão o clip da página. O mesmo para o lado de baixo com a linha seguinte. Assim o pedaço base nunca mostra a linha que o pedaço remontado pinta (pendência do U+00AD), e os acentos vazam até o clip da página nas bordas livres (§8.3).
    - `BoxDecorationItem`: fundo com raios (`RRect`), bordas por lado (`solid`, `dashed`, `dotted`, `double`; outros como `solid`); cor −1 (não deveria ocorrer) → `fallbackText`.
    - `ListMarkerItem`: parágrafo de uma linha montado do `textStyle` (cache por (texto, estilo) dentro do contexto), base na `baseline`.
    - `ImageItem`: `imageOf(item)` com `object-fit` (`fill`, `contain`, `cover`, `none`, `scaleDown`); `null` → nada (espaço reservado).
- CI: `flutter test --exclude-tags heavy,golden` na matriz; passo `flutter test --tags golden` só na entrada `3.47.5`. Cabeçalho do teste de golden com o comando para regerar (`flutter test --tags golden --update-goldens`, Linux, 3.47.5).

- [ ] **Step 1: Testes que falham**
  - `page_painter_test.dart` (medidor real, `loadRealFonts`): página pt `justify` + `hyphens:auto` em 202,93 px com linhas remontadas → rasterizada, nenhuma tinta à direita de `margem + 202,93 + 0,5` e nenhum pixel duplicado na faixa da linha remontada (a imagem é igual à de pintar o pedaço base sem aquela linha), nas duas versões do CI; decoração vermelha em (0, 0) do conteúdo aparece em (24, 24) da página; `ImageItem` com `imageOf` `null` deixa o fundo.
  - Goldens (`@Tags(['golden'])`, páginas montadas pelo `BookPaginator` real): `texto.png`, `imagem.png`, `decoracao.png` (borda, raio, fundo), `marcador.png` (`ul` e `ol start="3"`), `hifen.png`, `rtl.png` (Noto Sans Arabic, `dir="rtl"`), `tema-escuro.png`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; gerar os goldens no Linux 3.47.5 e conferir cada imagem a olho antes do commit. **Step 4:** PASS (`flutter test test/features/reader/presentation`; `flutter test --tags golden`).
- [ ] **Step 5: Commit** `feat(reader): pintor de página com faixa do hífen, decorações, marcadores, imagens e goldens`

---

### Task 15: `RenderGalleyPage`, cache de `Picture` e camadas do SP7

**Modelo sugerido:** opus · **Depois de 8, 9 e 14**

**Files:**
- Create: `lib/src/features/reader/presentation/page/galley_page.dart`
- Test: `test/features/reader/presentation/galley_page_test.dart`

**Interfaces:**
- Consumes: `paintPage`, `PagePaintContext` (Task 14); `DecodedImageCache` (Task 8); `positionAtPoint`, `rectsForRange` (Task 9).
- Produces (§8.3, §8.11):
  - `final class PageKey { const PageKey(int spine, int local, int generation); }` (igualdade por valor; `generation` = geração da configuração, incrementada a cada `reconfigure`).
  - `final class PageSnapshot { const PageSnapshot({required PageKey key, required int colorGeneration, required PageContent content, required ui.Size pageSize}); }`
  - `const int kMaxCachedPictures = 8;` (valor inicial; a Task 25 mede). `final class PagePictureCache { PagePictureCache({int maxPictures = kMaxCachedPictures}); ui.Picture pictureFor(PageSnapshot s, PagePaintContext ctx); void invalidate(PageKey key); void invalidateImage(String path); void clear(); void dispose(); int get length; @visibleForTesting int get recordCount; }` — grava uma vez por (chave, `colorGeneration`); LRU com `dispose` do despejado.
  - `@experimental abstract interface class PageGeometry { Rect get contentRect; DocumentPosition get start; DocumentPosition? positionAt(Offset pagePoint); List<Rect> rectsFor(DocumentPosition start, DocumentPosition end); }` (sobre a Task 9).
  - `@experimental abstract class PageOverlay { const PageOverlay({this.aboveText = true}); final bool aboveText; void paint(Canvas canvas, Size pageSize, PageGeometry geometry); Listenable? get repaint => null; }`
  - `final class RenderGalleyPage extends RenderBox` — `isRepaintBoundary` verdadeiro, ocupa `constraints.biggest`; pinta camadas de baixo, o `Picture`, camadas de cima; ouve `DecodedImageCache.arrivals` e, se a página tem `ImageItem` daquele caminho, invalida e `markNeedsPaint` (só ela); pede as imagens da página no `attach`/troca de snapshot (tamanho físico = retângulo × `devicePixelRatio`).
  - `class GalleyPage extends LeafRenderObjectWidget { const GalleyPage({super.key, required PageSnapshot? snapshot, required PagePictureCache pictures, required DecodedImageCache images, required PagePaintContext paint, List<PageOverlay> overlays = const []}); }` — `snapshot == null` pinta só o fundo.

- [ ] **Step 1: Testes que falham** (widget tests)
  - Três repinturas da mesma página (`markNeedsPaint` forçado) → `recordCount == 1`; `colorGeneration` nova → 2.
  - Duas páginas montadas, imagem da segunda chega → só a segunda é regravada (`recordCount` +1) e a primeira não repinta (contador de `paint` do teste).
  - Camadas: uma de baixo e uma de cima que registram a ordem numa lista → `[baixo, picture, cima]`; `repaint` notificando repinta sem regravar o `Picture`; `geometry.rectsFor` da camada igual a `rectsForRange` da Task 9.
  - `PagePictureCache.dispose()` chama `dispose` de todos os `Picture` (contagem); a 9ª página despeja a menos usada.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader/presentation`).
- [ ] **Step 5: Commit** `feat(reader): RenderGalleyPage com Picture em cache, imagens assíncronas e camadas do SP7`

---

### Task 16: Agendador por quadro, estimativa e montagem do paginador

**Modelo sugerido:** opus · **Depois de 6, 7, 12 e 13**

**Files:**
- Create: `lib/src/features/reader/data/frame_driver.dart`, `lib/src/features/reader/data/paginator_factory.dart`, `lib/src/features/reader/domain/layout_scheduler.dart`, `lib/src/features/reader/domain/estimate_job.dart`, `test/support/fake_frame_driver.dart`
- Modify: `docs/PENDENCIAS.md`
- Test: `test/features/reader/domain/layout_scheduler_test.dart`, `test/features/reader/domain/estimate_job_test.dart`, `test/features/reader/data/frame_driver_test.dart`

**Interfaces:**
- Consumes: `BookPaginator` com `summaries`, `preparePage`, `pageIfReady`, `recolor` (Tasks 10–12); `ChapterSource` (Task 13); `HyphenatorPool` (Task 6); `FontRegistry`/`FontLoadCache` (Task 7); `calibrate`, `estimatePageCount`, `CharWidthCalibration` (SP5).
- Produces (§8.6, §8.14.2):
  - `const int kFrameBudgetMicros = 4000;` `typedef FrameWork = Future<bool> Function(int budgetMicros);` (devolve se ainda há trabalho)
  - `abstract interface class FrameDriver { void urgent(FrameWork work); void idle(FrameWork work); void cancel(); }`; `final class SchedulerFrameDriver implements FrameDriver` — `urgent`: uma fatia por quadro em `addPostFrameCallback` + `scheduleFrame()` enquanto houver trabalho; `idle`: uma fatia por `SchedulerBinding.scheduleTask(…, Priority.idle)`.
  - `test/support/fake_frame_driver.dart`: `final class FakeFrameDriver implements FrameDriver { Future<void> pump({int frames = 1}); Future<void> drain(); int get urgentSlices; int get idleSlices; }`.
  - `final class LayoutScheduler { LayoutScheduler({required BookPaginator paginator, required FrameDriver driver, int budgetMicros = kFrameBudgetMicros}); void focus(DocumentPosition target, {List<int> wantPages = const []}); void addIdleWork(FrameWork work); bool get targetReady; Listenable get changes; void dispose(); }` — fatia urgente: `preparePage` das `wantPages` ausentes, depois `step(target)` com o que sobrou do orçamento; com o alvo pronto, o resto do livro vai para `idle` até `complete`; `focus` novo prioriza de novo na fatia seguinte; `changes` notifica índice novo, página pedida pronta, estimativa nova.
  - `final class EstimateJob { EstimateJob({required ChapterSource source, required BookPaginator paginator, required TextMeasurer measurer, required LayoutConfig Function() config}); Future<void> start(); FrameWork get calibrationSlice; void restart(); }` — recolhe `stats()`; com todos, `setEstimates` com `CharWidthCalibration({})` (0,5 em) **antes** da primeira página; depois calibra **uma chave por fatia ociosa** (`calibrate(measurer, [estilo])`, 16 px) e refaz `setEstimates`; `restart` depois de cada `reconfigure`.
  - `ChapterProvider chapterProviderOver(ChapterSource source, HyphenatorPool pool)` — espera o capítulo e `pool.ensure(await source.languages(i))` (carregar fica fora do orçamento).
  - `BookPaginator buildPaginator({required EpubBook book, required ChapterSource source, required HyphenatorPool pool, required LayoutConfig config, required TextMeasurer measurer, DiagnosticSink? sink, LayoutClock? clock})` — `resources: source.resource`, `imageSizes: source.imageSizes`, `summaries: source.summary`, `hyphenators: pool.lookup`, `bookLanguage` de `dc:language`, `direction` do spine, `fonts: FontRegistry(const FlutterFontLoader(), source.resource, cache: FontLoadCache.process, digest: source.digest)`.

- [ ] **Step 1: Testes que falham** (`FakeFrameDriver`, `FakeClock(microsPerChar: 1)`, `FakeTextMeasurer`, `InProcessChapterSource`, livro de 5 capítulos de 300 linhas)
  - `focus(início)` → cada fatia urgente avança o relógio ≤ 4.000 µs até `targetReady`; depois só fatias `idle` até `complete`.
  - `focus` no capítulo 4 no meio → a página do alvo novo fica pronta antes de o capítulo 3 terminar.
  - `wantPages: [n]` fora da janela → `pageIfReady(n)` não nulo depois de fatias ≤ 4.000 µs.
  - Estimativa: `estimatedTotalPages > 0` enquanto `!targetReady` (as estatísticas chegam antes da primeira página: provedor de capítulo atrasado de propósito); depois da calibração, `setEstimates` chamado de novo; com o livro completo, o total é o exato.
  - `HyphenatorPool.syncBuilds == 0` com um livro `lang="de"` e `hyphens:auto`.
  - `SchedulerFrameDriver` (widget test): trabalho urgente roda uma fatia por quadro bombeado; trabalho ocioso roda com `tester.pump()` sem quadro novo pedido.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; remover de `docs/PENDENCIAS.md` "Hifenizadores ao paginador" (SP6) e "Montagem do hifenizador dentro de um passo" (SP5). **Step 4:** PASS (`flutter test test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): agendador de layout por quadro, estimativa antes da primeira página e montagem do paginador`

---

### Task 17: `GalleyController` — estado, eventos, navegação, preferências

**Modelo sugerido:** opus · **Depois de 5 e 16**

**Files:**
- Create: `lib/src/features/reader/domain/reader_state.dart`, `lib/src/features/reader/domain/galley_layout.dart`, `lib/src/features/reader/presentation/galley_controller.dart`, `test/support/reader_fixture.dart`
- Test: `test/features/reader/presentation/galley_controller_test.dart`, `test/features/reader/presentation/app_font_test.dart`

**Interfaces:**
- Consumes: Tasks 4, 5, 8, 12, 13, 15, 16.
- Produces (§8.2, §8.6, §8.7, §8.14):
  - `sealed class ReaderStatus`: `ReaderIdle`, `ReaderOpening`, `ReaderReady`, `ReaderFailed(GalleyException error)` (todos `const`/finais).
  - `enum PageChangeOrigin { gesture, program, accessibility, restore }`; `enum InteractionKind { tap, drag, scroll, accessibility }`; `sealed class ReaderEvent`: `PageChanged({required PageChangeOrigin origin, required int page, required DocumentPosition position})`, `ReaderInteraction({required InteractionKind kind})`.
  - `final class ReaderChapter { const ReaderChapter({required int spineIndex, required SpineItem item, NavPoint? tocEntry}); }` — `tocEntry` = a entrada mais funda do sumário cujo `path` é o do item.
  - `final class ReaderState { const ReaderState({…}); final ReaderStatus status; final DocumentPosition? position; final ReaderChapter? chapter; final int? page; final int estimatedTotalPages; final bool pageIsEstimate; final double progress; final int? pagesLeftInChapter; final bool isFirstPage, isLastPage, layoutComplete, isRepaginating; static const ReaderState initial; ReaderState copyWith({…}); }` — `page` por `estimatedPageNumberOf`; `pageIsEstimate = !layoutComplete`; `pagesLeftInChapter` exato com o capítulo completo, senão `null`; `progress` por `progressOf`.
  - `final class GalleyLayout { const GalleyLayout({ReadingMode mode = ReadingMode.singlePage, PageInsets margins = const PageInsets.all(24), double spreadGap = 0, List<String> fallbackFamilies = const []}); LayoutConfig toConfig(double width, double height); }` (`==`/`hashCode`).
  - `const Duration kRepaginatingDelay = Duration(milliseconds: 300);`
  - `class GalleyController extends ChangeNotifier implements ValueListenable<ReaderState> { GalleyController({GalleyLayout layout = const GalleyLayout(), ReaderPreferences preferences = ReaderPreferences.none, DiagnosticSink? diagnostics, GalleyImageDecoder? imageDecoder, @visibleForTesting TextMeasurer? measurer, @visibleForTesting FrameDriver? driver, @visibleForTesting Future<ChapterSource> Function(EpubBook, ReaderPreferences, StyleEnvironment)? sourceFactory, @visibleForTesting LayoutClock? clock}); ReaderState get value; Stream<ReaderEvent> get events; Future<void> open(EpubBook book, {DocumentPosition? at}); Future<void> next(); Future<void> previous(); Future<void> goTo(DocumentPosition position); Future<void> goToTocEntry(NavPoint entry); Future<void> goToSpine(int index); ReaderPreferences preferences; GalleyLayout layout; void dispose(); }` — `preferences`/`layout` são getters + setters.
  - Membros `@internal` para os widgets: `void attachViewport(double width, double height, double devicePixelRatio)`; `PageSnapshot? snapshotOf(int page)`; `Spread? get currentSpread`; `int? get currentIndexPage`; `List<int> get mountedPages` (atual e vizinhas: vista anterior, atual e seguinte); `Future<bool> turn(int delta, PageChangeOrigin origin)`; `void reportInteraction(InteractionKind kind)`; `PagePictureCache get pictures`; `DecodedImageCache get images`; `PagePaintContext get paintContext`; `PageProgressionDirection get direction`; `Listenable get pagesChanged`; `String? get bookLanguage`.
- Regras:
  - `open`: `opening`; resolve `at` (Task 5) pelos `href` do spine; sem tamanho, fica pendente até o primeiro `attachViewport` (§8.14.7); cria `IsolateChapterSource` (ou o `sourceFactory`), paginador, agendador e estimativa; quando a página do alvo fica pronta → `ready` e `PageChanged(restore)` se havia `at`, senão `program`. Nó além de `nodeCountOf` → início do capítulo + `reader.positionMismatch`. `open` de outro livro descarta o anterior (worker, paginador, `Picture`, imagens).
  - `next`/`previous`: no paginado, ±1 página; no lado a lado, a vista seguinte/anterior pelos pares (Task 10). Alvo não pronto → a página atual fica, o alvo vira o foco do agendador, `isRepaginating` só depois de `kRepaginatingDelay`; vários pedidos antes de ficar pronto se acumulam no alvo (vale o último). Na borda do livro, nada (sem evento).
  - `goToTocEntry`: `path` → item; `fragment` → `nodeOfId`; ausentes → início do item.
  - `preferences =`: `sanitizePreferences`; pedidos em sequência se fundem (geração; vale o último); `restyle` no worker → `colorsOnly` tenta `recolor` (geração de cor +1, `Picture` invalidados) e, se `false`, `reconfigure`; `metrics` → `reconfigure` mantendo `position`. `StyleEnvironment` = página atual + `ColorScheme.dark` quando o fundo do tema tem luminância < 0,5.
  - `layout =` e `attachViewport` com tamanho novo → `reconfigure` mantendo `position` (rotação, §8.14.7); 0×0/NaN passam pelo `LayoutConfig` (Revisão 3) sem exceção.
  - Diagnósticos: `LimitedDiagnosticSink` sobre o do app, mais os do worker.

- [ ] **Step 1: Testes que falham** (fakes da seção de convenções; `fakeAsync` onde há tempo)
  - Estados `idle → opening → ready`; `open` sem `attachViewport` fica em `opening` e anda quando o tamanho chega; `sourceFactory` que lança `NotAnEpubException` → `ReaderFailed` com a mesma exceção.
  - `open(at:)` → `PageChanged(restore)`; `next()` → `PageChanged(program)` com `page` +1 e `position == positionOf(página)`; na última página `next()` não emite e `isLastPage`.
  - Lado a lado (capítulos de 3 e 2 páginas): `next()` vai de `(0,1)` a `(2,null)` e depois `(3,4)`.
  - `layout =` margens 40 → posição mantida (`positionOf(nova) ≤ pos`), `generation` +1.
  - Tema claro → escuro: `recolor` usado (o medidor conta no máximo os parágrafos da janela), geração de cor +1; `fontSize` 1,2 → `reconfigure`.
  - `fontSize: Preference(double.nan)` → 1 `reader.invalidPreference` e layout igual.
  - `isRepaginating`: alvo lento (provedor atrasado) → `false` aos 299 ms, `true` aos 301 ms, `false` quando pronto.
  - `goToTocEntry(NavPoint(path: 'c2.xhtml', fragment: 'nota'))` → página que mostra o elemento.
  - Review Focus 2: 50 `next()` seguidos antes de pronto → termina na página 50 (ou na última) e há um `PageChanged` por mudança efetiva; três `preferences =` seguidos → só o último aplicado; `dispose()` durante o `open` → sem exceção, worker encerrado.
  - Review Focus 1: `attachViewport(0, 0)`, depois `(NaN, 600)`, depois `(448, 624)` → `ready` sem exceção; mudar o tamanho durante um `reconfigure` em andamento mantém a posição.
  - Review Focus 3: livro em que todo capítulo lança `GalleyException` → `ready`, `estimatedTotalPages == 0`, `isFirstPage && isLastPage`, `next()` sem efeito.
  - Review Focus 4: `open(at: DocumentPosition(1, 999999, 0, href: 'c2.xhtml'))` → início do capítulo 1 e 1 `reader.positionMismatch`.
  - `app_font_test.dart` (§8.7, medidor real): a Noto Serif registrada pelo teste como `AppSerif` (`FlutterFontLoader`) e `fontFamily: Preference('AppSerif', policy: force)` → larguras das linhas iguais às medidas com a família `Serif` (mesmos bytes) e diferentes das da fonte padrão do teste.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): GalleyController com estado imutável, eventos, navegação e preferências sem reabrir`

---

### Task 18: Vista paginada — swipe, transições, bordas, RTL e lado a lado

**Modelo sugerido:** opus · **Paralelo:** onda F (com 19 e 20), depois da 17

**Files:**
- Create: `lib/src/features/reader/presentation/page_transition.dart`, `galley_paged_view.dart`, `galley_reader.dart`
- Test: `test/features/reader/presentation/galley_paged_view_test.dart`, `test/features/reader/presentation/page_transition_test.dart`

**Interfaces:**
- Consumes: `GalleyController` internos (Task 17); `GalleyPage`, `PageOverlay` (Task 15).
- Produces (§8.4):
  - `enum PageTurnDirection { forward, backward }`
  - `abstract class PageTransition { const PageTransition(); Widget build(BuildContext context, {required Widget outgoing, required Widget incoming, required PageTurnDirection direction, required double progress}); }` — `progress` em `[0, 1]`; a direção já vem trocada em `rtl`.
  - `abstract final class PageTransitions { static const PageTransition slide; static const PageTransition fade; static const PageTransition none; }` (`slide` é o padrão).
  - `final class EdgeTapZones { const EdgeTapZones({this.fraction = 0.28}); final double fraction; }`
  - `class GalleyReader extends StatefulWidget { const GalleyReader({super.key, required GalleyController controller, PageTransition transition = PageTransitions.slide, EdgeTapZones? edgeTaps, ValueChanged<Offset>? onTap, List<PageOverlay> overlays = const [], Duration turnDuration = const Duration(milliseconds: 280)}); }` — `LayoutBuilder` informa o tamanho (`attachViewport`); `singlePage`/`spread` → `GalleyPagedView` (interno); `scroll` → ligado pela Task 19 (até lá, `UnimplementedError` atrás de `assert`).
- Regras: monta a vista atual e as vizinhas (`mountedPages`), cada `GalleyPage` sob o próprio `RepaintBoundary`; arraste horizontal move com o dedo; soltar decide: velocidade ≥ `kMinFlingVelocity` no sentido do arraste ou progresso ≥ 0,5 → completa, senão volta; animação por `SpringSimulation` com `SpringDescription.withDampingRatio(mass: 0.5, stiffness: 100, ratio: 1.1)` (a mola do `ScrollPhysics`); na borda do livro, ou com a vizinha ainda sem `PageSnapshot`, o arraste resiste (`progresso = 0,15 × tanh(arraste/largura)`) e volta — sem tela branca; `rtl` inverte o sentido do arraste, da transição, das zonas e do par; lado a lado = `Row` das duas páginas com `spreadGap`, lado vazio só com o fundo. Toque: dentro de `fraction × largura` de uma borda vira a página; senão `onTap(posição local)`. Todo toque e arraste → `reportInteraction`; página virada por gesto → `PageChanged(gesture)`.

- [ ] **Step 1: Testes que falham** (widget tests com os fakes; `tester.drag`/`fling`)
  - Arrastar 60% da largura para a esquerda e soltar devagar → próxima página, `PageChanged(gesture)`; 20% devagar → fica; `fling` de 10% a 2.000 px/s → próxima.
  - Na última página, arrastar para a esquerda → fica, sem evento; na primeira, para a direita → fica.
  - `EdgeTapZones()` em 448 de largura: toque em x 100 (`< 125,44`) → anterior em `ltr`, próxima em `rtl`; toque em x 224 → `onTap(Offset(224, y))` e nada vira; `edgeTaps: null` → todo toque vai ao `onTap`.
  - `PageTransitions.none` → a página troca em um quadro; `fade` → no meio da animação a de saída tem opacidade ≈ 0,5; transição do app recebe `progress` crescente de 0 a 1 e `direction: forward` (e `backward` em `rtl` com o mesmo gesto).
  - Lado a lado com capítulo de páginas ímpares → a última vista mostra uma página e o fundo do outro lado.
  - Review Focus 1: trocar o tamanho do `SizedBox` pai (rotação) → `attachViewport` chamado, a posição se mantém e a página atual continua desenhada enquanto repagina.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader/presentation`).
- [ ] **Step 5: Commit** `feat(reader): GalleyReader paginado com swipe, transições plugáveis, toque nas bordas e RTL`

---

### Task 19: Rolagem contínua — sliver próprio

**Modelo sugerido:** opus · **Paralelo:** onda F (com 18 e 20); o último passo (ligar no `GalleyReader`) é feito depois de integrar a 18

**Files:**
- Create: `lib/src/features/reader/domain/scroll_extent.dart`, `lib/src/features/reader/presentation/scroll/galley_scroll_view.dart`
- Modify: `lib/src/features/reader/presentation/galley_reader.dart` (ramo `scroll`), `lib/src/features/reader/presentation/galley_controller.dart` (foco por deslocamento)
- Test: `test/features/reader/domain/scroll_extent_test.dart`, `test/features/reader/presentation/galley_scroll_view_test.dart`

**Interfaces:**
- Consumes: `scrollExtentOf`, `scrollStripHeightOf` (Task 10); `positionAtPoint`/`rectsForRange` (Task 9); controller (Task 17).
- Produces (§8.5, §8.14.6):
  - `final class ScrollExtentModel { ScrollExtentModel({required int chapterCount, required double viewportHeight}); void setEstimate(int spine, double extent); void setExact(int spine, double extent); double offsetOf(int spine); double get totalExtent; ({int spine, double y}) locate(double offset); double takeCorrection(); }` — `takeCorrection` devolve a soma das mudanças de extensão de capítulos **acima** da âncora (o capítulo do topo visível) desde a última chamada, para `SliverGeometry.scrollOffsetCorrection`.
  - `final class RenderGalleyScrollSliver extends RenderSliver` — sem filhos: extensão = `totalExtent`; pinta as faixas que cruzam a viewport pelo mesmo `PagePictureCache` (faixa `n` do capítulo em `offsetOf(spine) + local × viewportHeight`); aplica a correção sem mexer no conteúdo visível; pede ao controller as faixas visíveis e uma viewport à frente (`wantPages`), e o capítulo seguinte quando faltar menos de uma viewport para o fim do atual.
  - `class GalleyScrollView extends StatefulWidget` (interno) — `CustomScrollView` com o sliver e um `ScrollController`; a posição do estado é `positionAt` do ponto no topo visível (margem esquerda + 1 px, topo); `open(at:)` rola até `rectsFor(at)` do topo; troca da faixa do topo → `PageChanged(gesture)` (rolagem do usuário) ou `program`; rolar → `reportInteraction(scroll)`.

- [ ] **Step 1: Testes que falham**
  - `ScrollExtentModel`: 3 capítulos estimados em 3.000 cada, âncora no capítulo 2 → `setExact(0, 2500)` dá `takeCorrection() == -500` e `offsetOf(2) == 5500`; mudança **abaixo** da âncora → correção 0.
  - Widget (fakes): rolar 300 px → `state.position` muda para o nó da linha no topo; o deslocamento de pixel é monotônico ao atravessar o fim do capítulo 0 (sem salto); o capítulo 1 começa a ser paginado antes de a rolagem chegar ao fim do 0.
  - Restaurar: `open(at: posição no meio do capítulo 1)` → depois de `pumpAndSettle`, a posição do topo visível tem o mesmo nó e o deslocamento dentro da mesma linha.
  - Correção de extensão acima da viewport durante a leitura → a linha no topo continua no mesmo pixel (± 0,5).
  - Review Focus 3: livro com capítulo de 0 páginas no meio → a rolagem passa sem faixa vazia nem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** Depois de a Task 18 estar integrada, ligar `ReadingMode.scroll` no `GalleyReader` e trocar o `assert` por um teste: `layout = GalleyLayout(mode: scroll)` em execução mantém a posição. **Step 5:** PASS (`flutter test test/features/reader`).
- [ ] **Step 6: Commit** `feat(reader): rolagem contínua com sliver próprio, extensão estimada corrigida acima da viewport`

---

### Task 20: Ganchos do SP7 no controller

**Modelo sugerido:** sonnet · **Paralelo:** onda F (com 18 e 19)

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_controller.dart`
- Test: `test/features/reader/presentation/sp7_hooks_test.dart`

**Interfaces:**
- Consumes: `PageGeometry` (Task 15), `positionAtPoint`/`rectsForRange` (Task 9).
- Produces (§8.11): `@experimental DocumentPosition? positionAt(Offset viewportPoint)` e `@experimental List<Rect> rectsFor(DocumentPosition start, DocumentPosition end)` no `GalleyController`, em coordenadas da área do `GalleyReader` (a vista registra no controller, por um membro `@internal void setViewGeometry(List<(int page, Rect rectInViewport)> pages)`, onde cada página está desenhada: lado a lado e deslocamento da rolagem). Ponto fora de página → `null`; intervalo fora das páginas visíveis → `[]`.

- [ ] **Step 1: Testes que falham:** página única: `positionAt(Offset(24 + 9, 24 + 1))` = `positionAtPoint(conteúdo, 33, 25)`; lado a lado: ponto na página da direita usa a página certa e as caixas de `rectsFor` vêm deslocadas por `pageWidth + spreadGap`; ponto no espaço entre as páginas → `null`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS. **Step 5: Commit** `feat(reader): positionAt e rectsFor experimentais para o SP7`

---

### Task 21: Acessibilidade

**Modelo sugerido:** opus · **Depois de 18 e 19**

**Files:**
- Create: `lib/src/features/reader/domain/page_semantics.dart`
- Modify: `lib/src/features/reader/presentation/page/galley_page.dart`, `galley_paged_view.dart`, `scroll/galley_scroll_view.dart`
- Test: `test/features/reader/domain/page_semantics_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `MeasuredParagraph.text`, `LineInfo`, `ImageItem.alt` (Task 2).
- Produces (§8.10):
  - `sealed class SemanticsPart`; `final class TextPart extends SemanticsPart { final String text; final bool rtl; }`; `final class ImagePart extends SemanticsPart { final String? alt; }`; `List<SemanticsPart> pageSemanticsParts(PageContent page)` — na ordem dos itens: texto das linhas de cada `TextLinesItem` (intervalo das `LineInfo`), sem U+00AD e U+FFFC; linha remontada sem o `-` final e unida à seguinte sem espaço (a palavra não se parte); imagens com `alt` como rótulo (sem `alt`, parte omitida).
  - `RenderGalleyPage.describeSemanticsConfiguration`: um nó por página com `attributedLabel` (texto unido, `LocaleStringAttribute` do idioma do livro), `textDirection` pela parte dominante; imagens como nós filhos com o `alt`.
  - Paginado: `Semantics` da vista com `onScrollLeft`/`onScrollRight` (próxima/anterior trocadas em `rtl`) → `turn(±1, accessibility)` e `reportInteraction(accessibility)`; rolagem: as ações de rolagem do `CustomScrollView`, com a troca de faixa vinda delas como `PageChanged(accessibility)`.

- [ ] **Step 1: Testes que falham**
  - `pageSemanticsParts` de `<p lang="pt" style="hyphens:auto">` hifenizado → texto sem U+00AD e com `extraordinariamente` inteiro; `<img alt="Mapa">` → `ImagePart('Mapa')` na posição certa.
  - `tester.getSemantics(find.byType(GalleyPage))` → rótulo começa com o texto da primeira linha da página e tem o atributo de idioma `pt`.
  - `tester.semantics.scrollLeft(...)` (ou `performAction(SemanticsAction.scrollLeft)`) → próxima página e `PageChanged(accessibility)`; em `rtl`, `scrollRight` avança.
  - `expectLater(tester, meetsGuideline(textContrastGuideline))` com tema claro e escuro; `labeledTapTargetGuideline` passa.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/reader`).
- [ ] **Step 5: Commit** `feat(reader): semântica das páginas e virada por acessibilidade`

---

### Task 22: API pública em `lib/galley.dart`

**Modelo sugerido:** sonnet · **Depois de 20 e 21**

**Files:**
- Modify: `lib/galley.dart`, `README.md` (seção "Uso")
- Test: `test/api/public_surface_test.dart`, `test/api/public_usage_test.dart`

**Interfaces:**
- Produces — `lib/galley.dart` acrescenta, sempre com `show`:
  - leitor: `GalleyController`, `GalleyReader`, `GalleyLayout`, `ReaderState`, `ReaderStatus`, `ReaderIdle`, `ReaderOpening`, `ReaderReady`, `ReaderFailed`, `ReaderEvent`, `PageChanged`, `ReaderInteraction`, `PageChangeOrigin`, `InteractionKind`, `ReaderChapter`, `PageTransition`, `PageTransitions`, `PageTurnDirection`, `EdgeTapZones`, `GalleyImageDecoder`, `PageOverlay`, `PageGeometry`;
  - layout: `ReadingMode`, `PageInsets`, `DocumentPosition`;
  - estilo: `ReaderPreferences`, `Preference`, `PreferencePolicy`, `ReaderTheme`, `ReaderTextAlign`;
  - erros: `WorkerFailedException`, `InvalidPositionException` (já vêm com `galley_exception.dart`).

- [ ] **Step 1: Testes que falham**
  - `public_surface_test.dart` lê `lib/galley.dart` e falha se algum `show` exporta `BookPaginator`, `PageContent`, `PaintItem`, `MeasuredParagraph`, `TextMeasurer`, `PageSnapshot`, `PagePictureCache`, `ChapterSource`, `LayoutConfig` ou qualquer membro anotado `@internal`; falha se há `export` sem `show`.
  - `public_usage_test.dart` importa **só** `package:galley/galley.dart` e monta o exemplo da §8.2 (controller, `open`, `GalleyReader` com `PageTransitions.slide` e `EdgeTapZones(fraction: 0.28)`, `next`, `goTo`, `preferences =`, `layout =`, `toJson`/`fromJson`) com um livro do `buildEpub` e o `sourceFactory` de teste; compila e chega a `ReaderReady`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; README com o trecho de uso da §8.2 e a nota de fontes do app pelo nome da família (§8.7, chamada 2). **Step 4:** PASS (`flutter test test/api`; `flutter analyze --fatal-infos`).
- [ ] **Step 5: Commit** `feat(api): API pública do leitor em lib/galley.dart`

---

### Task 23: App de exemplo — leitor com Riverpod 3 e go_router

**Modelo sugerido:** sonnet · **Paralelo:** onda I (com 24 e 25)

**Files:**
- Create: `example/lib/app/{app.dart,router.dart}`, `example/lib/features/library/presentation/library_page.dart`, `example/lib/features/reader/{data/book_repository.dart,domain/reader_settings.dart,presentation/{reader_page.dart,reader_providers.dart,toc_sheet.dart,preferences_sheet.dart,reader_bars.dart}}`, `example/test/reader_page_test.dart`
- Modify: `example/lib/main.dart`, `example/pubspec.yaml` (`flutter_riverpod` ^3 e `go_router` na estável atual, conferida com `flutter pub add`), `example/integration_test/app_test.dart`, `example/README.md`

**Interfaces:**
- Consumes: só `package:galley/galley.dart`.
- Produces (§8.12; padrão do usuário: feature-first + core + MVVM, Riverpod 3):
  - Rotas: `/` biblioteca (o EPUB embutido), `/reader` leitor.
  - Provedores: `bookProvider` (`FutureProvider<EpubBook>`, fecha no `onDispose`); `readerSettingsProvider` (`NotifierProvider` com `ReaderPreferences`, `GalleyLayout` e o tema escolhido); `savedPositionProvider` (JSON em memória, `toJson`/`fromJson`); `readerControllerProvider` (cria o `GalleyController`, `open(book, at: salvo)`, aplica as mudanças de `readerSettingsProvider`, `dispose` no `onDispose`, salva a posição em cada `PageChanged`).
  - Leitor: barras que somem após 3 s e alternam com toque no centro (`onTap`), `EdgeTapZones()`, sumário (lista plana com recuo, `goToTocEntry`), painel de preferências com as faixas do readlivra (tamanho 12–28 px forçado, entrelinha 1,1–2,2, letras −0,5–3, parágrafo 0–36, margem 8–44, alinhamento, temas claro/sépia/escuro/personalizado de 3 cores, família do sistema ou serifa), seletor dos três modos, indicador discreto com `isRepaginating`, "página ~N de ~T" com `pageIsEstimate`.

- [ ] **Step 1: Testes que falham** (`example/test`, livro embutido): abrir a biblioteca e tocar no livro → `GalleyReader` na tela e `ReaderReady`; toque no centro mostra as barras; escolher um item do sumário muda `chapter`; mudar o tema não muda `page`; trocar para rolagem mantém o capítulo. `integration_test/app_test.dart`: abre, vira 3 páginas por toque na borda, volta.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`).
- [ ] **Step 5: Commit** `feat(example): leitor de exemplo com Riverpod 3, go_router, sumário, preferências e três modos`

---

### Task 24: Benchmark de render — FPS/jank, RSS, primeira página e tamanho

**Modelo sugerido:** sonnet · **Paralelo:** onda I

**Files:**
- Create: `benchmark/flutter_layout/lib/render_benches.dart`
- Modify: `benchmark/flutter_layout/lib/main.dart`, `benchmark/flutter_layout/pubspec.yaml`, `benchmark/lib/src/modes/flutter_layout.dart`, `.github/workflows/bench-flutter-layout.yml`, `benchmark/size/with_galley/lib/main.dart`, `benchmark/README.md`
- Test: `benchmark/test/modes/flutter_layout_test.dart`, `benchmark/flutter_layout/test/render_benches_test.dart`

**Interfaces:**
- Consumes: API pública (Task 22).
- Produces (§8.13, §8.14.8):
  - Benchmarks do app (`flutter build linux --profile`, `xvfb-run`): `render/first-page` (do `open` ao primeiro quadro com a página pintada, µs); `render/page-turn` (60 viradas `slide` programáticas, `SchedulerBinding.addTimingsCallback`: p50/p90/p99 de build e raster em µs e quadros acima de 16.667 µs); `render/scroll` (rolagem animada de 20 telas, mesmas medidas); `render/rss` (`ProcessInfo.currentRss` depois de abrir e depois de 100 viradas, e `ProcessInfo.maxRss`).
  - Linhas de saída `metric=<id>/<medida> value=<n> unit=<us|count|bytes>`; `parseTimedRun` lê; BMF `frame-build-p90-us`, `frame-raster-p90-us`, `jank-frames`, `rss-bytes`, `first-page-us`. Informativo (sai 0), como o `flutter-layout`.
  - `with_galley` passa a montar um `GalleyController` + `GalleyReader` (o tree-shaking deixa de tirar o layout) — pendência "Job `size` e o layout".
  - `benchmark/README.md`: checklist manual de aparelho físico (Android e iOS, `flutter run --profile`): livro grande do corpus público, 100 viradas e 20 telas de rolagem, quadros com jank (overlay de desempenho/DevTools), RSS (`adb shell dumpsys meminfo` / Instruments), tempo até a primeira página, mesmo livro no leitor atual do readlivra como referência; tabela para colar os números com data, aparelho e commit.

- [ ] **Step 1: Testes que falham:** `parseTimedRun` lê as linhas `metric=`; um relatório com jank maior que a base marca `regressed` e sai 0; `render_benches_test.dart` roda `render/page-turn` com 5 viradas em widget test e devolve as chaves esperadas.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; rodar local (`dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`) e anotar os números no README; medir o job `size` local e anotar o delta (teto 2 MiB). **Step 4:** PASS (`cd benchmark && dart test -x slow`; `cd benchmark/flutter_layout && flutter test`).
- [ ] **Step 5: Commit** `feat(benchmark): FPS/jank, RSS e primeira página do leitor; app de tamanho exercita a API`

---

### Task 25: Robustez, tetos de memória e fuzz do controller

**Modelo sugerido:** opus · **Paralelo:** onda I

**Files:**
- Modify: `test/features/layout/memory_counter_test.dart`; `kImageCacheMaxBytes` (Task 8) e `kMaxCachedPictures` (Task 15) se a medição pedir; donos das falhas encontradas
- Test: `test/features/reader/controller_fuzz_test.dart`, `test/features/reader/lifecycle_test.dart`, `test/features/layout/memory_counter_test.dart`

**Interfaces:**
- Produces: constantes `kMaxLivePictures`, `kMaxLiveImageBytes`, `kMaxControllerParagraphs` em `memory_counter_test.dart`, calibradas (medido × 1,25, com o valor medido no comentário).

- [ ] **Step 1: Testes que falham**
  - Tetos: navegar 200 páginas (paginado e lado a lado) e 40 telas de rolagem → `pictures.length ≤ kMaxLivePictures`, `images.bytes ≤ kMaxLiveImageBytes`, parágrafos vivos (contador de `dispose` do medidor) ≤ `kMaxControllerParagraphs`.
  - Ciclo de vida: `dispose` do controller → zero `Picture`, zero `ui.Image`, zero parágrafos vivos, worker encerrado; reabrir o mesmo livro 5 vezes → `FontLoader.load` uma vez por face (`FontLoadCache.process`).
  - Fuzz `Random(42)`, 500 operações por semente, 4 sementes (`heavy` acima de 1): `next`, `previous`, `goTo` aleatório (inclusive fora do livro), `goToSpine(-1)`/`(999)`, preferências aleatórias (inclusive NaN), `layout` com os três modos, `attachViewport` com 0×0, NaN e tamanhos aleatórios, `dispose`/`open` no meio → nenhuma exceção, nenhum diagnóstico `error`, e no fim `positionOf(state.page) ≤ state.position`.
  - O fuzz do SP5 continua verde.
- [ ] **Step 2:** FAIL (ou passa: então fica como guarda). **Step 3:** Corrigir nas tasks donas, com teste de regressão lá; calibrar. **Step 4:** PASS (`flutter test --exclude-tags heavy`; `flutter test --tags heavy test/features/reader`).
- [ ] **Step 5: Commit** `test(reader): tetos de memória do leitor, ciclo de vida e fuzz do controller`

---

### Task 26: Pendências, README e fechamento

**Modelo sugerido:** sonnet · **Depois de 23–25**

**Files:**
- Modify: `docs/PENDENCIAS.md`, `README.md`, `benchmark/README.md`

- [ ] **Step 1: `docs/PENDENCIAS.md`.** Conferir que os itens resolvidos no SP6 saíram (Tasks 4, 6/16, 7, 13; o do U+00AD pela Task 14; "Teto de memória do documento… RSS no SP6" pela Task 24; "Job `size` e o layout" pela Task 24). Reescrever a seção `## SP6 — Render e API` com o que ficou: medição em aparelho físico pendente de números (checklist); cache de layout em disco fora do SP6 (chamada 6: chave de 64 bits + versão do motor); U+00AD original contado como inserido no `positionAt`/`rectsFor` (`@experimental`, para o SP7); custo de desserializar `ChapterInput` no raiz ao receber do worker (medido na Task 24; se passar do orçamento, enviar arranjos tipados por `TransferableTypedData`); curl fora do pacote (decisão); folha padrão reindexada por capítulo (SP4) e "Fundo e `list-style-image` no tema" (SP4) revistos com o golden `tema-escuro` — manter ou remover conforme o resultado.
- [ ] **Step 2:** `README.md`: `| 6. Render e API pública | ✅ concluído |` (entra com o merge); `benchmark/README.md`: SP6 `[x]` no checklist (ids `render/*`, checklist manual, `with_galley`).
- [ ] **Step 3:** Verificação final: `dart format --output=none --set-exit-if-changed .`; `flutter analyze --fatal-infos`; `flutter test --exclude-tags heavy,golden`; `flutter test --tags golden`; `cd example && flutter test`; `cd benchmark && dart test -x slow`.
- [ ] **Step 4: Commit** `docs(sp6): pendências, README e checklist do benchmark`

---

## Notas de execução

- Branch `sp6/render` (já criada, com o spec). A `main` exige PR e os checks `instructions` e `ab`.
- **Ondas** (tasks da mesma onda rodam em worktrees separados; integrar na ordem do número):
  - **A:** 1, 2, 3, 4, 5, 6, 7, 8 — arquivos disjuntos (os códigos de diagnóstico novos entram todos na 1).
  - **B:** 9, 10, 14 (todas dependem só da 2).
  - **C:** 11 → 12 (cadeia no `book_paginator.dart`) em paralelo com 13 (precisa de 3, 4, 10) e 15 (precisa de 8, 9, 14).
  - **D:** 16 (6, 7, 12, 13). **E:** 17 (5, 16).
  - **F:** 18, 19, 20 em paralelo (19 liga o ramo `scroll` no `GalleyReader` depois de integrar a 18; 20 só acrescenta membros ao controller).
  - **G:** 21 (18, 19). **H:** 22 (20, 21). **I:** 23, 24, 25 em paralelo. **J:** 26.
- Conflitos esperados e pequenos: a 2 toca o `_strips` do `book_paginator.dart` (a 10 parte dela); 18/19/20 acrescentam membros ao `galley_controller.dart`.
- Revisão: tasks de opus (2, 9, 11–19, 21, 25) com revisor opus; as de sonnet com revisor sonnet, exceto a 22 (superfície pública), revisada por opus.
- Ao fechar, conferir o job `size` do noturno (teto de 2 MiB): com a Task 24 o app de tamanho passa a incluir o layout e o leitor.
