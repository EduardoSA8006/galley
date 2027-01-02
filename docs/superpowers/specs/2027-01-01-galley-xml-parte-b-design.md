# Leitor de XML próprio, parte B: capítulos e XML quebrado (0.4)

Data: 2027-01-01. Base: `main` em f625ea9f. Estado: abordagem e divisão em PRs
**aprovadas** pelo usuário; revisado uma vez, com os furos corrigidos; o resto
**aguarda o usuário**. O que está marcado
**(decisão minha)** foi escolhido por quem escreveu o spec e não passou pelo
usuário.

Continua a parte A (`2026-12-15-galley-tokenizador-xml-design.md`), que tirou o
`package:xml` da abertura do livro.

## Intenção

1. Tirar o `package:xml` e o `petitparser` do pacote: menos código no app de
   quem usa o Galley, capítulos lidos mais depressa e fim da dependência parada
   na 6.x.
2. Ler melhor o capítulo malformado. Hoje, em alguns defeitos comuns, o texto
   some ou a marcação aparece escrita na página.

**Frequência, para não exagerar o segundo motivo:** nenhum dos 7.856 capítulos
do corpus público é malformado. Não sabemos quantos livros reais são, e não
foram pesquisados relatos públicos.

## Decisões do usuário

- Abordagem A (abaixo), nos PRs da seção "PRs".
- Texto que o navegador esconderia por causa do defeito é mostrado.
- Negrito e itálico esquecidos abertos continuam no parágrafo seguinte, como no
  navegador, com limite; é o último conserto.
- A posição salva num livro malformado pode andar, se não houver como melhorar.
  Há como: seção "Posições salvas".
- Já decididos antes: não migrar para o `xml` 7.x; o teto de tamanho volta a
  3.670.016 bytes quando o `package:xml` sair.

## O que fica igual

- **Capítulo XHTML ou SVG bem formado:** mesma árvore, mesmos ids de nó, mesmos
  diagnósticos. Quem passa na leitura estrita nunca entra nos reparos. Vale até
  onde o navegador faria outra coisa em text/html
  (`<p>a<center>b</center></p>`).
- **O que é bem formado** também não muda: hoje, um doctype ou `<?xml?>` dentro
  de um elemento é só descartado, sem tornar o capítulo malformado.
- **`text/html` é exceção:** vai sempre direto para a leitura tolerante, mesmo
  sem defeito. Ver "Capítulos `text/html`".
- **`galley-cf1`:** depende do OPF e dos itens do manifest, não do conteúdo
  interpretado dos capítulos. Nenhum reparo novo chega ao OPF.
- **Limites** de tamanho do capítulo e de nós; contrato "nunca lança" de
  `parseDocumentBytes`, com o teto de nós relançado como hoje.
- **JSON de `DocumentPosition` e `TextAnchor`:** continua `v: 1`.
- **Códigos de diagnóstico:** nenhum novo **(decisão minha)**. Em livro
  malformado mudam as quantidades: menos `document.markupAsText`, mais
  `document.unclosedElement`.

Muda em todo livro malformado, já no PR 2, só o **texto** do erro de XML dentro
da mensagem do `document.recovered`. A parte A aceitou a mesma mudança.

## Abordagens

- **A. Trocar sem mudar nada, depois consertar por regras (escolhida pelo
  usuário).** O `EventAdapter` e a política de reparo ficam; os eventos passam a
  vir do `XmlTokenizer`. Os consertos entram depois, um grupo por PR.
- **B. Construtor de árvore HTML5 completo.** Igual ao navegador por definição,
  mas precisa de exceções nos casos mais comuns de EPUB (`<a id="x"/>`,
  `<title>` sem fim) e traz bem mais código, sem livro que o justifique.
- **C. Só a troca e os cinco piores consertos.** Menor risco; deixa de fora
  tabelas, ruby e formatação. É o ponto de parada se o prazo apertar.

