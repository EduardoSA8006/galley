# Pendências

Itens que ficaram de fora de propósito: não valiam o custo no momento, dependem de
outro subprojeto ou esperam algo externo. Cada um diz de onde veio e quando
retomar. Ao resolver um item, apague-o deste arquivo no mesmo commit.

## Dependem de upstream

- **Migrar `xml` 6.6.1 → 7.x:** a 7.2.0 (2026-12-04) traz os PRs
  mergeados em 2026-11-25: renggli/dart-xml#222 (decodificação linear de
  entidades, issue #221), #224 (parser de nomes, +10–30 % nos eventos) e
  #225 (normalização de espaço em atributos, §3.3.3); a 7.1.0 (2026-09-27)
  ainda não os tinha. Conferir os três no changelog ao migrar. A migração
  fica para depois da SP7b. Ao migrar: remover `LinearHtml5EntityMapping`
  (`lib/src/features/document/data/event_adapter.dart`, manter os testes de
  equivalência e de tempo), a normalização de CRLF do mesmo arquivo
  (dart-xml#220) e a nossa normalização de espaço em atributos (`&#10;`/`&#9;`
  viram espaço hoje; ajustar o `docdiff` na mesma migração), e ganhar o parser
  de nomes. Fica fora do SP6 (subprojeto próprio ou o próximo passe do SP3).
  Hoje a restrição `xml: ^6.5.0` custa 10 pontos do pub.dev ("Support
  up-to-date dependencies"), mas a 7.2.0 exige Dart ^3.14.0 e o Flutter
  estável usa Dart 3.13.4: a migração espera um Flutter estável com Dart
  ≥ 3.14.
- **Velocidade do `package:xml`:** o perfil (2026-11-25) mostra ~25 % do tempo
  em `substring`. Patches upstream (parser de nome com tabela ASCII, cache de
  nomes, bitmap no petitparser) dão +10–39 %, com teto ~1,5×. Um tokenizador
  próprio que guarde posições em vez de strings curtas chegaria a 5–10× o
  `parseEvents`. **Virou gargalo medido (2026-12-14):** o XML responde por
  ~65% das instruções da abertura do livro e ~43% do parse de cada
  documento. Prioridade para depois (esforço G, spec próprio): o leitor de
  documento e o `docdiff` dependem da árvore e dos eventos do `xml`, então a
  troca pede plano de compatibilidade e prova no corpus amplo. O `xml` 7.2.0
  não resolve: exige Dart 3.14 e, medido, o DOM ficou 18% pior.
  - **O que o tokenizador da abertura (spec de 2026-12-15, parte A) deve
    preservar do modo tolerante do container** (fix/opf-tolerante): hoje
    `container.xml`, OPF, NCX e nav recusados pelo `XmlDocument.parse`
    estrito são lidos de novo por `parseTolerantXml`
    (`lib/src/features/container/data/parsers/tolerant_xml.dart`), com
    `document.recovered` (warning) na linha do erro do estrito. A troca
    tem de manter:
    - o mesmo conjunto aceito pelo estrito (o diferencial do spec) e, só
      depois da falha dele, o tolerante, com o diagnóstico na mesma linha;
    - os reparos e a árvore recuperada (os testes de `tolerant_xml_test` e os
      grupos "XML malformado: modo tolerante" dos parsers): fechamento que
      fecha até o de mesmo nome (sem caixa, se preciso), fechamento sem
      abertura descartado, `leaves` (OPF: `item`, `itemref`, `reference`,
      `meta`, `link`; container: `rootfile`; NCX: `content`, `text`; nav:
      vazios do HTML) e `siblings` (`li` no nav), tag com valor sem aspas ou
      com `<` no valor, `<` solto no texto, comentário/CDATA/PI sem fim
      viram texto, elemento depois da raiz a reabre;
    - as regras de aceite: OPF recuperado exige raiz `package` com
      `manifest` e `spine` (senão `MissingPackageDocumentException`, com a
      mensagem do estrito); NCX e nav recuperados só valem com sumário não
      vazio (senão `ncx.invalid`/`nav.invalid` e `null`, e o nav cai no
      NCX); container recuperado só vale com rootfile (senão
      `container.xmlInvalid`);
    - o custo linear em entrada patológica. O fechamento acha o par por
      mapa de nome → posições na pilha (como o `_positions` da recuperação
      dos capítulos). No preparo, todo `<` ou abre uma unidade que a leitura
      consome inteira (tag canônica, fechamento, CDATA) ou vira `&lt;`;
      comentário, PI e doctype terminados saem. A leitura nunca falha nem
      volta a um trecho que o preparo tratou como conteúdo. A lógica é a
      mesma da `recovery.dart` dos capítulos, mas só a gramática de nomes e
      espaços é comum (`core/xml/xml_grammar.dart`, desde
      fix/recovery-quadratico). O resto não se reaproveita sem reestruturar:
      o container reescreve as tags na forma canônica e tira comentários e
      instruções; o dos capítulos só escapa `<`, apaga doctypes trocando-os
      por espaços (as linhas dos diagnósticos valem) e trata `<script>` e
      `<style>` como texto bruto. O tokenizador é o lugar de unificar.
    - **O tokenizador precisa passar no produto cruzado** de
      `tolerant_xml_test` (cada abertura: `<!--`, `<![CDATA[`, `<?x `,
      `<!DOCTYPE x [`, `<a b="`, `<a b='`, `</a`, dentro de cada trecho que
      o preparo pula: PI com alvo inválido, valor de tag que não fecha,
      comentário, CDATA) e no teste de razão `t(4n)/t(n) < 8`, no modo
      tolerante dele e no dos capítulos.
    Hoje o tolerante ainda monta o parser de eventos do `package:xml` (só
    quando o estrito falha); o tokenizador pode ganhar um modo tolerante
    próprio e apagar o `tolerant_xml.dart`. Ficou de fora desta correção: um
    diagnóstico por reparo (como `document.unclosedElement` nos capítulos;
    sai só o `document.recovered`), o `encryption.xml` (malformado continua
    ignorado com `encryption.invalid`) e a reescrita de tag não preserva as
    linhas dentro da tag (sem efeito hoje: a linha do diagnóstico vem do
    estrito).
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

## Esteira de lançamento

- **Pré-lançamentos automatizados** (`-dev`, `-beta.N`): não são objetivo da
  esteira (o gatilho é só `vX.Y.Z`). Retomar se um pré-lançamento passar a ser
  necessário.
- **Trocar o job `publish` pelo workflow oficial** `dart-lang/setup-dart/.github/workflows/publish.yml`
  caso ele passe a empacotar com o Flutter (hoje só cobre pacotes Dart; por isso
  o `release.yml` usa `setup-dart` + `flutter-action`).

## Benchmark

- **Resto da regressão de abertura dos livros sem capa declarada** (PR #12,
  aceita com `perf-regression-accepted` em 2026-12-08: `open-epub2-ncx`
  +32,3%, `open-notes-epub2` +46,7%). O pré-filtro em bytes tira a
  decodificação e o parse da página sem tag de imagem: −14,8% e −21,4% em
  instruções, −27,4% em `open-typography`, −21,9% em `shelf-300`
  (`read-info-epub2-ncx` −19,5%, `read-info-typography` −34,7%; checksums
  iguais, `--counter perf` contra a main em 2026-12-15). Fica a
  leitura da página (inflate + CRC, ~90 mil instruções em 1 KiB) e a
  varredura dos bytes. Para zerar: capa heurística só sob demanda
  (`readCover`/`readInfo` com `withCover`), que muda a semântica de
  `book.cover`/`readInfo().cover` (API pública), ou ler só o começo da
  página (depende do `readPrefix` do H1).
- **Expandir o benchmark a cada subprojeto** (pendência permanente): estilo,
  layout, render e recursos de leitura devem acrescentar suas métricas e
  comparações. O SP6 trouxe os `render/*`; a comparação com leitores que
  renderizam (e a compatibilidade visual com o Chromium) ainda não existe.
- **Abertura a frio de livros pequenos** (meta: < 0,85 ms dos
  concorrentes): o pré-filtro da capa e o mapeamento de entidades único baixaram o
  `bench_runner --adapter galley --measure open` (AOT, um
  processo por abertura, mediana de 200, máquina carregada) de 2,18 para
  1,95 ms no `hm/epub2-ncx` e de 2,36 para 2,10 ms no `hm/typography`; o
  `epub_plus` na mesma rodada dá 1,21 e 1,17 ms. Em instruções acima do
  processo vazio: Galley 6,4 → 5,4 M (EPUB 2) e 7,1 → 5,8 M (EPUB 3),
  `epub_plus` 3,7 M. Falta ~1,7×. O resto do custo frio é a montagem do
  parser combinador do `package:xml` (~2 M, B2: parser sem combinador) e a
  compilação de regex no primeiro uso (o `_latin1Declaration` do
  `decodeText` já virou leitura à mão no fix do windows-1252). Otimizar
  antes da 1.0.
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
- **`render/search-book` sem latência do salto:** desde a otimização
  (Unreleased) cada `goToSpine` da busca só sai depois que o anterior completa (antes o
  seguinte rebaixava o pedido a `background` e `target-during-first-search`
  dava 0 conforme a carga; degrau nas séries `target-*`). `max-target-wait`
  só vê pedidos que continuam `target`: falta uma métrica do `goToSpine`
  até completar (na sonda, saltos durante a primeira busca levaram ~1,3 s,
  provavelmente pelo `restyle` logo depois; não investigado).
- **Detalhe de `crashed` do `wide`** imprime o `location` do
  `WideLayoutInternalError` (caminho do documento dentro do EPUB) e a pilha
  no resumo e no log do CI. O corpus do `wide` é público (Project
  Gutenberg), então não vaza nada; rever se um corpus privado passar pelo
  mesmo caminho (Task 20).
- **`oversizedContent` do `wide` mistura corte com e sem perda** (baixa):
  dos 223 diagnósticos da rodada de 2026-12-17, 111 são partição sem perda
  (linha de tabela partida entre os itens, bloco `avoid` maior que a página)
  e 112 cortam texto. Separar no BMF (ex.: `wide/oversized-lossy`) ou passar
  os dois casos sem perda para `layout.contentLimited`, que já quer dizer
  "limitado sem corte".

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
  **Feito (Unreleased):** `CssToken` enxuto (sealed; 32/48/64 B conforme os
  campos, em vez de 80 B): pico de montar 1 MiB ~96 → ~77 MiB acima da base
  (AOT, `VmHWM`), 256 KiB ~28 → ~22 MiB; `parse-sheet-256kib` −14,8% em
  instruções. Falta o resto do plano abaixo e mais um achado: a `StyleSheet`
  montada retém ~15 MiB por MiB de CSS (listas `List.unmodifiable` vazias,
  `Declaration`/`CssLengthSpec` repetidas, `ancestorHashes` vazios), mais
  que o pico inteiro do `csslib`; medir com o perfil de alocação antes.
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
- **Contadores do CSS** (`counter()` e `counters()` são gerados desde a
  0.3.0; `style/domain/counters.dart`), o que falta: `counter-set` (não é
  lido); `counter(list-item)` e `counters(list-item, …)` (dão texto vazio: o
  marcador de lista tem contagem própria, no `box_builder`); `@counter-style`
  e os estilos sem desenho próprio, como `lower-greek` e
  `decimal-leading-zero` (saem em decimal).
  - `counter(x)` sem contador vale 0 e não o cria. A CSS Lists 3 (§4.7) manda
    criar; os navegadores divergem (`<div>` com `::before{content:counter(x)}`
    e dois `<p><b>` que incrementam: Firefox `1 2`, Chromium e Galley
    `1 1`). Rever se convergirem.
  - Texto literal longo em `content`, aplicado a muitos elementos, ainda gera
    texto na proporção CSS × elementos (74 KB → 160 M caracteres). O teto de
    1.000 vale para contadores, aspas e `attr()` repetido, não para o literal.
- Aspas iguais para todos os idiomas.
- `@page :first/:left/:right` ignorados.
- Aninhamento CSS sem suporte (0 % dos livros).
- `ex`/`ch` aproximados por 0,5 em, sem métricas da fonte.
- **px de caixa não escala com a fonte** (margens, recuos e bordas em px
  ficam iguais com o fator de fonte): decisão de produto; o spec fala só em
  tamanhos de fonte.
- **Índice da folha padrão com `@media`:** agora (Unreleased) o `RuleIndex` da
  folha padrão é montado uma vez por folha e serve de base ao de cada
  capítulo, mas só quando nenhuma regra dela tem condição. Uma folha padrão
  com `@media` (hoje não há) volta a ser indexada por capítulo; guardar um
  índice por resultado das condições se isso mudar.
- Folha padrão: regras universais com atributo ausente; `audio` sem
  controles; `span` com `float`/`position: absolute`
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

- **Layout de listas aninhadas quadrático na profundidade** (achado da
  otimização, Unreleased, J9): o laço do `FlowLayouter.step` custa 2,9 /
  9,7 / 29,4 / 124 G instruções para profundidades 750 / 1.500 / 3.000 / 6.000
  (fator 3–4 por dobra; parse, cascata e `boxes()` ficam lineares). O
  teste de `block_layout_test` que se dizia "marcadores em tempo linear"
  virou "1.000 listas aninhadas ... quadrático na profundidade
  (pendência)", com teto de 10 s que só pega pior que quadrático; a
  regressão antiga dos marcadores (descer a pilha a cada parágrafo, O(d²))
  fica escondida até o laço ser linear. Ao corrigir, voltar o teste para
  `expectScalesLinearly`. Cenário patológico (nenhum livro real passa de
  dezenas de níveis).

Decisões de escopo (spec do SP5):
- **Hifenização:** só pt, en-us, es, fr e de-1996, todos com licença
  permissiva (nenhum LPPL e nenhum idioma ficou de fora por licença). Outros
  idiomas ficam sem hifenização, com `layout.hyphenationUnavailable` uma vez
  por idioma. `en-gb` usa `en-us`; `de-1901` e `de-CH` usam `de-1996`.
  Acrescentar idiomas conforme os livros pedirem.
- **Padrões de hifenização plugáveis (obrigatório antes do 6º idioma):**
  hoje os cinco idiomas vão embutidos em todo app (~400 KB de código e
  dados, ~160 KB de padrões depois do deflate). Cada idioma novo aumenta o app de todo
  mundo. Desenho previsto: padrões fora do caminho padrão, ligados por
  import opcional (`package:galley/hyphenation.dart`, algo como
  `GalleyController(hyphenation: HyphenationPatterns.all)`) ou por um pacote
  por idioma. Uma opção de "desligar" não economiza bytes: se o código
  padrão referencia os padrões, o tree-shaking os mantém. É mudança
  incompatível (`hyphens: auto` deixa de hifenizar sem configurar), então
  pede aviso no CHANGELOG e caminho de migração. Medido em 2026-12-14:
  tornar todos opcionais poupa ~390 KB a quem não liga; só o alemão, ~270 KB.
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
- **`inline-block` mais alto que a página fora do caso partido**
  (fix/inline-block-alto, 2026-12-17): a linha do fluxo principal só com
  átomos e branco (poema, índice ou colunas do PG) é partida entre os itens
  dos átomos, sem teto de páginas de conteúdo (só o de 64 páginas seguidas
  só de fatias num vão dentro do átomo). Continuam recortados como último
  recurso, com `layout.oversizedContent`: o `inline-block` de parágrafo com
  texto visível ou ruby (teto de uma página, mesmo numa linha só de átomos)
  e a linha com texto, ruby ou `vertical-align` ao lado do átomo alto (o
  texto fica na linha de base, uma faixa que os cortes entre os itens não
  conhecem); o
  `inline-block` aninhado (em outro átomo, float ou legenda), ainda com teto
  de uma página (na célula, a linha só de átomos é partida desde a #133); e o
  item interno mais alto que a página (uma tabela dentro do átomo). Dentro do átomo partido, os cortes ignoram
  órfãs, viúvas e `break-*` internos (qualquer ponto entre itens serve).
  O item interno recortado (tabela, float ou `inline-block` aninhado mais
  alto que a página) relata `layout.oversizedContent` com a faixa da
  subárvore do átomo inteiro, então a conservação isenta qualquer falta no
  poema ou índice todo, não só no item (a revisão do #86 mediu 44 a 100
  trechos isentos à toa). Restringir à faixa do item foi tentado e
  revertido: o fuzz de estilos extremos (documentos 59, 268 e 885) mostrou
  faltas legítimas fora dela — a borda das caixas que contêm o item e texto
  de linha recortada —, que pedem diagnósticos separados (só caixa para os
  ancestrais cortados). Não é regressão (antes o átomo inteiro era cortado).
  Colunas lado a lado partidas dão página fora da ordem do documento na
  semântica, como a tabela paralela. Retomar se o `wide` (ou um livro)
  mostrar um desses casos.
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
  da janela (teto de 2.000 parágrafos e 256 páginas, desde o D1a; antes
  512/64; sai quando o foco passa de `k`), e o lado a lado guarda a vista
  anterior inteira: ler para trás custa ~1× ler para a frente em capítulos
  de até ~1.000 parágrafos e 1,5× com 4.000 (antes 6,4×); a sonda da
  otimização estimou 4,2× com 8.000 (antes 14,6×). Acima do teto continua
  quadrático (dividido por ~2.000 parágrafos), e todo salto longe dentro
  do capítulo refaz até ele. Correção de verdade: fluxo retomável a partir de um ponto salvo
  (pontos de retomada a cada N páginas, guardados no índice).
- **Abrir no meio de um capítulo pagina do começo até o alvo** (#111).
  Retomar a leitura, seguir uma âncora do sumário ou um resultado de busca num
  capítulo ainda não paginado mede todos os parágrafos anteriores ao alvo: 805
  medições no meio de 1.600 parágrafos, contra 7 no começo, com ou sem margem
  no `body`. Os pontos de retomada do item anterior não ajudam: na primeira
  abertura não há nenhum salvo. Saídas a estudar: guardar pontos de retomada
  entre sessões, por livro e configuração; ou mostrar uma página provisória a
  partir do alvo e trocá-la quando a paginação chegar, o que muda o corte das
  páginas.
- **Rolagem contínua: teto de 2000 parágrafos por capítulo**
  (`kScrollHoldMaxParagraphs`, Ruling T13). Até ele, o capítulo atual fica
  inteiro posto e as faixas são fatias dele (medições lineares). Acima, a
  paginação guarda só as faixas da janela; uma faixa pedida fora dela
  refaz o capítulo inteiro e guarda uma faixa de até 2.000 parágrafos e
  256 páginas em volta da pedida, pendendo ¾ para o sentido da rolagem (D2): rolar o
  capítulo todo custa ~3× o layout com 4.000 parágrafos (antes 123×) e
  cresce com N²/2.000 (8.000: ~6×). O sentido vem da pedida anterior no
  mesmo capítulo; um salto para trás seguido de rolagem para a frente
  começa com a faixa pendendo para trás. Correção de verdade: fluxo
  retomável no meio do capítulo.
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
- **Dimensões das imagens pelo prefixo:** o pipeline lê só os primeiros
  64 KiB (JPEG sem SOF neles: até 1 MiB) com `ZipArchive.readPrefix`, mas o
  `DecodedImageCache` ainda infla a imagem inteira para decodificar (é
  preciso), e o prefixo não confere o CRC (só a leitura inteira confere).
  Fontes ofuscadas e os outros caminhos (`resolveImageSizes` com
  `ResourceBytes`, usado pelos testes e benchmarks de layout) leem o
  recurso inteiro.
- **Imagem corrompida além do prefixo perde o `alt`:** antes, a leitura
  inteira falhava, a dimensão era `null` e o layout mostrava o `alt`. Agora
  a dimensão sai do cabeçalho; quando a decodificação falha, o
  `page_painter.dart` deixa o espaço vazio, sem o `alt`. Correção: pintar o
  `alt` (ou refazer o layout) quando a imagem falha de vez.

Texto e medidor:
- O medidor falso pode terminar linha em `「`/`（` e cortar um par
  substituto; não espelha placeholders na linha em `rtl` (o real espelha).
  `sup`/`sub` e ruby são montados sempre LTR e sem cache de medição.
- `strut` do CSS não é modelado; hash de estilo de 32 bits (o cache confere
  igualdade); `fontFeatures` sem valor; casos faltando nos testes de hash.
  A chave do cache por capítulo (`ChapterLayoutKey.styleHash`/`configHash`,
  hash de 32 bits do `StableHasher`) não confere igualdade: uma colisão
  reaproveita o layout errado. Na memória (4 entradas por capítulo) o risco
  é ~1e-9 por consulta com um hash bem misturado; a mistura por palavra
  anterior colidia de forma estrutural (bit 31 de duas palavras seguidas) e
  foi trocada pela do MurmurHash3 com `fmix32`. Avaliar comparar o estilo
  por igualdade na chave (guardar a lista de estilos ou uma referência
  canônica) ou usar hash de 64 bits; num cache em disco (fora do SP6),
  obrigatório.
- `nowrap` ainda quebra em CJK e depois de hífen; `capitalize` não trata
  pontuação acima de U+00C0; `text-transform` só expande o `ß` (→ `SS`);
  as outras expansões do SpecialCasing (`ﬁ`, `ŉ`, `ΐ`…) seguem o mapeamento
  simples.
- Testes faltando do parágrafo em linha (Task 5): `lang` do elemento
  prevalecendo sobre o do livro, `SourceMap.offsetOf` de um elemento e
  `vw`/`vh` em linha.
- Parágrafo em linha (Task 5): o espaço na borda de um trecho deslocado
  some (`a<sup> 2</sup>`; em `b<sup> </sup>c` sai `bc`, na tela e na fala); `vertical-align` de comprimento sem teto de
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
- `height` da tabela (que vale como mínimo) e `height` em `%` da linha
  ignorados.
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
  antes de ler só quando há digest do worker (`<crc32>-<tamanho>`, o caso
  do leitor); sem digest, depois de ler; diagnóstico de família redundante; faltam testes (loader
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
- `<br style="clear:…">` no fim de parágrafo não tem `PositionSpan` próprio,
  como todo `<br>` final; a posição cai no ponto visível seguinte.
- `_beyondFloatCap` percorre a subárvore de cada float acima do teto; com
  floats aninhados, cada um acima do teto, o custo é O(profundidade × n).
  Só acontece em casos extremos.
- Uma tabela com imagem larga numa célula calcula as colunas com a largura
  natural da imagem: a que cabe na página avança sobre as margens do livro só
  por causa da imagem, que fora de tabela encolheria para a coluna. Os
  vizinhos não mudam (#109). Mudar isso muda a largura das colunas.
- Uma tabela só avança sobre as margens do livro (#109) no fluxo principal e se
  não cobre nada: a que é float ou `inline-table`, ou está num float, num
  `inline-block`, ao lado de um float, num item de lista com marcador ou num
  bloco com borda ou fundo, fica na coluna, com as colunas reduzidas, e pode
  partir palavras. A de `table-layout: fixed` nunca avança: ela não olha o
  conteúdo.
- **`inline-block` com `width` ou `min-width` maior que a página** e imagem
  larga em cada parágrafo é medido inteiro numa unidade: 300 parágrafos dão
  300 medições (2 antes da correção das margens). Raro; levar a medição para
  as unidades do aquecimento, como nos outros átomos.
- **`inline-block` mais alto que a página dentro de uma célula** (#133): só é
  partido, com teto de 64 páginas como o float, quando o parágrafo inteiro é
  feito de `inline-block`, imagens, branco e `<br>`. Continuam cortados no pé,
  numa página só e com aviso: o de parágrafo com texto ou ruby, mesmo em outra
  linha (`oi<br/>` antes dele) ou só o do marcador `inside`; o que está num
  trecho com `vertical-align` de `super`, `sub` ou comprimento, ou no mesmo
  parágrafo de um `inline-table`; o próprio `inline-table`; e o que está em
  outro `inline-block`, em float, em tabela com float ou em legenda. O teto
  deles é conferido por pedaço de parágrafo: o que aparece é igual em qualquer
  pedaço, com duas exceções, que já eram assim e dão aviso: dois átomos altos
  lado a lado em parágrafo com texto; e o texto seguinte de um átomo com mais
  de 64 páginas posto num pedaço só, que se perde. Correção: teto por linha
  também neles, e abri-los.
- **`inline-block` mais alto que a página em parágrafo com texto em outra
  linha, no fluxo principal** (revisão da #133, defeito antigo): em
  `<p>oi<br/><inline-block alto></p>` a linha é partida, mas o teto do átomo é
  o de uma página, conferido por pedaço. As páginas mudam com o pedaço do
  paginador (600 palavras: 3 páginas com 100 caracteres, 15 com 700, 61 com
  6000) e o resto se perde, com aviso. Causa: `_partitionable` decide por
  linha e `_atomsOnly`, por parágrafo. Só com átomos no parágrafo, tudo aparece
  e nada muda com o pedaço.
- **Borda e `<hr>` direto numa célula partida** (fuzz e revisão da #127,
  defeito antigo): a partição só conhece as linhas de texto. Quando a linha de
  um bloco começa no topo da página, a borda e o padding de cima ficam acima
  dela; no pé, a borda de baixo passa da página; e um `<hr>` ali some inteiro.
  Nenhum texto se perde. Nas células abertas (float, tabela aninhada ou
  linha de `inline-block` altos, #127 e #133) as bordas vão com a linha. Correção: usar a mesma partição
  (`_CellFlow`) em toda célula partida, o que muda cortes de página em livros
  que hoje saem certos.
- **Página final só com fundo** (revisão da #127): numa célula aberta, com uma
  linha de texto mais alta que a página (letra de 38 px em página de 40 px),
  pode sobrar uma última página só com o resto do fundo, e ela depende da
  fatia do paginador. Nenhum texto se perde; não visto em páginas de 180 px ou
  mais.
- **A célula aberta é montada num passo só** (`_splitItems`, #127), fora do
  orçamento por quadro: 120 mil palavras numa célula dão um passo de 61 ms (12
  antes); 12 mil dão 14 ms, como antes. A maior célula do corpus tem 4.190
  letras.
- **Tabela cuja primeira linha não cabe no resto da página começa na
  seguinte**, mesmo quando a linha é mais alta que a página e será partida: a
  página anterior pode ficar quase vazia (`_TableSplit`, antigo, também com
  célula só de texto).
- **Cantos arredondados em cada corte de página:** o bloco partido mantém os
  raios em todas as partes; com `box-decoration-break: slice`, o padrão do
  CSS, só o começo e o fim seriam arredondados (`_sliceEntry` e `_boxPart`,
  antigo, em todo bloco).
- **Float ou tabela mais altos que a página dentro de uma legenda ou de um
  `inline-block`** ainda são um item só, recortado (`_flowTall` e
  `_flowTallLine`). A partição da #127 vale só para as células.
- **Região da tabela que vale ampliar** (`TableRegionItem`), limites:
  - no modo de páginas, a legenda mais alta que a página corre no fluxo, fora
    da tabela, e fica fora da região; na rolagem ela entra na região;
  - a tabela anônima (células soltas, sem elemento de tabela) não tem região:
    o nó dela é o do bloco em volta;
  - os alvos dependem das larguras: recontar depois das larguras em `%`
    (`.superpowers/release-0.3.0/alvos-tabela.md`).
- **Tabela sobre um float adiado no topo da página** (fuzz da #109, defeito
  antigo): um float alto atravessa a página, o seguinte é adiado, e a tabela
  do fluxo, cuja primeira linha também não coube, vai para o topo da mesma
  página e o cobre. Só apareceu em fuzz. Quando retomar: refazer a faixa da
  tabela depois do corte, em `_placeBlockFragment`.
- Bloco com `width` ou recuos grandes dentro de um float estreito pode passar
  da caixa do float: a coluna mínima de 4em vale para ele, e o texto de fora
  contorna só a caixa. Só apareceu em fuzz, com margens e padding que somam
  mais que a página.
- Margem e padding horizontais do `html` são ignorados: ele não vira caixa.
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

Ruby (defeitos do motor achados na vitrine, 2026-12-09; branch
`fix/motor-ruby-justificado`):
- **Espaço extra concentrado antes do ruby em CJK justificado.** Depois da
  correção do defeito 2 (base no lugar pintado), uma linha esticada com
  ruby pode pôr todo o espaço extra numa fronteira do placeholder (visto em
  "…我々を 捕", Noto Serif CJK JP, 19 px, `line-height: 2`), em vez de
  reparti-lo entre os ideogramas. Atribuído ao `TextLine::justify` do
  SkParagraph (placeholder não é cluster ideográfico). Isso **não foi
  confirmado** na fonte do Skia nem medido em números, só visto a olho no
  render. Retomar com uma medida (gaps entre caixas pintadas da linha) e,
  se for do Skia, decidir entre aceitar ou distribuir o espaço no Galley.
- **Ordem das caixas de placeholder em rtl/bidi (Flutter 3.47–3.49).** Sem
  o fix 62ca6919c3 do Skia ("Fix bidirectional placeholder layout"), as
  caixas de `getBoxesForPlaceholders` vêm na ordem visual por linha, não na
  do texto. Numa linha rtl/bidi esticada com 2+ placeholders, o x pintado
  pode então trocar com o do vizinho. Opções: subir o mínimo do Flutter
  para 3.50 ou casar a caixa ao placeholder por offset.
- **Linha com ruby muito mais alta que as outras (defeito 5).** O `_ruby`
  (`inline_paragraph.dart`) dá ao placeholder `height: base + anotação` e
  `baselineOffset: anotação + ascent da base`. Ele empilha a caixa de
  linha inteira da anotação (com o `line-height` numérico herdado: o `rt`
  só ganha `font-size: 50%` na folha padrão) sobre a caixa de linha
  inteira da base, que já tem o meio-entrelinha. Medido com o medidor
  real e Noto Serif CJK 19 px: em `line-height: 2`, a linha vai de 38 para
  57 px (+19, anotação de 19 px); em `normal`, de 27 para 41 px (+14).
  Pelo CSS Ruby e nos navegadores, a anotação pode ocupar o meio-entrelinha
  da base (9,5 px aqui) e a linha só cresce o que excede (uns 4,5 px
  aqui). Falta confirmar se o UA do Chromium dá `line-height: normal` ao
  `rt`. Adiado porque a correção muda a paginação de todo livro com ruby.

## SP6 — Render e API

Cada grupo diz o que ficou e o que fazer. Os itens vêm das revisões das
tasks 1–25 do SP6 (PR #9; os relatórios não são versionados, e cada item
aqui se explica sozinho).

**Decisões e escopo**
- **Compatibilidade visual com o Chromium** (spec pai §6 e §8) não entrou no
  SP6: fica para o subprojeto de benchmark seguinte.
- **Transição `curl`** (dobra de página) fica fora do pacote, por decisão; o
  app pode fornecer a sua pelo ponto de extensão de `transition`.
- **Cache de layout em disco** fora do SP6 (chamada 6 do spec). Se vier:
  chave de 64 bits e versão do motor (ver SP5, "Texto e medidor").
  Revisto em 2026-12-10 (#17): a parte "livro" da chave seria a
  `contentFingerprint`.
- **Itens `linear="no"` do spine** são lidos na ordem do spine, sem
  tratamento especial. Decidir com livro real (capítulos fora da ordem de
  leitura).
- **`container/domain/epub_book.dart` importa `data/`** (SP1, exceção
  `_domainComDataPermitido` no teste de camadas). Inverter por injeção ou
  mover a fachada para fora de `domain/`.

**Pintura e tema**
- `BoxDecorationItem` só existe para caixa com borda ou com fundo **no livro**
  (`StyledDocument.hasBackground`): o tema não cria nem tira caixa. Esse fundo
  entra no `layoutStyleHash`: num livro que o muda por `prefers-color-scheme`,
  trocar entre tema claro e escuro repagina.
- Posição salva com tema até a 0.2.5, numa página que começava com a sobra de
  uma linha de tabela (só fundo, borda ou espaço vazio): ela é a do começo da
  linha, cujo texto está na página anterior, então o livro pode abrir uma
  página antes. Não se perde texto. Medido: 7 de 85 páginas num livro sintético
  feito para isso, 0 de 294 em 2 livros reais. Sem conserto porque a posição
  salva não diz se a pessoa via o texto da linha ou só a sobra dela: avançar
  uma página erraria para quem parou no começo da linha.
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

**Geometria e ganchos do SP7** (`positionAt` e `rectsFor` estáveis desde a
7a; `PageOverlay` e `PageGeometry` seguem `@experimental`)
- `inline-block` aninhado: o trecho do texto interno e o da linha externa só
  se desempatam por área (o de menor área vence). Fica porque acerta o caso
  comum (o interno é o menor) e um desempate pela árvore exigiria guardar o
  aninhamento dos trechos na página, que hoje é plana.
- Faixas extras no `PageIndex` com HTML indentado: medir.
- `positionAt`/`rectsFor` na rolagem: a faixa pode ser mais estreita que a
  viewport, e um ponto fora dela dá `null`. Fica porque, entre faixas e nas
  margens, não há texto a apontar; só muda se um app precisar do ponto mais
  próximo.
- A geometria das vistas só translada: durante uma transição que gira ou
  escala a página, `positionAt` vale para a página parada (doc do método).
  Fica porque as transições do pacote só transladam e a seleção espera a
  página assentar; uma transição do app com escala precisaria registrar a
  matriz da página.
- Na rolagem sem a vista, a posição publicada é a âncora pedida (ex.:
  `(6,0,0)` de um `goToSpine`), que pode vir antes do primeiro trecho da faixa.
- Navegação: `ReaderChapter.tocEntry` é a entrada mais funda com o `path`
  do item, sem olhar o fragmento da posição; `goToTocEntry` com `path` fora
  do spine não faz nada nem diagnostica; `isRepaginating` do `goToTocEntry`
  só conta depois do `nodeOfId`; `_withBook` não confere se o livro mudou
  durante a espera.
- Conversor `DocumentPosition` ↔ EPUB CFI: a interoperabilidade já sai pelo
  TextQuote/Locator (#18); o conversor CFI continua **não agora**. Só se
  surgir leitor fora do Flutter que exija CFI (Kobo, Apple Books, KOReader).
  Possível sem perda, porque a posição é exata.

**Vistas (paginada e rolagem)**
- Paginada: solavanco quando o gesto completa com um pedido do app esperando
  layout ou com par incompleto do lado a lado (a vista anima de volta); uma
  vizinha que fica pronta
  no meio de um arraste resistido troca a resistência pelo progresso cheio;
  o arraste ainda reconstrói a vista paginada a cada evento de ponteiro
  (`_onDragUpdate` → `setState`; a virada animada e a rolagem já não
  reconstroem a árvore por quadro, E1 — o mesmo `AnimatedBuilder`, sobre um
  `ValueNotifier` do `_drag`, resolveria); um
  segundo `mount`
  durante o arraste descarta a página que saiu; doc de `_page` deslocado para
  `_backgroundOf`.
- Rolagem: rolagem rápida com a página atual de outro capítulo (posição vira
  `(capítulo, 0, 0)` até o alvo ficar pronto); custo do `_sync`; hit testing
  com faixa menor que a área; agendamento do próximo capítulo implícito. Só rolagem vertical para
  baixo.
- Imagens: a chegada de uma imagem invalida as vizinhas pré-gravadas; uma
  imagem 4096² ocupa sozinha o teto de 64 MB do cache; um timeout transitório
  do decodificador não tem limite de tentativas nem recuo. (Mudar a densidade
  de pixels já pede de novo as imagens das páginas montadas, também na
  rolagem.)
- Fontes: registros concorrentes do mesmo (família, digest) podem carregar
  duas vezes (faltam testes de digest nulo, duas famílias e digest que
  lança). O motor do Flutter não descarrega fontes: as de livros diferentes
  ficam registradas até o fim do processo (reabrir o mesmo livro não duplica
  mais, graças ao `FontLoadCache`).
- **Fonte trocada por EPUB forjado:** a família interna (pelo
  `contentFingerprint`) e o digest da fonte saem do CRC e do tamanho
  declarados no zip. Um livro que copie os de outro, com outra fonte dentro,
  usa a fonte do primeiro se os dois abrem no mesmo processo. Não é
  regressão: com o digest SHA-1, a família já era a mesma e o Flutter
  mantinha a primeira fonte. Correção: pôr na família algo que não dependa
  dos valores declarados.
- Imagens: o rótulo `'página'` no `catch` externo do pré-gravamento (Task 15)
  não diz de qual item veio o erro.
- Hifenizadores: um `build` que devolve `null` é pedido de novo a cada
  `lookup` (fora do raiz; não acontece em produção, `_buildInIsolate` nunca
  devolve `null`). O `lookup` não monta mais no raiz (Unreleased): uma chave sem
  preparo dá `null`, e o `HyphenationContext` do paginador guarda esse
  `null` para o livro inteiro e reporta `layout.hyphenationUnavailable` como
  se o idioma não tivesse padrões. Nenhum caminho de produção chega lá (o
  provedor prepara os idiomas do capítulo, lidos do próprio capítulo quando
  o `languages` do worker falha), mas um layout novo que use `pool.lookup`
  sem `ensure` sairia sem hifenizar até reabrir o livro; se aparecer um,
  distinguir "sem padrões" de "ainda não pronto" no contexto e refazer o
  capítulo quando a montagem chegar.
- Lógica duplicada entre `RenderGalleyPage` e `RenderGalleyScrollSliver`
  (camadas do SP7, `_report`, contexto efetivo, chegada de imagem, fundo do
  tema mostrado, também no `_backgroundOf` da paginada): extrair um auxiliar
  comum em `page/`.
- Ganchos de teste no código de produção da rolagem
  (`debugHideStripContent`, `debugPagesChanged`, `_debugHideContent` lido em
  `_takeJump`): trocar por uma costura injetável ou testar pelo `PageStore`
  falso.

**Agendador, sessão e controller**
- Trabalho do agendador que lança: a falha determinística repete a cada
  `changes`/`mount` (limitada), e o diagnóstico `reader.layoutFailed` sai sem
  stack trace. (A falha não fatal ao aplicar preferências/layout já tem teto
  de 3 tentativas com recuo e depois `ReaderFailed`.)
- Troca de tema atômica por vista (barreira na `PageStore`): as vizinhas que
  a barreira espera montam em fatias urgentes desde o E3 (otimização 0.2.3).
  Falta medir `render/theme-switch` (`jank`, `slice-overruns`, `until-*`)
  em máquina quieta: até 2–4 vizinhas montam no orçamento urgente durante a
  troca. A barreira ainda não tem prazo de recuo: se um builder falhar sempre
  ou uma paleta nunca completar, o tema da vista inteira fica congelado
  enquanto a página estiver montada. Próximo passo: soltar a barreira depois
  de N fatias ou na falha reportada pelo agendador.
- Trabalho urgente registrado antes do primeiro `focus` fica parado até
  haver alvo.
- A continuação depois do worker não confere `hasScheduledFrame`;
  `on Object` engole erros do medidor na calibração; `_wanted()` tem efeito
  colateral.
- Uma vizinha cujo capítulo espera o worker segura a fatia e atrasa a próxima
  virada. A página que sai, repintada depois da montagem seguinte, grava só o
  fundo. Uma troca de tema junto com mudança de métricas pode montar a página
  de saída com paleta antiga e contexto novo (raro).
- `MeasuredParagraph` do paginador não recebe `dispose` do lado do controller
  (o dono é o paginador). O caso I1 do teste usa 4 páginas (o brief pedia 6).
  Logo depois do `open` de outro livro ainda restam parágrafos medidos do
  anterior (3 no teste; liberação assíncrona), então a troca só confere
  `measurer.live == 0` depois do `dispose`. Teste da liberação de
  épocas com a fonte supervisionada real e com `liveEpochs` vazio logo depois
  de `recolor`.
- Área de conteúdo abaixo do mínimo útil (`kMinUsableContentExtent`, 48 px
  por lado) conta como "sem tamanho": não abre nem repagina, e a tela fica
  como está. Um layout com margens maiores que a tela fica pedido (o getter
  devolve o novo) mas não aplicado até a área voltar a ser útil; documentar
  na API, se um app tropeçar nisso.
- `kMaxLiveImageBytes` mede um roteiro em que o cache não despeja; o despejo
  agora tem teste de ponta a ponta (paginado, teto de 2 MiB), mas não na
  rolagem nem no lado a lado. Na rolagem há 118 parágrafos vivos contra o teto
  de 125 (94%): pouca folga. O fuzz só confere invariantes no fim, não por
  operação; acrescentar o invariante "nenhuma página da vista com
  `colorGeneration` diferente" a cada passo.
- Um `next()` que espera `_sessionCreated` pode cair no livro novo
  (`_withBook` não confere a identidade do livro): guardar o `_token` na
  chamada e comparar depois da espera.
- Falta teste de fluxo completo com linha partida na borda da página
  (Task 9); o `reading_modes_test` tem cópia local do predicado de trecho
  mostrado.
- Aquecimento da largura intrínseca (Task 16b): o multiconjunto de
  diagnósticos é o mesmo, a ordem pode mudar (Task 16b). Parágrafo gigante é
  uma unidade intrínseca única (previsto por `nextUnitChars`); desde a
  0.2.5 só tabelas são aquecidas; `break-before` num filho da raiz atrasa a
  página anterior; `_warmQuiet`/`_warmLimited` guardam estado compartilhado
  (seguro hoje).

**Worker (`ChapterSource`)**
- A primeira troca de `colorScheme` lê (infla) o livro inteiro no worker e
  bloqueia o alvo uma vez; a procura já varre os bytes sem decodificar, mas
  a inflação continua. Depois: pegar carona no `stats()` (marcar os
  documentos conferidos ao carregar e ler só os não conferidos); `@import` fora do manifest não está documentado no `restyle`;
  capítulo fora do LRU é reprocessado em `colors`/`summary`/`languages`/
  `nodeOfId`.
- O paginador conta o `mismatch` de época (nada some) mas não emite
  diagnóstico; `_reported` não é limpo no `recolor`.
- Calibração da estimativa (`estimate_job.dart`): `_apply()` agora só roda
  quando a fila esvazia (uma vez por abertura); sobra `_pending.contains` O(n²)
  (usar um `Set` auxiliar) e a última `_apply` continua O(blocos) no raiz.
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
    com custo menor e a mesma saída. Investigação da rodada de otimização: a
    junção quase não pesa; o custo real era o `_FlowMeasurer.prune`
    varrendo todas as células a cada página (25% das instruções com 8 mil
    linhas), agora amortizado (`table-large` −3,4%, checksum igual). Sobram
    a intrínseca medida e jogada fora (`_computeIntrinsic` mede cada célula
    duas vezes; reusar com `relayout`) e o checksum do benchmark refazendo
    a tabela (~40%). `spine-hm-tables` +2,8% tem a mesma
    causa, somada ao aquecimento.
  - `style/restyle-large-1mib`: +6,3% em instruções e +11% em tempo. Com
    tema saem 1.173 estilos em vez de 163, porque as cores da editora
    separam os índices. Compensado de sobra pelo hash por palavra do
    `StableHasher` (Unreleased: −12,9% em instruções com a mistura do
    MurmurHash3 e `fmix32`, abaixo do pré-SP6; com o índice da folha padrão
    e os tokens enxutos, `spine-hm-publisher-css` −24,0% e
    `full-large-1mib` −3,2%, contra a `main`, `--counter perf`);
    resolver só as cores custaria reestruturar o `styleFor` por ~4 M de
    instruções e não vale como item.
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

**Produto e readlivra**
- Ordem da migração do readlivra para o Galley (depois do SP7): só a tela de
  leitura primeiro (`epub_pro`/`flutter_html` onde ainda precisar) ou tudo de
  uma vez. Decidir antes de começar. A sessão de leitura segue a receita de
  tempo de leitura ativa (#19), em vez de um `ReadingSessionService` acoplado.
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
  independente do layout) e o app salva. Recomendação ao readlivra: gravar no
  `PositionSettled` e no `paused` do ciclo de vida, com `resumePosition` (não
  `position`, que é para exibir); `bookId` + `contentFingerprint` (hash do
  arquivo opcional) + JSON da posição + `progress` + `updatedAt`/`deviceId`;
  marcações do SP7 = par de posições + `contentFingerprint` + trecho de texto
  (revisto em 2026-12-10, #17: antes era `fileHash`). Para somar tempo de
  leitura junto, ver a receita "Active reading time" em `doc/en/reading.md`
  (#19).
- A impressão `galley-cf1` depende das regras do parser do manifesto (id duplicado fica com o primeiro, href sem resolução sai, fallback sem caixa): mudar essas regras muda a impressão e exige um formato novo (`galley-cf2`).

## SP7 — Recursos de leitura (7a)

Seleção, marcações, notas de rodapé e texto em ordem de leitura. Os itens vêm
dos relatórios e revisões das tasks da 7a (não versionados; cada item aqui
se explica sozinho). A 7b (busca e TTS) tem a seção própria logo depois.

**Decisões e escopo**
- **Toque na borda no meio da virada:** acumula a partir do destino (decisão
  do usuário, padrão de mercado). Débitos: (1) na virada para a frente, o
  passo seguinte termina a virada em curso de uma vez antes de animar a
  próxima, então a página salta no meio da animação; toques somados antes de
  a sessão virar (2→4) trocam sem animar; (2) segurar o dedo na borda
  durante a virada e soltar também avança; (3) lado a lado em RTL sem teste
  próprio. **[U] 2026-12-03:** com seleção ativa, o toque na borda no meio
  da virada só limpa a seleção e assenta, sem acumular (coerente com o
  §8.4).
- **Destaque por baixo de um fundo de caixa:** fundos de caixa
  (`BoxDecorationItem`) continuam no `Picture` e cobrem um destaque pintado
  por baixo do texto (texto em caixa sombreada). Uma caixa opaca na cor da
  página sai do `Picture` (o fundo da página já foi pintado fora dele), mas
  só quando nenhum fundo já gravado na página a intersecta, para preservar
  caixas aninhadas; nos outros casos o destaque fica coberto. Raro: um fundo
  na cor da página por cima de uma imagem deixaria a imagem aparecer. Se
  incomodar, pintar os destaques de baixo dentro do `Picture`, entre o fundo
  da caixa e o texto.
- **Seleção e marcação por leitor de tela:** fora da 7a. O Flutter não tem
  um caminho bom para seleção num `RenderObject` próprio sem
  `SemanticsConfiguration.textSelection` com campo editável. Os links e as
  chamadas de nota já são nós de semântica.
- **Nota referida só de outro arquivo fica no fluxo:** a convenção de nota
  de rodapé é o mesmo documento, e decidir entre arquivos exigiria uma
  passagem do livro inteiro antes da primeira página. Ela continua abrindo
  no popup pelo toque.
- **Classificação de notas no toque:** a heurística roda no worker só
  quando o leitor toca a chamada. Latência do toque ao fragmento pintado,
  abaixo do limite de 100 ms nos dois casos:
  - `render/note-open` (nota no mesmo capítulo, já retido no worker): 53
    a 54 ms a frio; o p50 de 66,5 ms retoca a mesma chamada, que sai do
    cache de fragmentos da sessão, então mede cache + layout + quadros, não
    o worker;
  - `render/note-open-other-file` (notas de fim num arquivo de ~250 KiB
    fora da janela de leitura, cada toque numa chamada diferente, cada um
    indo ao worker): 91 ms a frio (lê e casa o arquivo); p50 de 65,8 ms nas
    seguintes, porque o worker guarda o último arquivo de notas (sem esse
    cache, 82,6 ms: o arquivo inteiro era relido e recasado a cada toque).
  O número é quantizado pelo vsync (de 2 a 5 quadros de ~16,7 ms) e não
  distingue ganhos menores que um quadro. O fragmento ainda leva o
  `DocumentTree` e o `StyledDocument` do arquivo de notas inteiro ao raiz
  (o desenho de cópia herdado do SP5/SP6). Sem cancelamento real no
  worker: um pedido de nota por vez, e o último toque vence.
- **Papéis `noteRef` do `ReadingText` aproximados (fechado na 7b):** o
  papel vem da chamada semântica ou do texto curto em sobrescrito. A 7b
  decidiu (coordenador) usar a classificação do popup para o TTS e a busca:
  links de volta nunca são lidos e as notas EPUB 2 são puladas. O que sobra
  está em "SP7 — Busca e TTS (7b)".
- **Calibração da heurística de notas** (Task 8,
  `benchmark/tool/calibrate_notes.dart`, só agregados):
  - corpus privado: 14 livros (11 EPUB 3, 3 EPUB 2), 0 chamadas positivas,
    0 `sup` e 0 marcas de nota, 33 links internos com fragmento, 17
    negativos; não há o que calibrar;
  - corpus público (cache do `wide`, 300 livros do Gutenberg, nada baixado):
    0 positivos semânticos; com o gabarito de apoio (`--proxy`: texto curto,
    sobrescrito e link de volta), 1.938 positivos e 2.530 negativos (alvo em
    título ou `nav`); precisão de 100% em toda a grade; revocação de 94,9%
    (alvo ≤ 800), 98,9% (≤ 1.500) e 99,6% (≤ 3.000), igual para chamada de
    3, 4 ou 5 caracteres; `class` com "note" não mudou nada;
  - valores: `kNoteMaxTargetChars = 3000` (calibrado) e
    `kNoteMaxRefChars = 4` (a grade não distingue 3, 4 e 5; 3 rejeitaria
    "[12]");
  - ressalva: o gabarito de apoio usa os sinais da própria regra, e os
    negativos saem pela estrutura, então só o limiar do alvo é de fato
    medido e a precisão de 100% pouco informa (um link comum com alvo de
    1.500 a 3.000 caracteres não é medido). Recalibrar com um corpus que
    tenha notas EPUB 2 marcadas à mão.

**Desempenho e tamanho**
- **Regressões do gate de instruções da 7a** (Task 19, contra a `main`
  `e427fee`): 12 `layout/*` acima de 0,5%. O pior é `layout/table-large`
  com +1,53%; depois `spine-hm-tables` +1,25%, `spine-hm-cjk` +0,84%,
  `spine-hm-images` +0,81%, `spine-hm-epub2-ncx` +0,71%,
  `fragment-many-breaks` +0,69%, `spine-hm-typography` +0,66%,
  `spine-hm-fonts-idpf` +0,61%, `spine-hm-rtl-bidi` +0,61%,
  `spine-hm-fonts-adobe` +0,59%, `spine-hm-publisher-css` +0,57% e
  `steps-4ms` +0,50% (`chapter-large-256kib` +0,498%, no limite). Causa
  provável: o `SourceMap` guardado na página, com um `ParagraphSource` por
  parágrafo e a lista `sources` paralela (`0661a52`); o `78c5d60` recuperou
  de 0,03 a 0,17 ponto percentual. No `spine-hm-tables`, cerca de 0,8 ponto
  percentual vem do `FakeTextMeasurer` (`265fe68`), que não existe na
  produção. Vai para a **rodada de otimização pós-SP7** já definida pelo
  usuário: compartilhar ou memoizar o `ParagraphSource` por (mapa, delta,
  hífen), ou guardar em listas paralelas de inteiros, sem mudar a saída. No
  tempo (A/B), nenhum IC inteiro acima de +5%. **Atualização (0.2.3):** o
  custo por unidade UTF-16 (`_TextSink.source`/`unit`) foi cortado com cache
  do trecho extensível e estilo checado uma vez por trecho (`chapter-large`
  −5,3%, `fragment-many-breaks` −4,9%, `spine-hm-typography` −2,6%,
  `table-large` −0,5%, checksums iguais); o que sobra é o `ParagraphSource`
  por parágrafo e o `toSourceMap`.
- **Custo da leitura no worker** (Tasks 6, 9 e 19): a abertura do worker
  custa +3,6% a +4,1% em instruções (`linkPass` + `ReadingText`,
  `reading/worker-open-hm` contra `-base`). O `restyle` que refaz o texto
  custaria +12,6%; conferindo e reaproveitando o texto quando a estrutura
  não muda, fica em +1,6% (`-reuse`). `reading/text-build-large`: ~33 ms
  nativos por ciclo para 1 MiB. A Task 7 (notas fora do fluxo) mediu ≈ 0
  (+0,055% em `spine-hm-tables`, +0,012% em `spine-hm-typography`).
- **Memória do `SourceMap`** (Task 2): tetos `kMaxWindowSourceMapBytes =
  11.029` (medido 8.823 no paginado, 200 páginas) e
  `kMaxSpreadWindowSourceMapBytes = 11.539` (medido 9.231 no lado a lado).
  Esses tetos contam só os arranjos tipados (`retainedBytes`, ~19× menos
  que o real). A rolagem tem teto próprio com bytes estimados (mapa + 300
  B, `ParagraphSource` + vaga 56 B, vagas das listas `sources`):
  `kMaxScrollSourceBytes` = 1.936.495 (medido 1.549.196 com 2 capítulos
  presos de 1.990 parágrafos; 733.500 na faixa de um capítulo de 4.000).
  Compactar o `SourceMap` (um `Int32List` de passo fixo) pouparia ≤ 0,9
  MiB no pior caso, com risco no `offsetOf`: descartado até a memória
  nativa dos parágrafos ser medida e os mapas pesarem.
- **RSS** (Tasks 9 e 19, `render/rss`, xvfb): +7,8 MiB depois de abrir e
  +25,4 MiB depois das 100 viradas (máximo +18,6 MiB); a Task 9 viu +14 MiB
  depois de abrir, sob carga. Causa provável: os caches novos
  (`ReadingCache`, links, geometria em cache). Confirmar com mais
  execuções numa máquina quieta antes de agir; se se confirmar, baixar o
  limite do `ReadingCache`.
- **Seleção** (`render/selection-drag`): consulta (`positionAt` +
  `rectsFor`) p50 de 0,04 a 0,05 ms, `select` p50 0,03 ms, build p50
  0,25 ms e raster p50 0,55 ms (por software): ~0,9 ms por quadro, dentro
  da meta de 1 ms, mas a soma de medianas de grandezas diferentes é só
  indicativa.
- **`textFailures` do `wide` como gate** (proposta da Task 19): é da mesma
  natureza de `conservationViolations` (invariante entre `ReadingText` e
  páginas, bug do Galley e não do livro). Proposta: `exitCode` 1 também com
  `textFailures > 0`, depois de uma corrida do `wide` com os 300 livros
  mostrando 0.
- **Ordem de leitura com float, nota lateral e tabela paralela** (baixa):
  nota lateral em float, capitular e tabela paralela partida dão página fora
  da ordem do documento na semântica (51 capítulos; o 43869
  concentra 29). Investigar depois do sobrescrito; decidir se a nota lateral
  é lida no ponto de ancoragem.
- **Marcas bidi no `textConserved`** (baixa): U+200E/U+200F no
  `ReadingText` e não nas páginas contam como divergência (2 falsos
  positivos no `wide`, 74846 e 41827). Tirá-las na normalização.
- **Testes sensíveis a tempo sob carga (resto):** os tetos que falhavam a
  load ~40 passaram para `test/support/time_guard.dart` (razão entre dois
  tamanhos, `big / small = 8`, no melhor de 3; ou teto absoluto no melhor
  de 3 onde a razão oscila com o GC, como nas entradas patológicas do
  `css_syntax`). Ficaram com teto absoluto numa execução só, folgados e sem
  falha observada: `parse_strict` "160k atributos" (10 s), os de 1–2 s e
  20 s do `recovery_test`, `table_layout` "grade grande" (5 s),
  `head_test` e `document_queries_test`. Migrar para o helper se algum
  oscilar. A razão só reprova um termo quadrático que, no tamanho grande,
  passe de ~2× o custo linear (~3× nos de xmlns, com folga 3 pelo GC; ~1×
  nas marcações, com folga 4: ordenação n log n e cache dão 14–26× ao
  linear sob carga). Os tamanhos ficam grandes o bastante para t(pequeno)
  não sumir sob o piso (100 ms; 20 ms na capa e nas marcações).
- Repetições de `document/parse-spine-hm-notes-epub2` e
  `style/spine-hm-notes-epub2` copiadas de `notes` (320 e 117); medidas em
  23 ms e 30 ms, dentro da faixa de 10 a 50 ms. Para aproximar dos ~30 ms
  das demais: `document` 410 e `layout` 140 (muda o checksum).

**Minors adiados** (um por linha, com o efeito)
- T1: `_release` supõe `session.turn` síncrono (um pedido pendente somaria
  `pos` duas vezes); zerar `pos` sempre ou pedir num `turn` só.
- T1: `_release` com ~115 linhas e cinco ramos; extrair a decisão "base +
  virada + delta" numa função pura.
- T1: faltam testes do arraste solto sem velocidade com p < 0,5, do
  `_onPointerCancel` e do arremesso contrário que resiste sem snapshot.
- T2: seleção através de uma quebra com hífen automático não pinta o `-`
  (anterior à 7a; só recuar quando `hi < b`).
- T2: `PageContent` não confere `sources.length == paragraphs.length`
  (falta um `assert`).
- T2: `(br, 1)` de um capítulo indexado mas descarregado é publicado sem
  normalizar até o capítulo carregar.
- T2: parâmetros posicionais opcionais do `indexOf` local
  (`block_layout.dart`) sem nome.
- T2: a parte do marcador na semântica é `'1. '` (com o espaço).
- T3: `final inside` local esconde o parâmetro `inside` em `_spanAt`.
- T3: o caminho sem mapa (`_spanOfOffset`, `source == null` em
  `wordRangeAtPoint`) e o trecho de texto sem parágrafo não têm teste.
- T3: toque no `-` desenhado de uma linha remontada com `hyphens: manual`
  dá uma "palavra" só com o hífen invisível.
- T4: o teste de ordem na rolagem não confere que o `Picture` fica por cima
  da camada de baixo; doc longa em `page_painter.dart`.
- T5: `_isLinkMarker` tira qualquer link numérico do início da nota, mesmo
  com `callId` conhecido e alvo que não é a chamada.
- T5: `extractNote` recebe um só `callId`; um link de volta para o `id` do
  `sup` (não do `a`) não é reconhecido na extração.
- T5: `_blocksOf` deixa fora um filho em linha solto entre blocos (ex.:
  `<img/>`).
- T5: `notes.dart` grande (separar estrutura, extração e classificação);
  `ChapterLinks.hiddenNotes` é um `Int32List` mutável exposto.
- T5: faltam testes do aside com 30 blocos, do texto só do aside e de
  `noteUnresolved` com extração vazia.
- T6: o texto curto da chamada usa `textContentOf` cru (inclui
  `display: none`), e o `callIsSuperscript` não; o "há texto" no `sup`
  também não pula oculto aninhado.
- T6: `_isSeparator` deduz o separador pela forma; o `ReadingText` é
  construído duas vezes (a primeira só para `_roles`).
- T6: faltam testes de `svg`/`image`, `visibility: visible` dentro de
  `hidden` e `offsetOf` em região oculta.
- T7: o `_fallback` de último recurso do `restyle` não esconde as notas.
- T7: ordem crescente de `hiddenNodes` sem `assert`; `hiddenSets[set]!`
  depende de `_withHiddenVariants` sem comentário.
- T8: a regra de decisão está duplicada em `calibrate_notes.dart` (expor
  `heuristicMatch` em `NoteSignals`).
- T8: livro que falha no meio deixa contagens parciais, e `calibrate()` não
  conta `failed`.
- T8: `--public` sem valor cai no corpus privado em silêncio (sair com 2).
- T8: o teste sem tag `slow` faz `dart run` em subprocesso;
  `kNoteMaxTargetChars ~/ 7 + 10` obscuro em `notes_test.dart`.
- T9: o atalho de `reading()` ignora um `restyle` ainda na fila (só
  documentar).
- T9: alvo inexistente entre arquivos com chamada semântica dá
  `linkTargetMissing`, e o `linkPass` dá `noteUnresolved`; alinhar.
- T9: o teste "restyle que muda display" não passa pelo `sameReadingStyle`
  (chamar `chapter(0)` antes).
- T9: `_enterText` não limita as faixas a `length`;
  `NoteFragment.input.summary` é o do capítulo inteiro.
- T10: `debugGeometryBuilds` é campo público mutável (getter
  `@visibleForTesting`).
- T10: `VisiblePage.end` numa página de geração anterior é o fim do
  capítulo; documentar.
- T10: `wordAt` não passa pelo cache de geometria.
- T10: faltam testes de restyle só de cor reaproveitando a geometria, troca
  paginado ↔ rolagem sem desmontar e `ReadingCache` descartado no `close`.
- T10: offset além do texto de um nó visível é canonicalizado sem
  diagnóstico.
- T11: a cobertura de desigualdade muda um campo só por tipo.
- T12: trocar a lista de marcações com `peek` nulo (logo depois de um
  restyle de métricas) faz as marcações do capítulo piscarem.
- T12: qualquer `arrived` com marcações repinta todas as páginas visíveis,
  mesmo de capítulo fora da tela.
- T12: `crossing` roda duas vezes por pintura (baixo e cima).
- T13: a seleção não é reajustada quando chega um `ReadingText` novo.
- T13: `engine.selectionColor` notifica durante o `build`.
- T13: falta teste de troca de tema na sobrevivência da seleção.
- T14: a virada pela borda pode sair do capítulo com
  `pagesLeftInChapter == null` (última página de um capítulo ainda não
  indexado por inteiro): a página vai ao capítulo seguinte, contra o §8.3;
  a ponta da seleção fica certa.
- T14: o tempo da borda conta durante a animação da virada: a virada
  seguinte pode vir menos de 500 ms depois de a página assentar (não armar
  o timer com a vista em movimento).
- T14: tocar a alça sem arrastar faz `isAdjusting` piscar (o menu do app
  pisca); entrar em ajuste só no primeiro movimento.
- T14: `ContentTaps.handle` engole exceções sem relatar em debug (um erro
  de programação num estágio passa em silêncio).
- T14: o roteador de toques é montado em dois lugares (paginada e
  rolagem): um estágio novo precisa entrar nos dois.
- T14: o ticker da autorrolagem segue por quadro com a ponta presa (custo
  desprezível; poderia parar até o dedo sair da zona).
- T14: faltam testes do long-press com texto fora do cache, da contagem de
  eventos na autorrolagem, da autorrolagem para cima e da borda em RTL.
- T15: `_noteInFlight` sem prazo próprio (depende de o worker falhar os
  pedidos ao morrer); comentar.
- T15: link só com imagem e sem `alt` não vira nó de semântica;
  `linkTargetMissing` do raiz sai sem `location`.
- T15: qualquer chegada de texto pede `markNeedsSemanticsUpdate` em todas as
  páginas.
- T15: `NoteTapped` depois de uma troca de estilo sai com fragmento fora do
  cache (o `GalleyNoteView` pede de novo).
- T15: o estágio de links e notas de `reader_session.dart` cabe num
  `reader_links.dart` próprio.
- T15: faltam testes de `beginReconfigure` liberando épocas, de alvo fora
  do spine e de falha do worker.
- T16: `Clip.hardEdge` no retângulo das linhas da nota pode cortar glifos
  pendentes (itálico, acentos altos).
- T16: um paginador e um `FontRegistry` por nota e por largura; largura
  animada refaz o layout a cada quadro.
- T16: diagnósticos do layout da nota saem com `spine[0]`.
- T16: `_withoutPageMargins` sem `summary` percorre o documento no raiz.
- T17: faltam testes negativos de duplicação e de deslocamento na
  conservação.
- T17: `ẞ` (U+1E9E) e `İ` com `text-transform` dão falso positivo na
  conservação.
- T17: o parâmetro `tree` de `textConserved` não é usado.
- T17: `linkPass` roda duas vezes por capítulo no `wide`.
- T17: a invariante de geometria do fuzz confere menos de 20 caracteres
  por documento.
- T17: `_corpusRoot` e `_books` duplicam `conservation_corpus_test.dart`
  (extrair para `test/support`).
- T17: `_readingSide` supõe `text.roles` em ordem de início.
- T17: a ordem entre páginas pode dar falso positivo com float adiado para
  a página seguinte (hipótese).
- T18 (exemplo): `_closeNote` usa `maybePop` (fecha a rota do topo);
  trocar de controller com a folha aberta não a fecha.
- T18 (exemplo): o SnackBar do link externo aparece sob a barreira da
  nota; o menu de seleção tem largura fixa e pode estourar com fonte
  grande.
- T18 (exemplo): sem testes de Copiar, `isAdjusting`, "Ir para a nota",
  nota dentro da nota e links; o teste da nota varre a tela em 2D.
- T18 (exemplo): `HighlightSheet` mora em `reader_page.dart`; com `ids`
  obsoletos a folha fica vazia sem fechar.
- T19: `render/note-open` só falha por timeout de 3 min se a chamada sair
  da primeira linha (dar uma mensagem e um limite menor).
- T19: ordem dos imports em `render_benches.dart`.
- T20: `_failure(c, 400, 576)` em `notas.xhtml` repete o laço de
  conservação.
- Fuzz (correção): `NodeRangeIndex` sem teste unitário próprio; a
  varredura de `_wide` continua linear.
- Fuzz (correção): `chapter()` (parse e cascata) e as conferências ficaram
  fora de qualquer guarda de tempo.
- Fuzz (correção): o filtro por prefixo do motivo descarta as linhas de
  continuação de um `HARD` com quebra de linha.
- Imports fora da ordem alfabética (T10, T11); `directives_ordering` não
  está ativo.

## SP7 — Busca e TTS (7b)

Busca no livro, frases para leitura em voz alta (TTS), destaque do resultado
e da frase falada. Os itens vêm dos relatórios e revisões das tasks da 7b
(não versionados; cada item aqui se explica sozinho). `textFailures` e o
`runner_test` continuam como propostas da 7a: o spec da 7b não os pede.

**Decisões e escopo**
- **[U 2026-12-03] Partida na palavra e cores no `ReaderTheme`:** a primeira
  frase de `sentencesFrom` começa no início da palavra da posição (em CJK, no
  próprio caractere), e as cores do resultado e da frase falada são
  `ReaderTheme.searchHighlight`/`speechHighlight`, derivadas do tema quando
  nulas; trocá-las só repinta as camadas.
- **Links de volta e notas EPUB 2 (coordenador):** links de volta nunca são
  lidos, e as notas EPUB 2 são puladas pela classificação do popup.
- **Decisões do plano:**
  - ligaduras casam com qualquer opção de busca;
  - o cache de texto não sofre inundação (a busca não expulsa o que a
    leitura precisa) e é preservado no `restyle`;
  - a busca vai à frente das estatísticas na fila do worker;
  - o `token` é conferido pela supervisão (desvio do texto do spec; registrar
    no PR);
  - as abreviações da segmentação em frases são a união de todos os idiomas,
    sem escolher por idioma;
  - `lang=""` vale o idioma do livro;
  - `results` tem buffer (assinatura única);
  - livro fechado no meio da busca (revisão final): `results` fecha **sem**
    erro e o `BookClosedException` vai só para `done`; uma falha do worker
    ou do leitor continua chegando aos dois.
- **Requisitos acrescentados pelo plano (M16):** `SearchProgress.found`,
  `skipRubyAnnotations`, `ChapterTiming.queueMicros`/`priority`,
  `GALLEY_SEARCH_BOOK` (benchmark), `BookClosedException` em `done` quando o
  livro fecha e `searchHits` ordenados.

**Pendências novas**
- **Chamada só heurística, sem sobrescrito, é lida:** o TTS pula a chamada
  semântica ou a que a classificação do popup reconhece; uma chamada
  reconhecida só pela heurística e sem sobrescrito continua lida.
- **Notas EPUB 2:** antes de o `stats()` passar pelo capítulo das chamadas,
  um arquivo de notas EPUB 2 é lido pelo TTS. Uma nota com id no próprio ↩
  final perde o `noteBody`, e uma chamada no começo de bloco sem texto antes
  ainda pode dar `noteBody` ao parágrafo do capítulo (heurística do link de
  volta entre arquivos).
- **A busca não atravessa uma chamada de nota (M7):** `rio¹ secou` não casa
  com `rio secou`. Não aplicado: o spec não pede, e o número da chamada
  deixaria de ser encontrável.
- **Acentos ignorados e ordem canônica:** com `matchDiacritics`, várias
  marcas sobre a mesma letra em outra ordem canônica não casam (sem
  reordenação). Na dobra, 44 símbolos matemáticos com U+0338 (≠) perdem o
  corte em NFD com acentos ignorados. `isCombiningMark` inclui marcas
  hebraicas, árabes e de kana que a tabela pode não remover: o casamento
  imediatamente antes delas é rejeitado.
- **Destaque por baixo de um fundo de caixa (M17):** o resultado e a frase
  falada ficam cobertos por um fundo de caixa, como na 7a (ver "Destaque por
  baixo de um fundo de caixa"). Pintar por cima tingiria os glifos.
- **`limit = maxResults + 1` fixo (M11):** cada capítulo pede até 1.001
  trechos mesmo quando falta 1, pois os pedidos vão para a fila todos de uma
  vez. Pedir um por vez custaria uma ida e volta por capítulo. O custo só
  aparece quando o teto é atingido.
- **Queda não fatal do worker durante a busca:** o capítulo em curso volta
  vazio e a busca perde resultados em silêncio; repetir arrisca a segunda
  queda. Já documentado no dartdoc de `GalleySearch` e `SearchSummary`.
  Opções: reenviar uma vez o pedido perdido quando a queda veio de outro
  pedido, ou marcar o resumo (`incomplete`, muda a API: decisão do
  usuário).
- **`SentenceReader` e capítulo que não carrega:** a falha sai no `next()` e
  se repete no mesmo capítulo (já documentado no `next()`). A exceção pode
  não dizer qual spine falhou. Alternativa mais coerente com "capítulo sem
  frase é pulado": pular o capítulo com um diagnóstico.
- **`isInView` errado durante a repaginação:** a página da geração antiga
  cobre até o fim do capítulo, então um `showSpoken` nessa janela não
  acompanha; a frase seguinte corrige.
- **Chamadas entre arquivos somem depois de uma queda não fatal:** o
  worker novo começa com `_incoming`, `_callsFrom` e `_rootReadings`
  vazios, e ninguém refaz a passada `stats()` (`_collectCalls` roda uma
  vez por capítulo, só nela). Até reabrir o livro, o TTS volta a ler os
  corpos de nota EPUB 2 de outro arquivo e os links de volta numéricos sem
  sobrescrito. Correção: pedir de novo as estatísticas (ou só a coleta de
  chamadas) depois de `_onDeath` → `running`, ou recolher as chamadas sob
  demanda no primeiro `reading()` de um arquivo-alvo.
- **`incomingVersion` velho remonta o texto uma vez (EPUB 2 com notas no
  fim):** qualquer link entre arquivos sobe a versão do alvo (inclusive os
  de volta, que `_isCallBackTo` descarta depois). O texto refeito já fica
  no cache (as cargas seguintes não remontam), mas a primeira carga depois
  do `stats()` ainda monta de novo e manda uma cópia ao raiz. Correção:
  subir a versão só para link candidato a chamada.
- **`reading` em `background` atrás da busca:** o `chapter` em
  `background` (layout ocioso) já entra à frente dos `SearchRequest`,
  `QuoteRequest` e `StatsRequest` na fila (Unreleased), mas o
  `ReadingRequest` em `background` (texto do TTS fora do cache) continua
  indo para o fim, atrás da busca e das estatísticas inteiras. Ficou de fora para manter a mudança mínima; o I2 não mexeu
  no `_submit` (o conjunto de citações é resolvido no envio, no `_pump`).
- **`_restamp` passa do teto do cache:** um `StyledDocument` novo maior
  sobe `_textBytes` sem tirar normalizados; o cache passa um pouco do teto
  até a próxima inserção.
- **Bloco único enorme montado no raiz numa chamada:** resolvido para
  `<pre>` e `<p>` com `<br/>` (G8): passado o orçamento, o
  `SpeechView.of` para na primeira quebra de linha, e um `next()` varre
  ~65,6 mil unidades em vez do bloco inteiro (748.889 num bloco de 20.000
  linhas). **Fica de fora:** um `<p>` gigante sem `br` segue inteiro numa
  vista; dá para cortar num terminador forte depois do orçamento, mas o
  `nextSentence` precisaria confirmar que a frase quebra ali (abreviações,
  fechamentos), e o caso é raro.
  Efeito colateral aceito: depois da última frase de uma vista cortada, `SpeechScanner.offset` (e o `next` de `sentenceFrom`) aponta para o `\n` do corte, não para o primeiro branco da corrida; a frase seguinte sai igual e nenhum código de produção lê `offset`.
- **`speechStartOffset` em palavra com apóstrofo ou hífen:** para em
  apóstrofo e hífen internos (`d'água`, `guarda-chuva`), e a primeira frase
  começa no meio da palavra composta. Segue a regra "letras e dígitos".
- **`closed.then` por leitor de frases:** cada `SentenceReader` deixa uma
  closure viva até o livro fechar (depois do `dispose` sobra só o objeto
  pequeno). Apertar play muitas vezes no mesmo livro as acumula.
- **`SearchHit` sem `href`:** o resultado guarda `spineIndex` e posições,
  não o `href` do capítulo. O `showSearchHit` não precisa dele, mas quem
  for persistir um resultado (entre aberturas ou edições do livro) precisa.
- **`_withoutHighlightColors` reconstrói o `ReaderTheme` campo a campo**
  (`galley_controller.dart`): um campo novo do tema seria descartado sem
  aviso antes de ir ao worker. Um teste que falhe quando o `ReaderTheme`
  ganhar campo, ou um `copyWith` que limpe só as cores.
- **Busca, casamento descartado:** depois de um casamento descartado,
  `from` avança o tamanho inteiro da consulta (`text_search.dart`) e pode
  pular um casamento válido que comece dentro dele (exige uma expansão no
  meio; raro). `from = at + 1` no ramo de descarte é mais seguro.
- **Busca dentro de uma expansão:** a consulta `se` casa `ße` em `straße`,
  a partir da segunda metade do `ß` (dentro do spec; decisão de produto).
- **Frases: aspas sem os brancos de costume** (limitação aceita):
  - `Il partit.« Viens. »` com NBSP depois do `«` e sem branco antes dele: no
    leitor sai `Il partit.«` / `Viens. »`, porque o `SpeechView` troca o NBSP
    por espaço e o `«` parece fechar; só o `nextSentence` direto, que vê o
    NBSP, junta as duas frases;
  - `Er ging. » Hallo. «`, à alemã com espaço interno: o `»` de abertura vai
    para a frase anterior (`Er ging. »`), e o `«` de fechamento, com espaço
    antes, para a seguinte;
  - `« Oui ! »— Il partit.`, com o travessão colado: o `»` só fecha antes de
    branco, fim ou `,` `;` `:` `.`, e vai para a frase seguinte;
  - `« Viens ! » ; Paul vint.`, com o espaço francês antes de `;` ou `:`: a
    segunda frase começa no `;`.
- **Frases: árabe sem branco depois de `؟`/`۔`** (`هنا؟نعم`) não quebra; só
  CJK quebra sem branco (o brief não pede para o árabe).
- **Dobra: armênio pela metade:** as ligaduras FB13–FB17 dobram, mas as
  letras armênias (U+0531–0587) e o cirílico estendido-C (U+1C80–1C88)
  ficam fora das faixas (`ﬓ` dobra para `մն` só com caixa; `Մ` não dobra).
  Nenhuma das duas é escrita da 1.0.
- **Tabela de dobra sem conferência no CI:** o teste "regenerar das
  entradas" fica sempre em skip no CI (precisa do UCD); só o teste de
  renderização protege `fold_table_data.dart`, e ele não detecta dados
  desatualizados em relação ao gerador. Ideia: um job que baixe o UCD.
- **Travamento de teste de widget (pré-existente):** worker real com laço
  `runAsync` + `pump(16 ms)` trava em ~50% das vezes (CPU a 90%, ~2,6 GB),
  também sem a 7b. Evitar esse padrão nos testes.

**Desempenho e tamanho**
- **Gate de instruções** (contra a `main` `e62be58`): `reading/text-build-large`
  +0,95% (263,65M → 266,15M) e `reading/worker-restyle-hm` +0,85% (116,54M →
  117,53M), pelas faixas de idioma por nó que o spec exige (Task 1); a
  decisão do rótulo `perf-regression-accepted` é do usuário, no PR. Ideia:
  calcular o idioma sob demanda. No A/B de tempo (16 rodadas), nenhum IC
  inteiro acima de +5%; sem o filtro `reading/*`, 0 "regressed".
- **Medidas novas** (instruções por iteração; tempo no A/B): `normalize-large`
  181,7M (15,3 ms), `search-common` 84,5M (4,6 ms, teto de 1.001),
  `search-rare` 220,1M (11,2 ms nos 4 capítulos de 1 MiB, 2,8 ms cada),
  `search-rare-cold` 75,1 ms (18,8 ms por capítulo de 1 MiB: normaliza ~15 e
  varre ~3), `sentences-large` 77,3M (4,3 ms), `worker-stats-hm` 51,8M
  (5,1 ms, monta o cache de texto).
- **Busca fria em capítulo gigante:** num capítulo de ~1 MiB, a primeira
  busca normaliza ~13 ms e busca ~3 ms; o `target` esperou 14,4 a 18,2 ms
  (acima de ~16 ms em 3 de 4 execuções) no livro sintético de 12 capítulos
  de 1 MiB. Corpus público (300 livros, 4.064 capítulos): frio p50 1,45 ms,
  p99 2,94 ms, máx 8,79 ms (capítulo de 375 mil caracteres). Não passou de
  16 ms em livro real. O plano B (isolate próprio) não foi implementado;
  mitigação barata: normalizar e buscar em fatias por bloco, ou montar o
  `NormalizedText` no `stats()`.
  - **Parte 1 feita (G2):** a causa era de implementação
    (`String.indexOf` da VM ingênuo, ~50 instr./unidade; dobra por unidade;
    `isBlockBreak` em todo branco), não o volume. Tabela de dobra de uma
    unidade, `isBlockBreak` só em `\n` e `_indexOf` próprio:
    `search-rare-cold` −45%, `search-rare` −69%, `search-common` −57%,
    `normalize-large` −18% (instruções); estimativa ~18,8 → ~10 ms por
    capítulo frio de 1 MiB. Diferencial no corpus: 0 diferenças.
  - **Laço independente das opções:** os −18% do `normalize-large` valiam só
    num executável em que ninguém chama `normalizeForQuote`: o AOT tratava
    `foldCase`, `foldDiacritics` e `quote` como constantes e apagava os
    testes do laço. Os benchmarks `quotes-*` (e o app real) usam os dois
    modos, e o custo voltava (+7,8%). Agora a tabela de uma unidade já marca
    brancos, controles e `и`, e o caso comum não olha opção nenhuma:
    `normalize-large` 148,4 → 127,6 M e `search-rare-cold` 584,4 → 508,7 M.
  - **Fica para depois (parte 2, com o teto do cache/G3):** guardar o
    `NormalizedText` como `Uint16List`, sem `String`, eliminando o
    `String.fromCharCodes` (~33% do que resta no `normalize-large`) e
    buscando sobre o array; toca o `_findAll` e o `_verify` do
    `quote_match.dart`.
- **Isolate próprio para a busca (plano B do spec), prioridade baixa:** não
  foi descartado, só adiado. Reavaliar se aparecer livro real com espera do
  `target` acima de ~16 ms atrás de uma busca, se as fatias por bloco não
  bastarem, ou se a busca ganhar trabalho mais pesado (regex, busca fuzzy,
  índice). Custo a pesar: um segundo isolate por livro, com memória e
  texto duplicados ou compartilhados com o worker.
- **Maior livro do corpus** (Gutenberg #71280, "Lexicon Latinum", 2.276.813
  bytes, 90 capítulos, 4.119.214 caracteres), `render/search-book`: "aqua"
  190 resultados, `first-hit` 3,6 ms, `done` 156 ms, `max-target-wait` 1,0 a
  7,8 ms; "est" 11.247 resultados, `first-hit` 1,4 ms, `done` 149 ms; 0
  quadros perdidos, `max-frame` ≤ 10,6 ms; as fatias acima de 4 ms
  (`max-slice` 10,7 a 13,5 ms) são as mesmas de antes da busca, da abertura.
- **Teto do cache de texto (~32 MiB):** no maior livro, o texto ocupa 12,36
  MiB e cabe; os normalizados (mais ~24,7 MB) não cabem todos. Um
  normalizado que não cabe **não** emite `reading.textCacheLimited` (o
  diagnóstico é só para um **texto** que não cabe, e ficou 0 nas
  execuções): ele simplesmente não é guardado, em silêncio, e é refeito a
  cada busca. Desde a revisão final, um normalizado novo que não cabe não
  entra (só saem antes os de outra dobra), em vez de expulsar o mais
  antigo: o prefixo do livro fica quente na segunda busca (com a expulsão
  FIFO, toda busca nesse livro era fria em todos os capítulos). Um texto
  novo continua tendo prioridade e tira normalizados para caber.
  `tool/search_costs.dart` não soma o normalizado.
- **Fatias do layout durante a busca:** no sintético, `slice-overruns` 1 e
  `max-slice` 4,02 ms (orçamento de 4 ms); `theme-switch` foi de 0 para 2
  estouros (fatias de 3,98 → 4,07 ms), provável ruído.
- **Ajuste fora do brief (Task 12):** `benchmark/test/suites_layout_test.dart`
  proibia importar `reader/`; abriu-se exceção só para
  `reader/data/chapter_pipeline.dart` (Dart puro, compila no `dart test`).

## SP3 — Documento

- **Modo tolerante dos capítulos depois de fix/recovery-quadratico** (a
  pendência de segurança do `<?` com alvo inválido foi resolvida ali, com os
  outros desencontros entre o `_Preparer` e o `package:xml`: nome fora da
  gramática, espaço Unicode nas tags e no `<!DOCTYPE`, o `>` depois do `]`
  de um doctype, que fazia o `_Finder` voltar, e a declaração `<?xml` com
  `?>` num valor entre aspas, que a leitura lia além do `?>` em que o
  preparo a encerrava). Sobrou:
  - o preparo ainda deixa o `package:xml` falhar e reler: um `<` que não
    abre unidade completa (tag que não fecha, `</` sem `>`, instrução com
    alvo inválido) só é pulado, e a leitura recomeça no caractere seguinte.
    Hoje é linear porque cada abertura que varre até o fim (comentário,
    CDATA, instrução, doctype) sem terminador vira `&lt;`; a garantia do
    container (todo `<` da saída abre uma unidade que a leitura consome
    inteira) não vale aqui, e um desencontro novo de gramática volta a ser
    quadrático. O `recovery_linear_test` conta o trabalho
    (`EventAdapter.debugWork`, só em debug) e pega esses casos sem medir
    tempo; o `_failedReach` dele modela até onde cada tentativa falha do
    `package:xml` varre (a posição do erro não diz isso para comentário,
    CDATA, instrução e doctype) e precisa acompanhar a gramática se ela
    mudar;
  - o limite do teste de trabalho: ele só vê a releitura das falhas do
    `package:xml` e as buscas do preparo. Não conta o caminho de sucesso
    (montador, política, decodificação de entidades) nem a alternativa que
    falha antes de outra dar certo (declaração → instrução). Um custo
    quadrático aí passa nele: a revisão mudou o `_innermost` para varrer a
    pilha, com `<span>`×n + `<div>`×n, e o teste de trabalho passou, só o de
    tempo pegou (t(16n)/t(n) ≈ 173). Esses casos e os do `&` sem `;` ficam
    com o teste de tempo do mesmo arquivo, que roda só no job `timing` do
    CI (fora da execução padrão e fora dos checks obrigatórios da `main`,
    que são `instructions` e `ab`);
  - a declaração `<?xml` com `?>` num valor vira texto inteira, mesmo
    quando a leitura a aceitaria como declaração (só em documento
    malformado; o estrito a lê normalmente);
  - unificar com o `tolerant_xml.dart` do container no tokenizador (ver a
    entrada do OPF tolerante).

Desempenho e API:
- `epubTypesOf` aloca uma lista a cada chamada. Devolver ids quando o SP4
  consultar em laço.
- Varredura de `\r` e proibidos: feita no `EventAdapter.run`, numa passada
  só sobre a `String` (Unreleased, −6,3% no `build-large-1mib`). Ficou de fora:
  - a versão nos bytes, dentro do `decodeText`: medida, não ganha (o `0xEF`
    do UTF-8 marca a pontuação de largura total do CJK) e muda a assinatura;
  - o modo tolerante continua sanitizando cada texto (`appendText`);
  - um documento com `&#` ou com qualquer surrogate (até par válido, emoji)
    volta a sanitizar todo texto, por segurança. Refinar só se um perfil
    mostrar esses documentos quentes.

Codificação (`decodeText`, fix do windows-1252):
- Só BOM, UTF-8 e os rótulos do windows-1252 da WHATWG são lidos. Outros
  rótulos legados na declaração XML (`iso-8859-15`, `windows-1251`,
  `shift_jis`, `gb18030`...) caem em UTF-8 tolerante. Ampliar se aparecer
  livro real assim (EPUB 3 exige UTF-8 ou UTF-16).
- **Outros rótulos que só a 0.2.4 passou a reconhecer (`cp1252`,
  `iso8859-1`, `l1`...) com bytes UTF-8:** até a 0.2.3 caíam em UTF-8; hoje
  são lidos como windows-1252, como nos navegadores, com o texto trocado
  (`“` → `â€œ`). Só os de ASCII puro têm a exceção do UTF-8 válido (#116).
- **Âncora salva nesses livros com o texto errado** (#116): a da 0.2.4 em
  livro `us-ascii` com UTF-8 guardou o texto trocado (`â€œ`) e não casa se a
  citação tem algum caractere não ASCII; a da 0.2.3 em livro `us-ascii` com
  bytes windows-1252 guardou U+FFFD, e o caractere se perdeu.
  A posição de leitura salva na 0.2.4 no primeiro caso pode cair alguns
  caracteres adiante (cada `“` valia 3 unidades e agora vale 1).
- Um arquivo `us-ascii` em UTF-8 com um só byte inválido (por exemplo,
  cortado no meio de um caractere) é lido inteiro como windows-1252.
- UTF-16 sem BOM (XML, apêndice F: `3C 00 3F 00`) é lido como UTF-8.
- Item `text/html` não faz a pré-varredura de `<meta charset>` do HTML
  (§13.2.3.2); hoje usa a mesma regra do XHTML. Em XHTML o `meta charset`
  não vale, de propósito (HTML §4.2.5.4).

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

## Refatoração pós-SP7

Junto com a rodada de otimização pós-SP7 (depois da 7b, antes de congelar a
API da 1.0), com os gates de instruções e A/B como rede de segurança. Antes
de começar, um levantamento das fronteiras naturais e do custo de cada item.
Tamanho na entrada da 7a: ~185 mil linhas de Dart, das quais ~47 mil de
código escrito à mão em `lib/` (fora tabelas de hifenização, linhas em
branco e comentários).

- **Dividir `layout/domain/block_layout.dart` (depois da 0.2.0):** o arquivo
  tem ~254 KB e 7.133 linhas (só a classe `FlowLayouter` tem ~6,3 mil) e é o
  caminho quente onde está o custo de instruções da 7a. Separar as
  responsabilidades por assunto (blocos, floats, margens, listas, tabelas,
  parágrafos, fragmentação, quebras) em arquivos `part` com extensões
  privadas. Reorganização pura, sem mudança de comportamento, validada pelo
  gate de instruções do benchmark. Decidido pelo mantenedor: fazer depois da
  0.2.0.
- **`reader/presentation/reader_session.dart` (~2,1 mil linhas) e
  `galley_paged_view.dart`:** cresceram com a seleção, os links, as notas e
  as regras de toque. Extrair o roteamento de toques para um componente com a
  tabela de prioridades explícita (seleção → alças → link/nota → destaque →
  bordas → `onTap`). Fazer antes que a busca e o TTS da 7b pesem na mesma
  área, ou logo depois.

## Beta 0.1.0 — metadados do livro

Refatoração dos metadados EPUB (`feat/metadados`; spec em
`docs/superpowers/specs/2026-12-08-galley-metadados-design.md`).

### Fora da beta

- **Layout fixo do EPUB 2:** `meta name="fixed-layout"` e
  `com.apple.ibooks.display-options.xml` (spec §3, §17). A `rendition` só lê
  as propriedades do EPUB 3.
- **Acessibilidade tipada:** fica pela lista crua de metas; modelo tipado
  depois da beta.
- **Landmarks do nav na cascata da capa:** a cascata não consulta
  `epub:type="landmarks"`/`cover` do nav.
- **`se:long-description` como campo** (Standard Ebooks): hoje só aparece
  nas metas cruas.
- **Modelo multiformato:** os metadados são do EPUB; outros formatos vêm
  como imports opcionais (ver a decisão de produto multiformato).
- **Lista de candidatos de capa pública:** só `readCover()` (primeiro
  candidato válido); expor os candidatos fica para depois.

### Decisões do plano (D1–D10)

- **D1. Camadas:** normalizações (`language_tag`, `w3cdtf`, ISBN, HTML para
  texto) em `domain/metadata/` e JSON em `domain/json/`, porque o
  `layering_test` proíbe `domain/` → `data/` e as vistas são recalculadas no
  construtor e no `fromJson`.
- **D2. `==`/`hashCode`** só nos campos crus; `EpubInfo` ignora `diagnostics`
  e `coverImage`, garantindo `fromJson(toJson(x)) == x`; `EpubCoverImage`
  compara os bytes.
- **D3. `EpubDate.precision` anulável:** `null` se e só se `value == null`.
- **D4. JSON:** chaves e nomes de enum de fio escritos à mão (nunca
  `.name`); `v` obrigatório na raiz; o `metadata` aninhado no `EpubInfo` não
  o escreve e, se vier, o decodificador o ignora (não confere nem recusa);
  enum desconhecido lança `FormatException`; `EpubCoverImage` não tem JSON.
  Um leitor único (`domain/json/json_reader.dart`) aplica essas regras aos
  dois documentos, e os erros saem com o caminho a partir da raiz
  (`$.metadata.titles[0].text`).
- **D5. `rawScheme`:** o `opf:scheme` como escrito; senão o valor do
  refinamento `identifier-type`, prefixado pelo `scheme` dele (ex.:
  `onix:codelist5:15`).
- **D6. Idiomas:** tabelas ISO escritas à mão e `const`; sem repetidos depois
  de normalizar; `und` é inválido.
- **D7. Sentinela de data:** parte de data `0101-01-01…` vira `value: null`
  com `opf.dateInvalid`.
- **D8. Alvo de `refines`:** qualquer `id` do documento de pacote inteiro.
- **D9. OPF cifrado no `readInfo`:** vira `MissingPackageDocumentException`;
  `DrmProtectedException` nunca escapa do `readInfo`.
- **D10. Mistura do `container/shelf-300`:** os 11 `hm/*`, um livro com
  `cover-image` e um com `rights.xml`, em rodízio.

### Decisões fixadas na implementação

- **`description` (Task 7):** vale o primeiro `dc:description` **não vazio**;
  os demais vão para as metas cruas.
- **`<meta>` sem `property` nem `name` (Task 7):** descartado, não entra nas
  metas cruas.
- **`v: 0` (Task 8):** recusado com `FormatException`; só `v` de 1 até a
  versão atual do esquema é aceito.
- **`<` literal em atributo no fallback da capa (pendência):** o fallback
  por regex do `scanCoverPage` termina a tag no próximo `<` (`[^<>]*`, para
  ficar linear), então `<img alt="1 < 2" src="c.jpg">` em XHTML malformado
  perde a imagem. É XHTML inválido e raro; tratar se aparecer no corpus.

### Medidas (Task 13)

- **Placar de capas:** acervo do usuário 26/26 (3 sem imagem dão `null`);
  corpus público, 18/18 `cover-image` mantidas; heurística com `skipDeclared`
  nos 333 livros com capa declarada: 327 iguais, 0 diferentes, 6 sem
  resultado (3 páginas de miolo com retrato e texto, sem marca; 3 letreiros
  recusados pelo filtro de tamanho/proporção). Meta da pesquisa: 321/330.
- **Gate de instruções contra a `main`:** EPUB 3 melhoram (`open-cjk` -23,0%,
  `open-fonts-adobe` -28,2%, `open-fonts-idpf` -26,4%, `open-images` -19,5%,
  `open-notes` -17,6%, `open-publisher-css` -21,7%, `open-rtl-bidi` -21,1%,
  `open-tables` -8,9%, `open-typography` -14,1%); EPUB 2 regridem pelo passo
  5 da capa: `open-epub2-ncx` +32,4%, `open-notes-epub2` +46,8%, os dois
  `open-read-spine-*` de EPUB 2 +29,3% e +40,7%. `opf-parse-large` -0,18%.
  A/B: `open-epub2-ncx` +35,9%, `open-notes-epub2` +57,6%, `open-images`
  -18,3%, `open-typography` -15,4%. A regressão EPUB 2 e o baseline de
  checksum (+1 `cover.none` por abertura) dependem da decisão do usuário no
  PR (`perf-regression-accepted`).
- **Estante e leitura:** `read-info` < `open` nos 11 livros; `shelf-300` e
  `shelf-300-with-cover` (+0,2%) em ~360 milhões de instruções.

### Pendências das tasks

- **Teste de tempo frágil:** `description_text` "200 KiB converte rápido"
  (< 200 ms) falha sob CPU disputada; afrouxar o teto ou levar a medida para o
  benchmark.
- **Idiomas e datas:** faltam testes de variante/singleton repetidos, mais de
  3 extlangs e `en-u`; `debugSetLanguageTables` é global e pede `tearDown`;
  ano isolado `0101` vira `null` (sentinela); faltam testes de ISBN-10
  inválido, prefixo 979 e `rawScheme` desconhecido; código morto em
  `identifier_view.dart`; teste de ISBN-10 com `X` circular.
- **Sinopse:** PUA literal em `description_text.dart` (usar `'\uE000'`/
  `'\uE001'`). O `catch` amplo já existe (`_safeDescriptionText`).
- **Série:** Calibre homônimo de coleção `set` vira série separada, sem
  `seriesConflict` (desvio da leitura literal do §8.5-3, aceito para a série
  não sumir da página do livro). `calibre:series` repetido e posição
  `NaN`/`Infinity` foram corrigidos na Task 7.
- **Capa:** o gate de abertura carrega o custo do passo 5 nos EPUB 2 sem capa
  declarada (acima); `shelf-300` roda ~113 ms por execução em tempo real (300
  aberturas por definição).
- **Controller:** o teste de pt_br não afirma o idioma da frase do TTS.
- **Fixtures:** os detalhes Standard Ebooks/Gutenberg só são testados com
  "abre sem erro".
- **Quebra de API (§12):** `EpubMetadata` ganha o modelo tipado
  (`otherMeta` e `role` removidos); citar nos commits `!` e no PR.

## Beta 0.1.0 — preparação para o pub.dev

Pendências da branch `chore/beta-0.1.0` (spec
`docs/superpowers/specs/2026-12-08-galley-beta-0-1-0-design.md`).

### Medidas (verificação final, 2026-12-09)

- **`flutter pub publish --dry-run`:** 0 avisos, 1 MB compactado (era 2 MB
  antes de tirar `test/` do pacote).
- **pana 0.23.19:** 150/160 (cheio em convenções, documentação, plataformas
  e análise). Perda: 10 pontos em "Support up-to-date dependencies"
  (`xml ^6.5.0` não aceita a 7.x), igual ao limiar do `publish-check`
  (`--exit-code-threshold 10`).
- **`dart doc --dry-run .`:** 0 avisos, 0 erros.
- **`flutter pub downgrade` + `flutter analyze --fatal-infos`:** limpo
  (`xml` 6.5.0).
- **Âncoras:** os 146 títulos dos guias (`doc/en`, `doc/pt-BR`) têm no site o
  mesmo `id` que o GitHub gera (conferido contra `gh api markdown` com
  `context`); também "What's new?" → `whats-new` e "Example 1" + "Example"
  repetido (`example-1`, `example`, `example-2`).

### Limiar do pana e CI

- **pana fixado em 0.23.19:** ao atualizar, remedir e ajustar o limiar e o
  comentário no `ci.yml`.
- **Limiar 10 = perda do `xml`:** baixar para 0 quando a migração para o
  `xml` 7.x acontecer.
- **A regra "dependências atualizadas" depende do tempo:** se uma dependência
  ganhar versão maior, ou se o Flutter estável (não fixado no
  `publish-check`) mudar o que o pana compara, o job fica vermelho sem
  mudança nossa. Remedir e ajustar o limiar com comentário.
- **`homepage` fora do ar** não custa pontos no pana 0.23.19 (só avisa); se
  uma versão futura cobrar, entra no limiar com comentário.
- **Testes de tempo frágeis sob CPU disputada:** `highlight_index` "5.000
  marcações… < 50 ms" e `block_layout` "3.000 listas" falham com carga alta e
  passam isolados (mesma família do `description_text` "200 KiB", acima).
  Afrouxar os tetos ou levar as medidas para o benchmark.
- **`tool/api_surface`:** `public_surface_test` só passa no Flutter 3.47.5
  (`ChangeNotifier`/`ValueListenable` no 3.50.1); a CI roda o passo só no
  3.47.5. Unificar a resolução de `lib/galley.dart` entre
  `public_surface_test.dart` e `support/public_docs.dart` (duplicada de
  propósito na beta, ruling A6).
- **`integration (android)` e a rede (2026-12-18):** o cache do Gradle e o
  pré-aquecimento com novas tentativas atacam o 429 do Maven Central e o
  "Premature EOF" do NDK. Restam: o NDK (~700 MB) ainda baixa a cada
  execução (cachear `$ANDROID_HOME/ndk/<versão>` se voltar a cair); em cache
  frio (chave nova) o 429 ainda pode aparecer, e aí a saída é um espelho do
  Maven Central no `settings.gradle.kts` do exemplo.
- **`integration (macos)` (2026-12-18):** em 209 jobs (200 execuções do
  `ci.yml`, com as reexecuções), 2 falhas: uma de rede (CDN do CocoaPods,
  atacada pelo pré-aquecimento com novas tentativas) e uma do próprio teste
  `root_layout_budget_test` (run 50395533395). **Resolvida (PR #100):** a
  asserção comparava o lote no relógio de parede com `4 ms + maior
  parágrafo + 1 ms`, e a parede inclui o que roda fora do cronômetro de cada
  parágrafo (GC, preempção do runner); estourou por 0,9 ms. Agora o
  `measureSliced` soma os cronômetros dos parágrafos de cada lote
  (`maxBatchWork`) e a asserção é `maxBatchWork ≤ 4 ms + maior parágrafo`,
  sem folga: o lote para quando a parede passa do orçamento e a parede já
  contém essa soma. Mutação local (desfeita): checar o lote contra 4 × o
  orçamento reprovou 3 de 3 no Linux; contra 2 × reprovou 1 de 2, porque em
  debug nesta máquina o maior parágrafo (5–10 ms) já passa do orçamento.
  Um parágrafo que custa o dobro passa: a asserção vale pela construção do
  laço e só confere o mecanismo de fatiar do exemplo (`measureSliced` usa
  `dart:ui` direto, sem o Galley); o custo do layout é vigiado pelo bench
  `flutter-layout` e pelo gate de instruções. Sem retentativa.
  Não feito por falta de dados: vigia com `screencapture` e log do sistema
  (nenhum teste travou no macOS; o teto de 3 min do binding já vale lá) e
  cache do `~/.cocoapods/repos` (só uma queda da CDN em 209). O job
  `integration (ios)` faz o mesmo `pod install` e não tem o pré-aquecimento
  (lá o arquivo que falha roda de novo).
- **Guarda de português do dartdoc:** pega ~87% (a varredura manual cobriu o
  resto na beta). Reforçar a lista de palavras portuguesas; "EPUB spec"
  legítimo pode ser acusado e `dos`/`ela` colidem de leve com o inglês.

### Documentação e site

- **Spec da beta §7.4 desatualizado:** diz "`ReaderEvent` e `ReaderState` são
  `sealed`" e "`case _` sempre"; o código e o guia `stability` dizem
  `ReaderStatus`, `ReaderEvent` e `GalleyException` `sealed`, `ReaderState`
  `final class`, e `case _` só em `switch` que liste todos os subtipos
  (ruling A4 e revisão da Task 16).
- **Hifenização:** se os `.tex` mudarem (novo commit do hyph-utf8),
  regenerar os literais de `third_party_notices.dart` e o `NOTICE`; o teste
  de igualdade acusa a divergência.
- **Gerador do site:** imagens de guia fora de `doc/logo/` viram link para
  `blob/` no GitHub; copiá-las se aparecerem.
- **Paridade de títulos:** só títulos ATX; aceitar setext se algum guia vier
  a usá-los.
- **Links depois do merge e com o site no ar:** conferir os links absolutos
  do README, do README.pt-BR, do `example/README.md` e do CHANGELOG (hoje
  404 até o merge: `CONTRIBUTING.md`, `NOTICE`, `README.pt-BR.md`,
  `doc/en/README.md`, `doc/en/stability.md`, `doc/pt-BR/README.md` na
  `main`; o site e o `pub.dev/packages/galley` ainda não respondem).
- **GIF curto da leitura** para o README e o pub.dev (virar páginas, trocar
  o tema), além das capturas estáticas de `doc/screenshots/`. O primeiro
  item de `screenshots:` vira a miniatura do pub.dev (de um GIF, o primeiro
  quadro); manter cada arquivo abaixo de 4 MB.
- **Seção "Por que o Galley?"** no README, com tabela contra as
  alternativas e números: só depois do comparativo de leitores (Task 19) e
  do tokenizador XML (ver "Velocidade do `package:xml`"), para publicar
  números que se sustentem.

### Revisão final da branch (Minor sem efeito hoje)

- **`docs_check --remote`:** com erro local (não de rede), sai com 1 em vez
  de 2; alinhar os códigos de saída.
- **Robustez do `docs_check` e do gerador do site:** Minor das revisões das
  Tasks 7 e 12 (entradas malformadas, casos de borda de links e âncoras)
  seguem sem tratamento; endurecer quando algum guia expuser o caso.
- **Avisos de terceiros:** polir o texto dos avisos. Sem `.gitattributes`, o
  CRLF do Windows (`core.autocrlf`) quebra a igualdade NOTICE × constante
  em `third_party_notices.dart`; fixar `eol=lf` para esses arquivos.
- **Guarda de jargão:** vale só para os dois READMEs da raiz; estender aos
  guias e ao `example/README.md`.
- **`.pubignore`:** tem linhas redundantes (já cobertas por outras regras ou
  pelo padrão do pub), e o `dart_test.yaml` é publicado sem necessidade.
- **`site.yml`:** declarar permissões por job (hoje no nível do workflow) e
  restringir o deploy à `main`.
- **`listen` transitiva:** falta no `benchmark/pubspec.lock` (deriva do
  Flutter local); regenerar o lock com o Flutter fixado da CI.

### Exemplo

- "Voltar" da barra superior do leitor (`reader_bars.dart`) usa
  `context.pop()`; usar o mesmo `leaveReader` da tela de falha (pop ou
  `go('/')`).
- Sem teste de página do `ReaderFailed` sobre o leitor; `bookInfoProvider`
  com o retry padrão do Riverpod.
- `bookProvider` sem `autoDispose`; dois setters em sequência no listener de
  settings (Task 23 do SP6).
- O exemplo descarta o `ValueNotifier` da nota no `whenComplete` do pop,
  antes de a folha terminar a animação de saída (hoje não quebra; padrão
  frágil para um exemplo de referência).
- O toque de nota é assíncrono (worker) e o exemplo não dá retorno entre o
  toque e a folha (53 a 91 ms em `render/note-open*`, ver "SP7 — Recursos de
  leitura").
- `book.close()` no `dispose` pode lançar `CorruptArchiveException` sem
  tratamento (padrão dos guias e do exemplo).
- O exemplo depende do `flutter_tts` (`example/pubspec.yaml`), que não
  suporta Swift Package Manager no iOS; o Flutter avisa que isso vira erro
  numa versão futura. Saídas: uma versão do plugin com SPM, pedir ao
  mantenedor ou trocar de plugin.

## Issues do readlivra (0.2.0)

### #15

- **Origem "usuário" em `next`/`previous`/`goTo` (descartada):** o item 3 da
  issue pedia uma origem que marcasse a navegação do app como ação do
  usuário. Foi descartado: a receita `reportInteraction(key)` seguida de
  `next()` cobre o caso, e #16 e #19 não precisam dela.
- **Leitor falho não emite:** `reportInteraction` com o livro em
  `ReaderFailed` não emite, a mesma guarda de `showSpoken` (não há leitura a
  marcar como ativa).

### #18

PR 1 (âncoras por texto e re-ancoragem) e PR 2 (Locator Readium e Web
Annotation, `@experimental`) feitos.

- **Provar as conversões contra um export real:** as conversões de Locator e
  Web Annotation só foram testadas com JSON escrito à mão a partir das
  especificações. Antes de tirar o `@experimental`, conferir com um export
  real (Thorium/Readium) e com uma ferramenta de Web Annotation.
- **Citação longa casada por início e fim:** se o meio de um trecho longo foi
  editado, a citação inteira não casa. Casar pelo início e pelo fim ficou
  fora do escopo.
- **`kana` em NFD × NFC:** a tabela de dobra não trata U+3099/U+309A (sinais
  combinantes de dakuten e handakuten); `kana` decomposto não casa com o
  composto.
- **Fim colado em imagem, U+00AD ou controle:** um casamento que termina logo
  antes de uma imagem em linha, de um U+00AD ou de um caractere de controle
  absorve esse item no fim do intervalo.
- **Teste `timings` do `in_process` sozinho:** falha quando rodado isolado: o
  `tearDown` do contrato usa `source` antes de ele ser atribuído.
- **Lote enorme sem dica: o que sobrou depois do I2:** a trava não vinha de
  decodificar as respostas (a cópia roda no worker), e sim do reenvio das
  ~5000 citações a cada pedido, copiadas no raiz. Isso foi corrigido: a lista
  repetida em vários capítulos vira um conjunto, que cruza o `SendPort` uma
  vez por worker. Ficou de fora:
  - o worker guarda o conjunto até o próximo conjunto ou o `close`, não até o
    fim do lote (ele soltaria com um pedido a mais por lote);
  - um lugar só: dois lotes com conjuntos ao mesmo tempo, intercalados na
    fila, reenviam as citações a cada troca (custo igual ao de antes);
  - as listas das etapas A e B (uma por capítulo) continuam indo inteiras;
  - ainda há travas de 15–35 ms no raiz em algumas rodadas do
    `anchor_costs --only nohint-5000x300`, sob carga (scavenges do grupo,
    que o worker também provoca). Formato compacto de resposta: descartado
    (a resposta já é barata e é copiada no worker).
- **Custo por pedido do worker nas âncoras:** a normalização das citações
  já é feita uma vez por lote (`QuoteNormMemo`, por `token`) e o laço do
  `_findAll` não chama mais `int.+` (`reading/quotes-8k-batch` −55%,
  `reading/quotes-1m-500-mix` −18% em instruções). Ainda acima de 16 ms: um
  pedido com capítulo de 1 MiB e 500 citações `mix` gasta ~282 M instruções
  (~26 ms sob carga). Próximos passos: caminho rápido ASCII/Latin-1 no
  `normalizeQuote`/`normalizeForQuote`, deslocamento de bloco estilo
  Wu–Manber (agulhas de no mínimo 8 unidades) ou varredura retomável com
  cessão entre fatias (exige preempção no `_pump`). Não fatiar o `QuoteRequest`: no capítulo grande o custo é a
  varredura, e N fatias fazem N varreduras.

### #16

- **Salto no meio de uma rolagem do usuário:** um `goTo`/sumário que pousa
  durante uma rolagem ativa pula a pausa de 200 ms (ainda sai um só
  `PositionSettled`).
- **Janela de um quadro no modo paginado:** depois de um `goTo` na mesma
  página (âncora Y, ainda não assentada), `next()` e `previous()` antes de a
  vista assentar (ela chama `viewSettled` no quadro seguinte) devolvem a
  âncora a X (a posição assentada), não a Y. Documentada em
  `reader_session.dart`; aceita por ser de um quadro.
- **Decisões de não fazer:** sem `ReadingSnapshot`/`snapshot()`, sem
  `progressIsStale`, sem `settleDelay` configurável, sem `open(book, from:)` e
  sem reemitir o `PositionSettled` quando só o progresso muda (a repaginação
  em segundo plano não emite).

### #19

- **Relógio de leitura ativa fica no app (#19, 2026-12-10):** o pacote não
  tem `ReadingClock`; a receita está em `doc/en/reading.md` ("Active reading
  time"). Motivo: política de sessão é do app (SP6) e a API congelaria na
  1.0. Reabrir só se o readlivra pedir; a versão mínima recebe o
  `Stream<ReaderEvent>`, sem observador de ciclo de vida e sem tick.

### #42

- **Faixa na tela fora do índice depois de um salto:** na rolagem, o salto
  espera todas as faixas que vão estar na tela (calculadas pela geometria:
  a linha de destino, as alturas das faixas e o fim do livro). Uma faixa de
  um capítulo que o paginador ainda não alcançou (`_move` responde
  `unknown`) não entra na conta: só vira urgente no primeiro relatório da
  vista (`focusScroll`), e a tela pode ficar em branco nela por alguns
  quadros. Reproduz numa repaginação (troca de fonte) de um livro mais
  baixo que a tela: as faixas novas dos capítulos seguintes ainda não estão
  no índice no commit (1 quadro em branco; 2 antes da #42). Ideia: pedir
  esse capítulo ao paginador como urgente e esperar a 1ª faixa dele.
- **Faixa montada fora da tela:** sem a linha de destino (a página do
  salto ainda não montada, ou um nó de elemento), o salto conta com ela em
  qualquer ponto da faixa e pode montar e esperar uma faixa que não
  aparece (custo de uma montagem urgente). O mesmo com a tela mais baixa
  que a faixa (a conta usa a altura da página).

### #50

- **`<a id>` vazio no fim da seção pousa no topo da última faixa:** sem
  conteúdo depois dele no capítulo, `_lineRects` não acha linha e o salto
  cai no topo da última faixa; `_topAt` então troca a âncora pelo texto do
  topo (pedido `(1,139,0)`, `resumePosition` `(1,128,0)`). Já existia
  antes da correção da #50. Ideia: tratar "depois de todo o conteúdo do
  capítulo" em `_takeJump` e `_topAt` (`galley_scroll_view.dart`, perto do
  `_leads` no `_takeJump`), como o caso de antes de todo o conteúdo.
- **`_leads` depende de `pageOf` com o capítulo completo:** hoje o salto só
  sai com o capítulo exato (`isExact`/`countOf`), então `pageOf` responde.
  Se um dia o salto deixar de exigir capítulo exato, revisar `_leads` (com
  `pageOf` nulo ele diz "não" e o começo da seção volta a trocar a âncora).

### #52

- **Pico de uma fatia do worker na rolagem (pré-existente):** emitir a
  página de altura infinita de um capítulo de ~1 MiB e cortá-la em faixas
  numa única fatia do worker. A maior parte do pico era outra coisa: acima
  de `kScrollHoldMaxParagraphs`, cada faixa oferecida e descartada montava
  o conjunto de parágrafos vivos inteiro (`MemoryWindow._release` →
  `_live()`, com o capítulo preso pelo layout): O(faixas × parágrafos), o
  passo levava 560–630 ms sob carga. Corrigido na rodada de otimização (Unreleased)
  (`MemoryWindow.batch`, depois a contagem de referências por parágrafo:
  soltar uma página custa os parágrafos dela; testes no
  `memory_window_batch_test` e no `reading_modes_test`); capítulo
  sintético de 12.000 parágrafos (1.477 faixas, medidor falso): maior passo
  5,6–7,9 s → 0,7–1,0 s. Sobra a parte linear (emissão + `_strips`, ~95–150
  ms em 1 MiB). Na rolagem, nenhuma faixa nasce antes do layout do capítulo
  inteiro, na abertura e em qualquer salto para capítulo ainda não
  paginado. Ideia: emitir as faixas em fatias (fragmentainer finito na
  rolagem ou um `FlowPage` parcial). **Fechado no PR 6 (fluidez da
  rolagem):** com o portão parado (seção do portão da fluidez, decisão de
  2026-12-18), o PR 6 sai sem faixas parciais: o capítulo seguinte é
  montado antes da borda, de fundo em repouso e urgente perto dela, e a
  meta 2 da spec (fronteira de capítulo: ≤ 2 quadros sem faixa, 0 com
  *fundo*) vale só para capítulos curtos (até ~15.000 palavras). As faixas
  parciais vão com a montagem especulativa da 0.3.0, que terá spec própria.
- **Arremesso rumo à borda de um capítulo longo (medido no fechamento do
  PR 6, 2026-12-21):** o bench `fluidez/fling` com a borda medida de fato
  mostra, antes e depois do PR 6, até 124 quadros sem faixa e uma tela
  inteira vazia (720 px) num arremesso que chega ao seguinte de 60.000
  palavras: ele leva ~2,5 s para ser posto e o horizonte urgente é
  |v|·0,7 s. Limite do desenho; resolve com as faixas parciais da 0.3.0.
  Parado perto da borda, o seguinte é posto em ~3 s (antes: nunca).
- **Pouso do `goTo` sobrescreve a rolagem do usuário (pré-existente):** o
  `goTo` termina antes de a vista pousar (o pouso espera o conteúdo da
  faixa por alguns quadros); uma rolagem nesse intervalo é desfeita pelo
  pouso. "O usuário vence" só vale com o pedido ainda pendente na sessão.
  Era o que fazia o bench da fronteira medir o começo do capítulo.
- **Anterior inteiro na fila urgente (pré-existente):** na rolagem, com a
  leitura no começo de um capítulo, `kPriorityPagesBehind` põe primeiro o
  capítulo anterior inteiro (~3 s num longo). Candidato a demanda de
  fundo, como o seguinte.

### #88

Corrigido (Unreleased): na rolagem, o salto pousa abaixo do recuo de cima do
`MediaQuery.paddingOf`, o topo visível é sondado abaixo dele e o
`isInView` tira os recuos de cima e de baixo (`scroll_landing.dart`). O
que ficou de fora:

- **Lugar ao repaginar na rolagem (#113), limites:**
  - uma linha de texto cortada pelo topo sobe inteira: a leitura volta até uma
    linha, uma vez só (mudar de novo não soma);
  - no fim do livro, com letra menor ou tela mais alta, falta texto embaixo e a
    tela mostra mais do que vem antes; desfazer volta ao lugar;
  - com uma imagem cortada pelo topo e texto ao lado dela, o lugar salvo é a
    linha do texto, e a imagem muda de altura ao girar: o que se via dela pode
    não ser o que se vê depois. Se o texto ao lado já acabou, ou se ainda está a
    mais de uma linha do topo, quem fica no lugar é a fração da imagem, e o
    texto anda o que ela cresce: ao girar, pode sair da tela (113 px, com o texto
    150 px abaixo do topo de um float). Salvar a linha distante evitaria isso,
    mas reabrir pularia o trecho da imagem ainda à vista;
  - uma imagem mais alta que a tela depois de girar fica na mesma fração, e o
    texto depois dela pode sair da tela até o leitor rolar;
  - com o topo no vão do fim do capítulo, a troca espera a 1ª faixa do capítulo
    seguinte (um quadro a mais no medidor falso). Se ele abre com uma tabela, um
    float ou um `inline-block` do tamanho do capítulo, que só saem inteiros, ela
    espera o bloco todo, com a tela antiga à vista;
  - uma faixa só com a margem de baixo do capítulo não tem posição própria: com o
    topo nela, o lugar salvo é o começo do último parágrafo, e a troca volta a
    ele (já era assim);
  - se a barra do sistema some ou aparece sem gesto, a linha guardada conta do
    recuo antigo: a próxima troca anda a diferença entre os dois.
- **Guia de migração 0.2 → 0.3 (no lançamento):** o guia ainda não existe;
  ao escrevê-lo, citar o `alignment` novo de `goTo` e `showSearchHit`: quem
  implementa ou estende o `GalleyController` (um falso de teste) precisa
  acrescentá-lo.
- **Paginado e lado a lado desenham sob a barra (0.3.0, "Changed"):** a 1ª
  linha fica em `margins.top` (24 px) medida da borda; uma barra de 32 a
  48 px a cobre (confirmado no teste "paginado (documentado)" do
  `galley_scroll_view_test`). Hoje só documentado (`SafeArea` ou margens
  maiores). Ideia: margens medidas a partir da borda segura, somando o
  padding (repagina e muda quem já compensa nas margens).
- **Recorte lateral (paisagem) em todos os modos:** o padding horizontal
  não entra; na rolagem, também não no `isInView` (de propósito: o salto
  não tira o texto de baixo do recorte, e cada `showSpoken` saltaria de
  novo). Exige mudar a largura do layout, como as margens do paginado: vai
  junto com o item acima.
- **Começo e fim do livro na rolagem:** a margem de cima do 1º capítulo é
  medida da borda e fica sob a barra (a rolagem não sobe além do começo; o
  `_topAt` mantém a âncora ali, para a abertura sem lugar salvo continuar
  em (0,0,0)). Idem a margem de baixo do último sob a barra de navegação.
  Ideia: um recuo inicial e final na extensão, como o `SliverPadding` do
  `ListView`, compensando a correção de deslocamento quando o padding
  muda.
- **Barra do app translúcida por cima do leitor:** uma barra fixa já tem
  caminho, o `MediaQuery` (o `Scaffold` com `extendBodyBehindAppBar` soma a
  altura dela ao `padding.top` do corpo). Uma barra que aparece e some (a
  do exemplo) não deve ir para o padding: a sonda muda a cada troca e a
  posição se refina (sem `PositionSettled` nem movimento). Para ela, o
  alinhamento da 0.3.0 resolve (pousar a 1/3 tira o alvo de baixo de uma
  barra de 56 px). Um parâmetro próprio de recuo no `GalleyReader` não vale
  agora; só se aparecer pedido.
- **Faixa de cima de um capítulo ainda estimado sob a barra:** um salto ao
  começo de um capítulo põe sob o recuo o fim do anterior; se ele ainda
  está fora do índice (`_Move.unknown`), o `_scrollView` não o espera, e a
  faixa fica com o fundo do tema sob a barra por alguns quadros (o
  conteúdo descoberto não pula: a âncora das correções de extensão é o
  capítulo do topo visível, fixado pelo teste "salto ao começo de um
  capítulo com o anterior estimado" do `galley_scroll_view_test`). É o
  mesmo caso da 1ª pendência da #42.
- **Faixa sob a barra desenhada depois do salto:** a troca só espera as
  faixas que cruzam a área descoberta; as inteiras sob o recuo de cima
  entram na vista e são montadas depois do pouso, sem bloquear o salto
  (sem isso, o salto do sumário com o capítulo anterior de 1.500
  parágrafos fora da memória ia de 8 para 47 quadros; teste no grupo da
  #42). Essa faixa fica com o fundo do tema até chegar (38 quadros nesse
  caso, uma fatia urgente por quadro). No começo de uma seção, os 72 px
  cobertos são a margem de baixo e o espaço entre capítulos, sem texto;
  num alvo na 1ª linha de uma faixa no meio do capítulo, a faixa de cima
  tem texto, mas está na memória (1 ou 2 quadros). Se a barra sumir nesse
  intervalo (modo imersivo), essa faixa aparece sem texto até chegar. Com
  uma barra mais alta que 72 px, a parte coberta já tem texto do capítulo
  anterior (sem ele até a faixa chegar).

## Landing page (2026-12-09)

Itens da landing (`tool/site/landing/`, gerador em `tool/site/`) que ficaram de
fora. Origem: ledger e revisões da branch `feat/landing`.

### Dependem de dados ou de outra frente

- **Comparativo → `results.json` e vídeo:** converter o `claims.json` do
  comparativo em `tool/site/landing/results.json` (formato v1, ver
  `tool/site/README.md`) e publicar o vídeo na release
  `bench-competitors-<data>` (url + sha256 no `results.json`). Até lá a
  landing sai em modo "em andamento", sem número nem vídeo. Retomar quando o
  comparativo for mergeado (hoje pausado na Task 19). Ao publicar, conferir o
  tempo do job `docs` do `ci.yml` com o vídeo real e dar ao `results.json` (ou
  ao `<video>`) as dimensões reais: o partial fixa 1280×720.
- **Comparativo → sem nada fixo do A13:** vai pelo medidor em aparelho
  (`benchmark/device/`), spec
  `docs/superpowers/specs/2026-12-23-galley-medidor-aparelho-design.md`. O PR 1
  traz o app de teste e a marca; falta provar em Android (sessão B do plano).
- **Vitrine com capturas do A13:** trocar ou complementar as imagens
  geradas pelo `tool/showcase` (`landing-assets/showcase/`) pelas capturas
  `screens/` do Galaxy A13, por dados, quando o comparativo as tiver.
- **`description` do `pubspec.yaml` diz "fast, lightweight" sem número**
  (o que aparece no pub.dev). O README já não diz: troca feita na
  otimização (Unreleased), com os números do `readInfo`. A `description`
  fica como está por decisão do usuário; alinhar com a regra do
  comparativo (nada de desempenho sem número) quando houver números de
  abertura e de render contra os concorrentes.
- **Imagens `*-400.webp` regeneradas:** foram commitadas a partir dos WebP de
  800 (recompressão dupla), não do PNG. Regerar com `tool/showcase/export.sh`
  quando houver Flutter e `cwebp`. O teto de 150 KiB do `export.sh` só vale
  para a de 800; conferir a de 400 também.

### Defeitos do motor achados pela vitrine (corrigidos em branches, aguardam o gate)

Os comentários de `tool/showcase/lib/scenes.dart` apontam para esta lista. A
vitrine contorna os defeitos e mostra renders reais. Todas as branches abaixo
aguardam o gate de desempenho com a máquina ociosa e a decisão do usuário
(publicar a landing antes ou depois delas). Depois que entrarem, a vitrine
pode voltar a usar `justify` e títulos latinos quebrados em RTL.

- **Fatias ociosas reagendadas a tempo zero:** corrigido na branch
  `fix/motor-fatias-ociosas` (+ PR upstream flutter/flutter#198291).
- **Bidi:** o sintoma relatado (trecho LTR partido entre duas linhas num
  parágrafo RTL) **não é defeito**: a ordem está correta pelo UAX #9
  (confirmada com fribidi e em revisão). O defeito vizinho real (hífen e
  pontuação de linha remontada sem contexto bidi) está corrigido na branch
  `fix/motor-bidi-quebra-rtl`; PR após o gate de desempenho.
- **Destaque em linha justificada:** corrigido na branch
  `fix/motor-destaque-justificado`.
- **CJK justificado com ruby:** corrigido na branch
  `fix/motor-ruby-justificado`.
- **Linhas com ruby mais espaçadas:** desvio dos navegadores, adiado (mudaria
  a paginação).

### Docs do site

- **Realce de sintaxe nos blocos de código** (landing e docs): hoje sem cor
  de sintaxe. Dá para fazer no build, sem JS. Teto do acabamento, não bloqueou.
  Retomar junto da navegação lateral.
- **Navegação lateral / "nesta página" nas docs:** o template tem só o
  cabeçalho e o conteúdo. Teto do acabamento; retomar quando houver mais guias.
- **`<meta name="description">` nas docs:** `template.html` não tem; o SEO do
  Lighthouse nas docs fica em 91 (a landing, em 100). Tirar a descrição do
  primeiro parágrafo de cada guia.
- **Tabela das docs a 390 px:** a primeira coluna (ex.:
  `MissingPackageDocumentException`, ~260 px) deixa ~70 px da coluna seguinte
  visíveis; cada linha exige rolagem lateral (`docs.css`, `min-width: 10rem`
  em todas as células). Aplicar o `min-width` só de `td + td, th + th` e/ou
  deixar o `code` quebrar.
- **Blocos de código das docs sem JS:** o foco por teclado
  (`tabindex=0`, `role=region`, rótulo) e o fio de rolagem vêm do `copy.js`;
  sem JS os `pre` das docs que rolam não ganham foco (Chromium ≥ 130 e
  Firefox focam sozinhos; Safari não). O `<main>` não pode mudar, mas o
  `renderGuide` poderia emitir o atributo.
- **Avisos note/tip/important** ficam visualmente idênticos (só o rótulo os
  distingue); diferenciar por cor ou ícone.
- **`aria-current="page"`** no link "Documentation" do cabeçalho nas docs;
  botões "Copy" com o mesmo nome acessível (seis "Copiar" iguais): usar
  `aria-label` com o título da seção.
- **`copy.js`:** `writeText` sem tratamento de falha (a rejeição é engolida e
  um segundo clique não reanuncia); `trim()` tira a indentação da primeira
  linha de um bloco (usar `replace(/\n$/, '')`); `resize` sem
  `requestAnimationFrame`.

### Tema claro (final da branch)

- **Guias sem `meta description`:** as páginas dos guias não têm a meta
  descrição, e o Lighthouse dá SEO 91 nelas (já era assim antes do tema
  claro). Gerar a descrição a partir do primeiro parágrafo ou de um campo do
  guia.
- **Texto selecionado em bloco de código no tema escuro abaixo de AA:** a cor
  do comentário sobre `--selection` (`#0e4a73`) dá cerca de 3,04:1. Decisão de
  paleta pendente: clarear o comentário ou escurecer a seleção.

### Landing: visual e acessibilidade

- **Esmaecimento do hero no Firefox e com `reduced-motion`:** a `mask-image`
  que esmaece a fileira não vale em todos os casos; só a barra aparece.
  Conferir no Firefox e com `prefers-reduced-motion` e achar o equivalente.
- **Páginas repetidas hero × galeria:** cinco das seis páginas aparecem duas
  vezes (os `alt` já são distintos); sobra só a repetição visual. Variar as
  imagens se incomodar.
- **404:** o link secundário pt-BR quebra; a guarda de `alt` do teste aceita
  `alt=""` em qualquer página, inclusive a 404.
- **Texto e responsivo:** `feature_N` em `strings.json` começam com ", " ou
  ": " (renomear para `feature_N_rest`).
- **Vídeo:** `<video>` sem `<track>`; `video-pending.html` vazio como
  sentinela (tornar o partial opcional em `landing.dart`).

### Gerador e ferramentas

- **Detector da impeccable:** a exceção `marquee` (decisão do usuário, manter
  o carrossel) vale por arquivo (`page.html` e `not-found.html`), não por
  seletor; o detector não aceita valor específico. Se outra regra `marquee`
  surgir nesses arquivos, passará em silêncio. Rever se a ferramenta passar a
  aceitar seletor.
- **Pasta `/landing-assets/` serve também as docs:** o nome sugere só a
  landing, mas `site.css`, `docs.css`, `copy.js` e as fontes são comuns às
  docs. Renomear para algo neutro (ex.: `/site-assets/`) se incomodar.
- **`results.json`:** BOM só testado por string (`parseResults`), não por
  `readResults` com bytes; chave duplicada passa (limitação do `jsonDecode`);
  `"video": null` dá "deve ser um objeto", sem documentar; testes de escape
  sem `measuredOn`, legenda e URL com `"`.
- **`landing.dart`:** `other_lang` (valor de rota) está em `strings.json`;
  mover para os valores calculados. Chaves `*_html` (HTML cru) só estão no
  README do gerador; `assets/` publica qualquer arquivo não oculto
  (um `PRODUCT.md` dentro dele sairia; o teste só cobre a raiz) e usa
  `split('/')`; chave duplicada em `strings.json` passa em silêncio.
- **`build.dart` e `landing.dart`** releem `strings.json`, a versão e o
  cabeçalho/rodapé (I/O duplicado, sem efeito).
- **`media.dart` / `cli.dart`:** o parâmetro `download` de `runSite` não é
  usado em teste de CLI (usar para cobrir sha divergente → saída 1);
  `downloaderForSchemes` público em `src/` só para teste; os dois tetos de
  bytes coincidem só por usarem o mesmo padrão; `if` sem chaves em
  `media.dart`; erro no 2º/3º item deixa o 1º em `media/` (coerente, só
  registro).
- **`tool/showcase/export.sh`:** o `rm -rf "$out"` usa `SHOWCASE_OUT` do
  ambiente sem trava; recusar caminho fora de `build/` ou que não termine em
  `showcase`.
- **Contraste citado no relatório da Task 9b:** `#b3261e` sobre `#f3f8fc` é
  ~6,1:1 (não 9,8:1); continua AA. Só corrigir onde houver registro.
- **Primeira publicação:** conferir o primeiro deploy do `site.yml`, `/` e
  `/pt-BR/` no domínio e o Lighthouse em produção.

## Antes da primeira publicação no pub.dev

O que segue é do mantenedor ou ficou para depois da 0.1.0.

- **Fica com o mantenedor** (ordem do spec da beta, §10):
  - **DNS:** `CNAME galley` → `eduardosa8006.github.io` no domínio
    `dudualves.com`.
  - **GitHub Pages:** Settings → Pages, fonte "GitHub Actions", domínio
    `galley.dudualves.com` com HTTPS obrigatório (e a regra de branch
    do ambiente `github-pages`); conferir o primeiro deploy do `site.yml`.
  - **`DOCS_SITE_LIVE=true`** quando
    `https://galley.dudualves.com/docs/manifest.json` responder pelo
    domínio próprio, com HTTPS.
  - **Publisher:** verificação do domínio no Google Search Console e criação
    do *verified publisher* no pub.dev.
  - **Contato do código de conduta** (hoje o `CODE_OF_CONDUCT.md` aponta
    para o GitHub do mantenedor).
  - **Publicar**, com o site no ar (o pana confere o `homepage`): merge do
    PR; `flutter pub publish` pela conta pessoal; transferir para o
    publisher (aba Admin); tag `v0.1.0` e release no GitHub. Publicar é quase
    permanente: não dá para apagar uma versão, só retirá-la em até 7 dias ou
    marcar o pacote como descontinuado.
  - **Repositório no GitHub:** descrição, topics e social preview
    (`doc/logo/galley-social-preview.png`).
- **Adiado para 0.2+ (aditivos):**
  - `NavPoint` sem identidade de "entrada atual" (destacar o capítulo
    corrente no sumário exige comparar `href` à mão);
  - não há API para achar a chamada de nota nem os links de uma página (o
    teste do exemplo varre `positionAt`/`rectsFor` por pixels; sugestão:
    `controller.linksIn(page)` ou um auxiliar de teste);
  - criar um destaque a partir da seleção exige montar o `Highlight` à mão
    (sugestão: `ReaderSelection.toHighlight(id, style)`);
  - o `GalleyNoteView` consome o toque fora de link, e o app não sabe do
    "toque fora" para fechar o balão (sugestão: `onTapOutside`/`onDismiss`
    ou um evento);
  - `HighlightTapped` entrega só os `ids`: o app refaz a busca no próprio
    estado e trata sobreposição e ids obsoletos;
  - `fontFamily` genérica (`'serif'`) não verificada visualmente.
- **Adiado (metadados do pacote e publicação):**
  - **`xml` 7.x:** ver "Dependem de upstream". Ao migrar, depender da versão
    hospedada (a 7.2.0 já tem os PRs #222/#224/#225): o pub.dev recusa
    dependência por `git` ou `path`. Tira a perda de 10 pontos do pana.
  - **`documentation:`** no `pubspec`
    (`https://galley.dudualves.com/docs/en/`), numa versão seguinte,
    com o site no ar.
  - **`screenshots:`** quando houver captura do exemplo (PNG/WebP,
    < 4 MB) com `description`.
  - **Publicação automática** pelo GitHub Actions com OIDC, disparada por
    tag, sem token guardado.
- **Plano de publicação** (decisão do usuário, 2026-12-01):
  1. SP7 (concluído: 7a e 7b).
  2. Publicar a 0.1.0 no pub.dev, com a política de estabilidade 0.x
     (guia `stability`), dartdoc e guias prontos (preparada na branch
     `chore/beta-0.1.0`).
  3. Migrar o readlivra para validar a API em uso real, corrigindo os
     atritos com liberdade de quebrar compatibilidade.
  4. Fechamento da 1.0: comparação de render (FPS, abertura, memória)
     contra os concorrentes, de preferência em aparelho físico; decisão do
     tamanho do APK; ajustes de API; o que congela na 1.0 e o que segue
     `@experimental` (`PageOverlay`, `PageGeometry`).
  5. 1.0 com a API congelada e o gate contra concorrentes ligado (spec de
     arquitetura §6 e §8: 1.0 = SP1–7 com os benchmarks verdes para texto
     corrido).

## Motor — bidi das linhas remontadas (defeito 1, 2026-12-09)

O "trecho latino partido num parágrafo RTL sai LTR" da vitrine não é defeito:
a continuação abre a linha pela direita, como manda o UAX #9 (conferido com o
`fribidi`; teste "o relato original" em
`test/features/layout/data/line_layout_bidi_test.dart`). O defeito real era o
`-` e a pontuação final da linha remontada, resolvidos contra o fim do
parágrafo (corrigido com a marca de direção de `_LineLayouter._contextMark`).
Ficaram de fora:

- **Contexto do início da linha remontada:** um neutro no começo dela (`(`,
  `“`) e o W2 (EN depois de AL vira AN) são resolvidos contra o sos, não contra
  o texto de antes. Diverge do parágrafo inteiro só quando o forte de antes e o
  de depois são iguais e opostos à base. Corrigir pede uma marca no começo, o
  que desloca os índices da linha remontada (mapa fonte ↔ pedaço, `textOffset`,
  `ParagraphSource.delta`). Retomar se aparecer num livro real.
- **Classificação bidi aproximada** (`_strongClass`, por blocos): U+2100–U+218F
  (letterlike, numerais romanos; classe L) caem como neutros, e outros blocos
  com mistura de classes também são aproximados. O efeito se limita à
  pontuação final de uma linha remontada.
- **Varredura sem teto em `_contextMark`:** anda até o primeiro forte. Num
  parágrafo longo só de neutros, com muitas linhas remontadas, o custo fica
  quadrático. Desprezível hoje; um teto (o fim da próxima linha) custa pouco.

## Palavra que não cabe na linha (0.2.5, #112)

- **Linhas em japonês que ainda dependem do pedaço medido (#112, 2026-12-22):**
  num parágrafo medido em pedaços, algumas quebras de linha com muita
  pontuação japonesa mudam com o tamanho do pedaço, contra o que promete o
  `layoutParagraph`. Num fuzz de 500 textos (pedaços de 200 a 600 caracteres
  contra o parágrafo inteiro) eram 94 divergências na 0.2.4, 25 delas com
  japonês; a 0.2.5 deixou 19, todas com japonês e nenhuma em texto só latino.
  O texto não se perde: muda só onde a linha termina. A causa exata não foi
  achada; vem do fim do pedaço, porque descartar seis linhas em vez de três
  (`_settled`, em `line_layout.dart`) baixa para 7. Retomar se um livro
  japonês mostrar páginas diferentes ao reabrir, começando por comparar as
  quebras possíveis do motor no pedaço e no parágrafo inteiro.

## Ponta das letras na borda da página (0.2.5)

- **Primeira montagem do parágrafo partido mais cara**: o texto dividido em
  estilos (as linhas de outra página ficam transparentes) deixa de aproveitar
  o cache de shaping do motor. Mediana por página na revisão (JIT, máquina
  carregada, uma execução; só ordem de grandeza): ~400 caracteres, 0,28 →
  0,75 ms; ~1.450, 0,35 → 1,6 ms; 6.000, 0,86 → 4,4 ms num livro e 0,58 →
  0,82 ms noutro. Nas sondas, nenhum parágrafo montado passou de ~6.000
  caracteres. A montagem de um parágrafo não é interrompida no meio, então
  pode passar da fatia de 4 ms. Próximo passo: medir num aparelho lento, em
  modo profile.
- **Rolagem: linha acima de uma hifenizada**: com entrelinha apertada, a
  cauda das letras dela ainda sai cortada no meio da faixa, como antes da
  0.2.5 (no modo de páginas foi corrigida). Esconder também na rolagem as
  linhas remontadas resolve, sem mexer nas da emenda entre faixas.
- **Texto do app na margem**: a tinta da primeira e da última linha agora
  passa para a margem; a de um título grande com entrelinha apertada pode
  encostar num texto que o app desenhe ali (número de página, cabeçalho).

## Fluidez da rolagem (0.2.4)

Fora da spec `docs/superpowers/specs/2026-12-18-galley-fluidez-rolagem-design.md`
(camadas 1 e 2), de propósito:

- **Camada 3** (decisão do usuário): gravar o capítulo inteiro com o leitor
  parado, controle térmico (`getThermalHeadroom`), orçamento por quadro
  calibrado no aparelho (`FrameTiming`, custo médio móvel) e ADPF. Retomar
  se a medição em aparelho mostrar fatias estourando por aquecimento ou
  pelo custo real de montagem acima do orçamento fixo.
- **Android físico:** as metas foram medidas no desktop (perfil, governador
  `performance`) e no harness; não há aparelho, e o emulador não representa
  o custo de shaping nem de raster. Medir o `fluidez/fling` num aparelho
  quando houver um.
- **Preempção do worker** (limite conhecido): o worker é serial, sem
  preempção; um job longo de busca ou de estatística em andamento continua
  atrasando o capítulo seguinte. O bench reporta; mudar o worker é outro
  desenho.
- Task 1.3: `_stepReady` mantido só no paginado; na rolagem o rearme adianta
  o capítulo seguinte. **Resolvido na Task 6.2:** a rolagem segue a regra
  geral (o foco na mesma página não rearma); o capítulo seguinte vem da
  demanda (`ChapterDemand`).
- Task 2.2: fase 3 da fatia urgente usa `step` (não `retarget`) na rolagem
  até o PR 6. **Resolvido na Task 6.2:** `retarget` com a janela do alvo
  pronta, também na rolagem. O teste "o 1 é paginado antes de a rolagem
  chegar ao fim do 0" (saltos, em repouso) passou a rodar fatias urgentes e
  de fundo: em repouso a demanda é de fundo por desenho (bateria); ele
  confere que nenhuma fatia ociosa rodou e que o 1 foi pedido.
- Atraso de ~3 quadros por faixa que sobra (medido no PR 1: pior atraso
  da 1ª tinta ~50 ms a 5.000–8.000 px/s, contra 450–570 ms antes): resolvido
  no PR 2 dentro do capítulo (pior atraso 0 ms a 5.000 e 8.000 px/s).
- PR 2 (agenda da rolagem): o resto do livro continua no ocioso, faminto
  com animações; com o app oculto e sem callback de quadro, a faixa de
  fundo roda por `Timer`, como a ociosa.
- O salto da repaginação não para a inércia do arremesso (achado da Task
  2.5).
- Fronteira de capítulo a 5.000–8.000 px/s ainda com 2–4 quadros de faixa
  vazia (PR 2: 5 de 92 e 10 de 130 nas medianas, antes 15 e 30): PR 6.
  **Task 6.2** (harness, `GALLEY_FLUIDEZ=1`, uma rodada): a 5.000 px/s,
  quadros sem faixa 26 → 0 e sem tinta 29 → 0; a 8.000 px/s, sem faixa
  45 → 0, faixa vazia 3 → 0, sem tinta 52 → 6 (em esqueleto, pior atraso
  1 quadro). Parado a 1 faixa da borda com animação: o seguinte em ~14–35
  quadros (antes: nunca, 600+).
- Quadros com o leitor parado (achado da Task 6.2, anterior a ela;
  **prioridade média**): cada mudança de extensão pede 1 quadro, e, **com a
  semântica ligada**, logo depois vêm mais 1 ou 2 — a notificação das
  métricas novas da rolagem marca a semântica (`galley_scroll_view.dart`,
  `NotificationListener` do build) e o texto do capítulo chegando pinga a
  semântica dos links (`_LinkSemantics.ping`). Hipótese da semântica
  **confirmada** no harness "parado a 1 faixa" sem animação: com semântica
  (padrão do `testWidgets`), 8–10 quadros para 4–5 mudanças; sem semântica,
  3–5 quadros para 3–5 mudanças (`frames ≤ mudanças`, o C8, afirmado nessa
  variante). No app, os quadros extras só aparecem com acessibilidade
  ativa. A demanda de fundo em si não pede quadro.
- Demanda de capítulo (Task 6.2): em repouso, o vizinho a ≤ 3 telas da
  borda é de fundo, e em movimento também (histerese: a demanda só cai
  quando o leitor se afasta 3 telas, para um arraste lento não soltar o
  capítulo pela metade); com capítulos mais curtos que a tela, os do meio
  da vista ainda não postos também são pedidos, no máximo 2 por relatório
  (`kMaxChapterDemands`, o limite do `keepChapters`; os que sobram entram
  nos relatórios seguintes).
- Task 2.1 (faixa de fundo do `FrameDriver`): com o app oculto e nenhum
  callback de quadro pendente, o fundo roda por `Timer` (como a ociosa),
  sem quadros. É trabalho de CPU com o app fora da tela, em fatias de
  ≤ 4 ms uma depois da outra; reavaliar se a medição de bateria mostrar
  custo (ex.: pausar o fundo com o app oculto).
- Esqueleto da rolagem (PR 4): no modo paginado não há esqueleto
  (`showTextPlaceholders` é ignorado ali); candidato da 0.3.0.
- Esqueleto genérico em RTL: a direção das barras vem só do
  `page-progression-direction` do livro. Um livro RTL sem essa propriedade
  (ou com o idioma dizendo outra coisa) mostra as barras coladas à esquerda
  até o capítulo ser medido. Ideia: usar o idioma do livro, ou a direção
  aprendida do conteúdo exato já medido.
- Task 3.1 (vizinhas do paginado e pré-gravação no fundo): a faixa de
  fundo ignora a `schedulingStrategy` do app (a ociosa a consultava) e, com
  o app oculto e sem callback de quadro, roda por `Timer`: vizinhas e
  gravação de `Picture` podem rodar em segundo plano. Custo limitado (±1
  vista vizinha; a gravação, pelo cache de 8 `Picture`); reavaliar junto
  com o item acima se a medição de bateria mostrar custo.

- **Barras de espera num aparelho (#117):** o conserto foi medido só no
  computador, com o rasterizador por software (21,5 → 6,1 bilhões de
  instruções até o 1º texto). Falta medir em modo profile num aparelho com
  GPU, com as barras ligadas e desligadas.

## Worker resiliente (0.2.4)

- **Vigia por tiques (abordagem B da spec do worker resiliente), para a
  0.3.0:** o worker mandaria um tique a cada ~50 ms pelo `SendPort`, e a
  supervisão mataria só quem para de dar sinal, sem prazo fixo por pedido.
  Distingue laço infinito de trabalho lento, mas custa mensagens e mexe no
  laço do worker. A 0.2.4 usa o prazo por pedido (15 s + 4 s/MiB, teto de
  90 s, ×4 em depuração; `lib/src/features/reader/data/worker_watchdog.dart`).
  Retomar só se o `wide` num aparelho lento mostrar falso positivo do prazo
  (`reader.workerTimedOut` num capítulo que termina).
- **A recriação do worker não tem prazo:** o vigia só cobre pedidos. Se o
  spawn trava (por exemplo, a reabertura do livro em laço no isolate), a
  supervisão fica em `restarting` para sempre: a fila e os pedidos novos
  nunca completam, sem erro. O problema é anterior ao worker resiliente (a
  spec supõe que os spawns terminam). Para resolver, dar ao spawn um prazo
  próprio que conte como queda sem culpado. Retomar se aparecer um livro
  cuja reabertura trava.
- **Recursos que derrubam o worker, o que se perde:** o paginador conta por
  livro as quedas em pedidos de fontes e imagens, para que elas sozinhas
  nunca encerrem o leitor (orçamento da sessão: 4). Com menos de 3, o pedido
  perdido é repetido um a um e só o culpado fica de fora. Na 3ª e na 4ª não
  há repetição: as fontes ou imagens sãs do mesmo pedido se perdem com o
  culpado. Depois da 4ª, nenhuma fonte ou imagem ainda não lida é pedida:
  os capítulos seguem com o texto, na fonte reserva e com o `alt`. As duas
  perdas valem até reabrir o livro, mesmo com repaginação. O limite não
  soma as quedas por outra causa, que gastam o mesmo orçamento: com 1 a 3
  recursos culpados e quedas alheias que completem 4, a repetição leva à 5ª
  queda e fecha o leitor, onde antes a primeira paginação sobrevivia (e a
  repaginação seguinte o fechava). O limite também não conta as quedas do
  painel de notas (cada nota tem o seu paginador e a sua conta), nem o
  pedido dos bytes para pintar a imagem. Para resolver, envenenar pelo
  caminho do recurso na supervisão, sem gastar o orçamento, como se faz com
  o capítulo. Retomar se aparecer um livro assim.
- **Tetos de conteúdo do worker (A4), calibração no `wide`:** em 2026-12-21,
  `cd benchmark && dart run tool/content_limits.dart` mediu os 300 livros
  (4.064 itens do spine). Maior tamanho declarado: 693.439 bytes; maior
  árvore: 42.885 nós; maior tempo de capítulo no `ChapterWorkerCore`:
  228 ms (1,3% do prazo do vigia). Os três máximos são do mesmo capítulo
  (pg71280, item 88). Nenhum item passou dos tetos (64 MiB e 4.000.000), e
  o maior ×8 cabe nos dois (5,5 MB e 343.080 nós). O corpus é só de texto
  do Project Gutenberg: refazer a conta se entrar no corpus um livro com
  capítulo gigante (dicionário, código em um arquivo só).
- **Vigia pausado fora de `resumed` (A5):** o `GalleyController` pausa o
  vigia em todo estado fora de `resumed`, `inactive` incluído (a regra da
  spec). No desktop e na web, `inactive` é só a janela sem foco: um worker
  travado com a janela visível e sem foco só é derrubado depois que ela
  volta ao foco. Uma recriação já em curso quando o app sai não é
  interrompida (o isolate termina de nascer em segundo plano); só as
  seguintes esperam a volta. Sem `WidgetsBinding` iniciado (controller fora
  de um app Flutter), o vigia nunca pausa. Retomar se um app de desktop
  reclamar de worker travado com a janela sem foco.
- **Capítulo indisponível na API (0.4):** a 0.2.4 não tem API pública
  para o capítulo indisponível; o app só o percebe pelos diagnósticos
  (`layout.chapterUnavailable`, `reader.workerTimedOut`) e pelo bloco de
  aviso do PR B. Para a 0.4, a spec do worker resiliente deixa:
  o evento `ChapterUnavailable { spineIndex, GalleyException error }` e o
  `GalleyReader.unavailableChapterBuilder` (o app desenha o próprio bloco).
  Junto, o vigia por tiques acima. O `SearchSummary.chaptersSkipped`
  previsto aqui saiu na #40 como `skippedChapters`, uma lista dos capítulos
  em vez da contagem, também em `AnchorResolution`.
- **`skippedChapters` (#40), o que ficou de fora:**
  - Capítulo que falhou na etapa B da re-ancoragem e foi lido na C por causa
    de outra âncora: o acerto dele é descartado para a âncora com dica, que
    sai com o capítulo na lista. Aproveitá-lo não custaria pedido, mas só
    funcionaria quando outra âncora pedisse aquele capítulo.
  - Item do spine com tipo errado cujos bytes não puderam ser lidos na
    sondagem (`chapter_pipeline.dart`): é entregue vazio, sem erro, e não
    entra na lista.
  - Capítulo danificado que ainda abre conta como lido. O CRC divergente é
    só diagnóstico (`zip_archive.dart`) e o documento irrecuperável vira
    capítulo vazio (`parse_document.dart`), sem falha. Reprodução: EPUB de 3
    capítulos sem compressão, com os bytes do capítulo 1 zerados (setor
    ruim); `resolveAnchor` com dica 1 dá `notFound` e a busca dá `total: 0`,
    os dois com `skippedChapters: []`. Trocar um só byte dentro do trecho dá
    o mesmo. Os guias e o dartdoc avisam. Para resolver sem mudar o leitor
    tolerante: marcar o resultado quando o documento é irrecuperável, o CRC
    diverge ou há `ParsedDocument.internalError` (este último, por leitura;
    não reproduzido).
- **Falta de memória segue derrubando o app:** o worker resiliente cobre
  travamento e queda do isolate; um capítulo que esgota a memória do
  processo inteiro (o SO mata o app, não só o isolate) não é isolado. Os
  tetos do `ZipLimits` (64 MiB / 4.000.000 de nós) reduzem o risco, mas não
  o eliminam.

- **Texto do aviso com tamanho fixo:** título em 20 px e mensagem em 16 px;
  não seguem a escala de texto do sistema nem o tamanho de fonte das
  preferências. O leitor não aplica a escala do sistema em lugar nenhum:
  decidir as duas coisas juntas, para o leitor inteiro.
- **Curar o aviso já mostrado:** um capítulo que falha ao abrir por causa
  passageira (no pedido direto, ou na pré-busca e na repetição dela) fica
  com o aviso de 1 página até a próxima repaginação, que pede o capítulo de
  novo.
- **Fonte perdida que chega por fora do paginador:** a fonte que o livro
  não conseguiu carregar não é pedida por outro capítulo até a próxima
  repaginação, mas o painel de notas (que tem o seu registro) ou o mesmo
  livro aberto noutro leitor do processo podem carregá-la no motor. Uma
  página refeita depois mede com ela e não bate com o índice até a próxima
  repaginação.
- **Imagem ilegível por erro passageiro de leitura:** o worker responde
  "sem tamanho", sem erro, e o layout com o `alt` vai ao cache. Se a imagem
  volta a ser lida, uma página refeita desse layout, restaurado do cache,
  sai com ela e não bate com o índice.
- **Destino do arremesso primeiro (PR 7 da fluidez), segurado:** o arremesso
  monta antes as faixas do lugar em que vai parar e pula as que passam
  voando, que ficam só com o esqueleto. Pronto e revisado na branch
  `perf/destino-arremesso` (3c8f34b1), fora da `main`. No capítulo longo a
  8.000 px/s, contra a `main` da época (medianas, desktop): faixas montadas
  8 → 5 e tempo das fatias 10,26 → 6,04 ms, mas 0 → 6 faixas nunca pintadas,
  0 → 58 quadros com faixa vazia (vazio de até 720 px) e o tempo de processo
  igual (1.780 → 1.800 ms). No desktop, troca texto visível por trabalho que
  não fazia falta. Retomar só com medida num Android fraco, onde montar as
  faixas pode ser o gargalo; se não ganhar lá, descartar a branch.

## Arquivo inacessível (#35, 0.3.0)

- **Worker recriado sem o arquivo:** se o arquivo some com o leitor aberto e
  o worker cai, cada recriação falha com `BookFileUnavailableException`, mas
  a supervisão ignora o erro do spawn (`chapter_supervisor.dart`,
  `_respawn`). Gasto o orçamento, o `ReaderFailed` traz uma
  `WorkerFailedException` genérica, sem o motivo. Para resolver, guardar o
  último erro do spawn e entregá-lo na falha fatal.
- **Falhas de disco contornadas:** estes trechos contornam qualquer
  `GalleyException` e não deixam sair a `BookFileUnavailableException`, como
  já era antes:
  - o `mimetype`, na abertura (`container.mimetypeInvalid`);
  - as páginas e a imagem da capa (`cover.*`): `readInfo(withCover: true)` e
    `readCover()` devolvem capa `null`, e uma estante pode gravar "sem capa";
  - imagens e fontes no leitor (`epub_resources.dart`): a imagem vira o
    `alt`, e a fonte fica inutilizável;
  - o capítulo de tipo desconhecido (`chapter_pipeline.dart`,
    `_sniffedDocument`): sai vazio, e `_sniffedXhtml` guarda a resposta no
    worker mesmo que o disco volte.
- **`EpubBook.close()` que falha** continua `CorruptArchiveException`, embora
  o conteúdo não tenha problema.

## Eventos novos do leitor (0.3.0)

Ideia vinda da análise do OpenReadEra (`.superpowers/openreadera/epub-recursos.md`, ideia 5): no ReadEra o
motor dá a caixa e os bytes da imagem, e o app abre a tela cheia. Aqui, o
mesmo modelo dos links e notas: o Galley acha o alvo e emite o evento; a tela
cheia, o zoom e o que mais for fica com o app. Decidido em 2026-12-18 (0.3.0).

**Princípio (usuário, 2026-12-18): tudo opcional.** O app que só quer
renderizar não pode sentir nada:
- Padrão = comportamento de hoje. Evento que só informa (`BookEndReached`)
  pode existir sempre; não tira nada de ninguém.
- Evento que **toma um gesto** (toque longo em imagem, tabela ou link, que
  hoje inicia seleção) só age se o app pedir, ex.:
  `GalleyReader(longPressTargets: {LongPressTarget.image, ...})`. Sem isso,
  o toque longo segue selecionando.
- Nada é preparado à toa: bytes da imagem e vista da tabela só sob pedido
  (`load()`), nada retido antes.

- **Toque duplo em imagem: feito** (`doubleTapTargets` e `ImageActivated`;
  spec 2026-12-23-galley-030-ampliar-imagem-tabela-design.md). Falta:
  - conferir em aparelho a ativação pelo TalkBack e pelo VoiceOver, antes do
    release da 0.3.0.
  - Limite aceito: um toque numa imagem seguido, em menos de 300 ms, de um
    arraste ou toque longo começado na mesma imagem não chega ao `onTap` (o
    gesto seguinte funciona). É o comportamento do toque duplo do Flutter.
  - `object-fit` com um `GalleyImageDecoder` do app: o gancho recebe o tamanho
    da caixa, sem saber do `object-fit`; se decodificar nesse tamanho exato, a
    imagem ainda sai esticada. `object-position` não é aplicado (centrada).
- **Tabela: feita** (`ActivationTarget.table`, `TableActivated` e
  `GalleyTableView`, com toque duplo no lugar do toque longo pensado antes).
  Falta conferir em aparelho, com a imagem: ordem de foco, ação de ativar e
  vista aberta. Limites:
  - antes de o texto do capítulo chegar do worker, o toque num link de texto
    dentro da tabela conta como toque na tabela e espera; a tabela também só
    ganha o nó do leitor de tela depois dele, como os links;
  - na rolagem, a tabela que cruza faixas tem um nó por faixa à vista, como a
    imagem;
  - tabela só com imagens sem `alt` não ganha nó: não há o que ler.
- **Toque longo em link: feito** (`longPressTargets` e `LinkLongPressed`;
  spec 2026-12-24-galley-030-toque-longo-link-design.md). Falta:
  - conferir em aparelho o toque longo em Android e iOS e a ação pelo TalkBack
    e pelo VoiceOver, antes do release da 0.3.0;
  - a linha do `switch` exaustivo sobre `ReaderEvent` no guia de migração
    0.2 → 0.3, que ainda não existe;
  - depois da 0.3.0: prévia do destino de um link comum (o mesmo fragmento das
    notas, sem saltar) e botão direito do mouse.
- **`BookEndReached`**: emitido uma vez ao chegar à última página/fim da
  rolagem (para "próximo volume", avaliação, marcar como lido). Dá para
  derivar de `PageChanged`, mas todo app refaz a conta e erra com a
  numeração ainda estimada.
- Verificar na spec se um `ChapterChanged` vale a pena ou se `PageChanged`
  com `position.spine` basta (provável: basta; só documentar o padrão).

**Feito (0.3.0):** `BookEndReached`. `ChapterChanged` dispensado (o guia
mostra a receita com `PageChanged` e `position`). `LinkLongPressed`.

## Vista da tabela ampliada (0.3.0, PRs 6a e 6b)

Limites conhecidos do `GalleyTableView`:

- **Leitor de tela:** dentro de um `InteractiveViewer`, um link só existe quando
  a linha dele está à vista: o Flutter tira da semântica o que ele recorta, e
  ele não anda pelo leitor de tela. O dartdoc, o guia e o exemplo usam, com
  `MediaQuery.accessibleNavigationOf`, duas rolagens, uma em cada direção: por
  elas o leitor de tela chega a todos os links. Falta conferir em aparelho.
- **`toImage` da vista inteira** sai com buracos fora da parte à vista: só ela
  e a vizinhança ficam montadas.
- **Tabela de mais de umas 3.000 células (aceito nesta versão, 2026-12-24):** a
  tela trava uma vez, na abertura. Com 12.000 células (6.000×2), em AOT num PC,
  uma unidade do layout leva 63 a 70 ms e a vista demora cerca de 10 s; com
  1.800, menos de 16 ms e cerca de 2 s, quase tudo espera entre quadros (fatias
  de 4 ms). A unidade é a que passa o capítulo inteiro ao cortador de faixas
  (`drainTo` e `StripCutter`; medido antes dele, com `_emitPage` e `_strips`),
  a mesma do leitor na rolagem contínua, e cresce na proporção do tamanho. O
  R2/R3 da rolagem progressiva pode resolver. O número 3.000 é estimado, e falta medir em celular. Enquanto
  espera, a vista mostra o `placeholder` do app (sem ele, um indicador) e pode
  ser fechada.
- **Célula com dezenas de milhares de palavras:** a medida é uma caixa de texto
  por unidade de trabalho, sem dividir, e a tela trava enquanto ela dura. Só o
  `TextPainter` levou 27 ms para 10 mil palavras e 352 ms para 100 mil (PC,
  JIT). É do motor, anterior à vista: o parágrafo gigante fora de tabela tem o
  mesmo custo. A saída seria medir o parágrafo por trechos.
- **Falha igual à espera na `GalleyNoteView`:** a vista da tabela tem
  `errorBuilder`; a da nota segue só com o `placeholder` e o diagnóstico.
- **Rota opaca por cima do leitor:** ao girar a tela, o leitor escondido não é
  refeito, e a vista segue com a largura da página antiga até ele voltar.

## Ideias do ReadEra 26.11 (0.4)

Ideias médias da análise de referência do OpenReadEra 26.11 (só ideias, nada
de código; relatórios em `.superpowers/openreadera/v26.11/`). As quatro
pequenas (`hidden` no nav, nav vazio → NCX, OEB 1 e faro de XHTML, busca sem
ruby e sem chamada) já entraram.

- **Atributos de apresentação do HTML:** lidos desde a 0.3.0. Limites:
  - `align` em `div`, célula, linha e grupo alinha só o texto, não os blocos de
    dentro (a norma pede os dois); por isso `<center><table>` e
    `<div align="center"><table>` não centralizam a tabela em si.
  - Não são lidos (nenhum aparece no corpus): `align="char"`, `col align`,
    `caption align`, `img align` (float), `hr align`, `td nowrap`, `td height`,
    `rules`, `frame`, `font color`, `font face`, `bgcolor`, `hspace` e `vspace`.
  - A borda de `<table border>` é um cinza fixo, também com tema do leitor. Um
    tema próprio de fundo cinza médio pode escondê-la.
  - `cellpadding` e `cellspacing` em `%` são ignorados (a norma lê `50%` como 50).
  - Com `cellpadding="0"`, colunas vizinhas podem ficar encostadas em livros que
    as separam por `padding` lateral num `span`, que o Galley não aplica em
    texto em linha (PG 46711).
- **Ruby com vários pares**: um par base/`rt` por placeholder (e por índice em `rtc`), com quebra de linha permitida entre os pares; hoje as bases e as anotações são concatenadas. Fonte: `renderizacao.md`, I2.
- **Sumário gerado pelos títulos** `h1`–`h3` quando o livro não tem sumário utilizável (nem nav nem NCX), marcado como sintético na API. Fonte: `epub-formatos.md`, ideia D.
- **`pagesOf(posições)` em lote** (sumário, marcadores e busca com número de página), com aviso de estimativa (`isEstimate`) enquanto a numeração não fecha. Fonte: `arquitetura-api.md`, Q1.
- **`page-list` mostrado e navegável**: rótulo da página impressa da posição atual e "ir para a página N" sobre o `page-list` que já é lido. Fonte: `epub-formatos.md`, ideia E.
- **`poster` de vídeo**, quadro substituto para `<audio>` e `<video>` sem poster e evento `MediaTapped` opcional, no desenho do `ImageTapped`. Fonte: `epub-formatos.md`, ideia B.
- Limites da sondagem dos bytes no spine (correção pequena acima): UTF-16 sem extensão `.html`/`.htm`/`.xhtml` não é reconhecido (o exame é só ASCII), e a procura de `prefers-color-scheme` na troca de esquema (`_bookUsesColorScheme`) não olha os itens reconhecidos pelos bytes. Fonte: revisão do PR #97, M8.

## Progresso e capítulo de uma posição (#39)

`progressOf` e `chapterOf` entraram no `GalleyController`. Ficou de fora:

- **Número da página de uma posição**: o `pagesOf` em lote da seção acima, ou
  um `int? pageOf(posição)` na mesma família.
- **Posição dentro de capítulo ainda não paginado**: responde pelo começo
  dele. A `progression` do trecho, que o casamento de citações já calcula
  (`quote_match.dart`) e descarta, daria mais detalhe às âncoras.
- **Somas acumuladas por capítulo**: cada `progressOf` soma os capítulos, sem
  guardar nada. Só vale guardar se uma medição de listas longas pedir, com a
  invalidação provada por teste.
- **`goTo` e `open` com o mesmo arquivo duas vezes no spine**:
  `resolveSavedPosition` procura o `href` com `indexOf` e volta à primeira
  ocorrência, mesmo com o índice da segunda. `spineIndexOf` já prefere o
  índice da posição; falta usá-lo lá.
- **Livro com spine vazio**: a fatia do agendador lança `ArgumentError`
  (`MemoryWindow._anchorChapter`, `clamp(0, -1)`); o leitor fica pronto e
  vazio, mas o erro sobe a cada fatia. Já era assim antes da #39.

## SP8 — Casos difíceis: primeira parte na 0.3.0

Recorte aprovado pelo usuário em 2026-12-22, a partir da medição em 350 livros
únicos (20 do corpus público, 300 do Project Gutenberg, 30 reais). Entram na
0.3.0, depois de spec própria:

- **Conteúdo jogado para fora da tela** (`position: absolute` com `left` ou
  `top` muito negativo): esconder, sem posicionamento geral. 3 livros do
  Standard Ebooks mostram hoje um título que deveria ficar oculto. Feito; ver abaixo.
- **Contadores** (`counter()`): 1 livro, com erro visível (sai `() `). Feito;
  o que falta está em "Contadores do CSS".
- **Tabelas:** largura de célula em `%` (feito; ver "`%` em célula e coluna") e
  o toque duplo que a amplia (feito; ver "Vista da tabela ampliada").

O resto está em "Fora da 0.3.0".

### `%` em célula e coluna (PR 10)

Feito, pelas regras da §4 da spec `2026-12-23-galley-030-sp8-recorte-design.md`.
Limites:

- **Conteúdo que sai da célula:** os `%` da tabela não contam se, em alguma
  célula dela ou das tabelas de dentro, um marcador de lista, recuo ou margem
  negativa passa do padding, ou se um bloco ou imagem tem largura em `%` que
  pode passar da célula (acima de 100%, em `calc`, ou com margem, padding ou
  borda somados), ou se há tabela com `table-layout: fixed` e largura em `%`
  dentro. Na dúvida, não contam. Os navegadores os aplicam, e o texto
  pode cobrir a coluna vizinha. Decidido em 2026-12-24: não cobrir vale mais que
  a proporção.
- **Rótulos e valores em duas células, com `<br>`:** se os rótulos quebram, os
  valores desalinham. No `7a633fee`:2 (PG), o "Total" fica linhas abaixo do valor
  dele. O Chromium faz o mesmo de 340 a 600 px: é a forma do livro.
- **`<colgroup width="10%">` por atributo** não vale; por CSS, vale.
- **`<colgroup>` com `width` e `<col>` dentro:** a `<col>` sem largura herda a do
  grupo; no Chromium, não.
- **`min-width` em px da célula é ignorado:** `width: 10%; min-width: 200px` dá
  40 px em 400; no Chromium, 200.
- **`min-width` e `max-width` da tabela são ignorados.**
- **Página contra rolagem, defeito anterior e sem relação com `%`:** numa tabela
  aninhada que não cabe, o layout pode diferir entre a página, a rolagem e a
  montagem em pedaços. Causa não investigada. Exemplo, em 200 px:
  `<table style="font-size:1.17em"><tr><td>a aaaaaaaaa</td><td>aaaaaaaaa</td><td><table><tr><td><table><tr><td colspan="2">aa aaaaaa</td><td>aa</td><td>aaaaaaaaa</td></tr></table></td></tr></table></td></tr></table>`
- **Células de `colspan` com `%` e px:** o que falta a elas é repartido por igual
  entre as colunas, como já era sem `%`; os navegadores repartem por tipo de
  coluna. Em 449 tabelas sorteadas, 17 saem diferentes do Chromium, todas com
  `colspan`.
- **Defeito anterior, sem relação com `%`:** com largura em px nas células, ceder
  padding pode estreitar a coluna de uma lista sem `padding` e pôr o marcador
  3 px fora da página (tabela da direita para a esquerda, em 340 px). Achado ao
  ampliar o fuzz; a mesma tabela falha sem nenhum `%`.
- **`%` não cede ao não caber:** se palavras se partem, a tabela segue o caminho
  de antes, sem os `%`.
- **Direita para a esquerda:** a tabela não é espelhada (a primeira coluna fica à
  esquerda), com `%` ou sem.

### Conteúdo fora da tela (PR 1)

`position: absolute` com `left` ou `top` de −900 px ou menos esconde o
elemento (spec `2026-12-23-galley-030-sp8-recorte-design.md`, §1).

- **Perda aceita:** o leitor de tela deixa de ouvir o título de colofão e da
  página de imprint dos livros do Standard Ebooks. O nome da seção continua no
  sumário.
- **Destaque salvo** no trecho escondido deixa de aparecer.
- **Não são pegos:** `position: fixed`, `right` ou `bottom`,
  `text-indent: -9999px`, `left: -100%` e `left: -100vw`.
- **`font-size` em `vw` com deslocamento em `em`:** o `em` segue a largura da
  tela, então o texto some ou aparece ao girar (`font-size: 5vw;
  left: -30em`). A regra só ignora o `vw` escrito no próprio deslocamento.
- **Caixa que o navegador mostraria:** a regra olha só o deslocamento. Uma
  caixa larga (`left: -1000px; width: 3000px`), ou dentro de ancestral
  posicionado ou sob `transform`, some mesmo que um navegador a mostrasse.
  Nenhum caso nos 320 livros públicos; reavaliar com o layout fixo.

## Espaço lateral de elemento em linha (0.3.0)

`padding` e `margin` laterais de `span`, `a`, `code`… entram no texto como
U+2060 com `letterSpacing` (`kInlineSpace`). Números do corpus de 320 livros
públicos. Fora:

- **`border` lateral em linha** (2 livros, 8 capítulos), **fundo** e borda em
  volta do elemento: o texto não tem suporte a caixa em linha; exige pintar um
  retângulo por linha. O espaço que a borda ocuparia também não entra.
- **`margin` negativa** (10 livros, 30 capítulos): só desconta do `padding` do
  mesmo lado; não aproxima nem sobrepõe texto.
- **`margin` e `padding` de `::first-letter` que não flutua** (5 livros, 53
  capítulos): ignorados.
- **Limites:** o espaço do começo (somados os elementos aninhados) que passa
  de metade da coluna da página, ou não cabe no bloco ou na célula, foi
  pensado para uma página mais larga e é descartado inteiro, com os outros de
  começo do mesmo parágrafo e `layout.contentLimited`; o do fim vai até a
  largura do bloco. O Chromium aplica os dois e deixa o texto passar da página
  (`margin-left: 21em` numa tela de telefone).
- **Célula cujo texto quebra:** o espaço do fim só vale na última linha do
  elemento, como no Chromium; uma linha do meio pode encostar na coluna ao
  lado (dois nomes do 46711 em 340 px).
- **Palavras coladas que não cabem na linha** (`<span>a</span><span
  style="padding-left:12em">b</span>`): a linha quebra antes do espaço; o
  Chromium passa da borda.
- **Recuo, espaço do começo e palavra que não cabem juntos na primeira
  linha:** a palavra é partida, para a linha não ficar só com o recuo; o
  Chromium a deixa passar da borda.
- **Custo de `span` colados** (milhares seguidos com espaço lateral, sem
  nenhum espaço em branco): linear, mas o texto é medido de 8 a 30 vezes. Cada
  linha cortada recomeça numa janela curta, que dobra até haver uma linha
  inteira depois dela. Em texto comum a quebra cai num espaço em branco e isso
  não ocorre.
- **Direita para a esquerda:** ali o espaço é um placeholder (o motor ignora o
  `letterSpacing` na escrita cursiva), e a linha pode quebrar entre ele e o
  texto. Escrita mongol e outras cursivas fora dos blocos hebraico e árabe
  não têm o espaço garantido.
- **`%` nas larguras mínima e máxima da coluna** vale 0, como nos blocos.

## Nota colada à palavra (0.3.0)

A palavra e a nota (`palavra<sup>1</sup>`) só se separam onde um texto comum
quebraria. Ficam de fora, por raros:

- **Não cabem juntas na linha:** a palavra é partida, menos quando é curta
  demais para isso (até três letras) ou em `white-space: pre` e `nowrap`. Aí a
  nota desce sozinha, como antes. Várias notas seguidas mais largas que a
  coluna também se separam entre si.
- **U+00A0 em coluna de tabela muito estreita** (poucas letras): quando nem a
  palavra cabe, ele pode ficar sozinho na linha, que parece vazia. Acontece
  também sem nota.
- **Parêntese aberto e espaço depois da nota** (`palavra<sup>1</sup>( outra`):
  a linha ainda pode acabar na nota. Um texto comum não quebraria ali, mas a
  medida para no primeiro espaço.
- **CJK:** a nota pode começar a linha, como o mesmo texto sem `vertical-align`
  no motor. Não foi comparado com o Chrome nem com o Kindle.
- **Custo:** linear, mas uma palavra só com milhares de notas, em coluna muito
  estreita, mede até cerca de 60 vezes os caracteres do texto comum.

## Fora da 0.3.0 (registrado em 2026-12-22)

O que foi conversado para a 0.3.0 e ficou para depois. Regra: item que sair do
escopo da 0.3.0 entra aqui, com o motivo.

Decidido com o usuário em 2026-12-24, ao fechar o escopo. Passa para a 0.4:

- **Valores de texto da editora na API (#118).** Só acrescenta; não quebra
  apps se vier depois.
- **Evento `ChapterUnavailable` e `unavailableChapterBuilder`** ("Capítulo
  indisponível na API"). O aviso padrão já funciona.
- **Ideias médias do ReadEra** ("Ideias do ReadEra 26.11"): ruby com vários
  pares, sumário pelos títulos, `pagesOf` em lote e o número da página de uma
  posição, `page-list` navegável, `poster` de vídeo. Grandes, com spec própria.
- **Leitura em voz alta além do que existe.** Pede desenho próprio.

A #66 (abrir no meio de uma seção em duas etapas) não tem decisão: conferir em
aparelho, junto com a medição.

Das issues #35, #39 e #40 (spec
`2026-12-22-galley-030-respostas-incertas-design.md`). O número da página de
uma posição e o evento `ChapterUnavailable` ficaram fora desses três PRs e,
em 2026-12-24, da 0.3.0 (abaixo). Também ficou para depois:

- **`unavailableChapterBuilder`** (o app desenha o próprio aviso): mexe na
  pintura e pede spec própria.
- **Arquivo que some com o livro aberto e o worker precisa ser recriado:** o
  erro final continua genérico (`WorkerFailedException`); a causa se perde no
  spawn. Raro, e mexe na supervisão.
- **Re-ancorar com o capítulo que falhou na etapa B e foi lido na C:** o
  acerto da C é descartado. Só acontece quando outra âncora pediu o capítulo.
- **Capítulo com tipo errado e ilegível na sondagem:** é entregue vazio, sem
  erro, e não entra em `skippedChapters`.

Da ampliação de tabelas (spec
`2026-12-23-galley-030-ampliar-imagem-tabela-design.md`):

- **Seleção, busca e destaques no `GalleyTableView`:** decisão do usuário para
  a primeira versão.
- **Tabela com `table-layout: fixed` não é alvo:** as células dela não são
  medidas, e medir custaria em todo livro (3 tabelas de 1 livro em 300).

Da comparação com o Kindle (0.2.5):

- **Tabela larga que encolhe a letra até caber, até um piso de tamanho, com
  botão de ampliar:** é o que o Kindle faz; o Galley cede o padding lateral das
  células e, se não basta, ainda parte palavras (PG 26688). Contraria a letra
  escolhida pelo leitor: decisão do usuário. Pesquisa:
  `.superpowers/release-0.3.0/pesquisa-tabela-larga.md`.

Do SP8, a reavaliar depois (livros que usam, em público 20 / Gutenberg 300 /
reais 30; os reais são poucos e parecidos entre si, então zero ali não garante
zero no público dos apps):

- **MathML:** 1 / 0 / 0. O texto sai em linha e a fração perde o sentido
  (10.281 fórmulas num livro técnico, 4.121 em duas dimensões; todas têm
  `alttext`, que hoje é ignorado). Primeiro passo possível: fração, índice e
  raiz em forma linear.
- **Layout fixo** (mangá, livro ilustrado): 4 / 0 / 0. Outro modo de render,
  projeto próprio. `rendition:*` já é lido e exposto; o livro reflui sem
  diagnóstico. Reavaliar se um app precisar.
- **Escrita vertical:** 2 / 0 / 0. Mexe em layout, posição, seleção e rolagem.
- **`position: absolute` geral:** 6 / 0 / 0, metade em layout fixo.
- **`display: flex`:** 1 / 9 / 0, e só 1 livro muda de aparência.
- **SVG vetorial** (em linha ou arquivo): 0 / 0 / 0. O SVG que só embrulha uma
  imagem já funciona.
- **`grid` e colunas CSS:** 0 / 0 / 0.
- **Tabelas complexas:** as demais lacunas listadas na seção do SP5.

### Rolagem progressiva (#134, #115)

- **Começar a montar o capítulo na posição de leitura:** hoje a montagem começa
  sempre no começo dele, e abrir no fundo de um capítulo longo espera tudo o que
  vem antes. Issue própria, aberta na entrega da 0.3.0.
- **Rolar além do texto antigo enquanto uma troca espera** (letra, margem, giro
  ou erro interno): a troca volta ao último texto mostrado no topo. Fora das
  faixas antigas montadas (a da tela e as vizinhas), o esqueleto lê o índice
  novo (`_pageOf` ignora a geração).
- **Fatia de 12 ms na abertura** (opção c): só depois de medir em aparelho. Na
  sonda, o meio cai de 17 para 7 quadros.
- **#66** (texto em duas etapas): some desde a 0.2.3 nas sondas; falta conferir
  em aparelho.
- **Tabela, float ou `inline-block` que ocupa o capítulo inteiro** ainda aparece
  só quando pronto.
- **Subir para um capítulo anterior ainda incompleto:** guardar a distância do
  fim, não a do começo.
- **Erro interno no meio do capítulo, no modo de páginas:** a página na tela e
  as vizinhas já montadas ficam com o texto do layout que falhou, e as outras
  vêm do layout simples: na passagem, texto pode repetir ou faltar. Já era
  assim antes da 0.3.0. Na rolagem está resolvido (`onPublishedReset`).
- **Erro interno com o capítulo na tela, na rolagem:** ao entrar o layout
  simples, a linha de leitura do quadro anterior vai ao topo da tela. Se estava
  cortada nele, o texto anda até uma linha, como numa troca de letra. Num
  arremesso, o pé da tela pode mostrar esqueleto antes da troca (visto a
  6.000 px/s com 4 quadros de espera).
- **Dois quadros perdidos quando sai a primeira faixa de um capítulo:** a fatia
  acaba ali, e o quadro seguinte passa sem trabalho até a vista pedir o resto.
  Num salto a 98% de um capítulo distante de 700 parágrafos, com letra 0,6, são
  31 quadros de esqueleto contra 29 antes da publicação em partes. Nas outras 19
  combinações de letra e profundidade medidas, igual ou menos (de 9 a 29).
- **Arremesso para cima no instante em que o livro abre**, por capítulos curtos
  (20 e 60 parágrafos): 2 quadros a mais com esqueleto a 4.000 px/s, e de 11 a
  16 a 40.000 px/s. Com o leitor parado por 10 quadros antes, a diferença é de
  no máximo 1 quadro. Para baixo, igual ou menos.
- **Fatia longa em capítulo enorme:** o que um float ou uma caixa de borda
  esquerda tracejada ou pontilhada segura sai de uma vez só, quando fecha. Na
  lista sem float a pior fatia cai no meio do capítulo, e a causa não foi
  investigada. Pior fatia em ms, em AOT, com orçamento de 4 ms (três voltas;
  "antigo" é o corte de uma vez no fim do capítulo). São números de PC: um
  celular é mais lento, e falta medir nele. Um quadro de 60 Hz tem 16,7 ms.

  | Forma | Itens ou parágrafos | Novo | Antigo |
  |---|---:|---:|---:|
  | Float com lista | 1.000 | 6 a 13 | 8 a 9 |
  | | 3.000 | 16 a 19 | 20 a 32 |
  | | 6.000 | 32 a 55 | 42 a 57 |
  | | 24.000 | 159 a 183 | 186 a 296 |
  | Lista sem float | 1.000 | 7 a 10 | 7 a 11 |
  | | 3.000 | 10 a 11 | 22 a 37 |
  | | 6.000 | 12 a 15 | 33 a 36 |
  | | 24.000 | 33 a 39 | 187 a 309 |
  | Caixa tracejada | 1.000 | 7 a 8 | 7 |
  | | 3.000 | 20 a 21 | 15 a 22 |
  | | 6.000 | 37 a 43 | 40 a 59 |
  | | 24.000 | 165 a 187 | 225 a 332 |
  | Parágrafos comuns | 100.000 | 14 a 22 | 608 a 730 |

  Uma corrida anterior, igual, deu até 290 ms na caixa de 24.000. Nos 320
  livros do corpus público (5.331 documentos), 14 documentos têm mais de 1.000
  parágrafos. Nenhum os tem dentro de um float nem de uma caixa tracejada ou
  pontilhada; um os tem numa caixa de borda lateral contínua, que não segura
  as faixas.

## Tamanho do pedaço muda a quebra de linhas (achado em 2026-12-23)

Defeito antigo, achado na revisão da rolagem progressiva (R1); não vem dela.
Com margem negativa enorme depois de um float, o mesmo capítulo quebra as
linhas de um jeito ou de outro conforme o tamanho dos pedaços em que o texto é
medido. Os pedaços seguem o orçamento de tempo, e refazer uma faixa que saiu da
memória usa os maiores: num capítulo acima do teto de memória, o texto pode
mudar de lugar ao voltar para ele.

- **Caso mínimo:** `<span style="float:right">aaaa</span>`, 41 palavras,
  `<div style="margin-top:-3000px"></div>` e mais 4 palavras.
- **Causa:** `FloatContext.release` esquece os floats acima da última altura
  medida, e o comentário dele já avisa que margem negativa que volta para cima
  não os vê. Essa altura depende do pedaço. Sem o `release`, o caso mínimo e os
  sorteados ficam iguais nos dois tamanhos.
- **Alcance:** 8 de 400 capítulos com CSS ao acaso; nenhum dos 5.314 capítulos
  de 320 livros públicos (4,4 milhões de linhas, tela de 340×600). Só a rolagem
  foi medida.
- **Ideia:** só soltar o float quando nada mais puder subir até ele (guardar os
  que terminam até uma tela acima, como no limite de subida da rolagem), ou
  fazer o piso não depender do pedaço. Medir o custo com muitos floats.

## Testes que dependem da carga da máquina (deixar robustos)

Pedido do usuário (2026-12-22): como nos outros flakes, tornar robustos, sem
afrouxar a garantia. Passam no CI e falham com a máquina carregada (carga de 40
a 60).

- **`continuous_animation_widget_test.dart`, "guarda do livelock … três viradas
  seguidas no paginado"** (`Expected: 3, Actual: 0`). Falhou 5 de 6 na 0.2.4 e
  6 de 6 na main de 2026-12-22: não vem da 0.2.5. O limite é de 10 quadros, mas
  cada quadro do teste espera 5 ms reais, então o worker tem só uns 50 ms de
  relógio para responder. Ideia: contar os quadros a partir da resposta do
  worker, ou usar a fonte de capítulos falsa com resposta controlada.
- **`example/test/reader_page_test.dart`, "toque no centro alterna as barras":**
  relógio real (binding ao vivo). As barras somem sozinhas em 3 s, e abrir o
  livro sob carga pode passar disso. Em "mudar o tema não muda a página" foi
  isso, confirmado: o toque que as traria de volta caía no meio da virada, que
  o engole; o teste agora espera a virada acabar, e pedir as barras já
  visíveis recomeça os 3 s. Ideia para o outro: abrir o
  livro antes de contar o tempo, ou injetar a duração.
- **`scroll_fling_blank_strips_widget_test.dart`, "capítulo longo a 8.000 px/s,
  montagem 5× mais cara, no tempo real":** falha sob carga também na main (1 em
  2). Mede a fatia no relógio real; já vale o menor máximo de até 5 rodadas.
