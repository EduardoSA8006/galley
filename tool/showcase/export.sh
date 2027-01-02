#!/usr/bin/env bash
# Renderiza as cenas de vitrine com o motor real do Galley e exporta cada
# PNG como WebP para a landing (tool/site/landing/landing-assets/showcase/), em
# tamanho cheio (800 px) e na metade (<nome>-400.webp, para o srcset).
#
# Uso: cd tool/showcase && ./export.sh
# Ambiente: SHOWCASE_FONTS (padrão /usr/share/fonts), SHOWCASE_OUT (padrão
# build/showcase; é apagada no começo, por isso só vale dentro de build/).
# Precisa de `flutter` e `cwebp` no PATH.
set -euo pipefail

cd "$(dirname "$0")"

# Sem os dois-pontos: SHOWCASE_OUT definida e vazia é recusada abaixo.
out="${SHOWCASE_OUT-build/showcase}"
dest="../site/landing/landing-assets/showcase"
# Teto de cada WebP: 150 KiB.
max=$((150 * 1024))

command -v cwebp >/dev/null || { echo "cwebp ausente (pacote libwebp)" >&2; exit 1; }

# Trava do `rm -rf`: o caminho resolvido (`..` e links) tem de ficar dentro de
# tool/showcase/build/.
build="$(pwd -P)/build"
resolved=""
[ -z "$out" ] || resolved="$(realpath -m -- "$out")"
case "$resolved" in
  "$build"/?*) ;;
  *)
    echo "SHOWCASE_OUT='$out' recusado: a pasta é apagada e tem de ficar dentro de $build/" >&2
    exit 1
    ;;
esac

rm -rf -- "$resolved"
flutter test test/render_test.dart

mkdir -p "$dest"
shopt -s nullglob
pngs=("$out"/*.png)
if [ ${#pngs[@]} -eq 0 ]; then
  echo "nenhum PNG em $out" >&2
  exit 1
fi

fail=0
for png in "${pngs[@]}"; do
  name="$(basename "$png" .png)"
  webp="$dest/$name.webp"
  cwebp -quiet -q 82 -m 6 "$png" -o "$webp"
  # Metade da largura, para o srcset da landing (celular e telas 1x).
  cwebp -quiet -q 82 -m 6 -resize 400 0 "$png" -o "$dest/$name-400.webp"
  size=$(stat -c %s "$webp")
  printf '%-22s %7d bytes\n' "$name.webp" "$size"
  if [ "$size" -gt "$max" ]; then
    echo "  passa de 150 KiB: $webp" >&2
    fail=1
  fi
done
exit "$fail"