Um port descartável provou a troca: 7.814 capítulos de 360 livros e 43.630
versões estragadas, com 0 árvores e 0 diagnósticos diferentes, fora o texto do
erro. A revisão achou nele uma regra errada (recusava doctype dentro de
elemento), que esse sorteio não pegava. Corrigida, 600.000 sequências de
marcações completas também deram 0 diferenças; o sorteio delas entra no PR 1.

## Coleção

100 casos forjados, lidos hoje pelo Galley e pelo Chromium, mais 15 de
codificação. Cada caso guarda a entrada, a árvore de hoje e, quando deve mudar,
a árvore-alvo e o PR que a entrega: 17 no PR 3, 30 no PR 4 e 4 no PR 5; os
outros 49 não podem mudar. Entra no repositório no PR 1.

A referência é o navegador, com estas exceções:

1. `/>` fecha o elemento, como em XHTML. Vale também depois de valor sem aspas:
   `src=a.png/>` dá `a.png`, não `a.png/` **(decisão minha)**.
2. Nada esconde texto: comentário sem fim vira texto; `<title>` e `<style>` sem
   fim terminam em `</head>` ou, no `style`, também em `<body`.
3. Sem `tbody` inventado, sem tirar conteúdo de dentro da tabela e sem `<p>`
   vazio por `</p>` solto **(decisão minha)**: mudariam nós sem ganho visível.
4. `<plaintext>` fecha o `<p>`, mas não engole o resto do arquivo **(decisão
   minha)**.

Além dos casos, a comparação com estragos sorteados sobre livros públicos (no
PR 1) e as entradas hostis da seção própria.

## Consertos

Todos só na leitura tolerante: capítulo malformado ou `text/html`.

### Capítulos `text/html`

São os itens declarados assim e os `.html` com tipo errado e sem `<?xml`. Não há
"bem formado" para separar: HTML correto pode deixar `<p>` e `<li>` sem fechar.
Por isso as regras novas valem neles, e é onde o navegador é referência exata.

- Um capítulo desses só muda se uma regra nova agir. Lidos como `text/html`,
  1.050 capítulos XHTML bem formados do corpus deram **a mesma árvore** com as
  regras de hoje e as novas. Isso não cobre HTML com fechamentos omitidos; o
  corpus não tem nenhum item `text/html`.
- Proteção: esse teste entra no PR 3 e roda até o 6. Mudança só é aceita com a
  regra que a causou na coleção.
- As posições neles são protegidas do mesmo jeito que nos malformados.

**PR 3, tags e atributos.** Um leitor tolerante de marcação substitui o preparo
do texto (`_Preparer`) e o "falhar e reler":
- valor sem aspas com qualquer caractere, atributos colados, aspa sobrando,
  nome de atributo inválido (o atributo cai, a tag fica);
- aspa que não fecha: termina no primeiro `>` só quando, depois da próxima aspa
  igual, não vem espaço, `/` nem `>`. Assim `alt="a > b < c"` continua inteiro;
- `<` encerra uma tag sem `>`, se o nome for de elemento HTML conhecido; senão
  segue como texto **(decisão minha)**;
- tag cortada no fim do arquivo é descartada;
- `<!…>`, `<?…>` e comentários malformados que têm fim são descartados;
- entidades sem `;` (as 106 da norma) e `&#128;` a `&#159;` como windows-1252.

**PR 4, estrutura:**
- conteúdo dentro de um `<head>` sem fechar abre o `<body>` (hoje o texto some);
- mais 20 elementos fecham o `<p>` aberto: `address center details dialog dir dl
  fieldset figcaption form hgroup listing main menu plaintext search summary xmp
  li dd dt`;
- nomes sem prefixo em minúsculas também no XHTML recuperado, fora de `svg` e
  `math`. Um teste atual fixa o contrário e muda de propósito;
- `</br>` vira quebra; `<a>` dentro de `<a>` fecha o anterior; título fecha
  título, e `</h2>` fecha um `<h1>`;
- seções, legenda, colunas, linhas e células de tabela, e `rt`/`rp` do ruby,
  fecham as anteriores.

