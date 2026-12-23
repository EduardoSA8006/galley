# Tokenizador XML próprio, parte A (0.3.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a abertura do livro deixa de montar o parser do `package:xml` e fica, a frio, abaixo da do `epub_plus`, com o mesmo resultado e os mesmos diagnósticos de hoje.

**Architecture:** um tokenizador linear sobre a `String`, um mini-DOM e um montador estrito novos em `lib/src/core/xml/`, com os nomes de tipo do `package:xml` para os parsers mudarem pouco. O comportamento atual é fixado antes por casos e por um fuzz contra o `package:xml` 6.6.1. Os parsers migram em grupos pequenos; o tolerante antigo convive com o novo até o OPF migrar.

**Tech Stack:** Dart ≥ 3.13 / Flutter ≥ 3.47 (CI em 3.47.5), `flutter_test`; oráculo dos testes: `xml` 6.6.1.

**Spec:** `docs/superpowers/specs/2026-12-15-galley-tokenizador-xml-design.md` (aprovado em 2026-12-21). Linhas citadas: `main` em 6345d557; localizar pelo símbolo.

## Global Constraints

- Sem dependência nova. Sem API pública nova: tudo em `lib/src`, `tool/api_surface` sem diferença.
- `lib/src/core/xml/` não importa `features/`; nele, `package:xml` entra só em `linear_html5_entities.dart`. Teste de arquitetura desde a Task 4.
- Nada recursivo e nenhum estado global mutável em `core/xml` (roda no isolate raiz e no worker). Tempo linear, inclusive em entrada forjada.
- Resultado e diagnósticos idênticos: mesmo código, severidade, linha e coluna, na mesma ordem. Só pode mudar o **texto** da mensagem de erro de XML (inclusive em `MissingPackageDocumentException`) e a descrição do OPF com aninhamento patológico, que passa a abrir.
- A referência é o `package:xml` 6.6.1 como ele é, peculiaridades incluídas. Expectativa de teste existente que precise mudar é divergência: parar e explicar no PR.
- As mensagens do contêiner já estão em inglês: **todas** saem no PR 7 da 0.2.5, inclusive a do `recoveredDiagnostic` e as duas expectativas `contains('modo tolerante')`. Este plano não traduz nada; se achar texto em português ao começar a Task 7, o PR 7 não terminou: parar e avisar.
- Gates do CI: instruções até +0,5% e checksum igual em todo benchmark; `ab` até 5%. Não usar `perf-regression-accepted`.
- TDD: ver o teste falhar pelo motivo anotado antes de tocar em `lib/`; todo conserto leva regressão nos vizinhos.
- Testes locais focados: `nice -n 19 flutter test --concurrency=1 <arquivos>`. A suíte completa fica para o CI. Nunca `pkill`.
- Antes de cada commit: `dart format` nos arquivos tocados e `flutter analyze --fatal-infos`.
- Commits em pt-BR, sem Co-Authored-By nem atribuição ao Claude; nunca `--no-verify`. Mensagens do módulo novo em inglês; comentários em português; CHANGELOG em inglês.
- Merge na `main` só depois da 0.2.5 e com OK do usuário.

## Review Focus

Entradas que o spec implica e nenhum caso das listas dele cobre; cada uma tem teste na tarefa indicada.

1. OPF malformado em UTF-16 ou com BOM: abre pelo tolerante, com a linha certa no diagnóstico (Task 9).
2. OPF com 10.000 itens e centenas de `refines`: abre em tempo linear, sem subir a árvore inteira por elemento (Task 9).
3. Página de capa com aninhamento fundo (1.000 níveis): a imagem continua sendo achada; o percurso do scanner segue recursivo (Task 6).
4. Nav e NCX com prefixo em tudo (`<h:nav>`, `<n:navPoint>`) e `epub` ligado a outro URI: mesmo sumário de hoje (Task 8).
5. Dois livros lidos ao mesmo tempo, no raiz e no worker: um leitor não interfere no outro (Task 5).

## PRs, em ordem de merge

| PR | Branch | Tarefas | Arquivos de `lib/` | Pode começar |
|---|---|---|---|---|
| 1 | `test/xml-referencia` | 1–3 | nenhum | **já** |
| 2 | `feat/core-xml` | 4–5 | `core/xml/*` (novos) e `linear_html5_entities.dart` | **já**, sobre o 1 |
| 3 | `perf/xml-capa-descricao` | 6 | `cover_page_scanner.dart`, `description_text.dart` | **já**, sobre o 2 |
| 4 | `perf/xml-container-nav` | 7–8 | `tolerant_xml`, `container_xml_parser`, `encryption_parser`, `ncx_parser`, `nav_parser` | depois do PR 7 da 0.2.5 (mensagens em inglês) |
| 5 | `perf/xml-opf` | 9 | `opf_parser`, `opf_xml`, `opf_metadata_parser` | depois do 4 |
| 6 | `perf/regex-abertura` | 10–11 | `epub_path`, `language_tag`, `w3cdtf`, `opf_xml`, `opf_metadata_parser`, `nav_parser`, `description_text`, `core/text/white_space.dart` (novo) | depois do 5 |

- Cada PR deixa a `main` verde sozinho: 1 e 2 não mudam o que a abertura executa; do 3 ao 5, os parsers ainda não migrados seguem no `package:xml`. As regex vêm depois do PR 5 para a Task 9 medir o tokenizador sem o efeito delas.
- **Sem conflito antes da 0.2.5:** conferido nos diffs de #106 e #107 e no plano da 0.2.5. Os PRs 1, 2 e 3 não tocam em `CHANGELOG.md`, `docs/PENDENCIAS.md`, `layering_test.dart` nem `epub_book.dart`, que eles tocam. A varredura de mensagens da 0.2.5, já ampliada, não acha mensagem em `description_text` nem em `core/xml`; em `cover_page_scanner` só acha o regex `_coverWord`, que ela ignora no próprio teste. Se um desses arquivos mudar na 0.2.5, rebasear antes do merge.
- O tolerante antigo convive com o novo num arquivo temporário (`tolerant_xml_package.dart`) entre os PRs 4 e 5; sai na Task 9.
- Modelos: implementação `opus` nas Tasks 4, 5, 7 e 9; `sonnet` nas demais. Revisão `opus`, menos na Task 3 (`sonnet`). Revisão final de cada PR: `opus`.

Caminhos abreviados: `container/` = `lib/src/features/container/`; `tcontainer/` = `test/features/container/`. "Rodar" = `nice -n 19 flutter test --concurrency=1`.

---

## PR 1 — Fixar o comportamento atual

### Task 1: Casos e fuzz com o `package:xml` como referência

**Files:**
- Create: `test/support/xml_cases.dart`, `test/support/xml_oracle.dart`, `test/support/xml_samples.dart`
- Test: `test/core/xml/package_xml_reference_test.dart`

