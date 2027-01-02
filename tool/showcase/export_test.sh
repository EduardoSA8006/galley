#!/usr/bin/env bash
# Testa a trava do `rm -rf` do export.sh. Roda uma cópia dele numa pasta
# temporária, com `flutter`, `cwebp` e `rm` falsos no PATH: nada é renderizado
# e o `rm` só anota o que apagaria.
#
# Uso: bash tool/showcase/export_test.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap '/bin/rm -rf "$tmp"' EXIT

proj="$tmp/repo/tool/showcase"
home="$tmp/home"
mkdir -p "$proj/build" "$home" "$tmp/bin"
cp "$here/export.sh" "$proj/export.sh"
ln -s "$home" "$proj/build/atalho"

log="$tmp/rm.log"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "%s"\n' "$log" > "$tmp/bin/rm"
# A renderização falsa falha: o script para logo depois do `rm`.
printf '#!/bin/sh\nexit 42\n' > "$tmp/bin/flutter"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/cwebp"
chmod +x "$tmp/bin/"*

fails=0

# run [VAR=valor...]: roda o export.sh; deixa o código de saída em $rc.
run() {
  : > "$log"
  rc=0
  env -u SHOWCASE_OUT HOME="$home" PATH="$tmp/bin:$PATH" "$@" \
    bash "$proj/export.sh" > "$tmp/out" 2>&1 || rc=$?
}

recusa() {
  run SHOWCASE_OUT="$1"
  if [ "$rc" -eq 1 ] && [ ! -s "$log" ] && grep -q SHOWCASE_OUT "$tmp/out"; then
    echo "ok: recusa '$1'"
  else
    echo "FALHOU: '$1' devia ser recusado (saída $rc; rm: $(tr '\n' ' ' < "$log"))"
    fails=$((fails + 1))
  fi
}

# aceita <pasta que o rm recebe> [VAR=valor...]
aceita() {
  local want="$1"
  shift
  run "$@"
  if [ "$rc" -eq 42 ] && [ "$(tail -n 1 "$log")" = "$want" ]; then
    echo "ok: aceita '${1:-padrão}'"
  else
    echo "FALHOU: '${1:-padrão}' devia apagar $want (saída $rc; rm: $(tr '\n' ' ' < "$log"))"
    fails=$((fails + 1))
  fi
}

recusa ''
recusa '/'
recusa '//'
recusa '.'
recusa '..'
recusa "$home"
recusa "$home/"
recusa "$tmp/fora"
recusa build
recusa build/
recusa build/.
recusa build/../lib
recusa buildx/showcase
recusa build/atalho
recusa build/atalho/fotos

aceita "$proj/build/showcase"
aceita "$proj/build/showcase" SHOWCASE_OUT=build/showcase/
aceita "$proj/build/outra pasta" SHOWCASE_OUT='build/outra pasta'
aceita "$proj/build/abs" SHOWCASE_OUT="$proj/build/abs"

[ "$fails" -eq 0 ] || { echo "$fails caso(s) falharam"; exit 1; }
echo "todos os casos passaram"
