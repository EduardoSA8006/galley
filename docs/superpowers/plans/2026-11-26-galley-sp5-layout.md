# Galley SP5 — Layout e paginação — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Transformar o `StyledDocument` do SP4 em páginas prontas para pintar (itens de pintura por página), com hifenização própria, fragmentação com órfãs/viúvas, três modos de leitura, paginador por livro retomável dentro de um orçamento por fatia, e o gate `ab` robusto ao layout do código AOT como primeira entrega.

**Architecture:** Toda a lógica de layout (caixas, parágrafos, linhas, floats, tabelas, fragmentação, paginador) é Dart puro em `lib/src/features/layout/domain` e só fala com um `TextMeasurer` abstrato; um medidor falso determinístico serve aos testes e ao gate de instruções, e o medidor real (`dart:ui`, um `Paragraph` por bloco — abordagem C) fica isolado em `data/` junto com o registro de fontes. Um `FlowLayouter` por capítulo preenche fragmentadores (páginas, ou altura infinita na rolagem) com um cursor retomável; o `BookPaginator` puxa capítulos de um provedor assíncrono, mantém o índice de páginas compacto do livro, a janela de memória e o cache por capítulo.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47 (`dart:ui` só no medidor e no registro de fontes reais), `xml` e `meta` (runtime); padrões de hifenização TeX embutidos como dados; benchmark no pacote `benchmark/` (SP2) e um app Linux de perfil em `benchmark/flutter_layout/`.

**Spec:** `docs/superpowers/specs/2026-11-26-galley-sp5-layout-design.md` (sonda: `~/Documentos/projetos/flutter-contrib/LAYOUT-probe.md`; pai: `2026-11-24-galley-arquitetura-design.md`)

## Global Constraints

- Dependências de runtime: **somente `xml` e `meta`**, mais `flutter: sdk: flutter` (necessária para resolver `dart:ui`; entra na Task 16). Padrões de hifenização são **dados embutidos**, não dependência.
- `dart:ui` só em `lib/src/features/layout/data/flutter_text_measurer.dart` e `lib/src/features/layout/data/flutter_font_registry.dart`; nenhum outro arquivo de `lib/` os importa (o `benchmark/` compila com `dart compile exe` e o gate de instruções roda sem `dart:ui`).
- Só `GalleyException` escapa; recuperáveis viram `Diagnostic`; erro inesperado num capítulo vira `layout.internalError` + layout simples do capítulo (como SP3/SP4).
- Feature-first: `lib/src/features/layout/` com `domain` (caixas, fragmentação, índice, itens de pintura, `TextMeasurer`, paginador) e `data` (medidor real, hifenização e padrões, dimensões de imagem, fontes). Nada novo em `lib/galley.dart` (API pública é do SP6).
- Nenhuma recursão proporcional à entrada (árvore de caixas, layout de blocos, tabelas aninhadas): pilha explícita.
- Unidades: px lógicos; `%`/`vw`/`vh` dos `CssLength` resolvidos no layout (`vw`/`vh` sobre o tamanho da página).
- Posição de leitura = `DocumentPosition` (item do spine + nó da árvore + deslocamento UTF-16), nunca número de página.
- Orçamento por fatia: **4 ms** (meta, §8.12.4); o paginador para entre blocos e mede em pedaços parágrafos grandes; estouros são contados.
- Clip de texto na **borda da página** (margem), nunca na da linha; epsilon de **0,01 px** nas comparações de altura (acúmulo em float32).
- Fallback de fonte **sempre declarado**: famílias calculadas (nomes internos do livro) + genéricas mapeadas pelo app + fallback final do app; testes declaram fontes explícitas.
- Flutter mínimo 3.47: o hífen desenhado não depende de `Hyphens.manual`.
- Teto de 2 MiB do APK (job `size`): padrões de hifenização contam.
- Limite de diagnósticos: 20 por código + 1 resumo (`LimitedDiagnosticSink`).
- Gates do SP2 (instruções 0,5% e A/B) valem desde o primeiro PR; suítes novas entram no catálogo.
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português.

## Review Focus

1. **Conteúdo sem ponto de quebra mais largo que a página** (URL de 300 caracteres, CJK sem pontuação, `white-space: pre`/`nowrap` com linha longa): quebra (ou corta no clip da página) e cada página avança ao menos uma linha — nunca laço infinito nem página vazia repetida (Tasks 6 e 11).
2. **Unidade indivisível maior que a página** (`inline-block`, linha de tabela, bloco `break-inside: avoid`, float de 2.000 px, linha com `font-size: 2000px`): é reduzida (imagem) ou cortada como último recurso, com `layout.oversizedContent`, e a paginação termina (Tasks 9, 10 e 11).
3. **Página degenerada** (largura ou altura 0, negativas, menores que as margens, 1×1, NaN vinda do app): sem exceção nem laço; a área de conteúdo vale no mínimo 1×1 px e o livro termina de paginar (Tasks 8 e 12).
4. **Posição de leitura em conteúdo que muda de forma** (dentro de palavra hifenizada, dentro de `display: none`, em capítulo que caiu no layout simples, em nó que não existe mais após trocar de preferência): mapeia para a página que contém o ponto seguinte visível, sem exceção (Tasks 12 e 13).
5. **Capítulo que não dá para ler** (provedor lança `GalleyException`, documento SVG ou imagem no spine, `body { display: none }`, capítulo vazio): capítulo com 0 páginas e diagnóstico quando cabe; os vizinhos paginam e a posição dentro dele vai para a primeira página seguinte (Task 12).

---

## Estrutura de arquivos

```
benchmark/lib/src/modes/layout_variants.dart   # deslocamentos de código do ab (Task 1)
benchmark/lib/src/modes/flutter_layout.dart    # modo informativo com medidor real (Task 19)
benchmark/lib/src/suites/layout_suites.dart    # suítes com medidor falso (Task 18)
benchmark/flutter_layout/                      # app Linux de perfil (Task 19)
.github/workflows/bench-ab-layout-check.yml    # validação do gate no CI (Task 1)
lib/src/features/layout/
  domain/geometry.dart            # LayoutRect, PageInsets
  domain/text_measurer.dart       # TextMeasurer, ParagraphSpec, MeasuredParagraph, LineInfo, LayoutClock
  domain/fake_text_measurer.dart  # FakeTextMeasurer, FakeClock
  domain/layout_style.dart        # leitura de ComputedStyle, layoutStyleHash
  domain/box_tree.dart            # LayoutBox e variantes, InlineSegment
  domain/box_builder.dart         # buildBoxTree
  domain/inline_paragraph.dart    # InlineContent → ParagraphSpec (+ mapa de offsets)
  domain/line_layout.dart         # mecanismo de parágrafo partido, linha hifenizada, pedaços
  domain/block_layout.dart        # FlowLayouter: blocos, margens, listas, inline-block, imagens
  domain/float_layout.dart        # floats e clear
  domain/table_layout.dart        # tabelas simples
  domain/fragmentation.dart       # regras de quebra, escolha do corte
  domain/paint_items.dart         # PaintItem, PageContent, PositionSpan
  domain/document_position.dart   # DocumentPosition
  domain/page_index.dart          # PageIndex (arranjos tipados)
  domain/layout_config.dart       # ReadingMode, LayoutConfig
  domain/book_paginator.dart      # BookPaginator, ChapterProvider, LayoutStep
  domain/chapter_cache.dart       # ChapterLayoutKey, cache por capítulo
  domain/memory_window.dart       # janela de parágrafos
  domain/estimate.dart            # ChapterStats, CharWidthCalibration, estimatePageCount
  domain/font_registry.dart       # FontRegistry abstrato, filtro de format()
  data/hyphenation/hyph_<lang>.dart  # padrões TeX verbatim (pt, en_us, es, fr, de_1996)
  data/hyphenation/ORIGEM.md         # origem, commit, SHA-1 e licença de cada arquivo
  data/hyphenation/hyphenator.dart   # Liang + catálogo por idioma
  data/image_header.dart          # dimensões pelo cabeçalho; capa SVG
  data/flutter_text_measurer.dart # dart:ui
  data/flutter_font_registry.dart # dart:ui
test/support/layout_fixture.dart  # styledChapter(), wordsForLines(), medidor e config padrão
test/fixtures/fonts/              # Noto Serif/Sans Arabic/CJK + OFL (só testes)
```

**Convenções de teste (medidor falso, Task 2)** usadas em todas as tasks: cada unidade UTF-16 avança `0,5 × fontSize` (+ `letterSpacing`; espaço + `wordSpacing`), U+00AD avança 0, U+FFFC avança a largura do placeholder; `line-height: normal` = `1,2 × fontSize`; `ascent = 0,8·fs + (lh − fs)/2`. Página padrão do `layout_fixture`: 448 × 624 com margens 24 → conteúdo **400 × 576**; corpo 16 px → 8 px por caractere, **50 caracteres por linha**, linha de 19,2 px, **30 linhas por página**. `wordsForLines(n)` = `n × 10` palavras `aaaa` separadas por espaço = exatamente `n` linhas. Folha dos fixtures: `body{margin:0} p{margin:0}` sobre a folha padrão, salvo indicação.

---

### Task 1: Gate `ab` robusto ao layout do código AOT

**Files:**
- Create: `benchmark/lib/src/modes/layout_variants.dart`, `.github/workflows/bench-ab-layout-check.yml`
- Modify: `benchmark/lib/src/modes/build.dart` (`compileRunner`), `benchmark/lib/src/modes/orchestration.dart` (`Versions`, `Session.prepare`), `benchmark/lib/src/modes/ab.dart`, `benchmark/lib/src/modes/stats.dart`, `benchmark/tool/bench.dart` (`--layout-variants`), `.github/workflows/bench-pr.yml` (`ab-shard` 2 → 4 fatias), `.github/workflows/bench-nightly.yml`, `benchmark/README.md` (seção "O modo `ab`: layout do código AOT"), `docs/PENDENCIAS.md`
- Test: `benchmark/test/modes/layout_variants_test.dart`, `benchmark/test/modes/ab_test.dart`, `benchmark/test/modes/stats_test.dart`

**Interfaces:**
- Produces:
  - `const List<int> kAbLayoutVariants = [0, 1, 2, 3];` — **4 deslocamentos** (decisão do plano; a spec deixou o número aberto).
  - `String layoutPaddingSource(int variant)`: biblioteca Dart determinística com `variant × 13` funções de enchimento distintas (corpo com aritmética sobre o argumento, para não serem fundidas), alcançáveis só por um ramo que nunca roda (`if (args.contains('--galley-layout-pad-never'))`); variante 0 = vazia.
  - `Future<File> compileRunner({required Directory checkout, required String outPath, int layoutVariant = 0, String? debugInfoPath})`: variante > 0 escreve, **no checkout temporário**, `benchmark/lib/src/_layout_pad.dart` e um ponto de entrada `benchmark/bin/bench_runner_layout.dart` que importa o enchimento **antes** de `bench_runner.dart` e chama `runner.main(args)`; `debugInfoPath` passa `-S <path>` ao `dart compile exe` (ELF com símbolos, para conferir endereços).
  - `Versions`: `final List<File> headExes; final List<File>? baseExes;` (uma por variante; `headExe`/`baseExe` viram getters da variante 0, usados pelo `instructions`, que **não muda**). `Session.prepare({..., int layoutVariants = 1})` compila as variantes de cada lado em paralelo (`Future.wait`).
  - `stats.dart`: `double medianOfMedians(List<List<double>> groups)` (mediana das medianas de cada grupo); `RatioInterval bootstrapMedianOfMediansRatio(List<List<double>> base, List<List<double>> head, {int resamples = 10000, double confidence = 0.95, int seed = 42})` — bootstrap **estratificado** (reamostra dentro de cada variante) da razão `medianOfMedians(head) / medianOfMedians(base)`.
  - `AbSamples` ganha `final List<int> variants` (paralelo a `nsPerIteration`); `evaluateAb` usa `bootstrapMedianOfMediansRatio` quando há mais de uma variante e `bootstrapMedianRatio` com uma (compatível com o noturno antigo).
  - `runAb({..., int layoutVariants = 4})`: rodada `i` usa a variante `i % layoutVariants` nos dois lados, ABBA mantido; `k` calibrado na variante 0 do head; checksum igual entre variantes do mesmo lado (senão `MeasurementFailure`); `--rounds` precisa ser múltiplo de `layoutVariants` e ≥ `2 × layoutVariants` (senão 64). O relatório ganha a linha "N deslocamentos de código por lado; mediana das medianas por deslocamento".
