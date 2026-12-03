# Galley SP7b — Busca no livro e TTS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Entregar a 7b do SP7:
- busca no livro inteiro no worker, incremental, cancelável, sem caixa nem acento por padrão, com o resultado escolhido destacado;
- frases em ordem de leitura para TTS, com a posição de cada uma, destaque da frase falada e páginas que acompanham;
- os benchmarks de busca e de frases.

**Architecture:** Tudo reaproveita a base da 7a.
- `reading/domain/` (Dart puro) ganha a dobra (`FoldTable`), a normalização com mapa, o buscador por capítulo, o segmentador de frases e a `Sentence`.
- `reading/data/` guarda a tabela gerada por `tool/unicode_fold/`.
- O worker monta o `ReadingText` de todos os capítulos na passagem `stats()` e o guarda num cache com teto em bytes. A busca é um pedido `SearchRequest` por capítulo, em `background`, no mesmo worker e no mesmo protocolo.
- No raiz:
  - a busca é `GalleySearch` (`reader/presentation/search/`);
  - o iterador de frases é `SentenceReader` (`reader/presentation/speech/`), que segmenta preguiçosamente sobre o `ReadingCache`;
  - o destaque do resultado e da frase falada são camadas novas do `MarksPainter`.
- Nenhuma lógica nova entra em `reader_session.dart` além de ganchos pequenos (PENDENCIAS, "Refatoração pós-SP7").

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47. Runtime só com `xml`, `meta` e `flutter`. `flutter_test` para widget e semântica. Benchmark Dart puro em `benchmark/` e app em `benchmark/flutter_layout/`. Exemplo com `flutter_riverpod` 3, `go_router` e `flutter_tts`, este **só no exemplo**.

**Spec:** `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md`. Este plano cobre **só a entrega 7b** (§9).
- Decisões [U] são inegociáveis; [A] e [C] valem.
- O que o §11 deixa a quem implementa, e as adaptações forçadas pela regra de camadas, estão marcados como **(decisão do plano)**.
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

**Convenções do plano** (as mesmas da 7a):
- Camadas: `domain/` não importa Flutter, `data/` nem `presentation/`; nada em `features/reading/` importa `features/reader/`.
- Cada task que expõe um símbolo atualiza, na mesma task, o `_required` do teste de superfície (tipo) e o `test/api/public_usage_test.dart` (membro).
- `docs/PENDENCIAS.md`, `README.md` e `benchmark/README.md` só nas Tasks 1 (o item do toque na borda) e 12. As outras tasks põem o texto da pendência no relatório.
- O rótulo `perf-regression-accepted` só com aprovação do usuário. Nenhuma task o aplica, e a regressão vai para o relatório.
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português.
- `dart format`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy,golden` verdes em todo commit.
- Medições de `instructions` rodam dentro de `benchmark/`.

## Review Focus

1. **Normalização que muda o tamanho do texto.** Casos: `ß` → `ss`, `ﬁ` → `fi`, `İ` → `i̇`, texto do livro em NFD (`a` + U+0303) e acento só na consulta. Esperado:
   - a posição devolvida cobre o caractere original inteiro, nunca metade de uma expansão;
   - dois casamentos dentro da mesma expansão viram um só resultado.

   (Task 4.)
2. **Termo que atravessa o que o leitor não vê.** Casos: limite de `<i>`/`<b>`, `<br>`, U+00AD do livro, espaços e quebras do fonte, `pre`. Todos casam; a fronteira de bloco não casa. `start`/`end` caem nos nós certos, de modo que o destaque pinta o termo inteiro. (Tasks 1 e 4.)
3. **Busca interrompida num livro grande.** Casos: cancelar no meio, busca nova, `dispose`, `restyle` de métricas e virada de página durante a busca. Esperado:
   - nenhum resultado depois do cancelamento e a fila sem `SearchRequest`;
   - `done` com `cancelled: true` (ou `BookClosedException` no `dispose`);
   - o `target` espera no máximo um capítulo;
   - o `restyle` não perde nem duplica resultados.

   (Tasks 6 e 8.)
4. **TTS no que não se lê e na fronteira.** Esperado:
   - nota oculta, chamada, corpo de nota no fluxo e ruby ficam fora da fala;
   - um capítulo só de imagem é pulado;
   - a virada manual não é desfeita até a próxima `showSpoken` fora da vista;
   - o acompanhamento atravessa capítulo nas duas vistas e no lado a lado;
   - depois de um `restyle`, o acompanhamento usa as páginas novas.

   (Tasks 7 e 9.)
5. **Segmentação fora do latino e frase sem pontuação.** Casos: CJK sem espaço depois de `。`, árabe `؟`/`۔`, hebraico, aspas e parênteses de fechamento, `3.14`/`1.º`, iniciais e abreviações. Frase CJK de 400 caracteres sem pontuação é partida em 300 sem cortar par substituto. (Task 3.)

---

## Estrutura de arquivos

```
lib/src/features/reading/
  domain/reading_text.dart        # + isBlockBreak, languageAt, endPositionAt (Task 1)
  domain/text_fold.dart           # FoldTable (Task 2)
  data/fold_table_data.dart       # tabela gerada (Task 2)
  domain/sentences.dart           # nextSentence, abreviações (Task 3)
  domain/text_search.dart         # NormalizedText, normalizeForSearch, searchChapter, excerpt (Task 4)
  domain/search_options.dart      # SearchOptions, SearchProgress, SearchSummary, SpeechOptions (Task 5)
  domain/sentence.dart            # Sentence, sentenceFrom (Task 7)
  presentation/marks_painter.dart # + camadas de busca e de fala (Tasks 8 e 9)
lib/src/features/reader/
  domain/search_hit.dart          # SearchHit (Task 5)
  presentation/search/galley_search.dart     # GalleySearch (Task 8)
  presentation/speech/sentence_reader.dart   # SentenceReader (Task 7)
tool/unicode_fold/generate_fold_table.dart   # gerador (Task 2)
```

**Convenções de teste.** As da 7a:
- `ControllerHarness`: `FakeTextMeasurer` + `FakeClock` + `FakeFrameDriver` + `InProcessChapterSource`.
- `readerBook(...)` com página 448×624 e margens 24.
- `ProbeChapterSource` para contar e segurar pedidos.
- Fixtures de notas de `test/support/notes_fixture.dart`.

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
  - **`String? languageAt(int offset)`**: o `xml:lang`/`lang` declarado mais próximo do nó do caractere, aparado, subindo até o `<html>`. Devolve `null` sem declaração e `''` para `lang=""` explícito. O idioma do livro é aplicado por quem chama (Task 7).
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
  - `<p>Um <b>dois</b></p>` → `endPositionAt(7) == (0, nóDeDois, 4)`, `endPositionAt(2) == (0, nóDeUm, 2)`.
  - `<p>extra­ordinário</p>` (U+00AD do livro) → `endPositionAt(14) == (0, nó, 15)`.
  - `<p>a<img alt="x"/></p>` → `endPositionAt(2) == positionAt(2)`.
  - `retainedBytes` cresce com as corridas de idioma.
  - FAIL esperado: `isBlockBreak` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading/domain/reading_text_test.dart`).
