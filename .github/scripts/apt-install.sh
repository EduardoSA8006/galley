#!/usr/bin/env bash
# Instala pacotes do apt nos runners Ubuntu: apt-install.sh <pacotes…>
# O espelho do runner às vezes entrega a poucos KB/s e a instalação estoura o
# prazo do job. Por isso o download tem prazo e até 3 tentativas (o que já
# baixou fica no cache do apt), e o primeiro estouro troca de espelho. A
# instalação em si não tem prazo: matar o dpkg deixa pacote pela metade.
set -uo pipefail

# Segundos, por tentativa.
PRAZO_UPDATE=60
PRAZO_DOWNLOAD=180
APT_DIR="${APT_DIR:-/etc/apt}"
OPCOES=(-y -q --no-install-recommends)

[ $# -gt 0 ] || { echo "uso: apt-install.sh <pacotes…>" >&2; exit 2; }

instalados() {
  local pacote
  for pacote in "$@"; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$pacote" 2>/dev/null)" = installed ] ||
      return 1
  done
}

# `timeout` por dentro do sudo, para ter permissão de matar o apt.
com_prazo() { sudo timeout --kill-after=10 "$@"; }

# Nos runners do GitHub as fontes apontam para /etc/apt/apt-mirrors.txt
# (`mirror+file:`), que só troca de espelho em erro, não em lentidão. A lista e
# as fontes (clássicas e deb822) são todas reescritas.
trocar_espelho() {
  local arquivo
  echo "::warning::apt lento; trocando azure.archive.ubuntu.com por archive.ubuntu.com"
  for arquivo in "$APT_DIR"/apt-mirrors.txt "$APT_DIR"/sources.list \
    "$APT_DIR"/sources.list.d/*.list "$APT_DIR"/sources.list.d/*.sources; do
    [ -f "$arquivo" ] || continue
    sudo sed -i 's/azure\.archive\.ubuntu\.com/archive.ubuntu.com/g' "$arquivo"
  done
}

baixar() {
  com_prazo "$PRAZO_UPDATE" apt-get update -q &&
    com_prazo "$PRAZO_DOWNLOAD" apt-get install "${OPCOES[@]}" --download-only "$@"
}

if instalados "$@"; then
  echo "Já instalados: $*"
  exit 0
fi

for tentativa in 1 2 3; do
  echo "apt: baixando $*, tentativa $tentativa de 3"
  if baixar "$@"; then
    sudo apt-get install "${OPCOES[@]}" --no-download "$@" && exit 0
    rc=$?
    echo "::error::apt: a instalação de $* falhou (código $rc)"
    exit "$rc"
  else
    rc=$?
  fi
  # 124: estourou o prazo; 137: precisou do SIGKILL.
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    echo "::warning::apt: tentativa $tentativa excedeu o prazo"
    trocar_espelho
  else
    echo "::warning::apt: tentativa $tentativa falhou (código $rc)"
  fi
done
echo "::error::apt: não foi possível baixar $* em 3 tentativas"
exit 1