- Esquema no CI: `AB_ROUNDS: '16'`, `--layout-variants 4`, `ab-shard` com `shard: [1, 2, 3, 4]` (o tempo de compilação ×4 por lado é pago em paralelo e repartido em mais fatias).

- [ ] **Step 1: Testes que falham**
  - `layoutPaddingSource(0)` não declara função; `layoutPaddingSource(2)` declara 26 funções; duas chamadas com o mesmo argumento dão o mesmo texto; as fontes das variantes 1–3 são distintas.
  - `medianOfMedians([[1, 2, 3], [10, 11, 12], [4, 5, 6]]) == 5`; `medianOfMedians([[1], [3]]) == 2`.
  - Base com 4 variantes `[100, 100, 100, 108]` (5 amostras cada, ruído ±0,5) e head `[108, 100, 100, 100]` → `decideAb` **não** dá `regressed` (o caso do SP4: layout trocado entre os lados); head `[108, 108, 108, 108]` contra base `[100, …]` → `regressed`. Mesma `seed` → mesmo intervalo.
  - `evaluateAb` com uma variante só continua igual aos testes atuais (todos os testes existentes de `ab_test.dart` passam sem mudança).
  - CLI: `ab --rounds 15 --layout-variants 4` sai com 64; `--layout-variants 0` sai com 64.
  - `@Tags(['slow'])`: compila o runner do próprio checkout com variantes 0 e 2 e `debugInfoPath`; `nm` do ELF mostra o símbolo que contém `deobfuscateIdpf` em endereços diferentes **e** com `endereço % 64` diferente entre as variantes. Se o enchimento num arquivo do `benchmark/` não mover o código do `galley`, o passo 3 troca o local do enchimento para `lib/src/_layout_pad.dart` **do checkout temporário**, exportado por `lib/galley.dart` do checkout (nunca do repositório), e o teste decide.
- [ ] **Step 2:** FAIL (`cd benchmark && dart test test/modes`).
- [ ] **Step 3:** Implementar; atualizar `bench-pr.yml` e o `ab` longo do noturno (31 → 32 rodadas, `--layout-variants 4`); README do benchmark: subseção "Deslocamentos de código" com o esquema, o motivo (casos SP3/SP4), o custo de CI e como reproduzir localmente (`ab --layout-variants 1` = gate antigo).
- [ ] **Step 4:** PASS (`cd benchmark && dart test -x slow` e `dart test -t slow test/modes/layout_variants_test.dart`).
- [ ] **Step 5: Registrar os sensíveis em `docs/PENDENCIAS.md`** (seção "Benchmark"): "**Benchmarks sensíveis ao layout do código AOT** — `container/deobfuscate-idpf`, `container/decode-text-utf16`, `container/nav-parse-large`, `container/opf-parse-large`, `container/ncx-parse-large`, `container/open-fonts-idpf` oscilaram no SP4 sem mudança de código, conforme a CPU do runner (AMD EPYC 7763/9V74, Intel Xeon 8573C/6973P). Ficam aqui até o gate de deslocamentos (SP5, Task 1) provar no CI que os estabilizou; a evidência vai no README do benchmark."
- [ ] **Step 6: Validação no CI real.** Workflow `bench-ab-layout-check.yml` (`workflow_dispatch`, entradas `base`, `head`, `jobs` padrão 8, `variants` padrão 4): matriz de `jobs` execuções do `ab` com `--only` nos seis ids acima mais `container/crc32-1mib` e `container/zip-central-dir-2000`, escrevendo a CPU no resumo. Criar a branch descartável `ab-layout-aa` = `main` + um commit que só acrescenta uma função morta em `lib/src/features/style/domain/restyle.dart` (código que nenhum benchmark do container executa). Disparar com `base=main head=ab-layout-aa` e `variants=4`, repetindo até cobrir ao menos uma execução em **cada** CPU: EPYC 7763, EPYC 9V74, Xeon 8573C e Xeon 6973P. Esperado: nenhum `regressed`, e a variação de cada benchmark dentro de ±3%. Disparar também com `variants=1` (gate antigo) para registrar o contraste. Colar a tabela (CPU × benchmark × variação, antigo × novo) no README do benchmark. Se algum benchmark seguir instável, ele fica na pendência com os números; senão, o item sai na Task 20. Apagar a branch `ab-layout-aa` no fim.
- [ ] **Step 7: Commit** `feat(benchmark): gate ab com deslocamentos de código e mediana das medianas`

---

### Task 2: Base da feature — medidor abstrato, medidor falso, geometria e diagnósticos

**Files:**
- Create: `lib/src/features/layout/domain/geometry.dart`, `lib/src/features/layout/domain/text_measurer.dart`, `lib/src/features/layout/domain/fake_text_measurer.dart`
- Modify: `lib/src/core/diagnostics/diagnostic_codes.dart`
- Test: `test/features/layout/domain/fake_text_measurer_test.dart`

**Interfaces:**
- Produces:
  - `final class LayoutRect { const LayoutRect(double left, double top, double width, double height); double get right; double get bottom; LayoutRect translate(double dx, double dy); }`; `final class PageInsets { const PageInsets({double top = 0, double right = 0, double bottom = 0, double left = 0}); const PageInsets.all(double v); }`
  - `final class TextStyleSpec { const TextStyleSpec({required List<String> fontFamilies, required double fontSize, int fontWeight = 400, bool italic = false, double letterSpacing = 0, double wordSpacing = 0, double? lineHeight, int decorationLines = 0, int decorationStyle = 0, int color = 0xFF000000, List<String> fontFeatures = const [], String? locale}); int get layoutHash; }` — `lineHeight` é fator (`null` = normal); `layoutHash` (FNV-1a, como o `StableHasher` do SP4) **exclui** `color` e decorações.
  - `enum PlaceholderKind { indent, image, inlineBlock, ruby, verticalAlign }`; `final class PlaceholderSpec { const PlaceholderSpec({required double width, required double height, required double baselineOffset, required PlaceholderKind kind, int ref = -1}); }` — cada U+FFFC do texto consome o próximo placeholder, em ordem.
  - `final class TextRunSpec { const TextRunSpec(int start, int end, TextStyleSpec style); }`; `enum TextDirectionSpec { ltr, rtl }`; `enum TextAlignSpec { left, right, center, justify, start, end }`
  - `final class ParagraphSpec { ParagraphSpec({required String text, required List<TextRunSpec> runs, List<PlaceholderSpec> placeholders = const [], required TextDirectionSpec direction, TextAlignSpec align = TextAlignSpec.start, required TextStyleSpec baseStyle}); int get layoutHash; }`
  - `final class LineInfo { final int start, end; final double top, height, baseline, left, width; final bool hardBreak; }` (`end` exclusivo, inclui espaços finais).
  - `abstract interface class MeasuredParagraph { double get width; double get height; int get lineCount; LineInfo lineAt(int index); int lineNumberAt(int offset); List<LayoutRect> get placeholderBoxes; double get minIntrinsicWidth; double get maxIntrinsicWidth; void dispose(); }`
  - `abstract interface class TextMeasurer { MeasuredParagraph layout(ParagraphSpec spec, double width); }`
  - `abstract interface class LayoutClock { int get elapsedMicros; }`; `final class StopwatchClock implements LayoutClock` (real).
  - `final class FakeClock implements LayoutClock { void advance(int micros); }`; `final class FakeTextMeasurer implements TextMeasurer { FakeTextMeasurer({FakeClock? clock, double microsPerChar = 0}); int get layoutCalls; }` — regras da seção "Convenções de teste"; quebras gulosas depois de espaço, em U+00AD (sem largura reservada, como o Flutter), dos dois lados de U+FFFC e entre ideogramas/kana (U+3040–U+30FF, U+4E00–U+9FFF), nunca antes de `、。」）！？`; palavra maior que a largura quebra por caractere; `\n` força quebra (`hardBreak`); linha cresce com placeholders (`ascent = max(texto, baselineOffset)`, `descent = max(texto, height − baselineOffset)`); `rtl` só espelha `left`; avança o `clock` em `microsPerChar × text.length` por `layout`.
  - `DiagnosticCodes`: `layoutUnsupported = 'layout.unsupported'` (info), `layoutImageUnreadable = 'layout.imageUnreadable'` (warning), `layoutHyphenationUnavailable = 'layout.hyphenationUnavailable'` (info), `layoutOversizedContent = 'layout.oversizedContent'` (info), `layoutInternalError = 'layout.internalError'` (error), `layoutFontUnusable = 'layout.fontUnusable'` (info), `layoutChapterUnavailable = 'layout.chapterUnavailable'` (warning).

