# Rolagem que mostra o texto conforme fica pronto (0.3.0)

Data: 2026-12-23. Estado: **rascunho, espera aprovação do usuário**. A opção (a) da #134/#115 já está aprovada; o
desenho abaixo, não. Plano: `docs/superpowers/plans/2026-12-23-galley-030-rolagem-progressiva.md`.

Base: `origin/main` em b00d16f4. Linhas citadas dessa revisão, relativas a `lib/src/features/`. Investigação, sondas
e protótipo: `.superpowers/release-0.3.0/inv-134.md` e `inv-134/`. Os números são de sondas com medidor simulado:
valem como ordem de grandeza. Nada foi testado em aparelho nem com leitor de tela real. **(minha)** marca escolha do
autor que o usuário ainda não viu. **(inferido)** marca o que o código sugere e nenhum teste confirmou.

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
  alvo, como no modo de páginas. Vai para "Fora da 0.3.0".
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
5. O agendador termina o capítulo depois que a tela está servida, sem depender da fatia ociosa.

### Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Cortar | Cortador com estado, uma passada só | Refazer todas as faixas a cada dobra (protótipo): +10% com 800 parágrafos, +16% com 3.000 |
| Garantir que não muda | Limite de subida no layout | Confiar no corpus; refazer a faixa se mudar: o texto pularia |
| Resto do capítulo | Fase própria do agendador | Fatia ociosa: não roda com o app animando. Em `chapterDemands` (protótipo): mistura "vizinho" com "este" |
| Fim provisório | Esqueleto, como hoje | Travar a rolagem no fim do texto pronto: ver "Decisões abertas" |

## 1. A linha assentada, e por que nada acima dela muda

Em cada ponto do fluxo principal: `alto` é o maior `y` já alcançado, `h` a altura da tela, e

```
assentado = min( alto − h , topo de cada barreira aberta )
publica a faixa k quando (k + 1) · h < assentado − h
```

A folga é de duas telas: uma é o limite de subida, a outra garante a altura (§3). Por origem de mudança:

| O que poderia mudar uma faixa pronta | Por que não muda |
|---|---|
| **Margem negativa** que sobe o conteúdo seguinte | **Limite de subida (novo):** na rolagem, nada sobe mais de uma tela acima de `alto`. É a trava que o modo de páginas já tem no topo da página (`_intoPageV`), com o mesmo aviso `layout.contentLimited`. Depende só do conteúdo e da tela, nunca de quando se publicou |
| **Floats** | Um float entra no `y` do fluxo ou abaixo e nunca acima de onde apareceu (`_tryPlaceFloat`, `minY`). Sem páginas, nenhum é adiado |
| **Conteúdo que sobe para fora de um float, célula, legenda ou `inline-block`** (margem negativa interna) | Hoje só o modo de páginas trava isso. Cada contexto local passa a guardar quanto subiu acima da própria origem, somando os aninhados; ao entrar no fluxo, desce o que passar do limite. Custo constante por contexto, sem reler o conteúdo |
| **Texto ao lado de um float alto** | `alto` é o `y` do texto, não o fim do float. O float já posto entra em todas as faixas que cruza, inclusive as ainda abertas |
| **Tabelas, legendas, `inline-block`, notas no texto** | Montados à parte e postos de uma vez, já com posição final. Enquanto não entram, `alto` não anda |
| **Fundo e borda de caixa ainda aberta** | Entra na faixa com altura provisória que passa do pé da faixa. Reta, sai o mesmo desenho |
| **Canto arredondado** | O raio encolhe com a altura quando ela é pequena. A caixa é **barreira** até ter altura ≥ 2 × largura; dali em diante quem limita é a largura |
| **Borda lateral tracejada ou pontilhada** | O pintor traça o lado esquerdo do pé para o topo (`page_painter.dart:977`): o desenho depende da altura final. A caixa é **barreira** até fechar |
| **Marcador de lista ainda não posto** | Item sem linha de texto põe o marcador ao fechar, no topo dele (`_closeBlock` → `_emitMarker`). O item é **barreira** enquanto o marcador está pendente |
| **Órfãs, viúvas, quebras** | Sem páginas não há corte: nenhuma dessas regras age. O vão de quebra forçada é somado antes do bloco |
| **Imagem que chega depois** | Os tamanhos são lidos antes do layout; faltando, a caixa já nasce com o tamanho de reserva |
| **Última faixa** (altura menor, itens além do fim) | O capítulo termina sempre abaixo da faixa publicada, pelo limite de subida |

Consequência aceita: num capítulo com margem negativa maior que uma tela, a rolagem passa a segurar a subida. Em
5.314 capítulos do corpus não há nenhum.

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