- [ ] **Step 3:** Implementar. As corridas mudam só quando o idioma do nó muda; a herança é pela pilha do percurso, sem subir a árvore por caractere.
- [ ] **Step 4: Custo.** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/text-build-large --bench reading/worker-open-hm`. Delta no relatório (gate > 0,5%).
- [ ] **Step 5: PENDENCIAS — decisão [U] de 2026-12-03.** No item "Toque na borda no meio da virada", o débito (2) deixa de ser débito e vira decisão:
  - texto da decisão: "**[U] 2026-12-03:** com seleção ativa, o toque na borda no meio da virada só limpa a seleção e assenta, sem acumular (coerente com o §8.4)";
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
  - `FoldTable.decode(String caseData, String baseData)`;
  - `String? foldUnit(int codeUnit, {required bool foldCase, required bool foldDiacritics})`: `null` = inalterado, `''` = removido, senão a substituição (1 a 3 unidades).
  - Ordem: base (sem acento), depois caixa. `Á` → `a`.
  - **Ligaduras latinas U+FB00–U+FB06 expandem com qualquer opção (decisão do plano):** não são caixa nem acento.
  - Consulta direta por arranjo para U+0000–U+1FFF e mapa pequeno para U+FB00–U+FB4F, montados na primeira chamada.
- **`fold_table_data.dart`** (gerado; cabeçalho com a versão do Unicode e o SHA-1 das entradas):
  - `const String kCaseFoldData`, `const String kBaseFoldData` e `final FoldTable kFoldTable = FoldTable.decode(kCaseFoldData, kBaseFoldData)`.
  - Formato compacto **(decisão do plano, §11):** registros `[unidade][n][n unidades]` numa `String`, só BMP.
- **Gerador** `tool/unicode_fold/generate_fold_table.dart`:
  - uso: `dart run tool/unicode_fold/generate_fold_table.dart <dir>`, com `UnicodeData.txt` e `CaseFolding.txt` do Unicode 16.0.0 em `<dir>`;
  - função pura exposta para teste: `({String caseData, String baseData}) buildFoldData(String unicodeData, String caseFolding)`.
  - **Faixas cobertas:** U+0000–U+052F, U+0591–U+05C7, U+0610–U+061A, U+064B–U+065F, U+0670, U+06D6–U+06ED, U+1E00–U+1FFF e U+FB00–U+FB06.
  - **Caixa:** `CaseFolding.txt` com status `C` + `F` (completa).
  - **Base:** decomposição canônica recursiva (campo 5 sem `<tag>`). Fica a primeira letra se o resto é `Mn`. Todo `Mn` das faixas vira `''`.
  - **Exceção fixa:** `й`/`Й` (U+0439/U+0419) não perdem a breve.
  - O `.pubignore` já exclui `/tool/`.

- [ ] **Step 1: Testes que falham**
  - **`text_fold_test`**, aplicando `foldUnit` caractere a caractere com as duas opções ligadas:
    - `ação` → `acao`; `straße` → `strasse`; `ﬁm` → `fim`; `ΆΝΘΡΩΠΟΣ` → `ανθρωποσ`; `ς` → `σ`;
    - `ёлка` → `елка`; `йод` → `йод`; `İ` → `i` (o U+0307 da dobra sai como marca);
    - harakat: `كِتَاب` → `كتاب`; niqqud: `שָׁלוֹם` → `שלום`;
    - NFD `a` + U+0303 → `a`.
  - **Só caixa** (`foldDiacritics: false`): `Ação` → `ação`. **Só acento** (`foldCase: false`): `Ação` → `Acao`. **Com `matchCase`**, `ﬁ` → `fi` e `ß` fica `ß`.
  - **`generate_fold_table_test`**, com trechos de `UnicodeData.txt` e `CaseFolding.txt` em string (linhas de `00E7`, `0327`, `0439`, `0306`, `00DF`, `FB01`, `03C2`):
    - `ç` → base `c`;
    - `й` sem registro de base;
    - `ß` → caixa `ss`;
    - `ﬁ` → `fi`.
  - FAIL esperado: `FoldTable` não definido.
- [ ] **Step 2:** FAIL (`flutter test test/features/reading/domain/text_fold_test.dart test/tool`).
- [ ] **Step 3:** Implementar o gerador. Baixar as duas entradas do Unicode 16.0.0 para um diretório temporário fora do repositório e gerar `fold_table_data.dart`. Anotar o tamanho do arquivo gerado no relatório.
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/tool test/architecture`).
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
- **`({int start, int end})? nextSentence(String text, int from, {String? language, int maxChars = kMaxSentenceChars})`**:
  - pula brancos (inclusive `\n`) a partir de `from`; `null` no fim;
  - `end` exclusivo, sem brancos finais.
  - **Quebra:**
    - em `\n` (fronteira de bloco ou `br`, sempre);
    - depois de um terminador (`.` `!` `?` `…` `...` `。` `！` `？` `؟` `۔`) seguido dos fechamentos `"` `”` `’` `»` `)` `]` `」` `』` `）` e de branco ou fim;
    - em CJK (`。` `！` `？`), também sem branco depois.
  - **Não quebra:**
    - `.` depois de uma abreviação da lista;
    - `.` depois de uma maiúscula isolada (inicial);
    - `.` entre dígitos ou seguido de `º`/`ª`;
    - `…`/`...` seguidos de branco e minúscula.
  - **Partição:** acima de `maxChars`, corta no último `;`, depois `:`, depois `,`, depois branco antes do limite; sem nenhum, em `maxChars`, recuando uma unidade se cortaria um par substituto.

