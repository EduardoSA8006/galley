# XML próprio nos capítulos, parte B, PRs 1 e 2 (0.4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** os capítulos deixam de usar o `package:xml`, que sai das dependências do pacote, com a mesma árvore e os mesmos diagnósticos de hoje.

**Architecture:** primeiro, uma coleção de 115 entradas e uma cópia congelada do leitor atual fixam o comportamento (PR 1). Depois, uma tabela de entidades própria e a troca do `parseEvents` pelo `XmlTokenizer` no `EventAdapter`, com a política de reparo intacta (PR 2). Nenhum conserto de XML quebrado entra aqui.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (CI em 3.50.4), `flutter_test`; oráculo dos testes: `xml` 6.6.1.

**Spec:** `docs/superpowers/specs/2027-01-01-galley-xml-parte-b-design.md`. Símbolos e linhas: `main` em f625ea9f; localizar pelo símbolo.

## Global Constraints

- Sem dependência nova nem API pública nova: `tool/api_surface` sem diferença.
- Mesma árvore (ids, atributos, texto, `virtual`), mesmo `recovered`, mesmos diagnósticos: código, severidade, local e ordem. Só pode mudar o **texto** do erro de XML dentro da mensagem de `document.recovered` e `document.unparseable`.
- Expectativa de teste existente que precise mudar, fora as listadas na Task 6, é divergência: parar e explicar.
- `galley-cf1` e a abertura não mudam.
- Nada recursivo nem estado global mutável em `core/xml`. A tabela de entidades é um `final` preguiçoso, imutável depois de montado. Tempo linear em entrada forjada.
- Não copiar código GPL/AGPL. Não propor `xml` 7.x.
- O port descartável (`.superpowers/release-0.4.0/xml-sonda/port.patch`, no checkout principal) serve de consulta, **menos** nas regras de doctype e declaração do `_runStrict`, que estão erradas nele (Review Focus 1). O código do produto é escrito de novo, com o teste antes.
- Gates do CI: instruções até +0,5% e checksum igual em todo benchmark; `ab` até 5%. Não usar `perf-regression-accepted`.
- Testes locais focados: `nice -n 19 flutter test --concurrency=1 <arquivos>` ("rodar", abaixo). Suíte completa só no CI. Corrida pesada: uma por vez, com `flock` na fila do checkout principal. Nunca `pkill`.
- Livros do corpus são só leitura e não confiáveis. Falha de teste não imprime trecho de livro nem caminho.
- Antes de cada commit: `dart format` nos arquivos tocados e `flutter analyze --fatal-infos`.
- Commits em pt-BR, sem Co-Authored-By nem atribuição ao Claude; nunca `--no-verify`. Mensagens de erro em inglês; comentários em português; CHANGELOG em inglês.

## Review Focus

Entradas que nenhum caso da coleção cobre; cada uma tem teste na tarefa indicada.

1. Declaração ou doctype **dentro** de elemento: o capítulo continua **bem formado**, como hoje, e a marcação é só descartada e contada. O `XmlAnnotator` do `xml` 6.6.1 valida doctype e declaração apenas com a pilha de elementos vazia. Quem os recusa ali é o `XmlDocument.parse`, que `xml_parser.dart` imita; os capítulos usam o `parseEvents` (Tasks 2 e 6).
2. Texto antes da raiz, segunda raiz e documento vazio, estritos e tolerantes (Tasks 2 e 6).
3. CR sozinho e CRLF antes do defeito: a linha é a mesma de hoje (Task 2).
4. SVG solto como capítulo e `image_header`, que também chamam `parseDocumentBytes` (Task 2, sem depender do corpus).
5. Entidade com dois caracteres (`&bne;`), fora do BMP (`&Afr;`), numérica inválida, e `&` sem `;` em sequência longa (Task 5).
6. Doctype com subconjunto enorme ou sem fim num capítulo de 64 MB: memória perto da de hoje (Task 3).

## PRs, em ordem de merge

| PR | Branch | Tarefas | Arquivos de `lib/` |
|---|---|---|---|
| 1 | `test/xml-capitulos` | 1–2 | nenhum |
| 2 | `feat/xml-capitulos` | 3–8 | `core/xml/{xml_tokenizer,linear_html5_entities}.dart`, `core/xml/html5_entity_table.dart` (novo), `core/licenses/third_party_notices.dart`, `document/data/{event_adapter,recovery,parse_document}.dart` |

- **O PR 2 só passa com o diferencial E os testes antigos verdes, sem mudar expectativa** (fora a de `internal_error_test.dart`, Task 6). Um não cobre o outro: o montador, a decodificação e o `head` são compartilhados pelas duas leituras, e defeito neles só aparece nos testes antigos.
- O PR 2 começa sobre o 1. Cada um deixa a `main` verde e publicável.
- Modelos: implementação `opus` nas Tasks 3, 5 e 6; `sonnet` nas demais. Revisão `opus`; na Task 7, `sonnet`. Revisão final de cada PR: `opus`.

---

## PR 1 — Coleção e diferencial

### Task 1: A coleção de entradas quebradas

**Files:**
- Create: `test/fixtures/broken_xhtml.json`, `test/support/broken_xhtml.dart`
- Test: `test/features/document/data/broken_xhtml_test.dart`

