# Abrir rápido no meio de um capítulo grande (#172)

Data: 2027-01-01. Estado: **proposta, à espera do usuário**. **(minha)** marca escolha do autor da spec.

Base: `origin/main` em ba3fec11. Caminhos relativos a `lib/src/features/`. Nada aqui foi medido em aparelho. As sondas
rodaram na máquina local, que **não é o aparelho**: os quadros valem como ordem de grandeza e comparação.

## Intenção

Quem reabre o livro no meio de um capítulo longo deve ver o texto quase tão rápido quanto quem abre no começo. Hoje o
Galley mede tudo o que vem antes. Num Galaxy A13, reabrir num desses pontos levou cerca de 13 s, com a CPU ocupada
(anotação da conferência da 0.3.0, não repetida aqui).

Três entregas:

- **A.** Trabalhar mais por quadro enquanto não há texto na tela. Decidida.
- **B.** Montar a partir do ponto de leitura. Decidida na direção; esta spec escolhe como.
- **Altura ao reabrir.** `open(at:, alignment:)` e um valor com o alinhamento atual. Decidida.

## O que fica igual

- O resultado do layout: as mesmas linhas, imagens e caixas, com ou sem a B.
- O JSON da posição, `resumePosition`, `position` e os eventos.
- Abrir no começo, ou perto dele, segue o caminho de hoje.
- O texto na tela não se move quando o resto do capítulo fica pronto.
- O modo de páginas não muda na B. Só ganha a A (ver "Modo de páginas").
- O orçamento de 4 ms enquanto há texto na tela.
- Nenhum caso do benchmark perde mais de 0,5% de instruções.

## Onde vai o tempo

**[medido]** Quadros até o texto, leitor inteiro em teste, alvo no meio, parágrafos de ~256 caracteres:

| Parágrafos no capítulo | 300 | 800 | 1.600 | 3.000 |
|---|---|---|---|---|
| Páginas, 4 ms (hoje) | 7 | 16 | 31 | 57 |
| Rolagem, 4 ms (hoje) | 8 | 17 | 32 | 58 |
| Páginas, 12 ms (A) | 3 | 6 | 11 | 20 |
| Rolagem, 12 ms (A) | 4 | 7 | 12 | 21 |
| Abrir no começo, hoje (páginas / rolagem) | 2 / 3 | 2 / 3 | 2 / 3 | 2 / 3 |

**[medido]** Com medição de texto 40 vezes mais cara (20 µs por caractere, imita um aparelho lento), 800 parágrafos:

| | Hoje | Só A | Só B (simulada) | A + B (simulada) |
|---|---|---|---|---|
| Rolagem: quadros | 817 | 207 | 55 | 17 |
| Rolagem: a 60 Hz | 13,6 s | 3,5 s | 0,9 s | 0,3 s |
| Páginas: quadros | 797 | 201 | não se aplica | não se aplica |

A coluna B é simulada: o alvo fica 17 parágrafos (~3,3 telas) depois do começo do capítulo, que é o trabalho que a B
deixaria. Não há protótipo da B no leitor.

Duas causas se multiplicam:

1. **Trabalho que não aparece.** No meio de 3.000 parágrafos são 1.507 medições de texto; no começo, 13.
2. **Espera entre fatias.** Com 3.000 parágrafos, 198 ms de trabalho ocupam 967 ms de quadros: 80% é espera. No caso
   lento, 2,2 s em 13,6 s: 84%.

**[medido]** O que a B não tira é a leitura do capítulo no worker, sempre inteira. Tempo real local, em JIT, 3.000
parágrafos (0,9 MB): leitura, estilo e caixas somam ~46 ms; o layout até o meio, 306 ms na rolagem e 398 ms em páginas.
A leitura não espera quadro. A proporção no aparelho não foi medida.

**Quantos livros.** Levantamento anterior, 360 livros do corpus: 28% têm um capítulo com 300 blocos ou mais, 7% com 800
ou mais, 3% com 1.600 ou mais. O corpus é de livros públicos, não de comerciais.

## O que depende de o capítulo estar montado desde o começo