**Interfaces — Produces:**
```dart
/// (nome, xml, erro): `null` = aceito; ≥ 0 = recusado nesse deslocamento; −1 = recusado sem posição.
const List<(String, String, int?)> xmlCases;
/// `tree` só no aceito; `offset`, `line` e `column` nulos no recusado sem posição.
typedef XmlOutcome = ({bool accepted, String? tree, int? offset, int? line, int? column});
XmlOutcome packageOutcome(String xml); // XmlDocument.parse com linearHtml5Entities
Map<String, String> xmlSamples();      // nome → documento
Iterable<(String, String)> corpusSamples(); // preguiçoso: um livro por vez na memória
Iterable<String> mutateXml(String xml, {required int seed, required int count});
```
- `tree`: percurso iterativo, uma linha por nó, com tudo entre aspas por `jsonEncode`: elemento (qualificado, prefixo, local, `namespaceUri`), cada atributo (idem, mais o valor), texto, CDATA, comentário e PI. No fim, `innerText` e `innerXml` da raiz. Declaração e doctype ficam de fora: o mini-DOM não os guarda.
- `xmlSamples()`: `opf3` e `opf2` do `epub_builder.dart`; container, NCX, nav e encryption do `tolerant_xml_test` e do `fuzz_test`; todos os XML de `example/assets/sample.epub` (pelo `ZipArchive`); `corpus/handmade/**/*.xhtml`. Os caminhos são **ordenados antes** de virar amostra: a ordem do `listSync` muda com a máquina, e a semente do fuzz sai da posição.
- `corpusSamples()`: container, OPF, NCX, nav e encryption de cada EPUB de `GALLEY_PUBLIC_CORPUS`, em ordem de caminho, com a convenção do `cover_corpus_test.dart`: um diretório (recursivo), ou `1` para `.corpus-cache/` na raiz do checkout; sem a variável ou sem o diretório, vazio e o grupo é pulado. Num worktree não há `.corpus-cache`: passar o caminho absoluto do checkout principal. O nome da amostra é só um número e o tipo do arquivo, nunca caminho nem título.
- `mutateXml`: `Random(seed)`; de 1 a 3 mudanças por documento, em posição sorteada: inserir um de `< > / " ' = & ; [ ] % <!-- --> <![CDATA[ ]]> <? ?> <?xml <!DOCTYPE`, espaço, `\r`, U+0085, U+FEFF ou `a`; apagar de 1 a 8 unidades; trocar uma unidade por um deles.

- [ ] **Step 1: escrever `xmlCases`.** Posições conferidas com o 6.6.1 em 2026-12-21:

```dart
const List<(String, String, int?)> xmlCases = [
  // Recusados.
  ('fechamento trocado', '<a>\n<b>\n</a>', 8),
  ('fechamento trocado com CR', '<a>\r<b>\r\n</a>', 9), // linha 3, coluna 1
  ('fechamento trocado com CR CR', '<a>\r\r<b></a>', 8), // linha 3, coluna 4
  ('fechamento sem abertura', '</a>', 0),
  ('fechamento com atributo', '<a></a b>', 7),
  ('fechamento com nome inválido', '<a></1>', 5),
  ('sem fechamento', '<a>\n\n', 5),
  ('tag sem fim', '<a', 2),
  ('só <', '<', 1),
  ('nome inválido', '<1/>', 1),
  ('< no texto', '<a>1 < 2</a>', 6),
  ('aspas sem fim', '<a b="x>', 4),
  ('= sem valor', '<a b=>', 4),
  ('valor que não é nome', '<a b= 1>', 4),
  ('valor sem aspas com barra', '<a b=x/y>', 6),
  ('atributos colados', '<a b="1"c="2"/>', 8),
  ('vazio', '', 0),
  ('só texto', 'x', 1),
  ('duas raízes', '<a></a><b/>', 7),
  ('declaração repetida', '<?xml version="1.0"?><?xml version="1.0"?><a/>', 21),
  ('declaração depois da raiz', '<a/><?xml version="1.0"?>', 4),
  ('declaração depois do doctype', '<!DOCTYPE a><?xml version="1.0"?><a/>', 12),
  ('declaração sem ?>', '<?xml version="1.0"><a/>', 19),
  ('declaração dentro de elemento', '<a><?xml version="1.0"?></a>', -1),
  ('doctype dentro de elemento', '<a>\n<!DOCTYPE a></a>', -1),
  ('doctype repetido', '<!DOCTYPE a><!DOCTYPE a><a/>', 12),
  ('doctype depois da raiz', '<a/><!DOCTYPE a>', 4),
  ('doctype em minúsculas', '<!doctype a><a/>', 1),
  ('doctype sem nome', '<!DOCTYPE><a/>', 9),
  ('PUBLIC sem o de sistema', '<!DOCTYPE a PUBLIC "x"><a/>', 12),
  ('SYSTEM sem valor', '<!DOCTYPE a SYSTEM ><a/>', 12),
  ('subconjunto sem ]', '<!DOCTYPE a [<!ENTITY x "y"><a/>', 12),
  ('declaração do subconjunto leva o ]>', '<!DOCTYPE a [<!ELEMENT "<!-- ]><a/>', 12),
  ('comentário sem fim', '<a><!-- x</a>', 7),
  ('CDATA sem fim', '<a><![CDATA[x</a>', 12),
  ('PI sem fim', '<a><?p x</a>', 6),
  ('PI com alvo inválido', '<a><?1 ?></a>', 5),
  // Aceitos, vários fora da norma.
  ('atributo duplicado', '<a b="1" b="2"/>', null),
  ('< em valor', '<a b="<"/>', null),
  ('atributo sem valor', '<a b/>', null),
  ('valor sem aspas que é nome', '<a b=x c = y/>', null),
  ('texto e CDATA fora da raiz', 'x<![CDATA[z]]><a/>y', null),
  ('U+FEFF e comentário antes da declaração',
      ' \u{FEFF}<!--c--><?xml version="1.0"?><a/>', null),
  ('declaração inválida vale como PI', '<?xml version=1.0?><a/>', null),
  ('PI xml inválida dentro de elemento', '<a><?xml version=1.0?></a>', null),
  ('xml-stylesheet', '<?xml-stylesheet href="x"?><a/>', null),
  ('declaração vazia', '<?xml?><a/>', null),
  ('] e > em valor do subconjunto',
      '<!DOCTYPE a [<!ENTITY x "]>">]><a>&x;</a>', null),
  ('subconjunto com restos', '<!DOCTYPE a [%x; "<!-- ]><a/>', null),
  ('controles, NUL e entidades inválidas',
      '<a>\u0001\u0000&zz;&#xFFFFFFFF;&#x;&#0;&#xD800;&;&</a>', null),
  ('prefixo não declarado', '<p:a><:b/><c:/><d:e:f/></p:a>', null),
  ('espaço Unicode na tag', '<a\u00A0b="1"\u0085\u2003/>', null),
  ('namespaces', '<a xmlns="u" b="1" xmlns:p="v" p:c="2" xml:lang="x">'
      '<p:d xmlns:p="" e="3"/></a>', null),
  ('innerXml', '<a><i></i><br/><b x=\'"q"\' y="\r\n\t\'<">]]>\u0085\u0007'
      '&amp;</b><?p  z ?><?q?><!--c--><![CDATA[<]]></a>', null),
];
```
- [ ] **Step 2: escrever o teste.** Um teste por caso confere `accepted` e `offset`. Os dois casos com CR conferem também linha e coluna. Mais:

