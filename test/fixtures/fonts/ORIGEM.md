# Fontes de teste do medidor real (Task 16 do SP5)

Subconjuntos das fontes Noto (SIL OFL 1.1, ver `OFL.txt`), para os testes
de `dart:ui` rodarem com fontes reais e determinísticas (nada de Ahem nem de
fontes do sistema). Ficam fora do pacote publicado (`.pubignore`).

| Arquivo | Origem (Arch Linux) | Versão |
|---|---|---|
| `NotoSerif-Regular-subset.ttf` | `noto-fonts 1:2026.11.01-1`, `NotoSerif-Regular.ttf` | 2.015 |
| `NotoSansArabic-Regular-subset.ttf` | `noto-fonts 1:2026.11.01-1`, `NotoSansArabic-Regular.ttf` | 2.013 |
| `NotoSansCJKjp-Regular-subset.otf` | `noto-fonts-cjk 20240730-1`, `NotoSansCJK-Regular.ttc`, primeira face (JP) | 2.004 |

O `.ttc` completo tem 19 MB: só os caracteres dos testes entram (kana,
pontuação CJK, formas de largura total e os kanji listados abaixo).

Gerados com `pyftsubset` (fonttools 4.68.0):

```sh
pyftsubset /usr/share/fonts/noto/NotoSerif-Regular.ttf \
  --unicodes="U+0000-024F,U+02B0-02FF,U+0300-036F,U+1E00-1EFF,U+2000-206F,U+20A0-20CF,U+2100-214F,U+2190-21FF,U+FB00-FB06,U+FFFC-FFFD" \
  --layout-features='*' --name-IDs='*' --name-languages='*' --notdef-outline \
  --output-file=NotoSerif-Regular-subset.ttf
pyftsubset /usr/share/fonts/noto/NotoSansArabic-Regular.ttf \
  --unicodes="U+0020,U+00A0,U+0600-06FF,U+0750-077F,U+08A0-08FF,U+200B-200F,U+2010-2011,U+25CC,U+FB50-FDFF,U+FE70-FEFF" \
  --layout-features='*' --name-IDs='*' --name-languages='*' --notdef-outline \
  --output-file=NotoSansArabic-Regular-subset.ttf
pyftsubset /usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc --font-number=0 \
  --unicodes="U+0020,U+3000-30FF,U+FF00-FFEF" \
  --text="吾輩猫名前無日本語文字漢字東京都大学生先年月火水木金土人山川田中上下左右今何時国会社見行来出入事長天気朝夜電車駅" \
  --layout-features='*' --name-IDs='*' --name-languages='*' --notdef-outline \
  --output-file=NotoSansCJKjp-Regular-subset.otf
```

Os testes que usam CJK só podem usar kana, pontuação CJK e esses kanji.
