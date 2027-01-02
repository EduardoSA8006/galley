# Abrir rápido no meio de um capítulo grande (#172)

Data: 2027-01-01. Estado: **desenho aprovado pelo usuário; corrigido depois da revisão**. A parte B só vira plano com a
medida no aparelho. **(minha)** marca escolha do autor da spec.

Base: `origin/main` em ba3fec11. Caminhos relativos a `lib/src/features/`. **[medido]** é da máquina local, que **não é o
aparelho**; **[A13]** é do registro feito num Galaxy A13 em 2026-12-28; **[simulado]** é o leitor inteiro em teste, com
relógio falso e o custo de texto do A13. Os protótipos estão nas branches locais `exp/172-a` e `exp/172-b`.

## Intenção

Quem reabre o livro no meio de um capítulo longo deve ver o texto quase tão rápido quanto quem abre no começo. Hoje o
Galley mede tudo o que vem antes. Num Galaxy A13, reabrir no parágrafo 236 de 308 levou ~13 s.

Três entregas:

- **A.** Trabalhar mais enquanto o leitor espera texto.
- **B.** Montar a partir do ponto de leitura, só na rolagem.
- **Altura ao reabrir.** `open(at:, alignment:)` e um valor com o alinhamento atual.

## Decisões do usuário (2027-01-01)

1. A parte A vale também em salto e busca. Não vale na troca de letra.
2. Em páginas, só a A por ora. Medir no aparelho antes de decidir mais.
3. A B é só para a rolagem.

## O que fica igual

- O resultado do layout: as mesmas linhas, imagens e caixas, com ou sem a B.
- O JSON da posição, `resumePosition`, `position` e os eventos.
- Abrir no começo, ou perto dele, segue o caminho de hoje.
- O texto na tela não se move quando o resto do capítulo fica pronto.
- O modo de páginas não muda na B. Só ganha a A (ver "Modo de páginas").
- Com texto na tela e ninguém à espera de outro, o orçamento de 4 ms.
- A troca de letra, de margem ou de tamanho, no ritmo de hoje.
- Nenhum caso do benchmark perde mais de 0,5% de instruções.

## Onde vai o tempo

**No A13, quase tudo é espera, não trabalho.** O capítulo da conferência tem 160.452 caracteres em 308 parágrafos.

| | Valor | De onde vem |
|---|---|---|
| Layout de uma tela de texto | 6 a 7 ms, ou ~7 µs por caractere | [A13] tempo de layout por faixa pronta |
| Trabalho até o parágrafo 236 | ~0,85 s | conta: 77% do capítulo |
| Espera até o texto | ~13 s | [A13] cronometrada à mão, uma vez, antes da #185 |
| Fatias ociosas, em sequência | 139 telas em 1 s; 84% do tempo em layout | [A13] com 29 quadros no mesmo segundo |
| Fatias urgentes, uma por quadro | 57 ms de layout por segundo | [A13] salto, 23 quadros por segundo |

Por que a urgente rende tão pouco:

1. **Uma fatia por quadro, e o quadro é lento.** O desenho (raster) levou 40 a 44 ms na mediana. A #185 só ajuda quando o
   quadro passa de 50 ms.
2. **A fatia não enche.** Com 4 ms, cada parágrafo é partido em dois pedaços, e só um cabe: ~1,9 ms por quadro.

A nota da conferência dizia "CPU ocupada". As duas coisas cabem juntas: quem trabalha é a linha do raster, e a do layout
espera. **É hipótese:** na abertura ninguém mediu os quadros; os 44 ms são de um salto no mesmo aparelho.

**[medido]** No meio de 3.000 parágrafos são 1.507 medições de texto; no começo, 13. O que nem a A nem a B tiram é a
leitura do capítulo no worker, sempre inteira: ~46 ms locais para 3.000 parágrafos. No aparelho, não foi medida.

**Quantos livros.** Levantamento anterior, 360 livros do corpus: 28% têm um capítulo com 300 blocos ou mais, 7% com 800
ou mais, 3% com 1.600 ou mais. O corpus é de livros públicos, não de comerciais.

### Quanto cada parte rende

**[simulado]** O capítulo do A13, no mesmo parágrafo, na rolagem. Em páginas, a diferença é menor que 5%.

