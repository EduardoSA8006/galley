# Galley — esteira de lançamento (pacote e site) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Um lançamento = PR de preparação + tag `vX.Y.Z`. A partir da tag, um workflow confere tudo, pede aprovação no ambiente `pub.dev`, publica por OIDC, cria o GitHub Release e publica o site do mesmo commit.

**Architecture:**
- Ferramenta Dart nova `tool/release/` (pubspec próprio, como `tool/site`), com quatro subcomandos: `check`, `notes`, `verify`, `ci-status`. Os workflows só chamam a ferramenta e o `gh`; a lógica testável fica em Dart.
- `release.yml` novo (push de tag e `workflow_dispatch` de ensaio). `site.yml` deixa o push na `main` e passa a gerar o site de um ref dado (`workflow_call` e `workflow_dispatch`). O `publish --dry-run` + pana do `ci.yml` vira uma action composta, usada pelo CI e pelo `release.yml`.
- `docs_check --remote` passa a comparar o site com o `doc/` do commit carimbado no manifesto publicado, e não mais com o `HEAD`.

**Tech Stack:** Dart ≥ 3.13 (ferramentas), GitHub Actions, `gh` CLI, actionlint 1.7.12 (`~/go/bin/actionlint`). Sem dependência nova no pacote.

**Spec:** `docs/superpowers/specs/2026-12-11-galley-esteira-lancamento-design.md` (aprovado; os itens "(decisão do assistente)" também). Onde este plano e o spec divergirem, vale o spec.

**Decisões do plano:**
- **D1. Publicação Flutter por OIDC:** job próprio, não o workflow reutilizável `dart-lang/setup-dart/.github/workflows/publish.yml`. No v1.8.2 esse workflow empacota e publica com o Dart puro (`dart pub publish --to-archive`/`--from-archive`, sem Flutter); não está provado para um pacote com `flutter: sdk: flutter`. Combinação escolhida: `subosito/flutter-action` → `flutter pub get` → `dart-lang/setup-dart` (só para cunhar o token: em `lib/main.dart`, `createPubOIDCToken()` pede o token OIDC com audiência `https://pub.dev`, exporta `PUB_TOKEN` e roda `dart pub token add https://pub.dev --env-var PUB_TOKEN`) → `flutter pub token add https://pub.dev --env-var PUB_TOKEN` (redundante de propósito: grava no arquivo do pub do Flutter mesmo que o caminho mude) → `flutter pub publish --force`. O setup-dart roda por último, logo antes de publicar, porque o token OIDC dura pouco. A Task 6 confirma isso antes de escrever o job. **Plano B** (no `RELEASING.md`): cunhar o token com `curl` em `$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https://pub.dev`, com `::add-mask::`, sem setup-dart.
- **D2. Status do CI:** pela API de execuções do workflow (`GET /repos/{repo}/actions/workflows/ci.yml/runs?head_sha=<sha>&event=push&per_page=100`), não por check-runs. A conclusão da execução já cobre todos os jobs (inclusive `heavy` e `integration`) e reflete a última tentativa quando o mantenedor reexecuta um job instável. Vale a execução de maior `run_number`. O `gh api` busca o JSON; quem decide é `release ci-status`, testável com JSON fixo.
- **D3. Ferramenta sempre do commit do workflow; pacote do ref da tag.** No `verify`, o repositório do workflow fica na raiz e a tag é obtida em `pacote/` (`ref: refs/tags/<tag>`, `fetch-depth: 0`). Num push de tag os dois são o mesmo commit. No ensaio por `workflow_dispatch` (a partir da `main`), dá para conferir a `v0.1.0`, que não tem `tool/release`.
- **D4. `verify` lê `pubspec.yaml` e `CHANGELOG.md` do commit da tag** (`git show <commit>:<arquivo>`), não da árvore de trabalho. A tag é descascada com `git rev-parse <tag>^{commit}`. Assim a leve e a anotada dão o mesmo commit, e o `github.sha` nunca é usado como commit da tag.
- **D5. Seção do CHANGELOG:** um título `## <versão>` (o primeiro token depois de `## ` é exatamente a versão; o resto da linha é livre, ex. data). Ela vai até o próximo `## ` (o `###` não conta). Falha se: não existe, aparece duas vezes, tem corpo vazio, ou o resto do título contém `unreleased` (sem distinguir maiúsculas). Fins de linha CRLF são aceitos. O `check` do CI aplica a mesma regra à `version` do pubspec. Seções de outras versões (ex.: `## 0.2.0` aberta enquanto o pubspec diz `0.1.0`) nunca são conferidas.
- **D6. "Última versão"** = a maior versão semântica entre as tags que casam `^v\d+\.\d+\.\d+$`; as demais tags `v*` são ignoradas. O `verify` devolve `ultima=true|false`. O job `site` só roda com `ultima=true`, e o Release é criado com `--latest=<ultima>`. Um `0.1.1` depois da `0.2.0` publica o pacote e o Release, mas não o site.
- **D7. Reexecução idempotente:** o job `github-release` edita o Release se ele já existe (`gh release view` → `gh release edit`). Se o `publish` falhar depois de a versão ter subido, a orientação do `RELEASING.md` é "Re-run failed jobs", nunca "Re-run all jobs".
- **D8. Ensaio sem publicar:** `release.yml` aceita `workflow_dispatch` com entrada `tag` obrigatória. Nesse modo rodam `verify` e um job `publish-ensaio`, sem ambiente e sem `id-token` (mesmos passos, com `--dry-run`). `publish`, `github-release` e `site` só rodam em `push`.
- **D9. Guia:** `RELEASING.md` na raiz, fora do pacote (linha `/RELEASING.md` no `.pubignore`).
- **D10. Pana num lugar só:** o `publish --dry-run` + pana (0.23.19, limiar 10) do `publish-check` vira `.github/actions/publish-check/action.yml`, com a entrada `directory`. O `ci.yml` e o `release.yml` usam a mesma action, então o limiar não diverge.
- **D11. `docs_check --remote`:** gera o manifesto esperado a partir do `doc/` do commit publicado (`git archive <commit> doc | tar -x` num diretório temporário). Commit que não é sha, desconhecido no repositório ou sem `doc/` → código 2, com o motivo. `--commit` junto com `--remote` → 64 (uso errado). O aviso de ancestralidade em relação ao `HEAD` continua, só informativo.
- **D12. Testes de workflow:** `tool/release/test/workflows_test.dart` lê os YAML com `package:yaml` (dev_dependency só da ferramenta; já é transitiva do `test`) e confere invariantes: pins por SHA em todos os workflows e actions, gatilhos, ambientes, permissões e `if`s. O actionlint completa a validação.

