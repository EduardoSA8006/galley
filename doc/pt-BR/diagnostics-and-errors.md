[English](../en/diagnostics-and-errors.md)

# Diagnósticos e erros

O Galley separa dois tipos de problema:

- **Erros** interrompem uma operação: abrir um arquivo que não é EPUB, ler um livro fechado. São lançados como `GalleyException`.
- **Diagnósticos** são problemas que o Galley contorna: uma tag malformada, uma propriedade de CSS sem suporte, uma imagem ilegível. O livro abre e é lido mesmo assim; cada problema vira um `Diagnostic`.

## Erros

`GalleyException` é o único tipo de exceção que o pacote lança, fora o caso do JSON abaixo e os erros de programação (como um deslocamento fora do intervalo). Os subtipos:

| Exceção | Quando |
|---|---|
| `BookFileUnavailableException` | O arquivo não existe ou não pode ser lido, na abertura ou depois, com o livro aberto. |
| `NotAnEpubException` | O arquivo foi lido e não é EPUB. |
| `DrmProtectedException` | O livro tem DRM; `algorithms` lista o que foi encontrado. |
| `MissingPackageDocumentException` | O livro não tem documento de pacote legível. |
| `ArchiveLimitExceededException` | O arquivo passa de um limite do `ZipLimits` (tamanho, número de entradas, taxa de compressão, tamanho do XHTML de um capítulo, número de nós da árvore de um capítulo). |
| `CorruptArchiveException` | O arquivo foi lido e o conteúdo está danificado. |
| `ResourceNotFoundException` | `book.resource` recebeu um caminho que não está no livro. |
| `BookClosedException` | O livro foi usado depois do `close`. |
| `WorkerFailedException` | O worker de layout falhou; `fatal` diz se o leitor ficou inutilizável ou se só um capítulo se perdeu. |
| `InvalidPositionException` | A posição não existe no livro. |

`EpubBook.open`, `EpubBook.fromBytes` e `EpubBook.readInfo` lançam:

<!-- snippet: diagnostics_and_errors.dart#open-errors -->
```dart
Future<EpubBook?> openOrExplain(
  String path,
  void Function(String message) showError,
) async {
  try {
    return await EpubBook.open(path);
  } on GalleyException catch (error) {
    showError(switch (error) {
      BookFileUnavailableException() => 'The file could not be read.',
      NotAnEpubException() => 'This file is not an EPUB.',
      DrmProtectedException() => 'This book is DRM-protected.',
      _ => 'This book could not be opened.',
    });
    return null;
  }
}
```

`BookFileUnavailableException` não diz nada sobre o conteúdo: o arquivo pode ser um EPUB válido que mudou de lugar ou ao qual o app não tem acesso. Ofereça localizar o arquivo de novo, em vez de remover o livro. `path` é o caminho passado ao `open`, e `cause` é o erro original, em geral do `dart:io`: um `PathNotFoundException` quando o arquivo não existe, um `PathAccessException` quando o acesso foi negado. O `EpubBook.fromBytes` nunca a lança. O worker de layout abre o arquivo de novo; por isso, um arquivo que some entre o `EpubBook.open` e o `controller.open` chega como o `error` do `ReaderFailed`. Se ele some depois e o worker não consegue ser recriado, o `error` é uma `WorkerFailedException`, sem o motivo.

Antes da 0.3.0, um arquivo inexistente ou que não podia ser aberto era `NotAnEpubException`, e uma leitura que falhava com o arquivo já aberto, mesmo durante o `EpubBook.open` ou o `EpubBook.readInfo`, era `CorruptArchiveException`. O código que captura esses tipos nesses casos precisa tratar também `BookFileUnavailableException`.

`GalleyException` é `sealed` e pode ganhar subtipos numa versão menor; o ramo `_` acima os cobre (veja [Estabilidade da API](stability.md)).

Depois que o livro está num `GalleyController`, a maioria das falhas não é mais lançada:

- `controller.open` nunca lança; a falha chega no estado como `ReaderFailed` (veja [Leitura](reading.md)).
- A busca entrega os erros ao `onError` de `results` e ao `done` (veja [Busca](search.md)).
- `sentencesFrom` e `next` lançam, como descrito em [Leitura em voz alta](text-to-speech.md).

### Um capítulo que o worker não aguenta

O layout roda num isolate worker, que o Galley supervisiona. Cada pedido ao worker tem um prazo que conta desde o envio: 15 s, mais 4 s por MiB do XHTML do capítulo (no máximo 90 s; quatro vezes mais em builds de depuração). O prazo para enquanto o app não está em primeiro plano e recomeça do zero, por inteiro, quando ele volta.

- Um capítulo cujo pedido trava além do prazo, ou derruba o worker, é tentado de novo uma vez num worker novo. Se falhar outra vez, o capítulo fica indisponível pelo resto da sessão: os pedidos dele falham com `WorkerFailedException(fatal: false)`, o leitor segue `ReaderReady` e o resto do livro continua funcionando. A leitura em voz alta, a busca e as estatísticas pulam o capítulo (veja [Leitura em voz alta](text-to-speech.md)). Abrir o livro de novo recomeça.
- Um capítulo acima de `ZipLimits.maxContentDocumentSize` (64 MiB) ou `ZipLimits.maxDocumentNodes` (4.000.000) falha com `ArchiveLimitExceededException` e fica indisponível na hora, sem derrubar o worker.