| | Quadros | Quadro de 16,7 ms | Quadro de 44 ms |
|---|---|---|---|
| Hoje | 476 | 7,9 s | 20,9 s |
| A, uma fatia de 12 ms por quadro | 121 | 2,0 s; **4,0 s** se o resto do quadro passa de 4,7 ms | 5,3 s |
| A, fatias de 4 ms em sequência | até 55 | 0,9 s; 1,8 s se o resto do quadro leva 8 ms | 0,9 s |
| Só a B (capítulo parecido, com títulos) | 19 | 0,3 s | 0,8 s |

- Os ~13 s reais caem dentro da faixa de hoje, perto de quadros de 27 ms. É o que dá confiança no modelo.
- **A sequência supõe a linha do layout livre.** No A13, as ociosas chegaram a 84%: seriam ~1,1 s. Com o raster
  disputando a CPU, pode ser pior.
- As esperas aqui são conta: quadros × duração. Os números da primeira versão desta spec (13,6 s → 3,5 s) usavam 20 µs por
  caractere, sem calibrar, e supunham que o quadro não custava mais nada. Não valem.

## O que depende de o capítulo estar montado desde o começo

| O quê | Depende? | Com a B, na rolagem |
|---|---|---|
| Número da faixa e `PageKey(spine, local)` | Sim: `local` conta do topo, em múltiplos da tela | O capítulo passa a ter dois trechos, cada um com a sua conta |
| Altura e barra de rolagem | Sim | O trecho de cima é estimado até ficar pronto, como já é um capítulo anterior |
| Rolar para cima sem salto | Sim | `takeCorrectionAt` já corrige no mesmo quadro o que muda acima da âncora. Falta o caso do topo dentro do trecho estimado (abaixo) |
| Margens | Sim: a de um bloco se junta à do anterior | Resolvida na emenda (abaixo) |
| Floats | Sim: um float de cima pode invadir o texto | O ponto de partida fica longe deles; se um chegar até ali, a emenda desce |
| Contadores e números de lista | Não | `box_builder.dart` os calcula antes do layout, no capítulo inteiro |
| Tabelas | Dentro delas, sim | Nunca se parte dentro de uma; uma tabela inteira pode vir antes ou depois |
| Fundo e borda de caixas em volta | Sim | Nunca se parte dentro de uma caixa com fundo ou borda. O fundo do `body` que vai para a página não conta |
| Âncoras, sumário, links, `goTo` | `pageOf` precisa do alvo montado | Alvo no trecho pronto: imediato. Senão, espera, como hoje |
| Progresso e página estimada | Somam as páginas antes | O trecho de cima entra estimado; o número se ajusta quando ele completa, e pode ficar 1 acima do que seria sem corte |
| `pagesLeftInChapter`, `isLastPage`, fim do livro | Só do fim | Só dependem do trecho de baixo; nada a esperar de cima |
| `isFirstPage` | Do começo | Falso enquanto há trecho de cima |
| Busca, voz, texto das marcações | Não: leem o texto do livro | Nada muda. Ir ao resultado é um `goTo` |
| Pintura das marcações e seleção | Por faixa | Entram com a faixa. Nenhum parágrafo cruza a emenda |
| TalkBack | Só anuncia faixa pronta | Igual. Rolar para cima até o esqueleto espera, como num capítulo estimado |
| Cache do capítulo, teto de 2.000 parágrafos | Sim | Capítulo cortado não entra no cache; o teto soma os dois trechos |

**Páginas × rolagem.** Na rolagem, a emenda é invisível: as faixas são só fatias. Em páginas, cada página começa onde a
anterior acabou, e partir do meio muda todos os cortes.

## Como outros leitores resolvem

Só ideias; nenhum código foi copiado.

- **epub.js** **[código lido por resumo]:** na rolagem contínua, põe uma seção antes da atual e corrige a rolagem pelo
  tanto que ela cresceu. É o nosso `takeCorrectionAt`. A unidade é a seção, não um pedaço dela.
- **foliate-js** **[README]:** a vista fica presa a uma âncora interna, que sobrevive a mudar o tamanho. Nos MOBI, parte
  o texto em seções a cada quebra de página, e diz que isso melhora muito o desempenho. Apoia a ideia de trechos.
