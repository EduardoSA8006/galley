# flutter_readium

Host do `flutter_readium` 0.10.2 (Readium kotlin-toolkit no Android) no comparativo de leitores EPUB.
A casca (`lib/bench_shell.dart`) é a mesma de todos os hosts; só `lib/reader_page.dart` muda.

O leitor abre pelo arquivo (`launch.bookPath`) com `openPublication` e mostra o `ReadiumReaderWidget`;
o modo vem de `EPUBPreferences(scroll: ...)`, passado como preferência padrão antes de o widget nativo ser criado.
