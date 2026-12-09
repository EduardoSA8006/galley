# Galley — Metadados do livro (beta 0.1.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Entregar metadados tipados e sem perdas na superfície estável da 0.1.0:
- modelo reformulado (abordagem B) com dados crus + vistas recalculadas, `==`/`hashCode` e JSON `v: 1`;
- capa achada sempre que existe e nunca a errada (`EpubCover`, `readCover()`);
- leitura barata para a estante (`EpubBook.readInfo`), tolerante a DRM;
- benchmarks novos sem regressão na abertura.

**Architecture:** Tudo em `lib/src/features/container/`.
- **`domain/models/`:** um arquivo por tipo público (§8.1). Cada construtor recebe só os dados crus e calcula as vistas na hora; a sinopse em texto é preguiçosa.
- **`domain/metadata/`** (Dart puro, sem I/O): normalizações que as vistas usam (idioma, W3CDTF, identificador/ISBN, reconciliação de série, sinopse em texto).
- **`domain/json/`:** codificador e decodificador JSON, fora dos modelos; os modelos delegam.
- **`data/parsers/`:** o `opf_metadata_parser.dart` reescrito; o `opf_parser.dart` deixa de achar a capa e passa a guardar o `guide`.
- **`data/cover/`:** farejo de imagem, leitura da página de capa e o resolvedor da cascata (§9), com o teto de páginas XHTML.
- **`domain/epub_book.dart`:** `_readPackage` comum à abertura e ao `readInfo` (modo tolerante a DRM), resolução da capa no `_load`, `readCover()`, `info`, `readInfo`/`readInfoFromBytes`.

**Tech Stack:** Dart 3.13 / Flutter ≥ 3.47. Runtime só com `xml` (^6.5) e `meta`. Testes com `flutter_test`. Benchmark Dart puro em `benchmark/`. Exemplo com `flutter_riverpod` 3 e `go_router`.

**Spec:** `docs/superpowers/specs/2026-12-08-galley-metadados-design.md` (aprovado). Insumos fora do git: `.superpowers/metadados/2026-12-08-auditoria.md` e `2026-12-08-capa-pesquisa.md` (na raiz do repositório principal).
- Decisões [U] são inegociáveis; [R] do spec valem.
- O que o §15 deixa a quem implementa, ou o que a arquitetura força: **(decisão do plano)**, listadas abaixo.
- Modelo de formato: `docs/superpowers/plans/2026-12-03-galley-sp7b-busca-tts.md`.

**Decisões do plano:**
- **D1. Camadas.** O `test/architecture/layering_test.dart` proíbe `domain/` → `data/` (a única exceção é o `epub_book.dart`). Como as vistas são recalculadas no construtor do modelo e no `fromJson` (§10), as normalizações (§8.1: `language_tag`, `w3cdtf`, `isbn`, `html_to_text`) moram em `domain/metadata/`, e o JSON em `domain/json/`, não em `data/`. O parser em `data/` importa essas funções; a separação "JSON fora dos modelos" do §8.1 continua.
- **D2. `==`/`hashCode`** comparam só os campos crus (os que vão para o JSON); as vistas são função deles. O `EpubInfo` ignora `diagnostics` e `coverImage` no `==`, o que garante `fromJson(toJson(x)) == x`. O `EpubCoverImage` compara os bytes.
- **D3. `EpubDate.precision` é anulável:** `null` se e só se `value == null` (data inválida ou sentinela). Assim não se inventa uma precisão para lixo.
- **D4. JSON.**
  - As chaves de fio são os nomes dos campos crus como estão no §8.2, escritos à mão no codificador.
  - Os nomes de fio dos enums são os nomes dos valores como estão no spec (`epub3AndCalibre`, `coverPage`, `prePaginated`…), mapeados por `switch`, nunca `.name`.
  - `v` é obrigatório na raiz e proibido no aninhado. Valor de enum desconhecido → `FormatException`.
  - `EpubCoverImage` **não** tem JSON (bytes são do app, §10). O `EpubSeries` (vista) tem JSON próprio, mas ele nunca entra no JSON do `EpubMetadata`.
- **D5. `rawScheme`:**
  - o `opf:scheme` como escrito;
  - senão, o valor do refinamento `identifier-type`, prefixado por `<scheme do refinamento>:` quando ele tiver `scheme` (ex.: `onix:codelist5:15`).
- **D6. Idiomas:**
  - tabelas ISO escritas à mão (`language_tables.dart`, `const`), sem gerador em `tool/`;
  - `languages` sem repetidos depois de normalizar (a ordem fica);
  - `und` é inválido.
- **D7. Sentinela de data:** a data cuja parte de data começa com `0101-01-01` vira `value: null` e `opf.dateInvalid`.
- **D8. Alvo de `refines`:** qualquer `id` do documento de pacote inteiro, não só do `<metadata>` (overlays de mídia refinam itens do manifest).
- **D9. OPF cifrado no `readInfo`:** OPF ilegível por cifra → `MissingPackageDocumentException`. Assim `DrmProtectedException` nunca escapa do `readInfo` (risco 6).
- **D10. Mistura do `container/shelf-300`:**
  - os 11 livros `hm/*` macro (sem capa declarada);
  - um livro com `cover-image`;
  - um com `META-INF/rights.xml`;

  em rodízio até 300 leituras.

## Global Constraints

- **Desempenho:** `readInfo` dominado pelo diretório central do zip e pelo OPF. Custo extra de capa **zero** para quem declara. Na abertura (`open` e `readInfo` sem `withCover`), **no máximo UM XHTML ≤ 64 KiB** no pior caso. `readCover()` e `readInfo(withCover: true)` vão, sob demanda, até **3 páginas XHTML no total** (cada uma ≤ 64 KiB) e param no primeiro candidato válido.
- **Sem regressão na abertura** (`container/open-*`): gates `instructions` (> 0,5%) e `ab` (≥ 5%) contra a `main`. Regressão só com o rótulo `perf-regression-accepted`, por decisão do usuário. Nenhuma task aplica o rótulo; a regressão vai para o relatório.
- **Branch:** `feat/metadados`, saída da `main`; gates contra a `main`. `.superpowers/metadados/` fica fora do git.
- **Arquitetura:**
  - feature-first + core + shared, `domain`/`data` em `features/container/`;
  - Dart puro (o container não importa Flutter);
  - o `test/architecture/layering_test.dart` vale para todo arquivo novo.
- **API pública** só por `lib/galley.dart`, guardada pelo `tool/api_surface/test/public_surface_test.dart`. Entradas `static Future` (`open`/`fromBytes`/`fromSource`), `read*` para I/O, prefixo `Epub*` **[U]**.
- **Só `GalleyException` escapa** das entradas do livro. A exceção documentada é o `fromJson`, que lança `FormatException`.
- **Dependências:** `xml` e `meta`, nenhuma nova (nem gerador de código, ICU ou pacote de imagem). `package:collection` não é dependência direta: igualdade profunda por helper interno em `core/equality/`.
- **Regra de nulos [R]:** o que o OPF repete é lista nunca nula; o que é único é escalar anulável; conveniências de lista nunca são nulas.
- Todos os modelos públicos de metadados: `@immutable`, listas e mapas não modificáveis, `==`/`hashCode` profundos, `toString` legível, `toJson`/`fromJson` (salvo D4).
- **Anti-objetivos (§4):**
  - heurística que troca a capa declarada;
  - XHTML devolvido como capa;
  - "maior imagem" ou "primeira imagem do livro" como regra;
  - página de título (`title-page`/`epub:type="titlepage"`) como capa;
  - renderizar HTML;
  - exceção por metadado inconsistente (o recuperável vira `Diagnostic`).
- **JSON:**
  - `v: 1` congelado na 0.1.0;
  - nulos e listas vazias omitidos;
  - `fromJson` ignora chave desconhecida;
  - `v` maior, tipo errado ou campo obrigatório ausente → `FormatException`.
- **Diagnósticos:** códigos camelCase no `DiagnosticCodes`. Severidade info, salvo `opf.languageInvalid` (warning). `location` = caminho do OPF ou do recurso.
- **Convenções:**
  - comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português;
  - `dart format --output=none --set-exit-if-changed .`, `flutter analyze --fatal-infos` e `flutter test --exclude-tags heavy,golden` verdes em todo commit;
  - cada task que exporta símbolo ou membro público atualiza, na mesma task, o `_required` do teste de superfície e o `test/api/public_usage_test.dart`;
  - `README.md`, `benchmark/README.md` e `docs/PENDENCIAS.md` só na Task 14; as outras põem o texto no relatório;
  - fixtures sintéticas reproduzem só a **estrutura** dos livros reais, sem o texto deles.

## Review Focus

1. **JSON vindo de banco ou de `jsonDecode`.** Casos:
   - `Map<String, dynamic>` e `List<dynamic>` no lugar dos tipos exatos;
   - `displaySeq` como `2.0`;
   - campo de lista com uma `String`;
   - `attributes` com valor numérico.

   Esperado: decodifica o que é válido; o resto é `FormatException`, nunca `TypeError` nem `CastError`. (Task 8.)
2. **`refines` que não aponta para metadado.** Casos:
   - `media:duration` refinando item do manifest;
   - `id` repetido no `<metadata>`;
   - `refines` sem `#`;
   - mil `<meta>` com o mesmo alvo.

   Esperado: nenhum `opf.refinesTargetMissing` para alvo existente no pacote; um só por alvo órfão; todos os valores guardados. (Task 7.)
3. **Imagem de capa hostil.** Casos:
   - entrada acima dos `ZipLimits`;
   - entrada corrompida (CRC);
   - livro fechado no meio do `readCover()`;
   - cifrada no `encryption.xml` com o livro aberto.

   Esperado: `readCover()` passa ao próximo candidato ou devolve `null` com `cover.unreadable`. Só o fechamento vira `BookClosedException`. `readInfo(withCover: true)` nunca lança por isso. (Tasks 9 e 11.)
4. **Caminho da imagem que só bate de outro jeito.** Casos:
   - `src` com outra caixa que a do zip;
   - imagem no zip mas fora do manifest;
   - `src` com `%20` e arquivo com espaço literal;
   - `src` com `#frag` ou `?query`.

   Esperado: capa achada (com `resource.caseMismatch` quando for o caso); o farejo decide o tipo. (Task 9.)
5. **Sinopse patológica.** Casos:
   - `<script>` com `</p>` dentro;
   - `<p>` não fechados;
   - entidades numéricas (`&#8217;`, `&#x2019;`);
   - aninhamento de 500 níveis;
   - 200 KiB de HTML.

   Esperado: texto sem marcação, sem exceção, em tempo linear. (Task 3.)

---

## Estrutura de arquivos

