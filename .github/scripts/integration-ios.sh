#!/usr/bin/env bash
# Testes de integração no simulador de iOS, chamado pelo ci.yml dentro de
# example/. O simulador do runner falha de forma intermitente: não inicia, some
# da lista de destinos do Xcode, ou o app abre em branco e o teste nunca começa
# (a ferramenta não se conecta a ele). Duas regras de repetição, por arquivo:
#
# - travada (depois de "Xcode build done", nenhuma linha de teste em SILENCIO):
#   até 4 tentativas; a 2ª só encerra o app, a 3ª e a 4ª zeram o simulador;
# - falha (teste reprovado, erro de build ou PRAZO estourado): uma repetição,
#   com o simulador zerado; uma falha real reprova nas duas.
#
# A causa provável da travada é a corrida do `log stream` do simulador, que
# perde o endereço do VM service (flutter/flutter#181771, corrigida em #193142,
# ainda fora do estável). Testes: integration-ios-test.sh.
#
# Roda no bash 3.2 do macOS, que não tem `timeout` nem `setsid`.
#
# Tempo (o job tem 45 min): o script para de gastar em ORCAMENTO, 40 min, e
# sobram 5 para o checkout e o Flutter (1 a 3 min) e o envio do diagnóstico.
# Medido: boot 3 min; 1º build 5 min; os seguintes 1 a 2 min; job sem falha,
# 9 a 16 min. Uma travada custa o build mais 3 min; zerar custa mais 2,5.
# 4 travadas no 1º arquivo: 3 (boot) + 8 + 5 + 7,5 + 7,5 = 31 min, mais 4 dos
# outros arquivos = 35. Acima disso (várias travadas em mais de um arquivo), o
# orçamento encurta o prazo da última tentativa ou desiste com mensagem.
set -uo pipefail

PRAZO="${PRAZO:-600}"            # por tentativa, do build ao fim dos testes
SILENCIO="${SILENCIO:-180}"      # do fim do build à 1ª linha de teste (sadio: até 115)
ORCAMENTO="${ORCAMENTO:-2400}"   # o script inteiro
MINIMO="${MINIMO:-240}"          # sobra mínima para começar outra tentativa
RESERVA="${RESERVA:-90}"         # para guardar o diagnóstico da última
INTERVALO="${INTERVALO:-2}"      # do vigia
AQUECIMENTO="${AQUECIMENTO:-5}"
APP=com.example.galleyExample
DIAG="${RUNNER_TEMP:-/tmp}/ios-diag"
SAIDA=$(mktemp)
ATUAL=""

restante() { echo $((ORCAMENTO - SECONDS)); }

# `timeout` não existe no macOS. O sinal do alarme mata só o comando chamado.
com_prazo() { perl -e 'alarm shift; exec @ARGV' "$@"; }

descendentes() {
  local filho
  for filho in $(ps -A -o pid= -o ppid= | awk -v pai="$1" '$2 == pai { print $1 }'); do
    echo "$filho"
    descendentes "$filho"
  done
}

# O flutter deixa filhos (dart, xcodebuild, log stream). Mata o grupo e a
# árvore, listada antes: depois que o pai morre, os filhos mudam de pai.
matar() {
  local arvore
  arvore="$1 $(descendentes "$1")"
  # shellcheck disable=SC2086
  kill -TERM -- "-$1" $arvore 2>/dev/null
  sleep 2
  # shellcheck disable=SC2086
  kill -KILL -- "-$1" $arvore 2>/dev/null
  return 0
}

# shellcheck disable=SC2329 # chamada pelo trap
limpar() {
  [ -z "$ATUAL" ] || matar "$ATUAL"
  rm -f "$SAIDA"
}
trap limpar EXIT
trap 'exit 130' INT TERM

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
  local tentativa prazo
  for tentativa in 1 2 3; do
    prazo=$(restante)
    [ "$prazo" -gt 0 ] || break
    [ "$prazo" -lt 300 ] || prazo=300
    echo "Boot do simulador, tentativa $tentativa"
    com_prazo 60 xcrun simctl shutdown "$UDID" 2>/dev/null || true
    if [ "$tentativa" -gt 1 ] || [ "${1:-}" = zerar ]; then
      com_prazo 120 xcrun simctl erase "$UDID" || true
    fi
    com_prazo 120 xcrun simctl boot "$UDID" || true
    if com_prazo "$prazo" xcrun simctl bootstatus "$UDID" -b; then
      # Aquecimento: logo após o boot o SpringBoard ainda pode estar subindo
      # ("Waiting on System App") e a primeira abertura de app trava. Abrir e
      # fechar um app do sistema garante a interface pronta.
      com_prazo 120 xcrun simctl launch "$UDID" com.apple.Preferences || true
      sleep "$AQUECIMENTO"
      com_prazo 60 xcrun simctl terminate "$UDID" com.apple.Preferences 2>/dev/null || true
      return 0
    fi
  done
  echo "::error::simulador não iniciou"
  return 1
}

