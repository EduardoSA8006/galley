# Tokenizador XML próprio, parte A: abertura do livro

Data: 2026-12-15. Estado: aprovado pelo mantenedor nas decisões; texto final em revisão.

## Intenção

Abrir um livro pequeno no Galley mais rápido que os concorrentes. Hoje, a
frio, medido na mesma máquina e na mesma rodada, o Galley leva ~1,95 ms
(depois do PR #70) e o `epub_plus` leva ~1,21 ms. Em instruções acima do
processo vazio, são 5,4–5,8 M contra 3,7 M. O que sobra é, sobretudo,
**montar o parser do `package:xml`** no primeiro uso (~2 M de instruções; ele
é construído com petitparser e guardado por mapeamento de entidades) e
**compilar regex** no primeiro uso.

O mantenedor quer resolver isso ainda nesta semana, para que "fast" no pub.dev
tenha número por trás. A parte B (capítulos, `EventAdapter`, onde o XML é ~43%
do parse) vem depois do lançamento da 0.2.3, com spec próprio.

## Objetivos

1. Nenhum parser da abertura monta o parser do `package:xml`. São eles:
   - `container_xml_parser`
   - `opf_parser`, `opf_xml`, `opf_metadata_parser`
   - `ncx_parser`
   - `encryption_parser`
   - `nav_parser`
   - `cover_page_scanner`
   - `description_text`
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
   é rejeitado como XML malformado.
   - "Mesmos diagnósticos" quer dizer o mesmo código, a mesma severidade e a
     mesma linha e coluna. O **texto** da mensagem de erro de XML pode mudar,
     porque reproduzir as mensagens do petitparser não compensa. Isso fica
     registrado no CHANGELOG, inclusive para o texto da
     `MissingPackageDocumentException`, que é pública. *(Chamada do autor do
     spec.)*
   - A referência de comportamento é o `package:xml` 6.6.1 usado hoje,
     peculiaridades incluídas: CRLF e espaço em atributo não normalizados
     (dart-xml#220 e #225). As diferenças da 7.x entram na pendência da
     migração. *(Chamada do autor do spec.)*

## Fora do escopo

- O `EventAdapter`, a recuperação tolerante, o modo estrito dos capítulos e o
  docdiff. Ficam na parte B.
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
- O módulo fica em `lib/src/core/xml/` e não importa nada de `features/`. Um
  teste novo em `test/architecture/` garante isso; hoje nenhum teste impõe a
  fronteira core × features.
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
   Os bytes continuam decodificados como hoje (UTF-8, UTF-16 e latin1, pelo
   caminho atual do container). Um leitor linear percorre os code units atrás
   de `<`, `>`, `&` e aspas, sem petitparser e sem criar uma string por evento
   desnecessário. Por cima, uma árvore mínima com só o que os parsers usam.
   - Os parsers mudam pouco, e os testes atuais servem de rede.
   - A parte B reaproveita o mesmo tokenizador, porque o `EventAdapter`
     trabalha sobre string.
2. **Tokenizador sobre os bytes.** Pula a decodificação, mas precisaria de um
   segundo caminho para UTF-16, e o ganho é pequeno em arquivos de poucos KB.
   Descartado.
3. **Só eventos, sem árvore.** Reescreveria os parsers como máquinas de
   estado, e o `innerXml` da descrição ficaria trabalhoso. Maior risco pelo
   menor ganho extra. Descartado.

## Desenho

### Tokenizador (`core/xml`)

- **Entrada:** a `String` do documento. **Saída:** um fluxo de tokens.
  - Tipos de token: início de elemento (nome qualificado e atributos com
    valores já decodificados), fim de elemento, auto-fechamento, texto,
    CDATA, comentário, PI, doctype e declaração.
  - Cada token carrega o offset de início e de fim, para o uso futuro da
    parte B. A parte A não depende disso.
- **Entidades:** as predefinidas do XML, as referências numéricas (decimal e
  hexa, inclusive astrais) e, quando o chamador pede, as HTML5 via
  `linearHtml5Entities.decodeEntity`.
  - Entidade desconhecida fica literal, como hoje.
  - Referência numérica inválida tem o mesmo tratamento do `package:xml`.
- **Modo estrito**, o único da parte A. Reproduz o que o `package:xml` rejeita
  no DOM:
  - aninhamento errado;
  - mais de uma raiz;
  - atributo duplicado;
  - `<` em valor de atributo;
  - nome inválido;
  - fim inesperado;
  - declaração fora do lugar;
  - caractere proibido onde o `xml` rejeita.

  A paridade de aceitar e rejeitar é provada por teste diferencial (ver
  Testes).
- **Namespaces:** resolvidos pelo mini-DOM a partir de `xmlns` e
  `xmlns:prefixo`, com o mesmo resultado de `name.namespaceUri` do
  `package:xml` nos casos que os parsers usam (dc:, OPF, OPS/epub:, sem
  namespace).

### Mini-DOM (`core/xml`)

Só o que os parsers usam hoje:

- `rootElement`
- `childElements`
- `descendantElements`
- `findAllElements(nome local)`
- `getAttribute(nome, namespace?)`
- `name.local`, `name.prefix`, `name.qualified`, `name.namespaceUri`
- `innerText`, com a mesma semântica do `package:xml` para texto e CDATA
- `innerXml`, uma reserialização do interior equivalente à do `package:xml`
  para a descrição do OPF
- os nós de texto e de CDATA que o `cover_page_scanner` e o
  `description_text` percorrem

A API segue os nomes do `package:xml` onde isso não custa nada, para que a
troca nos parsers seja quase mecânica.

### Migração dos parsers

- Cada parser troca o `XmlDocument.parse` pelo parse do mini-DOM.
- Os mesmos `catch` passam a pegar a exceção do módulo novo, que precisa
  carregar a mesma informação que os diagnósticos usam hoje (mensagem e
  linha, se algum diagnóstico usa).
- Os fallbacks por regex de `cover_page_scanner` e `description_text`
  continuam iguais.
- O regex compilado no primeiro uso que aparecer no caminho da abertura entra
  no escopo, porque faz parte do critério de aceite do objetivo 2. O desenho
  fica a critério do construtor (ver abaixo).

## Testes

1. **Diferencial contra o `package:xml`.** Compara a árvore e o
   aceitar/rejeitar, não o texto da mensagem de erro.
   - Para cada entrada de um corpus, o mini-DOM e o DOM do `xml` produzem a
     mesma árvore (nomes, namespaces, atributos, texto e `innerXml`), ou os
     dois rejeitam.
   - O corpus inclui:
     - os container.xml, OPF, NCX, nav e encryption de todos os EPUBs de teste
       e do corpus do benchmark;
     - casos sintéticos de cada regra estrita;
     - fuzz por mutação (inserir, apagar e trocar caracteres de marcação)
       sobre os arquivos reais.
2. **Ponta a ponta:** abrir todos os EPUBs disponíveis com a `main` e com a
   branch dá `EpubBook` igual (metadados, spine, sumário, capa e
   diagnósticos).
3. **Testes atuais** de cada parser passam sem mudar as expectativas. Se uma
   expectativa precisar mudar, isso é uma divergência a explicar no PR.
4. **Arquitetura:** um teste garante que `core/xml` não importa `features/`.
5. **Desempenho:**
   - instruções (`--counter perf`) de `open-*`, `read-info-*` e `shelf-300`,
     antes e depois, com checksums iguais;
   - abertura a frio contra o `epub_plus`, com o método do objetivo 2;
   - um teste ou contador que prove que o caminho da abertura não monta o
     parser do `xml`. Exemplos: o cache de parser do `xml` continua vazio
     depois de abrir um livro, ou uma sonda de instruções.

## Entrega

- Um PR, com commits por etapa:
  1. tokenizador com os testes dele;
  2. mini-DOM;
  3. migração de cada parser;
  4. medição.
- Sai na 0.2.3 se ficar pronto junto com as outras otimizações; senão, vai num
  lançamento logo depois. A decisão é do mantenedor na hora do lançamento.
- A pendência "Velocidade do `package:xml`", em `docs/PENDENCIAS.md`, é
  atualizada: a parte A fica feita e a parte B fica pendente.

## A critério do construtor

- Nomes de classes e arquivos dentro de `core/xml`.
- Estrutura interna do tokenizador: laço sobre `codeUnitAt`, tabelas de
  classe de caractere etc.
- Se o tokenizador expõe iterador ou callback.
- Como resolver o regex do primeiro uso, se ele aparecer como relevante na
  medição.
- Corpus e sementes do fuzz.