**PR 5, formatação reaberta:** `b big code em font i s small strike strong tt
u`, fechados à força por um bloco, reabrem no próximo texto ou elemento em linha.
- No máximo **8** reabertos de cada vez, no total **(decisão minha)**. O limite
  da norma (três iguais) não segura ids distintos.
- Não atravessa o limite de célula ou legenda de tabela.
- `<a>` **não** reabre **(decisão minha)**: um link esquecido tomaria o capítulo.
- Em `<b><p>a</b>b</p>`, o `<b>` fecha junto com o `<p>`:
  `b[p["ab"]]`. O navegador daria `p[b["a"]"b"]`, o que pede mover nós já
  criados, e o montador só acrescenta **(decisão minha)**.

**PR 6, codificação:** UTF-16 sem BOM, reconhecido pelos primeiros bytes (XML,
apêndice F), e `<meta charset>` nos primeiros 1.024 bytes de `text/html`. Em
XHTML o `meta` não vale. Shift_JIS fica fora: a tabela pesa no pacote.

## Posições salvas

### O problema

A posição é o número do nó em pré-ordem mais o deslocamento no texto. Um reparo
que cria, tira ou move um nó muda o número de todos os seguintes. Capítulo bem
formado não sofre nada disso.

### Medição

Protótipo descartável com as regras dos PRs 3 a 5 e as de hoje lado a lado. Uma
posição conta como certa quando os 20 caracteres seguintes, sem espaços, são os
mesmos. "Perto" é a até 800 caracteres.

| entrada | posições | sem fazer nada | por deslocamento no texto | proporção | pela origem |
|---|---:|---:|---:|---:|---:|
| 100 casos isolados | 342 | 95,3% | 95,9% | 95,3% | **98,8%** |
| os casos no meio de um capítulo | 322.328 | 87,8% | 82,3% | 87,8% | **100,0%** |
| livros, 1 defeito | 9.340 | 62,3% | 67,9% | 62,3% | **100,0%** |
| livros, 3 defeitos | 16.271 | 56,0% | 64,1% | 56,0% | **100,0%** |
| livros, 10 defeitos | 18.551 | 30,7% | 34,9% | 30,7% | **100,0%** |

(100,0% é arredondado: sobram falhas isoladas.) Nos livros, sem fazer nada, de
67,5% a 88,9% das posições caem perto, e a pior andou 28.557 caracteres. Com
deslocamento no texto, todas caem perto. A volta ao início do capítulo,
que se temia, quase não acontece: a árvore nova raramente encolhe tanto.

Ressalvas: os defeitos foram sorteados por nós, não colhidos de livros reais.
Ficaram fora da conta as posições cujo texto não existe igual na árvore nova
(marcação que aparecia escrita, por exemplo): 424 de 766 nos casos isolados,
4.403 de 326.731 no meio do capítulo e 177 de 44.339 nos livros. Nelas, a
tradução vai ao próximo nó. Texto repetido pode contar como acerto em qualquer
das colunas.

### Opções

- **Pela origem (a):** reler o capítulo com as regras antigas e ligar as duas
  árvores pelo ponto do arquivo de onde cada texto e elemento saiu. Não pede
  registro reparo a reparo: serve para qualquer reparo futuro.
- **Por deslocamento no texto (b):** também precisa da árvore antiga, pois o
  salvo é nó, não texto. Custa quase o mesmo e acerta muito menos.
- **Manter a numeração antiga (c):** não medida. A pré-ordem é a base da árvore,
  da ordem das posições e do layout; números fora de ordem mexeriam em tudo,
  inclusive nos livros bons.
- **Proporção (d):** só age quando o nó salvo não existe mais, o que é raro.
  Fica como último recurso, no lugar do início do capítulo.

### Desenho **(decisão minha, a confirmar com o usuário)**

Duas partes: gravar nas posições novas **de onde no arquivo** elas saíram, e
traduzir as antigas por um tempo limitado.

