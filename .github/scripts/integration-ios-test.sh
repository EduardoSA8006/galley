#!/usr/bin/env bash
# Testes de integration-ios.sh, sem simulador: o script inteiro com `xcrun` e
# `flutter` falsos, em segundos no lugar de minutos.
#
# Uso: bash .github/scripts/integration-ios-test.sh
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

mkdir -p "$tmp/bin" "$tmp/example/integration_test"
: > "$tmp/example/integration_test/um_test.dart"
cat > "$tmp/bin/xcrun" <<'XCRUN'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/xcrun"
case "$*" in
  *'list devices'*)
    echo '{"devices":{"x.iOS-26-0":[{"name":"iPhone","udid":"U1"}]}}' ;;
  *screenshot*) : > "${!#}" ;;
esac
exit 0
XCRUN
# Cada chamada consome uma palavra de $FAKE/roteiro.
cat > "$tmp/bin/flutter" <<'FLUTTER'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/flutter"
n=$(($(wc -l < "$FAKE/flutter")))
modo=$(cut -d' ' -f"$n" "$FAKE/roteiro")
# Um filho e um neto, como o dart e o xcodebuild.
filhos() {
  bash -c 'sleep 300 & echo $! >> "$0/pids"; wait' "$FAKE" &
  echo $! >> "$FAKE/pids"
  wait
}
echo '00:00 +0: loading /x/integration_test/um_test.dart'
echo 'Running Xcode build...'
[ "$modo" != build-lento ] || filhos
[ "$modo" != build-quebrado ] || { echo 'Failed to build iOS app'; exit 1; }
echo 'Xcode build done.                    1.0s'
case $modo in
  passa) echo '00:01 +0: abre o livro'; echo '00:02 +1: All tests passed!' ;;
  # Começa e demora mais que o silêncio permitido: não é travada.
  lento) echo '00:01 +0: abre o livro'; sleep 5; echo '00:06 +1: All tests passed!' ;;
  reprova) echo '00:01 +0: abre o livro'; echo '00:02 +0 -1: Some tests failed.'; exit 1 ;;
  pendurado) echo '00:01 +0: abre o livro'; filhos ;;
  trava) filhos ;;
esac
exit 0
FLUTTER
chmod +x "$tmp/bin/xcrun" "$tmp/bin/flutter"

rodar() { # roteiro [VAR=valor…]; deixa a saída em $FAKE/saida e o código em rc
  export FAKE="$tmp/fake"
  rm -rf "$FAKE" "$tmp/temp"
  mkdir -p "$FAKE" "$tmp/temp"
  : > "$FAKE/flutter"
  : > "$FAKE/pids"
  echo "$1 fim" > "$FAKE/roteiro"
  shift
  (cd "$tmp/example" && env PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp/temp" \
    PRAZO=12 SILENCIO=3 INTERVALO=1 AQUECIMENTO=0 MINIMO=1 RESERVA=0 \
    "$@" "$BASH" "$here/integration-ios.sh") > "$tmp/fake/saida" 2>&1
  rc=$?
}

conta() { grep -c -- "$1" "$FAKE/$2" || true; }
diag() { (cd "$tmp/temp/ios-diag" 2>/dev/null && echo *) || true; }
vivos() {
  local pid n=0
  while read -r pid; do
    ! kill -0 "$pid" 2>/dev/null || n=$((n + 1))
  done < "$FAKE/pids"
  echo "$n"
}

rodar passa
check 'passa: código' 0 "$rc"
check 'passa: uma tentativa' 1 "$(conta test flutter)"
check 'passa: reporter' 1 "$(conta '--reporter expanded' flutter)"
check 'passa: saída na tela' 1 "$(conta 'All tests passed' saida)"
check 'passa: sem diagnóstico' '' "$(diag)"

rodar lento
check 'teste lento não é travada' 0 "$rc"
check 'teste lento: uma tentativa' 1 "$(conta test flutter)"

rodar 'trava passa'
check 'trava e passa: código' 0 "$rc"
check 'trava e passa: tentativas' 2 "$(conta test flutter)"
check 'trava e passa: encerra o app' 1 "$(conta 'terminate U1 com.example.galleyExample' xcrun)"
check 'trava e passa: não zera' 0 "$(conta 'simctl erase' xcrun)"
check 'trava e passa: foto e log' 'um_test-1.log um_test-1.png' "$(diag)"
check 'trava e passa: nada vivo' 0 "$(vivos)"
check 'trava e passa: filho e neto existiram' 2 "$(($(wc -l < "$FAKE/pids")))"

rodar 'trava trava trava trava'
check 'trava 4 vezes: código' 1 "$rc"
check 'trava 4 vezes: tentativas' 4 "$(conta test flutter)"
check 'trava 4 vezes: zera na 3ª e na 4ª' 2 "$(conta 'simctl erase' xcrun)"
check 'trava 4 vezes: diagnóstico das 4' 8 "$(diag | wc -w | tr -d ' ')"
check 'trava 4 vezes: nada vivo' 0 "$(vivos)"

rodar 'reprova reprova'
check 'reprova: código' 1 "$rc"
check 'reprova: só uma repetição' 2 "$(conta test flutter)"
check 'reprova: zera antes de repetir' 1 "$(conta 'simctl erase' xcrun)"

rodar 'trava reprova passa'
check 'travada não gasta a repetição da falha' 0 "$rc"
check 'travada e falha: tentativas' 3 "$(conta test flutter)"

rodar 'pendurado pendurado' PRAZO=5
check 'teste pendurado é falha: código' 1 "$rc"
check 'teste pendurado: só uma repetição' 2 "$(conta test flutter)"
check 'teste pendurado: nada vivo' 0 "$(vivos)"

rodar 'build-lento build-lento' PRAZO=4
check 'build no prazo estourado: código' 1 "$rc"
check 'build no prazo estourado: só uma repetição' 2 "$(conta test flutter)"
check 'build no prazo estourado: avisa' 2 "$(conta 'Prazo de 4s estourado' saida)"
check 'build no prazo estourado: nada vivo' 0 "$(vivos)"

rodar 'build-quebrado build-quebrado'
check 'build quebrado: só uma repetição' 2 "$(conta test flutter)"

rodar 'trava trava trava trava' ORCAMENTO=6 MINIMO=3
check 'sem orçamento: código' 1 "$rc"
check 'sem orçamento: desiste com mensagem' 1 "$(conta 'sem tempo' saida)"
check 'sem orçamento: nada vivo' 0 "$(vivos)"

[ "$fails" -eq 0 ] || { echo "$fails falha(s)"; exit 1; }
