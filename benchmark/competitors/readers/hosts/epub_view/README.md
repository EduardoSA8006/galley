# epub_view

Host do `epub_view` 3.3.0 (widgets Flutter + flutter_html) no comparativo de leitores EPUB.
A casca (`lib/bench_shell.dart`) é a mesma de todos os hosts; só `lib/reader_page.dart` muda.

O leitor abre pelo arquivo (`launch.bookPath`) com `EpubDocument.openFile` e mostra o `EpubView`
com as opções padrão. O pacote só tem rolagem contínua: `mode: paginated` mostra a mesma vista
(`campaign.yaml` diz `paginated: false`).

## Restrição de dependência (registrada)

Fora da caixa o build falha: o `flutter_html` 3.0.0 usa `package:html/src/query_selector.dart`
(API privada) e o `html` 0.15.7 removeu `matches` de `src/query_selector.dart` (log em `builds/epub_view-default.log`).
O host declara `html: '>=0.15.5 <0.15.7'` direto no `pubspec.yaml`, dentro da faixa que
`flutter_html` (`^0.15.5`) e `epub_view` (`^0.15.4`) declaram; resolve para 0.15.6.
Sem `dependency_overrides`, fork ou patch. Os dois fatos (`outOfTheBox` e `constraints`)
entram em `builds/epub_view.json` via `build-notes.json`.
