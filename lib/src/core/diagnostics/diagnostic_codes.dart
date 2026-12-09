/// Códigos estáveis de `Diagnostic`.
///
/// Este arquivo é a fonte única dos códigos; cada task acrescenta os seus.
abstract final class DiagnosticCodes {
  /// Nome de entrada do zip fora de UTF-8, lido como CP437 (info).
  static const String zipNameNotUtf8 = 'zip.nameNotUtf8';

  /// Entrada do zip com caminho absoluto ou `..`, ignorada (warning).
  static const String zipUnsafePath = 'zip.unsafePath';

  /// Entrada duplicada no zip; vale a primeira (warning).
  static const String zipDuplicateEntry = 'zip.duplicateEntry';

  /// CRC-32 do conteúdo diverge do diretório central; bytes devolvidos
  /// mesmo assim (error).
  static const String zipCrcMismatch = 'zip.crcMismatch';

  /// `META-INF/container.xml` malformado; nenhum rootfile lido (error).
  static const String containerXmlInvalid = 'container.xmlInvalid';

  /// `container.xml` declara mais de um rootfile (múltiplas renditions);
  /// todos são devolvidos em ordem (info).
  static const String containerMultipleRenditions =
      'container.multipleRenditions';

  /// Atributo `version` do `<package>` ausente ou inválido; versão deduzida
  /// pela presença do item `nav` (warning).
  static const String opfVersionInvalid = 'opf.versionInvalid';

  /// Nenhum `dc:identifier` corresponde a `unique-identifier`; vale o
  /// primeiro identificador (warning).
  static const String opfUniqueIdentifierMissing =
      'opf.uniqueIdentifierMissing';

  /// OPF sem `dc:title` (warning).
  static const String opfTitleMissing = 'opf.titleMissing';

  /// Item do manifest sem `id`/`href`/`media-type` ou com `href` não
  /// resolvível; ignorado (warning).
  static const String opfManifestItemInvalid = 'opf.manifestItemInvalid';

  /// `id` duplicado no manifest; vale o primeiro item (warning).
  static const String opfDuplicateId = 'opf.duplicateId';

  /// `itemref` do spine com `idref` inexistente no manifest; ignorado
  /// (warning).
  static const String opfSpineRefMissing = 'opf.spineRefMissing';

  /// Valor desconhecido em `rendition:*`; vale o padrão (warning).
  static const String opfRenditionValueInvalid = 'opf.renditionValueInvalid';

  /// Spine sem nenhum item legível (error, não fatal).
  static const String opfSpineEmpty = 'opf.spineEmpty';

  /// `refines` aponta para um `id` inexistente no documento de pacote; o
  /// refinamento fica só em `meta`; uma vez por alvo (info).
  static const String opfRefinesTargetMissing = 'opf.refinesTargetMissing';

  /// `dc:date` ou `dcterms:modified` inválida ou sentinela do Calibre
  /// (`0101-01-01`); fica só o texto, sem `value` (info).
  static const String opfDateInvalid = 'opf.dateInvalid';

  /// Identificador rotulado como ISBN cujo valor não é um ISBN válido; o
  /// esquema é deduzido do valor (info).
  static const String opfIsbnInvalid = 'opf.isbnInvalid';

  /// `dc:language` inválido; sai de `languages`, o valor original vai na
  /// mensagem (warning: afeta hifenização e fala).
  static const String opfLanguageInvalid = 'opf.languageInvalid';

  /// Nenhum `dc:language` válido; vale o `xml:lang` do `<package>` (info).
  static const String opfLanguageFromPackage = 'opf.languageFromPackage';

  /// Série do EPUB 3 e do Calibre com nomes ou posições divergentes; vale a
  /// do EPUB 3 (info).
  static const String opfSeriesConflict = 'opf.seriesConflict';

  /// Mais de um item com `cover-image`; vale o primeiro (info).
  static const String coverMultiple = 'cover.multiple';