```
lib/src/core/equality/deep_equality.dart                 # (4)
lib/src/features/container/
  domain/metadata/language_tag.dart, language_tables.dart # (1)
  domain/metadata/w3cdtf.dart, identifier_view.dart       # (2)
  domain/metadata/description_text.dart                   # (3)
  domain/metadata/series_reconcile.dart                   # (4)
  domain/models/epub_title.dart, epub_contributor.dart, epub_identifier.dart,
    epub_date.dart, epub_series.dart, epub_subject.dart, epub_meta_entry.dart  # (2 enums, 4 classes, 8 JSON)
  domain/models/epub_metadata.dart                        # reformulado (7), JSON (8)
  domain/models/epub_cover.dart                           # (9)
  domain/models/epub_info.dart                            # (11)
  domain/json/metadata_json.dart                          # (8)
  domain/json/info_json.dart                              # (11)
  data/parsers/opf_metadata_parser.dart                   # reescrito (7)
  data/parsers/opf_parser.dart                            # meta (7), guide em vez de capa (9)
  data/cover/image_sniffer.dart, cover_page_scanner.dart  # (5)
  data/cover/cover_resolver.dart                          # (9)
  domain/epub_book.dart                                   # cover/readCover (9), readInfo/info (11)
test/support/metadata_fixtures.dart, recording_byte_source.dart   # (6)
```

Convenções de teste:
- EPUBs sintéticos com `buildEpub`/`opf3` de `test/support/epub_builder.dart`.
- Os casos reais vêm de `test/support/metadata_fixtures.dart` (Task 6).
- "FAIL" no Step 2 é falha de compilação (símbolo inexistente) ou de asserção.

---

### Task 1: Idiomas — normalização e validação BCP 47

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `lib/src/features/container/domain/metadata/language_tag.dart`, `lib/src/features/container/domain/metadata/language_tables.dart`
- Test: `test/features/container/domain/metadata/language_tag_test.dart`

**Interfaces:**
- Produces:
  - `String? normalizeLanguageTag(String raw)`: tag normalizada, ou `null` se inválida.
    - Trim; `_` → `-`.
    - Gramática do `langtag` do RFC 5646: language (2–3 letras + extlang), script (4 letras), region (2 letras ou 3 dígitos), variantes, extensões, `x-` privado.
    - Caixa BCP 47: language minúscula, script em `Title`, region maiúscula, o resto minúsculo.
    - Subtag primária de 2 letras precisa estar em `kIso639_1`. A de 3 letras é convertida por `kIso639_2To1` (bibliográfico e terminológico: `por`, `eng`, `jpn`, `fre`/`fra`, `ger`/`deu`, `chi`/`zho`…) quando houver equivalente; senão fica, se bem formada.
    - `und` → `null` (D6).
  - `List<String> languagesView(List<String> rawLanguages, String? packageLanguage)`:
    - as válidas normalizadas, sem repetidos, em ordem;
    - se nenhuma valer, `[normalizeLanguageTag(packageLanguage)]` quando este for válido;
    - senão `[]`.
  - `@visibleForTesting void debugSetLanguageTables({Set<String>? iso639_1, Map<String, String>? iso639_2To1})`: `null` volta às tabelas `const`. A Task 8 usa para o teste de recálculo.
  - `language_tables.dart`: `const Set<String> kIso639_1` (os 184 códigos) e `const Map<String, String> kIso639_2To1`, escritos à mão (D6).

- [ ] **Step 1: Testes que falham**
  - `pt_BR` → `pt-BR`; `pt-br` → `pt-BR`; `en-us` → `en-US`; `zh-hant-tw` → `zh-Hant-TW`.
  - `eng` → `en`; `por` → `pt`; `jpn` → `ja`; `pt` → `pt`; `es-419` → `es-419`; `x-klingon` → `null` (sem subtag primária); `haw` → `haw`.
  - Inválidos → `null`: `und`, `UND`, `Português`, `''`, `'  '`, `xx_YY`, `pt--BR`, `e`.
  - `languagesView(['Português'], 'pt-BR') == ['pt-BR']`; `languagesView(['en'], 'pt-BR') == ['en']`; `languagesView(['pt', 'por', 'pt-br'], null) == ['pt', 'pt-BR']`; `languagesView([], 'xx') == []`.
  - `debugSetLanguageTables(iso639_1: {...kIso639_1, 'xx'})` → `normalizeLanguageTag('xx') == 'xx'`; depois de `debugSetLanguageTables()`, volta a `null`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container/domain/metadata/language_tag_test.dart`).
- [ ] **Step 3:** Implementar. Sem `RegExp` por chamada: os padrões ficam em `final` de topo.
- [ ] **Step 4:** PASS (o mesmo comando e `flutter test test/architecture`).
- [ ] **Step 5: Commit** `feat(container): normalização e validação de idiomas BCP 47`

---

### Task 2: Datas W3CDTF e identificadores/ISBN

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `lib/src/features/container/domain/metadata/w3cdtf.dart`, `lib/src/features/container/domain/metadata/identifier_view.dart`, `lib/src/features/container/domain/models/epub_date.dart` (só o enum), `lib/src/features/container/domain/models/epub_identifier.dart` (só o enum)
- Test: `test/features/container/domain/metadata/w3cdtf_test.dart`, `test/features/container/domain/metadata/identifier_view_test.dart`

**Interfaces:**
- Produces:
  - Os enums públicos: `enum EpubDatePrecision { year, month, day, dateTime }` em `epub_date.dart`, e `enum EpubIdentifierScheme { isbn, uuid, doi, uri, calibre, amazon, other }` em `epub_identifier.dart`. As classes chegam na Task 4.
  - `typedef W3cdtf = ({DateTime value, EpubDatePrecision precision});` e `W3cdtf? parseW3cdtf(String raw)`.
    - Aceita `YYYY`, `YYYY-MM`, `YYYY-MM-DD` e `YYYY-MM-DDThh:mm[:ss[.f+]][Z|±hh:mm]`, com trim.
    - Sem fuso = UTC; `value` sempre UTC.
    - Mês ou dia fora da faixa → `null`. Sentinela `0101-01-01…` → `null` (D7).
  - `typedef IdentifierView = ({EpubIdentifierScheme scheme, String normalized, bool isValidIsbn, bool labeledIsbn});` e `IdentifierView identifierView(String value, String? rawScheme)`.
    - Ordem do §8.3: prefixo do valor (`urn:isbn:`, `isbn:`, `urn:uuid:`, `doi:`, `http(s):`, sem caixa) > `opf:scheme` sem caixa (`ISBN`, `UUID`, `URI`, `calibre`, `AMAZON`/`MOBI-ASIN`/`ASIN`) > código ONIX no `rawScheme` (`02`/`15` ISBN, `06` DOI; aceito puro ou como sufixo `:NN` de um prefixo com `onix`, D5).
    - Rótulo ISBN só vale com 10 ou 13 dígitos e dígito verificador válido (ISBN-10 aceita `X`). Senão, `labeledIsbn: true`, `isValidIsbn: false`, e o esquema é deduzido do valor: forma de UUID → `uuid`, senão `other`.
    - Sem rótulo: 13 dígitos válidos com 978/979 → `isbn`.
    - `normalized` = valor sem prefixo, com trim. ISBN só com dígitos, ISBN-10 convertido em ISBN-13. UUID em minúsculas.
  - `String? isbn13From(String raw)`: ISBN-13 normalizado ou `null` (usado pelo `identifierView`).

- [ ] **Step 1: Testes que falham**
  - **Datas:**
    - `2001` → `(DateTime.utc(2001), year)`; `2001-05` → `month`; `2001-05-03` → `day`;
    - `2001-05-03T10:20:30Z` e `2001-05-03T07:20:30-03:00` → o mesmo instante UTC, `dateTime`;
    - `2001-05-03T10:20` → UTC, `dateTime`;
    - `0101-01-01T00:00:00+00:00`, `2001-13-01`, `ontem`, `''` → `null`.
  - **ISBN-13:**
    - `978-85-359-0277-1` com `opf:scheme="ISBN"` → `isbn`, `normalized == '9788535902771'`, `isValidIsbn`;
    - `urn:isbn:9788535902771` sem rótulo → `isbn`;
    - `isbn:9788535902771` → `isbn`.
  - **ISBN-10:** `0-306-40615-2` com rótulo `isbn` → `normalized == '9780306406157'`; `080442957X` → válido.
  - **ONIX:** `9788535902771` com `rawScheme` `15` e com `onix:codelist5:15` → `isbn`; `10.1000/182` com `06` → `doi`.
  - **UUID marcado `15`:** `urn:uuid:6C1F0A52-3D4E-4B8A-9F27-0A1B2C3D4E5F` → `uuid`, `isValidIsbn: false`, `labeledIsbn: true`, `normalized` em minúsculas sem prefixo.
  - **Inválidos e sem rótulo:** `9788535902772` (dígito errado) com `ISBN` → `other`, `isValidIsbn: false`. `9788535902771` sem rótulo → `isbn`; `1234567890123` sem rótulo → `other`.
  - **Outros esquemas:** `calibre` → `calibre`; `MOBI-ASIN` → `amazon`; `http://www.gutenberg.org/1` com `URI` → `uri`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container/domain/metadata`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (o mesmo comando).
- [ ] **Step 5: Commit** `feat(container): datas W3CDTF e identificadores com ISBN validado`

---

### Task 3: Sinopse em texto (`descriptionToText`)

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/container/domain/metadata/description_text.dart`
- Test: `test/features/container/domain/metadata/description_text_test.dart`

**Interfaces:**
- Produces: `String? descriptionToText(String? description)`. Regras do §8.6, nesta ordem:
  - **Marcação.** "Tem marcação" = contém uma tag (`<letra`, `</letra` ou `<!`).
    - Com marcação, o texto vira fragmento: `XmlDocument.parse('<div>…</div>', entityMapping: XmlDefaultEntityMapping.html5())`.
    - Antes do parse, `<br>` e as outras vazias do HTML sem `/` ganham o `/`.
    - Se o parse falhar, entra a varredura por regex: tags removidas, blocos reconhecidos.
  - **Estrutura.**
    - Blocos `p`, `div`, `li`, `h1`–`h6`, `blockquote`, `section` → `\n\n` entre parágrafos.
    - `br` → `\n`; `script`/`style` somem.
    - Espaço colapsado dentro do parágrafo.
  - **Texto puro.** Linha em branco separa parágrafos; quebra simples vira espaço.
  - **Entidades.**
    - Entidades HTML literais (`&eacute;`, `&nbsp;`, numéricas) são decodificadas.
    - Com marcação, o que ainda for entidade depois do parse é decodificado **uma** vez mais (`&amp;amp;`).
  - **Saída.** Trim; vazio → `null`; nunca contém `<tag>`.

- [ ] **Step 1: Testes que falham** (entrada = o `description` já lido do OPF)
  - **Casos da auditoria §1.8:**
    - `Caf&eacute; &nbsp;x` → `Café x`;
    - `<p>Um.</p><p>Dois.</p>` → `Um.\n\nDois.`;
    - `<p>A &amp; B</p>` (o CDATA já lido) → `A & B`;
    - `<p>A &amp;amp; B</p>` (o HTML escapado do Calibre já lido) → `A & B`;
    - `Um.\n\nDois.` → `Um.\n\nDois.`;
    - `linha um\nlinha dois` → `linha um linha dois`.
  - **Quebras e remoções:** `<p>a<br>b</p>` → `a\nb`; `<ul><li>x</li><li>y</li></ul>` → `x\n\ny`; `<p>a</p><script>var p='</p>';</script>` → `a`.
  - **Malformado e entidades:**
    - `<p>Um<p>Dois</b>` (malformado, fallback) → `Um\n\nDois`;
    - `&#8217;` e `&#x2019;` → `’`.
  - **Vazios:** `null`, `''`, `'  '` e `<p> </p>` → `null`.
  - **Review Focus 5:**
    - `'<div>' * 500 + 'x' + '</div>' * 500` → `x`, sem `StackOverflowError`;
    - 200 KiB de `<p>texto &eacute;</p>` repetidos convertidos em < 200 ms (guarda de tempo, `Stopwatch`), sem marca `<` no resultado.
