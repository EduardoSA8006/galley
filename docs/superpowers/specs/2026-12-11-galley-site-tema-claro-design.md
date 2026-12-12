# Site: tema claro por padrão e escuro por escolha

Data: 2026-12-11. Estado: aprovado pelo usuário.

## Intenção
O site (landing, guias de `/docs/` e 404) abre sempre no tema claro, que combina com a landing (páginas de exemplo como folhas em papel branco). O tema escuro passa a ser escolha do visitante, por um ícone na barra do topo, e não segue mais o `prefers-color-scheme` do sistema.

## Desenho
- Padrão: claro sempre; o sistema do visitante não decide.
- Ícone no cabeçalho compartilhado (`tool/site/landing/partials/site-header.html` e o cabeçalho da 404): botão com lua no claro e sol no escuro; `aria-label`, `aria-pressed`, foco visível; mesmo lugar em landing, guias e 404.
- Preferência guardada no `localStorage` do navegador (chave única do site), valendo nas próximas visitas e em todas as páginas; escolher o claro também grava. Sem cookie, sem servidor.
- Sem piscar: script mínimo inline no `<head>` aplica `data-theme` antes da pintura. As regras de `@media (prefers-color-scheme: dark)` em `site.css`, `landing.css` e `docs.css` passam a `[data-theme="dark"]`, com a mesma paleta azul-marinho de hoje. `color-scheme` acompanha o tema escolhido.
- Sem JavaScript: fica no claro e o botão não aparece.
- `localStorage` indisponível (modo privado restrito, bloqueio): o botão troca o tema na página e não grava; nada quebra.
- Seguir o fluxo da impeccable (hooks religados só durante esse trabalho) e atualizar `DESIGN.md`/`PRODUCT.md`/`.impeccable` onde dizem "light and dark follow prefers-color-scheme".
- Lighthouse 100 em todas as categorias em `/` e `/pt-BR/` (mobile e desktop) mantido; contraste AA nos dois temas, inclusive o ícone.
- Textos do botão nas duas línguas via `strings.json`.

## Não objetivos
- Terceira opção "seguir o sistema".
- Sincronizar a preferência entre aparelhos.
- Mudar a paleta de qualquer um dos temas.

## Publicação
Com a esteira, o site só vai ao ar no lançamento ou por disparo manual do `site.yml` com ref já na `main`.