```dart
test('innerXml do 6.6.1', () => expect(
  XmlDocument.parse(xmlCases.singleWhere((c) => c.$1 == 'innerXml').$2,
      entityMapping: linearHtml5Entities).rootElement.innerXml,
  '<i></i><br/><b x=\'"q"\' y="&#xD;&#xA;&#x9;\'&lt;">]]&gt;\u0085&#x7;'
  '&amp;</b><?p z ?><?q?><!--c--><![CDATA[<]]>'));
test('namespace herdado por atributo sem prefixo; xml: dá null', () {
  final a = XmlDocument.parse('<a xmlns="u" b="1" xml:lang="x"/>').rootElement.attributes;
  expect(a.map((e) => e.name.namespaceUri), ['u', 'u', null]);
});
test('o fuzz gera aceitos e recusados e é reproduzível', () {
  final all = [for (final (i, s) in xmlSamples().values.indexed)
    ...mutateXml(s, seed: i, count: 40)];
  final ok = all.where((x) => packageOutcome(x).accepted).length;
  expect(ok, inInclusiveRange(all.length * 0.1, all.length * 0.9));
  expect(mutateXml('<a b="1"/>', seed: 7, count: 5).toList(),
      mutateXml('<a b="1"/>', seed: 7, count: 5).toList());
});
```
- [ ] **Step 3: rodar** `test/core/xml/package_xml_reference_test.dart`. Passa: descreve o que existe. Prova de que os casos mordem: trocar um `null` por `0` e ver falhar; desfazer.
- [ ] **Step 4: commit.** `git commit -m "test(xml): casos e fuzz que fixam a leitura do package:xml 6.6.1"`

### Task 2: Comportamento dos parsers do pacote que nenhum teste fixa

**Files:** Create: `tcontainer/data/parsers/package_behavior_test.dart` (arquivo próprio, para não cruzar com a 0.2.5).

**Interfaces — Consumes:** `parseOpf`, `parseNcx`, `parseNavDocument`, `parseContainerXml`, `parseEncryptionXml`, com as assinaturas atuais, que não mudam em tarefa nenhuma.

- [ ] **Step 1: escrever os testes.** `_opf` monta um OPF mínimo **numa linha só**; `_where` lista `código@location`, sem a mensagem.

```dart
String _opf({String head = '', String title = 'T', String extra = '', String tail = ''}) =>
    '$head<package xmlns="http://www.idpf.org/2007/opf" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0"><metadata>'
    '<dc:title>$title</dc:title>$extra</metadata><manifest>'
    '<item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest>'
    '<spine><itemref idref="c"/></spine></package>$tail';

group('linha do document.recovered por tipo de erro', () {
  for (final (name, xml, location) in [
    ('doctype PUBLIC incompleto', _opf(head: '<!DOCTYPE package PUBLIC "x">\n'), 'o.opf:1'),
    ('CR sozinho', _opf(head: '\r\r', extra: '<b>'), 'o.opf:3'),
    ('CRLF', _opf(head: '\r\n\r\n', extra: '<b>'), 'o.opf:3'),
    ('segunda raiz', _opf(tail: '\n<x/>'), 'o.opf:2'),
    ('raiz sem fechamento', _opf().replaceFirst('</package>', '\n'), 'o.opf:2'),
    ('comentário sem fim', _opf(extra: '\n<!-- x'), 'o.opf:2'),
    ('atributos colados', _opf(head: '\n').replaceFirst('" href', '"href'), 'o.opf:2'),
    ('declaração dentro: sem linha', _opf(extra: '\n<?xml version="1.0"?>'), 'o.opf'),
    ('doctype dentro: sem linha', _opf(extra: '\n<!DOCTYPE x>'), 'o.opf'),
  ]) {
    test(name, () {
      final doc = parseOpf(xml, opfPath: 'o.opf', sink: sink);
      expect(doc.metadata.titles.single.text, 'T');
      expect(_where(sink).first, 'document.recovered@$location');
    });
  }
});
```
  E os que abrem limpos (sem `document.recovered`), com o valor exato:

| teste | entrada | esperado |
|---|---|---|
| atributo duplicado | `<item id="c" id="z" …>` | `manifest.keys == ['c']` |
| `<` em valor | `href="a<b.xhtml"` | `path == 'a<b.xhtml'` |
| referência numérica inválida | título `&#xFFFFFFFF;&#x;&#65;&#x42;&;&` | `&#xFFFFFFFF;&#x;AB&;&` |
| controle e NUL | título `a\u0001b\u0000c` | code units `[97, 1, 98, 0, 99]` |
| entidade de DTD | `<!DOCTYPE package [<!ENTITY t "exp">]>`, título `&t;` | `&t;` |
| DTD externa | `<!DOCTYPE package SYSTEM "file:///etc/passwd">` | abre, título `T` |
| descrição com marcação | `<p class='a"b' t="1\t2">x &amp; ]]&gt;<i></i><br/><!--c--><?p  z?><![CDATA[<]]>\u0007</p>` | `<p class='a"b' t="1&#x9;2">x &amp; ]]&gt;<i></i><br/><!--c--><?p z?><![CDATA[<]]>&#x7;</p>` |
| descrição com CRLF | `a\r\nb<i>c\r\nd</i>` | igual à entrada |
| OPF todo com prefixo | `<o:package xmlns:o="http://www.idpf.org/2007/opf">…` | 1 item, spine 1 |
| namespace estranho herdado | `<package xmlns="http://outro/">` com metadata, manifest e spine | `MissingPackageDocumentException` |
| descrição com 500 níveis de `<b>` | — | tamanho `500 * 7 + 1` |
| NCX com 63, 64, 65 e 200 níveis | — | profundidade 63, 64, 64, 64; `nav.tooDeep` uma vez a partir de 64 |
| container com prefixo | `<c:rootfile …>` | `[]` |
| encryption malformado | `<e>\n<a></e>` | `[]`, `encryption.invalid@META-INF/encryption.xml` |
| encryption com `Algorithm` repetido | `"A"`, depois `"B"` | vale `A` |
| nav malformado sem sumário | `<nav>\n<a></nav>` | `null`, `nav.invalid@n.xhtml` (sem linha) |

- [ ] **Step 2: rodar** o arquivo. Tudo passa na base (valores medidos em 6345d557). Se algum falhar, corrigir o teste, nunca `lib/`.
- [ ] **Step 3: commit.** `git commit -m "test(container): fixa linhas de erro, DTD, namespaces e innerXml da abertura"`

### Task 3: Ferramentas de comparação e de medição a frio

**Files:**
- Create: `benchmark/tool/open_dump.dart`, `benchmark/tool/cold_probe.dart`, `benchmark/tool/cold_open.dart`
- Test: `benchmark/test/tool/cold_open_test.dart`
- Modify: `benchmark/README.md` (uma seção curta com os três comandos)

**Interfaces — Produces** (só funções que já existem na `main`, para compilar igual nos dois lados):
- `dart run tool/open_dump.dart --out <arquivo> [--hm] [<dir|epub>...]`: uma linha JSON por livro, ordenada por `anonymousId`: `metadata.toJson()`, `descriptionText`, versão, manifest, spine, sumário, page-list, landmarks, a capa de `readInfo(withCover: true)` e os diagnósticos como `código|severidade|location`, **sem a mensagem**. Livro que não abre: o tipo da exceção.
- Abertura inteira: o que já existe, `bench_runner --adapter galley|epub_plus --measure open <livro>` (`runAdapterMeasure`), sem mudança. Processo sem abertura: `--measure read-one` sem `--resource`, que sai com 64 antes de abrir o livro.
- `cold_probe --step none|zip|container|opf|toc <livro>`: só as etapas do Galley, uma abertura por processo, acumuladas (`opf` inclui `zip` e `container`). Imprime `checksum=`.
- `dart run tool/cold_open.dart --metric instructions|time [--runs N] [--steps] [--wait-quiet <min>]`: compila o `bench_runner` (e, com `--steps`, o `cold_probe`) em AOT, grava `hm/epub2-ncx` e `hm/typography` (`buildHandmadeCorpus`) num temporário e alterna Galley e `epub_plus` a cada rodada.
  - `instructions`: `perf stat -x, -e instructions:u`, mediana de 5, menos a do processo sem abertura do mesmo executável. Com `--steps`, a diferença entre etapas seguidas; o resto (capa e montagem do livro) é a abertura inteira menos `toc`.
  - `time`: mediana de 200 do `ns=`. Antes de medir, espera a carga de 1 min cair a 0,5, conferindo a cada 10 s, até `--wait-quiet` minutos (padrão 15); passou disso, sai com 1 e diz a carga. A própria medição eleva a carga: a espera é só antes de cada execução, nunca no meio.
