# Tokenizador XML próprio, parte A: abertura do livro

Data: 2026-12-15; atualizado em 2026-12-21 para o código da `main`
(6345d557). Estado: **aprovado** pelo mantenedor em 2026-12-21, com os três
pontos que estavam em aberto resolvidos (ver "Decisões fechadas").

## Intenção

Abrir um livro pequeno no Galley mais rápido que os concorrentes, para que
"fast" no pub.dev tenha número por trás. A frio, na mesma máquina e na mesma
rodada, o Galley levava ~1,95 ms e o `epub_plus` ~1,21 ms (2026-12-15, depois
do PR #70). Em instruções, recontadas em 2026-12-21 (AOT, Dart 3.14.0,
`perf stat`, mediana de 5, descontado o processo sem abertura):

| livro | Galley | `epub_plus` |
|---|---|---|
| `epub2-ncx` | 5,24 M | 3,73 M |
| `typography` | 5,65 M | 3,74 M |

O que sobra é, sobretudo, **montar o parser do `package:xml`** no primeiro uso
(1,97 M; petitparser, guardado por mapeamento de entidades) e **compilar
regex** no primeiro uso (~0,15 M cada). Tirar só a montagem já deixaria as
instruções abaixo das do `epub_plus`, no `typography` por pouco. O critério
continua sendo tempo, não instruções.

A parte B (capítulos, `EventAdapter`, onde o XML é ~43% do parse) tem spec
próprio, depois desta.

## Objetivos

1. Nenhum parser da abertura monta o parser do `package:xml` (tabela em
   "Parsers").
2. Abertura a frio de livro pequeno **abaixo da do `epub_plus`**, medida na
   mesma máquina e na mesma rodada, com o mesmo método do PR #70 (AOT, um
   processo por abertura, mediana de 200, `epub2-ncx` e `typography`).
   **É critério de aceite, com teto** (decisão do mantenedor): o trabalho
   inclui o tokenizador e o regex do primeiro uso no caminho da abertura. Se,
   depois disso, ainda não passar, o construtor para e traz os números
   (instruções por etapa da abertura); o mantenedor decide se entra o CRC-32
   dos metadados ou outra coisa.