- [ ] **Step 1: Testes que falham** (`segment(s, lang)` = laço de `nextSentence` devolvendo as substrings)
  - `pt`:
    - `O Sr. Silva chegou. Ela saiu.` → `['O Sr. Silva chegou.', 'Ela saiu.']`;
    - `Pi vale 3.14 e pronto. O 1.º lugar ficou. Fim.` → 3 frases, a primeira `Pi vale 3.14 e pronto.`;
    - `Ele hesitou… e foi. Depois… Nada.` → `['Ele hesitou… e foi.', 'Depois…', 'Nada.']`.
  - **Iniciais:** `J. R. R. Tolkien escreveu. Fim.` → 2.
  - **Por idioma:**
    - `en`: `I like fruit, e.g. apples. Next one.` → 2;
    - `de`: `Nr. 5 ist da. Gut.` → 2;
    - `fr`: `M. Dupont est là. Oui.` → 2;
    - `es`: `La Dra. Ruiz llegó. Bien.` → 2.
  - **Fechamentos:** `“Vem!” Ela veio.` → `['“Vem!”', 'Ela veio.']`; `(Assim foi.) Depois.` → `['(Assim foi.)', 'Depois.']`.
  - **CJK:** `今日は晴れ。明日は雨！本当？` → 3.
  - **Árabe:** `هل أنت هنا؟ نعم۔ حسنا.` → 3.
  - **Hebraico:** `שלום. מה נשמע?` → 2.
  - **Quebras:** `Linha um\nLinha dois` → 2.
  - **Partição:**
    - `('palavra, ' * 40)` (360 caracteres) → primeira frase com `length ≤ 300` terminando em `,`;
    - `'漢' * 400` → `[0, 300)` e `[300, 400)`;
    - U+20000 (par substituto) nas unidades 299–300 → o primeiro corte em 299.
  - **Sem idioma:** `O Sr. Silva chegou.` com `language: null` → 1 frase (união).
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
    - `originalEnd(b)` = o primeiro `toOriginal[j]`, com `j ≥ b`, maior que `toOriginal[b − 1]`. Assim um fim dentro de uma expansão cobre o caractere original inteiro, e as marcas removidas logo depois entram.
  - **`NormalizedText normalizeForSearch(String text, FoldTable table, {required bool foldCase, required bool foldDiacritics, bool Function(int offset)? isBlockBreak})`:**
    - cada sequência de brancos Unicode (inclusive `\n` que não é bloco, U+00A0 e tab) → um `' '`;
    - o `\n` de bloco → U+0000, que nenhuma consulta contém;
    - U+FFFC fica como está;
    - pares substitutos passam inteiros.
  - **`String normalizeQuery(String query, FoldTable table, {required bool foldCase, required bool foldDiacritics})`:** a mesma dobra, os brancos colapsados, as pontas aparadas e os controles removidos.
  - **`ChapterMatch`:** `final class ChapterMatch { final DocumentPosition start; final DocumentPosition end; final String excerpt; final int matchStart; final int matchEnd; }`, com igualdade por valor.
  - **`ChapterSearchResult`:** `final class ChapterSearchResult { final int spine; final List<ChapterMatch> matches; final bool more; }`.
  - **`ChapterSearchResult searchChapter(ReadingText text, NormalizedText normalized, String query, {required int limit})`:**
    - `indexOf` em laço, sem sobreposição;
    - casamento cujo `originalStart` é menor que o `originalEnd` do anterior é descartado (duas metades de `ß`);
    - `start = text.positionAt(originalStart)`, `end = text.endPositionAt(originalEnd)`;
    - para em `limit`, com `more` = há outro;
    - consulta vazia → nenhum casamento.
  - **`({String excerpt, int matchStart, int matchEnd}) buildExcerpt(String text, int start, int end, {int before = 40, int after = 80})`:**
    - janela `[start − before, end + after)`, encolhida até o branco mais próximo **para dentro**, para não cortar palavra;
    - `…` em cada ponta cortada;
    - `\n` e U+FFFC viram `' '`;
    - nunca corta par substituto.

- [ ] **Step 1: Testes que falham** (`rt(xhtml)` monta o `ReadingText` como em `reading_text_test.dart`; dobra padrão = caixa + acento)
  - **Mapa:**
    - `straße` → `text == 'strasse'`, `toOriginal == [0, 1, 2, 3, 4, 4, 5, 6]`;
    - `Ação  e` → `acao e`.
  - **Tamanho que muda (RF1):**
    - `s` em `straße` → 2 resultados, `[0, 1)` e `[4, 5)`;
    - `fi` em `ﬁm` → `[0, 1)`;
    - `acao` em NFD `ação` → `[0, 6)`;
    - `istanbul` em `İstanbul` → `[0, 8)`;
    - `ανθρωπος` em `ΆΝΘΡΩΠΟΣ` → 1;
    - `елка` em `ёлка` → 1; `иод` em `йод` → 0;
    - `كتاب` em `كِتَاب` → 1; `שלום` em `שָׁלוֹם` → 1.
  - **Opções:** `matchCase` com `Casa casa` e consulta `casa` → só o segundo. `matchDiacritics` com `ação acao` e consulta `acao` → só o segundo.
  - **Através do invisível (RF2):**
    - `<p>O <i>rio</i> foi <b>des</b>viado</p>` com `rio foi desviado` → 1, `start == (0, nóDeRio, 0)`, `end == (0, nóDeViado, 5)`;
    - `<p>um<br/>dois</p>` com `um dois` → 1;
    - `<p>um</p><p>dois</p>` com `um dois` → 0;
    - `<p>extra­ordinário</p>` com `extraordinario` → `start (nó, 0)`, `end (nó, 15)`;
    - `<p>casa\n   azul</p>` com `casa azul` → 1;
    - `<pre>casa\nazul</pre>` com `casa azul` → 1.
  - **CJK:** `<p>今日は晴れ</p>` com `晴れ` → texto `[3, 5)`.
  - **Teto:** `a a a a a` com `limit: 3` → 3 e `more == true`; com `limit: 5` → `more == false`.
  - **Trecho:** texto de 300 caracteres com o termo em 150 → começa e termina com `…`; `excerpt.substring(matchStart, matchEnd)` é o termo original (`Ação`); `excerpt.length ≤ 40 + 4 + 80 + 2`; nenhuma palavra cortada.
  - **Consulta:** `normalizeQuery('  Ação\t ')` → `acao`; `normalizeQuery('́')` → `''`; `searchChapter(…, '', limit: 10).matches` vazio.
  - FAIL esperado: `normalizeForSearch` não definido.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reading`).
- [ ] **Step 5: Commit** `feat(reading): normalização com mapa e busca exata num capítulo`

---

### Task 5: Tipos públicos de busca e fala

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `lib/src/features/reading/domain/search_options.dart`, `lib/src/features/reader/domain/search_hit.dart`
- Modify: `lib/src/features/reader/domain/reader_state.dart` (`PageChangeOrigin.speech`), `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/domain/search_types_test.dart`

**Decisão do plano:** `SearchHit` carrega `ReaderChapter` (`reader/domain`). A regra `reading ↛ reader` o põe em `reader/domain/search_hit.dart`; os outros valores, puros, ficam em `reading/domain`.

**Interfaces** (igualdade por valor e `toString` em todos):
- `SearchOptions({bool matchCase = false, bool matchDiacritics = false, int maxResults = 1000, bool highlightAll = false})`, com `assert(maxResults >= 1)`.
- `SearchProgress({required int chaptersDone, required int chaptersTotal, required int found, required bool truncated})`.
- `SearchSummary({required int total, required bool truncated, required bool cancelled})`.
- `SpeechOptions({bool skipNotes = true, bool skipRubyAnnotations = true, bool readImageAlt = false})`. Os nomes dos campos são **(decisão do plano)**; o spec dá `skipNotes` e `readImageAlt`, e "ruby por padrão".
- `SearchHit({required DocumentPosition start, required DocumentPosition end, required int spineIndex, required ReaderChapter chapter, required String excerpt, required int matchStart, required int matchEnd})`.
- `enum PageChangeOrigin { gesture, program, accessibility, restore, speech }`, com dartdoc "acompanhamento da fala (`showSpoken`)".
- `galley.dart` exporta `SearchOptions`, `SearchProgress`, `SearchSummary`, `SpeechOptions` e `SearchHit`.

- [ ] **Step 1: Testes que falham**
  - igualdade e `hashCode` de cada tipo, mudando cada campo;
  - `const SearchOptions().maxResults == 1000`;
  - `switch` exaustivo sobre `PageChangeOrigin` com os 5 casos;
  - os 5 nomes em `_required`;
  - `public_usage_test` constrói um de cada.
  - FAIL esperado: os nomes não existem.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar; conferir com `grep -rn "PageChangeOrigin" lib example benchmark` que nenhum `switch` exaustivo quebra.
- [ ] **Step 4:** PASS (`flutter test test/api test/features/reader test/architecture`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(api): tipos de busca e fala e PageChangeOrigin.speech`

