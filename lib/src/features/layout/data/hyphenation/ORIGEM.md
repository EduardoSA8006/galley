# Origem dos padrões de hifenização

Os arquivos `hyph_<idioma>.dart` deste diretório embutem os **bytes UTF-8**
do arquivo de padrões TeX do pacote **hyph-utf8** — `pt` e `en-us` **byte a
byte iguais ao original**, cabeçalho de licença incluído; `es`, `fr` e
`de-1996` **sem os comentários TeX** (ver "Licenças" abaixo) —
**comprimidos em deflate cru** (RFC 1951, nível 9), numa string com uma
unidade de código (0–255) por byte (`kHyph<Idioma>Deflate`; o texto é
`patternText(kHyph<Idioma>Deflate)`, em `hyphenation_catalog.dart`, que
infla com o `ZLibDecoder(raw: true)` de `dart:io`). Assim a string fica em
Latin-1 no AOT (1 byte por byte comprimido); como texto, qualquer caractere
acima de U+00FF (as aspas “ ” da licença do alemão, o `œ` do francês) a
faria ir para UTF-16 e dobrar o custo no APK. O SHA-1 dos bytes depois de
inflados está em `kHyph<Idioma>Sha1` e o do `.tex` original em
`kHyph<Idioma>SourceSha1` (iguais em `pt` e `en-us`); os dois são
conferidos nos testes (`test/features/layout/data/hyphenator_test.dart`), e
o gerador recusa um `.tex` com outro SHA-1.

Inflar custa uma vez por idioma por processo, na montagem do hifenizador
(`HyphenationCatalog.buildForKey`, que o `HyphenatorPool` roda num
isolate): no alemão, o maior, inflate + UTF-8 levam 2,2 ms contra 1,6 ms
do UTF-8 sozinho (AOT, x86-64), ao lado de ~100 ms da montagem da trie.

- Repositório: <https://github.com/hyphenation/tex-hyphen>
- Commit fixo: `5684c0f51c0b81133db2efbe60a408b4155a3ff5` (2026-02-24)
- Diretório: `hyph-utf8/tex/generic/hyph-utf8/patterns/tex/`
- Os cinco arquivos nesse commit são idênticos (mesmo blob git) aos do
  TeX Live 2026 (`texlive-lang*` 2026.1 do Arch), usados pelo oráculo das
  referências de teste (`tool/hyphenation/make_references.sh`).
- Gerados por `dart run tool/hyphenation/import_patterns.dart <dir>`, com
  `<dir>` contendo os `.tex` baixados desse commit.

`leftMin`/`rightMin` vêm dos metadados `hyphenmins: typesetting:` do
cabeçalho de cada arquivo (mesmos valores do `language.dat` do hyph-utf8).

## Tamanho no APK

Os `.dart` são maiores que os `.tex` (bytes não ASCII viram `\xHH` no
fonte), mas o que conta é o APK. Medido com `dart run tool/bench.dart size`
(arm64), num experimento local em que o app `with_galley` chama
`HyphenationCatalog.forLanguage` nos cinco idiomas (delta sem isso:
393.516 bytes):

| Forma embutida | Delta do APK | Custo dos padrões + motor |
|---|---|---|
| texto em string crua (1ª versão) | 1.114.412 | +720.896 (704 KiB) |
| base64 | 917.804 | +524.288 (512 KiB) |
| bytes UTF-8 em string Latin-1 | 786.732 | +393.216 (384 KiB) |

**Deflate (atual).** Medido no app do job (`with_galley` com o leitor
inteiro, Flutter 3.47.5, arm64): o conteúdo do `libapp.so` (`.rodata` +
`.text`) cai 221.648 bytes e o APK, 196.608 (três degraus de 64 KiB). O
download (o `libapp.so` em brotli, como a loja comprime) fica ~22 KB
maior: o brotli já comprimia o texto melhor que o deflate. O ganho é no
aparelho, onde o `libapp.so` fica descomprimido.

**Sem os comentários de es, fr e de-1996.** Sobre o deflate: −6.080 bytes
de conteúdo (es −1.431, fr −2.946, de −1.706 em deflate), 0 no APK (fica no
mesmo degrau de 64 KiB) e −5,6 KB no download. Cortar também `pt` e
`en-us` daria só mais ~2,9 KB, e as licenças deles pedem o aviso no
arquivo.

**Sem checagem de "gerado em dia" no CI.** O gerador
(`tool/hyphenation/import_patterns.dart`) precisa dos `.tex` do hyph-utf8,
que não ficam no repositório, e o deflate pode sair com bytes diferentes
conforme a versão do zlib. A garantia fica nos testes
(`test/features/layout/data/hyphenator_test.dart`): o texto inflado de cada
idioma tem o SHA-1 esperado. Ao regenerar, conferir que esses testes passam.

## Arquivos

