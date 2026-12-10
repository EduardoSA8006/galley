# Galley #18 — Âncoras por texto e re-ancoragem (Parte 1) e interop Readium/Web Annotation (Parte 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dar ao app uma âncora por citação (`TextQuote`/`TextAnchor`) que o motor confere e relocaliza no livro (`anchorBetween`, `resolveAnchor`, `resolveAnchors`, `positionAfter`). Depois, num segundo PR, a ida e volta com o Locator do Readium e o alvo de Web Annotation do W3C.

**Architecture:**
- **Dois PRs, nesta ordem.** A Parte 1 (Tasks 1–9, branch `feat/ancoras-texto`) é o que trava a migração do readlivra. A Parte 2 (Tasks 10–12, branch `feat/ancoras-interop`) começa da `main` com a Parte 1 já mergeada.
- **`reading/domain/` (Dart puro):**
  - os tipos públicos (`text_anchor.dart`);
  - o modo citação da normalização (`text_search.dart`);
  - o casamento de citações num capítulo e a escolha entre candidatos (`quote_match.dart`);
  - na Parte 2, as conversões de interop (`anchor_interop.dart`).
- **Worker:** um `QuoteRequest` por capítulo, irmão do `SearchRequest`, em `background` e cancelável por `token`. Ele traz várias citações de uma vez, assim 500 âncoras não viram 500 varreduras. A conferência "posições ainda batem" também roda no worker, que já tem o texto.
- **Raiz:**
  - o `GalleyController` ganha `anchorBetween` e `positionAfter`, sobre o `ReadingCache`, como o `textBetween`;
  - ganha também `resolveAnchor`/`resolveAnchors`, que delegam a um orquestrador em `reader/presentation/anchors/`. Ele agrupa as âncoras por etapa (capítulo da dica, depois os vizinhos ±2, depois o livro) e escolhe o resultado.
- `Highlight` não muda: o app monta a `Highlight` com as posições resolvidas.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47; runtime só com `xml`, `meta` e `flutter`; `flutter_test`; benchmark Dart puro em `benchmark/`.

**Spec:** `docs/superpowers/specs/2026-12-10-galley-issues-readlivra-design.md`, seção **#18**, mais a "Resposta posterior (prevalece)" e o "refinamento (`positionAfter`)". A avaliação técnica de apoio (arquivo:linha) ficou no scratchpad da sessão de planejamento. Onde ela diverge do spec, vale o spec. As divergências estão marcadas **(decisão do plano)**.

## Global Constraints

- Um PR por parte. **PR 1:** âncoras, re-ancoragem e `positionAfter`. **PR 2:** importação e exportação de Locator Readium e Web Annotation, marcadas `@experimental`, sem depender de `EpubBook`.
- Ordem: #15 ∥ #17 → #18 (PR 1, depois PR 2) → #16. A branch do PR 1 sai da `main` depois do merge da #17.
- Versão **0.2.0**: o texto vai na seção `## 0.2.0` do `CHANGELOG.md` (criá-la se ainda não existir). Não mexer na `version` do `pubspec.yaml`.
- Sem dependências novas. Nenhum tipo público além de `TextQuote`, `TextAnchor`, `AnchorStatus` e `AnchorResolution`. `tool/api_surface` é atualizado no mesmo PR.
- API pública, literal do spec:
  - `TextQuote(String exact, {String prefix = '', String suffix = ''})`;
  - `TextAnchor({required DocumentPosition start, required DocumentPosition end, required TextQuote quote, int? spineIndex, String? href, double? progression})`;
  - `TextAnchor.fromQuote(TextQuote quote, {int? spineIndex, String? href, double? progression})`, com `toJson`/`fromJson` (JSON v1);
  - `enum AnchorStatus { exact, relocated, ambiguous, notFound }`;
  - `AnchorResolution { status; DocumentPosition? start, end; }`;
  - no `GalleyController`:
    - `Future<TextAnchor> anchorBetween(DocumentPosition start, DocumentPosition end)`;
    - `Future<AnchorResolution> resolveAnchor(TextAnchor anchor)`;
    - `Stream<AnchorResolution> resolveAnchors(Iterable<TextAnchor> anchors)`;
    - `Future<DocumentPosition> positionAfter(DocumentPosition start, int length)`.
- `exact`: as posições ainda conferem com o texto. `relocated`: achada em outro lugar, com `spineIndex`/`href`/`progression` como dica e prefixo e sufixo para decidir. `ambiguous`: mais de um candidato que o contexto não decide; devolve o mais próximo da dica. `notFound`: nenhum candidato.
- Sem posições (`fromQuote`), o `resolveAnchor` pula a etapa `exact` e vai direto para a busca.
- A citação casa entre parágrafos e sobre imagens em linha.
- Nomes: as dicas não levam o sufixo `Hint`. A API não tem `score` público.
- `positionAfter`: a posição `length` caracteres (UTF-16 do texto de leitura) depois de `start`, atravessando parágrafos e capítulos; para no fim do livro.
- O JSON v1 do `TextAnchor` **não ganha campo novo** (nada de `length`).
- Fora do escopo, vai para PENDENCIAS: casar citação longa pelo início e pelo fim, quando o meio foi editado.
- Entram junto no PR 1:
  - a doc de `Highlight` (início e fim no mesmo capítulo, `id` únicos);
  - `textBetween` deixa de cortar texto sem avisar;
  - `DocumentPosition.fromJson` passa a rejeitar `v: 1.0`;
  - o guia de marcações troca `stillMatches` pela re-ancoragem.
- Reverte o SP7 §8.4 ("relocalizar fica com o app"). O spec do SP7 recebe a emenda no PR 1.
- Testes: todo defeito é provado por um teste que falha antes da correção, e os vizinhos do código mexido ganham regressão.
- Docs EN e pt-BR no mesmo commit (`doc/en`, `doc/pt-BR`), com snippet compilado em `doc/snippets/`.
- O PR 1 toca leitura e worker, então passa pelos gates `instructions` (> 0,5% reprova) e `ab` (≥ 5%) contra a `main`. O worker atende um pedido por vez (`target` > `prefetch` > `background`), e um `target` espera no máximo um capítulo de casamento (< 16 ms).
- Convenções:
  - camadas: `domain/` não importa Flutter, `data/` nem `presentation/`; nada em `features/reading/` importa `features/reader/` (`test/architecture/layering_test.dart`);
  - dartdoc público em inglês; comentários internos e commits em pt-BR (`tipo(escopo): descrição`);
  - cada símbolo público novo entra, na mesma task, no `tool/api_surface/test/public_surface_test.dart`, no `test/api/public_usage_test.dart` e no `tool/api_surface/test/public_docs_reading_test.dart`.

