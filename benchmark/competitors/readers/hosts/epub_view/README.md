# epub_view

Host do `epub_view` 3.3.0 (widgets Flutter + flutter_html) no comparativo de leitores EPUB.
A casca (`lib/bench_shell.dart`) é a mesma de todos os hosts; só `lib/reader_page.dart` muda.

O leitor abre pelo arquivo (`launch.bookPath`) com `EpubDocument.openFile` e mostra o `EpubView`
com as opções padrão. O pacote só tem rolagem contínua: `mode: paginated` mostra a mesma vista
(`campaign.yaml` diz `paginated: false`).
