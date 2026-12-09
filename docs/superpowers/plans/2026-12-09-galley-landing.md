# Galley — Landing page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Trocar a landing provisória de `https://galley.eduardoalves.online` por uma landing de verdade em inglês (`/`) e português (`/pt-BR/`), feita com a skill impeccable sobre o gerador Dart existente, com seções de números e vídeo alimentadas por `results.json` e mensagem de "em andamento" enquanto ele não existe.

**Architecture:**
- **Mecânica (testável, `tool/site`):** a landing vira página própria. Um molde HTML (`landing/page.html`) com marcadores `{{chave}}` é preenchido por uma tabela de textos (`landing/strings.json`, um bloco por língua) e por valores calculados no build (versão, quick start lido do trecho, seções de números e vídeo vindas de `partials/`). O `results.json` opcional é validado (`lib/src/results.dart`); um subcomando `site media` baixa o vídeo e confere o sha256 no deploy.
- **Imagens reais:** um pacote de ferramenta novo, `tool/showcase/`, renderiza páginas de vitrine com o motor real do Galley num `flutter test` local e grava PNGs; o WebP otimizado é commitado em `tool/site/landing/assets/showcase/`.
- **Visual (impeccable, code-led):** a skill trabalha direto no molde, nos textos, nos partials e no CSS reais, conferindo sempre a saída gerada (`dart run site`). Uma task produz 2–3 direções renderizadas e **para**; o usuário escolhe; as tasks de build visual partem da escolha.

**Tech Stack:** Dart ≥ 3.13 (`tool/site`: `markdown`, `docs_check` por caminho, `crypto` novo, `test`); Flutter 3.50.1 local para `tool/showcase` (`galley` por caminho, `archive` só em dev); HTML + CSS estáticos, um JS mínimo opcional; GitHub Actions (`site.yml`, `ci.yml`); impeccable 4.13.2 (engine 0.1.36) em `~/.claude/skills/impeccable/`; `cwebp`, `chromium`, `npx lighthouse` só locais, nada disso entra no repositório.

**Spec:** `docs/superpowers/specs/2026-12-09-galley-landing-design.md` (aprovado em 2026-12-09). Leia inteiro antes de qualquer task. Modelo de formato: `docs/superpowers/plans/2026-12-09-galley-beta-0-1-0.md`. Padrão de execução: `.superpowers/HANDOFF-beta-0.1.0.md` da pasta principal do projeto (ondas em worktrees, cherry-pick, ledger, rulings, revisões opus).

**Decisões do plano** (o que o spec deixa ao construtor):
- **D1. Arquivos da landing** em `tool/site/landing/`:
  - `page.html` (molde único das duas línguas), `not-found.html` (404), `strings.json`, `partials/*.html`, `assets/` (copiado para `/landing-assets/`);
  - `landing/index.html` (provisória) sai. `template.html` das docs **não muda**.
  - O gerador copia só `assets/`; `PRODUCT.md`, `DESIGN.md`, `.impeccable/` e o que mais a impeccable criar ali nunca vão para a saída.
- **D2. Tabela de textos em JSON** (`{"en": {…}, "pt-BR": {…}}`), editável sem mexer em Dart. Chaves `^[a-z0-9_]+$`. Valor inserido escapado; só chave terminada em `_html` entra crua (conteúdo do próprio repositório). Chave igual a um valor calculado (D3) é erro de build.
- **D3. Valores calculados** que o molde pode usar: `lang`, `og_locale`, `canonical_url`, `alternate_en_url`, `alternate_pt_url`, `switch_href`, `docs_href`, `stability_href`, `version`, `quick_start`, `benchmarks`, `video`. Marcador sem valor → erro de build (como o `_fill` atual).
- **D4. Erros de entrada viram `StateError`** com o caminho do arquivo na mensagem (`tool/site/landing/results.json: …`, `tool/site/landing/strings.json: …`). O `cli.dart` já converte `StateError` em saída 1 com a mensagem: nenhuma mudança no `cli.dart` para isso.
- **D5. Download do vídeo é subcomando** (`dart run site media --out <site>`), não `curl` no YAML: testável sem rede (download injetado) e reaproveita a validação do `results.json`. Roda no `site.yml` antes do upload e no job `docs` do `ci.yml` (sha divergente quebra já no PR).
- **D6. Caminhos fixos da mídia:** `/media/side-by-side.mp4`, `/media/side-by-side.webm`, `/media/poster.<ext>` (`ext` ∈ `jpg`, `jpeg`, `png`, `webp`, tirada da URL). Definidos uma vez em `results.dart` e usados pelo build e pelo `media`.
- **D7. `results.json` estrito:** chave desconhecida é erro (pega erro de digitação como `methodologyURL`); `video` exige `mp4`, `webm`, `poster` e `caption`; datas `AAAA-MM-DD` válidas, mostradas assim mesmo em `<time datetime>` (sem tabela de meses por língua).
- **D8. Versão** lida do `version:` do `pubspec.yaml` da raiz no build. Selo do publisher como **texto com link** (`https://pub.dev/publishers/eduardoalves.online`), sem imagem de terceiros.
- **D9. Sem requisição a terceiros** na página: nada de fonte web externa, CDN, badge (shields.io) ou analytics. Fonte própria só se subsetada e servida de `/landing-assets/`.
- **D10. Botão copiar sem JS:** o botão nasce com `hidden`; `assets/copy.js` (único `<script>`, `defer`) o mostra e usa `navigator.clipboard`. Sem JS, o comando fica como texto selecionável.
- **D11. Vitrine:** página lógica 400 × 640 a `pixelRatio` 2 (PNG 800 × 1280); WebP `cwebp -q 82 -m 6`, ≤ 150 KiB cada; seis cenas: `latin-hyphenation`, `cjk-ruby`, `arabic-rtl`, `hebrew-rtl`, `dark-theme`, `highlights`. Fontes Noto do sistema (`/usr/share/fonts/noto`, `/usr/share/fonts/noto-cjk`), pasta trocável por `--dart-define=SHOWCASE_FONTS=<dir>`; fontes nunca commitadas.
- **D12. Onde a impeccable trabalha:** sempre com `cwd` em `tool/site/landing/` (o `impeccable context` resolve `projectRoot` = `cwd`). `PRODUCT.md`, `DESIGN.md` e `.impeccable/` ficam ali: dentro de `/tool/`, fora do pacote publicado (`.pubignore`). Build path `code` (spec: "Caminho code-led"), gravado em `.impeccable/config.json`.
- **D13. Rascunho por task** em `<worktree>/.superpowers/rascunho/landing-tN/` (ignorado pelo `.gitignore`; implementadores não escrevem fora do worktree). As direções da Task 6 vão para `<worktree>/.superpowers/rascunho/direcoes/`, e o controlador as copia para `/home/eduardo8006/Documentos/projetos/galley/.superpowers/landing/direcoes/` (fora do repositório versionado, durável entre sessões).
- **D14. Servidor local e portas:** `python3 -m http.server <porta> --bind 127.0.0.1 --directory <site>` em segundo plano, PID guardado em `<rascunho>/http.pid` e parado com `kill "$(cat <rascunho>/http.pid)"` (nunca `pkill`). Portas: T6 8761, T7 8762, T8 8763, T9 8764, T10 8765.
- **D15. Revisão final da impeccable** pelo agente `impeccable-finish-reviewer` e `DESIGN.md` pelo `impeccable-documenter`, ambos **disparados pelo controlador** (agentes novos, sem histórico), com o pacote de entrada que a skill pede (Tasks 9 e 11).
- **D16. Texto de desempenho no README** ("fast and lightweight") não é copiado para a landing; a divergência vai para `docs/PENDENCIAS.md` (Task 11), sem mexer no README aqui.

## Global Constraints