**Decisões do plano** (o spec não fixa; o executor não muda sem voltar ao usuário):
- **D1. `AnchorResolution` ganha `final TextAnchor anchor`.** Sem ele, quem consome o `Stream` não sabe a que âncora cada resultado pertence: a ordem de chegada segue as etapas, não a entrada. Não é tipo novo; o spec lista o mínimo.
- **D2. `anchorBetween` corta o fim no capítulo do início**, como `Highlight` e `showSpoken` já fazem, em vez de lançar `ArgumentError` como o `textBetween`. O fluxo de migração do spec (`positionAfter(start, n)` → `anchorBetween`) atravessa capítulos, e lançar ali quebraria a migração no fim de cada capítulo.
- **D3. Contexto de 32 unidades** de cada lado (`const int kAnchorContext = 32`, interno), sem atravessar o capítulo e sem partir par substituto. O spec não traz parâmetro `context`.
- **D4. Raio de vizinhos 2** (`const int kAnchorNeighborRadius = 2`, interno).
- **D5. `TextQuote('')` lança `ArgumentError`**, e `anchorBetween` de intervalo sem texto também.
- **D6. Contagem do `positionAfter`:** as unidades do `ReadingText.text` sem os U+FFFC, e a fronteira entre capítulos vale 0. Assim, dentro de um capítulo, `textBetween(start, positionAfter(start, n)).length == n`, salvo quando o fim cai logo depois de uma quebra de bloco (Task 6).
- **D7. Erros de JSON e de interop** lançam `InvalidPositionException`, como `DocumentPosition.fromJson`.
- **D8. A regra de escolha:** as chaves de comparação estão na Task 4.

## Review Focus

1. **Âncora de outra edição com `href` renomeado e `spineIndex` fora do intervalo.** O esperado é cair na busca no livro todo, sem `RangeError`, e devolver `relocated`/`notFound`. Teste na Task 7.
2. **Virada de página durante um lote de 500 âncoras, com uma busca rodando.** O `target` espera no máximo um `QuoteRequest` e a busca não perde nem repete resultado. Testes na Task 5 (contrato) e na Task 8 (quadro no raiz).
3. **Livro fechado ou `dispose` no meio de `resolveAnchors`.** O fluxo sai com `BookClosedException` e fecha, a fila fica sem `QuoteRequest` e o worker não responde depois. Teste na Task 7.
4. **Citação curta e comum ("a", "the") em lote grande.** Os candidatos por citação e capítulo têm teto (`kQuoteCandidateLimit = 64`): a resposta não incha e o resultado é `ambiguous`. Teste na Task 4.
5. **Posições salvas que agora caem em texto oculto ou além do capítulo** (a edição mudou o CSS). A conferência `exact` falha sem lançar e a âncora sai `relocated`, sem diagnóstico de corte, porque o corte é interno à conferência. Teste na Task 7.

---

# Parte 1 — Âncoras, re-ancoragem e `positionAfter` (PR `feat/ancoras-texto`)

### Task 1: `DocumentPosition.fromJson` rejeita `v: 1.0` e os casos que faltam

**Modelo sugerido:** sonnet

**Files:**
- Modify: `lib/src/features/layout/domain/document_position.dart` (`fromJson`)
- Test: `test/features/layout/domain/document_position_json_test.dart`

**Interfaces:**
- Produces: `DocumentPosition.fromJson` exige `v` do tipo `int` igual a 1. O `TextAnchor.fromJson` (Task 3) usa isso para as posições aninhadas.

- [ ] **Step 1: Testes que falham**
  - `'v: 1.0 é rejeitado'`: `expect(() => DocumentPosition.fromJson({'v': 1.0, 'spine': 0, 'node': 0, 'offset': 0}), throwsA(isA<InvalidPositionException>()))`. Hoje passa, porque `1.0 == 1` em Dart.
  - Regressão (vizinhos):
    - `'spine 1.0 é rejeitado'`;
    - `'inteiro enorme (1 << 62) é aceito e volta igual em toJson'`;
    - `'NaN e infinito em offset são rejeitados'`;
    - `'href presente com spine 0 é aceito'` (spine vazio com `href`, PENDENCIAS:517).
- [ ] **Step 2:** rodar `flutter test test/features/layout/domain/document_position_json_test.dart`. Esperado: FAIL só no `v: 1.0`.
- [ ] **Step 3:** trocar a conferência por `json['v'] is! int || json['v'] != jsonVersion`. A doc de `fromJson` passa a dizer "`v` is the integer 1".
- [ ] **Step 4:** PASS.
- [ ] **Step 5: Commit** `fix(layout): DocumentPosition.fromJson rejeita v não inteiro`

---

