# Galley — Issue #17: impressão do conteúdo da edição — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dar ao app uma identidade barata e estável da edição do livro (`contentFingerprint` em `EpubBook` e `EpubInfo`, `releaseIdentifier` em `EpubMetadata`) e usar essa impressão como chave interna das fontes embutidas, fechando a colisão do prefixo `gfXXXXXXXX-`.

**Architecture:** O hash FNV-1a sai do `style` para `lib/src/core/hash/` (32 e 64 bits). Uma função pura em `container/data/zip/content_fingerprint.dart` monta a entrada `galley-cf1` (bytes do OPF + um registro por caminho do manifest com CRC-32 e tamanho do diretório central, sem descomprimir nada) e devolve 16 hex. O `EpubBook` guarda os bytes do OPF e calcula a impressão só quando lida (`late final`); `_readInfo` e `info` passam o mesmo valor ao `EpubInfo`, que o leva no JSON como chave opcional. `releaseIdentifier` é uma vista derivada, como `isbn`/`date`. O `ChapterPipeline` passa a usar a impressão como `bookKey` do `BookStyleContext`.

**Tech Stack:** Dart ≥ 3.13 / Flutter (CI 3.47.5), Dart puro no container; `flutter_test`; `tool/api_surface` (analyzer); `benchmark/` (`tool/bench.dart`, `dart compile exe`).

**Spec:** `docs/superpowers/specs/2026-12-10-galley-issues-readlivra-design.md`, seção **#17** (a "Resposta posterior" prevalece). Avaliação de apoio (arquivo:linha): conferida contra a `main` 8174123; os números de linha abaixo valem para essa base.

**Decisões do plano** (o que o spec deixa ao construtor):
- **D1. Formato `galley-cf1`** (estável em toda a série; mudar o algoritmo seria um campo novo). Entrada do hash, nesta ordem:
  1. os 11 bytes ASCII `galley-cf1` seguidos de `0x00`;
  2. comprimento dos bytes do OPF (u64 little-endian) e os bytes do OPF **crus, como estão no zip** (sem decodificar);
  3. número de caminhos distintos do manifest (u32 LE);
  4. para cada caminho distinto (`ManifestItem.path`), em ordem de `String.compareTo`: comprimento UTF-8 (u32 LE) + bytes UTF-8 do caminho; depois `0x01` + CRC-32 (u32 LE) + tamanho descomprimido (u64 LE) se a entrada existe, ou só `0x00` se falta no zip.
  Hash: FNV-1a 64 (base `0xcbf29ce484222325`, primo `0x100000001b3`, `int` de 64 bits com estouro), saída em 16 hex minúsculos.
- **D2. Entrada de cada caminho** = `archive.entry(path) ?? archive.entryIgnoringCase(path)`, o mesmo que `resource()` acha, mas **sem reportar** `resource.caseMismatch` (o getter preguiçoso não pode criar diagnóstico depois da abertura). Caminhos repetidos no manifest entram uma vez.
- **D3. Bytes do OPF retidos** no `EpubBook` (`Uint8List _opfBytes`, alguns KB) para o getter síncrono não fazer I/O. O getter funciona depois de `close()` (não lê nada).
- **D4. Prefixo de fontes:** o `BookStyleContext` não muda (continua `gf` + FNV-1a 32 da chave + `-`, agora vindo de `core/hash`); só o `bookKey` do `ChapterPipeline` passa a ser `book.contentFingerprint`. Assim nenhum teste de estilo/layout que passa `bookKey` literal muda de saída.
- **D5. JSON:** chave `contentFingerprint` (string qualquer) opcional na raiz do `EpubInfo`; ausente → `null`; `v` não sobe; o dourado `info_v1.json` **não muda** (é ele que prova o JSON antigo → `null`).
- **D6. `releaseIdentifier`:** `'${uid.trim()}@${modified.raw.trim()}'` quando os dois existem e não ficam vazios; senão `null`. Sem checar a versão do EPUB (o parser lê `dcterms:modified` em qualquer versão).
- **D7. Medição em livros reais:** ferramenta nova `benchmark/tool/read_info_files.dart` (no molde de `tool/search_costs.dart`), compilada com `dart compile exe` em base e head; livros identificados só pelo `anonymousId` (12 hex do sha256), nunca por caminho ou título.
- **D8. Rascunho** em `<worktree>/.superpowers/rascunho/issue-17/` (ignorado pelo git).

## Global Constraints

