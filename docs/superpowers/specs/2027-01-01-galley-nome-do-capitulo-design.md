# Nome do capítulo atual e páginas que faltam nele

Data: 2027-01-01. Estado: **proposta, à espera de aprovação**. **(minha)** marca escolha do autor da spec.

Nada aqui foi implementado nem testado em aparelho. Código lido em `origin/main` (`ba3fec11`).

## Intenção

Muitos livros juntam vários capítulos num arquivo só. Neles, o Galley mostra o mesmo nome em todas as páginas do
arquivo e conta as páginas que faltam até o fim do arquivo, não do capítulo. O leitor vê "Capítulo 1" lendo o 4.

A causa está em `ReaderSession`: `_deepestTocEntries` guarda uma entrada do sumário por arquivo, `chapterOf` só olha
o arquivo, e `pagesLeftInChapter` usa a contagem de páginas do arquivo.

## O que o corpus mostra

Sonda só de estrutura nos 320 livros distintos do `.corpus-cache` (300 do Gutenberg, 20 outros), já removida:

| Fato | Gutenberg | Outros |
|---|---|---|
| Livros com arquivo de 2 ou mais entradas | 277 de 300 | 5 de 20 |
| Arquivos com texto antes da primeira entrada deles | 1.368 de 4.064 | 5 de 1.250 |
| Arquivos sem entrada, depois de já ter havido uma | 601 | 66 |
| Entradas a menos de 300 caracteres da anterior | 2.357 de 13.663 | 43 de 1.219 |
| Entradas no mesmo lugar que a anterior | 8 | 1 |
| Âncoras no meio de um parágrafo | 989, em 9 livros | 0 |
| Âncoras sem nada depois no arquivo | 9 | 0 |
| Âncora inexistente, entrada fora de ordem, sem link ou fora do spine | 0 | 0 |

Três conclusões. Herdar o nome do arquivo anterior é caso comum, não exceção. Duas entradas na mesma página também:
17% das entradas do Gutenberg vêm logo depois de outra. Já os sumários quebrados não aparecem no corpus: precisam de
uma regra segura, não de uma regra elaborada.

## Já decidido pelo usuário

1. O nome é o da entrada que começa na página. Se nenhuma começa nela, é o da última já passada.
2. Depois de tocar numa entrada do sumário, vale a tocada.
3. Arquivo sem entrada herda a anterior. Antes da primeira entrada, `null`.
4. As páginas que faltam vão até o próximo item do sumário, de qualquer nível.

A ideia vem do KOReader. O código dele é AGPL: foi lido para conferir o comportamento e não se copia.

## O que fica igual

- Nenhuma assinatura pública muda, e não há evento novo.
- `ReaderChapter.spineIndex` e `item` continuam a ser o arquivo da posição.
- Paginação, `page`, `progress`, posição salva e `goToTocEntry` (destino, espera e cancelamento).
- Livro com uma entrada por arquivo, no começo dele: os mesmos nomes. As páginas que faltam também, se todo arquivo
  tem entrada.
- Livro sem sumário utilizável: `tocEntry` é `null`, e as páginas que faltam vão até o fim do arquivo **(minha)**.
- O título do aviso de capítulo indisponível (`spineTitle`), que fala do arquivo.

## Abordagens

O problema é saber onde cada entrada começa. O nó de um `id` não muda com fonte, margem ou modo: basta achá-lo uma
vez por livro aberto.

| | A. O worker acha ao ler o arquivo | B. A sessão acha no capítulo montado | C. Nome gravado em cada página |
|---|---|---|---|
| Como | Ao ler um arquivo, por qualquer motivo, o worker anexa à resposta o lugar das entradas dele. A sessão guarda uma tabela ordenada | A sessão consulta os `id` da árvore do capítulo que chegou | O paginador anota a entrada ao fechar cada página |
| Capítulo na tela | Certo desde a primeira página | Certo desde a primeira página | Certo |
| `chapterOf` e busca em capítulo não montado | Certo: a estatística da abertura já lê todos os arquivos, e a busca traz o lugar na própria resposta | Sem resposta, ou abre capítulos só para isso | Sem resposta |
| Trocar fonte ou girar | Nada a refazer | Nada a refazer | Refaz tudo, também no cache de layout |
| Custo | Uma consulta ao mapa de `id` por entrada, uma vez | O mesmo, no isolate da tela | Trabalho no caminho quente da paginação |
| Mudança | Um campo na resposta do worker | A menor | Índice, cache e paginador |