---

### Task 6: Worker — cache de texto do livro e pedido `search`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/reader/data/chapter_pipeline.dart` (`stats`, `restyle`, `_readingOf`; cache novo)
  - `lib/src/features/reader/data/chapter_worker_protocol.dart` (`SearchRequest`, `_run`)
  - `lib/src/features/reader/data/chapter_supervisor.dart` (`search`, `_submit`, `_deliver`, `queueMicros`)
  - `lib/src/features/reader/data/isolate_chapter_source.dart`, `in_process_chapter_source.dart`
  - `lib/src/features/reader/domain/chapter_source.dart` (`search`, `ChapterTiming.queueMicros`)
  - `lib/src/core/diagnostics/diagnostic_codes.dart`
  - `test/support/reader_fixture.dart` (`ProbeChapterSource`)
- Test: `test/features/reader/data/chapter_source_contract.dart`, `test/features/reader/data/chapter_pipeline_test.dart`

**Interfaces:**
- Consumes: `normalizeForSearch`, `normalizeQuery`, `searchChapter`, `ChapterSearchResult` (Task 4); `kFoldTable` (Task 2); `SearchOptions` (Task 5); `isBlockBreak` (Task 1).
- Produces:
  - **Protocolo:** `final class SearchRequest extends WorkerRequest { const SearchRequest(this.spine, this.query, this.options, this.token, this.limit); }`. A resposta é um `ChapterSearchResult`. Só acrescenta ao `sealed` e ao `_run`.
  - **Pipeline:**
    - cache `_texts`, LRU por spine, com teto `const int kSearchTextCacheBytes = 32 << 20` (construtor com `textCacheBytes` `@visibleForTesting`);
    - entrada `{ChapterReading reading; NormalizedText? normalized; (bool, bool)? foldKey}`;
    - bytes = `reading.text.retainedBytes` + `normalized?.retainedBytes`.
  - **`stats(spine)`** passa a pôr o texto no cache, reaproveitando o `ChapterReading` do `_Chapter` retido se houver. Ao passar do teto:
    - despeja os mais antigos;
    - emite `reading.textCacheLimited` (`DiagnosticSeverity.info`, uma vez por livro), com `location` = `nodeLocation` da raiz do capítulo que estourou.
  - **`search(spine, query, options, limit)`:**
    - texto do cache ou montado sob demanda (`_load(retain: false)` + `_readingOf`), que volta ao cache;
    - normaliza com `foldKey = (!matchCase, !matchDiacritics)` e guarda só a última chave por capítulo **(decisão do plano)**;
    - roda `normalizeQuery` e `searchChapter`.
  - **`restyle`** de `RestyleKind.metrics` esvazia `_texts`; `colorsOnly` mantém. O texto depende só de `display`/`visibility`/`white-space`, mas conferir exigiria a cascata de novo: mais barato refazer sob demanda **(decisão do plano)**.
  - **`ChapterSource.search`:** `Stream<ChapterSearchResult> search(String query, SearchOptions options)`.
    - Um `SearchRequest` por spine em `background`, com `limit = options.maxResults + 1` e um `token` crescente por chamada.
    - Emite **em ordem de spine**, guardando o que chegar fora de ordem.
    - Spine ilegível, ou pedido perdido numa queda não fatal do worker → resultado vazio. Falha fatal → `addError` e fecha.
    - Cancelar a assinatura tira da fila os pedidos daquele `token`, como `stats()` faz.
  - **`token` (decisão do plano):** o worker atende um pedido por vez, e cada pedido é um capítulo. Por isso a conferência "entre capítulos" é da supervisão: ela não manda pedido de `token` cancelado e descarta a resposta em voo dele. O `token` vai no `SearchRequest` como manda o spec.
  - **Fila (decisão do plano):** um `SearchRequest` entra no `background` **à frente** dos `StatsRequest` ainda na fila (`_submit(…, aheadOf: (job) => job.request is StatsRequest)`). Os dois são `background`; a estimativa do total pode esperar, quem busca não. O `target` continua na frente de tudo.
  - **`ChapterTiming.queueMicros`:** espera na fila do raiz, do `_submit` ao envio. Serve ao `render/search-book`.
  - **Diagnóstico:** `DiagnosticCodes.readingTextCacheLimited = 'reading.textCacheLimited'`.
  - **Testes:** `@visibleForTesting void Function(WorkerRequest request)? onSendForTest` na supervisão, para registrar a ordem; `@visibleForTesting int get debugTextBuilds` no pipeline.

- [ ] **Step 1: Testes que falham** (o contrato roda nas duas fontes; livro de 3 capítulos com `ação` nos capítulos 0 e 2)
  - **Cache:** depois de drenar `stats()`, `search('acao', SearchOptions())` emite spines `[0, 1, 2]` com `[1, 0, 1]` casamentos, e `debugTextBuilds` não muda durante a busca.
  - **Ordem e queda:** `crashForTest(duringRequest: true)` durante o `SearchRequest` do spine 1 → o spine 1 sai vazio (`WorkerFailedException` não fatal conta como ilegível), e a emissão continua `[0, 1, 2]`.
  - **Cancelamento (RF3):** livro de 30 capítulos; cancelar a assinatura depois do primeiro resultado → `queuedRequests == 0`, nenhum evento depois, a resposta em voo descartada.
  - **`target` durante a busca (RF3):** com 30 `SearchRequest` na fila, `chapter(5)` → no `onSendForTest`, no máximo 1 `SearchRequest` entre o `_submit` do `chapter(5)` e o envio dele.
  - **À frente das estatísticas:** `stats()` e logo depois `search(...)` → o primeiro `SearchRequest` sai antes do segundo `StatsRequest` ainda na fila.
  - **Teto do cache:** `textCacheBytes: 1024` → exatamente 1 `reading.textCacheLimited` (info, com `location`), e a busca devolve os mesmos casamentos de sem teto.
  - **`restyle` no meio (RF3):** `restyle` de `fontSize` com a busca pela metade → os mesmos casamentos da busca sem `restyle`, sem repetidos.
  - **Nota oculta:** a fixture (a) de `notes_fixture.dart` com `desviado` só no `aside` → 0 casamentos; em `endnote` no fluxo → 1.
  - **`ChapterTiming.queueMicros`** ≥ 0 em todo `timings`.
  - FAIL esperado: `search` não é membro de `ChapterSource`.
