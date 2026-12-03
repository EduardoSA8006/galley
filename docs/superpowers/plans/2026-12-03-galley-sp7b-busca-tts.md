# Galley SP7b — Busca no livro e TTS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Entregar a 7b do SP7:
- busca no livro inteiro no worker, incremental, cancelável, sem caixa nem acento por padrão, com o resultado escolhido destacado;
- frases em ordem de leitura para TTS, com a posição de cada uma, destaque da frase falada e páginas que acompanham;
- os benchmarks de busca e de frases.

**Architecture:** Tudo reaproveita a base da 7a.
- **`reading/domain/` (Dart puro):**
  - a dobra (`FoldTable`) e a normalização com mapa;
  - o buscador por capítulo e o segmentador de frases;
  - a vista de fala (`SpeechView`) e a `Sentence`;
  - as cores derivadas de destaque;
  - os papéis de nota completos no `ReadingText`.
- **`reading/data/`:** a tabela gerada por `tool/unicode_fold/`.
- **Worker:**
  - monta o `ReadingText` de todos os capítulos na passagem `stats()` e o guarda num cache com teto em bytes;
  - junta, na mesma passagem, as chamadas de nota entre arquivos;
  - a busca é um pedido `SearchRequest` por capítulo, em `background`, no mesmo worker e no mesmo protocolo.
- **Raiz:**
  - a busca é `GalleySearch` (`reader/presentation/search/`);
  - o iterador de frases é `SentenceReader` (`reader/presentation/speech/`), preguiçoso, sobre o `ReadingCache`;
  - o resultado e a frase falada são camadas novas do `MarksPainter`, com as cores do `ReaderTheme` ou derivadas dele.
- Nenhuma lógica nova entra em `reader_session.dart` além de ganchos pequenos (PENDENCIAS, "Refatoração pós-SP7").

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47. Runtime só com `xml`, `meta` e `flutter`. `flutter_test` para widget e semântica. Benchmark Dart puro em `benchmark/` e app em `benchmark/flutter_layout/`. Exemplo com `flutter_riverpod` 3, `go_router` e `flutter_tts`, este **só no exemplo**.

**Spec:** `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md`. Este plano cobre **só a entrega 7b** (§9).
- Decisões [U] são inegociáveis; [A] e [C] valem.
- Decisões do usuário de 2026-12-03 depois do primeiro plano: **[U 12-03]**.
- Decisões do coordenador na revisão: **(decisão do coordenador)**.
- O que o §11 deixa a quem implementa e as adaptações forçadas pelas camadas: **(decisão do plano)**.
- Revisão: `.superpowers/sdd/plan-7b-review.md` (I1–I11 aplicados; os Minor no fim).
- Modelo de formato: `docs/superpowers/plans/2026-12-02-galley-sp7a-leitura.md`.

## Global Constraints

Requisitos do spec, literais:

- Dart puro no núcleo; `dart:ui` só no raiz (pai §7); feature-first + core + shared + MVVM; sem Riverpod no pacote.
- API pública só por `lib/galley.dart`, guardada pelo `tool/api_surface/test/public_surface_test.dart`; `test/architecture/layering_test.dart` vale para a feature nova.
- Desempenho: gates `instructions` (> 0,5%) e `ab` (≥ 5%) contra a `main`; orçamento de ~4 ms por fatia do agendador; nada pesado no raiz.
- Escritas da 1.0: latino, cirílico, grego, CJK horizontal, RTL/bidi; seleção bidi-ciente desde o início (pai §7).
- Acessibilidade do SP6 (rótulo por página, nós de imagem, ações de virar) não pode piorar.
- O worker é um isolate por livro que atende **um pedido de cada vez**, por prioridade `target` > `prefetch` > `background` (`ChapterSource`).
- O job `size` já está vermelho (+2,44 MiB); o SP7 mede o que acrescenta e não piora sem registrar.
- Repaginar ou regravar o `Picture` da página para desenhar seleção, destaque, resultado de busca ou frase falada. *(anti-meta)*
- Busca ou montagem de texto pesada no isolate raiz; travar a virada de página enquanto a busca roda. *(anti-meta)*
- Dependência nova (ICU, normalização Unicode, segmentador de frases). *(anti-meta)*
- **UI:** menu de seleção, barra e lista de busca, painel de marcações, balão/bottom sheet da nota, controles de TTS **[U]**. *(não-meta)*
- **Persistência** de marcações e da busca: o app salva **[U]**. *(não-meta)*
- **Síntese de voz:** fica com o app (`flutter_tts` etc.); o Galley não ganha dependência **[C]**. *(não-meta)*
- Na passagem `stats()` da abertura (que já faz a cascata de cada capítulo), o worker monta e guarda o `ReadingText` de todos os capítulos (cache com teto em bytes, ~32 MiB; acima, refaz sob demanda).
- A busca vira um pedido `search(chapter, query, options, token)` por capítulo, com prioridade `background`: um pedido `target` (virada de página) espera no máximo a busca de **um** capítulo, que com o texto em cache é varredura linear (alvo: < 5 ms por capítulo grande; o benchmark confere).
- se o benchmark mostrar espera do `target` acima de ~16 ms, isolate próprio vira o plano B.
- **Normalização [C]:** por padrão ignora caixa e acentos ("acao" acha "ação").
- Sem dependência: uma tabela gerada por `tool/` a partir do UnicodeData (decomposição canônica → letra base, faixas de marcas combinantes) e dobra de caixa completa, cobrindo latino, grego, cirílico, árabe (harakat) e hebraico (niqqud); `ß` → `ss`, ligaduras `ﬁ` → `fi`; `ё` → `е`, mas `й` fica `й` (letras distintas no russo) **[A]**.
- O texto normalizado leva um mapa (`Int32List`) normalizado → original, para devolver posições exatas.
- Espaços e quebras colapsam em um espaço (casa através de nós e linhas do mesmo bloco), U+00AD já não está no texto; fronteira de bloco não casa. CJK: substring direta.
- `SearchHit`: `start`, `end`, `spineIndex`, `chapter` (`ReaderChapter` com a entrada do sumário), `excerpt` (≈ 40 caracteres antes e 80 depois, cortado em fronteira de palavra, com "…"), `matchStart`/`matchEnd` no `excerpt`.
- Ordem do livro, do primeiro capítulo ao último, sem dar a volta a partir da posição atual **[U]**. Uma busca nova cancela a anterior do mesmo controller **[A]**. Cancelar descarta os pedidos de capítulo ainda na fila e o worker confere o `token` entre capítulos.
- Teto de resultados padrão 1.000 **[U]**: são os **primeiros** 1.000 do livro, e `truncated` avisa que há mais (uma busca por "a" não inunda a UI nem a memória).
- Destaque: o resultado escolhido usa um estilo próprio (camada de marcas); `SearchOptions.highlightAll` pinta também, mais fraco, os resultados das páginas visíveis.
- Terminadores `.` `!` `?` `…` e os de CJK (`。` `！` `？`), árabe (`؟` `۔`); aspas e parênteses de fechamento logo depois entram na frase.
- Não quebra: abreviações por idioma (listas curtas para pt, en, es, fr, de: `Sr.`, `Dra.`, `pág.`, `Mr.`, `e.g.`, `Nr.`, `M.` …), iniciais (`J. R. R.`), números (`3.14`, `1.º`), reticências seguidas de minúscula.
- Fronteira de bloco e `<br>` sempre quebram; frase acima de ~300 caracteres é partida em `;` `:` `,` ou espaço (limite dos motores de TTS) **[A]**.
- Idioma de cada frase: `xml:lang`/`lang` do nó, senão o do livro (já lido pelo `languages`).
- Atravessa capítulos (pede o `ReadingText` do seguinte ao worker antes de acabar o atual). Pula chamadas e corpos de nota e anotações de ruby por padrão; `readImageAlt` opcional **[A]**.
- `Sentence.positionAt` converte o deslocamento que o motor de TTS informa (o `onProgress` do `flutter_tts` dá início/fim da palavra) em posição, para destaque por palavra.
- `controller.showSpoken(start, end, {follow = true})` desenha a faixa falada (estilo próprio) e, com `follow`, vira a página (paginada) ou rola (rolagem) quando o **início** da faixa sai da vista; origem nova `PageChangeOrigin.speech`. `clearSpoken()` apaga. Se o usuário virar a página à mão, o Galley não volta sozinho até a próxima `showSpoken` fora da vista — pausar ou continuar é decisão do app.
- **Texto de leitura:** a nota oculta **não** entra no `ReadingText` de fluxo, então nem a busca nem o TTS a veem (sem geometria não há resultado mostrável).
- Seleção, marcações, busca e frase falada não mudam o rótulo da página.
- Testes com `meetsGuideline` antes e depois dos recursos ligados.
- **7b:** `GalleySearch`, `SearchOptions`, `SearchHit`, `SearchProgress`, `SearchSummary`, `SentenceReader`, `Sentence`, `SpeechOptions`, `PageChangeOrigin.speech`; no controller `search`, `showSearchHit`, `clearSearchHighlight`, `sentencesFrom`, `showSpoken`, `clearSpoken`.
- Formas propostas; os nomes finais ficam para quem implementa, a forma não.
- O teste de superfície e o `public_usage_test` ganham cada símbolo novo.
- `reading.textCacheLimited` (info: cache de texto do worker passou do teto). Todos com `location` por `nodeLocation`.
- Os pedidos novos do worker (`readingText`, `noteFragment`, depois `search`) entram no `chapter_worker_protocol.dart` de forma que 7b só acrescente.
- **7b:** busca no maior livro do corpus público sem quadro perdido no raiz (informativo `render/search-book`) e sem pedido `target` esperando mais que ~16 ms; "acao" acha "ação"; TTS lê o livro de exemplo do início ao fim com páginas acompanhando; benchmarks de busca no catálogo; plano de publicação da 0.x destravado.

**Decisões de 2026-12-03, tão fixas quanto o spec:**
- **[U 12-03] Partida do TTS.** O TTS começa na **palavra** da posição dada, o padrão de mercado: o app passa o início da página ou da seleção. Em CJK, sem espaços, o recuo nunca vai ao início do parágrafo (Task 8).
- **[U 12-03] Cores.** As cores do resultado de busca e da frase falada são dois campos **opcionais** novos do `ReaderTheme`, `searchHighlight` e `speechHighlight` (`int?` ARGB), que entram em `==`/`hashCode`, e o construtor continua compatível. Sem eles, ou sem tema, o Galley deriva as cores das em uso, legíveis no tema escuro. Trocar só essas cores é só repintura (Task 5 e Task 9).
- **(decisão do coordenador) O que o TTS não lê:**
  - links de volta, **nunca**;
  - com `skipNotes`, os corpos de nota de EPUB 2 que a classificação do popup reconhece, além dos papéis semânticos da 7a.

  Uma chamada detectada só pela heurística e sem sobrescrito continua sendo lida (PENDENCIAS). Tasks 6, 7 e 8.

