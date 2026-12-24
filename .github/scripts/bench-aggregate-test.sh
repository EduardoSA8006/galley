#!/usr/bin/env bash
# Testes de bench-aggregate.sh, sem medir nada: fatias falsas com o código de
# saída e o relatório que o `tool/bench.dart` escreveria. O formato real do
# relatório é conferido em benchmark/test/modes/gate_summary_test.dart.
#
# Uso: bash .github/scripts/bench-aggregate-test.sh
# Crases do Markdown entre aspas simples, de propósito.
# shellcheck disable=SC2016
set -u

here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

check() { # descrição, esperado, obtido
  if [ "$2" = "$3" ]; then
    echo "ok    $1"
  else
    echo "FALHA $1: esperado '$2', obtido '$3'"
    fails=$((fails + 1))
  fi
}

has() { # descrição, texto, conteúdo
  case "$3" in
    *"$2"*) echo "ok    $1" ;;
    *)
      echo "FALHA $1: falta '$2' em:"
      printf '%s\n' "$3"
      fails=$((fails + 1))
      ;;
  esac
}

hasnt() { # descrição, texto, conteúdo
  case "$3" in
    *"$2"*)
      echo "FALHA $1: não devia ter '$2' em:"
      printf '%s\n' "$3"
      fails=$((fails + 1))
      ;;
    *) echo "ok    $1" ;;
  esac
}

# Relatório de uma fatia: ids regredidos e ids com checksum divergente,
# separados por espaço.
report() { # regredidos, divergentes
  local id r=0 c=0
  echo '| benchmark | base | head | variação | status |'
  echo '|---|---:|---:|---:|---|'
  echo '| `x/ok` | 10 | 10 | +0,000% | ok |'
  for id in $1; do
    echo "| \`$id\` | 10 | 20 | +100,000% | regressed |"
    r=$((r + 1))
  done
  if [ -n "$2" ]; then
    printf '\n## Checksums divergentes\n\n'
    for id in $2; do
      echo "- \`$id\`: base 1, head 2"
      c=$((c + 1))
    done
  fi
  printf '\n## Contagens brutas\n\n'
  echo "<!-- galley-gate regressed=$r checksum=$c -->"
}

new() { # começa um cenário vazio
  case_dir="$tmp/caso"
  rm -rf "$case_dir"
  mkdir -p "$case_dir/shards"
}

slice() { # índice, total, código, regredidos, divergentes
  local d="$case_dir/shards/s$1"
  mkdir -p "$d"
  echo "$1/$2" > "$d/shard"
  echo "$3" > "$d/exit-code"
  echo "{\"x/s$1\": {}}" > "$d/bmf.json"
  report "$4" "$5" > "$d/report.md"
}

run() { # rótulos: nenhum, novo, antigo ou ambos
  local reg=false sum=false
  case $1 in
    novo) sum=true ;;
    antigo) reg=true ;;
    ambos) reg=true sum=true ;;
  esac
  : > "$case_dir/summary"
  log=$(ACCEPT_REGRESSION=$reg ACCEPT_OUTPUT_CHANGE=$sum \
    NEEDS_RESULT=${NEEDS:-failure} GITHUB_STEP_SUMMARY="$case_dir/summary" \
    bash "$here/bench-aggregate.sh" "$case_dir/shards" "$case_dir/out" 2>&1)
  rc=$?
  # Só o veredito, sem os relatórios copiados depois dele.
  verdict=$(sed '/^| benchmark /,$d' "$case_dir/summary")
}

old=perf-regression-accepted
new=output-change-accepted

# --- tudo passou -------------------------------------------------------------
new
slice 1 2 0 '' ''
slice 2 2 0 '' ''
NEEDS=success run nenhum
check 'tudo passou' 0 "$rc"

# --- só checksum -------------------------------------------------------------
new
slice 1 2 0 '' ''
slice 2 2 2 '' 'a/um a/dois'
run nenhum
check 'só checksum, sem rótulo: reprova' 1 "$rc"
has 'só checksum, sem rótulo: sugere o novo' "$new" "$log"
hasnt 'só checksum, sem rótulo: não sugere o antigo' "$old" "$log$verdict"
run novo
check 'só checksum, rótulo novo: aprova' 0 "$rc"
has 'só checksum, rótulo novo: lista o id' '`a/dois`' "$verdict"
has 'só checksum, rótulo novo: diz o rótulo' "Aceito pelo rótulo \`$new\`" "$verdict"
has 'só checksum, rótulo novo: o custo foi comparado' 'O custo desses casos também foi comparado' "$verdict"
has 'só checksum, rótulo novo: avisa' '::warning::' "$log"
run antigo
check 'só checksum, rótulo antigo: aprova' 0 "$rc"
has 'só checksum, rótulo antigo: diz o rótulo' "Aceito pelo rótulo \`$old\`" "$verdict"