## Global Constraints

- **Pins (reusar exatamente):** `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`, `subosito/flutter-action@1a449444c387b1966244ae4d4f8c696479add0b2 # v2.23.0`, `actions/configure-pages@45bfe0192ca1faeb007ade9deae92b16b8254a0d # v6.0.0`, `actions/upload-pages-artifact@fc324d3547104276b827a68afc52ff2a11cc49c9 # v5.0.0`, `actions/deploy-pages@368f82528645a54fb793d4d04e342629a3f51346 # v5.0.1`. Pin novo: `dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2`.
- **Tag:** gatilho `v[0-9]+.[0-9]+.[0-9]+`; a ferramenta usa `^v(\d+)\.(\d+)\.(\d+)$`. Tag leve e anotada são aceitas.
- **pana:** `0.23.19`, `--exit-code-threshold 10`, com o comentário atual do limiar preservado.
- **Checkouts** com `persist-credentials: false`. `permissions` no topo `contents: read`; cada job abre só o que usa (`actions: read`, `contents: write`, `id-token: write`, `pages: write`).
- **Ambientes:** `pub.dev` só no job `publish`; `github-pages` só no `deploy` do `site.yml`.
- **Sem bot criando tag nem fazendo push na `main`.** Nenhum token de longa duração do pub.dev em secrets.
- **Dependências:** nenhuma nova no pacote. `tool/release/pubspec.yaml`: `publish_to: none`, `sdk: ">=3.13.0 <4.0.0"`, sem dependências de execução; dev: `test: ^1.25.0`, `yaml: ^3.1.0`. `analysis_options.yaml` igual ao de `tool/site`.
- **Língua:** workflows, comentários e mensagens da ferramenta em português. `CHANGELOG.md` continua em inglês e escrito à mão.
- **Saída da ferramenta:** 0 = ok, 1 = problema (todos listados, não só o primeiro), 64 = uso errado. Dados para o workflow (`chave=valor`) no stdout; mensagens no stderr.
- **Testes:** todo comportamento novo começa por um teste que falha; o código vizinho mexido ganha teste de regressão. Todo workflow mexido passa no `actionlint` sem avisos.
- **Configuração fora do repositório** (pub.dev, ambientes, ruleset): só na Task 9, pelo controlador, com OK do usuário. Implementadores não fazem.
- **Push e PR só com OK do usuário.** Branch `ci/esteira-lancamento`, um PR.
- **Fora deste plano:** o PR `release: 0.2.0` e qualquer mudança na `version` do pubspec.

## Review Focus

1. **Tag anotada.** O mantenedor pode criar `git tag -a v0.2.0`; o commit é o descascado, nunca o objeto da tag. Teste: Task 2, `verify com tag anotada → commit= é o sha do commit`.
2. **Ordem semântica, não lexical nem cronológica.** `v0.10.0` > `v0.9.0`; `v0.1.1` criada depois de `v0.2.0` não é a última. Testes: Task 1, `0.10.0 > 0.9.0`; Task 2, `verify v0.1.1 com v0.2.0 existente → ultima=false`.
3. **CI reexecutado ou em andamento.** Para o mesmo sha pode haver uma execução antiga falha e uma nova verde, ou a nova ainda rodando. Testes: Task 2, `execução mais nova verde vence a antiga falha` e `mais nova em andamento → 1, pede para esperar`.
4. **Títulos do CHANGELOG quase certos.** `## 0.2.0 (Unreleased)`, `### 0.2.0`, `## 0.2.0-dev`, `## 0.2.00` e arquivo com CRLF. Teste: Task 1, grupo `títulos quase certos`.
5. **Site carimbado com o commit errado.** No `workflow_dispatch`, `$GITHUB_SHA` é o commit da `main`, não o do `ref` pedido. O manifesto do site tem de carimbar o commit gerado. Teste: Task 5, `site.yml não usa GITHUB_SHA e carimba git rev-parse HEAD`; conferido de ponta a ponta no ensaio da Task 9.

---

### Task 1: `tool/release` — versão, CHANGELOG, `check` e `notes`

