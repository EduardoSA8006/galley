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
| 6. Render e API pública (widget, controller) | planejado |
| 7. Recursos de leitura (seleção, CFI, busca, TTS) | planejado |
| 8. Casos difíceis (layout fixo, texto vertical) | planejado |

A arquitetura e as decisões estão em [`docs/superpowers/specs/`](docs/superpowers/specs/); o que ficou de fora de propósito está em [`docs/PENDENCIAS.md`](docs/PENDENCIAS.md).

## Uso

### O leitor

```dart
import 'package:galley/galley.dart';

final book = await EpubBook.open('/caminho/livro.epub');

final controller = GalleyController(
  layout: const GalleyLayout(
    mode: ReadingMode.singlePage, // ou spread, ou rolagem contínua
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
```

O `GalleyController` é um `ValueListenable<ReaderState>`: `page` (base 1) e `estimatedTotalPages` (estimado até `layoutComplete`), `position` (o início da vista visível), `chapter`, `progress` (0 a 1), `pagesLeftInChapter`, `isFirstPage` e `isLastPage`. O fluxo `events` traz `PageChanged` (com a origem: gesto, programa, acessibilidade ou restauração) e `ReaderInteraction`. Falhas de abertura chegam como `ReaderFailed` com uma `GalleyException`; o que se recupera vira diagnóstico.

Salvar e restaurar a posição de leitura:

```dart
final json = jsonEncode(controller.value.position!.toJson());
// ... depois:
final position = DocumentPosition.fromJson(jsonDecode(json));
await controller.open(book, at: position);
```

**Fontes do app:** o Galley mede e pinta com o motor de texto do Flutter. Uma família registrada pelo app (Google Fonts, `FontLoader`, assets do `pubspec`) funciona pelo nome, sem API nova: use o nome da família nas preferências (`fontFamily`) ou em `GalleyLayout.fallbackFamilies`.

Os ganchos `PageOverlay` e `PageGeometry` (camadas por página, base do SP7) são `@experimental` e podem mudar.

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

## Benchmarks

Gates de desempenho no CI (instruções e tempo, contra a `main`), comparação com
outros parsers de EPUB, teto de 2 MiB de tamanho no APK Android e registro
local: veja [`benchmark/README.md`](benchmark/README.md).

## Licença

BSD-3-Clause. Veja [LICENSE](LICENSE).