**Interfaces — Produces:**
```dart
typedef BrokenCase = ({
  String id, bool html, Uint8List bytes,
  String today, bool recovered,
  List<String>? diagnostics, // null nos casos de codificação
  String? target, int? pr,   // null = não pode mudar
});
List<BrokenCase> brokenCases();     // 100
List<BrokenCase> encodingCases();   // 15
String shortTree(DocumentTree tree);
List<String> shortDiagnostics(ParsedDocument document);
```
- Origem dos dados: `.superpowers/release-0.4.0/xml-sonda/colecao.json` no checkout principal (`{"cases": […], "encodings": […]}`, ~66 KB). Copiar sem editar; foi gerado e conferido em 8a6633aa, e `lib/` não mudou de lá até f625ea9f.
- `target` é a árvore do protótipo dos consertos **sem** o `*` dos nós virtuais. Os PRs 3 a 5 a comparam sem ele.

- [ ] **Step 1: escrever `broken_xhtml.dart`.** `bytes` vem de `utf8.encode(source)` ou de `base64Decode(base64)`.

```dart
/// `nome*{atributos}[filhos]`, com o texto entre aspas e `*` no nó virtual.
String shortTree(DocumentTree tree) {
  String visit(int n) {
    if (tree.kindOf(n) == NodeKind.text) return jsonEncode(tree.textOf(n));
    final out = StringBuffer(tree.localNameOf(n));
    if (tree.isVirtual(n)) out.write('*');
    final attributes = [
      for (final a in tree.attributesOf(n))
        '${tree.names.localNameOf(a.name)}=${a.value}',
    ];
    if (attributes.isNotEmpty) out.write('{${attributes.join(' ')}}');
    final children = tree.childrenOf(n).map(visit).join();
    if (children.isNotEmpty) out.write('[$children]');
    return '$out';
  }

  return tree.childrenOf(tree.documentNode).map(visit).join();
}

/// O texto do erro de XML não faz parte do contrato.
final _reason = RegExp(r'malformed document \(.*\); read', dotAll: true);

List<String> shortDiagnostics(ParsedDocument document) => [
  for (final d in document.diagnostics)
    '${d.code} ${d.severity.name} ${d.location} '
        '${d.message.replaceFirst(_reason, 'malformed document (…); read')}',
];
```
- [ ] **Step 2: escrever o teste.** O `path` é `x.xhtml`, como na geração.

```dart
ParsedDocument _read(BrokenCase c) => parseDocumentBytes(c.bytes,
    path: 'x.xhtml', mediaType: c.html ? 'text/html' : 'application/xhtml+xml');

void main() {
  for (final c in [...brokenCases(), ...encodingCases()]) {
    test(c.id, () {
      final d = _read(c);
      expect(shortTree(d.tree), c.today);
      expect(d.recovered, c.recovered);
      if (c.diagnostics != null) expect(shortDiagnostics(d), c.diagnostics);
      expect(d.internalError, isNull);
    });
  }

  test('a coleção está inteira', () {
    final all = brokenCases();
    expect(all, hasLength(100));
    expect(encodingCases(), hasLength(15));
    expect({for (final c in all) c.id}, hasLength(100));
    int of(int? pr) => all.where((c) => c.pr == pr).length;
    expect([of(3), of(4), of(5), of(null)], [17, 30, 4, 49]);
    for (final c in all) {
      expect(c.target == null, c.pr == null, reason: c.id);
      if (c.target != null) {
        expect(c.target, isNot(c.today.replaceAll('*', '')), reason: c.id);
        // Bem formado nunca muda.
        expect(c.recovered, isTrue, reason: c.id);
      }
    }
  });
}
```
  Se `c.recovered` falhar num caso com alvo, o caso está mal classificado: parar e avisar.
- [ ] **Step 3: rodar** o arquivo. Passa: descreve o que existe. Prova de que morde: trocar um `today` e ver falhar; desfazer.
- [ ] **Step 4: conferir o pacote publicado.** `flutter pub publish --dry-run` não lista `test/`.
- [ ] **Step 5: commit.** `git commit -m "test(document): coleção de capítulos quebrados, com a árvore de hoje e a alvo"`

### Task 2: Leitor congelado e diferencial

**Files:**
- Create: `test/support/frozen_document_reader/{event_adapter,recovery,parse_document,entities}.dart`, `test/support/document_differential.dart`
- Modify: `test/support/xml_samples.dart` (`corpusChapters`)
- Test: `test/features/document/data/document_differential_test.dart`