### Task 2: Modo citação da normalização

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reading/domain/text_search.dart`. O laço `_normalize` ganha o modo; não é bifurcado.
- Test: `test/features/reading/domain/text_search_test.dart`

**Interfaces:**
- Consumes: `FoldTable`/`kFoldTable`, `NormalizedText`.
- Produces:
  - `NormalizedText normalizeForQuote(String text, FoldTable table, {required bool foldCase, required bool foldDiacritics})`, para o haystack do capítulo. Diferenças para `normalizeForSearch`:
    - a quebra de bloco vira `' '`, não U+0000;
    - U+FFFC é descartado sem emitir nada e sem encerrar uma sequência de brancos;
    - um branco não é emitido se a última unidade emitida já é `' '`.

    O mapa `toOriginal` continua não decrescente.
  - `String normalizeQuote(String text, FoldTable table, {required bool foldCase, required bool foldDiacritics})`: o mesmo modo, com controles, U+00AD e U+FFFC descartados e as pontas aparadas. Vale para `exact`, `prefix` e `suffix`.

- [ ] **Step 1: Testes que falham** (`group('modo citação')`, com `ReadingText` montado pelos helpers do arquivo)
  - `'casa através de parágrafos'`: `<p>fim do um.</p><p>Começo do dois</p>`. `normalizeForQuote(...).text` contém `normalizeQuote('um.\nComeço', ...)`, e `originalStart`/`originalEnd` do casamento dão o intervalo de `um.` a `Começo`. Contraprova na mesma suíte: `normalizeForSearch` com `isBlockBreak` **não** contém a consulta (documenta o porquê do modo).
  - `'imagem em linha some'`: `a<img/>b` dá `ab`; `a <img/> b` dá `a b`; `<p>x</p><img/><p>y</p>` dá `x y`.
  - `'NFC × NFD sem dobra'`: `ação` em NFD no texto casa `ação` em NFC com `foldCase: false, foldDiacritics: false`.
  - `'U+00AD e controles na citação'`: `normalizeQuote('in­crível\u0007', ...) == 'incrível'`.
  - `'brancos colapsam'`: `'a \n\t b'` dá `'a b'`, e a citação `'  a b  '` dá `'a b'`.
  - `'kana NFD só casa com acentos dobrados'`: `が` NFD × NFC. Com `foldDiacritics: false` não casa; com `true` casa. É o limite documentado da tabela de dobra.
  - Regressão (vizinhos), sem mudar os testes existentes:
    - `normalizeForSearch` continua emitindo U+0000 no bloco e mantendo U+FFFC;
    - `searchChapter` de `'um. Começo'` continua com 0 resultados.
- [ ] **Step 2:** rodar `flutter test test/features/reading/domain/text_search_test.dart`. Esperado: FAIL por `normalizeForQuote` não definido.
- [ ] **Step 3:** implementar. `_normalize` recebe `bool quote` no lugar de passar `isBlockBreak`. Com `quote`, `isBlockBreak` é ignorado, U+FFFC é pulado e o branco vira `' '` só se a última unidade emitida não é `' '`. `normalizeQuote` usa o aparo do `normalizeQuery`, extraído para `_trimSpaces`.
- [ ] **Step 4:** PASS, mais `flutter test test/features/reading` (os vizinhos da busca).
- [ ] **Step 5: Commit** `feat(reading): modo citação da normalização (casa entre blocos e sobre imagens)`

---

### Task 3: Tipos públicos `TextQuote`, `TextAnchor`, `AnchorStatus`, `AnchorResolution`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/text_anchor.dart`
- Modify: `lib/galley.dart` (exports), `tool/api_surface/test/public_surface_test.dart`, `tool/api_surface/test/public_docs_reading_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reading/domain/text_anchor_test.dart`

**Interfaces:**
- Consumes: `DocumentPosition` e o `fromJson` dela (Task 1); `InvalidPositionException`.
- Produces (todos `@immutable final class`, com `==`/`hashCode`/`toString` de valor):
  - **`TextQuote`:**
    - `TextQuote(String exact, {String prefix = '', String suffix = ''})`, com `exact`, `prefix`, `suffix`;
    - `ArgumentError` com `exact` vazio (D5).
  - **`TextAnchor`:**
    - o construtor do spec; `ArgumentError` se `start.spineIndex != end.spineIndex`, se `start > end`, se `spineIndex` foi dado e difere de `start.spineIndex`, ou se `progression` não é finito em `[0, 1]`;
    - `spineIndex` vale `spineIndex ?? start.spineIndex`, e `href` vale `href ?? start.href`;
    - `TextAnchor.fromQuote(TextQuote quote, {int? spineIndex, String? href, double? progression})`, com `start`/`end` nulos;
    - campos `DocumentPosition? start`, `DocumentPosition? end`, `TextQuote quote`, `int? spineIndex`, `String? href`, `double? progression`;
    - `static const int jsonVersion = 1`, `Map<String, Object?> toJson()` e `static TextAnchor fromJson(Object? json)`.
  - **JSON v1**, sem outras chaves:
    - `{'v': 1, 'quote': {'exact', 'prefix', 'suffix'}, 'start': <DocumentPosition.toJson>?, 'end': ...?, 'spine': int?, 'href': String?, 'progression': double?}`;
    - os ausentes saem como `null`;
    - `start` e `end` vêm os dois ou nenhum.
  - **`fromJson`:** lança `InvalidPositionException` (D7) para mapa ausente, `v` diferente do inteiro 1, `exact` vazio ou não `String`, `start` sem `end`, posição aninhada inválida, `progression` fora de `[0, 1]` e `spine` negativo.
  - **`enum AnchorStatus { exact, relocated, ambiguous, notFound }`.**
  - **`AnchorResolution`:**
    - construtor `const AnchorResolution({required TextAnchor anchor, required AnchorStatus status, DocumentPosition? start, DocumentPosition? end})`, com os campos de mesmo nome (D1);
    - assert: `start`/`end` nulos se e só se `status == notFound`.
  - **Dartdoc em inglês.** Os significados dos quatro status são os do spec. Diz que `exact`/`prefix`/`suffix` seguem o `TextQuoteSelector` do W3C e que `exact` é o texto inteiro.

- [ ] **Step 1: Testes que falham** (`text_anchor_test.dart`)
  - `'TextQuote: igualdade por exact, prefix e suffix; exact vazio lança'`.
  - `'TextAnchor deriva spineIndex e href de start'`: `TextAnchor(start: DocumentPosition(3, 10, 0, href: 'c3.xhtml'), end: DocumentPosition(3, 12, 4), quote: q)` tem `spineIndex == 3` e `href == 'c3.xhtml'`.
  - `'TextAnchor: start e end em capítulos diferentes, start > end, spineIndex contraditório e progression 1.5 lançam ArgumentError'`.
  - `'fromQuote não tem posições'`: `start == null`, `end == null`, e as dicas são as dadas.
  - **`'JSON v1 ida e volta'`**, com e sem posições: `TextAnchor.fromJson(jsonDecode(jsonEncode(a.toJson()))) == a`.
  - **Critério de aceite: `'JSON v1 sem campo novo'`:** `a.toJson().keys` é exatamente `{'v', 'quote', 'start', 'end', 'spine', 'href', 'progression'}`, e `quote` tem exatamente `{'exact', 'prefix', 'suffix'}`.
  - `'fromJson rejeita'`, com `throwsA(isA<InvalidPositionException>())` em cada caso:
    - `null`;
    - `{'v': 1.0, ...}` e `{'v': 2, ...}`;
    - `quote` ausente e `exact: ''`;
    - `start` sem `end`;
    - `start` com `v: 1.0`;
    - `progression: -0.1` e `progression: 'x'`.
  - `'AnchorResolution: igualdade e toString'`.
  - Na superfície e no uso público:
    - os quatro tipos no `public_surface_test`;
    - um `test('âncoras: tipos públicos')` no `public_usage_test` que constrói cada um e faz a ida e volta de JSON;
    - a doc dos quatro tipos no `public_docs_reading_test`.
