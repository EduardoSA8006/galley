# galley_example

Leitor de EPUB de referência feito **só com a API pública** do Galley
(`package:galley/galley.dart`), com Riverpod 3 e go_router. Serve de guia para
quem integra o pacote.

## O que mostra

- **Biblioteca** (`/`): lista o EPUB embutido em `assets/sample.epub`.
- **Leitor** (`/reader`): `GalleyReader` com viradas por toque nas bordas
  (`EdgeTapZones`), barras que somem após 3 s e voltam com toque no centro,
  sumário com recuo (`goToTocEntry`), indicador "página ~N de ~T"
  (`pageIsEstimate`) e faixa de `isRepaginating`.
- **Preferências**: modo (página, duas páginas, rolagem), tema (claro, sépia,
  escuro, personalizado), fonte, alinhamento, tamanho, entrelinha, letras,
  parágrafo e margem.
- **Seleção e destaques**: long-press seleciona; o menu flutuante (acima do
  `anchorRect`, escondido com `isAdjusting`) oferece Copiar, quatro cores de
  fundo e sublinhado. Os destaques vivem em `highlightsProvider` (em memória)
  e vão para `controller.highlights`; tocar num destaque (`HighlightTapped`)
  abre uma folha com "Remover".
- **Notas e links**: `NoteTapped` abre uma folha com o `GalleyNoteView` e
  "Ir para a nota" (`goTo(note.target)`); o toque fora de link não chega ao
  app, então quem fecha o balão é a barreira da folha. `InternalLinkTapped`
  salta com `goTo`; `ExternalLinkTapped` mostra a URL num `SnackBar`.
- **Busca**: o botão "Buscar" da barra abre uma folha com campo, progresso e
  a lista de resultados (capítulo e trecho com o achado em negrito, aviso
  quando há mais de 1.000). Tocar num resultado vai até ele e o destaca.
- **Ler em voz alta**: o botão "Ler em voz alta"/"Parar" fala o livro frase a
  frase com `flutter_tts` (só no app de exemplo; o Galley não depende dele),
  a partir da palavra do início da seleção ou da página. A página acompanha
  a fala e a palavra falada é destacada. Sem motor de voz (Linux) o botão some.
- **Posição salva** por livro (`DocumentPosition.toJson`/`fromJson`), em
  memória, atualizada a cada `PageChanged`.

## Estrutura (feature-first + MVVM)

```
lib/
  app/                       app.dart, router.dart (go_router)
  features/
    library/presentation/    biblioteca
    reader/
      data/                  BookRepository (o EPUB dos assets), FlutterTtsEngine
      domain/                ReaderSettings -> ReaderPreferences + GalleyLayout,
                             SpeechEngine (contrato do motor de voz)
      presentation/          providers (view models), página, barras, painéis
```

O `GalleyController` é criado por um provedor `autoDispose` e descartado com
ele (`ref.onDispose`); o `EpubBook` pertence ao app e é fechado pelo
`bookProvider`. O `GalleyLayout` não tem `copyWith`: o app guarda os valores
brutos em `ReaderSettings` e constrói preferências e layout novos a cada
mudança.

## Rodando

```
flutter run -d linux            # ou outro dispositivo
flutter test                    # testes de widget
flutter test integration_test/app_test.dart -d linux
```

O livro de exemplo (com uma nota de rodapé e um link externo no capítulo 1) é gerado por `dart run tool/make_sample_epub.dart`.