- **Um PR por issue**; ordem do spec: #15 ∥ **#17** → #18 → #16 → #19. Este PR não toca no `GalleyController`, no `ReadingSnapshot` nem em `positionMismatch` (fora do escopo).
- **Versão 0.2.0**: entrada no `CHANGELOG.md` sob `## 0.2.0` (criar a seção no topo se ainda não existir).
- **Sem dependências novas.** Nenhum tipo público novo (sem `EpubEdition`, sem `sameContentAs`). API pública nova, só: `EpubBook.contentFingerprint` (`String`), `EpubInfo.contentFingerprint` (`String?`), `EpubMetadata.releaseIdentifier` (`String?`).
- **Hash:** FNV-1a de 64 bits em hexadecimal; uso não criptográfico; o pacote não roda na web.
- **O que entra na impressão:** os bytes do OPF mais, para cada item do manifest, caminho resolvido + CRC-32 + tamanho descomprimido do diretório central (sem descomprimir; item ausente com marca de ausente), ordenados por caminho. Arquivos fora do manifest ficam de fora sem lista de exclusões. Editar só os metadados **muda** a impressão.
- **`releaseIdentifier`** = `"<unique-identifier>@<dcterms:modified>"`, fora do JSON e do `==`.
- **Testes:** todo defeito provado por teste que falha antes da correção; os vizinhos do código mexido ganham testes de regressão. Testes em `test/` espelhando `lib/`.
- **Camadas:** feature-first + core + shared; `core/` não importa `features/`; `test/architecture/layering_test.dart` verde.
- **Docs:** dartdoc público em inglês, sem referência interna (`tool/api_surface/test/public_docs_*`); `doc/en` e `doc/pt-BR` mudam no mesmo commit; snippets compilados em `doc/snippets/`.
- **Pendências:** `docs/PENDENCIAS.md` atualizado no PR (recomendação ao readlivra e nota do cache de layout).
- **Gates:** bench-pr `instructions` e `ab`. Regressão > 0,5% em instruções só passa com aceite **do usuário**, registrado no PR.
- **Commits** Conventional Commits em pt-BR; comentários de código em pt-BR.
- **Push e PR só com OK do usuário.** Repositório público: nada de dado pessoal (nem caminho nem título dos livros medidos).

## Review Focus

1. **Item do manifest com caixa diferente da entrada do zip** (`Text/Ch1.xhtml` × `text/ch1.xhtml`). Esperado: a impressão usa o CRC da entrada achada sem caixa (igual ao `resource()`) e ler `contentFingerprint` não acrescenta nenhum diagnóstico. (Task 3.)
2. **Dois itens do manifest com o mesmo `href`.** Esperado: o caminho entra uma vez; a impressão é a mesma em `open` e `readInfo`; nada lança. (Tasks 2 e 3.)
3. **Item remoto ou ausente do zip** (`href="http://…"` ou arquivo apagado). Esperado: entra com a marca de ausente, sem exceção e sem diagnóstico novo; acrescentar o arquivo depois muda a impressão. (Task 3.)
4. **Caminho não ASCII** (`Imagens/ação.jpg`, nome CP437 sem flag UTF-8). Esperado: impressão estável e igual entre `open(path)`, `fromBytes`, `readInfo` e `readInfoFromBytes`. (Tasks 2 e 3.)
5. **JSON de outro produtor com `contentFingerprint` não string** (número, objeto). Esperado: `FormatException` citando `contentFingerprint`; `null` explícito ou chave ausente dão `null`. (Task 3.)

---

## Estrutura de arquivos

```
lib/src/core/hash/fnv1a.dart                                   # novo: Fnv1a64, fnv1a32Hex, fnv1a64Hex (1)
lib/src/features/style/data/book_style_context.dart            # usa core/hash; tira _fnv1a32Hex (1)
lib/src/features/container/data/zip/content_fingerprint.dart   # novo: computeContentFingerprint (2)
lib/src/features/container/domain/epub_book.dart               # _opfBytes, contentFingerprint, _readInfo/info (3)
lib/src/features/container/domain/models/epub_info.dart        # campo contentFingerprint, ==, hash, toString, doc (3)
lib/src/features/container/domain/json/info_json.dart          # chave opcional (3)
lib/src/features/container/domain/models/epub_metadata.dart    # releaseIdentifier; doc de uniqueIdentifier (4)
lib/src/features/reader/data/chapter_pipeline.dart:277         # bookKey = contentFingerprint; debugFontPrefix (5)
doc/en|pt-BR/metadata-and-shelf.md, doc/snippets/metadata_and_shelf.dart, CHANGELOG.md,
docs/PENDENCIAS.md, specs de metadados §3 e SP7 §8.4             # (6)
benchmark/tool/read_info_files.dart, benchmark/README.md        # medição em livros reais (7)
```

---

### Task 1: FNV-1a em `core/hash`

**Files:**
- Create: `lib/src/core/hash/fnv1a.dart`
- Modify: `lib/src/features/style/data/book_style_context.dart:55-56, 243-250` (apaga `_fnv1a32Hex`, usa o de `core`)
- Test: `test/core/hash/fnv1a_test.dart`; regressão: `test/features/style/style_document_test.dart`

**Interfaces:**
- Produces:
  - `String fnv1a32Hex(List<int> bytes)` — 8 hex minúsculos.
  - `final class Fnv1a64 { void addByte(int b); void addBytes(List<int> bytes); void addUint32(int v); void addUint64(int v); String toHex(); }` — `addUint32`/`addUint64` em little-endian; `toHex()` = 16 hex minúsculos.
  - `String fnv1a64Hex(List<int> bytes)` — atalho sobre `Fnv1a64`.