**Interfaces:**
- Consumes: `brokenCases`, `encodingCases`, `mutateXml`, `hasCorpus`.
- Produces:
```dart
// frozen_document_reader/parse_document.dart
ParsedDocument frozenParseDocumentBytes(Uint8List bytes,
    {required String path, String mediaType, int maxNodes});
// document_differential.dart
/// Falha se as duas leituras diferem; [name] identifica a entrada.
/// [show] = false não imprime a entrada (livros).
void expectSameDocument(String name, Uint8List bytes,
    {required String mediaType, int? maxNodes, bool show = true});
/// Uma linha por nó, em pré-ordem: pai, tipo, `virtual`, namespace, nome,
/// atributos **na ordem da árvore** (namespace, nome, valor) e texto.
List<String> exactTree(DocumentTree tree);
/// Documentos montados com marcações completas, sem `<` solto.
Iterable<String> completeMarkup({required int seed, required int count});
/// (nome, entrada, local do `document.recovered` ou null se é bem formada).
const List<(String, String, String?)> orderCases;
// xml_samples.dart
/// Itens do spine de cada EPUB público; nome é só número.
Iterable<(String name, String mediaType, Uint8List bytes)> corpusChapters();
```
- A cópia congelada é o texto de `event_adapter.dart`, `recovery.dart`, `parse_document.dart` e `linear_html5_entities.dart` em f625ea9f. Mudam só os imports (relativos → `package:galley/…`, e entre si dentro da pasta), o nome da função pública e o cabeçalho, no modelo de `tolerant_xml_legacy.dart` ("Cópia congelada… Não usar fora dos testes"). Montador, árvore, nomes e `extractHead` continuam os de `lib/`.
- `expectSameDocument` compara `exactTree`, `recovered`, `internalError` e `shortDiagnostics`. O `dumpTree` de `document_dump.dart` não serve: ele ordena os atributos. Na mensagem de `document.unparseable`, compara só o código.
- Uma das leituras lançar `ArchiveLimitExceededException` é resultado, não falha: a outra tem de lançar também, com o mesmo `toString()`. Qualquer outra exceção reprova.
- **Por que marcações completas:** os estragos de `mutateXml` quase nunca deixam um `<!DOCTYPE …>` ou `<?xml …?>` inteiro dentro de um elemento bem fechado. 200 mil estragos mais o corpus não pegaram a regra errada do port; sequências de marcações completas pegam.
- Um item por vez: `corpusChapters` abre um livro, entrega os itens `application/xhtml+xml`, `text/html` e `image/svg+xml` do spine e passa ao próximo, com o mesmo `SyncZip` de `corpusSamples`.

- [ ] **Step 1: escrever o teste.**

```dart
void main() {
  final count = int.parse(Platform.environment['GALLEY_XML_FUZZ'] ?? '200');
  const types = ['application/xhtml+xml', 'text/html'];

  for (final c in [...brokenCases(), ...encodingCases()]) {
    test('${c.id}: nos dois tipos', () {
      for (final t in types) {
        expectSameDocument(c.id, c.bytes, mediaType: t);
      }
    });
  }

  for (final (name, xml, location) in orderCases) {
    test('ordem: $name', () {
      final bytes = utf8.encode(xml);
      for (final t in [...types, 'image/svg+xml']) {
        expectSameDocument(name, bytes, mediaType: t);
      }
      final d = parseDocumentBytes(bytes, path: 'x');
      final recovered = d.diagnostics.where((e) => e.code == 'document.recovered');
      expect(recovered.map((e) => e.location), [?location]);
    });
  }

  test('marcações completas sorteadas', () {
    var strict = 0;
    for (final (i, xml) in completeMarkup(seed: 11, count: count * 100).indexed) {
      final bytes = utf8.encode(xml);
      expectSameDocument('completas $i', bytes,
          mediaType: [...types, 'image/svg+xml'][i % 3]);
      if (!parseDocumentBytes(bytes, path: 'x').recovered) strict++;
    }
    expect(strict, greaterThan(count)); // o caminho estrito é exercitado
  });

  test('teto de nós: as duas leituras param no mesmo ponto', () {
    for (final c in brokenCases()) {
      for (final maxNodes in [1, 3, 5, 8]) {
        expectSameDocument('${c.id} $maxNodes', c.bytes,
            mediaType: types.first, maxNodes: maxNodes);
      }
    }
  });

  test('SVG: capítulo e imagem', () {
    const ns = 'xmlns="http://www.w3.org/2000/svg"';
    for (final xml in [
      '<svg $ns width="10" height="20"><g><path d="M0 0"/></g></svg>',
      '<?xml version="1.0"?><!DOCTYPE svg PUBLIC "a" "b"><svg $ns viewBox="0 0 3 4"/>',
      '<svg width="10"><linearGradient id="a"/>', // sem xmlns e sem fim
      '<svg $ns width=10 height=20>',
      '<svg $ns><!DOCTYPE svg></svg>',
      '<svg $ns width="10" height="20"><text>cortado no me',
      '<html><svg $ns width="1" height="1"/></html>',
    ]) {
      final bytes = utf8.encode(xml);
      expectSameDocument(xml, bytes, mediaType: 'image/svg+xml');
      expect(readImageSize(bytes, mediaType: 'image/svg+xml'),
          _frozenSvgSize(bytes), reason: xml);
    }
  });

  test('coleção estragada por sorteio', () {
    var recovered = 0;
    for (final (i, c) in brokenCases().indexed) {
      final texts = mutateXml(utf8.decode(c.bytes), seed: 4000 + i, count: count);
      for (final (k, text) in texts.indexed) {
        final bytes = utf8.encode(text);
        expectSameDocument('${c.id} $k', bytes, mediaType: types[k % 2]);
        if (parseDocumentBytes(bytes, path: 'x').recovered) recovered++;
      }
    }
    expect(recovered, greaterThan(100 * count ~/ 2));
  });

  group('corpus real', skip: hasCorpus ? false : 'sem GALLEY_PUBLIC_CORPUS', () {
    test('inteiro e estragado', () {
      var read = 0;
      for (final (name, type, bytes) in corpusChapters()) {
        expectSameDocument(name, bytes, mediaType: type, show: false);
        read++;
        if (bytes.length > 60000) continue;
        final text = utf8.decode(bytes, allowMalformed: true);
        for (final m in mutateXml(text, seed: read, count: 2)) {
          expectSameDocument('$name estragado', utf8.encode(m),
              mediaType: type, show: false);
        }
      }
      expect(read, isPositive);
    }, timeout: const Timeout(Duration(minutes: 30)));
  });
}
```
  `completeMarkup` sorteia de 1 a 9 peças entre doctype com e sem subconjunto, `<?xml version="1.0"?>`, `<?xml?>`, `<?p q?>`, comentário, CDATA, aberturas e fechamentos de `html`, `body`, `p`, `b` com dois atributos e `svg`, `<br/>`, texto, espaço, `\n`, `\r`, `&amp;` e `&eacute;`. Um terço sai dentro de `<html><body>…</body></html>`.
  `_frozenSvgSize` aplica `svgElementSize` à raiz da leitura congelada, como o `_svg` de `image_header.dart`.
  `orderCases`, com o local conferido na base (nulo: sem `document.recovered`):

