# Fluidez da rolagem contínua: camadas 1 e 2 (0.2.4)

Data: 2026-12-18. Estado: rascunho do autor da spec, com as duas perguntas
já respondidas pelo usuário. As escolhas que o usuário não fez estão marcadas
como *(decisão do autor da spec)*; as dele, como *(decidido pelo usuário,
2026-12-18)*.

Insumos (locais, fora do git):

- `.superpowers/fluidez/medicao-interna.md`, a pasta `dados/` e o patch
  `experimento-E1-E2.patch`. É a fonte de todos os números medidos aqui.
- `.superpowers/fluidez/pesquisa-externa.md`: navegadores, listas nativas,
  física do Flutter, energia. As estratégias E1–E17 citadas abaixo são as da
  §7 dela.
- `.superpowers/openreadera/arquitetura.md`, §6 (ROLAGEM CONTÍNUA): a cadeia
  da faixa vazia e as ideias R1–R7.
- Branch `origin/perf/fluidez-medicao`: o teste de reprodução
  `test/features/reader/presentation/scroll_fling_blank_strips_widget_test.dart`
  (commit df7eafa5; hoje falha nos 6 casos, roda com `GALLEY_FLUIDEZ=1`) e os
  benches `fluidez/strip-costs`, `fluidez/fling` e `fluidez/memory`
  (`benchmark/flutter_layout/lib/fluidez_benches.dart`, commit b1aeb984).

## Intenção

**Sintoma.** Num arremesso rápido na rolagem contínua, a faixa que entra na
tela aparece só com o fundo, e o texto surge alguns ms depois. Na fronteira
de capítulo, a tela inteira pode ficar no fundo por segundos.

**Causa medida.** Não é falta de CPU. É agenda e lógica:

1. **Livelock.** A fatia urgente pede a página da faixa nova
   (`preparePage`) e espera. No mesmo quadro, o relatório da rolagem refoca o
   agendador (`focusScroll` → `scheduler.focus` → `_generation++`). Quando a
   página volta, ela é descartada por geração velha
   (`layout_scheduler.dart:286`). Como o topo muda a cada quadro, isso se
   repete a cada quadro. A 8.000 px/s, 8 de 10 faixas novas nunca são
   pintadas.
2. **Pedido tardio.** A vista pede só o que está na tela, e o relatório vem um
   quadro depois (post-frame). A vizinha de 1 faixa é montada no ocioso, e o
   ocioso não roda enquanto há quadro pedido. Sem o livelock, sobram cerca de
   3 quadros (~50 ms) de fundo por faixa nova.
3. **Fronteira.** O capítulo seguinte só entra inteiro. O layout dele corre
   em fatias urgentes só enquanto o alvo não está pronto; depois, vai para o
   ocioso. Com uma animação do app ligada, apareceu 8 a 19 s depois e, com o
   leitor parado a uma faixa da borda, não saiu em 21 s. E o layouter só
   publica a 1ª página depois de medir 35–37% do capítulo.

**O que o usuário perguntou, respondido:**

- *Faz sentido gastar mais CPU para renderizar mais rápido em aparelho
  fraco?* Não como estratégia.
  - Dentro do capítulo, uma faixa custa ~0,75 ms de UI no desktop. A
    8.000 px/s entram ~11 faixas/s, e as fatias urgentes comportam ~320/s: a
    folga é de ~30×. Num A53 (estimado em 10×), a exigência fica em ~8% do
    tempo de UI.
  - O custo de pintar o que o leitor vê é fixo, cedo ou tarde. Gastar mais
    só ajuda se for para **antecipar**, e antecipar demais desperdiça faixas
    que nunca aparecem.
  - A antecipação que esta spec aceita é limitada: até 4 faixas, ~1,5 MB.
- *Existem estratégias melhores para o mesmo resultado?* Sim:
  - **mais cedo**: corrigir o livelock e pedir à frente, pela velocidade;
  - **mais seletivo**: no arremesso, pintar primeiro o destino, previsto pela
    física, e pular as faixas que passam rápido demais para ler;
  - **degradar bem**: pintar o esqueleto das linhas reais, que custa ~0, em
    vez do fundo vazio;
  - **fazer menos na fronteira**: publicar as primeiras faixas do capítulo
    seguinte sem esperar o capítulo inteiro;
  - **não forçar quadros**: o trabalho que tem de andar com o leitor parado
    aproveita os quadros que o app já desenha, sem pedir quadro novo.
- *Dá para ir além?* Sim, mas fora da 0.2.4. Ver "Fora do escopo": um só
  shaping por parágrafo (−85% do custo de UI da faixa), soltar os parágrafos
  depois de gravar o `Picture` (−240 KB por faixa), shaping em isolates
  (#30604), ADPF e controle térmico.

**Uma ressalva honesta sobre CPU.** No arremesso, o que mais custa é produzir
os quadros: build (~0,3 ms) mais raster (~1 ms), cerca de 130 vezes num
arremesso de 8.000 px/s. Montar faixas é a menor parte. Pular as faixas do
caminho corta ~70% do custo de **montagem**, mas, pela conta do autor, só
~5% do CPU do processo durante o arremesso. O ganho principal de prever o
destino é de prioridade: em aparelho fraco, o texto fica pronto onde o leitor
para. A economia de CPU é medida e reportada (objetivo 6).

**Princípio do desenho.** Geometria cedo e barata; tinta perto e só onde se
lê; nunca fundo vazio onde há geometria; nunca pedir quadro só para trabalhar
com o leitor parado.

## Objetivos

### Vocabulário das metas

- **Estado de uma faixa visível num quadro:**
  - *tinta*: tem snapshot e o texto está pintado;
  - *esqueleto exato*: sem snapshot, com as linhas reais desenhadas a partir
    do layout;
  - *esqueleto genérico*: sem layout da faixa (capítulo estimado, ou faixa
    ainda sem conteúdo na memória), com linhas padrão;
  - *fundo*: só a cor de fundo.
- **Área sem faixa:** parte da tela num capítulo ainda estimado (nenhuma
  faixa existe ali).
- **Limiar de leitura `L`:** 3 alturas de tela por segundo (~2.100 px/s numa
  tela de 700 px). Uma faixa que passa acima de `L` é "voando". *(Decisão do
  autor da spec: o `recommendDeferredLoading` do Flutter compara px lógicos
  com px físicos, e daria 720 px/s no desktop do bench e ~2.400 no celular;
  em telas por segundo, o comportamento é o mesmo em todo aparelho.)*
- **Zona de leitura:** os quadros em que a velocidade da rolagem é menor que
  `L`, mais o repouso.

### Metas (todas medidas no harness, em 400×700, e no bench `fluidez/fling`
do desktop, salvo onde dito)

