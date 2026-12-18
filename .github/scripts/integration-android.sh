#!/usr/bin/env bash
# Testes de integração no emulador Android (chamado pelo
# android-emulator-runner, com o diretório `example` como atual).
#
# Um arquivo por vez, com teto de 900 s cada, acumulando falhas em vez de
# abortar na primeira. Quando um arquivo falha ou estoura o tempo, guarda o
# `adb logcat -d` e uma captura da tela em $DIAG_DIR (o workflow envia como
# artifact). O logcat é limpo antes de cada arquivo, para cada dump cobrir
# só o arquivo que falhou.
#
# Ambiente:
#   DIAG_DIR  diretório dos diagnósticos (padrão: $RUNNER_TEMP/android-diag).
set -u

diag="${DIAG_DIR:-${RUNNER_TEMP:-/tmp}/android-diag}"
rc=0
for f in integration_test/*_test.dart; do
  adb logcat -c || true
  if ! timeout -k 10 900 flutter test "$f"; then
    echo "::error::$f falhou ou excedeu 900s"
    rc=1
    name=$(basename "$f" .dart)
    mkdir -p "$diag"
    adb exec-out screencap -p > "$diag/$name-tela.png" || true
    adb logcat -d > "$diag/$name-logcat.txt" || true
  fi
done
exit $rc
