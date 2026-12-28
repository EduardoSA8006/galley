[English](../en/stability.md)

# Estabilidade da API

O Galley está em beta (0.x). Esta página diz o que pode mudar entre versões e com o que o seu código pode contar.

## Versões

- Mudanças incompatíveis só chegam numa versão menor (0.3 → 0.4) e sempre aparecem no [changelog](../../CHANGELOG.md).
- As versões de correção (0.3.0 → 0.3.1) só trazem correções.
- Só a versão menor mais nova recebe correções: hoje, a 0.3.x. Uma 0.2.6 só sairia para algo grave. As versões 0.2.x já publicadas continuam disponíveis.

Uma dependência `galley: ^0.3.0` aceita só versões 0.3.x, então nunca pega sozinha uma mudança incompatível. Para sair da 0.2, veja [Da 0.2 para a 0.3](migrating-to-0-3.md).

## APIs experimentais

`PageOverlay` e `PageGeometry` estão marcadas como `@experimental` e podem mudar em qualquer versão, inclusive nas de correção. O mesmo vale para as quatro conversões de âncora `TextAnchor.toReadiumLocator`, `TextAnchor.fromReadiumLocator`, `TextAnchor.toWebAnnotationTarget` e `TextAnchor.fromWebAnnotationTarget`; o resto do `TextAnchor` é estável.

## Tipos sealed

`ReaderStatus` (o `status` do `ReaderState`), `ReaderEvent`, `ReaderLink` e `GalleyException` são `sealed`, e subtipos novos podem chegar numa versão menor, listados no changelog. Um `switch` que lista todos os subtipos deixa de compilar quando surge um novo: trate os subtipos de que precisa e termine com `case _` (veja [Leitura](reading.md)). Nas exceções, capturar `GalleyException` cobre qualquer subtipo novo (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

O `ReaderState` em si é uma `final class` comum.

## Enums que podem crescer

`PageChangeOrigin`, `InteractionKind`, `AnchorStatus`, `ActivationTarget` e `LongPressTarget` podem ganhar valores numa versão menor, listados no changelog. Um `switch` sobre eles deve terminar com `case _`.

## Códigos de diagnóstico

Códigos novos em `DiagnosticCodes` podem surgir em qualquer versão. Os existentes mantêm o nome e o valor ao longo de uma série menor (toda a 0.2.x, por exemplo), então é seguro compará-los (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

## JSON salvo

- O formato JSON v1 de `EpubInfo` e `EpubMetadata` é estável: as próximas versões do Galley leem o v1, então o que o app salva hoje continua legível depois de uma atualização (veja [Metadados e estante](metadata-and-shelf.md)).
- O JSON de `DocumentPosition` (`v: 1`) continua legível depois de uma atualização, e a posição mantém o capítulo. O ponto exato dentro do capítulo pode mudar se uma versão alterar o modo de ler os documentos; o changelog avisa (veja [Posição de leitura](reading-position.md)).
- O JSON de `TextAnchor` (`v: 1`) continua legível depois de uma atualização, então as âncoras salvas seguem funcionando (veja [Seleção, destaques e notas](selection-highlights-notes.md)).