- [ ] **Step 1: Testes que falham** (`test/core/hash/fnv1a_test.dart`; vetores oficiais do FNV)

```dart
test('fnv1a32Hex: vetores de referência', () {
  expect(fnv1a32Hex(const []), '811c9dc5');
  expect(fnv1a32Hex(utf8.encode('a')), 'e40c292c');
  expect(fnv1a32Hex(utf8.encode('foobar')), 'bf9cf968');
});
test('fnv1a64Hex: vetores de referência', () {
  expect(fnv1a64Hex(const []), 'cbf29ce484222325');
  expect(fnv1a64Hex(utf8.encode('a')), 'af63dc4c8601ec8c');
  expect(fnv1a64Hex(utf8.encode('foobar')), '85944171f73967e8');
});
test('Fnv1a64: addUint32/addUint64 = bytes little-endian', () {
  final a = Fnv1a64()..addUint32(0x01020304)..addUint64(0x0A0B0C0D0E0F1011);
  final b = Fnv1a64()..addBytes([4, 3, 2, 1, 0x11, 0x10, 0x0F, 0x0E, 0x0D, 0x0C, 0x0B, 0x0A]);
  expect(a.toHex(), b.toHex());
});
test('toHex com bit alto ligado: 16 dígitos, sem sinal', () {
  // 'a' dá af63…, cujo bit 63 está ligado: o int é negativo.
  expect(fnv1a64Hex(utf8.encode('a')), matches(RegExp(r'^[0-9a-f]{16}$')));
});
```

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/core/hash/fnv1a_test.dart`
Expected: FAIL (arquivo `fnv1a.dart` inexistente).

- [ ] **Step 3: Implementar `lib/src/core/hash/fnv1a.dart`**

Multiplicação no `int` nativo de 64 bits (estoura módulo 2^64). `toHex()` pelas duas metades de 32 bits (`h >>> 32` e `h & 0xFFFFFFFF`, cada uma com `padLeft(8, '0')`), porque `toRadixString` de um `int` negativo sai com sinal. `fnv1a32Hex` mantém o corpo atual de `_fnv1a32Hex`, mas sobre `List<int>`.

- [ ] **Step 4: `BookStyleContext` usa o de `core`**

`fontPrefix = 'gf${fnv1a32Hex(utf8.encode(bookKey))}-'`; apagar `_fnv1a32Hex`. Saída idêntica à de antes.

- [ ] **Step 5: Teste de regressão do prefixo** (em `style_document_test.dart`, grupo do `fontPrefix`)

```dart
test('fontPrefix não mudou com a troca para core/hash', () {
  final c = BookStyleContext(resolve: (_) => null, bookKey: 'livro-teste');
  // Valor calculado pela implementação antiga (_fnv1a32Hex) antes da troca.
  expect(c.fontPrefix, 'gf<valor de antes>-');
});
```
Calcular `<valor de antes>` rodando o teste **antes** do Step 4 (com `print`) e fixar o literal.

- [ ] **Step 6: Rodar**

Run: `flutter test test/core/hash test/features/style test/architecture/layering_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add lib/src/core/hash test/core/hash lib/src/features/style/data/book_style_context.dart test/features/style/style_document_test.dart
git commit -m "refactor(core): FNV-1a de 32 e 64 bits em core/hash"
```

---

### Task 2: cálculo puro da impressão (`galley-cf1`)

**Files:**
- Create: `lib/src/features/container/data/zip/content_fingerprint.dart`
- Test: `test/features/container/data/zip/content_fingerprint_test.dart`

**Interfaces:**
- Consumes: `Fnv1a64` (Task 1); `ZipEntry` (`name`, `crc32`, `uncompressedSize`).
- Produces:
  `String computeContentFingerprint({required Uint8List opfBytes, required Iterable<String> manifestPaths, required ZipEntry? Function(String path) entryOf})` — formato D1; caminhos deduplicados e ordenados por `String.compareTo`.

- [ ] **Step 1: Testes que falham** (entradas `ZipEntry` montadas à mão; helper `entry(name, crc, size)`)

- `formato galley-cf1: igual ao hash da entrada montada no teste` — o teste monta, **com o próprio código**, os bytes de D1 para `opfBytes = utf8.encode('<package/>')`, caminhos `['b.xhtml', 'Imagens/ação.jpg', 'falta.css']` (os dois primeiros presentes, `falta.css` ausente) e compara `computeContentFingerprint(...)` com `fnv1a64Hex(bytesMontados)`.
- `16 hex minúsculos` — `matches(RegExp(r'^[0-9a-f]{16}$'))`.
- `ordem dos caminhos não importa` — `['a', 'b']` × `['b', 'a']` → iguais.
- `caminho repetido entra uma vez` — `['a', 'a', 'b']` × `['a', 'b']` → iguais.
- `mudam a impressão` (um `expect(..., isNot(base))` por caso): 1 byte do OPF; CRC de um item; tamanho de um item; nome de um item; item presente → ausente; um caminho a mais.
- `entryOf é chamado só com caminhos do manifest` — `entryOf` que registra as chamadas; o conjunto chamado = caminhos distintos.

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/container/data/zip/content_fingerprint_test.dart`
Expected: FAIL (função inexistente).

