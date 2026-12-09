<p align="center">
  <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/logo/galley-logo.svg" alt="Galley" width="200">
</p>

<h1 align="center">Galley</h1>

<p align="center">
  Renderizador de EPUB nativo para Flutter: Dart puro, sem WebView.
</p>

---

O Galley abre e renderiza livros EPUB 2 e 3 com um motor próprio de estilo e layout que pinta direto no `Canvas` do Flutter. O objetivo é ser mais rápido, mais leve e mais compatível que os leitores baseados em WebView, e dar ao app uma camada simples para aplicar as preferências do leitor (fonte, tamanho, cores, alinhamento, margens).

**Plataformas:** Android, iOS, Linux, macOS e Windows.

## Estado

> Em desenvolvimento inicial. Ainda não publicado no pub.dev.

| Subprojeto | Estado |
|---|---|
| 1. Fundação + Container (zip próprio, OPF, spine, navegação, fontes ofuscadas, DRM) | ✅ concluído |
| 2. Benchmark e corpus | ✅ concluído |
| 3. Documento (XHTML → árvore própria) | ✅ concluído |
| 4. Estilo (motor CSS + preferências do leitor) | ✅ concluído |
| 5. Layout e paginação | ✅ concluído |
| 6. Render e API pública (widget, controller) | ✅ concluído |
| 7. Recursos de leitura (seleção, marcações, notas, busca, TTS) | ✅ concluído |
| 8. Casos difíceis (layout fixo, texto vertical) | planejado |

A arquitetura e as decisões estão em [`docs/superpowers/specs/`](docs/superpowers/specs/); o que ficou de fora de propósito está em [`docs/PENDENCIAS.md`](docs/PENDENCIAS.md).

## Uso

### O leitor

```dart
import 'package:galley/galley.dart';

final book = await EpubBook.open('/caminho/livro.epub');

final controller = GalleyController(
  layout: const GalleyLayout(
    mode: ReadingMode.singlePage, // ou .spread, ou .scroll (rolagem contínua)
    margins: PageInsets.all(24),
  ),
  preferences: const ReaderPreferences(fontSize: Preference(1.2)),
  diagnostics: CollectingDiagnosticSink(), // opcional
);

// No widget: o leitor mede o espaço que recebe e informa ao controller.
GalleyReader(
  controller: controller,
  transition: PageTransitions.slide, // .fade, .none ou do app
  edgeTaps: const EdgeTapZones(fraction: 0.28), // null = desligado
);

await controller.open(book, at: savedPosition); // posição salva, ou o início
controller.next();
controller.previous();
controller.goTo(position);
controller.goToTocEntry(entry);
controller.goToSpine(2);

controller.preferences = newPreferences; // repagina mantendo a posição
controller.layout = newLayout;

// Ao sair: o controller libera o estado do leitor; o livro é do app.
controller.dispose();
await book.close();
```

O `GalleyController` é um `ValueListenable<ReaderState>`: `page` (base 1) e `estimatedTotalPages` (estimado até `layoutComplete`), `position` (o início da vista visível), `chapter`, `progress` (0 a 1), `pagesLeftInChapter`, `isFirstPage` e `isLastPage`. O fluxo `events` traz `PageChanged` (com a origem: gesto, programa, acessibilidade, restauração ou fala, `speech`, quando o `showSpoken` vira a página) e `ReaderInteraction`. Falhas de abertura chegam como `ReaderFailed` com uma `GalleyException`; o que se recupera vira diagnóstico.

Salvar e restaurar a posição de leitura:

```dart
final json = jsonEncode(controller.value.position!.toJson());
// ... depois:
final position = DocumentPosition.fromJson(jsonDecode(json));
await controller.open(book, at: position);
```

**Fontes do app:** o Galley mede e pinta com o motor de texto do Flutter. Uma família registrada pelo app (Google Fonts, `FontLoader`, assets do `pubspec`) funciona pelo nome, sem API nova: use o nome da família nas preferências (`fontFamily`) ou em `GalleyLayout.fallbackFamilies`.

### Seleção, destaques e notas