- **Sem `adb` e sem aparelho** (medição do comparativo). Não tocar em `.worktrees/cmp-campanha`, `bench/comparativo` nem no ledger do comparativo.
- **Rotas:** `/` (en) e `/pt-BR/` (pt-BR), com troca de idioma visível nas duas e `<link rel="alternate" hreflang>` entre elas (`en`, `pt-BR`, `x-default` → `/`). `/docs/…`, `/docs/manifest.json`, `/404.html`, `/CNAME`, `/logo/…` continuam nos mesmos caminhos.
- **`/docs/` byte a byte igual** ao gerado antes para o mesmo commit. `tool/site/template.html`, `renderGuide`, `links.dart` e `slug.dart` não mudam de comportamento.
- **Nenhum número, gráfico, porcentagem ou comparação inventada ou de exemplo.** Sem `results.json`, nenhuma afirmação de desempenho ("fast", "lightweight", "rápido", "leve", "N× mais rápido") como fato medido. A copy pode explicar o porquê técnico (sem WebView, layout próprio em Dart) sem quantificar.
- **Proibido na copy:** "Cyrillic and Greek"/"cirílico e grego"; "several times"/"várias vezes".
- **Frase segura das escritas (literal):** en "Latin, horizontal CJK with ruby, Arabic and Hebrew (RTL/bidi), hyphenation in 5 languages"; pt-BR "Escrita latina, CJK horizontal com ruby, árabe e hebraico (RTL/bidi), hifenização em 5 idiomas".
- **Mensagem sem dados (literal):** en "Benchmarks against other Flutter EPUB readers are being measured on a real device. Results will be published here."; pt-BR "Os benchmarks contra outros leitores de EPUB para Flutter estão sendo medidos em um aparelho real. Os resultados serão publicados aqui."
- **Nota de desempenho (literal, com dados):** en "Measured on a {measuredOn}, {date}; methodology and data: {link}"; pt-BR "Medido em um {measuredOn}, {date}; metodologia e dados: {link}".
- **Vídeo:** nunca um player vazio; sem `video` no `results.json`, nenhum `<video>` na página.
- **`results.json` v1** em `tool/site/landing/results.json` (**ausente** neste trabalho), formato do spec: `v`, `campaign`, `measuredOn`, `date`, `methodologyUrl`, `claims[] {id, en, pt}`, `video? {mp4 {url, sha256}, webm {url, sha256}, poster {url, sha256}, caption {en, pt}}`. `v` ≠ 1, campo obrigatório faltando ou URL não-`https` → build falha com mensagem clara.
- **Vídeos e traces não entram no git:** asset da release `bench-competitors-<data>`, baixado no deploy para `build/site/media/` com sha256 conferido; divergente → job falha.
- **Gerador:** saída determinística; a trava de segurança ao apagar a saída fica; `cd tool/site && dart analyze --fatal-infos && dart test` verdes; `dart format --output=none --set-exit-if-changed .` na raiz verde (inclui `tool/`).
- **Sem framework web, Node/npm no repositório, CMS ou analytics.** `npx lighthouse` só como medição local, nada versionado. Sem demo interativa, sem suporte a web no pacote.
- **Funciona sem JavaScript.** JS só o `assets/copy.js` (D10).
- **Qualidade:** contraste AA, foco visível, `alt` em toda imagem, `width`/`height` declarados, `prefers-reduced-motion`, claro/escuro por `prefers-color-scheme`, responsiva do celular (320 px) ao desktop, sem fonte web pesada obrigatória.
- **Metadados:** `<title>`, `description`, Open Graph/Twitter com `https://galley.eduardoalves.online/logo/galley-social-preview.png`, canonical absoluto, hreflang.
- **Cor-base do logo:** azuis `#13B9FD`, `#0175C2`, `#02569B`; acento vermelho `#C62828`/`#E53935`. A direção visual é **escolha do usuário**.
- **Fatos da página:** Android, iOS, Linux, macOS, Windows (sem web); beta 0.x com link para a política de estabilidade (`/docs/en/stability/`, `/docs/pt-BR/stability/`); licença BSD-3-Clause; `flutter pub add galley`.
- **Links fixos:** pub.dev `https://pub.dev/packages/galley`; GitHub `https://github.com/EduardoSA8006/galley`; publisher `https://pub.dev/publishers/eduardoalves.online`; NOTICE `https://github.com/EduardoSA8006/galley/blob/main/NOTICE`; licença `https://github.com/EduardoSA8006/galley/blob/main/LICENSE`.
- **Imagens só reais** do Galley (`tool/showcase`); textos de vitrine em domínio público ou escritos pelo construtor. A suíte golden do pacote não é tocada.
- **Impeccable:** caminho code-led, sem imagem gerada ou paga, sem créditos de serviço externo; `cwd` `tool/site/landing/` (D12).
- **Repositório público:** nada de dado pessoal.
- **Commits** Conventional Commits em pt-BR (`tipo(escopo): descrição`); textos da página en na raiz e pt-BR no espelho; comentários de código em pt-BR.
- **Push e PR** só com OK do usuário; PR único contra a `main`; merge só com CI verde e autorização.

## Review Focus

1. **Quick start com `<`, `>` e `&`** (`State<BookReader>`, `Future<EpubBook>`). Esperado: dentro de `<pre><code>`, escapado; decodificado, igual byte a byte à região `quick-start` de `doc/snippets/quick_start.dart`; nenhuma tag nova aparece no DOM. (Task 1.)
2. **Afirmação do `results.json` com `<`, `&` ou aspas** (ex.: `"<2 s & \"cold\""`). Esperado: texto escapado na página, nunca HTML cru; a página continua válida. (Task 3.)
3. **Página `/pt-BR/` com link para a língua errada.** Esperado: todo link interno da página pt-BR aponta para `/docs/pt-BR/…` ou `/pt-BR/`, exceto a troca de idioma (`/`); o mesmo, espelhado, na página en. (Task 1.)
4. **`results.json` salvo no Windows** (BOM UTF-8 e CRLF). Esperado: lido igual ao mesmo arquivo com LF e sem BOM. (Task 2.)
5. **`site media` interrompido ou com sha divergente.** Esperado: nenhum arquivo parcial ou errado fica em `media/`; saída 1 nomeando o arquivo, o sha esperado e o obtido; rodar de novo funciona. Rodar numa pasta que não é site gerado (sem `CNAME`) → saída 1 sem escrever nada. (Task 5.)

---

## Estrutura de arquivos

```
tool/site/pubspec.yaml                                   # descrição (1), crypto (5)
tool/site/lib/site.dart                                  # exports (2, 5)
tool/site/lib/src/build.dart                             # chama a landing, tira a provisória (1)
tool/site/lib/src/template_fill.dart                     # fillTemplate, saído do _fill (1)
tool/site/lib/src/landing.dart                           # renderLanding, textos, versão, quick start (1); números e vídeo (3)
tool/site/lib/src/results.dart                           # modelo e validação do results.json (2)
tool/site/lib/src/media.dart                             # download e sha256 (5)
tool/site/lib/src/cli.dart                               # subcomando media (5)
tool/site/README.md                                      # landing, results.json, media, showcase (2)
tool/site/test/support/fixture_repo.dart                 # repositório de teste comum (1)
tool/site/test/{build,landing}_test.dart                 # (1)
tool/site/test/results_test.dart                         # (2)
tool/site/test/landing_results_test.dart                 # (3)
tool/site/test/{media,cli}_test.dart                     # (5)
tool/site/landing/index.html                             # removido (1)
tool/site/landing/{page.html,not-found.html,strings.json}            # esqueleto (1); visual (7, 8, 9)
tool/site/landing/partials/{benchmarks-pending,video-pending}.html   # (1); visual (8)
tool/site/landing/partials/{benchmarks,claim,video}.html             # (3); visual (8)
tool/site/landing/assets/{landing.css,copy.js}                       # (1); visual (7, 8, 9)
tool/site/landing/assets/showcase/*.webp                             # (4)
tool/site/landing/{PRODUCT.md,.impeccable/config.json}               # (6)
tool/site/landing/.impeccable/surfaces/*.md                          # contrato da direção (7)
tool/site/landing/{DESIGN.md,.impeccable/design.json}                # (11, documenter)
tool/showcase/**                                                     # (4)
.github/workflows/{site,ci}.yml                                      # passo media (5)
docs/PENDENCIAS.md                                                   # (11)
```

Convenções de teste:
- Testes do gerador: `cd tool/site && dart pub get && dart test`; repositórios de teste em `Directory.systemTemp.createTempSync()`, nunca versionados. Fixture de `results.json` só dentro do teste, nunca como arquivo em `landing/`.
- "FAIL" no passo de falha é erro de compilação (símbolo inexistente) ou de asserção.
- Implementadores rodam os testes focados + `dart analyze --fatal-infos` do pacote tocado; o controlador roda `cd tool/site && dart test` inteiro e o `dart format` da raiz na integração de cada onda.
- Toda task visual termina com `cd tool/site && dart test` verde (paridade, guarda de números, quick start): o visual nunca quebra a mecânica.

---

### Task 1: Esqueleto da landing no gerador (molde, textos en/pt-BR, `/pt-BR/`, quick start)

**Modelo sugerido:** opus (revisão opus)

**Files:**
- Create: `tool/site/lib/src/landing.dart`, `tool/site/lib/src/template_fill.dart`, `tool/site/landing/{page.html,not-found.html,strings.json}`, `tool/site/landing/partials/{benchmarks-pending,video-pending}.html`, `tool/site/landing/assets/{landing.css,copy.js}`, `tool/site/test/support/fixture_repo.dart`, `tool/site/test/landing_test.dart`
- Modify: `tool/site/lib/src/build.dart`, `tool/site/test/build_test.dart`, `tool/site/pubspec.yaml` (só `description`)
- Delete: `tool/site/landing/index.html`