**1. Origem no arquivo.** Só em capítulo lido pela tolerante, a posição que o
Galley entrega leva `src: [início do trecho no arquivo, deslocamento dentro
dele]` no JSON. Conta em unidades do texto decodificado, com quebras de linha
normalizadas.
- Ao abrir, `src` manda e `node`/`offset` são reserva. Qualquer versão futura
  acha o lugar com as regras **dela**, sem carregar as da 0.4.
- Medido relendo com outras regras: de 99,9% a 100,0% nos livros estragados e
  88,6% dos 140 pontos comparáveis dos casos isolados, onde entidade e marcação
  que era texto pesam mais.
- Não há campo de versão. Em capítulo tolerante, JSON sem `src` é de antes da
  0.4; em capítulo bem formado, o JSON é idêntico ao de hoje.
- `v` continua 1. As versões antigas ignoram a chave.

**2. Posições sem `src`.** Lidas de JSON e apontando para capítulo tolerante,
são traduzidas pela opção (a), com (d) de reserva.
- O worker relê com as regras antigas **só quando alguém pede** essa tradução, e
  guarda uma tabela por capítulo. Livro sem posição antiga não paga, nem em
  `text/html`.
- **App com formato próprio** (só os três números): posição feita pelo
  construtor vale como está, sem tradução, porque não se sabe de quando é. Para
  os registros de antes da 0.4, o guia manda montar o mapa `{'v': 1, 'spine': …,
  'node': …, 'offset': …}` e usar `fromJson`. Daqui em diante, guardar o JSON.
- Posições da 0.1 à 0.2.4 entram aqui. O leitor tolerante da 0.2.5 e da 0.3.0 é
  idêntico ao de hoje; entre a 0.2.0 e a 0.2.5 ele mudou, e não medimos se
  alguma árvore mudou junto.
- Capítulo que só o PR 6 passa a decodificar direito era ilegível: usa a
  proporção.

**API pública:** nenhum método novo. A origem e a marca de "veio de JSON" são
`@internal` em `DocumentPosition`.

### App que volta para a 0.3 ou sincroniza aparelhos

A 0.3 não conhece `src` e, ao regravar, o perde. Há dois casos:
- **A 0.3 gerou a posição** (o leitor abriu e andou): é uma posição antiga de
  verdade, e traduzir está certo.
- **A 0.3 só leu e regravou** uma posição feita pela 0.4, como uma marcação
  sincronizada: o número é novo, mas parece antigo.

O segundo não tem detecção completa. `fromJson` da 0.3 só guarda `spine`, `href`,
`node` e `offset`, e esconder um sinal neles quebraria a abertura na própria 0.3.
Dá para detectar parte: se o número não cabe na árvore antiga (nó que não existe,
ou deslocamento além do fim do nó), ele não é antigo e fica como está. Uma
posição antiga verdadeira nunca é recusada por isso.

| livros estragados | número que não cabe na árvore antiga | certas no fim | até 800 caracteres, entre as que cabem |
|---|---:|---:|---:|
| 1 defeito | 28,5% | 90,4% | 95,9% |
| 3 defeitos | 34,0% | 89,8% | 95,0% |
| 10 defeitos | 55,7% | 86,0% | 86,0% |

O dano, então: só em capítulo tolerante, só em posição que passou pela 0.3 sem
ser refeita, de 10% a 14% caem fora do texto certo, e a pior andou 25.972
caracteres. A conta recusa também deslocamento 0 em nó que na árvore antiga é
elemento, o que na prática pode ser válido: o resultado real é um pouco pior.
`TextAnchor` escapa pela citação. A documentação recomenda não misturar versões.

### Cópias, comparação e ordem

Origem e marca não entram em `==`, `hashCode` nem `compareTo`, como o `href`.
Daí duas regras.

**Cópia com o mesmo nó e deslocamento leva origem e marca**; com número mudado,
leva só a marca, e a saída recalcula a origem. Um teste por ponto:
- mesma posição: `resolveSavedPosition` (`saved_position.dart:58`) e `withHref`
  (`document_position.dart:66`), e as pontas do `TextAnchor`, no JSON e nas
  consultas que vão ao worker;
