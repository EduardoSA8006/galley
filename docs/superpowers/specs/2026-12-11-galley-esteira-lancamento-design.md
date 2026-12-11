# Galley — esteira de lançamento (pacote e site)

Data: 2026-12-11. Estado: desenho em aprovação.

## Intenção

Hoje o lançamento depende de passos manuais soltos. A 0.1.0 foi publicada à mão no pub.dev (`flutter pub publish`) e a tag `v0.1.0` foi criada à mão. O site (`site.yml`) é publicado a cada push na `main`. O usuário quer uma esteira que evite três problemas, todos considerados reais:

1. **Trabalho manual:** publicar, criar a tag, escrever o release e atualizar o site são passos separados, fáceis de esquecer.
2. **Lançar errado:** nada confere que a tag, a `version` do `pubspec.yaml` e o `CHANGELOG.md` concordam, nem que o commit lançado passou no CI.
3. **Site fora de sincronia:** como o site sai da `main`, ele documenta API ainda não lançada. Assim que as issues #15–#19 entrarem, o site mostraria `reportInteraction`, `contentFingerprint` etc. antes da 0.2.0 existir no pub.dev.

A 0.2.0 (issues #15–#19) é a primeira versão a sair pela esteira.

## Objetivos

- Um lançamento = um PR de preparação revisado + uma tag. O resto é automático, com um único ponto de aprovação humana antes de publicar.
- O pacote publicado, o GitHub Release e o site saem do **mesmo commit** (o da tag).
- Conferências que barram antes de publicar: tag = `version` do pubspec; `CHANGELOG.md` com a seção da versão; commit da tag contido na `main`; CI verde nesse commit; `publish --dry-run` limpo.
- Publicação no pub.dev por OIDC (GitHub Actions), sem token guardado no repositório.

## Não objetivos

- Documentação versionada (várias versões no site) ou prévia da `main` em `/next/`. O site mostra só a versão lançada.
- Gerar o `CHANGELOG` a partir dos commits (os commits são em português; o changelog é escrito à mão, em inglês, para quem usa o pacote).
- Pré-lançamentos (`-dev`, `-beta.N`) automatizados. Podem vir depois, se a tag pattern permitir.
- Mudar os workflows de benchmark.

## Anti-objetivos (falha mesmo que funcione)

- Bot fazendo push direto na `main` ou criando a tag sozinho (a versão tem de passar por PR revisado).
- Publicar no pub.dev sem aprovação humana explícita no ambiente protegido.
- Site e pacote divergindo de versão por mais que a duração do workflow.
- Token de longa duração do pub.dev guardado em secrets.

## Abordagens consideradas

1. **Lançamento por tag com PR de preparação (escolhida pelo usuário).** PR sobe `version` e fecha a seção do `CHANGELOG`; após o merge, a tag `vX.Y.Z` na `main` dispara o workflow de lançamento (conferências → aprovação no ambiente `pub.dev` → publicação OIDC → GitHub Release → site da tag). Simples, revisável, e é o fluxo que o pub.dev recomenda.
2. **Botão "Lançar" (`workflow_dispatch`)** que sobe a versão, commita, cria a tag e publica. Menos manual, mas o bot faz push na `main` sem PR, e a mudança de versão escapa da revisão. Descartada.
3. **release-please.** PRs de lançamento automáticos a partir de commits convencionais. Não casa com commits em português nem com changelog curado. Descartada.

## Desenho

### Fluxo do mantenedor

1. Abrir PR `release: 0.2.0`: `version: 0.2.0` no `pubspec.yaml`; a seção `## 0.2.0` do `CHANGELOG.md` fechada (sem marcador de "não lançado"). Merge após o CI.
2. Criar e enviar a tag `v0.2.0` (leve ou anotada; a `v0.1.0` é leve e as ferramentas aceitam as duas) no commit de merge da `main` (pessoa, não bot: tags criadas com `GITHUB_TOKEN` não disparam workflows).
3. Aprovar o job de publicação no ambiente `pub.dev` quando o GitHub pedir.

Um guia curto (`doc/` interno ou `RELEASING.md` na raiz, a critério do construtor; não vai para o pacote publicado) descreve esses três passos e o que fazer se algo falhar.

### Conferência de versão no CI (todo PR)

Novo passo no `ci.yml` (job `publish-check` ou job próprio): se a `version` do pubspec não tiver seção `## <version>` no `CHANGELOG.md`, falha. Isso pega o PR de preparação incompleto antes do merge. Ferramenta em Dart (`tool/release/`), testada, para ser reusada pelo workflow de lançamento.

Seções de versões ainda não lançadas (ex.: `## 0.2.0` acumulando itens enquanto o pubspec diz `0.1.0`) continuam permitidas no topo do changelog.

### Workflow `release.yml` (push de tag `v[0-9]+.[0-9]+.[0-9]+`)

Jobs, em ordem:

1. **verify:** checkout com histórico; a ferramenta `tool/release` confere tag = `v` + `version`, seção no `CHANGELOG`, e `git merge-base --is-ancestor <tag> origin/main`. Confere que a execução do `ci.yml` disparada pelo push na `main` desse commit terminou com sucesso, **todos os jobs** (inclusive `heavy` e `integration`), via API do GitHub com `GITHUB_TOKEN` de leitura. Se o CI ainda estiver rodando ou tiver falhado, o job falha com mensagem clara, sem esperar; o mantenedor espera o CI (ou reexecuta o job instável) e reexecuta o `release.yml` da mesma tag. **(decisão do assistente)** `flutter pub publish --dry-run` e pana com o mesmo limiar do `publish-check`.
2. **publish:** `environment: pub.dev` (revisor obrigatório: o usuário), `permissions: id-token: write`. Publica o pacote Flutter por OIDC. O exemplo oficial do dart.dev só cobre pacotes Dart (`dart-lang/setup-dart` + `dart pub publish --force`); para Flutter, o construtor deve verificar a combinação que funciona (provável: `setup-dart` para configurar o token OIDC + `flutter-action` + `flutter pub publish --force`) e registrar a escolha.
3. **github-release:** cria o GitHub Release da tag com o corpo extraído da seção do `CHANGELOG` (mesma ferramenta).
4. **site:** gera e publica o site a partir do commit da tag (reusa o build do `site.yml` via `workflow_call`).

Actions fixadas por SHA com comentário de versão, como os workflows atuais. `concurrency` por tag; o grupo `pages` continua serializando os deploys do site.

### Site amarrado à versão lançada

- **O site inteiro sai do ref lançado** (gerador `tool/site`, landing e `doc/` do mesmo commit). Consequência: mudanças na landing também só vão ao ar no próximo lançamento ou por disparo manual. **(decisão do assistente)**
- `site.yml` deixa de disparar em push na `main`. Passa a ter `workflow_call` (usado pelo `release.yml`) e `workflow_dispatch` com entrada `ref` **obrigatória** (tag, branch ou commit), para corrigir texto do site sem lançar versão. Sem padrão, para nunca publicar sem querer um ref antigo.
- **"Última versão" = a maior versão semântica entre as tags `v*`**, não a tag mais recente (um 0.1.1 depois da 0.2.0 não vira a "última").
- **Transição:** a `v0.1.0` é anterior à landing (PR #14) e ao subcomando `media`. Depois do merge desta esteira, o site no ar fica como está (foi publicado da `main` no merge #24) até a 0.2.0, que é o primeiro deploy pela esteira. Nenhum deploy automático a partir da `v0.1.0`.
- O job `docs` do `ci.yml` continua gerando o site em PR, sem publicar.
- O `docs-site.yml` (conferência noturna do site publicado) passa a comparar o site com `doc/` **do commit de onde o site foi gerado** (o site já carimba esse commit via `--commit`), não com a `main`. Assim um disparo manual de correção não deixa a conferência vermelha, e a divergência entre `main` e site, esperada entre lançamentos, deixa de ser erro. **(decisão do assistente)**

### Configuração fora do repositório

- **pub.dev** (página admin do pacote): ativar "publishing from GitHub Actions" com repositório `EduardoSA8006/galley`, tag pattern `v{{version}}` e "Require GitHub Actions environment" = `pub.dev`. Feito pelo assistente via navegador, com autorização do usuário (2026-12-11).
- **GitHub:** o ambiente `github-pages` hoje só aceita deploy da `main` (política de branch `main`); acrescentar tags `v*` (e manter o que o `workflow_dispatch` precisar). Criar o ambiente `pub.dev` com o usuário como revisor obrigatório e restrição de deploy a tags `v*`; regra de proteção de tags `v*` (só mantenedores criam/apagam). Feito por `gh api` ou navegador, com OK do usuário.

## Restrições

- Primeira publicação já foi feita (0.1.0), então OIDC é permitido.
- A `version` do pubspec não muda nos PRs das issues #15–#19; só no PR de preparação.
- Sem dependência nova no pacote. A ferramenta de release vive em `tool/release/` com seu próprio `pubspec.yaml`, como `tool/site` e `tool/docs_check`.
- Workflows e comentários em português, como os atuais; mensagens de erro da ferramenta também.

## A cargo do construtor

- Combinação exata de passos para publicar pacote Flutter por OIDC (verificar antes de depender dela).
- Como checar o status do CI do commit (API de check-runs vs. `workflow_run`).
- Onde fica o guia de lançamento e a forma exata da ferramenta `tool/release` (subcomandos, saída).
- Testes da ferramenta; validação dos workflows (ex.: `actionlint`) e um ensaio do `release.yml` que não publique (ex.: tag de ensaio num fork ou job em modo `--dry-run` disparado por `workflow_dispatch`).
