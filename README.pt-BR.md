<p align="center">
  <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/logo/galley-logo.svg" alt="Galley" width="160">
  <br><a href="https://github.com/EduardoSA8006/galley/blob/main/README.md">English</a>
  <br><br><a href="https://pub.dev/packages/galley"><img alt="Versão no pub.dev" src="https://img.shields.io/pub/v/galley.svg"></a> <a href="https://pub.dev/packages/galley/score"><img alt="Pontuação no pub" src="https://img.shields.io/pub/points/galley"></a> <a href="https://github.com/EduardoSA8006/galley/actions/workflows/ci.yml"><img alt="Status do CI" src="https://github.com/EduardoSA8006/galley/actions/workflows/ci.yml/badge.svg?branch=main"></a> <a href="https://github.com/EduardoSA8006/galley/blob/main/LICENSE"><img alt="Licença: BSD-3-Clause" src="https://img.shields.io/badge/license-BSD--3--Clause-blue.svg"></a> <a href="https://pub.dev/packages/galley"><img alt="Plataformas suportadas" src="https://img.shields.io/badge/platforms-android%20%7C%20ios%20%7C%20linux%20%7C%20macos%20%7C%20windows-informational"></a>
</p>

# Galley

Leitor de EPUB nativo para Flutter, sem WebView.

O Galley faz o layout e pinta os livros por conta própria, em Dart puro, direto no canvas do Flutter, e lida com muitos idiomas e escritas: hifenização embutida, texto e páginas da direita para a esquerda, CJK e ruby.

<p align="center"><img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/arabic-rtl.webp" alt="Texto em árabe diagramado da direita para a esquerda, com o título e três parágrafos" width="200"> <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/cjk-ruby.webp" alt="Texto em japonês com ruby (furigana) sobre os kanji, na abertura de Eu sou um gato" width="200"><br><img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/highlights.webp" alt="Texto em inglês com linhas hifenizadas, um trecho destacado e outro sublinhado" width="200"> <img src="https://raw.githubusercontent.com/EduardoSA8006/galley/main/doc/screenshots/dark-theme.webp" alt="A mesma página em inglês num tema escuro, justificada e hifenizada" width="200"></p>

## Recursos

- EPUB 2 e EPUB 3: livros malformados abrem sempre que possível, com os problemas relatados como diagnósticos.
- Motor de CSS, layout e paginação próprios: página única, página dupla e rolagem contínua.
- Preferências do leitor: temas, fontes do app, tamanho, espaçamento, alinhamento e margens, aplicados sem perder a posição.
- Seleção, destaques, notas de rodapé no estilo do próprio livro e tratamento de links.
- Busca no livro inteiro em segundo plano, ignorando caixa e acentos.
- Frases em ordem de leitura para leitura em voz alta, com a página acompanhando a voz.
- Metadados tipados e capas, além de um `readInfo` para estantes, com formato JSON estável: cerca de @@MEDIR@@ ms por livro pequeno já na memória (300 livros em @@MEDIR@@ ms num runner do GitHub Actions).
- Posições de leitura que se salvam em JSON e se restauram depois.

## Começo rápido

```sh
flutter pub add galley
```

<!-- snippet: quick_start.dart#quick-start -->
```dart
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

class BookReader extends StatefulWidget {
  const BookReader({super.key, required this.path});
  final String path;

  @override
  State<BookReader> createState() => _BookReaderState();
}

class _BookReaderState extends State<BookReader> {
  final _controller = GalleyController();
  late final Future<EpubBook> _book = EpubBook.open(widget.path)
    ..then((book) {
      if (mounted) _controller.open(book);
    }, onError: (_) {});

  @override
  void dispose() {
    _controller.dispose();
    _book.then((book) => book.close(), onError: (_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _book,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final Object error) => Center(child: Text('$error')),
      AsyncSnapshot(hasData: true) => GalleyReader(controller: _controller),
      _ => const Center(child: Text('Opening…')),
    },
  );
}
```

## Plataformas

Android, iOS, Linux, macOS e Windows. Web não é suportada. O Galley lê livros que refluem: EPUBs de layout fixo (pre-paginated) refluem como texto, livros com DRM não abrem (`DrmProtectedException`), scripts não rodam, áudio e vídeo não tocam e MathML não é diagramado como fórmula.

## Estado

Beta (0.x): mudanças incompatíveis só ao subir de versão menor (0.3 → 0.4), sempre listadas no changelog. Só a 0.3.x recebe correções; uma 0.2.6 só sairia para algo grave. Vem da 0.2? Veja [Da 0.2 para a 0.3](https://galley.dudualves.com/docs/pt-BR/migrating-to-0-3/) e a [política de estabilidade](https://galley.dudualves.com/docs/pt-BR/stability/).

## Links

- Documentação: [guias](https://galley.dudualves.com/docs/pt-BR/) (também [no GitHub](https://github.com/EduardoSA8006/galley/blob/main/doc/pt-BR/README.md))
- [Referência da API](https://pub.dev/documentation/galley/latest/)
- [Site](https://galley.dudualves.com)
- [App de exemplo](https://github.com/EduardoSA8006/galley/tree/main/example)
- [Como contribuir](https://github.com/EduardoSA8006/galley/blob/main/CONTRIBUTING.md)

## Licença

BSD-3-Clause, veja a [LICENSE](https://github.com/EduardoSA8006/galley/blob/main/LICENSE). O Galley inclui material de terceiros (padrões de hifenização, dados do Unicode, regras de renderização do WHATWG) sob as licenças deles, listadas no [NOTICE](https://github.com/EduardoSA8006/galley/blob/main/NOTICE). Assim que o app cria um `GalleyController`, esses avisos também aparecem no `showLicensePage` do Flutter.