- [ ] **Step 1: Testes que falham**
  - `wordsForLines(3)` (fs 16, largura 400) → `lineCount == 3`, `height == 57.6`, linha 0 `start 0`, `end 50`, `width 392` (espaço final não conta), `baseline 14.4`.
  - `'aaaa­bbbb'` em largura 40 → 2 linhas, linha 0 termina no offset 5 (depois do U+00AD), `width 32`.
  - `'x' * 120` em largura 400 → linhas de 50, 50, 20 caracteres. `'漢字。漢'` em largura 16 → a linha 1 não começa com `。`.
  - Placeholder 40×60 `baselineOffset 60` no início de `'aaaa'` → `lineAt(0).height == 60 + 4.8`, `placeholderBoxes[0] == LayoutRect(0, 0, 40, 60)`.
  - `letterSpacing 2` em `'aaaaaaaaaa'` → largura 100; `wordSpacing 5` em `'a a a a a'` → +20.
  - `lineNumberAt(55)` em `wordsForLines(3)` → 1; `minIntrinsicWidth` de `'aa aaaa'` → 32, `maxIntrinsicWidth` → 56.
  - `FakeClock` com `microsPerChar 1` e texto de 500 caracteres → `elapsedMicros` 500; `layoutHash` igual para estilos que só diferem em `color`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test test/features/layout`).
- [ ] **Step 5: Commit** `feat(layout): medidor de texto abstrato, medidor falso e diagnósticos layout.*`

---

### Task 3: Árvore de caixas

**Files:**
- Create: `lib/src/features/layout/domain/layout_style.dart`, `lib/src/features/layout/domain/box_tree.dart`, `lib/src/features/layout/domain/box_builder.dart`, `test/support/layout_fixture.dart`
- Test: `test/features/layout/domain/box_builder_test.dart`

**Interfaces:**
- Consumes: `ParsedDocument`, `DocumentTree` (SP3); `StyledDocument`, `ComputedStyle`, `PropertyId`, `CssKeywords`, `CssLength`, `PseudoElement` (SP4).
- Produces:
  - `layout_style.dart`: `double resolveLength(CssValue v, {required double percentBase, required double viewportWidth, required double viewportHeight})` (`auto`/não comprimento → `double.nan`, finito ou NaN, nunca infinito); `const List<int> kLayoutProperties` (todas as `PropertyId` **exceto** `color`, `backgroundColor`, `backgroundImage`, `backgroundRepeat`, `backgroundPosition`, `backgroundSize`, `opacity`, `visibility`, as 4 cores de borda, `textDecorationColor`, `textEmphasisColor`); `int layoutStyleHash(StyledDocument s)` (FNV-1a sobre os valores de `kLayoutProperties` de cada estilo, na ordem de `elementStyles`).
  - `sealed class LayoutBox { int get node; int get style; }` (índice em `StyledDocument.styles`; −1 = estilo anônimo herdado do pai):
    - `BlockBox` (`BlockKind kind`: `block`, `listItem`, `flowRoot`, `inlineBlock`, `tableCaption`, `anonymous`; `List<LayoutBox> children`; `String? markerText` para `list-item`);
    - `InlineContentBox` (`List<InlineSegment> segments`) — bloco anônimo de conteúdo em linha;
    - `ImageBox` (`String path`, `String? alt`, `bool inline`, `bool svgCover`);
    - `TableBox` (`List<TableRowBox> rows`, `int columnCount`, `TableBox? caption` como `BlockBox`), `TableRowBox` (`List<TableCellBox> cells`), `TableCellBox extends BlockBox` (`int colspan`, `int rowspan`);
    - `FloatBox` (`LayoutBox content`, `bool right`).
  - `sealed class InlineSegment`: `TextSegment(int node, int start, int end, int style)`, `GeneratedTextSegment(String text, int style, int element)`, `AtomicSegment(LayoutBox box)` (imagem em linha, `inline-block`), `RubySegment(List<InlineSegment> base, String annotation, int annotationStyle, int element)`, `LineBreakSegment(int node)`, `InlineStart(int element, int style)`/`InlineEnd(int element)` (abre/fecha estilo; `vertical-align` lido aqui).
  - `final class BoxTree { final LayoutBox root; final int boxCount; final List<String> imagePaths; }`
  - `BoxTree buildBoxTree(ParsedDocument document, StyledDocument styled, {required DiagnosticSink sink})`
  - Fixture: `StyledDocument styledChapter(String body, {String css = 'body{margin:0} p{margin:0}', ReaderPreferences prefs = ReaderPreferences.none})` (folha padrão real, página 448×624), `String wordsForLines(int n)`, constantes `kTestContentWidth = 400` e `kTestContentHeight = 576` (a Task 12 acrescenta `LayoutConfig testConfig()`).
- Regras: `display` calculado decide o tipo; bloco com filhos mistos embrulha o conteúdo em linha em `InlineContentBox` anônimos (CSS 2.1 §9.2.1.1); `none` some (com descendentes; o `<title>` no `body` do modo tolerante do SP3 já é `none` pela folha padrão); `::before`/`::after` com `generatedTextOf` viram `GeneratedTextSegment` no início/fim; `::first-letter` divide o primeiro `TextSegment` (primeira letra + pontuação anterior, UAX#29 simplificado: pontuação Ps/Pi/Po + uma letra) com o estilo do pseudo; `::first-line` fica marcado no `InlineContentBox` (`firstLineStyle`) e é aplicado pela Task 5; `ruby`/`rt` → `RubySegment` (vários `rt` concatenados; `rp` some); `img` e `svg|image` → `ImageBox`; `<svg>` cuja única coisa visível é um `<image>` → `ImageBox(svgCover: true)` com o `href`/`xlink:href` resolvido pelo caminho do documento; outro `svg` → `ImageBox` do próprio documento (só reserva espaço, §8.12.8); `position: absolute/fixed`, `flex`/`grid`/`inline-flex`/`inline-grid`, `writing-mode` vertical → tratados como `block`/`inline-block` com 1 `layout.unsupported` por valor por documento; `table-*` fora de tabela → `TableBox` anônimo mínimo; `colspan`/`rowspan` dos atributos (inválido → 1, limitado a 1000/65534); marcador de lista pelo `list-style-type` (`disc` `•`, `circle` `◦`, `square` `▪`, `decimal` `N.`, `lower/upper-alpha|latin`, `lower/upper-roman`; outros → `decimal`), contando irmãos `li` e o atributo `start`/`value`.

- [ ] **Step 1: Testes que falham** (`styledChapter`)
  - `<p>a<em>b</em></p>` → raiz `BlockBox(body)` > `BlockBox(p)` > `InlineContentBox` com `[TextSegment 'a', InlineStart em, TextSegment 'b', InlineEnd em]`.
  - `<div>x<p>y</p>z</div>` → filhos do `div`: `InlineContentBox`, `BlockBox(p)`, `InlineContentBox`.
  - `<p style="display:none">x</p><p>y</p>` → um só `BlockBox`. `<p>a<title>t</title></p>` em `text/html` tolerante → o texto `t` não aparece.
  - `<ol start="3"><li>a</li><li>b</li></ol>` → marcadores `'3.'` e `'4.'`; `<ul><li>` → `'•'`; `list-style-type: lower-roman` no 4º item → `'iv.'`.
  - `p::before{content:"«"}` → primeiro segmento `GeneratedTextSegment('«')`; `p::first-letter{font-size:2em}` em `<p>“Era</p>` → primeiro `TextSegment` cobre `“E` com o estilo do pseudo.
  - `<ruby>漢<rp>(</rp><rt>かん</rt><rp>)</rp></ruby>` → `RubySegment(base 漢, annotation 'かん')`.
  - `<svg …><image width="600" height="800" xlink:href="../img/capa.jpg"/></svg>` em `OEBPS/text/capa.xhtml` → `ImageBox(path 'OEBPS/img/capa.jpg', svgCover: true)`; `<svg><rect/><image …/></svg>` → `ImageBox` do SVG, `svgCover false`.
  - `<div style="display:flex">` e `<div style="position:absolute">` → `BlockBox` + 2 `layout.unsupported`; 100 `div` flex → 1 diagnóstico.
  - `<td colspan="0">`, `colspan="x"` → 1; `colspan="5000"` → 1000.
  - 10.000 `div` aninhados com um `p` no fundo → sem estouro, < 2 s. `layoutStyleHash` igual entre `ReaderPreferences.none` e um tema escuro; diferente com `fontSize` ajustar 1,2.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): árvore de caixas a partir do documento estilizado`

---

### Task 4: Hifenização (Liang, padrões TeX pt/en/es/fr/de)

**Files:**
- Create: `lib/src/features/layout/data/hyphenation/hyph_pt.dart`, `hyph_en_us.dart`, `hyph_es.dart`, `hyph_fr.dart`, `hyph_de_1996.dart`, `ORIGEM.md`, `hyphenator.dart`; `tool/hyphenation/import_patterns.dart` (gerador, fora do pacote publicado via `.pubignore`)
- Test: `test/features/layout/data/hyphenator_test.dart`, `test/fixtures/hyphenation/<lang>.txt`

**Interfaces:**
- Consumes: `sha1` de `lib/src/features/container/data/crypto/sha1.dart`.
- Produces:
  - Cada `hyph_<lang>.dart`: `const String kHyph<Lang>Source = r'''<arquivo .tex verbatim>''';`, `const String kHyph<Lang>Sha1`, `const int kHyph<Lang>LeftMin`, `kHyph<Lang>RightMin` (dos metadados do hyph-utf8 para o idioma).
  - `final class Hyphenator { factory Hyphenator.fromTex(String source, {required int leftMin, required int rightMin}); List<int> breakpoints(String word); }` — `breakpoints` devolve os índices UTF-16 **dentro da palavra** onde cabe hífen, em minúsculas, com `\hyphenation{}` como exceções; lê `\patterns{…}` e `\hyphenation{…}` ignorando comentários `%`; trie em arranjos tipados.
  - `final class HyphenationCatalog { static Hyphenator? forLanguage(String tag); static String? patternKeyOf(String tag); }` — `pt*` → pt; `en*` → en-us; `es*` → es; `fr*` → fr; `de*` → de-1996 (inclusive `de-1901`/`de-CH`, decisão do plano); outros → `null`. Cada `Hyphenator` montado uma vez (preguiçoso).
  - `String insertSoftHyphens(String text, Hyphenator h)` — só em palavras de letras (`\p{L}` + `'`/U+2019 internos), com pelo menos `leftMin + rightMin` letras, sem U+00AD já presente.
- Regras: `hyphens: auto` → `insertSoftHyphens` com o idioma do elemento (`xml:lang`/`lang` mais próximo; senão `bookLanguage` do paginador; sem idioma → sem hifenização e sem diagnóstico); idioma sem padrões → `layout.hyphenationUnavailable` **uma vez por idioma por livro**; `manual` → só os U+00AD do texto; `none` → remove os U+00AD do texto. (A aplicação no texto fica na Task 5; aqui, o motor.)

- [ ] **Step 1: Conferir licença e origem.** Baixar de `github.com/hyphenation/tex-hyphen` (diretório `hyph-utf8/tex/generic/hyph-utf8/patterns/tex/`), num commit fixo, `hyph-pt.tex`, `hyph-en-us.tex`, `hyph-es.tex`, `hyph-fr.tex`, `hyph-de-1996.tex`. Ler o cabeçalho de **cada** arquivo e o `language.dat` / metadados do hyph-utf8 e classificar pela §8.12.7: permissiva (MIT, BSD, "livre distribuição", inclusive a do `en-us`, "unlimited copying… as long as not modified") → entra; LPPL → entra **sem modificação**, em arquivo próprio; outra que não permita redistribuir → o idioma **não entra**, `HyphenationCatalog` devolve `null` (vira `layout.hyphenationUnavailable`) e a pendência vai para `docs/PENDENCIAS.md` na Task 20. Escrever `ORIGEM.md` com, por arquivo: URL, commit, SHA-1, licença declarada no cabeçalho (citada), `leftMin`/`rightMin` e a nota de que o texto está **byte a byte igual** ao original. Conferir que todas são compatíveis com a BSD-3 do Galley; qualquer dúvida para e pergunta ao usuário.
- [ ] **Step 2: Gerar os arquivos** com `dart run tool/hyphenation/import_patterns.dart <dir>` (embute o `.tex` verbatim em string crua e grava o SHA-1; recusa arquivo com `'''`).
- [ ] **Step 3: Referências por idioma.** Instalar os padrões no TeX local (`pacman -S texlive-langportuguese texlive-langenglish texlive-langspanish texlive-langfrench texlive-langgerman`) e gerar, com `\showhyphens` (`luatex`, mesmo arquivo de padrões e mesmos mínimos), 40 palavras por idioma em `test/fixtures/hyphenation/<lang>.txt` (`palavra<TAB>hi-fe-ni-za-da`), incluindo palavras com acento, com exceção de `\hyphenation{}` e curtas demais; anotar no topo do arquivo o comando e a versão do TeX Live. É o oráculo: os valores não são escritos à mão.
- [ ] **Step 4: Testes que falham**
  - Cada linha dos 5 arquivos de referência bate com `breakpoints`.
  - Fixos (independentes do oráculo): en `hyphenation` → `hy-phen-ation`; nenhum ponto a menos de `leftMin` do início ou `rightMin` do fim em 1.000 palavras de cada referência; `breakpoints('a')` → `[]`; palavra com dígito → `[]`.
  - SHA-1 de `utf8.encode(kHyph<Lang>Source)` == `kHyph<Lang>Sha1` para os 5.
  - `HyphenationCatalog.patternKeyOf('pt-BR') == 'pt'`, `'EN-gb'` → `'en-us'`, `'it'` → `null`.
  - `insertSoftHyphens('Era extraordinariamente', pt)` não muda `Era` e insere U+00AD só nos pontos do oráculo em `extraordinariamente`.
  - Desempenho: hifenizar 1 MiB de texto pt < 1 s; montar o `Hyphenator` do de-1996 < 200 ms.
