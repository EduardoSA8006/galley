# Leitor de XML próprio, parte B: capítulos e XML quebrado (0.4)

Data: 2027-01-01. Base: `main` em f625ea9f. Estado: abordagem e divisão em PRs
**aprovadas** pelo usuário; o resto **aguarda revisão**. O que está marcado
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

- **Capítulo bem formado:** mesma árvore, mesmos ids de nó, mesmos diagnósticos.
  Quem passa na leitura estrita nunca entra nos reparos. Vale até onde o
  navegador faria outra coisa em text/html (`<p>a<center>b</center></p>`).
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
erro.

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

Todos só na leitura tolerante.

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

Opção (a), com (d) de reserva.

- **Marca na posição:** `DocumentPosition` ganha `treeVersion` (1 = regras até a
  0.3.x; 2 = 0.4). No JSON, campo opcional `tree`; ausente quer dizer 1. O
  `v` continua 1. Como o `href`, não entra em `==`, `hashCode` nem `compareTo`.
- **Versões antigas do pacote** ignoram chaves que não conhecem: leem a posição
  nova normalmente, e só em capítulo malformado ela pode cair fora do lugar.
- **App com formato próprio** (só `spine`, `node`, `offset`): o construtor
  assume a versão atual, para não traduzir de novo a cada abertura. Quem guardou
  números antes da 0.4 passa `treeVersion: 1` ao ler esses registros; o guia de
  migração explica. Sem isso, a posição se comporta como "sem fazer nada".
- **Tradução só sob pedido:** o worker relê com as regras antigas apenas se o
  capítulo saiu `recovered` **e** há posição de versão 1 apontando para ele
  (abertura, `goTo`, marcação, âncora). Devolve uma tabela ordenada de trechos;
  a busca é binária. Nos outros casos não há releitura.
- **Antes de o capítulo carregar**, métodos síncronos como `progressOf` usam o
  número antigo sem traduzir, como estimativa.
- **O que o Galley emite** sai com a versão atual. Uma marcação antiga continua
  marcada como 1 até o app gravá-la de novo, e segue traduzida.
- **`TextAnchor`** leva a marca junto, no início e no fim; a busca pela citação
  continua como segunda defesa.
- **PR 6:** um capítulo lido na codificação errada era ilegível, então a posição
  antiga nele usa a proporção.
- **Posições da 0.1 à 0.2.4** contam como versão 1. O leitor tolerante da 0.2.5
  e da 0.3.0 é idêntico ao de hoje; entre a 0.2.0 e a 0.2.5 houve mudanças nele,
  e não medimos se alguma muda árvore.

### Custo medido

- Tamanho: **+16.656 bytes** por manter as regras antigas e a tradução.
- Capítulo bom: +0,07% e +0,17% de instruções sobre o port, com checksums
  iguais. O desenho não executa nada a mais nele.
- Capítulo malformado com posição antiga: a leitura inteira (regras novas mais
  releitura e tabela) fez 463 M de instruções, contra 254 M hoje e 182 M no port
  sem consertos. É leitura única por abertura do capítulo.

Vale o custo: o ganho é de ~47% para ~100% das posições nos livros estragados,
por 0,5% do tamanho do pacote. Sem isso, o plano continua de pé com o aviso no
CHANGELOG.

### Para não repetir o problema

- Um teste congela as árvores da coleção por versão: mudar uma delas falha até
  alguém subir `treeVersion` e guardar as regras anteriores.
- Outro fixa as árvores dos capítulos bem formados, que nunca mudam.
- Antes de uma terceira versão, rever se ainda vale carregar a primeira.

## Limites contra arquivo hostil

O capítulo é entrada não confiável.

- Tempo linear em toda entrada. Buscas sem resultado são guardadas, para não se
  repetirem a cada `<`. Entram em `recovery_linear_test`: `<b id=N>`×n com
  `<p>`×n, `<a>`×n, `<h1>`×n, `<table>`×n, `<p a="`×n, `<p a=">`×n, `&copy`×n,
  `<!x`×n, `<?x `×n e `</p `×n.
- No protótipo, 14 entradas desse tipo com 4× o tamanho levaram de 2,2× a 5,7× o
  tempo. Foi uma corrida só, com a máquina ocupada: indica, não prova.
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
| compactada + consertos + tradução | 3.550.384 | 119.632 |

Usar a tabela compactada **(decisão minha)**: 19 KB a menos, montada no primeiro
uso de uma entidade incomum (315 µs em JIT, uma corrida; falta medir em AOT). As
comuns (`amp`, `lt`, `gt`, `quot`, `apos`, `nbsp`) não passam por ela. Num app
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
| 3 | tags e atributos tolerantes | só malformados |
| 4 | estrutura | só malformados |
| 5 | formatação reaberta | só malformados |
| 6 | UTF-16 sem BOM e `<meta charset>` | só nesses |
| P | posições: marca, regras antigas, tradução, docs | só posições de malformados |
| 7 | opcional: um preparo só para container e capítulos | não pode: afeta `galley-cf1` |

- A ordem é 1 → 2 → 3 → 4 → 5 → P; o 6 entra a qualquer momento depois do 2.
- O **PR P é acréscimo meu** à divisão aprovada **(decisão minha)**. Desde o
  PR 3, as regras antigas ficam no código atrás de uma opção interna, sem quem a
  use, para o P não precisar ressuscitá-las.
- 3 a 6 e P saem na mesma versão: as árvores mudam uma vez só.
- Cada PR deixa a `main` publicável **se** nenhum lançamento sair entre o 3 e o
  P. Um conserto urgente nesse intervalo sai de um ramo a partir da última tag.

## Documentação

CHANGELOG em inglês; `reading-position.md` e `stability.md` nos dois idiomas;
guia de migração da 0.3 para a 0.4 com o caso do formato próprio. Ao fim do
PR 2, `docs/PENDENCIAS.md` e a nota do pana (o limiar passa de 10 para 0 se a
medição confirmar).

## Fora do escopo

Algoritmo HTML5 completo; `xml` 7.x; Shift_JIS e outras codificações com tabela;
adivinhar codificação; reparos novos no OPF, NCX, nav ou container; expandir
entidades de DTD; traduzir posições entre edições diferentes do livro.

## Em aberto

1. Confirmar o desenho das posições: a API nova (`treeVersion`) e os 16,6 KB.
2. Frequência de capítulos malformados em livros reais.
3. Medir em aparelho o primeiro uso da tabela compactada e a releitura.
4. Licença do `entities.json` da WHATWG, fonte da tabela: conferir no PR 2.
