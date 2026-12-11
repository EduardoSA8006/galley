# Galley — Metadados do livro (beta 0.1.0)

- **Data:** 2026-12-08
- **Status:** rascunho para aprovação
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md`; revisa decisões de `2026-11-24-galley-sp1-fundacao-container-design.md` (§Container: metadados e detecção de capa; §API: `metadata`, `cover`).
- **Insumos:** `.superpowers/metadados/2026-12-08-auditoria.md` (furos com arquivo:linha, alternativas, fixtures), `.superpowers/metadados/2026-12-08-capa-pesquisa.md` (mercado e cascata da capa), `docs/PENDENCIAS.md` §"Beta 0.1.0 — metadados do livro".
- **Entrega:** um plano e um PR, antes da publicação da 0.1.0, numa branch própria saída da `main` (ex.: `feat/metadados`), independente de `bench/comparativo` **[R]** (§5).

Legenda das decisões: **[U]** decisão do usuário; **[R]** decisão do redator deste spec, revisável (lista na §17).

## 1. Intenção e porquê

O **readlivra** (app do próprio usuário) vai migrar para o Galley. Ele tem uma **página de detalhes do livro** (título, autores, sinopse, série e volume, capa, editora, idioma, gêneros, ISBN) e uma **estante com centenas de livros**. Hoje o Galley entrega metadados com perdas: capa ausente em 8 dos 29 livros do usuário, posição da série perdida, ilustrador e tradutora misturados aos autores, sinopse com parágrafos destruídos e entidades literais, valores repetidos descartados, ISBN só por garimpo, nenhuma leitura barata para a estante e livros com DRM que nem listam o título (auditoria §0).

Os metadados precisam entrar na **superfície estável da beta 0.1.0** **[U]**. O pacote ainda é `0.0.1` e não foi publicado, e o readlivra ainda não usa o Galley: quebrar a API agora é barato; depois da 0.1.0 custaria um ciclo de depreciação e migração de banco no app.

## 2. Objetivos

1. **Modelo tipado e sem perdas** do `<metadata>` do OPF 2 e 3: títulos com tipo, colaboradores com vários papéis, datas com evento, identificadores normalizados, idiomas validados, assuntos com autoridade, coleções com posição, e uma **lista crua de `meta`** que preserva repetidos e refinamentos.
2. **Conveniências da página do livro no modelo**, não no app: `title`, `subtitle`, `authors`, `series`, `isbn`, `language`, `date`, `descriptionText`.
3. **Capa achada sempre que existe** (26/26 na amostra do usuário, hoje 21/26) e **nunca a errada**: cascata da pesquisa, bytes farejados, origem e confiança expostas.
4. **Leitura barata para a estante:** `EpubBook.readInfo` sem sumário, segura para isolate, tolerante a DRM.
5. **`==`/`hashCode` e `toJson`/`fromJson` versionado** em todos os modelos públicos de metadados **[U]**.
6. Benchmarks novos para `readInfo`, estante e capa, sem regressão na abertura.

## 3. Não-objetivos

- **Acessibilidade (schema.org) tipada** **[U]**: fica para depois da beta. Os valores repetíveis (`schema:accessMode` etc.) ficam acessíveis pela lista crua (`metaValues`).
- **Modelo genérico multiformato** (abordagem C, §6): pode ser extraído quando o `galley_pdf` ou outro formato existir.
- **Layout fixo do EPUB 2** (`meta name="fixed-layout"`, `com.apple.ibooks.display-options.xml`) **[R]**: detectá-lo muda o leitor, não só a página; vai para `PENDENCIAS.md`.
- **Redimensionar ou decodificar a capa:** o Galley entrega bytes, tipo e dimensões do cabeçalho; miniatura e cache ficam no app (`ResizeImage`/`cacheWidth`; decisão do SP1, decodificação exige `dart:ui` no raiz).
- **Chave de identidade do livro para o banco:** nem `uniqueIdentifier` nem ISBN servem (UUIDs do Calibre mudam, identificadores se repetem). A documentação recomenda o hash do arquivo, calculado pelo app.
  Revisto em 2026-12-10 (#17): `contentFingerprint` é a identidade de conteúdo da edição; não deduplica a estante e não é chave primária obrigatória.
- **Editar ou gravar metadados** no EPUB.
- **Landmarks do nav na cascata da capa** **[R]** (§8.4).
- `se:long-description` como campo próprio: fica em `meta`.

## 4. Anti-objetivos

- **Estante lenta:** `readInfo` que lê nav/NCX, decodifica imagem ou lê mais de um XHTML (≤ 64 KiB) por livro; a leitura de mais candidatos só existe sob demanda, em `readCover()` e `readInfo(withCover: true)`, com teto de 3 páginas (§9) **[R]**.
- **Heurística que troca a capa declarada:** os passos heurísticos só rodam quando nada foi declarado, e o filtro de proporção nunca se aplica à capa declarada.
- **XHTML devolvido como capa** (o bug atual do `meta cover`), "maior imagem" ou "primeira imagem do livro" como regra, página de título (`title-page`/`epub:type="titlepage"`) como capa, renderizar HTML para gerar capa.
- **Quebrar o formato JSON depois da beta sem subir a versão** do esquema.
- Exceção por metadado inconsistente: o que é recuperável vira `Diagnostic`.
- Dependência nova (gerador de código, ICU, pacote de imagem).

## 5. Restrições

- **Desempenho:** `readInfo` dominado pelo diretório central do zip e pelo OPF; custo extra de capa **zero** para quem declara (≈92% do corpus, 72% do usuário) e, na abertura (`open` e `readInfo` sem `withCover`), **no máximo UM XHTML ≤ 64 KiB** no pior caso **[R]**. `readCover()` e `readInfo(withCover: true)` podem seguir, sob demanda, para os candidatos seguintes, até **3 páginas XHTML no total** (cada uma ≤ 64 KiB), parando no primeiro candidato válido **[R]**. **Sem regressão na abertura** (`container/open-*`): gates `instructions` (> 0,5%) e `ab` (≥ 5%) contra a `main`; regressão só com o rótulo `perf-regression-accepted` por decisão do usuário (pai §6).
- **Branch [R]:** a implementação sai da `main` em branch própria (ex.: `feat/metadados`), independente de `bench/comparativo`; os gates de desempenho comparam contra a `main`. O spec é commitado nessa branch; os insumos de `.superpowers/metadados/` ficam fora do git. Os arquivos de benchmark do container não são tocados pela `bench/comparativo` (que só mexe em `benchmark/competitors/`), então não há conflito esperado; se houver, resolve no merge de quem entrar depois.
- **Arquitetura:** feature-first + core + shared, camadas `domain`/`data` dentro de `features/container/`; Dart puro (o container não importa Flutter); `test/architecture/layering_test.dart` vale.
- **API pública** só por `lib/galley.dart`, guardada por `tool/api_surface/test/public_surface_test.dart`; entradas `static Future` (`open`/`fromBytes`/`fromSource`), `read*` para I/O, prefixo `Epub*` **[U]**.
- **Só `GalleyException` escapa** das entradas do livro (regra do SP1); `fromJson` é exceção documentada (§10).
- Dependências atuais: `xml`, `meta`. `package:collection` não é dependência direta.

## 6. Abordagens

| | A — Acréscimo mínimo | **B — Reformular os modelos** | C — Modelo genérico multiformato (tipo Readium `Publication`) |
|---|---|---|---|
| Forma | Manter `EpubMetadata`; acrescentar `series`, `authors`, `descriptionText`, `readCover()`, `metaAll(key)` | Tipos novos (`EpubTitle`, `EpubContributor.roles`, `EpubSeries`, `EpubDate`, `EpubSubject`, `EpubMetaEntry`…), conveniências como getters, escape cru | `Publication`/`Metadata` neutros de formato, com o EPUB como um adaptador |
| Quebra | Nenhuma | Pontual (§12), barata na 0.0.x | Grande: toda a superfície do container |
| Furos resolvidos | Parcial: papéis, títulos, datas e `alternate-script` seguem pobres | Todos os da auditoria §1 | Todos, mas com perda do que é só do EPUB ou com escape duplicado |
| Estabilidade 1.0 | Ruim: congela uma forma com perdas | Boa: o tipado cobre a especificação; o cru cobre o resto | Prematura: desenha para formatos que ainda não existem |
| Custo | ~1,5 dia | ~4–6 dias | ~8+ dias e abstração sem segundo cliente |

**Escolhida: B [U].** A congelaria justamente as perdas que a pendência quer resolver. C abstrai sem um segundo formato para validar a forma; quando o `galley_pdf` existir, um modelo neutro pode ser **extraído** dos tipos de B.

## 7. Como funciona hoje (o que este trabalho toca)

- `opf_metadata_parser.dart`: refinamentos num mapa `id → propriedade → valor` (o primeiro vence, :72-74); `otherMeta` com `putIfAbsent` (:78, :85); `_normalize` colapsa todo espaço (:9-14), inclusive na descrição; só `title-type=main` (:112); `role` único (:100); `scheme` cru (:148); `date` = primeiro `dc:date` (:189); idiomas sem validação (:183).
- `opf_parser.dart:153-181`: capa `cover-image` → `meta cover` por id **sem checar o tipo** → guide só se o alvo for imagem; `_parseRendition` lê `otherMeta` (:188).
- `epub_book.dart`: `_load` (:130-153) faz mimetype → `encryption.xml` (lança `DrmProtectedException`, :397-415) → OPF → **nav/NCX**; `cover` é `ManifestItem?` (:194).
- Consumidores internos: `GalleyController` usa `metadata.languages.firstOrNull` para hifenização e TTS (`galley_controller.dart:613, 632, 658, 930`); `benchmark/lib/src/runner.dart:85` e `container_macro.dart:47` usam `metadata.titles.length`; o `example/` usa `metadata.title`.

## 8. Desenho da API

### 8.1 Onde mora cada parte

- `features/container/domain/models/`: `epub_metadata.dart` (reformulado) e arquivos novos por tipo (`epub_title.dart`, `epub_contributor.dart`, `epub_identifier.dart`, `epub_date.dart`, `epub_series.dart` (com `EpubRawSeries`), `epub_subject.dart`, `epub_meta_entry.dart`, `epub_cover.dart`, `epub_info.dart`) **[R]**.
- `features/container/data/parsers/`: `opf_metadata_parser.dart` reescrito; `language_tag.dart`, `w3cdtf.dart`, `isbn.dart` (puros, testáveis à parte); tabelas pequenas geradas por `tool/` quando precisar (lista ISO 639-1 e mapa 639-2→639-1).
- `features/container/data/cover/`: `cover_resolver.dart` (passos do OPF e do zip), `cover_page_scanner.dart` (imagem de uma página XHTML), `image_sniffer.dart` (formato e dimensões pelos bytes).
- `features/container/data/text/html_to_text.dart`: sinopse em texto.
- `features/container/data/json/`: codificação e decodificação JSON dos modelos, fora dos modelos de domínio **[R]** (os modelos expõem `toJson`/`fromJson` que delegam para cá).
- `core/equality/deep_equality.dart`: helper interno de igualdade e hash de listas e mapas **[R]** (`core` porque outros modelos do pacote vão querer o mesmo).

### 8.2 Tipos

Formas; nomes de campo podem mudar na implementação, a forma não. Todos `@immutable`, listas e mapas não modificáveis, `==`/`hashCode` profundos, `toString` legível, `toJson`/`fromJson`.

**Regra de nulos e listas [R]:** o que o OPF pode repetir é **lista, nunca nula** (vazia quando ausente); o que é único é **escalar anulável**. Conveniências de lista também nunca são nulas (`authors` vazio, não `null`).

```dart
final class EpubMetadata {
  final List<EpubTitle> titles;           // main primeiro, depois display-seq, depois documento
  final List<EpubContributor> creators;   // dc:creator, ordem por display-seq, depois documento
  final List<EpubContributor> contributors;
  final List<String> rawLanguages;        // dc:language como vieram (trim), na ordem; vai para o JSON (§10)
  final String? packageLanguage;          // xml:lang do <package>, cru; vai para o JSON
  final List<String> languages;           // vista: BCP 47 normalizados e válidos (§8.3); recalculada, fora do JSON
  final List<EpubIdentifier> identifiers;
  final String? uniqueIdentifier;         // valor do identificador apontado por unique-identifier
  final List<String> publishers;
  final List<EpubSubject> subjects;
  final List<EpubDate> dates;             // todos os dc:date, com evento
  final EpubDate? modified;               // dcterms:modified
  final List<String> rights;
  final String? description;              // original: só trim, espaço e marcação preservados
  final List<EpubRawSeries> rawSeries;    // fontes cruas: coleções EPUB 3, calibre:series, title-type=collection (§8.5); vai para o JSON
  final List<EpubSeries> collections;     // vista: todas as coleções (séries e conjuntos) reconciliadas; recalculada, fora do JSON
  final List<EpubMetaEntry> meta;         // escape cru: todo <meta>, <link> e DC desconhecido