- [ ] **Step 2:** FAIL (`flutter test test/features/container/domain/metadata/description_text_test.dart`).
- [ ] **Step 3:** Implementar. Percurso iterativo (pilha explícita), não recursivo, por causa do aninhamento.
- [ ] **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(container): sinopse em texto a partir de HTML, escapado ou puro`

---

### Task 4: Modelos-folha, igualdade profunda e reconciliação de série

**Modelo sugerido:** opus

**Files:**
- Create:
  - `lib/src/core/equality/deep_equality.dart`;
  - `lib/src/features/container/domain/models/epub_title.dart`, `epub_contributor.dart`, `epub_series.dart`, `epub_subject.dart`, `epub_meta_entry.dart`;
  - `lib/src/features/container/domain/metadata/series_reconcile.dart`.
- Modify: `lib/src/features/container/domain/models/epub_date.dart`, `epub_identifier.dart` (as classes, ao lado dos enums da Task 2)
- Test:
  - `test/core/equality/deep_equality_test.dart`;
  - `test/features/container/domain/models/leaf_models_test.dart`;
  - `test/features/container/domain/metadata/series_reconcile_test.dart`.

**Interfaces:**
- Consumes: `parseW3cdtf`, `identifierView` (Task 2).
- Produces: as formas do §8.2. **Nenhum destes arquivos é importado por `epub_metadata.dart` antes da Task 7**: as classes antigas `EpubContributor`/`EpubIdentifier` continuam lá até então. Os testes importam os arquivos novos direto.
  - `deep_equality.dart`: `bool deepListEquals(List a, List b)`, `bool deepMapEquals(Map a, Map b)`, `int deepListHash(List l)`, `int deepMapHash(Map m)`. Elementos comparados por `==`.
  - **`EpubAlternateScript({required String text, String? lang})`**, em `epub_title.dart`.
  - **`EpubTitle`:**
    - construtor `({required String text, String? rawType, String? fileAs, int? displaySeq, String? lang, List<EpubAlternateScript> alternateScripts = const []})`;
    - `type` (`EpubTitleType`: `main`, `subtitle`, `short`, `collection`, `edition`, `expanded`, `unspecified`) vem de `rawType` com trim e sem caixa; desconhecido → `unspecified`.
  - **`EpubContributor`:**
    - construtor `({required String name, String? fileAs, List<String> rawRoles = const [], int? displaySeq, List<EpubAlternateScript> alternateScripts = const []})`;
    - `roles` = `rawRoles` com trim, minúsculas, sem vazios nem repetidos;
    - `bool get isAuthor` = `roles` vazio ou contém `aut`.
  - **`EpubIdentifier`:** construtor `({required String value, String? id, String? rawScheme})`; `scheme`, `normalized` e `isValidIsbn` vêm de `identifierView`.
  - **`EpubDate`:** construtor `({required String raw, String? event})`. `value` e `precision` vêm de `parseW3cdtf` (`precision` anulável, D3). `event` só com trim.
  - **`EpubSeries`:** construtor com todos os campos do §8.2. **`EpubRawSeries`:** idem.
  - **Enums:** `EpubCollectionType { series, set, unspecified }`, `EpubSeriesSource { epub3, calibre, epub3AndCalibre, titleCollection }`.
  - **`EpubSubject({required String label, String? authority, String? code})`.**
  - **`EpubMetaEntry`:** construtor `({required EpubMetaKind kind, required String property, required String value, String? id, String? refines, String? scheme, String? lang, Map<String, String> attributes = const {}})`, com `EpubMetaKind { property, name, link, dublinCore }`.
  - **`series_reconcile.dart`:**
    - `({List<EpubSeries> collections, bool conflict}) reconcileSeries(List<EpubRawSeries> raw)`, com as regras 1–4 e 6 do §8.5;
    - `EpubSeries? pickSeries(List<EpubSeries> collections)` (regra 5);
    - nomes iguais = comparação sem caixa, com espaço colapsado e sem pontuação final (`.,;:!?…`);
    - `position` = `double.tryParse(rawPosition)`;
    - `positionLabel` = `rawPosition` com trim na fonte EPUB 3. Na fonte Calibre, `position` formatado sem `.0` (`1.0` → `1`, `1.5` → `1.5`).
  - `==`/`hashCode` nos campos crus (D2); `toString` com os campos.

- [ ] **Step 1: Testes que falham**
  - **`deep_equality`:** listas aninhadas iguais → `true` e hash igual; um item interno diferente → `false`.
  - **Vistas:**
    - `EpubTitle(text: 'x', rawType: ' Subtitle ').type == subtitle`; `rawType: 'foo'` → `unspecified`;
    - `EpubContributor(name: 'a', rawRoles: [' AUT ', 'aut', 'ill']).roles == ['aut', 'ill']`, `isAuthor`; `rawRoles: ['ill']` → `!isAuthor`; `rawRoles: []` → `isAuthor`;
    - `EpubIdentifier(value: 'urn:isbn:9788535902771').isValidIsbn`;
    - `EpubDate(raw: '0101-01-01T00:00:00+00:00')` → `value == null`, `precision == null`.
  - **Imutabilidade:** `alternateScripts.add` e `attributes['a'] = 'b'` → `UnsupportedError`.
  - **`==`:** dois objetos com os mesmos crus são iguais e têm o mesmo hash; um `alternateScripts` diferente → desiguais.
  - **Série (§13):**
    - só EPUB 3 (`group-position` `11`) → `positionLabel == '11'`, `source == epub3`;
    - só Calibre `1.5` → `position == 1.5`, `positionLabel == '1.5'`; Calibre `1.0` → `positionLabel == '1'`;
    - EPUB 3 `Shadow Slave`/`2` + Calibre `shadow slave.`/`2.0` → uma série, `epub3AndCalibre`, `positionLabel == '2'`, `conflict == false`;
    - EPUB 3 sem posição + Calibre `3` → posição `3` do Calibre;
    - posições divergentes (`2` × `3`) → vale `2`, `conflict == true`;
    - nomes diferentes → duas coleções, EPUB 3 primeiro, `conflict == true`;
    - `set` + `series` → `pickSeries` devolve a `series`; só `set` → `null`;
    - `unspecified` aninhada (`parentId`) e outra de topo → `pickSeries` = a de topo;
    - só `titleCollection` → série sem posição; `titleCollection` + Calibre → só a do Calibre.
- [ ] **Step 2:** FAIL (`flutter test test/core test/features/container/domain`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (o mesmo comando e `flutter test test/architecture`).
- [ ] **Step 5: Commit** `feat(container): modelos de título, colaborador, data, série, assunto e meta`

---

### Task 5: Farejo de imagem e imagem da página de capa

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/container/data/cover/image_sniffer.dart`, `lib/src/features/container/data/cover/cover_page_scanner.dart`
- Test: `test/features/container/data/cover/image_sniffer_test.dart`, `test/features/container/data/cover/cover_page_scanner_test.dart`

**Interfaces:**
- Consumes: `resolveHref` (`lib/src/core/path/epub_path.dart`).
- Produces (internos):
  - **`final class SniffedImage { String mediaType; int? width; int? height; bool isRaster; bool hasAlpha; }`** e `SniffedImage? sniffImage(Uint8List bytes)`.
    - Assinaturas da §9.2: JPEG, PNG, GIF, WebP, BMP, AVIF/HEIC (`ftyp` com marca `avif`/`avis` → `image/avif`; `heic`/`heix`/`mif1` → `image/heic`) e SVG.
    - SVG: depois de BOM e brancos, `<svg` ou `<?xml`/comentário/`<!DOCTYPE` seguidos de `<svg` nos primeiros 1.024 bytes; `isRaster: false`.
    - Dimensões: PNG IHDR; GIF LSD; JPEG SOF0–SOF15, menos C4/C8/CC, pulando APPn/EXIF pelo comprimento de cada segmento; WebP VP8/VP8L/VP8X; BMP. AVIF/HEIC → `null`.
    - `hasAlpha`: PNG com tipo de cor 4 ou 6, ou com `tRNS`.
    - Bytes truncados depois da assinatura → tipo com dimensões `null`; antes da assinatura → `null`.
  - **`final class CoverPageImage { List<String> paths; bool marked; }`** e `CoverPageImage? scanCoverPage(String xhtml, {required String pagePath, bool strict = false, bool guideTitlePage = false})`.
    - Regras 1–4 da §9.1. `paths` = o `src` resolvido contra a página e decodificado de `%`, seguido do caminho sem decodificar, quando diferente; `#frag`/`?query` removidos.
    - `data:`, esquema remoto e `../` além da raiz → imagem descartada.
    - `strict` (o spine[0] heurístico): se a página é `titlepage`/`halftitlepage` (`epub:type` no `html`, `body` ou `section`), ou se `guideTitlePage`, só aceita com marca de capa.
    - Analisador: `XmlDocument` com `XmlDefaultEntityMapping.html5()`. Se falhar, regex só dentro do `<body>`.