**Interfaces:**
- Produces:
  - `String fillTemplate(String template, Map<String, String> values, {required String name})` em `template_fill.dart`: o `_fill` atual, com `name` na mensagem (`'$name: marcador sem valor: {{x}}'`). O `build.dart` passa `name: 'template.html'` (mesma mensagem de hoje).
  - `typedef LandingFile = ({String path, String html});` e `List<LandingFile> renderLanding(Directory repoRoot)` em `landing.dart`: devolve `index.html`, `pt-BR/index.html` e `404.html`, nessa ordem.
  - `Map<String, Map<String, String>> readLandingStrings(Directory repoRoot)`: lê `strings.json`; `StateError` com `tool/site/landing/strings.json:` e a lista de chaves faltando em cada língua, chave fora de `^[a-z0-9_]+$`, valor não-string ou chave igual a um valor calculado (D3).
  - `String readPackageVersion(Directory repoRoot)`: `^version:\s*(\S+)` (multilinha) do `pubspec.yaml` da raiz; `StateError` se não houver.
  - `String quickStartCode(Directory repoRoot)`: `regionsOf(...)['quick-start']` (de `package:docs_check`) de `doc/snippets/quick_start.dart`; `StateError` se a região não existir.
  - `const String landingAssetsPrefix = '/landing-assets/';` — `assets/**` copiado em ordem de caminho para `<out>/landing-assets/**`.
  - `Directory createFixtureRepo(Directory tmp)` em `test/support/fixture_repo.dart`: a árvore `doc/` atual do `build_test.dart` (movida para cá), `doc/logo/`, `tool/site/template.html` real, **toda** a pasta `tool/site/landing/` real (recursiva), um `pubspec.yaml` com `version: 9.8.7-test` e um `doc/snippets/quick_start.dart` com uma região `quick-start` contendo `final a = <int>[1] && b;`.
- Valores calculados (D3) por língua:

  | chave | en | pt-BR |
  |---|---|---|
  | `lang` | `en` | `pt-BR` |
  | `og_locale` | `en_US` | `pt_BR` |
  | `canonical_url` | `https://galley.eduardoalves.online/` | `https://galley.eduardoalves.online/pt-BR/` |
  | `switch_href` | `/pt-BR/` | `/` |
  | `docs_href` | `/docs/en/` | `/docs/pt-BR/` |
  | `stability_href` | `/docs/en/stability/` | `/docs/pt-BR/stability/` |

  `alternate_en_url`/`alternate_pt_url` iguais nas duas; `version` de `readPackageVersion`; `quick_start` = código escapado; `benchmarks`/`video` = `partials/benchmarks-pending.html`/`partials/video-pending.html` preenchidos com os textos.
- Textos iniciais (`strings.json`): provisórios mas dentro das regras (a copy final vem nas Tasks 7–8). Obrigatórios desde já: `title`, `description`, `tagline` ("A native EPUB reader for Flutter. Pure Dart, no WebView." e equivalente pt-BR), `switch_label` ("Português"/"English"), `scripts_line` (frase segura literal), `benchmarks_pending` (mensagem literal), os oito recursos do README (`feature_1`…`feature_8`), plataformas, status beta, licença, rótulos de rodapé.

- [ ] **Step 0: Linha de base do `/docs/`.** Antes de editar: `cd tool/site && dart pub get && dart run site --commit 0000000000000000000000000000000000000000 --out <rascunho>/site-antes`, depois `(cd <rascunho>/site-antes && find docs -type f | sort | xargs sha256sum) > <rascunho>/docs-antes.sha256`. Guardar o arquivo no relatório da task (o controlador o copia para o ledger).
- [ ] **Step 1: Testes que falham** em `landing_test.dart` (com `createFixtureRepo`) e ajustes no `build_test.dart`:
  - `build_test` usa `createFixtureRepo`; a lista de arquivos da saída passa a ter `404.html`, `index.html`, `pt-BR/index.html` e `landing-assets/copy.js`, `landing-assets/landing.css` (mais o que houver em `assets/`), e nenhum `PRODUCT.md`, `DESIGN.md` ou `.impeccable` em lugar nenhum da saída (criar esses três no repo de teste para provar). O teste "landing provisória" sai.
  - `as duas línguas têm as mesmas chaves`: `readLandingStrings(repoReal)` (o `tool/site` real, `Directory('../..')`) → `keys` de `en` == `keys` de `pt-BR`; um `strings.json` de teste sem uma chave em `pt-BR` → `StateError` cuja mensagem contém `strings.json` e o nome da chave.
  - `chave igual a valor calculado é erro`: `strings.json` de teste com `"version"` → `StateError`.
  - `rotas e língua`: `index.html` tem `<html lang="en">`, `pt-BR/index.html` tem `<html lang="pt-BR">`; os dois têm `hreflang="en"` → `https://galley.eduardoalves.online/`, `hreflang="pt-BR"` → `…/pt-BR/`, `hreflang="x-default"` → `…/`, `rel="canonical"` próprio, `og:image` `https://galley.eduardoalves.online/logo/galley-social-preview.png`, `og:locale` e `<meta name="description"`; nenhum `{{`.
  - **Review Focus 3** `links na língua certa`: em `pt-BR/index.html`, todo `href` que começa com `/docs/` começa com `/docs/pt-BR/`, e o único `href="/"` é a troca de idioma; em `index.html`, espelhado (`/docs/en/`, único `href="/pt-BR/"`).
  - **Review Focus 1** `quick start igual ao trecho`: o conteúdo de `<pre><code…>…</code></pre>` contém `&lt;int&gt;` e `&amp;&amp;`, não contém `<int>`; decodificado (`&lt; &gt; &amp; &quot; &#39; &#47;` e equivalentes), é igual a `regionsOf(fixture)['quick-start']`. Outro teste com o repositório real: igual à região de `doc/snippets/quick_start.dart`.
  - `versão do pubspec`: a página contém `9.8.7-test`; pubspec sem `version:` → `StateError`.
  - `funciona sem JS`: exatamente um `<script`, que é `<script src="/landing-assets/copy.js" defer></script>`; nenhum atributo `on[a-z]+=`; o botão de copiar tem `hidden`; o texto `flutter pub add galley` aparece fora de `<script>`.
  - `imagens`: todo `<img` tem `alt="…"` não vazio, `width` e `height`; todo `src`/`href` que começa com `/landing-assets/` existe na saída.
  - `sem números sem dados` (guarda; função `List<String> performanceFigures(String html)` em `test/support/fixture_repo.dart`): tira `<pre>…</pre>`, `<code>…</code>`, `<script>…</script>`, as tags e a versão; procura `\d+(?:[.,]\d+)*\s*(?:×|x\b|%|ms\b|s\b|fps\b|[KM]i?B\b)` ("beta 0.x" não casa). Em `index.html` e `pt-BR/index.html` → lista vazia. E nos valores de `strings.json` real, nenhuma ocorrência (sem caixa, `unicode: true`) de `\bfast(er|est)?\b`, `\blightweight\b`, `\bblazing\b`, `\brápid[oa]s?\b`, `\bveloz\b`, `\bleves?\b`, `\bcyrillic\b`, `\bgreek\b`, `\bcirílico\b`, `\bgrego\b`, `several times`, `várias vezes`.
  - `404 com a identidade nova`: `404.html` liga `/landing-assets/landing.css`, tem links para `/docs/en/`, `/docs/pt-BR/`, `/` e `/pt-BR/`, e não usa o `template.html`.
  - `docs inalteradas pela landing`: `docs/en/getting-started/index.html` gerado é igual a `fillTemplate(template, {...})` do jeito de hoje — basta manter os testes atuais de docs verdes sem mudar nenhuma expectativa deles.
  - O teste de determinismo atual continua (agora cobre `pt-BR/` e `landing-assets/`).
- [ ] **Step 2:** FAIL (`cd tool/site && dart test`).
- [ ] **Step 3: Implementar.** `build.dart` chama `renderLanding` e grava os três arquivos, copia `landing/assets/**` (lista ordenada, bytes) e deixa de gerar a landing provisória e o 404 pelo `template.html`. A 404 é simples e bilíngue, como hoje, com o CSS da landing. `copy.js` mínimo (mostra o botão, copia, anuncia "Copied"/"Copiado" por `aria-live`; textos vindos de `data-` no HTML). CSS provisório funcional (legível claro/escuro, sem pretensão visual). Atualizar a `description` do `pubspec.yaml` e os comentários de `build.dart` que falam da "landing provisória".
- [ ] **Step 4:** PASS: `cd tool/site && dart analyze --fatal-infos && dart test`.
- [ ] **Step 5: `/docs/` igual.** `dart run site --commit 0000000000000000000000000000000000000000 --out <rascunho>/site-depois`, depois `(cd <rascunho>/site-depois && sha256sum -c <rascunho>/docs-antes.sha256 --quiet)` → sem saída, código 0.
- [ ] **Step 6: Commit** `feat(site): landing própria em en e pt-BR com tabela de textos e quick start do trecho`

