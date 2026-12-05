#!/system/bin/sh
# Abertura quente pelo botão "Abrir" da casca, rodada no aparelho (empurrada
# para /data/local/tmp/bench/ pelo driver):
#
#   open_warm.sh <x> <y> <press_ms> <log>
#
# Grava "warmPress <date +%s%N>" no <log> (antes da ação), escreve
# "B|$$|warmPress" no trace_marker (para o trace do Perfetto), faz a pressão
# parada (`input swipe x y x y <press_ms>`, a mesma dos outros toques) e
# escreve "E|$$". Se o SELinux negar o trace_marker, grava "marker-denied".

x=$1
y=$2
ms=$3
log=$4

tm=/sys/kernel/tracing/trace_marker
[ -e $tm ] || tm=/sys/kernel/debug/tracing/trace_marker

: >"$log"
echo "warmPress $(date +%s%N)" >>"$log"
marker=1
if ! echo "B|$$|warmPress" 2>/dev/null >$tm; then
  marker=0
  echo "marker-denied" >>"$log"
fi
input swipe "$x" "$y" "$x" "$y" "$ms"
[ $marker = 1 ] && echo "E|$$" 2>/dev/null >$tm
exit 0
