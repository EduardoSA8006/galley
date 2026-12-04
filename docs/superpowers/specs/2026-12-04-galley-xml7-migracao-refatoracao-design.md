# Galley — Migração para o `xml` 7.2.0 e refatoração de `document/data` e `container/`

- **Data:** 2026-12-04
- **Status:** **aprovado pelo usuário em 2026-12-04**; **execução adiada até o gatilho da §6** (o PR0 pode sair antes).
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md` (§7, utilidades em `core/`); SP1 (`2026-11-24-galley-sp1-fundacao-container-design.md`) e SP3 (`2026-11-25-galley-sp3-documento-design.md`), donos dos dois módulos.
- **Depende de:** SP1 a SP7 mergeados (SP7b: PR #11, `7c17710`; `main` em `df29fee`). Externo: um Flutter estável com Dart ≥ 3.14.1 (§6).
- **Entregas:** PR0 (caracterização, já), PR1 (só a migração) e PR2 (refatoração que preserva o comportamento), em sequência, cada um com plano próprio (§8 a §10).
- **Fontes:** levantamento da migração e levantamento da refatoração (2026-12-04, só leitura, sobre `df29fee`); `docs/PENDENCIAS.md` ("Migrar `xml` 6.6.1 → 7.x", "Velocidade do `package:xml`", "Contorno do crash do compilador AOT"); `flutter-contrib/DART-aot-linearscan-crash.md`. As linhas citadas abaixo são de `df29fee` e precisam ser conferidas de novo no gatilho.

Legenda das decisões: **[U]** decisão do usuário (2026-12-04); **[A]** chamada do autor deste spec, com o motivo, para revisão (lista na §15).

## 1. Intenção e porquê

O Galley lê XHTML com o `package:xml` em modo de eventos (`document/data`) e lê OPF, NCX, nav, `container.xml` e `encryption.xml` com o DOM do mesmo pacote (`container/data/parsers`). Para contornar limitações do `xml` 6.6.1, o `event_adapter.dart` carrega três remendos: um mapeamento de entidades HTML5 de tempo linear (`LinearHtml5EntityMapping`), a normalização de fins de linha (`normalizeLineEnds`) e a troca de TAB/LF/CR por espaço em valores de atributo (ramo `attribute` de `_sanitize`). Os quatro PRs que abrimos no dart-xml para resolver isso na origem (#222 entidades lineares, #224 parser de nomes, #225 §3.3.3 em atributos, e a issue #220 de CRLF) saíram juntos no **`xml` 7.2.0** (2026-12-04). Migrar apaga os remendos, ganha o parser de nomes (+10–30 % nos eventos, segundo o changelog) e desbloqueia a publicação no pub.dev sem dependência por git.

O `xml` 7.2.0 exige Dart ^3.14.0 e `petitparser` ^7.2.0. O único Flutter estável com Dart 3.14 hoje (3.50.x) traz o Dart 3.14.0, que quebra o compilador AOT (dart-lang/sdk#64917, corrigido no 3.14.1). **[U]** Esperar um Flutter estável com Dart ≥ 3.14.1 e então subir o mínimo do pacote, do `example/`, do `benchmark/` e da CI para ele. Este spec é escrito agora e executado quando esse Flutter sair (§6).

Na mesma passada, aproveitamos que os dois módulos vão ser mexidos para arrumá-los. **[U]** A refatoração cobre **`document/data` e `container/`**: fazer o container agora evita ter de fazê-lo durante o lançamento da 1.0. **[U]** A migração e a refatoração saem em **dois PRs em sequência** (PR1 só a migração, PR2 a refatoração), para que os deltas de benchmark e do `docdiff` possam ser atribuídos à troca de biblioteca ou à reorganização, sem mistura.

## 2. Metas

1. **Migrar para o `xml` 7.2.0** (ou o 7.x mais novo no gatilho, §6) no pacote e no `benchmark/`, com `petitparser` compatível, sem deprecações no `analyze`.
2. **Apagar os contornos** que a 7.2.0 torna inúteis: `LinearHtml5EntityMapping` + `EventAdapter.entities`, `normalizeLineEnds` e o ramo `attribute` de `_sanitize`, e as cópias no `docdiff`.
3. **Adotar o comportamento da spec em atributos** **[U]** (§3.3.3: espaço literal vira espaço; `&#10;`/`&#9;` como referência de caractere ficam LF/TAB) e **medir o impacto no corpus inteiro**, relatado no PR1 (§9.5).
4. **Subir o mínimo** de Dart/Flutter do pacote, `example/`, `benchmark/` (inclusive `benchmark/flutter_layout`), `tool/api_surface` e CI para o Flutter do gatilho **[U]**.
5. **Caracterizar antes de mexer:** snapshot do container e do documento (inclusive o modo tolerante) num corpus, e testes de unidade para as lacunas conhecidas (§7).
6. **Refatorar `document/data` e `container/` sem mudar o comportamento** (§10): dividir arquivos grandes e mistos, tirar duplicação entre os parsers, levar a fachada `EpubBook` para `data/` (fim da única exceção do teste de camadas) e mover `decodeText` e `sha1` para `core/`.
7. Registrar o ganho de desempenho da migração (instruções e `ab`) e atualizar a linha de base (`bench-baseline`).

## 3. Não-metas

- Tokenizador XML próprio (PENDENCIAS "Velocidade do `package:xml`"): só remedir o perfil depois do PR1 e atualizar o número.
- Usar opções novas da 7.2 (`validateAttributes`, `validateNamespace`, `XmlEventDecoder` por stream, `getElementById`...). Ficam disponíveis para depois; o C7 (§10.2) concentra o `XmlDocument.parse` num ponto só justamente para facilitar.
- Unificar o limitador de diagnósticos do `EventAdapter` com o `LimitedDiagnosticSink` (D13) e a pilha paralela da recuperação (D14): mudam o comportamento ou têm risco alto (§11).
- Corrigir os comportamentos estranhos achados no levantamento (falso `nav.tooDeep` do NCX, mensagem do OPF inválido, diagnósticos sem `location`, `href=""` no guide): vão para o PENDENCIAS (§11).
- Remover o contorno do hífen (SP5), mesmo que o Flutter do gatilho seja ≥ 3.51: é mudança de layout com testes próprios, trabalho à parte.
- Mexer na lógica do leitor de zip ou do `decodeText`.

