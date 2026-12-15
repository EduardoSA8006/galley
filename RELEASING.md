# Lançamento

Guia do mantenedor. Fora do pacote publicado (`.pubignore`). O lançamento é por
tag: o `.github/workflows/release.yml` confere, publica no pub.dev, cria o
GitHub Release e publica o site.

## Os passos

1. **PR de preparação** (`release: 0.2.0`): `version: 0.2.0` no `pubspec.yaml` e
   a seção `## 0.2.0` do `CHANGELOG.md` fechada (sem marcador de "não
   lançado"). O CI confere isso em todo PR (`tool/release check`). Merge na
   `main` depois do CI verde.
2. **Tag, por uma pessoa**, no commit de merge da `main`, e envio dela:

   ```sh
   git tag v0.2.0 <sha do merge>      # ou: git tag -a v0.2.0 <sha do merge> -m "0.2.0"
   git push origin v0.2.0
   ```

   Tag leve ou anotada, as duas servem. A tag precisa ser enviada por uma
   pessoa: tags criadas com o `GITHUB_TOKEN` dentro de um workflow não disparam
   outros workflows.
3. **Aprovar o job `publish`** no ambiente `pub.dev` quando o GitHub pedir
   (Actions, execução `release`, "Review deployments").
4. **Mover a `bench-baseline`** para o mesmo commit, depois da publicação:

   ```sh
   git tag -f -a bench-baseline <sha do merge> -m "bench baseline: 0.2.0"
   git push -f origin bench-baseline
   ```

   O job `instructions` do `bench-nightly` reprova regressão acima de 10%
   contra essa tag. Mover a cada lançamento aceita como base o que foi
   lançado; sem isso a base envelhece, o job fica vermelho de vez e deixa de
   alarmar (ver `benchmark/README.md`, "Regressão gradual").

O `release.yml` roda `verify` (tag = `v` + `version`, seção no CHANGELOG,
commit contido na `main`, maior versão semântica, e o `ci.yml` do push na
`main` desse commit verde, todos os jobs) → `publish` (aprovação, OIDC;
pulado se a versão já está no pub.dev) → `github-release` (corpo = seção do
CHANGELOG) → `site` (só se a tag for a maior versão).

O site mostra a última versão lançada: a landing e o `doc/` também só mudam
num lançamento ou num disparo manual do `site.yml`.

## Travas que valem de verdade

São a segurança do lançamento, não opcionais; conferir se continuam de pé:

- **Aprovação do ambiente `pub.dev`** (revisor obrigatório).
- **Restrição de deploy do ambiente `pub.dev` a tags `v*`.**
- **Ruleset de tags `v*`** (só mantenedores criam e apagam).

As conferências do `verify` pegam engano, mas não substituem essas três.

O job `publish` roda a action de terceiros `subosito/flutter-action` (fixada por SHA) com `id-token: write`; o risco é aceito porque o job exige a aprovação do ambiente. Ao atualizar esse pin, revisar o diff da action.

## Se algo falhar

- **CI do commit pendente ou falho** (o `verify` falha): esperar o
  CI, ou reexecutar o job instável do `ci.yml`, e depois reexecutar o
  `release.yml` da tag. "Re-run all jobs" serve aqui: o `verify` roda de novo.
- **Falha depois do `publish`** (`github-release` ou `site`): use
  **"Re-run failed jobs"**. "Re-run all jobs" também funciona, mas reexecuta o
  `verify`, que exige o CI do commit ainda verde (e a tag ainda na `main`); o
  `publish` consulta o pub.dev e, se a versão já está lá, pula token e
  publicação e passa, deixando o Release e o site seguirem.
- **Tag errada, antes do `publish`**: apagar a tag (o ruleset exige admin;
  `git push origin :refs/tags/v0.2.0`), corrigir e refazer a tag. Depois do
  `publish` a versão no pub.dev não volta: só dá para lançar uma nova versão e,
  em até 7 dias da publicação, marcar a errada como *retracted* na aba Admin do
  pacote (impede novos consumidores de adotá-la; não apaga a versão).
- **Execuções em fila**: o `concurrency` guarda uma execução por tag; só uma
  fica pendente por grupo. Não dispare o ensaio de uma tag enquanto a execução
  real dela está na fila: a pendente seria substituída.
- **Falha de autenticação no `publish`**: a autenticação OIDC só é provada de
  verdade no primeiro lançamento real (o ensaio não cunha token). O fluxo é
  `setup-dart` cunha `PUB_TOKEN`, o passo "Registrar o token OIDC" falha se ele
  faltar, e `flutter pub token add` o entrega ao `flutter pub publish`. Se
  falhar na autenticação:
  1. Conferir na página admin do pacote no pub.dev: publicação por GitHub
     Actions ligada, repositório `EduardoSA8006/galley`, tag pattern
     `v{{version}}`, "Require GitHub Actions environment" = `pub.dev`.
  2. Plano B no job: cunhar o token à mão, em vez do `setup-dart`:
     `curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN"
     "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https://pub.dev"`, extrair o
     `value`, `echo "::add-mask::$TOKEN"`, exportar como `PUB_TOKEN` e seguir
     com `flutter pub token add`.
  3. Último recurso: publicar da máquina do mantenedor (`flutter pub publish`,
     a partir do commit da tag) e então "Re-run all jobs": o `publish` vê a
     versão no pub.dev, pula, e o Release e o site completam.

## Site sem lançar versão

Corrigir texto do site sem lançar:

```sh
gh workflow run site.yml --ref main -f ref=<tag, branch ou sha>
```

O `ref` é obrigatório e precisa estar na `main` (tag, branch ou commit já
mergeado): o `build` confere que o commit está contido em `refs/remotes/origin/main` (buscada explicitamente) antes
de rodar qualquer código e recusa ref de PR, branch ou SHA não mergeado. Logo,
a correção de texto precisa ser mergeada na `main` antes do disparo. Um ref de tag anterior ao subcomando `site media`
falha antes do deploy: use um commit recente da `main` ou uma tag
nova. O `docs-site.yml` compara o site com o `doc/` do commit publicado, então
esse disparo não o deixa vermelho.

## Ensaio

Conferir uma tag já existente sem publicar nada (o `verify` e um
`flutter pub publish --dry-run`; nunca publica, nem cria Release ou site):

```sh
gh workflow run release.yml --ref main -f tag=<tag existente>
```

Não dispare o ensaio de uma tag cuja execução real está na fila (ver acima).

## Ferramenta local

`tool/release` (`dart run release check | notes | verify | ci-status`, dentro de
`tool/release/`) é a mesma que o CI usa: `check` confere versão e CHANGELOG,
`notes --version <x.y.z>` imprime o corpo do Release dessa versão.
