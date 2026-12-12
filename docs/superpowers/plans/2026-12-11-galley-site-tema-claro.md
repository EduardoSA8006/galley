# Galley — site com tema claro por padrão Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** O site (landing, guias de `/docs/` e 404) abre sempre no claro; o escuro é escolha do visitante por um botão no cabeçalho, guardada no `localStorage`. Os blocos de código ganham realce Shiki na geração e moldura de aba de IDE com botão de copiar; ícones SVG (Lucide e Simple Icons) no lugar de texto onde o adendo 2 manda.

**Architecture:** O tema vive em `<html data-theme="dark">` (ausente = claro). Um script inline mínimo no `<head>` lê o `localStorage` e aplica o atributo antes da pintura; `theme.js` (deferido, como `copy.js`) mostra o botão e troca/grava. As três folhas de estilo trocam `@media (prefers-color-scheme: dark)` por `[data-theme="dark"]`, mesma paleta. O botão mora no `site-header.html` compartilhado (landing e guias) e no cabeçalho estático da 404.

**Tech Stack:** Dart (gerador `tool/site`, `package:test`), HTML/CSS/JS puro; Node + Shiki só nas ferramentas do site (Task 3), versões e lockfile fixados. Sem dependência nova no pacote `galley`.

**Spec:** `docs/superpowers/specs/2026-12-11-galley-site-tema-claro-design.md`, inclusive o "Adendo: blocos de código com Shiki e moldura de IDE" (aprovado; vale sobre este plano). Ordem: 1 (mecanismo do tema), 2 (ícones; vem antes do botão para o botão de tema e os de copiar já nascerem com o helper, sem retrabalho), 3 (botão de tema), 4 (Shiki, depende do `data-theme`), 5 (moldura, usa o helper), 6 (fechamento). O spec inclui o "Adendo 2: ícones no lugar de texto".

## Global Constraints

- Ícones: só SVG inline gerado (`currentColor`, `aria-hidden="true"`), sem fonte de ícones e sem JS; licenças dos pacotes (Lucide ISC, Simple Icons CC0) anotadas e só os ícones usados vendorizados; alvo de toque >= 24x24 px (WCAG 2.5.8); controle só com ícone mantém o nome como `aria-label` e tem dica no hover e no foco.
- Nenhuma dependência nova no pacote `galley` nem no `tool/site` Dart. A única adição permitida é Node + `shiki` em `tool/site/highlight/` (versão exata no `package.json`, `package-lock.json` commitado, `npm ci`), usada só na geração; zero JS de realce no navegador.
- Lighthouse 100 em todas as categorias em `/` e `/pt-BR/` (mobile e desktop), nos dois temas.
- Contraste WCAG AA nos dois temas, inclusive o ícone do botão e seu foco.
- Paleta dos dois temas inalterada; sem terceira opção "seguir o sistema"; sem cookie, sem servidor.
- Sem JavaScript: fica no claro e o botão não aparece (`hidden` no HTML, `theme.js` o revela).
- `localStorage` indisponível: o botão troca o tema na página e não grava; nada quebra.
- Strings EN e pt-BR em `tool/site/landing/strings.json` com as mesmas chaves (o teste existente confere).
- Fluxo da impeccable: corrigir os achados do detector, nunca suprimir/adiar. Os hooks ficam desligados normalmente (`~/.claude/impeccable-hooks-desligados.json`; nota "Hooks da impeccable" na memória do projeto): religar só durante este trabalho de design e desligar de novo ao fim.
- Cores do código: tema Shiki duplo (claro e escuro) por variáveis CSS amarradas a `[data-theme]`, contraste AA, combinando com a paleta azul/azul-marinho.
- Workflows: `uses:` externo fixado por SHA com comentário de versão (`tool/release/test/workflows_test.dart` impõe, e impõe `run:` sem `${{ }}`, só via `env`); `actionlint` limpo.
- Todo teste em `tool/site/test` é escrito antes e deve falhar antes da mudança.
- Commits em português, sem `Co-Authored-By`/atribuição ao Claude. Sem push neste plano.