```dart
const orderCases = [
  ('doctype dentro', '<html><body>\n<!DOCTYPE html></body></html>', null),
  ('declaração dentro', '<html><body>\n<?xml version="1.0"?></body></html>', null),
  ('os dois dentro, repetidos', '<html><!DOCTYPE a><?xml?><body><!DOCTYPE b><?xml?></body></html>', null),
  ('doctype fora e dentro', '<!DOCTYPE html><html><body><!DOCTYPE html></body></html>', null),
  ('doctype repetido', '<!DOCTYPE html>\n<!DOCTYPE html><html><body/></html>', 'x:2'),
  ('doctype depois da raiz', '<html><body/></html>\n<!DOCTYPE html>', 'x:2'),
  ('declaração repetida', '<?xml version="1.0"?>\n<?xml version="1.0"?><html><body/></html>', 'x:2'),
  ('declaração depois do doctype', '<!DOCTYPE html>\n<?xml version="1.0"?><html><body/></html>', 'x:2'),
  ('declaração depois da raiz', '<html><body/></html>\n<?xml version="1.0"?>', 'x:2'),
  ('fechamento trocado', '<html><body>\n<p><b>x</p></body></html>', 'x:2'),
  ('CR sozinho', '<html>\r\r<body><b></body></html>', 'x:3'),
  ('CRLF', '<html>\r\n\r\n<body><b></body></html>', 'x:3'),
  ('sem fechar', '<html><body>\n<p>x\n', 'x:3'),
  ('segunda raiz', '<html><body/></html>\n<p/>', 'x:2'),
  ('texto depois da raiz', '<html><body/></html>\nx', 'x:1'),
  ('texto antes da raiz', 'x\n<html><body/></html>', 'x'),
  ('tag inválida', '<html><body>\n<p a=></p></body></html>', 'x:2'),
  ('comentário sem fim', '<html><body>\n<!-- x</body></html>', 'x:2'),
  ('vazio', '', null),
  ('só espaço', ' \n ', null),
];
```
  Os 20 foram conferidos no leitor da `main`. Os dois últimos dão `document.unparseable`, sem `document.recovered`.
- [ ] **Step 2: rodar**; falha por falta dos arquivos de apoio. Escrever os dois e rodar de novo: passa, pois os dois leitores são iguais.
- [ ] **Step 3: provar que morde**, com três defeitos em `lib/`, um por vez; cada um tem de reprovar. Conferir `git diff lib/` vazio no fim.
  1. Tirar `'table'` de `paragraphClosers`, em `recovery.dart`.
  2. Inverter a ordem dos atributos em `EventAdapter._attributes`.
  3. No `_runStrict`, lançar `XmlParserException('x')` num `XmlDoctypeEvent` com elemento aberto. É o erro do port: reprovam a lista de ordem **e** o sorteio de marcações completas.
- [ ] **Step 4: rodar com o corpus**, na fila: `GALLEY_PUBLIC_CORPUS=<checkout principal>/.corpus-cache`. Anotar no PR quantos documentos.
- [ ] **Step 5: commit e PR 1.** `git commit -m "test(document): leitor congelado e diferencial dos capítulos"`. O PR não toca `lib/` nem o CHANGELOG.

---

## PR 2 — Troca do leitor

### Task 3: Subconjunto do doctype sem lista por caractere

`_subsetEnds` e `_declarationEnds` são `Int32List(source.length)`, e `_memoized` ainda junta uma lista com toda posição percorrida. Na abertura, só o OPF e vizinhos passavam por ali; com a Task 6 passam capítulos de até 64 MB.

**Files:**
- Modify: `lib/src/core/xml/xml_tokenizer.dart`
- Create: `test/support/frozen_xml_tokenizer.dart` (cópia congelada do atual)
- Test: `test/core/xml/xml_tokenizer_subset_test.dart`

**Interfaces — Produces:** nenhuma pública; `@internal int get debugMarks` (posições guardadas), ao lado de `debugSteps`.