- [ ] **Step 3: Implementar `computeContentFingerprint`** em `content_fingerprint.dart`, exatamente D1. Comentário de cabeçalho em pt-BR descrevendo o formato e dizendo que ele é estável (mudança = campo novo).

- [ ] **Step 4: Rodar**

Run: `flutter test test/features/container/data/zip/ test/architecture/layering_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/container/data/zip/content_fingerprint.dart test/features/container/data/zip/content_fingerprint_test.dart
git commit -m "feat(container): cálculo da impressão do conteúdo (galley-cf1, FNV-1a 64)"
```

---

### Task 3: `contentFingerprint` em `EpubBook`, `EpubInfo` e no JSON

**Files:**
- Modify: `lib/src/features/container/domain/epub_book.dart` (`_Package` ganha `Uint8List opfBytes`; `_readPackage:306-320` guarda os bytes antes do `decodeText`; construtor `EpubBook._` recebe `_opfBytes`; `_readInfo:242-252` e `info:397-405` passam `contentFingerprint`)
- Modify: `lib/src/features/container/domain/models/epub_info.dart` (campo, `==`, `hashCode`, `toString`, dartdoc da classe 19-22)
- Modify: `lib/src/features/container/domain/json/info_json.dart` (`encodeInfo`/`decodeInfo`)
- Test: `test/features/container/domain/epub_book_fingerprint_test.dart` (novo); `test/features/container/domain/epub_info_test.dart`; `test/features/container/domain/json/info_json_test.dart`

**Interfaces:**
- Consumes: `computeContentFingerprint` (Task 2).
- Produces:
  - `EpubBook`: `late final String contentFingerprint` — calculado na primeira leitura com `entryOf: (p) => _archive.entry(p) ?? _archive.entryIgnoringCase(p)` e `manifestPaths: manifest.values.map((i) => i.path)`.
  - `EpubInfo({…, this.contentFingerprint})` e `final String? contentFingerprint`.
  - JSON: `'contentFingerprint': ?info.contentFingerprint` / `r.optString('contentFingerprint')`.

Dartdoc público (inglês), em `EpubBook.contentFingerprint`: identifica o **conteúdo** (OPF + recursos do manifest), não o arquivo; reempacotar mantém, mudar qualquer recurso do manifest ou o OPF (inclusive só metadados) muda; 16 hex, não criptográfico, estável entre versões do Galley; calculado na primeira leitura sem ler nada do arquivo; não deduplica a estante nem é chave primária obrigatória. Em `EpubInfo.contentFingerprint`: o mesmo valor; `null` só em JSON gravado antes do campo. Trocar a recomendação do dartdoc da classe `EpubInfo` (linhas 19-22) para a impressão, com o hash do arquivo como alternativa para integridade.

- [ ] **Step 1: Helper de teste** em `epub_book_fingerprint_test.dart`: `Uint8List pack(Map<String, List<int>> files, {List<String>? order, bool deflate = true, bool dataDescriptor = false, bool zip64 = false})` sobre `ZipBuilder` (mimetype stored primeiro, `container.xml` para `OEBPS/content.opf`). Livro-base: OPF de `opf3` com 2 XHTML, 1 CSS e 1 imagem PNG pequena no manifest.

- [ ] **Step 2: Testes que falham** (cada um compara `(await EpubBook.fromBytes(x)).contentFingerprint`)

