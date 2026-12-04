# cosmos_epub

Host do `cosmos_epub` 1.0.1 (widgets Flutter, paginação própria, page flip 3D) no comparativo de leitores EPUB.
A casca (`lib/bench_shell.dart`) é a mesma de todos os hosts; só `lib/reader_page.dart` muda.

O leitor abre pelo arquivo (`launch.bookPath`): `await CosmosEpub.initialize()` e
`CosmosEpub.openLocalBook(localPath: ..., bookId: 'bench')` com os demais parâmetros nos padrões
(tema, fonte e tamanho padrão; sem controlador de página programático: a virada é por gesto).

Observações para a campanha:
- A abertura entra na medição: `initialize()` (get_storage + Isar) roda dentro do fluxo de abertura.
- O pacote empurra a própria rota (`MaterialPageRoute`, com a transição padrão do Android); não há como zerá-la sem mexer no pacote.
- O progresso persiste por `bookId` (`campaign.yaml`: `persistsPosition: true`): o driver precisa limpar os dados do app entre execuções para abrir na posição inicial.

## Restrição de dependência (registrada)

Fora da caixa o build falha: o código gerado do pacote (`book_progress_model.g.dart`) traz
`version: '3.3.2'` e o `isar_community` 3.4.1 resolvido o recusa ("Outdated generated code",
log em `builds/cosmos_epub-default.log`). O host declara `isar_community: 3.3.2` e
`isar_community_flutter_libs: 3.3.2` direto no `pubspec.yaml`, dentro da faixa do pacote (`^3.3.2`).
Sem `dependency_overrides`, fork, patch nem regeneração de código. Os dois fatos
(`outOfTheBox` e `constraints`) entram em `builds/cosmos_epub.json` via `build-notes.json`.