1. **Dentro do capítulo, de 2.000 a 8.000 px/s:**
   - 0 quadros com faixa em *fundo* e 0 quadros com área sem faixa;
   - 0 quadros com faixa sem *tinta* na zona de leitura;
   - até o PR 7, 0 quadros sem *tinta* em qualquer velocidade. Depois do
     PR 7, faixa sem tinta só nas faixas "voando", de propósito, e nunca em
     *fundo*.
2. **Fronteira de capítulo** (casos "fronteira" do harness, com animação do
   app): no máximo 2 quadros com área sem faixa, e 0 quadros com *fundo*.
3. **Capítulo seguinte pronto antes da borda**, com e sem animação do app:
   - parado a 1 faixa da borda: a 1ª faixa do capítulo seguinte entra no
     índice antes de qualquer rolagem, e o capítulo inteiro fica pronto sem
     que o leitor role;
   - arremesso em direção à borda: a 1ª faixa do capítulo seguinte existe
     antes de a borda entrar na tela.
4. **Sem regressão** no portão de instruções nem no A/B de tempo do
   `bench-pr`, em cada PR.
5. **Memória:** no máximo 8 faixas montadas ao mesmo tempo (hoje são 3 a 4).
   São até 4 faixas a mais, ~1,5 MB a ~0,37 MB por faixa. O RSS medido no
   `fluidez/memory` é reportado. A prova que vale é o teto de faixas, porque
   o ruído do RSS é da ordem da meta. *(Decisão do autor da spec.)*
6. **CPU** no arremesso longo de 8.000 px/s, dentro do capítulo:
   - medir, para `main`, o fim do PR 2 (janela contínua) e o fim do PR 7
     (destino): CPU de montagem (fatias) por arremesso, CPU de UI (fatias
     mais `buildDuration`), raster e CPU do processo (`utime + stime`), mais
     as faixas montadas e as desperdiçadas;
   - **meta obrigatória:** CPU de montagem do PR 7 menor que a do PR 2, e CPU
     do processo do PR 7 não maior que a do PR 2;
   - **meta do usuário, "menos CPU que hoje":** PR 7 contra `main`. Se
     falhar só porque `main` deixa faixas sem pintar (`nunca-pintadas > 0`),
     o construtor reporta os números ao usuário em vez de forçar a meta.
     *(Decisão do autor da spec: comparar com um `main` que não pinta mediria
     o defeito, não a estratégia.)*
7. **Sem quadro estourado novo:** nenhuma fatia do trabalho introduzido aqui
   passa de 2× o orçamento (8 ms a 60 Hz). O p90 de build e de raster no
   arremesso não piora em relação a `main` além do ruído. Os estouros que já
   existem no `_prepare`/`_makeFlow` (até 28 ms medidos) são reportados, não
   corrigidos.
