#!/system/bin/sh
# Sequência de gestos do comparativo, rodada no aparelho (empurrada para
# /data/local/tmp/bench/ pelo driver):
#
#   gestures.sh <tipo> <n> <cadência_ms> <x1> <y1> <x2> <y2> <dur_ms> <log> [primeiro]
#
# [primeiro] (padrão 0) é o índice do primeiro gesto: o orquestrador roda um
# gesto por chamada, com a espera de página estável entre eles, e os nomes
# (`gesture-<i>` no log e no trace_marker) seguem únicos na sequência.
#
# Para cada gesto i: grava "gesture-<i> <date +%s%N>" no <log> (antes da
# ação), escreve "B|$$|gesture-<i>" no trace_marker, faz o `input swipe`,
# escreve "E|$$" e dorme o que falta até a cadência (agenda absoluta a partir
# do primeiro gesto, sem acumular atraso). Se o SELinux negar o trace_marker,
# grava "marker-denied" uma vez no log e segue sem marcadores.
#
# A aritmética do mksh do Android é de 32 bits: o relógio é lido em
# microssegundos numa janela de 1000 s (dígitos 8–16 do `date +%s%N`).

tipo=$1
n=$2
cad=$3
x1=$4
y1=$5
x2=$6
y2=$7
dur=$8
log=$9
first=${10:-0}

tm=/sys/kernel/tracing/trace_marker
[ -e $tm ] || tm=/sys/kernel/debug/tracing/trace_marker

# Microssegundos dentro de uma janela de 1000 s (o "1" na frente evita que
# zeros à esquerda virem octal).
us() {
  t=$(date +%s%N)
  echo $((1${t:7:9} - 1000000000))
}

: >"$log"
echo "kind $tipo" >>"$log"
marker=1
i=0
t0=$(us)
while [ $i -lt "$n" ]; do
  g=$((first + i))
  echo "gesture-$g $(date +%s%N)" >>"$log"
  if [ $marker = 1 ]; then
    if ! echo "B|$$|gesture-$g" 2>/dev/null >$tm; then
      marker=0
      echo "marker-denied" >>"$log"
    fi
  fi
  input swipe "$x1" "$y1" "$x2" "$y2" "$dur"
  [ $marker = 1 ] && echo "E|$$" 2>/dev/null >$tm
  i=$((i + 1))
  [ $i -lt "$n" ] || break
  el=$(($(us) - t0))
  [ $el -lt 0 ] && el=$((el + 1000000000))
  rest=$((i * cad * 1000 - el))
  if [ $rest -gt 0 ]; then
    sleep "$((rest / 1000000)).$(printf %06d $((rest % 1000000)))"
  fi
done