  // Conveniências (getters; as caras são calculadas uma vez e guardadas)
  String? get title;                      // texto do main (ou do primeiro título)
  String? get subtitle;                   // primeiro title-type=subtitle
  String? get sortTitle;                  // file-as do main > calibre:title_sort
  List<EpubContributor> get authors;      // §8.3
  EpubContributor? get primaryAuthor;     // authors.firstOrNull
  String? get publisher;                  // publishers.firstOrNull
  String? get language;                   // languages.firstOrNull
  EpubDate? get date;                     // data de publicação (§8.3)
  EpubSeries? get series;                 // §8.5
  String? get isbn;                       // ISBN-13 com dígito válido (§8.3)
  String? get descriptionText;            // §8.6
  List<String> metaValues(String key);    // valores de meta não refinadores com essa chave
  String? metaValue(String key);          // primeiro deles
}

final class EpubTitle {
  final String text;
  final String? rawType;         // title-type como escrito; vai para o JSON
  final EpubTitleType type;      // vista: main, subtitle, short, collection, edition, expanded, unspecified; recalculada de rawType
  final String? fileAs;
  final int? displaySeq;
  final String? lang;            // xml:lang do elemento
  final List<EpubAlternateScript> alternateScripts;
}

final class EpubAlternateScript { final String text; final String? lang; }

final class EpubContributor {
  final String name;
  final String? fileAs;
  final List<String> rawRoles;   // role(s) como escritos (um por refinamento ou opf:role); vai para o JSON
  final List<String> roles;      // vista: códigos MARC em minúsculas, sem espaço, sem repetidos; recalculada de rawRoles
  final int? displaySeq;
  final List<EpubAlternateScript> alternateScripts;   // ex.: nome em kanji
  bool get isAuthor;             // roles vazio ou contém 'aut'
}

