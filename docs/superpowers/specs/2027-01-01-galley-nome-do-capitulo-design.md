# Nome do capítulo atual e páginas que faltam nele

Data: 2027-01-01. Estado: **aprovado pelo usuário em 2027-01-01**, com as correções da revisão.
**(minha)** marca escolha do autor da spec.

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

## Decisões do usuário

1. O nome é o da entrada que começa na página. Se nenhuma começa nela, é o da última já passada.
2. Depois de tocar numa entrada do sumário, vale a tocada.
3. Arquivo sem entrada herda a anterior. Antes da primeira entrada, `null`.
4. As páginas que faltam vão até o próximo item do sumário, de qualquer nível.
5. Com duas entradas na mesma página, vale a primeira: "Parte I" nela, "Capítulo 1" na seguinte.
6. Um marcador numa página em que o capítulo começa no meio pode mostrar o capítulo anterior, o do texto exato.
7. No último capítulo, a contagem vai até o fim do livro, com o que vier depois dele sem entrada.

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

O worker já tem o sumário do livro (usa-o para reconhecer notas) e todo arquivo passa por um ponto só ao ser lido,
`_match`. Na primeira leitura de cada arquivo que tem entradas, ele monta a lista de **lugares** dele: pares de nó e
número da entrada, na ordem do texto, um par por lugar.

- O lugar é o nó da âncora. Vale o começo do arquivo se a entrada não tem âncora ou se não há conteúdo antes dela.
- Entradas sem conteúdo entre elas estão no mesmo lugar e viram um par só. O nome é o da mais funda; em empate, o da
  primeira. É a regra de hoje, agora por lugar em vez de por arquivo **(minha)**. O nó é o da primeira âncora.
- Conteúdo é texto que não seja só espaço (o `&nbsp;` conta como espaço), imagem e afins, dentro do `body`. Um `<hr>`
  não conta: em 50 arquivos do corpus ele é tudo o que há antes da primeira âncora.
- A procura só anda até o primeiro conteúdo depois de cada âncora: no pior caso, uma passada pelo arquivo. No corpus,
  são no máximo 18 nós por âncora.

O sumário é agrupado por arquivo uma vez por livro. O agrupamento e a regra dos lugares são funções puras, usadas
também pela sessão.

Os lugares vão com qualquer resposta, inclusive de erro, como já vão os diagnósticos. Cada lista leva o número do seu
arquivo: uma nota lê o arquivo do alvo, e a estatística pode ler outros. Nenhum pedido novo ao worker. `_match` roda de
novo ao trocar o estilo; um arquivo já enviado não é refeito. Um worker recriado envia de novo, com o mesmo resultado.

**Ordem de chegada.** A supervisão entrega os lugares de forma síncrona no começo de `_deliver`, antes de completar o
pedido e antes de descartar a resposta de uma busca cancelada. Assim, o capítulo e os resultados da busca já acham a
tabela pronta.

### Guardar e consultar (sessão)

Uma classe nova em `reader/domain`, em Dart puro, substitui `_deepestTocEntries` e responde:

- a entrada de uma posição: a última com lugar até ela;
- a entrada de uma vista: a primeira que começa nela ou, sem nenhuma, a da posição do topo;
- a próxima entrada depois de uma vista.

**A página de uma entrada** é a página local, no arquivo dela, do próximo conteúdo visível. Só vale quando o índice já a
sabe (`isComplete` ou `isDetermined`, a mesma condição de `BookPaginator.pageOf`): sem ela, um capítulo em andamento
devolveria a última página pronta. Com `null`, a entrada ainda não começou em vista nenhuma.

**Arquivo sem página** (vazio, ou todo escondido): `pageOf` devolveria a primeira página do arquivo seguinte. Por isso a
página é local, e o nome só procura entradas do arquivo que está na tela. Uma entrada de arquivo sem página não começa
em vista nenhuma, mas conta como já passada depois dele.

**A página pode descer de uma entrada para a seguinte.** Numa linha de tabela com duas células que atravessam páginas,
os títulos da segunda recomeçam na página dos da primeira; com floats, idem. A sonda provou os dois casos e achou um no
corpus (1 par em 10.640). Uma busca binária por página erraria ali.

**Até 64 entradas por arquivo, olham-se todas; acima disso, busca binária.** O arquivo com mais lugares no corpus tem 60.
Um livro hostil, com 100 mil entradas numa página, não trava a virada; nele, com células ou floats assim, o nome e a
contagem podem errar. Achar a entrada de uma posição é sempre busca binária. Sem cache: são poucas consultas por
publicação, e o PR 2 mede.