- Em `cold_open.dart`: `double median(List<num> values)`, `Map<String, double> stepCosts(Map<String, double> cumulative)` e `Future<bool> waitQuiet({required double Function() load, required Duration limit, required Future<void> Function(Duration) sleep, double max = 0.5})`.

- [ ] **Step 1: teste que falha.**
```dart
test('mediana e custo por etapa', () {
  expect(median([5, 1, 3]), 3);
  expect(median([4, 1, 3, 2]), 2.5);
  expect(stepCosts({'none': 10, 'zip': 13, 'container': 20, 'opf': 21}),
      {'zip': 3, 'container': 7, 'opf': 1});
});
test('espera a carga cair, com limite', () async {
  final loads = [2.0, 0.9, 0.4]; var slept = Duration.zero;
  Future<void> sleep(Duration d) async => slept += d;
  expect(await waitQuiet(load: () => loads.removeAt(0),
      limit: const Duration(minutes: 1), sleep: sleep), isTrue);
  expect(slept, const Duration(seconds: 20));
  expect(await waitQuiet(load: () => 3,
      limit: const Duration(minutes: 1), sleep: sleep), isFalse);
});
```
  `cd benchmark && nice -n 19 dart test test/tool/cold_open_test.dart`: falha por função inexistente.
- [ ] **Step 2: implementar** as três e ver o teste passar; `dart analyze --fatal-infos` em `benchmark/`.
- [ ] **Step 3: linha de base.** `dart run tool/cold_open.dart --metric instructions --steps`. Esperado perto de 5,24 M (`epub2-ncx`) e 5,65 M (`typography`) no Galley e 3,73 M e 3,74 M no `epub_plus`. Diferença acima de 5%: entender antes de seguir. Anotar no PR.
- [ ] **Step 4: conferir o dump.** Duas execuções de `open_dump --hm` no mesmo commit dão arquivos iguais (`cmp`).
- [ ] **Step 5: commit.** `git commit -m "bench: abertura a frio por etapa e dump do livro aberto para comparar branches"`

---

## PR 2 — O módulo

### Task 4: Tokenizador

**Files:**
- Create: `lib/src/core/xml/xml_exception.dart`, `lib/src/core/xml/xml_tokenizer.dart`
- Modify: `test/support/xml_oracle.dart` (`drainTokens`)
- Test: `test/core/xml/xml_tokenizer_test.dart`, `test/core/xml/xml_tokenizer_linear_test.dart` (tag `timing`), `test/architecture/xml_isolation_test.dart`

**Interfaces — Consumes:** `isXmlSpace(int)`, `xmlNameEnd(String, int)`, `linearHtml5Entities.decode(String)`.
**Produces:**
```dart
final class XmlException implements Exception {
  XmlException(this.message, {this.source, this.offset});
  final String message; final String? source; final int? offset;
  int? get line; int? get column; // base 1; nulos sem offset; calculados só quando pedidos
  // toString: 'XmlException: <message> at <line>:<column>'
}
enum XmlTokenKind { startElement, endElement, text, cdata, comment, processing, doctype, declaration }
final class XmlTokenAttribute { final String name; final String value; final bool singleQuoted; }
final class XmlTokenizer {
  XmlTokenizer(this.source, {int offset = 0});
  final String source;
  bool moveNext(); // false no fim; no erro lança e a leitura seguinte começa 1 unidade depois do início do token
  XmlTokenKind get kind; int get start; int get end;
  String get name;  // elemento, alvo da PI, doctype
  String get value; // texto decodificado; CDATA, comentário e PI crus
  List<XmlTokenAttribute> get attributes; // repetidos incluídos
  bool get isSelfClosing;
}
```

- [ ] **Step 1: testes que falham.**
  - Tokens de `<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x "]>">]><a b='1' c=d e>t&amp;<![CDATA[&]]><!--c--><?p  z?></a><b/>`: tipo, `name`, `value`, atributos com `singleQuoted`, `isSelfClosing`, e `source.substring(start, end)` de cada um igual ao trecho original.
  - **Contra o `parseEvents`** (não validante, `withLocation: true`): em `xmlCases`, `xmlSamples()` e 40 mutações de cada amostra, a mesma sequência de tipo, `start`, `stop`, nome e valor e, a cada erro, a mesma posição; depois do erro, os dois continuam e seguem iguais até o fim.
  - `XmlException`: linha e coluna de `'a\rb\r\nc\nd'` em todo deslocamento iguais às de `Token.lineAndColumnOf` do petitparser; sem `offset`, as duas nulas.
  - Todo laço de leitura dos testes tem teto: mais de `s.length + 1` tokens e erros somados é `fail`. O tempo limite do teste não interrompe laço síncrono, e um leitor que não avança travaria a execução. Fica em `drainTokens(String)`, em `xml_oracle.dart`.
  - `XmlTokenizer(s, offset: k)` dá os tokens de `s.substring(k)` deslocados de `k`.
- [ ] **Step 2: teste de linearidade**, com `expectSixteenfoldLinear` (`test/support/time_guard.dart`), lendo até o fim e contando os erros:
  - `'<!DOCTYPE a [' + X * n + ']'` (sem nenhum `>` depois: é o que faz cada declaração falhar), para X em `<!ELEMENT `, `<!ELEMENT "`, `<!ENTITY '"`, `<!--`, `<?x `, `%a`;
  - `'<!DOCTYPE a [' + '<!ELEMENT ' * n + '"]'`: uma aspa só, no fim;
  - `'<a>' + '<!DOCTYPE x [' * n + ']'`: um erro por doctype, e a leitura retomada dentro do anterior; o mesmo com `<!DOCTYPE x [<!ELEMENT "`, `<!DOCTYPE x [<!--` e `<!DOCTYPE x [<!ENTITY '"`;
  - `'<a>' + X * n` para X em `<!--`, `<![CDATA[`, `<?x `, `<!DOCTYPE x [`, `<b c="`, `</b `, `&`.