**Recomendação: A.** É a única que responde por favoritos e busca sem abrir capítulo. B seria mais curta, mas deixaria
o nome errado, ou ausente, onde os guias mandam usá-lo. C paga em toda repaginação por um dado que não muda.

## Desenho

### Achar as entradas (worker)

O worker já tem o sumário do livro (usa-o para reconhecer notas) e todo arquivo passa por um ponto só ao ser lido. Ali
ele calcula, para cada entrada do arquivo, dois números:

- **lugar**: o nó da âncora. Vale o começo do arquivo se a entrada não tem âncora ou se não há conteúdo antes dela;
- **conteúdo**: o primeiro texto não vazio, ou imagem e afins, a partir da âncora. É o que aparece na tela, e é por ele
  que se acha a página. Sem conteúdo depois, é a própria âncora.

A procura do conteúdo anda para a frente pelas âncoras em ordem e reaproveita o que já andou: no pior caso, uma passada
pelo arquivo. No corpus, o conteúdo está a no máximo 18 nós da âncora.

O resultado vai em arranjos de inteiros, na ordem do sumário, junto de qualquer resposta, como já vão os diagnósticos,
inclusive numa resposta de erro. Vai uma vez por arquivo; se o worker reinicia, vai de novo e a sessão ignora.
Nenhum pedido novo ao worker.

Um arquivo que não pode ser lido conta como lido, com as entradas no começo dele.

### Guardar e consultar (sessão)

Uma classe nova em `reader/domain`, em Dart puro, guarda as entradas por arquivo em ordem do livro e responde:

- a entrada de uma posição: a última com lugar até ela, com busca binária;
- a entrada de uma vista: a primeira cujo conteúdo cai nela ou, sem nenhuma, a da posição do topo;
- a próxima entrada depois de uma vista.

Ela substitui `_deepestTocEntries`. O último resultado é guardado e só se refaz se mudar a vista, a geração, o índice
de páginas ou a tabela: a sessão publica estado muitas vezes sem que nada disso mude.

**Entradas no mesmo lugar** (sem conteúdo entre elas) contam como uma só, e o nome é o da mais funda; em empate, o da
primeira. É a regra de hoje, agora por lugar em vez de por arquivo **(minha)**.

### O nome, caso a caso

| Consulta | Regra |
|---|---|
| `state.chapter` em páginas | Entrada tocada, se ainda vale; senão, a primeira que começa na vista; senão, a última já passada |
| `state.chapter` lado a lado | O mesmo, com as duas páginas como uma vista só: há um nome só no estado **(minha)** |
| `state.chapter` na rolagem | Entrada tocada, se ainda vale; senão, a última que já chegou ao topo da tela **(minha)** |
| `chapterOf(posição)` e busca | A última entrada até a posição, sem olhar a página **(minha)** |

Na rolagem, o nome troca quando o título chega ao topo, abaixo da barra de status. Trocar quando ele aparece embaixo
daria o nome do próximo capítulo com a tela ainda cheia do atual.

**`chapterOf` pode diferir de `state.chapter`.** Se o capítulo 5 começa no meio da página, a tela diz "Capítulo 5",
mas um destaque no alto dela está no 4. Para um destaque ou resultado de busca, o certo é o 4. O preço: um marcador
salvo no começo dessa página aparece na lista como capítulo 4. Os guias passam a dizer isso.

### Até quando vale a entrada tocada

Enquanto o lugar salvo for o destino do toque. A sessão guarda a entrada com o destino e compara com a âncora de
leitura, que já tem as regras certas:

| O que acontece | A tocada |
|---|---|
| Salto ainda esperando | Ainda não vale; o nome da tela não muda |
| Entrada na página que já está na tela | Passa a valer, e o estado avisa |
| Trocar fonte, margem, tema ou modo; girar | Continua |
| Virar a página, rolar, outro salto | Acaba |
| Virada desfeita antes do fim | Continua |
| Voltar depois à mesma página | Não volta: vale a regra da página, salvo se ela começa exatamente no destino |
| Fechar e reabrir o livro | Não é salva |

Quando a rolagem troca o destino pelo texto da mesma linha (`refine`), a entrada tocada acompanha, como já faz a última
posição assentada.

### As páginas que faltam

São as páginas depois da vista e antes da página em que a próxima entrada começa. Zero quer dizer que a próxima página
já tem outro nome. Hoje zero é a última página do arquivo.

- A próxima entrada é a primeira que começa depois da vista. As que já começaram nela não contam.
- Se ela está noutro arquivo, somam-se o resto do atual, os arquivos sem entrada no meio e as páginas antes dela no
  arquivo dela. Se ela abre o arquivo, ele não precisa estar montado.