---

### Task 2: Modelo e validação do `results.json` (+ README do gerador)

**Modelo sugerido:** sonnet (revisão opus: guarda contra número inventado)

**Files:**
- Create: `tool/site/lib/src/results.dart`, `tool/site/test/results_test.dart`, `tool/site/README.md`
- Modify: `tool/site/lib/site.dart` (exports e comentário da biblioteca)

**Interfaces:**
- Produces (em `results.dart`, exportados por `site.dart`):
  - `const String resultsPath = 'tool/site/landing/results.json';`
  - `final class MediaRef { final Uri url; final String sha256; final String localPath; }` — `localPath` pela D6.
  - `final class LandingVideo { final MediaRef mp4, webm, poster; final String captionEn, captionPt; String caption(String lang); }`
  - `final class LandingClaim { final String id, en, pt; String text(String lang); }` — `lang` é `en` ou `pt-BR`.
  - `final class LandingResults { final String campaign, measuredOn, date; final Uri methodologyUrl; final List<LandingClaim> claims; final LandingVideo? video; }`
  - `LandingResults parseResults(String source, {String path = resultsPath})` — `FormatException('$path: <campo>: <motivo>')`.
  - `LandingResults? readResults(Directory repoRoot)` — `null` se o arquivo não existe; senão `parseResults`, com `FormatException` convertida em `StateError` com a mesma mensagem (D4).
- Regras (D7): raiz e objetos sem chave desconhecida; `v` == 1 (inteiro); `campaign`, `measuredOn` strings não vazias; `date` `^\d{4}-\d{2}-\d{2}$` e data real (`2026-02-30` é erro); `methodologyUrl` e toda `url` com esquema `https`, host não vazio e sem `userInfo`; `sha256` `^[0-9a-f]{64}$`; `claims` lista não vazia, `id` `^[a-z0-9-]+$` sem repetição, `en`/`pt` não vazios depois de `trim`; `video` opcional, mas, se presente, com `mp4`, `webm`, `poster` e `caption {en, pt}`; extensão do `poster` pela D6.

- [ ] **Step 1: Testes que falham** em `results_test.dart` (JSON montado no teste a partir de um mapa válido base):
  - válido completo → campos lidos; `video.mp4.localPath == '/media/side-by-side.mp4'`, `poster.localPath == '/media/poster.jpg'` para URL `…/poster.jpg`; `claims.first.text('pt-BR') == <pt>`.
  - válido sem `video` → `video == null`.
  - cada erro dá `FormatException` cuja mensagem contém `results.json` e o nome do campo: `v: 2`; `v: "1"`; sem `claims`; `claims: []`; `id` repetido; `methodologyUrl` `http://…`; `url` `https://user@host/x`; `sha256` com maiúsculas ou 63 caracteres; `date: "2026-02-30"`; `date: "12/12/2026"`; `video` sem `webm`; `caption` sem `pt`; poster `.gif`; chave desconhecida `methodologyURL`; JSON malformado.
  - **Review Focus 4** `BOM e CRLF`: o mesmo JSON com `﻿` no início e `\r\n` → mesmo resultado do original.
  - `readResults`: repositório sem o arquivo → `null`; arquivo inválido → `StateError` com `tool/site/landing/results.json`.
- [ ] **Step 2:** FAIL (`cd tool/site && dart test test/results_test.dart`).
- [ ] **Step 3: Implementar** `results.dart` com `dart:convert` (sem dependência nova).
- [ ] **Step 4: `tool/site/README.md`** (pt-BR, curto): como gerar (`dart run site --commit … --out …`); arquivos da landing (D1, D2, D3, partials); formato v1 do `results.json` com exemplo e as regras acima; modo "em andamento" quando ausente; que a conversão `claims.json → results.json` do comparativo fica para quando ele for mergeado; subcomando `dart run site media --out <site>` (D5, D6, comportamento da Task 5); de onde vêm as imagens (`tool/showcase`, Task 4).
- [ ] **Step 5:** PASS (`dart analyze --fatal-infos && dart test`).
- [ ] **Step 6: Commit** `feat(site): formato e validação do results.json da landing`

---

### Task 3: Números e vídeo na página a partir do `results.json`

**Modelo sugerido:** sonnet (revisão opus)

**Files:**
- Create: `tool/site/landing/partials/{benchmarks,claim,video}.html`, `tool/site/test/landing_results_test.dart`
- Modify: `tool/site/lib/src/landing.dart`

**Interfaces:**
- Consumes: `readResults`, `LandingResults`, `LandingClaim.text`, `LandingVideo.caption`, `MediaRef.localPath` (Task 2); `renderLanding`, `fillTemplate`, `createFixtureRepo`, `performanceFigures` (Task 1).
- Produces: `renderLanding(repoRoot)` (mesma assinatura) preenche `benchmarks` com `partials/benchmarks.html` (lista de `claim.html`, um por afirmação, texto escapado, mais a nota de desempenho literal com `measuredOn`, `<time datetime="{date}">{date}</time>` e `<a href="{methodologyUrl}">`) e `video` com `partials/video.html` (`<video controls preload="none" poster="{poster}" width height>` com `<source src="/media/side-by-side.webm" type="video/webm">` e `…mp4" type="video/mp4">`, mais a legenda da língua). Sem `results.json` → os partials "pending" da Task 1. Com `results.json` sem `video` → `partials/video-pending.html`. Erro de validação → `StateError` (D4) e nenhuma página escrita.

- [ ] **Step 1: Testes que falham** em `landing_results_test.dart` (fixture escrita no repo de teste em `tool/site/landing/results.json`, texto claramente de teste: `"FIXTURE claim en"`):
  - sem arquivo → as duas páginas contêm a mensagem literal da língua, nenhum `<video`, `performanceFigures` vazio.
  - com claims e vídeo → en contém o texto en de cada claim, a nota "Measured on a Samsung Galaxy A13, " + `<time datetime="2026-12-12">`, o link da metodologia, `<video`, os dois `<source>` com `/media/…` e o `poster`; pt-BR contém os textos `pt`, "Medido em um Samsung Galaxy A13, " e a legenda pt; nenhuma página contém a mensagem de "em andamento" de números.
  - com claims sem vídeo → nenhum `<video`, mensagem curta de vídeo presente, claims presentes.
  - **Review Focus 2** claim `"<b>2×</b> & \"cold\""` → a página contém `&lt;b&gt;` e não contém `<b>2×`.
  - inválido (`v: 2`) → `buildSite` lança `StateError` com `results.json`; e `runSite([...,'--repo', repo])` sai 1 com a mensagem no `err`.
  - determinismo com `results.json`: duas gerações dão os mesmos bytes.
- [ ] **Step 2:** FAIL (`dart test test/landing_results_test.dart`).
- [ ] **Step 3: Implementar.** Markup dos partials semântico e simples (o visual vem na Task 8); a nota de desempenho fica dentro da seção de números, junto das afirmações.
- [ ] **Step 4:** PASS (`dart analyze --fatal-infos && dart test`).
- [ ] **Step 5: Commit** `feat(site): afirmações e vídeo do comparativo na landing quando houver results.json`

---

### Task 4: `tool/showcase` — páginas de vitrine renderizadas pelo Galley

**Modelo sugerido:** opus (revisão opus: imagem precisa ser real e fiel)

**Files:**
- Create: `tool/showcase/{pubspec.yaml,pubspec.lock,analysis_options.yaml,.gitignore,export.sh}`, `tool/showcase/lib/scenes.dart`, `tool/showcase/lib/epub.dart`, `tool/showcase/test/render_test.dart`, `tool/site/landing/assets/showcase/{latin-hyphenation,cjk-ruby,arabic-rtl,hebrew-rtl,dark-theme,highlights}.webp`