final class EpubIdentifier {
  final String value;            // como veio (trim)
  final String? id;
  final String? rawScheme;       // opf:scheme, ou identifier-type (+ scheme do refinamento)
  final EpubIdentifierScheme scheme;  // isbn, uuid, doi, uri, calibre, amazon, other
  final String normalized;       // sem prefixo (urn:isbn:, urn:uuid:, doi:), ISBN sem hífens
  final bool isValidIsbn;        // dígito verificador confere
}

final class EpubDate {
  final String raw;
  final DateTime? value;         // UTC; null se inválida ou sentinela do Calibre
  final EpubDatePrecision precision;  // year, month, day, dateTime
  final String? event;           // opf:event (EPUB 2): publication, creation, modification, conversion…
}

final class EpubSeries {
  final String name;
  final double? position;        // group-position ou calibre:series_index
  final String? positionLabel;   // como escrito ("1", "1.5", "11"), para exibir sem "1.0"
  final EpubCollectionType type; // series, set, unspecified
  final EpubSeriesSource source; // epub3, calibre, epub3AndCalibre, titleCollection
  final String? id;
  final String? parentId;        // belongs-to-collection que refina outra (aninhada)
}

// Fonte crua de série, gravada no JSON; EpubSeries é a vista reconciliada a partir dela
final class EpubRawSeries {
  final EpubSeriesSource source; // só epub3, calibre ou titleCollection
  final String name;             // como escrito
  final String? rawType;         // collection-type como escrito
  final String? rawPosition;     // group-position ou calibre:series_index como escritos
  final String? id;
  final String? parentId;
}

final class EpubSubject {
  final String label;            // texto do dc:subject
  final String? authority;       // refinamento authority (BISAC, THEMA, LCSH…) ou opf:authority
  final String? code;            // refinamento term
}

final class EpubMetaEntry {
  final EpubMetaKind kind;       // property (EPUB 3), name (EPUB 2), link, dublinCore
  final String property;         // property, name, rel do link, ou "dc:source" etc.
  final String value;            // conteúdo, content, ou href do link
  final String? id;
  final String? refines;         // id alvo sem '#', ou null
  final String? scheme;
  final String? lang;
  final Map<String, String> attributes;  // demais atributos (media-type do link etc.)
}
```

- `meta` guarda **todo** `<meta>`, inclusive os refinadores (`refines` preenchido), na ordem do documento **[R]**: assim nada se perde (`meta-auth`, `source-of`, refinamentos desconhecidos), e os campos tipados são uma vista sobre os mesmos dados. `metaValues`/`metaValue` olham só os não refinadores, casando `property` (EPUB 3), `name` (EPUB 2) e DC desconhecido.
- `dcterms:modified` também aparece em `meta`; `modified` é a vista tipada.
- `otherMeta` **sai sem período de depreciação [R]**: nenhum consumidor externo usa o Galley ainda.
- `EpubContributor.role` **sai** (vira `roles`) **[R]**, pelo mesmo motivo.
- **Dados crus + vistas [R]:** os campos `raw*` (`rawLanguages`, `packageLanguage`, `rawSeries`, `EpubTitle.rawType`, `EpubContributor.rawRoles`, `EpubDate.raw`, `EpubIdentifier.rawScheme`) são a fonte; `languages`, `collections`, `type`, `roles` e os getters são vistas recalculadas na construção e na leitura do JSON (§10).

### 8.3 Regras de extração

**Refinamentos.** Todos os valores de cada propriedade são guardados (não só o primeiro); `refines` para id inexistente gera `opf.refinesTargetMissing` (info, uma vez por alvo). `file-as`, `role` (todos), `display-seq`, `alternate-script` (com `xml:lang`), `title-type`, `identifier-type`, `collection-type`, `group-position`, `authority`, `term` são lidos. Atributos `opf:*` do EPUB 2 continuam aceitos em qualquer versão (leniência atual).

**Títulos.** Ordenação atual mantida (main, display-seq, documento). `title` = main, senão o primeiro. Título `title-type=collection` (EPUB 3.0 antigo) entra em `titles` com seu tipo e alimenta a série só como último recurso (§8.5).

**Autores [R].** `authors` = `creators` com `isAuthor`; se vazio, todos os `creators`; se não houver creators, `contributors` com `aut` explícito; senão lista vazia. Caso *Misfit*: só o autor (`aut`), sem ilustrador (`ill`), tradutora (`trl`) e editora (`edt`). Caso Gutenberg só com `dc:contributor role=com`: `authors` vazio (compilador não é autor); o app mostra `contributors`. Papel normalizado: trim, minúsculas, sem repetidos; o `scheme` do refinamento `role` não muda o código.

**Datas.** Parser W3CDTF tolerante: `YYYY`, `YYYY-MM`, `YYYY-MM-DD`, data e hora com ou sem fuso (sem fuso = UTC **[R]**); a precisão diz o que veio. Sentinela do Calibre (`0101-01-01…`) e datas inválidas → `value: null`, `raw` mantido, `opf.dateInvalid` (info). `date` = primeira com `event == publication`; senão a primeira sem evento; senão a primeira que não seja `modification`/`conversion`; senão `null` **[R]** (a data de conversão não é data do livro).

**Identificadores e ISBN.** `scheme` é deduzido de, nesta ordem: prefixo do valor (`urn:isbn:`, `isbn:`, `urn:uuid:`, `doi:`, `http(s):`), `opf:scheme` sem caixa (`ISBN`, `UUID`, `URI`, `calibre`, `AMAZON`/`MOBI-ASIN`), `identifier-type` ONIX (`02`/`15` ISBN, `06` DOI). **O rótulo não basta:** um identificador só é ISBN se o valor normalizado tiver 10 ou 13 dígitos com dígito verificador válido; ISBN-10 vira ISBN-13. Rótulo ISBN com valor que não confere (o UUID marcado `identifier-type=15` do *Misfit*) fica com o esquema deduzido do valor (`uuid`), `isValidIsbn: false` e `opf.isbnInvalid` (info). Um valor sem rótulo que seja ISBN válido de 13 dígitos começando por 978/979 também conta **[R]**. `isbn` = primeiro ISBN-13 válido.

**Idiomas.** Normalização de forma: trim, `_`→`-`, caixa BCP 47 (`pt-br` → `pt-BR`, `zh-hant-tw` → `zh-Hant-TW`), códigos ISO 639-2 de três letras com equivalente de duas letras convertidos (`eng`→`en`, `por`/`pt`→`pt`, `jpn`→`ja`). **Validação [R]:** tag bem formada pela gramática do RFC 5646 e subtag primária conhecida (ISO 639-1 de duas letras, ou três letras bem formadas). Inválidos (`Português`, `UND`/`und`, `xx_YY` mal formado) **saem de `languages`** com `opf.languageInvalid` (warning), o valor original fica na mensagem. Sem nenhum válido, vale o `xml:lang` do `<package>` (ex.: *Shadow Slave*, `pt-BR`), com `opf.languageFromPackage` (info). O `GalleyController` passa a usar `metadata.language` (teste de regressão de hifenização e TTS). `rawLanguages` e `packageLanguage` guardam os valores crus; a lista validada e `language` são **recalculados** deles ao construir e ao ler do JSON **[R]**.

**Repetíveis.** `publishers`, `rights`, `subjects`, `dates` guardam todos. Assunto não é quebrado por vírgula (tags do Calibre como "Fantasia, Romance" ficam inteiras) nem deduplicado **[R]**.

**Descrição.** `description` = o primeiro `dc:description` como escrito: texto com espaço preservado (só trim); se o elemento tiver filhos (XHTML embutido, inválido mas comum), o XML interno serializado, para a marcação não se perder **[R]**. As demais `dc:description` vão para `meta` (`dublinCore`).

**DC desconhecido** (`dc:source`, `dc:type`, `dc:format`, `dc:relation`, `dc:coverage`) e `<link>` vão para `meta`.

### 8.4 Capa: tipos e entradas

```dart
final class EpubCover {
  final String path;                 // caminho da imagem no pacote (zip), já resolvido; nunca XHTML
  final String mediaType;            // media type declarado no manifest (o farejado só aparece em EpubCoverImage)
  final EpubCoverSource source;      // coverImage, metaCover, guide, spineImage, coverPage, manifestName
  final EpubCoverConfidence confidence; // declared, derived, heuristic
  final String? pagePath;            // caminho da página de capa XHTML de onde a imagem saiu, se houver
}

