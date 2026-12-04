# baseline

Host de referência do comparativo de leitores EPUB: a casca comum (`lib/bench_shell.dart`) sem leitor.
O `reader_page.dart` só oferece os modos `blank` e `delay` (calibração de 500 ms).

A rota do leitor não aplica `SafeArea`: cada leitor trata os insets como quiser (a ROI da medição exclui a barra de status).
