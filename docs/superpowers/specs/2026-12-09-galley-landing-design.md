# Landing page do Galley — design

Data: 2026-12-09. **Aprovado pelo usuário em 2026-12-09.** Branch `feat/landing` (worktree `.worktrees/landing`), a partir da `main` publicada (16bd04e, galley 0.1.0 no pub.dev).

## Intenção

Substituir a landing provisória de `https://galley.eduardoalves.online` por uma landing de verdade, feita com a skill **impeccable**, pronta para receber os números e o vídeo do comparativo (Task 19, medição no Galaxy A13) **sem mexer no HTML**: enquanto os resultados não existem, as seções de números e vídeo mostram uma mensagem simples; quando existirem, basta acrescentar um arquivo de dados.

**Por quê:** o pacote já está publicado e o `homepage` do pub.dev aponta para o site; hoje a raiz é só um título, uma frase e quatro links. O público são **desenvolvedores Flutter** (decisão do usuário) avaliando se usam ou trocam de leitor de EPUB.

## Objetivos

- Um desenvolvedor Flutter entende em segundos o que é o Galley (leitor de EPUB nativo, Dart puro, sem WebView) e por que é diferente.
- Ação principal: começar a usar — `flutter pub add galley` (com botão de copiar) e ir para a documentação.
- Mostrar o que já é verdade hoje: recursos, escritas suportadas, plataformas, status beta, licença, com imagens reais renderizadas pelo Galley.
- Seções de **números** e **vídeo** prontas, alimentadas por arquivo de dados; sem dados, mensagem simples de "em andamento".
- Página em **inglês** na raiz e espelho em **português** (decisão minha, seguindo o padrão do projeto: README e docs en + pt-BR).

## Não objetivos

- Não mexer em `/docs/` (guias, manifesto, `docs-site.yml` continuam como estão).
- Não criar o conteúdo dos números agora, nem rodar o comparativo.
- Não adicionar framework web, Node/npm, CMS ou analytics.
- Não suportar web no pacote nem embutir demo interativa do leitor.

## Antiobjetivos (falharia mesmo funcionando)

- **Qualquer número, gráfico, porcentagem ou comparação inventada ou de exemplo.** Até existirem resultados reais, nenhuma afirmação de desempenho ("rápido", "leve", "N× mais rápido") aparece como fato medido. A copy pode descrever o porquê técnico (sem WebView, layout próprio em Dart) sem quantificar.
- Página pesada ou lenta — contradiz o argumento de "leve".
- Página que só funciona com JavaScript.
- Afirmação que o spec do comparativo proíbe (ex.: "cirílico e grego"; "várias vezes" sem o limite inferior do IC ≥ 2).

## Restrições

- Hospedagem: GitHub Pages pelo `site.yml` existente; domínio `galley.eduardoalves.online`; HTTPS obrigatório (ativo).
- Gerador: `tool/site` (Dart). Saída determinística; testes do gerador (`cd tool/site && dart test`) continuam verdes; a trava de segurança ao apagar a saída fica.
- `tool/` não vai no pacote publicado (`.pubignore`) — mudanças aqui não afetam o pub.dev.
- Repositório público: nada de dado pessoal.
- Vídeos e traces **não entram no git** (spec do comparativo §13/§14); ficam como asset da release `bench-competitors-<data>` com sha256.
- Toda afirmação de desempenho na landing leva a nota "Measured on a Samsung Galaxy A13, <date>; methodology and data: <link>" (spec do comparativo).
- Commits em pt-BR; textos da página em inglês na raiz e pt-BR no espelho.

## Abordagens consideradas

| | Abordagem | Troca |
|---|---|---|
| **A (escolhida pelo usuário)** | Página estática própria (HTML + CSS, JS mínimo opcional) em `tool/site/landing/`, montada pelo gerador Dart existente; números e vídeo entram por um arquivo de dados lido no build. | Nenhuma ferramenta nova, deploy igual, determinística, rápida. Sem componentes: en e pt-BR saem do mesmo molde com tabela de textos. |
| B | Site separado com Astro/Vite numa pasta `site/`. | Componentes e ecossistema, mas traz Node/npm ao repo Dart, segundo build no CI, mais manutenção para uma página. |
| C | Landing em Flutter Web mostrando o Galley rodando. | Demonstração ideal, mas o Galley não suporta web. Descartada. |