**Convenções do plano** (as mesmas da 7a):
- Camadas: `domain/` não importa Flutter, `data/` nem `presentation/`; nada em `features/reading/` importa `features/reader/`.
- Cada task que expõe um símbolo, ou um membro público novo, atualiza na mesma task o teste de superfície e o `test/api/public_usage_test.dart`.
- `docs/PENDENCIAS.md`, `README.md` e `benchmark/README.md` só nas Tasks 1 (o item do toque na borda) e 13. As outras tasks põem o texto da pendência no relatório.
- O rótulo `perf-regression-accepted` só com aprovação do usuário. Nenhuma task o aplica, e a regressão vai para o relatório.
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português.
- `dart format`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy,golden` verdes em todo commit.
- Medições de `instructions` rodam dentro de `benchmark/`.

## Review Focus

1. **Livro grande e troca de estilo.** Casos:
   - livro maior que o teto do cache e duas buscas seguidas;
   - busca logo depois de mudar a fonte;
   - virada de página para um capítulo fora da janela durante a busca.

   Esperado: a segunda busca não remonta o prefixo quente do livro; depois do `restyle` de fonte, nenhum texto é remontado; o `target` espera no máximo um capítulo. (Tasks 7 e 12.)
2. **Termo que atravessa o que o leitor não vê, e dobra que muda o tamanho.** Casos:
   - limite de `<i>`/`<b>`, `<br>`, U+00AD do livro, espaços do fonte e `pre` → casam;
   - fronteira de bloco, inclusive depois de um `<br>` final → não casa;
   - `ß`/`ﬁ`/`İ` e NFD → a posição cobre o caractere original inteiro.

   (Tasks 1 e 4.)
3. **Busca interrompida.** Casos: cancelar no meio, busca nova, `dispose`, queda do worker e `restyle` de métricas. Esperado:
   - nenhum resultado depois do cancelamento e a fila sem `SearchRequest`;
   - `done` com `cancelled: true`, ou com o erro do livro fechado ou do worker;
   - nada perdido nem duplicado.

   (Tasks 7 e 9.)
4. **TTS no que não se lê e na fronteira.** Casos e esperado:
   - chamada logo depois do ponto (`secou.¹ Fim.`) → duas frases;
   - `↩` e notas EPUB 2 no mesmo arquivo ou em outro → nunca lidos;
   - capítulo de notas de fim → pulado sem travar o raiz;
   - capítulo só de imagem → pulado;
   - virada manual → não é desfeita;
   - na rolagem, a linha abaixo da viewport numa faixa parcialmente visível → acompanha;
   - travessia de capítulo → acompanha nas três vistas.

   (Tasks 6, 8 e 10.)
5. **Escritas fora do latino.** Casos:
   - CJK sem espaço depois de `。`, árabe `؟`/`۔`, hebraico;
   - frase CJK de 400 caracteres partida em 300 sem cortar par substituto;
   - partida do TTS no meio de texto CJK;
   - trecho de resultado em CJK.

   Esperado: o trecho tem contexto, e a fala começa no caractere, não no parágrafo. (Tasks 3, 4 e 8.)

---

## Estrutura de arquivos

```
lib/src/features/reading/
  domain/reading_text.dart        # isBlockBreak, languageAt, endPositionAt (1); papéis de nota completos (6)
  domain/notes.dart               # sinais da chamada × do alvo (6)
  domain/text_fold.dart           # FoldTable (2)
  data/fold_table_data.dart       # tabela gerada (2)
  domain/sentences.dart           # nextSentence, abreviações (3)
  domain/text_search.dart         # NormalizedText, normalizeForSearch, searchChapter, excerpt (4)
  domain/search_options.dart      # SearchOptions, SearchProgress, SearchSummary, SpeechOptions (5)
  domain/highlight_colors.dart    # highlightColorsFor (5)
  domain/sentence.dart            # SpeechView, Sentence, sentenceFrom, speechStartOffset (8)
  presentation/marks_painter.dart # camadas de busca (9) e de fala (10)
lib/src/features/style/domain/reader_preferences.dart  # ReaderTheme.searchHighlight/speechHighlight (5)
lib/src/features/reader/
  domain/search_hit.dart          # SearchHit (5)
  presentation/search/galley_search.dart     # GalleySearch (9)
  presentation/speech/sentence_reader.dart   # SentenceReader (8)
tool/unicode_fold/generate_fold_table.dart   # gerador (2)
```

**Convenções de teste.** As da 7a:
- `ControllerHarness`: `FakeTextMeasurer` + `FakeClock` + `FakeFrameDriver` + `InProcessChapterSource`.
- `readerBook(...)` com página 448×624 e margens 24.
- `ProbeChapterSource`, com `readingCalls` (spine, prioridade), para contar e segurar pedidos. `queuedRequests` se lê da fonte supervisionada por baixo.
- As fixtures `notesSemanticAside`, `notesEndnotesFile`, `notesEpub2SameFile`, `notesEpub2SeparateFile` e `notesFalsePositives` de `test/support/notes_fixture.dart`.

"Step 2: FAIL" significa: falha de compilação (símbolo inexistente) ou asserção, com a mensagem indicada no passo.

---

### Task 1: `ReadingText` para busca e fala, e a decisão do toque na borda

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Modify: `lib/src/features/reading/domain/reading_text.dart` (`ReadingText`, `_TextBuilder`, `buildReadingText`, `retainedBytes`), `docs/PENDENCIAS.md` (seção "SP7 — Recursos de leitura (7a)", item "Toque na borda no meio da virada")
- Test: `test/features/reading/domain/reading_text_test.dart`

**Interfaces:**
- Consumes: `ReadingText`, `_isSeparator` (7a).
- Produces:
  - **`bool isBlockBreak(int offset)`**: `true` só para o `\n` entre blocos (o trecho separador que `_isSeparator` já reconhece). O `\n` de `br`, `pre` e `pre-line` → `false`.
  - **`String? languageAt(int offset)`**: o idioma declarado mais próximo do nó do caractere, aparado, subindo até o `<html>`. No mesmo elemento, **`xml:lang` vence `lang`**. Devolve `null` sem declaração e `''` para `lang=""` explícito. O idioma do livro é aplicado por quem chama (Task 8).
    - Guardado em corridas: `Int32List languageRunStart` e `List<String?> languageRunValue`, montadas pelo `_TextBuilder` no mesmo percurso.
    - Entram no `retainedBytes`.
  - **`DocumentPosition endPositionAt(int end)`**: a posição logo depois do caractere `end − 1`.
    - Trecho de texto → `(nó, deslocamento + 1)`.
    - Elemento (`br`, U+FFFC) → `positionAt(end)`.
    - `end == 0` → `positionAt(0)`.

    É o fim exclusivo dos resultados de busca e das frases.

- [ ] **Step 1: Testes que falham**
  - `<p>um<br/>dois</p><p>três</p>` → `text == 'um\ndois\ntrês'`; `isBlockBreak(2) == false`; `isBlockBreak(7) == true`.
  - `<pre>a\nb</pre>` → `isBlockBreak(1) == false`.
  - `<html lang="pt-BR">…<p>Olá <span xml:lang="en">world</span>.</p><p lang="">x</p>`:
    - `languageAt(0) == 'pt-BR'`, `languageAt(4) == 'en'`, `languageAt(9) == 'pt-BR'`;
    - no `x`, `languageAt == ''`;
    - sem `lang` em lugar nenhum → `null`.
  - `<span lang="fr" xml:lang="de">x</span>` → `'de'`.
  - `<p>Um <b>dois</b></p>` → `endPositionAt(7) == (0, nóDeDois, 4)`, `endPositionAt(2) == (0, nóDeUm, 2)`.
  - `<p>extra­ordinário</p>` (U+00AD do livro) → `endPositionAt(14) == (0, nó, 15)`.
  - `<p>a<img alt="x"/></p>` → `endPositionAt(2) == positionAt(2)`.
  - `retainedBytes` cresce com as corridas de idioma.
  - FAIL esperado: `isBlockBreak` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading/domain/reading_text_test.dart`).