## 4. Anti-metas

- **Qualquer mudança de comportamento entrar no PR2.** O PR2 é medido pelo snapshot: diferença zero. Se aparecer diferença, ela é bug do refator, não "ajuste aproveitado".
- **Misturar no PR1 refatoração** (mover arquivo, renomear, extrair helper) além do mínimo para compilar sem deprecação.
- **Regressão de desempenho no laço quente de eventos** (`_runStrict`, `_runTolerant`, `_sanitizeFrom`) disfarçada de "organização".
- **Juntar os laços estrito e tolerante num só** com ramo por modo: é o laço mais quente da leitura; só a contagem de descartados é extraída (D9).
- Mexer nos laços quentes de `zip_archive.dart` (`_parseEntries`, `_scanName`, `_decodeName`) e no `_decodeUtf16` do `decodeText`: os comentários ali documentam sensibilidade ao layout do código AOT (+8 % a +67 % só por mudar o executável).
- Trocar o comportamento de atributos **sem** medir quantos livros e quais atributos mudam.
- Mudar a API pública (`lib/galley.dart`) em qualquer um dos PRs.

## 5. Restrições

- **Camadas:** `test/architecture/layering_test.dart` verde em todos os commits; o PR2 apaga a exceção `_domainComDataPermitido` (l.43-48) e o `continue` (l.65).
- **API pública inalterada:** a superfície de `package:galley/galley.dart` gerada por `tool/api_surface` (`tool/api_surface/test/public_surface_test.dart`) tem de sair idêntica; mover arquivos só muda o caminho dos `export` em `lib/galley.dart` e `lib/src/engine.dart`.
- **Gates de desempenho** (`benchmark/README.md`): `instructions` reprova regressão > 0,5 % contra a base do PR (base e head no mesmo job e com o mesmo Flutter); `ab` reprova se o IC 95 % da razão das medianas fica inteiro acima de +5 %. O noturno compara com a tag `bench-baseline` a 10 %.
- **Layout AOT:** mover código muda o layout do executável e pode mexer nos números sem mudança de lógica. Por isso, **commits de "mover" separados dos de "mudar"**: um commit de movimento só faz `git mv`, ajusta imports/`export` e nada mais (o `git diff -M` mostra ~100 % de similaridade). Rodar o `ab` em `container/*` e `document/*` depois dos commits de movimento; se reprovar sem mudança de lógica, seguir o procedimento do README (A/A, `bench-ab-layout-check.yml`).
- **Verde em cada commit:** `dart format`, `flutter analyze` (pacote, `example/`, `benchmark/`, `tool/*`), `flutter test` e os testes do `benchmark/`.
- Comentários e mensagens em pt-BR, como no resto do código; nenhuma dependência nova.

## 6. Gatilho

O PR1 e o PR2 só começam quando **existir um Flutter no canal estável cujo Dart seja ≥ 3.14.1** **[U]**.

**Como conferir:**
- `curl -s https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json | jq -r '.releases[] | select(.channel=="stable") | "\(.version) \(.dart_sdk_version)"' | head` e procurar a primeira linha com Dart ≥ 3.14.1; ou `flutter upgrade` no canal estável e `flutter --version`.
- Confirmar que o crash sumiu: rodar o `repro.dart` de `flutter-contrib/DART-aot-linearscan-crash.md` com `dart compile exe` no Dart desse Flutter.

**O que reconferir no gatilho, antes de escrever o plano:**
1. **Versão do `xml`:** pode já ter passado da 7.2.0. Usar a 7.x mais nova compatível com o Dart do gatilho; reler o `CHANGELOG.md` do dart-xml desde a 7.2.0 procurando mudanças em eventos, entidades, atributos, namespaces, mensagens e posições de erro. Conferir de novo que o mínimo de Dart da versão escolhida não passou do Dart do gatilho, e a restrição de `petitparser`.
2. **Comportamento de atributo:** reconferir que a versão escolhida mantém o §3.3.3 como descrito aqui (espaço literal normalizado antes de decodificar; referências preservadas). Se mudou, voltar ao usuário antes do PR1.
3. **Linhas citadas:** o código terá andado desde `df29fee`; refazer a contagem de usos do `xml` (`grep -rn "package:xml" lib test benchmark tool`) e os números de linha deste spec.
4. **PR0 mergeado** e o snapshot de base gerado na `main` com o `xml` 6.6.1 **e o Flutter do gatilho** (§8.5).
5. **Flutter ≥ 3.51?** Se sim, o item "Remover o contorno do hífen (SP5)" do PENDENCIAS fica acionável, mas como trabalho separado (§3).
6. Clientes **[U]** (2026-12-04): o readlivra será refeito e a versão de Flutter dele não importa; apps clientes não bloqueiam nem atrasam a subida do mínimo. Não há checagem a fazer.

## 7. Abordagens consideradas

**Quantos PRs.** (a) Um PR com migração e refatoração: menos rodadas de revisão, mas os deltas de instruções e do snapshot ficam impossíveis de atribuir, e a mudança deliberada de atributos se confunde com bugs do refator. (b) **Dois PRs em sequência** **[U]**: PR1 muda a biblioteca e só o código que ela torna inútil; PR2 reorganiza com diferença zero no snapshot. Escolhida a (b).

**Atributos (`&#10;`/`&#9;`).** (a) Manter o ramo `attribute` do `_sanitize` para continuar trocando as referências decodificadas por espaço: zero mudança, mas mantém um contorno no laço quente e diverge da spec e do próprio DOM do `xml`. (b) **Adotar o §3.3.3** **[U]** e apagar o ramo, medindo o impacto no corpus (§8.5). Escolhida a (b).

**Escopo da refatoração.** (a) Só `document/data`, como dizia o PENDENCIAS. (b) **`document/data` e `container/`** **[U]**, com as refatorações que fazem sentido em cada um (§10). Escolhida a (b); o custo extra é mecânico (imports) e o snapshot do container (§8.1) cobre o risco.