- [ ] **Step 3: arquitetura.** `xml_isolation_test.dart`: (a) nenhum arquivo de `lib/src/core/xml/` importa caminho com `features/`; (b) dentro dele, `package:xml` só em `linear_html5_entities.dart`; (c) os arquivos de `container/` que importam `package:xml` são **exatamente** os de um conjunto `_pendentes`, que começa com os 10 de hoje e encolhe a cada tarefa. Um controle prova que a regra reprova um import proibido.
- [ ] **Step 4: rodar** os três. Esperado: falha de compilação por `XmlTokenizer` inexistente.
- [ ] **Step 5: implementar.** Laço sobre `codeUnitAt`; valor e texto só decodificados quando há `&`. Pontos que assinatura e testes não determinam:
  - **Erro em tag:** o atributo é opcional e, nele, o `= valor` também. Se o valor falha, o atributo fica com `''` e o erro é onde o `>` era esperado, depois dos espaços que seguem o último trecho lido.
  - **`<?xml`:** tenta a declaração; se falha, tenta PI com alvo `xml`; se as duas falham, vale a posição mais distante. A mesma regra decide entre as formas de `<!`.
  - **Doctype:** identificador externo e subconjunto são opcionais; se um falha, o erro é onde o `>` era esperado.
  - **Subconjunto do doctype, linear mesmo com a retomada depois do erro.** Duas tabelas por posição (`Int32List` do tamanho do texto, criadas no primeiro subconjunto): fim da declaração e fim do subconjunto, cada uma com desconhecido, falhou ou o fim. As duas andam igual: a partir de `p`, se a posição já tem resultado, vale ele; senão, anota a posição e avança; no fim, **toda posição percorrida** recebe o resultado, de sucesso ou de falha. O resultado só depende do sufixo do texto, então reaproveitá-lo é exato.
    - Declaração (`<!ELEMENT`, `<!ATTLIST`, `<!ENTITY`, `<!NOTATION`, a partir do fim da palavra): `>` termina; aspa com par salta para depois do par; aspa sem par e qualquer outra unidade avançam 1; fim do texto é falha.
    - Subconjunto: `]` termina; declaração, PI com alvo válido e comentário completos saltam para o fim deles; o resto avança 1; fim do texto é falha.
  - **Buscas de `>`, `]`, aspas, `-->`, `]]>` e `?>` no caminho de erro:** um índice preguiçoso das ocorrências (a varredura só avança e guarda as posições; a consulta é por busca binária). Responde também "não há mais" e aceita posições fora de ordem, ao contrário do `_Finder` do `tolerant_xml.dart`, que as exige crescentes. O caminho sem erro usa `indexOf`.
  - Prototipado em 2026-12-21, fora do repositório: 170 mil entradas sorteadas, com retomada, sem divergência de fim nem de posição de erro contra o 6.6.1; passos por unidade de texto iguais em n = 1.000 e 8.000 (até 6,4) em todas as entradas de doctype acima.
- [ ] **Step 6: verificar** os três arquivos mais `xml_grammar_test.dart`, com `--tags timing` no de linearidade.
- [ ] **Step 7: commit.** `git commit -m "feat(xml): tokenizador linear com a gramática do package:xml"`

### Task 5: Mini-DOM e montador estrito

**Files:**
- Create: `lib/src/core/xml/xml_dom.dart`, `lib/src/core/xml/xml_parser.dart`
- Modify: `lib/src/core/xml/linear_html5_entities.dart`, `test/support/xml_oracle.dart`
- Test: `test/core/xml/xml_dom_test.dart`, `test/core/xml/xml_differential_test.dart`

**Interfaces — Consumes:** Tasks 1 e 4. **Produces** (nomes iguais aos do `package:xml`, para o parser migrado trocar pouco além do import):
```dart
// xml_parser.dart
XmlDocument parseXml(String source); // lança XmlException
// xml_dom.dart
sealed class XmlNode {
  XmlNode? get parent; XmlElement? get parentElement; XmlDocument? get document;
  List<XmlNode> get children; String? get value;
  Iterable<XmlElement> get childElements;
  Iterable<XmlElement> get descendantElements; // ordem do documento, sem o próprio nó
  Iterable<XmlElement> findAllElements(String qualified);
  String get innerText; String get innerXml;
  void append(XmlNode child);
}
final class XmlDocument extends XmlNode { XmlElement get rootElement; }
final class XmlElement extends XmlNode {
  XmlElement(XmlName name, {Iterable<XmlAttribute> attributes = const [], bool selfClosing = true});
  XmlName get name; List<XmlAttribute> get attributes;
  bool selfClosing; String? getAttribute(String qualified);
}
final class XmlAttribute { XmlAttribute(XmlName name, String value, {bool singleQuoted = false}); XmlName get name; String get value; }
final class XmlName { XmlName(String qualified); String? get prefix; String get local; String get qualified; String? get namespaceUri; }
final class XmlText, XmlCDATA, XmlComment extends XmlNode { (String value); }
final class XmlProcessing extends XmlNode { XmlProcessing(String target, String value); }
// linear_html5_entities.dart (o escape do XmlWriter, sem levar package:xml ao DOM)
String encodeXmlText(String text);
String encodeXmlAttribute(String value, {required bool singleQuoted}); // com as aspas
// xml_oracle.dart
XmlOutcome galleyOutcome(String xml);
```

- [ ] **Step 1: diferencial que falha.**
```dart
void same(String xml) {
  drainTokens(xml); // falha, em vez de travar, se o leitor não avança
  expect(galleyOutcome(xml), packageOutcome(xml), reason: jsonEncode(xml));
}
for (final (name, xml, _) in xmlCases) { test(name, () => same(xml)); }
for (final MapEntry(key: name, value: xml) in xmlSamples().entries) {
  test('amostra $name', () => same(xml));
  test('fuzz de $name', () {
    final count = int.parse(Platform.environment['GALLEY_XML_FUZZ'] ?? '200');
    for (final m in mutateXml(xml, seed: name.length, count: count)) { same(m); }
  });
}
group('corpus real', skip: hasCorpus ? false : 'GALLEY_PUBLIC_CORPUS ausente', () {
  test('mesma árvore ou mesma posição de erro', () {
    var read = 0, rejected = 0;
    for (final (name, xml) in corpusSamples()) {
      expect(galleyOutcome(xml), packageOutcome(xml), reason: name);
      read++;
      if (!packageOutcome(xml).accepted) rejected++;
    }
    print('$read documentos, $rejected recusados pelos dois');
  }, timeout: const Timeout(Duration(minutes: 30)));
});
```
  `hasCorpus` vem do `xml_samples.dart`, com a regra do `corpusSamples()`; o `print` pede `// ignore_for_file: avoid_print`, como no `cover_corpus_test.dart`.
- [ ] **Step 2: testes próprios do DOM** (`xml_dom_test.dart`):
  - `innerXml`, `innerText`, `descendantElements` e `document` numa árvore de 200.000 níveis, sem estourar a pilha;
  - `<i></i>` × `<br/>`: `selfClosing` falso só no elemento fechado por tag sem filhos;
  - elemento criado à mão e sem pai: `document == null`, `namespaceUri == null`, `childElements` vazio;
  - **Review Focus 5:** dois `XmlTokenizer` avançados alternadamente dão os mesmos tokens que um de cada vez; `parseXml` do mesmo texto em `Isolate.run` e no raiz, ao mesmo tempo, dá a mesma árvore.