- [ ] **Step 1: Testes que falham**
  - **Farejo**, com cabeçalhos montados no teste:
    - PNG 1400×790 com alfa → `image/png`, dimensões, `hasAlpha`;
    - JPEG com APP1/EXIF de 2 KiB antes do SOF0 de 1400×2000 → dimensões certas;
    - GIF 10×20; BMP 30×40;
    - WebP VP8 (1000×1500), VP8L e VP8X;
    - AVIF → `image/avif` com dimensões `null`;
    - SVG com e sem prólogo, e com BOM → `image/svg+xml`, `isRaster: false`;
    - PNG cortado em 12 bytes → `image/png` com dimensões `null`; 3 bytes → `null`; `<html>` → `null`.
  - **Página — aceitas:**
    - `<body><img src="../Images/Cover.jpg"/></body>` em `OEBPS/Text/cover.xhtml` → `paths == ['OEBPS/Images/Cover.jpg']`;
    - **Shadow Slave:** `<img alt="Capa" class="cover-image" src="../Images/cover_image"/>` seguido de 268 caracteres de texto → aceita, `marked`;
    - `<svg><image xlink:href="c.jpg"/></svg>` e `<object data="c.png" type="image/png"/>` → aceitas;
    - texto só em `title`, `style`, `hidden` ou `aria-hidden="true"`, ou só `&nbsp;` → conta como sem texto.
  - **Página — recusadas:**
    - imagem + texto sem marca → `null`;
    - texto antes da imagem marcada → `null`;
    - `src="data:image/png;base64,…"`, `https://x/c.jpg` e `../../../c.jpg` → `null`.
  - **Caminhos (Review Focus 4):** `src="My%20Cover.jpg"` → `paths == ['OEBPS/Text/My Cover.jpg', 'OEBPS/Text/My%20Cover.jpg']`; `src="c.jpg#x"` → sem fragmento.
  - **`strict`:**
    - `<section epub:type="titlepage"><img src="t.png"/></section>` com `strict: true` → `null`; com `id="cover"` na imagem → aceita;
    - com `strict: false` → aceita;
    - `guideTitlePage: true, strict: true` sem marca → `null`.
  - **Malformado:** `<body><p>x<img src="c.jpg"></body>` (sem fechar) → fallback por regex; texto `x` antes da imagem, sem marca → `null`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container/data/cover`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(container): farejo de imagem e imagem da página de capa`

---

### Task 6: Fixtures dos casos reais e registro de leituras do zip

**Modelo sugerido:** sonnet (revisão sonnet)

**Files:**
- Create: `test/support/metadata_fixtures.dart`, `test/support/recording_byte_source.dart`
- Test: `test/support/metadata_fixtures_test.dart`

**Interfaces:**
- Produces (só para testes):
  - **Imagens:** `Uint8List fakeJpeg(int w, int h, {bool exif = false})`, `fakePng(int w, int h, {bool alpha = false})` (< 5 KB) e `fakeWebp(int w, int h)` (VP8X). São cabeçalhos válidos para o farejo, sem decodificação.
  - `Uint8List misfitEpub()`:
    - EPUB 3; quatro `dc:creator` (`c1`–`c4`) com `role` `aut`/`ill`/`trl`/`edt` (`scheme="marc:relators"`) e `display-seq` 1–4;
    - identificador único `urn:uuid:…` com `identifier-type` `15` (`scheme="onix:codelist5"`);
    - nenhuma capa declarada;
    - spine[0] `Text/cover.xhtml` (~600 B) com `<img src="../Images/Cover.jpg"/>`, a imagem `fakeJpeg(1400, 2000)`, e um capítulo.
  - `Uint8List shadowSlaveEpub()`:
    - EPUB 3 com `<package xml:lang="pt-BR">` e sem `dc:language`;
    - `belongs-to-collection` `Shadow Slave` (`collection-type` `series`, `group-position` `2`) + `calibre:series` `Shadow Slave` / `calibre:series_index` `2.0`;
    - `dc:contributor` com `role` `trl`;
    - spine[0] `Text/cover_title.xhtml` com `<img alt="Capa" class="cover-image" src="../Images/cover_image"/>` + título e autor em texto (268 caracteres);
    - item `cover_image` sem extensão, declarado `image/jpeg`, bytes `fakeWebp(1000, 1500)`.
  - `Uint8List standardEbooksEpub({bool declaredCover = true, bool titlepageMarked = true})`:
    - `images/cover.jpg` (`fakeJpeg(1400, 2100)`), com `properties="cover-image"` só se `declaredCover`;
    - spine[0] `text/titlepage.xhtml` com uma única `<img src="../images/titlepage.png"/>` (`fakePng(1400, 790, alpha: true)`), com `epub:type="titlepage"` só se `titlepageMarked`;
    - `dc:description` com HTML escapado contendo `&amp;amp;`;
    - `<meta property="se:long-description" refines="#description">` com HTML escapado;
    - três `schema:accessibilityFeature`.
  - `Uint8List gutenbergEpub()`:
    - EPUB 2 com NCX;
    - `dc:date` com `opf:event="publication"` (`1998-01-01`) e `opf:event="conversion"` (`2024-05-03T10:00:00+00:00`), nesta ordem invertida no documento (a conversão primeiro);
    - só `dc:contributor opf:role="com"`; `dc:identifier opf:scheme="URI"`;
    - guide `cover` → `wrap0000.xhtml`, com uma `<img>` de `images/cover.jpg` (`fakeJpeg(600, 900)`).
  - `Uint8List drmEpub()`:
    - EPUB 3 com título, autor e `cover-image`;
    - `META-INF/rights.xml`;
    - `META-INF/encryption.xml` cifrando o capítulo com `http://www.w3.org/2001/04/xmlenc#aes128-cbc`.
  - `final class RecordingByteSource implements ByteSource`: guarda cada `(offset, length)` e se foi fechada (`bool closed`).
  - `Future<List<String>> entriesRead(Uint8List epub, RecordingByteSource source)`: nomes das entradas cujo intervalo local contém algum `offset` lido depois do diretório central. Abre o zip à parte para ter os `localHeaderOffset`.
  - Textos genéricos ("Autor A", "Título B"), sem conteúdo dos livros reais.

- [ ] **Step 1: Testes que falham**
  - As quatro primeiras fixtures abrem com o `EpubBook.fromBytes` atual, e o `drmEpub()` lança `DrmProtectedException`.
  - `fakePng(1400, 790, alpha: true)`: os bytes 16–23 dão 1400 e 790 big-endian, e o tipo de cor é 6.
  - `fakeJpeg(1400, 2000, exif: true)` contém `FF E1` antes de `FF C0`.
  - `entriesRead` de uma abertura do `misfitEpub()` contém `mimetype`, `META-INF/container.xml`, o OPF e o nav, e `source.closed` depois de `close()`.