**Benchmark:** dois casos novos no PR 1, em commit próprio e primeiro, para a base também os ter:
`layout/scroll-chapter-800` (capítulo inteiro) e `layout/scroll-first-window` (até a primeira tela). Meta: ≤ +0,3% no
primeiro e nos existentes; o segundo deve cair muito (1,26 bi → 0,023 bi de instruções no protótipo).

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
| Entrada pela frente no capítulo seguinte | Ele é pedido como hoje, pela distância até `E`; enquanto o atual está parcial, o resto do atual vem antes |
| **Giro de tela ou preferência no meio** | O trabalho antigo é largado e a tela antiga fica (§5). A âncora é a última posição exata, mesmo com o topo no esqueleto |
| Topo voltando para dentro de um capítulo anterior incompleto | Esqueleto até completar. Se só há esqueleto na tela, vale a regra da distância do começo; guardar a do fim fica em PENDENCIAS |

Só a âncora pelo primeiro texto visível é regra nova para capítulos de cima. Hoje a âncora é o capítulo do topo: com
esqueleto no topo e o capítulo seguinte embaixo, o texto de baixo pularia quando o de cima completasse.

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
| Leitor de tela | Só anuncia faixas publicadas; o esqueleto não tem nó. Rolar para dentro dele não emite repouso |
| Notas | O popup tem layout próprio: nada muda. A volta da nota é um `goTo` |
| `positionAtPoint`, `_topAt` | Hoje prende o topo à última faixa (`galley_scroll_view.dart:1897`). No esqueleto passa a responder "sem posição exata": não informa, não assenta, não grava |
| `pagesLeftInChapter` | `null` até o capítulo completar, como no modo de páginas |
| `isLastPage` | Falso até o último capítulo completar (`_move` devolve `unknown`) |