- [ ] **Step 2:** rodar `flutter test test/features/reading/domain/text_anchor_test.dart test/api/public_usage_test.dart` e `(cd tool/api_surface && dart test)`. Esperado: FAIL.
- [ ] **Step 3:** implementar e exportar em `lib/galley.dart`: `export 'src/features/reading/domain/text_anchor.dart' show AnchorResolution, AnchorStatus, TextAnchor, TextQuote;`.
- [ ] **Step 4:** PASS nos três comandos.
- [ ] **Step 5: Commit** `feat(reading): TextQuote, TextAnchor (JSON v1), AnchorStatus e AnchorResolution`

---

### Task 4: Casamento de citações num capítulo e escolha entre candidatos

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/quote_match.dart`
- Test: `test/features/reading/domain/quote_match_test.dart`

**Interfaces:**
- Consumes: `normalizeForQuote`, `normalizeQuote` (Task 2); `TextQuote`, `TextAnchor`, `AnchorStatus`, `AnchorResolution` (Task 3); `ReadingText`, `clampToChapter`.
- Produces (internos; não exportados):
  - **`QuoteQuery`:**
    - `final class QuoteQuery { const QuoteQuery(this.quote, {this.start, this.end, this.progression}); }`;
    - `start`/`end` só quando a conferência `exact` deve rodar neste capítulo.
  - **`QuoteMatch`:**
    - `final class QuoteMatch { const QuoteMatch({required this.start, required this.end, required this.exact, required this.folded, required this.score, required this.ties, required this.progression}); }`;
    - `score` é o contexto casado, em unidades normalizadas;
    - `ties` é quantos candidatos têm a mesma chave no capítulo, com teto em `kQuoteCandidateLimit`;
    - `progression` é o deslocamento do escolhido dividido por `text.text.length`.
  - `const int kQuoteCandidateLimit = 64`.
  - **`List<QuoteMatch?> matchQuotes(ReadingText text, NormalizedText Function(bool folded) normalized, List<QuoteQuery> queries)`:** um por consulta, `null` sem candidato. `normalized(false)` é a normalização sem dobra; `normalized(true)` dobra caixa e acentos. É preguiçosa, para o worker usar o cache.
  - **`AnchorResolution pickResolution(TextAnchor anchor, List<(int spine, QuoteMatch match)> found, {int? hintSpine})`.**

**Algoritmo do `matchQuotes`**, por consulta:
1. Com `start`/`end`: `clampToChapter` e `text.textBetween`. Se `normalizeQuote` dele (sem dobra) é igual a `normalizeQuote(quote.exact)`, o resultado é `QuoteMatch(exact: true, score: 0, ties: 1, ...)` com as posições cortadas. Uma exceção aqui (nó inexistente) conta como "não confere".
2. Senão, casar o `exact` normalizado sem dobra no `normalized(false)` com `indexOf` em laço. Descartar o casamento seguido de marca combinante, como no `searchChapter`. Sem nenhum, repetir com `normalized(true)`, que marca `folded: true`.
3. Pontuar cada candidato:

```text
score = sufixoComum(prefixoNormalizado, haystack[..at])   // de trás para frente,
      + prefixoComum(sufixoNormalizado, haystack[after..]) // um ' ' de borda no haystack é pulado
```

4. Escolher a maior `score`, com `ties` = quantos a empatam (com teto). Entre os empatados, fica o de `progression` mais perto de `query.progression`; sem dica, o primeiro do texto. As posições vêm de `positionAt(originalStart)`/`endPositionAt(originalEnd)`, como no `searchChapter`. Ao passar de `kQuoteCandidateLimit`, a contagem para; o melhor continua sendo procurado entre os já vistos.

**`pickResolution` (D8):**
- algum `exact` → `exact`;
- senão, a chave de cada `QuoteMatch` é `(score, !folded)`, lexicográfica e maior vence;
- empates na chave máxima somam `ties`: 1 → `relocated`, mais que 1 → `ambiguous`, com o empatado mais perto da dica por `(|spine − hintSpine|, |progression − anchor.progression|)`;
- vazio → `notFound`.

- [ ] **Step 1: Testes que falham**
  - `'exact quando as posições conferem'` e `'não confere → busca'`: posições de uma edição em que o parágrafo mudou.
  - **`'único sem contexto → relocated'`:** citação única no capítulo, `pickResolution` → `relocated`.
  - **`'repetido sem contexto → ambiguous, o mais perto da dica'`:** `gato` 2× no capítulo e `progression` perto da segunda; o resultado é `ambiguous` com as posições da segunda ocorrência.
  - `'prefixo desempata'`: `gato` 2×, `prefix: 'o '` só antes da primeira → `relocated` na primeira.
  - `'estrito vence dobrado na mesma pontuação'`: `Ação` e `acao` no texto, citação `Ação` → `folded: false`.
  - `'atravessa parágrafo e imagem'`: citação `um.\nComeço` e citação que cobre `<img/>` → casam.
  - `'teto de candidatos'`: `'a'` × 10 000 → `ties == kQuoteCandidateLimit`, `ambiguous`.
  - `'exceção na conferência conta como não confere'`: `start` com nó além do documento → cai na busca, sem lançar.
  - `'pickResolution: vazio → notFound; chave (score, estrito); dica por spine antes de progression'`.
- [ ] **Step 2:** rodar `flutter test test/features/reading/domain/quote_match_test.dart`. Esperado: FAIL.
- [ ] **Step 3:** implementar.
- [ ] **Step 4:** PASS, mais `flutter test test/architecture`.
- [ ] **Step 5: Commit** `feat(reading): casamento de citações por capítulo e escolha do candidato`

---

### Task 5: Worker — `QuoteRequest`, cache por modo e `ChapterSource.matchQuotes`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/reader/data/chapter_pipeline.dart`: `_TextEntry`, `_setNormalized`, `_clearNormalized`, `_evictNormalized`, `search`, e o `matchQuotes` novo;
  - `lib/src/features/reader/data/chapter_worker_protocol.dart`: `QuoteRequest`, `_run`;
  - `lib/src/features/reader/data/chapter_supervisor.dart`: `matchQuotes`, `_deliver`, `dispose`;
  - `lib/src/features/reader/domain/chapter_source.dart`;
  - `test/support/reader_fixture.dart` (`ProbeChapterSource.matchQuotes`).