**Desenho** (medido pelo revisor do PR 1: 0 diferenças em 200 mil doctypes sorteados):
- **Falha:** um bit por posição que falhou, nas duas tabelas. O percurso que não acha o fim marca **todas** as posições por onde passou, andando de novo sobre elas: nenhuma é percorrida outra vez, e a marca custa 1/32 da lista de hoje.
- **Sucesso:** `Map<int, int>` esparso, com uma posição a cada 64 unidades de trabalho. Só o sucesso precisa guardar o fim.
- Continua linear: dois percursos que chegam à mesma posição andam juntos dali em diante. O segundo para na primeira posição que falhou ou, no sucesso, acha uma guardada em no máximo 64 unidades.
- "Trabalho" é o que o passo examinou, não a distância: cada passo informa em `_cost` o nome lido, os espaços, a busca da aspa e o percurso da declaração de dentro. Sem isso, muitos doctypes antes de um `<?aaaa…` longo releriam o nome inteiro cada um.
- A versão anterior deste plano guardava também a falha a cada 64 passos. Era linear, mas relia até 64 unidades por declaração: no pior caso medido, 12,4 s contra 2,8 s desta, que gasta até 4 MiB a mais.
- Conferir os tetos de `debugSteps` e `debugMarks` do Step 1 com este desenho: a segunda passada da falha entra em `debugSteps`, e os bits não entram em `debugMarks`.

- [ ] **Step 1: escrever o teste.** Mesmos tokens, posições e erros que a cópia congelada em 20.000 sequências das peças `<!DOCTYPE x [`, `<!DOCTYPE x SYSTEM "a" [`, `]>`, `]`, `>`, `<!ENTITY a "`, `<!ENTITY`, `<!ELEMENT`, `"`, `'`, `<!--`, `-->`, `<?a `, `<?`, `?>`, `x`, ` `, `<a>`, `<` e um `y` repetido 80 vezes; 1 em cada 20 com até 200 peças. E trabalho e memória, com n = 4.000 e 64.000:

```dart
final hostile = <String, String Function(int)>{
  'sem fim': (n) => '<!DOCTYPE html [${'x' * n}',
  'doctypes': (n) => '<!DOCTYPE x [' * (n ~/ 13),
  'declarações': (n) => '<!DOCTYPE x [${'<!ENTITY' * (n ~/ 8)}',
  'doctypes e declarações': (n) =>
      '${'<!DOCTYPE x [' * (n ~/ 26)}${'<!ENTITY' * (n ~/ 16)}',
  'nome longo': (n) => '${'<!DOCTYPE x [' * (n ~/ 26)}<?${'a' * (n ~/ 2)}!?>',
  'espaços longos': (n) => '${'<!DOCTYPE x [' * (n ~/ 26)}]${' ' * (n ~/ 2)}',
  'aspas': (n) => '<!DOCTYPE x [<!ENTITY "' * (n ~/ 23),
  'aspa longa': (n) =>
      '${'<!DOCTYPE x [<!ENTITY ' * (n ~/ 44)}"${'a' * (n ~/ 2)}"',
  'comentários': (n) => '${'<!DOCTYPE x [<!--' * (n ~/ 17)}-->',
};
// para cada um: debugSteps <= 12 * tamanho e debugMarks <= tamanho ~/ 10
```
- [ ] **Step 2: rodar**; falha no `debugMarks`, que não existe. Com ele devolvendo o tamanho das listas de hoje, falha no teto.
- [ ] **Step 3: implementar** `_memoized` com os bits, o mapa e o `_cost`. Rodar `test/core/xml` e `test/features/container/data/parsers`.
- [ ] **Step 4: medir em AOT**, com um executável descartável, um processo por medida: 64 MB de `<!DOCTYPE html [xxx…` e de `<!DOCTYPE x [<!ENTITY<!ENTITY…`. Anotar no PR o RSS a mais e o tempo. Referência da revisão do PR 1, só o tokenizador e com a máquina ocupada:

| 64 MB | tokenizador de hoje | a cada 64 passos | bits e mapa |
|---|---:|---:|---:|
| `xxx…` | 1,5 s, +829 MiB | 0,8 s, +16 MiB | 0,8 s, +0 MiB |
| `<!ENTITY…` | 3,0 s, +957 MiB | 12,4 s, +19 MiB | 2,8 s, +0 MiB |
| doctypes e `<!ENTITY…` | 2,5 s, +1.094 MiB | 17,3 s, +16 MiB | 3,2 s, +4 MiB |

  **O leitor de capítulos da `main` é quadrático em `<!ENTITY`**: 1,4 s com 20 KB, 6,4 s com 40 KB e 19,5 s com 80 KB (máquina ocupada). Comparar os dois leitores de capítulo em 20, 40 e 80 KB, não em 64 MB, onde o da `main` não termina. Com `xxx…` ele é linear (5,7 s em 64 MB), e ali o novo não pode passar do dobro. A Task 6 deixa um teste de regressão do caso quadrático, por trabalho contado e não por tempo.
- [ ] **Step 5: commit.** `git commit -m "fix(xml): subconjunto do doctype sem lista por caractere"`

### Task 4: Testes que usam o mapeamento do pacote deixam de importá-lo de `lib/`

`LinearHtml5EntityMapping` é, hoje, uma subclasse de tipo do `package:xml`; vai deixar de ser. Os oráculos precisam do tipo do pacote.

**Files:** Modify: `test/support/{xml_oracle,xml_galley_reader}.dart`, `test/core/xml/package_xml_reference_test.dart`, `test/features/container/data/cover/cover_page_scanner_legacy.dart`, `test/features/container/data/parsers/{tolerant_xml_legacy,tolerant_xml_differential_test}.dart`.

