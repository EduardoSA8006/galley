#!/usr/bin/env bash
# Junta as fatias de um gate do bench-pr (instructions ou ab) e decide o
# veredito do check obrigatório.
#
# Uso: bench-aggregate.sh <shards-dir> <out-dir>
#
# Cada subdiretório de <shards-dir> é o artefato de uma fatia, com:
#   shard      "i/n" (de strategy.job-index/job-total, gravado pelo job);
#   exit-code  código de saída do `tool/bench.dart` (0, 1, 2, 69 ou 70);
#   bmf.json e report.md, quando a medição chegou a escrevê-los.
#
# Ambiente:
#   ACCEPT_REGRESSION     "true" se o PR tem o rótulo
#                         perf-regression-accepted: aceita regressão e
#                         checksum divergente;
#   ACCEPT_OUTPUT_CHANGE  "true" se o PR tem o rótulo output-change-accepted:
#                         aceita só checksum divergente (os dois rótulos são
#                         lidos do evento pelo workflow, nunca do artefato);
#   NEEDS_RESULT       resultado agregado dos jobs de fatia;
#   GITHUB_STEP_SUMMARY  resumo do job (opcional).
#
# Grava <out-dir>/bmf.json (união dos BMFs) e <out-dir>/report.md. Sai com 0
# se todas as fatias existem, concordam no total, têm BMF e passaram; ou se
# as únicas falhas são regressão (1) ou checksum divergente (2) e os rótulos
# presentes cobrem todas (aviso no resumo). Sai com 1 em qualquer outro caso.
#
# O código 2 encobre uma regressão na mesma fatia. Por isso regressões e
# checksums vêm do relatório: da tabela, da lista de checksums e da linha
# `<!-- galley-gate regressed=N checksum=M -->` do harness, que têm de
# concordar entre si e com o código. Se não concordam, ou falta o relatório,
# output-change-accepted não aprova.
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "uso: $0 <shards-dir> <out-dir>" >&2
  exit 64
fi
shards=$1
out=$2
regression_label=perf-regression-accepted
output_label=output-change-accepted
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
accept_regression=${ACCEPT_REGRESSION:-false}
accept_output=${ACCEPT_OUTPUT_CHANGE:-false}
needs=${NEEDS_RESULT:-success}

mkdir -p "$out"
shopt -s nullglob

problems=()
total=""
declare -A codes=()
declare -A dirs=()
for dir in "$shards"/*/; do
  dir=${dir%/}
  name=$(basename "$dir")
  id=$(tr -d '[:space:]' 2>/dev/null < "$dir/shard" || true)
  if ! [[ $id =~ ^([1-9][0-9]{0,2})/([1-9][0-9]{0,2})$ ]]; then
    problems+=("artefato $name sem identificação válida da fatia")
    continue
  fi
  i=${BASH_REMATCH[1]}
  n=${BASH_REMATCH[2]}
  if [ -z "$total" ]; then
    total=$n
  elif [ "$n" != "$total" ]; then
    problems+=("fatias discordam do total ($n e $total)")
  fi
  if [ -n "${codes[$i]+x}" ]; then
    problems+=("fatia $i repetida")
    continue
  fi
  code=$(tr -d '[:space:]' 2>/dev/null < "$dir/exit-code" || true)
  [[ $code =~ ^[0-9]{1,3}$ ]] || code=ausente
  codes[$i]=$code
  dirs[$i]=$dir
done

if [ -z "$total" ]; then
  problems+=("nenhuma fatia produziu artefato")
else
  for ((i = 1; i <= total; i++)); do
    [ -n "${codes[$i]+x}" ] || problems+=("fatia $i/$total sem artefato")
  done
  bmfs=("$shards"/*/bmf.json)
  if [ "${#bmfs[@]}" -ne "$total" ]; then
    problems+=("${#bmfs[@]} BMF(s) para $total fatia(s): parte do catálogo não foi medida")
  fi
fi