- Test: `test/features/reader/data/chapter_source_contract.dart` (roda no isolate e em processo), `test/features/reader/data/chapter_pipeline_test.dart`

**Interfaces:**
- Consumes: `matchQuotes`, `QuoteQuery`, `QuoteMatch` (Task 4); `normalizeForQuote` (Task 2).
- Produces:
  - **`QuoteRequest`:** `final class QuoteRequest extends WorkerRequest { const QuoteRequest(this.spine, this.queries, this.token); }`. Só acrescenta ao `sealed` e ao `_run`.
  - **`ChapterQuoteResult`:** `final class ChapterQuoteResult { const ChapterQuoteResult({required this.spine, required this.token, required this.matches}); final List<QuoteMatch?> matches; }`, em `quote_match.dart`.
  - **`ChapterPipeline.matchQuotes(int spine, List<QuoteQuery> queries, {required int token})`:**
    - extrair do `search` atual o helper `Future<ChapterReading> _readingFor(int spine)`: o texto do cache, ou montado e oferecido ao cache;
    - extrair também `NormalizedText _normalizedFor(int spine, ChapterReading r, _NormKey key)`;
    - os dois métodos usam os dois helpers.
  - **Cache:**
    - `typedef _NormKey = (bool foldCase, bool foldDiacritics, bool quote)`;
    - `_TextEntry.normalized` vira `Map<_NormKey, NormalizedText>`, e `_normalizedOrder` vira `LinkedHashSet<(int, _NormKey)>`;
    - a política de teto fica como está: saem antes os de outra chave, do mais antigo ao mais novo, e se ainda não cabe, o novo não entra.
  - **`ChapterSource.matchQuotes`:** `Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine)`.
    - Um `QuoteRequest` por spine, em `background`, à frente dos `StatsRequest` (`aheadOf`, como a busca).
    - Emite **em ordem de chegada**.
    - Capítulo ilegível, ou pedido perdido numa queda não fatal → resultado com `matches` todos `null`. Falha fatal ou `dispose` → `addError` e fecha.
    - Cancelar a assinatura tira da fila os pedidos do `token`, e a resposta em voo é descartada (`_liveQuotes`, como `_liveSearches`).

- [ ] **Step 1: Testes que falham**
  - **Contrato** (livro de 3 capítulos):
    - `matchQuotes({0: [q0], 2: [q2a, q2b]})` emite 2 resultados com `matches.length` 1 e 2 e fecha;
    - uma citação que atravessa parágrafos é achada.
  - **`target` durante o lote:**
    - 30 capítulos × 20 citações na fila, depois `chapter(5)`;
    - no `onSendForTest`, no máximo 1 `QuoteRequest` entre o `_submit` e o envio do `chapter(5)`;
    - `ChapterTiming.priority == target`.
  - **Cancelamento:** cancelar depois do primeiro resultado → `queuedRequests == 0`, nada emitido depois.
  - **Queda:** `crashForTest(duringRequest: true)` no spine 1 → resultado do spine 1 com `null`s, e os outros chegam.
  - **Busca e lote ao mesmo tempo:** `search('acao')` e `matchQuotes` em paralelo → a busca emite os mesmos casamentos que sozinha, em ordem de spine.
  - **Cache (pipeline):**
    - `search` → `matchQuotes` → `search` no mesmo capítulo: `debugNormalizations` cresce 2 e não 3. Hoje a segunda busca refaria, porque só a última dobra fica guardada.
    - Regressão do teto: com `textCacheBytes` pequeno, os testes I1 atuais passam sem mudar.
- [ ] **Step 2:** rodar `flutter test test/features/reader/data`. Esperado: FAIL (`matchQuotes` não é membro de `ChapterSource`).
- [ ] **Step 3:** implementar.
- [ ] **Step 4:** PASS em `flutter test test/features/reader/data test/features/reader/presentation/search_test.dart`.
- [ ] **Step 5: Commit** `feat(reader): pedido de citações por capítulo no worker e cache de normalizado por modo`

---

### Task 6: `anchorBetween`, `positionAfter` e o aviso do `textBetween`

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reader/presentation/galley_controller.dart` (`textBetween`/`_textBetween`, e os métodos novos)
- Modify: `test/api/public_usage_test.dart`, `tool/api_surface/test/public_docs_reader_test.dart`
- Test: `test/features/reader/presentation/anchors_test.dart` (novo), `test/features/reader/presentation/highlights_test.dart` (regressão do `textBetween`)

**Interfaces:**
- Consumes: `TextAnchor`, `TextQuote` (Task 3); `ReadingCache.get`, `clampToChapter`, `normalizeElementOffset`.
- Produces:
  - **`Future<TextAnchor> anchorBetween(DocumentPosition start, DocumentPosition end)`:**
    - pontas em qualquer ordem;
    - o fim é cortado no capítulo do início (D2);
    - `quote.exact` = `textBetween` do intervalo cortado;
    - `prefix`/`suffix` = até `kAnchorContext` unidades do capítulo antes e depois, sem U+FFFC e sem partir par substituto (D3);
    - `progression = offsetOf(start) / text.length`;
    - `href` = o do item do spine;
    - as posições devolvidas levam `href`;
    - capítulo fora do spine → `ArgumentError`; intervalo sem texto → `ArgumentError` (D5); livro fechado → `BookClosedException`.
  - **`Future<DocumentPosition> positionAfter(DocumentPosition start, int length)`:**
    - conta como em D6, a partir do ponto visível de `start` (`clampToChapter`);
    - atravessa capítulos pedindo o texto do seguinte ao `ReadingCache`;
    - devolve `endPositionAt`;
    - no fim do livro, devolve o `text.end` do último capítulo;
    - `length < 0` → `ArgumentError`; `length == 0` → o próprio ponto visível; livro fechado → `BookClosedException`.
  - **`textBetween`:** com `clampToChapter(...).adjusted`, emite `DiagnosticCodes.readingPositionOutOfText` (`warning`, uma vez por chamada), como o `select`. A doc passa a dizer isso.

- [ ] **Step 1: Testes que falham**
  - **`textBetween` (defeito, falha antes):** com `start` num `display: none`, o diagnóstico `reading.positionOutOfText` sai uma vez. Regressão: os testes atuais de `textBetween` (`(br, 1)`, capítulos diferentes, livro fechado) passam sem mudar.
  - **`anchorBetween`:**
    - `'anchorBetween.quote.exact == textBetween'`;
    - `'contexto de 32 sem atravessar o capítulo'`: no início do capítulo, `prefix == ''`;
    - `'progression e href preenchidos'`;
    - `'fim em outro capítulo é cortado no capítulo do início'`;
    - `'intervalo vazio lança ArgumentError'`;
    - `'livro fechado no meio → BookClosedException'`.
  - **`positionAfter`:**
    - `'dentro do capítulo, textBetween(start, positionAfter(start, n)).length == n'`, em texto sem imagem;
    - `'atravessa parágrafos'`;
    - `'atravessa capítulos, fronteira vale 0'`;
    - `'para no fim do livro'`;
    - `'imagem (U+FFFC) não conta'`;
    - `'fim logo depois de quebra de bloco cai no início do bloco seguinte'` (o caso de exceção do D6);
    - `'length negativo lança'`.
  - `public_usage_test`: chamadas de `anchorBetween` e `positionAfter`.
- [ ] **Step 2:** rodar `flutter test test/features/reader/presentation/anchors_test.dart test/features/reader/presentation/highlights_test.dart`. Esperado: FAIL.
- [ ] **Step 3:** implementar.
- [ ] **Step 4:** PASS, mais `test/api` e `(cd tool/api_surface && dart test)`.
- [ ] **Step 5: Commit** `feat(reader): anchorBetween, positionAfter e aviso de corte no textBetween`

---

### Task 7: `resolveAnchor`/`resolveAnchors` e os critérios de aceite

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reader/presentation/anchors/anchor_resolver.dart`
- Modify: `lib/src/features/reader/presentation/galley_controller.dart`, `test/api/public_usage_test.dart`, `tool/api_surface/test/public_docs_reader_test.dart`
- Test: `test/features/reader/presentation/anchors_test.dart`