8. **Nenhum laço ocupado:** durante o arremesso, a `schedulingStrategy` do
   binding é consultada no máximo 2 vezes por quadro, e nenhuma tarefa
   `Priority.idle` fica na fila do `SchedulerBinding` (flutter/flutter#198289).
9. **Modo paginado, vizinhas prontas sem gesto** (harness paginado e lado a
   lado, com animação contínua do app):
   - a vista anterior e a seguinte têm snapshot e `Picture` gravado em até 30
     quadros depois de a página atual ficar pronta, sem nenhum gesto (hoje
     não ficam nunca: o ocioso não roda);
   - 0 quadros de página sem snapshot no arraste e na virada por toque logo
     depois disso;
   - sem animação do app, o trabalho das vizinhas não pede nenhum quadro.
10. **Interruptor do esqueleto:** desligado, o leitor se comporta como hoje
    (fundo onde falta tinta). As metas 1 e 2 valem com o padrão, ligado.

## Fora do escopo

- **Camada 3** (decisão do usuário): gravar o capítulo inteiro com o leitor
  parado, controle térmico (`getThermalHeadroom`), orçamento por quadro
  calibrado no aparelho (`FrameTiming`, custo médio móvel), ADPF.
- Um só shaping por parágrafo, pintando do parágrafo medido (R4/E8), e soltar
  os parágrafos de pintura depois de gravar o `Picture` (E9).
- Shaping em isolates (#30604, depende do engine).
- Indicador de posição em alta velocidade (E13).
- Alturas exatas guardadas entre aberturas (R6) e pontos de retomada por
  página (R7). Por consequência, arremessar **para trás** para dentro de um
  capítulo anterior ainda estimado continua mostrando esqueleto genérico até
  o capítulo inteiro ficar pronto: as faixas parciais só existem do começo do
  capítulo para a frente.
- O teto de 2.000 parágrafos da rolagem (D2).
- Preempção do worker: um job longo de busca ou de estatística em andamento
  continua atrasando o capítulo seguinte. É limite conhecido; o bench
  reporta.
- Os estouros de fatia que já existem fora do relógio do passo (`_prepare`,
  `_ensureResources`, `_makeFlow`).
- O resto do livro continua no ocioso, e o ocioso continua parado durante
  animações do app. Só o trabalho desta spec muda de faixa.
- Modo paginado além do que vem de graça e da vizinha na faixa de fundo
  (ver D2b e D7). O esqueleto no paginado fica para a 0.3.0.
- Medição em Android físico. Não há aparelho; o emulador não representa.
  Fica registrado nas `PENDENCIAS`.
- API pública além do interruptor do esqueleto (D3). *(Decidido pelo usuário, 2026-12-18: o interruptor entra na 0.2.4, aditivo e ligado por padrão.)*

## Anti-objetivos

O trabalho fracassa, mesmo que as metas passem, se acontecer qualquer um
destes:

- **Trocar faixa vazia por quadro estourado:** uma fatia nova acima de 2× o
  orçamento, ou jank novo no arremesso.
- **Esqueleto onde se lê:** faixa em esqueleto na zona de leitura, ou mais de
  2 quadros de esqueleto depois de o leitor segurar a tela no meio de um
  arremesso.
- **Antecipar sem teto:** mais de 8 faixas montadas, ou memória crescendo com
  a velocidade ou com o tamanho do capítulo.
- **Pedir quadro com o leitor parado** para adiantar trabalho que pode
  esperar o próximo quadro do app ou rodar sem quadro.
- **Mudar a leitura:** faixas parciais diferentes das do capítulo inteiro;
  posição, `resumePosition`, `PositionSettled`, progresso ou âncora
  diferentes dos de hoje; conteúdo pulando na tela quando o capítulo completa.
- **Misturar temas:** uma faixa no tema antigo ao lado de outra no tema novo.
- Atalho só para o benchmark ou para o harness.
- Regressão nos vizinhos: #41, #42, #50, #51, #52, #53 e a área segura (PR
  #90).

## Restrições

- **`ui.Paragraph`, `Canvas` e `PictureRecorder` só existem no isolate raiz**
  (medido: "UI actions are only available on root isolate."). Shaping,
  layout com o medidor real e gravação ficam no isolate da UI, em fatias. Com
  as threads mescladas (Flutter 3.29+), uma fatia longa também atrasa o toque
  e a acessibilidade.
- **Worker serial:** um pedido por vez, sem preempção, filas
  `target > prefetch > background`. O desenho não muda o worker.
- **Área segura (PR #90):**
  - os PRs que mexem em `galley_scroll_view.dart` (2, 4, 6 e 7) partem de um
    `main` com o #90 já mergeado;
  - o PR 1 não toca a vista e pode começar antes *(decisão do autor da
    spec)*;
  - "visível", para pintura e para as metas, é a área pintada inteira,
    inclusive sob a barra de status;
  - o topo de leitura, a sonda e o pouso do salto seguem o #90
    (`scrollLanding`).
- **Testes:** todo defeito é provado por um teste que falha antes da
  correção, e o código mexido ganha testes de regressão (regra do projeto).
  Os testes de guarda (que já passam hoje) são marcados como guarda no PR.
- **Sem `scheduleTask`:** nada novo usa a fila de tarefas do
  `SchedulerBinding` (#198289, PR upstream #198291 ainda aberta).
- **Arquitetura:** feature-first, com o domínio em Dart puro. As contas de
  política (janela, plano do arremesso, prazos) ficam em
  `features/reader/domain` sem `dart:ui`; a física do Flutter entra só pela
  vista (`presentation/scroll`), como uma função `x(t)` amostrável.
- **Sem dependências novas.** O CHANGELOG fica em inglês, um item por PR em
  *Unreleased*. `docs/PENDENCIAS.md` é atualizado em cada PR.
- **Gates:** `bench-pr` (`instructions` e `ab`) em todo PR que toca layout ou
  leitura.
- **Commits** sem atribuição a IA (o hook `commit-msg` recusa), em pt-BR.

## Abordagens consideradas

### A1. Camada 1 numa correção só, ou em PRs separados

1. **Uma correção só** (livelock + janela + ordem + esqueleto + guarda). Um
   ciclo de revisão e um gate; mas, se o A/B acusar regressão, não dá para
   saber de qual parte, e o livelock (a parte de maior valor, ~10 linhas)
   espera as outras.
2. **Três PRs, em sequência** (recomendado): livelock; agenda da rolagem
   (janela, ordem, faixa de fundo, guarda); esqueleto.
   - Cada um tem um teste que falha antes e um efeito medido separado. A
     medição já atribuiu o ganho por parte: o E1 sozinho zera as
     "nunca pintadas", e o E2 sozinho não muda nada.
   - O livelock pode entrar antes do #90.
   - A vizinha do paginado (decidida pelo usuário depois) entra como um PR à
     parte logo depois do da agenda, porque usa a faixa de fundo dele mas
     prova outra coisa (o paginado e a #53).
   - Bisseção limpa se o gate de tempo acusar algo.
3. **Cinco PRs** (um por item). Descartado: a janela e a ordem da fatia não
   se provam separadas (a janela sem a ordem perde o orçamento para o `step`),
   e a guarda do #198289 é só teste.

### A2. O que mostrar enquanto falta tinta

1. **Fundo (hoje).** Custo 0. É o que Chromium e Firefox fazem, mas eles não
   têm a geometria. Para o leitor, é o "piscar" que motivou tudo isto.
2. **Texto em fonte do sistema.** Descartado: o caro é montar os
   `ui.Paragraph` (~85% do custo da faixa), e isso não muda com outra fonte.
   Além disso, a métrica muda, então o texto pula quando a fonte certa chega.
3. **Esqueleto das linhas reais** (recomendado). Retângulos nas caixas de
   linha que o layout já calculou, na cor do texto com pouca opacidade.
   - Custo ~0: sem shaping, só `drawRRect`.
   - Quando a tinta chega, o texto aparece no mesmo lugar, sem reflow.
   - No arremesso, texto é borrão de qualquer jeito; o esqueleto mantém o
     ritmo das linhas e dos parágrafos.
   - Onde não há geometria (capítulo estimado), um esqueleto genérico ainda é
     melhor que o fundo.

### A3. Janela à frente fixa ou pela velocidade

1. **Fixa em N = 2 urgentes** (o E2 medido). Zera o vazio no desktop, mas:
   gasta 2 faixas a mais até numa rolagem lenta; não cobre 120 Hz nem
   aparelho de 10× a 8.000 px/s (precisa de 2–3); e não encolhe em repouso.
2. **Fixa em N = 4.** Cobre tudo, mas custa ~1,1 MB a mais sempre, e o
   desperdício numa inversão de sentido é de 4 faixas.
3. **Pela velocidade, de 2 a 4** (recomendado):
   `N = clamp(ceil(|v| × 0,25 s ÷ altura da faixa) + 1, 2, 4)`.
   - Dá 2 a 2.000 px/s, 3 a 5.000 e 4 a 8.000.
   - O horizonte de 0,25 s é o do skewport do Chromium com raster por GPU
     (0,2 s) mais o atraso de 1 quadro do relatório post-frame.
   - O pior desperdício (fling interrompido) é de N faixas, ~3 ms no desktop.
   - Mantém os 2 que a medição provou bastar e só cresce onde faz falta.

### A4. Destino previsto ou janela contínua no arremesso

1. **Janela contínua** (a A3 sozinha). Simples e já zera o vazio no desktop.
   Mas pinta todas as ~10 faixas de um arremesso de 8.000 px/s, mais até 4 de
   sobra depois do destino. Num aparelho fraco, a janela pode não acompanhar,
   e a faixa que atrasa é justamente onde o leitor vai parar.
2. **Destino primeiro, sem descarte.** Prioriza o destino, mas continua
   pintando o caminho. Gasta o mesmo que a janela e muda o resultado conforme
   o aparelho (texto no desktop, esqueleto no celular).
3. **Destino primeiro, com o caminho "voando" em esqueleto** (recomendado,
   pedido do usuário).
   - A física do arremesso é determinística: o destino é conhecido no 1º
     quadro. Num arremesso de 8.000 px/s, só os últimos ~900 px passam abaixo
     de ~2.400 px/s; o resto passa rápido demais para ler.
   - Ordem: destino; depois a cauda (faixas que passam abaixo de `L`), por
     ordem de chegada. As faixas "voando" nunca são montadas.
   - Comportamento igual em todo aparelho, ~70% menos montagem no arremesso
     longo, e o destino pronto primeiro mesmo quando a CPU aperta.
   - Fora do arremesso (arraste, rolagem programada, arremesso lento abaixo
     de `L`), vale a janela da A3. A A4 não substitui a A3: assenta sobre
     ela.
   - Risco: o destino muda (toque, novo arremesso, correção de extensão na
     fronteira). Mitigação: o plano é refeito a cada simulação nova, e o
     toque devolve a prioridade às faixas na tela (ver D6).

### A5. Capítulo seguinte com o leitor parado (além do que foi pedido)

O usuário pediu o capítulo seguinte como trabalho urgente quando o leitor
chega a ~`v × 0,7 s` da borda. Com o leitor parado, `v = 0`, e esse gatilho
nunca dispara: é exatamente o caso que não saiu em 21 s.

1. **Ocioso (hoje).** Não roda enquanto o app anima.
2. **Urgente a uma distância mínima.** Resolve, mas cada fatia urgente pede um
   quadro. Com o leitor parado e a tela imóvel, seriam segundos de quadros
   desenhados só para trabalhar: 9–20 s de quadros num aparelho de 5× para um
   capítulo de 60.000 palavras.
3. **Uma faixa nova de "fundo" no `FrameDriver`** (recomendado).
   - Ela nunca pede quadro: se há quadro a caminho (o app anima), roda uma
     fatia logo depois dele, no lugar da urgente, quando não há urgente; se
     não há quadro, roda por `Timer`, como o ocioso.
   - Não fica faminta com animação, e não custa quadros extras sem animação.
   - Com o leitor parado, o capítulo seguinte vai para essa faixa; com o
     leitor indo em direção à borda, sobe para urgente pelo gatilho
     `v × 0,7 s`.
   - A mesma faixa serve às vizinhas ±1 em repouso (D2).
   - O ocioso de hoje continua igual para o resto do livro, a calibração e a
     pré-gravação. Só o trabalho que vai ser preciso logo muda de faixa.

### A6. Faixas parciais do capítulo seguinte

Hoje, na rolagem, o capítulo é posto como uma página de altura infinita, e as
faixas só são cortadas no fim (`_addScroll`).

1. **Fragmentainer finito da altura da faixa**, reaproveitando a paginação.
   Contra: a faixa tem bordas invisíveis (um item que cruza a borda fica nas
   duas faixas), o que é o oposto da fragmentação. Mudaria o resultado.
2. **Página infinita cortada no "y assentado"** (preferida). Conforme o fluxo
   avança, toda faixa cujo fundo está acima do ponto a partir do qual nada
   mais pode ser posto é cortada com o mesmo `_strips` e publicada. O
   resultado é o mesmo do capítulo inteiro, só que mais cedo.

A escolha final depende da investigação dos 35% (D4). Se a causa estiver no
próprio fluxo, ela vale para as duas opções e precisa ser resolvida antes.

## Desenho

### Mapa do código

| Onde | O que muda | PR |
|---|---|---|
| `reader/domain/layout_scheduler.dart` | página pedida não é descartada por foco novo; `_stepReady` mantido; ordem da fatia; o capítulo seguinte como item com prazo | 1, 2, 6 |
| `reader/domain/frame_driver.dart`, `reader/data/scheduler_frame_driver.dart` | faixa de fundo | 2 |
| `reader/presentation/reader_session.dart` | janela pela velocidade, destino, teto de 8, montagem em ordem de prioridade | 2, 3, 7 |
| `reader/presentation/page_store.dart` | terceira classe de montagem (fundo); barreira de tema só para visível ±1; vizinhas do paginado e pré-gravação na faixa de fundo | 2, 3 |
| `reader/presentation/scroll/galley_scroll_view.dart` | velocidade, plano de pré-montagem, esqueleto, física do arremesso, região estimada | 2, 4, 6, 7 |
| `layout/domain/book_paginator.dart`, `block_layout.dart`, `memory_window.dart` | 1ª página cedo; faixas parciais; extensão parcial | 5, 6 |
| `reader/domain/scroll_extent.dart` | capítulo com prefixo exato e resto estimado | 6 |
| `reader/presentation/galley_reader.dart`, `tool/api_surface` | interruptor `showTextPlaceholders` | 4 |

### D1. Livelock (PR 1)

- **Regra:** uma página que volta de `preparePage` é presa se, nesse
  instante, ainda está entre as pedidas do foco vigente (`_wanted()`). Só é
  descartada se não é mais pedida. A geração deixa de ser o critério do
  descarte das páginas.
- **`_stepReady` (pendência do #42):** um `focus` cujo alvo cai na **mesma
  página** do alvo anterior não zera `_stepReady`. Hoje, cada relatório da
  rolagem rearma o `step`, que adianta o resto do livro numa fatia urgente.
- A geração continua valendo para o resto do que ela protege (o resultado do
  `step` que atualiza `_stepReady`).
- **Efeito esperado** (E1 medido): de ~98 para ~20–27 quadros vazios a
  8.000 px/s, e 0 faixas nunca pintadas. Ainda não zera: isso é o PR 2.
- **Paginado:** a mesma regra vale (o agendador é o mesmo). Numa sequência
  rápida de viradas, a página preparada que continua pedida não se perde.

### D2. Agenda da rolagem (PR 2)

**Velocidade.** A vista mede a velocidade a cada layout:

- no arremesso e na rolagem programada, `position.activity.velocity`;
- no arraste (a `DragScrollActivity` informa 0), a média dos
  `Δdeslocamento ÷ Δtempo` dos quadros dos últimos ~100 ms *(decisão do autor
  da spec)*;
- o sentido vem do sinal; parado é `|v| < 1 px/s`.

**O que a vista informa.** O `_report` passa a mandar, junto com o topo e as
faixas visíveis:

- as faixas à frente, `N` pela fórmula da A3, no sentido do movimento;
- 1 faixa atrás;
- em repouso: 1 à frente e 1 atrás.

O relatório continua post-frame: a janela cobre o quadro de atraso. Mover o
`focusScroll` para dentro do layout notificaria o controller durante o
layout. *(Decisão do autor da spec.)*

O relatório sai também quando a janela muda (`N` muda de degrau, o sentido
inverte, ou o leitor para), não só quando o topo ou as faixas visíveis
mudam. Um relatório que só muda a janela não emite `PageChanged` nem conta
como movimento para o repouso.

**Classes de montagem na sessão e na `PageStore`:**

| Classe | Quem | Faixa do driver |
|---|---|---|
| atual | as visíveis | urgente |
| à frente, em movimento | a janela e 1 atrás | urgente, na ordem de prioridade |
| vizinha em repouso | ±1 | **fundo** (nova) |
| vizinha do paginado | a vista anterior e a seguinte | **fundo** a partir do PR 3 (D2b); o `urgeNeighbor` do #53 fica como reserva |

- A ordem da lista passada a `mount` é a ordem de prioridade. A `PageStore`
  já monta na ordem de inserção.
- **Teto:** no máximo 8 faixas montadas no total. Acima disso, cortam-se
  primeiro a de trás e depois as mais distantes da janela.
- O LRU de `Picture` (`kMaxCachedPictures = 8`) continua suficiente.

**Faixa de fundo no `FrameDriver`.** É uma terceira faixa, ao lado de
`urgent` e `idle`; o nome fica a critério do construtor.

- Se há quadro a caminho: roda uma fatia logo depois dele (post-frame), se
  nesse quadro não rodou fatia urgente.
- Se não há quadro: roda por `Timer`, como a ociosa, sem `scheduleFrame`.
- Prioridade: urgente > fundo > ocioso. Continua uma fatia por vez.
- Com quadros desligados (app oculto) ou o binding travado, espera como a
  ociosa já espera.
- Nunca consulta a `schedulingStrategy` em laço nem usa `scheduleTask`.

**Ordem dentro da fatia urgente.** Hoje é: páginas pedidas, depois o trabalho
urgente registrado, depois `step`. Passa a ser:

1. conteúdo (`preparePage`) das faixas visíveis;
2. pintura das faixas visíveis;
3. `step`, só se o alvo não está pronto (o que está na tela ainda não tem
   layout);
4. conteúdo e pintura das faixas à frente e de trás, em ordem de prioridade;
5. nada mais. O resto do livro não roda em fatia urgente.

Com o alvo pronto, o `step` não toma o orçamento da pintura (R3/E3). Mas o
`step` é, junto com o `reconfigure`, o único que reaponta o paginador
(`memory.focusPosition`, `_target` e `_release`): pulá-lo deixaria a
`MemoryWindow` ancorada no alvo velho, o que quebra o paginado e os capítulos
acima de 2.000 parágrafos. Por isso a fase 3, com o alvo pronto, chama um
`retarget(alvo)` barato do paginador (dentro do `_serial`, sem unidade de
layout), que faz só essas três coisas. Os
detalhes (como o agendador e a `PageStore` intercalam conteúdo e pintura por
classe) ficam com o construtor, mas a ordem acima é exigida e testada.

**Troca de tema.** A barreira atômica (nenhum quadro mistura temas) continua
cobrindo só as visíveis e ±1, como hoje. As faixas da janela além disso, num
`recolor`, descartam o snapshot antigo e são remontadas depois da barreira. Se
uma delas entrar na tela antes, aparece em esqueleto no tema do quadro
mostrado (o do fundo, nunca misturado): no antigo enquanto a barreira segura
as visíveis, no novo depois dela. *(Decisão do autor da spec: sem isso, a troca de tema esperaria até 8
faixas, ~30 ms num aparelho de 5×.)*

**Guarda do #198289.** Hoje o `SchedulerFrameDriver` não usa `scheduleTask`
(conferido em `lib/`). O PR 2 acrescenta um teste de guarda:

- durante um arremesso com trabalho ocioso registrado e uma animação do app,
  uma `schedulingStrategy` instrumentada conta as consultas por quadro (no
  laço do #198289, são dezenas de milhares por segundo);
- espera-se no máximo 2 por quadro, e nenhuma tarefa na fila do binding.

### D2b. Vizinha do modo paginado na faixa de fundo (PR 3)

*(Decidido pelo usuário, 2026-12-18.)*

**Hoje:** no paginado e no lado a lado, a vista anterior e a seguinte são
montadas no ocioso. Com uma animação contínua do app, o ocioso não roda: a
vizinha só é montada quando o arraste a puxa (`urgeNeighbor`, #53), e o
arraste começa sobre uma página ainda sem snapshot.

**Mudança:**

- As vizinhas do paginado passam para a faixa de fundo criada no PR 2. Com o
  app animando, cada fatia vai logo depois de um quadro que o app já pediu;
  com o app parado, roda por `Timer`, como o ocioso de hoje. Nenhum quadro
  novo é pedido.
- A pré-gravação do `Picture` das vizinhas (`needsPrerecord`, hoje só no
  ocioso) também passa para a faixa de fundo, nos dois modos. Assim a 1ª
  tela da virada não grava nada. *(Decisão do autor da spec.)*
- O `urgeNeighbor` do #53 fica como reserva: se o arraste começa antes de a
  vizinha ficar pronta, ela sobe para urgente como hoje.
- As vizinhas montadas são as mesmas de hoje: memória igual.
- **Troca de tema:** a barreira atômica não muda. As vizinhas que esperam a
  barreira continuam subindo para urgente (`_urgentSlot`), e as que não
  esperam são remontadas na faixa de fundo, sem ficar famintas.
- A rolagem não muda além da D2, e o paginado não ganha janela, velocidade
  nem esqueleto.

### D3. Esqueleto (PR 4)

**Quando:** no `paint` do sliver, para cada faixa visível sem snapshot, e
para a área visível sem faixa.

**Esqueleto exato** (a faixa tem conteúdo na memória: o slot montado ou
`pageIfReady`):

- um retângulo arredondado por linha de texto, nas coordenadas da linha
  medida (`TextLinesItem` + `lineAt`: x, topo, largura e altura da caixa da
  linha, com a altura reduzida a ~60% da linha e apoiada na linha de base,
  dentro da caixa da linha);
- um retângulo cheio, mais claro, no lugar de cada imagem.
- Cor: a do texto do tema mostrado, com ~12% de opacidade, e ~6% nas
  imagens. O tema é o mesmo do fundo do quadro (o `shown` do `paint`
  atual). *(Decisão do autor da spec; os valores exatos ficam com o
  construtor, dentro de 8–16%.)*
- Nenhum `ui.Paragraph` é criado, e nada é guardado além do quadro: o
  conteúdo lido no `paint` não é retido.
- Custo exigido: ≤ 0,1 ms por faixa no desktop.

**Esqueleto genérico** (faixa sem conteúdo na memória, ou área de capítulo
estimado):

- barras na largura do conteúdo, entre as margens da configuração, na altura
  de linha do corpo, com uma linha curta (~60%) a cada 6 linhas para sugerir
  parágrafo;
- sem título de capítulo. *(Decisão do autor da spec.)*

**Comportamento:**

- Estático: sem brilho nem animação. Animar custaria quadros e brigaria com
  "reduzir movimento".
- A troca para a tinta é imediata, sem fade. *(Decisão do autor da spec.)*
- Faixa em esqueleto não ganha nó de semântica (igual a hoje, sem snapshot).
- O teste e o bench precisam saber o estado de cada faixa visível: um getter
  de depuração no sliver dá o estado por faixa (tinta, esqueleto exato,
  esqueleto genérico, fundo) e a área sem faixa.
**Interruptor** *(decidido pelo usuário, 2026-12-18: entra na 0.2.4,
aditivo e ligado por padrão)*:

```dart
// GalleyReader
const GalleyReader({..., this.showTextPlaceholders = true});

/// Whether, in scroll mode, a strip whose text is not painted yet shows
/// placeholder bars where its lines will be (and generic bars over chapters
/// not laid out yet), instead of the plain page background.
///
/// Paged modes ignore it.
final bool showTextPlaceholders;
```

- **Onde:** no `GalleyReader`, ao lado de `selectionColor` e
  `enableSelection`, as outras opções só de apresentação. Fora do
  `GalleyLayout`, cuja troca repagina. Fora das `ReaderPreferences`, que são
  a tipografia do livro. *(Decisão do autor da spec.)*
- **Nome:** sem "scroll", para poder valer também no paginado na 0.3.0 sem
  API nova. O dartdoc diz que hoje só a rolagem o usa. *(Decisão do autor da
  spec.)*
- **Paginado:** ignora o valor. O esqueleto não existe ali na 0.2.4.
- **Trocar em tempo de execução:** o valor desce até o sliver e só pede
  repintura (`markNeedsPaint`). Não reconfigura, não repagina e não muda a
  sessão nem a montagem: as faixas continuam montadas igual.
- **Desligado:** a faixa sem tinta e a área sem faixa ficam no fundo, como
  hoje. Nada mais muda (janela, destino e capítulo seguinte valem igual).
- `tool/api_surface` é atualizado; CHANGELOG em *Added*; o
  `doc/stability.md` não muda (o campo é aditivo).

- **Docs:** um parágrafo em `doc/en/reading.md` e `doc/pt-BR/reading.md`
  sobre o esqueleto durante a rolagem rápida. CHANGELOG em *Changed*.

### D4. Investigação da 1ª página (PR 5)

O usuário exigiu investigar antes de desenhar a solução. O PR 5 começa pela
investigação, que pode correr em paralelo com os PRs 1 a 4 (não muda código
de produção até a conclusão).

**Fato medido** (`fluidez/strip-costs`, medidor real, contador por
paginador):

- no modo paginado, a 1ª página entra no índice depois de 143 de 389
  medições (37%) num capítulo de 15.000 palavras, e de 536 de 1.550 (35%)
  num de 60.000;
- em tempo, 75 ms de ~177 ms e 288 ms de ~717 ms;
- com passos de 1 ms, o índice continua com 0 páginas depois de 69 medições,
  com ~5 parágrafos por página.

**Pistas** (não verificadas, só para orientar):

- trabalho que mede texto fora do relógio do passo (`_prepare`,
  `_ensureResources`, `_makeFlow`);
- uma passada sobre o capítulo antes do fluxo (larguras intrínsecas,
  resumo);
- a página só entra no índice quando uma decisão de quebra posterior se
  resolve.

**Entregável da investigação** (no corpo do PR e em `docs/PENDENCIAS.md`):

- medições e tempo por fase até a 1ª página, nos dois modos;
- a causa apontada no código, com a prova (um contador ou teste que a
  isola);
- a correção proposta e o que ela muda.

**Portão** (no estilo do teto da spec do tokenizador):

- **Se a correção é local** ao fluxo ou ao paginador e não muda nenhuma
  quebra (oráculo: o índice igual em todo o corpus amplo e nos testes do
  layout), ela entra no PR 5.
- **Se exige reestruturar o `FlowLayouter`,** ou muda alguma quebra, o
  construtor para e traz os números. O usuário decide se as faixas parciais
  ficam na 0.2.4.
  - Nesse caso, o PR 6 sai sem faixas parciais: só o capítulo seguinte na
    faixa de fundo e como urgente.
  - A meta 2 passa a valer só para capítulos curtos (até ~15.000 palavras),
    e isso fica escrito.

**Efeito no paginado:** virar para um capítulo longo ainda não paginado
espera hoje 124–288 ms no desktop para 60.000 palavras. A correção beneficia
essa virada sem mexer em mais nada.

### D5. Capítulo seguinte (PR 6)

**Quem é "o seguinte":** o capítulo vizinho à borda mais próxima no sentido
do movimento; em repouso, o seguinte (para a frente) e, se o topo da tela
está a menos de 3 telas do início do capítulo atual, o anterior.

**Quando e em qual faixa do driver:**

| Situação | Faixa | Gatilho |
|---|---|---|
| Em repouso, a ≤ 3 telas da borda | fundo | ao parar e a cada relatório *(decisão do autor da spec: em vez de "assim que o atual fica pronto", poupa o capítulo de quem fecha o livro no meio)* |
| Indo em direção à borda | urgente | distância até a borda ≤ `|v| × 0,7 s` |
| Destino do arremesso noutro capítulo (PR 7) | urgente | ao calcular o plano |

- **Prazo e ordem:** a disputa entre o capítulo seguinte e as faixas à frente
  é por prazo mais cedo, onde prazo = distância até o início do item ÷ `|v|`
  (o item "capítulo seguinte" começa na borda). Empate: a pintura ganha. Sem
  isso, um capítulo longo sem faixas parciais tomaria as fatias por segundos
  e deixaria a janela sem pintura. *(Decisão do autor da spec: um EDF de 2
  classes basta; não é um escalonador geral.)*
- **Worker:** o `source.focus` inclui os capítulos até o destino. O
  seguinte já é pré-buscado hoje.

**Faixas parciais** (se o portão da D4 permitir):

- O paginador publica a faixa `k` do capítulo em layout assim que o fluxo
  passa de `(k + 1) × altura + 1 faixa de folga`. A folga cobre margens
  negativas e deslocamentos relativos menores que uma tela. *(Decisão do autor
  da spec.)*
- **Faixa publicada é final:** ao completar o capítulo, as mesmas faixas
  continuam valendo, e nenhuma faixa já pintada é remontada.
- **Extensão:** o capítulo fica com o prefixo exato (as faixas publicadas) e
  o resto estimado (`max(estimativa, prefixo + 1 faixa)`).
  - Quando completa, a correção cai abaixo da tela se o leitor está no
    prefixo. Senão, vira `scrollOffsetCorrection` pela âncora, como hoje.
  - O arremesso em curso é refeito pelo próprio Flutter
    (`applyNewDimensions`), e o plano do PR 7 acompanha.
- **Memória:** faixas parciais entram na `MemoryWindow` uma a uma, como as
  do capítulo acima do teto. Ao completar, valem as regras de hoje (capítulo
  inteiro preso se ≤ 2.000 parágrafos).
- O `_window()` do paginador não muda de significado no modo paginado.
- **Fatias:** o trabalho novo respeita o orçamento (meta 7). Os estouros que
  já existem são reportados.

### D6. Destino do arremesso (PR 7)

**Captura da simulação.**

- A vista passa a envolver a física do `ScrollConfiguration` numa
  `ScrollPhysics` própria (pai = a física do app, pelo `applyTo`). Ela
  sobrescreve `createBallisticSimulation`, chama o `super` e publica a
  simulação.
- Toda simulação nova (arremesso, re-arremesso, `applyNewDimensions`)
  substitui o plano.
- A física do app (Clamping no Android, Bouncing no iOS) não muda.

**Plano** (domínio, Dart puro, a partir de uma função `x(t)` e de
`isDone(t)`):

- Amostrar a simulação em passos de ~1 quadro até `isDone` (teto de 10 s).
  Daí saem o destino `x_end`, o tempo de chegada a cada faixa e a velocidade
  com que ela passa. *(Decisão do autor da spec: a amostragem serve a
  qualquer física, inclusive a de terceiros; a forma fechada da Clamping
  serve só de conferência no teste.)*
- **D (destino):** as faixas que cruzam `[x_end, x_end + altura da tela)`.
- **T (cauda):** as faixas do caminho que passam com velocidade < `L`, por
  ordem de chegada.
- **S ("voando"):** as do caminho que passam com velocidade ≥ `L`. Nunca
  são montadas durante o arremesso. Uma faixa de S que já tem snapshot
  aparece com tinta, e as outras em esqueleto.
- **Montagem:** visíveis, D, T e 1 atrás, nessa prioridade, com o teto de 8.
  A janela da D2 continua valendo, restrita às faixas fora de S.
- **Destino noutro capítulo:** pede o layout até a faixa de D (D5, urgente).
  As faixas de S nesse capítulo ficam em esqueleto exato se publicadas, ou
  genérico se não.

**O plano acaba e cai para a janela da D2 quando:**

- o leitor toca a tela (a atividade deixa de ser balística): as visíveis
  voltam a ser a prioridade, com tinta em ≤ 2 quadros no harness do desktop;
- a velocidade cai abaixo de `L`;
- a rolagem para.

As faixas de D que deixam de ser pedidas são soltas e contam como
desperdiçadas.

**Repouso:** o `viewSettled`/`PositionSettled` continua esperando o conteúdo
da faixa do topo (regra de hoje). Com D pronto antes da chegada, o repouso sai
no mesmo quadro de hoje ou antes.

### D7. Modo paginado (avaliação)

| Item | Aplica-se? |
|---|---|
| D1 (livelock) | **Sim, de graça:** mesmo agendador. Viradas rápidas não perdem a página preparada. Teste de regressão no PR 1. |
| D4 (1ª página cedo) | **Sim, de graça:** a virada para um capítulo longo ainda não paginado fica mais rápida. Teste no PR 5. |
| Vizinha da página atual na faixa de fundo | **Sim, no PR 3** (D2b), *decidido pelo usuário, 2026-12-18*. Resolve na raiz o caso do #53. |
| Esqueleto na página sem snapshot | Menos necessário depois do PR 3. **Fora do escopo**, para as `PENDENCIAS` como candidato da 0.3.0; o interruptor já tem nome para cobri-lo. |
| Janela pela velocidade, destino, faixas parciais | Não se aplicam. |

### D8. Medição: harness e bench

**Harness** (`scroll_fling_blank_strips_widget_test.dart`):

- O PR 1 traz o arquivo da branch `perf/fluidez-medicao`.
- Os contadores passam a usar o estado da D3: quadros com *fundo*, sem
  *tinta*, sem *tinta* na zona de leitura, em esqueleto proposital (S) e com
  área sem faixa. Ficam também as faixas montadas e as desperdiçadas.
- Cada caso deixa de depender de `GALLEY_FLUIDEZ=1` no PR que o faz passar:
  - "longo" no PR 2;
  - "fronteira" no PR 6;
  - até lá, ficam pulados com a razão atualizada;
  - exceção: a partir do PR 4, a asserção "0 quadros com *fundo*" roda por
    padrão nos 6 casos, inclusive nos da fronteira, que continuam com as
    outras asserções puladas até o PR 6.
- Casos novos:

| Caso | PR |
|---|---|
| 120 Hz (`pump` de 8 ms) | 2 |
| custo de montagem 5× (uma fábrica de parágrafos de teste que espera em proporção ao trabalho) | 2 |
| parado a 1 faixa da borda, com animação | 6 |
| toque no meio do arremesso | 7 |
| re-arremesso | 7 |
| correção de extensão durante o arremesso | 7 |
| virada rápida no paginado | 1 |
| paginado em repouso com animação do app: vizinhas prontas sem gesto | 3 |
| paginado: arraste e virada por toque logo depois de abrir, com animação | 3 |
| interruptor desligado: faixa sem tinta fica no fundo, como hoje | 4 |

**Bench** (`fluidez_benches.dart`, trazido no PR 1):

- `fluidez/fling` ganha colunas de CPU (meta 6): soma das fatias, soma de
  `buildDuration` e de `rasterDuration`, e `utime + stime` de
  `/proc/self/stat` do soltar até 500 ms depois de parar. Ganha também as
  faixas montadas e as desperdiçadas.
- O caso "parado a 1 faixa da borda" mede o tempo até a 1ª faixa do
  capítulo seguinte.
- Cada PR roda o bench no desktop (perfil, governador `performance`) e põe a
  tabela no corpo do PR, antes e depois.

### Vizinhos e regressão

Continuam verdes, e são rodados em todo PR:

- #41 (salto de pedido anterior);
- #42 (`scroll_jump_strips_widget_test.dart`, quadros em branco do salto);
- #50 (âncora vazia);
- #51 (ociosa com callback pendente);
- #52 (capítulo do alvo urgente; pico da fatia);
- #53 (arrasto no paginado com o ocioso faminto);
- área segura (#90).

O "quadro em branco do salto" da pendência do #42 (faixa de um capítulo que o
paginador ainda não alcançou):

- continua com no máximo 1 quadro sem faixa;
- a partir do PR 4, esse quadro mostra esqueleto genérico, não fundo;
- o PR 6 pode zerá-lo. Se zerar, o teste do #42 fica mais estrito.

## Entrega: PRs, ordem e prova

Ordem de merge: **1 → 2 → 3 → 4 → 5 → 6 → 7**. A investigação do PR 5 começa
junto com o PR 1. A 0.2.4 sai depois do PR 7 (decisão do usuário: camadas 1 e
2 na 0.2.4). Se o portão da D4 parar, o usuário decide antes do PR 6.

O PR 3 (vizinha do paginado) depende só da faixa de fundo do PR 2 e não toca
a vista de rolagem; pode ser revisado em paralelo com o PR 4, mas entra antes
dele. *(Decisão do autor da spec: logo depois da faixa de fundo, enquanto o
desenho dela está fresco, e fora do caminho dos PRs da rolagem.)*

| PR | Conteúdo | Teste que falha antes (prova) | Metas que fecha |
|---|---|---|---|
| **1** `fix(reader)`: livelock | D1. Traz o harness e os benches da `perf/fluidez-medicao`. | (a) Unidade: com um `preparePage` em voo, um `focus` com o alvo noutra posição da mesma página e o mesmo pedido; a página volta e fica presa e emitida (hoje é descartada). (b) Unidade: dois `focus` na mesma página do alvo, sem `step` na fatia seguinte com o alvo pronto. (c) Harness "longo 8.000": `nunca-pintadas == 0` e pior atraso ≤ 4 quadros (hoje 8 e 29). (d) Regressão: virada rápida no paginado. | parte da 1 |
| **2** `fix(reader)`: agenda da rolagem | D2: velocidade, janela, faixa de fundo, ordem da fatia, teto de 8, barreira de tema, guarda do #198289. | (a) Harness "longo" 2.000, 5.000 e 8.000, mais 120 Hz e custo 5× a 8.000: 0 quadros sem tinta e 0 sem faixa (com só o PR 1: 8–20). (b) Unidade do driver: com um `Ticker` sempre pedindo quadro, a faixa de fundo roda 1 fatia por quadro sem `scheduleFrame`; sem quadro, roda por `Timer` (a ociosa de hoje fica faminta no mesmo teste). (c) Unidade da sessão: o `N` da fórmula por velocidade; o teto de 8; ±1 na faixa de fundo em repouso. (d) Unidade do agendador: com a janela pendente e o alvo pronto, nenhuma fatia chama `step`, e a `MemoryWindow` acompanha o alvo (`retarget`; 10 viradas com o livro completo). (e) Troca de tema com a janela cheia, sem mistura de temas. (f) Guarda do #198289. | 1 (sem S), 5, 7, 8 |
| **3** `fix(reader)`: vizinha do paginado | D2b: vizinhas do paginado e pré-gravação na faixa de fundo. | (a) Paginado e lado a lado, com animação contínua do app: vizinhas com snapshot e `Picture` em ≤ 30 quadros depois da página pronta, sem gesto (hoje nunca). (b) Arraste logo depois disso: 0 quadros de vizinha sem snapshot e `urgeNeighbor` sem efeito (a vizinha já está pronta). (c) Sem animação do app: nenhum quadro pedido pelo trabalho das vizinhas (guarda). (d) Regressão #53: os testes de arraste com o ocioso faminto continuam verdes, inclusive a vizinha desconhecida e a caducada. (e) Troca de tema com a animação ligada: sem mistura de temas e sem impasse (o teste "troca de tema presa na barreira" verde) e sem quadro de página em branco na troca. (f) Regressão da rolagem: os casos "longo" do PR 2 sem mudança. | 9 |
| **4** `feat(reader)`: esqueleto e interruptor | D3. | (a) `paints` do sliver: faixa visível sem snapshot desenha os retângulos nas caixas das linhas do conteúdo (hoje só o retângulo do fundo). (b) Área de capítulo estimado com esqueleto genérico. (c) Tema escuro: cor do esqueleto vinda do tema mostrado. (d) Harness, os 6 casos: 0 quadros com *fundo* (hoje > 0 na fronteira). (e) Regressão: sem nó de semântica na faixa em esqueleto. (f) Interruptor: com `showTextPlaceholders: false`, a faixa sem snapshot desenha só o fundo (o `paints` de hoje). (g) Trocar o valor em tempo de execução só repinta: mesma geração de layout, mesmas faixas montadas, nenhum `focus` novo. (h) Paginado com `false` e com `true`: pintura idêntica. (i) `tool/api_surface` com o campo novo. | 1 e 2 (parte *fundo*), 10 |
| **5** `perf(layout)`: 1ª página cedo | D4: investigação e, se o portão permitir, a correção. | (a) Paginado, capítulo sintético de 60.000 palavras com medidor falso: a 1ª página no índice com ≤ 2× as medições dos parágrafos dela (hoje 35%). (b) Oráculo: índice e quebras iguais no corpus amplo e nos testes de layout. (c) Regressão: virada para capítulo longo no paginado. | pré-requisito da 2 e da 3 |
| **6** `fix(reader)`: capítulo seguinte | D5: fundo em repouso, urgente por `v × 0,7 s`, prazo entre o capítulo e a janela, faixas parciais, extensão parcial. | (a) Harness "parado a 1 faixa da borda", com animação: a 1ª faixa do seguinte em ≤ 60 quadros (hoje não sai). (b) Harness "fronteira" 2.000, 5.000 e 8.000: ≤ 2 quadros sem faixa, 0 com *fundo* (hoje 19–28 sem faixa a 5.000 e 8.000). (c) Paginador: faixas parciais idênticas às do capítulo inteiro, em capítulos sintéticos com margem negativa, float, tabela e imagem cruzando a borda, e no corpus amplo. (d) Nenhuma faixa pintada remontada ao completar. (e) Completar abaixo da tela sem mover o conteúdo visível. | 2, 3 |
| **7** `perf(reader)`: destino do arremesso | D6. | (a) Unidade do plano: Clamping a 8.000 px/s dá destino a ~7.186 px e cauda conforme a forma fechada; o mesmo com Bouncing. (b) Harness "longo 8.000": as faixas de S nunca são montadas (conta de builders); D tem tinta antes da chegada; 0 sem tinta na zona de leitura; 0 *fundo*; montadas ≤ \|D\| + \|T\| + 2 (com o PR 2 são ~14). (c) Toque no meio: tinta em ≤ 2 quadros. (d) Re-arremesso e correção de extensão: plano refeito. (e) Bench: tabela de CPU da meta 6. | 1 (com S), 6 |

**Asserção que muda no PR 7:** os casos "longo" de 5.000 e 8.000 do PR 2
exigem 0 quadros sem tinta. No PR 7, eles passam a exigir 0 *fundo*, 0 sem
tinta na zona de leitura e tinta faltando só em faixas de S. O caso de 2.000
px/s não muda (fica abaixo de `L` o tempo todo).

**Em cada PR:**

- CHANGELOG (*Unreleased*, em inglês);
- `docs/PENDENCIAS.md`:
  - PR 1 fecha o `_stepReady` do #42;
  - PR 6 fecha as faixas em fatias do #52;
  - PR 2 registra o ocioso faminto para o resto do livro;
  - PR 3 fecha a vizinha do paginado faminta (#53) e PR 4 registra o esqueleto no paginado como candidato da 0.3.0;
  - a camada 3 e o Android físico ficam registrados;
- tabela do bench antes e depois;
- `bench-pr` verde.

## A critério do construtor

- Nomes de classes, métodos, arquivos e da faixa nova do driver.
- Como o agendador e a `PageStore` intercalam conteúdo e pintura para cumprir
  a ordem da D2.
- A estrutura do plano do arremesso e o passo da amostragem (~1 quadro).
- Os valores exatos da cor, da opacidade (8–16%), do raio e da altura das
  barras do esqueleto.
- Como o sliver obtém o conteúdo para o esqueleto exato, desde que nada seja
  retido além do quadro.
- Como a fábrica de teste simula o custo 5×.
- A forma da correção da D4, dentro do portão.
- A forma de cortar no "y assentado" (A6, opção 2) ou outra que dê o mesmo
  resultado, provado pelo oráculo.

## Decisões do usuário (2026-12-18)

1. **Esqueleto com interruptor já na 0.2.4:** `GalleyReader.showTextPlaceholders`,
   `bool`, padrão `true`, aditivo; só a rolagem o usa (D3, PR 4).
2. **Vizinha do modo paginado na faixa de fundo na 0.2.4** (D2b, PR 3).