- [ ] **Step 3:** Implementar. As corridas mudam só quando o idioma do nó muda; a herança é pela pilha do percurso, sem subir a árvore por caractere.
- [ ] **Step 4: Custo.** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/text-build-large --bench reading/worker-open-hm`. Delta no relatório (gate > 0,5%).
- [ ] **Step 5: PENDENCIAS — decisão do usuário de 2026-12-03** (dada no pedido deste plano). No item "Toque na borda no meio da virada":
  - o débito (2) vira decisão: "**[U] 2026-12-03:** com seleção ativa, o toque na borda no meio da virada só limpa a seleção e assenta, sem acumular (coerente com o §8.4)";
  - os débitos (1), (3) e (4) ficam, renumerados (1)–(3).
- [ ] **Step 6:** PASS (`flutter test test/features/reading`).
- [ ] **Step 7: Commit** `feat(reading): quebra de bloco, idioma e fim de intervalo no texto de leitura`

---

### Task 2: Tabela de dobra gerada do UnicodeData

**Modelo sugerido:** opus

**Files:**
- Create: `tool/unicode_fold/generate_fold_table.dart`, `lib/src/features/reading/domain/text_fold.dart`, `lib/src/features/reading/data/fold_table_data.dart` (gerado)
- Test: `test/features/reading/domain/text_fold_test.dart`, `test/tool/generate_fold_table_test.dart`

**Interfaces:**
- **Camadas (decisão do plano).** O `domain/` não pode importar `data/`. Por isso:
  - `text_fold.dart` (domain) define a estrutura e a consulta;
  - `fold_table_data.dart` (data) tem os dados e a instância;
  - quem usa (o worker em `reader/data`, o raiz em `reader/presentation`, o benchmark) injeta a tabela.
- **`final class FoldTable`** em `text_fold.dart`:
  - `FoldTable.decode(String caseData, String baseData, String decompositionData)`;
  - `String? foldUnit(int codeUnit, {required bool foldCase, required bool foldDiacritics})`: `null` = inalterado, `''` = removido, senão a substituição (1 a 3 unidades).
    - Com `foldDiacritics`: base, sem marcas.
    - Sem ele: **decomposição canônica completa** (marcas mantidas), para texto NFC e NFD se encontrarem (M8).
    - Depois, a caixa. `Á` → `a`.
  - **Ligaduras U+FB00–U+FB06 (decisão do plano):** uma seção própria em `caseData`, marcada "sempre", expandida com qualquer opção: não são caixa nem acento.
  - Consulta direta por arranjo para U+0000–U+1FFF e mapa para U+FB00–U+FB4F, montados na primeira chamada.
- **`fold_table_data.dart`** (gerado; cabeçalho com a versão do Unicode e o SHA-1 das entradas):
  - `const String kCaseFoldData`, `kBaseFoldData` e `kDecompositionData`;
  - `final FoldTable kFoldTable = FoldTable.decode(…)`.
  - Formato compacto **(decisão do plano, §11):** registros `[unidade][n][n unidades]` numa `String`, só BMP.
- **Gerador** `tool/unicode_fold/generate_fold_table.dart`:
  - uso: `dart run tool/unicode_fold/generate_fold_table.dart <dir>`, com `UnicodeData.txt` e `CaseFolding.txt` do Unicode 16.0.0;
  - função pura exposta para teste: `({String caseData, String baseData, String decompositionData}) buildFoldData(String unicodeData, String caseFolding)`.
  - **Faixas:** U+0000–U+052F, U+0591–U+05C7, U+0610–U+061A, U+064B–U+065F, U+0670, U+06D6–U+06ED, U+1E00–U+1FFF e U+FB00–U+FB4F (ligaduras latinas e as formas hebraicas de apresentação, que têm decomposição canônica).
  - **Caixa:** `CaseFolding.txt` com status `C` + `F`.
  - **Base:** decomposição canônica recursiva (campo 5 sem `<tag>`). Fica a primeira letra se o resto é `Mn`. Todo `Mn` das faixas vira `''`.
  - **Exceção:** `й`/`Й` (U+0439/U+0419) não perdem a breve.
  - O `.pubignore` já exclui `/tool/`, e o `analysis_options.yaml` exclui `tool/**`; a Task 13 analisa o gerador à parte.

- [ ] **Step 1: Testes que falham**
  - **`text_fold_test`**, com as duas opções ligadas:
    - `ação` → `acao`; `straße` → `strasse`; `ﬁm` → `fim`; `ΆΝΘΡΩΠΟΣ` → `ανθρωποσ`; `ς` → `σ`;
    - `ёлка` → `елка`; `йод` → `йод`; `İ` → `i`;
    - `كِتَاب` → `كتاب`; `שָׁלוֹם` → `שלום`; `שּׁ` (U+FB2C) → `ש`;
    - NFD `a` + U+0303 → `a`.
  - **Opções:**
    - só caixa: `Ação` → `ação` (decomposto);
    - só acento: `Ação` → `Acao`;
    - `matchCase` + `matchDiacritics`: `ﬁ` → `fi`, `ß` fica `ß`;
    - `ã` NFC e `a` + U+0303 dão a mesma saída.
  - **`generate_fold_table_test`**, com trechos de `UnicodeData.txt` e `CaseFolding.txt` em string (linhas de `00E7`, `0327`, `0439`, `0306`, `00DF`, `FB01`, `03C2`):
    - `ç` → base `c`, decomposição `c` + U+0327;
    - `й` sem registro de base;
    - `ß` → caixa `ss`;
    - `ﬁ` → `fi` na seção "sempre".
  - FAIL esperado: `FoldTable` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading/domain/text_fold_test.dart test/tool`).
- [ ] **Step 3:** Implementar o gerador. Baixar as duas entradas do Unicode 16.0.0 para um diretório temporário fora do repositório e gerar `fold_table_data.dart`. Anotar o tamanho do arquivo gerado no relatório.
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/tool test/architecture`; `dart analyze tool/unicode_fold`).
- [ ] **Step 5: Commit** `feat(reading): tabela de dobra de caixa e acentos gerada do UnicodeData`

---

### Task 3: Segmentação de frases

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/sentences.dart`
- Test: `test/features/reading/domain/sentences_test.dart`

**Interfaces:**
- **`const int kMaxSentenceChars = 300;`**
- **`const Map<String, Set<String>> kSentenceAbbreviations`**, pela subtag primária. Listas **(decisão do plano, §11)**; comparação exata, sem o ponto:
  - `pt`: `Sr Sra Srta Dr Dra Prof Profa Exmo Exma pág págs cap fig vol núm art obs aprox tel`
  - `en`: `Mr Mrs Ms Dr Prof St Jr Sr vs e.g i.e cf Fig No Vol pp`
  - `es`: `Sr Sra Srta Dr Dra Ud Uds pág núm`
  - `fr`: `M Mme Mlle Dr Pr p`
  - `de`: `Hr Fr Dr Prof Nr z.B bzw ca S vgl`

  Idioma ausente ou fora da lista usa a **união das listas (decisão do plano):** juntar duas frases é melhor que partir num `Sr.`.
- **`({int start, int end})? nextSentence(String text, int from, {String? language, int maxChars = kMaxSentenceChars, bool Function(int offset)? isCloser})`**:
  - pula brancos (inclusive `\n`) a partir de `from`; `null` no fim;
  - `end` exclusivo, sem brancos finais.
  - **`isCloser`:** unidades que contam como fechamento depois de um terminador (a chamada de nota lida, Task 8, I4).
  - **Quebra:**
    - em `\n` (sempre);
    - depois de um terminador (`.` `!` `?` `…` `...` `。` `！` `？` `؟` `۔`) seguido dos fechamentos `"` `”` `’` `»` `)` `]` `」` `』` `）` (e dos `isCloser`) e de branco ou fim;
    - em CJK (`。` `！` `？`), também sem branco depois.
  - **Não quebra:**
    - `.` depois de uma abreviação da lista;
    - `.` depois de uma maiúscula isolada (inicial);
    - `.` entre dígitos ou seguido de `º`/`ª`;
    - `…`/`...` seguidos de branco e minúscula.
  - **Partição (M9):** acima de `maxChars`, corta no último `;`, depois `:`, depois `,`, depois branco, procurando só em `[maxChars ~/ 2, maxChars)`. Sem nenhum, corta em `maxChars`, recuando uma unidade se cortaria um par substituto.

- [ ] **Step 1: Testes que falham** (`segment(s, lang)` = laço de `nextSentence` devolvendo as substrings)
  - **`pt`:**
    - `O Sr. Silva chegou. Ela saiu.` → `['O Sr. Silva chegou.', 'Ela saiu.']`;
    - `Pi vale 3.14 e pronto. O 1.º lugar ficou. Fim.` → 3 frases, a primeira `Pi vale 3.14 e pronto.`;
    - `Ele hesitou… e foi. Depois… Nada.` → `['Ele hesitou… e foi.', 'Depois…', 'Nada.']`.
  - **Iniciais:** `J. R. R. Tolkien escreveu. Fim.` → 2.
  - **Por idioma:**
    - `en`: `I like fruit, e.g. apples. Next one.` → 2;
    - `de`: `Nr. 5 ist da. Gut.` → 2;
    - `fr`: `M. Dupont est là. Oui.` → 2;
    - `es`: `La Dra. Ruiz llegó. Bien.` → 2.
  - **Fechamentos:**
    - `“Vem!” Ela veio.` → `['“Vem!”', 'Ela veio.']`;
    - `(Assim foi.) Depois.` → `['(Assim foi.)', 'Depois.']`;
    - `secou.1 Fim.` com `isCloser` verdadeiro no `1` → `['secou.1', 'Fim.']`; sem `isCloser` → 1 frase.
  - **CJK:** `今日は晴れ。明日は雨！本当？` → 3.
  - **Árabe:** `هل أنت هنا؟ نعم۔ حسنا.` → 3.
  - **Hebraico:** `שלום. מה נשמע?` → 2.
  - **Quebras:** `Linha um\nLinha dois` → 2.
  - **Partição:**
    - `('palavra, ' * 40)` (360 caracteres) → primeira frase com `150 ≤ length ≤ 300` terminando em `,`;
    - `'a; ' + 'b' * 400` → o primeiro corte não é no `;` da posição 1 (fora da janela);
    - `'漢' * 400` → `[0, 300)` e `[300, 400)`;
    - U+20000 nas unidades 299–300 → o primeiro corte em 299.
  - **Sem idioma:** `O Sr. Silva chegou.` com `language: null` → 1 frase.
  - FAIL esperado: `nextSentence` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar uma varredura linear a partir de `start`, sem regex por caractere.
- [ ] **Step 4:** PASS (`flutter test test/features/reading`).
- [ ] **Step 5: Commit** `feat(reading): segmentação de frases por regras, sem dependência`

---

### Task 4: Normalização com mapa e busca num capítulo

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/text_search.dart`
- Test: `test/features/reading/domain/text_search_test.dart`

**Interfaces:**
- Consumes: `FoldTable` e `kFoldTable` nos testes (Task 2); `isBlockBreak` e `endPositionAt` (Task 1).
- Produces:
  - **`NormalizedText`:** `final class NormalizedText { final String text; final Int32List toOriginal; int originalStart(int i); int originalEnd(int i); int get retainedBytes; }`.
    - `toOriginal.length == text.length + 1`, e o último vale o tamanho do original.
    - `originalStart(a) = toOriginal[a]`.
    - `originalEnd(b)` = o primeiro `toOriginal[j]`, com `j ≥ b`, maior que `toOriginal[b − 1]`. Um fim dentro de uma expansão cobre o caractere original inteiro, e as marcas removidas logo depois entram.
  - **`NormalizedText normalizeForSearch(String text, FoldTable table, {required bool foldCase, required bool foldDiacritics, bool Function(int offset)? isBlockBreak})`:**
    - uma sequência de brancos Unicode (`\n` que não é bloco, U+00A0, tab) → um `' '`;
    - **uma sequência que contém um `\n` de bloco → só U+0000**, que nenhuma consulta contém;
    - U+FFFC fica como está; pares substitutos passam inteiros.
  - **`String normalizeQuery(String query, FoldTable table, {required bool foldCase, required bool foldDiacritics})`:** a mesma dobra, os brancos colapsados, as pontas aparadas e os controles removidos.
  - **`ChapterMatch`:** `final class ChapterMatch { final DocumentPosition start; final DocumentPosition end; final String excerpt; final int matchStart; final int matchEnd; }`, com igualdade por valor.
  - **`ChapterSearchResult`:** `final class ChapterSearchResult { final int spine; final int token; final List<ChapterMatch> matches; final bool more; }`.
  - **`ChapterSearchResult searchChapter(ReadingText text, NormalizedText normalized, String query, {required int limit, int token = 0})`:**
    - `indexOf` em laço, sem sobreposição;
    - casamento cujo `originalStart` é menor que o `originalEnd` do anterior é descartado (duas metades de `ß`);
    - `start = text.positionAt(originalStart)`, `end = text.endPositionAt(originalEnd)`;
    - para em `limit`, com `more` = há outro;
    - consulta vazia → nenhum casamento.
  - **`({String excerpt, int matchStart, int matchEnd}) buildExcerpt(String text, int start, int end, {int before = 40, int after = 80})`:**
    - janela `[start − before, end + after)`;
    - cada ponta cortada encolhe até o branco mais próximo para dentro, **se houver branco a até 10 unidades**. Sem branco (CJK, I11), corta na própria ponta, sem cortar par substituto e sem passar de um terminador CJK (`。！？`) para o lado de fora;
    - `…` em cada ponta cortada;
    - `\n` e U+FFFC viram `' '`.

- [ ] **Step 1: Testes que falham** (`rt(xhtml)` monta o `ReadingText` como em `reading_text_test.dart`; dobra padrão = caixa + acento)
  - **Mapa:**
    - `straße` → `text == 'strasse'`, `toOriginal == [0, 1, 2, 3, 4, 4, 5, 6]`;
    - `Ação  e` → `acao e`.
  - **Tamanho que muda:**
    - `s` em `straße` → 2 resultados, `[0, 1)` e `[4, 5)`;
    - `fi` em `ﬁm` → `[0, 1)`;
    - `acao` em NFD `ação` → `[0, 6)`;
    - `istanbul` em `İstanbul` → `[0, 8)`;
    - `ανθρωπος` em `ΆΝΘΡΩΠΟΣ` → 1;
    - `елка` em `ёлка` → 1; `иод` em `йод` → 0;
    - `كتاب` em `كِتَاب` → 1; `שלום` em `שָׁלוֹם` → 1.
  - **Opções:**
    - `matchCase` com `Casa casa` e consulta `casa` → só o segundo;
    - `matchDiacritics` com `ação acao` e consulta `acao` → só o segundo;
    - `matchDiacritics` com NFD `ação` e consulta NFC `ação` → 1.
  - **Através do invisível:**
    - `<p>O <i>rio</i> foi <b>des</b>viado</p>` com `rio foi desviado` → 1, `start == (0, nóDeRio, 0)`, `end == (0, nóDeViado, 5)`;
    - `<p>um<br/>dois</p>` com `um dois` → 1;
    - `<p>um</p><p>dois</p>` com `um dois` → 0; `<p>um<br/></p><p>dois</p>` com `um dois` → 0;
    - `<p>extra­ordinário</p>` com `extraordinario` → `start (nó, 0)`, `end (nó, 15)`;
    - `<p>casa\n   azul</p>` com `casa azul` → 1; `<pre>casa\nazul</pre>` com `casa azul` → 1.
  - **CJK:** `<p>今日は晴れ</p>` com `晴れ` → texto `[3, 5)`.
  - **Teto:** `a a a a a` com `limit: 3` → 3 e `more == true`; com `limit: 5` → `more == false`.
  - **Trecho:**
    - texto latino de 300 caracteres com o termo em 150 → começa e termina com `…`; `excerpt.substring(matchStart, matchEnd) == 'Ação'`; `excerpt.length ≤ 40 + 4 + 80 + 2`; nenhuma palavra cortada;
    - termo no meio de 300 caracteres CJK sem branco → `excerpt.length ≥ 100`.
  - **Consulta:** `normalizeQuery('  Ação\t ')` → `acao`; `normalizeQuery('́')` → `''`; `searchChapter(…, '', limit: 10).matches` vazio.
  - FAIL esperado: `normalizeForSearch` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reading`).
- [ ] **Step 5: Commit** `feat(reading): normalização com mapa e busca exata num capítulo`

---

### Task 5: Tipos públicos de busca e fala, e cores de destaque no `ReaderTheme`

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `lib/src/features/reading/domain/search_options.dart`, `lib/src/features/reading/domain/highlight_colors.dart`, `lib/src/features/reader/domain/search_hit.dart`
- Modify: `lib/src/features/style/domain/reader_preferences.dart` (`ReaderTheme`), `lib/src/features/reader/domain/reader_state.dart` (`PageChangeOrigin.speech`), `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/domain/search_types_test.dart`, `test/features/reading/domain/highlight_colors_test.dart`, `test/features/style/domain/reader_preferences_test.dart`

**Decisão do plano:** `SearchHit` carrega `ReaderChapter` (`reader/domain`). A regra `reading ↛ reader` o põe em `reader/domain/search_hit.dart`; os outros valores, puros, ficam em `reading/domain`.

**Interfaces** (igualdade por valor e `toString` em todos):
- `SearchOptions({bool matchCase = false, bool matchDiacritics = false, int maxResults = 1000, bool highlightAll = false})`, com `assert(maxResults >= 1)`.
- `SearchProgress({required int chaptersDone, required int chaptersTotal, required int found, required bool truncated})`.
- `SearchSummary({required int total, required bool truncated, required bool cancelled})`.
- `SpeechOptions({bool skipNotes = true, bool skipRubyAnnotations = true, bool readImageAlt = false})`. Nomes **(decisão do plano)**; o spec dá `skipNotes` e `readImageAlt`, e "ruby por padrão". Os links de volta nunca são lidos e não têm opção (decisão do coordenador).
- `SearchHit({required DocumentPosition start, required DocumentPosition end, required int spineIndex, required ReaderChapter chapter, required String excerpt, required int matchStart, required int matchEnd})`.
- `enum PageChangeOrigin { gesture, program, accessibility, restore, speech }`, com dartdoc "acompanhamento da fala (`showSpoken`)".
- **[U 12-03] `ReaderTheme`:**
  - `const ReaderTheme({required int background, required int text, required int link, int? searchHighlight, int? speechHighlight})`, compatível com as chamadas atuais;
  - os dois campos entram em `==`/`hashCode`;
  - dartdoc: "cor ARGB do resultado de busca escolhido / da frase falada; `null` = derivada".
- **Regra de derivação [U 12-03]:** `({int searchHit, int searchOther, int spoken}) highlightColorsFor(ReaderTheme? theme)` em `highlight_colors.dart`.
  - `L` = `theme?.link ?? 0xFF1E66D0` e `T` = `theme?.text ?? 0xFF1A1A1A` (sem tema, o claro padrão).
  - `searchHit` = `theme?.searchHighlight` ou o RGB de `L` com alfa `0x66` (40%).
  - `searchOther` = o RGB de `searchHit` com alfa `round(alfa(searchHit) × 0,4)`.
  - `spoken` = `theme?.speechHighlight` ou o RGB de `T` com alfa `0x24` (14%).

  A cor de link a 40% e a do texto a 14% ficam legíveis no claro e no escuro, porque saem das cores que o próprio tema já usa para contrastar com o fundo.
- `galley.dart` exporta `SearchOptions`, `SearchProgress`, `SearchSummary`, `SpeechOptions` e `SearchHit`. `ReaderTheme` já é exportado.

- [ ] **Step 1: Testes que falham**
  - Igualdade e `hashCode` de cada tipo, mudando cada campo; `const SearchOptions().maxResults == 1000`.
  - `switch` exaustivo sobre `PageChangeOrigin` com os 5 casos.
  - **`ReaderTheme`:**
    - `ReaderTheme(background: …, text: …, link: …)` continua compilando;
    - mudar só `searchHighlight` → `!=` e `hashCode` diferente.
  - **`highlight_colors_test`:**
    - **claro** (`0xFFFFFFFF`, `0xFF1A1A1A`, `0xFF1E66D0`) → `(0x661E66D0, 0x291E66D0, 0x241A1A1A)`;
    - **escuro** (`0xFF121212`, `0xFFE0E0E0`, `0xFF8AB4F8`) → `(0x668AB4F8, 0x298AB4F8, 0x24E0E0E0)`;
    - nos dois, o contraste WCAG do texto sobre `fundo ⊕ searchHit` e sobre `fundo ⊕ spoken` é ≥ 4,5:1;
    - `searchHighlight: 0x80FF0000` → `searchHit == 0x80FF0000` e `searchOther == 0x33FF0000`;
    - `theme == null` → os valores do claro.
  - **Superfície:** os 5 nomes novos em `_required`; teste de membros: `ReaderTheme.searchHighlight`/`speechHighlight` são `int?`.
  - **`public_usage_test`** constrói um de cada e um `ReaderTheme` com as duas cores.
  - FAIL esperado: os nomes não existem.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar; conferir com `grep -rn "PageChangeOrigin\|ReaderTheme(" lib example benchmark` que nada quebra.
- [ ] **Step 4:** PASS (`flutter test test/api test/features/reader test/features/reading test/features/style test/architecture`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(api): tipos de busca e fala, PageChangeOrigin.speech e cores de destaque no ReaderTheme`

---

### Task 6: Papéis de nota completos no texto de leitura (decisão do coordenador)

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reading/domain/notes.dart` (`NoteSignals`, `noteSignals`, `classifyNote`), `lib/src/features/reading/domain/reading_text.dart` (`TextRole`, `_roles`, `buildReadingText`)
- Test: `test/features/reading/domain/notes_test.dart`, `test/features/reading/domain/reading_text_test.dart`

**Interfaces:**
- Consumes: `linkPass`, `extractNote`, `isBacklinkText`, `callIsSuperscript`, `hasNoteMark` (7a).
- Produces:
  - **Sinais separados por lado** (para classificar a chamada de outro arquivo sem o documento dela):
    - `final class NoteCallSignals { final String path; final List<String> callIds; final bool semanticRef; final bool shortText; final bool superscript; }`;
    - `NoteCallSignals callSignals(DocumentTree callTree, int callElement, {required String path, required bool superscript})`;
    - `NoteSignals targetSignals(NoteCallSignals call, DocumentTree targetTree, int targetElement, {required bool targetIsNavTarget, required bool sameDocument})`;
    - `NoteDetection? NoteSignals.detection`, a regra da 7a sem mudança.
  - **`classifyNote` e `noteSignals`:** mesma assinatura, passam a usar as três funções. O popup classifica igual (os testes da 7a não mudam).
  - **`TextRole.backlink`** (novo). Um link é de volta se:
    - tem `epub:type="backlink"`/`role="doc-backlink"`;
    - ou tem `isBacklinkText`;
    - ou aponta para uma chamada: no mesmo documento, um `id` de `callIdsOf` de um link de nota; de outro arquivo, `(targetPath, targetId)` de uma chamada recebida.
  - **`noteBody` completo:** além do `hasNoteMark` da 7a, marca os blocos de `extractNote(…).blocks` (a faixa `[primeiro bloco, subtreeEnd(último))`) dos alvos que `detection` reconhece (semântica ou heurística):
    - para os links internos do **mesmo** documento, com `callSignals` desta árvore;
    - para as chamadas de **outros** arquivos recebidas em `incoming`.
  - **`noteRef`:** sem mudança (semântica, ou texto curto em sobrescrito). Uma chamada só heurística sem sobrescrito continua lida (PENDENCIAS, Task 13).
  - **Assinatura:** `buildReadingText(int spine, DocumentTree tree, StyledDocument styled, ChapterLinks links, {NoteContext? notes})`, com:

    ```dart
    final class NoteContext {
      const NoteContext({required this.path, this.incoming = const {},
          this.isNavTarget});
      final String path;
      final Map<String, List<NoteCallSignals>> incoming; // id → chamadas de outros arquivos
      final bool Function(String path, String id)? isNavTarget;
    }
    ```

    Sem `notes`, os papéis são os da 7a mais os links de volta por marca e por texto, para os chamadores atuais não mudarem de comportamento.
  - **Custo:** um `targetSignals` por link interno do mesmo documento (varredura do bloco do alvo, com teto de `kNoteMaxTargetChars`) e um `extractNote` por nota reconhecida.

- [ ] **Step 1: Testes que falham**
  - **Regressão:** `classifyNote` dá o mesmo resultado de antes em todas as chamadas das 5 fixtures (tabela fixa no teste).
  - **`notesEpub2SameFile()`** com `NoteContext(path: …)`:
    - o corpo `Texto.` tem `noteBody`;
    - o `↩` tem `backlink`;
    - a chamada `1` tem `noteRef`.
  - **`notesEpub2SeparateFile()`:**
    - `notas.xhtml` com `incoming = {'n1': [callSignals(cap1, chamada, superscript: true)]}` → o corpo com `noteBody` e o `↩` com `backlink`;
    - sem `incoming` → `noteBody` ausente e `↩` ainda `backlink` (pelo texto).
  - **Falsos positivos** (`notesFalsePositives()`): nenhum `noteBody` novo; o sumário interno continua `link`.
  - **Link de volta por texto `Voltar`** com `href` para a chamada → `backlink`.
  - FAIL esperado: `TextRole.backlink` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Custo.** `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/text-build-large --bench reading/notes-detect --bench reading/worker-open-hm`. Acima de +10% no `reading/worker-open-hm`, parar e levar ao coordenador antes da Task 7.
- [ ] **Step 5:** PASS (`flutter test test/features/reading`).
- [ ] **Step 6: Commit** `feat(reading): papéis de nota pela classificação do popup e links de volta no texto de leitura`

---

### Task 7: Worker — cache de texto do livro, chamadas entre arquivos e pedido `search`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/reader/data/chapter_pipeline.dart` (`stats`, `restyle`, `_readingOf`, `_match`; cache e índice de chamadas novos)
  - `lib/src/features/reader/data/chapter_worker_protocol.dart` (`SearchRequest`, `_run`)
  - `lib/src/features/reader/data/chapter_supervisor.dart` (`search`, `_submit`, `_deliver`; `ChapterTiming`)
  - `lib/src/features/reader/data/isolate_chapter_source.dart`, `in_process_chapter_source.dart`
  - `lib/src/features/reader/domain/chapter_source.dart` (`search`, `ChapterTiming.queueMicros`/`priority`)
  - `lib/src/features/style/domain/matched_document.dart` (`MediaValidity`)
  - `lib/src/core/diagnostics/diagnostic_codes.dart`
  - `test/support/reader_fixture.dart` (`ProbeChapterSource.search`)
- Test: `test/features/reader/data/chapter_source_contract.dart`, `test/features/reader/data/chapter_pipeline_test.dart`

**Interfaces:**
- Consumes: `normalizeForSearch`, `normalizeQuery`, `searchChapter`, `ChapterSearchResult` (Task 4); `kFoldTable` (Task 2); `SearchOptions` (Task 5); `isBlockBreak` (Task 1); `NoteContext`, `callSignals` (Task 6); `sameReadingStyle` (7a).
- Produces:
  - **Protocolo:**
    - `final class SearchRequest extends WorkerRequest { const SearchRequest(this.spine, this.query, this.options, this.token, this.limit); }`;
    - a resposta é um `ChapterSearchResult` com o `token` ecoado;
    - só acrescenta ao `sealed` e ao `_run`.
  - **Cache de texto** `_texts`, com teto `const int kSearchTextCacheBytes = 32 << 20` (construtor com `textCacheBytes` `@visibleForTesting`):
    - entrada `{ChapterReading reading; NormalizedText? normalized; (bool, bool)? foldKey; MediaValidity validity; int incomingVersion; bool unchecked}`.
    - **Política (I1):**
      1. Os bytes são os do `ReadingText` mais os do `NormalizedText`.
      2. Ao passar do teto, saem primeiro os `NormalizedText`, do mais antigo ao mais novo: refazem-se barato.
      3. Se ainda passa, o `ReadingText` novo **não entra**: é usado e descartado. Num percurso em ordem do spine, um prefixo fixo do livro fica quente, sem a inundação do LRU.
      4. `reading.textCacheLimited` (`info`, uma vez por livro, `location` = `nodeLocation` da raiz do capítulo que não coube).
  - **`MediaValidity`:** em `matched_document.dart`, `final class MediaValidity { bool isValidFor(StyleEnvironment env); }`, com o que o `isValidFor` de hoje já usa: consultas de mídia, resultados e `viewportFontSize`. Exposta como `MatchedDocument.validity`, e o `isValidFor` atual delega a ela.
  - **`restyle` (I2):** as preferências não mexem em `display`/`visibility`/`white-space`/`vertical-align`; só a mídia mexe. Por isso:
    - uma entrada cuja `validity.isValidFor(novoAmbiente)` continua válida fica como está;
    - as outras viram `unchecked`;
    - o `stats()` refeito (o `EstimateJob` já o roda depois de um `restyle` de métricas) monta o estilo e chama `sameReadingStyle(styledDoTexto, novo)`: igual → reaproveita e tira o `unchecked`; diferente → remonta;
    - uma busca sobre entrada `unchecked` faz a mesma conferência antes de usá-la.
  - **`stats(spine)`:**
    - põe o texto no cache, reaproveitando uma entrada válida (inclusive a que uma busca pôs) ou o `ChapterReading` do `_Chapter` retido;
    - recolhe as chamadas para outros arquivos do capítulo: `callSignals` de cada `LinkEntry` interna com `targetPath` diferente, com `superscript` de `callIsSuperscript`, em `_incoming[targetPath][targetId]`.
  - **Chamadas entre arquivos (decisão do coordenador):**
    - `_readingOf` passa `NoteContext(path, incoming: _incoming[path], isNavTarget: _isNavTarget)`;
    - cada `path` tem um `incomingVersion`, que sobe quando chega chamada nova para ele;
    - o texto guardado (no `_Chapter` e no cache) só é reaproveitado com o mesmo `incomingVersion`, senão é refeito com versão nova;
    - antes de o `stats()` passar pelo capítulo das chamadas, o arquivo de notas tem só os papéis do mesmo arquivo e os links de volta pelo texto, e o raiz recebe a versão nova no próximo `reading`.
  - **`search(spine, query, options, limit, token)`:**
    - texto do cache, ou montado sob demanda (`_load(retain: false)` + `_readingOf`), que tenta entrar no cache pela política acima;
    - normaliza com `foldKey = (!matchCase, !matchDiacritics)` e guarda só a última chave por capítulo **(decisão do plano)**;
    - roda `normalizeQuery` e `searchChapter`.
  - **`ChapterSource.search`:** `Stream<ChapterSearchResult> search(String query, SearchOptions options)`.
    - Um `SearchRequest` por spine em `background`, com `limit = options.maxResults + 1` e um `token` crescente por chamada.
    - Emite **em ordem de spine**, guardando o que chegar fora de ordem.
    - Spine ilegível, ou pedido perdido numa queda não fatal do worker → resultado vazio. Falha fatal → `addError` e fecha.
    - Cancelar a assinatura tira da fila os pedidos daquele `token`, como `stats()` faz. A supervisão descarta resposta de `token` cancelado.
  - **`token` (decisão do plano; desvio de texto do spec, registrado no PR):** o worker atende um pedido por vez, e cada pedido é um capítulo; por isso a conferência "entre capítulos" é da supervisão, antes de mandar cada pedido. O worker ecoa o `token`.
  - **Fila (decisão do plano):**
    - um `SearchRequest` entra no `background` **à frente** dos `StatsRequest` ainda na fila (`_submit(…, aheadOf: (job) => job.request is StatsRequest)`);
    - os `ChapterRequest` em `background` (layout ocioso) continuam à frente da busca, de propósito: são páginas;
    - o `target` fica à frente de tudo.
  - **`ChapterTiming`** ganha `queueMicros` (do `_submit` ao envio) e `ChapterPriority priority`, gravada no envio, depois de qualquer `focus` (I10).
  - **Diagnóstico:** `DiagnosticCodes.readingTextCacheLimited = 'reading.textCacheLimited'`.
  - **Testes:** `@visibleForTesting void Function(WorkerRequest request)? onSendForTest` na supervisão; `@visibleForTesting int get debugTextBuilds` no pipeline.

- [ ] **Step 1: Testes que falham** (o contrato roda nas duas fontes; livro de 3 capítulos com `ação` nos capítulos 0 e 2)
  - **Cache:** depois de drenar `stats()`, `search('acao', SearchOptions())` emite spines `[0, 1, 2]` com `[1, 0, 1]` casamentos, e `debugTextBuilds` não muda durante a busca.
  - **Teto sem inundação (I1):** 5 capítulos, `textCacheBytes` ≈ texto de 2 capítulos, `stats()` drenado e duas buscas seguidas → na segunda, `debugTextBuilds` cresce no máximo 3. Exatamente 1 `reading.textCacheLimited` (info, com `location`). Os casamentos são os mesmos de sem teto.
  - **`restyle` de fonte (I2):** `restyle` de `fontSize` e `stats()` drenado de novo → `debugTextBuilds` não muda, e a busca seguinte não faz `_load` (`debugMatchCount` igual).
  - **`restyle` com mídia que muda:** folha com `@media (max-width: 300px) { p.x { display: none } }` e um ambiente que cruza o limite → a entrada vira `unchecked`; depois do `stats()`, o texto de `p.x` sai, e a busca deixa de achá-lo.
  - **Ordem e queda:** `crashForTest(duringRequest: true)` durante o `SearchRequest` do spine 1 → o spine 1 sai vazio, e a emissão continua `[0, 1, 2]`.
  - **Cancelamento:** 30 capítulos; cancelar depois do primeiro resultado → `queuedRequests == 0`, nenhum evento depois, a resposta em voo descartada pelo `token`.
  - **`target` durante a busca:** com 30 `SearchRequest` na fila, `chapter(5)` → no `onSendForTest`, no máximo 1 `SearchRequest` entre o `_submit` e o envio do `chapter(5)`; o `ChapterTiming` dele tem `priority == target`.
  - **À frente das estatísticas:** `stats()` e logo depois `search(...)` → o primeiro `SearchRequest` sai antes do segundo `StatsRequest` na fila.
  - **`restyle` de métricas no meio da busca:** os mesmos casamentos, sem repetidos.
  - **Notas:**
    - `notesSemanticAside()` com `desviado` só no `aside` oculto → 0;
    - `notesEndnotesFile()` com uma palavra da nota de fim → 1: a busca acha nota no fluxo.
  - **Entre arquivos:** `notesEpub2SeparateFile()`:
    - antes do `stats()`, `reading(spineDeNotas)` sem `noteBody`;
    - depois, uma versão nova com `noteBody` no corpo e `backlink` no `↩`.
  - FAIL esperado: `search` não é membro de `ChapterSource`.
- [ ] **Step 2:** FAIL (`flutter test test/features/reader/data`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Custo da abertura.** O `stats()` agora monta texto e recolhe chamadas. Em `benchmark/`:
  - `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`, anotando `render/first-page`, `render/open-jank`, `render/chapter-receive` e `render/rss`;
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/worker-open-hm`.

  No relatório; regressão sem `perf-regression-accepted`.
- [ ] **Step 5:** PASS (`flutter test test/features/reader/data test/features/style`).
- [ ] **Step 6: Commit** `feat(reader): cache de texto do livro no worker, notas entre arquivos e busca por capítulo`

---

### Task 8: Frases do livro — `Sentence`, `SentenceReader` e `sentencesFrom`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/sentence.dart`, `lib/src/features/reader/presentation/speech/sentence_reader.dart`
- Modify: `lib/src/features/reader/presentation/galley_controller.dart`, `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reading/domain/sentence_test.dart`, `test/features/reader/presentation/sentence_reader_test.dart`

**Interfaces:**
- Consumes: `nextSentence` com `isCloser` (Task 3); `languageAt`, `endPositionAt`, `isBlockBreak` (Task 1); `SpeechOptions` (Task 5); `TextRole.backlink` e `noteBody` completo (Task 6); `ReadingCache.get`/`peek`, `imageAlts` (7a).
- Produces:
  - **`SpeechView`** (`@internal`, em `sentence.dart`): a vista filtrada de **um bloco** (de `blockStart` até o próximo `\n`), com `String text` e `Int32List toOriginal`.
    - `SpeechView.of(ReadingText text, int blockStart, SpeechOptions options)`.
    - Saltam inteiras, por busca binária nos `roles` (nunca caractere a caractere):
      - as faixas `backlink`, sempre;
      - `noteRef` e `noteBody`, com `skipNotes`;
      - `rubyAnnotation`, com `skipRubyAnnotations`.
    - Um `noteBody` que cobre o bloco inteiro salta para o fim dele.
    - U+FFFC vira `' alt '` (com `readImageAlt` e `imageAlts`), senão some.
    - Brancos colapsados.
    - **Segmentação sobre a vista (I4):** `nextSentence(view.text, …, isCloser: …)`. Com `skipNotes: false`, as unidades `noteRef` da vista contam como fechamento.
  - **`final class Sentence`** (pública, sem construtor público):
    - `String get text`, `DocumentPosition get start`, `DocumentPosition get end`, `String? get language`;
    - `DocumentPosition positionAt(int textOffset)` (`RangeError` fora de `[0, text.length]`; `text.length` → `end`).
    - Por dentro: o `ReadingText` e os índices da vista.
  - **`@internal ({Sentence sentence, int next})? sentenceFrom(ReadingText text, int from, SpeechOptions options, {String? bookLanguage, int budget = kSpeechScanBudget})`:**
    - idioma = `text.languageAt(início)`; `null` ou `''` → `bookLanguage`. O `lang=""` do HTML quer dizer "desconhecido", e o plano usa o idioma do livro (decisão do plano);
    - frase vazia → segue para o bloco seguinte, até `const int kSpeechScanBudget = 64 * 1024` unidades varridas (I6);
    - estourado o orçamento, devolve `(sentence: null, next: onde parou)`, e quem chama cede;
    - `null` no fim do capítulo.
  - **`@internal int speechStartOffset(String text, int offset)` ([U 12-03] e I5):** recua de `offset` até o início da palavra.
    - Só recua sobre letras e dígitos de escritas com espaço (latino, grego, cirílico, árabe, hebraico).
    - Para em branco, terminador ou `\n`, com teto de 32 unidades.
    - Em Han, Kana, Hangul e tailandês (sem espaço entre palavras), começa no próprio caractere. Não depende da geometria: a posição pode estar fora da tela.
  - **`final class SentenceReader`** (pública, construtor privado): `Future<Sentence?> next()` e `Future<void> dispose()`.
    - Percorre os capítulos pelo `ReadingCache`:
      - o capítulo de que precisa agora → `get(spine, priority: ChapterPriority.target)`;
      - ao dar a **primeira** frase de um capítulo → `get(spine + 1, priority: ChapterPriority.prefetch)` (I7).
    - Capítulo sem frase é pulado.
    - Com o orçamento estourado, cede (`await Future<void>(() {})`) e continua.
    - `null` no fim do livro; `next()` depois de `dispose()` → `null`.
    - Livro fechado ou controller descartado → `BookClosedException`, inclusive para o `next()` pendente.
    - `bookLanguage` = `book.metadata.languages.firstOrNull`.
    - `@visibleForTesting int debugScannedUnits` por chamada.
  - **`GalleyController.sentencesFrom(DocumentPosition position, {SpeechOptions options = const SpeechOptions()}) → Future<SentenceReader>`:**
    - posição fora do spine → `InvalidPositionException`; sem livro → `BookClosedException`;
    - a primeira frase começa em `speechStartOffset(text, offsetOf(position))`.
  - `galley.dart` exporta `Sentence` e `SentenceReader`.

- [ ] **Step 1: Testes que falham**
  - **`sentence_test`**, com `<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> secou. Fim.</p>`:
    - `text == 'O rio secou.'`;
    - `positionAt(6) == (0, nóDe' secou. Fim.', 1)`;
    - `end == (0, nóDe' secou. Fim.', 7)`;
    - com `skipNotes: false` → `'O rio1 secou.'`.
  - **Chamada depois do ponto (I4):** `<p>Ele secou.<sup><a epub:type="noteref" href="#n1">1</a></sup> Fim.</p>`:
    - com `skipNotes` → `['Ele secou.', 'Fim.']`;
    - sem → `['Ele secou.1', 'Fim.']`.
  - **Links de volta (decisão do coordenador):**
    - `notesEpub2SameFile()` com `skipNotes` → nenhuma frase contém `↩` nem `Texto.`;
    - com `skipNotes: false` → o corpo é lido, o `↩` não.
  - **Ruby:** `<p><ruby>漢<rt>かん</rt></ruby>字です。</p>` → `漢字です。`; com `skipRubyAnnotations: false` → `漢かん字です。`.
  - **Imagem:** `<p>Veja<img alt="o mapa"/> aqui.</p>` com `readImageAlt` → `Veja o mapa aqui.`; sem → `Veja aqui.`.
  - **Idioma:** livro `pt` com `<p>Bom dia. <span xml:lang="en">Good morning.</span></p>` → `language` `['pt', 'en']`.
  - **Partida (I5):**
    - `speechStartOffset('O rio secou.', 8)` → 6;
    - em `今日は晴れ。明日は雨`, no `明` → o `明`, e no `日` de `明日` → o próprio `日`;
    - 40 letras latinas sem espaço → recua no máximo 32.
  - **Orçamento (I6):** capítulo com 2.000 `<li epub:type="endnote">` e uma frase no fim → `next()` devolve a frase, `debugScannedUnits ≤ 64 * 1024` em cada volta, e o conteúdo das notas não é varrido caractere a caractere (salto por papel).
  - **`sentence_reader_test`** (`ControllerHarness` + `ProbeChapterSource`):
    - livro de 3 capítulos, o do meio só com `<img/>` → frases do 0, depois do 2, depois `null`;
    - `readingCalls` tem `(spine: 1, priority: prefetch)` antes do último `next()` do capítulo 0, mesmo com `holdStats` segurando as estatísticas;
    - nota oculta: `notesSemanticAside()` → nenhuma frase contém o texto do `aside`;
    - `sentencesFrom((0, nóDe' secou. Fim.', 3))` → primeira frase `secou.`;
    - `controller.dispose()` com `next()` pendente → `throwsA(isA<BookClosedException>())`;
    - `sentencesFrom((99, 0, 0))` → `InvalidPositionException`.
  - **API:** `_required` com `Sentence` e `SentenceReader`; `public_usage_test` com `sentencesFrom`, `next` e `dispose`.
  - FAIL esperado: `sentencesFrom` não é membro de `GalleyController`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar. A vista do bloco corrente fica no `SentenceReader` e é reaproveitada até o bloco acabar: o custo é O(bloco) por bloco, não por frase.
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/features/reader test/api`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(reader): frases em ordem de leitura para TTS atravessando capítulos`

---

### Task 9: Busca no controller — `GalleySearch`, destaque e cores

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/search/galley_search.dart`
- Modify:
  - `lib/src/features/reading/presentation/marks_painter.dart`
  - `lib/src/features/reader/presentation/galley_controller.dart` (`search`, `showSearchHit`, `clearSearchHighlight`; `_applyChanges` para a troca só de cor de destaque)
  - `lib/src/features/reader/presentation/reader_session.dart` (só `ReaderChapter chapterOf(int spine)` e `bool isInView(DocumentPosition p)`)
  - `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/search_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `ChapterSource.search` (Task 7); `SearchOptions`, `SearchProgress`, `SearchSummary`, `SearchHit`, `highlightColorsFor` (Task 5); `normalizeQuery`, `kFoldTable` (Tasks 2 e 4); `visiblePages`, `rectsFor`, `request`, `marks` (7a).
- Produces:
  - **`final class GalleySearch`** (construtor privado): `Stream<SearchHit> get results`, `ValueListenable<SearchProgress> get progress`, `Future<SearchSummary> get done` e `void cancel()`.
    - **`results` (M11):** assinatura única, com buffer: o app pode assinar depois de criar a busca sem perder resultado.
    - **Consulta vazia** depois de `normalizeQuery` → `done` com `total: 0` sem ir ao worker.
    - **Teto:** emite até `maxResults`. Ao ver o resultado `maxResults + 1`, no mesmo capítulo ou num seguinte, para e cancela: `truncated: true`, `total == maxResults`.
    - **Progresso:** um `progress` por capítulo (`chaptersDone`, `chaptersTotal` = tamanho do spine, `found`, `truncated`).
    - **Cancelamento:** `cancel()` ou busca nova → `done` com `cancelled: true`, e `results` fecha sem erro.
    - **Livro fechado ou controller descartado (decisão do plano):** `done` falha com `BookClosedException`; falha fatal do worker → `done` falha com a `WorkerFailedException`. Nos dois casos, `results` fecha com o mesmo erro.
  - **`GalleyController.search(String query, {SearchOptions options = const SearchOptions()}) → GalleySearch`:** cancela a anterior e limpa o destaque dela. Sem livro → `GalleySearch` já terminada com `BookClosedException`.
  - **`ReaderSession.isInView(DocumentPosition p)` (I3):** `p` está na vista.
    - Na paginada, por `VisiblePage` (`vp.start <= p < vp.end`).
    - Na rolagem, a primeira caixa de `rectsFor(p, p + 1 unidade)` cruza o retângulo da viewport; sem caixa, não está.
  - **`Future<void> showSearchHit(SearchHit hit)`:** destaca `[hit.start, hit.end)`. Se `!isInView(hit.start)`, faz `session.request(hit.start, PageChangeOrigin.program)`. Completa quando a página está na tela.
  - **`void clearSearchHighlight()`:** apaga o escolhido e os demais.
  - **`MarksPainter`:**
    - `({DocumentPosition start, DocumentPosition end})? searchHit` e `List<({DocumentPosition start, DocumentPosition end})> searchHits`, ordenada, consultada por busca binária na página;
    - pintados **por baixo do texto**, nesta ordem: marcações → outros resultados → resultado escolhido;
    - cores `searchHitColor`/`searchOtherColor` vindas de `highlightColorsFor(preferences.theme?.value)`;
    - só repinta as camadas: o `Picture` não é regravado, e a rolagem usa o `_overlayEpoch`.
  - **Troca só das cores de destaque ([U 12-03]: só repintura):**
    - `_applyChanges` compara as preferências sem `searchHighlight`/`speechHighlight`;
    - se só esses mudaram, não chama `source.restyle`: atualiza as cores do `MarksPainter` e repinta;
    - é mais leve que a rota `colorsOnly`, que regravaria o `Picture` (anti-meta).
  - **`highlightAll`:** `searchHits` recebe os resultados à medida que chegam; a pintura só desenha os que cruzam a página.
  - `galley.dart` exporta `GalleySearch`.

- [ ] **Step 1: Testes que falham** (`ControllerHarness`)
  - **Aceitação:** livro com `ação` no capítulo 1 → `search('acao')` emite 1 `SearchHit` com:
    - `spineIndex == 1` e `chapter.spineIndex == 1`;
    - `excerpt` contendo `ação` e `excerpt.substring(matchStart, matchEnd) == 'ação'`.
  - **Assinatura tardia:** assinar `results` depois de `pump` → recebe o resultado.
  - **Ordem e progresso:** 3 capítulos → os resultados em ordem de `start`; `progress.value.chaptersDone == 3` no fim.
  - **Teto [U]:** `search('a', options: SearchOptions(maxResults: 5))` → exatamente 5, os 5 primeiros; `done` → `SearchSummary(total: 5, truncated: true, cancelled: false)`.
  - **Busca nova:** `s1 = search('casa')`, `s2 = search('rio')` → `s1.done.cancelled == true`; nenhum evento de `s1` depois de `s2`.
  - **Interrupções:**
    - `cancel()` no meio de 30 capítulos → `cancelled: true` e `queuedRequests == 0`;
    - virada durante a busca: `next()` completa em ≤ 3 quadros e emite `PageChanged(program)`;
    - `restyle` no meio (`fontSize`) → o mesmo `total`;
    - `dispose` no meio → `done` lança `BookClosedException`, e `tester.takeException()` é nulo.
  - **`showSearchHit`:**
    - resultado no capítulo 2 → `state.chapter.spineIndex == 2`, um `PageChanged(program)` e `marks.searchHit == (start: hit.start, end: hit.end)`;
    - resultado já visível → nenhum `PageChanged`;
    - **rolagem (I3):** resultado na metade de baixo de uma faixa da qual só os 20 px de cima aparecem → rola e emite `PageChanged`;
    - pixel com o medidor real: a cor derivada aparece dentro da caixa.
  - **Cores:**
    - `preferences = …theme: ReaderTheme(…, searchHighlight: 0x80FF0000)` → `marks.searchHitColor == 0x80FF0000`, `source.restyle` não chamado (sonda), `isRepaginating` sempre `false` e `recordCount` igual;
    - tema escuro sem campos → `0x668AB4F8`.
  - **`highlightAll: true`** → `marks.searchHits.length == total`. **`clearSearchHighlight()`** → `searchHit == null` e `searchHits` vazio.
  - **Sem regravar:** `showSearchHit` não muda `recordCount`.
  - **Semântica (`semantics_test.dart`):** rótulo da página igual antes e depois de `showSearchHit`.
  - **API:** `_required` com `GalleySearch`; `public_usage_test` com `search`, `results`, `progress`, `done`, `cancel`, `showSearchHit` e `clearSearchHighlight`.
  - FAIL esperado: `search` não é membro de `GalleyController`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader test/features/reading test/api`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(reader): busca no livro com progresso, teto, cancelamento e destaque`

---

### Task 10: Frase falada — `showSpoken`, acompanhamento e acessibilidade

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reading/presentation/marks_painter.dart`, `lib/src/features/reader/presentation/galley_controller.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/spoken_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `PageChangeOrigin.speech`, `highlightColorsFor` (Task 5); `SentenceReader` (Task 8); `isInView`, a rota de troca de cor e as camadas do `MarksPainter` (Task 9); `request` (7a).
- Produces:
  - **`Future<void> GalleyController.showSpoken(DocumentPosition start, DocumentPosition end, {bool follow = true})`:**
    - desenha `[start, end)`; o fim em outro capítulo é cortado como nas marcações (`(spine de start, 1 << 30, 0)`);
    - com `follow`, se `!session.isInView(start)`, chama `session.request(start, PageChangeOrigin.speech)`. Na rolagem, a regra por caixa da Task 9 vale para a linha, não para a faixa (I3);
    - completa quando a página está na tela; sem livro, completa sem efeito.
  - **`void GalleyController.clearSpoken()`.**
  - **`MarksPainter`:** `({DocumentPosition start, DocumentPosition end})? spoken`, por baixo do texto e acima do resultado de busca, com `spokenColor` de `highlightColorsFor` (`speechHighlight` ou derivada).
  - **Sem estado de "seguir":** o Galley só reage a `showSpoken`. Uma virada manual não é desfeita; a próxima `showSpoken` fora da vista volta.

- [ ] **Step 1: Testes que falham**
  - **Paginada:**
    - `showSpoken` numa faixa da página 1 → nenhum `PageChanged`; `marks.spoken` igual à faixa;
    - faixa que começa na página 2 → `state.page == 2` e um `PageChanged(origin: PageChangeOrigin.speech)`;
    - `follow: false` → `state.page == 1`.
  - **Lado a lado:** faixa na página direita do par → nenhum `PageChanged`.
  - **Rolagem:**
    - faixa abaixo da viewport → rola, a faixa aparece e sai `PageChanged(speech)`;
    - frase na metade de baixo de uma faixa da qual só os 20 px de cima aparecem → rola e emite `PageChanged(speech)` (I3).
  - **Virada manual:** depois de `showSpoken` na página 1, um `next()` → `state.page == 2`, e nada volta em 10 quadros; a próxima `showSpoken` na página 1 volta, com `PageChanged(speech)`.
  - **Entre capítulos, nas três vistas (M12):** faixa no capítulo 1 → `state.chapter.spineIndex == 1` na paginada, no lado a lado e na rolagem; e num livro RTL (`page-progression-direction="rtl"`) na paginada.
  - **`restyle`:** `preferences = fontSize 24` e depois `showSpoken` numa posição que passou para a página seguinte → a página nova é a mostrada.
  - **Aceitação (TTS do início ao fim):** `readerBook(chapters: 2)`, laço `s = await reader.next()` + `showSpoken(s.start, s.end)` + `pumpAndSettle` até `null` → `state.chapter.spineIndex == 1`, `state.isLastPage`, e o número de `PageChanged(speech)` = total de páginas − 1.
  - **Palavra:** `showSpoken(s.positionAt(0), s.positionAt(5))` desenha só a palavra (caixas de `rectsFor` iguais às da camada).
  - **Cor:** `speechHighlight: 0x5500FF00` → `marks.spokenColor == 0x5500FF00` sem `restyle`; sem o campo, no tema escuro → `0x24E0E0E0`.
  - **`clearSpoken()`** → `marks.spoken == null`. Sem regravar: `recordCount` igual.
  - **Semântica (`semantics_test.dart`):**
    - rótulo da página igual com a frase falada e com o resultado de busca;
    - `meetsGuideline(androidTapTargetGuideline)` e `labeledTapTargetGuideline` antes e depois de ligar busca (`highlightAll`) e fala.
  - **API:** `public_usage_test` com `showSpoken` e `clearSpoken`.
  - FAIL esperado: `showSpoken` não é membro.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader test/api`).
- [ ] **Step 5: Commit** `feat(reader): frase falada destacada e páginas que acompanham a fala`

---

### Task 11: App de exemplo — busca e ler em voz alta

**Modelo sugerido:** sonnet

**Files:**
- Create:
  - `example/lib/features/reader/domain/speech_engine.dart`
  - `example/lib/features/reader/data/flutter_tts_engine.dart`
  - `example/lib/features/reader/presentation/search_sheet.dart`
  - `example/lib/features/reader/presentation/read_aloud_controller.dart`
- Modify: `example/pubspec.yaml`, `example/android/app/src/main/AndroidManifest.xml`, `example/lib/features/reader/presentation/reader_page.dart`, `reader_bars.dart`, `reader_providers.dart`, `example/test/reader_page_test.dart`, `example/README.md`

**Interfaces:**
- Consumes: só `package:galley/galley.dart`.
- Produces:
  - **Dependência:** `flutter_tts` em `example/pubspec.yaml`, com a versão estável atual (`flutter pub add flutter_tts`). O `pubspec.yaml` da raiz **não muda** ([C], §3).
  - **Android 11+:** `<queries>` com `android.intent.action.TTS_SERVICE` no `AndroidManifest.xml` (M13).
  - **`abstract interface class SpeechEngine`:**
    - `Future<bool> get available`, `Future<void> speak(String text, {String? language})` e `Future<void> stop()`;
    - `Stream<({int start, int end})> get progress` e `Stream<void> get completed`.

    `FlutterTtsEngine` implementa com `setProgressHandler`/`setCompletionHandler`. Uma `MissingPluginException` (Linux, onde o `flutter_tts` não tem implementação) dá `available == false`, e o botão some (M13). `speechEngineProvider` pode ser sobrescrito nos testes.
  - **`ReadAloudController`** (`Notifier<ReadAloudState>`): ler, pausar e parar.
    - `sentencesFrom(seleção?.start ?? state.position)`;
    - a cada frase, `speak(s.text, language: s.language)` + `showSpoken(s.start, s.end)` (com `follow`);
    - em `progress`, `showSpoken(s.positionAt(start), s.positionAt(end), follow: false)`: o destaque por palavra não desfaz uma virada manual (M13);
    - em `completed`, a próxima frase; no fim, `clearSpoken`.
  - **`SearchSheet`:** campo de busca, lista de `SearchHit` (capítulo + `excerpt` com o trecho em negrito), progresso, aviso de `truncated`. Tocar num item → `showSearchHit`; fechar → `clearSearchHighlight`.
  - **Barra:** botões "Buscar" e "Ler em voz alta"/"Parar".
- [ ] **Step 1: Testes que falham** (`reader_page_test.dart`, com `FakeSpeechEngine`)
  - **Busca:** `pagina` no `sample.epub` → lista com ≥ 1 item contendo `página`. Tocar no primeiro → a folha fecha, e `controller.state.chapter` é o do resultado.
  - **Leitura:**
    - "Ler em voz alta" → `FakeSpeechEngine.spoken.first` começa com o texto da primeira frase visível;
    - `completed` → a segunda frase é falada;
    - "Parar" → `stop()` chamado.
  - **Livro de exemplo até o fim (M14):** com `completed` disparando logo depois de cada `speak`, o laço chega ao fim → o último capítulo do `sample.epub` está na tela, e `clearSpoken` foi chamado.
  - **Sem motor:** `available == false` → botão "Ler em voz alta" ausente.
  - FAIL esperado: botão "Buscar" não encontrado.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`; `grep -c flutter_tts pubspec.yaml` na raiz → 0).
- [ ] **Step 5: Commit** `feat(example): busca no livro e leitura em voz alta com flutter_tts`

---

### Task 12: Benchmarks da 7b, metas, maior livro do corpus e A/B

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Modify: `benchmark/lib/src/suites/reading_suites.dart`, `benchmark/lib/src/suites/document_suites.dart` (`_prose` → `kSyntheticProse`, público), `benchmark/flutter_layout/lib/render_benches.dart`, `benchmark/size/with_galley/lib/main.dart`
- Test: `benchmark/test/suites_reading_test.dart`, `benchmark/flutter_layout/test/render_benches_test.dart`

**Interfaces:**
- Consumes: `normalizeForSearch`, `searchChapter` (Task 4); `nextSentence` (Task 3); `kFoldTable` (Task 2); `largeStyledChapter` (7a); `GalleyController.search`, `ChapterTiming.queueMicros`/`priority` (Tasks 7 e 9).
- Produces (Dart puro, sob os gates `instructions` e `ab`):
  - **`reading/normalize-large`:** `normalizeForSearch` de 1 MiB misto (`kSyntheticProse` pt acentuada, um parágrafo grego e um cirílico fixos, intercalados). Checksum = soma de `text.length`.
  - **Livro de busca:** 4 capítulos `largeStyledChapter(kReadingLargeBytes)` (1 MiB cada). `ReadingText` e `NormalizedText` montados no preparo, como no cache do worker.
  - **`reading/search-common`:** `searchChapter` com `casa`, `limit: 1001`, em todos os capítulos até somar 1.001. Checksum 1.001.
  - **`reading/search-rare`:** `searchChapter` de `epico numero 57,` nos 4 capítulos. Checksum 4.
  - **`reading/sentences-large`:** `nextSentence` em laço sobre 1 MiB, metade pt (`kSyntheticProse`) e metade en (prosa inglesa fixa nova no arquivo). Checksum = nº de frases.
  - **Meta do spec:** < 5 ms por capítulo grande, conferida no A/B de tempo: `reading/search-rare` < 20 ms por execução nos 4 capítulos de 1 MiB. Acima disso, o relatório registra, e o plano B (isolate próprio) é decisão do usuário.
  - **`render/search-book`** (informativo, app):
    - abre o livro, espera o fim do `stats()` e roda `search('leitura')`;
    - durante a busca, `next()` a cada 100 ms e um `goToSpine(k)` para um capítulo fora da janela;
    - depois, um `restyle` de `fontSize` seguido de outra busca (I2);
    - registra: µs até o primeiro resultado e até o `done` (nas duas buscas), maior `queueMicros` de `ChapterTiming` com `priority == target` e quadros acima de 16,7 ms no raiz;
    - metas: `target` ≤ 16 ms e 0 quadros perdidos;
    - livro: `buildLargeRenderBook()`, ou o EPUB de `GALLEY_SEARCH_BOOK=<caminho>` **(decisão do plano)**: o app não embute o corpus.
  - **`with_galley`:** usa `search` e `sentencesFrom`, para o job `size` contar o código novo.
- [ ] **Step 1: Testes que falham**
  - os 4 ids `reading/*` no catálogo, com checksums `1001` e `4` e os outros estáveis em 2 execuções;
  - `render_benches_test` roda `render/search-book` num livro de 3 capítulos e devolve `first-hit`, `done`, `first-hit-after-restyle`, `max-target-wait` e `jank-frames`.
  - FAIL esperado: id ausente do catálogo.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Maior livro do corpus público — obrigatório (I9).**
  - Se `.corpus-cache/pg-wide/` não existir ou estiver incompleto, rodar `cd benchmark && dart run tool/bench.dart wide --out wide.json --report wide.md`, que baixa os 300 livros públicos.
  - Escolher o maior EPUB (`ls -S .corpus-cache/pg-wide/*.epub | head -1`) e rodar o `render/search-book` com `GALLEY_SEARCH_BOOK` apontando para ele.
  - No relatório:
    - o número do ebook no Gutenberg e o tamanho;
    - os bytes do cache de texto desse livro contra o teto de 32 MiB (e se houve `reading.textCacheLimited`);
    - as métricas.
  - A Task 13 não começa sem esse resultado.
- [ ] **Step 5: A/B antes da documentação.** Em `benchmark/`:
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD` (catálogo inteiro);
  - `dart run tool/bench.dart ab --base origin/main --head HEAD`;
  - `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`;
  - o job `size` local.

  No relatório: os deltas, o tempo por capítulo das buscas contra os 5 ms, a espera do `target` contra os 16 ms e o delta do APK (com a tabela gerada). **Não** aplicar `perf-regression-accepted`.
- [ ] **Step 6:** PASS (`cd benchmark && dart test -x slow`; `cd benchmark/flutter_layout && flutter test`).
- [ ] **Step 7: Commit** `feat(benchmark): busca, normalização, frases e render/search-book`

---

### Task 13: Documentação e verificação final

**Modelo sugerido:** sonnet

**Files:**
- Modify: `docs/PENDENCIAS.md`, `README.md`, `benchmark/README.md`

- [ ] **Step 1: `docs/PENDENCIAS.md`.** Seção nova "SP7 — Busca e TTS (7b)", com os textos dos relatórios.
  - **Decisões:**
    - [U 12-03] partida na palavra e cores no `ReaderTheme`;
    - (coordenador) links de volta nunca lidos e notas EPUB 2 puladas pela classificação do popup;
    - (plano) ligaduras com qualquer opção, cache sem inundação, busca à frente das estatísticas, `token` conferido pela supervisão (desvio de texto do spec), abreviações por união sem idioma, `lang=""` → idioma do livro, `results` com buffer.
  - **Pendências novas:**
    - chamada só heurística sem sobrescrito é lida pelo TTS;
    - a busca não atravessa uma chamada de nota (`rio¹ secou` não casa com `rio secou`, M7);
    - com `matchDiacritics`, várias marcas sobre a mesma letra em outra ordem canônica não casam (sem reordenação);
    - resultado e frase falada por baixo de um fundo de caixa ficam cobertos, a ressalva da 7a valendo para a 7b (M17);
    - antes do `stats()` passar pelo capítulo das chamadas, um arquivo de notas EPUB 2 é lido;
    - `limit = maxResults + 1` fixo monta até 1.001 trechos por capítulo mesmo quando falta 1 (M11);
    - os requisitos acrescentados pelo plano (M16): `SearchProgress.found`, `skipRubyAnnotations`, `ChapterTiming.queueMicros`/`priority`, `GALLEY_SEARCH_BOOK`, `BookClosedException` em `done`, `searchHits` ordenados.
  - **"Papéis `noteRef` aproximados"** (da 7a): fechar, apontando a decisão do coordenador.
  - **Medidas:** os números das Tasks 6, 7 e 12, com o maior livro do corpus (nome do ebook e números).
  - **"Plano de publicação":** o passo 1 (SP7) concluído.
  - **Não tocar:** `textFailures` e `runner_test` continuam como propostas: o spec da 7b não os pede.
- [ ] **Step 2:** Atualizar README e checklist do benchmark.
  - **`README.md`:**
    - linha do SP7 → `| 7. Recursos de leitura (seleção, marcações, notas, busca, TTS) | concluído |`;
    - "Uso" com `search`/`showSearchHit`, `sentencesFrom`/`showSpoken` e as cores de `ReaderTheme`, com nota de que a voz é do app (ex.: `flutter_tts`).
  - **`benchmark/README.md`**, item SP7:
    - ids `reading/normalize-large`, `reading/search-common`, `reading/search-rare`, `reading/sentences-large`, `render/search-book`;
    - metas (5 ms por capítulo, 16 ms do `target`);
    - `GALLEY_SEARCH_BOOK` e o passo do maior livro;
    - o gerador `tool/unicode_fold/`.
- [ ] **Step 3: Verificação**, todos com saída 0:
  - `dart format --output=none --set-exit-if-changed .`
  - `flutter analyze --fatal-infos`
  - `dart analyze --fatal-infos tool/unicode_fold` (o `analysis_options.yaml` exclui `tool/**`)
  - `flutter test --exclude-tags heavy,golden`
  - `flutter test --tags golden`
  - `cd tool/api_surface && dart pub get && dart test`
  - `cd example && flutter analyze --fatal-infos && flutter test`
  - `cd benchmark && dart analyze --fatal-infos && dart test -x slow`
  - `cd benchmark/flutter_layout && flutter test`
- [ ] **Step 4: Commit** `docs(sp7b): pendências, README e checklist do benchmark`

---

## Ordem e paralelismo

Até 3 tasks por onda, em worktrees separados, integradas na ordem do número. Nenhum par de uma onda edita o mesmo arquivo; a coluna "Arquivos" é a conferência.

| Onda | Task | Arquivos que edita | Depende de |
|---|---|---|---|
| O1 | 1 | `reading_text.dart`, `reading_text_test.dart`, `PENDENCIAS.md` | — |
| O1 | 2 | `text_fold.dart`, `reading/data/fold_table_data.dart`, `tool/unicode_fold/*`, `text_fold_test.dart`, `test/tool/*` | — |
| O1 | 3 | `sentences.dart`, `sentences_test.dart` | — |
| O2 | 4 | `text_search.dart`, `text_search_test.dart` | 1, 2 |
| O2 | 5 | `search_options.dart`, `highlight_colors.dart`, `search_hit.dart`, `reader_preferences.dart`, `reader_state.dart`, `galley.dart`, superfície, `public_usage_test.dart`, os 3 testes | — |
| O2 | 6 | `notes.dart`, `reading_text.dart`, `notes_test.dart`, `reading_text_test.dart` | 1 |
| O3 | 7 | `reader/data/*`, `chapter_source.dart`, `matched_document.dart`, `diagnostic_codes.dart`, `reader_fixture.dart`, testes de `reader/data` | 4, 5, 6 |
| O3 | 8 | `sentence.dart`, `sentence_reader.dart`, `galley_controller.dart`, `galley.dart`, superfície, `public_usage_test.dart`, os 2 testes | 1, 3, 5, 6 |
| O4 | 9 | `galley_search.dart`, `marks_painter.dart`, `galley_controller.dart`, `reader_session.dart`, `galley.dart`, superfície, `public_usage_test.dart`, `search_test.dart`, `semantics_test.dart` | 7, 8 |
| O5 | 10 | `marks_painter.dart`, `galley_controller.dart`, `public_usage_test.dart`, `spoken_test.dart`, `semantics_test.dart` | 8, 9 |
| O6 | 11 | `example/**` | 10 |
| O6 | 12 | `benchmark/**` | 10 |
| O7 | 13 | `PENDENCIAS.md`, `README.md`, `benchmark/README.md` | 11, 12 |

- **Conferência:**
  - O `reader_preferences.dart` (`ReaderTheme`) só está na Task 5, na O2, onde 4 e 6 não o tocam.
  - O `reading_text.dart` está nas Tasks 1 (O1) e 6 (O2), em ondas diferentes.
  - `galley_controller.dart`, `galley.dart`, superfície e `public_usage_test.dart` estão nas 5, 8, 9 e 10, uma por onda (O2, O3, O4, O5).
  - O `marks_painter.dart` está nas 9 (O4) e 10 (O5).
  - O `PENDENCIAS.md` está nas 1 (O1) e 13 (O7).
- **Revisão:**
  - tasks de opus com revisor opus;
  - 1, 5 e 12 com revisor opus, apesar de sonnet na implementação;
  - 11 e 13 com revisor sonnet.
- **PR da 7b:** registra os deltas da Task 12, o delta de tamanho, o resultado no maior livro e o desvio do `token`. O rótulo `perf-regression-accepted` só se o usuário decidir.

## Autorrevisão (cobertura do spec)

| Requisito | Task |
|---|---|
| §8.6 onde roda, cache ~32 MiB (sem inundação, preservado no `restyle`), `search` por capítulo em `background`, `target` ≤ 1 capítulo | 7 |
| §8.6 normalização (tabela gerada, `ß`, `ﬁ`, `ё`/`й`, harakat, niqqud, mapa, espaços, bloco, CJK) | 2, 4 |
| §8.6 API (`search`, `results`, `progress`, `done`, `cancel`, `showSearchHit`, `clearSearchHighlight`), `SearchHit` e `excerpt` (inclusive CJK) | 4, 5, 9 |
| §8.6 ordem do livro, busca nova cancela, fila descartada, `token`, teto 1.000 + `truncated`, `highlightAll` | 7, 9 |
| §8.7 terminadores, abreviações, iniciais, números, reticências, bloco/`br`, 300 caracteres | 3 |
| §8.7 idioma por nó ou do livro | 1, 8 |
| §8.7 iterador, travessia com pedido antecipado (`prefetch`), pular notas e ruby, `readImageAlt`, `positionAt` | 6, 8 |
| §8.7 `showSpoken`/`clearSpoken`, `follow` (linha na rolagem), `PageChangeOrigin.speech`, virada manual | 5, 9, 10 |
| §8.5 nota oculta fora da busca e do TTS | 7, 8 |
| §8.8 rótulo da página inalterado, `meetsGuideline` antes e depois | 9, 10 |
| §8.9 símbolos da 7b, superfície e `public_usage_test` | 5, 8, 9, 10 |
| §8.10 `reading.textCacheLimited` | 7 |
| §10 `reading/search-common`, `search-rare`, `normalize-large`, `sentences-large`, `render/search-book`; gates; tamanho | 12 |
| §10 aceitação da 7b | 9 ("acao"), 10 e 11 (TTS do início ao fim, no pacote e no livro de exemplo), 12 (maior livro, obrigatório; catálogo), 13 (publicação) |
| [U 12-03] partida na palavra (CJK no caractere) | 8 |
| [U 12-03] cores no `ReaderTheme`, derivação, só repintura | 5, 9, 10 |
| Decisão do coordenador: links de volta e notas EPUB 2 | 6, 7, 8 |

**Nomes conferidos entre as tasks:**
- `ChapterSearchResult(spine, token, matches, more)`: Tasks 4 e 7.
- `NoteContext` e `NoteCallSignals`: Tasks 6 e 7.
- `isInView`: Tasks 9 e 10.
- `highlightColorsFor`: Tasks 5, 9 e 10.
- `SpeechView`, `speechStartOffset` e `kSpeechScanBudget`: Task 8.
- `ChapterTiming.queueMicros`/`priority`: Tasks 7 e 12.
- `kSyntheticProse`: Task 12.

## Minors da revisão não aplicados

- **M7 (busca atravessar a chamada de nota):** não aplicado. O spec não pede, e mudaria o que a busca acha: o número de uma chamada deixaria de ser encontrável. Fica em PENDENCIAS (Task 13).
- **M11, parte do `limit` fixo:** não aplicado. Os pedidos vão para a fila todos de uma vez, antes de saber quantos faltam. Pedir um por vez custaria uma ida e volta por capítulo. O custo (até 1.001 trechos num capítulo) só aparece quando o teto é atingido, e fica em PENDENCIAS. As outras partes do M11 foram aplicadas (`results` com buffer; `done` com falha do worker).
- **M15:** sem mudança. A decisão [U] de 2026-12-03 sobre o toque na borda com seleção ativa veio do usuário no pedido deste plano, e o Step 5 da Task 1 diz isso.
- **M17:** não aplicado no desenho. Pintar o resultado e a fala por cima tingiria os glifos. A ressalva da 7a passa a valer para a 7b, registrada em PENDENCIAS (Task 13).

Os demais Minor foram aplicados: M1, M2, M3, M4, M5, M6, M8, M9, M10, M12, M13, M14 e M16 (este como registro em PENDENCIAS).