```dart
// Seleção: long-press numa palavra, alças e travessia de páginas são do
// Galley (`GalleyReader(enableSelection: false)` desliga os gestos).
ValueListenableBuilder<ReaderSelection?>(
  valueListenable: controller.selection,
  builder: (context, selection, _) => selection == null || selection.isAdjusting
      ? const SizedBox.shrink()
      // `anchorRect` está nas coordenadas da área do `GalleyReader`:
      // ponha o menu num `Stack` junto com ele.
      : MeuMenu(at: selection.anchorRect, text: selection.text), // do app
);
controller.select(start, end); // seleção programática
controller.clearSelection();

// Destaques: o app guarda a lista (posições + o texto, para conferir) e
// entrega a lista inteira; o Galley pinta e diz quando um é tocado.
controller.highlights = [
  Highlight(
    id: 'h1',
    start: selection.start,
    end: selection.end,
    style: const HighlightStyle.background(0x66FFEB3B), // ou .underline
  ),
];
// Conferir um destaque salvo contra o texto do livro (outra edição?):
final trecho = await controller.textBetween(salvo.start, salvo.end);

// Toques em destaques, links e chamadas de nota chegam como eventos.
controller.events.listen((event) {
  switch (event) {
    case HighlightTapped(:final ids, :final anchorRect):
      // a mais recente primeiro
    case NoteTapped(:final note):
      // o conteúdo da nota no estilo do livro, na largura que o app der
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => SingleChildScrollView(
          child: GalleyNoteView(controller: controller, note: note),
        ),
      );
      // "ir para a nota": controller.goTo(note.target)
    case InternalLinkTapped(:final target):
      controller.goTo(target); // o app decide se salta
    case ExternalLinkTapped(:final uri):
      // abrir no navegador, se o app quiser
    case _:
  }
});
```

As notas de rodapé são reconhecidas pela marcação semântica (`epub:type="noteref"`/`footnote`, `role="doc-noteref"`/`doc-footnote`) ou, no EPUB 2 sem marcação, por uma heurística (chamada curta em sobrescrito ou com link de volta); `note.detection` diz qual. Uma nota de rodapé semântica referida no mesmo arquivo sai do fluxo do texto e só aparece no `GalleyNoteView`. Links e notas também são nós de semântica para o leitor de tela.

`controller.positionAt(ponto)` e `controller.rectsFor(início, fim)` convertem entre pontos da área do leitor e posições do livro (estáveis). Só os ganchos `PageOverlay` e `PageGeometry` (camadas próprias por página) seguem `@experimental` e podem mudar.

### Busca e leitura em voz alta

```dart
// Busca no livro inteiro, em segundo plano no worker (ignora caixa e
// acentos por padrão: "acao" acha "ação"). Os resultados chegam em ordem
// do livro; `done` traz o resumo (`total`, `truncated`, `cancelled`).
final busca = controller.search(
  'leitura',
  options: const SearchOptions(highlightAll: true), // pinta os demais, mais fracos
);
busca.results.listen(
  (SearchHit hit) {
    // hit.excerpt, hit.matchStart/matchEnd (no trecho), hit.chapter
  },
  // Só uma falha do worker chega aqui; com o leitor fechado no meio da
  // busca, `results` fecha sem erro e `done` falha com
  // BookClosedException.
  onError: (Object erro) {},
);
// busca.progress é um ValueListenable (capítulos varridos, achados, teto);
// busca.cancel() para; uma busca nova cancela a anterior.
await controller.showSearchHit(hit); // destaca e vai até o resultado
controller.clearSearchHighlight();

// TTS: o Galley entrega as frases em ordem de leitura, a partir de uma
// posição (início da palavra), pulando chamadas e corpos de nota e ruby;
// a VOZ é do app (por exemplo, `flutter_tts`). `next()` dá null no fim do
// livro.
final posicao = controller.value.position!; // o início da página na tela
final frases = await controller.sentencesFrom(posicao);
for (var s = await frases.next(); s != null; s = await frases.next()) {
  // Destaca e acompanha: se a frase sai da tela, vira a página (um
  // PageChanged com origem PageChangeOrigin.speech).
  await controller.showSpoken(s.start, s.end);
  await minhaVoz.falar(s.text, idioma: s.language); // do app
}
controller.clearSpoken();
await frases.dispose();
```

As cores do resultado de busca e da frase falada são derivadas do tema; `ReaderTheme(searchHighlight: ..., speechHighlight: ...)` as sobrescreve (ARGB), e trocá-las só repinta as camadas, sem repaginar. O `example/` tem a busca e a leitura em voz alta funcionando com `flutter_tts`.

### Só o container

