#!/usr/bin/env bash
# Testes de integration-android.sh, sem emulador: a decisão (classify_run)
# com trechos de logcat, e o script inteiro com `adb` e `flutter` falsos.
#
# Uso: bash .github/scripts/integration-android-test.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
fx="$here/fixtures/integration-android"
# shellcheck source=integration-android-lib.sh
. "$here/integration-android-lib.sh"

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

decide() { # descrição, esperado, saída do flutter, json, logcat
  check "decisão: $1" "$2" "$(classify_run "$3" "$fx/$4" "$fx/$5")"
}

# recriada-real.txt: linhas do logcat da execução 51443428756 (PR #150).
decide 'log real da recriação' recriada rodando teste-parado.json recriada-real.txt
decide 'evento wm_relaunch do nosso pacote' recriada rodando teste-parado.json recriada-evento.txt
decide 'relaunch de outro app não conta' rodando rodando teste-parado.json recriada-outro-app.txt
decide 'teste parado sem recriação' rodando rodando teste-parado.json normal.txt
decide 'teste parado sem recriação, no teto' sem-resultado teto teste-parado.json normal.txt
decide 'recriação vista só no teto' recriada teto teste-parado.json recriada-real.txt
decide 'app morto' morto teto teste-parado.json morto.txt
decide 'recriada e depois morto' morto rodando teste-parado.json recriada-e-morto.txt
decide 'teste que falhou' falhou 1 teste-falhou.json normal.txt
decide 'falhou e depois recriada, ainda rodando' falhou rodando teste-falhou.json recriada-real.txt
decide 'saiu com erro, mesmo com recriação' falhou 1 teste-parado.json recriada-real.txt
decide 'passou, mesmo com recriação' passou 0 teste-parado.json recriada-real.txt
decide 'recriada sem relatório de resultados' sem-resultado teto inexistente.json recriada-real.txt
decide 'sem logcat' sem-resultado teto teste-parado.json inexistente.txt

check 'campo da mudança: tema/overlay' assetsPaths "$(relaunch_reason "$fx/recriada-evento.txt")"
check 'campo da mudança: sem o evento' desconhecido "$(relaunch_reason "$fx/recriada-real.txt")"

# --- script inteiro ---------------------------------------------------------
mkdir -p "$tmp/bin" "$tmp/example/integration_test"
: > "$tmp/example/integration_test/um_test.dart"
cat > "$tmp/bin/adb" <<'ADB'
#!/usr/bin/env bash
case "$*" in
  *sys.boot_completed*) echo 1 ;;
  *get-config*) echo 'config: falsa' ;;
  *'date '*) echo '12-23 21:49:00.000' ;;
  *'logcat -d'*) cat "$FAKE/logcat-$(cat "$FAKE/n" 2>/dev/null || echo 1)" 2>/dev/null ;;
esac
exit 0
ADB
cat > "$tmp/bin/flutter" <<'FLUTTER'
#!/usr/bin/env bash
n=$(($(cat "$FAKE/n" 2>/dev/null || echo 0) + 1))
echo "$n" > "$FAKE/n"
for a in "$@"; do case "$a" in json:*) cp "$FAKE/json-$n" "${a#json:}" ;; esac; done
code=$(cat "$FAKE/sai-$n")
[ "$code" = trava ] && { sleep 60; exit 0; }
exit "$code"
FLUTTER
chmod +x "$tmp/bin/adb" "$tmp/bin/flutter"

# cenário: nome, saída esperada, chamadas esperadas ao flutter, texto esperado
# no log, e por tentativa "saída json logcat".
scenario() {
  local name=$1 rc=$2 calls=$3 text=$4 i=1 s j l out got
  shift 4
  export FAKE="$tmp/$name"
  mkdir -p "$FAKE"
  while [ $# -gt 0 ]; do
    read -r s j l <<< "$1"
    echo "$s" > "$FAKE/sai-$i"
    cp "$fx/$j" "$FAKE/json-$i"
    cp "$fx/$l" "$FAKE/logcat-$i"
    i=$((i + 1))
    shift
  done
  out=$(cd "$tmp/example" && PATH="$tmp/bin:$PATH" DIAG_DIR="$FAKE/diag" \
    SETTLE_SECONDS=0 POLL_SECONDS=1 WATCHDOG_SECONDS=3 \
    bash "$here/integration-android.sh" 2>&1)
  got=$?
  check "script: $name (saída)" "$rc" "$got"
  check "script: $name (execuções)" "$calls" "$(cat "$FAKE/n")"
  case "$out" in
    *"$text"*) check "script: $name (aviso)" ok ok ;;
    *) check "script: $name (aviso)" "$text" "$out" ;;
  esac
}

scenario passa 0 1 'Emulador assentado' '0 teste-parado.json normal.txt'
scenario recriada-depois-passa 0 2 '::warning::integration_test/um_test.dart: Activity recriada' \
  'trava teste-parado.json recriada-evento.txt' '0 teste-parado.json normal.txt'
scenario recriada-duas-vezes 1 2 '::error::integration_test/um_test.dart: Activity recriada de novo' \
  'trava teste-parado.json recriada-real.txt' 'trava teste-parado.json recriada-real.txt'
scenario recriada-depois-falha 1 2 '::error::integration_test/um_test.dart falhou' \
  'trava teste-parado.json recriada-real.txt' '1 teste-falhou.json normal.txt'
scenario falha-de-verdade 1 1 '::error::integration_test/um_test.dart falhou' \
  '1 teste-falhou.json normal.txt'
scenario falha-e-recriada 1 1 '::error::integration_test/um_test.dart falhou' \
  'trava teste-falhou.json recriada-real.txt'
scenario parado 1 1 'sem resultado em 3s' 'trava teste-parado.json normal.txt'
scenario morto 1 1 'o app morreu' 'trava teste-parado.json morto.txt'

echo
if [ "$fails" != 0 ]; then
  echo "$fails verificação(ões) falharam"
  exit 1
fi
echo 'Tudo certo'