**Interfaces:**
- Produces:
  - `pubspec.yaml`: `name: showcase`, `publish_to: none`, SDK como o do pacote; `dependencies: flutter, galley: {path: ../..}`; `dev_dependencies: flutter_test, flutter_lints, archive`. `.gitignore` com `build/`.
  - `final class ShowcaseScene { final String name; final String lang; final String css; final String xhtmlBody; final ReaderPreferences preferences; final List<String> fallbackFamilies; }` e `const List<ShowcaseScene> kScenes` com as seis cenas (D11), em `scenes.dart`, cada texto com a origem num comentário (domínio público ou escrito pelo construtor).
  - `Uint8List buildSceneEpub(ShowcaseScene scene)` em `epub.dart`: EPUB 3 mínimo (`mimetype` armazenado e primeiro, `container.xml`, OPF, nav, um XHTML), via `archive`.
  - `render_test.dart`: para cada cena, um `testWidgets` que registra as fontes da pasta `SHOWCASE_FONTS` (padrão `/usr/share/fonts`) com o `FontLoader` público do Flutter (como o guia `doc/en/themes-and-preferences.md` mostra para fontes do app), abre o livro com `EpubBook.fromBytes`, monta `GalleyReader` num `RepaintBoundary` com `tester.view.physicalSize = Size(800, 1280)` e `devicePixelRatio = 2`, espera `ReaderReady` como `test/api/public_usage_test.dart` (`runAsync` + `pump`), captura `toImage(pixelRatio: 2)` e grava `<SHOWCASE_OUT>/<name>.png` (padrão `build/showcase`). Só API pública (`package:galley/galley.dart`).
  - `export.sh`: `flutter test test/render_test.dart` e, para cada PNG, `cwebp -q 82 -m 6 <png> -o ../site/landing/assets/showcase/<name>.webp`; falha se algum WebP passar de 150 KiB.
- Cenas: `latin-hyphenation` (inglês, justificado, `hyphens: auto`, `lang="en"`; ver palavras hifenizadas no fim de linha); `cjk-ruby` (japonês horizontal com `<ruby>`, ex. início de *Wagahai wa neko de aru*, Natsume Sōseki, domínio público); `arabic-rtl` e `hebrew-rtl` (texto RTL com um trecho latino no meio para mostrar bidi); `dark-theme` (a cena latina com `ReaderTheme` escuro); `highlights` (cena latina com `controller.highlights` de dois `HighlightStyle` diferentes, posições achadas pela busca pública `GalleySearch` em trechos conhecidos).

- [ ] **Step 1: Teste que falha.** `render_test.dart` com a primeira cena e uma asserção de que o PNG existe, tem 800 × 1280 e não é de cor única (amostrar pixels decodificando com `ui.instantiateImageCodec`). FAIL por símbolo inexistente (`cd tool/showcase && flutter pub get && flutter test`).
- [ ] **Step 2: Implementar** `epub.dart`, `scenes.dart` e o teste para as seis cenas. Fontes: `noto/NotoSerif-{Regular,Italic,Bold}.ttf`, `noto/NotoNaskhArabic-Regular.ttf`, `noto/NotoSerifHebrew-Regular.ttf`, `noto-cjk/NotoSerifCJK-Regular.ttc`. Se o motor recusar o `.ttc`, baixar o OTF da Noto Serif JP do repositório `notofonts`/`google/fonts` para `tool/showcase/build/fonts/` (ignorado) e registrar URL e motivo no relatório.
- [ ] **Step 3:** PASS (`flutter test`) e `flutter analyze --fatal-infos` em `tool/showcase`.
- [ ] **Step 4: Conferir a olho** cada PNG: hifenização visível na latina; ruby sobre os kanji; árabe ligado e da direita para a esquerda; hebraico RTL; tema escuro legível; destaques nas palavras certas. Imagem errada é refeita, nunca retocada.
- [ ] **Step 5: Exportar** `./export.sh` → seis WebP ≤ 150 KiB. Anotar no relatório tamanho de cada um e o `width`/`height` de exibição recomendado (400 × 640 em CSS).
- [ ] **Step 6: Commit** `feat(showcase): páginas de vitrine renderizadas pelo Galley para a landing`

---

### Task 5: Subcomando `site media` e passo nos workflows

**Modelo sugerido:** sonnet (revisão opus: workflow de deploy)

**Files:**
- Create: `tool/site/lib/src/media.dart`, `tool/site/test/media_test.dart`
- Modify: `tool/site/lib/src/cli.dart`, `tool/site/test/cli_test.dart`, `tool/site/lib/site.dart`, `tool/site/pubspec.yaml` (`crypto`, mesma faixa do `tool/docs_check`), `.github/workflows/site.yml`, `.github/workflows/ci.yml` (job `docs`)

**Interfaces:**
- Consumes: `readResults`, `LandingVideo`, `MediaRef` (Task 2).
- Produces:
  - `typedef Downloader = Future<List<int>> Function(Uri url);`
  - `Future<List<String>> fetchMedia({required Directory repoRoot, required Directory siteOut, required Downloader download, int maxBytes = 50 * 1024 * 1024})` → caminhos gravados (vazio se não há `results.json` ou `video`). `StateError` se `siteOut` não tem `CNAME`, se um download falha, passa de `maxBytes` ou tem sha divergente (`'<localPath>: sha256 esperado <a>, obtido <b>'`). Grava em arquivo temporário na mesma pasta e só renomeia depois do sha conferido; em erro, apaga o temporário.
  - `Downloader httpDownloader({Duration timeout = const Duration(minutes: 2)})`: `HttpClient`, segue redirecionamentos, status ≠ 200 → `StateError`.
  - CLI: `dart run site media --out <dir> [--repo <dir>]`; saída 0 (baixado ou nada a fazer, com uma linha dizendo qual), 1 (`StateError`/`FileSystemException`), 64 (uso). O comando sem subcomando continua igual.

- [ ] **Step 1: Testes que falham** (`media_test.dart`, com `Downloader` falso em memória; `cli_test.dart`):
  - sem `results.json` → `[]`, nada criado em `media/`; com `results.json` sem `video` → `[]`.
  - com vídeo e bytes certos → `media/side-by-side.mp4`, `.webm` e `poster.jpg` com os bytes; nenhum arquivo extra em `media/`.
  - **Review Focus 5:** sha divergente no `webm` → `StateError` com `side-by-side.webm`, o esperado e o obtido; nenhum `side-by-side.webm` nem temporário sobra; rodar de novo com bytes certos funciona. Download que lança no meio → nenhum arquivo daquele item. `siteOut` sem `CNAME` → `StateError` e nada escrito. Resposta maior que `maxBytes` → `StateError`.
  - CLI: `media` sem `--out` → 64; `media --out <site sem results>` → 0 e a linha "nada a baixar"; o teste atual do comando principal continua.
- [ ] **Step 2:** FAIL (`dart test test/media_test.dart test/cli_test.dart`).
- [ ] **Step 3: Implementar** `media.dart` e o roteamento do subcomando no `cli.dart` (primeiro argumento `media`).
- [ ] **Step 4: Workflows.** Em `site.yml`, depois de "Gerar o site", passo "Baixar o vídeo do comparativo (se houver)": `working-directory: tool/site`, `run: dart run site media --out ../../build/site`. No job `docs` do `ci.yml`, o mesmo depois de "Gerar o site (sem publicar)". Comentário curto em pt-BR explicando D5.
- [ ] **Step 5:** PASS (`dart analyze --fatal-infos && dart test`) e `dart run site media --out <rascunho>/site` num site gerado → 0, "nada a baixar".
- [ ] **Step 6: Commit** `feat(site): subcomando media baixa o vídeo do comparativo com sha256 conferido`

---

### Task 6: Impeccable — contexto do produto e 2–3 direções visuais renderizadas (PARA para o usuário)

**Modelo sugerido:** opus (sem revisão de código: a entrega é escolha do usuário; o controlador confere o `PRODUCT.md` contra o spec)

**Files:**
- Create: `tool/site/landing/PRODUCT.md`, `tool/site/landing/.impeccable/config.json`
- Rascunho (não commitado): `<worktree>/.superpowers/rascunho/direcoes/**` (D13)

**Interfaces:**
- Consumes: saída do gerador com as Tasks 1–4 integradas (molde, textos, modo "em andamento", imagens da vitrine).
- Produces (para a Task 7 e para o controlador): `direcoes/HAND.md` com, por carta: letra (A, B, C), nome, `kind` (`assigned`/`dealt`/`challenger` + `catalogId`), mundo (paleta e linguagem de componentes), FIRST VIEWPORT, caminho do visitante, interação assinatura, risco honesto, caminhos dos screenshots e do QUALITY BAR quando houver; a linha `SEED REFERENCE` impressa pelo `concept-seed` (nunca a chave crua); as cartas recusadas em uma linha cada; a "standing exit"; as suposições marcadas no `PRODUCT.md`; e o parágrafo `TELEMETRY_NOTICE` que o `impeccable context` imprimir, palavra por palavra, para o controlador repassar.