# Junta BMFs (ids disjuntos entre fatias) e relatórios, em ordem de fatia.
bmfs=("$shards"/*/bmf.json)
if [ "${#bmfs[@]}" -gt 0 ]; then
  jq -s 'add' "${bmfs[@]}" > "$out/bmf.json"
fi
: > "$out/report.md"
for i in $(printf '%s\n' "${!dirs[@]}" | sort -n); do
  if [ -f "${dirs[$i]}/report.md" ]; then
    cat "${dirs[$i]}/report.md" >> "$out/report.md"
    printf '\n---\n\n' >> "$out/report.md"
  fi
done

flagged=()
for i in $(printf '%s\n' "${!codes[@]}" | sort -n); do
  case ${codes[$i]} in
    0) ;;
    1 | 2) flagged+=("$i") ;;
    *) problems+=("fatia $i/$total saiu com código ${codes[$i]}") ;;
  esac
done
if [ "$needs" != success ] && [ ${#flagged[@]} -eq 0 ] && [ ${#problems[@]} -eq 0 ]; then
  problems+=("jobs de fatia terminaram com '$needs'")
fi

# Benchmarks regredidos, checksums divergentes e fatias em que os dois não se
# separam, extraídos dos relatórios das fatias reprovadas.
regressed=()
changed=()
unclear=()
for i in "${flagged[@]}"; do
  report="${dirs[$i]}/report.md"
  if ! [ -f "$report" ]; then
    unclear+=("fatia $i/$total: relatório ausente")
    continue
  fi
  mapfile -t rows < <(awk '
    /\| regressed \|$/ {
      split($0, cell, "|")
      gsub(/^ +| +$/, "", cell[2])
      print cell[2]
    }
  ' "$report")
  mapfile -t sums < <(awk '
    /^## / { c = /^## Checksums divergentes/; next }
    c && /^- `/ { print substr($0, 3) }
  ' "$report")
  regressed+=("${rows[@]}")
  changed+=("${sums[@]}")
  expected="<!-- galley-gate regressed=${#rows[@]} checksum=${#sums[@]} -->"
  if [ "$(grep '^<!-- galley-gate ' "$report" || true)" != "$expected" ]; then
    unclear+=("fatia $i/$total: o resumo do harness falta ou discorda do relatório")
  elif { [ "${codes[$i]}" = 2 ] && [ ${#sums[@]} -eq 0 ]; } ||
    { [ "${codes[$i]}" = 1 ] && { [ ${#sums[@]} -gt 0 ] || [ ${#rows[@]} -eq 0 ]; }; }; then
    unclear+=("fatia $i/$total: o relatório discorda do código de saída ${codes[$i]}")
  fi
done

# Seção do resumo com uma lista, se não vazia.
section() { # título, itens...
  local title=$1 item
  shift
  [ $# -gt 0 ] || return 0
  printf '%s\n\n' "$title"
  for item in "$@"; do echo "- $item"; done
  echo
}

status=0
if [ ${#problems[@]} -gt 0 ]; then
  {
    echo '## Veredito: reprovado (fatias incompletas ou com falha)'
    echo
    for p in "${problems[@]}"; do echo "- $p"; done
    echo
  } >> "$summary"
  for p in "${problems[@]}"; do echo "::error::$p"; done
  status=1
elif [ ${#flagged[@]} -gt 0 ]; then
  # Quem aceita cada tipo; vazio = ninguém. A regressão e a dúvida só passam
  # com perf-regression-accepted.
  by_regression=""
  by_output=""
  if [ "$accept_regression" = true ]; then
    by_regression=$regression_label
    by_output=$regression_label
  fi
  if [ "$accept_output" = true ]; then by_output=$output_label; fi

  errors=()
  if [ -z "$by_regression" ]; then
    [ ${#regressed[@]} -eq 0 ] ||
      errors+=("${#regressed[@]} regressão(ões) de desempenho; se for de propósito, aplique o rótulo $regression_label.")
    [ ${#unclear[@]} -eq 0 ] ||
      errors+=("não dá para separar regressão de checksum divergente (${unclear[*]}); $output_label não vale neste caso.")
  fi
  if [ -z "$by_output" ] && [ ${#changed[@]} -gt 0 ]; then
    errors+=("${#changed[@]} checksum(s) divergente(s): o resultado mudou; se for de propósito, aplique o rótulo $output_label.")
  fi

  verdict_of() { # rótulo que aceita, ou vazio
    if [ -n "$1" ]; then echo "Aceito pelo rótulo \`$1\`"; else echo 'Não aceito'; fi
  }
  {
    if [ ${#errors[@]} -eq 0 ]; then
      echo '## Veredito: aprovado por rótulo'
    else
      echo '## Veredito: reprovado (regressão ou checksum divergente)'
    fi
    echo
    section "$(verdict_of "$by_regression"): regressão de desempenho" "${regressed[@]}"
    section "$(verdict_of "$by_output"): checksum divergente (o resultado mudou)" "${changed[@]}"
    if [ ${#changed[@]} -gt 0 ]; then
      echo 'O custo desses casos também foi comparado: se algum passou do limite, está na lista de regressões.'
      echo
    fi
    section "$(verdict_of "$by_regression"): fatias em que regressão e checksum não se separam" "${unclear[@]}"
    section 'O que falta (só quem tem acesso de escrita aplica rótulo; ver benchmark/README.md):' "${errors[@]}"
  } >> "$summary"
  if [ ${#errors[@]} -eq 0 ]; then
    echo "::warning::Aceito por rótulo: ${#regressed[@]} regressão(ões)${by_regression:+ ($by_regression)}, ${#changed[@]} checksum(s) divergente(s) ($by_output) (fatias ${flagged[*]})."
  else
    for e in "${errors[@]}"; do echo "::error::$e"; done
    status=1
  fi
else
  echo "Todas as $total fatia(s) passaram."
fi

[ ! -s "$out/report.md" ] || cat "$out/report.md" >> "$summary"
exit "$status"