- **Readium Kotlin** **[levantamento da #134]:** esconde o capítulo até carregar e posicionar.
- **Kindle, Kobo, Google Play Livros, KOReader:** não achei fonte que diga como abrem no meio. Não afirmo nada.

## Abordagens para a B

| | 1. Dois trechos por capítulo (**recomendada**) | 2. Partir sempre em trechos de ~N parágrafos | 3. Guardar pontos de retomada em disco |
|---|---|---|---|
| Ideia | Só ao abrir no fundo: um trecho do ponto de leitura em diante, outro do começo até ele | Todo capítulo longo vira vários "capítulos" internos | Salvar, ao paginar, de onde retomar |
| Ganho no meio | 336 → 19 quadros com 308 parágrafos; 3.237 → 17 com 3.000 **[simulado]** | Igual | Só ao reabrir, com a mesma letra e tela |
| Primeira abertura, busca, sumário, troca de letra | Ganha | Ganha | Não ganha |
| Subir logo depois de abrir | 3 telas ou mais prontas; além disso, espera o trecho de cima inteiro | Melhor: só o trecho vizinho | Igual a hoje |
| Serve às páginas | Não | Não | Sim |
| Custo para quem não abre no meio | Quase nenhum | Emendas em todo capítulo longo | Gravar, versionar e invalidar |
| Risco | Médio | Alto: mais emendas, todo capítulo longo muda de caminho | Médio, mais API e arquivo |
| Tamanho | 3 PRs médios | 4 a 5 PRs | 3 a 4 PRs |

**Recomendo a 1.** Ataca a causa, não toca quem abre no começo, e reaproveita o que já funciona entre capítulos. Se
depois a espera ao subir incomodar, a 2 é a evolução natural: o mesmo mecanismo com mais de dois lugares.

**A B compensa?** Depende do que a A render no aparelho. Com a sequência, o capítulo do A13 iria de ~13 s para perto de
1 s, e a espera que sobra cresce com o capítulo: 3.000 parágrafos, ~8 s de trabalho. Com a B ela não cresce. Para quem só
usa páginas, a B não traz nada, e **o padrão do Galley é páginas**.

## Desenho

### Parte A: mais trabalho enquanto falta texto

Duas variantes, prototipadas para comparar no aparelho:

| | A1. Fatia maior | A2. Fatias em sequência (**recomendada até a medida**) |
|---|---|---|
| Como | Uma fatia de até 12 ms por quadro, com teto de 75% do intervalo | Fatias de 4 ms, uma atrás da outra, por `Timer` de tempo zero. O quadro entra entre duas delas |
| Atraso máximo de um quadro | ~12 ms | ~4 ms |
| Depende do ritmo dos quadros | Sim | Não |
| Trabalho desperdiçado | Menos: o parágrafo sai inteiro | O de hoje |
| Onde mexe | `SchedulerFrameDriver.budgetFor` e o `min` de `LayoutScheduler` | `SchedulerFrameDriver._kick` |
| Risco | Perder quadros da animação do app | Ocupar a CPU que o raster também quer |

**Quando vale.** A sessão responde "o leitor espera texto?", e o agendador pergunta a cada fatia:

| Situação | Vale? |
|---|---|
| Abertura, até a primeira linha | Sim, desde o começo |
| Salto ou busca: pedido com origem `program`, sessão não pausada e página atual da geração vigente | Sim, depois de ~300 ms |
| Os primeiros ~300 ms do salto ou da busca | Não: é quando o painel do app fecha **(minha)** |
| `goTo` pendente que atravessa uma troca de letra (`beginReconfigure`) | Não: a página na tela é da geração antiga |
| Troca de letra, margem ou tamanho | Não |
| Rolagem parada, com a tela toda em esqueleto | Sim |
| Rolagem em movimento, mesmo toda em esqueleto | Não: 4 ms |
| `next()`, gesto e leitura em voz | Não |

Ao surgir o texto pedido, a fatia seguinte já é a normal. Os 300 ms são o limiar que `isRepaginating` já usa.

**[simulado]** Salto para o mesmo parágrafo, sem contar os 300 ms: 470 quadros hoje, 118 com a A1, e 0,9 s com a A2. Na
troca de margem, as três variantes deram os mesmos 481 quadros.

### Parte B: os dois trechos

**Quando.** Ao começar um capítulo na rolagem, com o alvo a mais de 8 telas do começo, estimadas pelo texto
**(minha)**. Vale para abertura, `goTo`, busca, sumário e troca de preferência, porque todos recomeçam o capítulo com um
alvo. Não vale se o capítulo tem faixa na tela ou está completo.

**Ponto de partida.** O último ponto seguro a pelo menos 3 telas de texto antes do alvo **(minha)**. As 3 telas dão
texto pronto para subir um pouco e para qualquer `alignment`. O começo de um bloco é ponto seguro quando:

1. **Em volta:** nenhuma caixa tem borda, fundo, `height` ou `min-height`, nem é célula, legenda, float, `inline-block`,
   `flow-root` ou `overflow` diferente de `visible` e `clip`. O fundo da raiz que vai para a página (`propagated`) não
   conta. A raiz com borda conta.
2. **No próprio bloco,** descendo pelos primeiros filhos até o primeiro conteúdo: nenhum tem `break-before` forçado,
   margem de cima negativa nem é float, e o conteúdo não é vazio.
3. **No irmão anterior,** descendo pelos últimos filhos até o último conteúdo: o mesmo, com `break-after` e a margem de
   baixo. O conteúdo não vazio também garante que nenhum marcador de `li` em volta esteja por pôr.
4. **Floats:** nenhum vivo. Um float conta até a altura estimada dele mais 2 telas. A estimativa supõe a caixa com um
   quarto da largura e uma tela por imagem. Isso cobre o float alto e o `overflow: hidden` ao lado de um float antigo.
5. **Logo abaixo:** nenhuma margem vertical negativa no texto da primeira tela depois do ponto.

Sem ponto seguro, o capítulo segue como hoje, só com a A. Achar os pontos percorre o capítulo inteiro: 11 ms locais com
3.000 parágrafos, mais que uma fatia. **Vai para o worker**, junto da árvore de caixas **(minha)**.

**[medido]** Com `from` e `until` de verdade no `FlowLayouter`, 360 livros, 5.262 capítulos de 6.000 caracteres ou mais,
coluna de 300 px, medidor simulado. Comparo linhas, imagens, caixas, regiões de tabela, marcadores **e a altura da
emenda** com o capítulo inteiro:

| Alvos a 25%, 50% e 75% | Quantos |
|---|---|
| Iguais, com a altura da emenda a menos de 0,05 px | 12.419 |
| Diferentes | 0 |
| Sem ponto seguro | 703 (5,4% dos que têm distância para cortar) |
| Perto do começo, fora da conta | 2.664 |
| **Só os alvos a mais de 8 telas do começo, onde a B agiria** | **9.285 de 9.473 têm ponto (98,0%)** |

- Os 188 sem ponto estão em 41 livros. Em capítulos de 100 telas ou mais, 18 de 57: um terço.
- O ponto fica a 3,3 telas do alvo na mediana, 5,0 em 95% dos casos e 8,4 em 99%. Em 149 alvos passa de 8, e o pior é
  103. **Ponto a mais da metade do caminho não compensa**: aí não se corta **(minha)**.
- Também testei 70.616 pontos espalhados pelos capítulos, não só os escolhidos: 70.609 iguais. Os outros 7 estão nos
  últimos 6 caracteres do capítulo, com a altura 9 a 11 px maior e o texto no lugar. Nunca são escolhidos.
- 12 capítulos feitos para os casos da regra, com todos os pontos aceitos: nenhum diferente.

A primeira versão desta regra, lida ao pé da letra, recusava o fundo do `body`, que 315 de 360 livros têm. Os 2 alvos que
davam diferença tinham `break-before` no primeiro filho: o item 2 os resolve.

**Layout.** `FlowLayouter` ganha `from` e `until`. Com `from`, abre as caixas em volta sem margem, recuo e borda de cima
nem marcador, e começa no bloco do ponto; uma quebra forçada mais adiante conta como tendo conteúdo antes. Com `until`,
para antes do ponto. Não se copia a árvore.

**A emenda.** O trecho de baixo começa com a própria margem, sem conhecer a de cima. A altura do de cima é o fim do
conteúdo dele, mais o que a margem maior das duas passa da que já está no de baixo. Se um float passar do ponto, o de
cima cresce até o fim dele: fica um vão, nunca texto sobreposto **(minha)**. Nenhum dos alvos medidos precisou disso.

**O trecho de cima se conta pelo fim.** Achado do protótipo: quem sobe além do que está pronto entra no trecho estimado, e
a correção de hoje mede a partir do topo dele. Quando o texto chegou, o leitor estava **~56 telas antes** do lugar certo.
Duas regras resolvem:

- o trecho de cima só aparece pronto por inteiro, nunca em partes;
- com o topo da tela dentro dele, toda mudança de altura vira correção, e a distância até a emenda não muda.

Com elas, o protótipo mostrou o texto no lugar certo. O caminho é o que os capítulos já usam: subir depressa para um
anterior ainda em montagem deve ter a mesma falha hoje. Não a reproduzi à parte; é assunto de outra issue.

**Índice: `local` negativo só no capítulo cortado (minha).** Três saídas avaliadas:

| | Dois lugares por capítulo, em todo livro | Um lugar extra só no cortado | `local` negativo para o trecho de cima |
|---|---|---|---|
| `PageKey` e as 14 comparações de `.spine` | Mudam | Mudam | **Não mudam** |
| Livro sem corte | Paga o dobro de lugares | Não paga | Não paga |
| Número de uma faixa já na tela | Fixo | Fixo | Fixo: o de baixo começa em 0, e o de cima entra como −k a −1 |
| O que muda | Índice, memória, cache, agendador, sessão e vista | Os mesmos | Quem supõe `local ≥ 0` ou topo = `local × tela` |

A terceira serve porque o trecho de cima entra de uma vez, com a quantidade já conhecida. Os lugares a mudar, por leitura:
`PageIndex` (primeira página e contagem), `MemoryWindow` (`hold`, `holdMore`, `covers`, `_keeps`), `PageStore` (614),
`LayoutScheduler` (`_notHeld`), sessão (`_previousPage`, `_scrollView` com `chapterTop`, `_move`, `_globalOf`), vista
(`topOf`, `heightOf`, `countOf`, 1659 a 1703, 2298) e seleção (397). `topPlace` não muda. **Não foi prototipado**: o protótipo usou
dois capítulos seguidos.

**Ordem da montagem.** Tela; margem à frente; pedidos urgentes. Em repouso, **o trecho de cima antes do resto do de
baixo**: subir é o que ainda mostraria esqueleto. O de cima vira urgente quando o leitor sobe em direção a ele, pela regra
de `chapter_demand`, e a A vale se ele parar com a tela toda em esqueleto.

**O corte fica** até a próxima configuração. Juntar os trechos depois trocaria as faixas sem ganho para o leitor.
**Capítulo cortado não entra no cache** **(minha)**: refazê-lo com a B é rápido, e guardar o ponto complica a chave.

**A numeração pode variar em 1.** Cada trecho arredonda para cima o número de telas. O mesmo lugar pode ser a página 120
ou 121, conforme o livro foi aberto. Evitar isso exigiria faixas desalinhadas. Declaro em vez de evitar **(minha)**.

**O que a B não melhora.** Um salto dentro de um capítulo que já está na tela: ele não recomeça, e o alvo espera tudo o que
falta até lá. Ali só a A ajuda.

**[simulado] Protótipo no leitor,** com o mesmo capítulo em dois lugares do spine, um com `until` e outro com `from`:

| 308 parágrafos, alvo a 77%, rolagem | Hoje | B |
|---|---|---|
| Quadros até o texto | 336 | 19 |
| Trabalho até o texto | 805 ms | 53 ms |
| Trabalho até o capítulo completo | 1.034 ms | 1.048 ms |
| Altura do capítulo | 151.020 px | 110.010 + 41.010 = 151.020 px |
| Maior movimento da linha do topo, quadro a quadro | 0 px | 0 px |
| Subir 5 telas logo depois de abrir | Sem esqueleto | Sem esqueleto, mas aqui o ponto ficou a 6 telas |
| Subir 12 telas logo depois de abrir | Sem esqueleto | 258 quadros em esqueleto; depois, o lugar certo |
| Pico de parágrafos medidos | 676 | 671 |

O protótipo estima mal as telas, e pôs o ponto a 6 do alvo. Com as ~3 telas da regra, subir 5 já mostraria esqueleto.
Os 258 quadros são ~4 s a 60 Hz no ritmo de hoje; com a A, ao parar, perto de 1 s.

Com 3.000 parágrafos: 3.237 → 17 quadros. O pico ali foi de 3.530 parágrafos, acima do teto de 2.000, porque o protótipo
conta o teto por trecho. **O teto tem de somar os dois.**

### Altura ao reabrir

```dart
Future<void> open(EpubBook book, {DocumentPosition? at, double alignment = 0});

/// Em ReaderState, ao lado de resumePosition.
final double resumeAlignment; // 0 depois de o leitor rolar
```

- O nome e o lugar são meus: o app salva os dois valores juntos, do mesmo estado **(minha)**.
- Mesmas regras do `goTo`: de 0 a 1, valor fora é limitado, `NaN` vale 0, sem `at` é ignorado **(minha)**. Quem
  normaliza é `ReaderSession.start`, que passa a receber o alinhamento.
- **Posição que não existe mais ignora o alinhamento:** o livro mudou, e `resolveSavedPosition` ou a sessão caíram no
  começo do capítulo. A altura era de outra linha.
- `resumeAlignment` entra no construtor, em `copyWith`, `==`, `hashCode` e `toString`. Sem isso, rolar sem mudar de
  linha não avisaria o app. `clearResumePosition` também o zera.
- A doc do `goTo` diz que a altura não é salva. Passa a dizer como salvá-la.
- Só age na rolagem. Em páginas, o valor é guardado e vale ao trocar para a rolagem, como já faz o `goTo`.
- Depois de rolar volta a 0, mesmo que a linha tenha parado um pouco fora do topo.
- É o valor **pedido**, não a altura obtida, que perto das pontas do livro é outra.
- O JSON não muda. O app guarda o número onde quiser; sem ele, abre no topo, como hoje.
- Quem implementa `GalleyController` precisa do parâmetro novo, como na 0.3.0. Entra no CHANGELOG como quebra.

### Modo de páginas: o que dá e o que não dá

Partir do meio em páginas mudaria os cortes. **[medido]** Em 5.193 capítulos, começando num bloco qualquer do meio, as
páginas nunca voltaram a coincidir com as do capítulo inteiro em 3.838 (74%); nos outros, levaram 7 páginas na mediana.

Há um caso bom: **se o ponto é mesmo o começo de uma página, tudo dali em diante sai igual.** Foram 30 de 30 capítulos,
amostra pequena: só blocos sem margem. É o que ocorre ao reabrir com a mesma letra e tela, pois a posição salva é o
começo da página. Uma etapa futura abriria ali, montaria o de trás no fundo e conferiria. Se coincidir, só o número da
página se ajusta. Se não, a página mostrada fica, e a virada seguinte vai para a página certa, **repetindo algumas
linhas**. Exige começar no meio de um parágrafo, e a repetição é decisão do usuário.

Até lá, páginas ficam só com a A: os mesmos ganhos da rolagem, na tabela de "Quanto cada parte rende".

## Casos difíceis

| Caso | O que acontece |
|---|---|
| Subir além do que está pronto | Esqueleto; o trecho de cima fica urgente, e a distância até a emenda se mantém. Espera o trecho inteiro, até o que se esperava antes de ver qualquer texto |
| Parar com a tela toda em esqueleto | Vale a A |
| Salto dentro do capítulo que já está na tela | Não se corta: só a A ajuda |
| Ponto seguro a mais da metade do caminho | Não se corta |
| `goTo` para dentro do trecho de cima, por montar | Espera, com a tela atual, como hoje. Não se cria um terceiro trecho |
| O capítulo já estava em montagem como vizinho, fora da tela | Alvo longe do que está pronto: recomeça com dois trechos. Perto: continua |
| Troca de letra com dois trechos | O corte é escolhido de novo, pela posição de leitura |
| Erro interno num dos trechos | O capítulo inteiro passa ao layout simples, num trecho só, pelo caminho de hoje |
| Mais de 2.000 parágrafos somados | Os dois trechos passam a guardar só as faixas da janela. Refazer uma faixa parte do começo do trecho dela |
| Capítulo que é uma tabela ou uma caixa com fundo | Sem ponto seguro: como hoje |
| Estimativa do trecho de cima errada | A barra de rolagem se ajusta uma vez; o texto não se move |
| Imagens antes do alvo | Os tamanhos são lidos antes do layout, no capítulo todo. Continua contando na espera |
| Livro fechado ou tema trocado no meio | Os dois trechos seguem juntos |

## Testes

Cada um falha antes do código.

**A:**

- abertura: mais trabalho sem texto, e a fatia normal depois da primeira linha; 60, 90 e 120 Hz; quadro de 44 ms;
- salto e busca: nada nos primeiros 300 ms, e sim depois; `goTo` **seguido de troca de letra** antes do pouso fica no
  ritmo normal até pousar, e pousa no alvo;
- **salto com o painel do app fechando:** nenhum quadro da animação espera mais que uma fatia normal;
- rolagem em movimento, toda em esqueleto: 4 ms; parada: vale a A;
- troca de letra, margem e giro: os mesmos quadros de hoje.

**B:**

- quadros até o texto, no meio de 300 a 3.000 parágrafos: o mesmo número, no máximo 5 com a A;
- medições até o texto: não passam das de ~8 telas;
- **igualdade:** dois trechos = capítulo inteiro, com a **altura da emenda**, no corpus, em capítulos sorteados com semente
  fixa e nos casos feitos;
- **casos feitos, um teste cada:** `overflow: hidden` ao lado de float antigo; float mais alto que 2 telas; margem negativa
  num neto e no bloco seguinte; `min-height` em volta; item de lista com irmão vazio antes do ponto; `break-before` no
  primeiro neto; `break-after` no último neto do anterior; fundo no `body` e fundo numa `div`;
- **nada se move:** a cada quadro, do primeiro texto ao capítulo completo, a linha do topo fica no mesmo pixel;
- **subir além do pronto:** com o topo dentro do trecho de cima estimado, o texto que chega é o da distância certa;
- **giro com dois trechos,** com o topo em cada um deles e na emenda;
- **número de página com e sem corte:** iguais, ou com diferença de 1, e nunca para trás ao descer;
- pico de parágrafos com 3.000: o teto soma os dois trechos;
- seleção, marcação, TalkBack e voz na emenda.

**Altura:** 0, 1/3, 1/2 e 1 na abertura; salvar, fechar e reabrir dá a mesma altura; 0 depois de rolar; posição que não
existe mais; páginas não mudam; JSON igual byte a byte.

## Medições

- **Benchmark novo**, em commit próprio e primeiro: `layout/scroll-open-middle` e `layout/paged-open-middle`, com 800
  parágrafos. Os demais casos: no máximo +0,5% de instruções, com meta de +0,3%.
- **Aparelho (A13), antes de qualquer plano da A ou da B:** o roteiro abaixo.

### Roteiro no A13

**Ainda não executado.** Só com o OK do usuário, no celular dele. Estimo 1 h a 1 h 30 min, bateria acima de 40%, sem carregar.

**Preparar, sem celular.** `bash .superpowers/release-0.4.0/sonda-172/compilar.sh` faz seis apps em modo release, todos da
branch `exp/172-b`, cada um com nome de pacote próprio (`online.eduardoalves.galley172…`). O livro é o da conferência, com
o capítulo longo **duas vezes seguidas**: é assim que o protótipo da B separa os trechos.

| App | O que muda |
|---|---|
| `hoje` | Nada |
| `a1` e `a1-8` | Uma fatia por quadro, de 12 ms e de 8 ms |
| `a2` | Fatias em sequência |
| `b` | O corte antes do parágrafo 236, no segundo capítulo longo |
| `b-a2` | Os dois juntos |

O registro sai no `logcat` como `G172`: a espera até o texto, os quadros na espera, e a mediana, o p90 e o máximo de
construção e de raster. O corte do protótipo é fixo no parágrafo 236, e só na rolagem.

**Medir.** Instalar com `adb install`. Sempre no **segundo** capítulo longo. Cada caso 5 vezes por app, alternando os
apps, na rolagem; `hoje`, `a1` e `a2` também em páginas.

1. Controle: abrir o livro no começo do primeiro capítulo.
2. Buscar "[236]", tocar no **segundo** resultado e esperar o texto.
3. Sair do livro, voltar, e ver o parágrafo 236 reaparecer. O app de exemplo guarda o lugar só na memória: não pode ser
   fechado entre sair e voltar.
4. O passo 3 com a tela gravada, para ver a animação de entrada.
5. Trocar a letra no parágrafo 236. Não pode ficar mais rápido nem mais lento que em `hoje`.
6. Só em `b` e `b-a2`: logo depois do passo 3, subir 5 telas e, noutra vez, 12. Anotar o tempo em esqueleto e se o
   parágrafo que aparece é o esperado (os números ajudam).
7. `dumpsys meminfo` depois do passo 3, em `hoje` e em `b`.

**O que cada resultado decide:**

| Resultado | Decisão |
|---|---|
| `hoje` leva ~13 s no passo 3, com quadros de 20 a 45 ms | O modelo desta spec vale |
| `hoje` leva bem menos | A #185 já ajudou. Refazer a tabela antes de seguir |
| `hoje` leva ~13 s com quadros curtos | A causa é outra. Parar e investigar |
| A2 até 1,5 s, sem mais quadros atrasados que `hoje` no passo 4 | Fica a A2; a A1 sai |
| A2 atrasa a animação, e a A1 de 8 ms não | Fica a A1 com 8 ms |
| As duas atrasam a animação | A A espera 300 ms também na abertura, e mede-se de novo |
| A2 rende menos da metade do previsto | O raster disputa a CPU. Comparar com a A1 |
| Com a melhor A, o passo 3 fica em até ~1,5 s | A B pode esperar: só ajuda em capítulos ainda maiores |
| Com a melhor A, passa de ~3 s, e `b-a2` fica abaixo de 1 s | A B vale o custo. Escrever o plano dela |
| Entre os dois | Decisão do usuário, com os números na mão |
| No passo 6, o esqueleto passa de ~3 s, ou o parágrafo é outro | A B não segue como está |

Ao terminar, desinstalar os seis e conferir com `pm list packages galley172`.

## Divisão em PRs

| PR | Conteúdo | Tamanho | Quando |
|---|---|---|---|
| 1 | `open(alignment:)` e `resumeAlignment`, com os guias | Pequeno | Depois que o `package:xml` sair da `main` |
| 2 | Casos de benchmark e a variante da A que o aparelho escolher | Pequeno | Depois da medida |
| 3 | `FlowLayouter` com `from` e `until`, ponto seguro no worker e emenda; desligado, com o corpus como prova | Médio | Se a B for adiante |
| 4 | `local` negativo no índice, na memória, no agendador, na sessão e na vista; sem efeito visível | Médio | Depois do 3 |
| 5 | Sessão e vista usam os dois trechos, com o de cima contado pelo fim | Médio a grande | Depois do 4 |

Plano do 1: `docs/superpowers/plans/2027-01-01-galley-altura-ao-reabrir.md`. A `main` está a 176 bytes do teto de tamanho:
nenhum PR começa antes de o `package:xml` sair. A #172 fecha com o 5, ou com o 2 se a B não compensar; páginas, se
precisarem de mais, viram issue própria.

## Riscos

- **O A13 só foi lido num registro antigo.** A abertura em si nunca teve os quadros medidos. É o primeiro passo do roteiro.
- **A A2 ocupa a linha do layout quase inteira** enquanto falta texto. Com o raster na mesma CPU, pode render menos que o
  simulado ou esquentar o aparelho.
- **O PR 4 não tem protótipo.** A lista de lugares é de leitura do código.
- **Subir muito logo depois de abrir** passa a mostrar esqueleto, que hoje não aparece. A espera que a B tira da abertura
  volta, menor com a A, para quem sobe além de 3 telas.
- **Um terço dos capítulos enormes não tem ponto seguro** (18 de 57 alvos): são os que mais precisariam.

## Fora do escopo

- Mais de dois trechos, ou trechos sempre: só se a espera ao subir incomodar.
- Pontos de retomada em disco.
- Ler só parte do capítulo no worker.
- Abrir no meio de uma tabela, float ou caixa com fundo.
- Partir do meio no modo de páginas.
