# Estado do Galley

> Beta 0.x, publicado no [pub.dev](https://pub.dev/packages/galley): a versão atual é a de lá, e o [CHANGELOG](../CHANGELOG.md) diz o que mudou em cada uma. A API pode mudar entre versões 0.x até a 1.0.

| Subprojeto | Estado |
|---|---|
| 1. Fundação + Container (zip próprio, OPF, spine, navegação, fontes ofuscadas, DRM) | ✅ concluído |
| 2. Benchmark e corpus | ✅ concluído |
| 3. Documento (XHTML → árvore própria) | ✅ concluído |
| 4. Estilo (motor CSS + preferências do leitor) | ✅ concluído |
| 5. Layout e paginação | ✅ concluído |
| 6. Render e API pública (widget, controller) | ✅ concluído |
| 7. Recursos de leitura (seleção, marcações, notas, busca, TTS) | ✅ concluído |
| 8. Casos difíceis | em parte: conteúdo fora da tela, contadores do CSS, larguras em `%` e ampliar tabela (0.3.0); faltam layout fixo, texto vertical, MathML e outros |

A arquitetura e as decisões estão em [`superpowers/specs/`](superpowers/specs/); o que ficou de fora de propósito está em [`PENDENCIAS.md`](PENDENCIAS.md).