**Tabela completa.** É o fim de `stats()`, que já passa por todos os arquivos e termina também com arquivo ilegível,
acima do teto ou que derruba o worker. Esperar a resposta de cada arquivo não serve: na segunda queda, `_onDeath` falha
o pedido sem resposta nenhuma do worker. No fim, as entradas do que faltou vão para o começo do arquivo delas. Um lugar
real que chegue depois substitui esse provisório. Uma coleta superada por outra não conta.

### O nome, caso a caso

| Consulta | Regra |
|---|---|
| `state.chapter` em páginas | Entrada tocada, se ainda vale; senão, a primeira que começa na vista; senão, a última já passada |
| `state.chapter` lado a lado | O mesmo, com as duas páginas como uma vista só: há um nome só no estado **(minha)** |
| `state.chapter` durante uma repaginação | Em páginas e lado a lado, o de antes, até a página nova chegar. Na rolagem, segue a posição, como o progresso |
| `state.chapter` na rolagem | Entrada tocada, se ainda vale; senão, a última que já chegou ao topo da tela **(minha)** |
| `chapterOf(posição)` e busca | A última entrada até a posição, sem olhar a página **(minha)** |

Na rolagem, o nome troca quando o título chega ao topo, abaixo da barra de status. Trocar quando ele aparece embaixo
daria o nome do próximo capítulo com a tela ainda cheia do atual.

**`chapterOf` pode diferir de `state.chapter`.** Se o capítulo 5 começa no meio da página, a tela diz "Capítulo 5",
mas um destaque no alto dela está no 4. Para um destaque ou resultado de busca, o certo é o 4. O preço: um marcador
salvo no começo dessa página aparece na lista como capítulo 4 (decisão 6). Os guias passam a dizer isso.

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

São as páginas depois da vista e antes da página em que a próxima entrada começa. Zero quer dizer que uma entrada começa
na próxima página. Hoje zero é a última página do arquivo.

- A próxima entrada é a primeira que começa depois da vista. As que já começaram nela não contam.
- Se ela está noutro arquivo, somam-se o resto do atual, os arquivos sem entrada no meio e as páginas antes dela no
  arquivo dela. Se ela abre o arquivo, ele não precisa estar montado.
- Sem próxima entrada, conta até o fim do livro (decisão 7).
- Se a próxima está num arquivo sem página, conta até o lugar dele: as páginas que vêm depois já têm o nome dela.
- Lado a lado, contam-se páginas, não vistas. Se a próxima entrada começa na página da direita da vista seguinte, o
  número é 1, e o nome já muda na próxima virada.
- Durante uma repaginação, fica o de antes. Na rolagem, as faixas na tela são as antigas e não têm lugar no índice
  novo: se o nome muda nessa espera, o número vira `null` até a página nova **(minha)**.
- Na rolagem, conta-se a partir da última faixa na tela, que pode ser de outro arquivo; a próxima é a primeira abaixo do
  topo, a precisão é de uma tela, como hoje, e o valor nunca é negativo.
- Com qualquer parcela desconhecida, `null`. Nunca uma estimativa: o campo promete um número exato.

O número só sai com o arquivo da próxima entrada todo paginado, como hoje. Antes disso ele poderia mudar: na linha de
tabela com duas células, títulos dados na página 0 foram depois para as páginas 1 e 2. Se a próxima entrada está noutro
arquivo, pode chegar depois de hoje: falta ler ou montar os do meio. Na última entrada do livro, só com todo o resto
montado.

### Antes de saber

| Situação | O que sai |
|---|---|
| Capítulo na tela | O nome certo: os lugares chegam com ele, antes da primeira página |
| O nome é herdado de um arquivo ainda não lido | A última entrada dele na ordem do sumário **(minha)** |
| `chapterOf` num arquivo não lido, com entradas sem âncora | O nome certo: elas estão no começo do arquivo |
| `chapterOf` num arquivo não lido, com alguma âncora | `tocEntry` é `null`, sem palpite **(minha)**; o resto do capítulo responde |
| Busca | O nome certo: o arquivo acabou de ser lido |
| Contagem de páginas ainda estimada | O nome não depende dela; as páginas que faltam ficam `null` |

Com a tabela completa, logo depois de abrir, o controller avisa os ouvintes. É o mesmo aviso que já sai quando
`progressOf` passa a responder, não um a mais. Uma lista de marcadores se completa aí.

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
| Arquivo com entrada e sem nenhuma página | O nome não aparece no arquivo seguinte se ele tem entrada na primeira página; se não tem, é herdado |
| Arquivo que derruba o worker duas vezes | Aviso de capítulo indisponível, com o nome da entrada do começo dele |
| Texto escondido (`display: none`) entre duas entradas | São dois lugares, na mesma página: vale a primeira. Aceito |
| Células lado a lado que atravessam páginas; float adiado | A primeira, na ordem do texto, que começa na página. Com mais de 64 entradas no arquivo, pode errar. Com o arquivo ainda em paginação, o nome pode errar até ele terminar. Aceito |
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
- `SearchHit.chapter` deixa de ser igual para todos os resultados do mesmo arquivo. Quem agrupa a lista por ele passa a
  ter um grupo por capítulo; para agrupar por arquivo, usa `spineIndex`. Vai no CHANGELOG e no guia de busca.