- número que pode mudar: `normalizeElementOffset` (`document_position.dart:160`)
  e `chapter_reading.dart:103`, sempre **depois** de traduzir; no corte de
  `HighlightIndex` (`highlight.dart:196`) só a ponta final é refeita;
- internas, que só recebem posição já traduzida: `reader_session.dart:1272`,
  `:1282` e `:1382`, `scroll_line.dart:36` e `:240`, `selection_gestures.dart:530`.
  `progressOf` (`reader_session.dart:1369`) recebe a do app e traduz antes, se a
  tabela já existe.

A origem entra nas saídas: `_withHref` da sessão (`reader_session.dart:3527`) e
os `withHref` de `galley_controller.dart` (1214, 1215, 1276, 1289 e 1293),
`galley_search.dart` (189 e 190) e `anchor_resolver.dart` (296 e 297).

**Só se compara depois de traduzir.**
- Sessão: a tradução fica em `_resolve`, junto de `normalizeElementOffset`. Ali
  ela vem antes de `_toward`, que chama `_aimOnSamePage`
  (`reader_session.dart:3024`), e do teste "nó além do capítulo". O mesmo teste
  em `book_paginator.dart:1227` também passa a esperar a tradução.
- `HighlightIndex.adjust` traduz, corta e reordena; antes disso a ordem não é
  usada, porque nada é desenhado. `_Entry._with` compara com `==`: está certo, já
  que só decide se guarda a marcação original.
- `TextAnchor`: início e fim nascem juntos, da mesma árvore, e a conferência
  `start <= end` vale. A conferência exata no worker traduz antes.
- `ReaderState`, `TextAnchor` e `AnchorResolution` passam a comparar também a
  origem no `==`, como já fazem com o `href`. Sem isso, uma posição que só ganhou
  `src` não chega a quem ouve o controller.
- Métodos síncronos (`progressOf`, `rectsFor`) usam a tabela se ela já existe;
  senão, o número como está. O app que compara uma posição antiga com uma nova no
  mesmo capítulo tolerante pode errar a ordem, e a documentação avisa.

### Quando a tradução chega

- **Marcações:** nada é desenhado no lugar errado. `MarksPainter` já não desenha
  capítulo por ajustar (`isAdjusted`) e pede o texto; com posição sem `src` em
  capítulo tolerante, o ajuste espera também a tabela. As marcações aparecem
  juntas, um pouco depois do texto.
- **Uma tabela por capítulo**, pedida uma vez, seja uma marcação ou mil. Fica
  guardada enquanto o texto do capítulo ficar.
- **Abertura e `goTo`:** o pedido espera a tabela como já espera o capítulo.
- **`resumePosition`** é a posição antiga, sem mudança, até a página pousar, e a
  traduzida, com `src`, dali em diante. Fechar antes disso não perde nada.
- **Falha na releitura:** usa o número como está, sem derrubar o capítulo.

### O que fica congelado, e até quando

Traduzir exige ler hoje como a 0.3 lia. Ficam presos até as regras antigas
saírem:
- os ramos antigos de `TolerantRepairPolicy` e o `_Preparer`;
- a retomada do `XmlTokenizer` depois de erro;
- as entidades sem as formas sem `;`;
- a escolha de codificação de `decodeText` e a normalização de quebras;
- a troca de caractere proibido sem mudar o comprimento;
- a fusão de textos e a pré-ordem do `TreeBuilder`.

O leitor congelado do PR 1 confere isso em todo CI. O PR 7 (um preparo só) espera.

**Prazo proposto:** manter na 0.4 e sair na primeira versão menor lançada 12
meses ou mais depois dela, com aviso no CHANGELOG desde a 0.4. Até lá,
`resumePosition` se renova sozinha quando o leitor abre o livro. Marcações só se
o app as regravar: `anchorBetween(início, fim)` devolve as pontas atuais.
Depois do prazo, posição sem `src` vale como está. De permanente ficam só `src` e
a definição dele: texto decodificado, com quebras normalizadas.