  /// `<meta name="cover">` não aponta para nenhum item do manifest nem
  /// entrada do zip; a cascata segue (info).
  static const String coverMetaUnresolved = 'cover.metaUnresolved';

  /// `<meta name="cover">` aponta para um documento: ele é tratado como
  /// página de capa, nunca como a capa (info).
  static const String coverMetaPointsToDocument = 'cover.metaPointsToDocument';

  /// Capa achada só por heurística (spine, página do spine ou nome do
  /// arquivo), sem declaração do livro (info).
  static const String coverHeuristic = 'cover.heuristic';

  /// O formato farejado nos bytes da capa difere do media type declarado;
  /// vale o farejado (info).
  static const String coverMediaTypeMismatch = 'cover.mediaTypeMismatch';

  /// Candidato a capa inexistente, cifrado, grande demais, ilegível, que não
  /// é imagem ou reprovado pelo filtro da heurística; o motivo vai na
  /// mensagem e a cascata passa ao seguinte (info).
  static const String coverUnreadable = 'cover.unreadable';

  /// Nenhum candidato a capa (info).
  static const String coverNone = 'cover.none';

  /// O teto de páginas de capa XHTML lidas foi atingido sem achar a capa
  /// (info).
  static const String coverPageLimit = 'cover.pageLimit';

  /// O livro tem DRM: `readInfo` devolve os metadados, mas não procura a
  /// capa (info).
  static const String coverDrm = 'cover.drm';

  /// Documento de navegação (`nav.xhtml`) malformado; navegação ignorada
  /// (warning).
  static const String navInvalid = 'nav.invalid';

  /// NCX malformado; navegação ignorada (warning).
  static const String ncxInvalid = 'ncx.invalid';

  /// Navegação aninhada além do limite de profundidade; ramo truncado
  /// (warning).
  static const String navTooDeep = 'nav.tooDeep';

  /// `encryption.xml` malformado ou entrada sem `Algorithm`/`URI`; entrada
  /// ignorada (warning).
  static const String encryptionInvalid = 'encryption.invalid';

  /// Arquivo `mimetype` ausente no zip (warning).
  static const String mimetypeMissing = 'container.mimetypeMissing';

  /// Conteúdo de `mimetype` (aparado) diferente de `application/epub+zip`
  /// (warning).
  static const String mimetypeInvalid = 'container.mimetypeInvalid';

  /// `mimetype` não é a primeira entrada do zip (info).
  static const String mimetypeNotFirst = 'container.mimetypeNotFirst';

  /// `META-INF/container.xml` ausente, sem rootfile ou apontando para um
  /// arquivo inexistente; usado o primeiro `.opf` do zip (warning).
  static const String containerMissing = 'container.containerMissing';

  /// Recurso encontrado só ignorando a caixa do caminho (warning).
  static const String resourceCaseMismatch = 'resource.caseMismatch';

  /// Fonte ofuscada que não pôde ser desofuscada; bytes crus devolvidos
  /// (error).
  static const String fontDeobfuscationFailed = 'font.deobfuscationFailed';

  /// Documento de navegação EPUB 3 ausente ou inválido; sumário lido do NCX
  /// (info).
  static const String navFallbackToNcx = 'nav.fallbackToNcx';

  /// Nenhuma navegação utilizável; navegação vazia (warning).
  static const String navMissing = 'nav.missing';

  /// Comentários, instruções de processamento e doctype descartados do
  /// documento; a mensagem traz a contagem de cada tipo (info).
  static const String droppedNodes = 'document.droppedNodes';

  /// Prefixo de namespace usado sem declaração; `epub:` cai no namespace
  /// OPS, os demais num namespace "desconhecido" (info).
  static const String undeclaredPrefix = 'document.undeclaredPrefix';

  /// Raiz sem declaração `xmlns` padrão: os elementos sem prefixo são
  /// lidos no namespace XHTML (ou SVG, numa raiz `svg`), como se ele
  /// estivesse declarado (info).
  static const String impliedNamespace = 'document.impliedNamespace';

