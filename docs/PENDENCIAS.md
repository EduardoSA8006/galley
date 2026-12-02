# Pendências

Itens que ficaram de fora de propósito: não valiam o custo no momento, dependem de
outro subprojeto ou esperam algo externo. Cada um diz de onde veio e quando
retomar. Ao resolver um item, apague-o deste arquivo no mesmo commit.

## Dependem de upstream

- **Migrar `xml` 6.6.1 → 7.x:** a 7.1.0 (2026-09-27) **não** traz os PRs
  mergeados em 2026-11-25: renggli/dart-xml#222 (decodificação linear de
  entidades, issue #221), #224 (parser de nomes, +10–30 % nos eventos) e #225
  (normalização de espaço em atributos, §3.3.3). O mantenedor disse em
  2026-11-30 que lança uma versão nova antes do fim do ano. Até lá dá para
  depender de um commit git; quando a release sair, conferir no changelog que
  os três estão nela. Ao migrar: remover `LinearHtml5EntityMapping`
  (`lib/src/features/document/data/event_adapter.dart`, manter os testes de
  equivalência e de tempo), a normalização de CRLF do mesmo arquivo
  (dart-xml#220) e a nossa normalização de espaço em atributos (`&#10;`/`&#9;`
  viram espaço hoje; ajustar o `docdiff` na mesma migração), e ganhar o parser
  de nomes. Fica fora do SP6 (subprojeto próprio ou o próximo passe do SP3).
- **Velocidade do `package:xml`:** o perfil (2026-11-25) mostra ~25 % do tempo
  em `substring`. Patches upstream (parser de nome com tabela ASCII, cache de
  nomes, bitmap no petitparser) dão +10–39 %, com teto ~1,5×. Um tokenizador
  próprio que guarde posições em vez de strings curtas chegaria a 5–10× o
  `parseEvents`. Retomar se a leitura do documento virar gargalo medido.
- **Layout fora do isolate raiz:** quando flutter/flutter#30604 for resolvida
  (o teste-canário em `example/integration_test` avisa), reescrever a etapa de
  layout para rodar em isolate (hoje: plano B, layout fatiado no raiz).

- **Contorno do crash do compilador AOT** (`benchmark/bin/bench_runner.dart`, laço `for` no lugar de
  `where(...).length`): o Dart 3.14.0 (Flutter 3.50.1) quebra no `linearscan.cc` com closure capturando
  variável atribuída num `try` cujo `catch` aguarda um `Future<Never>` (dart-lang/sdk#64917, corrigido
  no 3.14.1). Remover quando o Flutter estável trouxer Dart ≥ 3.14.1.