final class EpubCoverImage {
  final Uint8List bytes;
  final String mediaType;            // farejado pelos bytes; vence o declarado
  final String declaredMediaType;
  final int? width, height;          // do cabeçalho, sem decodificar
  final bool isRaster;               // false para SVG
  final EpubCover cover;             // o candidato que de fato foi usado
}

// EpubBook
EpubCover? get cover;                       // referência síncrona; resolvida na abertura
Future<EpubCoverImage?> readCover();        // bytes validados, com fallback entre candidatos
EpubInfo get info;                          // resumo do livro já aberto (drmProtected: false)
```

`EpubCover` é só uma **referência** (caminho, media type declarado, origem, confiança, página), sem depender de `ManifestItem` inteiro **[R]**: assim o `EpubInfo.fromJson` a recria sem manifest. Quem precisa do `ManifestItem` usa `path` para consultar o livro aberto.

Confiança: `declared` = imagem declarada (passos 1–3); `derived` = imagem extraída de uma **página de capa declarada** (passos 1–3 apontando para XHTML); `heuristic` = passos 4–6 e página de capa do spine[0] **[R]**. O app pode mostrar a capa gerada ou um selo quando for `heuristic`.

`cover` é o **primeiro candidato antes da validação de bytes**; `readCover()` é a fonte de verdade: se o candidato falhar (inexistente, cifrado, bytes que não são imagem, heurístico reprovado pelo filtro de proporção), passa ao seguinte, e `EpubCoverImage.cover` diz qual foi usado. A lista completa de candidatos é interna na 0.1.0 **[R]**. `readCover()` não lança por capa ruim (`null` + diagnóstico); só `BookClosedException`.

**Limite de leitura de XHTML [R]:** a abertura (`open`, `readInfo` sem `withCover`) lê no máximo **UM** XHTML ≤ 64 KiB para resolver a capa. `readCover()` e `readInfo(withCover: true)` podem seguir para os candidatos seguintes sob demanda, até **3 páginas XHTML no total** (cada uma ≤ 64 KiB), parando no primeiro candidato válido; esgotado o teto, `null` com `cover.pageLimit`. Como a abertura vê só uma página, `EpubCoverImage.cover` (e o `EpubInfo.cover` devolvido com `withCover: true`) pode apontar para um candidato posterior ao de `book.cover`; `readCover()` é a fonte de verdade.

### 8.5 Série e coleções

1. **EPUB 3:** cada `belongs-to-collection` vira um `EpubSeries` com `collection-type` (`series`/`set`/ausente → `unspecified`), `group-position` (texto em `positionLabel`, `double.tryParse` em `position`) e `parentId` quando refina outra coleção.
2. **Calibre:** `calibre:series` + `calibre:series_index` (decimal, ex. `1.5`) viram um `EpubSeries(type: series, source: calibre)`.
3. **Reconciliação [U]:** quando os dois existem e os nomes coincidem (comparação sem caixa, com espaço colapsado e sem pontuação final), viram **um** `EpubSeries` com o nome do EPUB 3, `source: epub3AndCalibre`, a posição do EPUB 3 ou, se faltar, a do Calibre. Posições divergentes: vale a do EPUB 3, com `opf.seriesConflict` (info). Nomes diferentes: os dois ficam em `collections`, o do EPUB 3 primeiro, com `opf.seriesConflict` **[R]**. Caso *Shadow Slave* (EPUB 3 e Calibre duplicados): uma série só.
4. **Último recurso:** sem 1–2, um título `title-type=collection` vira série sem posição (`source: titleCollection`).
5. `series` = primeira coleção `series`; senão a primeira `unspecified` de topo (sem `parentId`); **nunca** um `set` **[R]**.
6. `positionLabel` mantém a escrita do livro: o app mostra "Vol. 1", não "Vol. 1.0". Sem rótulo escrito (só Calibre `1.0`), o rótulo omite `.0` **[R]**.

### 8.6 Sinopse em texto (`descriptionText`)

Conversor em `data/text/html_to_text.dart`, calculado na primeira leitura e guardado; não entra no JSON (sai do `description`) **[R]**.

1. Se `description` contém marcação (filhos serializados, CDATA com HTML, ou HTML escapado do Calibre/Standard Ebooks, que após o parse do OPF já aparece como `<p>…`), interpretar como fragmento: `XmlDocument.parse('<div>…</div>', entityMapping: XmlDefaultEntityMapping.html5())` (o mesmo mapeamento do `nav_parser.dart:36`, reaproveitado, sem duplicar). Falhou → varredura tolerante por regex (tags removidas, blocos reconhecidos).
2. Blocos (`p`, `div`, `li`, `h1`–`h6`, `blockquote`, `section`) separam parágrafos com `\n\n`; `<br>` vira `\n`; `script`/`style` somem; dentro do parágrafo o espaço colapsa.
3. Texto puro: linha em branco separa parágrafos; quebra simples dentro do parágrafo vira espaço (texto quebrado em colunas); espaço colapsado.
4. Entidades HTML literais (`&eacute;`, `&nbsp;`) decodificadas; entidade dupla (`&amp;amp;`) decodificada uma vez a mais **só** quando havia marcação escapada.
5. Resultado com trim; vazio → `null`. Nunca tem marcas HTML; "Um.Dois." vira "Um.\n\nDois.".

### 8.7 Leitura barata (`EpubInfo`)

```dart
final class EpubInfo {
  final EpubMetadata metadata;
  final EpubVersion version;
  final EpubRendition rendition;
  final PageProgressionDirection direction;
  final EpubCover? cover;
  final EpubCoverImage? coverImage;   // só com withCover: true; nunca vai para o JSON (§10)
  final bool drmProtected;
  final List<Diagnostic> diagnostics;
}

static Future<EpubInfo> readInfo(String path, {bool withCover = false,
    ZipLimits limits = const ZipLimits(), DiagnosticSink? diagnostics});
static Future<EpubInfo> readInfoFromBytes(Uint8List bytes, {bool withCover = false,
    ZipLimits limits = const ZipLimits(), DiagnosticSink? diagnostics});