- `reempacotar mantém`: outra ordem das entradas; tudo stored × deflate; `dataDescriptor: true`; `zip64: true` → todos iguais ao base.
- `fora do manifest não conta`: acrescentar `calibre_bookmarks.txt`, `.DS_Store`, `__MACOSX/OEBPS/._c1.xhtml` e entradas de diretório `OEBPS/` e `OEBPS/Text/` → igual.
- `mudam`: 1 byte num XHTML; só o `dc:title` no OPF; um item novo no manifest; o arquivo de um item apagado do zip × presente.
- `mesmo valor nos cinco caminhos`: `open(path)` (arquivo em `Directory.systemTemp.createTempSync`), `fromBytes`, `readInfo(path)`, `readInfoFromBytes`, `book.info.contentFingerprint` → todos iguais.
- `caixa diferente` (Review Focus 1): manifest `Text/Ch1.xhtml`, entrada `text/ch1.xhtml` → impressão ≠ a do mesmo OPF com a entrada apagada; `book.diagnostics.length` igual antes e depois de ler o getter.
- `href repetido` (Review Focus 2): dois itens com o mesmo `href` → `open` e `readInfoFromBytes` dão o mesmo valor, sem exceção.
- `item remoto ou ausente` (Review Focus 3): item `href="http://example.com/x.css"` → não lança, nenhum diagnóstico novo ao ler o getter; acrescentar ao zip o arquivo de um item ausente muda a impressão.
- `caminho não ASCII` (Review Focus 4): item `Imagens/ação.png` (nome UTF-8) e um livro com nome CP437 via `ZipBuilder.addRawName` → mesmo valor em `fromBytes`, `readInfoFromBytes` e `open(path)`.
- `DRM`: livro com `META-INF/rights.xml` → `readInfoFromBytes(...).contentFingerprint` casa `^[0-9a-f]{16}$` e `drmProtected` é `true`.
- `getter não faz I/O`: `EpubBook.fromSource(CountingByteSource(...))`; `reads`/`bytesRead` iguais antes e depois de ler `contentFingerprint`.
- `readInfo não lê os itens`: livro com imagem stored de 256 KiB de bytes pseudoaleatórios (`Random(17)`) no manifest, sem marca de capa; `readInfoFromSource(CountingByteSource)` → `bytesRead < 256 * 1024`.
- `depois de close`: o valor lido depois de `close()` é igual ao de antes e não lança.

Em `epub_info_test.dart`:
- `Isolate.run(readInfo) devolve contentFingerprint` (junto do teste existente da linha ~201).
- `== e hashCode consideram contentFingerprint` (dois `EpubInfo` iguais exceto o campo → diferentes); `toString` contém o valor.

Em `info_json_test.dart`:
- `ida e volta com contentFingerprint` → `fromJson(toJson(x)) == x` e `toJson()['contentFingerprint'] == x.contentFingerprint`.
- `sem o campo, toJson não tem a chave`.
- `dourado v1 antigo sem a chave → null` (o `info_v1.json` não muda; `_goldenModel()` segue sem o campo).
- `contentFingerprint não string → FormatException` (Review Focus 5): `42` e `{}` → `throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('contentFingerprint')))`; `null` explícito → `null`.

- [ ] **Step 3: Rodar e ver falhar**

Run: `flutter test test/features/container/domain/epub_book_fingerprint_test.dart test/features/container/domain/epub_info_test.dart test/features/container/domain/json/info_json_test.dart`
Expected: FAIL (não compila: `contentFingerprint` inexistente).

- [ ] **Step 4: Implementar** conforme os Files/Interfaces acima (D2, D3, D5).

- [ ] **Step 5: Rodar os novos e os vizinhos**

Run: `flutter test test/features/container test/architecture`
Expected: PASS (inclui `epub_book_test`, `epub_book_cover_test`, `metadata_json_test`, `counters_test`, `fuzz_test` do container sem mudança).

- [ ] **Step 6: Superfície pública**

Run: `flutter pub get && (cd tool/api_surface && dart test)`
Expected: PASS (nenhum tipo novo; `public_docs_container_test` aceita o dartdoc).

- [ ] **Step 7: Commit**

```bash
git add lib/src/features/container test/features/container
git commit -m "feat(container): contentFingerprint em EpubBook e EpubInfo (JSON opcional)"
```

---

### Task 4: `EpubMetadata.releaseIdentifier`

**Files:**
- Modify: `lib/src/features/container/domain/models/epub_metadata.dart` (vista perto de `isbn`, linhas ~199-203; dartdoc de `uniqueIdentifier` 105-110)
- Test: `test/features/container/domain/models/epub_metadata_test.dart`; `test/features/container/data/parsers/opf_metadata_parser_test.dart`

**Interfaces:**
- Produces: `late final String? releaseIdentifier` (D6).

Dartdoc (inglês): o *Release Identifier* do EPUB 3 (`unique-identifier` + `@` + `dcterms:modified`), identifica uma versão publicada; `null` se faltar um dos dois; derivado, fora do JSON e do `==`. Citar a versão da especificação que define o termo: conferir no EPUB 3.3 (W3C); se o termo não estiver lá, citar o EPUB 3.0.1. O dartdoc de `uniqueIdentifier` passa a apontar para `EpubBook.contentFingerprint` como chave de edição/cache, mantendo o hash do arquivo como alternativa de integridade.

- [ ] **Step 1: Testes que falham**