## Review Focus

- `localStorage` que lança (`SecurityError`) no script do `<head>` e no `theme.js`: o site carrega claro e o botão ainda troca. Teste de JS não existe no `tool/site`; cobre-se na verificação manual da Task 3 (bloqueando o storage no navegador) e checando em teste que o snippet usa `try`/`catch`.
- Valor inesperado guardado na chave (`"banana"`): trata como claro.
- Escolher o claro também grava (`"light"`), para sobrepor um escuro anterior.
- 404 e guias de `/docs/` têm o mesmo botão no mesmo lugar (a 404 é estática, fora do `site-header.html`).
- `color-scheme` deve acompanhar o tema (barras de rolagem e campos nativos); sem `light dark` fixo.
- Node ausente, `npm ci` falho ou Shiki com erro/linguagem desconhecida: o build falha com mensagem clara (nunca publica bloco sem realce em silêncio); linguagem sem gramática (`text`, vazio) vira bloco sem cor, mas com moldura.
- Controle só com ícone sem nome acessível, ou nome de ícone inexistente no helper: o teste e o build falham (nunca ícone mudo em silêncio).
- Código com `<`, `&` e aspas, e blocos muito longos: o HTML sai escapado e o botão copia o texto exato, sem marcações.
- Imagens/páginas de exemplo da landing que dependem do escuro (`.page-dark`, máscara de `.pages`) seguem o `data-theme`, não o sistema.

## Mapa de arquivos

- Modificar: `tool/site/landing/landing-assets/{site,landing,docs}.css` (media query -> `[data-theme="dark"]`, estilo do botão em `site.css`).
- Criar: `tool/site/icons/` (SVGs vendorizados + `LICENSES.md`), `tool/site/lib/src/icons.dart`.
- Criar: `tool/site/highlight/{package.json,package-lock.json,highlight.mjs}`, `tool/site/lib/src/highlight.dart`.
- Criar: `tool/site/landing/landing-assets/theme.js` (botão); `tool/site/landing/partials/theme-init.html` (snippet inline do `<head>`).
- Modificar: `tool/site/landing/{page,not-found}.html`, `tool/site/template.html` (snippet + `theme.js`), `tool/site/landing/partials/site-header.html` (botão), `tool/site/landing/strings.json`, `tool/site/lib/src/landing.dart` (chave nova `site_theme_init`/`theme_label` nos valores do chrome), docs de design.
- Testes: `tool/site/test/landing_test.dart`, `tool/site/test/build_test.dart`.

---

### Task 1: Mecanismo do tema (CSS em `data-theme` + script do `<head>`)

**Files:**
- Create: `tool/site/landing/partials/theme-init.html`
- Modify: `site.css`, `landing.css`, `docs.css`, `page.html`, `not-found.html`, `template.html`, `tool/site/lib/src/landing.dart`
- Test: `tool/site/test/landing_test.dart`, `tool/site/test/build_test.dart`

**Interfaces:**
- Produces: chave de valor de molde `theme_init` (HTML do snippet, entra no `_reservedKeys` como `site_header`; é carregada de `partials/theme-init.html` e substituída em `page.html`, `template.html` e `not-found.html` via `{{theme_init}}`); atributo `data-theme="dark"` em `<html>`; chave do `localStorage` `galley-theme` com valores `"dark"` / `"light"`.

- [ ] **Step 1: Escrever os testes que falham** em `landing_test.dart` (landing en, pt-BR e 404) e `build_test.dart` (um guia de `docs/`):
  - `test('todas as páginas aplicam o tema antes da pintura')`: o HTML de `index.html`, `pt-BR/index.html`, `404.html` e de um guia contém `localStorage.getItem('galley-theme')`, `try`, `catch`, e o snippet aparece antes de `rel="stylesheet"`.
  - `test('as folhas de estilo não seguem o sistema')`: nenhum `.css` em `tool/site/landing/landing-assets/` contém `prefers-color-scheme`, nem `color-scheme: light dark`; `site.css` contém `[data-theme="dark"]` e `color-scheme: light` (e `color-scheme: dark` dentro do bloco escuro).