- [ ] **Step 5:** FAIL → implementar → PASS.
- [ ] **Step 6: Tamanho.** Medir os bytes dos 5 arquivos `.dart` e registrar no `ORIGEM.md`; rodar `dart run tool/bench.dart size` local (se houver Android SDK) ou anotar para o noturno; acima de 400 KiB somados, parar e discutir antes do commit.
- [ ] **Step 7: Commit** `feat(layout): hifenização de Liang com padrões TeX (pt, en, es, fr, de)`

---

### Task 5: Parágrafo de layout — trechos, recuo, ruby, sup/sub, fontes de fallback

**Files:**
- Create: `lib/src/features/layout/domain/inline_paragraph.dart`
- Test: `test/features/layout/domain/inline_paragraph_test.dart`

**Interfaces:**
- Consumes: `InlineContentBox`, `InlineSegment` (Task 3); `Hyphenator`, `HyphenationCatalog`, `insertSoftHyphens` (Task 4); `TextMeasurer` e specs (Task 2).
- Produces:
  - `final class FontContext { const FontContext({Map<String, String> genericFamilies = const {}, List<String> fallbackFamilies = const []}); List<String> familiesFor(CssFontFamilies families); }` — famílias calculadas (nomes internos do livro já vêm do SP4) + genéricos mapeados + `fallbackFamilies` no fim; genérico sem mapa é mantido pelo nome (`serif`, …).
  - `final class SourceMap { int nodeAt(int offset); int nodeOffsetAt(int offset); int offsetOf(int node, int nodeOffset); }` — paragrafo ↔ (nó, deslocamento), ignorando U+00AD inseridos e U+FFFC.
  - `final class InlineParagraph { final ParagraphSpec spec; final SourceMap source; final List<AtomicSegment> atomics; final List<RubySegment> rubies; final double indent; }`
  - `InlineParagraph buildInlineParagraph(InlineContentBox box, StyledDocument styled, DocumentTree tree, {required double containingWidth, required FontContext fonts, required TextMeasurer measurer, String? bookLanguage, required DiagnosticSink sink})`
- Regras:
  - `white-space`: `normal`/`nowrap` colapsam espaço (LF/TAB → espaço, sequências → 1, espaço no início/fim do bloco removido, espaço depois de outro espaço entre segmentos removido); `pre`/`pre-wrap`/`break-spaces` mantêm e LF vira `\n`; `pre-line` colapsa espaço e mantém LF; `nowrap`/`pre` trocam espaços por U+00A0 no texto medido e LF por `\n`. `<br>` → `\n`. `text-transform` aplicado aqui.
  - Recuo: `text-indent` ≠ 0 → U+FFFC no início com `PlaceholderSpec(kind: indent, width: indent, height: 0, baselineOffset: 0)`; negativo → placeholder de largura 0 e `InlineParagraph.indent` negativo (o bloco desloca a primeira linha).
  - `vertical-align: super` → trecho medido à parte e embutido como placeholder `verticalAlign`: `width` = largura do trecho, `height` = altura de linha do trecho, `baselineOffset = ascent do trecho + fs_pai / 3`; `sub` → `ascent − fs_pai / 5`; comprimento → `ascent + valor`; `top`/`middle`/`bottom`/`text-*` → como `baseline` (decisão do plano: `FontFeature` depende da fonte).
  - Ruby: placeholder `ruby` com `width = max(base, anotação)`, `height = altura da base + altura da anotação`, `baselineOffset = altura da anotação + ascent da base`; anotação no estilo do `rt` (folha padrão: 50%).
  - `inline-block` e imagem em linha: placeholder com o tamanho calculado pelo chamador (parâmetro nomeado `({double width, double height, double baseline}) Function(AtomicSegment)? atomicSize` de `buildInlineParagraph`; ausente → 0×0, a Task 8 passa o real).
  - `letter-spacing`, `word-spacing`, `font-*`, `direction` (do bloco → `TextDirectionSpec`), `text-align` (`start`/`end`/`justify`/`left`/`right`/`center`; `match-parent` → do pai), `locale` = idioma do elemento.
  - Hifenização pela regra da Task 4, por trecho; o `SourceMap` desconta os U+00AD inseridos.

- [ ] **Step 1: Testes que falham** (medidor falso, largura 400)
  - `<p style="text-indent:2em">` + `wordsForLines(1)` → U+FFFC no offset 0, `lineAt(0).end == 46` (U+FFFC + 9 palavras com espaço) e 2 linhas.
  - `<p>  a \n  b  </p>` → texto `'a b'`; `<pre>a\n  b</pre>` → `'a\n  b'`, 2 linhas.
  - `<p>x<sup>2</sup></p>` com `body` 16 px → 1 placeholder `verticalAlign` com `width 6.6667`, `baselineOffset 17.3333` (±0,001).
  - `<ruby>漢<rt>かん</rt></ruby>` com 16 px e `rt{font-size:50%}` → placeholder `width 8`, `height 28.8`, `baselineOffset 24.0`.
  - `<p lang="pt" style="hyphens:auto">extraordinariamente</p>` → U+00AD nos pontos do oráculo; `SourceMap.nodeOffsetAt` do `m` de `mente` = 15; `hyphens:none` com `a­b` no texto → `'ab'`; `<p lang="it" style="hyphens:auto">` em 2 parágrafos → 1 `layout.hyphenationUnavailable`; `<p style="hyphens:auto">` sem `lang` e `bookLanguage: null` → nenhum U+00AD e nenhum diagnóstico.
  - `font-family: "Body", serif` com `internalFamily` `gf…-body` e `FontContext(genericFamilies: {'serif': 'Literata'}, fallbackFamilies: ['Noto Sans'])` → `['gf…-body', 'Literata', 'Noto Sans']`.
  - `text-transform: uppercase` em `<p>ação</p>` → `'AÇÃO'`; `dir="rtl"` no `p` → `direction rtl`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): parágrafo de layout com recuo, ruby, sup/sub e hifenização`

---

### Task 6: Linhas — parágrafo partido, linha hifenizada e parágrafos gigantes

**Files:**
- Create: `lib/src/features/layout/domain/line_layout.dart`
- Test: `test/features/layout/domain/line_layout_test.dart`

**Interfaces:**
- Consumes: `InlineParagraph` (Task 5), `TextMeasurer` (Task 2).
- Produces:
  - `final class LaidLine { final int piece; final int lineInPiece; final int sourceStart, sourceEnd; final double top, height, baseline, left, width; final bool hyphenated; final int? remountedPiece; }` — `sourceStart/End` no texto do `InlineParagraph`.
  - `final class ParagraphLayout { final List<MeasuredParagraph> pieces; final List<LaidLine> lines; double get height; void dispose(); }` — `pieces`: o(s) `Paragraph` do bloco e os das linhas remontadas.
  - `final class LineSlot { const LineSlot(double left, double width); }`; `typedef LineSlots = LineSlot Function(double top, double lineHeightHint);` (largura disponível na altura `top`; floats usam isto na Task 9).
  - `ParagraphLayout layoutParagraph(InlineParagraph p, {required TextMeasurer measurer, required LineSlots slots, int fromSourceOffset = 0, int maxLines = 1 << 30, int chunkChars = kDefaultChunkChars})`
  - `const int kDefaultChunkChars = 6000;` (≈ 1.000 palavras; recalibrado pelo paginador, Task 12).
  - `ParagraphSpec specFrom(InlineParagraph p, int sourceStart, {int? sourceEnd, String? suffix, double? wordSpacing})` (sub-parágrafo de um intervalo, com `direction` explícita).
- **Algoritmo (§8.12.1–3, o teste não determina sozinho):**
  1. Mede o restante (`specFrom(p, início)`) na largura do slot atual.
  2. Aceita linhas enquanto o slot da próxima linha tiver a mesma largura (e `left`); quando a largura muda (float), o restante, a partir do início da linha seguinte, vira um `Paragraph` novo na largura nova (mecanismo 1).
  3. Linha aceita que termina em U+00AD: se `largura + largura('-' no estilo do fim da linha) ≤ slot`, só ela é remontada como `specFrom(p, start, sourceEnd: end − 1, suffix: '-', wordSpacing: w)` com `w = (slot − larguraRemontada) / espaços` quando o bloco é `justify` e a linha não é a última (`0` senão), e `remountedPiece` aponta o pedaço novo; se não couber, a linha é refeita na largura `slot − hífen` e o restante segue pelo mecanismo 1.
  4. Bloco com mais de `chunkChars` unidades: mede-se só até o primeiro espaço depois de `chunkChars`, aceitam-se as linhas menos a última, e o restante segue pelo mecanismo 1.
  5. Sem progresso possível (slot < largura de um caractere): aceita uma linha com pelo menos um caractere (Revisão 1).
  6. `::first-line` (marcado no `InlineContentBox`, Task 3): depois da primeira medição, o intervalo da linha 0 recebe o estilo do pseudo e o bloco é medido de novo **uma vez**; se a quebra mudar, vale a nova sem recalcular de novo.

- [ ] **Step 1: Testes que falham** (medidor falso, slot fixo 400 salvo indicação)
  - `'aaaa ' * 8 + 'bbbbbb­cccccc' + …` em `justify` → linha 0 `hyphenated`, remontada com texto `'aaaa aaaa aaaa aaaa aaaa aaaa aaaa aaaa bbbbbb-'`, largura 376 + `wordSpacing 3.0`; a linha 1 começa em `cccccc`.
  - `'aaaa ' * 9 + 'bbbbb­cccccc'` → a linha 0 não cabe com hífen (408 > 400): refeita em 392, termina depois do 9º `aaaa`; linha 1 começa em `bbbbb`.
  - Linha sem U+00AD no fim não é remontada (`pieces.length == 1` para `wordsForLines(5)`).
  - Slots `0 ≤ top < 100 → (100, 300)`, depois `(0, 400)` sobre `wordsForLines(10)` → 6 linhas com `left 100` e até 37 caracteres, depois linhas de 50; a união de `[sourceStart, sourceEnd)` de todas as linhas = `[0, length)`, sem buraco nem repetição.
  - Parágrafo de 50.000 caracteres com `chunkChars 2000` → nenhum `layout` mede mais de 2.100 unidades; união das linhas = texto inteiro; mesmas quebras que sem pedaços nos primeiros 1.900 caracteres.
  - Revisão 1: `'x' * 300` (sem espaço) em slot 400 → 6 linhas de 50; URL de 300 caracteres em `white-space: nowrap` → 1 linha de largura 2400 (o clip da página corta; Task 11 confere o avanço); slot 4 (menor que um caractere) → 1 caractere por linha e termina.
  - `rtl`: linha remontada mantém `direction rtl`.
  - `p::first-line{letter-spacing:8px}` em `wordsForLines(2)` → a linha 0 fica com 25 caracteres (16 px por caractere) e o resto do texto segue nas linhas seguintes sem estilo; o medidor é chamado 2 vezes para o bloco.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): linhas com parágrafo partido, hífen remontado e pedaços`

---

### Task 7: Imagens — dimensões pelo cabeçalho e capa SVG

**Files:**
- Create: `lib/src/features/layout/data/image_header.dart`
- Test: `test/features/layout/data/image_header_test.dart`

**Interfaces:**
- Consumes: `parseDocumentBytes` (SP3) para o SVG.
- Produces:
  - `final class ImageSize { const ImageSize(double width, double height, {String? preserveAspectRatio}); }`
  - `ImageSize? readImageSize(Uint8List bytes, {String? mediaType})` — PNG (IHDR), JPEG (primeiro SOF0–SOF15 exceto 4/8/12; EXIF de orientação 5–8 troca largura/altura), GIF (tela lógica), WebP (`VP8 `, `VP8L`, `VP8X`), BMP (cabeçalho DIB), SVG (`width`/`height` em px, pt, em=16, sem unidade; `%` ou ausentes → `viewBox`; nada → `null`). Corrompido ou truncado → `null`, nunca lança; lê no máximo os primeiros 64 KiB, exceto JPEG (varre segmentos até 1 MiB).
  - `typedef ResourceBytes = Future<Uint8List?> Function(String path);`
  - `Future<Map<String, ImageSize?>> resolveImageSizes(Iterable<String> paths, ResourceBytes read)` (chamado pelo paginador ao carregar o capítulo, fora do orçamento).
  - Capa SVG: `ImageSize` do `<image>` vem do `viewBox`/`width`/`height` do `<svg>` externo, com `preserveAspectRatio` (`none` estica; padrão `xMidYMid meet`).