**Onde fica a caracterização.** (a) Primeiros commits do PR1. (b) **PR0 pequeno, antes e independente do gatilho** **[A]**: a linha de base precisa ser gerada com o `xml` 6.6.1, os testes de lacuna valem por si e podem ir para a `main` já, e o PR1 fica só com a troca. Também pega regressões de qualquer outro trabalho até o gatilho. Escolhida a (b).

## 8. PR0 — caracterização (pode sair já)

### 8.1 Snapshot do container

Um modo novo no `benchmark/` (nome do builder; sugestão `snapshot --target container`) que abre cada livro de um corpus e serializa em JSON estável, um livro por linha:
- versão, metadados (títulos, autores, identificadores, idioma, datas, `otherMeta`), manifest (id, path, mediaType, properties, fallback), spine (idref, linear, properties, direção), rendition, capa, nav e NCX (árvore com rótulo, href, filhos), page-list/landmarks se lidos, recursos cifrados (path, algoritmo);
- diagnósticos na ordem de emissão (código, gravidade, local, mensagem);
- exceção de abertura (tipo e mensagem), se houver.

Um segundo comando compara dois arquivos e lista as diferenças por livro e por campo. Corpus: `hm/*` (feitos à mão), o amplo do `wide` e o privado. O snapshot dos `hm/*` também vira **teste golden commitado** (`test/` do pacote, para rodar na CI); o do amplo e o do privado ficam como arquivo local/artefato, e do privado só saem agregados **[A]** (o corpus privado não pode ser commitado).

### 8.2 Snapshot do documento, com o modo tolerante

O `docdiff` compara o Galley com o DOM do `xml` e por isso só cobre documentos estritos (`docdiff.dart:47-58`). O modo tolerante (o mais mexido no PR1 e no PR2) não tem rede. Acrescentar ao mesmo modo `snapshot --target document`: para **todo** documento do spine de cada livro (estrito e tolerante), um **hash por nó, indexado pelo caminho do nó** (e um **hash por atributo, indexado pelo caminho do nó + nome do atributo**), calculados a partir do `dumpTree` (`test/support/document_dump.dart` ou um equivalente no `benchmark/`), + o modo usado + os diagnósticos. **[A]** Não um hash único por documento: assim o comparador aponta o **primeiro nó divergente** pelo caminho (diagnóstico barato) e o relatório do §9.5 conta os atributos alterados **por nome** (`alt`, `title`, `style`...), o que um hash só do documento não permite. A linha de base tem de ser gerada com o `xml` 6.6.1 (PR0, §8.5). Se o `dumpTree` precisar sair de `test/support` para ser usado pelo `benchmark/`, mover para um lugar comum é parte do PR0.

### 8.3 Testes de unidade das lacunas

Escritos para **fixar o comportamento atual**, inclusive os estranhos (C21, C25, C26 continuam como estão; o teste documenta). Os marcados (PR1) mudam de propósito no PR1.
- **Namespaces (risco da 7.x):** atributo sem prefixo em elemento com `xmlns` padrão (`opfAttribute`, `_typeTokens` do nav); prefixo sem declaração (`dc:title` sem `xmlns:dc`, `epub:type` sem `xmlns:epub`); `type` sem prefixo no nav.
- **Atributos do OPF com espaço literal** (PR1): `<meta name content>` com LF/TAB literal, `properties` com LF, `href`/`full-path` com quebra literal. Hoje o DOM do 6.6.1 não normaliza; a 7.2 normaliza.
- **Documento, atributos** (PR1): `&#10;`, `&#9;`, `&#13;` e `&#xA;` em `alt`, `title` e `style`; hoje viram espaço.
- **Modo tolerante:** recomeço depois de erro (o `_runTolerant` assume que o `xml` pula um caractere, `event_adapter.dart:272-291`), com erro no meio de texto, de tag e de atributo; CR isolado e CRLF com diagnóstico de linha (`withLocation`); `<![CDATA[` com CR.
- **Nomes:** casos de fronteira de `_isNameStart`/`_isNameChar` (`recovery.dart:713-727`): não-ASCII, dígito inicial, `:` e `.` no meio, para comparar com o parser de nomes novo.
- **NCX/nav:** `nav.tooDeep` do NCX (hoje nenhum teste) e a fronteira de exatamente 64 e 65 níveis no nav e no NCX; `playOrder` empatado e parcial; rótulo NCX ausente; `role="doc-toc"` e page-list; `&eacute;` no nav.
- **OPF:** `rendition:spread=portrait` → `both`; refinamento `identifier-type`; `guide` com `href=""`; mensagem do OPF inválido.
- **Encryption:** URI de `CipherReference` que não resolve (`/..`); `EncryptionMethod` aninhado (busca em descendentes).

### 8.4 `const` no mapeamento do nav

`nav_parser.dart:34-37` cria `XmlDefaultEntityMapping.html5()` sem `const`; o `XmlDocument.parse` do 6.6.1 guarda o parser num cache FIFO de 5 posições com o mapeamento como chave, então cada nav monta o parser de novo e ainda desloca outras entradas. Trocar por `const` preserva o comportamento e deve aparecer em `container/nav-parse-large`. **[A]** Entra no PR0, num commit próprio e medido.

### 8.5 Linha de base

Gerar os snapshots (container e documento, os três corpora) na `main` depois do merge do PR0. No gatilho, **gerar de novo com o Flutter novo e o `xml` 6.6.1** (o primeiro commit do PR1, §9.1 passo 1) e conferir diferença zero: isso isola o efeito do SDK antes da troca da biblioteca.

## 9. PR1 — migração

### 9.1 Ordem dos commits