**Files:**
- Create: `tool/release/pubspec.yaml`, `tool/release/analysis_options.yaml` (cópia do de `tool/site`)
- Create: `tool/release/bin/release.dart`, `tool/release/lib/release.dart` (exports)
- Create: `tool/release/lib/src/version.dart`, `tool/release/lib/src/changelog.dart`, `tool/release/lib/src/cli.dart`
- Test: `tool/release/test/version_test.dart`, `tool/release/test/changelog_test.dart`, `tool/release/test/cli_test.dart`

**Interfaces:**
- Produces:
  - `final class Version implements Comparable<Version>` (`major`, `minor`, `patch`; `==`/`hashCode`; `toString()` → `x.y.z`); `static Version? parse(String text)` (só `\d+\.\d+\.\d+`, sem sufixo); `static Version? fromTag(String tag)` (só `^v\d+\.\d+\.\d+$`).
  - `String? pubspecVersion(String pubspecText)`: linha `^version:\s*(\S+)`, sem dependência de YAML.
  - `final class ChangelogSection { String version; String heading; String body; bool get unreleased; }`.
  - `List<ChangelogSection> sectionsFor(String changelog, String version)` e `List<String> checkChangelog(String changelog, String version)` (lista de problemas em português, vazia = ok).
  - `Future<int> runRelease(List<String> args, {required StringSink out, required StringSink err})`: subcomandos `check [--repo <dir>]` e `notes [--repo <dir>] --version <x.y.z>`. O `--repo` tem padrão `../..`.

- [ ] **Step 1: Write the failing tests**

`version_test.dart`: `parse('0.2.0')` → 0.2.0; `parse('0.2.0-dev')`, `parse('v0.2.0')`, `parse('0.2')` → null. `fromTag('v0.2.0')` → 0.2.0; `fromTag('0.2.0')`, `fromTag('v0.2.0-beta.1')`, `fromTag('v0.2')` → null. Teste `0.10.0 > 0.9.0`. `pubspecVersion` com o pubspec real da raiz → `0.1.0`; sem linha `version:` → null.

`changelog_test.dart`, com o caso base `'## 0.2.0\n\n* New.\n\n## 0.1.0\n\nFirst.\n'`:
- `checkChangelog(base, '0.2.0')` → vazio. `sectionsFor(base, '0.2.0').single.body` → `'* New.'`, sem a seção 0.1.0.
- Seção ausente (`'0.3.0'`) → um problema com `0.3.0` e `CHANGELOG.md` no texto.
- Grupo `títulos quase certos`: `## 0.2.0 (Unreleased)` → problema com `unreleased`; `### 0.2.0` e `## 0.2.00` e `## 0.2.0-dev` → "seção ausente" para `0.2.0`; `## 0.2.0 - 2026-12-20` → ok; base com `\r\n` → ok, corpo sem `\r`.
- Corpo vazio (`'## 0.2.0\n\n## 0.1.0\n...'`) → problema "vazia". Duas seções `## 0.2.0` → problema "duplicada".
- Itens com `### Breaking` dentro da seção fazem parte do corpo.

`cli_test.dart`, com um diretório temporário contendo `pubspec.yaml` e `CHANGELOG.md`:
- `check` com versão e seção ok → 0. Com seção ausente → 1 e stderr com a versão. Com `## 0.2.0` aberta e pubspec `0.1.0` (seção `0.1.0` ok) → 0.
- `notes --version 0.1.0` → 0 e stdout = corpo. `notes` sem `--version` → 64. Subcomando desconhecido → 64. Sem argumentos → 64, com o uso no stderr.
- Regressão no repositório real: `check --repo ../..` → 0.

- [ ] **Step 2: Run to verify they fail**

Run: `cd tool/release && dart pub get && dart test`
Expected: FAIL (bibliotecas inexistentes).

- [ ] **Step 3: Implement** `version.dart`, `changelog.dart` (regras da D5), `cli.dart` (análise de argumentos no mesmo estilo de `tool/docs_check/lib/src/cli.dart`) e `bin/release.dart` (`exitCode = await runRelease(args, out: stdout, err: stderr)`).

- [ ] **Step 4: Run to verify they pass**

Run: `cd tool/release && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test`
Expected: tudo verde, "No issues found!".

- [ ] **Step 5: Commit**

```bash
git add tool/release
git commit -m "feat(release): ferramenta com check e notes do CHANGELOG"
```

---

### Task 2: `tool/release` — `verify` (tag, ancestralidade, última versão) e `ci-status`

**Files:**
- Create: `tool/release/lib/src/git.dart`, `tool/release/lib/src/ci_status.dart`
- Modify: `tool/release/lib/src/cli.dart`, `tool/release/lib/release.dart`
- Create: `tool/release/test/support/git_repo.dart` (cópia de `tool/docs_check/test/support/git_repo.dart`, mesma identidade e assinatura desligada na linha de comando)
- Test: `tool/release/test/verify_test.dart`, `tool/release/test/ci_status_test.dart`