- [ ] **Step 1: Contexto.** `cd tool/site/landing && ~/.claude/skills/impeccable/scripts/impeccable context`. Seguir o que imprimir (sem rodar de novo). Ler `~/.claude/skills/impeccable/reference/init.md`.
- [ ] **Step 2: `init` sem entrevista ao vivo.** O subagente não tem ferramenta de pergunta; pela própria `AUTONOMY_DIRECTIVE_CHECK` da skill, infere do brief: o brief é o spec aprovado. Escrever `PRODUCT.md` com as seções do `init.md` (Platform `web`; Stack HTML/CSS estático gerado por Dart; Users: desenvolvedores Flutter avaliando leitor de EPUB; Purpose; Positioning; Evidence on Hand: logo, imagens da vitrine, sem números ainda; Brand Commitments: cores do logo, sem números inventados; Accessibility). Toda suposição além do spec marcada `(assumption)`. Gravar `.impeccable/config.json` com `"buildPath": "code"` (escolha do usuário no spec).
- [ ] **Step 3: Gerar e servir.** `cd tool/site && dart run site --commit landing --out <rascunho>/site` e servidor na porta 8761 (D14).
- [ ] **Step 4: Rolagem.** Ler `reference/new-work.md` e `reference/new-work-world.md`; fazer os passos 1–3 do mundo (mecanismo único, sete candidatos de três famílias de material, direções completas); rodar `~/.claude/skills/impeccable/scripts/impeccable concept-seed --scope direction --mode persuade` (com `cwd` em `tool/site/landing`) e seguir o que imprimir (MODE RULES, PRESENTATION, pesagem dos challengers). Montar a mão: 2–3 cartas cheias + a "standing exit" + recusadas compactas. Sem geração de imagem: nenhuma `comp`.
- [ ] **Step 5: Renderizar cada carta cheia sobre a saída gerada.** Ler `reference/craft-floor.md` antes de editar. Para cada letra, copiar `<rascunho>/site` para `direcoes/<letra>/site/` e reestilizar **só a cópia** (`index.html` e um CSS próprio em `landing-assets/`): primeira dobra + começo da seção seguinte, com a copy real do `strings.json` e as imagens reais da vitrine. Servir a cópia e capturar: `~/.claude/skills/impeccable/scripts/impeccable shot http://127.0.0.1:8761/ --viewport 1440x900,390x844 --full --out direcoes/<letra>/shots`. Abrir cada imagem e conferir que mostra o que o nome diz (sem área preta, sem seção errada).
- [ ] **Step 6: Página de decisão pronta para o controlador.** Escrever `direcoes/payload.json` no formato de `impeccable serve-question --schema`, com cada carta trazendo o `html` da primeira dobra renderizada no Step 5 e `buildPath` `code` (sem geração de imagem não há alternância). Conferir o formato pelo `--schema`; **não** iniciar a página (`--start`) nem esperar (`--wait`).
- [ ] **Step 7: `HAND.md`** (Interfaces acima) e parar o servidor.
- [ ] **Step 8: Commit** só `PRODUCT.md` e `.impeccable/config.json`: `docs(landing): contexto de produto da impeccable`.
- [ ] **Step 9: PARAR.** Nada de contrato de direção, nada de build. O relatório diz onde estão `HAND.md`, `payload.json` e os screenshots.

> **PONTO DE PARADA (controlador):**
> 1. Copiar `<worktree-da-task-6>/.superpowers/rascunho/direcoes/` para `/home/eduardo8006/Documentos/projetos/galley/.superpowers/landing/direcoes/`.
> 2. Repassar ao usuário, na primeira mensagem sobre a impeccable, o `TELEMETRY_NOTICE` palavra por palavra.
> 3. Levar ao usuário as cartas (screenshots desktop e celular de cada letra, uma linha por campo do `HAND.md`) e, se ele quiser comparar no navegador, iniciar `cd <worktree>/tool/site/landing && ~/.claude/skills/impeccable/scripts/impeccable serve-question --start --payload <…>/direcoes/payload.json` e esperar com `--wait`.
> 4. Pedir também a confirmação do `PRODUCT.md` (as linhas `(assumption)`). Correção dele vira commit na Task 7.
> 5. O usuário escolhe uma carta, pede ajuste ("steer") ou nova rolagem. Nova rolagem → reabrir a Task 6 a partir do Step 4 (o `concept-seed` elimina as já mostradas). Registrar a escolha no ledger como decisão do usuário. Nenhuma task visual começa antes disso.

---

### Task 7: Contrato da direção e primeira dobra (hero)

**Modelo sugerido:** opus (revisão opus + controlador confere screenshots)

**Files:**
- Create: `tool/site/landing/.impeccable/surfaces/<nome que o surface-brief der>.md`
- Modify: `tool/site/landing/{page.html,strings.json}`, `tool/site/landing/assets/{landing.css,copy.js}`, `tool/site/landing/PRODUCT.md` (só se o usuário corrigiu)

**Interfaces:**
- Consumes: a carta escolhida (letra, `HAND.md`, screenshots) e as correções do `PRODUCT.md`, passadas pelo controlador; valores calculados (D3); `copy.js` (D10).
- Produces: estrutura do `page.html` com âncoras estáveis para as seções: `#benchmarks`, `#video`, `#scripts`, `#features`, `#quick-start`, `#platforms`; seletor do comando de instalação `[data-install]` e do bloco de tese do hero `[data-thesis]` (usados no `first-viewport` das Tasks 7 e 9). Novas chaves de texto entram nas duas línguas no mesmo commit.

- [ ] **Step 1: Contexto.** `cd tool/site/landing && ~/.claude/skills/impeccable/scripts/impeccable context --target page.html`. Ler `reference/new-work.md` (passos 4–6) e, ao travar o mundo, o QUALITY BAR da carta.
- [ ] **Step 2: Contrato.** Escrever o `## Direction contract` com os seis blocos (THESIS, OWN-WORLD, STORY, FIRST VIEWPORT, FORM com o `seed:` da `SEED REFERENCE` do `HAND.md`, e a linha FINISH literal da skill) num arquivo de rascunho e gravar com `~/.claude/skills/impeccable/scripts/impeccable surface-brief write page.html <arquivo>`; reler com `surface-brief read page.html` e conferir os seis blocos e o `seed:`. FIRST VIEWPORT nomeia a interação assinatura e onde fica `flutter pub add galley`.
- [ ] **Step 3: Ler `reference/craft-floor.md`** imediatamente antes de editar.
- [ ] **Step 4: Construir esqueleto + hero** no molde, nos textos e no CSS reais: logo (`/logo/galley-logo.svg`), nome, frase de posicionamento, comando com botão copiar, links Docs e GitHub, versão `{{version}}`, publisher em texto (D8), troca de idioma. Copy en e pt-BR finais do hero, dentro das regras globais.
- [ ] **Step 5: Ver a saída gerada.** `dart run site --commit landing --out <rascunho>/site`, servidor na 8762, `impeccable shot http://127.0.0.1:8762/ --viewport 1440x900,390x844 --out <rascunho>/shots` e o mesmo para `/pt-BR/`. Corrigir o que uma olhada mostra, em lote, e olhar de novo uma vez.
- [ ] **Step 6:** `cd tool/site && dart test` verde (paridade, sem números, quick start, sem JS). Parar o servidor.
- [ ] **Step 7: Commit** `feat(landing): contrato da direção e primeira dobra`. Relatório com os caminhos dos screenshots (o controlador os mostra ao usuário se quiser opinião antes da Task 8).

---

### Task 8: Seções da landing (números, vídeo, escritas, recursos, quick start, plataformas, rodapé)

**Modelo sugerido:** opus (revisão opus)

**Files:**
- Modify: `tool/site/landing/{page.html,strings.json}`, `tool/site/landing/partials/*.html`, `tool/site/landing/assets/landing.css`

**Interfaces:**
- Consumes: contrato da Task 7 (`surface-brief read page.html`), âncoras da Task 7, imagens `assets/showcase/*.webp` (Task 4), partials (Tasks 1 e 3).
- Produces: as seções 2–8 do spec, na ordem do spec ou na que o contrato justificar; o visual dos **dois estados** de números/vídeo (sem dados e com dados).

- [ ] **Step 1:** `impeccable context --target page.html` (com `cwd` em `tool/site/landing`); reler o contrato; ler `reference/craft-floor.md`.
- [ ] **Step 2: Construir** as seções:
  - números (`#benchmarks`) e vídeo (`#video`): estado "em andamento" com a mensagem literal; o vídeo sem dados some ou mostra a mesma mensagem curta (decisão de layout desta task, registrada no relatório);
  - escritas (`#scripts`): as seis imagens da vitrine em `<figure>` com `alt` descritivo nas duas línguas, `width`/`height`, `loading="lazy"` e `decoding="async"` fora da primeira dobra; a frase segura literal;
  - recursos (`#features`): os oito pontos do README, sem afirmação de desempenho;
  - quick start (`#quick-start`): `flutter pub add galley` + `{{quick_start}}` + link para o guia de primeiros passos da língua;
  - plataformas e status (`#platforms`): as cinco plataformas, "web not supported", beta 0.x com link de estabilidade, BSD-3-Clause;
  - rodapé: Docs en/pt-BR, pub.dev, GitHub, publisher, NOTICE, licença.
