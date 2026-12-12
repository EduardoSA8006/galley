# Galley — site com tema claro por padrão Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** O site (landing, guias de `/docs/` e 404) abre sempre no claro; o escuro é escolha do visitante por um botão no cabeçalho, guardada no `localStorage`.

**Architecture:** O tema vive em `<html data-theme="dark">` (ausente = claro). Um script inline mínimo no `<head>` lê o `localStorage` e aplica o atributo antes da pintura; `theme.js` (deferido, como `copy.js`) mostra o botão e troca/grava. As três folhas de estilo trocam `@media (prefers-color-scheme: dark)` por `[data-theme="dark"]`, mesma paleta. O botão mora no `site-header.html` compartilhado (landing e guias) e no cabeçalho estático da 404.

**Tech Stack:** Dart (gerador `tool/site`, `package:test`), HTML/CSS/JS puro. Sem dependência nova.

**Spec:** `docs/superpowers/specs/2026-12-11-galley-site-tema-claro-design.md` (aprovado; vale sobre este plano).

## Global Constraints

- Nenhuma dependência nova (Dart, npm ou CSS externo).
- Lighthouse 100 em todas as categorias em `/` e `/pt-BR/` (mobile e desktop), nos dois temas.
- Contraste WCAG AA nos dois temas, inclusive o ícone do botão e seu foco.
- Paleta dos dois temas inalterada; sem terceira opção "seguir o sistema"; sem cookie, sem servidor.
- Sem JavaScript: fica no claro e o botão não aparece (`hidden` no HTML, `theme.js` o revela).
- `localStorage` indisponível: o botão troca o tema na página e não grava; nada quebra.
- Strings EN e pt-BR em `tool/site/landing/strings.json` com as mesmas chaves (o teste existente confere).
- Fluxo da impeccable: corrigir os achados do detector, nunca suprimir/adiar. Os hooks ficam desligados normalmente (`~/.claude/impeccable-hooks-desligados.json`; nota "Hooks da impeccable" na memória do projeto): religar só durante este trabalho de design e desligar de novo ao fim.
- Todo teste em `tool/site/test` é escrito antes e deve falhar antes da mudança.
- Commits em português, sem `Co-Authored-By`/atribuição ao Claude. Sem push neste plano.

## Review Focus

- `localStorage` que lança (`SecurityError`) no script do `<head>` e no `theme.js`: o site carrega claro e o botão ainda troca. Teste de JS não existe no `tool/site`; cobre-se na verificação manual da Task 3 (bloqueando o storage no navegador) e checando em teste que o snippet usa `try`/`catch`.
- Valor inesperado guardado na chave (`"banana"`): trata como claro.
- Escolher o claro também grava (`"light"`), para sobrepor um escuro anterior.
- 404 e guias de `/docs/` têm o mesmo botão no mesmo lugar (a 404 é estática, fora do `site-header.html`).
- `color-scheme` deve acompanhar o tema (barras de rolagem e campos nativos); sem `light dark` fixo.
- Imagens/páginas de exemplo da landing que dependem do escuro (`.page-dark`, máscara de `.pages`) seguem o `data-theme`, não o sistema.

## Mapa de arquivos

- Modificar: `tool/site/landing/landing-assets/{site,landing,docs}.css` (media query -> `[data-theme="dark"]`, estilo do botão em `site.css`).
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

### Task 2: Botão do tema (cabeçalho compartilhado, 404, strings, a11y)

**Files:**
- Create: `tool/site/landing/landing-assets/theme.js`
- Modify: `partials/site-header.html`, `not-found.html`, `site.css`, `strings.json`, `page.html`, `template.html`
- Test: `tool/site/test/landing_test.dart`, `tool/site/test/build_test.dart`

**Interfaces:**
- Consumes: `data-theme`, chave `galley-theme` (Task 1).
- Produces: chave de string `theme_label` ("Dark theme" / "Tema escuro"), exposta como valor do cabeçalho; botão `<button type="button" class="theme-toggle" aria-pressed="false" aria-label="{{theme_label}}" hidden>` com dois SVG inline (lua e sol, `aria-hidden`); `theme.js` revela o botão, sincroniza `aria-pressed` com `data-theme`, alterna e grava `"dark"`/`"light"` em `try`/`catch`.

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

### Task 3: Design docs, impeccable, Lighthouse e fechamento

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

- Cobertura do spec: padrão claro e `data-theme` (T1), botão/a11y/strings/404 (T2), sem JS, sem piscar, storage indisponível (T1 snippet com `try`, T2 `hidden` e `theme.js`), docs de design, impeccable, Lighthouse e publicação (T3).
- Nomes consistentes: `galley-theme`, `data-theme="dark"`, `theme_init`, `theme_label`, `.theme-toggle`.