- [ ] **Step 1: Testes que falham** (bytes montados no teste)
  - PNG 1×1, PNG 600×800 → tamanhos exatos; JPEG com SOF0 640×480 depois de um APP1 → 640×480; JPEG com EXIF orientação 6 → 480×640; GIF 10×20; WebP VP8 (lossy) 300×200, VP8L 300×200, VP8X 4000×3000; BMP 2×3.
  - SVG `<svg width="600" height="800">` → 600×800; `width="10cm"` → 377,95…; `viewBox="0 0 1200 1600"` sem `width` → 1200×1600; `width="100%"` + `viewBox` → do `viewBox`.
  - Truncado no meio do IHDR, JPEG sem SOF, arquivo vazio, 1 MiB de lixo → `null`, < 100 ms cada.
  - `resolveImageSizes` com uma leitura que devolve `null` → entrada `null`, sem lançar.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): dimensões de imagem pelo cabeçalho e capa SVG`

---

### Task 8: Layout de blocos — fluxo, margens, listas, `inline-block`, imagens, itens de pintura

**Files:**
- Create: `lib/src/features/layout/domain/block_layout.dart`, `lib/src/features/layout/domain/paint_items.dart`, `lib/src/features/layout/domain/document_position.dart`
- Test: `test/features/layout/domain/block_layout_test.dart`

**Interfaces:**
- Consumes: Tasks 2–7.
- Produces:
  - `final class DocumentPosition implements Comparable<DocumentPosition> { const DocumentPosition(int spineIndex, int node, int offset); }` — `node` é o índice do nó na `DocumentTree` (pré-ordem, estável para os mesmos bytes; o caminho por índices de filhos para o SP7 sai de `List<int> pathOf(DocumentTree t, int node)`), `offset` em UTF-16 no nó de texto (0 em elemento); ordem = (spine, nó, offset).
  - `paint_items.dart`: `sealed class PaintItem`:
    - `TextLinesItem(int paragraph, int firstLine, int lineCount, double dx, double dy)` — `paragraph` indexa `PageContent.paragraphs`;
    - `ImageItem(String path, LayoutRect rect, int objectFit)`;
    - `BoxDecorationItem(LayoutRect rect, int? background, List<BorderSide> sides /* top,right,bottom,left */, List<double> radii)` com `BorderSide(double width, int style, int color)` (`color` −1 = `currentcolor`, resolvido pelo SP6);
    - `ListMarkerItem(String text, int style, double x, double baseline)`;
    - `final class PositionSpan { final LayoutRect rect; final int node; final int start, end; }`;
    - `final class PageContent { final List<MeasuredParagraph> paragraphs; final List<PaintItem> items; final List<PositionSpan> positions; final LayoutRect clip; final int? background; final DocumentPosition start; }` — `clip` = área de conteúdo da página.
  - `final class LayoutContext { LayoutContext({required TextMeasurer measurer, required FontContext fonts, required Map<String, ImageSize?> imageSizes, required double viewportWidth, required double viewportHeight, String? bookLanguage, required DiagnosticSink sink, LayoutClock? clock}); }`
  - `final class FlowLayouter { FlowLayouter(BoxTree tree, ParsedDocument document, StyledDocument styled, LayoutContext context, {required int spineIndex, required double contentWidth, required double fragmentainerHeight /* double.infinity = sem páginas */}); FlowStep step({int? budgetMicros}); bool get done; }` com `sealed class FlowStep` = `FlowPage(PageContent page)` | `FlowPaused()` | `FlowEnd()`. Percurso iterativo com cursor (pilha de caixas + índice da linha), retomável entre blocos e entre pedaços de parágrafo.
- Regras: largura `auto` = disponível − margens/bordas/padding; `width`/`min-*`/`max-*` com `box-sizing`; `%` sobre o bloco contêiner; `height` só como mínimo (conteúdo que passa não é cortado); margens horizontais `auto` centralizam; **colapso de margens** verticais (irmãos adjacentes, pai/primeiro filho e pai/último filho sem borda/padding/conteúdo entre, bloco vazio que colapsa através; positivas → máximo, negativas → mínimo, mistas → soma do maior positivo com o mais negativo); `flow-root`, `inline-block`, célula e float não colapsam com filhos; marcador `outside` fora da caixa à esquerda (`ltr`) ou à direita (`rtl`) na linha de base da primeira linha, `inside` como `GeneratedTextSegment` no início; imagem em bloco: largura `auto` = intrínseca limitada à largura disponível e altura limitada à altura do fragmentador, proporção mantida (`width`/`height` CSS valem; um só dado → proporção); imagem sem tamanho legível → `layout.imageUnreadable` e o `alt` como texto em linha (sem `alt`, nada); `inline-block`: largura shrink-to-fit (`min(max(minIntrinsic, disponível), maxIntrinsic)`), layout interno, vira placeholder. Fundo e bordas → `BoxDecorationItem`; texto → `TextLinesItem` + `PositionSpan` por linha. Conteúdo com área ≤ 0 vira 1×1 (Revisão 3).

- [ ] **Step 1: Testes que falham** (`fragmentainerHeight: double.infinity`, uma "página" com tudo)
  - `<div style="margin-bottom:20px">a</div><p style="margin-top:30px">b</p>` → `p` em y = 19,2 + 30. Com `margin-top:-10px` no `p` → 19,2 + 10. `<div style="margin-top:10px"><p style="margin-top:25px">x</p></div>` → texto em y 25. `<div style="margin:10px 0"></div><p style="margin-top:5px">` → `p` em y 10. `<div style="padding-top:1px;margin-top:10px"><p style="margin-top:25px">` → texto em 36.
  - `<p style="width:50%;margin:0 auto">` + `wordsForLines(1)` → `TextLinesItem.dx == 100`, largura 200.
  - `<ul style="padding-left:40px"><li>a</li></ul>` → `ListMarkerItem('•')` com `x < 40` e mesma linha de base do texto; `list-style-position: inside` → marcador dentro do texto da primeira linha.
  - `<img src="a.png">` com tamanho 800×600 → `ImageItem` 400×300; `style="width:100px"` → 100×75; tamanho `null` e `alt="Mapa"` → texto `Mapa` + 1 `layout.imageUnreadable`.
  - `<span style="display:inline-block;border:1px solid">aa aaaa</span>` → placeholder de largura 58 (56 + 2 de bordas).
  - `<div style="background-color:red;border-top:2px solid blue">x</div>` → `BoxDecorationItem` com `background 0xFFFF0000`, `sides[0].width 2`.
  - `positions`: cada linha de `wordsForLines(3)` tem um `PositionSpan` cujo `[start, end)` no nó de texto cobre 50 caracteres.
  - Revisão 3: `contentWidth` 0, −5, NaN e 1 → `FlowEnd` sem exceção; com 1, cada linha tem 1 caractere.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): layout de blocos com colapso de margens, listas e itens de pintura`

---

### Task 9: Floats e `clear`

**Files:**
- Create: `lib/src/features/layout/domain/float_layout.dart`
- Modify: `lib/src/features/layout/domain/block_layout.dart`
- Test: `test/features/layout/domain/float_layout_test.dart`

**Interfaces:**
- Consumes: `LineSlots` (Task 6), `FlowLayouter` (Task 8).
- Produces: `final class FloatContext { void place(FloatBox box, double width, double height, double atY); LineSlot slotAt(double top, double height, double containerWidth); double clearY(int clear /* CssKeywords.left|right|both */); }` usado como `LineSlots` pelo `FlowLayouter`.
- Regras: largura do float shrink-to-fit; floats empilham lado a lado até a largura, senão descem para baixo do mais baixo; linhas ao lado medidas na largura estreita, ao passar do float o restante pelo mecanismo 1 (§8.12.2); bloco com `overflow` ≠ `visible` ou `flow-root` não se sobrepõe ao float (fica ao lado ou abaixo); `clear` desce até `clearY`; float maior que o espaço restante do fragmentador vai para o próximo (o texto continua no atual, na largura cheia); float maior que um fragmentador inteiro → cortado como último recurso com `layout.oversizedContent` (imagem: reduzida para caber).

- [ ] **Step 1: Testes que falham**
  - `<img style="float:left" src="a.png">` 100×100 + `wordsForLines(10)` → linhas 0–5 com `left 100` e largura ≤ 300 (37 caracteres), linhas seguintes com 50.
  - Dois floats `left` 100 e `right` 100 → linhas entre eles com largura 200.
  - `<p style="clear:left">` depois de float de 100 px → topo do `p` ≥ 100.
  - Três floats `left` de 150 → o terceiro desce para y = altura dos primeiros.
  - Página de 576 com 400 px ocupados e float de 300 px → float no topo da página seguinte; o texto seguinte continua na página atual com largura 400.
  - Revisão 2: `<div style="float:left;height:2000px">` → cortado em páginas, 1 `layout.oversizedContent`, paginação termina; imagem 400×2000 em float → reduzida para 115,2×576.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): floats com texto contornando e clear`

---

### Task 10: Tabelas simples

**Files:**
- Create: `lib/src/features/layout/domain/table_layout.dart`
- Modify: `lib/src/features/layout/domain/block_layout.dart`
- Test: `test/features/layout/domain/table_layout_test.dart`

**Interfaces:**
- Consumes: `TableBox`, `TableRowBox`, `TableCellBox` (Task 3); `minIntrinsicWidth`/`maxIntrinsicWidth` (Task 2).
- Produces: `final class TableGeometry { final List<double> columnWidths; final List<double> rowHeights; final List<LayoutRect> cellRects; }`; `TableGeometry layoutTable(TableBox table, double availableWidth, {required TableCellMeasure measure})` com `typedef TableCellMeasure = ({double min, double max}) Function(TableCellBox cell);` e `double Function(TableCellBox cell, double width) cellHeight` (parâmetro nomeado).
- Regras (CSS 2.1 §17.5.2, linhas gerais): grade com `colspan`/`rowspan` (ocupação em matriz); `table-layout: auto` → min/max por coluna (células de `colspan` distribuem o excesso igualmente), largura da tabela = `width` se dada, senão `min(soma dos max, disponível)` e ≥ soma dos min; sobra distribuída proporcional a `max − min`, falta (soma dos min > disponível) → tabela fica na soma dos min e transborda (clip da página); `table-layout: fixed` com `width` → larguras da primeira linha, resto dividido igualmente; `border-collapse: separate` com `border-spacing`; `collapse` → borda vencedora pela regra de largura (maior vence; empate: estilo `double` > `solid` > `dashed` > `dotted`), sem espaçamento; altura da linha = maior célula (as de `rowspan` repartem o excesso na última linha que cobrem); `caption` acima (`caption-side: bottom` abaixo); linha não é cortada entre páginas salvo se sozinha for maior que a página (aí corta entre linhas de texto das células, `layout.oversizedContent`).

- [ ] **Step 1: Testes que falham** (`border-spacing: 0`, `padding: 0`)
  - `<tr><td>aa</td><td>{100 × 'aaaa '}</td></tr>` em 400 → colunas 16 e 384.
  - `table-layout:fixed;width:400px` + primeira linha `<td style="width:100px">` e `<td>` → 100 e 300.
  - `<td colspan="2">` numa tabela de 2 colunas → `cellRects[0].width == 400`; `<td rowspan="2">` → altura = soma das duas linhas.
  - `border-collapse:separate;border-spacing:4px` com 2 colunas → `cellRects[1].left == 4 + col0 + 4`.
  - `collapse` com bordas 1 px e 3 px na divisa → 3 px.
  - Tabela de 100 linhas de 1 linha de texto → corta entre linhas da tabela (nenhuma linha da tabela dividida). Revisão 2: linha com uma célula de `wordsForLines(40)` → cortada entre linhas de texto, 1 `layout.oversizedContent`.
  - Tabela aninhada 200 níveis → sem estouro.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): tabelas simples (auto, fixed, colspan, rowspan, bordas)`