- `pagesLeftInChapter` conta até o próximo item do sumário e pode passar do fim do arquivo.
- `chapterOf(state.position!)` pode diferir de `state.chapter`.
- Tocar numa entrada que já está na página pode avisar os ouvintes, porque o nome muda.

Para marcar a entrada atual no sumário do app: `identical(entry, state.chapter?.tocEntry)`. Duas entradas podem ter o
mesmo texto, então comparar o nome não serve.

## Custo

Limite do projeto: nenhum caso acima de +0,5% de instruções.

- **Worker:** uma consulta a um mapa que já existe e poucos nós por entrada, uma vez por arquivo. Sem entradas no
  arquivo, só a consulta que diz isso.
- **Os casos atuais não medem isso.** Os livros `hm/*` têm uma entrada por arquivo, sem âncora. O PR 1 ganha um caso com
  muitas âncoras por arquivo, commitado antes do código novo, para haver com que comparar.
- **Sessão:** o gate não a cobre; testes contam as consultas de página, e o PR 2 mede a publicação num arquivo de 64
  entradas.
- **Paginação, pintura e estilo:** intocados.
- **Tamanho:** cada PR mede o `size`. Hoje a `main` está a 176 bytes do teto (3.686.224 de 3.686.400 bytes). A saída do
  `package:xml` abre espaço, e por isso vem antes.

O custo é uma previsão pela leitura do código, não uma medida. O PR 1 o mede antes de seguir.

## Testes

Primeiro os que falham hoje: três capítulos num arquivo, com o nome em cada página; `goToTocEntry` nos três; busca nos
três; páginas que faltam até o próximo. Depois:

- Cada linha das tabelas de casos difíceis, da entrada tocada e de "Antes de saber".
- Páginas, lado a lado e rolagem. Nos dois primeiros, com a contagem conhecida: zero se, e só se, uma entrada começa na
  página seguinte à última da vista, ou o livro acaba. Por página, vale também lado a lado, com floats e com tabelas.
- Linha de tabela com duas células altas: o nome e a contagem em cada página, durante e depois da paginação.
- Arquivo sem página; arquivo que derruba o worker; repaginação nos três modos.
- 100 mil entradas numa página: no máximo 40 consultas de página.
- Entrada que aponta para o documento de fallback de um item do spine.
- Busca antes do fim da estatística, e busca cancelada cujo arquivo ainda não tinha sido lido.
- Nenhum pedido a mais ao worker ao abrir, virar, consultar e buscar, e nenhum capítulo aberto só para isso.
- Worker que reinicia, capítulo ilegível e troca de fonte durante a leitura inicial.
- Regressão da seleção: a alça na borda atravessa um título no meio do arquivo e para no fim dele.
- Regressão de estado: a virada sem mudança de capítulo não avisa mais vezes que hoje.
- Livro com uma entrada por arquivo: nomes e contagens de antes, sem mudar os testes atuais.
- Exemplo: o sumário marca a entrada certa depois de virar e depois de tocar.

## Divisão em PRs

1. **Base, sem mudança visível.** O caso novo de benchmark, o worker que acha os lugares, a tabela que os guarda e a
   seleção que passa a usar o fim do arquivo. Medida de instruções e de tamanho.
2. **O nome.** `state.chapter`, entrada tocada, `chapterOf`, busca, aviso quando a tabela se completa, exemplo, guias e
   CHANGELOG.
3. **As páginas que faltam.** `pagesLeftInChapter`, guias e CHANGELOG.

Os três saem juntos na 0.4: o nome e a contagem têm de falar do mesmo capítulo. Podem entrar na `main` em sequência,
porque uma correção urgente da 0.3 sai de uma branch a partir da tag `v0.3.0`, não da `main`. A implementação só começa
depois que o `package:xml` sair da `main`. Ao fim, saem de
`docs/PENDENCIAS.md` a parte do `tocEntry` da linha "Navegação" e o que esta spec resolve da entrada atual do sumário.

## Fora do escopo

- Escolher o nível do sumário que dá o nome ou a contagem. Precisaria de API nova.
- Link do texto que leva a um capítulo (`goTo`) valer como entrada tocada. Vale a regra da página.
- Lista de todas as entradas atuais, da parte à seção.
- Número da página de cada entrada no sumário (`pagesOf`), que poderá usar esta tabela.
- Sumário gerado pelos títulos e `page-list`.
- `goToTocEntry` sem ida ao worker quando o lugar já é conhecido.
- Diagnóstico para entrada com âncora inexistente ou fora do spine.