**Interfaces:**
- Consumes: `Version`, `pubspecVersion`, `checkChangelog` (Task 1).
- Produces:
  - `git.dart`: `String? peelTag(Directory repo, String tag)` (sha via `rev-parse <tag>^{commit}`, ou null); `String? showFile(Directory repo, String commit, String path)`; `bool? isAncestor(Directory repo, String commit, String ref)` (null = ref desconhecido); `List<String> tagList(Directory repo)` (`git tag --list 'v*'`).
  - `bool isLatest(Version version, Iterable<String> tags)` (regra da D6).
  - `sealed class CiVerdict`; `CiOk`; `CiProblem(String message)`. `CiVerdict ciVerdict(Object? runsJson, String sha)`.
  - Subcomando `verify [--repo <dir>] --tag <vX.Y.Z> [--main <ref>]` (padrão de `--main`: `origin/main`). No sucesso, imprime no stdout exatamente três linhas: `versao=<x.y.z>`, `commit=<sha40>`, `ultima=true|false`.
  - Subcomando `ci-status --runs <arquivo.json> --sha <sha>`: 0 ou 1, com a mensagem.

- [ ] **Step 1: Write the failing tests**

`verify_test.dart`. Cada grupo monta um repositório git temporário com `pubspec.yaml` (`version: 0.2.0`) e `CHANGELOG.md` com seção `## 0.2.0`. A `main` é o branch padrão; `--main main`.
- Tag leve `v0.2.0` em commit da `main` → 0. O stdout tem `versao=0.2.0`, `commit=<sha do commit>` e `ultima=true`.
- `verify com tag anotada → commit= é o sha do commit` (diferente do `git rev-parse v0.2.0`, que é o objeto da tag).
- Tag `v0.3.0` com pubspec `0.2.0` → 1; a mensagem cita as duas versões.
- Tag num commit fora da `main` (branch lateral) → 1, "não está contido em main".
- Seção ausente no CHANGELOG do commit da tag → 1. A árvore de trabalho com a seção certa não salva: o arquivo é lido do commit (D4).
- Tag inexistente → 1. `--tag 0.2.0` e `--tag v0.2.0-beta.1` → 1 (formato). Falta `--tag` → 64.
- Vários problemas ao mesmo tempo → todos no stderr, código 1.
- `verify v0.1.1 com v0.2.0 existente → ultima=false`. Com `v0.9.0` e `v0.10.0`, verificar `v0.10.0` → `ultima=true`. Tags `v1.0.0-rc` e `vtest` presentes não mudam o resultado.

`ci_status_test.dart` (JSON montado no teste, formato da API: `{"total_count":N,"workflow_runs":[{"run_number","run_attempt","head_sha","event","status","conclusion","html_url"}]}`):
- Uma execução `completed/success` → `CiOk`.
- Nenhuma execução para o sha → `CiProblem`, mensagem com o sha e "push na main".
- `completed/failure` → `CiProblem` com `failure` e a `html_url`.
- `execução mais nova verde vence a antiga falha` (`run_number` 10 falha, 11 sucesso → ok; a ordem no array não importa).
- `mais nova em andamento → 1, pede para esperar` (status `in_progress` ou `queued` → mensagem com "reexecute o release.yml").
- Execuções de outro sha ou `event` ≠ `push` são ignoradas.
- JSON malformado (não objeto, sem `workflow_runs`) → `CiProblem`, sem lançar.
- CLI: `ci-status` com arquivo ok → 0; falha → 1; arquivo inexistente → 1; falta `--sha` → 64.

- [ ] **Step 2: Run to verify they fail**

Run: `cd tool/release && dart test test/verify_test.dart test/ci_status_test.dart`
Expected: FAIL (subcomandos e funções inexistentes).

- [ ] **Step 3: Implement** `git.dart` (só `Process.runSync('git', …)`; uma `ProcessException` vira problema, não exceção), `isLatest`, `ciVerdict` (regras da D2) e os dois subcomandos.

- [ ] **Step 4: Run to verify they pass**

Run: `cd tool/release && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test`
Expected: tudo verde.

- [ ] **Step 5: Regressão contra o repositório real**

Run: `cd tool/release && dart run release verify --tag v0.1.0`
Expected: 0, com `versao=0.1.0`, `commit=16bd04e93ea337ec6960181d620853f638a66b9c` e `ultima=true`.

- [ ] **Step 6: Commit**

```bash
git add tool/release
git commit -m "feat(release): verify da tag e ci-status do commit"
```

---

### Task 3: action composta `publish-check`, `ci.yml` e testes de workflow

**Files:**
- Create: `.github/actions/publish-check/action.yml`
- Modify: `.github/workflows/ci.yml` (job `publish-check`)
- Modify: `tool/release/pubspec.yaml` (dev `yaml: ^3.1.0`)
- Test: `tool/release/test/workflows_test.dart`

**Interfaces:**
- Consumes: `release check` (Task 1).
- Produces:
  - `.github/actions/publish-check`: entrada `directory` (padrão `.`). Pressupõe checkout e `flutter-action` já feitos. Passos (todos `shell: bash`, `working-directory: ${{ inputs.directory }}`): `flutter pub get`, `flutter pub publish --dry-run`, `dart pub global activate pana 0.23.19` e o bloco do pana com `--exit-code-threshold 10` e o resumo no job. O texto e os comentários vêm do `ci.yml` atual.
  - Em `workflows_test.dart`, os helpers `Map workflow(String name)` e `Map action(String name)`, que leem de `../../.github/`. As Tasks 5 e 6 acrescentam grupos nesse arquivo.

- [ ] **Step 1: Write the failing tests**