1. **Toolchain** (ainda com `xml` 6.6.1): `pubspec.yaml` (`sdk: ">=<dart do gatilho> <4.0.0"`, `flutter: ">=<versão do gatilho>"`), `example/pubspec.yaml`, `benchmark/pubspec.yaml`, `benchmark/flutter_layout/pubspec.yaml`, `tool/api_surface/pubspec.yaml` (e outros `tool/*/pubspec.yaml` que fixem SDK); `.github/workflows/ci.yml` (matriz: mínima = versão do gatilho no lugar de `3.47.5`, l.~22, + `stable`; e a l.~142); `FLUTTER_VERSION` em `bench-pr.yml`, `bench-nightly.yml`, `bench-ab-layout-check.yml` e `bench-flutter-layout.yml`; lockfiles. Rodar a suíte e conferir o snapshot igual ao da base.
2. **Contorno do crash AOT** (`benchmark/bin/bench_runner.dart`, laço `for` no lugar de `where(...).length`): **[A]** reverter aqui e apagar o item do PENDENCIAS, porque o mínimo novo já tem o 3.14.1; é trivial e preserva o comportamento.
3. **Troca da biblioteca:** `xml: ^7.2.0` (ou a 7.x do gatilho) em `pubspec.yaml` e `benchmark/pubspec.yaml`; `petitparser` vem transitiva (não fixar). Ajustes de API do §9.2 até o `analyze` limpo. A suíte deve passar sem mudar teste, salvo os marcados (PR1) no §8.3.
4. **Remoção dos contornos** (§9.3), um commit por contorno, cada um com seus testes.
5. **Docs:** PENDENCIAS, `benchmark/README.md`, baseline (§9.6).

### 9.2 Ajustes de API