| O quê | Depende? | Com a B, na rolagem |
|---|---|---|
| Número da faixa e `PageKey(spine, local)` | Sim: `local` conta do topo, em múltiplos da tela | O capítulo passa a ter dois trechos, cada um com a sua conta |
| Altura e barra de rolagem | Sim | O trecho de cima é estimado até ficar pronto, como já é um capítulo anterior |
| Rolar para cima sem salto | Sim | `takeCorrectionAt` já corrige no mesmo quadro o que muda acima da âncora, entre capítulos. Passa a valer entre trechos |
| Margens | Sim: a de um bloco se junta à do anterior | Resolvida na emenda (abaixo) |
| Floats | Sim: um float de cima pode invadir o texto | O ponto de partida fica longe deles; se um chegar até ali, a emenda desce |
| Contadores e números de lista | Não | `box_builder.dart` os calcula antes do layout, no capítulo inteiro |
| Tabelas | Dentro delas, sim | Nunca se parte dentro de uma; uma tabela inteira pode vir antes ou depois |
| Fundo e borda de caixas em volta | Sim | Nunca se parte dentro de uma caixa com fundo ou borda |
| Âncoras, sumário, links, `goTo` | `pageOf` precisa do alvo montado | Alvo no trecho pronto: imediato. Senão, espera, como hoje |
| Progresso e página estimada | Somam as páginas antes | O trecho de cima entra estimado; o número se ajusta quando ele completa |
| `pagesLeftInChapter`, `isLastPage`, fim do livro | Só do fim | Só dependem do trecho de baixo; nada a esperar de cima |
| `isFirstPage` | Do começo | Falso enquanto há trecho de cima |
| Busca, voz, texto das marcações | Não: leem o texto do livro | Nada muda. Ir ao resultado é um `goTo` |
| Pintura das marcações e seleção | Por faixa | Entram com a faixa. Nenhum parágrafo cruza a emenda |
| TalkBack | Só anuncia faixa pronta | Igual. Rolar para cima até o esqueleto espera, como num capítulo estimado |
| Cache do capítulo, teto de 2.000 parágrafos | Sim | Um por trecho, com o teto somado |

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
| Ganho no meio, 800 parágrafos | 17 → ~3 quadros; lento, 817 → ~55 | Igual | Só ao reabrir, com a mesma letra e tela |
| Primeira abertura, busca, sumário, troca de letra | Ganha | Ganha | Não ganha |
| Subir logo depois de abrir | 3 telas prontas; além disso, espera o trecho de cima inteiro | Melhor: só o trecho vizinho | Igual a hoje |
| Serve às páginas | Não | Não | Sim |
| Custo para quem não abre no meio | Quase nenhum | Emendas em todo capítulo longo | Gravar, versionar e invalidar |
| Risco | Médio | Alto: mais emendas, todo capítulo longo muda de caminho | Médio, mais API e arquivo |
| Tamanho | 3 PRs médios | 4 a 5 PRs | 3 a 4 PRs |

**Recomendo a 1.** Ataca a causa, não toca quem abre no começo, e reaproveita o que já funciona entre capítulos. Se
depois a espera ao subir incomodar, a 2 é a evolução natural: o mesmo mecanismo com mais de dois lugares.

**A B compensa?** Na rolagem, sim: mesmo com a A, o caso lento fica em 3,5 s e cresce com o capítulo; com a B fica em
~0,3 s e não cresce. Para quem só usa páginas, a B não traz nada, e **o padrão do Galley é páginas**.

## Desenho

### Parte A: mais tempo por quadro sem texto

- `kOpeningBudgetMicros = 12000`, limitado a 75% do intervalo do quadro (a 60 Hz, 12 ms; a 120 Hz, 6,2 ms) **(minha)**.
  O valor final sai da medida no aparelho.
- Vale só nas fatias urgentes e só enquanto a tela não mostra texto: abertura, ou rolagem com a tela toda em esqueleto.
  Ao surgir a primeira linha, volta aos 4 ms na fatia seguinte.
- São dois tetos a mudar: `SchedulerFrameDriver.budgetFor` e o `min` de `LayoutScheduler`. Quem sabe se há texto é a
  sessão; ela avisa o agendador.
- **Limite importante:** num `goTo`, num resultado de busca ou numa troca de letra, o texto antigo continua na tela, e a
  regra não age. Parte das esperas relatadas é dessas. Estender a A a elas é a pergunta 1.