- [ ] **Step 2:** FAIL (`flutter test test/features/reader/data`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Custo da abertura.** O `stats()` agora monta texto. Em `benchmark/`:
  - `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`, anotando `render/first-page`, `render/open-jank`, `render/chapter-receive` e `render/rss`;
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench reading/worker-open-hm`.

  No relatório; regressão sem `perf-regression-accepted`.
- [ ] **Step 5:** PASS (`flutter test test/features/reader/data`).
- [ ] **Step 6: Commit** `feat(reader): cache de texto do livro no worker e busca por capítulo`

---

### Task 7: Frases do livro — `Sentence`, `SentenceReader` e `sentencesFrom`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/sentence.dart`, `lib/src/features/reader/presentation/speech/sentence_reader.dart`
- Modify: `lib/src/features/reader/presentation/galley_controller.dart`, `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reading/domain/sentence_test.dart`, `test/features/reader/presentation/sentence_reader_test.dart`

**Interfaces:**
- Consumes: `nextSentence` (Task 3); `languageAt`, `endPositionAt` (Task 1); `SpeechOptions` (Task 5); `ReadingCache.get`/`peek`, `TextRole`, `imageAlts` (7a).
- Produces:
  - **`final class Sentence`** (pública, sem construtor público):
    - `String get text`, `DocumentPosition get start`, `DocumentPosition get end`, `String? get language`;
    - `DocumentPosition positionAt(int textOffset)` (`RangeError` fora de `[0, text.length]`; `text.length` → `end`).
    - Por dentro: referência ao `ReadingText` e `Int32List` de segmentos (início no `text` da frase → deslocamento no `ReadingText`).
  - **`@internal ({Sentence sentence, int next})? sentenceFrom(ReadingText text, int from, SpeechOptions options, {String? bookLanguage})`:**
    - idioma = `text.languageAt(início)`; `null` ou `''` → `bookLanguage`;
    - `nextSentence(text.text, from, language: …)` dá a faixa;
    - dela saem as faixas `noteRef`/`noteBody` (`skipNotes`) e `rubyAnnotation` (`skipRubyAnnotations`);
    - U+FFFC vira `' alt '` (com `readImageAlt` e `imageAlts` do índice), senão some;
    - brancos colapsados e aparados;
    - frase vazia → segue para a próxima;
    - `null` no fim do capítulo.
  - **`final class SentenceReader`** (pública, construtor privado): `Future<Sentence?> next()` e `Future<void> dispose()`.
    - Percorre os capítulos pelo `ReadingCache` (`get(spine, priority: target)` no primeiro; capítulo sem frase é pulado).
    - Ao dar a **primeira** frase de um capítulo, pede `get(spine + 1, priority: background)`: o texto seguinte chega antes de acabar o atual.
    - `null` no fim do livro. `next()` depois de `dispose()` → `null`.
    - Livro fechado ou controller descartado → `BookClosedException`, inclusive para o `next()` pendente.
  - **`GalleyController.sentencesFrom(DocumentPosition position, {SpeechOptions options = const SpeechOptions()}) → Future<SentenceReader>`:**
    - posição fora do spine → `InvalidPositionException`; sem livro → `BookClosedException`;
    - **ponto de partida (decisão do plano; ver Perguntas):** a frase começa no início da **palavra** que contém `position` (recua até o branco anterior), não no início da frase. Ler a partir do topo da página não volta à página anterior.
  - `galley.dart` exporta `Sentence` e `SentenceReader`.

- [ ] **Step 1: Testes que falham**
  - **`sentence_test`**, com `<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> secou. Fim.</p>`:
    - `text == 'O rio secou.'`;
    - `positionAt(6) == (0, nóDe' secou. Fim.', 1)`;
    - `end == (0, nóDe' secou. Fim.', 7)`;
    - com `skipNotes: false` → `'O rio1 secou.'`.
  - **Ruby:** `<p><ruby>漢<rt>かん</rt></ruby>字です。</p>` → `漢字です。`; com `skipRubyAnnotations: false` → `漢かん字です。`.
  - **Imagem:** `<p>Veja<img alt="o mapa"/> aqui.</p>` com `readImageAlt` → `Veja o mapa aqui.`; sem → `Veja aqui.`.
  - **Idioma:** livro `pt` com `<p>Bom dia. <span xml:lang="en">Good morning.</span></p>` → `language` `['pt', 'en']`.
  - **Nota de fim no fluxo** (`noteBody`) → pulada com `skipNotes`.
  - **`sentence_reader_test`** (`ControllerHarness` + `ProbeChapterSource`):
    - livro de 3 capítulos, o do meio só com `<img/>` → frases do 0, depois do 2, depois `null`;
    - o pedido `reading(1)` sai antes do último `next()` do capítulo 0 devolver;
    - **nota oculta:** fixture (a) → nenhuma frase contém o texto do `aside`;
    - **partida no meio da palavra:** `sentencesFrom((0, nóDe' secou. Fim.', 3))` → primeira frase `secou.`;
    - `controller.dispose()` com `next()` pendente → `throwsA(isA<BookClosedException>())`;
    - `sentencesFrom((99, 0, 0))` → `InvalidPositionException`.
  - **API:** `_required` com `Sentence` e `SentenceReader`; `public_usage_test` com `sentencesFrom`, `next` e `dispose`.
  - FAIL esperado: `sentencesFrom` não é membro de `GalleyController`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar. A segmentação é preguiçosa (uma frase por `next()`) e roda no raiz: custo O(frase), medido na Task 11 (`reading/sentences-large`).
- [ ] **Step 4:** PASS (`flutter test test/features/reading test/features/reader test/api`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(reader): frases em ordem de leitura para TTS atravessando capítulos`

---

### Task 8: Busca no controller — `GalleySearch` e destaque do resultado

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/search/galley_search.dart`
- Modify:
  - `lib/src/features/reading/presentation/marks_painter.dart`
  - `lib/src/features/reader/presentation/galley_controller.dart`
  - `lib/src/features/reader/presentation/reader_session.dart` (só `ReaderChapter chapterOf(int spine)`, extraído do `ReaderChapter(...)` de `_stateNow`)
  - `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/search_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `ChapterSource.search` (Task 6); `SearchOptions`, `SearchProgress`, `SearchSummary`, `SearchHit` (Task 5); `normalizeQuery`, `kFoldTable` (Tasks 2 e 4); `visiblePages`, `request`, `marks` (7a).
- Produces:
  - **`final class GalleySearch`** (construtor privado): `Stream<SearchHit> get results`, `ValueListenable<SearchProgress> get progress`, `Future<SearchSummary> get done` e `void cancel()`.
    - **Consulta vazia** depois de `normalizeQuery` → `done` com `total: 0` sem ir ao worker.
    - **Teto:** emite até `maxResults`. Ao ver o resultado `maxResults + 1` (no mesmo capítulo ou num seguinte), para e cancela a assinatura: `truncated: true`, `total == maxResults`.
    - **Progresso:** `progress` por capítulo (`chaptersDone`, `chaptersTotal` = tamanho do spine, `found`, `truncated`).
    - **Fim e cancelamento:** `cancel()`, ou busca nova no mesmo controller → `done` com `cancelled: true`, e `results` fecha sem erro.
    - **Livro fechado ou controller descartado (decisão do plano):** `done` falha com `BookClosedException`, e `results` fecha com o mesmo erro. Fica coerente com o `textBetween` da 7a.
  - **`GalleyController.search(String query, {SearchOptions options = const SearchOptions()}) → GalleySearch`:**
    - cancela a busca anterior e limpa o destaque dela;
    - sem livro → `GalleySearch` já terminada com `BookClosedException`.
  - **`Future<void> showSearchHit(SearchHit hit)`:** destaca `[hit.start, hit.end)`. Se `hit.start` não está em nenhuma `visiblePages`, faz `session.request(hit.start, PageChangeOrigin.program)`; completa quando a página está na tela.
  - **`void clearSearchHighlight()`:** apaga o escolhido e os demais.
  - **`MarksPainter`:**
    - `({DocumentPosition start, DocumentPosition end})? searchHit` e `List<({DocumentPosition start, DocumentPosition end})> searchHits`, ordenada, consultada por busca binária na página;
    - pintados **por baixo do texto**, nesta ordem: marcações → outros resultados → resultado escolhido;
    - cores **(decisão do plano; ver Perguntas):** `kSearchHitColor = 0x80FFB300` e `kSearchOtherHitColor = 0x33FFB300`, internas, sem parâmetro no `GalleyReader` (a §8.9 não lista um);
    - só repinta as camadas: o `Picture` não é regravado, e a rolagem usa o `_overlayEpoch`.
  - **`highlightAll`:** `searchHits` recebe os resultados à medida que chegam; a pintura só desenha os que cruzam a página.
  - `galley.dart` exporta `GalleySearch`.

- [ ] **Step 1: Testes que falham** (`ControllerHarness`)
  - **Aceitação:** livro com `ação` no capítulo 1 → `search('acao')` emite 1 `SearchHit` com `spineIndex == 1`, `chapter.spineIndex == 1`, `excerpt` contendo `ação` e `excerpt.substring(matchStart, matchEnd) == 'ação'`.
  - **Ordem e progresso:** 3 capítulos → os resultados em ordem de `start`; `progress.value.chaptersDone == 3` no fim.
  - **Teto [U]:** `search('a', options: SearchOptions(maxResults: 5))` → exatamente 5, os 5 primeiros do livro; `done` → `SearchSummary(total: 5, truncated: true, cancelled: false)`.
  - **Busca nova:** `s1 = search('casa')`, `s2 = search('rio')` → `s1.done.cancelled == true`; nenhum evento de `s1` depois de criar `s2`.
  - **`cancel()` no meio de 30 capítulos (RF3)** → `cancelled: true` e `queuedRequests == 0` (sonda).
  - **Virada durante a busca:** `next()` durante a busca de 30 capítulos completa em ≤ 3 quadros e emite `PageChanged(program)`.
  - **`restyle` no meio:** `preferences = fontSize maior` → o mesmo `total` que sem ele.
  - **`dispose` no meio:** `done` → `throwsA(isA<BookClosedException>())`; `tester.takeException()` nulo.
  - **`showSearchHit`:**
    - resultado no capítulo 2 → `state.chapter.spineIndex == 2`, um `PageChanged(origin: program)`, `marks.searchHit == (start: hit.start, end: hit.end)`;
    - resultado já visível → nenhum `PageChanged`;
    - pixel com o medidor real: a cor do resultado aparece dentro da caixa.
  - **`highlightAll: true`** → `marks.searchHits.length == total`.
  - **`clearSearchHighlight()`** → `searchHit == null` e `searchHits` vazio.
  - **Sem regravar:** `showSearchHit` não muda `recordCount`.
  - **Semântica (`semantics_test.dart`):** rótulo da página igual antes e depois de `showSearchHit`.
  - **API:** `_required` com `GalleySearch`; `public_usage_test` com `search`, `results`, `progress`, `done`, `cancel`, `showSearchHit` e `clearSearchHighlight`.
  - FAIL esperado: `search` não é membro de `GalleyController`.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/reader test/features/reading test/api`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(reader): busca no livro com progresso, teto, cancelamento e destaque`

---

### Task 9: Frase falada — `showSpoken`, acompanhamento e acessibilidade

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reading/presentation/marks_painter.dart`, `lib/src/features/reader/presentation/galley_controller.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reader/presentation/spoken_test.dart`, `test/features/reader/presentation/semantics_test.dart`

**Interfaces:**
- Consumes: `PageChangeOrigin.speech` (Task 5); `SentenceReader` (Task 7); camadas do `MarksPainter` (Task 8); `visiblePages`, `request` (7a).
- Produces:
  - **`Future<void> GalleyController.showSpoken(DocumentPosition start, DocumentPosition end, {bool follow = true})`:**
    - desenha `[start, end)`; o fim em outro capítulo é cortado como nas marcações (`(spine de start, 1 << 30, 0)`);
    - **com `follow`**, se `start` não está em nenhuma `VisiblePage` (`vp.start <= start < vp.end`, mesmo spine), chama `session.request(start, PageChangeOrigin.speech)`. Na rolagem, o mesmo `request` põe a faixa de `start` na vista **(decisão do plano)**;
    - completa quando a página está na tela; sem livro, completa sem efeito.
  - **`void GalleyController.clearSpoken()`.**
  - **`MarksPainter`:** `({DocumentPosition start, DocumentPosition end})? spoken`, por baixo do texto e acima do resultado de busca, com `kSpokenColor = 0x4D42A5F5` (interna, decisão do plano).
  - **Sem estado de "seguir":** o Galley só reage a `showSpoken`. Uma virada manual não é desfeita; a próxima `showSpoken` fora da vista volta.

- [ ] **Step 1: Testes que falham**
  - **Paginada:**
    - `showSpoken` numa faixa da página 1 → nenhum `PageChanged`; `marks.spoken` igual à faixa;
    - faixa que começa na página 2 → `state.page == 2` e um `PageChanged(origin: PageChangeOrigin.speech)`;
    - `follow: false` → `state.page == 1`.
  - **Lado a lado:** faixa na página direita do par → nenhum `PageChanged`.
  - **Rolagem:** faixa abaixo da viewport → a posição de rolagem muda, a faixa aparece em `visiblePages` e sai `PageChanged(origin: speech)`.
  - **Virada manual (RF4):** depois de `showSpoken` na página 1, um `next()` → `state.page == 2` e nada volta sozinho em 10 quadros; a próxima `showSpoken` na página 1 volta, com `PageChanged(speech)`.
  - **Entre capítulos:** faixa no capítulo 1 → `state.chapter.spineIndex == 1`.
  - **`restyle` (RF4):** `preferences = fontSize 24` e depois `showSpoken` numa posição que passou para a página seguinte → a página nova é a mostrada.
  - **Aceitação (TTS do início ao fim):** `readerBook(chapters: 2)`, laço `s = await reader.next()` + `showSpoken(s.start, s.end)` + `pumpAndSettle` até `null` → `state.chapter.spineIndex == 1`, `state.isLastPage`, e o número de `PageChanged(speech)` = total de páginas − 1.
  - **Palavra:** `showSpoken(s.positionAt(0), s.positionAt(5))` desenha só a palavra (caixas de `rectsFor` iguais às da camada).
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

### Task 10: App de exemplo — busca e ler em voz alta

**Modelo sugerido:** sonnet

**Files:**
- Create:
  - `example/lib/features/reader/domain/speech_engine.dart`
  - `example/lib/features/reader/data/flutter_tts_engine.dart`
  - `example/lib/features/reader/presentation/search_sheet.dart`
  - `example/lib/features/reader/presentation/read_aloud_controller.dart`
- Modify: `example/pubspec.yaml`, `example/lib/features/reader/presentation/reader_page.dart`, `reader_bars.dart`, `reader_providers.dart`, `example/test/reader_page_test.dart`, `example/README.md`

**Interfaces:**
- Consumes: só `package:galley/galley.dart`.
- Produces:
  - **`flutter_tts`** em `example/pubspec.yaml`, com a versão estável atual (`flutter pub add flutter_tts`). O `pubspec.yaml` da raiz **não muda** ([C], §3).
  - **`abstract interface class SpeechEngine`:** `Future<void> speak(String text, {String? language})`, `Future<void> stop()`, `Stream<({int start, int end})> get progress` e `Stream<void> get completed`. `FlutterTtsEngine` implementa com `setProgressHandler`/`setCompletionHandler`. `speechEngineProvider` pode ser sobrescrito nos testes.
  - **`ReadAloudController`** (`Notifier<ReadAloudState>`): ler, pausar e parar.
    - `sentencesFrom(state.position)`; a cada frase, `speak(s.text, language: s.language)` + `showSpoken(s.start, s.end)`;
    - em `progress`, `showSpoken(s.positionAt(start), s.positionAt(end))`, o destaque por palavra;
    - em `completed`, a próxima frase; no fim, `clearSpoken`.
  - **`SearchSheet`:** campo de busca, lista de `SearchHit` (capítulo + `excerpt` com o trecho em negrito), progresso, aviso de `truncated`. Tocar num item → `showSearchHit`, e fechar → `clearSearchHighlight`.
  - **Barra:** botões "Buscar" e "Ler em voz alta"/"Parar".
- [ ] **Step 1: Testes que falham** (`reader_page_test.dart`, com `FakeSpeechEngine`)
  - Buscar `pagina` no `sample.epub` → lista com ≥ 1 item contendo `página`. Tocar no primeiro → a folha fecha e `controller.state.chapter` é o do resultado.
  - "Ler em voz alta" → `FakeSpeechEngine.spoken.first` começa com o texto da primeira frase visível. `completed` → a segunda frase é falada. "Parar" → `stop()` chamado.
  - FAIL esperado: botão "Buscar" não encontrado.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`; `grep -c flutter_tts pubspec.yaml` na raiz → 0).
- [ ] **Step 5: Commit** `feat(example): busca no livro e leitura em voz alta com flutter_tts`

---

### Task 11: Benchmarks da 7b, metas e A/B

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Modify: `benchmark/lib/src/suites/reading_suites.dart`, `benchmark/flutter_layout/lib/render_benches.dart`, `benchmark/size/with_galley/lib/main.dart`
- Test: `benchmark/test/suites_reading_test.dart`, `benchmark/flutter_layout/test/render_benches_test.dart`

**Interfaces:**
- Consumes: `normalizeForSearch`, `searchChapter` (Task 4); `nextSentence` (Task 3); `kFoldTable` (Task 2); `largeStyledChapter` (7a); `GalleyController.search`, `ChapterTiming.queueMicros` (Tasks 6 e 8).
- Produces (Dart puro, sob os gates `instructions` e `ab`):
  - **`reading/normalize-large`:** `normalizeForSearch` de 1 MiB misto (prosa pt acentuada de `document_suites.dart`, um parágrafo grego e um cirílico fixos, intercalados). Checksum = soma de `text.length`.
  - **Livro de busca:** 4 capítulos `largeStyledChapter(kReadingLargeBytes)` (1 MiB cada). `ReadingText` e `NormalizedText` montados no preparo, como no cache do worker ("com o texto em cache").
  - **`reading/search-common`:** `searchChapter` com `casa`, `limit: 1001`, em todos os capítulos até somar 1.001. Checksum = nº de resultados (1.001).
  - **`reading/search-rare`:** `searchChapter` de `epico numero 57,` nos 4 capítulos. Checksum = 4 (um por capítulo: `buildLargeXhtml` numera as seções a partir de 0 em cada um).
  - **`reading/sentences-large`:** `nextSentence` em laço sobre 1 MiB, metade pt (`_prose`) e metade en (prosa inglesa fixa nova no arquivo). Checksum = nº de frases.
  - **Meta do spec:** < 5 ms por capítulo grande. Conferida no A/B de tempo: `reading/search-rare` < 20 ms por execução nos 4 capítulos de 1 MiB. Acima disso, o relatório registra e o plano B (isolate próprio) fica para o usuário decidir.
  - **`render/search-book`** (informativo, app):
    - abre `buildLargeRenderBook()` e espera o fim do `stats()`;
    - roda `search('leitura')`, com `next()` a cada 100 ms e um `goToSpine(k)` para um capítulo fora da janela no meio;
    - registra: µs até o primeiro resultado, µs até o `done`, maior `ChapterTiming.queueMicros` de pedido `target` durante a busca, e quadros acima de 16,7 ms no raiz;
    - metas: espera do `target` ≤ 16 ms e 0 quadros perdidos.
    - Com a variável `GALLEY_SEARCH_BOOK=<caminho>`, roda no EPUB dado **(decisão do plano)**: o app não embute o corpus, e a Task 12 roda no maior livro do cache do `wide`.
  - **`with_galley`:** usa `search` e `sentencesFrom`, para o job `size` contar o código novo.
- [ ] **Step 1: Testes que falham**
  - os 4 ids `reading/*` no catálogo, com checksums `1001`, `4` e os outros estáveis em 2 execuções;
  - `render_benches_test` roda `render/search-book` num livro de 3 capítulos e devolve as chaves `first-hit`, `done`, `max-target-wait` e `jank-frames`.
  - FAIL esperado: id ausente do catálogo.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: A/B antes da documentação.** Em `benchmark/`:
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD` (catálogo inteiro);
  - `dart run tool/bench.dart ab --base origin/main --head HEAD`;
  - `dart run tool/bench.dart flutter-layout --base origin/main --head HEAD`;
  - o job `size` local.

  No relatório:
  - tabelas com os deltas;
  - o tempo por capítulo das buscas contra a meta de 5 ms;
  - a espera máxima do `target` contra os 16 ms;
  - o delta do APK, incluindo a tabela gerada.

  **Não** aplicar `perf-regression-accepted`.
- [ ] **Step 5:** PASS (`cd benchmark && dart test -x slow`; `cd benchmark/flutter_layout && flutter test`).
- [ ] **Step 6: Commit** `feat(benchmark): busca, normalização, frases e render/search-book`

---

### Task 12: Documentação e verificação final

**Modelo sugerido:** sonnet

**Files:**
- Modify: `docs/PENDENCIAS.md`, `README.md`, `benchmark/README.md`

- [ ] **Step 1: `docs/PENDENCIAS.md`.** Seção nova "SP7 — Busca e TTS (7b)", com os textos dos relatórios:
  - **Decisões do plano:**
    - ligaduras expandem com qualquer opção;
    - com `matchDiacritics`, texto NFD não casa com consulta NFC (sem composição canônica);
    - cores fixas do resultado e da fala;
    - busca à frente das estatísticas na fila;
    - `token` conferido pela supervisão;
    - frase a partir da palavra;
    - abreviações por união sem idioma;
    - cache de texto esvaziado no `restyle` de métricas.
  - **Papéis `noteRef` aproximados:** atualizar o item da 7a. A 7b usa os papéis do `ReadingText` sem a classificação completa; o efeito é que uma chamada heurística sem `<sup>` é falada.
  - **Medidas:**
    - os números da Task 6 (abertura) e da Task 11 (buscas contra a meta de 5 ms, espera do `target`, quadros, tamanho do APK);
    - o resultado do `render/search-book` com `GALLEY_SEARCH_BOOK` no maior livro do cache do `wide`, se o cache existir; senão, registrar que não rodou.
  - **"Plano de publicação":** o passo 1 (SP7) concluído.
  - **Não tocar:** os itens `textFailures` e `runner_test` continuam como propostas: o spec da 7b não os pede.
- [ ] **Step 2:** Atualizar README e checklist do benchmark.
  - **`README.md`:**
    - linha do SP7 → `| 7. Recursos de leitura (seleção, marcações, notas, busca, TTS) | concluído |`;
    - seção "Uso" com `search`/`showSearchHit` e `sentencesFrom`/`showSpoken`, com nota de que a voz é do app (ex.: `flutter_tts`).
  - **`benchmark/README.md`**, item SP7:
    - ids `reading/normalize-large`, `reading/search-common`, `reading/search-rare`, `reading/sentences-large`, `render/search-book`;
    - metas (5 ms por capítulo, 16 ms do `target`);
    - a variável `GALLEY_SEARCH_BOOK`;
    - o gerador `tool/unicode_fold/`.
- [ ] **Step 3: Verificação**, todos com saída 0:
  - `dart format --output=none --set-exit-if-changed .`
  - `flutter analyze --fatal-infos`
  - `flutter test --exclude-tags heavy,golden`
  - `flutter test --tags golden`
  - `cd tool/api_surface && dart pub get && dart test`
  - `cd example && flutter analyze --fatal-infos && flutter test`
  - `cd benchmark && dart analyze --fatal-infos && dart test -x slow`
  - `cd benchmark/flutter_layout && flutter test`
- [ ] **Step 4: Commit** `docs(sp7b): pendências, README e checklist do benchmark`

---

## Ordem e paralelismo

Até 3 tasks por onda, em worktrees separados, integradas na ordem do número. Nenhum par de uma onda edita o mesmo arquivo.

| Onda | Tasks (dependências) |
|---|---|
| O1 | 1 (`reading_text.dart`, PENDENCIAS); 2 (`text_fold.dart`, `reading/data`, `tool/unicode_fold`); 3 (`sentences.dart`) |
| O2 | 4 (`text_search.dart`; depois de 1 e 2); 5 (tipos públicos, `reader_state.dart`, `galley.dart`, superfície) |
| O3 | 6 (worker; depois de 4 e 5); 7 (`sentence.dart`, `SentenceReader`, controller, `galley.dart`; depois de 1, 3 e 5) |
| O4 | 8 (busca no controller, `marks_painter.dart`; depois de 6 e 7, que também tocam `galley_controller.dart` e `galley.dart`) |
| O5 | 9 (fala; depois de 7 e 8) |
| O6 | 10 (exemplo) e 11 (benchmark), em paralelo |
| O7 | 12 |

- **Conflitos possíveis:**
  - Na O3, a 6 toca `reader/data`, `chapter_source.dart`, `diagnostic_codes.dart` e `reader_fixture.dart`; a 7 toca o controller, `galley.dart`, a superfície e o `public_usage_test`. Nada em comum.
  - `galley_controller.dart`, `galley.dart` e `public_usage_test.dart` são tocados pelas tasks 5, 7, 8 e 9, em ondas sequenciais.
  - `marks_painter.dart` é tocado só pelas 8 e 9.
- **Revisão:**
  - tasks de opus com revisor opus;
  - 1, 5 e 11 com revisor opus, apesar de sonnet na implementação;
  - 10 e 12 com revisor sonnet.
- **PR da 7b:** registra os deltas da Task 11 e o delta de tamanho. O rótulo `perf-regression-accepted` só se o usuário decidir.

## Autorrevisão (cobertura do spec)

| Requisito | Task |
|---|---|
| §8.6 onde roda, cache ~32 MiB, `search` por capítulo em `background`, `target` ≤ 1 capítulo | 6 |
| §8.6 normalização (tabela gerada, `ß`, `ﬁ`, `ё`/`й`, harakat, niqqud, mapa, espaços, bloco, CJK) | 2, 4 |
| §8.6 API (`search`, `results`, `progress`, `done`, `cancel`, `showSearchHit`, `clearSearchHighlight`), `SearchHit` e `excerpt` | 4, 5, 8 |
| §8.6 ordem do livro, busca nova cancela, fila descartada, `token`, teto 1.000 + `truncated`, `highlightAll` | 6, 8 |
| §8.7 terminadores, abreviações, iniciais, números, reticências, bloco/`br`, 300 caracteres | 3 |
| §8.7 idioma por nó ou do livro | 1, 7 |
| §8.7 iterador, travessia de capítulos com pedido antecipado, pular notas e ruby, `readImageAlt`, `positionAt` | 7 |
| §8.7 `showSpoken`/`clearSpoken`, `follow`, `PageChangeOrigin.speech`, virada manual | 5, 9 |
| §8.5 nota oculta fora da busca e do TTS | 6, 7 |
| §8.8 rótulo da página inalterado, `meetsGuideline` antes e depois | 8, 9 |
| §8.9 símbolos da 7b, superfície e `public_usage_test` | 5, 7, 8, 9 |
| §8.10 `reading.textCacheLimited` | 6 |
| §10 `reading/search-common`, `search-rare`, `normalize-large`, `sentences-large`, `render/search-book`; gates; tamanho | 11 |
| §10 critérios de aceitação da 7b | 8 ("acao"), 9 (TTS do início ao fim), 11 e 12 (livro grande, catálogo, publicação) |

## Perguntas ao usuário

1. **Onde começa a leitura em voz alta.** `sentencesFrom(posição)` pode começar na **palavra** que contém a posição (o plano) ou no **início da frase** que a contém. Começar na frase relê o fim da página anterior e faz o acompanhamento voltar uma página logo no início, quando o app passa o topo da página atual. **Recomendação:** começar na palavra, como está no plano.
2. **Cores do resultado de busca e da frase falada.** A §8.9 não lista parâmetro para elas. O plano usa constantes internas (âmbar para a busca, azul claro para a fala) e registra em PENDENCIAS. A alternativa é `GalleyReader(searchHighlightColor:, spokenColor:)`, como o `selectionColor` da 7a, que acrescenta API pública. **Recomendação:** constantes agora; os parâmetros entram quando o readlivra pedir.
