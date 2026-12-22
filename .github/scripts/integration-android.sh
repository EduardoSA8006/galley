#!/usr/bin/env bash
# Testes de integração no emulador Android (chamado pelo
# android-emulator-runner, com o diretório `example` como atual).
#
# 1. Espera o emulador assentar: logo após o boot o sistema ainda reconfigura
#    teclado, SIM e pacotes, e uma mudança de configuração nessa janela
#    recriou a Activity no meio do app_test (engine nova, suíte órfã: o
#    `flutter test` esperou o resultado até o teto, PR #95). Espera
#    `sys.boot_completed`, a animação de boot fora de `running` (com
#    `-no-boot-anim` ela pode nem aparecer) e a configuração global
#    (`am get-config`) igual por $SETTLE_SECONDS seguidos, com teto de
#    $SETTLE_MAX_SECONDS (passou do teto: avisa e segue).
# 2. Um arquivo por vez, acumulando falhas em vez de abortar na primeira.
#    Vigia: um arquivo que passa de $WATCHDOG_SECONDS sem terminar tem tela
#    e logcat guardados ANTES de o processo ser morto (com o app ainda na
#    tela) e falha como "sem resultado". O teto por teste do Dart (3 min, em
#    example/integration_test/binding.dart) não pega esse caso: o timer morre
#    junto com a engine recriada.
# 3. Diagnóstico (tela, logcat, configuração) de cada arquivo que falha vai
#    para $DIAG_DIR, que o workflow envia como artifact. O logcat é limpo
#    antes de cada arquivo.
#
# Ambiente:
#   DIAG_DIR            diretório dos diagnósticos
#                       (padrão: $RUNNER_TEMP/android-diag);
#   WATCHDOG_SECONDS    teto por arquivo (padrão: 360 = 2 testes × 3 min);
#   SETTLE_SECONDS      configuração estável por quanto tempo (padrão: 30);
#   SETTLE_MAX_SECONDS  teto da espera (padrão: 180).
set -u

diag="${DIAG_DIR:-${RUNNER_TEMP:-/tmp}/android-diag}"
watchdog="${WATCHDOG_SECONDS:-360}"
settle="${SETTLE_SECONDS:-30}"
settle_max="${SETTLE_MAX_SECONDS:-180}"
poll=5

prop() { adb shell getprop "$1" 2>/dev/null | tr -d '\r'; }
config() { adb shell am get-config 2>/dev/null | tr -d '\r' | grep '^config:'; }

wait_settled() {
  local t=0
  until [ "$(prop sys.boot_completed)" = 1 ] &&
    [ "$(prop init.svc.bootanim)" != running ]; do
    if [ "$t" -ge "$settle_max" ]; then
      echo "::warning::emulador sem boot completo após ${settle_max}s; seguindo"
      return
    fi
    sleep "$poll"
    t=$((t + poll))
  done
  local last cur stable=0
  last=$(config)
  while [ "$stable" -lt "$settle" ]; do
    if [ "$t" -ge "$settle_max" ]; then
      echo "::warning::configuração do emulador ainda mudando após ${settle_max}s; seguindo"
      break
    fi
    sleep "$poll"
    t=$((t + poll))
    cur=$(config)
    if [ "$cur" = "$last" ]; then
      stable=$((stable + poll))
    else
      echo "Configuração mudou: $cur"
      last=$cur
      stable=0
    fi
  done
  echo "Emulador assentado em ${t}s: $last"
}

capture() {
  mkdir -p "$diag"
  adb exec-out screencap -p > "$diag/$1-tela.png" || true
  adb logcat -d > "$diag/$1-logcat.txt" || true
  config > "$diag/$1-config.txt" || true
}

# Roda um arquivo sob o vigia. Saída: a do `flutter test`, ou 124 se o vigia
# disparou. O `setsid` põe o `flutter` (script + dart) num grupo próprio, para
# o vigia matar o grupo inteiro.
run_watched() {
  local f=$1 name=$2 pid t=0
  setsid flutter test "$f" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$t" -ge "$watchdog" ]; then
      capture "$name"
      kill -TERM -- "-$pid" 2>/dev/null || true
      sleep 10
      kill -KILL -- "-$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep "$poll"
    t=$((t + poll))
  done
  wait "$pid"
}

wait_settled
rc=0
for f in integration_test/*_test.dart; do
  name=$(basename "$f" .dart)
  adb logcat -c || true
  run_watched "$f" "$name"
  code=$?
  if [ "$code" = 124 ]; then
    echo "::error::$f sem resultado em ${watchdog}s (engine recriada ou teste parado); tela e logcat no artifact android-diag"
    rc=1
  elif [ "$code" != 0 ]; then
    echo "::error::$f falhou"
    capture "$name"
    rc=1
  fi
done
exit $rc
