# shellcheck shell=bash
# Decisão sobre uma execução de teste de integração no Android, sem adb nem
# flutter: usada por integration-android.sh e provada, com trechos de logcat,
# por integration-android-test.sh.

PACKAGE="${PACKAGE:-com.example.galley_example}"
ACTIVITY="${ACTIVITY:-MainActivity}"

# O que o logcat diz do processo mais recente do app: `morto`, `recriada` ou
# `normal`. Recriada é um destes sinais, sempre do nosso pacote:
# - o evento `wm_relaunch_activity`/`wm_relaunch_resume_activity`, que o
#   sistema grava (buffer `events`) ao recriar a Activity por configuração;
# - duas janelas diferentes da Activity no mesmo processo (CoreBackPreview,
#   buffer `system`), que cobre também o `Activity.recreate()`.
# Morte do processo vence: não é recriação, e não se repete.
activity_state() { # logcat
  [ -r "$1" ] || { echo normal; return; }
  awk -v pkg="$PACKAGE" -v act="$ACTIVITY" '
    index($0, "ActivityManager: Start proc ") && index($0, ":" pkg "/") {
      relaunched = 0; windows = 0; split("", seen)
    }
    index($0, "ActivityManager: Process " pkg " (pid ") && / has died/ { dead = 1 }
    /wm_relaunch(_resume)?_activity: / && index($0, "," pkg "/." act ",") {
      relaunched = 1
    }
    /CoreBackPreview: Window\{/ && index($0, " " pkg "/" pkg "." act "}: Setting back callback OnBackInvoked") {
      id = $0; sub(/.*Window\{/, "", id); sub(/ .*/, "", id)
      if (!(id in seen)) { seen[id] = 1; windows++ }
    }
    END { print dead ? "morto" : (relaunched || windows > 1) ? "recriada" : "normal" }
  ' "$1"
}

# Decide o que houve com um arquivo de teste.
#   $1 saída do `flutter test`, `rodando` (ainda vivo) ou `teto` (o vigia
#      desistiu); $2 resultados (reporter json); $3 logcat.
# Responde: passou, falhou, recriada, morto, sem-resultado ou rodando. Só
# `recriada` permite repetir. Na dúvida, reprova: quem terminou vale pela
# saída, teste que já falhou é falha mesmo com a Activity recriada depois, e
# sem o relatório não há como afirmar que nada falhou.
classify_run() {
  case "$1" in
    0) echo passou; return ;;
    rodando | teto) ;;
    *) echo falhou; return ;;
  esac
  if [ -r "$2" ] && grep -qE '"type":"error"|"result":"(failure|error)"' "$2"; then
    echo falhou
    return
  fi
  local state
  state=$(activity_state "$3")
  if [ "$state" = recriada ] && [ -r "$2" ] && grep -q '"type":"testStart"' "$2"; then
    echo recriada
  elif [ "$state" = morto ]; then
    echo morto
  elif [ "$1" = teto ]; then
    echo sem-resultado
  else
    echo rodando
  fi
}

# Campos da configuração que causaram a recriação (a máscara do evento
# wm_relaunch traduzida para os nomes de android:configChanges).
relaunch_reason() { # logcat
  local mask name bit out=''
  mask=$(grep -E 'wm_relaunch(_resume)?_activity: ' "$1" 2>/dev/null |
    grep -F ",$PACKAGE/.$ACTIVITY," | tail -n 1 |
    sed -nE 's/.*,([0-9a-f]+)\][[:space:]]*$/\1/p')
  [ -n "$mask" ] || { echo desconhecido; return; }
  while read -r bit name; do
    (((16#$mask & 16#$bit) != 0)) && out="$out|$name"
  done << 'BITS'
1 mcc
2 mnc
4 locale
8 touchscreen
10 keyboard
20 keyboardHidden
40 navigation
80 orientation
100 screenLayout
200 uiMode
400 screenSize
800 smallestScreenSize
1000 density
2000 layoutDirection
4000 colorMode
8000 grammaticalGender
10000000 fontWeightAdjustment
40000000 fontScale
80000000 assetsPaths
BITS
  out=${out#|}
  echo "${out:-0x$mask}"
}
