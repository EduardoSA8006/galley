# Rolagem que mostra o texto conforme fica pronto (0.3.0)

Data: 2026-12-23. Estado: **aprovada pelo usuário em 2026-12-23**, depois de revisada. Plano: `docs/superpowers/plans/2026-12-23-galley-030-rolagem-progressiva.md`.

Base: `origin/main` em b00d16f4. Linhas citadas dessa revisão, relativas a `lib/src/features/`. Investigação, sondas
e protótipo: `.superpowers/release-0.3.0/inv-134.md` e `inv-134/`; revisão: `spec134-review.md`. Os números são de sondas com medidor simulado:
valem como ordem de grandeza. Nada foi testado em aparelho nem com leitor de tela real.

## Problema

Na rolagem, o texto só aparece quando o capítulo inteiro está montado. O fluxo sem páginas emite uma página única no
fim (`block_layout.dart`, `_finish`), que só então é cortada em faixas da altura da tela. Quadros até o texto, hoje:

| Parágrafos | 300 | 800 | 1.600 | 3.000 |
|---|---|---|---|---|
| Rolagem, começo ou meio | 14 | 32 | 62 | 114 |
| Páginas, começo | 2 | 2 | 2 | 2 |

Trocar uma preferência no meio da leitura (#115) espera a mesma conta.

## Objetivos

- Abrir no começo de um capítulo custa o mesmo com qualquer tamanho de capítulo.
- Abrir no meio, ou trocar preferência, espera só até a posição de leitura.
- O resultado final é idêntico ao do capítulo montado de uma vez.
- Uma faixa mostrada nunca muda, e o texto na tela nunca pula (#113).
- Custo de até **+0,3%** de instruções em qualquer caso; memória de pico igual ou menor.

## Não objetivos

- **Começar a montar na posição de leitura** (opção b): o meio do capítulo continua crescendo com a distância até o
  alvo, como no modo de páginas. Vira issue própria.
- **Fatia de 12 ms** (opção c): só depois de medir em aparelho.
- **#66:** as duas etapas somem desde a 0.2.3 nas sondas; falta conferir em aparelho.
- **Dividir uma tabela, um float ou um `inline-block`:** cada um é montado inteiro antes de entrar no fluxo. Um
  capítulo que é uma tabela só continua como hoje.

## Desenho em resumo

1. O fluxo diz até que altura o texto está **assentado**: nada que ainda vai ser montado pode mudar dali para cima.
2. Um **cortador** recebe só os itens novos e os põe nas faixas. Faixa inteira acima da linha assentada é publicada.
3. O capítulo passa a ter três estados na rolagem: **estimado**, **parcial** (começo exato, resto estimado) e
   **exato**.
4. A vista mostra as faixas publicadas; abaixo delas fica o esqueleto que já existe para capítulo estimado.
5. Com a tela servida, o agendador alterna o resto do capítulo com os vizinhos, sem depender da fatia ociosa.

### Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Cortar | Cortador com estado, uma passada só | Refazer todas as faixas a cada dobra (protótipo): +10% com 800 parágrafos, +16% com 3.000 |
| Garantir que não muda | Limite de subida no layout | Confiar no corpus; refazer a faixa se mudar: o texto pularia |
| Resto do capítulo | Fase própria do agendador | Fatia ociosa: não roda com o app animando. Em `chapterDemands` (protótipo): mistura "vizinho" com "este" |
| Fim provisório | Esqueleto com rolagem livre (decisão 1) | Travar a rolagem no fim do texto pronto |

## 1. A linha assentada, e por que nada acima dela muda

Tudo em coordenadas da faixa do capítulo, que começa na margem de cima (o `y` do fluxo mais `originTop`). `alto` é o
maior `y` já alcançado no fluxo principal, `h` a altura da tela, e

```
assentado = min( alto − h , topo de cada barreira aberta )
publica a faixa k quando (k + 1) · h < assentado − h
```

A folga é de duas telas: uma é o limite de subida, a outra garante a altura (§3). Por origem de mudança:

| O que poderia mudar uma faixa pronta | Por que não muda |
|---|---|
| **Margem negativa** que sobe o conteúdo seguinte | **Limite de subida (novo):** na rolagem, nada sobe mais de uma tela acima de `alto`. É a trava que o modo de páginas já tem no topo da página (`_intoPageV`), com o mesmo aviso `layout.contentLimited`. Depende só do conteúdo e da tela, nunca de quando se publicou |
| **Floats** | Um float entra no `y` do fluxo ou abaixo e nunca acima de onde apareceu (`_tryPlaceFloat`, `minY`). Sem páginas, nenhum é adiado |
| **Conteúdo que sobe para fora de um float, célula, legenda ou `inline-block`** (margem negativa interna) | Ao entrar no fluxo principal, uma leitura de `_deepV` dá o topo real do conteúdo, aninhados incluídos; se passar do limite, desce. É o que o modo de páginas já faz com floats |
| **Texto ao lado de um float alto** | `alto` é o `y` do texto, não o fim do float. O float já posto entra em todas as faixas que cruza, inclusive as ainda abertas |
| **Tabelas, legendas, `inline-block`, notas no texto** | Montados à parte e postos de uma vez, já com posição final. Enquanto não entram, `alto` não anda |
| **Fundo e borda de caixa ainda aberta** | Entra na faixa com altura provisória que passa do pé da faixa. Reta, sai o mesmo desenho |
| **Canto arredondado** | O raio encolhe com a altura quando ela é pequena. A caixa é **barreira** até a altura mínima garantida (`alto − h − topo`) ser ≥ 2 × largura; dali em diante quem limita é a largura. A curva de baixo sobe o raio acima do pé: a folga dessa caixa soma o maior raio |
| **Borda lateral tracejada ou pontilhada** | O pintor traça o lado esquerdo do pé para o topo (`page_painter.dart:977`): o desenho depende da altura final. A caixa é **barreira** até fechar |
| **Marcador de lista ainda não posto** | Item sem linha de texto põe o marcador ao fechar, no topo dele (`_closeBlock` → `_emitMarker`). O item é **barreira** enquanto o marcador está pendente |
| **Órfãs, viúvas, quebras** | Sem páginas não há corte: nenhuma dessas regras age. O vão de quebra forçada é somado antes do bloco |
| **Imagem que chega depois** | Os tamanhos são lidos antes do layout; faltando, a caixa já nasce com o tamanho de reserva |
| **Última faixa** (altura menor, itens além do fim) | O capítulo termina sempre abaixo da faixa publicada, pelo limite de subida |

### Quando a posição de leitura está pronta

`isDetermined` responde "sim" quando uma faixa já mostrou uma posição **posterior** no documento. Com conteúdo lado a
lado a posterior aparece antes, e o livro abriria até 11 faixas longe do lugar (sonda da revisão: float alto com texto
ao lado, duas células altas, dois `inline-block`, dois floats). Na rolagem parcial, seja `r` o trecho publicado que
responde pelo alvo: o primeiro, na ordem do documento, cujo fim vem depois dele (`_firstEndAfter`). O alvo está pronto
se `r` existe e:

- `r` começa no alvo ou antes: a faixa o mostra; **ou**
- `r` começa antes de tudo o que está aberto, `min(firstOpen, pendingNode)`: a menor posição nas faixas por publicar e
  o primeiro nó do que ainda está em montagem (tabela, float, `inline-block`, parágrafo em curso).

Quem se compara com o que está aberto é **`r`, não o alvo**. O sumário e os links apontam para um elemento,
`(elemento, 0)`, que nenhuma faixa mostra: o alvo pode vir antes do que está aberto e, mesmo assim, a resposta ser o
texto ao lado de um float ainda por publicar (até 14 faixas de erro na sonda da revisão). Se a resposta certa ainda
estivesse aberta, ela viria antes de `r`, e `r` não passaria.

O cortador guarda a menor posição de cada faixa aberta; a conta é feita ao publicar. A regra vale para `pageOf`,
`_window`, o progresso e a janela de memória, que fazem a mesma pergunta. O modo de páginas não muda.

Consequência aceita: num capítulo com margem negativa maior que uma tela, a rolagem passa a segurar a subida. Em
5.314 capítulos do corpus não há nenhum: a maior subida é de 71 px (livros do Project Gutenberg e do Standard Ebooks,
que não representam livro comercial).

A tabela é o argumento; os testes o conferem. Em modo de depuração, um `assert` no cortador recusa item que caia numa
faixa publicada.

## 2. Cortar uma vez só

`_strips` (`book_paginator.dart:2037`) vira a classe `StripCutter`, com estado:

- `add(ordem, itens, posições)` distribui itens finais nas faixas que cruzam, também nas que ainda não saíram.
- `takeUntil(y, abertas)` fecha as faixas prontas, com as caixas abertas no lugar delas na pintura (`ordem`).
- `finish(altura)` fecha o resto.

Cada item é visitado uma vez, com ou sem publicação antecipada. **O caminho é o mesmo** para montar de uma vez, em
partes, refazer uma faixa e o layout simples: não há duas versões para divergir.

O fluxo entrega cada entrada uma vez e a esquece. Marcador e linhas vizinhas são resolvidos juntos, porque a faixa do
marcador é a da linha de base dele.

**O que é "idêntico".** Uma caixa aberta sai com altura provisória, maior que a faixa. A altura vira definitiva quando
a caixa fecha, e só entra assim nas faixas publicadas depois. Comparam-se, faixa a faixa e na ordem de pintura:

- texto, imagens, marcadores e posições: iguais;
- caixa: esquerda, topo, largura, fundo, raios e lados; o pé e a borda de baixo só quando o pé real cai na faixa. Se
  não cai, basta que ambas passem do pé dela;
- índice, início de cada faixa e altura do capítulo: iguais.

Uma função só (`expectSameStrips`) serve a todos os testes e ao corpus. O tamanho da fatia fica fixo na comparação:
**já hoje** ele muda o último bit da soma das alturas, e uma linha exatamente na borda pode trocar de faixa.

**Custo medido** (sonda do cortador com memória, sem as barreiras; instruções em AOT, contra b00d16f4):

| Caso | Uma vez só | Em partes |
|---|---|---|
| 800 parágrafos | −5,1% | **−2,5%** |
| 3.000 parágrafos | −9,2% | **−5,8%** |
| 800 itens de lista | −3,0% | **−0,6%** |
| 800 parágrafos numa caixa com borda | −4,6% | **−2,6%** |
| 3.000 parágrafos curtos | −6,1% | −6,2% |
| 800 até a primeira tela | | **−95%** |
| 800 em modo de páginas | +0,05% | +0,06% |

É mais barato porque some a página única intermediária, que copiava cada item antes de ele ser copiado para a faixa.

**Igualdade medida** (320 livros, 5.634 capítulos, 157.147 faixas, 340 × 600): em partes = de uma vez em **todos**;
142.045 faixas saíram antes do fim e nenhum item caiu depois numa delas. Alvo em texto: a regra
de hoje erraria em 185 capítulos, quase sempre por uma faixa; comparar com o que está aberto, em nenhum. Alvo em
elemento: a regra final do §1 não errou nenhum em 20 livros (355.820 elementos).

**Benchmark:** quatro casos novos no R1, em commit próprio e primeiro, para a base também os ter:
`layout/scroll-chapter-800` (capítulo inteiro), `layout/scroll-list-800` (lista, onde as barreiras agem),
`layout/scroll-floats-800` (floats e tabelas, por causa do `_deepV`) e `layout/scroll-first-window` (até a primeira
tela). Meta: ≤ +0,3% em todos e nos existentes, medida já ao fim da publicação em partes.

## 3. Altura do capítulo parcial

`P` é o fim das faixas publicadas e `X` a altura final, só conhecida no fim.

```
altura mostrada E = max(estimativa em telas × h , P + h)
```

O modelo ganha `setPartial(capítulo, P, E)`. Pela folga do §1, `X ≥ P + h`: completar nunca corta abaixo do que está
na tela, nem encolhe a rolagem sob o leitor.

**Barra de rolagem:** usa `E`, como hoje usa a estimativa. Pode mudar de tamanho enquanto o capítulo monta e uma vez
no fim. O texto não se move com ela.

| Situação | O que acontece |
|---|---|
| Topo da tela dentro de `P` | Só muda altura abaixo da tela: nada se move |
| **Leitor mais rápido que a montagem** | Abaixo de `P` há esqueleto. O texto entra no lugar, sem mover a rolagem. O resto do capítulo fica urgente quando o fim do pronto está a ≤ 0,7 s de movimento ou a ≤ 1 tela |
| Topo no esqueleto, capítulo completa com `X` maior | Mesma distância do começo do capítulo |
| Topo no esqueleto, `X` menor que o topo | Fica na mesma proporção **do trecho que faltava**, `P` a `E` → `P` a `X`. Nunca cai em texto já lido nem no capítulo seguinte |
| **Fim provisório** | Não é fim: não há repouso, página nem fim de livro ali. A posição informada continua a última exata |
| **Capítulo seguinte já na tela, com o de cima incompleto** | A âncora passa a ser o primeiro **texto** visível, não o capítulo do topo. A mudança de altura acima dele é corrigida no mesmo quadro (`takeCorrectionAt`) |
| Entrada pela frente no capítulo seguinte | Ele é pedido como hoje, pela distância até `E`, e alterna com o resto do atual (§8) |
| **Giro de tela ou preferência no meio** | O trabalho antigo é largado e a tela antiga fica (§5). A âncora é a última posição exata, mesmo com o topo no esqueleto |
| Topo voltando para dentro de um capítulo anterior incompleto | Esqueleto até completar. Se só há esqueleto na tela, vale a regra da distância do começo; guardar a do fim fica em PENDENCIAS |

Só a âncora pelo primeiro texto visível é regra nova para capítulos de cima. Hoje a âncora é o capítulo do topo: com
esqueleto no topo e o capítulo seguinte embaixo, o texto de baixo pularia quando o de cima completasse.

`stripsIn` hoje prende o intervalo à última faixa do capítulo e, com o topo além de `P`, devolveria como visível uma
faixa fora da tela. Passa a não devolver nenhuma desse capítulo.

## 4. Quem usa posição, quando o trecho ainda não existe

Regra única: **posição não montada tem resposta "ainda não", nunca a última faixa pronta.** O modo de páginas já vive
com capítulo em andamento, e a sessão já tem os estados (`_Waiting`, `_Move.unknown`).

| Quem | Comportamento |
|---|---|
| `goTo`, sumário, link, marcador | `pageOf` devolve `null` → o pedido espera com a tela atual; o alvo vira prioridade; o salto sai com a faixa dele e as duas seguintes prontas |
| Busca | Lê o texto do livro, não o layout: resultados completos. Ir a um deles é um `goTo` |
| Destaques | Pintados por faixa. Um que cruza `P` aparece até ali e continua quando a faixa entra |
| Seleção | O texto vem do livro. A alça para na última faixa pronta e segue quando a próxima entra; faixa publicada não muda, então a seleção em curso continua válida |
| Voz | A frase seguinte fora de `P` é um `goTo` de fala: a fala não para; a tela acompanha quando a faixa sai |
| Esqueleto no topo da tela | A vista informa as faixas visíveis, a janela e os pedidos, mas não a posição (ver abaixo) |
| Leitor de tela | Só anuncia faixas publicadas; o esqueleto não tem nó. Rolar para dentro dele não emite repouso |
| Notas | O popup tem layout próprio: nada muda. A volta da nota é um `goTo` |
| `positionAtPoint`, `_topAt` | Hoje prende o topo à última faixa (`galley_scroll_view.dart:1897`). No esqueleto passa a responder "sem posição exata": não informa, não assenta, não grava |
| `pagesLeftInChapter` | `null` até o capítulo completar, como no modo de páginas |
| `isLastPage` | Falso até o último capítulo completar (`_move` devolve `unknown`) |

**Montar o visível e informar a posição são duas coisas.** `focusScroll` hoje faz as duas. Sair cedo no esqueleto
deixaria sem texto a faixa do capítulo seguinte que já está na tela. Separam-se:

- **sempre:** faixas visíveis, montagem delas, janela à frente, pedidos de capítulo;
- **só com posição exata:** âncora, `position`, `PageChanged`, repouso e lugar salvo.

Sem posição exata, o agendador mira a faixa publicada mais perto do topo, não a âncora antiga.

Capítulo **sem nenhuma** faixa vale como o trecho sem texto do parcial: também não há posição exata, e fica a última.
(Mudou em 2026-12-24, na revisão do R2. Antes informava o começo dele, como antes da rolagem progressiva: bastava abrir
no fim do livro, ou trocar a letra ali, para o lugar salvo ir ao começo de um capítulo longo que o leitor nem abriu.)
Um capítulo vazio de verdade, ou que falha e vira bloco de aviso, completa e volta a dar posição.

**Progresso (#39).** Nada a mudar: com o capítulo incompleto, `_progressOf` já não chega a 1. Entra só o teste.
`chapterOf` não depende do layout.

**Fim do livro (PR 7, conferido em 7b0306dd).** Encaixa sem mudança: `_checkBookEnd` exige `_move` igual a `edge`, que
só existe com o último capítulo **completo**, e no esqueleto o relatório sai antes do `reportRest`. Quando o capítulo
completa com o leitor parado no fim, o relatório seguinte emite o evento, depois do `PositionSettled`. Entram testes.

## 5. Troca de preferência (#115)

A sessão já segura a tela antiga até a nova ter conteúdo (`_toward` → `_commit`). O que a prendia era a espera pelo
capítulo inteiro. Passa a valer:

- A troca acontece quando as faixas do capítulo do alvo que cobrem a tela, **da posição de leitura para baixo**, têm
  texto. `_scrollView` hoje para numa faixa fora do índice; se ela é do mesmo capítulo e para baixo, o pedido espera.
- **Não espera** a faixa de cima nem outro capítulo, como hoje. Com barra de status, o começo de um capítulo encosta no
  fim do anterior: esperá-lo levaria o sumário de 3 para 64 quadros (anterior de 800 parágrafos) ou 233 (3.000).
- Na posição de leitura não há quadro em branco nem esqueleto entre a tela antiga e a nova. No fim de um capítulo, o
  começo do seguinte pode chegar depois, como hoje.
- Várias mudanças seguidas (o controle da fonte arrastado) largam o trabalho anterior, como hoje (#110).
- `isRepaginating` cai na troca, com o capítulo ainda parcial. `layoutComplete` continua sendo o livro inteiro.

O tempo depende da distância até a posição: perto do começo, imediato; no meio de 800 parágrafos, metade de hoje.

**Fica como está:** rolar durante a espera não conta; a troca volta à posição de antes. Vai para PENDENCIAS.

## 6. Memória e o teto de 2.000 parágrafos

- **Até 2.000 parágrafos:** as faixas ficam presas à medida que saem, até o capítulo sair da vizinhança. Mesmo total
  de hoje.
- **Ao passar de 2.000:** a janela solta as faixas de longe, uma vez, e daí em diante só as da janela ficam vivas. O
  fluxo não relê parágrafo já entregue. O pico cai: na sonda, com 4.000 parágrafos, de 4.000 vivos para 2.011 (com
  800 e 2.001, igual).
- Parágrafo que atravessa a última faixa pronta fica preso pela faixa aberta.
- **Voltar a uma faixa solta** refaz o capítulo do começo, com o mesmo cortador, e **para** ao cobrir a pedida e a
  vizinhança dela (até 2.000 parágrafos, 256 faixas). Com o capítulo ainda parcial, os dois layouts convivem, e o
  refazer nunca entrega faixa que o índice não tem.

## 7. Erro, cancelamento e caches

- **Erro interno no meio do capítulo.** Hoje o capítulo recomeça no layout simples. Com faixas na tela, isso trocaria
  o texto sob o leitor. Passa a valer: geração nova **sem** `reconfigure` (que limparia o estado e lançaria de novo),
  capítulo mantido no layout simples até a próxima configuração, tela antiga até a nova ter a posição de leitura.
  A entrega ao cortador fica no mesmo `try` do layout: um erro ali segue este caminho.
  **No máximo um recomeço por capítulo e configuração**, com um diagnóstico só; se o simples também falhar, o capítulo
  fica sem páginas, como hoje.
- **Cancelamento** (o leitor foi para longe): capítulo parcial fora da tela é solto e volta a estimado, **com a
  altura que tinha**, para a rolagem não mudar. Capítulo com faixa na tela nunca é solto.
- **Caches:** só capítulo completo é guardado. Reabrir usa o cache inteiro ou nada.
- **Tema (só cor):** faixas publicadas seguem o caminho que o modo de páginas usa com capítulo em andamento.
- **Livro fechado no meio:** o fluxo e as faixas são soltos juntos.

## 8. Ordem da montagem

1. **A tela:** as faixas visíveis.
2. **A margem à frente:** as duas faixas depois da do topo, do capítulo na tela. Aqui sai `targetReady`.
3. **Pedidos urgentes:** o que o leitor alcança em 0,7 s, seja o fim do texto pronto (`P`), seja um vizinho; o prazo
   mais curto primeiro. A menos de uma tela de `P`, o capítulo atual sempre vem primeiro.
4. **De fundo, alternando fatia a fatia:** uma do resto do capítulo atual, uma do vizinho pedido. O atual nunca para, e o
   anterior não espera ele acabar. Sem vizinho pedido, todas são do atual.
5. **Ocioso:** o resto do livro, começando pelo capítulo do alvo.

Mudanças em relação a hoje:

- **O capítulo anterior sai da janela do alvo na rolagem** (`_window`, `kPriorityPagesBehind`). Hoje ele vem inteiro
  antes: ao abrir pelo sumário, o capítulo pararia em 3 faixas até o quadro 64 ou 233. Continua pedido pela vista, que
  já o pede a menos de 3 telas do começo.
- Com a janela pronta, a **fase urgente** não chama mais `step`. O `step` que já começa pronto segue adiantando o livro
  (é o que a fatia ociosa usa), mas pelo capítulo do alvo, não pelo primeiro incompleto.
- O resto do capítulo é uma fase do agendador, fora de `chapterDemands`.

## 9. Os 17 testes que falham no protótipo

Nenhum é apagado. "Defeito" quer dizer que o protótipo errou e o teste fica intacto.

| # | Teste | Veredito | Por quê |
|---|---|---|---|
| 1 | `galley_scroll_view`: pixel monotônico ao atravessar o fim do 0 | Muda o preparo | Lê `scrollExtentOf(0)!` logo ao abrir (`:669`): supõe capítulo completo. Completar o 0 antes; todas as conferências ficam |
| 2 | idem: capítulo de cima estimado fica exato, o do topo não pula | Muda o preparo | Falha só o controle "há arredondamento". Causa confirmada na revisão: no pouso o capítulo 0 deixou de ser exato (3.120 estimado, 2.023,3 real), e a soma ficou inteira. Completar o 0 antes; "não pula" fica |
| 3 | `scroll_open_mid`: capítulo do alvo exato sem a fatia ociosa | Muda a hora | O texto aparece antes de o capítulo ser exato. Passa a esperar o exato e conferir, como hoje, que o ocioso não o fez |
| 4 | `scroll_repagination_place` #110: 5 mudanças custam o mesmo que uma | Muda o preparo | Só o controle ("> 5 fatias") falha: agora são 3. Âncora mais funda; as igualdades ficam |
| 5, 6 | `layout_scheduler`: capítulo urgente começa na 1ª fatia, com foco novo (2 casos) | Muda o preparo | Falha a condição inicial `isComplete(0)` (`:926`), não a vez do pedido. Completar o 0 também pelo fundo; "1 fatia" fica |
| 7–11 | `chapter_demand` (5 casos) | **Mantém, defeito** | O protótipo pôs o próprio capítulo na lista de vizinhos. Com a fase própria (§8), a função não muda |
| 12 | `reading_modes` #52: `targetReady` com o capítulo completo | Muda a suposição | `targetReady` passa a ser "a janela do alvo está publicada". "Os vizinhos ficam para depois" fica, e entra: o capítulo **não** está completo |
| 13 | idem: acima do teto guarda só a janela | **Mantém, defeito** | O protótipo prendia o capítulo sem olhar o teto |
| 14 | idem: teto de páginas em trecho só de imagens | **Mantém, defeito** | Mesma causa |
| 15, 16 | idem: rolar 4.000 parágrafos, para a frente e para trás | **Mantém, defeito** | 4.035 parágrafos vivos contra 2.136 permitidos |
| 17 | idem: entregar as faixas visita os parágrafos delas | **Mantém, defeito** | 13.164 visitas contra 8.004: é o recorte repetido, que o §2 elimina |

Resumo: 10 mantidos como estão, 5 com o preparo ajustado, 2 (3 e 12) com a suposição de capítulo completo trocada.

## 10. Testes novos

- **Quadros até o texto:** 300, 800, 1.600 e 3.000 parágrafos, no começo: o mesmo número, ≤ 6 (o protótipo, com folga de uma
  tela a menos, fez 3). Hoje: 14 a 114.
- **Alvo pronto:** os quatro casos lado a lado do §1 e a forma, em texto inventado, dos dois capítulos do corpus em que
  a regra antiga errava. Falham com `isDetermined` como está. Cada caso com alvo em texto e em elemento,
  `(elemento, 0)`, como os do sumário.
- **Sumário:** barra de status e capítulo anterior de 3.000 parágrafos: texto no mesmo quadro que com um de 5.
- **Meio do capítulo:** medições até o texto ≤ parágrafos até o alvo + 6 telas.
- **Igualdade:** montado em partes, idêntico ao de uma vez, pela definição do §2. Em casos feitos para cada linha da tabela do §1 e em capítulos sorteados com semente fixa.
- **Faixa publicada não muda:** a mesma instância do começo ao fim.
- **Nada pula:** a cada quadro, o retângulo da linha de cima muda só pelo que o leitor rolou.
- Uma linha de cada tabela dos §§3, 4 e 7.

## 11. Encaixe com o resto da 0.3.0

| PR | Onde se encontram | Ordem |
|---|---|---|
| #39, #127, 3 e 7 | paginador, `block_layout.dart`, `_strips`, sessão | Prontos: antes do R1 |
| 9b | `block_layout.dart` | Já em curso: antes do R1 |
| 4 (toque duplo) | `galley_scroll_view.dart`, sessão | Ao lado do R1; antes do R2 |
| 10 | nenhum arquivo em comum | Ao lado do R1 |
| #133 | `block_layout.dart` | Depois do R1, ao lado do R2 |

Ordem: **9b → R1 (com 4 e 10 em paralelo) → R2 (com #133 em paralelo) → R3**, e a 6a depois da #133. O 9b e o 4 não
esperam por esta entrega; só a #133 e a 6a esperam o R1.

**Três PRs.** R1: só layout, desligado, sem efeito para o leitor. R2: vista, sessão e agendador; é o que o leitor vê.
R3: erro interno com faixas na tela. Sem o R3, esse caso raro troca o texto sob o leitor; não há falha. Os três entram
na 0.3.0.

## 12. O que o leitor percebe

1. Capítulo longo abre com o texto quase na hora, em vez de esperar tudo.
2. Mudar fonte, margem ou espaçamento reage mais cedo, mais ainda perto do começo do capítulo.
3. A barra de rolagem pode se ajustar por alguns instantes depois de abrir.
4. Rolar muito rápido logo depois de abrir pode mostrar o esqueleto cinza por um momento.
5. "Páginas que faltam no capítulo" demora um pouco a aparecer na rolagem, como já demora no modo de páginas.

## 13. Riscos

- **As barreiras, o limite de subida e a leitura de `_deepV` não entraram na medição de custo.** As barreiras são uma comparação por unidade; a folga até a meta é de 0,9 ponto no
  pior caso (lista).
- **Uma origem de mudança que a tabela do §1 não prevê.** Mitigação: limite de subida no próprio layout, `assert`,
  sorteio e corpus nos 320 livros.
- **O R1 mexe em `block_layout.dart`,** o arquivo mais disputado. Mitigação: poucos pontos, onda própria.
- **Aparelho lento:** o ganho em quadros é medido com relógio simulado. O tempo real fica para o medidor em aparelho.
- **Fundo mais ativo:** o capítulo monta enquanto se lê. É o mesmo trabalho de antes, em outra hora.

## Decisões do usuário (2026-12-23)

1. Leitor mais rápido que a montagem: esqueleto, com rolagem livre.
2. Esta entrega fecha a #134 e a #115. O tempo ao abrir no meio de um capítulo vira issue nova.
