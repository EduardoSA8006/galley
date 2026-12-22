# Galley — Subprojeto 5: Layout e paginação

- **Data:** 2026-11-26
- **Status:** aprovado (2026-11-26)
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md` (§7 etapa 4, §8 item 5)
- **Depende de:** SP1 (Container), SP2 (Benchmark), SP3 (Documento) e SP4 (Estilo), mergeados.
- **Dados:** sonda de texto do Flutter em `~/Documentos/projetos/flutter-contrib/LAYOUT-probe.md` (resumo na §2); levantamento de CSS em `dados/2026-11-25-levantamento-css.md`.

## 1. Intenção

Transformar o `StyledDocument` do SP4 em **páginas prontas para pintar**: decidir onde fica cada caixa, cada linha de texto e cada imagem, e em que página. O layout roda no isolate raiz (medir texto exige `dart:ui`, pai §7), em fatias que nunca travam a tela, e oferece os três modos de leitura: uma página, duas lado a lado e rolagem contínua.

A posição de leitura continua em termos do documento (caminho na árvore + deslocamento), nunca em número de página, para sobreviver a repaginação.

## 2. O que a sonda mostrou (2026-11-26, Flutter 3.47.5 e 3.50.1, fontes reais)

| Pergunta | Resultado |
|---|---|
| Hífen em U+00AD | 3.47 quebra mas não desenha; 3.50 desenha (`Hyphens.manual`) sem contar a largura (passa a margem 3–4 px, justify errado). Sem hifenização automática. |
| Cortar parágrafo entre páginas | Viável: linhas contíguas (erro < 0,001 px), soma das alturas = altura do parágrafo, clip + translate desenha um intervalo de linhas. O clip vai na borda da página (acentos vazam 7–15 px da caixa da linha). `getLineBoundary` é O(n) por chamada; usar `getLineNumberAt` + busca binária. |
| Custo (AOT, profile) | Parágrafo de 150 palavras ≈ 265 µs (35 µs com cache do Skia); palavra isolada ≈ 15 µs (por palavra é 7,6× mais caro que o parágrafo); relayout em outra largura ≈ 21 µs. |
| Recursos | Justify vai às bordas, mas guloso (espaço esticado até 10,7×); letter/word spacing exatos; text-indent só por placeholder; placeholders servem para imagem em linha e ruby; bidi correto em `getBoxesForRange`; CJK respeita kinsoku básico (não o estrito: ャっー podem iniciar linha); fallback por trecho, sup/sub e decorações funcionam. |
| Determinismo | Métricas idênticas entre execuções, processos, JIT/AOT e versões — cache por hash é seguro, desde que o fallback de fonte seja sempre declarado. |

## 3. Metas

1. **Layout de caixas** para livros de texto corrido: blocos com colapso de margens, texto em linha, `inline-block`, listas com marcador, imagens, tabelas simples, floats, `display: none`.
2. **Texto pela abordagem híbrida** (§7): `Paragraph` do Flutter por bloco; hifenização, hífen desenhado, recuo e corte entre páginas pelo Galley.
3. **Hifenização própria** (Liang, padrões TeX) para pt, en, es, fr e de, escolhida pelo `lang` do elemento.
4. **Fragmentação em páginas** respeitando `break-*`/`page-break-*`, órfãs e viúvas, título nunca sozinho no pé da página e imagens nunca cortadas.
5. **Três modos de leitura:** página única, duas lado a lado e rolagem contínua, sobre o mesmo motor.
6. **Layout em fatias** no isolate raiz (~4 ms por quadro), à frente da página visível, com o livro inteiro paginado em quadros ociosos; **índice de páginas** compacto e **estimativa** em isolate para total de páginas e progresso imediatos.
7. **Saída para o SP6:** lista de itens de pintura por página.
8. **Benchmark expandido** e **gate `ab` robusto ao layout do código AOT** (primeira tarefa, pedido do usuário).

## 4. Não-metas

- Pintar, widget, controller e gestos (SP6).
- Seleção, CFI, busca, TTS e notas de rodapé (SP7) — o layout só garante que o mapeamento posição ↔ caixa existe.
- `position: absolute/fixed`, flex, grid, texto vertical, tabelas complexas (SP8): desenhados como blocos comuns, com diagnóstico.
- Kinsoku estrito do japonês e justificação de qualidade tipográfica (Knuth-Plass): evolução futura dentro da abordagem C (§7).
- Página em branco para que capítulos comecem à direita no modo lado a lado.

## 5. Anti-metas

- Travar a interface: nenhuma fatia de layout passa do orçamento por quadro.
- Guardar objetos de texto do Flutter do livro inteiro na memória.
- Número de página como posição de leitura.
- Cortar uma imagem ao meio, deixar uma linha órfã/viúva ou um título sozinho no pé da página quando havia outra opção.
- Hífen fora da margem ou justificação quebrada nas linhas hifenizadas.
- Regressão invisível: lógica de layout sem medição determinística no CI.

## 6. Restrições

- Herdadas: só `GalleyException` escapa; recuperáveis viram `Diagnostic`; dependências de runtime só `xml` e `meta` (padrões de hifenização são dados embutidos, não dependência); docs/commits em pt-BR; feature-first (`lib/src/features/layout/`, camadas `data`/`domain`).
- *(Ruling F-25)* O pubspec ganha `flutter: sdk: flutter`: o Galley é pacote Flutter (spec pai §1) e medir texto exige `dart:ui`. É o SDK, não um pacote do pub; `dart:ui` fica confinado aos arquivos `data/flutter_*` do layout.
- Roda no isolate raiz (plano B do pai). A lógica de layout depende de um **medidor de texto abstrato**; só a implementação real usa `dart:ui`.
- Gates do SP2 valem; o gate de instruções roda em Dart puro, sem `dart:ui` (por isso o medidor abstrato, §8.9).
- Teto de 2 MiB no APK: os padrões de hifenização contam; medir no job `size`.
- Flutter mínimo 3.47 (pubspec): o desenho do hífen não pode depender do `Hyphens.manual` do 3.50.

## 7. Abordagens

| Abordagem | Trade-off | Decisão |
|---|---|---|
| A) Um `Paragraph` por bloco, o Flutter quebra linhas e pronto | simples e rápido; sem hífen visível (3.47) ou com hífen fora da margem (3.50), recuo precário, justify fraco | descartada |
| B) Quebrador de linhas próprio medindo palavra por palavra | controle total; 7,6× mais caro e obriga a refazer bidi, CJK e fallback | descartada |
| **C) Híbrido** | `Paragraph` por bloco cuida de forma, bidi, CJK, fallback, placeholders e decorações; o Galley cuida de hifenização, desenho do hífen (linha hifenizada montada como `Paragraph` próprio com `-` e `wordSpacing` para justificar — confirmado na sonda nas duas versões), recuo por placeholder e corte entre páginas por linha | **escolhida pelo usuário** |

Evolução prevista dentro de C, se a qualidade do justify ou o kinsoku estrito virarem requisito: quebrador próprio medindo a linha inteira com `getBoxesForRange`, pintando um `Paragraph` por linha (mantém o bidi do Flutter).

## 8. Desenho

### 8.1 Modos de leitura (decisão do usuário: os três)

- **Página única:** o layout preenche a caixa da página e corta.
- **Duas lado a lado:** duas páginas comuns por vista, sem layout próprio. Ordem pela direção de progressão do livro (`page-progression-direction` do spine; `rtl` põe a primeira página à direita).
- **Rolagem contínua:** o mesmo motor fragmenta em faixas da altura da tela (virtualização); quebras forçadas da editora viram espaço, sem página nova. *(Rulings F-24/T13)* O espaço é de `2em` da fonte da raiz. As faixas são por capítulo (a última de cada um é mais baixa). O capítulo atual fica inteiro posto e as faixas são fatias dele, sem layout por faixa; os capítulos fora de `atual ± 1` são descartados. Acima de 2.000 parágrafos o capítulo não fica inteiro: uma faixa fora da janela é refeita do início do capítulo (pendência).
- **Capítulos:** cada item do spine começa em página nova; sem página em branco para alinhar à direita.

### 8.2 Árvore de caixas

Construída do `DocumentTree` (SP3) com o `StyledDocument` (SP4): `display` calculado decide bloco, em linha, `inline-block`, item de lista, tabela/linha/célula, nenhum. Margens verticais colapsam pela regra do CSS. Pseudo-elementos `::before`/`::after` com texto viram conteúdo em linha; `::first-letter`/`::first-line` aplicam o estilo ao trecho. `position`, flex e grid fora do escopo viram bloco comum com diagnóstico `layout.unsupported`.

### 8.3 Texto (abordagem C)

- Cada bloco com conteúdo em linha vira um parágrafo de layout: trechos com estilo (`pushStyle`), placeholders para imagens em linha, `inline-block`, ruby e o recuo da primeira linha.
- **Fallback de fonte sempre declarado** (lista da família calculada + genéricas mapeadas pelo app), para o determinismo do cache.
- **Hifenização:** pontos de quebra pelos padrões TeX (Liang) do idioma do elemento, inseridos como U+00AD antes de montar o parágrafo, só onde `hyphens: auto` (e sempre os U+00AD já presentes no texto, com `hyphens: manual`).
- **Linha hifenizada:** quando a linha termina num U+00AD, ela é remontada como um `Paragraph` próprio com o texto da linha + `-`, e justificada por `wordSpacing` calculado. O hífen fica dentro da margem nas duas versões do Flutter.
- **Recuo da primeira linha** por placeholder de largura do `text-indent`.
- **`vertical-align`** sub/sup por placeholder ou recurso de fonte, conforme o valor.
- **Fontes do livro:** o layout registra sob demanda (`loadFontFromList` no raiz) as `@font-face` usadas no capítulo, filtrando `format()` inutilizável (pendência do SP4).

### 8.4 Imagens, tabelas e floats

- **Imagens** em bloco e em linha, reduzidas para caber na largura e na altura da página mantendo a proporção; nunca cortadas entre páginas. Dimensões vêm do cabeçalho da imagem (sem decodificar), via recurso do `EpubBook`.
- **Tabelas simples:** algoritmo de largura automático e `table-layout: fixed`, `colspan`/`rowspan`, bordas separadas e colapsadas. Uma linha da tabela não é cortada entre páginas, salvo se sozinha for maior que a página (aí corta entre linhas de texto das células).
- **Floats** esquerda/direita com o texto contornando (linhas encurtadas ao lado do float) e `clear`. Float maior que o espaço restante vai para a próxima página.

### 8.5 Fragmentação

- `break-before/after/inside` e os equivalentes `page-break-*`.
- **Órfãs e viúvas** (`orphans`/`widows`, padrão 2): o corte de parágrafo escolhe uma linha que respeite os dois. *(Onda final, F-17)* As quebras não dependem do tamanho do pedaço em que o parágrafo é medido (nem, portanto, do orçamento): um pedaço que não termina o parágrafo guarda `widows − 2` das linhas aceitas para o seguinte (a medida truncada já deixa a última de fora), e é medido de novo, maior, se tiver linhas de menos; as comparações de interseção vertical com floats usam a folga comum do layout (`kLayoutEpsilon`, 0,01 px). `chunk_invariance_test.dart` exige páginas idênticas entre pedaços de 6000, 1500, 700, 200 e aleatório.
- **Título nunca sozinho no pé da página** (`h1`–`h6`, ou `break-after: avoid`): vai junto com o primeiro bloco seguinte.
- **Imagens e `break-inside: avoid`** não são cortados; se não couberem nem numa página inteira, são reduzidos (imagem) ou cortados como último recurso (bloco).
- **Corte de parágrafo** pela linha: o fragmento guarda o intervalo de linhas; o clip é feito na borda da página, não da linha (acentos vazam da caixa da linha).
- *(Rulings T21b)* **Nada fica fora da largura da página.** `white-space: nowrap`/`pre` quebram quando a linha não cabe: primeiro nos U+00A0 (como `pre-wrap`), e em qualquer ponto só quando uma palavra sozinha não cabe. Isso diverge do navegador, como o `overflow-wrap` dos leitores. Margens, padding, `border-spacing`, `text-indent` e margens negativas são limitados até o conteúdo caber, com `layout.contentLimited` (info). Uma só função trava todo item no intervalo absoluto da página. Só o que não cabe nem na página inteira (glifo, átomo) é cortado, com `layout.oversizedContent`. Uma fatia de caixa com pintura visível (fundo ou borda) é conteúdo: a página sai mesmo sem texto. *(Ruling T20 fix)* O corte de página nunca fica abaixo do pé quando há pintura entre o pé e ele: um bloco decorado que atravessa o pé corta no pé, um que começa entre o pé e o corte corta no começo dele (a margem antes é truncada); a unidade que não cabe abaixo da borda/padding de cima vai para a página seguinte. Uma caixa decorada sem conteúdo (`<hr>`, `div` só com borda/fundo) é uma unidade de até uma página: se não cabe no resto, vai inteira para a seguinte — também quando é mais alta que o resto da página (o CSS a partiria ali; aqui o resto da página fica em branco e ela começa na seguinte, partida a partir dela). O keep do título passa por ela (título + `<hr>` não ficam sozinhos no pé). Teto (Ruling T20 r2): no máximo 64 páginas seguidas só com fatias de borda/padding/fundo (começo ou fim de caixa, altura mínima) — o mesmo teto do conteúdo local; o resto é pulado com `layout.oversizedContent` na faixa do elemento, e o conteúdo segue na página seguinte, sem se perder.
- *(Correção de 2026-12-17, análise do `wide`)* **`inline-block` mais alto que a página é partido, não cortado.** O corte do átomo acima descartava o resto dele, e no Project Gutenberg o átomo é o poema, o índice ou a coluna inteira (`.poem { display: inline-block }` num contêiner centralizado): 2.210 nós de texto sumiam em 5 dos 300 livros. A linha do fluxo principal só com átomos e branco é partida entre os itens deles (linhas, imagens, fragmentos), como a linha de tabela maior que a página; o conteúdo do átomo não tem teto de páginas (um teto em páginas dependeria da fonte e da tela); só o vão de borda/fundo dentro dele tem o de 64 páginas. O CSS Fragmentation deixa o navegador tratar o átomo como monolítico, recortado ou fatiado pela borda da página (fatia que pode cortar uma linha ao meio); os leitores em WebView (Readium, Apple Books) herdam o motor. Partir entre linhas não perde texto e não corta glifo. Continuam cortados como último recurso: a linha com texto visível ao lado do átomo, o átomo aninhado e o item interno maior que a página (`docs/PENDENCIAS.md`).
- *(Rulings T17b–T17e)* **Nada fica acima do topo da página.** Uma só trava vertical, `_intoPageV`, em coordenadas **absolutas** da página e simétrica à horizontal: só age quando um fragmento sairia acima do topo da área da página (nunca no meio da página e nunca pelo topo do contêiner local); a margem negativa é reduzida o necessário, com `layout.contentLimited`. Ela substitui as travas locais. Linhas de tabela e floats do fluxo principal são travados ao serem posicionados, e o corte é refeito a partir da posição travada; *(onda final)* a trava olha o conteúdo inteiro, aninhado inclusive (float em float, tabela ou float em célula, átomos em linha e legendas); *(onda A2)* no fluxo principal, a linha cujo átomo tem conteúdo acima dela, a tabela cuja legenda o tem e a legenda alta descem do mesmo modo, antes do corte, e a linha com esse conteúdo no topo da página conta como no topo dela; átomo e legenda com o conteúdo mais de uma página acima da própria caixa perdem as margens verticais negativas (como as de bloco num contexto local); a altura do conteúdo de uma caixa nunca é negativa; a página só move algo ao ser montada como rede de segurança, e o que isso leva além do pé sai com `layout.oversizedContent` (a rede também dispara para float com margem própria de mais de uma página e para átomos aninhados cuja subida somada passa de uma página, por exemplo 3 × −280 px, que saem diagnosticados); o float desce com a caixa inteira (o espaço vazio fica acima dela, não dentro). Nenhum avanço de cluster ou espaço fica abaixo de 0 e nenhuma linha tem largura negativa (`letter-/word-spacing` negativos limitados, `contentLimited`). Imagens entram na trava horizontal e são limitadas à página, não ao contêiner.
- *(Onda final, doc 589)* **O corte não atravessa linha já posta.** Margens negativas sobrepõem linhas de blocos diferentes. Qualquer que seja a fonte do corte (candidato, fim de float, fatia), um ponto que deixaria uma linha do fluxo principal perdendo uma parte (indo para a página seguinte com o topo acima do recorte, ou ficando nesta passando do pé) recua para o topo dela; se esse topo é o da página, o corte avança para o pé da linha e só avança dali em diante. O corte fica sempre abaixo do topo da página (progresso). Uma cascata de linhas sobrepostas mais alta que a página é cortada no fim, como último recurso, com `layout.oversizedContent` na faixa da linha cortada. A linha que pediu o corte e ficou acima do topo da página nova recomeça no topo dela (`layout.contentLimited`).
- *(Ruling T17e)* **`clear` no clearfix.** O `clear` de `<br>` e de pseudo-elemento (inclusive `content:""`, oculto ou não) vale no layout como um bloco vazio só com o `clear` (*clearance*): o bloco que contém os floats cresce até o fim deles e pinta o fundo e a borda, como no CSS. O `clear` dentro de um float só vale para o float. O verificador (§8.13) só deixa um bloco só com floats colapsar se nenhum descendente em fluxo nem pseudo-elemento tem `clear`.
- *(Ruling T17d, P1)* **Conteúdo de altura ~0 é um ponto.** Linha, legenda ou decoração de altura ~0 (`font-size` 0 ou 1e-9 px, `line-height: 0`) vale pelo topo: fica na página onde o topo cai, e um ponto exatamente no pé é o topo da página seguinte. Layout e verificador usam a mesma regra; um ponto no fim de um float estende o fim dele para os cortes.
- **Tetos de páginas.** Um float mais alto que a página mostra no máximo 64 páginas; o resto não é mostrado, com um só `layout.oversizedContent` (info) no float, "o resto não é mostrado", cuja faixa vai do primeiro conteúdo perdido (posto além do teto ou não posto pelo teto local) ao fim do float (o resto da caixa fica isento só como caixa). Partido entre páginas sem nada além do teto, nada se perde: só `layout.contentLimited` (info). Uma linha ou célula de tabela também tem teto de 64 páginas de altura natural, e o vão até o próximo item de uma célula além dele não ocupa espaço. O teto de 64 páginas seguidas só com fatias de borda/padding/fundo (acima) vale **por sequência**: k unidades de conteúdo separadas por margens enormes dentro de uma caixa decorada dão até 64·k páginas, linear no conteúdo.

### 8.6 Layout em fatias e índice de páginas

- **Orçamento** de ~4 ms por fatia; o layout é retomável (cursor por bloco e por linha) e para antes de estourar.
- **Prioridade:** páginas à frente da posição atual primeiro (e as de trás que a janela guarda, para voltar); o resto do livro em quadros ociosos.
- **Índice de páginas** *(Ruling T12: modelo de faixas)*: por página, o capítulo, o início e as **faixas de posições do documento que ela mostra** (pares `[início, fim)` de (nó, deslocamento), compactas, em arranjos tipados), guardado para o livro inteiro. O nó é o índice em pré-ordem; o caminho por filhos sai de `pathOf` (para o CFI do SP7).
  - `pageOf(posição)` dá a página que **mostra** a posição. Se duas mostram, vale a primeira. Uma posição não mostrada vai para a página da próxima posição mostrada.
  - `positionOf(página)` dá a menor posição **em fluxo** que a página mostra. Células de tabela contam como fluxo; floats ficam de fora. Sem nada em fluxo, vale a menor posição mostrada.
  - Assim a ida e volta (`pageOf(positionOf(p)) == p`) e a repaginação valem por construção, com floats e células em qualquer ordem. "Só o ponto onde começa" não garantia isso: um float ou uma célula partida repetiam o início.
- **Janela de memória:** objetos `Paragraph` e listas de pintura só para as páginas perto da posição atual; fora da janela, recria pelo índice (relayout é barato). *(Revisão final, B-I1)* A janela é `[atual − 1, atual + 2]`; no lado a lado, `atual − 2` (a vista anterior inteira, com o foco na primeira página da vista). Como o fluxo não retoma no meio do capítulo, uma página fora da janela é refeita do início dele; ao refazer até a página `k`, as páginas de `k − max(4, k/2)` a `k − 1` ficam numa reserva (teto de 512 parágrafos e 64 páginas), para ler para trás não refazer a cada virada. A reserva sai quando o foco passa de `k` (um salto seguido de leitura para a frente não a mantém).
- **Cache por capítulo**, chave = (hash dos estilos do capítulo, largura, altura, modo, preferências que afetam layout). Mudar fonte/tamanho/espaçamentos invalida; mudar só o tema não refaz layout.
- **Repaginação** depois de mudança de preferência ou de tamanho mantém a posição de leitura (ponto do documento), não o número da página.

### 8.7 Estimativa em isolate

Larguras médias por caractere calibradas com medições reais do raiz (por família/tamanho/peso), aplicadas ao texto dos capítulos ainda não paginados, dão **total de páginas e progresso** imediatos. Os números são corrigidos conforme o layout exato avança, e a estimativa nunca é usada como posição. *(Revisão final, carry T14)* Depois de `reconfigure`, até chegar uma estimativa nova, a antiga é reescalada pela razão entre as capacidades da área de conteúdo (linhas por página × caracteres por linha, cada um no mínimo 1, com linha de 1,2 × 16 px e caractere de 0,5 em), com teto de 10¹² páginas por capítulo: uma área menor que uma linha não multiplica as páginas sem limite.

### 8.8 Saída para o SP6

Por página: lista de itens de pintura em coordenadas da página — trechos de texto (referência ao parágrafo e intervalo de linhas, deslocamento, clip), imagens (recurso, retângulo), fundos e bordas (retângulo, cor, estilo), marcadores de lista. Mais o mapeamento caixa ↔ ponto do documento necessário ao SP7. A forma exata da API pública é do SP6.

### 8.9 Medição de desempenho

- **Medidor de texto abstrato** (`TextMeasurer`): o algoritmo de layout (caixas, fragmentação, órfãs/viúvas, floats, tabelas, hifenização) só fala com ele. Implementações: real (`dart:ui`) e **falsa determinística** (avanço fixo por caractere, métricas fixas) para testes e para o gate de instruções em Dart puro — quase toda a lógica de layout fica medida com precisão a cada PR.
- **Modo novo no benchmark** para o custo real do texto do Flutter: um app Linux em modo profile no CI, base × PR no mesmo esquema de rodadas e intervalo de confiança do `ab`.
- **Gate `ab` robusto ao layout do código AOT** (primeira tarefa): base e PR medidos com alguns deslocamentos de código diferentes e comparados pela mediana, para que a CPU sorteada pelo runner não reprove o PR sem motivo (casos vistos no SP4: `deobfuscate-idpf`, `decode-text-utf16`, `nav/opf/ncx-parse-large`, `open-fonts-idpf`). Os benchmarks sensíveis entram em `docs/PENDENCIAS.md` até o gate novo provar que os estabilizou.
- **Suítes:** layout de capítulo grande sintético, repaginação após trocar tamanho, fragmentação com muitas quebras/órfãs/viúvas, tabela grande, hifenização de texto longo; macro por livro `hm/*`; `wide` passa a paginar o spine (com o medidor falso) e reprova em erro interno ou em falha de conservação (§8.13).
- **Contadores determinísticos:** bytes do índice de páginas por página e tamanho da janela de memória, com tetos calibrados.

### 8.10 Onde a etapa se encaixa

- **Feature nova:** `lib/src/features/layout/` (`domain`: caixas, fragmentação, índice de páginas, itens de pintura, `TextMeasurer`; `data`: medidor real com `dart:ui`, hifenização e padrões, leitura de dimensões de imagem).
- **Entradas internas** *(nomes finais no plano)*: um paginador por livro, que recebe `StyledDocument`s, o tamanho da página, o modo e o medidor, e expõe "paginar até a posição X dentro do orçamento", índice de páginas, página N como itens de pintura e posição ↔ página.
- **Diagnósticos** `layout.*` (lista no plano): `layout.unsupported`, `layout.imageUnreadable`, `layout.hyphenationUnavailable`, `layout.oversizedContent`, `layout.internalError`. *(Revisão final)* `layout.oversizedContent` é sempre `info`, como `layout.contentLimited`: é o corte de último recurso quando a página é menor que algo indivisível, depende da tela e não de defeito do livro (`warning` fica para recurso ausente ou ilegível).
- **Erro interno** marcado no resultado e o capítulo cai para um layout simples (blocos de texto sem estilo), como no SP3/SP4.

### 8.11 Testes

- Algoritmo com o medidor falso: colapso de margens, listas, `inline-block`, floats e `clear`, tabelas (largura automática, `colspan`/`rowspan`), cada regra de fragmentação (órfãs, viúvas, título no pé, `break-*`, imagem que não cabe).
- Hifenização: listas de palavras de referência por idioma (padrões TeX), `hyphens: none/manual/auto`, idioma ausente.
- Linha hifenizada: hífen dentro da margem e linha justificada às bordas (teste com `dart:ui` real em `flutter test`, fontes reais carregadas).
- Corte de parágrafo entre páginas: união dos fragmentos = parágrafo inteiro, sem linha duplicada nem perdida.
- Modos: lado a lado com `rtl`; rolagem contínua sem páginas forçadas.
- Fatias: nenhuma fatia passa do orçamento (com medidor falso de custo controlado); posição de leitura preservada após repaginar.
- Robustez: documento de 10.000 níveis e capítulos enormes sem recursão nem tempo superlinear; fuzz de estilos extremos (tamanhos 0 e enormes, larguras negativas, `calc` simbólico) sem exceção.

### 8.12 Decisões após a revisão do construtor *(chamadas minhas)*

1. **Parágrafo partido num ponto do texto** (mecanismo único para float, hífen e parágrafos gigantes): mede-se o bloco numa largura, guardam-se as linhas aceitas, e o restante do texto, a partir do início da linha seguinte, vira um `Paragraph` novo noutra largura. O corte é sempre em fronteira de linha, com a direção do parágrafo (`dir`) declarada explicitamente nos dois pedaços — o reordenamento bidi é por linha, então nada visível se perde; o que se perde é só a escolha de quebra ótima entre os pedaços.
2. **Float:** linhas ao lado do float medidas na largura estreita; ao passar do float, o restante segue pelo mecanismo 1 na largura cheia.
3. **Linha hifenizada:** o bloco é medido na largura cheia. Para cada linha que termina em U+00AD, se `largura da linha + hífen ≤ largura`, só essa linha é remontada com `-` (e justificada por `wordSpacing`); se não couber, essa linha é refeita na largura menos o hífen e o restante segue pelo mecanismo 1. As linhas sem hífen não são remontadas.
4. **Orçamento de ~4 ms é meta, não limite rígido:** uma chamada de `layout` não é interrompível. O paginador para entre blocos quando o orçamento acaba; parágrafos acima de um limite de tamanho (calibrado; ordem de 1.000 palavras) são medidos em pedaços pelo mecanismo 1 para caber no orçamento. Estouros são contados num contador do benchmark.
5. **Rolagem contínua:** as bordas entre faixas são invisíveis — o conteúdo corre direto, as regras de fragmentação (órfãs, viúvas, título no pé, imagem inteira) não se aplicam, e as faixas existem só para virtualização. Capítulos seguem em fluxo contínuo, separados por um espaço vertical.
6. **Fronteira com o SP6:** o SP5 entrega o paginador por livro com um **provedor de capítulos** (função assíncrona que devolve `ParsedDocument` + `StyledDocument` de um item do spine) e o passo retomável com orçamento. O worker em isolate, o agendamento por quadro (`SchedulerBinding`, quadros ociosos) e a política de retenção são do SP6. O paginador mantém árvore e estilo só dos capítulos da janela atual e pede os outros de novo ao provedor quando precisar.
7. **Licenças de hifenização:** padrões com licença permissiva (MIT, BSD, "livre distribuição") entram direto; padrões LPPL entram sem modificação, em arquivo separado com a licença e o aviso de origem (a LPPL permite redistribuir sem modificar). Idioma cuja licença não permita redistribuição fica sem hifenização, com diagnóstico `layout.hyphenationUnavailable`, e entra em `docs/PENDENCIAS.md`.
8. **SVG:** no SP5 entra o padrão de capa — `<svg>` cuja única coisa visível é um `<image>` — tratado como imagem, com tamanho pelo `viewBox`/`width`/`height` e `preserveAspectRatio`. `<img src="x.svg">` e SVG geral são lidos só no tamanho (para reservar espaço) e pintados pelo SP6/SP8; diagnóstico se não puderem ser pintados.
9. **Fallback final de fonte:** depois das famílias do livro e das genéricas mapeadas pelo app, vale o fallback do sistema. O cache de layout é local ao aparelho, então o determinismo exigido é por aparelho; os testes declaram fontes explícitas.
10. **Modo Flutter do benchmark** começa **informativo** (como o `compare`); vira gate só depois de mostrar estabilidade, por decisão registrada.
11. **Ruby está no escopo** (CJK horizontal é meta da 1.0 e é central em light novels): placeholder com o texto base e o texto ruby (`rt`) acima, com testes.

### 8.13 Conservação de elementos *(Rulings T21/T21b, pedido do usuário: "comer elementos não pode passar")*

- **Verificador** (`lib/src/features/layout/domain/conservation.dart`, `@internal`, sem `dart:ui`). Percorre a `DocumentTree` e o `StyledDocument` sem passar pela árvore de caixas e confere, por capítulo:
  - cada caractere visível coberto uma vez por um `PositionSpan` dentro de uma linha de fato pintada; na vertical, um trecho só conta como coberto se aparece inteiro em alguma página ou se as partes visíveis dele nas páginas somam a altura dele (−0,5 px): uma linha cortada na borda de cima ou de baixo, sem o resto em outra página, é falta;
  - imagens, fundos e bordas por nó (sem buraco entre páginas e com a altura mínima do estilo);
  - marcadores de lista e texto gerado.

  Também exige que cada item caiba inteiro na largura da página.
- **Isenção estreita:** só o `layout.oversizedContent` (corte de último recurso) isenta, e só a faixa exata que ele carrega na `location` (nó + `&range=`): a linha, o átomo ou, quando o corte pode cair em qualquer parte de uma linha/célula/tabela (tabela larga demais, linha ou célula de tabela, linha de legenda), a faixa da subárvore dela. Sem faixa, isenta só o próprio nó. `layout.contentLimited` (limitado sem corte) não isenta nada.
- **Continuidade por página** *(Ruling T20 fix)*: o que um fragmento de fundo/borda põe abaixo do recorte tem de aparecer na página seguinte (fragmento refeito: nada passa do pé, salvo o último; fragmento deslocado, como float e faixa de rolagem: o que fica acima do recorte é o que as páginas anteriores mostraram). A altura mínima só é cobrada de caixas cujo meio pinta (fundo, bordas laterais). Isenção (Ruling T20 r2): a falta de continuidade ou da borda de cima de uma caixa vira exceção só quando, na página do fragmento (ou, para a borda de cima, na anterior), há uma posição sob um corte **vertical** de último recurso (linha, átomo, célula ou float mais alto que a página — nunca os cortes só horizontais — linha ou tabela mais larga que a página —, marcados com `&axis=x` na `location`) **dentro da subárvore da própria caixa**: a caixa em volta do conteúdo recortado vai junto com o recorte.
- Ligado aos fuzz de fragmentação, aos livros `hm/*` nos três modos e ao `wide` do noturno. Uma falha reprova (é bug do Galley).

### 8.14 Limites com perda e diagnóstico *(rulings T3, T7, T15)*

Tetos contra entrada hostil ou absurda em que parte do conteúdo **se perde de propósito**, sempre com diagnóstico (nunca em silêncio). São decisões de escopo, não defeitos:

- **64 níveis de elementos em linha abertos ao mesmo tempo** num bloco (`kMaxInlineNesting`): além deles o elemento não abre `InlineStart`/`InlineEnd`, e a decoração (fundo, borda, padding) dos níveis mais fundos se perde; o texto continua. `layout.unsupported`.
- **1000 colunas por tabela** (`kMaxTableColumns`): células que começariam além do teto saem e o `colspan` é cortado no teto. `layout.unsupported`.
- **Imagem com lado acima de 100.000 px** no cabeçalho: tratada como lixo, tamanho desconhecido. `layout.imageUnreadable`.
- **Arquivo de fonte acima de 32 MiB** não é carregado, e **mais de 512 faces `@font-face`** por livro: as demais são ignoradas (vale o fallback). `layout.fontUnusable` (info), uma vez por arquivo e uma vez pelo teto de faces.

## 9. Decisões do usuário (registradas)

- Os três modos de leitura na 1.0: página única, duas lado a lado e rolagem contínua.
- Abordagem C (híbrida) para o texto.
- Escopo de caixas e fragmentação da §8.2–8.5, como proposto.
- Layout em fatias, índice de páginas, cache, estimativa, saída por itens de pintura, hifenização Liang e medição com medidor abstrato + modo Flutter no benchmark, como propostos.
- Gate `ab` robusto ao layout do código AOT entra como primeira tarefa do SP5.
- Contribuição ao Flutter sobre a largura do hífen em paralelo (fora deste spec).

## 10. Chamadas minhas (para revisão)

- Sem página em branco para capítulo começar à direita.
- Quebras forçadas viram espaço na rolagem contínua.
- Imagem que não cabe na página é reduzida, nunca cortada.
- Linha de tabela só é cortada se sozinha for maior que a página.
- Orçamento de ~4 ms por fatia; uma página atrás mantida na janela (no lado a lado, a vista anterior inteira), mais a reserva do refazer (§8.6).
- Mudança só de tema não refaz layout.
- Padrões de hifenização embutidos como dados, com licença conferida (compatível com BSD-3) antes de entrar; tamanho medido no job `size`.
- `position`/flex/grid como bloco comum com diagnóstico até o SP8.

## 11. O que fica para o construtor

Estruturas de dados da árvore de caixas e do índice de páginas; formato exato dos itens de pintura; algoritmo de largura de tabela (seguindo o automático do CSS 2.1 em linhas gerais); escolha e formato dos arquivos de padrões de hifenização; calibração da estimativa; número de deslocamentos e esquema do gate `ab` robusto; desenho do modo Flutter do benchmark (app, rodadas, CPU); nomes finais das entradas e dos diagnósticos; tetos dos contadores, calibrados na primeira medição.