- [ ] **Step 2: Rodar e ver falhar**

  Run: `cd tool/site && dart test test/landing_test.dart test/build_test.dart`
  Expected: FAIL nos dois testes novos.
- [ ] **Step 3: Implementar.** `theme-init.html`: `<script>` de uma linha: `try{if(localStorage.getItem('galley-theme')==='dark')document.documentElement.dataset.theme='dark'}catch(e){}`. Registrar `theme_init` em `landing.dart` como `site_header`/`site_footer` (lido de `partials/`, em `fillSiteChrome`/`siteValues`) e usar `{{theme_init}}` no `<head>` dos três moldes, logo depois do `<meta viewport>` e antes dos `<link rel="stylesheet">`. Nas três CSS: `@media (prefers-color-scheme: dark) { :root {...} }` vira `:root[data-theme="dark"] {...}`; as regras aninhadas viram `[data-theme="dark"] .seletor`; `:root` leva `color-scheme: light` e o bloco escuro `color-scheme: dark`.
- [ ] **Step 4: Rodar e ver passar**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos`
  Expected: tudo PASS, sem avisos.
- [ ] **Step 5: Commit** — `git add tool/site && git commit -m "feat(site): tema claro por padrão, escuro por data-theme"`

### Task 2: Ícones SVG no lugar de texto

**Files:**
- Create: `tool/site/icons/lucide/*.svg` (só os usados: `book-open`, `languages`, `sun`, `moon`, `copy`, `check`, `pause`, `play`, `download`, `external-link`), `tool/site/icons/simple-icons/{github,dart}.svg`, `tool/site/icons/LICENSES.md` (texto da ISC do Lucide e nota CC0 do Simple Icons, com versão do pacote de origem), `tool/site/lib/src/icons.dart`
- Modify: `landing/partials/site-header.html`, `site-footer.html`, `video.html`, `claim.html`, `benchmarks.html`, `page.html` (botões Copy e Pausar), `not-found.html`, `strings.json`, `site.css`/`landing.css`; o `NOTICE` na raiz do repositório (alvo de `notice_label`) com as duas licenças
- Test: `tool/site/test/icons_test.dart`, `tool/site/test/landing_test.dart`

**Interfaces:**
- Produces: `String icon(String name, {int size = 20})` em `icons.dart` (lê `icons/lucide/<name>.svg` ou `icons/simple-icons/<name>.svg`, devolve o `<svg class="icon" width height aria-hidden="true" focusable="false">` com `fill`/`stroke` em `currentColor`; nome inexistente lança `ArgumentError`). Valor de molde `{{icon:<nome>}}` resolvido no `fillTemplate` pelas partials/moldes. Classe CSS `.icon-btn` (alvo >= 24x24 px, `padding` que garante) e dica `[data-tip]` (hover e `:focus-visible`, `::after` com `attr(data-tip)`, contraste AA nos dois temas).
- Consumes: `data-theme` (Task 1).

- [ ] **Step 1: Testes que falham** (`icons_test.dart`, `landing_test.dart`):
  - `test('icon() embute SVG decorativo em currentColor')`: `icon('copy')` contém `<svg`, `aria-hidden="true"`, `currentColor` e nenhum `#` de cor fixa; `icon('nao-existe')` lança `ArgumentError`.
  - `test('todo SVG vendorizado tem licença anotada')`: cada arquivo em `icons/` está coberto por `LICENSES.md` (Lucide ISC / Simple Icons CC0) e `NOTICE` cita as duas.
  - `test('ícones nos lugares do adendo')`: em en e pt-BR, o HTML tem ícone em: Documentation (livro + texto visível), pub.dev (Dart), GitHub, idioma (ícone + sigla `EN`/`PT`), Copy da instalação e do início rápido, Pausar, Baixar o vídeo (ícone + texto), rodapé (pub.dev, GitHub, licença) e links externos ("full report", metodologia) com `external-link`.
  - `test('nome acessível preservado')`: todo `<a>` ou `<button>` sem texto visível (só `<svg>`) tem `aria-label` não vazio igual ao texto antigo na língua da página e `data-tip` igual; varrendo en, pt-BR, 404 e um guia. Falha se houver um sem nome.
  - `test('alvo de toque')`: `site.css` define `min-width`/`min-height` >= 1.5rem (24 px) para `.icon-btn`.
- [ ] **Step 2: Rodar e ver falhar**

  Run: `cd tool/site && dart test test/icons_test.dart test/landing_test.dart`
  Expected: FAIL.
- [ ] **Step 3: Implementar.** Vendorizar os SVGs a partir dos pacotes `lucide-static` e `simple-icons` em versão fixada (baixar uma vez, copiar só os usados; sem dependência npm no repositório). Texto responsivo: nos links da barra (Documentation, pub.dev, GitHub) o rótulo vira `<span class="label">`, escondido de forma acessível (`.sr-only`, não `display:none`) abaixo de 47.5rem para pub.dev e GitHub (sempre só ícone) e para Documentation no celular. Idioma: `languages` + sigla. Tema: a Task 3 usa `icon('sun')`/`icon('moon')`. Copy: `copy` e `check` lado a lado, alternados por classe/atributo que o `copy.js` já alterna (sem mudar o comportamento). Pausar: `pause`/`play` conforme o estado atual do botão. Rodapé e links externos: ícone de 14-16 px ao lado do texto, `aria-hidden`.
- [ ] **Step 4: Rodar e ver passar**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos`
  Expected: PASS.
- [ ] **Step 5: Commit** — `git add tool NOTICE && git commit -m "feat(site): ícones SVG inline (Lucide e Simple Icons) no lugar de texto"`

### Task 3: Botão do tema (cabeçalho compartilhado, 404, strings, a11y)

**Files:**
- Create: `tool/site/landing/landing-assets/theme.js`
- Modify: `partials/site-header.html`, `not-found.html`, `site.css`, `strings.json`, `page.html`, `template.html`
- Test: `tool/site/test/landing_test.dart`, `tool/site/test/build_test.dart`

**Interfaces:**
- Consumes: `icon()`, `.icon-btn`, `[data-tip]` (Task 2); `data-theme` e `galley-theme` (Task 1).
- Produces: chave de string `theme_label` ("Dark theme" / "Tema escuro"), exposta como valor do cabeçalho; botão `<button type="button" class="theme-toggle" aria-pressed="false" aria-label="{{theme_label}}" hidden>` com `icon('moon')` e `icon('sun')` da Task 2 (sem SVG escrito à mão), `class="icon-btn" data-tip="{{theme_label}}"`; `theme.js` revela o botão, sincroniza `aria-pressed` com `data-theme`, alterna e grava `"dark"`/`"light"` em `try`/`catch`.

- [ ] **Step 1: Testes que falham:**
  - `test('o botão de tema está no cabeçalho de landing, guias e 404')`: em en, pt-BR, 404 e um guia, o HTML contém exatamente um `class="theme-toggle"` dentro de `<header class="site-header">`, com `type="button"`, `aria-pressed="false"`, `hidden` e `aria-label` (en: `Dark theme`; pt-BR: `Tema escuro`; a 404 em inglês); e `theme.js` vem com `defer`.
  - `test('strings: theme_label nas duas línguas')`: o teste de chaves iguais já cobre a paridade; acrescentar asserção de que ambas as línguas têm `theme_label`.
  - `test('estilo do botão')`: `site.css` contém `.theme-toggle:focus-visible` e `.theme-toggle[hidden]`.
- [ ] **Step 2: Rodar e ver falhar**

  Run: `cd tool/site && dart test test/landing_test.dart test/build_test.dart`
  Expected: FAIL.
- [ ] **Step 3: Implementar.** Botão no fim do `<nav>` do `site-header.html`; na 404 (cabeçalho estático em inglês) o mesmo botão com `aria-label="Dark theme"`. Ícone: lua visível no claro, sol no escuro, alternados por CSS com `[data-theme="dark"]`. Alvo de toque >= 2.75rem; foco visível com `outline` em `var(--accent)`, contraste AA nos dois temas. `theme.js` (IIFE, mesmo estilo de `copy.js`, ES5): `button.hidden = false`; clique alterna `document.documentElement.dataset.theme` entre `dark` e ausente, atualiza `aria-pressed` e grava em `try`/`catch`. Carregar com `<script src="/landing-assets/theme.js" defer>` nos três moldes. Acrescentar `theme_label` às duas línguas de `strings.json` e ao `_reservedKeys`/valores do cabeçalho se o gerador exigir.
- [ ] **Step 4: Rodar e ver passar**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos`
  Expected: tudo PASS.
- [ ] **Step 5: Commit** — `git add tool/site && git commit -m "feat(site): botão de tema no cabeçalho e na 404"`

### Task 4: Realce Shiki na geração

**Files:**
- Create: `tool/site/highlight/package.json` (só `shiki`, versão exata), `package-lock.json`, `highlight.mjs`, `tool/site/lib/src/highlight.dart`
- Modify: o ponto de `tool/site/lib/src/` que monta o HTML dos guias e da landing (ao lado de `fillSiteChrome`); `site.css`/`docs.css`/`landing.css` (cores); `.github/workflows/site.yml`, `.github/workflows/ci.yml` (job `docs`); `tool/release/test/workflows_test.dart` se a asserção de pins precisar do novo `uses:`
- Test: `tool/site/test/highlight_test.dart`, `tool/release/test/workflows_test.dart`

**Interfaces:**
- Produces: `typedef Highlighter = List<String> Function(List<CodeBlock> blocks)` e `class CodeBlock { final String lang; final String code; }`; `Highlighter nodeHighlighter(String repoRoot)` (executa `node tool/site/highlight/highlight.mjs`, JSON de blocos no stdin, JSON de HTMLs no stdout, uma chamada por build com todos os blocos; saída != 0 ou tamanho diferente lança `StateError` com o stderr); `String highlightHtml(String html, Highlighter h)` (troca cada `<pre><code class="language-x">` do HTML por `<pre class="shiki"><code>` com spans coloridos).
- Consumes: `data-theme` (Task 1).

- [ ] **Step 1: Testes que falham** (`highlight_test.dart`, com um `Highlighter` falso `(bs) => [for (final b in bs) '<span class="tok">${b.code}</span>']`, para rodar sem Node):
  - `test('troca cada bloco e chama o realçador uma vez só')`: HTML com 3 blocos (`dart`, `yaml`, sem linguagem) gera 3 trechos coloridos e o falso foi chamado 1 vez.
  - `test('código com < & e aspas chega escapado')`: o bloco `a<b && "c"` é decodificado antes do realçador e o resultado não contém `<b` cru.
  - `test('erro do realçador derruba o build')`: um falso que lança faz `highlightHtml` lançar; o mesmo para `nodeHighlighter` com `node` ausente (PATH vazio) e mensagem citando `npm ci`.
  - `test('tema duplo por data-theme')`: `site.css` define as variáveis `--shiki-light-*`/`--shiki-dark-*` e `[data-theme="dark"] .shiki` usa as escuras.
  - `test('integração', skip: Node ausente)`: com Node real, um bloco `dart` sai com spans e `--shiki-dark` nos estilos.
  - workflows: `site.yml` e o job `docs` de `ci.yml` têm `actions/setup-node` fixado por SHA com comentário de versão e `node-version` exata, e um passo `npm ci` em `tool/site/highlight` sem `${{` no `run:`.
- [ ] **Step 2: Rodar e ver falhar**

  Run: `cd tool/site && dart test test/highlight_test.dart; cd ../release && dart test test/workflows_test.dart`
  Expected: FAIL.
- [ ] **Step 3: Implementar.** `highlight.mjs` usa `codeToHtml` do Shiki com `themes: {light, dark}` e `defaultColor: false` (cores como variáveis `--shiki-light`/`--shiki-dark`); escolher dois temas empacotados cujo contraste AA seja medido, ajustando as variáveis no CSS se faltar. Em `site.css`: `.shiki span { color: var(--shiki-light); }` e `[data-theme="dark"] .shiki span { color: var(--shiki-dark); }`. Chamar `highlightHtml` na geração dos guias e da landing. `site.yml`: `actions/setup-node` (SHA da release atual, `# vX.Y.Z`, `node-version` exata) e `npm ci --prefix tool/site/highlight` antes do `dart run site`; o mesmo no job `docs` do `ci.yml`, antes de `dart test` do `tool/site`. Pesquisar o SHA com `gh api` e alinhar o pin com qualquer outro uso existente.
- [ ] **Step 4: Rodar e ver passar**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos; cd ../release && dart test; ~/go/bin/actionlint`
  Expected: PASS, actionlint sem saída.
- [ ] **Step 5: Commit** — `git add tool .github && git commit -m "feat(site): realce de código com Shiki na geração"`

### Task 5: Moldura de aba de IDE e botão de copiar

**Files:**
- Modify: `tool/site/lib/src/highlight.dart` (ou o ponto que monta o bloco), `site.css`, `docs.css`, `landing.css`, `copy.js`, `strings.json`, o gerador dos guias/landing que passa `copy_label`/`copied_label`
- Test: `tool/site/test/highlight_test.dart`, `tool/site/test/landing_test.dart`

**Interfaces:**
- Consumes: `highlightHtml` (Task 4), `icon()` (Task 2); `copy.js` e os rótulos `data-copy-label`/`data-copied-label` já existentes.
- Produces: `String codeFrame({required String lang, String? title, required String highlighted, required String id})` devolvendo `<figure class="code-frame">` com `<div class="code-bar"><span class="code-tab">…</span><button type="button" class="copy" hidden aria-label="{copy}">` (`icon('copy')` e `icon('check')` da Task 2, `class="copy icon-btn"`) `<span class="sr-only" role="status" aria-live="polite">` e o `<pre>`. O nome da aba: `title` da cerca (`dart title="main.dart"`), senão o nome da linguagem (`dart` Dart, `yaml` YAML, `sh`/`bash`/`shell` Shell, desconhecida: a própria string capitalizada).

- [ ] **Step 1: Testes que falham:**
  - `test('aba mostra title da cerca, senão a linguagem')`: ` ```dart title="main.dart" ` -> `main.dart`; ` ```yaml ` -> `YAML`; ` ```sh ` -> `Shell`; sem linguagem -> `Texto`/`Text` conforme a língua.
  - `test('o título malicioso é escapado')`: `title="<img onerror>"` não aparece cru.
  - `test('botão de copiar: oculto sem JS, com rótulo nas duas línguas')`: em guia en e pt-BR há `class="copy"`, `hidden`, `aria-label` ("Copy code"/"Copiar código") e uma região `aria-live="polite"`; o texto de confirmação é "Copied"/"Copiado".
  - `test('blocos da landing usam o mesmo componente')`: o comando/código da landing e de um guia têm `class="code-frame"`.
  - `test('copy.js copia só o código')`: `copy.js` lê `textContent` do `<code>` (sem o texto da aba) e usa `navigator.clipboard`; sem `navigator.clipboard` o botão continua oculto.
- [ ] **Step 2: Rodar e ver falhar**

  Run: `cd tool/site && dart test test/highlight_test.dart test/landing_test.dart`
  Expected: FAIL.
- [ ] **Step 3: Implementar.** `codeFrame` e a leitura de `title="…"` da info string da cerca (Markdown dos guias). `copy.js` passa a ligar o botão do `.code-frame` (revela, copia, troca o ícone e o texto da região por dois segundos, como já faz com `.copy` hoje), substituindo o botão criado por JS para `.docs main pre > code` (um só caminho, sem duplicar). CSS: barra com aba à esquerda e botão à direita; fundo do bloco e da barra por variável, claro e escuro; foco visível; alvo >= 2.75rem; contraste AA. Remover o estilo antigo de `.code-block`/botão que ficar morto. Strings novas (`code_copy_label`, `code_copied_label`, `code_text_label`) nas duas línguas, só se as existentes não servirem.
- [ ] **Step 4: Rodar e ver passar**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos`
  Expected: PASS.
- [ ] **Step 5: Commit** — `git add tool/site && git commit -m "feat(site): moldura de aba de IDE e botão de copiar nos blocos de código"`

### Task 6: Design docs, impeccable, Lighthouse e fechamento

**Files:**
- Modify: `tool/site/landing/DESIGN.md:147`, `tool/site/landing/PRODUCT.md:107`, `tool/site/landing/.impeccable/design.json:508`, `tool/site/landing/.impeccable/surfaces/page-html.md:16`, `tool/site/README.md` (se descrever o tema)

- [ ] **Step 1: Religar os hooks da impeccable** só para este trabalho (restaurar a partir de `~/.claude/impeccable-hooks-desligados.json`, como a nota "Hooks da impeccable" descreve).
- [ ] **Step 2: Atualizar os docs.** Trocar "light and dark follow `prefers-color-scheme`" por: claro por padrão, escuro por escolha do visitante (botão no cabeçalho, `data-theme`, `localStorage`), sem seguir o sistema; mesmo texto nos quatro arquivos e no README se citar.
- [ ] **Step 3: Detector e crítica da impeccable** sobre `dart run site` (saída em diretório temporário do scratchpad): rodar o detector e a crítica na landing, 404 e um guia, nos dois temas; corrigir cada achado (nunca suprimir) e repetir até limpo. Incluir contraste AA do ícone/foco medido nos dois temas.
- [ ] **Step 4: Lighthouse.** Servir a saída localmente (`python3 -m http.server` no diretório gerado); rodar Lighthouse mobile e desktop em `/` e `/pt-BR/`, no claro e com `localStorage.galley-theme='dark'`. Expected: 100 em Desempenho, Acessibilidade, Boas práticas e SEO. Verificação manual: com `localStorage` bloqueado o botão ainda alterna; com JavaScript desligado o site fica claro sem botão; sem piscar ao recarregar no escuro.
- [ ] **Step 5: Verificação final**

  Run: `cd tool/site && dart test && dart analyze --fatal-infos`; da raiz `dart run tool/site/bin/site.dart` (como o README manda) sem erro.
  Expected: PASS.
- [ ] **Step 6: Desligar os hooks da impeccable de novo; commitar** — `git add -A tool/site && git commit -m "docs(site): tema claro por padrão nos docs de design e correções da impeccable"`
- [ ] **Step 7: Texto do PR** (para quando o usuário pedir): problema (o site seguia o sistema e a landing é de papel branco), mudança (claro por padrão, botão, `data-theme`, `localStorage`, sem piscar), testes e Lighthouse 100 nos dois temas; nota de publicação: o site só vai ao ar no lançamento ou por disparo manual do `site.yml` com ref já na `main`.

## Self-review

- Cobertura do spec: padrão claro e `data-theme` (T1), botão/a11y/strings/404 (T3), Shiki com tema duplo, CI e falha de build (T4), moldura de aba e copiar (T5), ícones (T2), docs de design, impeccable, Lighthouse e publicação (T6).
- Nomes consistentes: `galley-theme`, `data-theme="dark"`, `theme_init`, `theme_label`, `.theme-toggle`.