- [ ] **Step 3: rodar** os dois. Esperado: falha de compilação por `parseXml` inexistente.
- [ ] **Step 4: implementar.** Pilha explícita em tudo. Vale o primeiro erro na ordem do documento, com a posição do **início** do token nas regras de documento e de aninhamento, e a do fim do texto em elemento sem fechamento e em documento sem raiz. Declaração ou doctype dentro de elemento: `XmlException` sem `offset`. `namespaceUri`: com prefixo, procura `xmlns:prefixo` do elemento para cima; sem prefixo, `xmlns` — **atributos também**. Num nome, o prefixo só existe se o primeiro `:` não está no começo.
- [ ] **Step 5: verificar** `test/core/xml/`; uma vez, `GALLEY_XML_FUZZ=5000` só no diferencial. Divergência achada vira caso em `xmlCases`.
- [ ] **Step 6: corpus real (exigido pelo spec).** `GALLEY_PUBLIC_CORPUS=/home/eduardo8006/Documentos/projetos/galley/.corpus-cache/pg-wide nice -n 19 flutter test --concurrency=1 test/core/xml/xml_differential_test.dart --plain-name 'corpus real'` (300 livros, só leitura). Zero divergência de árvore e de posição; anotar no PR os totais impressos.
- [ ] **Step 7: conferir o CI do PR:** checksums iguais e nenhum benchmark acima de +0,5%. O módulo ainda não é usado, então qualquer diferença é ruído a explicar.
- [ ] **Step 8: commit.** `git commit -m "feat(xml): mini-DOM e leitura estrita, iguais ao package:xml no diferencial"`

---

## PR 3 — Capa e descrição

### Task 6: Página de capa e descrição em texto

**Files:** Modify: `container/data/cover/cover_page_scanner.dart` (`scanCoverPage`, `_scanDocument`), `container/domain/metadata/description_text.dart` (`_markupToMarked`, `_walk`), `xml_isolation_test.dart`. Test: `tcontainer/data/cover/cover_page_scanner_test.dart`, `tcontainer/domain/metadata/description_text_test.dart`.

**Interfaces — Consumes:** `parseXml`, `XmlException` e os nós da Task 5. `scanCoverPage` e `descriptionToText` não mudam.

- [ ] **Step 1: RED da capa.** Tirar o arquivo de `_pendentes`: o teste de arquitetura falha com o caminho dele.
- [ ] **Step 2: regressões da capa, verdes antes e depois:** imagem dentro de 1.000 `<div>` é achada (**Review Focus 3**); texto só em CDATA conta como texto visível; comentário entre `body` e `img` não conta; `alt` repetido vale o primeiro; `<IMG>` sem fechamento cai no regex com o mesmo `paths`.
- [ ] **Step 3: trocar** o import, `XmlDocument.parse(…)` por `parseXml(xhtml)` e `on XmlException` pelo tipo novo. `_scanWithRegex` fica. `const XmlEntityMapping _entities` vira `const _entities`: o tipo inferido dispensa o import do `package:xml`.
- [ ] **Step 4: verificar** `tcontainer/data/cover/` e a arquitetura. No CI, `container/cover-page-scan*` não sobe. `git commit -m "perf(cover): página de capa lida sem o package:xml"`
- [ ] **Step 5: RED da descrição**, como no Step 1. O `description_text_equivalence_test` já compara com a cópia congelada, que segue no `package:xml`: é o diferencial desta parte.
- [ ] **Step 6: regressão:** `descriptionToText('${'<b>' * 20000}x${'</b>' * 20000}')` continua `'x'`.
- [ ] **Step 7: trocar** `XmlDocument.parse('<div>$fixed</div>', …)` por `parseXml('<div>$fixed</div>')`, com o mesmo cuidado no tipo de `_entities`.
- [ ] **Step 8: verificar** os `description_text*_test.dart`, `opf_metadata_parser_test.dart` e a arquitetura. `git commit -m "perf(metadata): descriptionText lido sem o package:xml"`

---

## PR 4 — Container, NCX e nav (depois da 0.2.5)

Partir da `main` já com o PR 7 da 0.2.5. Conferir antes: `public_messages_language_test` verde e nenhum `modo tolerante` em `lib/src/features/container/` nem nos testes dele.

### Task 7: Tolerante sobre o tokenizador

**Files:**
- Rename: `container/data/parsers/tolerant_xml.dart` → `tolerant_xml_package.dart` (temporário, sem mudar nada dentro)
- Create: `container/data/parsers/tolerant_xml.dart`
- Modify: `container_xml_parser`, `ncx_parser`, `nav_parser` e `opf_parser` (só o import, para o temporário), `xml_isolation_test.dart`
- Test: `tcontainer/data/parsers/tolerant_xml_test.dart` e, novo, `tolerant_xml_differential_test.dart`

**Interfaces — Consumes:** Tasks 4 e 5. **Produces** (com os tipos do mini-DOM; os mesmos nomes do antigo):
```dart
XmlDocument? parseTolerantXml(String text, {Set<String> leaves = const {}, Set<String> siblings = const {}});
Diagnostic recoveredDiagnostic(XmlException failure, String path); // 'path:linha', ou 'path' sem linha
const Set<String> htmlVoidElements;
```

- [ ] **Step 1: diferencial que falha.** O novo e o do temporário dão a mesma árvore (o formato do `xml_oracle`, exposto como `treeOf(doc)` para os dois tipos) ou os dois dão `null`, com as quatro configurações reais: OPF (`item`, `itemref`, `reference`, `meta`, `link`), container (`rootfile`), NCX (`content`, `text`) e nav (`htmlVoidElements`, com `siblings: {'li'}`). Entradas: `xmlCases`, `xmlSamples()`, 100 mutações de cada amostra, e os `_pathological` (n = 50) e `_crossProduct` (n = 3) do teste atual, movidos para `test/support/xml_cases.dart`. Mais um grupo `corpus real`, como o da Task 5: cada documento de `corpusSamples()` como está e com 3 mutações, na configuração do tipo dele; quando o estrito recusa, também o `location` do `recoveredDiagnostic`.
- [ ] **Step 2: migrar `tolerant_xml_test.dart`** sem mudar expectativa: `_strict` usa `parseXml`, os tipos vêm do mini-DOM e `XmlParserException('x')` vira `XmlException('x')`.
- [ ] **Step 3: rodar** os dois. Esperado: falha de compilação ou de tipo.
- [ ] **Step 4: implementar.** `_Preparer` e `_Finder` copiados sem mudança; `_Builder` com os nós novos: atributo repetido some (vale o primeiro), texto contíguo vira um nó só, e a tolerância a erro no meio da leitura (caractere vira texto, segue no próximo) fica.
- [ ] **Step 5: verificar** os dois testes, os quatro `*_parser_test.dart` e a arquitetura (`_pendentes` ganha o temporário).
- [ ] **Step 6: corpus real,** com o comando da Task 5 trocando o arquivo por `tcontainer/data/parsers/tolerant_xml_differential_test.dart`; anotar os totais no PR.
- [ ] **Step 7: commit.** `git commit -m "feat(container): modo tolerante sobre o tokenizador próprio"`

### Task 8: container.xml, encryption.xml, NCX e nav

Um commit por parser. O NCX usa `collapseNavText`, `resolveNavHref` e `maxNavDepth` do `nav_parser`; nenhum deles recebe nó de XML, então a ordem entre os dois não importa.

**Files:** Modify: `container/data/parsers/container_xml_parser.dart`, `encryption_parser.dart`, `ncx_parser.dart`, `nav_parser.dart`, `xml_isolation_test.dart`. Test: o `*_parser_test.dart` de cada um e `package_behavior_test.dart`.

**Interfaces — Consumes:** `parseXml` e os nós (Task 5), `parseTolerantXml` e `recoveredDiagnostic` (Task 7). As funções públicas dos parsers não mudam.