**Interfaces:**
- Consumes: `ChapterSource.matchQuotes` (Task 5); `pickResolution`, `QuoteQuery` (Task 4); `positionAfter`, `anchorBetween` (Task 6).
- Produces:
  - **`Stream<AnchorResolution> resolveAnchorsWith({required ChapterSource source, required List<String> spineHrefs, required Iterable<TextAnchor> anchors, required Future<void> closed})`**, interno.
    - **Dica de cada âncora:** o índice de `href` em `spineHrefs`, se achado; senão `spineIndex`, se está no intervalo; senão nenhuma.
    - **Etapas:**
      - **A:** `{dica}`, com `QuoteQuery.start/end` só se `anchor.start?.spineIndex == dica`;
      - **B:** `[dica − 2, dica + 2] \ {dica}`, no intervalo;
      - **C:** os capítulos restantes.

      Sem dica, só C com o livro todo.
    - Em cada etapa, as âncoras pendentes viram **um** `matchQuotes` com todos os capítulos da etapa.
    - Uma âncora sai assim que a etapa dela devolve algum `QuoteMatch` (`pickResolution`), ou `notFound` depois de C.
    - As posições saem com o `href` do item.
    - O fluxo fecha depois da última âncora.
    - Livro fechado ou erro fatal → `addError(BookClosedException)` e fecha; cancelar a assinatura cancela o `matchQuotes` em curso.
  - **No controller:**
    - `resolveAnchors` → sem livro ou com controller descartado, `Stream.error(const BookClosedException())`;
    - `resolveAnchor(a)` = `resolveAnchors([a]).first`.
  - **Dartdoc:** as quatro regras do spec, a ordem das etapas e que a ordem de chegada não é a da entrada (use `AnchorResolution.anchor`).

- [ ] **Step 1: Testes que falham** (livro sintético de 6 capítulos; uma segunda edição com um parágrafo inserido no capítulo 2)
  - `'mesma edição → exact'`.
  - `'parágrafo inserido antes → relocated com as posições certas'`: o `textBetween` das posições devolvidas == `exact`.
  - `'{spineIndex ± 1, trecho} → relocated'` (etapa B).
  - `'trecho inexistente → notFound'`.
  - **Critério de aceite: `'fromQuote único → relocated'`:** `resolveAnchor(TextAnchor.fromQuote(TextQuote(trechoÚnico), spineIndex: 2))` dá `relocated`.
  - **Critério de aceite: `'repetido sem contexto → ambiguous'`:** `fromQuote(TextQuote('gato'))` com `gato` em dois capítulos dá `ambiguous`, e `start` é o do mais perto da dica.
  - **Critério de aceite: `'prefixo de 160 + positionAfter(start, 400) atravessa parágrafos'`:**
    - um capítulo com parágrafos de ~150 caracteres;
    - `fromQuote(TextQuote(texto.substring(0, 160)), spineIndex: 1)` → `r.start != null`;
    - `end = await positionAfter(r.start!, 400)`;
    - `(await textBetween(r.start!, end)).length == 400`, e o trecho contém `'\n'`;
    - `anchorBetween(r.start!, end).quote.exact.length == 400`.
  - `'tolerância'`, um caso por linha, cada um `relocated` ou `exact` conforme as posições:
    - brancos a mais na citação;
    - NFD × NFC;
    - U+00AD;
    - caixa e acentos (`relocated`, dobrado).
  - **Review Focus 1:** `href` renomeado e `spineIndex: 99` → busca no livro todo, `relocated`.
  - **Review Focus 3:** `close()` no meio de 200 âncoras → o fluxo dá erro `BookClosedException` e fecha, e o `ProbeChapterSource` não tem `QuoteRequest` na fila.
  - **Review Focus 5:** a edição nova esconde o nó salvo (`display: none`) → `relocated`, sem `reading.positionOutOfText`.
  - `'lote: 500 âncoras sobre 6 capítulos → no máximo 6 QuoteRequest por etapa'`, contados no `ProbeChapterSource`.
  - `'cancelar a assinatura tira os pedidos da fila'`.
- [ ] **Step 2:** rodar `flutter test test/features/reader/presentation/anchors_test.dart`. Esperado: FAIL.
- [ ] **Step 3:** implementar.
- [ ] **Step 4:** PASS, mais `flutter test test/features/reader test/api` e `(cd tool/api_surface && dart test)`.
- [ ] **Step 5: Commit** `feat(reader): resolveAnchor e resolveAnchors com re-ancoragem por etapas`