3. Resultado idêntico ao atual: a mesma `EpubBook`, os mesmos metadados, o
   mesmo sumário, a mesma capa e os mesmos diagnósticos, incluindo o que hoje
   é rejeitado como XML malformado e o que é recuperado pelo modo tolerante.
   - "Mesmos diagnósticos" quer dizer o mesmo código, a mesma severidade e a
     mesma linha e coluna. O **texto** da mensagem de erro de XML pode mudar,
     inclusive o da `MissingPackageDocumentException`, que é pública; fica
     registrado no CHANGELOG.
   - A referência de comportamento é o `package:xml` 6.6.1, peculiaridades
     incluídas: CRLF e espaço em atributo não normalizados (dart-xml#220 e
     #225). As diferenças da 7.x entram na pendência da migração.

## Parsers

Todo `import` de `package:xml` em `lib/` (2026-12-21). Em `features/container`,
sai de todos:

| arquivo (linha do import) | o que usa | parte |
|---|---|---|
| `parsers/container_xml_parser` (1) | `findAllElements`, `getAttribute` | A |
| `parsers/opf_parser` (1), `opf_xml` (1), `opf_metadata_parser` (1) | filhos, descendentes, atributos com namespace, `innerText`, `innerXml`, raiz a partir de um elemento, elemento vazio criado à mão | A |
| `parsers/ncx_parser` (1) | filhos, `getAttribute`, `innerText` | A |
| `parsers/nav_parser` (1) | o mesmo, mais lista de atributos (`epub:type`, `hidden`) | A |
| `parsers/encryption_parser` (2) | descendentes, `getAttribute`; só estrito | A |
| `parsers/tolerant_xml` (1, 2) | **novo**: `parseEvents` com posição e montagem da árvore | A |
| `cover/cover_page_scanner` (3) | nós de texto, CDATA e elemento; só em página com imagem | A |
| `domain/metadata/description_text` (1) | idem; **não roda na abertura**, só no getter `descriptionText`, mas sem ele a ficha do livro montaria o parser | A |
| `core/xml/linear_html5_entities` (1) | só a tabela de entidades; não monta parser | fica |
| `features/document/data/`: `event_adapter` (3, 4), `parse_document` (4), `recovery` (1, 2) | eventos dos capítulos | B |

Desde 2026-12-15 entrou só o `tolerant_xml`; nenhum sumiu. Ele não pode
ficar para trás: container.xml, OPF, NCX e nav leem com o mesmo código a árvore
do estrito e a do tolerante, então os dois têm de produzir o mesmo tipo. O
`decodeText`, o reconhecimento de XHTML pelos bytes e o OEB 1 não usam XML. No
worker, o parser do `xml` continua sendo montado no primeiro capítulo, até a
parte B.

## Fora do escopo

- O `EventAdapter`, a recuperação tolerante e o modo estrito **dos capítulos**
  e o docdiff. Ficam na parte B. Os dois preparos tolerantes não são unificados
  aqui.
- Mudar o modo tolerante do container: mesmos reparos, sem diagnóstico por
  reparo, e `encryption.xml` malformado continua ignorado.
- Limites novos de tamanho ou de nós nos arquivos do pacote. Hoje só valem os
  do `ZipLimits` por entrada; os do PR #106 são dos capítulos.
- Tirar o `package:xml` do `pubspec`: os capítulos continuam usando.
- Um pacote separado no pub.dev. É opção futura, depois da 1.0, se houver
  demanda; o módulo nasce isolado para permitir a extração.
- O CRC-32 do zip, que é outra decisão.

## Anti-objetivos

O trabalho fracassa, mesmo que "funcione", se acontecer qualquer um destes:

- Um EPUB que abre hoje deixa de abrir, ou abre com metadados, sumário ou capa
  diferentes.
- Um XML que hoje é rejeitado (e vira diagnóstico ou exceção) passa a ser
  aceito em silêncio. O caso inverso também conta.
- A abertura fica mais rápida só no benchmark e não a frio no app, ou seja,
  com um atalho específico para o benchmark. A prova é o benchmark AOT do
  objetivo 2; medir no app ou em aparelho não é exigido. *(Chamada do autor do
  spec.)*

## Restrições

- Arquitetura do projeto: feature-first + core.
- O módulo fica em `lib/src/core/xml/`, ao lado de `xml_grammar.dart` (nomes e
  espaços do `package:xml`, conferidos contra ele por teste), que ele
  reaproveita, e não importa nada de `features/`. Um teste novo em
  `test/architecture/` garante isso; hoje nenhum impõe a fronteira
  core × features.
- Sem API pública nova: tudo fica em `lib/src`.
- A tabela de entidades HTML5 continua sendo a do `package:xml`. O
  `linearHtml5Entities` existente já delega `decodeEntity`, e importar a
  tabela ou chamar `decode` não monta o parser.
- Os parsers rodam no isolate raiz e também no worker, que reabre o livro.
  Nenhum estado global mutável.
- Toda mudança precisa de teste que falha antes, mais testes de regressão nos
  vizinhos (regra do projeto). O CHANGELOG fica em inglês e os comentários na
  língua do arquivo.

## Abordagens consideradas

1. **Tokenizador sobre a string, com mini-DOM** (escolhida pelo mantenedor).
   Os bytes continuam decodificados pelo `decodeText` (UTF-8, UTF-16 e
   windows-1252). Um leitor linear percorre os code units, sem petitparser; por
   cima, uma árvore mínima. Os parsers mudam pouco, os testes atuais servem de
   rede e a parte B reaproveita o tokenizador.
2. **Tokenizador sobre os bytes.** Precisaria de um segundo caminho para
   UTF-16, com ganho pequeno em arquivos de poucos KB. Descartado.
3. **Só eventos, sem árvore.** Reescreveria os parsers como máquinas de estado,
   com `innerXml` trabalhoso. Descartado.

## Desenho

### Tokenizador (`core/xml`)

- **Entrada:** a `String` do documento e um offset inicial. **Saída:** um fluxo
  de tokens: início de elemento (nome qualificado, atributos com valor
  decodificado e tipo de aspas, auto-fechamento), fim de elemento, texto,
  CDATA, comentário, PI, doctype e declaração. Cada token carrega os offsets de
  início e de fim.
- **Só lê a gramática**, que é uma só. Quem valida (estrito) ou repara
  (tolerante) é o montador da árvore. Não há modos no tokenizador.
- **Entidades:** sempre via `linearHtml5Entities` (desde o PR #70, todos os
  parsers da abertura o usam). Entidade desconhecida ou referência numérica
  inválida fica literal.
- **Erro:** exceção própria com mensagem e offset **opcional**. Linha e coluna
  saem do offset só quando pedidas; `\r` sozinho, `\n` e `\r\n` contam como
  quebra. O offset é o do `package:xml` (o ponto mais distante que a leitura
  alcançou): numa tag que não fecha, onde o `>` era esperado; em comentário
  ou CDATA sem fim, logo depois da abertura (em PI, depois do alvo); em
  aninhamento, o início do fechamento; em elemento sem fechamento, o fim do
  texto.

### Montador estrito

Reproduz o `XmlDocument.parse` 6.6.1. Vale o primeiro erro na ordem do
documento. A lista de 2026-12-15 foi conferida com uma sonda e corrigida:

- **Rejeita:** aninhamento errado; zero ou mais de uma raiz; nome inválido;
  `<` solto no texto; fim inesperado; atributos sem espaço entre eles; valor
  sem aspas que não seja um nome; declaração repetida ou depois da raiz ou do
  doctype; doctype repetido, depois da raiz, em minúsculas ou com `PUBLIC` sem
  o identificador de sistema; declaração ou doctype dentro de elemento (este
  erro **não tem posição**, e o diagnóstico sai sem linha).
- **Aceita, e tem de continuar aceitando:** atributo duplicado (a leitura pega
  o primeiro); `<` em valor entre aspas; atributo sem valor; valor sem aspas
  que seja um nome; texto e CDATA fora da raiz; espaço, comentário ou U+FEFF
  antes da declaração; caracteres de controle, NUL e substitutos soltos; `&`
  solto; prefixo não declarado; espaço Unicode dentro da tag.

### Montador tolerante

O `parseTolerantXml` de hoje, com a mesma lógica, inclusive o preparo linear;
muda só a fonte de eventos (o tokenizador) e o tipo dos nós (os do mini-DOM).
Continua rodando só depois da falha do estrito.

### Mini-DOM (`core/xml`)

Só o que os parsers usam hoje, com os nomes do `package:xml` onde isso não
custa nada:

- documento: `rootElement`, `descendantElements` e `findAllElements(nome)`, que
  compara o nome **qualificado** (`<c:rootfile>` não casa hoje);
- elemento: `name`, `attributes` (nome e valor), `getAttribute(nome
  qualificado)`, `children`, `childElements`, `descendantElements`, `innerText`
  (texto e CDATA), `innerXml`, raiz do documento (alvos de `refines`) e criação
  de elemento vazio (OPF sem `<metadata>`);
- nome: `local`, `prefix`, `qualified`, `namespaceUri`;
- nós de texto, CDATA, comentário e PI (os dois últimos só para o `innerXml`).

Detalhes que mudam resultado se forem "corrigidos":

- `namespaceUri` sobe pelos ancestrais. Atributo **sem prefixo herda o
  namespace padrão** (o contrário da norma), e `xml:` sem declaração dá `null`.
- `innerXml` mantém as aspas de cada atributo, `<i></i>` × `<br/>`, comentários
  e PI, e escapa como o `XmlWriter` (`]]>`, controles, `\r\n\t` em atributo).
- Nada no módulo é recursivo (ver "Decisões fechadas", 3).

### Segurança

O que vale hoje e continua: o doctype é lido e descartado, sem buscar DTD
externa; entidade declarada no subconjunto interno **não é expandida** (`&x;`
fica literal), então não há expansão exponencial. O tempo é linear no tamanho,
inclusive em entrada forjada. O teto de aninhamento do sumário (64) continua
nos parsers de nav e NCX.

### Migração dos parsers

- Um parser por commit. `container_xml_parser`, `opf_*`, `ncx_parser` e
  `nav_parser` dividem o tipo da árvore com o `tolerant_xml`: o tolerante
  antigo fica num arquivo temporário até o último deles (o OPF) migrar.
- As regras de aceite do recuperado, a queda do nav para o NCX e os fallbacks
  por regex de `cover_page_scanner` e `description_text` ficam como estão.

### Regex do primeiro uso

Levantados em 2026-12-21, abrindo os livros com o `RegExp` instrumentado: 7 no
`epub2-ncx` e 8 no `typography`, ~0,15 M de instruções cada (isolado; a soma é
teto). São `\s+` (`opf_xml`, `opf_metadata_parser`), os quatro de
`language_tag` (primário, extlang, script, região), `_scheme` (`epub_path`),
`_blank` (`nav_parser`) e, com data, `_w3cdtf` (0,34 M). Viram leitura à mão,
com teste de equivalência contra o regex.

Página de capa com imagem compila mais três (`_coverName`, `_coverWord` e o
`_blank` do scanner); identificador, série e `%` no href têm os seus. Só entram
se a medição mostrar que valem.

## Testes

O que já fixa o comportamento e o que falta:

| comportamento | teste existente | falta |
|---|---|---|
| reparos, `leaves`/`siblings`, produto cruzado e tempo linear do tolerante | `tolerant_xml_test`; grupos "modo tolerante" de OPF, NCX, nav e container | — |
| linha do `document.recovered` | os mesmos (um erro por parser) | cada tipo de erro, `\r` sozinho, erro sem posição |
| codificações e BOM | `decode_text_test`; grupo windows-1252 de `epub_book_test` | — |
| entidades HTML5 e desconhecidas | testes de OPF, NCX, nav e encryption | referência numérica inválida |
| nav vazio → NCX; `hidden` | `epub_book_test`; `nav_parser_test` | — |
| teto de 64 níveis | `nav_parser_test` | NCX |
| aceitos fora da norma (atributo duplicado etc.) | nenhum no estrito | todos |
| DTD: sem busca externa, sem expansão | só no tolerante (descarte) | estrito |
| namespace herdado por atributo; `innerXml` exato | parcial (`contains('<p>')`) | sim |
| profundidade no OPF | nenhum | sim |

1. **Diferencial contra o `package:xml`.** Para cada entrada, o mini-DOM e o
   DOM do `xml` produzem a mesma árvore (nomes, namespaces, atributos, texto e
   `innerXml`), ou os dois rejeitam na mesma linha e coluna (ou ambos sem
   posição). O texto da mensagem não é comparado. O corpus inclui:
   - os container.xml, OPF, NCX, nav e encryption de todos os EPUBs de teste e
     do corpus do benchmark;
   - casos sintéticos de cada regra das duas listas do estrito;
   - fuzz por mutação (inserir, apagar e trocar caracteres de marcação) sobre
     os arquivos reais.
2. **Tolerante:** o mesmo diferencial contra uma cópia congelada do
   `tolerant_xml.dart` atual em `test/` (como o `description_text_legacy`).
3. **Ponta a ponta:** abrir todos os EPUBs disponíveis com a `main` e com a
   branch dá `EpubBook` igual (metadados, spine, sumário, capa e
   diagnósticos).
4. **Testes atuais** de cada parser passam sem mudar as expectativas; em
   `tolerant_xml_test`, `container_xml_parser_test` e
   `opf_metadata_parser_test` muda só o tipo de nó. Se uma expectativa precisar
   mudar, isso é uma divergência a explicar no PR.
5. **Arquitetura:** `core/xml` não importa `features/`; `package:xml` só entra
   nele pela tabela de entidades e não entra em `features/container`. Isso
   prova também que a abertura não monta o parser do `xml`.
6. **Desempenho:** instruções (`--counter perf`) de `open-*`, `read-info-*` e
   `shelf-300`, antes e depois, com checksums iguais; abertura a frio contra o
   `epub_plus`, com o método do objetivo 2.

## Entrega

- Vai para a **0.3.0**. O merge na `main` vem depois da 0.2.5; o
  desenvolvimento pode começar antes, em branch.
- PRs pequenos, em ordem, cada um deixando a `main` verde: testes que fixam o
  comportamento atual e ferramentas de medição; tokenizador, mini-DOM e
  montador estrito, com o diferencial; capa e descrição; tolerante, container,
  encryption, NCX e nav; OPF e a primeira medição; regex e o aceite.
- A medição contra o `epub_plus` é tempo de parede e exige **máquina quieta**.
  As instruções podem ser contadas a qualquer momento.
- Conflitos: os PRs #106 e #107 não tocam os parsers; encostam em
  `epub_book.dart`, no `layering_test` e em `docs/PENDENCIAS.md`. O item da
  0.2.5 que passa as mensagens para inglês mexe nos textos do `opf_parser` e
  dos vizinhos: a migração parte do código já com ele, e as mensagens do módulo
  novo nascem em inglês.
- Em `docs/PENDENCIAS.md`, a pendência "Velocidade do `package:xml`" passa a
  ter a parte A feita e a parte B pendente.

## Decisões fechadas

Aprovadas pelo mantenedor em 2026-12-21.

1. **O modo tolerante do container entra na parte A.** O escopo de 2026-12-15
   deixava a recuperação de fora, antes de ela existir na abertura. Descartado:
   converter a árvore do `package:xml` para o mini-DOM só no livro malformado,
   que continuaria a montar o parser.
2. **O modo estrito segue o comportamento real do `package:xml` 6.6.1.** A
   lista de 2026-12-15 dizia que atributo duplicado, `<` em valor e caractere
   proibido eram rejeitados; o 6.6.1 os aceita, e aqui também são aceitos.
   Rejeitá-los mandaria ao tolerante, com aviso, livros que hoje abrem limpos.
3. **`innerXml` iterativo.** Hoje o `innerXml` recursivo estoura a pilha numa
   descrição do OPF com aninhamento patológico (20.000 níveis; o limite exato
   depende da pilha) e o livro não abre (`CorruptArchiveException`). Com o
   iterativo, o livro passa a abrir: é a única mudança de resultado, com teste
   e nota no CHANGELOG.

## A critério do construtor

- Nomes de classes e arquivos dentro de `core/xml`.
- Estrutura interna do tokenizador: laço sobre `codeUnitAt`, tabelas de
  classe de caractere etc.
- Se o tokenizador expõe iterador ou callback.
- Se os regex fora da lista entram, conforme a medição.
- Corpus e sementes do fuzz.