Em cada parser, o RED é tirar o arquivo de `_pendentes` (a arquitetura falha com o caminho dele), e o comentário sobre o mapeamento de entidades sai, porque perde o sentido. Nenhuma expectativa muda.

- [ ] **Step 1: `container.xml`.** RED; trocar os imports, `parseXml(xml)` e o tolerante do arquivo novo. Verificar o teste dele, `package_behavior_test.dart`, `tcontainer/domain/epub_book_test.dart` e a arquitetura. `git commit -m "perf(container): container.xml lido sem o package:xml"`
- [ ] **Step 2: `encryption.xml`, regressão verde na base:** `EncryptedData` aninhado e `CipherReference` fora de `CipherData` dão os mesmos recursos, na mesma ordem.
- [ ] **Step 3: `encryption.xml`.** RED; trocar. Só estrito: malformado continua `encryption.invalid` e `[]`. Verificar como no Step 1 (o `epub_book_test` cobre DRM e fontes ofuscadas). `git commit -m "perf(container): encryption.xml lido sem o package:xml"`
- [ ] **Step 4: NCX e nav, regressões verdes na base (Review Focus 4):**
```dart
test('nav todo com prefixo e epub ligado a outro URI', () {
  final nav = _parse('<h:nav xmlns:h="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://outro/" epub:type="toc"><h:ol><h:li>'
      '<h:a href="a.xhtml">A</h:a></h:li></h:ol></h:nav>', sink)!;
  expect(nav.toc.single.label, 'A');
});
```
  Mais: `ops:type` com `xmlns:ops="http://www.idpf.org/2007/ops"` vale como `epub:type`; `x:hidden` não esconde; NCX com `<n:navPoint>` lê o mesmo sumário.
- [ ] **Step 5: nav.** RED; trocar. Os regex ficam para a Task 10. Verificar como no Step 1 (nav vazio cai no NCX). `git commit -m "perf(container): nav lido sem o package:xml"`
- [ ] **Step 6: NCX.** RED; trocar; verificar como no Step 1. `git commit -m "perf(container): NCX lido sem o package:xml"`
- [ ] **Step 7: comparar o PR inteiro.** `open_dump --hm` mais o corpus público local (`.corpus-cache` do checkout principal, só leitura) na base e na branch: `cmp` igual. No CI, `container/nav-parse-large`, `ncx-parse-large` e `open-*` não sobem.

---

## PR 5 — OPF

### Task 9: OPF, metadados, fim do código temporário e medição 1

**Files:**
- Modify: `container/data/parsers/opf_parser.dart`, `opf_xml.dart`, `opf_metadata_parser.dart`, `xml_isolation_test.dart`, `CHANGELOG.md`, `docs/PENDENCIAS.md`
- Move: `container/data/parsers/tolerant_xml_package.dart` → `tcontainer/data/parsers/tolerant_xml_legacy.dart` (cópia congelada, sem `recoveredDiagnostic`, com o cabeçalho do `description_text_legacy.dart`)
- Test: `opf_parser_test.dart`, `opf_metadata_parser_test.dart`, `package_behavior_test.dart`, `tcontainer/domain/epub_book_test.dart`

**Interfaces — Consumes:** Tasks 5 e 7. `isOpfElement`, `isDcElement`, `opfAttribute`, `xmlLang`, `parseEpubVersion` e `parseOpfMetadata` mantêm nome e forma, com o `XmlElement` do mini-DOM.

- [ ] **Step 1: RED**, em `tcontainer/domain/epub_book_test.dart`, que já usa `EpubBook.fromBytes` e `buildEpub`; as regressões do Step 2 que abrem o livro ficam ao lado, e as que só leem o OPF, em `opf_parser_test.dart`.
```dart
test('descrição com 20.000 níveis abre o livro', () async {
  const item = '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>';
  final deep = '${'<b>' * 20000}x${'</b>' * 20000}';
  final book = await EpubBook.fromBytes(buildEpub({
    'OEBPS/content.opf': opf3(manifest: item, spine: '<itemref idref="c1"/>',
        extraMetadata: '<dc:description>$deep</dc:description>'),
    'OEBPS/ch1.xhtml': '<html/>',
  }));
  expect(book.metadata.description, deep);
  expect(book.metadata.descriptionText, 'x');
});
```
  Hoje: `CorruptArchiveException` com `Stack Overflow`. E a arquitetura: `_pendentes` fica vazio, e a regra (c) vira "nada em `container/` importa `package:xml`", a prova de que a abertura não monta o parser dele.
- [ ] **Step 2: regressões, verdes na base:**
  - **Review Focus 1:** OPF em UTF-16 LE com BOM e erro na linha 3 (`<b>` sem fechamento), por `EpubBook.fromBytes`: abre com `document.recovered` em `OEBPS/content.opf:3`; o mesmo em UTF-8 com BOM.
  - **Review Focus 2:** OPF com 10.000 itens e 500 `<meta refines="#iN">` para itens do manifest abre, e `expectScalesLinearly` (1.250 → 10.000 itens) passa.
  - `refines` para o `id` do próprio `<package>` não gera aviso; OPF sem `<metadata>` segue com `opf.titleMissing`.
- [ ] **Step 3: trocar.** `package = parseXml(xml).rootElement`; `XmlElement(XmlName('metadata'))` no OPF sem `<metadata>`; `metadata.document?.rootElement ?? metadata` como está. A mensagem de `_recoverPackage` continua terminando em `$failure`, agora com o texto do módulo novo. Em `opf_metadata_parser_test.dart`, `_package` usa `parseXml`.
- [ ] **Step 4: mover o temporário** e apontar o diferencial da Task 7 para a cópia.
- [ ] **Step 5: verificar** os quatro testes, `tolerant_xml*_test.dart`, `epub_info_test.dart`, `epub_book_cover_test.dart` e `test/architecture/`.
- [ ] **Step 6: ponta a ponta.** `open_dump` com `--hm`, o corpus público e `.corpus-cache/pg-wide` (300 livros), na base e na branch: `cmp` igual. No CI, `open-*`, `read-info-*` e `shelf-300` com checksum igual.
- [ ] **Step 7: CHANGELOG.** `### Changed`: "Opening a book no longer builds the `package:xml` parser: the container, package, NCX, navigation, encryption and cover page documents are read by an internal linear reader that accepts and rejects the same input. The wording of XML errors in diagnostics and in `MissingPackageDocumentException` changed; codes and lines did not." `### Fixed`: "Fixed a book with a pathologically nested `dc:description` failing to open with `CorruptArchiveException`."
- [ ] **Step 8: commit.** `git commit -m "perf(container): OPF lido sem o package:xml; descrição com aninhamento fundo abre"`
- [ ] **Step 9: medição 1, só o tokenizador.** `cd benchmark && dart run tool/cold_open.dart --metric instructions --steps`, na base do PR 4 e neste head. Instruções aceitam a máquina ocupada; tempo, não. Tabela no PR: livro × etapa (`zip`, `container`, `opf`, `toc`, abertura inteira), antes, depois e `epub_plus`.
- [ ] **Step 10: avaliar.** O esperado é cair perto de 1,97 M (a montagem do parser). Queda menor que 1,5 M: algo ainda monta o parser ou o leitor é caro; achar com `perf record` e corrigir **neste PR**. Se ainda assim o total ficar acima do `epub_plus`, seguir para as regex, que fazem parte do trabalho previsto, e avisar o mantenedor com a tabela.
- [ ] **Step 11: pendências.** Em `docs/PENDENCIAS.md`, "Velocidade do `package:xml`": parte A feita, parte B (capítulos) pendente, com os números; anotar o percurso recursivo do scanner de capa. `git commit -m "docs: pendência do package:xml — parte A feita, capítulos pendentes"`

