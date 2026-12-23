#!/usr/bin/env bash
# Testes de integração no emulador Android (chamado pelo
# android-emulator-runner, com o diretório `example` como atual).
#
# 1. Espera o emulador assentar: `sys.boot_completed`, a animação de boot fora
#    de `running` (com `-no-boot-anim` ela pode nem aparecer) e a configuração
#    global (`am get-config`) igual por $SETTLE_SECONDS seguidos, com teto de
#    $SETTLE_MAX_SECONDS (passou do teto: avisa e segue).
# 2. Um arquivo por vez, acumulando falhas em vez de abortar na primeira, sob
#    um vigia que decide pelo logcat e pelo relatório json dos testes
#    (classify_run, em integration-android-lib.sh):
#    - Activity recriada no meio do teste: a engine é trocada, a suíte fica
#      órfã e o `flutter test` esperaria para sempre. O vigia vê o sinal em
#      segundos, avisa (`::warning::`) e repete o arquivo UMA vez; na segunda,
#      reprova.
#    - Teste que falhou, app morto ou arquivo que passa de $WATCHDOG_SECONDS
#      sem o sinal: reprova, sem repetir. O teto por teste do Dart (3 min, em
#      example/integration_test/binding.dart) não pega a engine recriada: o
#      timer morre junto com ela.
#    O exemplo declara todos os `configChanges`, então a recriação não é
#    esperada: o aviso traz o campo que mudou, para corrigir na origem.
# 3. Diagnóstico (tela, logcat, eventos, configuração) de cada execução que
#    não passa vai para $DIAG_DIR, que o workflow envia como artifact quando o
#    job falha. É guardado ANTES de matar o processo, com o app na tela.
#
# Ambiente:
#   DIAG_DIR            diretório dos diagnósticos
#                       (padrão: $RUNNER_TEMP/android-diag);
#   WATCHDOG_SECONDS    teto por arquivo (padrão: 360 = 2 testes × 3 min);
#   SETTLE_SECONDS      configuração estável por quanto tempo (padrão: 30);
#   SETTLE_MAX_SECONDS  teto da espera (padrão: 180);
#   POLL_SECONDS        intervalo das verificações (padrão: 5).
set -u

diag="${DIAG_DIR:-${RUNNER_TEMP:-/tmp}/android-diag}"
watchdog="${WATCHDOG_SECONDS:-360}"
settle="${SETTLE_SECONDS:-30}"
settle_max="${SETTLE_MAX_SECONDS:-180}"
poll="${POLL_SECONDS:-5}"

# shellcheck source=integration-android-lib.sh
. "$(dirname "$0")/integration-android-lib.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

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
  adb logcat -d -b events > "$diag/$1-eventos.txt" || true
  config > "$diag/$1-config.txt" || true
}

# Linhas do logcat que a decisão lê, desde $1 (hora do aparelho): sem a hora,
# um sinal do arquivo anterior poderia sobrar no buffer. Sem hora ou sem adb,
# sai vazio, e sem sinal não há repetição.
signals() {
  [ -n "$1" ] || return 0
  timeout 20 adb logcat -d -b main,system,events -T "$1" -s \
    ActivityManager:I CoreBackPreview:D \
    wm_relaunch_activity:I wm_relaunch_resume_activity:I 2>/dev/null | tr -d '\r'
}

# Mata o grupo do `flutter test` (TERM; KILL após 10 s).
stop_group() {
  local _
  kill -TERM -- "-$1" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 -- "-$1" 2>/dev/null || break
    sleep 1
  done
  kill -KILL -- "-$1" 2>/dev/null || true
  wait "$1" 2>/dev/null
}

# Roda um arquivo ($1) sob o vigia, com o diagnóstico em $2, e deixa em
# $verdict a resposta de classify_run. O `setsid` põe o `flutter` (script +
# dart) num grupo próprio, para o vigia matar o grupo inteiro.
run_watched() {
  local f=$1 name=$2 pid t=0 since results="$work/$2.json" log="$work/$2.txt"
  adb logcat -b all -c || true
  since=$(adb shell "date '+%m-%d %H:%M:%S.000'" 2>/dev/null | tr -d '\r')
  : > "$log"
  setsid flutter test "$f" --file-reporter "json:$results" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$t" -ge "$watchdog" ]; then
      signals "$since" > "$log"
      verdict=$(classify_run teto "$results" "$log")
      capture "$name"
      stop_group "$pid"
      return
    fi
    sleep "$poll"
    t=$((t + poll))
    signals "$since" > "$log"
    # Só a recriação encerra antes do teto (a suíte não volta), com ou sem
    # teste já reprovado; o resto espera o `flutter test` terminar.
    if [ "$(activity_state "$log")" = recriada ]; then
      verdict=$(classify_run rodando "$results" "$log")
      [ "$verdict" = rodando ] && continue
      capture "$name"
      # Terminou sozinho enquanto o diagnóstico era guardado: vale a saída.
      kill -0 "$pid" 2>/dev/null || break
      stop_group "$pid"
      return
    fi
  done
  wait "$pid"
  verdict=$(classify_run "$?" "$results" "$log")
  [ "$verdict" = passou ] || capture "$name"
}

wait_settled
rc=0
for f in integration_test/*_test.dart; do
  name=$(basename "$f" .dart)
  run_watched "$f" "$name"
  again=''
  if [ "$verdict" = recriada ]; then
    echo "::warning::$f: Activity recriada no meio do teste (mudança: $(relaunch_reason "$work/$name.txt")); repetindo o arquivo uma única vez"
    adb shell am force-stop "$PACKAGE" || true
    again=' de novo'
    name="$name-2"
    run_watched "$f" "$name"
  fi
  case "$verdict" in
    passou) continue ;;
    falhou) echo "::error::$f falhou" ;;
    recriada) echo "::error::$f: Activity recriada$again (mudança: $(relaunch_reason "$work/$name.txt")); diagnóstico no artifact android-diag" ;;
    morto) echo "::error::$f: o app morreu no meio do teste; diagnóstico no artifact android-diag" ;;
    *) echo "::error::$f sem resultado em ${watchdog}s (teste parado); diagnóstico no artifact android-diag" ;;
  esac
  rc=1
done
exit $rc