# --- só regressão ------------------------------------------------------------
new
slice 1 2 1 'b/lento' ''
slice 2 2 0 '' ''
run nenhum
check 'só regressão, sem rótulo: reprova' 1 "$rc"
has 'só regressão, sem rótulo: sugere o antigo' "$old" "$log"
hasnt 'só regressão, sem rótulo: não sugere o novo' "$new" "$log$verdict"
run novo
check 'só regressão, rótulo novo: reprova' 1 "$rc"
has 'só regressão, rótulo novo: sugere o antigo' "$old" "$log"
run antigo
check 'só regressão, rótulo antigo: aprova' 0 "$rc"
has 'só regressão, rótulo antigo: lista o id' '`b/lento`' "$verdict"

# --- os dois na mesma fatia (o código 2 encobre a regressão) -------------------
new
slice 1 2 2 'b/lento' 'a/um'
slice 2 2 0 '' ''
run nenhum
check 'mesma fatia, sem rótulo: reprova' 1 "$rc"
has 'mesma fatia, sem rótulo: sugere o antigo' "$old" "$log"
has 'mesma fatia, sem rótulo: sugere o novo' "$new" "$log"
run novo
check 'mesma fatia, rótulo novo: reprova' 1 "$rc"
has 'mesma fatia, rótulo novo: acusa a regressão' '`b/lento`' "$verdict"
hasnt 'mesma fatia, rótulo novo: não pede de novo o novo' "$new" "$log"
run antigo
check 'mesma fatia, rótulo antigo: aprova' 0 "$rc"
run ambos
check 'mesma fatia, os dois rótulos: aprova' 0 "$rc"
has 'mesma fatia, os dois rótulos: cita o novo' "Aceito pelo rótulo \`$new\`" "$verdict"
has 'mesma fatia, os dois rótulos: cita o antigo' "Aceito pelo rótulo \`$old\`" "$verdict"

# O mesmo id regrediu e mudou de checksum.
new
slice 1 1 2 'a/um' 'a/um'
run novo
check 'mesmo id nos dois, rótulo novo: reprova' 1 "$rc"

# --- os dois em fatias diferentes ----------------------------------------------
new
slice 1 2 1 'b/lento' ''
slice 2 2 2 '' 'a/um'
run nenhum
check 'fatias diferentes, sem rótulo: reprova' 1 "$rc"
run novo
check 'fatias diferentes, rótulo novo: reprova' 1 "$rc"
has 'fatias diferentes, rótulo novo: sugere o antigo' "$old" "$log"
run antigo
check 'fatias diferentes, rótulo antigo: aprova' 0 "$rc"

# --- na dúvida, o rótulo novo não aprova ---------------------------------------
doubt() { # descrição
  run novo
  check "$1, rótulo novo: reprova" 1 "$rc"
  has "$1, rótulo novo: diz a causa" 'não dá para separar' "$log"
  run antigo
  check "$1, rótulo antigo: aprova, como antes" 0 "$rc"
}
new
slice 1 1 2 '' 'a/um'
rm "$case_dir/shards/s1/report.md"
doubt 'relatório ausente'
new
slice 1 1 2 '' 'a/um'
sed -i '/galley-gate/d' "$case_dir/shards/s1/report.md"
doubt 'relatório sem o resumo da ferramenta'
new
slice 1 1 2 'b/lento' 'a/um'
sed -i 's/regressed=1/regressed=0/' "$case_dir/shards/s1/report.md"
doubt 'resumo discorda da tabela'
new
slice 1 1 1 '' 'a/um'
doubt 'resumo discorda do código de saída'

# --- fatias com problema: nenhum rótulo aprova -----------------------------------
new
slice 1 2 2 '' 'a/um'
run ambos
check 'fatia faltando, os dois rótulos: reprova' 1 "$rc"
has 'fatia faltando: diz qual' 'fatia 2/2 sem artefato' "$log"
new
slice 1 2 2 '' 'a/um'
slice 2 2 70 '' ''
run ambos
check 'falha de medição, os dois rótulos: reprova' 1 "$rc"
new
slice 1 2 2 '' 'a/um'
slice 2 2 0 '' ''
rm "$case_dir/shards/s2/bmf.json"
run ambos
check 'BMF ausente, os dois rótulos: reprova' 1 "$rc"
new
run ambos
check 'nenhuma fatia, os dois rótulos: reprova' 1 "$rc"

# --- o workflow lê os dois rótulos do evento, nos dois gates ---------------------
wf="$here/../workflows/bench-pr.yml"
for pair in "ACCEPT_REGRESSION $old" "ACCEPT_OUTPUT_CHANGE $new"; do
  read -r var label <<< "$pair"
  line="$var: \${{ contains(github.event.pull_request.labels.*.name, '$label') }}"
  check "workflow: $var nos dois gates" 2 "$(grep -cF "$line" "$wf")"
done

echo
if [ "$fails" != 0 ]; then
  echo "$fails verificação(ões) falharam"
  exit 1
fi
echo 'Tudo certo'