### Custo

| parte | bytes | medido? |
|---|---:|---|
| regras antigas, `_Preparer`, rastro e tabela | 16.656 | sim |
| `src`, JSON, busca e uso na abertura e nos intervalos | 3.280 | sim, protótipo mínimo |
| pedido ao worker, espera das marcações, busca e âncoras | — | não; palpite de 1 a 3 KB |
| decodificação antiga (PR 6) | — | não |

São **19.936 bytes medidos**, ou ~21 a 23 KB com o resto. Os 16,7 KB saem com as
regras antigas, no fim do prazo.

- Capítulo bem formado: nada além de um teste. Com as duas leituras no pacote,
  +0,07% e +0,17% de instruções, com checksums iguais.
- Capítulo tolerante: o rastro acrescenta 12 bytes por nó ou trecho de texto. O
  tempo dele não foi medido sozinho; o gate de `document/build-tolerant` o cobre.
- Só com posição antiga: a releitura. Leitura inteira com ela, 463 M de
  instruções, contra 254 M hoje e 182 M no port sem consertos.

### Recomendação

Fazer as duas partes. A primeira é barata, permanente e evita repetir este
problema. A segunda leva de ~47% para ~100% as posições certas em livro estragado
na única atualização que precisa dela. **Se o usuário achar 17 KB demais por um
caso que não apareceu em 7.856 capítulos, a primeira sozinha é uma saída
honesta:** as posições antigas andam uma vez, com aviso, e nunca mais.

### Para não repetir o problema

- Um teste congela as árvores da coleção: mudar uma delas só passa com a
  mudança registrada no CHANGELOG.
- Outro fixa as árvores dos capítulos bem formados, que nunca mudam.
- Um terceiro relê posições com `src` depois de cada mudança de regra.

## Limites contra arquivo hostil

O capítulo é entrada não confiável.

- Tempo linear em toda entrada. Buscas sem resultado são guardadas, para não se
  repetirem a cada `<`. Entram em `recovery_linear_test`: `<b id=N>`×n com
  `<p>`×n, `<a>`×n, `<h1>`×n, `<table>`×n, `<p a="`×n, `<p a=">`×n, `&copy`×n,
  `<!x`×n, `<?x `×n e `</p `×n.
- No protótipo, 14 entradas desse tipo com 4× o tamanho levaram de 2,2× a 5,7× o
  tempo. Foi uma corrida só, com a máquina ocupada: indica, não prova.
- **Memória:** o `XmlTokenizer` guarda hoje 8 bytes por caractere, mais a lista
  do percurso, quando o doctype tem subconjunto. Um capítulo de 64 MB chegava a
  +1.856 MiB. O PR 2 guarda um bit por posição que falhou e, dos sucessos, uma
  posição a cada 64 unidades de trabalho: +64 MiB no pior caso medido (64 MB
  de doctypes e `<!ENTITY` com fim, em AOT; antes, +761 MiB), com os mesmos tokens em 200 mil doctypes sorteados.
- **Hoje o capítulo com muitos `<!ENTITY` é quadrático** (80 KB levaram 19,5 s
  com a máquina ocupada). O PR 2 conserta.
- A reabertura cria nós: o teto de 8 limita o crescimento, e o teto de nós do
  capítulo continua valendo.
- Nada recursivo no leitor nem na política. Entidades de DTD e DTD externa
  continuam sem expansão nem acesso a arquivo ou rede.
- A tabela de tradução tem no máximo um trecho por nó da árvore antiga.

## Tamanho

`.rodata` + `.text`, arm64, Flutter 3.50.4:

| | bytes | sobra até 3.670.016 |
|---|---:|---:|
| `main` (medido em 8a6633aa) | 3.683.376 | −13.360 |
| troca, tabela de entidades em `Map` const | 3.544.720 | 125.296 |
| troca, tabela compactada | 3.525.632 | 144.384 |
| compactada + consertos (sem o PR 6) | 3.533.728 | 136.288 |
| compactada + consertos + posições (protótipo) | 3.553.664 | 116.352 |

