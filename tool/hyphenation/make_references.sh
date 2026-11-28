#!/usr/bin/env bash
# Gera as referências de hifenização (test/fixtures/hyphenation) com
# \showhyphens do LuaTeX: é o oráculo dos testes, os valores não são
# escritos à mão. Requer TeX Live com os padrões instalados (no Arch:
# texlive-lang{portuguese,english,spanish,french,german}).
# Uso: tool/hyphenation/make_references.sh tool/hyphenation/words test/fixtures/hyphenation
set -euo pipefail
WORDS=$1
OUT=$2
WORK=$(mktemp -d)
declare -A LEFT=([pt]=2 [en-us]=2 [es]=2 [fr]=2 [de-1996]=2)
declare -A RIGHT=([pt]=3 [en-us]=3 [es]=2 [fr]=2 [de-1996]=2)
# Só o francês tem padrões com apóstrofo: ali ele é letra (como no
# babel-french), e U+2019 equivale a ' (o Galley faz a mesma troca). Nos
# demais, o plain deixa o apóstrofo com lccode 0: fronteira de palavra.
declare -A EXTRA=([fr]='\lccode`\'"'"'=`\'"'"' \lccode"2019=`\'"'"'')
VERSION=$(luatex --version | head -1)
for lang in pt en-us es fr de-1996; do
  tex=$WORK/$lang.tex
  {
    echo '\newlanguage\testlang'
    echo '\language=\testlang'
    echo "\\lefthyphenmin=${LEFT[$lang]} \\righthyphenmin=${RIGHT[$lang]}"
    echo "${EXTRA[$lang]:-}"
    echo "\\input hyph-$lang.tex"
    while IFS= read -r w; do
      [ -z "$w" ] && continue
      echo "\\showhyphens{$w}"
    done < "$WORDS/$lang.txt"
    echo '\end'
  } > "$tex"
  (cd "$WORK" && max_print_line=100000 luatex -interaction=nonstopmode "$lang.tex" > /dev/null 2>&1) || true
  grep '^\[\] \\tenrm ' "$WORK/$lang.log" | sed 's/^\[\] \\tenrm //' > "$WORK/$lang.hyph"
  n_words=$(grep -c . "$WORDS/$lang.txt")
  n_out=$(wc -l < "$WORK/$lang.hyph")
  if [ "$n_words" != "$n_out" ]; then
    echo "$lang: $n_words palavras, $n_out saídas" >&2
    exit 1
  fi
  {
    echo "# Referência de hifenização ($lang) gerada pelo oráculo, não à mão."
    echo "# Motor: $VERSION"
    echo "# Padrões: hyph-$lang.tex do TeX Live 2026 (idênticos ao tex-hyphen 5684c0f)."
    echo "# Gerado por tool/hyphenation/make_references.sh. Comando: \\newlanguage\\testlang \\language=\\testlang"
    echo "#   \\lefthyphenmin=${LEFT[$lang]} \\righthyphenmin=${RIGHT[$lang]} ${EXTRA[$lang]:+${EXTRA[$lang]} }\\input hyph-$lang.tex"
    echo "#   \\showhyphens{<palavra>} (luatex, plain), uma chamada por palavra."
    echo "# Formato: palavra<TAB>hifenização mostrada pelo TeX."
    paste "$WORDS/$lang.txt" "$WORK/$lang.hyph"
  } > "$OUT/$lang.txt"
done
rm -rf "$WORK"