```

- Reaproveita `_checkMimetype`, `_locatePackage` e `parseOpf`; **não** chama `_loadNavigation`. Abre e fecha o arquivo internamente (o app não gerencia `close()` em lote).
- **DRM [U]:** em vez de lançar, `drmProtected: true`, metadados do OPF, `cover: null` e `coverImage: null`, com `cover.drm` (info). Continua lançando o que impede ler o OPF (`NotAnEpubException`, `MissingPackageDocumentException`, `CorruptArchiveException`, `ArchiveLimitExceededException`).
- `withCover` **[R]**: lê e valida a capa na mesma abertura (é o `readCover()` interno), para a estante não abrir o arquivo duas vezes; vale o teto de 3 páginas XHTML da §8.4, e `info.cover` reflete o candidato de fato usado.
- **Seguro para isolate:** Dart puro, resultado enviável; documentado com o exemplo `Isolate.run(() => EpubBook.readInfo(p, withCover: true))`.
- `diagnostics` não entra no JSON **[R]** (é do momento da leitura, não do livro).

### 8.8 Exemplos de uso

Página do livro:

```dart
final book = await EpubBook.open(path);
final m = book.metadata;
final cover = await book.readCover();            // EpubCoverImage?
Text(m.title ?? 'Sem título');
if (m.subtitle case final s?) Text(s);
Text(m.authors.map((a) => a.name).join(', '));
if (m.series case final s?) Text('${s.name}${s.positionLabel == null ? '' : ' #${s.positionLabel}'}');
Text(m.descriptionText ?? '');
Text([m.publisher, m.language, m.isbn].nonNulls.join(' · '));
Wrap(children: [for (final s in m.subjects) Chip(label: Text(s.label))]);
if (cover != null && cover.isRaster) Image.memory(cover.bytes, cacheWidth: 600);
```

Estante (centenas de livros, em lote, fora do raiz):

```dart
final infos = await Isolate.run(() async => [
  for (final p in paths)
    await EpubBook.readInfo(p, withCover: true).then<EpubInfo?>((i) => i,
        onError: (Object e) => e is GalleyException ? null : throw e),
]);
for (final i in infos.nonNulls) {
  db.save(fileHash, jsonEncode(i.toJson()), i.coverImage?.bytes);
  if (i.drmProtected) showLockBadge();
}
// Ao reabrir: EpubInfo.fromJson(jsonDecode(row)) devolve metadados e a referência da capa; os bytes
// vêm do cache do app, ou de (await EpubBook.open(path)).readCover() se o cache foi limpo.
```

## 9. Cascata da capa

Princípio: **resolver o candidato sem ler bytes de imagem**, usando o OPF (já em memória) e o diretório central do zip (já lido, com tamanho de cada entrada), mais, na abertura, no máximo **um** XHTML pequeno (≤ 64 KiB); `readCover()` e `readInfo(withCover: true)` leem mais páginas sob demanda, até 3 no total (limite abaixo). A resolução da abertura roda dentro do `_load` (abertura e `readInfo`), por isso `cover` continua síncrono **[R]**. Validação dos bytes fica no `readCover()`.

| # | Passo | Aceita se… | Custo extra |
|---|---|---|---|
| 1 | `cover-image` como **token** de `properties` (split por espaço; nunca igualdade) | `image/*` → candidato `declared`. XHTML (erro OPF-012) → página de capa (passo 5). Mais de um → o 1º, com `cover.multiple` | 0 |
| 2 | `meta name="cover"` (`name` sem caixa, `content` com trim; EPUB 2 e legado no EPUB 3) | Resolver por (a) id exato, (b) id sem caixa, (c) **caminho** relativo ao OPF, decodificado de `%`. Imagem → candidato `declared`. **XHTML → página de capa**, nunca a capa. Não resolveu → `cover.metaUnresolved` | 0 |
| 3 | `guide reference type` ∈ {`cover`, `other.ms-coverimage-standard`, `other.ms-coverimage`, `coverimagestandard`} (sem caixa, href sem `#frag`) | Imagem → `declared`. XHTML → página de capa. **`title-page` nunca é capa**: só serve para excluir a página no passo 5 | 0 |
| 4 | **spine[0] é imagem** (mangá, Calibre) | `image/*` → `heuristic` | 0 |
| 5 | **Página de capa → imagem.** Páginas: as dos passos 1–3 (`derived`); senão o **1º item linear do spine** (`heuristic`) | Só se a entrada tiver **≤ 64 KiB descomprimidos** (pelo diretório central, antes de ler). Regras em §9.1. Página do spine[0] com `epub:type` `titlepage`/`halftitlepage`, ou marcada `title-page` no guide, só vale com marca de capa | **1 leitura** na abertura (≈0,5–3 KB típicos), só se 1–4 falharam; até 3 no total sob demanda (§9, limite abaixo) |
| 6 | **Nome no manifest** | Item raster cujo basename sem extensão ou id casa com `^(cover\|capa\|portada\|couverture\|copertina\|umschlag\|表紙\|封面)([-_ .]?(image\|img\|front\|art\|\d+))?$` (sem caixa), recusando `back`, `rear`, `spine`, `thumb`, `small`. Empate: maior entrada pelo diretório central → `heuristic` | 0 |
| 7 | Nada | `cover == null`, `cover.none` (info); o app desenha a capa genérica | 0 |

Os passos 1–3 geram candidatos em ordem e não param no primeiro: a lista alimenta o fallback do `readCover()`. Os heurísticos (4–6) só entram na lista se 1–3 não produziram **nenhum** candidato de imagem nem página **[R]** (a heurística nunca disputa com o declarado).

**Limite de páginas XHTML [R]:** as páginas candidatas (as dos passos 1–3, na ordem, depois o spine[0]) contam juntas. A abertura lê só a primeira (≤ 64 KiB); `readCover()` e `readInfo(withCover: true)` seguem para a segunda e a terceira só se as anteriores não produziram imagem válida, e param no primeiro candidato válido. Passou de 3 páginas, `cover.pageLimit` (info) e `null`.

**Landmarks do nav:** fora da cascata na 0.1.0 **[R]**. O `readInfo` não lê o nav, e usar o landmark só no `open` faria a estante e a página do livro discordarem da capa. Na prática o landmark `cover` aponta para o spine[0], que o passo 5 já examina.

**Segurança:** caminhos resolvidos pelo `epub_path` existente; recusar `data:`, URL remota e `../` além da raiz; o alvo precisa existir no manifest ou no zip.

### 9.1 Imagem de uma página XHTML

Analisador tolerante (`XmlDocument` com mapeamento HTML5; falhou → varredura por regex só dentro do `<body>`), **sem renderizar**:

1. Juntar, em ordem, `img[src]`, `svg image[xlink:href|href]` e `object[data]` de tipo imagem.
2. Texto visível = nós de texto do `body`, fora de `title`, `desc`, `style`, `script` e de elementos `hidden`/`aria-hidden`, com espaço e `&nbsp;` colapsados.
3. **Aceita** se (a) há exatamente 1 imagem e nenhum texto visível; **ou** (b) a 1ª imagem tem **marca de capa** e vem antes de qualquer texto: `alt`, `class`, `id` ou `src` casa com `cover|capa|portada|couverture|copertina|umschlag|表紙|封面` (sem caixa), ou ela (ou o `section`/`body` que a contém) tem `epub:type`/`role` `cover`/`doc-cover`. A regra (b) resolve o *Shadow Slave* (`alt="Capa"`, `class="cover-image"`, 268 caracteres de título e autor na mesma página).
4. `src` resolvido **contra a página**, decodificado de `%`; tentar também o caminho sem decodificar.

### 9.2 Validação no `readCover()`

| Checagem | Regra |
|---|---|
| Existe e não está cifrada | Entrada no zip, ausente do `encryption.xml` (fonte ofuscada não conta) |
| **Formato pelos bytes** | JPEG `FF D8 FF`, PNG `89 50 4E 47`, GIF `GIF8`, WebP `RIFF....WEBP`, BMP `BM`, AVIF/HEIC `ftyp`, SVG (`<svg` ou `<?xml` + `<svg`). O farejado vence o declarado; divergência → `cover.mediaTypeMismatch` (info). Caso *Shadow Slave*: declarado `image/jpeg`, href sem extensão, bytes WebP → `mediaType: image/webp` |
| Dimensões | Do cabeçalho (PNG IHDR, GIF LSD, SOF do JPEG pulando EXIF, VP8/VP8L/VP8X do WebP); desconhecidas → `null` |
| **Só heurísticos** (`confidence: heuristic`) | Menor lado ≥ 200 px **e** altura/largura entre 1,0 e 2,2; < 5 KB e PNG só com alfa, sem marca de capa → recusa. Elimina o letreiro da Standard Ebooks (1400×790) |
| Declarados e derivados | **Sem** filtro de proporção (álbum e quadrinho em paisagem existem); recusa só o que não é imagem |
| Falhou | Próximo candidato; diagnóstico `cover.unreadable` (info) com o motivo |

Custos: quem declara a capa paga 0 na abertura e 1 leitura de imagem no `readCover()` (inevitável); sem declaração (ou com declaração que aponta para uma página), 1 leitura de XHTML ≤ 64 KiB na abertura e, só no `readCover()`/`withCover`, até 2 a mais (3 no total); o filtro e o farejo usam os bytes já lidos.

## 10. Formato JSON e versionamento

- `toJson()` devolve `Map<String, Object?>` com chave **`v`** (versão do esquema, começa em `1`) só no objeto raiz serializado **[R]**. `EpubInfo` tem `toJson`/`fromJson` próprio e `v` na raiz; o `EpubMetadata` embutido **não** repete `v`; serializado sozinho (`EpubMetadata.toJson()`), tem `v`. Os dois usam o mesmo codificador interno, com e sem o `v`; os demais tipos aninhados nunca o repetem. Sem gerador de código.
- Chaves em camelCase estáveis, **escritas explicitamente** no codificador (renomear um campo Dart não muda o JSON). Enums com **nomes de fio explícitos**, não `.name` **[R]**.
- Escalares nulos e listas vazias são **omitidos** **[R]** (centenas de livros no banco); `fromJson` trata ausente como nulo/vazio.
- **Dados crus + vistas recalculadas, para TUDO no `v: 1` [R].** O JSON guarda o que veio no EPUB; o que é interpretação é recalculado ao ler. Assim uma correção futura de normalização melhora livros já salvos e **não** exige subir `v`:
  - **Idiomas:** gravados `rawLanguages` (`dc:language` como vieram) e `packageLanguage` (`xml:lang` do `<package>`); `languages` (validação, normalização, fallback do package) e `language` são recalculados.
  - **Séries:** gravadas as fontes cruas em `rawSeries` (coleções EPUB 3 com `collection-type`, `group-position` e `belongs-to-collection` aninhado; `calibre:series` e `calibre:series_index`; título `collection`); a série reconciliada (`collections`, `series`, `positionLabel`) é recalculada.
  - **Títulos:** `text`, `rawType`, `fileAs`, `displaySeq`, `lang`, `alternateScripts`; `type`, a ordenação e os getters são recalculados.
  - **Colaboradores:** `rawRoles`; `roles`, `isAuthor` e `authors` recalculados.
  - **Datas:** `raw` e `event`; `value` e `precision` (e o getter `date`) recalculados. **Identificadores:** `value`, `id`, `rawScheme`; `scheme`, `normalized`, `isValidIsbn` e `isbn` recalculados.
  - **Sinopse:** `description` cru; `descriptionText` recalculado. `meta` (com refinadores) é gravada inteira.
  - Conveniências nunca são gravadas.
- **JSON do `EpubInfo` [R]:** entram `metadata` (sem `v` aninhado), `version`, `rendition` e `direction` (os campos que o `EpubInfo` tiver), `drmProtected` e a **referência da capa** (`path` do item no pacote, `mediaType` declarado, `source`, `confidence`, e `pagePath` da página de capa XHTML quando houver). **Não entram:** bytes da capa, `EpubCoverImage` e `diagnostics`. O app guarda os bytes onde quiser (arquivo ou cache) e os recria com `readCover()`. `EpubInfo.fromJson` recria `EpubCover` só como referência (sem `ManifestItem`, §8.4) e deixa `coverImage` nulo.
- `fromJson` ignora chaves desconhecidas e aceita qualquer `v ≤` atual. `v` maior que o suportado, tipo errado ou campo obrigatório ausente → `FormatException` **[R]** (erro de dado do app, não do EPUB; documentado como a exceção à regra "só `GalleyException`").
- **Política:** acrescentar campo opcional não sobe `v`. Remover, renomear ou mudar o significado de um campo **sobe `v`**, e o `fromJson` da versão nova continua lendo as anteriores durante toda a série 1.x. Antes da 0.1.0 o esquema pode mudar livremente; a 0.1.0 congela o `v: 1`.
- Teste dourado: um JSON `v: 1` commitado em `test/` precisa continuar decodificando igual em todo PR futuro.

## 11. Diagnósticos novos

Estilo dos códigos atuais (`DiagnosticCodes`, camelCase): `opf.refinesTargetMissing`, `opf.dateInvalid`, `opf.isbnInvalid`, `opf.languageInvalid`, `opf.languageFromPackage`, `opf.seriesConflict`, `cover.multiple`, `cover.metaUnresolved`, `cover.metaPointsToDocument`, `cover.heuristic`, `cover.mediaTypeMismatch`, `cover.unreadable`, `cover.none`, `cover.pageLimit` (teto de 3 páginas atingido), `cover.drm` **[R]**. Severidade info, salvo `opf.languageInvalid` (warning, afeta hifenização e TTS). `location` = caminho do OPF ou do recurso.

## 12. Quebras de API

| Item | Mudança |
|---|---|
| `EpubMetadata.titles: List<String>` → `List<EpubTitle>` | Quebra (`title` segue `String?`) |
| `EpubContributor.role: String?` → `roles: List<String>` | Quebra (sem getter de compatibilidade) |
| `date`/`modified: String?` → `dates: List<EpubDate>` + getter `date`, `modified: EpubDate?` | Quebra |
| `publisher`/`rights: String?` → `publishers`/`rights: List<String>` (+ getter `publisher`) | Quebra em `rights` |
| `subjects: List<String>` → `List<EpubSubject>` | Quebra |
| `otherMeta: Map<String,String>` → `meta: List<EpubMetaEntry>` + `metaValues`/`metaValue` | Quebra (removido, sem depreciação) |
| `EpubIdentifier.scheme: String?` → `EpubIdentifierScheme` (+ `rawScheme`) | Quebra |
| `languages`: só tags válidas e normalizadas | Mudança de comportamento |
| `description`: deixa de colapsar o espaço | Mudança de comportamento |
| `EpubBook.cover: ManifestItem?` → `EpubCover?` (`cover.path`; referência, sem `ManifestItem`) | Quebra |
| Construtores dos modelos | Quebra (parâmetros novos) |
| `readCover`, `info`, `readInfo`, `readInfoFromBytes`, `toJson`/`fromJson`, `==`/`hashCode` | Acréscimo |
| `ManifestItem` ganha `==`/`hashCode`; `EpubRendition` ganha `==`/`hashCode`/JSON (`ManifestItem` não entra no JSON do `EpubInfo`) | Acréscimo |
| Exports novos em `lib/galley.dart` | `EpubTitle`, `EpubTitleType`, `EpubAlternateScript`, `EpubIdentifierScheme`, `EpubDate`, `EpubDatePrecision`, `EpubSeries`, `EpubRawSeries`, `EpubCollectionType`, `EpubSeriesSource`, `EpubSubject`, `EpubMetaEntry`, `EpubMetaKind`, `EpubCover`, `EpubCoverSource`, `EpubCoverConfidence`, `EpubCoverImage`, `EpubInfo` |

Ajustes internos: `opf_parser.dart:157` e `:188` leem de `meta`; `galley_controller.dart` usa `metadata.language`; benchmarks (`titles.length` segue compilando); `example/` (biblioteca com `readInfo` e capa; página de detalhes mínima **[R]**, para o exemplo exercitar a API que o readlivra vai usar); `public_surface_test` e `public_usage_test`.

## 13. Testes e fixtures

TDD por bloco. EPUBs sintéticos montados no teste, como no SP1.

**Unidade:**
- Refinamentos: vários `role` no mesmo criador; `display-seq` em criadores; `alternate-script` com `xml:lang`; todos os `title-type`; coleções aninhadas; valor repetido; `refines` órfão com diagnóstico.
- `meta`: repetidos preservados em ordem (`schema:accessibilityFeature` ×3), `name`/`content` legado, `<link>`, DC desconhecido; `metaValues` ignora refinadores.
- Datas: `2001`, `2001-05`, `2001-05-03`, com hora e fuso, sem fuso, `0101-01-01T00:00:00+00:00`, lixo; escolha de `date` com `publication` + `conversion` (Gutenberg) e só `conversion`.
- ISBN: ISBN-10 e 13 válidos e inválidos, com hífens, `urn:isbn:`, `isbn:`, `opf:scheme=ISBN`, ONIX `02`/`15`, UUID marcado `15`, ISBN sem rótulo.
- Idiomas: `pt_BR`, `pt-br`, `en-us`, `eng`, `por`, `zh-hant-tw`, `und`, `UND`, `Português`, vazio; fallback do `xml:lang` do package.
- Série: só EPUB 3; só Calibre (`1.5`); ambos iguais; ambos com posições divergentes; nomes diferentes; `set` + `series`; `title-type=collection`; `positionLabel` de `"11"`, `"1.5"`, Calibre `"1.0"`.
- Sinopse: tabela da auditoria §1.8 (entidade HTML literal, XHTML como filhos, CDATA com HTML, HTML escapado com `&amp;amp;`, texto puro com `\n\n`, texto quebrado em colunas, HTML malformado no fallback).
- JSON: ida e volta de cada tipo (propriedade: `fromJson(toJson(x)) == x`); `v` maior → `FormatException`; chave desconhecida ignorada; campos omitidos; **dourado `v: 1` commitado**.
- JSON do `EpubInfo` e princípio cru + vista: `v` só na raiz do `EpubInfo` e `EpubMetadata` aninhado sem `v` (sozinho, com `v`); referência da capa ida e volta sem bytes nem `EpubCoverImage`; `fromJson` recria `EpubCover` sem `ManifestItem`; JSON de um livro com `languages` inválido guarda `rawLanguages`/`packageLanguage` e recalcula `languages`; JSON com séries EPUB 3 + Calibre guarda `rawSeries` e recalcula a reconciliada; **teste de recálculo:** um JSON `v: 1` antigo lido com normalização corrigida (tabela de idiomas ou de papéis alterada no teste) dá a vista nova sem mudar `v`.
- `==`/`hashCode`: dois parses do mesmo OPF são iguais; mudança em item de lista aninhada muda a igualdade.
- Farejo: cada assinatura, SVG com e sem prólogo, bytes truncados; dimensões por cabeçalho (JPEG com EXIF antes do SOF).

**Capa (cascata):** `cover-image` com token entre outros (`"cover-image svg"`); dois `cover-image`; `cover-image` em XHTML; `meta cover` por id, id com outra caixa, caminho com `%20`, apontando para XHTML (vira página, nunca capa), inexistente; guide `cover` para imagem e para XHTML; guide `title-page` não vira capa; spine[0] imagem; spine[0] XHTML com imagem única; página com imagem + texto e marca de capa; página > 64 KiB não é lida; `src` com `../` fora da raiz e `data:`; heurístico paisagem recusado e declarado paisagem aceito; candidato que falha no farejo passa ao próximo; capa SVG (`isRaster: false`); **limite de XHTML:** a abertura e `readInfo` sem `withCover` leem no máximo 1 página; `readCover()` e `withCover` seguem até 3 páginas (cada uma ≤ 64 KiB) e param no primeiro candidato válido; a 4ª página nunca é lida (`cover.pageLimit`); páginas candidatas que falham passam à seguinte só sob demanda.

**Fixtures que reproduzem casos reais** (sintéticas, só a estrutura do OPF e das páginas, sem o conteúdo dos livros) **[R]**:
- **Misfit / J-Novel Club** (vol. 3): 4 `dc:creator` com `aut`/`ill`/`trl`/`edt` e `display-seq`; `identifier-type=15` sobre UUID; nada declarado de capa; spine[0] `cover.xhtml` (~600 B) com uma imagem 1400×2000. Espera: `authors` = só o autor, `isbn == null`, capa `coverPage`/`heuristic`.
- **Shadow Slave (WebP)**: série EPUB 3 + Calibre duplicadas; `xml:lang="pt-BR"` no package; `trl` em `dc:contributor`; `cover_title.xhtml` com `<img alt="Capa" class="cover-image">` + título e autor em texto; item `cover_image` sem extensão, declarado `image/jpeg`, bytes WebP. Espera: uma série com posição, `language == 'pt-BR'`, capa achada pela marca, `mediaType: image/webp`, `cover.mediaTypeMismatch`.
- **Standard Ebooks (letreiro)**: capa declarada por `cover-image`; `titlepage.xhtml` (`epub:type="titlepage"`) com um único PNG 1400×790 cinza com alfa; descrição em HTML escapado; `se:long-description`; `schema:accessibilityFeature` repetido. Espera: capa declarada (nunca o letreiro); com a declaração removida, o letreiro é **recusado** pela exclusão de `titlepage` e pelo filtro de proporção.
- **Gutenberg**: `dc:date` com `opf:event` publication/conversion; só `dc:contributor opf:role="com"`; `opf:scheme="URI"`; guide `cover` para XHTML.
- **DRM**: `META-INF/rights.xml` e `encryption.xml` com algoritmo não suportado → `readInfo` com `drmProtected: true`, metadados completos, `cover: null`, `cover.drm`; `open` continua lançando `DrmProtectedException`.

**Corpus:** teste opcional (pulado sem o diretório, como os do corpus privado) que roda `readInfo(withCover: true)` nos livros do usuário e confere **26/26** capas nos livros que têm capa e `null` nos 3 fragmentos, e no corpus público confere que nenhuma capa declarada mudou e que a heurística concorda com a declaração onde ambas existem (só agregados no relatório). Regressão do `GalleyController` com `language` normalizado (hifenização e TTS).

**Arquitetura e API:** `layering_test` com os arquivos novos; `public_surface_test` e `public_usage_test` com os símbolos novos.

## 14. Benchmarks

Em `benchmark/lib/src/suites/container_macro.dart` e `container_micro.dart`, registrados no `Catalog`, sob os gates `instructions` e `ab`:

- `container/read-info-<livro>` (macro, corpus escrito à mão): `readInfo` sem capa; deve ficar abaixo de `container/open-<livro>` (não lê nav).
- `container/shelf-300` **[R]**: 300 `readInfoFromBytes` sobre uma mistura do corpus à mão (capa declarada, sem declaração, DRM); linha de base da estante, medida **com e sem `withCover`** (duas medições, para separar o custo da abertura do custo da capa).
- `container/cover-page-scan` (micro): passo 5 numa página de capa típica e numa de 64 KiB.
- `container/description-text-large` (micro): sinopse HTML escapada de ~16 KiB.
- `container/metadata-json-roundtrip` (micro): `toJson` + `fromJson` de um OPF grande.
- `container/opf-parse-large` (existente) mede o parser mais rico. **Aceitável:** crescimento pequeno e explicado do parser; **não aceitável:** regressão em `container/open-*` de livros com capa declarada. Se os livros do corpus à mão não declaram capa, o passo 5 passa a ler um XHTML na abertura; isso é medido e, se o gate acusar, o PR registra a causa e pede decisão do usuário (rótulo `perf-regression-accepted`), como no SP6/SP7. `benchmark/README.md` ganha os ids novos.

## 15. O que fica para o construtor

- Nomes finais de campos e arquivos (mantida a forma da §8), e a divisão das tasks do plano.
- Lista ISO 639-1 e mapa 639-2→639-1 (tabela pequena gerada em `tool/` ou escrita à mão), e a gramática BCP 47 exata.
- Nomes de fio do JSON e dos enums.
- Detalhes do farejo (assinaturas AVIF/HEIC, como pular o EXIF) e do fallback por regex do HTML.
- Se `descriptionText` é `late final` no modelo ou guardado em cache interno, contanto que seja calculado uma vez e não vá para o JSON.
- Como `_load` e `readInfo` compartilham código sem duplicar a sequência mimetype → encryption → OPF (por exemplo um `_readPackage` comum com um modo tolerante a DRM).

## 16. Riscos

1. **Falso positivo da heurística de capa** (passos 4–6): ilustração, logo ou letreiro. Mitigação: só roda sem declaração; exclusão de `titlepage`; filtro de proporção e tamanho; `confidence: heuristic` exposto; teste com o corpus (321/330 de concordância medida, os 9 discordantes são o letreiro que o filtro recusa).
2. **Regressão na abertura** pelo parser mais rico ou pelo passo 5 em livros sem capa declarada. Mitigação: conveniências caras preguiçosas, tabelas de busca constantes, benchmark antes e depois, decisão do usuário se o gate acusar.
3. **Compromisso do JSON `v: 1`**: um erro de forma vira migração no banco do readlivra. Mitigação: derivados fora do JSON, decodificador tolerante, teste dourado, política de versão (§10).
4. **Validar idiomas muda o leitor:** um livro com `Português` em `dc:language` perde o idioma e cai no `xml:lang` do package ou em nenhum; hifenização e TTS mudam. Mitigação: diagnóstico warning, fallback do package, teste de regressão.
5. **Sinopse com HTML malformado** ou entidades exóticas. Mitigação: fallback por regex, `description` cru sempre disponível, fixtures do Calibre e da Standard Ebooks.
6. **DRM:** `readInfo` não pode vazar `DrmProtectedException` por nenhum caminho (inclusive `withCover`); teste específico.
7. **Reconciliação de série** com nomes quase iguais (tradução, pontuação) pode duplicar ou fundir errado. Mitigação: comparação conservadora, diagnóstico, as duas formas preservadas em `collections`.
8. **Custo estimado:** 4–6 dias (auditoria §4), implementado por subagentes com TDD.

## 17. Decisões

**Do usuário [U]:** abordagem B (A e C registradas, §6); `toJson`/`fromJson` versionado já na 0.1.0, além de `==`/`hashCode`; assuntos com tipo próprio (`EpubSubject`: rótulo, autoridade, código); cascata da capa da pesquisa, com filtro de proporção e exclusão de `titlepage` só nas heurísticas, formato pelos bytes no `readCover`, origem e confiança expostas, e as proibições da §4; nomes `EpubBook.readInfo`/`readInfoFromBytes` → `EpubInfo` (sem sumário, tolera DRM com `drmProtected: true` e capa `null` com diagnóstico), `book.readCover()` → `Future<EpubCoverImage?>`, `cover` síncrono como `EpubCover?`, `descriptionText` ao lado do `description` cru; acessibilidade depois da beta, pela lista crua; série juntando EPUB 3 e Calibre com reconciliação.

**Do redator [R], revisáveis:**
1. Arquivos por tipo em `domain/models/`; JSON em `data/json/`; helper de igualdade em `core/equality/` (§8.1).
2. Listas nunca nulas, escalares anuláveis (§8.2).
3. `meta` guarda todo `<meta>`, inclusive refinadores; `otherMeta` e `EpubContributor.role` removidos sem depreciação (§8.2).
4. Regra de `authors` com fallbacks; Gutenberg só com `com` dá lista vazia (§8.3).
5. Data sem fuso = UTC; `date` evita `modification`/`conversion` (§8.3).
6. ISBN sem rótulo aceito se 13 dígitos 978/979 válidos (§8.3).
7. Idiomas inválidos saem de `languages` (com diagnóstico), fallback no `xml:lang` do package (§8.3).
8. Assuntos não são quebrados por vírgula nem deduplicados (§8.3).
9. `description` com filhos XHTML guarda o XML interno serializado (§8.3).
10. Nomes de série diferentes ficam os dois, EPUB 3 primeiro; `series` nunca é um `set`; `positionLabel` sem `.0` (§8.5).
11. `descriptionText` preguiçoso e fora do JSON (§8.6).
12. `readInfo(withCover:)`; `book.info`; diagnósticos fora do JSON (§8.7).
13. Resolução da capa dentro do `_load` (para `cover` síncrono); heurísticos só sem nenhum candidato declarado; lista de candidatos interna; landmarks fora da cascata (§9).
14. Confiança em três níveis (`declared`, `derived`, `heuristic`) e `EpubCoverImage` com dimensões do cabeçalho (§8.4).
15. JSON: `v` só na raiz, nomes de fio explícitos, nulos e vazios omitidos, dados crus + vistas recalculadas para tudo (idiomas, séries, títulos, papéis, datas, identificadores), `FormatException` no `fromJson` (§10).
16. Códigos de diagnóstico no estilo camelCase atual (§11).
17. Layout fixo do EPUB 2 fora da beta, em `PENDENCIAS.md` (§3).
18. `example/` ganha página de detalhes mínima (§12); benchmark `container/shelf-300` (§14); fixtures reais reproduzidas como sintéticas, sem conteúdo dos livros (§13).
19. `EpubInfo` tem `toJson`/`fromJson` próprio, `v` só na raiz (`EpubMetadata` aninhado não repete); entram metadata, version, rendition, direction, drmProtected e a referência da capa; bytes e `EpubCoverImage` ficam fora, e o app recria a imagem com `readCover()` (§10).
20. `EpubCover` vira referência (`path`, `mediaType`, `source`, `confidence`, `pagePath`), sem `ManifestItem` (§8.4).
21. Dados crus + vistas recalculadas em todo o JSON v1: `rawLanguages`/`packageLanguage`, `rawSeries`, `rawType`, `rawRoles` (§8.2, §10).
22. Implementação em branch própria saída da `main` (ex.: `feat/metadados`), independente de `bench/comparativo`; gates contra a `main`; spec commitado nela; insumos `.superpowers/metadados/` fora do git (§5).
23. Limite de XHTML: 1 página na abertura e em `readInfo` sem `withCover`; até 3 (≤ 64 KiB cada) em `readCover()` e `withCover`, parando no primeiro válido; `shelf-300` mede com e sem `withCover` (§5, §8.4, §9, §14).