---

## PR 6 — Regex do primeiro uso, e aceite

### Task 10: Regex da abertura lidos à mão

**Files:**
- Create: `lib/src/core/text/white_space.dart`
- Modify: `lib/src/core/path/epub_path.dart` (`_scheme`), `container/domain/metadata/language_tag.dart` (os quatro que rodam em toda abertura: `_primaryPattern`, `_extlangPattern`, `_scriptPattern`, `_regionPattern`), `container/domain/metadata/w3cdtf.dart` (`_w3cdtf`), `opf_xml.dart` (`splitProperties`), `opf_metadata_parser.dart` (`parseEpubVersion`, `_line`), `nav_parser.dart` (`_blank`), `description_text.dart` (a cópia privada `_isRegExpSpace` sai)
- Test: `test/core/text/white_space_test.dart`, `test/core/path/first_use_regex_equivalence_test.dart`, `tcontainer/domain/metadata/first_use_regex_equivalence_test.dart`, `opf_metadata_parser_test.dart`, `nav_parser_test.dart`

**Interfaces — Produces:**
```dart
bool isRegExpSpace(int c);                 // o `\s` do RegExp: sem U+0085, com U+FEFF
String collapseRegExpSpace(String s);      // replaceAll(RegExp(r'\s+'), ' ')
List<String> splitRegExpSpace(String s);   // split(RegExp(r'\s+')) sem os vazios
```
`resolveHref`, `normalizeLanguageTag`, `parseW3cdtf`, `splitProperties` e `collapseNavText` não mudam.

- [ ] **Step 1: equivalência que falha.** `isRegExpSpace` contra `RegExp(r'\s')` em 0..0xFFFF; as outras duas contra o regex em 20.000 textos de `Random(1)` sobre `' \t\n\r\u0085\u00A0\u2003\uFEFFab'`. Falha por função inexistente.
- [ ] **Step 2: equivalência das funções públicas** contra cópias congeladas com regex, **dentro do teste**, verdes na base:
  - `resolveHref`: alfabeto `aZ0+.-:/#?%é`, 20.000 textos;
  - `normalizeLanguageTag`: 1 a 5 subtags de 1 a 9 caracteres de `aZ09é_-`, e as tags do teste atual;
  - `parseW3cdtf`: as datas do teste atual com 0 a 2 caracteres trocados por `0`–`9`, `-`, `:`, `T`, `Z`, `+`, `.`, `,`, `\n` ou `٣` (`\d` só aceita ASCII), 20.000 textos.
- [ ] **Step 3: implementar** com laços sobre `codeUnitAt`; `parseW3cdtf` lê campos de posição fixa. Os outros regex dos arquivos (`_hexPair`, `_variantPattern` e seguintes) ficam.
- [ ] **Step 4: verificar** os três e os `epub_path`, `language_tag_test.dart` e `w3cdtf_test.dart` atuais. Prova de que a equivalência morde: aceitar `_` em `_scheme` por um instante e ver falhar. `git commit -m "perf(container): esquema de URL, idioma e data lidos sem regex na abertura"`
- [ ] **Step 5: regressões do OPF e do nav, verdes antes e depois:** `splitProperties(' nav\u00A0svg\n nav ')` = `{'nav', 'svg'}`; `splitProperties('a\u0085b')` = `{'a\u0085b'}`; título `'a\u0085 \u2003b'` = `'a\u0085 b'`; `collapseNavText('a\u00A0 \fb')` = `'a\u00A0 b'` (o conjunto do nav é só `[ \t\r\n\f]`, **sem** `\v` nem NBSP); `epub:type="toc\vx"` é um token só.
- [ ] **Step 6: trocar no OPF e no nav.** O nav ganha um laço próprio, com o conjunto dele; o `trim()` do Dart fica onde está. Verificar `tcontainer/data/parsers/` e os `description_text*_test.dart`.
- [ ] **Step 7: provar o ganho de cada commit:** `cold_open --metric instructions` cai nos dois livros. O que não cair é revertido: não há outro motivo para a troca.
- [ ] **Step 8: commit.** `git commit -m "perf(container): espaços do OPF e do nav separados sem regex"`

### Task 11: Medição 2 e critério de aceite

- [ ] **Step 1: instruções por etapa**, como na Task 9, com a coluna "depois das regex".
- [ ] **Step 2: tempo de parede, só em máquina quieta:** carga de 1 min até 0,5; nenhum `flutter`, `dart`, Gradle ou navegador rodando; governador em `performance` (não mexer nele). Combinar a janela com o usuário e **não encerrar processo de ninguém**. `dart run tool/cold_open.dart --metric time --runs 200 --wait-quiet 15`, duas vezes: a segunda espera a carga que a primeira deixou. Se o limite estourar, a medição não vale; combinar outra janela, sem subir o teto de carga.
- [ ] **Step 3: veredito.** Passa se a mediana do Galley fica **abaixo** da do `epub_plus` nos dois livros e nas duas vezes.
- [ ] **Step 4: se não passar, PARAR.** Medir, sem commitar, quanto dariam os regex fora da lista (`_coverName`, `_coverWord`, `_blank` do scanner; identificador, série, `_hexPair`) e o CRC-32 dos metadados. Levar ao mantenedor a tabela por etapa, os tempos e essas estimativas; ele decide. Nada além do previsto entra sem essa resposta. As correções já feitas podem ir para a `main`: só o critério fica aberto.
- [ ] **Step 5: se passar,** atualizar "Abertura a frio de livros pequenos" em `docs/PENDENCIAS.md` com os números e apagar o que foi resolvido; no CHANGELOG, acrescentar o ganho medido (instruções e ms, antes e depois). "Mais rápido que X" em página pública é decisão do mantenedor.
- [ ] **Step 6: commit.** `git commit -m "docs: abertura a frio medida contra o epub_plus"`

---

## Riscos

| risco | sinal | resposta |
|---|---|---|
| Posição de erro diferente num caso raro | fuzz do diferencial | vira caso em `xmlCases`; corrigir o leitor, nunca a expectativa |
| O CI resolve outro `xml` ou `petitparser` e o oráculo muda | falha a referência (Task 1), não só o diferencial | tratar como mudança de upstream; o `lib/` segue o 6.6.1 |
| Duas bibliotecas de XML no executável: o AOT desvirtualiza menos e os benchmarks de documento sobem 0,2–0,3% | gate de instruções nos PRs 2 a 5 | classes `final`, sem interface comum; se passar de +0,5%, investigar, sem rótulo |
| Ganho só no benchmark | etapas do `cold_open` | a prova é a abertura AOT real, sem atalho por tamanho ou nome de livro |
| Tolerante duplicado entre os PRs 4 e 5 | arquivo temporário esquecido | `_pendentes` da arquitetura só zera sem ele |
| Percurso recursivo do scanner de capa estoura em página patológica | já é assim hoje | fora do escopo; anotar em `PENDENCIAS.md` na Task 9 |
| 0.2.5 atrasa | PRs 1, 2 e 3 prontos e parados | rebasear e repetir o diferencial antes do merge; a Task 7 não começa antes |