---

### Task 11: Fragmentação

**Files:**
- Create: `lib/src/features/layout/domain/fragmentation.dart`
- Modify: `lib/src/features/layout/domain/block_layout.dart`
- Test: `test/features/layout/domain/fragmentation_test.dart`

**Interfaces:**
- Consumes: `FlowLayouter` (Tasks 8–10).
- Produces:
  - `enum BreakClass { betweenBlocks, betweenLines, forced }`; `final class BreakCandidate { final double y; final BreakClass kind; final int penalty; }` — `penalty` em bits: `orphans`, `widows`, `keepHeading`, `avoidInside`, `avoidBefore`, `avoidAfter`.
  - `BreakCandidate chooseBreak(List<BreakCandidate> candidates, double limit)` — o último candidato com `y ≤ limit + 0,01` e `penalty == 0`; sem ele, relaxa nesta ordem: `orphans`/`widows` → `keepHeading` → `avoidBefore`/`avoidAfter` → `avoidInside`; sem nenhum candidato, corta na última linha que cabe (e, se nem uma cabe, aceita uma linha: Revisão 1/2).
- Regras: `break-before/after: page|left|right|recto|verso|always` → quebra forçada (sem página em branco, §4); `avoid`/`avoid-page` → penalidades; `break-inside: avoid` no bloco; `orphans`/`widows` do bloco (padrão 2) nos cortes entre linhas; título (`h1`–`h6` ou `break-after: avoid`) nunca é o último bloco da página quando há conteúdo depois — vai com o primeiro bloco seguinte (e com as `orphans` linhas dele); imagem nunca cortada (já reduzida à altura do fragmentador, Task 8); margem que encosta numa quebra não forçada é truncada para 0, mantida depois de quebra forçada; parágrafo cortado: o fragmento guarda `firstLine`/`lineCount` e o `dy` da página; o `clip` da `PageContent` é a área de conteúdo. Fragmentador infinito → nenhuma regra se aplica.

- [ ] **Step 1: Testes que falham** (página 400×576, 30 linhas)
  - Filler `wordsForLines(27)` + `p` de 4 linhas → página 1 com 27 + 2 linhas (viúvas), página 2 com 2.
  - Filler 29 + `p` de 5 linhas → página 1 só com o filler (órfãs), `p` inteiro na página 2.
  - Filler 29 + `<h2 style="margin:0;font-size:16px">t</h2>` + `p` de 3 linhas → `h2` na página 2.
  - Filler 20 + imagem 400×300 → página 1 termina no filler; imagem no topo da página 2. Imagem 800×1600 → 288×576 numa página.
  - `<p style="break-before:page">` depois de 1 linha → nova página; `page-break-after: always` idem; `<div style="break-inside:avoid">` de 5 linhas com 3 livres → vai inteiro.
  - Parágrafo de 100 linhas → 4 páginas (30, 30, 30, 10); a união dos `TextLinesItem` (`firstLine` + `lineCount`) cobre 0–99 sem duplicar; `dy` da página 2 = `−576` relativo ao parágrafo; `clip == LayoutRect(24, 24, 400, 576)`.
  - Margem: `p{margin-top:40px}` no topo de página após quebra não forçada → y 0; após `break-before: page` → y 40.
  - `orphans: 1; widows: 1` → página 1 com filler 29 + 1 linha.
  - Revisão 1: URL de 300 caracteres em `nowrap` repetida em 100 parágrafos → termina, cada página tem ≥ 1 linha. Revisão 2: `<div style="break-inside:avoid">` de 40 linhas → cortado (30 + 10), 1 `layout.oversizedContent`; linha de 2.000 px de altura (`font-size:2000px`) → uma página com ela, clip na borda, próxima página continua.
  - `chooseBreak`: candidatos `[(100, 0), (200, widows), (300, keepHeading)]` com limite 350 → 100; `[(200, widows), (300, keepHeading)]` → 200 (`orphans`/`widows` relaxam antes de `keepHeading`).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): fragmentação com órfãs, viúvas, título no pé e break-*`

---

### Task 12: Paginador por livro — provedor de capítulos, passo retomável, índice de páginas

**Files:**
- Create: `lib/src/features/layout/domain/layout_config.dart`, `lib/src/features/layout/domain/page_index.dart`, `lib/src/features/layout/domain/book_paginator.dart`
- Test: `test/features/layout/domain/book_paginator_test.dart`

**Interfaces:**
- Consumes: Tasks 2–11; `PageProgressionDirection` (SP1); `ParsedDocument` (SP3); `StyledDocument` (SP4); `resolveImageSizes` (Task 7).
- Produces:
  - `enum ReadingMode { singlePage, spread, scroll }`
  - `final class LayoutConfig { const LayoutConfig({required double viewportWidth, required double viewportHeight, ReadingMode mode = ReadingMode.singlePage, PageInsets margins = const PageInsets.all(24), double spreadGap = 0, FontContext fonts = const FontContext()}); double get pageWidth; double get pageHeight; int get layoutHash; }` — `spread`: página = `(viewportWidth − spreadGap) / 2`; valores não finitos ou < 1 viram 1 (Revisão 3). Margem efetiva por lado = `max(margem do app, min(margem do @page da editora, 12,5% da dimensão))` (decisão do plano).
  - `final class ChapterInput { const ChapterInput({required ParsedDocument document, required StyledDocument styled}); }`; `typedef ChapterProvider = Future<ChapterInput> Function(int spineIndex);`
  - `final class PageIndex { int get length; int spineOf(int page); DocumentPosition startOf(int page); int pageOf(DocumentPosition p); int firstPageOfChapter(int spine); int get bytesPerPage; }` — arranjos tipados (`Uint16List`/`Int32List`) que crescem dobrando.
  - `final class BookPaginator { BookPaginator({required int chapterCount, required ChapterProvider provider, required TextMeasurer measurer, required LayoutConfig config, required ResourceBytes resources, PageProgressionDirection direction = PageProgressionDirection.unspecified, String? bookLanguage, DiagnosticSink? sink, LayoutClock? clock}); Future<LayoutStep> step({required DocumentPosition target, int budgetMicros = 4000}); PageIndex get index; bool get complete; int get budgetOverruns; Future<PageContent> page(int n); int? pageOf(DocumentPosition p); DocumentPosition positionOf(int page); }` — `enum LayoutStep { progressed, targetReady, complete }`.
- Regras (§8.6, §8.12.4, §8.12.6): prioridade = capítulo de `target` até a página dele + 2 à frente + 1 atrás, depois o resto do livro em ordem do spine; carregar capítulo (provedor, tamanhos das imagens; fontes a partir da Task 15) fica **fora** do orçamento; o trabalho síncrono checa o relógio entre blocos e prevê o próximo bloco por `caracteres × µs/caractere observado` (média móvel); passo sempre progride ao menos um bloco ou pedaço (se passa do orçamento, `budgetOverruns++`); `chunkChars` = `clamp(orçamento/2 ÷ µs por caractere, 200, 6000)`; cada capítulo começa em página nova; capítulo sem conteúdo visível → 0 páginas (posição nele → primeira página seguinte; sem nenhuma seguinte, a última); provedor que lança `GalleyException` → `layout.chapterUnavailable` e 0 páginas; exceção inesperada no layout do capítulo → `layout.internalError` (error) e o capítulo é refeito pelo **layout simples** (cada nó de texto não vazio de bloco vira um parágrafo de 16 px, `serif`, sem estilo), e se o simples também falhar o capítulo fica com 0 páginas; `pageOf(p)` = maior página com `startOf ≤ p` (Revisão 4); o paginador guarda árvore e estilo só dos capítulos da janela e pede de novo ao provedor os outros quando precisa (`page(n)` de capítulo descarregado).

- [ ] **Step 1: Testes que falham** (medidor falso, `FakeClock`, provedor de mapa)
  - Livro de 3 capítulos de 100, 1 e 45 linhas → páginas 4 + 1 + 2 = 7; `firstPageOfChapter(1) == 4`; `positionOf(4).spineIndex == 1`.
  - `step(target: início do capítulo 2)` uma vez com orçamento grande → `targetReady` e o capítulo 2 tem páginas antes de o capítulo 1 terminar; repetindo até `complete` → 7 páginas, `index.length == 7`.
  - Fatias: 100 parágrafos de 500 caracteres, `microsPerChar 1`, orçamento 4000 → cada `step` avança o `FakeClock` ≤ 4000 µs e `budgetOverruns == 0`; parágrafo de 50.000 caracteres → todos os passos ≤ 4000 µs; orçamento 100 com blocos de 500 → cada passo faz exatamente 1 bloco e `budgetOverruns == passos`.
  - `pageOf` de uma posição dentro da 3ª linha da página 2 → 2; posição antes do início do livro → 0.
  - Revisão 5: provedor que lança `GalleyException` no capítulo 1 → 0 páginas nele, 1 `layout.chapterUnavailable`, capítulos 0 e 2 paginados, `pageOf(início do capítulo 1) == firstPageOfChapter(2)`; capítulo `body{display:none}` e capítulo SVG de capa sem texto (só `ImageBox`, que tem 1 página) → 0 e 1 páginas; capítulo vazio no fim → `pageOf` dá a última página.
  - Erro interno: um `ChapterInput` cujo `StyledDocument.elementStyles` é curto demais (índice fora) → `layout.internalError`, capítulo com o layout simples (texto presente nas páginas), nada escapa.
  - Revisão 3: `LayoutConfig(viewportWidth: 0, viewportHeight: -10)`, `(1, 1)` e `(double.nan, 600)` → `complete` sem exceção.
  - Revisão 4: posição num nó `display:none` → página do conteúdo visível seguinte; posição num offset dentro de palavra hifenizada → a página que contém a linha dessa palavra.
  - `PageIndex.bytesPerPage <= 12`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): paginador por livro com provedor de capítulos e passo com orçamento`

---

### Task 13: Modos de leitura, janela de memória, cache por capítulo e repaginação

**Files:**
- Create: `lib/src/features/layout/domain/memory_window.dart`, `lib/src/features/layout/domain/chapter_cache.dart`
- Modify: `lib/src/features/layout/domain/book_paginator.dart`, `lib/src/features/layout/domain/layout_config.dart`
- Test: `test/features/layout/domain/reading_modes_test.dart`, `test/features/layout/domain/chapter_cache_test.dart`