## Desenho

### Rotas

- `/` — landing em inglês.
- `/pt-BR/` — mesma landing em português. Troca de idioma visível nas duas; `<link rel="alternate" hreflang>` entre elas.
- `/docs/…`, `/docs/manifest.json`, `/404.html`, `/CNAME`, `/logo/…` — inalterados.

### Seções (ordem proposta; a direção visual final vem da impeccable)

1. **Hero** — logo, nome, frase de posicionamento ("A native EPUB reader for Flutter. Pure Dart, no WebView." ou variação), comando `flutter pub add galley` com botão copiar, links para Docs e GitHub, versão atual e selo do publisher.
2. **Benchmarks** — se houver dados: as afirmações (texto pronto do `claims`) com a nota de metodologia e link; se não: mensagem simples, ex. "Benchmarks against other Flutter EPUB readers are being measured on a real device. Results will be published here." (pt: equivalente). Sem números de exemplo.
3. **Vídeo lado a lado** — se houver dados: `<video>` com MP4 + WebM, poster, legenda do spec do comparativo ("Samsung Galaxy A13, release build, same book and gestures; median of 10 runs" + data). Se não: a seção some ou mostra a mesma mensagem curta (decisão de layout da impeccable; nunca um player vazio).
4. **Escritas e tipografia** — imagens reais renderizadas pelo Galley (ver "Imagens"): RTL/árabe-hebraico, CJK com ruby, hifenização, temas claro/escuro, destaques. Frase segura do comparativo: "Latin, horizontal CJK with ruby, Arabic and Hebrew (RTL/bidi), hyphenation in 5 languages".
5. **Recursos** — os pontos do README (EPUB 2/3 tolerante com diagnósticos; motor próprio de CSS/layout/paginação; preferências sem perder posição; seleção, destaques e notas; busca em background sem caixa/acento; TTS com página seguindo a voz; metadados/capa/`readInfo`; posições em JSON).
6. **Quick start** — o trecho `doc/snippets/quick_start.dart` (região `quick-start`), lido no build pelo gerador para não duplicar código.
7. **Plataformas e status** — Android, iOS, Linux, macOS, Windows (sem web); beta 0.x com link para a política de estabilidade; licença BSD-3-Clause.
8. **Rodapé** — Docs (en/pt-BR), pub.dev, GitHub, publisher `eduardoalves.online`, licenças de terceiros (NOTICE).

### Arquivo de dados dos resultados

- Caminho: `tool/site/landing/results.json` (**ausente** hoje).
- Formato (v1, decisão minha; o builder pode ajustar nomes desde que documente):

```json
{
  "v": 1,
  "campaign": "2026-12-09-a13",
  "measuredOn": "Samsung Galaxy A13",
  "date": "2026-12-12",
  "methodologyUrl": "https://github.com/EduardoSA8006/galley/blob/main/benchmark/competitors/readers/results/<campaign>/report.md",
  "claims": [
    {"id": "open-large", "en": "…", "pt": "…"}
  ],
  "video": {
    "mp4": {"url": "https://github.com/…/releases/download/bench-competitors-<data>/side-by-side.mp4", "sha256": "…"},
    "webm": {"url": "…", "sha256": "…"},
    "poster": {"url": "…", "sha256": "…"},
    "caption": {"en": "…", "pt": "…"}
  }
}
```