- [ ] **Step 2:** FAIL (`flutter test test/support/metadata_fixtures_test.dart`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS.
- [ ] **Step 5: Commit** `test(container): fixtures sintéticas dos casos reais de metadados e capa`

---

### Task 7: `EpubMetadata` reformulado e parser do `<metadata>`

**Modelo sugerido:** opus

**Files:**
- Modify:
  - `lib/src/features/container/domain/models/epub_metadata.dart` (reescrito; sai `EpubContributor`/`EpubIdentifier` antigos, fica `EpubVersion`);
  - `lib/src/features/container/data/parsers/opf_metadata_parser.dart` (reescrito);
  - `lib/src/features/container/data/parsers/opf_parser.dart` (`_parseRendition` e `meta cover` leem `metadata.metaValue`; passa `packageLanguage` e `opfPath`);
  - `lib/src/core/diagnostics/diagnostic_codes.dart`, `lib/galley.dart`, `tool/api_surface/test/public_surface_test.dart`, `test/api/public_usage_test.dart`.
- Test: `test/features/container/data/parsers/opf_metadata_parser_test.dart` (reescrito), `test/features/container/domain/epub_book_test.dart` (`titles` agora `List<EpubTitle>`), `test/features/container/domain/models/epub_metadata_test.dart`

**Interfaces:**
- Consumes: tudo das Tasks 1–4; as fixtures da Task 6.
- Produces:
  - **`EpubMetadata`**, construtor com os crus, todos com padrão vazio/nulo:

    ```dart
    EpubMetadata({List<EpubTitle> titles, List<EpubContributor> creators, List<EpubContributor> contributors,
      List<String> rawLanguages, String? packageLanguage, List<EpubIdentifier> identifiers,
      String? uniqueIdentifier, List<String> publishers, List<EpubSubject> subjects,
      List<EpubDate> dates, EpubDate? modified, List<String> rights, String? description,
      List<EpubRawSeries> rawSeries, List<EpubMetaEntry> meta})
    ```

    - **Ordem:** o construtor ordena, de forma estável, `titles` (main, depois `displaySeq`, depois a ordem recebida) e `creators`/`contributors` (`displaySeq`, depois a ordem recebida). A ordenação é idempotente, o que o JSON exige.
    - **Vistas:** `languages` vem de `languagesView`; `collections` vem de `reconcileSeries(rawSeries).collections`.
    - **Getters do §8.2:** `title`, `subtitle`, `sortTitle` (`fileAs` do main > `metaValue('calibre:title_sort')`), `authors` (regra do §8.3), `primaryAuthor`, `publisher`, `language`, `date` (regra do §8.3, `event` sem caixa), `series` (`pickSeries`), `isbn` (`normalized` do primeiro com `isValidIsbn`).
    - `late final String? descriptionText = descriptionToText(description)`.
    - `List<String> metaValues(String key)` / `String? metaValue(String key)`: entradas com `refines == null`, `kind != link` e `property == key`.
  - **`parseOpfMetadata`:** `EpubMetadata parseOpfMetadata(XmlElement metadata, {required EpubVersion version, required String? uniqueIdentifierId, String? packageLanguage, String? opfPath, required DiagnosticSink sink})`, com as regras do §8.3:
    - **Refinamentos:**
      - mapa `id → propriedade → List<String>` (todos os valores), lidos com trim;
      - alvos válidos = todos os `id` do documento de pacote (D8), obtidos de `metadata.document`;
      - `opf.refinesTargetMissing` uma vez por alvo órfão.
    - **`meta`:**
      - todo `<meta>` (com `property` → `property`, com `name` → `name`) e todo `<link>` (`link`: `property` = `rel`, `value` = `href`, o resto em `attributes`);
      - DC desconhecido (`dublinCore`, `property` = `dc:<local>`);
      - as `dc:description` além da primeira;
      - na ordem do documento; valor só com trim.
    - **Texto:** campos de uma linha (títulos, nomes, editoras, assuntos, direitos) com espaço colapsado como hoje. `description` só com trim, ou o XML interno serializado se o elemento tiver filhos.
    - **Contribuidores:** papéis de todos os refinamentos `role`, mais o `opf:role`.
    - **Séries cruas:**
      - `belongs-to-collection` sem `refines` → `epub3` de topo;
      - com `refines` apontando para outro `belongs-to-collection` → `parentId`;
      - `calibre:series` + `calibre:series_index` → `calibre`;
      - cada título `title-type=collection` → `titleCollection`.
    - **Idiomas:** `rawLanguages` = `dc:language` com trim, inclusive os inválidos.
    - **Diagnósticos:**
      - `opf.languageInvalid` (warning, valor original na mensagem) por idioma inválido;
      - `opf.languageFromPackage` quando o fallback do package foi usado;
      - `opf.dateInvalid` por data com `value == null`;
      - `opf.isbnInvalid` por identificador com `labeledIsbn && !isValidIsbn`;
      - `opf.seriesConflict` quando `reconcileSeries` acusa;
      - todos com `location: opfPath`.
  - **`DiagnosticCodes`:** `opfRefinesTargetMissing`, `opfDateInvalid`, `opfIsbnInvalid`, `opfLanguageInvalid`, `opfLanguageFromPackage`, `opfSeriesConflict`, com os textos do §11.
  - **Exports:** `EpubTitle`, `EpubTitleType`, `EpubAlternateScript`, `EpubContributor`, `EpubIdentifier`, `EpubIdentifierScheme`, `EpubDate`, `EpubDatePrecision`, `EpubSeries`, `EpubRawSeries`, `EpubCollectionType`, `EpubSeriesSource`, `EpubSubject`, `EpubMetaEntry`, `EpubMetaKind`, `EpubMetadata`, `EpubVersion`.
  - Os consumidores `benchmark/lib/src/runner.dart:85` e `container_macro.dart:47` (`titles.length`) e o `example/` (`metadata.title`) continuam compilando sem mudança. Conferir com `cd benchmark && dart analyze` e `cd example && flutter analyze`.

- [ ] **Step 1: Testes que falham**
  - **Refinamentos:**
    - dois `role` (`aut`, `ill`) no mesmo criador → `roles == ['aut', 'ill']`;
    - `display-seq` 2/1 em criadores → ordem invertida;
    - `alternate-script` com `xml:lang="ja"` → `alternateScripts.single.lang == 'ja'`;
    - os seis `title-type` → `type` certo;
    - `file-as` no título main → `sortTitle`;
    - `calibre:title_sort` sem `file-as` → `sortTitle`.
  - **Órfãos (Review Focus 2):**
    - `refines="#nada"` ×2 → um `opf.refinesTargetMissing`;
    - `refines="#audio1"` com `audio1` no manifest → nenhum;
    - `refines` sem `#` → aceito;
    - 1.000 `<meta>` refinando o mesmo alvo → os 1.000 valores em `meta`.
  - **`meta`:**
    - três `schema:accessibilityFeature` → `metaValues(...)` com os três, em ordem;
    - `<meta name="cover" content="img"/>` → `metaValue('cover') == 'img'`;
    - `<link rel="record" href="r.xml" media-type="application/xml"/>` → `kind: link`, `attributes['media-type']`;
    - `dc:source` → `metaValue('dc:source')`;
    - os refinadores estão em `meta` mas não em `metaValues`;
    - `dcterms:modified` em `meta` e em `modified.value`.
  - **Datas:** a escolha de `date` com `publication` + `conversion` → a de publicação; só `conversion` → `null`; só sem evento → essa; lixo → `opf.dateInvalid`.
  - **Idiomas:** `pt_br` → `languages == ['pt-BR']`; `Português` + package `pt-BR` → `language == 'pt-BR'`, com `opf.languageInvalid` (warning) e `opf.languageFromPackage`. `rawLanguages` mantém os originais.
  - **Assuntos e editoras:**
    - `dc:subject` "Fantasia, Romance" fica inteiro;
    - dois assuntos iguais ficam dois;
    - `authority`/`term` refinados → `EpubSubject.authority`/`code`;
    - `opf:authority` (EPUB 2) aceito;
    - dois `dc:publisher` → `publishers` com os dois e `publisher` = o primeiro.
  - **Descrição:**
    - `<dc:description>Um.\n\nDois.</dc:description>` → `description` com `\n\n` preservado;
    - `<dc:description><p>Um.</p><p>Dois.</p></dc:description>` → `description` contém `<p>`, e `descriptionText == 'Um.\n\nDois.'`;
    - segunda `dc:description` em `meta`.
  - **Fixtures:**
    - **Misfit:** `authors.single.roles == ['aut']`; `creators.length == 4`; `isbn == null`; um `opf.isbnInvalid`.
    - **Gutenberg:** `authors` vazio; `contributors.single.roles == ['com']`; `date.raw == '1998-01-01'`; `identifiers.single.scheme == uri`.
    - **Shadow Slave:** `series.name == 'Shadow Slave'`, `series.positionLabel == '2'`, `series.source == epub3AndCalibre`; `collections.length == 1`; `language == 'pt-BR'`; `contributors.single.roles == ['trl']`.
    - **Standard Ebooks:** `metaValues('schema:accessibilityFeature').length == 3`; `descriptionText` sem `<` e sem `&amp;`; a entrada `se:long-description` com `refines == 'description'`.
  - **`==`:** dois `parseOpfMetadata` do mesmo OPF são iguais e têm o mesmo `hashCode`; trocar um `role` de um criador → desiguais.
  - **Imutabilidade:** `titles.add`, `meta.add` → `UnsupportedError`.
  - **Exportação:** `public_usage_test` usa `metadata.authors`, `series?.positionLabel`, `isbn`, `descriptionText`, `metaValues`.
  - FAIL esperado: `EpubTitle` não é o tipo de `titles`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container`).
- [ ] **Step 3:** Implementar. Reescrever os testes antigos de `otherMeta`/`role`/`date` (texto) nos tipos novos, sem perder o que eles conferiam.
- [ ] **Step 4:** PASS:
  - `flutter test --exclude-tags heavy,golden`;
  - `cd tool/api_surface && dart pub get && dart test`;
  - `cd benchmark && dart analyze --fatal-infos`;
  - `cd example && flutter analyze --fatal-infos`.
- [ ] **Step 5: Custo.** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench container/opf-parse-large --bench container/open-typography --bench container/open-epub2-ncx`. O delta vai para o relatório (aceitável: crescimento pequeno e explicado do parser, §14).
- [ ] **Step 6: Commit** `feat(container)!: metadados tipados sem perdas (títulos, papéis, datas, ISBN, idiomas, séries, meta crua)`

---

### Task 8: JSON versionado dos metadados e igualdade de rendition e manifest

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/container/domain/json/metadata_json.dart`, `test/features/container/domain/json/metadata_v1.json` (dourado)
- Modify:
  - os modelos da Task 4, mais `epub_metadata.dart` (`toJson`/`fromJson` delegando);
  - `lib/src/features/container/domain/models/rendition.dart` (`==`, `hashCode`, `toJson`/`fromJson`);
  - `lib/src/features/container/domain/models/manifest.dart` (`==`, `hashCode`).
- Test: `test/features/container/domain/json/metadata_json_test.dart`

**Interfaces:**
- Consumes: modelos (Tasks 4 e 7), `debugSetLanguageTables` (Task 1), fixtures (Task 6).
- Produces:
  - `const int kMetadataJsonVersion = 1;`
  - `Map<String, Object?> encodeMetadata(EpubMetadata m, {required bool root})` e `EpubMetadata decodeMetadata(Object? json, {required bool root})`. `root: true` escreve e exige `v` (D4).
  - Pares `encodeX`/`decodeX` para `EpubTitle`, `EpubAlternateScript`, `EpubContributor`, `EpubIdentifier`, `EpubDate`, `EpubRawSeries`, `EpubSeries`, `EpubSubject`, `EpubMetaEntry` e `EpubRendition`.
  - Os modelos expõem `Map<String, Object?> toJson()` e `factory X.fromJson(Map<String, Object?> json)`. Só `EpubMetadata` (e, na Task 11, `EpubInfo`) põe `v`.
  - **Chaves (D4)**, só crus:
    - metadata: `titles`, `creators`, `contributors`, `rawLanguages`, `packageLanguage`, `identifiers`, `uniqueIdentifier`, `publishers`, `subjects`, `dates`, `modified`, `rights`, `description`, `rawSeries`, `meta`;
    - título: `text`, `rawType`, `fileAs`, `displaySeq`, `lang`, `alternateScripts` (`text`, `lang`);
    - colaborador: `name`, `fileAs`, `rawRoles`, `displaySeq`, `alternateScripts`;
    - identificador: `value`, `id`, `rawScheme`;
    - data: `raw`, `event`;
    - série crua: `source`, `name`, `rawType`, `rawPosition`, `id`, `parentId`;
    - assunto: `label`, `authority`, `code`;
    - meta: `kind`, `property`, `value`, `id`, `refines`, `scheme`, `lang`, `attributes`;
    - rendition: `layout`, `orientation`, `spread`.
  - **Leitura tolerante:** aceita `Map<String, dynamic>`/`List<dynamic>`. Inteiros aceitam `num` integral (`2.0`). Qualquer outro tipo → `FormatException` com o caminho da chave na mensagem.
  - `ManifestItem` e `EpubRendition` com `==`/`hashCode` (todos os campos; `properties` por conjunto).

- [ ] **Step 1: Testes que falham**
  - **Ida e volta (propriedade):** para o metadata de cada fixture da Task 6 e para cada tipo-folha, `X.fromJson(x.toJson()) == x`, e `jsonDecode(jsonEncode(x.toJson()))` também volta igual.
  - **`v` e omissões:**
    - `EpubMetadata().toJson()` é `{'v': 1}`, sem listas vazias nem nulos;
    - `titles[0].toJson()` não tem `v`;
    - um metadata dentro de outro objeto (`encodeMetadata(root: false)`) não tem `v`.
  - **Erros:**
    - `{'v': 2}` → `FormatException`;
    - sem `v` na raiz → `FormatException`;
    - `{'v': 1, 'titles': 'x'}` → `FormatException`;
    - título sem `text` → `FormatException`;
    - `kind: 'foo'` → `FormatException`;
    - chave desconhecida `{'v': 1, 'novo': 1}` → ignorada.
  - **Review Focus 1:**
    - `jsonDecode` de um JSON com `displaySeq: 2.0` → `2`;
    - `attributes: {'a': 1}` → `FormatException`, nunca `TypeError` (`throwsA(isA<FormatException>())`).
  - **Crus + vistas:**
    - o JSON do Shadow Slave tem `rawLanguages` ausente, `packageLanguage: 'pt-BR'` e `rawSeries` com as duas fontes, e **não** tem `languages`, `collections` nem `descriptionText`;
    - o decodificado tem `language == 'pt-BR'` e uma série.
  - **Recálculo:**
    - JSON `v: 1` com `rawLanguages: ['xx']` → `languages == []`;
    - com `debugSetLanguageTables(iso639_1: {...kIso639_1, 'xx'})` ativo, o mesmo JSON → `languages == ['xx']`, sem mudar `v`;
    - `tearDown` restaura a tabela.
  - **Dourado:**
    - `metadata_v1.json` (montado a partir do Misfit + Shadow Slave + Standard Ebooks, à mão, com todas as chaves) decodifica para o modelo esperado, construído no teste;
    - `jsonEncode(decode(dourado).toJson())` é igual ao arquivo, ambos normalizados por `jsonDecode`.
  - **Rendition e manifest:** `EpubRendition` ida e volta, com `prePaginated` no fio; dois `ManifestItem` iguais → `==`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container/domain/json`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test test/features/container`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(container): JSON v1 dos metadados com dados crus e vistas recalculadas`

---

### Task 9: Cascata da capa, `EpubCover` e `readCover()`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/container/domain/models/epub_cover.dart`, `lib/src/features/container/data/cover/cover_resolver.dart`
- Modify:
  - `lib/src/features/container/data/parsers/opf_parser.dart` (sai a capa; entra o `guide`);
  - `lib/src/features/container/domain/models/opf_document.dart` (`cover` → `guide`);
  - `lib/src/features/container/domain/epub_book.dart` (`cover`, resolução no `_load`, `readCover`);
  - `lib/src/core/diagnostics/diagnostic_codes.dart`, `lib/galley.dart`, superfície, `test/api/public_usage_test.dart`.
- Test: `test/features/container/data/cover/cover_resolver_test.dart`, `test/features/container/domain/epub_book_cover_test.dart`, `test/features/container/data/parsers/opf_parser_test.dart` (os testes antigos de capa viram testes de `guide`), `test/features/container/domain/epub_book_test.dart` (`cover?.id` → `cover?.path`)

**Interfaces:**
- Consumes:
  - `sniffImage`, `scanCoverPage` (Task 5);
  - `metadata.meta` (Task 7);
  - fixtures e `RecordingByteSource` (Task 6);
  - `ZipArchive.entry`/`entryIgnoringCase`, `ZipEntry.uncompressedSize`/`isEncrypted`.
- Produces:
  - **`EpubCover`:** `({required String path, required String mediaType, required EpubCoverSource source, required EpubCoverConfidence confidence, String? pagePath})`.
  - **`EpubCoverImage`:** `({required Uint8List bytes, required String mediaType, required String declaredMediaType, int? width, int? height, required bool isRaster, required EpubCover cover})`, com `==` sobre os bytes (D2).
  - **Enums:** `EpubCoverSource { coverImage, metaCover, guide, spineImage, coverPage, manifestName }` e `EpubCoverConfidence { declared, derived, heuristic }`.
  - **`OpfDocument`:** sem `cover`; com `List<GuideReference> guide`, sendo `typedef GuideReference = ({String type, String path})` (`type` com trim, sem caixa; `href` resolvido, sem `#frag`).
  - **Constantes:** `const int kCoverPageMaxBytes = 64 * 1024; const int kCoverOpenPageBudget = 1; const int kCoverPageBudget = 3;`
  - **`final class CoverResolver`:**

    ```dart
    CoverResolver(OpfDocument opf, {required String opfPath,
      required int? Function(String path) entrySize,          // descomprimido, null se não existe (com caixa solta)
      required Future<Uint8List> Function(String path) read,  // lança GalleyException
      required bool Function(String path) unreadable,         // cifrado no encryption.xml ou na entrada do zip
      required DiagnosticSink sink,
      @visibleForTesting bool skipDeclared = false});
    Future<EpubCover?> resolveAtOpen();       // primeiro candidato, ≤ kCoverOpenPageBudget páginas lidas
    Future<EpubCoverImage?> readCover();      // fonte de verdade, ≤ kCoverPageBudget páginas no total
    @visibleForTesting int get pagesRead;
    ```

    - **Candidatos:** os passos 1–3 geram candidatos em ordem, sem parar no primeiro. Os passos 4–6 e a página do spine[0] só entram se 1–3 não deram **nenhum** candidato (§9). `skipDeclared` existe para o teste de corpus da Task 13.
    - **Páginas:** cada página lida tem o resultado guardado; as leituras do `resolveAtOpen` contam no teto do `readCover`. Página acima de 64 KiB nunca é lida.
    - **Fallback:** o `readCover` lê os bytes, fareja e aplica a §9.2: filtro de proporção só em `heuristic`; recusa < 5 KB com alfa sem marca. Candidato que falha → o próximo, com `cover.unreadable` (motivo na mensagem).
    - **Exceções:** só `BookClosedException` atravessa; qualquer outra `GalleyException` vira `cover.unreadable`.
  - **`EpubBook`:** `EpubCover? get cover` (resolvido no `_load` com `resolveAtOpen`) e `Future<EpubCoverImage?> readCover()`. Depois de `close()`, lança `BookClosedException`.
  - **`DiagnosticCodes`:** `coverMultiple`, `coverMetaUnresolved`, `coverMetaPointsToDocument`, `coverHeuristic`, `coverMediaTypeMismatch`, `coverUnreadable`, `coverNone`, `coverPageLimit`.
  - **Exports:** `EpubCover`, `EpubCoverSource`, `EpubCoverConfidence`, `EpubCoverImage`.

- [ ] **Step 1: Testes que falham** (`cover_resolver_test`, com o resolvedor sobre um zip sintético, e `epub_book_cover_test`, com o livro inteiro)
  - **Passo 1:**
    - `properties="cover-image svg"` → `coverImage`/`declared`;
    - dois `cover-image` → o primeiro, com `cover.multiple`;
    - `cover-image` num XHTML → página de capa, `derived`.
  - **Passo 2:**
    - `meta cover` por id, por id com outra caixa e por caminho `images/My%20Cover.jpg` → `metaCover`;
    - apontando para XHTML → vira página (`cover.metaPointsToDocument`), nunca capa;
    - inexistente → `cover.metaUnresolved` e passa adiante.
  - **Passo 3:**
    - guide `cover` para imagem → `guide`/`declared`; para XHTML → página, `derived`;
    - `other.ms-coverimage-standard` aceito;
    - guide `title-page` sozinho → nenhum candidato declarado, e o spine[0] marcado como `title-page` só vale com marca.
  - **Passos 4–7:**
    - spine[0] imagem → `spineImage`/`heuristic`;
    - spine[0] XHTML com imagem única → `coverPage`/`heuristic`, com `cover.heuristic`;
    - `manifestName` (`capa.jpg`, `cover-front.png`) aceito; `cover-back.jpg` e `cover-thumb.jpg` recusados;
    - empate → a maior entrada;
    - nada → `null` com `cover.none`.
  - **Declarado vence:** `cover-image` presente + spine[0] com imagem única → o declarado, e `pagesRead == 0` na abertura.
  - **Validação:**
    - heurístico paisagem 1400×790 → recusado no `readCover`;
    - declarado paisagem → aceito;
    - candidato cujos bytes são `<html>` → passa ao seguinte, com `cover.unreadable`;
    - capa SVG declarada → `isRaster: false`, sem dimensões.
  - **Limite de XHTML:**
    - três páginas declaradas que falham + uma quarta → `resolveAtOpen` lê 1 (`pagesRead == 1`), `readCover` lê até 3, a quarta nunca (`cover.pageLimit`, `null`);
    - com a segunda página válida → `readCover` para nela (`pagesRead == 2`), e `EpubCoverImage.cover.pagePath` é a segunda, embora `book.cover == null`;
    - página de 65 KiB → não lida (`pagesRead` não muda).
  - **Segurança:** `src` com `../` fora da raiz e `data:` → ignorados.
  - **Review Focus 3:**
    - imagem acima de `ZipLimits.maxEntrySize` → `cover.unreadable`, sem lançar;
    - CRC divergente → bytes entregues como hoje (o `zip.crcMismatch` já existe), e o farejo decide;
    - `close()` durante o `readCover()` → `BookClosedException`;
    - imagem listada no `encryption.xml` com ofuscação → `cover.unreadable`.
  - **Review Focus 4:**
    - `src` com outra caixa → achado, com `resource.caseMismatch`;
    - imagem no zip mas fora do manifest → achada, com `declaredMediaType` deduzido pela extensão (ou `application/octet-stream`) e o tipo farejado.
  - **Fixtures:**
    - **Misfit:** `cover.path == 'OEBPS/Images/Cover.jpg'`, `coverPage`/`heuristic`; `readCover()` 1400×2000.
    - **Shadow Slave:** capa pela marca; `readCover().mediaType == 'image/webp'`, `declaredMediaType == 'image/jpeg'`, com `cover.mediaTypeMismatch`.
    - **Standard Ebooks:** com `declaredCover` → `cover.jpg`/`declared`, nunca o letreiro.
      - Sem declaração e com `titlepageMarked`: a página é excluída, e `book.cover` = `cover.jpg` por `manifestName`/`heuristic`.
      - Sem declaração e sem marca: `book.cover` = `titlepage.png` (`coverPage`/`heuristic`). O `readCover()` recusa o letreiro pelo filtro de proporção e devolve `cover.jpg` (`manifestName`).
      - Em nenhum caso `EpubCoverImage.cover.path` é o `titlepage.png`.
    - **Gutenberg:** guide → `wrap0000.xhtml` → `derived`, `pagePath` preenchido.
  - **Abertura:** com `RecordingByteSource`, abrir o Misfit lê exatamente um XHTML além do nav; abrir o Standard Ebooks declarado não lê nenhum XHTML além do nav.
- [ ] **Step 2:** FAIL (`flutter test test/features/container`).
- [ ] **Step 3:** Implementar. Os caminhos passam pelo `resolveHref`; o alvo precisa existir no manifest ou no zip.
- [ ] **Step 4:** PASS (`flutter test --exclude-tags heavy,golden`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Custo.** Em `benchmark/`, rodar `dart run tool/bench.dart instructions --base origin/main --head HEAD --bench container/open-typography --bench container/open-images --bench container/open-epub2-ncx`. No relatório: o delta e se os livros `hm/*` declaram capa (se não, o passo 5 lê um XHTML na abertura, §14).
- [ ] **Step 6: Commit** `feat(container)!: cascata de capa com origem, confiança e readCover validado`

---

### Task 10: O leitor usa o idioma normalizado

**Modelo sugerido:** sonnet (revisão sonnet)

**Files:**
- Modify:
  - `lib/src/features/reader/presentation/galley_controller.dart` (as quatro leituras de `metadata.languages.firstOrNull`, :613, :632, :658, :930);
  - `lib/src/features/reader/data/chapter_pipeline.dart:925`;
  - `lib/src/features/reader/data/paginator_factory.dart:169`.
- Test: `test/features/reader/data/book_language_test.dart`

**Interfaces:**
- Consumes: `EpubMetadata.language` (Task 7).
- Produces: nenhum símbolo novo. `bookLanguage` passa a ser `metadata.language` nos seis pontos.

- [ ] **Step 1: Testes que falham**
  - Livro sintético com `<dc:language>pt_br</dc:language>` e capítulo sem `lang` → `ChapterPipeline.languages(0)` contém `pt-BR` e não contém `pt_br`.
  - Livro com `<dc:language>Português</dc:language>` e `<package xml:lang="pt-BR">`:
    - o primeiro `Sentence` de `controller.sentencesFrom(...)` (com o `ControllerHarness`) tem `language == 'pt-BR'`;
    - a hifenização usa `pt` (o pool recebe o idioma normalizado).
  - Livro com `dc:language` `en` → comportamento inalterado (`language == 'en'`).
- [ ] **Step 2:** FAIL (`flutter test test/features/reader/data/book_language_test.dart`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** PASS (`flutter test --exclude-tags heavy,golden`).
- [ ] **Step 5: Commit** `fix(reader): idioma do livro normalizado na hifenização e no TTS`

---

### Task 11: `EpubInfo`, `readInfo` e `readInfoFromBytes`

**Modelo sugerido:** opus

**Files:**
- Create: `lib/src/features/container/domain/models/epub_info.dart`, `lib/src/features/container/domain/json/info_json.dart`
- Modify: `lib/src/features/container/domain/epub_book.dart`, `lib/src/core/diagnostics/diagnostic_codes.dart`, `lib/galley.dart`, superfície, `test/api/public_usage_test.dart`
- Test: `test/features/container/domain/epub_info_test.dart`, `test/features/container/domain/json/info_json_test.dart`

**Interfaces:**
- Consumes: `CoverResolver` (Task 9); `encodeMetadata`/`decodeMetadata` e a rendition em JSON (Task 8); fixtures e `RecordingByteSource` (Task 6).
- Produces:
  - **`EpubInfo`:** `({required EpubMetadata metadata, required EpubVersion version, required EpubRendition rendition, required PageProgressionDirection direction, EpubCover? cover, EpubCoverImage? coverImage, required bool drmProtected, List<Diagnostic> diagnostics = const []})`, com `==`/`hashCode` sem `diagnostics` e `coverImage` (D2) e `toJson`/`fromJson`.
  - **Leitura:** `static Future<EpubInfo> EpubBook.readInfo(String path, {bool withCover = false, ZipLimits limits = const ZipLimits(), DiagnosticSink? diagnostics})`, `readInfoFromBytes(Uint8List bytes, {…})` e `@visibleForTesting readInfoFromSource(ByteSource source, {…})`.
    - Abre e fecha a fonte internamente, mesmo em erro.
    - Não chama `_loadNavigation`.
    - Com `withCover`, `info.cover == info.coverImage?.cover`. Sem ele, `info.cover` = `resolveAtOpen`.
  - **`EpubInfo get info`** no livro aberto: `drmProtected: false`, `coverImage: null`, `diagnostics` = cópia dos atuais.
  - **Leitura comum:** `static Future<_Package> _readPackage(ZipArchive archive, _BookSink sink, {required bool tolerateDrm})`, com `_Package = ({OpfDocument opf, String opfPath, Map<String, String> obfuscated, bool drm})`. O `_load` passa `tolerateDrm: false`, com o comportamento atual.
    - Com `tolerateDrm`, o `_checkEncryption` devolve `drm: true` em vez de lançar.
    - `DrmProtectedException` na leitura de mimetype, container ou OPF vira `MissingPackageDocumentException` (D9).
  - **DRM:** `drmProtected: true`, `cover: null`, `coverImage: null` e `cover.drm` (info). O resolvedor nem é criado.
  - **JSON do `EpubInfo`:**
    - chaves `v`, `metadata` (sem `v`), `version`, `rendition`, `direction` e `drmProtected`, mais `cover` (`path`, `mediaType`, `source`, `confidence`, `pagePath`);
    - nunca `coverImage` nem `diagnostics`;
    - enums com nome de fio explícito (`epub2`/`epub3`, `ltr`/`rtl`/`unspecified`).
  - **`EpubCover.toJson`/`fromJson`** (no `info_json.dart`).
  - `DiagnosticCodes.coverDrm`. Export: `EpubInfo`.

- [ ] **Step 1: Testes que falham**
  - **Barato:**
    - `readInfoFromSource` do Misfit → `entriesRead` não contém o nav e contém no máximo um XHTML;
    - `source.closed` é `true` depois do retorno e também quando o OPF é inválido (`MissingPackageDocumentException`).
  - **Equivalência:** `readInfoFromBytes(b).metadata == (await EpubBook.fromBytes(b)).metadata`, e `info.cover == book.cover`.
  - **`withCover`:**
    - Shadow Slave → `coverImage.mediaType == 'image/webp'` e `info.cover == coverImage.cover`;
    - fixture de três páginas que falham (da Task 9) → `coverImage == null` com `cover.pageLimit`.
  - **DRM:**
    - `readInfoFromBytes(drmEpub())` e `readInfoFromBytes(drmEpub(), withCover: true)` → `drmProtected`, `metadata.title` e autor presentes, `cover == null`, `coverImage == null`, `cover.drm`;
    - `EpubBook.fromBytes(drmEpub())` continua lançando `DrmProtectedException`.
  - **Erros:**
    - bytes que não são zip → `NotAnEpubException`;
    - `readInfo('/inexistente.epub')` → `NotAnEpubException`;
    - zip com o OPF cifrado na entrada → `MissingPackageDocumentException`, nunca `DrmProtectedException` (D9).
  - **Isolate:** grava o Misfit num arquivo temporário; `await Isolate.run(() => EpubBook.readInfo(p, withCover: true))` devolve `info` igual (`==`) ao da leitura local e com `coverImage.bytes` iguais.
  - **`book.info`:** `drmProtected == false`, `coverImage == null`, `metadata` idêntico.
  - **JSON:**
    - `info.toJson()` tem `v` na raiz, e `toJson()['metadata']` não tem `v`;
    - `EpubInfo.fromJson(info.toJson()) == info` para as cinco fixtures;
    - o `withCover` decodificado tem `coverImage == null` e `cover` igual (só referência);
    - `diagnostics` fora do JSON;
    - `v: 2` → `FormatException`.
  - **`public_usage_test`:** `readInfo`, `readInfoFromBytes`, `info`, `readCover`, `toJson`/`fromJson` de `EpubInfo` e de `EpubMetadata`.
- [ ] **Step 2:** FAIL (`flutter test test/features/container`).
- [ ] **Step 3:** Implementar. A sequência mimetype → encryption → OPF existe uma vez só (`_readPackage`).
- [ ] **Step 4:** PASS (`flutter test --exclude-tags heavy,golden`; `cd tool/api_surface && dart test`).
- [ ] **Step 5: Commit** `feat(container): EpubBook.readInfo barato, tolerante a DRM e seguro para isolate`

---

### Task 12: App de exemplo — biblioteca com `readInfo` e página de detalhes

**Modelo sugerido:** sonnet (revisão sonnet)

**Files:**
- Create: `example/lib/features/book_details/presentation/book_details_page.dart`, `example/test/book_details_page_test.dart`
- Modify: `example/lib/features/reader/data/book_repository.dart` (`readSampleInfo`), `example/lib/features/reader/presentation/reader_providers.dart` (`bookInfoProvider`), `example/lib/features/library/presentation/library_page.dart`, `example/lib/app/router.dart` (rota `/book`)

**Interfaces:**
- Consumes: `EpubBook.readInfoFromBytes`, `EpubInfo`, `EpubMetadata` (getters), `EpubCoverImage` (Tasks 7–11).
- Produces:
  - `Future<EpubInfo> BookRepository.readSampleInfo()`: `Isolate.run(() => EpubBook.readInfoFromBytes(bytes, withCover: true))`.
  - `final bookInfoProvider = FutureProvider<EpubInfo>(…)`.
  - **Biblioteca:**
    - capa com `Image.memory(cacheWidth: 120)` quando `isRaster`, senão um ícone;
    - título, autores (`authors.map(name).join(', ')`) e selo de cadeado se `drmProtected`;
    - toque → `/book`.
  - **Detalhes**, a forma do §8.8:
    - título e subtítulo; série com `#positionLabel`;
    - `descriptionText`; `publisher · language · isbn`;
    - `Chip` por assunto; capa;
    - botão "Ler" → `/reader`.

- [ ] **Step 1: Testes que falham**
  - Com um `BookRepository` falso que devolve um `EpubInfo` montado no teste (série `positionLabel: '2'`, dois assuntos, `drmProtected: true`, sem capa):
    - a biblioteca mostra o título e o cadeado;
    - os detalhes mostram `Série #2`, os dois `Chip`, a sinopse com o parágrafo e o ícone de capa genérica.
  - O `reader_page_test` existente continua verde.
- [ ] **Step 2:** FAIL (`cd example && flutter test`).
- [ ] **Step 3:** Implementar (Riverpod 3 e `go_router`, como o resto do exemplo).
- [ ] **Step 4:** PASS (`cd example && flutter analyze --fatal-infos && flutter test`).
- [ ] **Step 5: Commit** `feat(example): biblioteca com readInfo e página de detalhes do livro`

---

### Task 13: Benchmarks, corpus e gates

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Modify: `benchmark/lib/src/suites/container_macro.dart`, `benchmark/lib/src/suites/container_micro.dart`
- Create: `test/features/container/cover_corpus_test.dart`
- Test: `benchmark/test/suites_test.dart`

**Interfaces:**
- Consumes: `EpubBook.readInfoFromBytes` (Task 11); `scanCoverPage` (Task 5); `descriptionToText` (Task 3); `encodeMetadata`/`decodeMetadata` (Task 8); `CoverResolver(skipDeclared:)` (Task 9).
- Produces (ids exatos, sob os gates `instructions` e `ab`):
  - **`container/read-info-<livro>`** para cada livro de `_books`, com a mesma contagem de repetições do `open`. Checksum = `titles.length + diagnostics.length + (cover == null ? 0 : 1)`. Precisa ficar abaixo do `container/open-<livro>`.
  - **`container/shelf-300`** e **`container/shelf-300-with-cover`:** 300 `readInfoFromBytes` em rodízio sobre a mistura D10, sem e com `withCover`. Os dois livros extras são montados no `setUp` com `buildOpf` + o escritor de `epub_writer.dart`; a imagem é um JPEG de cabeçalho 600×900. Checksum = livros com `drmProtected` + livros com `cover`.
  - **`container/cover-page-scan`** e **`container/cover-page-scan-64k`** (micro): `scanCoverPage` numa página típica (~1 KiB, uma `<img>`) e numa de 64 KiB (imagem com marca + texto).
  - **`container/description-text-large`** (micro): `descriptionToText` sobre ~16 KiB de HTML escapado (parágrafos com entidades).
  - **`container/metadata-json-roundtrip`** (micro): `decodeMetadata(encodeMetadata(m))` sobre o metadata do OPF do `container/opf-parse-large`.
  - **`cover_corpus_test.dart`** (pulado sem diretório, sem tag):
    - **Livros do usuário.** Com `GALLEY_USER_EPUBS=<dir>` (recursivo), roda `readInfo(withCover: true)` em cada `.epub`. Confere `coverImage != null` em todos fora de `GALLEY_USER_EPUBS_NO_COVER`, uma lista de nomes separados por vírgula, e `null` nos da lista. Imprime `capas: N/M`.
    - **Corpus público.** Com `.corpus-cache/` na raiz (recursivo):
      - todo livro com item `cover-image` de imagem tem `cover.path` igual a ele, com `declared`;
      - com `skipDeclared: true`, imprime só agregados: livros em que a heurística acha a mesma imagem, uma diferente, ou nada.

- [ ] **Step 1: Testes que falham:** os 18 ids novos no `Catalog` (11 `read-info` + 7), com checksums estáveis em 2 execuções. FAIL esperado: id ausente do catálogo.
- [ ] **Step 2:** FAIL (`cd benchmark && dart test -x slow`).
- [ ] **Step 3:** Implementar.
- [ ] **Step 4: Corpus — obrigatório.**
  - Rodar `GALLEY_USER_EPUBS="$HOME/Imagens/epubs" GALLEY_USER_EPUBS_NO_COVER=<os 3 fragmentos> flutter test test/features/container/cover_corpus_test.dart`. Os fragmentos são os da auditoria §1.9 (`prologo.epub`, `appendix001.epub` e o terceiro, achado pela inspeção).
  - Esperado: **26/26**.
  - Rodar também com o `.corpus-cache/` público.
  - No relatório:
    - o placar;
    - os nomes dos 3 fragmentos;
    - a concordância da heurística (a meta da pesquisa é 321/330, e os discordantes devem ser o letreiro recusado pelo filtro).
- [ ] **Step 5: A/B.** Em `benchmark/`:
  - `dart run tool/bench.dart instructions --base origin/main --head HEAD`;
  - `dart run tool/bench.dart ab --base origin/main --head HEAD`.

  No relatório:
  - os deltas de `container/open-*` (critério: sem regressão nos livros com capa declarada) e de `container/opf-parse-large`;
  - `read-info` contra `open` em cada livro;
  - `shelf-300` com e sem capa.

  **Não** aplicar `perf-regression-accepted`: se o gate acusar, o relatório registra a causa (ex.: o passo 5 lendo um XHTML em livros `hm/*` sem capa declarada) para a decisão do usuário.
- [ ] **Step 6:** PASS (`cd benchmark && dart analyze --fatal-infos && dart test -x slow`; `flutter test test/features/container/cover_corpus_test.dart` sem as variáveis → pulado).
- [ ] **Step 7: Commit** `feat(benchmark): readInfo, estante, capa, sinopse e JSON; teste de corpus de capas`

---

### Task 14: Documentação e verificação final

**Modelo sugerido:** sonnet (revisão sonnet)

**Files:**
- Modify: `README.md`, `benchmark/README.md`, `docs/PENDENCIAS.md`

- [ ] **Step 1: `README.md`.** Em "Só o container":
  - `metadata.title`/`authors`/`series`/`descriptionText`;
  - `await book.readCover()`;
  - a estante com `Isolate.run(() => EpubBook.readInfo(p, withCover: true))` e `EpubInfo.toJson()`/`fromJson`;
  - a recomendação do hash do arquivo como chave do livro (§3);
  - a nota de que `fromJson` lança `FormatException`.
- [ ] **Step 2: `benchmark/README.md`.** Item novo na expansão permanente: os 18 ids, a mistura D10 e o checklist do PR (gates verdes, ou regressão aceita só pelo usuário, com os números da Task 13).
- [ ] **Step 3: `docs/PENDENCIAS.md`.** Seção nova "Beta 0.1.0 — metadados do livro":
  - **Fora da beta:**
    - layout fixo do EPUB 2 (`meta name="fixed-layout"`, `com.apple.ibooks.display-options.xml`);
    - acessibilidade tipada;
    - landmarks do nav na cascata;
    - `se:long-description` como campo;
    - modelo multiformato;
    - lista de candidatos de capa pública.
  - **Decisões do plano:** D1–D10.
  - **Medidas:** os da Task 13 (placar de capas, concordância e deltas).
  - **Pendências** que os relatórios das tasks trouxerem.
- [ ] **Step 4: Verificação**, todos com saída 0:
  - `dart format --output=none --set-exit-if-changed .`
  - `flutter analyze --fatal-infos`
  - `flutter test --exclude-tags heavy,golden`
  - `flutter test --tags golden`
  - `cd tool/api_surface && dart pub get && dart test`
  - `cd example && flutter analyze --fatal-infos && flutter test`
  - `cd benchmark && dart analyze --fatal-infos && dart test -x slow`
  - `cd benchmark/flutter_layout && flutter test`
- [ ] **Step 5: Commit** `docs(metadados): README, checklist do benchmark e pendências da beta`

---

## Ordem e paralelismo

Até 3 tasks por onda, cada uma no seu worktree, integradas na ordem do número. Nenhum par de uma onda edita o mesmo arquivo.

| Onda | Task | Arquivos que edita | Depende de |
|---|---|---|---|
| O1 | 1 | `language_tag.dart`, `language_tables.dart`, teste | — |
| O1 | 2 | `w3cdtf.dart`, `identifier_view.dart`, `epub_date.dart` e `epub_identifier.dart` (enums), testes | — |
| O1 | 3 | `description_text.dart`, teste | — |
| O2 | 4 | `deep_equality.dart`, os 5 modelos-folha novos, `epub_date.dart`, `epub_identifier.dart`, `series_reconcile.dart`, testes | 2 |
| O2 | 5 | `data/cover/image_sniffer.dart`, `cover_page_scanner.dart`, testes | — |
| O2 | 6 | `test/support/metadata_fixtures.dart`, `recording_byte_source.dart`, teste | — |
| O3 | 7 | `epub_metadata.dart`, `opf_metadata_parser.dart`, `opf_parser.dart`, `diagnostic_codes.dart`, `galley.dart`, superfície, `public_usage_test.dart`, testes do container | 1, 2, 3, 4, 6 |
| O4 | 8 | `domain/json/metadata_json.dart`, modelos (Task 4 e `epub_metadata.dart`), `rendition.dart`, `manifest.dart`, dourado, teste | 7 |
| O4 | 9 | `epub_cover.dart`, `cover_resolver.dart`, `opf_parser.dart`, `opf_document.dart`, `epub_book.dart`, `diagnostic_codes.dart`, `galley.dart`, superfície, `public_usage_test.dart`, testes de capa e do `epub_book` | 5, 6, 7 |
| O4 | 10 | `galley_controller.dart`, `chapter_pipeline.dart`, `paginator_factory.dart`, teste | 7 |
| O5 | 11 | `epub_info.dart`, `info_json.dart`, `epub_book.dart`, `diagnostic_codes.dart`, `galley.dart`, superfície, `public_usage_test.dart`, testes | 8, 9 |
| O6 | 12 | `example/**` | 11 |
| O6 | 13 | `benchmark/lib/src/suites/container_*.dart`, `benchmark/test/suites_test.dart`, `cover_corpus_test.dart` | 11 |
| O7 | 14 | `README.md`, `benchmark/README.md`, `PENDENCIAS.md` | 12, 13 |

- **Conferência:**
  - O `opf_parser.dart` está nas 7 (O3) e 9 (O4).
  - O `epub_book.dart` está nas 9 (O4) e 11 (O5).
  - `diagnostic_codes.dart`, `galley.dart`, superfície e `public_usage_test.dart` estão nas 7, 9 e 11, uma por onda.
  - Os modelos-folha estão nas 4 (O2) e 8 (O4).
  - `epub_date.dart`/`epub_identifier.dart` estão nas 2 (O1) e 4 (O2).
  - Na O4, a 8 não toca `galley.dart` nem `public_usage_test.dart` (a Task 11 acrescenta o uso do JSON).
- **Revisão:**
  - tasks de opus com revisor opus;
  - 1, 2 e 13 com revisor opus, apesar de sonnet na implementação;
  - 6, 10, 12 e 14 com revisor sonnet.
- **PR:**
  - os deltas da Task 13 e o placar de capas;
  - a nota de quebra de API (§12, commits `!`);
  - o rótulo `perf-regression-accepted` só se o usuário decidir.

## Autorrevisão (cobertura do spec)

| Requisito | Task |
|---|---|
| §2.1, §8.2 modelo tipado; regra de nulos; `meta` com refinadores; `otherMeta` e `role` removidos | 4, 7 |
| §2.2, §8.2 conveniências (`title`…`descriptionText`, `metaValues`) | 7 |
| §8.3 refinamentos, títulos, autores, datas, ISBN, idiomas, repetíveis, descrição, DC desconhecido | 1, 2, 4, 7 |
| §8.4, §9, §9.1, §9.2 capa (`EpubCover`, `readCover`, cascata 1–7, teto de páginas, farejo, filtros, segurança) | 5, 9 |
| §8.5 série e coleções | 4, 7 |
| §8.6 sinopse em texto | 3, 7 |
| §8.7 `EpubInfo`, `readInfo`/`readInfoFromBytes`, `info`, DRM, `withCover`, isolate | 11 |
| §8.8 exemplos de uso (página e estante) | 12, 14 |
| §2.5, §10 `==`/`hashCode`, JSON `v: 1`, crus + vistas, dourado, `FormatException` | 4, 8, 11 |
| §11 diagnósticos | 7, 9, 11 |
| §12 quebras, exports, ajustes internos (`opf_parser`, controller, benchmarks, `example/`, superfície) | 7, 9, 10, 11, 12 |
| §13 unidade, capa, fixtures reais, corpus, regressão do controller, arquitetura e API | 1–11, 13 |
| §14 benchmarks e gates | 7, 9 (parciais), 13 |
| §3/§17 layout fixo do EPUB 2 em `PENDENCIAS.md` | 14 |
| §16 riscos 1–7 | 9 e 13 (1); 7, 9 e 13 (2); 8 (3); 10 (4); 3 (5); 11 (6); 4 (7) |

**Nomes conferidos entre as tasks:**
- `normalizeLanguageTag`, `languagesView` e `debugSetLanguageTables`: Tasks 1, 7 e 8.
- `parseW3cdtf`, `identifierView` e `IdentifierView.labeledIsbn`: Tasks 2, 4 e 7.
- `descriptionToText`: Tasks 3, 7 e 13.
- `reconcileSeries` e `pickSeries`: Tasks 4 e 7.
- `sniffImage`, `scanCoverPage(strict:, guideTitlePage:)` e `CoverPageImage.paths`: Tasks 5, 9 e 13.
- `CoverResolver.resolveAtOpen`/`readCover`/`pagesRead`/`skipDeclared` e `kCoverPageBudget`: Tasks 9, 11 e 13.
- `encodeMetadata`/`decodeMetadata(root:)` e `kMetadataJsonVersion`: Tasks 8, 11 e 13.
- `RecordingByteSource`, `entriesRead`, `misfitEpub`, `shadowSlaveEpub`, `standardEbooksEpub(declaredCover:, titlepageMarked:)`, `gutenbergEpub` e `drmEpub`: Tasks 6, 7, 8, 9 e 11.
- `GuideReference`: Task 9.
- `_readPackage(tolerateDrm:)`: Task 11.