- **Remover o contorno do hífen (SP5)** — linha hifenizada remontada como `Paragraph` próprio com `-` e
  justificada por `wordSpacing`: o Flutter 3.50 desenha o hífen do U+00AD sem contar a largura (estoura a
  margem, caixa de 0 px, justify errado) e o 3.47 nem desenha. Corrigido no master (flutter/flutter#194582,
  #189234; Skia CLs 1397276, 1398738, 1403136, 1406297, 1396916), sem cherry-pick para a 3.50 (#195210):
  chega na 3.51. Quando a versão mínima do Galley for ≥ 3.51, usar `Hyphens.manual` do próprio Flutter e
  apagar o contorno, mantendo os testes de hífen dentro da margem. O contorno mora em
  `lib/src/features/layout/domain/line_layout.dart` (passo 3 do algoritmo, linha que termina em U+00AD);
  os testes a manter estão em `test/features/layout/data/flutter_text_measurer_test.dart` ("hífen dentro
  da margem, justificadas à borda, sem tinta fora"). Acompanhar também flutter/flutter#197467
  (`LineMetrics.width` sem o hífen): a correção foi enviada como Skia CL 1444996
  (https://skia-review.googlesource.com/c/skia/+/1444996). Em 2026-12-01 ela
  tem Code-Review+1 da revisora (patchset 2, com os testes de borda dela
  incorporados); falta o Commit-Queue. O contorno continua até o mínimo do
  Flutter incluir a correção.

## Benchmark

- **Expandir o benchmark a cada subprojeto** (pendência permanente): estilo,
  layout, render e recursos de leitura devem acrescentar suas métricas e
  comparações. O SP6 trouxe os `render/*`; a comparação com leitores que
  renderizam (e a compatibilidade visual com o Chromium) ainda não existe.
- **Abertura de livros pequenos:** concorrentes ~0,8 ms, Galley ~1,3 ms.
  Otimizar antes da 1.0.
- **wide-refresh via rsync** em vez de baixar o corpus amplo de novo.
- **Chave de cache com `run_attempt`** nos workflows.
- **Cache duplicado** entre os jobs `compare` e `docdiff` do noturno (só custo
  de cache; as chaves já não colidem).
- **Linhas `compare` dos livros `hm/*`** são ruído (documentos minúsculos);
  informativas, sem gate.
- **Linhas > 80 colunas** em `benchmark/bin/bench_runner.dart:30` e
  `benchmark/tool/bench.dart:307` (string que o formatador não quebra), no
  README do benchmark e nos testes de estilo; o README não explica a razão
  do `restyle`; o teste de `internalError` do `wide` monta o
  `StyledDocument` campo a campo.
- **Suítes de estilo de ~80 ms** ficam fora da janela de medida ideal.
- **Gate `ab` com deslocamentos (SP5, Task 1):** o teste lento de
  `test/modes/layout_variants_test.dart` é a única guarda de que os
  deslocamentos ainda movem o código e não roda no CI (e só confere as
  variantes 0 e 2). Depois da correção do
  `decode-text-utf16`, o A/A deu +3,3% num EPYC 7763 e teve poucos jobs em
  Xeon 8573C/6973P; repetir o A/A se algum benchmark reprovar sem mudança.
  A mudança do gate deixa um degrau nas séries do Bencher.
- **Suítes `layout/*` (SP5):** o teste de determinismo do checksum roda só
  no mesmo processo. O capítulo de 1 MiB não é suíte (passaria do ciclo de
  50 ms); o número local está no README do benchmark. Os contadores de bytes
  do índice por página e da janela de memória não saem no BMF: a interface
  `Bench` devolve só um `int` por ciclo (sem canal de contadores), e a janela
  não tem getter público no `BookPaginator`. Os tetos ficam nos testes do
  pacote (`memory_counter_test`); dar um canal de contadores ao `Bench` se
  quisermos a série no Bencher (Task 18).
- **Detalhe de `crashed` do `wide`** imprime o `location` do
  `WideLayoutInternalError` (caminho do documento dentro do EPUB) e a pilha
  no resumo e no log do CI. O corpus do `wide` é público (Project
  Gutenberg), então não vaza nada; rever se um corpus privado passar pelo
  mesmo caminho (Task 20).

## SP4 — Estilo

- **`var()` e propriedades customizadas:** zero livros no levantamento de
  2026-11-25 (372 livros); hoje `--*` é descartado com
  `css.unsupportedProperty`. Retomar quando aparecer num livro real.
- **Memória do leitor de CSS (antes da 1.0):** `buildStyleSheet` usa bem mais
  memória que o `csslib`. Medido no AOT (`VmHWM` acima da base, folha
  sintética `buildLargeCss`), depois do corte do `_name()` (substring sem
  escape, revisão final do SP4):

  | Cenário | antes do corte | depois | `csslib` |
  |---|---|---|---|
  | 1 × 256 KiB: pico | +47 MiB | +27 MiB | +4 MiB |
  | 1 × 256 KiB: tempo | ~142 ns/B | ~93 ns/B | ~109 ns/B |
  | 1 × 1 MiB: pico | +86 MiB | +86 MiB | +36 MiB |
  | 1 × 1 MiB: tempo | ~150 ns/B | ~123 ns/B | ~113 ns/B |
  | 8 × 256 KiB: pico | ~77 MiB | ~74 MiB | — |

  **Causa confirmada:** `tokenizeCss` materializa ≈ 1 token a cada 2,1 bytes
  (123.307 tokens em 256 KiB), a ~100 B por `CssToken`; as regras cruas
  (`ParsedCss`) guardam prelúdios e valores como `sublist` dessa lista, o que
  mantém todos os tokens vivos até o fim da montagem. A `StyleSheet` final é
  pequena (5,5 MiB retidos por 256 KiB). O aumento do tempo por byte de
  256 KiB para 1 MiB vem do GC sobre esse conjunto vivo proporcional à folha
  (o tokenizar puro fica plano), não de algoritmo quadrático.
  **Plano:** (1) buffer compacto de tokens em arranjos paralelos (`Uint8List`
  de tipos, `Int32List` de início/fim, `Float64List` de números, textos
  esparsos), ~21 B por token; (2) montar a `StyleSheet` regra a regra do
  topo, liberando os tokens de cada regra. Mexe na API de tokens de
  `css_syntax`, `css_blocks`, `selector_parser`, `property_parser`,
  `css_value_reader`, `media_query_parser` e `stylesheet_builder`. Fazer
  antes da 1.0, porque a anti-meta do projeto põe o gate contra concorrentes
  a partir dela. Junto: unificar os dois índices de linha (`ParsedCss._lines`
  e `_Parser._lines` sobre o mesmo texto).
- **`@font-face` dentro de `@media`** é aplicado sem avaliar a condição.
- **Fundo e `list-style-image`** ficam intactos no tema. O SP6 revisou com o
  golden `tema-escuro`: o fundo da página segue o tema, o texto, o `::before`
  e os links seguem a paleta, mas o fundo de caixa da editora (e imagens de
  marcador) não são trocados. Manter até um livro real mostrar problema.
- **`@import` externo ou fora da raiz** sem diagnóstico.
- **Função CSS sem `)` no fim** é rejeitada (os navegadores aceitam).
- **`font-variant`** é tratado como longhand.
- **`overflow` com dois valores** é rejeitado.
- **`vertical-align` com `%`** é relativo à largura (deveria ser ao
  `line-height`).
- **`display: contents`** deixa os filhos sem a marca de texto corrido.
- Contadores (`counter()`, `counter-*`) só guardados; a geração fica no SP8.
- Aspas iguais para todos os idiomas.
- `@page :first/:left/:right` ignorados.
- Aninhamento CSS sem suporte (0 % dos livros).
- `ex`/`ch` aproximados por 0,5 em, sem métricas da fonte.
- **px de caixa não escala com a fonte** (margens, recuos e bordas em px
  ficam iguais com o fator de fonte): decisão de produto; o spec fala só em
  tamanhos de fonte.
- **Folha padrão reindexada por capítulo** (318 regras): guardar o
  `RuleIndex` dela pronto. Ganho real e simples; o SP6 não tocou nisso.
  Próximo passe de desempenho do estilo.
- Folha padrão: regras universais com atributo ausente; `border-color` cinza
  em tabelas; `audio` sem controles; `span` com `float`/`position: absolute`
  propaga a marca de texto corrido.

Leitura de CSS (diagnóstico e desempenho, sem efeito no estilo):
- Desempenho e duplicação no tokenizador além do `_name()` (5 minors da T1).
- At-rule sem `;` no fim do arquivo não gera erro; falso positivo de
  `@top-center` dentro de `@page`; `!important` comparado via
  `toLowerCase`; o texto é pré-processado 2×; aviso repetido por nível;
  `location` ambíguo para `style=`.
- `@import "?x"` vira aviso de ciclo; `parseMediaQueryText` sem cache.
- Seletores: alocação em `[a~=v]` e na flag `i`; `:not` não restaura `_end`;
  `ancestorHashes` sem teto nem deduplicação; `class="a a"` repete a
  candidata (idempotente).
- `CssNumber` não finito aceito dentro de `CssList`; documentar
  `retainedBytes`.

Organização e testes:
- `asciiLower` duplicado (`css_value.dart` × `css_syntax.dart`).
- `property_parser.dart` com ~1580 linhas; `_fontWeight` duplicado. Linhas
  com 82 colunas em `css_syntax.dart:124` e `property_parser.dart:51`.
- `ignore` de `visibleForTesting`; contadores globais de teste em `lib/`;
  `pseudoCount = 4` escrito à mão.
- Testes fracos ou frágeis: os do T2 (`css_syntax`), teste por `location`,
  teste da epígrafe confere `p.ep` e não o `em`, `restyle(match) ==
  styleDocument` quase tautológico, teto do `MatchedDocument` frouxo.
- Testes faltando no `@import`: mais de 64 imports, arquivo ausente, `%20`,
  importação em diamante.
- Testes com teto de tempo absoluto (2 s / 5 s) em `css_tokenizer_test`,
  `css_syntax_test`, `stylesheet_builder_test`, `property_parser_test`,
  `cascade_test` e `fuzz_test`: folgados, mas não provam linearidade. Se
  algum oscilar no CI, trocar por razão entre dois tamanhos.

Reserva do `restyle` (defeito interno):
- Exibe `head`/`title`; perde o `colorScheme` (`restyle.dart:97`); o
  diagnóstico interno leva só o tipo da exceção.

## SP5 — Layout

Decisões de escopo (spec do SP5):
- **Hifenização:** só pt, en-us, es, fr e de-1996, todos com licença
  permissiva (nenhum LPPL e nenhum idioma ficou de fora por licença). Outros
  idiomas ficam sem hifenização, com `layout.hyphenationUnavailable` uma vez
  por idioma. `en-gb` usa `en-us`; `de-1901` e `de-CH` usam `de-1996`.
  Acrescentar idiomas conforme os livros pedirem.
- **`@page`:** a margem efetiva é `max(app, min(editora, 12,5%))`;
  `@page :first/:left/:right` ignorados (ver SP4).
- **`vertical-align` `top`/`middle`/`bottom`/`text-top`/`text-bottom`** valem
  como `baseline`.
- **`::first-line`** é medido antes da quebra e não é recalculado depois
  dela (a primeira linha real pode ter outra largura).
- **SVG:** `<img src="x.svg">` e SVG geral só reservam espaço; a pintura é do
  SP6/SP8. O alinhamento do `preserveAspectRatio` (`xMinYMin` etc.) se
  perde: só `meet`/`slice`/`none` viram `object-fit`.
- **Justificação gulosa:** Knuth-Plass e kinsoku estrito ficam como evolução
  (spec §7).
- **Posição de leitura** guarda o índice do nó em pré-ordem; o caminho por
  filhos sai de `pathOf` (para o CFI do SP7). `pathOf` lança `RangeError`
  com nó inválido (documentar no contrato do SP7).
- **`white-space: nowrap`/`pre` quebram na largura da página** (Ruling
  T21b): primeiro nos U+00A0, em qualquer ponto só quando uma palavra não
  cabe. Diverge do navegador (que deixaria a linha passar da borda), como o
  `overflow-wrap` dos leitores. O recuo de continuação não é preservado.
- **Teto de 64 páginas por float** (e por conteúdo local de átomo/célula):
  o conteúdo além dele é cortado, com `layout.oversizedContent`.
- **Limites com perda e diagnóstico** (spec §8.14): 64 níveis de elementos
  em linha abertos (a decoração dos mais fundos se perde, Task 3); 1000
  colunas por tabela (Task 3); imagem com lado acima de 100.000 px vira
  tamanho desconhecido (Task 7); fonte acima de 32 MiB e mais de 512 faces
  por livro são ignoradas (Task 15).
- **Simplificações de float aceitas (Task 9), divergências do CSS:** a
  tabela não encolhe ao lado de um float (desce e deixa espaço em branco ao
  lado, sem sobreposição); o BFC evita o float só na faixa do topo (falha
  com float que começa abaixo do topo do BFC, empurrado ou adiado).
- **Modo `flutter-layout`** é informativo até uma decisão registrada; os
  estouros do orçamento só são medidos nele.

Paginação, janela e rolagem:
- **Página fora da janela de memória é refeita do início do capítulo**
  (Task 13). O `FlowLayouter` não retoma no meio do capítulo, então saltar
  para uma página descartada (ou refazer a janela depois de trocar o tema
  ou de voltar a uma configuração do cache) mede os parágrafos do início do
  capítulo até ela. Ler para trás caía nisso a cada virada (96 páginas:
  22.607 medições contra 960 para a frente). Desde a revisão final, o
  refazer até a página `k` guarda `k − max(4, k/2)` … `k − 1` numa reserva
  da janela (teto de 512 parágrafos e 64 páginas; sai quando o foco passa
  de `k`), e o lado a lado guarda a vista anterior inteira: ler para trás
  custa ~1× ler para a frente em capítulos de até ~1.000 parágrafos, 3,5×
  com 4.000 e 7,4× com 8.000. Acima do teto continua quadrático (dividido
  por ~512 parágrafos), e todo salto longe dentro do capítulo refaz até
  ele. Correção de verdade: fluxo retomável a partir de um ponto salvo
  (pontos de retomada a cada N páginas, guardados no índice).
- **Rolagem contínua: teto de 2000 parágrafos por capítulo**
  (`kScrollHoldMaxParagraphs`, Ruling T13). Até ele, o capítulo atual fica
  inteiro posto e as faixas são fatias dele (medições lineares). Acima,
  ficam só as faixas da janela e cada faixa fora dela refaz o capítulo
  inteiro (custo quadrático ao rolar). Mesma otimização: fluxo retomável no
  meio do capítulo.
- **Paginação (Task 12):** o fallback de `positionOf` (menor posição
  mostrada, sem nada em fluxo) quebra a ida e volta com uma linha mais alta
  que a página dentro de um float; as faixas por página são proporcionais a
  nós durante a paginação do capítulo; `pageOf` de uma posição não mostrada
  é provisório enquanto o capítulo não termina, e os números globais são
  provisórios enquanto capítulos anteriores não terminam (documentar nos
  públicos `pageOf`/`positionOf`).
  `page(n)`/`spineOf`/`hadInternalError` fora do intervalo lançam
  `RangeError` (erro de programação; anotar no doc). `LayoutConfig ==` com
  `viewportWidth` NaN não é igual a si mesmo.
- **Rolagem (Task 13):** o marcador de lista só sai na faixa da linha de
  base; `reconfigure` com provedor novo pede capítulos duas vezes; layouts
  abandonados não liberam parágrafos ainda não emitidos; faltam testes de
  conservação com parágrafos descartados.
- `pageOf` com `spineIndex < 0` devolve 0 mesmo com o capítulo 0 não
  iniciado (a página 0 pode ser de outro capítulo) (Task 12).
- **Estouros do orçamento de 4 ms (SP5, Task 12)**, medidos só no
  `flutter-layout`: unidades monolíticas de tabela grande
  (`TableLayouter(...)` ~21 ms e `finish` + `_tableFragment` ~24 ms com
  20 mil linhas), `buildInlineParagraph` hifenizando um parágrafo inteiro e
  o layout simples (erro interno) do capítulo inteiro numa unidade. A
  previsão do passo ganhou folga no SP6 (Task 11); o contrato vigente é
  "0,9 × orçamento + uma unidade". A primeira unidade que mede texto sempre roda, mesmo
  depois de unidades sem texto já terem gastado o orçamento.
- **`resolveImageSizes` descomprime a imagem inteira** para ler o
  cabeçalho (o JPEG precisa de no máximo 1 MiB, o resto de 64 KiB). Leitura
  parcial quando o SP2 oferecer stream de entrada.

Texto e medidor:
- O medidor falso pode terminar linha em `「`/`（` e cortar um par
  substituto; não espelha placeholders na linha em `rtl` (o real espelha).
  `sup`/`sub` e ruby são montados sempre LTR e sem cache de medição.
- `strut` do CSS não é modelado; hash de estilo de 32 bits (o cache confere
  igualdade); `fontFeatures` sem valor; casos faltando nos testes de hash.
  A chave do cache por capítulo (`ChapterLayoutKey.styleHash`/`configHash`,
  FNV-1a de 32 bits) não confere igualdade: na memória (4 entradas por
  capítulo) o risco é ~1e-9 por consulta; num
  cache em disco (fora do SP6), usar 64 bits ou guardar a chave inteira.
- `nowrap` ainda quebra em CJK e depois de hífen; `capitalize` não trata
  pontuação acima de U+00C0; `text-transform` sem expansão do `ß`.
- Testes faltando do parágrafo em linha (Task 5): `lang` do elemento
  prevalecendo sobre o do livro, `SourceMap.offsetOf` de um elemento e
  `vw`/`vh` em linha.
- Parágrafo em linha (Task 5): o espaço na borda de um trecho deslocado
  some (`a<sup> 2</sup>`); `vertical-align` de comprimento sem teto de
  largura; `<span dir=rtl>` sem os isolantes U+2067/U+2069;
  `layout.hyphenationUnavailable` sem `location`.
- Testes faltando (Task 6): `::first-line` com hífen, corte de pedaço com
  hífen perto do limite e linha refeita em `rtl`/`center`.
- Uma linha refeita pode deixar o hífen além da margem; `text-transform` do
  pseudo-elemento; o `word-spacing` do `::first-line` anula a justificação
  da linha 0; um `MeasuredParagraph` não usado fica nos pedaços quando o
  espaço tem menos de 1 caractere.
- Faixas de unidades ao lado de float incluem marcas combinantes (base e
  marca viram unidades separadas); doc de `_tryPlaceFloat` desatualizado.
- Riscos aceitos do medidor real: os bytes de fonte do livro vão direto ao
  FreeType/CoreText; fontes só-bitmap não geram diagnóstico. Um cache de
  layout em disco (fora do SP6) deve incluir a versão do motor.

Hifenização (Task 4):
- Acento decomposto (NFD) parte a palavra; letra desconhecida não fecha a
  palavra como no TeX; doc dos pontos de quebra.

Árvore de caixas (Task 3):
- `::first-letter`/`::first-line` não chegam ao primeiro bloco
  descendente; pseudo-elementos somem em `display: contents`, tabela e
  ruby; `rowspan=0` vira 1 e atravessa seções.
- Span de imagem em linha é `[0,1)` no elemento e o de imagem em bloco
  `[0,0)` (o contrato documenta `[0,0)`).
- Ruby ignora pseudo-elemento, float, bloco e svg dentro dele;
  `_listStart` lê `start` de qualquer elemento, não só de `<ol>`.

Floats (Task 9):
- A direção do float e do `clear` sai do próprio elemento, não do
  contêiner.
- Float com margem vertical maior que a página é cortado sem
  `layout.oversizedContent`.
- Num bloco com `clear` sem borda nem padding, o `margin-top` do primeiro
  filho soma depois do `clearY` (o CSS o absorveria na clearance).
- O laço do `_placeBlockFragment` tem guarda de 65.536 voltas sem
  diagnóstico (o teto de 64 páginas limita na prática).
- Faltam testes de `clear` com float adiado para a página seguinte.

Tabelas (Task 10):
- `%` de célula ignorado no algoritmo automático; `height` da tabela (que
  vale como mínimo) e `height` em `%` da linha ignorados.
- No colapso, o recuo do conteúdo usa a maior borda da linha da grade
  inteira, não os segmentos da própria célula.
- Legenda no topo é uma unidade separada da primeira linha: pode ficar
  sozinha no pé da página.
- O teste "grade grande em tempo linear" usa relógio de parede.

Fragmentação (Task 11):
- A margem antes de uma quebra forçada; aviso de `avoid` quando caberia;
  título seguido só de float pode ficar no pé.
- **Imagem de página inteira dentro de célula com borda ou padding** sai
  cortada, não reduzida (diverge do §8.5 do spec; tem
  `layout.oversizedContent`, então não é perda silenciosa). Imagem 800×1600
  em página de 576 px: com `<td style="padding:10px">` a imagem ocupa
  y=0..576, por cima do padding; com texto antes da tabela e
  `<td style="border:6px;padding:10px">` ela fica em y=18..594, cortada em
  18 px. Correção esperada: reduzir a imagem para caber na área da célula
  (página menos borda e padding), como no `div` com padding.

Imagens (Task 7):
- PNG CgBI e SVG em UTF-16 → tamanho desconhecido; EXIF só em JPEG; faltam
  testes (EXIF big-endian, IFD hostil, SVG > 64 KiB).

Fontes (Task 15):
- Peso e estilo não chegam ao `FontLoader`; a mesma família interna com
  caminhos distintos entre capítulos é ambígua; um erro transitório
  persistente relê a fonte a cada capítulo; o teto de 32 MiB é checado
  depois de ler; diagnóstico de família redundante; faltam testes (loader
  que recusa, `ensure` concorrente, memorização da face inutilizável).
- Medidor real (Task 16): conferir a frase do `test/fixtures/fonts/OFL.txt`
  de que nenhuma fonte original declara Reserved Font Name (o `LICENSE` do
  noto-cjk, derivado do Source Han, pode declarar "Source"; o nome do
  subconjunto não usa "Source", então não há violação, só a frase pode
  estar imprecisa).

Verificador de conservação (Task 21):
- Um texto gerado curto pode ser achado em outro lugar (`1` num número);
  `_imageIn`
  varre as células com imagem enorme; o casamento linha–trecho é por
  geometria.

Estimativa de páginas (`lib/src/features/layout/domain/estimate.dart`, Task 14):
- `line-height: normal` é estimado como 1,2 × tamanho da fonte, mas o layout
  usa as métricas da fonte (`lineHeight: null`). A calibração pode medir também
  a altura `normal` por chave, já que a mesma medição devolve a altura. Retomar
  se o erro da estimativa em livros reais vier dessa diferença.
- A chave de calibração (`'<família>|<peso>|<itálico>'`) não tem o tamanho da
  fonte, enquanto a spec §8.7 fala em "por família/tamanho/peso". Tamanhos da
  mesma chave entram na média em em, porque a largura em em quase não muda com o
  tamanho (com o medidor real, 12 e 30 px ficam a menos de 0,02 em). Pôr o
  tamanho na chave se uma fonte com ajuste óptico mostrar diferença relevante.

Robustez (Task 17):
- `letter-spacing` negativo é limitado a −0,4 em (`kMinLetterSpacingEm`,
  Ruling T17b/T17c). É uma heurística: sem as métricas dos glifos não dá para
  garantir avanço ≥ 0 em cada glifo (um glifo estreito de ~0,25 em ainda pode
  ficar negativo entre −0,25 e −0,4 em). Medir o avanço real no medidor de
  texto se aparecer caso real.
- `FlowLayouter._cut` fatia a saída inteira da página a cada corte
  (O(páginas × entradas)). Página de 1 px com floats de muito texto: 9.207
  páginas em ~10 s (fuzz da Task 17). O contador de trabalho do fuzz já conta
  as entradas fatiadas. Corrigir se aparecer em livro real.
- Float partido entre páginas é achatado inteiro (`_emitPage`) e fatiado
  (`_slice`) em cada página que atravessa: ~31 posições por página para o
  mesmo float; O(páginas do float × itens), limitado pelo teto de 64
  páginas, e a `PageContent` carrega tudo. Correção futura: emitir só os
  itens do embutido que cruzam o recorte (busca binária no `dy`).
- Legenda num `div` decorado em página minúscula infla o número de páginas
  (148 em página de 1 px contra 12 sem o `div`; 34 contra 12 em 5 px). Sem
  perda nem laço; páginas normais não mudam (Task 20).
- `<img width="100" height="100">` ilegível não reserva espaço (o
  navegador reserva) e o bloco colapsa; tem `layout.imageUnreadable` e o
  `alt` entra no fluxo (revisão da T17, minor 7).
- `<br style="clear:…">` no fim de parágrafo não tem `PositionSpan` próprio,
  como todo `<br>` final; a posição cai no ponto visível seguinte.
- `_beyondFloatCap` percorre a subárvore de cada float acima do teto; com
  floats aninhados, cada um acima do teto, o custo é O(profundidade × n).
  Só acontece em casos extremos.
- Uma imagem de 4000 px dentro de `<blockquote style="margin:0 2em">` zera o
  recuo do blockquote inteiro (texto incluído) com `contentLimited`: a largura
  mínima intrínseca de uma imagem escalável não deveria contar como
  inquebrável. É anterior à Task 17 (revisão da T17, minor 6).
- `kMaxPageIndexBytesPerPage = 40` vem do livro de floats (o variado mede
  25 e tem teto próprio de 32).

Margem negativa interna (onda A2 da área A):
- Float com a margem **própria** mais de uma página acima da origem de um
  contexto local (célula, float) não é limitado no layout, como as margens
  de bloco (`3d4c8a8`), os átomos e as legendas (onda A2): só a rede da
  montagem ([`_pageShiftV`]) o traz, e o que passa do pé sai com
  `layout.oversizedContent`. A rede não é só do float: átomos aninhados
  cuja subida somada passa de uma página (ex.: 3 × −280 px) também a
  disparam e saem diagnosticados (`oversizedContent` mais o aviso da rede). Estender a trava de `3d4c8a8` à margem do
  float se aparecer em livro real.
- `_lineRise` mede de novo (`_oneLine`) os trechos com `vertical-align` e
  as bases de ruby da linha que têm placeholders dentro (só esses), antes
  do corte; a pintura os mede outra vez.
- O corte acha a linha com conteúdo de átomo acima dela ([`_risenLines`])
  pelo topo (±0,01 px). Uma linha refeita (`remountedPiece`) cujo topo
  somado difira mais que isso cai na rede da montagem.
- T21b (revisão da onda final, minor 3): com caixas decoradas além do teto
  de 64 páginas saem também "caixa de float além do teto de páginas:
  recortada", uma por caixa, inclusive no próprio float; com só fundo além
  do teto, o float tem `contentLimited` "partido" e `oversizedContent`
  "recortada". Fundir no diagnóstico do float.
- Lacunas do gerador do `negative_inner_fuzz_test` (heavy): não gera átomo
  dentro de átomo, ruby ou `vertical-align` com átomo, `caption-side:
  bottom`, `widows` nem cascatas de linhas sobrepostas. Ampliar o gerador
  e pôr uma fatia rápida dele (~1 s) na suíte sem `heavy`.
- `_reportCutLine` (minor 4) acha as posições pelo topo da linha (±ε): uma
  linha sem posição de texto (só imagem ou átomo) cortada no teto do avanço
  de `_lineCut` sai sem diagnóstico.

## SP6 — Render e API

Cada grupo diz o que ficou e o que fazer. Os itens vêm das revisões das
tasks 1–25 (relatórios em `.superpowers/sdd/2026-12-01-galley-sp6-render/`).

**Decisões e escopo**
- **Compatibilidade visual com o Chromium** (spec pai §6 e §8) não entrou no
  SP6: fica para o subprojeto de benchmark seguinte.
- **Transição `curl`** (dobra de página) fica fora do pacote, por decisão; o
  app pode fornecer a sua pelo ponto de extensão de `transition`.
- **Cache de layout em disco** fora do SP6 (chamada 6 do spec). Se vier:
  chave de 64 bits e versão do motor (ver SP5, "Texto e medidor").
- **Itens `linear="no"` do spine** são lidos na ordem do spine, sem
  tratamento especial. Decidir com livro real (capítulos fora da ordem de
  leitura).
- **`container/domain/epub_book.dart` importa `data/`** (SP1, exceção
  `_domainComDataPermitido` no teste de camadas). Inverter por injeção ou
  mover a fachada para fora de `domain/`.

**Pintura e tema**
- `BoxDecorationItem` só existe para caixa com fundo ou borda **no layout**:
  o tema não cria fundo de caixa.
- Bordas `groove`/`ridge`/`inset`/`outset` pintam como `solid`; o padrão de
  traço e ponto recomeça em cada lado e, nas bordas colapsadas, em cada
  célula.
- `::first-line`: um elemento em linha sem cor própria na linha 0 não herda a
  cor do pseudo-elemento. A cor da decoração propagada vem do trecho, não do
  elemento que declarou a decoração. Com `html` ganhando fundo só no
  documento novo, o `remapFrom` usa o do documento novo (o layout pode ter
  propagado o do `body`).
- A fronteira de trecho no `<a>` pode cortar kerning e ligadura.
- O `onItemError` do contexto de pintura do dono é vazio (o cache já reporta
  `reader.paintFailed`); uma exceção ali some sem rastro. Teste de `restore`
  do pintor é fraco.
- `_Frozen` (teste/benchmark) lança `UnsupportedError` em `offsetAt` e
  `boxesFor`.
- A paleta que falha usa `reader.paintFailed` (warning); talvez mereça código
  próprio, assim como o `StateError` de época descartada.

**Geometria e ganchos do SP7** (`positionAt`, `rectsFor`, `PageOverlay`,
`PageGeometry`, todos `@experimental`)
- U+00AD original (`hyphens: manual`) conta como inserido no
  `positionAt`/`rectsFor`. Resolver no SP7, quando o domínio souber distinguir.
- `text-transform` que muda o tamanho (`ß` → `SS`) desalinha o mapeamento
  posição ↔ texto (2 caracteres no parágrafo, 1 no nó).
- `<br>`: o ponto depois dele pode dar `(br, 1)` em vez de `(br, 0)`; falta
  o tipo do nó no domínio.
- Bidi: `offsetAt` e o agrupamento por `textStart` supõem ordem visual igual à
  lógica; sem teste bidi/RTL. `inline-block` aninhado: trecho do texto interno
  e da linha externa só se desempatam por área.
- Faixas extras no `PageIndex` com HTML indentado: medir.
- `positionAt`/`rectsFor`: sem teste RTL nem intervalo em duas páginas;
  geometria velha depois de o `GalleyReader` sair da árvore; `pageGeometryOf`
  sem cache dentro do `positionAt`; a faixa da rolagem pode ser mais estreita
  que a viewport; só translada (sem escala nem rotação de transição).
- Na rolagem sem a vista, a posição publicada é a âncora pedida (ex.:
  `(6,0,0)` de um `goToSpine`), que pode vir antes do primeiro trecho da faixa.
- Navegação: `ReaderChapter.tocEntry` é a entrada mais funda com o `path`
  do item, sem olhar o fragmento da posição; `goToTocEntry` com `path` fora
  do spine não faz nada nem diagnostica; `isRepaginating` do `goToTocEntry`
  só conta depois do `nodeOfId`; `_withBook` não confere se o livro mudou
  durante a espera.
- `DocumentPosition.fromJson` aceita `v: 1.0`; faltam testes de inteiro
  enorme, `NaN` e spine vazio com `href`.
- Conversor `DocumentPosition` ↔ EPUB CFI: **não agora**. Só se surgir leitor
  fora do Flutter ou interoperabilidade (Kobo, Readium, Apple Books,
  KOReader). Possível sem perda, porque a posição é exata.

**Vistas (paginada e rolagem)**
- Paginada: solavanco quando o gesto completa com um pedido do app esperando
  layout ou com par incompleto do lado a lado (a vista anima de volta); pegar
  a página no meio da animação salta para o fim; uma vizinha que fica pronta
  no meio de um arraste resistido troca a resistência pelo progresso cheio;
  `_GalleyReaderState` e `GalleyPagedView` reconstroem os dois na
  notificação, e a paginada reconstrói a árvore inteira (semântica, gestos,
  transição) a cada tick da animação (bastaria um `AnimatedBuilder` em volta
  do `_compose`); na rolagem, cada topo informado reconstrói o
  `LayoutBuilder` do `GalleyReader` e a vista (ouvir só a troca de modo); um
  segundo `mount`
  durante o arraste descarta a página que saiu; doc de `_page` deslocado para
  `_backgroundOf`.
- Rolagem: rolagem rápida com a página atual de outro capítulo (posição vira
  `(capítulo, 0, 0)` até o alvo ficar pronto); custo do `_sync`; hit testing
  com faixa menor que a área; agendamento do próximo capítulo implícito;
  toque que para um fling dispara `onTap` (incomoda no app: as barras
  alternam ao parar a rolagem; atacar no começo do SP7); o teste do tap não
  confere
  `reportInteraction`. Só rolagem vertical para baixo.
- Imagens: a chegada de uma imagem invalida as vizinhas pré-gravadas; mudar a
  densidade de pixels não pede as imagens de novo às páginas montadas; uma
  imagem 4096² ocupa sozinha o teto de 64 MB do cache; um timeout transitório
  do decodificador não tem limite de tentativas nem recuo.
- Fontes: registros concorrentes do mesmo (família, digest) podem carregar
  duas vezes (faltam testes de digest nulo, duas famílias e digest que
  lança). O motor do Flutter não descarrega fontes: as de livros diferentes
  ficam registradas até o fim do processo (reabrir o mesmo livro não duplica
  mais, graças ao `FontLoadCache`).
- Imagens: o rótulo `'página'` no `catch` externo do pré-gravamento (Task 15)
  não diz de qual item veio o erro.
- Hifenizadores: um `build` que devolve `null` remonta a cada `lookup`; doc
  comment órfão em `hyphenator_pool.dart` (~linha 21). Quando
  `languages(spine)` falha sem ser fatal, a rede de segurança do `lookup`
  monta a trie de forma síncrona no raiz (38–98 ms no de-1996), uma vez por
  chave e processo: fere o orçamento do quadro num caminho raro (hoje só o
  contador `syncBuilds` registra). Montar em `Isolate.run` também nesse
  caminho, ou cair sem hifenização até o próximo `ensure`.
- Lógica duplicada entre `RenderGalleyPage` e `RenderGalleyScrollSliver`
  (camadas do SP7, `_report`, contexto efetivo, chegada de imagem, fundo do
  tema mostrado, também no `_backgroundOf` da paginada): extrair um auxiliar
  comum em `page/`.
- Ganchos de teste no código de produção da rolagem
  (`debugHideStripContent`, `debugPagesChanged`, `_debugHideContent` lido em
  `_takeJump`): trocar por uma costura injetável ou testar pelo `PageStore`
  falso.
- `PageOverlay.repaint` é lido em cada `add`/`removeListener`: um getter que
  devolve um `Listenable` novo a cada chamada vaza o ouvinte. Documentar que
  precisa ser estável, ou guardar os `Listenable` ligados.

**Agendador, sessão e controller**
- Trabalho do agendador que lança: a falha determinística repete a cada
  `changes`/`mount` (limitada), e o diagnóstico `reader.layoutFailed` sai sem
  stack trace. (A falha não fatal ao aplicar preferências/layout já tem teto
  de 3 tentativas com recuo e depois `ReaderFailed`.)
- `_samePage` (sessão, `_commit`) ignora a geração: um `next()` fundido
  durante uma repaginação que cai em (capítulo, local) numericamente igual
  ao antigo, mas é outra página, não emite `PageChanged`. Raro; comparar
  também a geração quando o pedido tem origem.
- Troca de tema atômica por vista (barreira na `PageStore`): a vista na tela
  espera também as vizinhas montadas para o arraste, que montam em fatias
  ociosas; a troca pode atrasar alguns quadros a mais. Medir no aparelho; se
  incomodar, montar as vizinhas de uma troca de tema como urgentes. A
  barreira também não tem prazo de recuo: se um builder falhar sempre ou uma
  paleta nunca completar, o tema da vista inteira fica congelado enquanto a
  página estiver montada. Próximo passo: soltar a barreira depois de N
  fatias ou na falha reportada pelo agendador.
- Uma pré-busca que falhou sem ser fatal não é refeita (o erro chega a quem
  a consumir e o capítulo fica com 0 páginas); trabalho urgente registrado
  antes do primeiro `focus` fica parado até haver alvo.
- A continuação depois do worker não confere `hasScheduledFrame`;
  `on Object` engole erros do medidor na calibração; `_wanted()` tem efeito
  colateral.
- Uma vizinha cujo capítulo espera o worker segura a fatia e atrasa a próxima
  virada. A página que sai, repintada depois da montagem seguinte, grava só o
  fundo. Uma troca de tema junto com mudança de métricas pode montar a página
  de saída com paleta antiga e contexto novo (raro).
- `MeasuredParagraph` do paginador não recebe `dispose` do lado do controller
  (o dono é o paginador). O caso I1 do teste usa 4 páginas (o brief pedia 6) e
  `debugRetained` é uma verificação fraca da retenção. Teste da liberação de
  épocas com a fonte supervisionada real e com `liveEpochs` vazio logo depois
  de `recolor`.
- Área de conteúdo abaixo do mínimo útil (`kMinUsableContentExtent`, 48 px
  por lado) conta como "sem tamanho": não abre nem repagina, e a tela fica
  como está. Um layout com margens maiores que a tela fica pedido (o getter
  devolve o novo) mas não aplicado até a área voltar a ser útil; documentar
  na API, se um app tropeçar nisso.
- `kMaxLiveImageBytes` mede um roteiro em que o cache não despeja; o despejo
  só tem teste unitário (expor `maxBytes` no `debugGalleyController`). O fuzz
  só confere invariantes no fim, não por operação; acrescentar o invariante
  "nenhuma página da vista com `colorGeneration` diferente" a cada passo.
- Um `next()` que espera `_sessionCreated` pode cair no livro novo
  (`_withBook` não confere a identidade do livro): guardar o `_token` na
  chamada e comparar depois da espera.
- Falta teste de fluxo completo com linha partida na borda da página
  (Task 9); o `reading_modes_test` tem cópia local do predicado de trecho
  mostrado.
- Aquecimento da largura intrínseca (Task 16b): o multiconjunto de
  diagnósticos é o mesmo, a ordem pode mudar (Task 16b). Parágrafo gigante é
  uma unidade intrínseca única (previsto por `nextUnitChars`); átomos e floats
  com margem não são aquecidos; `break-before` num filho da raiz atrasa a
  página anterior; `_warmQuiet`/`_warmLimited` guardam estado compartilhado
  (seguro hoje).

**Worker (`ChapterSource`)**
- A primeira troca de `colorScheme` lê o livro inteiro no worker e bloqueia o
  alvo uma vez; `@import` fora do manifest não está documentado no `restyle`;
  capítulo fora do LRU é reprocessado em `colors`/`summary`/`languages`/
  `nodeOfId`.
- O paginador conta o `mismatch` de época (nada some) mas não emite
  diagnóstico; `_reported` não é limpo no `recolor`.
- Calibração da estimativa (`estimate_job.dart`): cada fatia mede uma chave e
  chama `_apply()`, que roda `estimatePageCount` sobre as estatísticas do
  livro inteiro no raiz (O(blocos do livro) por chave; num livro enorme passa
  dos 4 ms, o `sliceOverruns` só conta); `_pending.contains` é O(n²).
  Aplicar só no fim da fila (ou a cada N chaves) e usar `Set`.
- `ChapterSupervisor._seen` (dedup dos diagnósticos do worker) cresce sem teto
  na vida do livro (limitado pelos diagnósticos distintos).
- Provedores substituídos (`newProvider()` depois de um recolor que falhou)
  deixam de 0 a 2 pré-buscas sem `forget`; as épocas delas ficam em
  `_epochs` até o próximo `restyle` de métricas. Desprezível.
- `BookPaginator.dispose`: se `_releaseAll` lançar (não deveria), `_tail`
  fica em erro e as operações seguintes falham com erro não-Galley; envolver
  em `try`/`on Object`.
- Snapshot `hm-tables.txt`: as bordas colapsadas saem por célula (commit
  `bcd4646`), ~3× mais itens de borda; o texto do Ruling da Task 2 fala em
  "juntam por styleRef". Alinhar o texto do Ruling.
- `estimatedPageNumberOf` é O(spine); `scrollStripHeightOf` sem guarda de
  modo; testes de replay e de estimativa fracos; `retain(null)` seguido de
  soltar e pedir de novo paga o refazer.
- Custo de receber capítulos do worker: medido na Task 24b em 1,3–1,9 ms no
  raiz (cópia da resposta ~0,01 ms), dentro do orçamento. Só se um aparelho
  físico mostrar o contrário: arranjos tipados por `TransferableTypedData`.

**Acessibilidade**
- O `alt` das imagens é lido depois do texto da página; imagens sem `alt` são
  omitidas (não há rótulo neutro).
- Listas aninhadas leem `1.` e `1. a` separados; um float na mesma linha de
  base pega o marcador; `_forShownLines` está duplicado; o nó de rolagem não
  tem `scrollIndex`/`childCount`.
- Na rolagem o `PrimaryScrollController` não é usado (o toque na barra de
  status rolaria o livro todo com extensões estimadas): documentar na vista.
- Na paginada, as ações de virar só aparecem com a vizinha montada; enquanto
  a montagem atrasa, a ação some por um instante.

**Desempenho e benchmark**
- **Regressões aceitas no PR do SP6** (rótulo `perf-regression-accepted`,
  decisão do usuário em 2026-12-01). São custo de funcionalidade nova; a
  rodada de otimização pós-SP7 investiga a fundo. Contra a `main`, no CI:
  - `layout/table-large`: +6,4% em instruções e +17% em tempo. Vem das
    bordas colapsadas juntadas só pela mesma caixa dona, cerca de 4.300
    itens de pintura a mais por paginação. A junção antiga custaria −0,55%,
    mas muda a saída (`hm-tables.txt`). Prioridade: tentar a junção por dono
    com custo menor e a mesma saída. `spine-hm-tables` +2,8% tem a mesma
    causa, somada ao aquecimento.
  - `style/restyle-large-1mib`: +6,3% em instruções e +11% em tempo. Com
    tema saem 1.173 estilos em vez de 163, porque as cores da editora
    separam os índices. O número de cálculos de estilo já voltou ao da
    `main`; o que sobra é resolver essas cores.
  - `spine-hm-*` (+0,8 a 1,0%), `fragment-many-breaks` (+0,77%) e
    `style/full-large-1mib` (+0,57%), só em instruções. Vêm do aquecimento
    da largura mínima (Task 16b), da checagem de orçamento por unidade
    (Task 11) e dos trechos de posição (Tasks 10 a 12).
  - Minors da revisão da correção: vários estilos de saída com tema
    compartilham o mesmo objeto; as bordas do aquecimento podem sobrar sem
    uso, e essa invariante não está escrita no código; falta teste RTL e com
    isolamento bidi para `_lineSpans`; um comentário em `chapter_colors.dart`
    ainda cita o `StyleInterner`; as chaves numéricas do restyle supõem
    inteiros de 64 bits (só importa na web).
- **Aparelho físico:** os números de Android e iOS (abertura, jank de viradas
  e rolagem, RSS, troca de tema) seguem pendentes; a tabela do checklist em
  `benchmark/README.md` está vazia. Preencher antes de declarar a meta de
  quadros atingida.
- **Estouros de fatia do agendador** (Task 24b): máximo de 4,3–7,0 ms contra
  o orçamento de 4 ms, dominados por `FlutterTextMeasurer.layout` de
  parágrafos longos. Dentro do contrato "0,9 × orçamento + uma unidade", sem
  jank a 60 Hz, mas apertado a 120 Hz. Próximo passo: marcar no timeline qual
  unidade estoura e adiar ou dividir parágrafos longos quando a fatia não
  comporta (1–2 dias, risco médio; mexe na paginação). O tempo dos ouvintes
  de `changes` conta dentro da fatia: conferir se não é o ouvinte.
- **Livro sintético do benchmark sem fontes nem imagens:** incluí-los para
  medir `FontLoader.load` e a decodificação.
- Sem aquecimento no `render/page-turn`; `--iterations` é ignorado nos
  `render/*`; no lado a lado o par incompleto dá 5 páginas montadas, não 6
  (o teste aceita ≥ 5); o agendador cede o ocioso enquanto há quadro
  agendado, então um laço que force quadros deixa as vizinhas sem snapshot
  (o benchmark usa `tick()`).
- No CI o raster dos `render/*` é por software; só o aparelho físico decide
  o jank (ver acima).
- `bench-flutter-layout` tem `timeout-minutes: 45`: os 7 `render/*` × 3
  rodadas × 2 lados somam até ~20 min além das compilações e dos
  `flutter/*`, e um timeout perde o artefato inteiro (o `report.md` sai só no
  fim). Conferir o tempo no primeiro PR; passando de ~35 min, subir o
  timeout ou reduzir as rodadas de render.
- `tool/**` fica fora do `analyze` do CI (`analysis_options.yaml` exclui, e
  o passo do `api_surface` só roda `dart test`): acrescentar
  `dart analyze --fatal-infos` nesse passo.

**Tamanho (job `size`)**
- O APK arm64 com o leitor completo pesa +2,44 MiB (2.556.204 bytes), acima
  do teto inicial de 2 MiB. Decisão do usuário (2026-12-01): manter por
  enquanto. Investigar a fundo (o que pesa, se dá para baixar, se compensa;
  suspeita: catálogo de hifenização); se não valer, subir o teto para 3 MiB.
  **Até lá o job `size` noturno fica vermelho.**

**Produto e readlivra**
- Ordem da migração do readlivra para o Galley (depois do SP7): só a tela de
  leitura primeiro (`epub_pro`/`flutter_html` onde ainda precisar) ou tudo de
  uma vez. Decidir antes de começar.
- **Formatos do readlivra** (decisão de 2026-12-01): o lançamento traz só
  EPUB (Galley) e PDF (motor nativo no app). Recomendação: interface
  `ReaderEngine` no app (feature reader, domain) com adaptadores
  `GalleyEngine` (EPUB) e `PdfEngine` (pdfrx/PDFium ou o renderizador nativo
  da plataforma; conferir o estado atual antes de escolher); posição salva
  como {formato, posição JSON}. O Galley não renderiza PDF.
- **Direção para outros formatos** (decisão do usuário, 2026-12-01; registrada
  no spec geral, `docs/superpowers/specs/2026-11-24-galley-arquitetura-design.md`,
  §10 "Decisão de produto (2026-12-01)"):
  - O Galley é um renderizador de livros em Dart puro para formatos que
    refluem, com o EPUB como formato principal. PDF nunca entra no Galley
    (página fixa; fica com motor nativo no app).
  - Pós-1.0: publicar uma interface pública de "fonte de livro" para algo
    além do EPUB alimentar o mesmo modelo de documento que o motor pagina.
  - Formatos que refluem (TXT/Markdown, HTML solto, FB2, MOBI/AZW3 sem DRM)
    entram no **próprio pacote `galley`**, cada um como biblioteca de import
    opcional (ex.: `package:galley/fb2.dart`, `package:galley/mobi.dart`),
    contanto que sejam Dart puro e sem dependência nova: o AOT remove o que o
    app não importa, então quem não usa não paga em tamanho, e o app continua
    com uma dependência só. Pacote separado só para formato que exija
    dependência pesada de terceiros (ex.: RAR) ou DRM. Só entram formatos com
    demanda real (o readlivra é o termômetro). Ordem de grandeza estimada
    (não medida): TXT/MD ~10–40 KB, HTML ~5–20 KB, FB2 ~30–60 KB, MOBI/AZW3
    ~100–200 KB.
  - Quadrinhos (CBZ/CBR) e EPUB de layout fixo são outro modo de render
    (página fixa), decididos à parte (SP8 ou depois).
  - A descrição pública (README e `description` do `pubspec`) só muda quando
    o segundo formato existir; até lá continua "EPUB".
- O Galley não persiste a posição: entrega `DocumentPosition` (JSON v1,
  independente do layout) e o app salva. Recomendação ao readlivra: `bookId`
  + `fileHash`/edição + JSON da posição + `progress` + `updatedAt`/`deviceId`;
  marcações do SP7 = par de posições + `fileHash` + trecho de texto.

## SP3 — Documento

Desempenho e API:
- `epubTypesOf` aloca uma lista a cada chamada. Devolver ids quando o SP4
  consultar em laço.
- Detectar `\r` e caracteres proibidos já no `decodeText` (bytes) para economizar
  ~2,5 ms por 2 MB. Só otimização; o resultado é o mesmo.

Modo tolerante e cabeçalho:
- `text/html` com conteúdo antes de `<html>` não gera diagnóstico.
- A linha informada no diagnóstico `document.recovered` pode vir de um
  diagnóstico não relacionado.
- Segunda raiz depois de `</svg>` entra dentro do svg.
- Lista de elementos que fecham `<p>` incompleta em relação ao HTML (`address`,
  `details`, `dl`, `fieldset`, `figcaption`, `form`, `hgroup`, `main`, `menu`,
  `summary`…). Só afeta o modo tolerante.
- `<link>` sem `href` é ignorado sem diagnóstico (nada se perde).
- `viewport` é lido mesmo fora do `<head>` (o SP8 decide).
- `<title>` vazio vira `""` em vez de `null`.

Organização e testes:
- Dividir `event_adapter.dart` e `recovery.dart` (~760 linhas cada) quando
  forem mexidos de novo.
- `_isBlank` duplicado e pilha paralela na política de recuperação.
- Fuzz só com ASCII/UTF-8 e sem seed SVG; ampliar.
- `dumpTree` (helper de teste) ordena atributos e imprime namespace como número.

## Antes da primeira publicação no pub.dev

- **Requisitos do pub.dev** (levantados em 2026-12-02; o nome `galley` estava
  livre nessa data):
  - **Dependências hospedadas:** `flutter pub publish` recusa dependência
    normal por `git` ou `path`. Se a migração do `xml` 7.x for feita
    dependendo de um commit git do dart-xml (porque a release ainda não saiu),
    a publicação fica bloqueada até a versão com os PRs #222/#224/#225 sair no
    pub.dev.
  - **`description`:** entre 60 e 180 caracteres conta pontos. A atual tem 52
    e está em português. Reescrever, de preferência em inglês, que é a língua
    da busca do pub.dev. A identidade pública continua "EPUB" até o segundo
    formato existir.
  - **`topics`** no `pubspec.yaml` (ex.: `epub`, `ebook`, `reader`), para
    aparecer nas buscas por tema.
  - **Conferir antes:** `flutter pub publish --dry-run`, para ver o tamanho do
    pacote (o `.pubignore` deve tirar corpus, caches do benchmark e fixtures
    grandes; limite de 100 MB compactado) e os avisos.
  - **Pub points (até 160):** API pública com dartdoc (mínimo de 20%, o ideal
    é toda), `example/`, zero avisos de análise e formatação, dependências
    atualizadas.
  - **Editor:** decidir entre publicar pela conta pessoal ou por um *verified
    publisher*, que exige um domínio verificado no Google Search Console.
  - **Publicar é quase permanente:** não dá para apagar uma versão, só
    retirá-la em até 7 dias ou marcar o pacote como descontinuado.
  - **Opcional:** publicação automática pelo GitHub Actions com OIDC,
    disparada por tag, sem token guardado.
- **Plano de publicação** (decisão do usuário, 2026-12-01):
  1. SP7.
  2. Publicar 0.x no pub.dev (ex.: 0.9.0) com a API marcada como pré-1.0,
     dartdoc e guia de primeiros passos prontos.
  3. Migrar o readlivra para validar a API em uso real, corrigindo os
     atritos com liberdade de quebrar compatibilidade.
  4. Fechamento da 1.0: comparação de render (FPS, abertura, memória)
     contra os concorrentes, de preferência em aparelho físico; decisão do
     tamanho do APK; ajustes de API.
  5. 1.0 com a API congelada e o gate contra concorrentes ligado (spec de
     arquitetura §6 e §8: 1.0 = SP1–7 com os benchmarks verdes para texto
     corrido).

  Motivo: a 1.0 congela a API e liga o gate, e o único uso real até agora
  (o app de exemplo) achou 5 atritos (mais 3 na revisão final, abaixo).
  Falta definir semver e changelog.
- **Política de estabilidade da API:** o que congela na 1.0 e o que segue
  `@experimental` (hoje os ganchos do SP7: `positionAt`, `rectsFor`,
  `PageOverlay`, `PageGeometry`).
- **Atritos achados pelo app de exemplo (Task 23)**, resolver documentando ou
  mudando a API:
  - unidades das preferências confusas: `paragraphSpacing` e `letterSpacing`
    em em; `fontSize` é fator em "ajustar" e px em "forçar";
  - testar com o worker real sob o relógio falso do `testWidgets` trava o
    `pump` (o `SchedulerFrameDriver` reagenda timers de duração zero e espera
    o worker): expor relógio/driver injetável ou documentar o uso do
    `LiveTestWidgetsFlutterBinding`;
  - `next()`/`goToSpine()` só completam com quadros (aguardar dentro de
    `runAsync` trava): documentar ou rever;
  - `NavPoint` sem identidade de "entrada atual" (destacar o capítulo
    corrente no sumário exige comparar `href` à mão);
  - `fontFamily` genérica (`'serif'`) não verificada visualmente;
  - `open` completa logo se o `GalleyReader` ainda não mediu a área: um
    `await controller.open(...)` antes de montar o widget não quer dizer
    "pronto", e as falhas chegam só por `ReaderFailed` (está no dartdoc, não
    no README);
  - `GalleyLayout` não tem `copyWith` (o README do exemplo contorna), e
    `ReaderPreferences` tem;
  - o app de exemplo não trata `ReaderOpening` nem `ReaderFailed`: um EPUB
    inválido deixa a tela vazia, e a referência do readlivra não mostra o
    caminho de erro (uma faixa simples em `reader_page.dart` basta).
- **Documentação:** dartdoc completo da API pública, guia de primeiros passos
  e seção de limitações conhecidas.
- **Contribuição:** `CONTRIBUTING`, código de conduta e templates de issue e
  de PR.
- `goToSpine` e `goToTocEntry` sem teste no `public_usage_test`.
- App de exemplo (Task 23): `bookProvider` sem `autoDispose`; dois setters em
  sequência no listener de settings.
- Forma da API pública: sealed, códigos de diagnóstico,
  `DrmProtectedException.algorithms`, nome `diagnostics`.
- Idioma do README (adiado).
- Atualizar o Flutter local (3.47.5) e conferir a versão mínima no `pubspec`.
- Avisos dos padrões de hifenização embutidos
  (`lib/src/features/layout/data/hyphenation/`, origem e textos em
  `ORIGEM.md`):
  - **pt (BSD 3-clause):** a redistribuição em binário exige reproduzir o
    aviso de copyright, a lista de condições e o aviso de isenção "na
    documentação e/ou outros materiais da distribuição". Incluir no pacote
    um `NOTICE` (ou seção do README/LICENSE) com o texto completo, e dizer
    aos apps que o repassem na tela de licenças (ou registrá-lo no
    `LicenseRegistry` do Flutter).
  - **en-us:** a licença pede que o aviso de copyright e o próprio aviso
    sejam preservados; já viajam intactos na string embutida, mas devem
    constar também no `NOTICE`.
  - es, fr e de-1996 (MIT): o aviso de copyright e a permissão "incluídos em
    todas as cópias" — entram no mesmo `NOTICE`.
