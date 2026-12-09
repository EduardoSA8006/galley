[English](../en/stability.md)

# Estabilidade da API

O Galley está em beta (0.x). Esta página diz o que pode mudar entre versões e com o que o seu código pode contar.

## Versões

- Mudanças incompatíveis só chegam numa versão menor (0.1 → 0.2) e sempre aparecem no [changelog](../../CHANGELOG.md).
- Versões de correção (0.1.0 → 0.1.1) trazem correções.

Uma dependência `galley: ^0.1.0` aceita só versões 0.1.x, então nunca pega sozinha uma mudança incompatível.

## APIs experimentais

`PageOverlay` e `PageGeometry` estão marcadas como `@experimental` e podem mudar em qualquer versão, inclusive nas de correção.

## Tipos sealed

`ReaderStatus` (o `status` do `ReaderState`) e `ReaderEvent` são `sealed`, e subtipos novos podem chegar numa versão menor. Um `switch` sobre eles precisa de `case _`, para que o seu código continue compilando e faça algo sensato com um subtipo que ainda não conhece (veja [Leitura](reading.md)). O `ReaderState` em si é uma `final class` comum.

## Códigos de diagnóstico

Códigos novos em `DiagnosticCodes` podem surgir em qualquer versão. Os existentes mantêm o nome em toda a série 0.1.x, então é seguro compará-los (veja [Diagnósticos e erros](diagnostics-and-errors.md)).

## JSON das informações do livro

O formato JSON v1 de `EpubInfo` e `EpubMetadata` é estável: as próximas versões do Galley leem o v1, então o que o app salva hoje continua legível depois de uma atualização (veja [Metadados e estante](metadata-and-shelf.md)).