### Parte B: os dois trechos

**Quando.** Ao começar um capítulo na rolagem, com o alvo a mais de 8 telas do começo, estimadas pelo texto
**(minha)**. Vale para abertura, `goTo`, busca, sumário e troca de preferência, porque todos recomeçam o capítulo com um
alvo. Não vale se o capítulo tem faixa na tela ou está completo.

**Ponto de partida.** O último ponto seguro a pelo menos 3 telas de texto antes do alvo **(minha)**. As 3 telas dão
texto pronto para subir um pouco e para qualquer `alignment`. É seguro o começo de um bloco quando:

- nenhuma caixa em volta tem fundo, borda ou é célula, float ou `inline-block`;
- o irmão anterior não é float, e não há float nas 2 telas de texto antes;
- não há margem negativa nem quebra forçada no ponto.

Sem ponto seguro, o capítulo segue como hoje, só com a A.

**[medido]** 360 livros, 5.262 capítulos de 6.000 caracteres ou mais, 340 × 600, medidor simulado, alvos a 25%, 50% e
75%. Montei os dois trechos à parte e comparei linhas, imagens, caixas e marcadores com o capítulo inteiro:

| Resultado | Alvos |
|---|---|
| Iguais | 12.760 |
| Diferentes (uma caixa 32 px mais baixa em cada) | 2 |
| Sem ponto seguro | 933 (6,8%) |
| Perto do começo, fora da conta | 2.091 |

Os 32 px são o vão de uma quebra forçada na rolagem, a causa provável; a sonda ainda não tinha a regra da quebra. Entre
os alvos em capítulos de 100 telas ou mais, 18 de 96 ficaram sem ponto. O ponto fica a 3,3 telas do alvo na mediana, 5,0
em 95% dos casos e 7,9 em 99%; o pior, 104. A altura da emenda não entrou nessa comparação.

**Layout.** `FlowLayouter` ganha `from` (abre as caixas em volta sem margem, recuo, borda de cima nem marcador, e
começa no bloco do ponto) e `until` (para antes dele). Não se copia a árvore.

**A emenda.** O trecho de baixo começa com a própria margem, sem conhecer a de cima. Quando o de cima termina, as duas
se juntam pela regra do CSS, e a diferença entra **na altura do trecho de cima**. Se um float de cima passar do ponto, o
trecho de cima cresce até o fim dele: fica um vão, nunca texto sobreposto **(minha)**. As duas mudanças são acima da
tela e saem na correção do mesmo quadro.

**Índice.** Cada capítulo passa a ter dois lugares fixos, `2 × capítulo` e `2 × capítulo + 1`, em vez de um trecho
inserido depois **(minha)**. Sem corte, o segundo fica vazio, com 0 páginas, caso que o índice já trata. Assim nenhum
número muda de dono no meio da leitura. Uma classe só converte capítulo e posição em trecho. `PageKey` ganha o trecho;
as 14 comparações de `.spine` no leitor são revistas uma a uma.

**Ordem da montagem.** Tela, margem à frente, pedidos urgentes, e de fundo o resto do trecho de baixo alternando com o
de cima. O de cima vira urgente quando o leitor sobe em direção a ele, pela regra de `chapter_demand`.

**O corte fica** até a próxima configuração. Juntar os trechos depois trocaria as faixas sem ganho para o leitor. O
cache guarda cada trecho com o ponto do corte na chave; um capítulo inteiro no cache tem preferência.

### Altura ao reabrir

```dart
Future<void> open(EpubBook book, {DocumentPosition? at, double alignment = 0});

/// Em ReaderState, ao lado de resumePosition.
final double resumeAlignment; // 0 depois de o leitor rolar
```

- O nome e o lugar são meus: o app salva os dois valores juntos, do mesmo estado **(minha)**.
- Mesmas regras do `goTo`: de 0 a 1, valor fora é limitado, `NaN` vale 0, sem `at` é ignorado **(minha)**.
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
linhas**. Exige começar no meio de um parágrafo, e a repetição é decisão do usuário (pergunta 2).

Até lá, páginas ficam só com a A: 57 → 20 quadros; no caso lento, 13,3 s → 3,4 s.