---

### Task 8: Benchmark do lote e orçamento do raiz

**Modelo sugerido:** sonnet

**Files:**
- Modify: `benchmark/lib/src/suites/reading_suites.dart` e o registro das suítes; `benchmark/README.md` (tabela de suítes)
- Test: `benchmark/test/` (o teste de registro de suítes, se existir); `test/features/reader/presentation/anchors_test.dart`

**Interfaces:**
- Consumes: `matchQuotes`, `normalizeForQuote` (Tasks 2 e 4); `_searchBook()` da suíte de busca.

- [ ] **Step 1:** criar a `PreparedBench('reading/quote-match')`:
  - 500 `QuoteQuery` de 80 unidades tiradas do livro de busca (`kSearchChapters` × `kReadingLargeBytes`), metade com prefixo e sufixo e 10% inexistentes;
  - `matchQuotes` por capítulo, com o normalizado preparado fora da medição.

  Teste de registro: a suíte aparece na lista.
- [ ] **Step 2: Teste de quadro no raiz** (`anchors_test.dart`): `resolveAnchors` de 500 âncoras com o `FakeFrameDriver`/`scheduler_rig`, e nenhum quadro do raiz acima de 16 ms durante o lote (Review Focus 2).
- [ ] **Step 3:** em `benchmark/`, rodar `dart run tool/bench.dart local --out qm.json --report qm.md` e anotar `reading/quote-match` por capítulo. Alvo: um capítulo < 16 ms, porque é o que um `target` pode esperar. Acima disso, parar e reportar, sem otimizar sem plano.
- [ ] **Step 4:** PASS em `flutter test test/features/reader/presentation/anchors_test.dart` e `(cd benchmark && dart test)`.
- [ ] **Step 5: Commit** `bench(reading): reading/quote-match e orçamento de quadro do lote`

---

### Task 9: Docs, emenda do spec, CHANGELOG, PENDENCIAS e fechamento do PR 1

**Modelo sugerido:** sonnet (docs); o fechamento roda comandos

**Files:**
- Modify:
  - `doc/en/selection-highlights-notes.md` e `doc/pt-BR/selection-highlights-notes.md`. Uma seção "Re-anchoring highlights" / "Re-ancorar marcações" substitui o `stillMatches`. Cobre: gravar `anchorBetween(...).toJson()`, `resolveAnchors` na abertura e o que fazer com cada status. Uma subseção "Migrating offset-based highlights" traz o fluxo do spec (`fromQuote` + `positionAfter` + `anchorBetween`) e a ressalva de deslocamento em trecho longo.
  - `doc/snippets/selection_highlights_notes.dart`: tirar `#check`, criar `#reanchor` e `#migrate`.
  - `doc/en/reading-position.md` e `doc/pt-BR/reading-position.md`: um parágrafo com link para a citação, para quem precisa sobreviver a uma edição nova.
  - Dartdoc de `Highlight` (`lib/src/features/reading/domain/highlight.dart`): início e fim no mesmo item do spine (o fim é cortado) e `id` únicos (PENDENCIAS T11).
  - `CHANGELOG.md`, em `## 0.2.0`: `TextQuote`, `TextAnchor`, `AnchorStatus`, `AnchorResolution`, `anchorBetween`, `resolveAnchor`, `resolveAnchors`, `positionAfter`; `textBetween` avisa o corte; `DocumentPosition.fromJson` rejeita `v` não inteiro.
  - `docs/PENDENCIAS.md`:
    - tirar :517-518 (`fromJson`), T11 (doc de `Highlight`) e T12 (`textBetween` em silêncio);
    - acrescentar "casar citação longa por início e fim (#18, fora do escopo)" e "`kana` NFD só casa com acentos dobrados";
    - trazer o item 11 de "Ideias pós-beta" da `bench/comparativo` com "parcial: âncoras por citação (#18 PR 1); interop no PR 2".
  - `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md`: no §8.4 e no §12 item 7, a nota **[U 2026-12-10]** "revertido pela #18: o motor relocaliza (`resolveAnchor`); `textBetween` continua para ler o trecho".
- Test: `test/docs/snippets_test.dart`, `test/docs/docs_parity_test.dart`, `tool/docs_check` (o que o CI já roda)

- [ ] **Step 1:** escrever docs e snippets. Rodar `flutter test test/docs`. Esperado: PASS; a paridade EN/pt-BR acusa se faltar um lado.
- [ ] **Step 2: Suíte inteira.** Rodar `dart format --output=none --set-exit-if-changed .`, `flutter analyze --fatal-infos`, `flutter test --exclude-tags heavy,golden` e `(cd tool/api_surface && dart test)`. Esperado: tudo verde.
- [ ] **Step 3: Gates** (em `benchmark/`):
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD --out instr.json --report instr.md` → nenhuma regressão > 0,5%;
  - `dart run tool/bench.dart ab --base origin/main --head HEAD --out ab.json` → nenhuma ≥ 5%;
  - `dart run tool/bench.dart size --out size.json` → anotar o delta AOT (estimativa: +8 a 15 KB).

  Regressão vai para o relatório. O rótulo `perf-regression-accepted` só entra com aprovação do usuário.
- [ ] **Step 4: Commit** `docs: re-ancoragem de marcações, emenda do SP7 §8.4 e pendências da #18`
- [ ] **Step 5: PR 1, só com OK do usuário.**
  - `git push -u origin feat/ancoras-texto`;
  - `gh pr create`, com título `feat: âncoras por texto e re-ancoragem (#18, parte 1)`;
  - corpo curto: problema (a migração do readlivra não consegue relocalizar marcações), mudança (a API da lista acima), testes (os critérios de aceite), números dos gates e `Refs #18`. Sem `Fixes`: a Parte 2 fecha a issue.

---

# Parte 2 — Interop Readium Locator e Web Annotation (PR `feat/ancoras-interop`)

Começa de uma branch nova a partir da `main` com o PR 1 mergeado. Nada aqui toca o worker nem o layout.

### Task 10: `toReadiumLocator`/`fromReadiumLocator`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/reading/domain/anchor_interop.dart` (funções puras), ligado aos membros do `TextAnchor` em `text_anchor.dart`
- Modify: `tool/api_surface/test/public_surface_test.dart`, `tool/api_surface/test/public_docs_reading_test.dart`, `test/api/public_usage_test.dart`
- Test: `test/features/reading/domain/anchor_interop_test.dart`

