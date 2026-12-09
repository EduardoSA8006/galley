[English](../en/diagnostics-and-errors.md)

# Diagnósticos e erros

O Galley separa dois tipos de problema:

- **Erros** interrompem uma operação: abrir um arquivo que não é EPUB, ler um livro fechado. São lançados como `GalleyException`.
- **Diagnósticos** são problemas que o Galley contorna: uma tag malformada, uma propriedade de CSS sem suporte, uma imagem ilegível. O livro abre e é lido mesmo assim; cada problema vira um `Diagnostic`.

## Erros

`GalleyException` é o único tipo de exceção que o pacote lança, fora o caso do JSON abaixo e os erros de programação (como um deslocamento fora do intervalo). Os subtipos:

| Exceção | Quando |
|---|---|
| `NotAnEpubException` | O arquivo não existe, não pode ser lido ou não é EPUB. |
| `DrmProtectedException` | O livro tem DRM; `algorithms` lista o que foi encontrado. |
| `MissingPackageDocumentException` | O livro não tem documento de pacote legível. |
| `ArchiveLimitExceededException` | O arquivo passa de um limite do `ZipLimits` (tamanho, número de entradas, taxa de compressão). |
| `CorruptArchiveException` | Qualquer outra falha na leitura do arquivo. |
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
      NotAnEpubException() => 'This file is not an EPUB.',
      DrmProtectedException() => 'This book is DRM-protected.',
      _ => 'This book could not be opened.',
    });
    return null;
  }
}
```

`GalleyException` é `sealed` e pode ganhar subtipos numa versão menor; o ramo `_` acima os cobre (veja [Estabilidade da API](stability.md)).

Depois que o livro está num `GalleyController`, a maioria das falhas não é mais lançada:

- `controller.open` nunca lança; a falha chega no estado como `ReaderFailed` (veja [Leitura](reading.md)).
- A busca entrega os erros ao `onError` de `results` e ao `done` (veja [Busca](search.md)).
- `sentencesFrom` e `next` lançam, como descrito em [Leitura em voz alta](text-to-speech.md).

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