Em `workflows_test.dart`:
- `todo uses: externo é fixado por SHA com comentário de versão`. Percorre o **texto** de cada `.github/workflows/*.yml` e `.github/actions/*/action.yml`. Toda linha `uses:` que não começa por `./` casa `@[0-9a-f]{40} # v\d`. Os workflows atuais passam aqui (regressão).
- `mesmo pin para a mesma action em todos os arquivos` (ex.: um único SHA para `actions/checkout`).
- `ci.yml: publish-check usa a action composta e roda release check`. O job tem um passo `uses: ./.github/actions/publish-check` e um passo com `working-directory: tool/release` cujo `run` contém `dart test` e `dart run release check`.
- `publish-check: pana 0.23.19 com limiar 10`. O texto da action contém `pana 0.23.19` e `--exit-code-threshold 10`, e o `ci.yml` não contém mais `pana` fora da action.

- [ ] **Step 2: Run to verify they fail**

Run: `cd tool/release && dart pub get && dart test test/workflows_test.dart`
Expected: os dois testes de pin passam; os de `publish-check` falham.

- [ ] **Step 3: Implement** a action composta e troque os passos do job `publish-check` do `ci.yml` por `uses: ./.github/actions/publish-check`, seguido de:

```yaml
      # Ferramenta de lançamento: testes e a seção do CHANGELOG da versão do
      # pubspec (pega o PR de preparação incompleto antes do merge).
      - name: tool/release (testes e CHANGELOG)
        working-directory: tool/release
        run: |
          dart pub get
          dart analyze --fatal-infos
          dart test
          dart run release check
```

- [ ] **Step 4: Run to verify they pass**

Run: `cd tool/release && dart test && cd ../.. && actionlint`
Expected: testes verdes; actionlint sem saída.

- [ ] **Step 5: Commit**

```bash
git add .github/actions .github/workflows/ci.yml tool/release
git commit -m "ci: publish-check em action composta e conferência do CHANGELOG"
```

---

### Task 4: `docs_check --remote` compara com o `doc/` do commit publicado

**Files:**
- Create: `tool/docs_check/lib/src/at_commit.dart`
- Modify: `tool/docs_check/lib/src/remote.dart` (assinatura de `checkRemote`; o `_sha` passa a ser compartilhado)
- Modify: `tool/docs_check/lib/src/cli.dart` (modo remoto sem `HEAD`; `--commit` com `--remote` → 64; texto de uso)
- Modify: `.github/workflows/docs-site.yml` (só os comentários do topo e do passo: "igual ao `doc/` do commit publicado")
- Test: `tool/docs_check/test/at_commit_test.dart`; modificar `tool/docs_check/test/remote_test.dart` e `tool/docs_check/test/cli_test.dart`

**Interfaces:**
- Consumes: `buildManifest(Directory docRoot, {required String commit})` (existente).
- Produces:
  - `Future<Map<String, Object>?> manifestAtCommit(Directory repoRoot, String commit, StringSink out)`: valida o sha e `git cat-file -e <commit>^{commit}`, extrai `doc/` com `git archive --format=tar <commit> doc | tar -x -C <tmp>` e chama `buildManifest(<tmp>/doc, commit: commit)`. Apaga o temporário. Devolve null, com o motivo em `out`, se não for sha, se o commit for desconhecido ou se não houver `doc/`.
  - `checkRemote({required Uri url, required Future<Map<String, Object>?> Function(String commit) expectedFor, required Directory repoRoot, Duration timeout, required StringSink out})`: `expectedFor` null → 2 ("doc/ do commit publicado indisponível").

- [ ] **Step 1: Write the failing tests**

`at_commit_test.dart` (repositório temporário com `doc_tree.dart` e `git_repo.dart`):
- O commit A tem `doc/en/x.md` = "a". O commit B muda para "b". `manifestAtCommit(A)` é igual ao `buildManifest` do conteúdo de A (hash de "a") e tem `commit` = A.
- Sha desconhecido → null, "desconhecido". `--help` → null, "não é um sha", e o git não é chamado. Commit sem `doc/` → null.

`cli_test.dart`:
- **O caso do spec:** servidor local publica o manifesto do commit A; o `HEAD` é B, com `doc/` diferente; `--remote <url>` → **0**. Hoje dá 1.
- Publicado A, mas com um hash que não bate com o `doc/` de A → 1.
- Commit publicado desconhecido → 2.
- `--remote <url> --commit abc` → 64.

`remote_test.dart`: o helper `check` passa `expectedFor: (_) async => expected ?? manifest(head)`. Os testes atuais continuam com os mesmos códigos. Mais um: `expectedFor` devolve null → 2.

- [ ] **Step 2: Run to verify they fail**

Run: `cd tool/docs_check && dart test`
Expected: FAIL (`manifestAtCommit` inexistente; o caso do spec dá 1).

- [ ] **Step 3: Implement** a D11. No CLI, o modo remoto não calcula o `HEAD`; o `expectedFor` é `(c) => manifestAtCommit(repo, c, out)`.

- [ ] **Step 4: Run to verify they pass**

Run: `cd tool/docs_check && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test && dart run docs_check`
Expected: tudo verde; o modo local continua "paridade e trechos ok". Depois `cd ../site && dart test`: o `site` depende do `docs_check`, regressão. E `actionlint` na raiz, sem saída.

- [ ] **Step 5: Conferência ao vivo (só leitura)**

