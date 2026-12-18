#!/usr/bin/env bash
# Antes e depois de um PR da fluidez da rolagem (F3): o app flutter_layout
# do benchmark, em perfil, construído na base do PR ("antes") e nesta
# worktree ("depois"); 3 rodadas intercaladas (antes, depois) de cada
# bench, com `--iterations 2 --timing`.
#
# Uso: benchmark/tool/fluidez_antes_depois.sh <N> <bench>...
#   <N>      número do PR (nomeia a worktree "antes" e a pasta das saídas);
#   <bench>  id do bench (ex.: fluidez/fling, fluidez/strip-costs).
#
# "Antes" é a worktree em $ANTES, se dada (caminho relativo conta da raiz
# do repositório principal, não da worktree onde o script roda: por exemplo
# `ANTES=.worktrees/fluidez-cpu-base`); senão,
# `.worktrees/fluidez-antes-pr<N>` na raiz do repositório, destacada em
# `git merge-base origin/main HEAD` (criada se não existe; senão, levada a
# esse commit com `checkout --detach`).
#
# Saídas em `.superpowers/fluidez/pr<N>/<bench>-<lado>-<i>.txt` desta
# worktree (o `/` do id vira `-`). Exige o governador da CPU em
# `performance`.
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "uso: $0 <N> <bench>..." >&2
  exit 2
fi
n=$1
shift
benches=("$@")

governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)
if [[ $governor != performance ]]; then
  echo "governador da CPU em '$governor', não 'performance': abortado" >&2
  exit 1
fi

depois=$(git rev-parse --show-toplevel)
common=$(git -C "$depois" rev-parse --path-format=absolute --git-common-dir)
raiz=$(dirname "$common")
base=$(git -C "$depois" merge-base origin/main HEAD)

if [[ -n ${ANTES:-} ]]; then
  antes=$ANTES
  [[ $antes == /* ]] || antes=$raiz/$antes
  if [[ ! -d $antes ]]; then
    echo "ANTES: '$ANTES' não existe (procurado em $antes)" >&2
    exit 1
  fi
else
  antes=$raiz/.worktrees/fluidez-antes-pr$n
  if [[ -d $antes ]]; then
    git -C "$antes" checkout --detach "$base"
  else
    git -C "$depois" worktree add --detach "$antes" "$base"
  fi
fi
echo "antes:  $antes ($(git -C "$antes" rev-parse --short HEAD))"
echo "depois: $depois ($(git -C "$depois" rev-parse --short HEAD))"

# O lado "antes" precisa conhecer os benches (a base do PR 1 não tem os
# de fluidez: use ANTES); confere antes de gastar minutos de build.
for bench in "${benches[@]}"; do
  if ! grep -rqF "'$bench'" "$antes/benchmark/flutter_layout/lib"; then
    echo "o lado antes ($antes) não tem o bench '$bench'" >&2
    exit 1
  fi
done

for lado in "$antes" "$depois"; do
  (cd "$lado/benchmark/flutter_layout" && flutter build linux --profile)
  # O build reescreve o lock do app (pub get): volta ao commitado, para a
  # worktree não ficar suja nem travar o próximo `checkout --detach`.
  git -C "$lado" checkout -- benchmark/flutter_layout/pubspec.lock
done

app=build/linux/x64/profile/bundle/galley_flutter_layout
saida=$depois/.superpowers/fluidez/pr$n
mkdir -p "$saida"

falhas=0
for i in 1 2 3; do
  for bench in "${benches[@]}"; do
    for nome in antes depois; do
      if [[ $nome == antes ]]; then lado=$antes; else lado=$depois; fi
      arquivo=$saida/${bench//\//-}-$nome-$i.txt
      echo "rodada $i: $bench ($nome) -> $arquivo"
      if ! (cd "$lado/benchmark/flutter_layout" &&
        "./$app" --bench "$bench" --iterations 2 --timing) >"$arquivo" 2>&1; then
        echo "falhou: $bench ($nome), rodada $i (ver $arquivo)" >&2
        falhas=$((falhas + 1))
      fi
    done
  done
done

if [[ $falhas -gt 0 ]]; then
  echo "$falhas execuções falharam" >&2
  exit 1
fi