- `claims[].en/pt` vêm das frases prontas do `claims.json` do comparativo (spec do comparativo §13).
- **Decisão minha:** a landing é **independente** da branch `bench/comparativo` (que ainda não está na `main`): o formato acima é próprio da landing, documentado no README do gerador, e não importa código do driver do comparativo. A conversão `claims.json → results.json` fica **fora deste trabalho** — será feita (manual ou script) quando o comparativo terminar e for mergeado. `methodologyUrl` é só um campo; nenhum link para caminho inexistente é publicado enquanto `results.json` não existir.
- `video` é opcional mesmo com `claims` presentes (o spec do comparativo só publica vídeo com margem clara).
- O gerador valida o arquivo: `v` diferente de 1, campo obrigatório faltando ou URL não-https → erro claro e build falha (não publica landing quebrada). Ausente → modo "em andamento".

### Vídeo: baixado no deploy

- Asset de release do GitHub não serve bem como `src` de `<video>` (redirect, `content-type` de download). Por isso o `site.yml`, quando `results.json` tem `video`, baixa os arquivos listados, confere o `sha256` e os coloca em `build/site/media/` antes do upload do Pages; a página aponta para `/media/…`. Sha256 divergente → o job falha.
- O gerador em si continua offline e determinístico: ele só escreve os caminhos `/media/…`; o download é um passo do workflow (ou um subcomando separado do `site`, decisão do builder).

### Imagens

- Usar imagens **reais** do Galley, nunca fabricadas.
- **Decisão minha:** os goldens de `test/features/reader/goldens/` não servem (448×624 a 1x, texto de teste em português, sem CJK/ruby) e a suíte golden do pacote **não é tocada**. Em vez disso, um pacote de ferramenta novo, `tool/showcase/` (dependência por caminho do `galley`, fora do pacote publicado), com um `flutter test` que renderiza com o motor real do Galley, em resolução alta (2x/3x), páginas de vitrine com texto em inglês e nas escritas suportadas (latino com hifenização, CJK horizontal com ruby, árabe/hebraico RTL, tema escuro, destaques), e grava PNGs. Roda localmente (Linux) e o resultado otimizado (WebP/PNG) é commitado em `tool/site/landing/assets/`; não roda no CI nem é golden de regressão. Textos de vitrine: domínio público ou escritos pelo builder, sem conteúdo protegido.
- Imagens com tamanho declarado para não haver salto de layout.
- Depois do comparativo, as capturas `screens/` do A13 podem substituir ou complementar — por dados, não por HTML (fica fora deste trabalho).

### Gerador (`tool/site`)

- A landing deixa de ser um fragmento injetado no `template.html` das docs: vira página própria (molde HTML com placeholders + tabela de textos en/pt), CSS próprio, JS mínimo opcional (botão copiar), assets em `/landing-assets/` ou equivalente.
- Os textos ficam num lugar só (ex. `tool/site/landing/strings.json` ou um `.dart`), um bloco por idioma; teste de paridade garante as mesmas chaves nas duas línguas.
- Testes novos do gerador: com e sem `results.json`; `results.json` inválido; paridade de textos; quick start igual à região do trecho; nenhum `/docs/` alterado (comparar com saída atual); saída determinística; sem números quando não há dados (o HTML sem `results.json` não contém dígitos seguidos de `×`/`%`/`ms` fora do código e da versão).
- `404.html` passa a usar a nova identidade visual (decisão do builder se ficar simples).

### Uso da impeccable

- Seguir o fluxo da skill (guia em `.superpowers/landing/impeccable-guia.md`): contexto de produto, direção visual, build do hero às seções, motion/responsivo, e no fim registrar o sistema visual (DESIGN.md e `.impeccable/`, no lugar que a skill indicar, dentro de `tool/site/landing/` ou na raiz).
- Caminho **code-led** (sem imagens pagas/geradas; sem créditos de serviços externos).
- **Decisão minha (ordem e onde a impeccable trabalha):** primeiro um esqueleto mínimo do gerador (molde da landing + tabela de textos en/pt + rota `/pt-BR/` + modo "em andamento"), depois a impeccable trabalha **direto no molde e nos textos reais**, conferindo sempre a **saída gerada** (`dart run site` para uma pasta de rascunho, servida localmente, com os screenshots da skill sobre ela). Nada de protótipo paralelo a converter depois. A aprovação da direção visual pelo usuário e a revisão visual do critério 5 valem sobre essa saída gerada.
- **O usuário escolhe a direção visual** quando a impeccable apresentar opções (é dele decidir o visual); a cor-base parte do logo (azuis Flutter `#13B9FD`/`#0175C2`/`#02569B` com acento vermelho `#C62828`/`#E53935`).
- Hooks da impeccable estão religados para este trabalho; ao terminar, desligar de novo (memória `impeccable-hooks`).