## Casos difíceis

| Caso | O que acontece |
|---|---|
| Subir além das 3 telas antes de o trecho de cima ficar pronto | Esqueleto; o trecho fica urgente. Espera até o que se esperava antes de ver qualquer texto |
| Subir rápido com a tela toda em esqueleto | Vale o orçamento da A |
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

- **A:** orçamento maior sem texto e 4 ms depois da primeira linha; 60, 90 e 120 Hz; esqueleto na tela toda; troca de
  letra continua em 4 ms, salvo resposta contrária à pergunta 1.
- **Quadros até o texto**, meio de 300 a 3.000 parágrafos, rolagem: o mesmo número, no máximo 5.
- **Medições até o texto:** não passam das de ~8 telas, qualquer que seja o capítulo.
- **Igualdade:** dois trechos = capítulo inteiro, incluindo a **altura da emenda**. Casos feitos para margens
  aninhadas, lista, quebra forçada, float alto e caixa com fundo; capítulos sorteados com semente fixa; e o corpus.
- **Nada se move:** a cada quadro, do primeiro texto ao capítulo completo, a linha do topo fica no mesmo pixel; também
  rolando para cima ao chegar o trecho.
- **Uma linha de cada tabela** de dependências e de casos difíceis, com seleção, marcação, TalkBack e voz na emenda.
- **Altura:** 0, 1/3, 1/2 e 1 na abertura; salvar, fechar e reabrir dá a mesma altura; 0 depois de rolar; páginas não
  mudam; JSON igual byte a byte.

## Medições

- **Benchmark novo**, em commit próprio e primeiro: `layout/scroll-open-middle` e `layout/paged-open-middle`, com 800
  parágrafos. Os demais casos: no máximo +0,5% de instruções, com meta de +0,3%.
- **Aparelho (A13), depois da A:** tempo até o texto no meio de um capítulo longo, com 4, 8 e 12 ms; e quadros perdidos
  na animação de abertura do app, que é o risco da A. Se 12 ms a prejudicar, vale 8.
- **Aparelho, depois da B:** o mesmo ponto, mais subir 5 telas logo depois de abrir.
- **Memória:** pico com dois trechos no máximo igual ao de hoje.

## Divisão em PRs

| PR | Conteúdo | Tamanho |
|---|---|---|
| 1 | Casos de benchmark e parte A | Pequeno |
| 2 | `open(alignment:)` e `resumeAlignment`, com guias em português e inglês | Pequeno |
| 3 | `FlowLayouter` com `from` e `until`, ponto seguro e emenda; desligado, com o corpus como prova | Médio |
| 4 | Dois lugares por capítulo no índice, na memória e no cache; sem efeito visível | Médio |
| 5 | Vista, sessão e agendador usam os dois trechos; é o que o leitor vê | Médio a grande |

1 e 2 são independentes e podem sair já. Medir a A no aparelho antes de começar o 5. A #172 fecha com o 5 para a
rolagem; páginas viram issue própria, conforme a pergunta 2.

## Riscos

- **A emenda** é a peça sem prova: a altura dela não foi medida. Mitigação: o PR 3 sai desligado e prova no corpus.
- **O PR 4 mexe em muitos lugares** que hoje tratam capítulo e índice como a mesma coisa.
- **A A pode engasgar a animação de abertura** do app. Só o aparelho responde.
- **O ganho da B é simulado** com o trabalho equivalente, não com a B no leitor.

## Fora do escopo

- Mais de dois trechos, ou trechos sempre: só se a espera ao subir incomodar.
- Pontos de retomada em disco.
- Ler só parte do capítulo no worker.
- Abrir no meio de uma tabela, float ou caixa com fundo.
- Partir do meio no modo de páginas.

## Perguntas para o usuário

1. A parte A vale também quando há texto **antigo** na tela e o leitor espera um salto, uma busca ou uma troca de letra?
   Recomendo que sim para salto e busca, com o dedo fora da tela; a troca de letra fica em 4 ms, porque o controle
   costuma estar em uso.
2. Em páginas, o que é pior: esperar mais ao abrir, ou às vezes repetir algumas linhas numa virada? Recomendo medir a A
   no aparelho antes de decidir.