- Sem próxima entrada, conta até o fim do livro.
- Na rolagem, a próxima é a primeira abaixo do topo, a precisão é de uma tela, como hoje, e o valor nunca é negativo.
- Com qualquer parcela desconhecida, `null`. Nunca uma estimativa: o campo promete um número exato.

Dentro de um arquivo longo, o número pode chegar antes de hoje: basta a página da próxima entrada, não o arquivo todo.
No último capítulo de um arquivo, pode chegar depois: se o seguinte não foi lido, ou se há arquivos sem entrada por
montar. Na última entrada do livro, só com todo o resto montado.

### Antes de saber

| Situação | O que sai |
|---|---|
| Capítulo na tela | O nome certo: o lugar das entradas chega com ele, antes da primeira página |
| O nome é herdado de um arquivo ainda não lido | A última entrada dele na ordem do sumário **(minha)** |
| `chapterOf` num arquivo não lido, com entradas sem âncora | O nome certo: elas estão no começo do arquivo |
| `chapterOf` num arquivo não lido, com alguma âncora | `tocEntry` é `null`, sem palpite **(minha)**; o resto do capítulo responde |
| Busca | O nome certo: o arquivo acabou de ser lido |
| Contagem de páginas ainda estimada | O nome não depende dela; as páginas que faltam ficam `null` |

Lidos todos os arquivos com âncora, logo depois de abrir, o controller avisa os ouvintes uma vez, como já faz quando
`progressOf` passa a responder. Uma lista de marcadores se completa aí.

**O nome muda sozinho diante do leitor?** Só no segundo caso, e só se a ordem do sumário não for a do texto: nenhum dos
667 arquivos que herdam no corpus. Também muda ao trocar fonte ou girar, se outra entrada passa a começar na página;
a tela mudou junto.

## Casos difíceis

| Caso | O que acontece |
|---|---|
| Capítulo dividido em vários arquivos | Os arquivos sem entrada herdam o nome, e a contagem os atravessa |
| Texto antes da primeira entrada do arquivo | Herda a do arquivo anterior |
| Âncora inexistente, e o arquivo tem outra entrada válida | Não dá nome a nenhuma página **(minha)**. Tocada, leva ao começo do arquivo, como hoje, e vale enquanto tocada |
| Todas as âncoras do arquivo inexistentes | Contam no começo do arquivo, como hoje |
| Entradas repetidas para o mesmo lugar | Uma só; tocar na segunda mostra o nome da segunda |
| Entradas fora de ordem | Vale a ordem do texto, não a do sumário |
| Várias entradas na mesma página | A primeira que começa nela; nas páginas seguintes, a última passada |
| "Parte I" e "Capítulo 1" na mesma página, com texto entre eles | "Parte I" nessa página, "Capítulo 1" na seguinte |
| Entrada sem link ou fora do spine | Não participa, como hoje |
| Entrada sem texto | Não dá nome **(minha)** |
| Entrada marcada `hidden` | Participa, como hoje |
| Âncora no meio de um parágrafo, na rolagem | O nome troca uma linha depois. Aceito |
| Âncora no fim do arquivo, sem nada depois | Começa na última página dele, onde o salto pousa |
| Mesmo arquivo duas vezes no spine | As entradas são da primeira ocorrência; a segunda herda |
| Arquivo `linear="no"` no fim do livro | Herda, se não tiver entrada, e conta nas páginas que faltam |

## Quem usa esses valores hoje

| Quem | O que fazer |
|---|---|
| Seleção: a alça na borda vira a página até o fim do capítulo | Usa `pagesLeftInChapter != 0`. **Quebraria**: pararia em cada título. Passa a usar uma consulta interna de fim do arquivo |
| `SearchHit.chapter` | Passa a receber a posição do resultado, não só o arquivo |
| `PageChanged`, `PositionSettled`, progresso | Não usam |
| Voz (`SentenceReader`, exemplo) | Não usa. Virar a página falando muda o nome como qualquer virada |
| Aviso de troca de capítulo | Não existe no pacote. Um app que compara `state.chapter` passa a perceber cada capítulo |
| Exemplo | O sumário passa a marcar a entrada atual e a abrir nela. A busca melhora sem mudança |
| Guias `reading`, `reading-position`, `search` (pt-BR e en) e comentários da API | Novo sentido de `tocEntry` e `pagesLeftInChapter`, e a diferença entre `chapterOf` e a tela |

## Mudanças visíveis para apps

Tudo compila sem mexer. Muda o comportamento, e por isso vai numa versão menor (0.4), com nota no CHANGELOG:

- `tocEntry` muda dentro do mesmo arquivo. `state.chapter` deixa de ser igual em todo o arquivo: quem quer saber se o
  **arquivo** mudou compara `spineIndex`.
- `tocEntry.path` pode ser de um arquivo anterior. Antes era sempre o do item.
- `tocEntry` pode deixar de ser `null` (arquivo que herda), ou passar a ser (texto antes da primeira entrada do livro;
  `chapterOf` logo depois de abrir).
- `pagesLeftInChapter` conta até o próximo item do sumário e pode passar do fim do arquivo.
- `chapterOf(state.position!)` pode diferir de `state.chapter`.
- Tocar numa entrada que já está na página pode avisar os ouvintes, porque o nome muda.

Para marcar a entrada atual no sumário do app: `identical(entry, state.chapter?.tocEntry)`. Duas entradas podem ter o
mesmo texto, então comparar o nome não serve.

## Custo

Limite do projeto: nenhum caso acima de +0,5% de instruções.

- **Worker:** uma consulta a um mapa que já existe e poucos nós por entrada, uma vez por arquivo. Sem entradas no
  arquivo, nada. `reading/worker-stats-hm` cobre essa passagem.
- **Sessão:** busca binária por vista nova. O gate não cobre a sessão; um teste conta os recálculos, que não podem
  acontecer quando nada mudou.
- **Paginação, pintura e estilo:** intocados.
- **Memória:** poucos inteiros por entrada. O maior custo seria o de um sumário enorme, que já está na memória inteiro.

O custo é uma previsão pela leitura do código, não uma medida. O PR 1 o mede antes de seguir.

## Testes

Primeiro os que falham hoje: três capítulos num arquivo, com o nome em cada página; `goToTocEntry` nos três; busca nos
três; páginas que faltam até o próximo. Depois:

- Cada linha das tabelas de casos difíceis, da entrada tocada e de "Antes de saber".
- Páginas, lado a lado e rolagem. Nos dois primeiros, com a contagem conhecida: zero se, e só se, a próxima vista tem
  outra entrada (fora o fim do livro, a entrada tocada e as entradas no mesmo lugar).
- Nenhum pedido a mais ao worker ao abrir, virar, consultar e buscar, e nenhum capítulo aberto só para isso.
- Worker que reinicia, capítulo ilegível e troca de fonte durante a leitura inicial.
- Regressão da seleção: a alça na borda atravessa um título no meio do arquivo e para no fim dele.
- Regressão de estado: a virada sem mudança de capítulo não avisa mais vezes que hoje.
- Livro com uma entrada por arquivo: nomes e contagens de antes, sem mudar os testes atuais.
- Exemplo: o sumário marca a entrada certa depois de virar e depois de tocar.

## Divisão em PRs

1. **Base, sem mudança visível.** O worker acha os lugares, a tabela nova os guarda e a seleção passa a usar o fim do
   arquivo. Testes da tabela e da seleção; medida de instruções.
2. **O nome.** `state.chapter`, entrada tocada, `chapterOf`, busca, aviso quando a tabela se completa, exemplo, guias e
   CHANGELOG.
3. **As páginas que faltam.** `pagesLeftInChapter`, guias e CHANGELOG.

O 2 e o 3 saem na mesma versão: juntos, o nome e a contagem falam do mesmo capítulo. Ao fim, saem de
`docs/PENDENCIAS.md` a parte do `tocEntry` da linha "Navegação" e o que esta spec resolve da entrada atual do sumário.

## Fora do escopo

- Escolher o nível do sumário que dá o nome ou a contagem. Precisaria de API nova.
- Link do texto que leva a um capítulo (`goTo`) valer como entrada tocada. Vale a regra da página.
- Lista de todas as entradas atuais, da parte à seção.
- Número da página de cada entrada no sumário (`pagesOf`), que poderá usar esta tabela.
- Sumário gerado pelos títulos e `page-list`.
- `goToTocEntry` sem ida ao worker quando o lugar já é conhecido.
- Diagnóstico para entrada com âncora inexistente ou fora do spine.

## Para o usuário confirmar

1. **Duas entradas na mesma página.** A spec usa a primeira que começa nela, como o KOReader: "Parte I" nessa página,
   "Capítulo 1" na seguinte. A outra opção é o nome mais específico, "Capítulo 1" já na primeira.
2. **Marcador numa página em que o capítulo começa no meio.** A spec dá o capítulo do texto exato, que pode ser o
   anterior ao mostrado na tela.
3. **Último capítulo do livro.** A spec conta até o fim do livro, com o que vier depois dele sem entrada no sumário.
