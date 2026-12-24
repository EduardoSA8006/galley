#!/usr/bin/env bash
# Testes de integração no simulador de iOS, chamado pelo ci.yml dentro de
# example/. O simulador do runner falha de forma intermitente: não inicia, some
# da lista de destinos do Xcode, ou abre o app e fica mudo. Por isso cada
# arquivo tem prazo e uma segunda tentativa, sempre com o simulador zerado: uma
# falha real reprova nas duas.
set -uo pipefail

# Por arquivo. O job inteiro, sem falha, leva uns 9 min e tem limite de 45.
PRAZO=600
DIAG="${RUNNER_TEMP:-/tmp}/ios-diag"

# `timeout` não existe no macOS. O sinal do alarme mata só o comando chamado.
com_prazo() { perl -e 'alarm shift; exec @ARGV' "$@"; }

UDID=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
devs = json.load(sys.stdin)['devices']
for key in sorted((k for k in devs if 'iOS' in k), key=lambda k: [int(x) for x in k.rsplit('iOS-', 1)[1].split('-')], reverse=True):
    for d in devs[key]:
        if 'iPhone' in d['name']:
            print(d['udid']); sys.exit(0)
sys.exit(1)
") || { echo "::error::nenhum iPhone na lista de simuladores"; exit 1; }

# Inicia o simulador, em até 3 tentativas; com `zerar`, apaga o aparelho antes
# da primeira também. Sem boot, devolve 1 em vez de deixar o teste pendurado.
iniciar() {
  local tentativa
  for tentativa in 1 2 3; do
    echo "Boot do simulador, tentativa $tentativa"
    xcrun simctl shutdown "$UDID" 2>/dev/null || true
    if [ "$tentativa" -gt 1 ] || [ "${1:-}" = zerar ]; then
      xcrun simctl erase "$UDID" || true
    fi
    xcrun simctl boot "$UDID" || true
    if com_prazo 300 xcrun simctl bootstatus "$UDID" -b; then
      # Aquecimento: logo após o boot o SpringBoard ainda pode estar subindo
      # ("Waiting on System App") e a primeira abertura de app trava. Abrir e
      # fechar um app do sistema garante a interface pronta.
      com_prazo 120 xcrun simctl launch "$UDID" com.apple.Preferences || true
      sleep 5
      xcrun simctl terminate "$UDID" com.apple.Preferences 2>/dev/null || true
      return 0
    fi
  done
  echo "::error::simulador não iniciou após 3 tentativas"
  return 1
}

# A tela do momento da falha, para saber se o app abriu.
guardar_tela() {
  mkdir -p "$DIAG"
  com_prazo 60 xcrun simctl io "$UDID" screenshot "$DIAG/$1.png" || true
}

testar() { com_prazo "$PRAZO" flutter test "$1" -d "$UDID"; }

iniciar || exit 1
rc=0
for f in integration_test/*_test.dart; do
  testar "$f" && continue
  nome=$(basename "$f" .dart)
  guardar_tela "$nome-1"
  echo "::warning::$f falhou ou excedeu ${PRAZO}s; nova tentativa, com o simulador zerado"
  iniciar zerar || exit 1
  testar "$f" && continue
  guardar_tela "$nome-2"
  echo "::error::$f falhou duas vezes (ou excedeu ${PRAZO}s)"
  rc=1
done
exit $rc