### Qualidade

- Funciona sem JavaScript; acessível (contraste AA, foco visível, `alt` nas imagens, `prefers-reduced-motion`, claro/escuro por `prefers-color-scheme`).
- Leve: sem fontes web pesadas obrigatórias (preferir pilha do sistema ou uma fonte subsetada), imagens dimensionadas, nada bloqueante.
- Responsiva do celular ao desktop.
- Metadados: `<title>`, descrição, Open Graph/Twitter com `doc/logo/galley-social-preview.png`, canonical, hreflang.

## O que fica para o builder

- Nomes de arquivos e estrutura interna de `tool/site/landing/`, formato da tabela de textos, como o molde é preenchido.
- Se a conversão `claims.json → results.json` é script ou manual.
- Se o download do vídeo é passo do `site.yml` ou subcomando do `site`.
- Quais goldens usar e se é preciso gerar um de CJK/ruby.
- Copy final (dentro das regras acima), sob a direção visual escolhida pelo usuário via impeccable.

## Critérios de aceite

1. `/` (en) e `/pt-BR/` publicados com a nova landing; `/docs/` byte a byte igual ao gerado antes para o mesmo commit.
2. Sem `results.json`: seções de números/vídeo mostram a mensagem simples; nenhum número de desempenho na página.
3. Com um `results.json` de teste (fixture no teste, não versionado como dado real): as afirmações e o vídeo aparecem com a nota de metodologia; inválido → build falha com mensagem clara.
4. Testes do gerador verdes; `dart analyze --fatal-infos` limpo; saída determinística.
5. Revisão visual da impeccable sem achados materiais; Lighthouse (ou equivalente) de desempenho e acessibilidade ≥ 95 na raiz, medido localmente.
6. Direção visual aprovada pelo usuário.

## Emenda (2026-12-09, decisão do usuário)

- A documentação (`/docs/…`, molde `tool/site/template.html`) passa a usar as mesmas fontes da landing ("Galley Sans" e "Galley Mono", derivadas da IBM Plex sob a OFL, renomeadas por causa do Reserved Font Name "Plex"). Só a fonte muda nas docs: conteúdo, estrutura, links, manifesto e o restante do visual ficam iguais.
- O critério de aceite 1 passa a ser: `/docs/` igual ao gerado antes **exceto** pelas linhas do molde ligadas à fonte (`@font-face`, `font-family`/`font`, `preload`); o manifesto (`/docs/manifest.json`) continua byte a byte igual.
- Padronização visual das docs (decisão do usuário, 2026-12-09, depois da Task 9): o molde das docs adota o cabeçalho, o rodapé, as cores e o bloco de código escuro da landing, com botão de copiar opcional (só com JS), mantendo a coluna de leitura (~46rem), sem fileira de páginas, título gigante ou animação. O critério 1 passa a ser: `/docs/manifest.json` byte a byte igual, e o `<main>` de cada página de docs (o Markdown renderizado) idêntico ao de antes; o resto do molde (cabeçalho, estilo, rodapé) pode mudar.
- Acabamento (revisão da impeccable, 2026-12-09): o link de troca de língua que abre cada guia no Markdown (`[Português](../pt-BR/<guia>.md)` / `[English](../en/<guia>.md)`, mantido para o GitHub) é omitido no site, onde a troca fica no cabeçalho; o `<main>` muda só nessa linha e o manifesto continua byte a byte igual.