**Interfaces:**
- Consumes: `BookPaginator` (Task 12), `layoutStyleHash` (Task 3).
- Produces:
  - `final class Spread { final int? left; final int? right; }`; `Spread BookPaginator.spreadOf(int page)` — pares globais `(0,1), (2,3)…`; `ltr`/`unspecified` → `left` = par; `rtl` → `right` = par (a primeira página à direita).
  - Rolagem: `fragmentainerHeight = ∞`; o capítulo vira uma faixa contínua e as "páginas" do índice são **faixas** de `viewportHeight` (bordas invisíveis: um item que cruza a borda aparece nas duas faixas, cortado pelo `clip`); capítulos seguidos em fluxo contínuo com `kScrollChapterGap = 48.0` px entre eles (sem página nova); quebras forçadas viram nada (nenhum espaço extra além das margens).
  - `const int kWindowPagesBehind = 1, kWindowPagesAhead = 2;` `final class MemoryWindow { void focus(int page); int get paragraphCount; }` — fora de `[atual − 1, atual + 2]`, `MeasuredParagraph.dispose()` e o `PageContent` sai; voltar a uma página fora da janela refaz o layout do capítulo a partir do índice (mesmas páginas).
  - `final class ChapterLayoutKey { ChapterLayoutKey({required int styleHash, required double width, required double height, required ReadingMode mode, required int configHash}); }` (igualdade por valor); `final class ChapterCache { ChapterPages? lookup(ChapterLayoutKey k); void store(ChapterLayoutKey k, ChapterPages pages); }` com `ChapterPages` = as posições de início das páginas do capítulo; até 4 configurações guardadas por capítulo (LRU).
  - `Future<int> BookPaginator.reconfigure({LayoutConfig? config, ChapterProvider? provider, required DocumentPosition keep})` — devolve a página nova que contém `keep`; capítulos já com a chave no cache não são remedidos (páginas vêm do cache); trocar só o tema (estilos com o mesmo `layoutStyleHash`) não refaz a paginação: só os parágrafos da janela são reconstruídos (o medidor falso conta no máximo os parágrafos das páginas da janela).

- [ ] **Step 1: Testes que falham**
  - `spread`, viewport 896×624, `spreadGap 0` → página 448×624; `spreadOf(0)` = `(left 0, right 1)` em `ltr`, `(left 1, right 0)` em `rtl`; `spreadOf(3)` = `(2, 3)`/`(3, 2)`.
  - `scroll`, viewport 448×624, capítulos de 100 e 45 linhas: altura total = 1920 + 48 + 864 (+ margens), faixas = `ceil(total / 624)`; `<p style="break-before:page">` não cria faixa nova nem espaço; uma linha que cruza y = 624 aparece nas faixas 0 e 1.
  - Janela: navegar das páginas 0 a 20 → `paragraphCount` nunca passa do número de parágrafos de 4 páginas; voltar à página 3 → `PageContent` com os mesmos `TextLinesItem` (mesmos `firstLine`/`lineCount`) de antes.
  - Repaginação: posição no início da página 10 com fonte 16; `reconfigure` com estilos de fonte 24 → a página devolvida contém a posição (`positionOf(n) ≤ pos < positionOf(n + 1)`); trocar de volta para 16 → mesmo número de página 10 e `layoutCalls` dos capítulos já vistos = só os da janela.
  - Tema: `reconfigure` com estilos só de cor diferentes → `index` idêntico, `layoutCalls` ≤ parágrafos da janela. `ChapterLayoutKey` com mesmo `styleHash` e largura diferente → falta no cache.
  - Revisão 4: `keep` num nó que não existe no capítulo restilizado (índice ≥ número de nós) → página do início do capítulo, sem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): três modos de leitura, janela de memória, cache e repaginação`

---

### Task 14: Estimativa de páginas em isolate

**Files:**
- Create: `lib/src/features/layout/domain/estimate.dart`
- Modify: `lib/src/features/layout/domain/book_paginator.dart`
- Test: `test/features/layout/domain/estimate_test.dart`

**Interfaces:**
- Produces:
  - `final class CharWidthCalibration { CharWidthCalibration(Map<String, double> emPerChar); double emPerCharFor(String family, int weight, bool italic); }` — chave `'<família>|<peso>|<itálico>'`; ausente → média das presentes (vazia → 0,5).
  - `CharWidthCalibration calibrate(TextMeasurer measurer, List<TextStyleSpec> styles)` — mede no raiz uma amostra fixa de 1.000 caracteres (pangramas pt/en) por estilo.
  - `final class ChapterStats { final List<(String key, double fontSize, double lineHeight, int chars)> blocks; }` (um registro por bloco de texto, com a fonte dominante; transferível); `ChapterStats chapterStats(ParsedDocument d, StyledDocument s)` (Dart puro, roda no isolate de estilo do SP6).
  - `int estimatePageCount(ChapterStats stats, CharWidthCalibration cal, {required double contentWidth, required double contentHeight})` — por bloco, linhas = `ceil(chars × emPerChar × fontSize / contentWidth)`, altura = linhas × `lineHeight`; páginas = `ceil(altura / contentHeight)`, mínimo 1 se houver texto.
  - `BookPaginator`: `void setEstimates(List<int> pagesPerChapter)`; `int get estimatedTotalPages` (exato nos capítulos paginados + estimativa nos outros); `double progressOf(DocumentPosition p)` (páginas antes / total estimado). A estimativa nunca entra em `pageOf`.

- [ ] **Step 1: Testes que falham**
  - `calibrate(FakeTextMeasurer(), [estilo 16 px])` → `emPerCharFor(...) == 0.5`.
  - Capítulo `wordsForLines(300)` (fs 16, lh 19,2) → `estimatePageCount` 10 e o exato também 10; com `wordsForLines(301)` → 11.
  - `await Isolate.run(() => estimatePageCount(stats, cal, contentWidth: 400, contentHeight: 576))` == chamada local.
  - Livro de 3 capítulos com estimativas `[10, 10, 10]` e só o primeiro paginado com 12 páginas → `estimatedTotalPages == 32`; após `complete` → total exato.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): estimativa de páginas e progresso em isolate`

---

### Task 15: Registro de `@font-face` sob demanda (lado puro)

**Files:**
- Create: `lib/src/features/layout/domain/font_registry.dart`
- Modify: `lib/src/features/layout/domain/book_paginator.dart`
- Test: `test/features/layout/domain/font_registry_test.dart`

**Interfaces:**
- Consumes: `FontFaceRule`, `FontUrlSource`, `FontLocalSource` (SP4).
- Produces:
  - `abstract interface class FontLoader { Future<bool> load(String internalFamily, Uint8List bytes); }` (real na Task 16; falso nos testes).
  - `enum FontBytesKind { trueType, openType, collection, woff, woff2, unknown }`; `FontBytesKind sniffFont(Uint8List bytes)` (`00 01 00 00`/`true` → trueType, `OTTO` → openType, `ttcf` → collection, `wOFF`, `wOF2`).
  - `bool isUsableFormat(String? format)` — `null`, `truetype`, `opentype`, `truetype-variations`, `opentype-variations`, `collection` → true; `woff`, `woff2`, `embedded-opentype`, `svg` e desconhecidos → false.
  - `final class FontRegistry { FontRegistry(FontLoader loader, ResourceBytes read, {DiagnosticSink? sink}); Future<void> ensure(List<FontFaceRule> faces, Set<String> usedFamilies); }` — só as faces cuja `internalFamily` aparece em `usedFamilies` (famílias calculadas do capítulo); por face, a primeira `FontUrlSource` com `isUsableFormat` **e** bytes `trueType`/`openType`/`collection`; `FontLocalSource` ignorada (o app mapeia pelas genéricas); nenhuma utilizável → `layout.fontUnusable`, uma vez por família; cada (família, caminho) carregado uma vez por livro.
  - `BookPaginator` ganha o parâmetro nomeado `FontRegistry? fonts` e chama `ensure` ao carregar cada capítulo (fora do orçamento).

- [ ] **Step 1: Testes que falham** (carregador falso que registra chamadas)
  - Face `Body` com `[url(a.woff2) format("woff2"), url(a.otf) format("opentype")]` e `a.otf` começando com `OTTO` → carrega `a.otf` uma vez.
  - Face com só `woff` → 0 carregamentos, 1 `layout.fontUnusable`; face com `format("truetype")` mas bytes `wOFF` → não carrega, diagnóstico.
  - Face não usada pelo capítulo → não lida (`read` não chamado); dois capítulos com a mesma face → 1 carregamento.
  - `sniffFont` dos 5 cabeçalhos e de 3 bytes → kinds esperados / `unknown`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(layout): registro de @font-face sob demanda filtrando format()`

---

### Task 16: Medidor real (`dart:ui`) e registro real de fontes

**Files:**
- Create: `lib/src/features/layout/data/flutter_text_measurer.dart`, `lib/src/features/layout/data/flutter_font_registry.dart`, `test/fixtures/fonts/` (Noto Serif Regular, Noto Sans Arabic Regular, Noto Sans CJK JP Regular (primeira face), `OFL.txt`)
- Modify: `pubspec.yaml` (`flutter: sdk: flutter` em `dependencies`); `.pubignore` (fontes de teste fora do pacote)
- Test: `test/features/layout/data/flutter_text_measurer_test.dart`, `test/features/layout/data/flutter_font_registry_test.dart`

**Interfaces:**
- Consumes: `TextMeasurer`, `MeasuredParagraph`, specs (Task 2); `FontLoader` (Task 15).
- Produces:
  - `final class FlutterTextMeasurer implements TextMeasurer` — `ui.ParagraphBuilder` com `pushStyle` por `TextRunSpec`, `fontFamilyFallback` = `fontFamilies[1..]`, `addPlaceholder(width, height, PlaceholderAlignment.baseline, baselineOffset: …)` em cada U+FFFC (o U+FFFC não vai ao texto; o `SourceMap` já desconta), `textDirection`, `textAlign`, `height` = `lineHeight` com `TextHeightBehavior` padrão, `FontFeature`s pelos nomes; `paragraph.layout(ParagraphConstraints(width: …))`.
  - `final class FlutterMeasuredParagraph implements MeasuredParagraph { ui.Paragraph get paragraph; }` — `lineAt` de `computeLineMetrics()` (guardado) e o início de cada linha por **busca binária com `getLineNumberAt`** (nunca `getLineBoundary`, O(n)); `lineNumberAt` = `getLineNumberAt`; `placeholderBoxes` de `getBoxesForPlaceholders()`.
  - `final class FlutterFontLoader implements FontLoader` — `ui.loadFontFromList(bytes, fontFamily: internalFamily)`; exceção → `false`.
- Verificação antes de tudo: `flutter pub get` na raiz, `cd benchmark && dart pub get && dart compile exe bin/bench_runner.dart` e `dart test -x slow` continuam funcionando com a dependência nova (o `benchmark/` não pode alcançar os dois arquivos `data/flutter_*`). Se o `dart pub get` do benchmark não resolver o SDK do Flutter, usar o `dart` do Flutter (o mesmo que o CI usa) e documentar no README do benchmark.

- [ ] **Step 1: Testes que falham** (`flutter test`, fontes carregadas com `loadFontFromList`, família `Serif` com fallback `[ArabicF, CJKF]`, 18 px)
  - Linha hifenizada (Task 6 com o medidor real): texto pt com `hyphens: auto` em 202,93 px, `justify` → toda linha remontada tem `getBoxesForRange` do `-` com `right ≤ 202.93 + 0.01`, e as não-últimas vão a `202.93 ± 0.01`; rasterizar (`PictureRecorder` → `toImage`) e conferir que nenhum pixel de tinta passa da coluna 203. Roda igual em 3.47 e na estável (matriz do CI).
  - Corte entre páginas: 2.000 palavras em 360 px → linhas contíguas (`|fim(i) − início(i+1)| < 0.001`), soma das alturas = `height ± 0.01`, união das faixas `[start, end)` = texto inteiro; `lineAt` em parágrafo de 2.000 palavras custa < 50 µs por linha (sem `getLineBoundary`).
  - Placeholder 40×60 na linha de base → `placeholderBoxes[0].height == 60 ± 0.5`.
  - Determinismo: impressão FNV-1a de todos os `LineInfo` de 3 textos × 3 larguras igual em 20 repetições.
  - Bidi: parágrafo `ltr` com trecho árabe → `lineCount` 1 e o mesmo texto em `rtl` mantém os offsets.
  - Fallback: trecho CJK com `['Serif', 'ArabicF', 'CJKF']` → mesma largura que com `['CJKF']`.
  - `FlutterFontLoader`: bytes do Noto Serif com família `gf1-body` → `true` e um parágrafo com `gf1-body` mede igual a `Serif`; 10 bytes de lixo → `false`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS (`flutter test`; `cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `feat(layout): medidor de texto real (dart:ui) e registro de fontes`