Diagnósticos relacionados:

| Código | Gravidade | Quando |
|---|---|---|
| `reader.workerTimedOut` | warning | Um pedido passou do prazo; a mensagem diz o capítulo e o tipo do pedido. O worker é recriado em seguida. |
| `reader.workerRestarted` | warning | Um worker novo está de pé depois que o anterior caiu. Sai quando o worker novo nasce, não quando o antigo falha; com o app em segundo plano, espera a volta. |
| `reader.workerFailed` | error | O leitor desistiu (`ReaderFailed`): veja abaixo. |

O `reader.workerFailed` só sai em dois casos: o worker caiu pela quinta vez sem capítulo a culpar (ocioso, num pedido sem capítulo ou quando um worker novo não nasce; as quatro primeiras são toleradas, com esperas de 0, 250 ms, 1 s e 2 s antes de cada recriação), ou 12 capítulos ficaram indisponíveis na mesma sessão, o que marca o livro como corrompido. Falta de memória segue derrubando o app inteiro.

### Capítulos mostrados como aviso

Quando o documento de um capítulo não pode ser carregado (um dos dois casos acima, ou um recurso do livro que falta ou não pode ser lido), o leitor mostra um aviso no lugar dele (veja [Leitura](reading.md#capítulos-que-não-abrem)) e reporta `layout.chapterUnavailable` (warning), com `location` `spine[n]`. Esse diagnóstico é o sinal para o app. Ele também sai quando só as fontes ou as imagens de um capítulo não podem ser lidas; esse capítulo segue com 0 páginas e sem aviso.

## JSON

`EpubInfo.fromJson` e `EpubMetadata.fromJson` lançam `FormatException` para dados inválidos: a única exceção documentada à regra acima (veja [Metadados e estante](metadata-and-shelf.md)). `DocumentPosition.fromJson` lança `InvalidPositionException`. O próprio `jsonDecode` lança `FormatException` com texto quebrado.

## Diagnósticos

Um `Diagnostic` tem uma gravidade (`severity`: `info`, `warning` ou `error`), um código (`code`), uma mensagem (`message`) e, quando há, um local (`location`, um caminho dentro do livro). Compare pelo `code`, com as constantes de `DiagnosticCodes`; a `message` é feita para pessoas.

### Os diagnósticos do livro

Os problemas encontrados ao abrir o livro e ler os arquivos dele se acumulam em `book.diagnostics`:

<!-- snippet: diagnostics_and_errors.dart#book -->
```dart
for (final diagnostic in book.diagnostics) {
  debugPrint('${diagnostic.severity.name} ${diagnostic.code}');
}
```

Para recebê-los na hora em que acontecem, passe um `DiagnosticSink` ao `EpubBook.open` (ou `fromBytes`, `readInfo`) em `diagnostics`. `EpubInfo.diagnostics` traz os que o `readInfo` encontrou.

### Os diagnósticos do leitor

Os problemas encontrados ao paginar e mostrar o livro (documentos, CSS, imagens, fontes, preferências, posições salvas) vão para o sink passado ao `GalleyController`. Sem sink, são descartados.

<!-- snippet: diagnostics_and_errors.dart#sink -->
```dart
final diagnostics = CollectingDiagnosticSink();
final controller = GalleyController(diagnostics: diagnostics);
diagnostics.stream
    .where((diagnostic) => diagnostic.severity == DiagnosticSeverity.error)
    .listen((diagnostic) => debugPrint('$diagnostic'));
```

- `CollectingDiagnosticSink` os guarda em `diagnostics` e também os emite em `stream`.
- No máximo 20 diagnósticos por código chegam ao sink; o resto vira um resumo só, enviado no `dispose` ou no próximo `open`.
- Um sink que lança não derruba o leitor.

Um sink próprio implementa `report`:

<!-- snippet: diagnostics_and_errors.dart#custom-sink -->
```dart
class PositionMismatchSink implements DiagnosticSink {
  PositionMismatchSink(this.onMismatch);

  final VoidCallback onMismatch;

  @override
  void report(Diagnostic diagnostic) {
    if (diagnostic.code == DiagnosticCodes.readerPositionMismatch) {
      onMismatch();
    }
  }
}
```

Códigos novos podem surgir em qualquer versão; os existentes mantêm o nome e o valor (veja [Estabilidade da API](stability.md)).

## Avisos de terceiros

O Galley embute padrões de hifenização, dados do Unicode e regras de renderização do padrão HTML, cada um com a própria licença. Quando o app cria o primeiro `GalleyController`, esses avisos são registrados no `LicenseRegistry` do Flutter, uma vez, e aparecem no `showLicensePage`. Um app que usa só o `EpubBook`, sem controller, não registra nada: os avisos estão no arquivo [`NOTICE`](../../NOTICE) do pacote.