| Arquivo | Bytes do `.tex` | SHA-1 do `.tex` | Licença | leftMin/rightMin | Embutido (bytes) | Em deflate |
|---|---|---|---|---|---|---|
| `hyph-pt.tex` → `hyph_pt.dart` | 5.487 | `038fbf16822565de52c0cd0fb02e47cd2fb7a9a3` | BSD 3-clause | 2 / 3 | 5.487 (intacto) | 2.642 |
| `hyph-en-us.tex` → `hyph_en_us.dart` | 34.128 | `fe9db9b27d68e303c0a34fa48914d7dadf440bcb` | permissiva (all-permissive) | 2 / 3 | 34.128 (intacto) | 18.233 |
| `hyph-es.tex` → `hyph_es.dart` | 42.602 | `5a0f400eb938b887976ae7ccc90043f6265dada7` | MIT/X11 | 2 / 2 | 40.093 (sem comentários) | 13.205 |
| `hyph-fr.tex` → `hyph_fr.dart` | 30.353 | `9e50e1b61e3b225d0a1c80e71e5e46ffa9a1d645` | MIT | 2 / 2 | 19.011 (sem comentários) | 4.172 |
| `hyph-de-1996.tex` → `hyph_de_1996.dart` | 274.609 | `0054a31b17c8ade185b6d3c6d1f9093b41a13e2a` | MIT | 2 / 2 | 271.798 (sem comentários) | 121.129 |
| **Total** | 387.179 | | | | 370.517 | **159.381** (155,6 KiB) |

URLs (no commit fixo):

- <https://github.com/hyphenation/tex-hyphen/blob/5684c0f51c0b81133db2efbe60a408b4155a3ff5/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-pt.tex>
- <https://github.com/hyphenation/tex-hyphen/blob/5684c0f51c0b81133db2efbe60a408b4155a3ff5/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-en-us.tex>
- <https://github.com/hyphenation/tex-hyphen/blob/5684c0f51c0b81133db2efbe60a408b4155a3ff5/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-es.tex>
- <https://github.com/hyphenation/tex-hyphen/blob/5684c0f51c0b81133db2efbe60a408b4155a3ff5/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-fr.tex>
- <https://github.com/hyphenation/tex-hyphen/blob/5684c0f51c0b81133db2efbe60a408b4155a3ff5/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-de-1996.tex>

## Licenças declaradas nos cabeçalhos (citadas)

Todas permissivas e compatíveis com a BSD-3 do Galley (spec do SP5,
§8.12 item 7). Nenhum arquivo é LPPL. Os avisos de copyright e de licença
vão no `NOTICE` da raiz e na tela de licenças (`kThirdPartyNotices`, em
`core/licenses/`), do início do cabeçalho até o fim do bloco `licence:`;
em `pt` e `en-us`, também dentro das próprias strings embutidas, intactos.

O que cada licença pede e o que foi feito:

- **pt (BSD 3-clause):** a redistribuição em fonte "must retain the above
  copyright notice"; o pacote publicado é fonte → vai intacto.
- **en-us (all-permissive):** cópia e distribuição "provided the copyright
  notice and this notice are preserved" → vai intacto.
- **es, fr, de-1996 (MIT):** o aviso "shall be included in all copies or
  substantial portions of the Software" → vai no `NOTICE` e na tela de
  licenças; os padrões vão sem os comentários TeX. O gerador confere que o
  texto do aviso é trecho do cabeçalho original antes de cortar.

### pt — Portuguese (versão 1.4, 2024-07-13)

> Copyright (C) 1987, 1994, 1996, 2015 Pedro J. de Rezende, 1996, 2015
> J. Joao Dias Almeida, 2024 Leonardo Araujo and Aline Benevides
>
> licence: name: BSD 3-clause licence — "Redistribution and use in source and
> binary forms, with or without modification, are permitted provided that the
> following conditions are met: * Redistributions of source code must retain
> the above copyright notice, this list of conditions and the following
> disclaimer. * Redistributions in binary form must reproduce the above
> copyright notice, this list of conditions and the following disclaimer in
> the documentation and/or other materials provided with the distribution.
> * Neither the name of the University of Campinas, of the University of Minho
> nor the names of its contributors may be used to endorse or promote products
> derived from this software without specific prior written permission. […]"

Obrigação para binários: reproduzir o aviso e a licença na documentação da
distribuição (cabe à tela/arquivo de licenças do app; o texto está nesta
página e na string embutida).

### en-us — English, American spelling (2005-05-30)

> Copyright (C) 1990, 2004, 2005 Gerard D.C. Kuiken
>
> licence: "Copying and distribution of this file, with or without
> modification, are permitted in any medium without royalty provided the
> copyright notice and this notice are preserved."

Embutido intacto, com o aviso preservado.

### es — Spanish (versão 5.0, 2019-09-24)

> Copyright (C) 1993, 1997 Javier Bezos, 2001-2019 Javier Bezos, CervanTeX
>
> licence: name: MIT/X11 — "Permission is hereby granted, free of charge, to
> any person obtaining a copy of this software […] The above copyright notice
> and this permission notice shall be included in all copies or substantial
> portions of the Software."

### fr — French (V2.13, 2016/05/12)

> Copyright (C) 1994-2002 Daniel Flipo, Bernard Gaulle, 2016 Arthur Reutenauer
>
> licence: name: MIT — "Permission is hereby granted, free of charge, to any
> person obtaining a copy of this software […] The above copyright notice and
> this permission notice shall be included in all copies or substantial
> portions of the Software."

### de-1996 — German, reformed spelling (2024-02-28)

> Copyright (c) 2013-2024 Stephan Hennig, Werner Lemberg, Günter Milde,
> Sander van Geloven, Georg Pfeiffer, Gisbert W. Selke, Tobias Wendorf,
> Keno Wehr
>
> licence: name: MIT — "Permission is hereby granted, free of charge, to any
> person obtaining a copy of this software […] The above copyright notice and
> this permission notice shall be included in all copies or substantial
> portions of the Software."

`de-1901` e `de-CH` usam estes mesmos padrões (`HyphenationCatalog`).