- [ ] **Step 1:** trocar `linearHtml5Entities` por `const XmlDefaultEntityMapping.html5()` e tirar o import de `linear_html5_entities.dart`. Ajustar o comentário de `description_text_equivalence_test.dart` se ele ficar falso.
- [ ] **Step 2: rodar** `test/core/xml test/features/container/data test/features/container/domain/metadata`. Passa sem mudar expectativa: os dois mapeamentos decodificam igual. Se um teste de entrada longa com `&` sem `;` ficar lento, usar nele o `entities.dart` congelado da Task 2.
- [ ] **Step 3: commit.** `git commit -m "test(xml): oráculos usam o mapeamento do package:xml direto"`

### Task 5: Entidades e escape próprios

**Files:**
- Create: `tool/html5_entities/generate_entity_table.dart`, `lib/src/core/xml/html5_entity_table.dart` (gerado)
- Modify: `lib/src/core/xml/linear_html5_entities.dart`, `lib/src/core/licenses/third_party_notices.dart`, `NOTICE`, `test/architecture/public_messages_language_test.dart`
- Test: `test/core/xml/html5_entities_test.dart`, `test/tool/generate_entity_table_test.dart`, `test/core/licenses/third_party_notices_test.dart`, `test/features/reader/presentation/third_party_licenses_test.dart`

**Interfaces — Produces:**
```dart
// linear_html5_entities.dart (sem package:xml)
const Html5Entities linearHtml5Entities = Html5Entities();
final class Html5Entities {
  const Html5Entities();
  String decode(String input);          // linear, como hoje
  String? decodeEntity(String input);   // sem & nem ;
}
String encodeXmlText(String text);
String encodeXmlAttribute(String value, {required bool singleQuoted});
// html5_entity_table.dart
const String packedHtml5Entities;
// tool
String renderEntityTable(String entitiesJson);
```
- `Html5Entities` mantém o nome da constante: `xml_tokenizer`, `description_text` e `cover_page_scanner` não mudam.
- Formato compactado: entradas em ordem, separadas por `;`. Cada uma é uma letra com quantos caracteres do nome anterior aproveitar (`a` = 0), o resto do nome e os code units em hexadecimal, separados por espaço: `aAElig c6;bMP 26`. Nenhum nome aproveita mais de 25: o gerador limita a isso.
- `amp lt gt quot apos nbsp` saem de um `switch`, sem montar a tabela.
- Fonte: `https://html.spec.whatwg.org/entities.json` (2.231 nomes; ficam os 2.125 com `;`). O JSON não entra no repositório; o cabeçalho gerado traz o SHA-1, como em `generate_fold_table.dart`.
- **Licença:** o repositório `whatwg/html` é CC BY 4.0, e BSD 3-Clause nas partes incorporadas em código-fonte. A tabela é código: vai o aviso com o texto BSD copiado **literalmente** do `LICENSE` dele, mais a origem e o que mudamos (só os nomes com `;`, compactados). É o 8º aviso; já existe um da WHATWG, da folha de estilo, que fica como está.

- [ ] **Step 1: escrever os testes.**

```dart
const _package = XmlDefaultEntityMapping.html5();

test('as 2.125 entidades, iguais às do package:xml', () {
  final names = entityNames(); // da tabela compactada
  expect(names, hasLength(2125));
  for (final n in names) {
    final value = _package.decodeEntity(n);
    expect(value, isNotNull, reason: n);
    expect(linearHtml5Entities.decodeEntity(n), value, reason: n);
  }
});
test('numéricas, inválidas e desconhecidas', () {
  for (final n in ['#65', '#x41', '#X41', '#0', '#xD800', '#x10FFFF',
      '#x110000', '#xFFFFFFFF', '#-5', '#+5', '# 5', '#', '#x', '#xg', '',
      'zz', 'AMP', 'Amp', 'bne', 'Afr', 'eacute']) {
    expect(linearHtml5Entities.decodeEntity(n), _package.decodeEntity(n),
        reason: '"$n"');
  }
});
test('decode em texto sorteado', () {
  final random = Random(3);
  const parts = ['&', ';', '#', 'x', 'amp', '&lt;', '&eacute;', '&bne;',
      '&#65;', '&#x1F600;', 'a', ' ', '\u0001'];
  for (var i = 0; i < 20000; i++) {
    final s = [for (var n = random.nextInt(9); n > 0; n--)
      parts[random.nextInt(parts.length)]].join();
    expect(linearHtml5Entities.decode(s), _package.decode(s), reason: jsonEncode(s));
  }
});
test('escape igual ao do XmlWriter, em todo code unit até U+00FF', () {
  final samples = [
    for (var c = 0; c <= 0xFF; c++) 'a${String.fromCharCode(c)}b',
    ']]>', ']>', ']]]>>', '<&>"\'', '\r\n\t', '😀', '\uD800',
  ];
  for (final s in samples) {
    expect(encodeXmlText(s), _package.encodeText(s), reason: jsonEncode(s));
    for (final single in [true, false]) {
      expect(encodeXmlAttribute(s, singleQuoted: single),
          _package.encodeAttributeValueWithQuotes(s, single
              ? XmlAttributeType.SINGLE_QUOTE : XmlAttributeType.DOUBLE_QUOTE),
          reason: jsonEncode(s));
    }
  }
});
```
  `entityNames()` é um ajudante do próprio teste que desfaz a compactação de `packedHtml5Entities`, para não expor a tabela em `lib/`. O teste do gerador segue `generate_fold_table_test.dart`: um trecho de JSON embutido, a formatação estável e, com `GALLEY_ENTITIES_JSON`, a regeneração idêntica.
  Nos dois testes de licença, 7 passa a 8, e um `expect` confere que algum título contém `named character references`. O `NOTICE` da raiz é a saída de `renderNoticeFile()`, e o teste existente já compara os dois.
