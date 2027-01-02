[English](../en/metadata-and-shelf.md)

# Metadados e estante

## Metadados do livro

`book.metadata` é um `EpubMetadata`: os metadados do pacote do livro, tipados, com as diferenças entre EPUB 2 e EPUB 3 já resolvidas.

<!-- snippet: metadata_and_shelf.dart#metadata -->
```dart
String describe(EpubBook book) {
  final metadata = book.metadata;
  final authors = metadata.authors.map((author) => author.name).join(', ');
  final series = metadata.series;
  final number = series?.positionLabel ?? series?.position?.toString();
  return [
    metadata.title ?? '',
    authors,
    if (series != null) '${series.name} #${number ?? '?'}',
  ].join(' · ');
}
```

- `title`, `subtitle` e `sortTitle`; todos os títulos estão em `titles`.
- `authors` e `primaryAuthor`, como `EpubContributor` (`name`, `fileAs`, `roles`).
- `series`: a série principal, com as coleções do EPUB 3 e o `calibre:series` do Calibre reconciliados; `collections` traz todas.
- `language`, `publisher`, `date` e `isbn`.
- `descriptionText` é a sinopse em texto puro; `description` a guarda como foi escrita, com a marcação.
- O que não tem campo próprio fica em `meta`; `metaValue` o lê pelo nome da propriedade.

O que o pacote pode repetir é lista, nunca `null`; o que é único pode ser `null`.

## Capa

`book.cover` é só a referência da imagem da capa, resolvida na abertura do livro, sem ler a imagem. `readCover` lê os bytes e os confere pelo formato real da imagem:

<!-- snippet: metadata_and_shelf.dart#cover -->
```dart
Future<Widget?> coverOf(EpubBook book) async {
  try {
    final cover = await book.readCover();
    if (cover == null || !cover.isRaster) return null;
    return Image.memory(cover.bytes, fit: BoxFit.cover);
  } on BookFileUnavailableException {
    // The file could not be read now: do not save this as "no cover".
    return null;
  }
}
```

Capa ausente ou quebrada dá `null` e um diagnóstico `cover.*`, nunca uma exceção. Só dois casos lançam: `BookClosedException` depois do `close` e `BookFileUnavailableException` quando o arquivo do livro não pode mais ser lido. O segundo não quer dizer que o livro não tem capa: não o grave como "sem capa" e tente de novo depois. Se continuar falhando com o livro aberto, abra o livro de novo: um arquivo num cartão de memória removido e recolocado costuma precisar disso. `mediaType` vem dos bytes, `width` e `height` do cabeçalho da imagem (`null` em SVG), e `isRaster` é `false` em SVG, que o `Image.memory` não desenha.

## Estante

Para listar muitos livros, `EpubBook.readInfo` lê só o que a estante precisa (metadados, versão, renderização, direção e capa), sem o sumário e sem abrir o livro para leitura. Ele abre e fecha o arquivo, mesmo com erro. É Dart puro e o resultado pode ser enviado entre isolates, então dá para rodá-lo fora do isolate da interface:

<!-- snippet: metadata_and_shelf.dart#read-info -->
```dart
Future<EpubInfo> scan(String path) {
  return Isolate.run(() async {
    try {
      return await EpubBook.readInfo(path, withCover: true);
    } on BookFileUnavailableException {
      // The image could not be read: keep the metadata, look for it later.
      // If the whole file cannot be read, this throws too.
      return EpubBook.readInfo(path);
    }
  });
}
```

- Com `withCover: true`, `coverImage` traz os bytes da capa; sem ele, só a referência `cover`.
- Um livro com DRM não lança: `drmProtected` é `true`, os metadados vêm e a capa não é lida.
- As outras falhas lançam as mesmas `GalleyException` do `EpubBook.open`. Uma `BookFileUnavailableException` quer dizer que o arquivo sumiu ou não pode ser lido, não que o livro é ruim (veja [Diagnósticos e erros](diagnostics-and-errors.md)). Ela também é lançada quando os metadados foram lidos e só a capa não pôde ser. Para ficar com os metadados, capture-a e chame `readInfo(path)` sem `withCover`, como acima: o `coverImage` vem `null`, o que não quer dizer "sem capa". Isso não ajuda se o que falha é a página XHTML que leva à capa, porque o `readInfo(path)` também a lê.
- `EpubBook.readInfoFromBytes` faz o mesmo para um livro já em memória.

## Salvar em JSON

<!-- snippet: metadata_and_shelf.dart#json -->
```dart
String encodeInfo(EpubInfo info) => jsonEncode(info.toJson());

EpubInfo? decodeInfo(String saved) {
  try {
    final json = jsonDecode(saved);
    return json is Map<String, Object?> ? EpubInfo.fromJson(json) : null;
  } on FormatException {
    return null;
  }
}
```

- O JSON tem `v: 1` na raiz. Esse formato é estável: as próximas versões do Galley o leem (veja [Estabilidade da API](stability.md)). `fromJson(toJson(info))` é igual a `info`.
- `toJson` deixa de fora os bytes da capa (`coverImage`) e os `diagnostics`; guarde a imagem da capa no armazenamento do próprio app.
- `fromJson` lança `FormatException` para dados inválidos, versão ausente ou desconhecida e valor de enum desconhecido. É a única exceção documentada do pacote que não é uma `GalleyException` (veja [Diagnósticos e erros](diagnostics-and-errors.md)).
- `EpubMetadata` tem os mesmos `toJson` e `fromJson`.

## A chave do livro

Use `contentFingerprint` como chave da edição, por exemplo para uma posição de leitura salva ou um cache de layout. É uma string de 16 dígitos hexadecimais, disponível em `EpubInfo` (do `readInfo`) e em um `EpubBook` aberto.

<!-- snippet: metadata_and_shelf.dart#edition-key -->
```dart
Future<bool> isSameEdition(String path, String savedFingerprint) async {
  final info = await EpubBook.readInfo(path);
  return info.contentFingerprint == savedFingerprint;
}
```

- Compare a impressão salva com a do livro antes de restaurar uma posição. Se forem diferentes, o conteúdo mudou e a posição pode não apontar mais para o mesmo texto.
- Ela identifica o conteúdo, não o arquivo. Reempacotar o `.epub` (outra ordem ou compressão do zip) a mantém. Mudar qualquer recurso listado no manifest, ou o documento do pacote (mesmo só os metadados, o nome de um item ou a ordem do manifest), a muda. Arquivos fora do manifest são ignorados.
- Ela é calculada só a partir do diretório central do zip (o checksum e o tamanho do documento do pacote e de cada recurso do manifest, na ordem do manifest), sem ler nenhum byte do livro, então é barata. É estável entre versões do Galley, mas não é criptográfica e não é chave primária: não deduplica a estante, e dois livros diferentes só compartilham uma por colisão de checksum ou de hash.
- Em `EpubInfo` ela é opcional (`null`) apenas em resumos salvos como JSON antes de o campo existir; a chave é opcional no JSON v1, que não muda.
- `metadata.releaseIdentifier` é o identificador mais a data de modificação (`uid@dcterms:modified`) que o editor declara. Use-o para mostrar ou comparar a versão declarada pelo editor. É `null` quando falta uma das partes, e não entra no JSON.
- Se o app precisa de integridade do arquivo, calcule você mesmo um hash do `.epub` (por exemplo, o SHA-256 dos bytes).

Não use o `uniqueIdentifier` nem o ISBN como chave: os identificadores do Calibre mudam quando o livro é convertido, o mesmo identificador aparece em edições diferentes e alguns livros não têm nenhum.
