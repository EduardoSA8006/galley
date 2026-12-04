# flutter_epub_viewer

Host do `flutter_epub_viewer` 2.2.1 (WebView `flutter_inappwebview` + epub.js) no comparativo de leitores EPUB.
A casca (`lib/bench_shell.dart`) é a mesma de todos os hosts; só `lib/reader_page.dart` muda.

O leitor abre pelo arquivo (`EpubSource.fromFile(launch.bookPath)`) com o `EpubController` exigido pela 2.x (criado e não usado);
o modo vem de `EpubDisplaySettings(flow: ...)` (paginado ou rolado) e o resto fica no padrão do pacote.