- [ ] **Step 2: rodar**; falha por falta da tabela, dos tipos e do aviso.
- [ ] **Step 3: implementar** gerador, tabela, classe e aviso, e regenerar o `NOTICE`. `decode` mantém o laço de hoje. `encodeXmlText` escapa `<`, `&`, o `>` de `]]>` e os controles que o pacote escapa. `encodeXmlAttribute` escapa `<`, `&`, a aspa em uso, TAB, LF, CR e os mesmos controles.
- [ ] **Step 4:** acrescentar `html5_entity_table.dart` a `_allowedFiles` de `public_messages_language_test.dart`, com o motivo `'tabela'` (há uma entidade chamada `para`).
- [ ] **Step 5: o `EventAdapter` ainda usa o pacote.** Até a Task 6, `EventAdapter.entities` passa a `const XmlDefaultEntityMapping.html5()`. Esse `decode` é quadrático em `&` sem `;`: por isso as Tasks 5 e 6 entram no mesmo PR, e o `timing` só é cobrado depois da 6.
- [ ] **Step 6: rodar** `test/core/xml test/tool/generate_entity_table_test.dart test/architecture test/features/container test/features/document`. Passa, com exceção possível do item "core/xml só importa o permitido", que a Task 7 aperta.
- [ ] **Step 7: commit.** `git commit -m "perf(xml): tabela de entidades e escape próprios"`

### Task 6: Capítulos no `XmlTokenizer`

**Files:**
- Modify: `lib/src/features/document/data/{event_adapter,recovery,parse_document}.dart`
- Modify (expectativas): `test/features/document/data/internal_error_test.dart` e os testes de `recovery_test.dart` que constroem tipos do pacote

**Interfaces — Produces:**
```dart
/// Abertura de elemento entregue à política.
final class StartTag {
  const StartTag(this.name, this.attributes, {required this.isSelfClosing});
  final String name;
  final List<XmlTokenAttribute> attributes;
  final bool isSelfClosing;
}
// RepairPolicy: XmlStartElementEvent → StartTag em extraRoot e onStart.
// EventAdapter: openElement(StartTag), mergeIntoRoot(StartTag),
//   XmlException errorHere(String message)  // no início do token em curso
```

- [ ] **Step 1: a rede já existe:** `orderCases` e as marcações completas da Task 2. Rodar o diferencial antes de tocar em `lib/`.
- [ ] **Step 2: teste que falha.** Em `internal_error_test.dart`, `guardParse` passa a lançar a `XmlException` de `core/xml` e continua esperando `internalError` nulo. Rodar: falha, porque o `catch` ainda é o do pacote.
- [ ] **Step 3: implementar.**
  - `_runStrict`: laço de `XmlTokenizer.moveNext()`. O tokenizador não valida ordem; o adaptador faz o mesmo que o `XmlAnnotator`. **Só sem elemento aberto**, são erro no início do token (`errorHere`): doctype repetido ou depois da raiz; declaração repetida, depois de doctype ou depois da raiz. Dentro de elemento não há erro: o doctype é contado e a declaração, ignorada. Não copiar as regras de `xml_parser.dart`.
  - Política estrita: texto fora da raiz, sem posição; segunda raiz e fechamento trocado, `errorHere`; fim sem raiz ou com elementos abertos, em `source.length`.
  - `_runTolerant`: depois de um erro, a posição é `tokens.start`, e a própria retomada do tokenizador faz o avanço de um caractere. `_failedReach` lê `failure.offset`.
  - `recovery.dart`: `_lowercased` cria `StartTag` e `XmlTokenAttribute`, guardando `singleQuoted`. Nenhuma regra muda.
  - `parse_document.dart`: `_lineOf` some; usar `failure.line`.
  - Atualizar os comentários que citam o `package:xml` como leitor.
- [ ] **Step 4: rodar** `test/features/document test/core/xml test/architecture test/features/container`. Inclui a coleção e o diferencial, que têm de passar **sem** mudar expectativa.
- [ ] **Step 4b: regressão do caso quadrático.** Um capítulo com `<!DOCTYPE x [` e `<!ENTITY` repetido, em dois tamanhos: o trabalho contado cresce na proporção do tamanho. Apagar o item correspondente de `docs/PENDENCIAS.md` no mesmo commit.
- [ ] **Step 5: diferencial grande e tempo**, na fila: `GALLEY_XML_FUZZ=2000` com `GALLEY_PUBLIC_CORPUS`, e `flutter test --tags timing test/features/document/data/recovery_linear_test.dart`. Referência da sonda: 0 diferenças em 7.814 documentos, 43.630 estragados e, com a regra de doctype corrigida, 600.000 sequências de marcações completas.
- [ ] **Step 6: commit.** `git commit -m "perf(document): capítulos lidos pelo leitor de XML próprio"`