- **Namespaces resolvidos no parse (7.0.1):** `name.namespaceUri` continua existindo, mas agora é resolvido no parse. Usado em `opf_xml.dart:12,18,24` e `nav_parser.dart:152`. Os testes do §8.3 dizem se algo mudou (atributo sem prefixo; prefixo sem declaração). **Regra:** o resultado observável fica igual; se a 7.x resolver diferente, ajustar o predicado (`isDcElement`, `opfAttribute`, `_typeTokens`) para manter o resultado, sem ligar `validateNamespace`.
- **`namespace:` deprecado:** `findElements('metadata', namespace: '*')` em `opf_metadata_parser_test.dart:10,180` → API nova (`namespaceUri:`/sem filtro, conforme o changelog).
- **`XmlElement(XmlName('metadata'))`** (`opf_parser.dart:42`): o construtor `XmlName(qualified, {namespaceUri})` continua válido na 7.2. Se o `analyze` não reclamar, fica para o C18 do PR2; se reclamar, ajuste mínimo aqui.
- **Eventos:** `parseEvents` mantém as opções que usamos (`entityMapping`, `validateNesting`, `validateDocument`, `withLocation`); `XmlParserException(message, {buffer, position})` igual ao uso em `event_adapter.dart:73` e `recovery.dart:277` (agora `final class`: só construímos, não estendemos). `XmlEventIterable` passou a delegar ao `petitparser/stream.dart`: o teste de recomeço do modo tolerante (§8.3) decide se o `cursor++` do `_runTolerant` continua certo; se não, ajustar para manter o resultado.
- **Mensagens e posições de erro** do `xml`: comparar com os testes de diagnóstico e o `_lineOf` de `parse_document.dart:156`. **[A]** Diferença só no **texto** vindo da biblioteca é aceitável se código, gravidade e local ficarem iguais; registrar no PR.
- **Parser de nomes novo (#224):** conferir `_isNameStart`/`_isNameChar` (`recovery.dart:713-727`) e os comentários sobre a gramática (`recovery.dart:456-470, 620-623`) contra `lib/src/xml/utils/name*.dart` da versão nova. Se a gramática aceitar nomes diferentes, o `_Preparer` precisa escapar o que a lib agora recusa (ou deixar de escapar o que ela aceita), mantendo a árvore igual no snapshot.
- BOM: a 7.2 tira o BOM no `XmlDocument.parse`; o `decodeText` já tira antes, sem efeito.

### 9.3 Remoções

- **`LinearHtml5EntityMapping`** (`event_adapter.dart:767-820`) e **`EventAdapter.entities`** (l.157-159) → `const XmlDefaultEntityMapping.html5()` nas duas chamadas de `parseEvents` (l.246, l.281). O `nav_parser` passa a usar o mesmo `const` (mesma entrada do cache). Testes em `recovery_test.dart:545-607`: **manter os de tempo** (100 KB de `&` < 1 s, inclusive com `<![CDATA[` em comentário) e os de **valores esperados fixos**; a comparação "linear × original" deixa de existir e vira comparação com valores fixos. O teste de `&` em atributo (l.587-595) fica.
- **`normalizeLineEnds`** (`event_adapter.dart:750-766`), a chamada em `run` (l.232) e a doc (l.122); a doc de `RepairPolicy.prepare` (l.56-57, "já com fins de linha normalizados") é corrigida. Consequência: `_source` passa a ser o texto original e `_lineAt` (l.493-500) conta só `\n`, então um CR isolado deixaria de contar linha. **[A]** Contar `\r` não seguido de `\n` como quebra em `_lineAt`, para o número de linha dos diagnósticos tolerantes ficar igual (custo: só no caminho de diagnóstico). O `_Preparer` já trata 0x0D como espaço (`recovery.dart:449, 711, 747`); os testes do §8.3 com CR conferem. Os testes de `parse_strict_test.dart:367-382` (CRLF, CR isolado, mistura, `&#13;`) **ficam sem mudança**: agora quem normaliza é a lib.
- **Ramo `attribute` de `_sanitize`/`_sanitizeFrom`** (`event_adapter.dart:686-749`) e a doc (l.126-130) **[U]**: o laço rápido perde o `if (attribute || ...)`. A troca de caracteres proibidos por U+FFFD **fica** (não é papel da lib). O teste "valores de atributo: TAB, LF e CR viram espaço" (`parse_strict_test.dart:384-388`, só literais) continua passando; os testes (PR1) do §8.3 com referências passam a esperar LF/TAB.
- **`docdiff`** (`benchmark/lib/src/modes/docdiff.dart`): apagar `_normalizeLineEnds` (l.574, usada l.231), o ramo de atributo do `_sanitize` (l.577-600) e a docstring (l.460-470); `_entities` (l.279) vira o `const` padrão e o comentário "sem a variante linear" sai. Manter U+FFFD. Acrescentar ao `docdiff_test.dart` um caso de `&#10;` em atributo que preserva LF nos dois lados; o caso `crlf` (l.123) fica.
- Comentários que citam o `xml` 6 ou os contornos (`event_adapter.dart:116-135, 158, 272-291`) são reescritos para a gramática nova.

### 9.4 Medição

- **Desempenho:** esperado ganho de instruções em `document/build-*`, `document/parse-spine-hm-*`, `document/query-id-class` e `container/*-parse-*`. Atenção ao `document/build-tolerant` (depende do recomeço após erro) e ao `container/open-*`. Para isolar o efeito da biblioteca: comparar **o commit 1 (toolchain, `xml` 6.6.1)** com o **head do PR1**, os dois no Flutter novo (`instructions` local e `ab`). O gate do PR (base = `main` no Flutter do job) também precisa passar.
- **`compare`:** registrar o par Galley × `xml-dom` (`--doc-adapter`), agora ambos com entidades lineares.
- **`docdiff` completo** nos três corpora: zero divergência e zero erro interno.
- **Perfil:** refazer o perfil do parse (o de 2026-11-25 dava ~25 % em `substring`) e atualizar a entrada "Velocidade do `package:xml`" com o número novo.

### 9.5 Relatório de impacto dos atributos **[U]**

O `docdiff` não mostra a mudança (os dois lados mudam juntos). O relatório vem da **diferença do snapshot** (§8) entre a base (commit 1) e o head do PR1, nos três corpora, e entra na descrição do PR1:
- quantos livros e quantos documentos mudam; quantos atributos, **por nome** (contados pelo hash por atributo do §8.2) (`alt`, `title`, `style`, `aria-label`, `content`, `class`, `href`...);
- no container: quais campos do OPF/nav/NCX mudam pela normalização de espaço literal (ex.: `otherMeta`), e se algum `href`/`full-path`/URI muda a resolução de caminho. **[A] Bloqueia o merge do PR1:** se a normalização do espaço literal mudar a resolução de qualquer `href`/`full-path`/URI de modo que um capítulo, recurso ou link deixe de resolver, isso se corrige antes do merge; não basta uma linha no relatório;
- **efeito visível:** onde um LF/TAB preservado chega ao usuário: rótulos de acessibilidade das imagens (`alt` → nó de semântica do SP6), `title`, texto que a busca e o TTS do SP7 leem de atributos (se algum), estilo inline (o leitor de CSS trata LF como espaço: confirmar sem efeito), tokens de `class` (separados por espaço: sem efeito);
- **classificação obrigatória:** toda diferença do snapshot tem de cair em uma de três causas: (a) referência de caractere em atributo do documento; (b) espaço literal em atributo do container; (c) texto de mensagem vindo da lib (§9.2). Diferença fora disso é bug a corrigir no PR1.

Se o impacto visível for ruim (por exemplo, rótulo de acessibilidade com quebra que o leitor de tela lê mal), voltar ao usuário antes do merge; a decisão de adotar a spec continua de pé, e o tratamento (se houver) fica no consumidor, não no adaptador.

### 9.6 Docs e linha de base

- PENDENCIAS: apagar "Migrar `xml` 6.6.1 → 7.x" e "Contorno do crash do compilador AOT"; atualizar "Velocidade do `package:xml`" com o perfil novo; ajustar a nota de publicação ("basta depender da 7.2.0", §"Antes da primeira publicação no pub.dev") para "feito".
- `benchmark/README.md`: as passagens que citam os contornos e o `xml` 6 (l.~329-340, l.~835 em `df29fee`) e o Flutter da CI.
- Depois do merge: mover a tag `bench-baseline` para o merge do PR1 (o SDK mudou e o ganho é grande), seguindo o procedimento do README (l.~784-803).

## 10. PR2 — refatoração que preserva o comportamento

**Critério único:** snapshot do container e do documento idêntico ao do head do PR1, nos três corpora; nenhum teste existente muda de expectativa (só de import/caminho, ou de assinatura onde a função muda de forma, C18/C19).

### 10.1 Layout alvo

```
lib/src/core/
  text/decode_text.dart              (de container/data/text/)              [C23, D11]
  crypto/sha1.dart                   (de container/data/crypto/)            [C23]
  path/epub_path.dart                (+ resolveOptionalHref)                [C13]
lib/src/features/container/
  domain/models/                     (sem mudança; + zip_limits.dart)       [C24]
  data/
    epub_book.dart                   fachada pública (de domain/)           [C22, C14, C16]
    epub_loader.dart                 mimetype, DRM/encryption, rootfile, nav/NCX, _findEntry [C14]
    epub_constants.dart              caminhos META-INF, tipos de mídia, namespaces OPF/DC/OPS, marcadores DRM [C12]
    epub_origin.dart
    fonts/font_deobfuscator.dart     (+ deobfuscateFont)                    [C15]
    parsers/
      xml_support.dart               parseXmlOrReport, firstChildNamed, firstDescendantNamed [C7, C8]
      opf_xml.dart                   isOpfElement/isDcElement/opfAttribute/splitProperties/firstOpfChild
      opf_parser.dart                parseOpf + _parseManifest/_parseSpine/_findNavItems/_findCover [C17]
      opf_metadata_parser.dart       parseEpubVersion, parseOpfMetadata(XmlElement?) [C17, C18]
      navigation_common.dart         maxNavDepth, collapseNavText, guarda de nav.tooDeep [C4, C9]
      nav_parser.dart, ncx_parser.dart
      container_xml_parser.dart, encryption_parser.dart (EncryptedResource → record) [C1]
    zip/                             (sem mudança de arquivo; só C2/C3)
lib/src/features/document/data/
  parse_document.dart                parseDocumentBytes, guardParse, _assemble, _unparseable (sem parseDocument [D10])
  event_adapter.dart                 EventAdapter
  repair_policy.dart                 RepairPolicy, StrictRepairPolicy, impliedRootNamespace [D5]
  tolerant_repair_policy.dart        TolerantRepairPolicy (substitui recovery.dart) [D6]
  tolerant_preparer.dart             prepareTolerantText, _Preparer, _Finder, auxiliares de nome [D6]
  xml_chars.dart                     sanitizeXmlChars, isXmlSpace, isXmlBlank [D5, D7]
  head_extractor.dart
test/support/parse_document.dart     parseDocument(EpubBook…), só de teste [D10]
```

`document/data` fica plano com prefixo, como `style/data`; `container/data` mantém as subpastas (são subsistemas de verdade). Testes acompanham os arquivos: `test/features/container/domain/epub_book_test.dart` → `test/features/container/data/`; testes de `decode_text`/`sha1` → `test/core/...`. `recovery_test.dart` **não** é dividido neste PR **[A]** (só import; dividir depois, se quiserem).

### 10.2 Refatorações — `container/`

Referências de `df29fee`.
- **C23** `decodeText` e `sha1` para `core/` (usados por `document`, `reader`, `benchmark` e `tool`). Some a dependência `document/data` → `container/data`. Mexe em `benchmark/` e `tool/` (análise própria na CI).
- **C22 + C14** `EpubBook` de `domain/` para `data/` (39 imports, 29 de teste; 2 `export`), e extração do pipeline de abertura (`epub_book.dart:322-505`: `_load`, `_checkMimetype`, `_checkEncryption`, `_locatePackage`, `_loadNavigation`, `_findEntry`) para `data/epub_loader.dart` (`Future<LoadedEpub> loadEpub(ZipArchive, DiagnosticSink)`). **Ordem dos diagnósticos idêntica** (o snapshot confere). Apagar a exceção do teste de camadas e a entrada do PENDENCIAS (l.~475).
- **C12** `data/epub_constants.dart` com `META-INF/container.xml` (`epub_book.dart:30, 423`; `container_xml_parser.dart:24, 41`), `META-INF/encryption.xml`, tipos de mídia, namespaces OPF/DC/OPS, `_mimetype` e `_drmMarkers`. O NS OPS de `document/domain/names.dart:44` fica onde está (outra feature; não criar dependência entre features).
- **C9 + C4** `navigation_common.dart` com `maxNavDepth`, `collapseNavText`, `resolveNavHref` (hoje exportados de `nav_parser.dart:11-23` só para o NCX) e um guarda que avisa `nav.tooDeep` uma vez. **O critério de profundidade de cada parser fica como está** (o NCX avisa em `depth >= 64` mesmo sem filhos; o nav só quando há `ol` no nível 65): o guarda só centraliza o "uma vez" e a mensagem.
- **C7** `parseXmlOrReport(xml, {sink, code, severity, what, location, entityMapping})` com a mensagem `'$what malformado: ${e.message}'`, usado no `container.xml` (error), `encryption.xml`, nav e NCX (warning). O OPF continua lançando `MissingPackageDocumentException` com `$e` (C25 fica fora). Um só ponto de contato com o `XmlDocument.parse`.
- **C8** `firstChildNamed`/`firstDescendantNamed` (só nome local, para NCX e encryption) e `firstOpfChild` (com a regra de namespace do OPF; os 5 `childElements.where(...).firstOrNull` de `opf_parser.dart`). Dois predicados diferentes, de propósito.
- **C10** `DiagnosticSink.warn(code, message, location)` como extension em `core/diagnostics` (ou helper local), no lugar dos `Diagnostic(...)` repetidos.
- **C11** `opf_metadata_parser.dart:29-31` usa `splitProperties(...).contains('nav')`; as `RegExp` montadas a cada chamada (`opf_metadata_parser.dart:9, 30`, `opf_xml.dart:32`, `font_deobfuscator.dart:21, 35, 37`) viram `final` de topo. **Não** juntar `\s+` (OPF) com `[ \t\r\n\f]+` (nav).
- **C13** `resolveOptionalHref` em `core/path/epub_path.dart`, usado no nav, NCX e manifest. **O guide (`opf_parser.dart:169`) continua com a lógica atual** (sem filtrar `href=""`); a diferença vai para o PENDENCIAS.
- **C15** escolha de ids e algoritmo da desofuscação (`epub_book.dart:276-305`) → `deobfuscateFont(...)` em `fonts/font_deobfuscator.dart`; o diagnóstico `font.deobfuscationFailed` fica no livro.
- **C16** `_guarded<T>(what, body)` para o "fechado/erro" repetido em `resource`, `readAllBytes` e `close`, com as mensagens iguais.
- **C17** `parseOpf` (170 linhas) e `parseOpfMetadata` divididos em funções privadas por seção.
- **C18** `parseOpfMetadata(XmlElement?)`: some o `XmlElement(XmlName('metadata'))` inventado; os diagnósticos (`opf.titleMissing`, `opf.uniqueIdentifierMissing`) seguem iguais. Muda o `opf_metadata_parser_test`.
- **C19** assinaturas dos parsers padronizadas com nomeados (`parseContainerXml`/`parseEncryptionXml` passam a `{required DiagnosticSink sink}`; o caminho vira `path:` nos que têm). Só testes e o `benchmark/container_micro.dart` mudam.
- **C1** `EncryptedResource` vira record `({String path, String algorithm})` (ou perde `==`/`hashCode`/`toString`, sem uso).
- **C2** ramo morto em `ZipArchive._storedBytes` (`zip_archive.dart:165-170`; `_checkLimits` já lança antes). Fora dos laços quentes, mas no caminho de leitura: medir `container/open-read-spine-*`.
- **C3** `ZipArchive.limits` privado. **C5** `dcNamespace`/`opfNamespace` privados ou em `epub_constants.dart`.
- **C24** **[A]** `ZipLimits` para `domain/models/zip_limits.dart` (configuração pública, junto dos outros modelos); a superfície pública não muda.
- **C20** **[A]** estilo de import: sem troca em massa (o codebase é misto e o `analysis_options` não exige); só ordenar os imports nos arquivos já tocados.

### 10.3 Refatorações — `document/data`

- **D10** `parseDocument(EpubBook…)` (`parse_document.dart:19-53`), que só os testes usam, para `test/support/`. Some o import de `container/domain/epub_book.dart`.
- **D11** `decodeText` de `core/text` (junto com C23).
- **D5** dividir `event_adapter.dart`: `RepairPolicy` + `impliedRootNamespace` + `StrictRepairPolicy` (l.13-114) → `repair_policy.dart`; `_isBlank`/`_sanitize`/`_sanitizeFrom` (l.674-749) → `xml_chars.dart` como funções de topo testáveis sozinhas (`_isDeclaration` fica no adaptador). Ganham testes de unidade próprios.
- **D6** dividir `recovery.dart`: `TolerantRepairPolicy` (l.1-452) → `tolerant_repair_policy.dart`; `prepareTolerantText`, `_Preparer`, `_Finder` e auxiliares de nome (l.454-753) → `tolerant_preparer.dart`. Não há privados cruzados.
- **D7** um só helper de espaço (`isXmlSpace(int)`/`isXmlBlank(String)` em `xml_chars.dart`) no lugar de `EventAdapter._isBlank`, `TolerantRepairPolicy._isBlank` e `_isSpace`. **Não** incluir `_matchesName` (`recovery.dart:747`, que pega também VT e FF).
- **D8** alias `reportLimit` (`event_adapter.dart:153-155`) → `kDiagnosticReportLimit` direto.
- **D9** extrair só a contagem dos descartados (`XmlCommentEvent`/`XmlProcessingEvent`/`XmlDoctypeEvent`, `_runStrict` l.252-269 e `_runTolerant` l.303-320) para um `_DroppedNodes` (com os contadores l.223-225, `countDoctype` l.405 e `_reportDropped` l.659-672). Os dois laços continuam separados. **[A]** Se o gate de instruções reprovar o D9 e um `@pragma('vm:prefer-inline')` não resolver, o D9 sai do PR (fica no PENDENCIAS): o laço quente vale mais que a duplicação.
- **D12** `head_extractor.dart:11` importa `event_adapter.dart` só para um link de dartdoc: apontar para o arquivo certo ou tirar os colchetes.

### 10.4 `part` × `@internal` na divisão do `event_adapter`

A `RepairPolicy` chama membros privados do adaptador (`adapter._text`, `_start`, `_endTag`, `event_adapter.dart:61-68`). Opções: (a) `repair_policy.dart` como `part of 'event_adapter.dart'`: privados continuam privados, nada muda no código gerado nem na visibilidade; contra: o repo não usa `part` hoje. (b) Tornar os três membros públicos com `@internal`: libraries separadas, mas o `@internal` só avisa fora do pacote, então qualquer arquivo de `lib/src` passa a poder chamá-los. **[A] Recomendo (a)** só para `repair_policy.dart`: a política e o adaptador são uma unidade de desenho (o adaptador chama a política no laço quente e a política chama o adaptador de volta), e o `part` mantém o encapsulamento sem mexer em assinaturas. `xml_chars.dart`, `tolerant_repair_policy.dart` e `tolerant_preparer.dart` são libraries normais (só usam a API pública do adaptador). Se o usuário preferir não ter `part` no repo, usar (b) sem outra mudança.

### 10.5 Ordem dos commits

Cada item abaixo é **um commit de movimento** (só `git mv` + imports/`export`) seguido, se houver, de **commits de mudança**; nunca os dois juntos.
1. Movimentos para `core/`: C23 (+D11), com `benchmark/` e `tool/`.
2. Movimento C22 (`EpubBook` → `data/`), testes junto; exceção do teste de camadas apagada. Depois, C14 (extração do loader) e C16.
3. `document/data`: D10 (movimento), D6 (movimento puro: dividir `recovery.dart`), D5 (movimento puro: `repair_policy.dart` como `part`, `xml_chars.dart`). **Rodar `ab` em `document/*` e `container/*` aqui.**
4. Mudanças em `document/data`: D7, D8, D9, D12.
5. Container: C12/C9/C4 → C7/C8/C10/C11/C13 → C15/C17/C18/C19 → C1/C2/C3/C5 → C24 (movimento).
6. PENDENCIAS (§11) e docs.

Snapshot (container e documento) e suíte em cada passo numerado; `instructions` no head; `ab` depois dos passos 3 e 5.

### 10.6 O que fica intocado

Lógica de `zip_archive.dart` (`_parseEntries`, `_scanName`, `_decodeName`) e de `decode_text._decodeUtf16` (só mudam de caminho no C23, sem tocar no corpo); o critério de profundidade do nav e do NCX; os dois conjuntos de espaço (`\s+` × `[ \t\r\n\f]+`); as mensagens de diagnóstico e de exceção; a pilha paralela da recuperação; o limitador próprio do `EventAdapter`; os modelos públicos do `domain/`.

## 11. Fora do escopo → PENDENCIAS

O PR2 acrescenta ao PENDENCIAS (seção do SP1 ou SP3, conforme o módulo), cada um com "de onde veio" e "quando retomar":
- **C21** o NCX acusa `nav.tooDeep` com exatamente 64 níveis sem truncar nada (`ncx_parser.dart:34`); o nav só com `ol` no nível 65. Corrigir remove um diagnóstico falso.
- **C25** a mensagem do OPF inválido usa `$e` (`opf_parser.dart:29`); os outros parsers usam `e.message`.
- **C26** diagnósticos sem `location` em `opf_metadata_parser.dart:33-41, 129-135, 157-165` e `nav.missing` (`epub_book.dart:497-503`).
- **C13-guide** `href=""` no `guide` resolve para o próprio OPF (`opf_parser.dart:169`); com `resolveOptionalHref` viraria `null`.
- **D13** o limitador de diagnósticos do `EventAdapter` (`report`/`_reportOverflow`, l.470-516) reimplementa o `LimitedDiagnosticSink` com local e gravidade diferentes no resumo.
- **D15** `ListDiagnosticSink` comum para `_ListSink`, `_BookSink`, `_GateSink`, `_ChapterSink`.
- Dividir `recovery_test.dart` como os arquivos de `lib`; estilo de import uniforme no codebase (C20).
- D9, se tiver saído por desempenho (§10.3).

Apagar no PR2: "`container/domain/epub_book.dart` importa `data/`" e, da seção SP3, "Dividir `event_adapter.dart` e `recovery.dart`" e "`_isBlank` duplicado" (a "pilha paralela" continua, como D14). No PR1: os itens da §9.6.

## 12. Verificação e critérios de aceitação

**PR0:**
- Modo de snapshot (container e documento, inclusive tolerante) e comparador no `benchmark/`, com testes; golden dos `hm/*` na CI; testes do §8.3 verdes na `main` atual.
- `const` do nav medido em `container/nav-parse-large`; gates verdes.
- Linha de base dos três corpora gerada e guardada (local/artefato), com a data e o commit.

**PR1:**
- Mínimos de Dart/Flutter subidos em todos os pubspecs e workflows; CI verde na mínima e na `stable`.
- `xml` 7.x no pacote e no `benchmark/`; `analyze` sem deprecações; contornos e cópias do `docdiff` apagados.
- Snapshot do commit 1 (toolchain) igual ao da base; diferenças do head classificadas nas três causas do §9.5, nenhuma sem causa.
- Relatório de impacto dos atributos na descrição do PR (§9.5); nenhum capítulo, recurso ou link deixa de resolver por causa da normalização de espaço literal (bloqueia o merge).
- `docdiff` completo sem divergência nem erro interno; `instructions` e `ab` sem regressão, com o ganho registrado (commit 1 × head); `compare` registrado.
- PENDENCIAS e README atualizados; `bench-baseline` movida após o merge.

**PR2:**
- Snapshot idêntico ao do head do PR1 nos três corpora; nenhum teste mudou de expectativa.
- Teste de camadas sem exceção; superfície pública idêntica (`tool/api_surface`).
- `instructions` (> 0,5 %) e `ab` (≥ 5 %) verdes em `document/*` e `container/*`; regressão vinda só de layout AOT tratada pelo procedimento do README e aceita pelo usuário, nunca ignorada.
- Commits de movimento com ~100 % de similaridade no `git diff -M`; PENDENCIAS atualizado (§11).

## 13. Riscos e mitigações

| Risco | Mitigação |
|---|---|
| Mudança silenciosa de `namespaceUri` (atributo sem prefixo, prefixo sem declaração) e §3.3.3 no OPF | Testes do §8.3 e snapshot do container antes do PR1 |
| Recomeço do modo tolerante muda com o `petitparser/stream` | Teste explícito de recomeço; snapshot do documento cobre o tolerante |
| Gramática de nomes nova muda o que o `_Preparer` precisa escapar | Testes de fronteira de nome; conferência do código da lib no gatilho |
| CR isolado muda a linha dos diagnósticos | `_lineAt` conta CR isolado (§9.3) |
| Deltas do SDK confundidos com os da lib | Commit 1 só de toolchain, medido e com snapshot próprio |
| Layout AOT mexe nos gates sem mudança de lógica | Commits de movimento separados; `ab` após movimentos; A/A pelo README |
| D9 ou `xml_chars` pioram o laço quente | Medir por commit; D9 é descartável; laços estrito e tolerante não se juntam |
| Diff grande e mecânico (39 imports, `benchmark/`, `tool/`) | Um commit só de movimento; `analyze` de todos os pacotes |
| `xml` avança além da 7.2.0 até o gatilho | §6: reler o changelog e reconferir o comportamento de atributo antes do plano |
| Impacto visível dos atributos (rótulo de acessibilidade com quebra) | Relatório do §9.5; volta ao usuário antes do merge se for ruim |

## 14. O que fica para quem implementa

- Nome e formato do modo de snapshot e do comparador, onde o golden dos `hm/*` mora e como o `dumpTree` é compartilhado entre `test/` e `benchmark/`.
- A versão exata de Flutter/Dart do gatilho e do `xml` (§6).
- A forma exata dos helpers (`parseXmlOrReport`, `firstOpfChild`, `warn`, `_guarded`, `LoadedEpub`, `deobfuscateFont`) e dos nomes em `xml_chars.dart`, mantidas as regras desta seção.
- Se o C1 vira record ou só perde os membros sem uso.
- A ordem fina dentro de cada passo do §10.5, contanto que movimento e mudança fiquem em commits separados.

## 15. Chamadas do autor (para revisão)

**Chamadas [A]:**
1. Caracterização num **PR0** antes e independente do gatilho, não nos primeiros commits do PR1 (§7, §8).
2. O snapshot dos `hm/*` vira golden na CI; o do amplo e o do privado ficam locais/artefato, só agregados do privado (§8.1).
3. `const XmlDefaultEntityMapping.html5()` do nav entra no PR0 (§8.4).
4. PR1 com o commit de toolchain separado e medido (snapshot e instruções), e reversão do contorno do crash AOT no mesmo PR (§9.1).
5. Diferença só no texto de mensagens vindas da lib é aceita no PR1 se código, gravidade e local ficarem iguais (§9.2).
6. `_lineAt` passa a contar CR isolado, para manter a linha dos diagnósticos (§9.3).
7. Nenhuma mudança de comportamento "trivial" entra no PR2: C21, C25, C26 e o `href=""` do guide vão todos para o PENDENCIAS (§11).
8. `part of` só para `repair_policy.dart`; o resto como libraries normais (§10.4).
9. D9 descartável se o gate reprovar; `recovery_test.dart` não é dividido; C24 (`ZipLimits` → `domain/models`) entra; C20 sem troca em massa (§10.2, §10.3).
10. Snapshot do documento guarda hash por nó (chave: caminho) e por atributo (chave: caminho + nome), não um hash por documento; base gerada com o `xml` 6.6.1 no PR0 (§8.2).
11. Se a normalização de espaço literal fizer algum `href`/`full-path`/URI deixar de resolver capítulo, recurso ou link, isso bloqueia o merge do PR1 (§9.5).

**Decisões do usuário [U] (2026-12-04):** esperar um Flutter estável com Dart ≥ 3.14.1 e subir os mínimos para ele (§1, §6); dois PRs em sequência, migração e depois refatoração (§1, §7); adotar o §3.3.3 em atributos, apagar o ramo do `_sanitize` e medir o impacto no corpus (§2, §9.5); refatoração cobre `document/data` e `container/`, com mudanças de comportamento fora (§1, §10, §11); readlivra será refeito e clientes não bloqueiam a subida do mínimo (§6).