**Progresso (#39).** `progressOf` e `knownProgressOf` contam páginas feitas ou estimadas. Capítulo parcial conta
`max(estimativa, feitas + 1)`: a faixa que falta existe sempre, e o progresso nunca chega a 1 no fim provisório.
`chapterOf` não depende do layout.

**Fim do livro (PR 7).** `BookEndReached` só sai com o último capítulo **completo** e o fim dele na tela.
`reportRest` recebe `endVisible: false` enquanto o capítulo é parcial.

**Sobre `finishedBook`:** o nome não existe em nenhuma branch do repo nem nos documentos. Entendi como o aviso de
livro terminado: no pacote, são `isLastPage`, `progress == 1` e `BookEndReached`, os três cobertos acima.

## 5. Troca de preferência (#115)

A sessão já segura a tela antiga até a nova ter conteúdo (`_toward` → `_commit`). O que a prendia era a espera pelo
capítulo inteiro. Passa a valer:

- `_scrollView` hoje para numa faixa fora do índice; com o capítulo parcial, isso trocaria com a tela meio vazia.
- A troca acontece quando **todas as faixas que cobrem a tela** na posição de leitura têm texto, não só a primeira.
- Nenhum quadro em branco nem com esqueleto entre a tela antiga e a nova.
- Várias mudanças seguidas (o controle da fonte arrastado) largam o trabalho anterior, como hoje (#110).
- `isRepaginating` cai na troca, com o capítulo ainda parcial. `layoutComplete` continua sendo o livro inteiro.

O tempo depende da distância até a posição: perto do começo, imediato; no meio de 800 parágrafos, metade de hoje.

## 6. Memória e o teto de 2.000 parágrafos

- **Até 2.000 parágrafos:** as faixas ficam presas à medida que saem, até o capítulo sair da vizinhança. Mesmo total
  de hoje.
- **Ao passar de 2.000:** a janela solta as faixas de longe, uma vez, e daí em diante só as da janela ficam vivas. O
  fluxo não relê parágrafo já entregue. O pico cai, porque hoje o capítulo inteiro vive até o fim.
- Parágrafo que atravessa a última faixa pronta fica preso pela faixa aberta.
- Rolar de volta para uma faixa solta refaz o capítulo, como hoje, com até 2.000 parágrafos em volta do pedido.

## 7. Erro, cancelamento e caches

- **Erro interno no meio do capítulo.** Hoje o capítulo recomeça no layout simples. Com faixas na tela, isso trocaria
  o texto sob o leitor. Passa a ser tratado como **troca de preferência**: geração nova, tela antiga até a nova ter a
  posição de leitura, âncora mantida. O diagnóstico é o mesmo.
- **Cancelamento** (o leitor foi para longe): capítulo parcial fora da tela é solto e volta a estimado, **com a
  altura que tinha**, para a rolagem não mudar. Capítulo com faixa na tela nunca é solto.
- **Caches:** só capítulo completo é guardado. Reabrir usa o cache inteiro ou nada.
- **Tema (só cor):** faixas publicadas seguem o caminho que o modo de páginas usa com capítulo em andamento.
- **Livro fechado no meio:** o fluxo e as faixas são soltos juntos.

## 8. Agendador

O resto do capítulo na tela é uma fase nova, à parte de `chapterDemands`:

- **De fundo**, antes dos vizinhos: o caso comum, sem pedir quadro.
- **Urgente**, depois da janela à frente e antes dos vizinhos urgentes: quando o leitor se aproxima de `P` (§3).
- Com a janela do alvo pronta, a fase 3 não monta mais nada: é o que mantém a vez do capítulo pedido no arremesso.

## 9. Os 17 testes que falham no protótipo

Nenhum é apagado. "Defeito" quer dizer que o protótipo errou e o teste fica intacto.

| # | Teste | Veredito | Por quê |
|---|---|---|---|
| 1 | `galley_scroll_view`: pixel monotônico ao atravessar o fim do 0 | Muda o preparo | Lê `scrollExtentOf(0)!` logo ao abrir (`:669`): supõe capítulo completo. Completar o 0 antes; todas as conferências ficam |
| 2 | idem: capítulo de cima estimado fica exato, o do topo não pula | Muda o preparo | Falha só o controle "há arredondamento": no salto, a soma das alturas de cima é outra e não cai na fração procurada **(inferido)**. Achar os recuos com os capítulos 0 e 1 exatos; "não pula" fica |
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
- **Meio do capítulo:** medições até o texto ≤ parágrafos até o alvo + 6 telas.
- **Igualdade:** montado em partes, com fatias de 1 unidade a infinito, idêntico ao de uma vez: itens, posições,
  índice e altura. Em casos feitos para cada linha da tabela do §1 e em capítulos sorteados com semente fixa.
- **Faixa publicada não muda:** a mesma instância do começo ao fim.
- **Nada pula:** a cada quadro, o retângulo da linha de cima muda só pelo que o leitor rolou.
- Uma linha de cada tabela dos §§3, 4 e 7.

## 11. Encaixe com o resto da 0.3.0

| PR | Onde se encontram | Ordem |
|---|---|---|
| #39 | `book_paginator.dart` (`_pagesFor`, `_progressOf`) | Antes; o PR 2 muda uma linha de `_pagesFor` |
| 2 (#127) | `block_layout.dart` | Antes; mexe no corte entre páginas, que a rolagem não usa |
| 3 (região da tabela) | `_strips` ganha o item da região | Antes; o cortador leva o caso junto |
| 7 (fim do livro) | `reportRest` | Antes; se vier depois, o teste do parcial vai com ele |
| 9b e #133 | `block_layout.dart` | Nunca ao mesmo tempo que o PR 1 |
| 4 (toque duplo) | `galley_scroll_view.dart`, sessão | Depois do PR 2 |

**Dois PRs.** O 1 é só layout, desligado, sem efeito para o leitor. O 2 liga na vista, na sessão e no agendador.

## 12. O que o leitor percebe

1. Capítulo longo abre com o texto quase na hora, em vez de esperar tudo.
2. Mudar fonte, margem ou espaçamento reage mais cedo, mais ainda perto do começo do capítulo.
3. A barra de rolagem pode se ajustar por alguns instantes depois de abrir.
4. Rolar muito rápido logo depois de abrir pode mostrar o esqueleto cinza por um momento.
5. "Páginas que faltam no capítulo" demora um pouco a aparecer na rolagem, como já demora no modo de páginas.

## 13. Riscos

- **Uma origem de mudança que a tabela do §1 não prevê.** Mitigação: limite de subida no próprio layout, `assert`,
  sorteio e corpus nos 320 livros.
- **O PR 1 mexe em `block_layout.dart`,** o arquivo mais disputado. Mitigação: poucos pontos, onda própria.
- **Aparelho lento:** o ganho em quadros é medido com relógio simulado. O tempo real fica para o medidor em aparelho.
- **Fundo mais ativo:** o capítulo monta enquanto se lê. É o mesmo trabalho de antes, em outra hora.

## Decisões abertas (só o usuário)

1. **Leitor mais rápido que a montagem:** esqueleto e rolagem livre (recomendado, igual ao que já acontece entre
   capítulos), ou rolagem presa no fim do texto pronto?
2. **#134 fecha com esta entrega?** O começo fica resolvido; no meio, a espera cai pela metade e ainda cresce com a
   distância. Recomendo fechar a #134 e a #115 e abrir issue própria para a opção (b).