**Interfaces:**
- Consumes: `TextAnchor`, `TextQuote` (Task 3).
- Produces (os quatro membros `@experimental`, de `package:meta`):
  - **`Map<String, Object?> toReadiumLocator({String type = 'application/xhtml+xml', String? title, double? totalProgression})`:**
    - `{'href': href, 'type': type, 'title'?: title, 'locations': {'progression'?: progression, 'totalProgression'?: totalProgression}, 'text': {'before': prefix, 'highlight': exact, 'after': suffix}}`;
    - as chaves opcionais nulas são omitidas;
    - `href == null` → `StateError`.
  - **`static TextAnchor fromReadiumLocator(Object? json)`:**
    - `TextAnchor.fromQuote(TextQuote(text.highlight, prefix: text.before ?? '', suffix: text.after ?? ''), href: href, progression: locations.progression)`;
    - `totalProgression`, `position`, `cssSelector`, `partialCfi` e `domRange` são ignorados;
    - `href` ausente, `text.highlight` ausente ou vazio, e `progression` fora de `[0, 1]` → `InvalidPositionException` (D7).

- [ ] **Step 1: Testes que falham**
  - `'Locator de exemplo do Readium → TextAnchor'`: fixture literal com o exemplo da especificação Readium Locator (`href`, `type`, `locations.progression`, `text.before/highlight/after`).
  - `'ida e volta'`: `fromReadiumLocator(a.toReadiumLocator())` tem o mesmo `quote`, `href` e `progression`, e não tem posições.
  - `'campos desconhecidos são ignorados'` e `'rejeita sem href, sem highlight, progression 2'`.
  - `'toReadiumLocator sem href lança StateError'`.
  - Superfície e doc: os dois membros, e a anotação `@experimental` conferida no `public_docs_reading_test`.
- [ ] **Step 2:** rodar `flutter test test/features/reading/domain/anchor_interop_test.dart`. Esperado: FAIL.
- [ ] **Step 3:** implementar.
- [ ] **Step 4:** PASS, mais `test/api` e `(cd tool/api_surface && dart test)`.
- [ ] **Step 5: Commit** `feat(reading): Locator do Readium para TextAnchor e volta (@experimental)`

---

### Task 11: `toWebAnnotationTarget`/`fromWebAnnotationTarget`

**Modelo sugerido:** opus

**Files:**
- Modify: `lib/src/features/reading/domain/anchor_interop.dart`, `text_anchor.dart`; superfície, doc e uso público como na Task 10
- Test: `test/features/reading/domain/anchor_interop_test.dart`

**Interfaces:**
- Produces (`@experimental`):
  - **`Map<String, Object?> toWebAnnotationTarget({required String source})`:**
    - `{'source': source, 'selector': {'type': 'TextQuoteSelector', 'exact': exact, 'prefix'?: prefix, 'suffix'?: suffix}}`;
    - os vazios são omitidos;
    - **sem `TextPositionSelector`**: o W3C o define sobre o texto do DOM, e o deslocamento do texto de leitura é outro.
  - **`static TextAnchor fromWebAnnotationTarget(Object? json)`:**
    - `selector` pode ser objeto ou lista; vale o primeiro `TextQuoteSelector`, e os outros tipos são ignorados;
    - `refinedBy` é ignorado;
    - o `source` não vira `href`, porque é a IRI do recurso e o mapeamento é do app; a âncora sai sem dicas;
    - sem `TextQuoteSelector`, ou com `exact` vazio → `InvalidPositionException`.

- [ ] **Step 1: Testes que falham**
  - `'exemplo do W3C Web Annotation Data Model §4.2.4'` (fixture literal) → `quote` certo.
  - `'selector em lista com TextPositionSelector antes'` → usa o `TextQuoteSelector`.
  - `'ida e volta'`.
  - `'sem TextQuoteSelector lança'`.
  - `'toWebAnnotationTarget não emite TextPositionSelector nem chaves vazias'`.
- [ ] **Step 2:** FAIL. **Step 3:** implementar. **Step 4:** PASS (os mesmos comandos da Task 10).
- [ ] **Step 5: Commit** `feat(reading): alvo de Web Annotation (TextQuoteSelector) para TextAnchor e volta (@experimental)`

---

### Task 12: Docs, PENDENCIAS e fechamento do PR 2

**Modelo sugerido:** sonnet

**Files:**
- Modify:
  - `doc/en/selection-highlights-notes.md` e `doc/pt-BR/...`: a subseção "Exchanging highlights with other readers" / "Trocar marcações com outros leitores", com o snippet `#interop` em `doc/snippets/selection_highlights_notes.dart`; o aviso `@experimental` e o fato de o Locator importado sair sem posições (passar por `resolveAnchor`).
  - `doc/en/stability.md` e `doc/pt-BR/stability.md`: as quatro conversões na lista `@experimental`, ao lado de `PageOverlay`/`PageGeometry`.
  - `CHANGELOG.md`, em `## 0.2.0`: a linha das conversões, marcada experimental.
  - `docs/PENDENCIAS.md`:
    - o item 11 de "Ideias pós-beta" é marcado feito;
    - o item do CFI (:519-521) passa a dizer: "interop pelo TextQuote/Locator (#18); conversor CFI continua **não agora**";
    - a nova pendência: "provar as conversões contra um export real (Thorium/Readium) antes de tirar o `@experimental`".

- [ ] **Step 1:** docs e snippet. Rodar `flutter test test/docs`. Esperado: PASS.
- [ ] **Step 2: Suíte:** `dart format --output=none --set-exit-if-changed .`, `flutter analyze --fatal-infos`, `flutter test --exclude-tags heavy,golden` e `(cd tool/api_surface && dart test)`. Esperado: verde. O PR não toca leitura em execução nem worker; os gates do bench-pr rodam no CI, e uma regressão neles é investigada antes do merge.
- [ ] **Step 3: Commit** `docs: interop Readium/Web Annotation (@experimental) e pendências`
- [ ] **Step 4: PR 2, só com OK do usuário.**
  - `git push -u origin feat/ancoras-interop`;
  - `gh pr create`, com título `feat: Locator Readium e Web Annotation para TextAnchor (#18, parte 2)`;
  - corpo curto: problema, mudança, testes e `Fixes #18`.