- [ ] **Step 3: Estado com dados.** Copiar o repositório para `<rascunho>/repo` (`rsync -a --exclude .git --exclude .dart_tool --exclude build`), pôr lá um `tool/site/landing/results.json` de exemplo com textos `FIXTURE …` e URLs `https://example.invalid/…` (sha de 64 zeros), gerar com `--repo <rascunho>/repo` e capturar. Esse arquivo nunca entra no repositório.
- [ ] **Step 4: Ver a saída gerada** (porta 8763): `impeccable shot … --viewport 1440x900,390x844 --full` de `/`, `/pt-BR/` e do estado com dados. Um lote de correções, uma olhada de confirmação.
- [ ] **Step 5:** `cd tool/site && dart test` verde. Parar o servidor.
- [ ] **Step 6: Commit** `feat(landing): seções de números, escritas, recursos, quick start e plataformas`

---

### Task 9: Movimento, responsivo, 404, desempenho e revisão final da impeccable

**Modelo sugerido:** opus (revisão: `impeccable-finish-reviewer` disparado pelo controlador, D15; `impeccable-motion-reviewer` se houver movimento além de transições simples)

**Files:**
- Modify: `tool/site/landing/{page.html,not-found.html,strings.json}`, `tool/site/landing/partials/*.html`, `tool/site/landing/assets/{landing.css,copy.js}`
- Rascunho: `tool/site/landing/.impeccable/review/` (ignorado pela própria skill)

**Interfaces:**
- Consumes: contrato (Task 7), página das Tasks 7–8.
- Produces: `.impeccable/review/desktop.png`, `mobile.png`, `user-320.png`; relatório Lighthouse local; lista de achados do `detect` não mecânicos (para o revisor).

- [ ] **Step 1:** `impeccable context --target page.html`; ler `reference/animate.md` e `reference/adapt.md` (comandos `animate` e `adapt` da tabela da skill) e `reference/craft-floor.md`.
- [ ] **Step 2: Movimento e responsivo.** Movimento da interação assinatura do contrato, tudo desligado em `prefers-reduced-motion: reduce`; claro/escuro por `prefers-color-scheme`; layout de 320 px a desktop largo sem rolagem horizontal (comando de instalação e botão incluídos); foco visível em todo link e botão. 404 com a identidade nova, bilíngue.
- [ ] **Step 3: Desempenho e acessibilidade, local.** Site gerado servido na 8764. `CHROME_PATH=/usr/bin/chromium npx --yes lighthouse@latest http://127.0.0.1:8764/ --only-categories=performance,accessibility --chrome-flags="--headless=new" --output=json --output-path=<rascunho>/lh-root.json` e o mesmo para `/pt-BR/`. Meta: desempenho ≥ 95 e acessibilidade ≥ 95 nas duas. Abaixo disso: ler `reference/optimize.md` e corrigir (CSS crítico, imagens, fonte). Anotar a versão do Lighthouse e as notas. Se o `npx` for bloqueado no worktree, anotar e deixar a medição para a Task 10 (rodada pelo controlador fora do sandbox).
- [ ] **Step 4: Sem JS.** `chromium --headless=new --blink-settings=scriptEnabled=false --window-size=1440,6000 --screenshot=<rascunho>/sem-js.png http://127.0.0.1:8764/` → todo o conteúdo visível, botão de copiar ausente, nada quebrado.
- [ ] **Step 5: Inspeção da skill.** Assentar ou desligar animações de entrada antes de capturar. `~/.claude/skills/impeccable/scripts/impeccable first-viewport http://127.0.0.1:8764/ --thesis "[data-thesis]" --action "[data-install]" --viewport 1440x900 --viewport 390x844 --viewport 320x640 --capture .impeccable/review` (renomear a captura de 320 para `user-320.png` se a ferramenta não o fizer). Percorrer estados: foco, hover, botão copiado, troca de idioma, tema escuro. Abrir cada captura e validá-la. Um lote de correções, uma recaptura.
- [ ] **Step 6: Detector.** `~/.claude/skills/impeccable/scripts/impeccable detect --json page.html not-found.html partials assets` (com `cwd` em `tool/site/landing`); corrigir o que é mecânico; listar o resto no relatório.
- [ ] **Step 7:** `cd tool/site && dart test` verde. Parar o servidor.
- [ ] **Step 8: Commit** `feat(landing): movimento, responsivo, 404 e ajustes de desempenho`
- [ ] **Step 9: Revisão final da impeccable (controlador).** Disparar `impeccable-finish-reviewer` novo, sem histórico, com: o pedido (spec + carta escolhida), respostas confirmadas, caminho do artefato (`tool/site/landing/page.html` e a saída gerada), screenshots de `.impeccable/review/` (todos obrigatórios), o contrato, os achados restantes do `detect`, o QUALITY BAR da carta, a primeira dobra da carta escolhida como referência de crítica (não é comp aprovada), o caminho de `~/.claude/skills/impeccable/reference/craft-floor.md`, e a linha "build code-led; sem geração de imagem". Agir pela palavra de disposição: `recapture` / `rebuild` / `fix` (lote único na Task 9 reaberta, recaptura, veredito do mesmo revisor) / `ship`. Sessão com o usuário presente: depois de duas rodadas com itens abertos, a tabela vai ao usuário. **Critério 5 do spec = veredito `ship` sem achado material.**

---

### Task 10: Aceite final (verificações dos critérios do spec)

**Modelo sugerido:** sonnet (revisão sonnet). Roda **sem** worktree isolado, na `feat/landing` integrada, para poder usar `npx`, `chromium` e `git worktree`.

**Files:**
- Nenhum arquivo do repositório muda. Se algo falhar, volta para a task dona (9 para visual/desempenho; 1–5 para mecânica) e o aceite roda de novo.

- [ ] **Step 1: Mecânica.** `cd tool/site && dart pub get && dart analyze --fatal-infos && dart test`; `cd tool/showcase && flutter analyze --fatal-infos`; na raiz `dart format --output=none --set-exit-if-changed .`. Tudo 0.
- [ ] **Step 2: `/docs/` byte a byte (critério 1).** `git worktree add <rascunho>/wt-main main`; gerar as duas com o mesmo `--commit $(git rev-parse HEAD)`: `(cd <rascunho>/wt-main/tool/site && dart pub get && dart run site --commit <sha> --out <rascunho>/site-main)` e `(cd tool/site && dart run site --commit <sha> --out <rascunho>/site-branch)`; `diff -r <rascunho>/site-main/docs <rascunho>/site-branch/docs` → sem saída; `cmp` de `CNAME` e de `logo/*` → iguais. Depois `git worktree remove <rascunho>/wt-main`.
- [ ] **Step 3: Determinismo.** Gerar duas vezes para pastas diferentes com o mesmo commit; `diff -r` → sem saída.
- [ ] **Step 4: Sem dados, sem números (critério 2).** `test -f tool/site/landing/results.json` → falso; `grep -c 'being measured on a real device' <site>/index.html` ≥ 1, o mesmo para a frase pt-BR em `<site>/pt-BR/index.html`; `grep -c '<video' <site>/index.html <site>/pt-BR/index.html` → 0.
- [ ] **Step 5: Com fixture e inválido (critério 3).** Já coberto pelos testes da Task 3; confirmar aqui que `dart test test/landing_results_test.dart` passou no Step 1 e, com a cópia do repositório (como na Task 8, Step 3) com `"v": 2`, `dart run site --repo <cópia> …` → saída 1 e mensagem com `results.json`.
- [ ] **Step 6: Lighthouse (critério 5).** Servidor na 8765; `npx --yes lighthouse@latest` como na Task 9, Step 3, para `/` e `/pt-BR/` → desempenho ≥ 95 e acessibilidade ≥ 95. Anotar notas e versão.
- [ ] **Step 7: Sem JS.** O comando da Task 9, Step 4 → captura conferida a olho.
- [ ] **Step 8: Relatório** com cada critério do spec (1–6) e a evidência (comando + resultado). O critério 6 (direção aprovada) é a decisão registrada no ponto de parada.

---

### Task 11: `DESIGN.md` e pendências

**Modelo sugerido:** o `DESIGN.md` é do agente `impeccable-documenter` (disparado pelo controlador, D15); as pendências, sonnet. Revisão sonnet.