Run: `cd tool/docs_check && dart run docs_check --remote`
Expected: 0, "resultado: igual" (o site no ar saiu do merge #24, e o `doc/` desse commit é o publicado).

- [ ] **Step 6: Commit**

```bash
git add tool/docs_check .github/workflows/docs-site.yml
git commit -m "feat(docs_check): --remote compara com o doc/ do commit publicado"
```

---

### Task 5: `site.yml` gera o site de um ref dado

**Files:**
- Modify: `.github/workflows/site.yml`
- Test: `tool/release/test/workflows_test.dart` (grupo `site.yml`)

**Interfaces:**
- Produces: `site.yml` chamável como `uses: ./.github/workflows/site.yml` com `with: ref: <ref>` (`type: string`, `required: true`). O chamador concede `contents: read`, `pages: write` e `id-token: write`.

- [ ] **Step 1: Write the failing tests** (grupo `site.yml`)

- `on` não tem `push`; tem `workflow_call.inputs.ref` e `workflow_dispatch.inputs.ref`, ambos `required: true` e **sem** `default`.
- O checkout do job `build` usa `ref: ${{ inputs.ref }}`.
- `site.yml não usa GITHUB_SHA e carimba git rev-parse HEAD`: o texto não contém `GITHUB_SHA` nem `github.sha`; um passo grava `git rev-parse HEAD` numa saída ou variável usada em `--commit`.
- `concurrency.group` = `pages`, `cancel-in-progress: false` (regressão). `deploy` com `environment.name: github-pages`.
- O `ref` vindo da entrada não aparece interpolado dentro de `run:` (só via `env:`).

- [ ] **Step 2: Run to verify they fail**

Run: `cd tool/release && dart test test/workflows_test.dart`
Expected: FAIL no grupo `site.yml`.

- [ ] **Step 3: Implement** os gatilhos `workflow_call` e `workflow_dispatch`, ambos com `ref` obrigatório. O comentário do topo diz: o site sai do ref lançado; o `release.yml` chama; o disparo manual serve para corrigir texto, sem padrão para não publicar sem querer um ref antigo; o disparo é feito a partir da `main` (o ambiente `github-pages` só aceita `main` e tags `v*`). Depois do checkout, um passo `id: commit` com `echo "sha=$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"`, e `--commit "$COMMIT"` com `COMMIT: ${{ steps.commit.outputs.sha }}` via `env`.

- [ ] **Step 4: Run to verify they pass**

Run: `cd tool/release && dart test && cd ../.. && actionlint`
Expected: verde; actionlint sem saída.

- [ ] **Step 5: Commit**

```bash
git add .github/workflows/site.yml tool/release/test/workflows_test.dart
git commit -m "ci(site): gerar e publicar o site a partir de um ref dado"
```

---

### Task 6: `release.yml`

**Files:**
- Create: `.github/workflows/release.yml`
- Test: `tool/release/test/workflows_test.dart` (grupo `release.yml`)

**Interfaces:**
- Consumes: `release verify`, `release ci-status` e `release notes` (Tasks 1–2); `./.github/actions/publish-check` (Task 3); `./.github/workflows/site.yml` com `ref` (Task 5).
- Produces: as saídas do job `verify` (`tag`, `versao`, `commit`, `ultima`), usadas pelos jobs seguintes.

- [ ] **Step 1: Sonda da publicação Flutter por OIDC (D1), sem publicar**

1. `gh api 'repos/dart-lang/setup-dart/contents/lib/main.dart?ref=2286a0c042b44434fe26d292bbce8d34f7ec662b' --jq .content | base64 -d | grep -n -A25 'Future<void> createPubOIDCToken'`. Esperado: `getIDToken('https://pub.dev')`, `exportVariable('PUB_TOKEN', …)` e `dart pub token add https://pub.dev --env-var PUB_TOKEN`; retorno antecipado sem `ACTIONS_ID_TOKEN_REQUEST_URL`. Se o código for outro, pare e informe o controlador.
2. `d=$(mktemp -d); XDG_CONFIG_HOME=$d dart pub token add https://pub.dev --env-var PUB_TOKEN && XDG_CONFIG_HOME=$d flutter pub token list`. Esperado: `https://pub.dev` listado, ou seja, o Flutter lê o arquivo que o Dart grava. Repita com `flutter pub token add … --env-var PUB_TOKEN`: não pode falhar, mesmo com a entrada já existente.
3. Registre o resultado (comandos e saídas) no relatório da task. Ele vai para o `RELEASING.md` na Task 7.

- [ ] **Step 2: Write the failing tests** (grupo `release.yml`)

- `on.push.tags` = `['v[0-9]+.[0-9]+.[0-9]+']`; nenhum `branches`. `on.workflow_dispatch.inputs.tag` `required: true`, sem `default`.
- `permissions` no topo = `{contents: read}`. `concurrency.group` contém a tag, `cancel-in-progress: false`.
- `verify`: `permissions` `{contents: read, actions: read}`; usa a action composta com `directory: pacote`; tem um passo com `release verify` e outro com `gh api` + `release ci-status`; o checkout do pacote tem `ref: refs/tags/…` e `fetch-depth: 0`.
- `publish`: `needs: verify`; `if` exige `github.event_name == 'push'`; `environment` = `pub.dev`; `permissions` contém `id-token: write` e não contém `contents: write`. A ordem dos passos é flutter-action → `flutter pub get` → setup-dart → `flutter pub token add https://pub.dev --env-var PUB_TOKEN` → `flutter pub publish --force`.
- `publish-ensaio`: `if` exige `workflow_dispatch`; sem `environment`; sem `id-token` nas permissões; termina em `flutter pub publish --dry-run`.
- `github-release`: `needs: publish`; só `push`; `permissions` `{contents: write}`; o `run` contém `release notes`, `gh release view` e `--latest=`.
- `site`: `needs: [verify, github-release]`; `if` exige `push` e `needs.verify.outputs.ultima == 'true'`; `uses: ./.github/workflows/site.yml`; `with.ref` vem da tag; `permissions` `{contents: read, pages: write, id-token: write}`.
- Só os jobs `publish` e `site` têm `id-token: write` (invariante entre todos os jobs).

- [ ] **Step 3: Run to verify they fail**

Run: `cd tool/release && dart test test/workflows_test.dart`
Expected: FAIL (`release.yml` inexistente).

- [ ] **Step 4: Implement `release.yml`**

Esqueleto fixado (corpos dos passos a cargo do implementador, com comentários em português):

```yaml
name: release
on:
  push:
    tags: ['v[0-9]+.[0-9]+.[0-9]+']
  workflow_dispatch:
    inputs:
      tag:
        description: Tag já existente a ensaiar (confere e faz dry-run; não publica)
        type: string
        required: true
permissions:
  contents: read
concurrency:
  group: release-${{ github.event_name == 'push' && github.ref_name || inputs.tag }}
  cancel-in-progress: false
jobs:
  verify:        # checkout raiz (ferramenta) + checkout pacote/ (refs/tags/<tag>, fetch-depth 0)
                 # → flutter-action → release verify --repo ../../pacote --tag → saídas
                 # → gh api runs?head_sha=<commit>&event=push&per_page=100 → release ci-status
                 # → publish-check (directory: pacote) → release notes no $GITHUB_STEP_SUMMARY
  publish:       # push; environment pub.dev; id-token: write (D1)
  publish-ensaio:  # workflow_dispatch; mesmos passos sem token, --dry-run
  github-release:  # push; contents: write; gh release create|edit --verify-tag --notes-file --latest=<ultima> (D7)
  site:          # push e ultima == 'true'; uses ./.github/workflows/site.yml com ref: refs/tags/<tag>
```

A tag entra nos `run:` só via `env:`. No `ci-status`, `GH_TOKEN: ${{ github.token }}` e o repositório de `github.repository`. A mensagem de CI pendente ou falho já vem da ferramenta e termina o job sem esperar.

- [ ] **Step 5: Run to verify they pass**

Run: `cd tool/release && dart test && cd ../.. && actionlint`
Expected: verde; actionlint sem saída.

- [ ] **Step 6: Commit**

```bash
git add .github/workflows/release.yml tool/release/test/workflows_test.dart
git commit -m "ci: workflow de lançamento por tag com publicação OIDC no pub.dev"
```

---

### Task 7: `RELEASING.md`, `.pubignore` e pendências

**Files:**
- Create: `RELEASING.md`
- Modify: `.pubignore` (linha `/RELEASING.md`, na seção "Fora do pacote publicado")
- Modify: `docs/PENDENCIAS.md`

- [ ] **Step 1: Failing check**

Run: `flutter pub publish --dry-run 2>&1 | grep RELEASING`
Expected: depois de criar o arquivo e **antes** de mexer no `.pubignore`, aparece `RELEASING.md` na lista do pacote.

- [ ] **Step 2: Write `RELEASING.md`** (português, curto)

Os três passos do mantenedor (spec, "Fluxo do mantenedor"), com os comandos exatos: `git tag v0.2.0 <sha do merge>` (ou `-a`), `git push origin v0.2.0` e a aprovação no ambiente `pub.dev`. Depois, "Se algo falhar":
- CI pendente/falho → esperar ou reexecutar o job instável, e reexecutar o `release.yml` da tag.
- Falha depois do `publish` → "Re-run failed jobs", nunca "all" (D7).
- Tag errada antes do `publish` → apagar a tag (o ruleset exige admin) e refazer.
- Plano B da publicação OIDC (D1, com o resultado da sonda da Task 6).
- Corrigir texto do site sem lançar: `gh workflow run site.yml --ref main -f ref=<tag ou sha>`.
- Ensaio: `gh workflow run release.yml --ref main -f tag=<tag existente>`.

Uma linha avisa que o site mostra a última versão lançada (D6) e que a landing também só muda num lançamento ou num disparo manual.

- [ ] **Step 3: `.pubignore` e `PENDENCIAS.md`**

Acrescente `/RELEASING.md` ao `.pubignore`. Em `docs/PENDENCIAS.md`, duas linhas: pré-lançamentos automatizados (`-dev`/`-beta.N`), não objetivo da esteira; e a troca pelo `dart-lang/setup-dart/.github/workflows/publish.yml` caso ele passe a empacotar com o Flutter.

- [ ] **Step 4: Verify**

Run: `flutter pub publish --dry-run 2>&1 | grep -c RELEASING`
Expected: `0`, e o dry-run continua sem avisos novos.

- [ ] **Step 5: Commit**

```bash
git add RELEASING.md .pubignore docs/PENDENCIAS.md
git commit -m "docs: guia de lançamento fora do pacote"
```

---

### Task 8: Fechamento (suítes, actionlint e PR)

**Files:** nenhum novo. Só correções que a suíte apontar.

- [ ] **Step 1: Ferramentas**

Run: `for d in tool/release tool/docs_check tool/site; do (cd $d && dart pub get && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test) || echo "FALHOU $d"; done`
Expected: nenhuma linha `FALHOU`.

- [ ] **Step 2: Pacote (regressão; nada em `lib/` mudou)**

Run: `flutter analyze --fatal-infos && flutter pub publish --dry-run`
Expected: "No issues found!" e o dry-run sem avisos novos.

- [ ] **Step 3: Workflows**

Run: `actionlint`
Expected: sem saída. Sem `actionlint` instalado: `go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.12`.

- [ ] **Step 4: Gerar o site como o CI**

Run: `cd tool/site && dart run site --commit "$(git rev-parse HEAD)" --out ../../build/site && dart run site media --out ../../build/site`
Expected: sai 0.

- [ ] **Step 5: PR (só com OK do usuário)**

Peça o OK antes do push. Depois, `gh pr create` com texto curto:
- **Problema:** lançamento manual; nada conferia tag × pubspec × CHANGELOG × CI; o site saía da `main`.
- **Mudança:** `tool/release`, `release.yml`, `site.yml` por ref, `docs_check --remote` pelo commit publicado e a action `publish-check`.
- **Testes:** os arquivos novos e alterados; actionlint.
- **Depois do merge:** a Task 9.

Termine com as linhas de atribuição que a conversa indicar.

---

### Task 9: Configuração fora do repositório e ensaio — **controlador, com OK do usuário**

Implementadores não executam esta task. Os itens 1–4 podem ser feitos antes do merge; o ensaio (5–6), só depois, porque o `workflow_dispatch` exige o workflow na `main`. Peça o OK do usuário antes de cada bloco.

- [ ] **1. pub.dev** (navegador, `https://pub.dev/packages/galley/admin`, seção "Automated publishing"): ativar "Enable publishing from GitHub Actions"; Repository `EduardoSA8006/galley`; Tag pattern `v{{version}}`; "Require GitHub Actions environment" ligado, com o ambiente `pub.dev`. Conferir que ficou salvo, recarregando a página.

- [ ] **2. Ambiente `pub.dev`**

```bash
uid=$(gh api users/EduardoSA8006 --jq .id)
jq -n --argjson id "$uid" '{reviewers:[{type:"User",id:$id}],prevent_self_review:false,can_admins_bypass:false,deployment_branch_policy:{protected_branches:false,custom_branch_policies:true}}' \
  | gh api -X PUT repos/EduardoSA8006/galley/environments/pub.dev --input -
gh api -X POST repos/EduardoSA8006/galley/environments/pub.dev/deployment-branch-policies -f name='v*' -f type=tag
```

`prevent_self_review: false`, porque quem envia a tag é o mesmo revisor. Conferir com `gh api repos/EduardoSA8006/galley/environments/pub.dev`.

- [ ] **3. Ambiente `github-pages`** (hoje: política `main`, tipo branch)

```bash
gh api -X POST repos/EduardoSA8006/galley/environments/github-pages/deployment-branch-policies -f name='v*' -f type=tag
gh api repos/EduardoSA8006/galley/environments/github-pages/deployment-branch-policies --jq '.branch_policies[]|[.name,.type]|@tsv'
```

Esperado: `main branch` e `v* tag`. O `workflow_dispatch` do `site.yml` roda da `main`, que já é aceita.

- [ ] **4. Ruleset de tags `v*`** (criar, mover e apagar só com bypass de admin)

```bash
gh api -X POST repos/EduardoSA8006/galley/rulesets --input - <<'EOF'
{"name":"tags de lançamento","target":"tag","enforcement":"active",
 "conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},
 "rules":[{"type":"creation"},{"type":"update"},{"type":"deletion"}],
 "bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]}
EOF
```

`actor_id 5` é o papel Admin. Conferir que o usuário (dono) consegue enviar uma tag de teste fora do padrão, por exemplo `x-teste`, e apagá-la. Não testar com `v*`, que dispararia o `release.yml`.

- [ ] **5. Ensaio do `release.yml`** (depois do merge)

`gh workflow run release.yml --ref main -f tag=v0.1.0`. Esperado:
- `verify` verde, com `versao=0.1.0`, `commit=16bd04e9…`, `ultima=true`, CI `success` (execução 48415672327) e a seção 0.1.0 no resumo;
- `publish-ensaio` verde (dry-run com flutter-action + setup-dart);
- `publish`, `github-release` e `site` pulados.

- [ ] **6. Ensaio do `site.yml` e do `docs-site.yml`** (depois do merge)

`c=$(curl -s https://galley.eduardoalves.online/docs/manifest.json | jq -r .commit)` (o commit no ar, merge #24). Depois `gh workflow run site.yml --ref main -f ref=$c`. Isso republica o mesmo conteúdo e não leva ao ar API ainda não lançada que tenha entrado na `main`. Esperado: deploy verde, e o manifesto publicado continua com `commit` = `$c`. Por fim, `gh workflow run docs-site.yml`; esperado: verde, "resultado: igual".

Registrar os links das execuções no relatório ao usuário. A primeira publicação real é a 0.2.0, num PR à parte, fora deste plano.