### Task 7: `package:xml` fora das dependências

**Files:** Modify: `pubspec.yaml`, `test/architecture/xml_isolation_test.dart`, os `pubspec.lock` versionados que mudarem (`benchmark/`, `benchmark/flutter_layout/`, `benchmark/size/with_galley/`, `example/`, `tool/showcase/`), `.github/actions/publish-check/action.yml`, `tool/release/test/workflows_test.dart`.

- [ ] **Step 1: teste que falha.** Em `xml_isolation_test.dart`, tirar a exceção `_entities` e trocar "nada no container" por "nada em `lib/`": nenhum arquivo importa `package:xml/` nem `package:petitparser/`. Acrescentar um teste que lê o `pubspec.yaml` e confere que `xml` só aparece depois de `dev_dependencies:`. Rodar: o segundo falha.
- [ ] **Step 2:** mover `xml: ^6.5.0` para `dev_dependencies`, com o comentário "Oráculo dos testes de XML." Rodar `flutter pub get` na raiz e nos pacotes com lock; commitar só o que mudar por causa do `xml`. `benchmark/` tem o próprio `xml` e continua compilando (`dart analyze` lá).
- [ ] **Step 3: pana.** `dart pub global run pana --no-warning .` (0.23.19). Com a pontuação cheia, baixar o limiar de 10 para 0 na action, no comentário dela e no teste. Se não der cheia, manter 10 e anotar o motivo no PR.
- [ ] **Step 4: rodar** `test/architecture`, `flutter analyze --fatal-infos`, `flutter pub publish --dry-run`, e `dart test` em `tool/release`.
- [ ] **Step 5: commit.** `git commit -m "build: package:xml passa a ser só dos testes"`

### Task 8: Teto de tamanho, medições e documentação

**Files:** Modify: `benchmark/lib/src/modes/size.dart`, `benchmark/test/modes/size_test.dart`, `benchmark/README.md` (2 pontos), `benchmark/tool/bench.dart` (comentário), `.github/workflows/bench-nightly.yml` (comentário), `CHANGELOG.md`, `docs/PENDENCIAS.md`.

- [ ] **Step 1: teste que falha.** Em `size_test.dart`: "teto de 3,5 MiB: 3.670.016 passa e 3.670.017 reprova". Rodar `dart test test/modes/size_test.dart` em `benchmark/`: falha.
- [ ] **Step 2:** `const int sizeBudgetBytes = 3670016;`, sem o parágrafo do aumento temporário. Atualizar README, `bench.dart` e o workflow.
- [ ] **Step 3: medir o tamanho**, na fila: `dart run tool/bench.dart size` em `benchmark/`. Esperado: perto de 3.525.632 bytes. Acima de 3.560.000, procurar o que ainda puxa o pacote antes de seguir.
- [ ] **Step 4: contar instruções**, na fila: `dart run tool/bench.dart instructions --counter perf --base origin/main --head HEAD --out instr.json --report instr.md` (os dois arquivos fora do repositório). Esperado: `document/build-*` de −20% a −38%; nada acima de +0,5%; checksums iguais. Vigiar `container/nav-parse-large` (+0,15% na sonda).
- [ ] **Step 5: medir o primeiro uso da tabela em AOT:** um executável descartável que cronometra o primeiro `decodeEntity('eacute')` num processo novo, mediana de 50. Anotar no PR. Acima de 1 ms, parar e trazer o número: a alternativa é o `Map` const, 19 KB maior.
- [ ] **Step 6: CHANGELOG**, em `## Unreleased`, `### Changed`: "Chapters are now read by the small linear XML reader that already opened the book, and `package:xml` is no longer a dependency. Reading a chapter takes fewer instructions and apps get smaller (unless they use `package:xml` themselves). The result is the same: same positions, same recovery of malformed chapters. Only the wording of XML errors inside diagnostic messages changed." Com os números medidos no PR, não no CHANGELOG.
- [ ] **Step 7: pendências.** Em `docs/PENDENCIAS.md`: tirar o que o PR resolve (teto temporário, limiar do pana, velocidade do `package:xml`) e deixar apontado que os consertos são os PRs 3 a 6 e P do spec.
- [ ] **Step 8: commit e PR 2.** `git commit -m "docs: teto de tamanho volta a 3,5 MiB e capítulos sem package:xml"`. Na descrição: documentos comparados, tamanho antes e depois, instruções, primeiro uso da tabela e pontuação do pana.

## Riscos

| Risco | Sinal | Resposta |
|---|---|---|
| Diferença que nem a coleção nem o sorteio pegam | relato depois do lançamento | o leitor congelado fica nos testes: reproduzir nele primeiro |
| Entre as Tasks 5 e 6, `&` sem `;` fica quadrático nos capítulos | teste `timing` | as duas no mesmo PR; nunca mesclar só a 5 |
| `package:xml` continua no app por outro caminho | tamanho acima do esperado | `flutter pub deps` em `benchmark/size/with_galley` |
| Licença da tabela | conferência na Task 5 | sem licença compatível, gerar a tabela a partir do `xml` (MIT) e levar o aviso dele |
| Conflito com o lote 3 da 0.4 | ele mexe em notas, não em `document/data` | rebasear antes do merge e repetir o diferencial |