**Files:**
- Create: `tool/site/landing/DESIGN.md`, `tool/site/landing/.impeccable/design.json` (pelo documenter)
- Modify: `docs/PENDENCIAS.md`, `tool/site/README.md` (só se o que foi construído divergir do que a Task 2 descreveu)

- [ ] **Step 1: `DESIGN.md` (controlador).** Disparar `impeccable-documenter` com: o artefato final (`tool/site/landing/page.html`, `not-found.html`, `partials/`, `assets/landing.css`, a saída gerada servida), o contrato da direção, o veredito do finish reviewer, as capturas de `.impeccable/review/`, e a informação de que o mundo é novo (escolhido pelo usuário na rolagem), com `cwd` em `tool/site/landing`. Ele grava `DESIGN.md` e o sidecar onde a skill indica.
- [ ] **Step 2: Pendências** em `docs/PENDENCIAS.md`, cada uma com origem e quando retomar:
  - converter o `claims.json` do comparativo em `tool/site/landing/results.json` (e publicar o vídeo na release `bench-competitors-<data>`) quando o comparativo for mergeado;
  - trocar ou complementar as imagens da vitrine pelas capturas `screens/` do A13, por dados;
  - README diz "fast and lightweight" sem medição (D16): alinhar com a regra do comparativo quando houver números;
  - achados Minor das revisões das Tasks 1–10 que ficaram para depois.
- [ ] **Step 3:** `cd tool/site && dart test` verde (o `DESIGN.md` e o `.impeccable/` não vão para a saída: o teste da Task 1 garante).
- [ ] **Step 4: Commit** `docs(landing): DESIGN.md da impeccable e pendências da landing`

---

## Fechamento (controlador)

- [ ] Revisão final da branch (opus) sobre `main..feat/landing`; uma onda de correção, se houver, e re-review.
- [ ] Integração: `cd tool/site && dart test`, `dart format` da raiz e o Step 2 da Task 10 de novo se algo mudou depois dela.
- [ ] **Desligar de novo os hooks globais da impeccable** (memória `impeccable-hooks`): `cp ~/.claude/settings.json ~/.claude/settings.json.bak-depois-landing` e remover as entradas cujo `command` contém `impeccable` dos eventos `SessionStart`, `PostToolUse` e `Stop` (`jq '.hooks |= (with_entries(.value |= map(select(([.hooks[]?.command] | any(test("impeccable"))) | not))) | with_entries(select(.value | length > 0))) | if .hooks == {} then del(.hooks) else . end' ~/.claude/settings.json.bak-depois-landing > ~/.claude/settings.json`); conferir com `~/.claude/skills/impeccable/scripts/impeccable hooks status` (não ligado em `.claude`) e com `diff` contra `~/.claude/settings.json.bak-antes-landing` (só diferenças fora de `hooks`, se houver). Os trechos para religar continuam em `~/.claude/impeccable-hooks-desligados.json`. Atualizar a memória `impeccable-hooks.md`.
- [ ] `superpowers:finishing-a-development-branch`: lista de todas as rulings do ledger ao usuário; **push e PR único contra a `main` só com o OK do usuário** (`gh` na conta `EduardoSA8006`); merge só com CI verde e autorização. Texto do PR com o checklist do mantenedor: conferir o primeiro deploy do `site.yml`, `/` e `/pt-BR/` no domínio, e o Lighthouse em produção.

## Ordem e paralelismo

Cada task roda no seu worktree, saído da ponta da `feat/landing` no início da onda (exceto a Task 10, D13/Task 10). Os commits entram por cherry-pick, na ordem do número. Nenhum par de uma onda edita o mesmo arquivo.

| Onda | Task | Arquivos que edita | Depende de |
|---|---|---|---|
| O1 | 1 | `lib/src/{build,landing,template_fill}.dart`, `landing/{page,not-found}.html`, `strings.json`, `partials/*-pending.html`, `assets/{landing.css,copy.js}`, `test/{build,landing}_test.dart`, `test/support/`, `pubspec.yaml` (descrição) | — |
| O1 | 2 | `lib/src/results.dart`, `lib/site.dart`, `test/results_test.dart`, `tool/site/README.md` | — |
| O1 | 4 | `tool/showcase/**`, `landing/assets/showcase/*.webp` | — |
| O2 | 3 | `lib/src/landing.dart`, `partials/{benchmarks,claim,video}.html`, `test/landing_results_test.dart` | 1, 2 |
| O2 | 5 | `lib/src/{media,cli}.dart`, `lib/site.dart`, `pubspec.yaml` (`crypto`), `test/{media,cli}_test.dart`, `.github/workflows/{site,ci}.yml` | 2 |
| O3 | 6 | `landing/PRODUCT.md`, `landing/.impeccable/config.json` | 1–4 |
| — | **PARADA** | escolha da direção visual pelo usuário | 6 |
| O4 | 7 | `page.html`, `strings.json`, `assets/{landing.css,copy.js}`, `.impeccable/surfaces/`, `PRODUCT.md` | 6 + escolha |
| O5 | 8 | `page.html`, `strings.json`, `partials/*`, `landing.css` | 3, 4, 7 |
| O6 | 9 | `page.html`, `not-found.html`, `strings.json`, `partials/*`, `assets/*` | 8 |
| O7 | 10 | nenhum | 1–9 |
| O8 | 11 | `DESIGN.md`, `.impeccable/design.json`, `docs/PENDENCIAS.md`, `README.md` do gerador | 10 |

- **Arquivos compartilhados entre ondas:** `lib/site.dart` (2 em O1, 5 em O2); `pubspec.yaml` do gerador (1 em O1, 5 em O2); `landing.dart` (1 em O1, 3 em O2); `cli_test.dart` só 5; `README.md` do gerador 2 (O1) e 11 (O8); molde, textos e CSS só nas tasks visuais 7–9 depois da 1. Tasks 1 e 4 tocam `landing/assets/` em arquivos distintos.
- **O2:** a Task 3 não mexe no `cli.dart` (D4), por isso corre junto da 5.
- **Tasks visuais (6–9) são sequenciais** por natureza: mesmo molde e mesmo CSS, e cada uma parte do que a anterior mostrou.
- **Revisão:** opus nas 1, 2, 3, 4, 5, 7 e 8; finish reviewer da impeccable na 9; sonnet nas 10 e 11; revisão final da branch com opus no fechamento.

## Autorrevisão (cobertura do spec)

| Requisito do spec | Task |
|---|---|
| Rotas `/` e `/pt-BR/`, troca de idioma, hreflang | 1 |
| `/docs/…` e demais caminhos inalterados; `/docs/` byte a byte | 1 (Steps 0 e 5), 10 (Step 2) |
| Seções 1–8 | 7 (hero), 8 (2–8) |
| Quick start lido do trecho | 1 |
| `results.json` v1, validação, modo "em andamento", vídeo opcional | 2, 3 |
| Nota de metodologia junto das afirmações | 3, 8 |
| Vídeo baixado no deploy com sha256 | 5 |
| Imagens reais do Galley via `tool/showcase`, sem tocar nos goldens | 4 |
| Molde + tabela de textos, paridade, assets, JS mínimo | 1 |
| Testes: com/sem `results.json`, inválido, paridade, quick start, `/docs/`, determinismo, sem números | 1, 2, 3, 10 |
| 404 com a identidade nova | 1 (estrutura), 9 (visual) |
| Impeccable: contexto, direção do usuário, build, motion/responsivo, DESIGN.md | 6, parada, 7, 8, 9, 11 |
| Code-led, sem créditos externos | Global Constraints, 6 |
| Qualidade: sem JS, a11y, leve, responsiva, metadados | 1 (mecânica), 9, 10 |
| Lighthouse ≥ 95 local | 9, 10 |
| Antiobjetivos (números, frases proibidas) | 1 (guarda), 3, Global Constraints |
| Hooks desligados ao terminar | Fechamento |
| Critérios de aceite 1–6 | 10 (1–5), parada (6), 9 (5, revisão visual) |
| Conversão `claims.json → results.json` fora do trabalho | 2 (README), 11 (PENDENCIAS) |

**Nomes conferidos entre as tasks:** `renderLanding(Directory) → List<LandingFile>` (1, 3); `fillTemplate(template, values, name:)` (1, 3); `readResults`/`parseResults`/`LandingResults`/`LandingClaim.text`/`LandingVideo.caption`/`MediaRef.localPath` (2, 3, 5); `fetchMedia`/`Downloader`/`httpDownloader` (5); `createFixtureRepo`/`performanceFigures` (1, 3); seletores `[data-thesis]`, `[data-install]` e âncoras `#benchmarks`…`#platforms` (7, 8, 9); caminhos `/media/side-by-side.{mp4,webm}`, `/media/poster.<ext>` (2, 3, 5); `/landing-assets/` (1, 4, 7–9).