```dart
import 'package:galley/galley.dart';

final book = await EpubBook.open('/caminho/livro.epub');
print(book.metadata.title);
for (final item in book.spine.items) {
  final xhtml = await book.resourceText(item.item.path);
  // ...
}
for (final d in book.diagnostics) {
  print('${d.severity.name} ${d.code}: ${d.message}');
}
await book.close();
```

Livros malformados abrem sempre que possível; problemas recuperáveis aparecem em `diagnostics`. Só falhas que impedem a abertura lançam uma `GalleyException` (por exemplo `NotAnEpubException`, `DrmProtectedException`).

#### Metadados do livro

`book.metadata` traz o modelo tipado do OPF, com conveniências já resolvidas (ordem, normalização e fallback entre EPUB 2 e 3):

```dart
final m = book.metadata;
print(m.title); // texto do primeiro título; `m.subtitle` é o subtítulo
print(m.authors.map((a) => a.name).join(', '));
final serie = m.series; // EpubSeries? (EPUB 3 e Calibre reconciliados)
if (serie != null) print('${serie.name} #${serie.positionLabel ?? serie.position}');
print(m.descriptionText); // sinopse em texto puro; `m.description` é o cru
```

A capa vem em duas formas. `book.cover` é só a referência (síncrona, resolvida na abertura sem ler imagem); os bytes, validados pelo formato real, vêm sob demanda:

```dart
final capa = await book.readCover(); // EpubCoverImage? (null com diagnóstico `cover.*`)
if (capa != null) {
  print('${capa.mediaType} ${capa.width}x${capa.height} via ${capa.cover.source.name}');
  // capa.bytes -> Image.memory(...)
}
```

Para a estante, `EpubBook.readInfo` lê só o necessário (sem sumário, sem montar o livro) e tolera DRM (`drmProtected: true`, sem capa). Como é Dart puro e o resultado é enviável, roda fora do isolate raiz:

```dart
import 'dart:isolate';

final info = await Isolate.run(
  () => EpubBook.readInfo(caminho, withCover: true),
);
print('${info.metadata.title} (${info.version.name}, drm: ${info.drmProtected})'); // "Título (epub3, drm: false)"

// Persistência: o JSON leva `v: 1`, só campos crus e a referência da capa.
final json = info.toJson();
final volta = EpubInfo.fromJson(json); // volta == info
```

- `toJson` não inclui os bytes da capa (`coverImage`) nem os `diagnostics`: guarde a imagem à parte, no armazenamento do app.
- `fromJson` lança `FormatException` para JSON inválido, versão (`v`) ausente ou fora do intervalo e valor de enum desconhecido; é a única exceção do pacote que não é uma `GalleyException`.
- **Chave do livro no banco:** use o hash do arquivo, calculado pelo app. `uniqueIdentifier` e ISBN não servem (UUIDs do Calibre mudam e identificadores se repetem entre edições).
- `EpubBook.readInfoFromBytes(bytes)` é o equivalente para EPUB já em memória.

## Desempenho

A meta é que o motor gaste no máximo 4 ms de trabalho por quadro: o layout
roda em fatias que cabem nesse orçamento e o capítulo é processado num isolate
(worker). Os números (abertura, jank de viradas e rolagem, troca de tema,
recepção de capítulos e RSS) estão em
[`benchmark/README.md`](benchmark/README.md), junto com o checklist de
aparelho físico, que ainda não foi preenchido.

**Apps Linux:** o embedder GTK do Flutter roda a UI na thread de plataforma por
padrão, e o desenho da janela custa de 8 a 95 ms por quadro. Isso aparece como
jank em qualquer app, não é do Galley. No `linux/runner/my_application.cc` do
app, peça uma thread de UI própria:

```c
fl_dart_project_set_ui_thread_policy(
    project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);
```

O benchmark já usa isso (`benchmark/flutter_layout/linux/runner/my_application.cc`).

## Benchmarks

Gates de desempenho no CI (instruções e tempo, contra a `main`), comparação com
outros parsers de EPUB, teto de tamanho no APK Android (2 MiB; com o leitor
completo o delta é de 2,44 MiB no SP6, de 2,94 MiB com a seleção e as notas
da 7a e de 3,00 MiB com a busca e as frases da 7b, mantido por ora, com
investigação a fundo depois; ver
[`docs/PENDENCIAS.md`](docs/PENDENCIAS.md)) e registro
local: veja [`benchmark/README.md`](benchmark/README.md).

## Licença

BSD-3-Clause. Veja [LICENSE](LICENSE).