# A tela e o fim da saída de uma tentativa que não passou.
guardar() {
  mkdir -p "$DIAG"
  com_prazo 60 xcrun simctl io "$UDID" screenshot "$DIAG/$1.png" || true
  tail -n 200 "$SAIDA" > "$DIAG/$1.log"
}

# Repassa à tela o que a saída ganhou desde a última chamada.
MOSTRADO=0
mostrar() {
  local total
  total=$(($(wc -c < "$SAIDA")))
  [ "$total" -gt "$MOSTRADO" ] || return 0
  tail -c "+$((MOSTRADO + 1))" "$SAIDA" | head -c "$((total - MOSTRADO))"
  MOSTRADO=$total
}

build_pronto() { grep -q 'Xcode build done' "$SAIDA"; }

# Linha do reporter `expanded` com um teste. A de "loading" sai antes do build.
teste_comecou() {
  grep -E '[0-9]{2}:[0-9]{2} \+[0-9]+[ ~0-9-]*: ' "$SAIDA" | grep -qv ': loading '
}

# Uma tentativa: 0 passou, 1 falhou, 3 travou sem começar o teste.
testar() {
  local prazo inicio pronto="" rc=""
  prazo=$(($(restante) - RESERVA))
  [ "$prazo" -lt "$PRAZO" ] || prazo=$PRAZO
  : > "$SAIDA"
  MOSTRADO=0
  inicio=$SECONDS
  # Grupo de processos próprio, para matar tudo de uma vez.
  perl -e 'setpgrp(0, 0); exec @ARGV' \
    flutter test "$1" -d "$UDID" --reporter expanded > "$SAIDA" 2>&1 &
  ATUAL=$!
  while kill -0 "$ATUAL" 2>/dev/null; do
    sleep "$INTERVALO"
    mostrar
    [ -n "$pronto" ] || ! build_pronto || pronto=$SECONDS
    if [ -n "$pronto" ] && [ $((SECONDS - pronto)) -ge "$SILENCIO" ] &&
      ! teste_comecou; then
      echo "Nenhum teste começou em ${SILENCIO}s depois do build"
      rc=3
    elif [ $((SECONDS - inicio)) -ge "$prazo" ]; then
      echo "Prazo de ${prazo}s estourado"
      rc=1
      ! build_pronto || teste_comecou || rc=3
    fi
    [ -z "$rc" ] || break
  done
  if [ -n "$rc" ]; then
    # A tela antes de matar, enquanto o app está como travou.
    guardar "$2"
    matar "$ATUAL"
    wait "$ATUAL" 2>/dev/null
  else
    wait "$ATUAL"
    rc=$?
    matar "$ATUAL"
    [ "$rc" -eq 0 ] || { rc=1; guardar "$2"; }
  fi
  ATUAL=""
  mostrar
  # De novo, agora com o fim da saída.
  [ "$rc" -eq 0 ] || tail -n 200 "$SAIDA" > "$DIAG/$2.log"
  return "$rc"
}

iniciar || exit 1
rc=0
for f in integration_test/*_test.dart; do
  nome=$(basename "$f" .dart)
  tentativa=0 travas=0 falhas=0
  while :; do
    if [ "$(restante)" -lt "$MINIMO" ]; then
      echo "::error::$f: sem tempo para mais uma tentativa dentro do limite do job"
      rc=1
      break
    fi
    tentativa=$((tentativa + 1))
    testar "$f" "$nome-$tentativa"
    case $? in
      0) break ;;
      3)
        travas=$((travas + 1))
        if [ "$travas" -ge 4 ]; then
          echo "::error::$f: o teste não começou em 4 tentativas"
          rc=1
          break
        fi
        echo "::warning::$f: app mudo, o teste não começou (travada $travas de 4)"
        if [ "$travas" -eq 1 ]; then
          com_prazo 60 xcrun simctl terminate "$UDID" "$APP" || true
        else
          iniciar zerar || exit 1
        fi
        ;;
      *)
        falhas=$((falhas + 1))
        if [ "$falhas" -ge 2 ]; then
          echo "::error::$f falhou duas vezes"
          rc=1
          break
        fi
        echo "::warning::$f falhou; nova tentativa, com o simulador zerado"
        iniciar zerar || exit 1
        ;;
    esac
  done
done
exit $rc
