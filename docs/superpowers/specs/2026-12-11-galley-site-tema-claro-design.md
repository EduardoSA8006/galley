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

## Adendo (2026-12-11): blocos de código com Shiki e moldura de IDE

Pedido do usuário: melhorar a aparência dos blocos de código da documentação.

- **Realce com Shiki na geração** (decisão do usuário, entre Shiki na geração, pacote Dart `highlighting` e realce no navegador). O gerador `tool/site` chama o Shiki por Node e grava o HTML já colorido: zero JS de realce no navegador, sem piscar. Node entra só nas ferramentas do site (local e CI do `site.yml`/job `docs`), com versão e lockfile fixados; o pacote `galley` não muda.
- **Tema duplo do Shiki** (um tema claro e um escuro, por variáveis CSS) amarrado ao `data-theme` do site: o código troca de cores junto com o botão de tema. Temas escolhidos para combinar com a paleta (azuis do Flutter / azul-marinho) e com contraste AA.
- **Moldura de aba de IDE**: cada bloco ganha uma barra superior com uma aba. A aba mostra o nome do arquivo quando a cerca informar (` ```dart title="main.dart" `) e, se não, o nome da linguagem (Dart, YAML, Shell…). Fundo do bloco e da barra coerentes com cada tema.
- **Copiar no canto**: ícone de copiar no canto direito da barra, reaproveitando o `copy.js` existente; troca para um ícone de confirmação e anuncia "Copiado"/"Copied" por região `aria-live`; acessível por teclado; sem JS o botão não aparece. Copia o código sem a numeração ou marcações.
- Vale para os guias de `/docs/` e para os blocos de código da landing que usam o mesmo componente.
- Lighthouse 100 e contraste AA continuam obrigatórios; detector e crítica da impeccable sobre o resultado.

## Adendo 2 (2026-12-11): ícones no lugar de texto

Aprovado pelo usuário.

- **Pacotes:** Lucide (ISC) para interface; Simple Icons (CC0) para marcas (GitHub, Dart para o pub.dev). Embutidos como SVG inline na geração; só os ícones usados são copiados para `tool/site` com as licenças anotadas (e no aviso de terceiros do site, se houver). Sem fonte de ícones, sem JS. `fill`/`stroke` em `currentColor`, valendo nos dois temas.
- **Lugares:**
  - Barra do topo: Documentation = livro + texto (só ícone no celular); pub.dev = logo do Dart (só ícone); GitHub = logo do GitHub (só ícone); idioma = ícone de idiomas + sigla "PT"/"EN"; tema = sol/lua (só ícone).
  - Botões Copy (instalação, início rápido, todos os blocos de código): ícone de copiar que vira ✓ ao copiar.
  - Pausar páginas da vitrine: pausar/tocar.
  - Baixar o vídeo do comparativo: download + texto.
  - Rodapé (pub.dev, GitHub, licença): ícone pequeno + texto.
  - Links externos ("full report", metodologia): texto + ícone discreto de link externo.
- **Acessibilidade:** controle só com ícone mantém o nome atual como `aria-label` e ganha dica no hover e no foco; SVG decorativo com `aria-hidden="true"`; alvo de toque ≥ 24×24 px (WCAG 2.5.8); onde o texto ajuda, ele fica ao lado do ícone.