```dart
test('releaseIdentifier: uid@modified do OPF 3', () async {
  final m = parse(opf3());   // helper existente do arquivo de teste
  expect(m.releaseIdentifier,
      'urn:uuid:12345678-1234-1234-1234-123456789abc@2024-01-01T00:00:00Z');
});
test('releaseIdentifier: EPUB 2 sem dcterms:modified → null', () {
  expect(parse(opf2()).releaseIdentifier, isNull);
});
test('releaseIdentifier: EPUB 2 com dcterms:modified → não nulo (sem checar versão)', () {
  final m = parse(opf2(extraMetadata: '<meta property="dcterms:modified">2020-05-05T00:00:00Z</meta>'));
  expect(m.releaseIdentifier, endsWith('@2020-05-05T00:00:00Z'));
});
test('releaseIdentifier: espaços nas pontas saem', () {
  final m = EpubMetadata(uniqueIdentifier: ' id ', modified: EpubDate(raw: ' 2024-01-01T00:00:00Z '));
  expect(m.releaseIdentifier, 'id@2024-01-01T00:00:00Z');
});
test('releaseIdentifier: falta uid, falta modified ou raw em branco → null', () {
  final d = EpubDate(raw: '2024-01-01T00:00:00Z');
  expect(EpubMetadata(modified: d).releaseIdentifier, isNull);
  expect(EpubMetadata(uniqueIdentifier: 'id').releaseIdentifier, isNull);
  expect(EpubMetadata(uniqueIdentifier: 'id', modified: EpubDate(raw: '  ')).releaseIdentifier, isNull);
  expect(EpubMetadata(uniqueIdentifier: ' ', modified: d).releaseIdentifier, isNull);
});
test('releaseIdentifier fora do JSON e recalculado no fromJson', () {
  final m = parse(opf3());
  expect(m.toJson().containsKey('releaseIdentifier'), isFalse);
  expect(EpubMetadata.fromJson(m.toJson()).releaseIdentifier, m.releaseIdentifier);
});
```
(Use o helper de parse que `opf_metadata_parser_test.dart` já tem para os casos de OPF; os casos com construtor ficam em `epub_metadata_test.dart`.)

- [ ] **Step 2: Rodar e ver falhar**

Run: `flutter test test/features/container/domain/models/epub_metadata_test.dart test/features/container/data/parsers/opf_metadata_parser_test.dart`
Expected: FAIL (não compila).

- [ ] **Step 3: Implementar** a vista (D6).

- [ ] **Step 4: Rodar** `flutter test test/features/container/domain test/features/container/data/parsers` e `(cd tool/api_surface && dart test)` → PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/src/features/container/domain/models/epub_metadata.dart test/features/container
git commit -m "feat(container): EpubMetadata.releaseIdentifier (uid@dcterms:modified)"
```

---

### Task 5: prefixo de fontes pela impressão (colisão)

**Files:**
- Modify: `lib/src/features/reader/data/chapter_pipeline.dart:277` (`bookKey: book.contentFingerprint`) e getter de teste perto de `debugMatchCount` (~312)
- Test: `test/features/reader/data/chapter_pipeline_font_prefix_test.dart` (novo)

**Interfaces:**
- Consumes: `EpubBook.contentFingerprint` (Task 3).
- Produces: `@visibleForTesting String get debugFontPrefix => _context.fontPrefix;`

- [ ] **Step 1: Acrescentar só o getter `debugFontPrefix`** (sem mudar o `bookKey`), para o teste compilar contra o comportamento antigo.

- [ ] **Step 2: Testes** (dois livros com `buildEpub`, OPF em `OEBPS/content.opf`, uma CSS com `@font-face { font-family: Body; src: url(f.ttf) }` e `f.ttf` de bytes diferentes em cada um; `ChapterPipeline.start(book, preferences: const ReaderPreferences(), environment: kLayoutTestEnvironment, sink: const NullDiagnosticSink())`)

- `livros sem unique-identifier, mesmo caminho do OPF, conteúdo diferente → prefixos diferentes` (OPF sem `dc:identifier`, escrito à mão no teste).
- `livros com o mesmo uid e conteúdo diferente → prefixos diferentes`.
- `o mesmo livro aberto duas vezes (fromBytes) → mesmo prefixo` (regressão do `FontLoadCache`: reabrir acerta o cache).
- `prefixo = 'gf' + fnv1a32Hex(utf8.encode(book.contentFingerprint)) + '-'`.

- [ ] **Step 3: Rodar e ver falhar**

Run: `flutter test test/features/reader/data/chapter_pipeline_font_prefix_test.dart`
Expected: FAIL nos dois primeiros (prefixos iguais: a colisão de hoje) e no quarto.

- [ ] **Step 4: Trocar o `bookKey`** em `chapter_pipeline.dart:277` por `book.contentFingerprint`.

- [ ] **Step 5: Rodar o novo e os vizinhos**

Run: `flutter test test/features/reader test/features/layout/data test/features/style`
Expected: PASS (incluem `paginator_factory_test` e `isolate_chapter_source_test`, que cobrem o cache de fontes e o worker que reabre o livro pela `origin`). Se algum instantâneo de saída do pipeline trouxer o prefixo antigo, regerar só ele e dizer qual no commit.

- [ ] **Step 6: Commit**

```bash
git add lib/src/features/reader/data/chapter_pipeline.dart test/features/reader/data/chapter_pipeline_font_prefix_test.dart
git commit -m "fix(reader): prefixo das fontes embutidas pela impressão do conteúdo"
```

---

### Task 6: guias, CHANGELOG, specs e pendências

**Files:**
- Modify: `doc/en/metadata-and-shelf.md` (seção "The book's key", ~85-87) e `doc/pt-BR/metadata-and-shelf.md` ("A chave do livro", ~85-87), no mesmo commit
- Modify: `doc/snippets/metadata_and_shelf.dart` (região nova `edition-key` se o guia ganhar bloco de código)
- Modify: `CHANGELOG.md`; `docs/superpowers/specs/2026-12-08-galley-metadados-design.md:32`; `docs/superpowers/specs/2026-12-02-galley-sp7-leitura-design.md:140`; `docs/PENDENCIAS.md:465-466, 761-764`
- Test: `test/docs/snippets_test.dart` (existente)

**Interfaces:**
- Consumes: os três membros públicos das Tasks 3 e 4.

- [ ] **Step 1: Guias EN e pt-BR.** A seção passa a dizer: chave de edição/cache = `contentFingerprint` (do `readInfo` ou do livro aberto); o que muda e o que não muda a impressão (reempacotar não; qualquer recurso do manifest ou o OPF, inclusive só metadados, sim); compare a impressão gravada com a do livro antes de restaurar uma posição; `releaseIdentifier` para mostrar/comparar a versão declarada pelo editor; hash do arquivo (SHA-256) quando o app precisa de integridade; nada disso deduplica a estante. Snippet curto (região `edition-key`) com `final info = await EpubBook.readInfo(path); if (info.contentFingerprint != saved.fingerprint) { … }`.

- [ ] **Step 2: Rodar o teste dos snippets**

Run: `flutter test test/docs/snippets_test.dart`
Expected: PASS.

- [ ] **Step 3: CHANGELOG** em `## 0.2.0`: uma linha para `contentFingerprint` (`EpubBook`, `EpubInfo`, chave opcional no JSON v1) e uma para `EpubMetadata.releaseIdentifier`; uma linha de correção: fontes embutidas de livros diferentes sem identificador não colidem mais.