---

### Task 17: Robustez, fuzz e tetos de memória

**Files:**
- Test: `test/features/layout/fuzz_test.dart`, `test/features/layout/memory_counter_test.dart`, `test/features/layout/end_to_end_test.dart`
- Modify: arquivos donos das falhas encontradas (correção + teste de regressão na task dona)

**Interfaces:**
- Consumes: Tasks 3–15; `buildEpub` (test/support), `styleDocument` (SP4).
- Produces: constantes `kMaxPageIndexBytesPerPage`, `kMaxWindowParagraphs`, `kMaxChapterBoxesPerKiB` em `memory_counter_test.dart`, calibradas (medido × 1,25) com comentário do valor medido.

- [ ] **Step 1: Testes que falham**
  - Ponta a ponta: EPUB do `buildEpub` com 3 capítulos (texto pt com `hyphens: auto`, tabela, float, imagem PNG, lista, `@font-face`), provedor = `parseDocumentBytes` + `styleDocument`; os três modos paginam até `complete`; nenhum diagnóstico `error`.
  - Fuzz `Random(42)`, 1.000 variações de estilo: `font-size` ∈ {0, 1e-9, 10000}, `line-height` 0/1e6, larguras/margens negativas e enormes, `width: calc(100% - 1e9px)`, `%` e `vw` simbólicos, `text-indent: -5000px`, `letter-spacing: -100px`, `orphans: 0`/`99999`, `border-width: 1e6`, tabelas com `colspan`/`rowspan` aleatórios → nenhuma exceção, `complete` em < 5 s cada, nenhuma `PageContent` com coordenada NaN/infinita.
  - Revisão 1/2/3 juntas: página 1×1 com URL de 300 caracteres, imagem 10000×10000 e tabela de 50 colunas → termina.
  - 10.000 `div` aninhados e um capítulo de 5 MiB de texto → sem estouro; o tempo de 5 MiB ≤ 6× o de 1 MiB (linear).
  - Tetos: `PageIndex.bytesPerPage <= kMaxPageIndexBytesPerPage`; `MemoryWindow.paragraphCount <= kMaxWindowParagraphs` navegando 200 páginas; caixas por KiB de XHTML ≤ `kMaxChapterBoxesPerKiB` no XHTML sintético de 1 MiB.
- [ ] **Step 2:** FAIL (ou passa: então os testes ficam como guarda). **Step 3:** Corrigir nas tasks donas e calibrar. **Step 4:** PASS (`flutter test`, suíte toda).
- [ ] **Step 5: Commit** `test(layout): ponta a ponta, fuzz de estilos extremos e tetos de memória`

---

### Task 18: Benchmark — suítes de layout com medidor falso

**Files:**
- Create: `benchmark/lib/src/suites/layout_suites.dart`
- Modify: `benchmark/lib/src/catalog.dart`
- Test: `benchmark/test/suites_layout_test.dart`

**Interfaces:**
- Consumes: `BookPaginator`, `FlowLayouter`, `FakeTextMeasurer`, `Hyphenator`, `buildLargeXhtml`, `buildPublisherCss`, `kHandmadeSpineBooks`, `styleDocument`.
- Produces (ids no catálogo, ciclo de 10–50 ms nativos, calibrado; checksum = soma de páginas, linhas e itens):
  - `layout/chapter-large-1mib` (XHTML de 1 MiB com a folha da editora, página 448×624, do zero até a última página);
  - `layout/repaginate-font-size` (mesmo capítulo, alterna fonte 16/20 via `reconfigure`);
  - `layout/fragment-many-breaks` (2.000 parágrafos curtos com `break-before` alternado, títulos e `orphans/widows: 3`);
  - `layout/table-large` (tabela 500 × 8 com `colspan`);
  - `layout/hyphenate-long-text` (1 MiB pt + en, `insertSoftHyphens`);
  - `layout/spine-hm-<livro>` (paginação completa de cada livro de `kHandmadeSpineBooks`, repetições calibradas);
  - `layout/steps-4ms` (mesmo capítulo em passos de 4000 µs com `FakeClock` e `microsPerChar 0.05`; checksum inclui `budgetOverruns`).

- [ ] **Step 1: Testes que falham:** ids novos existem e são únicos; duas execuções de cada suíte dão o mesmo checksum, ≠ 0; nenhum arquivo do `benchmark/` importa `data/flutter_*` (teste que varre os imports).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar e calibrar; rodar `instructions` local (`--counter perf`) e conferir variação < 0,01% entre duas execuções.
- [ ] **Step 4:** PASS (`cd benchmark && dart test -x slow`).
- [ ] **Step 5: Commit** `feat(benchmark): suítes de layout com medidor falso`

---

### Task 19: Benchmark — modo Flutter informativo (app Linux em perfil)

**Files:**
- Create: `benchmark/flutter_layout/` (`flutter create --platforms=linux`; `lib/main.dart` roda os benchmarks pedidos e imprime `ns=`/`checksum=`/`overruns=` no formato do `bench_runner --timing`, e sai), `benchmark/lib/src/modes/flutter_layout.dart`
- Modify: `benchmark/tool/bench.dart` (modo `flutter-layout`), `.github/workflows/bench-pr.yml` (job `flutter-layout`, **não obrigatório**), `.github/workflows/bench-nightly.yml`, `benchmark/README.md`
- Test: `benchmark/test/modes/flutter_layout_test.dart`

**Interfaces:**
- Consumes: `FlutterTextMeasurer`, `FlutterFontLoader` (Task 16), `BookPaginator`; estatística e relatório do `ab` (Task 1).
- Produces:
  - Benchmarks do app: `flutter/chapter-large` (capítulo de ~100 mil palavras sintéticas, Noto Serif embutida como asset do app), `flutter/relayout-width` (mesmo capítulo em 360 ↔ 412 px), `flutter/hyphenated-justify` (texto pt `justify` + `hyphens: auto`), `flutter/steps-4ms` (passos de 4000 µs com `StopwatchClock`; mede `budgetOverruns` e o maior passo).
  - `Future<int> runFlutterLayout({required String baseRef, required String headRef, int rounds = 9, String? outPath, String? reportPath})` — `flutter build linux --profile` do app em cada checkout (base sem `benchmark/flutter_layout/` → tudo `added`), rodadas intercaladas sob `xvfb-run -a`, IC 95% bootstrap da razão das medianas; **nunca reprova** (sai 0; 70 só em falha de medição), como o `compare` (§8.12.10). BMF `wall-time-ns` e `count` (`budget-overruns`).
  - CI: `ubuntu-latest` com `clang cmake ninja-build pkg-config libgtk-3-dev xvfb`, Flutter 3.47.5; envio ao Bencher no testbed novo `github-ubuntu-flutter`.
- [ ] **Step 1: Testes que falham:** `parseTimedRun` lê a saída do app (`ns=`, `checksum=`, `overruns=`); `runFlutterLayout` com base sem o app → linhas `added` e saída 0; regressão de 20% simulada → relatório marca `regressed` e a saída continua 0.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; rodar local (`dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`) e anexar ao README os números (tempo por capítulo, maior passo, estouros) — base para decidir depois, por decisão registrada, se vira gate.
- [ ] **Step 4:** PASS (`cd benchmark && dart test -x slow`; o job do CI conclui).
- [ ] **Step 5: Commit** `feat(benchmark): modo flutter-layout informativo com medidor real`

---

### Task 20: `wide` paginando o spine, documentação e pendências

**Files:**
- Modify: `benchmark/lib/src/modes/wide.dart`, `benchmark/README.md`, `README.md`, `docs/PENDENCIAS.md`
- Test: `benchmark/test/modes/wide_test.dart`

**Interfaces:**
- Consumes: `BookPaginator`, `FakeTextMeasurer`, `readWholeBook` (SP4).
- Produces:
  - `typedef BookPaginate = Future<int> Function(EpubBook book, List<ChapterInput> chapters, Map<String, Uint8List> resources);` — padrão: `BookPaginator` com `FakeTextMeasurer`, página 448×624, `singlePage`, provedor sobre os capítulos já estilizados; devolve o total de páginas. Diagnóstico `layout.internalError` → `WideInternalError` (`crashed`); exceção que não seja `GalleyException` → `crashed`.
  - `readWholeBook(file, {parse, style, paginate})`; `WideRead.pages`; BMF `wide/pages`.
- Documentação:
  - `benchmark/README.md`: SP5 `[x]` no checklist (ids `layout/*`, modo `flutter-layout`, tetos de `test/features/layout/memory_counter_test.dart`, `wide` paginando o spine); tabela da validação do gate de deslocamentos (Task 1).
  - `README.md`: `| 5. Layout e paginação | ✅ concluído |` (entra com o merge).
  - `docs/PENDENCIAS.md`:
    - **Benchmarks sensíveis ao layout do código AOT** (Task 1): remover se a validação provou a estabilidade nas 4 CPUs; senão manter com os números.
    - **Remover o contorno do hífen (SP5):** acrescentar onde o contorno mora (`lib/src/features/layout/domain/line_layout.dart`, passo 3 do algoritmo) e os testes a manter (`flutter_text_measurer_test.dart`, hífen dentro da margem).
    - **SP4 — `format()` do `@font-face` não é filtrado:** remover (feito na Task 15). **SP3 — `<title>` sem `<head>` em `text/html`:** remover (oculto pela folha padrão; teste na Task 3).
    - Nova seção `## SP5 — Layout`: idiomas de hifenização fora (licença, se algum caiu na Task 4) e idiomas além dos 5; `en-gb` usa `en-us` e `de-1901`/`de-CH` usam `de-1996`; `@page` combinado por `max(app, min(editora, 12,5%))`; `vertical-align` `top`/`middle`/`bottom`/`text-*` como `baseline`; `::first-line` sem recalcular após a quebra; `<img src="x.svg">` e SVG geral só reservam espaço (SP6/SP8); justificação gulosa (Knuth-Plass e kinsoku estrito como evolução, §7); posição de leitura guarda o índice do nó (o caminho por filhos sai de `pathOf`, para o CFI do SP7); modo `flutter-layout` informativo até decisão; estouros do orçamento medidos só no `flutter-layout`.
- [ ] **Step 1: Testes que falham:** `wide` com um paginador falso que lança `StateError` → `crashed`; com um que emite `layout.internalError` → `crashed`; o livro `hm/typography` tem `pages > 0`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. Rodar o `wide` local (cache `pg-wide`): queda real é bug, corrigida na task dona (3–15) com teste de regressão. Atualizar a documentação.
- [ ] **Step 4:** PASS (`cd benchmark && dart test -x slow`; `flutter test`; `dart format --set-exit-if-changed .`; `flutter analyze --fatal-infos`).
- [ ] **Step 5: Commit** `feat(benchmark): wide pagina o spine; docs e pendências do SP5`

---

## Notas de execução

- Branch `sp5/layout` (já criada, com o spec); a `main` exige PR e os checks `instructions` e `ab`.
- Ordem: Task 1 primeiro (o PR do SP5 já é medido pelo gate novo). Depois 2 → 3 → (4, 7 independentes) → 5 → 6 → 8 → 9 → 10 → 11 → 12 → 13 → (14, 15) → 16 → 17 → 18 → 19 → 20.
- A validação do gate no CI (Task 1, passo 6) roda em paralelo ao resto; o resultado decide a pendência na Task 20.
- Os benchmarks novos entram nos gates a partir da Task 18 e aparecem como `added`.
- Ao fechar, conferir o job `size` do noturno (teto de 2 MiB): o SP5 acrescenta os padrões de hifenização e a dependência do Flutter SDK.