  /// Declaração de namespace ilegal (`xmlns:p=""` ou `xmlns:="…"`),
  /// ignorada (info).
  static const String invalidNamespaceDeclaration =
      'document.invalidNamespaceDeclaration';

  /// Documento malformado lido pelo modo tolerante (warning).
  static const String recovered = 'document.recovered';

  /// Fechamento sem abertura correspondente, descartado (warning).
  static const String strayEndTag = 'document.strayEndTag';

  /// Elemento sem fechamento, fechado implicitamente (warning).
  static const String unclosedElement = 'document.unclosedElement';

  /// Caractere que não inicia marcação válida (por exemplo um `<` solto no
  /// texto), mantido como texto pelo modo tolerante (warning).
  static const String markupAsText = 'document.markupAsText';

  /// Atributo repetido no mesmo elemento; vale o primeiro (info).
  static const String duplicateAttribute = 'document.duplicateAttribute';

  /// Documento irrecuperável; vira um `<body>` vazio (error).
  static const String unparseable = 'document.unparseable';

  /// `<link>` ou `<style>` fora do `<head>`, coletado mesmo assim (info).
  static const String headInBody = 'document.headInBody';

  /// `<link rel="stylesheet">` com href externo ou que escapa do zip;
  /// ignorado (info).
  static const String externalStyleSheet = 'document.externalStyleSheet';

  /// Ponto de recuperação de erro na sintaxe CSS (declaração inválida, bloco
  /// sem fechamento, aninhamento excessivo); o trecho é descartado (warning).
  static const String cssParseError = 'css.parseError';

  /// Seletor fora do suportado (pseudo desconhecido, `:has`, `:is`,
  /// `:nth-child(… of S)`...) ou malformado; a regra inteira é descartada
  /// (info).
  static const String cssUnsupportedSelector = 'css.unsupportedSelector';

  /// Propriedade fora do escopo do motor; declaração ignorada (info).
  static const String cssUnsupportedProperty = 'css.unsupportedProperty';

  /// Valor inválido para uma propriedade do escopo; declaração ignorada
  /// (info).
  static const String cssInvalidValue = 'css.invalidValue';

  /// At-rule não suportada (`@keyframes`, `@layer`, `@page :first`...);
  /// ignorada (info).
  static const String cssUnsupportedAtRule = 'css.unsupportedAtRule';

  /// `@font-face` sem família ou sem fonte utilizável; regra descartada
  /// (warning).
  static const String cssFontFaceInvalid = 'css.fontFaceInvalid';

  /// `@import` que fecha um ciclo (a folha já está na cadeia de
  /// importação); pulado (warning).
  static const String cssImportCycle = 'css.importCycle';

  /// `@import` além do limite de profundidade (8) ou de quantidade por folha
  /// raiz (64); pulado (warning).
  static const String cssImportLimit = 'css.importLimit';

  /// Folha de estilo (ligada ou importada) ausente do livro (warning).
  static const String cssMissingStyleSheet = 'css.missingStyleSheet';

  /// Defeito interno (exceção inesperada) no casamento ou no `restyle`; o
  /// documento cai para os estilos da folha padrão (error). Sinal de bug do
  /// Galley.
  static const String cssInternalError = 'css.internalError';

  /// Construção de layout fora do suportado (por exemplo `position`,
  /// colunas, escrita vertical); o conteúdo segue no fluxo normal (info).
  static const String layoutUnsupported = 'layout.unsupported';

  /// Imagem ausente ou ilegível (tamanho desconhecido); vira uma caixa
  /// substituta (warning).
  static const String layoutImageUnreadable = 'layout.imageUnreadable';

  /// Idioma sem padrões de hifenização disponíveis (ausentes ou com licença
  /// que não permite redistribuir); texto sem hifenização (info).
  static const String layoutHyphenationUnavailable =
      'layout.hyphenationUnavailable';