Esses números são do protótipo. A tabela de entidades é um **`Map` const**. A
compactada foi implementada e medida no PR 2, e o primeiro uso passou do limite
de 1 ms (AOT, processo novo, mediana de 50, máquina carregada):

| | primeiro uso | instruções a mais no processo | bytes do pacote |
|---|---:|---:|---:|
| `package:xml` (`Map` const) | 0,15 ms | 0,6 M | 3.686.224 (`main` em 0cbb4a10) |
| compactada | 2,0 ms | 6,7 M | 3.529.120 |
| compactada, montagem otimizada | 1,3 ms | 4,8 M | não medido |
| **`Map` const** | 0,15 ms | 0,6 M | **3.548.064** (sobra 121.952) |

São 19 KB a mais para não atrasar o primeiro capítulo com entidade. Num app
que já usa `xml` por outro caminho o ganho é bem menor.

## Desempenho

Instruções do port (com `Map` const) sobre a base: parse de capítulo −20,6% a
−42,2%; leitura tolerante −28,5%; abertura no worker −8,0%; OPF e nav dentro de
+0,15%. Contador `perf` local, não o Valgrind do CI.

Gates de sempre: +0,5% de instruções e checksum igual. O checksum de
`document/build-tolerant` muda nos PRs 3 a 5 de propósito, e o PR explica. O
PR 4 acrescenta um benchmark de tabela e formatação quebradas.

## PRs

| PR | conteúdo | muda resultado? |
|---|---|---|
| 1 | coleção, cópia congelada do leitor atual e diferencial | não, só testes |
| 2 | troca do leitor; `xml` vira dependência de teste; teto do `size` volta | só o texto do erro |
| 3 | tags e atributos tolerantes | só malformados e `text/html` |
| 4 | estrutura | só malformados e `text/html` |
| 5 | formatação reaberta | só malformados e `text/html` |
| 6 | UTF-16 sem BOM e `<meta charset>` | só nesses |
| P | posições: `src`, tradução das antigas, docs | só posições desses capítulos |
| 7 | opcional: um preparo só para container e capítulos | não pode: afeta `galley-cf1` |

- A ordem é 1 → 2 → 3 → 4 → 5 → P; o 6 entra a qualquer momento depois do 2.
- O **PR P é acréscimo meu** à divisão aprovada **(decisão minha)**. Desde o
  PR 3, as regras antigas ficam no código atrás de uma opção interna, sem quem a
  use, para o P não precisar ressuscitá-las.
- As posições não seguram os PRs 1 e 2, que não mudam árvore.
- 3 a 6 e P saem na mesma versão: as árvores mudam uma vez só.
- Cada PR deixa a `main` publicável **se** nenhum lançamento sair entre o 3 e o
  P. Um conserto urgente nesse intervalo sai de um ramo a partir da última tag.

## Documentação

CHANGELOG em inglês; `reading-position.md` e `stability.md` nos dois idiomas;
guia de migração da 0.3 para a 0.4 com o caso do formato próprio. Ao fim do
PR 2, o aviso da tabela de entidades em `third_party_notices.dart` e no `NOTICE`
(WHATWG, BSD 3-Clause no que entra em código), `docs/PENDENCIAS.md` e a nota do pana (o limiar passa de 10 para 0 se a
medição confirmar).

## Fora do escopo

Algoritmo HTML5 completo; `xml` 7.x; Shift_JIS e outras codificações com tabela;
adivinhar codificação; reparos novos no OPF, NCX, nav ou container; expandir
entidades de DTD; traduzir posições entre edições diferentes do livro.

## Em aberto

1. O usuário escolher: as duas partes das posições (recomendado) ou só a `src`.
   E confirmar o prazo de 12 meses.
2. Frequência de capítulos malformados em livros reais.
3. Medir em aparelho a releitura.