- [ ] **Step 4: Specs e pendências.**
  - spec de metadados linha 32: nota datada "Revisto em 2026-12-10 (#17): `contentFingerprint` é a identidade de conteúdo da edição; não deduplica a estante e não é chave primária obrigatória."
  - SP7 §8.4 linha 140: nota de que o Galley passou a fornecer `contentFingerprint` (#17) e que `fileHash` fica opcional.
  - `PENDENCIAS.md:761-764`: recomendação ao readlivra troca `fileHash` por `contentFingerprint` (hash do arquivo opcional).
  - `PENDENCIAS.md:465-466`: anotar que a parte "livro" da chave do cache de layout em disco seria a `contentFingerprint`.

- [ ] **Step 5: Commit**

```bash
git add doc CHANGELOG.md docs
git commit -m "docs: impressão do conteúdo como chave de edição (EN/pt-BR), CHANGELOG e pendências"
```

---

### Task 7: medição do `readInfo` em três livros reais

**Files:**
- Create: `benchmark/tool/read_info_files.dart`
- Modify: `benchmark/README.md` (uma linha ao lado de `tool/search_costs.dart`, ~923)

**Interfaces:**
- Consumes: só API que já existe na `main` (`EpubBook.readInfo`, `EpubBook.open`, `manifest`), para compilar igual em base e head; `anonymousId` de `package:galley_benchmark/src/corpus/private_corpus.dart`.
- Produces: CLI `read_info_files [--reps N] [--warmup W] <livro.epub>...` (padrões `--reps 200`, `--warmup 20`). Por livro, uma linha:
  `id=<12 hex> mib=<x.xx> items=<n> images=<n> median-us=<x.x> p90-us=<x.x>`
  (`items` = `manifest.length`; `images` = itens com `mediaType` começando por `image/`; contagem feita com um `open` antes de medir; o tempo é de `readInfo(path)` sem capa, com `Stopwatch`, depois do aquecimento). Nunca imprime caminho nem título.

- [ ] **Step 1: Escrever a ferramenta**, com cabeçalho no molde de `tool/search_costs.dart` (comando de compilação e uso).

- [ ] **Step 2: Conferir** `cd benchmark && dart analyze --fatal-infos tool/read_info_files.dart` → sem problemas.

- [ ] **Step 3: Escolher os três livros** do acervo do mantenedor (`$GALLEY_PRIVATE_CORPUS`): **pequeno** (< 1 MiB, < 50 itens), **médio** (2–10 MiB, 50–300 itens), **grande com muitas imagens** (≥ 30 MiB e ≥ 200 imagens, por exemplo uma light novel ilustrada ou um livro de arte). Guardar os caminhos em variáveis de shell (`P`, `M`, `G`); não commitar.

- [ ] **Step 4: Medir base × head, intercalado** (5 processos por lado)

```bash
R=.superpowers/rascunho/issue-17
git worktree add "$R/base" origin/main
cp benchmark/tool/read_info_files.dart "$R/base/benchmark/tool/"
(cd "$R/base/benchmark" && dart pub get && dart compile exe tool/read_info_files.dart -o ../../ri-base)
(cd benchmark && dart pub get && dart compile exe tool/read_info_files.dart -o "../$R/ri-head")
for i in 1 2 3 4 5; do
  "$R/ri-base" "$P" "$M" "$G" >> "$R/base.txt"
  "$R/ri-head" "$P" "$M" "$G" >> "$R/head.txt"
done
git worktree remove "$R/base"
```
Expected: por livro, a mediana das 5 medianas do head fica perto da base (alvo do spec: cerca de +1%); o Δ do livro grande não cresce com o tamanho das imagens, só com o número de itens.

- [ ] **Step 5: Tabela para o PR** (guardar em `$R/medicao.md`):

```
| livro | id | MiB | itens | imagens | base µs | head µs | Δ |
| pequeno | … | … | … | … | … | … | …% |
| médio | … |
| grande | … |
```
Mediana das 5 medianas por lado; `Δ = head/base − 1`. Δ acima de +3% em qualquer livro: parar e relatar ao controlador antes do PR.

- [ ] **Step 6: README do benchmark** — uma linha: `dart compile exe tool/read_info_files.dart -o /tmp/ri && /tmp/ri <epub>...` (custo do `readInfo` por livro, base × head à mão; livros só pelo id anônimo).

- [ ] **Step 7: Commit**

```bash
git add benchmark/tool/read_info_files.dart benchmark/README.md
git commit -m "chore(benchmark): ferramenta de tempo do readInfo por livro"
```

---

### Task 8: fechamento (suíte, gates e PR)

**Files:** nenhum novo (só correções que a suíte apontar).

- [ ] **Step 1: Suíte e estilo**

Run: `flutter test --exclude-tags heavy,golden && flutter analyze --fatal-infos && dart format --output=none --set-exit-if-changed .`
Expected: tudo verde.

- [ ] **Step 2: API pública e docs**

Run: `flutter pub get && (cd tool/api_surface && dart test)`
Expected: PASS.

- [ ] **Step 3: Gates de benchmark** (o PR toca container e leitura)

```bash
R="$PWD/.superpowers/rascunho/issue-17"
cd benchmark
dart run tool/bench.dart instructions --base origin/main --head HEAD --counter perf --out "$R/instr.json" --report "$R/instr.md"
dart run tool/bench.dart ab --base origin/main --head HEAD --out "$R/ab.json" --report "$R/ab.md"
```
Expected: `container/read-info-*`, `container/shelf-300` e `container/shelf-300-with-cover` com até cerca de +1% em instruções (acima do limite de 0,5%: **o aceite é do usuário**, registrado no PR com o número); `container/open-*` ≈ 0 (cálculo preguiçoso); `reading/*` dentro do limite (a impressão é calculada uma vez por livro no worker); `ab` sem IC inteiro acima de +5%. Qualquer outra regressão: parar e relatar.

- [ ] **Step 4: Revisão final da branch** por um revisor novo (modelo mais capaz), contra o spec #17 e este plano.

- [ ] **Step 5: PR — só com OK do usuário.** Um PR contra a `main`, título `feat(container): impressão do conteúdo da edição e releaseIdentifier (#17)`. Corpo curto:
  - **Problema:** o app não tinha identidade barata da edição; o prefixo das fontes embutidas colidia entre livros sem identificador.
  - **Mudança:** os três membros públicos; formato `galley-cf1` (OPF + CRC-32/tamanho do diretório central, FNV-1a 64); prefixo das fontes pela impressão.
  - **Testes:** o teste da colisão que falhava antes; reempacotar mantém; fora do manifest não conta; JSON v1 antigo → `null`.
  - **Medição do `readInfo`:** a tabela da Task 7.
  - **Gates:** números do `instructions` e do `ab` e o aceite do usuário, se houver.
  - `Fixes #17`.

---

## Self-review (feito)

- **Cobertura do spec #17:** API `EpubBook`/`EpubInfo`/`EpubMetadata` (Tasks 3, 4); composição da impressão e FNV-1a 64 (Tasks 1, 2); JSON opcional sem subir `v` e `releaseIdentifier` fora do JSON/`==` (Tasks 3, 4); colisão do prefixo com teste que falha antes (Task 5); medição em três livros reais (Task 7); revisão da decisão anterior registrada (Task 6); fora do escopo respeitado (nada no controller).
- **Tipos:** `computeContentFingerprint`, `Fnv1a64`, `fnv1a32Hex`, `fnv1a64Hex`, `contentFingerprint`, `releaseIdentifier`, `debugFontPrefix` usados com o mesmo nome e tipo em todas as tasks.
- **Ponto a confirmar na execução:** se o EPUB 3.3 ainda define o termo *Release Identifier* (Task 4 diz o que fazer nos dois casos).