  /// Conteúdo maior que a página que não pode ser fragmentado (imagem,
  /// linha de tabela, bloco indivisível); cortado ou reduzido (info).
  ///
  /// Sempre `info`, como o `layout.contentLimited`: é o corte de último
  /// recurso quando a página é menor que algo indivisível — depende do
  /// tamanho da tela, não de defeito do livro (`warning` fica para recurso
  /// ausente ou ilegível) — e a faixa cortada vai na `location`.
  static const String layoutOversizedContent = 'layout.oversizedContent';

  /// Margem, padding ou `border-spacing` que poriam conteúdo fora da área
  /// foram limitados para ele caber; nada foi cortado (info). A `location`
  /// aponta o nó.
  static const String layoutContentLimited = 'layout.contentLimited';

  /// Defeito interno (exceção inesperada) no layout de um capítulo; o
  /// capítulo cai para o layout simples (blocos de texto sem estilo), como
  /// no SP3/SP4 (spec §8.10); só fica com 0 páginas se nem o documento
  /// puder ser obtido do provedor (error). Sinal de bug do Galley.
  static const String layoutInternalError = 'layout.internalError';

  /// Fonte do livro que não pôde ser usada; vale o fallback (info).
  static const String layoutFontUnusable = 'layout.fontUnusable';

  /// Capítulo que o provedor não conseguiu entregar (ou item do spine sem
  /// documento paginável); fica com 0 páginas (warning).
  static const String layoutChapterUnavailable = 'layout.chapterUnavailable';

  /// Preferência de leitura inválida ou fora da faixa; vale o valor padrão
  /// ou o limite mais próximo (warning).
  static const String readerInvalidPreference = 'reader.invalidPreference';

  /// A posição salva não corresponde ao conteúdo do capítulo (livro
  /// alterado); o leitor reposiciona o mais perto possível (warning).
  static const String readerPositionMismatch = 'reader.positionMismatch';

  /// O worker de layout caiu e foi reiniciado; o trabalho em andamento é
  /// refeito (warning).
  static const String readerWorkerRestarted = 'reader.workerRestarted';

  /// O worker de layout caiu e não pôde ser recuperado (error).
  static const String readerWorkerFailed = 'reader.workerFailed';

  /// Falha ao pintar uma página; a página fica em branco (error). Sinal de
  /// bug do Galley.
  static const String readerPaintFailed = 'reader.paintFailed';

  /// Parágrafo justificado pintado alinhado ao início porque as quebras do
  /// parágrafo de pintura divergiram das do layout (info).
  static const String readerJustifyFallback = 'reader.justifyFallback';

  /// Os hifenizadores de um idioma não puderam ser montados (por exemplo,
  /// falta de memória no isolate); o capítulo sai sem hifenização
  /// automática nesse idioma (warning).
  static const String readerHyphenationUnavailable =
      'reader.hyphenationUnavailable';

  /// Um trabalho do agendador do leitor (montagem dos parágrafos de
  /// pintura, estimativa) lançou; ele sai da fila e o dono o agenda de novo
  /// no próximo pedido (error). Sinal de bug do Galley.
  static const String readerLayoutFailed = 'reader.layoutFailed';

  /// Link interno para um arquivo ou `id` inexistente; uma vez por alvo
  /// (warning).
  static const String readingLinkTargetMissing = 'reading.linkTargetMissing';

  /// Chamada semântica de nota sem alvo ou com extração vazia (warning).
  static const String readingNoteUnresolved = 'reading.noteUnresolved';

  /// Notas detectadas só pela heurística; uma vez por livro (info).
  static const String readingNoteHeuristic = 'reading.noteHeuristic';

  /// Posição de marcação ou de seleção que não cai em texto do capítulo,
  /// ajustada ao próximo ponto visível; uma vez por marcação ou por
  /// seleção (warning).
  static const String readingPositionOutOfText = 'reading.positionOutOfText';

  /// O cache de texto do livro no worker (busca) passou do teto: um
  /// capítulo ficou fora e é refeito sob demanda; uma vez por livro, com o
  /// `location` da raiz do primeiro capítulo que não coube (info).
  static const String readingTextCacheLimited = 'reading.textCacheLimited';
}
