# SP8 na 0.3.0: conteúdo fora da tela, contadores e larguras de tabela

Data: 2026-12-23. Estado: **aprovado pelo usuário em 2026-12-23** (recorte, decisões de base e desenho, com
`cellpadding` e `cellspacing`). Corrigida no mesmo dia depois da revisão. Plano:
`docs/superpowers/plans/2026-12-23-galley-030-ampliar-e-sp8.md`.

Base: `origin/main` em 5b8187b5 (0.2.5). Linhas citadas dessa revisão, relativas a `lib/src/features/`.
"Corpus público" são 20 livros variados e 300 do Project Gutenberg (PG). **(minha)** marca escolha do autor da spec
que o usuário ainda não viu.

Normas consultadas em 2026-12-23, não citadas de memória: HTML Living Standard (§15, Rendering), CSS Tables 3 (rascunho
do editor), CSS Lists 3, CSS Counter Styles 3. Onde a CSS Tables é omissa, vale o código do Chromium
(`table_layout_utils.cc`) e do Firefox (`BasicTableLayoutStrategy.cpp`), só como referência de comportamento.

Spec irmã: `2026-12-23-galley-030-ampliar-imagem-tabela-design.md`.

## Intenção

Quatro casos em que o Galley mostra hoje algo diferente do que a editora fez, medidos em livros reais:

| Caso | Alcance no corpus público |
|---|---|
| Título que deveria estar escondido aparece | 3 livros do Standard Ebooks |
| Numeração sai como `() ` | 1 livro |
| `%` de coluna ignorado | 38 livros do PG, 110 capítulos |
| Atributo HTML de apresentação ignorado | alinhamento de célula: 46 livros do PG |

## Objetivos

- Esconder o conteúdo jogado para fora da tela.
- Gerar `counter()` e `counters()`.
- Respeitar `%` em célula e coluna.
- Ler os atributos de apresentação do HTML, com menos força que qualquer CSS do livro.
- Livro que não usa nada disso: mesmo layout, mesmas páginas, mesmo custo.

## Não objetivos

- Posicionamento geral (`absolute` com outros valores, `fixed`, `clip`).
- `counter-set` e `counter(list-item)`.
- O resto do SP8 (MathML, layout fixo, escrita vertical, flex, SVG vetorial, grid).
- API pública nova: não há nenhuma. As mudanças aparecem no CHANGELOG, porque mudam o aspecto e o número de páginas.

## Decisões do usuário (2026-12-23)

5. `absolute` muito fora da tela = `display: none`; some também da busca, da fala e do leitor de tela.
6. Respeitar `%` em célula e coluna, aceitando mudança de aspecto e de páginas.
7. Ler o atributo `width`, junto dos demais atributos de apresentação já previstos em `docs/PENDENCIAS.md`. **`cellpadding` e
   `cellspacing` entram também** (decidido depois, com a aprovação do desenho).

## Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Fora da tela | `display: none` no cálculo do estilo | Invisível, mas lido: a busca e a fala saltariam para algo que não se vê |
| Contadores | Estado com escopo, no `restyle` | Mapa global por nome: dá número errado no livro medido |
| `%` | Uma passada a mais ao resolver as larguras | Tratar como px antes: a largura da tabela ainda não é conhecida |
| Atributos | Declarações entre a folha padrão e as do livro | Seletores de atributo na folha padrão: não calculam valor. Ler no layout: venceria o CSS |

## 1. Conteúdo fora da tela

**Regra:** elemento com `position: absolute` e `left` ou `top` de −900 px ou menos tem `display: none` **(o limiar é
meu)**. O valor comparado é o do livro, **sem a escala de fonte do leitor**: a parte em px, mais as partes em `em`, `ex` e
`rem` divididas pelo `fontScale` do cálculo de estilo.

- Pega `-999em`, `-999px` e `-9999px`; não pega `-2em`.
- Nem a fonte nem a tela mudam o resultado. Com a escala, `left: -50em` daria −800 px a 16 px e −900 px a 18 px, e o
  texto sumiria quando o leitor aumentasse a letra. As partes em `vw`, `vh` e `%` não contam **(minha)**: girar o
  aparelho também não pode fazer texto sumir.
- Entra em `style/domain/value_computer.dart:220`, onde `position` já muda `float` e `display`. Caixas, texto de
  leitura, links, busca, fala e semântica seguem sem outra mudança.

**Efeitos medidos:**

- Âncora no elemento escondido vai ao primeiro texto visível depois dele, na mesma página.
- Posições salvas continuam válidas: os nós do documento não mudam.
- Destaque salvo no trecho deixa de aparecer.

**Perda aceita:** o leitor de tela deixa de ouvir o título de colofão e da página de imprint. O nome da seção continua
no sumário. Fica registrada em `docs/PENDENCIAS.md`.

**Não são pegos:** `position: fixed`, `right` ou `bottom`, `text-indent: -9999px`, `left: -100%` e `left: -100vw`. Em 320
livros, o único `left` ou `top` abaixo de −300 px é o `-999em` dos 3 livros; não há falso positivo.

**Capítulo só com conteúdo escondido:** igual a um capítulo sem conteúdo visível hoje.

**Testes:** as três formas acima, `top`, `-2em` visível, −899 e −900 px, `-50em` com a letra a 50%, 100% e 300%
(sempre visível), `-60em` nas mesmas letras (sempre escondido), `absolute` por `style=`, `relative` com o
mesmo valor (visível), filhos do escondido, âncora, busca, fala, semântica e posição salva da 0.2.5. Snapshot dos
livros afetados.

## 2. Contadores

Hoje `counter-reset`, `counter-increment` e `counter()` são lidos e guardados, e a geração para em
`case ContentCounter(): break;` (`style/domain/restyle.dart:539`).

**Comportamento:**

- `counter(nome)`, `counter(nome, estilo)`, `counters(nome, separador)` e `counters(nome, separador, estilo)`. Hoje
  `counters()` invalida o `content` inteiro.
- **Escopo do CSS:** o contador vive no elemento que o cria, nos irmãos seguintes e nos descendentes. O livro medido
  usa `counter-increment` sem `counter-reset`: o primeiro item cria o contador, os irmãos continuam, e a lista
  seguinte recomeça.
- **O que não conta** (CSS Lists 3, §4.5): elemento com `display: none` do livro, com tudo dentro dele, e pseudo-elemento
  sem `content`. Os demais `::before` e `::after` contam, na ordem do documento.
- **O que o Galley esconde conta:** as notas que só aparecem no popup (`hiddenNodes`) e o conteúdo fora da tela da
  parte 1. No livro da editora eles geram caixa. Sem isso, uma nota numerada por contador sairia como 0 no
  `GalleyNoteView`, e as visíveis mudariam de número. Se a editora também usa `display: none` nele, não conta.
- Contador que não existe vale 0. Cada arquivo começa do zero.
- **Estilos:** os que o marcador de lista já faz (decimal, alfabético, romano, símbolos). O número puro, sem o ponto
  final, sai de `listMarker` (`layout/domain/box_builder.dart:1635`) para a camada de estilo.
- **Estilo desconhecido cai em decimal, já no leitor de CSS.** Hoje `_counterStyles` (`property_parser.dart:1092`)
  invalida o `content` inteiro. Vale para qualquer nome válido fora da lista, inclusive os de `@counter-style`, que não é
  lido. Argumento que não é nome continua invalidando.
- `counter(x, none)` gera texto vazio **(minha)**. A CSS Counter Styles 3 não aceita mais `none` como nome de estilo; o
  Galley já aceita, e invalidar apagaria o resto do `content`.
- `counter(list-item)`: fora. O marcador de lista tem contagem própria (`box_builder.dart:1170`). Continua gerando
  texto vazio, como hoje, também em `counters(list-item, …)`.
- O texto gerado segue o tratamento das aspas geradas (`content: open-quote`) em leitura, busca e posição.

**Custo para quem não usa:** nenhum. A folha padrão põe `counter-reset` em toda lista, então o gatilho é existir algum
`content` com `counter`, conferido uma vez nos conjuntos de estilo do capítulo.

**Limites:** número grande não pode estourar (saturar em 32 bits); muitos níveis de `counters()` não podem gerar
texto sem fim: corta em 1.000 caracteres **(minha)**.

**Testes:** o caso do livro (com texto inventado); listas aninhadas; `reset` no pai, no irmão e no próprio elemento;
`display: none` do livro; nota escondida pelo Galley, com o número certo no `GalleyNoteView` e nas seguintes; elemento
fora da tela; pseudo-elementos; estilo desconhecido e `none`; valores negativos e fora da faixa do romano; duas listas seguidas; reestilização
por preferência dá o mesmo número; capítulo sem `counter` não roda o caminho novo.

## 3. Atributos de apresentação

### Onde entram

`_Cascade.run` (`style/domain/cascade.dart`) aplica hoje, em ordem: folha padrão, folhas do livro, `style=`. Os
atributos entram **entre a folha padrão e as folhas do livro**. Qualquer regra do livro vence, até `* { … }`.
`!important` não existe para eles.

- As declarações de cada par atributo-valor são criadas uma vez por capítulo e reaproveitadas, para os conjuntos de
  estilo continuarem compartilhados.
- Se o capítulo não tem nenhum dos nomes de atributo, nada roda: é a mesma conferência que `style=` já faz
  (`style/data/style_document.dart:209`).
- Só elementos XHTML. No estilo de reserva, depois de erro interno, eles não entram.
- Para as preferências do leitor, valem como CSS da editora.

### O que é lido

| Atributo | Vira |
|---|---|
| `img` `width`, `height` | `width`, `height`, em px ou `%` |
| `table` `width`; `td`, `th` `width`; `col` `width` | `width`, em px ou `%` |
| `table` `align` | `center`: margens laterais `auto`; `left`, `right`: `float` |
| `td`, `th`, `tr`, `thead`, `tbody`, `tfoot` `align` | `text-align` |
| os mesmos, `valign` | `vertical-align` |
| `table` `border` | na tabela, borda de N px `outset`; em cada célula dela, 1 px `inset`; `0` não desenha nada |
| `table` `cellpadding`, `cellspacing` | `padding` das células; `border-spacing` da tabela |
| `p`, `div`, `h1` a `h6` `align` | `text-align` |
| `font` `size` | `font-size`: 1 a 7 são `x-small` a `xxx-large`; `+N` e `-N` somam a **3**, não ao tamanho do pai |

- **Comprimentos** (HTML, "rules for parsing dimension values"): dígitos, com casas ou não, e `%` opcional; o que vier
  depois é ignorado (`600px` vale 600). Vazio, negativo ou ilegível: sem efeito. Em `table`, `td` e `th`, `0` também.
- **`align`:** `left`, `right`, `center` e `justify`, sem diferença de maiúsculas. Em `div`, célula, linha e grupo,
  `middle` vale `center`. **`valign`:** `top`, `middle`, `bottom` e `baseline`.
- **`border`** (HTML §15.3.8): `border=""` ou ilegível vale 1 px. O estilo é obrigatório: sem ele, `_fixUp`
  (`value_computer.dart`) zera a largura. As células são só as da própria tabela, não as de uma aninhada. O Galley já
  pinta `outset` e `inset`, aproximados por uma linha.
- `tr` e grupos de linhas passam `align` e `valign` às células pela herança normal do CSS. O `width` do `colgroup` não é
  lido: a norma só cita o `col`, e não aparece no corpus.
- `align` em `div`, célula, linha e grupo alinha o texto, não os blocos de dentro. A norma pede os dois; fica como limite
  conhecido **(minha)**.

**`th` (HTML §15.3.8).** A folha padrão do Galley centraliza todo `th`. A norma só centraliza o `th` cujo **pai** tem o
`text-align` calculado no valor inicial (`start`); nos outros casos, ele herda.

- `<tr align="right"><th>` vai à direita. O mesmo vale para CSS: com `body { text-align: justify }` ou
  `table { text-align: left }`, o `th` deixa de ser centralizado.
- **Efeito além dos atributos:** muda o cabeçalho em até 10 livros e 12 capítulos do PG (39 células), a maioria por
  `text-align` no `body`. É o que os navegadores mostram.
- O teste usa o alinhamento da editora, antes da preferência do leitor **(minha)**: escolher "justificado" no app não
  pode descentralizar os cabeçalhos.

**Imagem.** Os dois atributos só valem se o livro não declara `width` nem `height` em CSS **(minha)**. Sem isso,
`<img width="600" height="800" style="width: 100%">` esticaria a imagem, como no navegador. Imagem maior que a página
já encolhe na proporção (`_imageContentSize`, `layout/domain/block_layout.dart:3156`). Imagem ilegível, sem `alt`
e com largura e altura definidas em px passa a reservar esse espaço, encolhido para caber, o que fecha a pendência do
SP5. Com `alt`, continua saindo o texto dele, como hoje: a caixa vazia esconderia a informação **(minha)**.

### O que muda nos livros

Medido no corpus público, com a cascata real da 0.2.5, numa página de 340 × 600:

| Atributo | Livros | Capítulos | Observação |
|---|---:|---:|---|
| `td align` | 46 | 77 | nenhuma das 7.234 células tem `text-align` próprio no CSS; em **43 livros e 69 capítulos** o alinhamento muda |
| `td valign` | 27 | 32 | nenhum coberto por CSS |
| `table border` | 65 | 191 | quase tudo `0`, que nada muda; `1` ou `3` sem borda no CSS da tabela em até 6 livros e 40 capítulos |
| `col width` | 8 | 17 | 111 de 115 em `%`: só tem efeito com a parte 4 |
| `th align` | 4 | 4 | muda em 1 livro; a regra nova do `th` muda até outros 10 |
| `tr valign` | 1 | 1 | |
| `img width`, `height` | 1 | 94 | 326 de 335 iguais ao tamanho do arquivo: mudam 9 |
| `td width`, `table width`, `table align`, `p align`, `font size` | 0 | 0 | lidos por coerência; livro antigo de fora do corpus usa |

- O ganho maior não é o `width`, e sim o **`align`**: colunas de números hoje à esquerda ou centralizadas passam à
  direita, como a editora fez.
- Nos 30 livros locais, nenhum usa esses atributos. São poucos e parecidos entre si.
- Mudar só `align` ou a regra do `th` não muda quebra de linha. `border`, `width` e `valign` podem mudar páginas.

### `cellpadding` e `cellspacing`

São os mais usados do corpus.

| Atributo | Livros | Capítulos | Com valor acima de zero |
|---|---:|---:|---|
| `cellpadding` | 66 | 163 | 64 livros, 110 capítulos |
| `cellspacing` | 60 | 154 | 20 livros, 28 capítulos |

- Entram no PR 9b (HTML §15.3.8). `cellpadding` vira `padding`, dos quatro lados, das células da própria tabela;
  `cellspacing` vira o `border-spacing` dela. O `0` também muda o aspecto: deixa a tabela mais junta. Só número em
  px, lido como inteiro não negativo; `%` é ignorado, desvio da norma, que leria `50%` como 50 **(minha)**.
- **Custo para o leitor:** mais tabelas mudam de aspecto e de páginas do que com todos os outros atributos juntos. Não
  medi em quantas o CSS do livro já define o espaço.

`bgcolor`, `font color`, `font face`, `hspace` e `vspace` ficam fora; não aparecem no corpus.

**Testes:** cada linha da tabela de conversão; CSS do livro vence por elemento, classe e `*`; valores inválidos,
`border=""`, `600px`; `border` com tabela aninhada; herança de `tr` e grupo; `th` com `tr align`, com `body` e `table`
alinhados por CSS, e com a preferência do leitor; `font size="+1"` dentro de letra grande; imagem com um e dois atributos, com CSS em um lado, maior que a página e
ilegível; `align` contra o alinhamento escolhido pelo leitor; capítulo sem atributos não cria nada.

## 4. `%` em célula e coluna

Hoje o `%` só vale com `table-layout: fixed`. No modo comum, `_bounds` (`layout/domain/table_layout.dart:1495`) pede
a largura sem base e o ignora.

**Regras** (CSS Tables 3, §3.8.2, §3.8.3 e §3.9; entre parênteses, quando a fonte é outra):

1. **`%` de cada coluna:** o maior entre as células de uma coluna só, a `<col>` e o `<colgroup>`. Conta o menor entre
   `width` e `max-width` em `%`.
2. **`colspan`:** depois, em ordem crescente de alcance, a célula reparte o que falta para o seu `%` entre as colunas
   cobertas que ainda não têm `%`, **na proporção da largura máxima** delas. Se todas têm máximo zero, por igual.
3. **Soma acima de 100:** vale da primeira coluna para a última, até completar 100; as seguintes ficam sem `%`, com o que
   sobrar. Em tabela da direita para a esquerda, a primeira é a da direita.
4. **Base do cálculo:** a largura da tabela menos a borda, o `padding` e os espaços entre células. O `%` é da coluna
   inteira, então já inclui o `padding` e a borda da célula, qualquer que seja o `box-sizing`.
5. **Largura de cada coluna com `%`:** o maior entre o seu `%` e o seu mínimo. As outras vão do mínimo ao máximo, como
   hoje.
6. **Não cabe tudo:** se há espaço para os mínimos, mas não para os `%`, cada coluna com `%` cresce a partir do mínimo, na
   proporção do que lhe falta até o seu `%`; as outras ficam no mínimo. Se nem os mínimos cabem, vale o caminho atual
   (`squeezed`), sem `%`.
7. **Sobra espaço:** vai para as colunas sem `%`, como hoje. **Se todas têm `%` e a soma não chega a 100, a sobra vai
   para elas na proporção dos `%`**.
8. **Tabela sem largura própria** (a norma é omissa; Chromium e Firefox fazem igual): a largura desejada é o maior
   entre a soma dos máximos, o máximo de cada coluna dividido pelo `%` dela, e a soma dos máximos das colunas sem `%`
   dividida pelo que falta para 100%. Com soma 100 e outra coluna com texto, a conta não tem limite. A tabela fica
   com a largura desejada, **no máximo a área disponível**.
9. **Dentro de outra tabela, de float ou de caixa que se ajusta ao conteúdo:** o crescimento da regra 8 **não** entra em
   `intrinsicWidths` (`:645`). Quem contém a tabela vê só a soma dos mínimos e a dos máximos; depois, a tabela aplica as
   regras no espaço que recebeu. É o que o Firefox faz; o Chromium soma o crescimento em parte dos casos. Assim uma
   tabela aninhada não pede largura sem fim **(minha: seguir o Firefox)**.

10. **`%` ao lado de largura em px** (acrescentada em 2026-12-24, como nos navegadores): numa tabela com `%`, a largura em
    px deixa de ser o mínimo da coluna, que passa a ser o do conteúdo. Primeiro crescem as colunas com `%`, depois as em
    px até a largura delas, por fim as outras. A sobra é das sem largura; sem elas, das em px. `50%` e `300px` em 340 px
    dão 170 e 170. Em tabela sem `%`, a largura em px continua sendo o mínimo.
11. **Conteúdo que pode sair da célula** (acrescentada em 2026-12-24; os navegadores não fazem): os `%` da tabela não
    contam se o conteúdo de alguma célula, dela ou das tabelas de dentro, tem largura que não acompanha a da célula:
    marcador, recuo ou margem negativa que passa do padding, ou largura em `%` que, somada à margem, ao padding e à
    borda, pode passar do espaço. Também a tabela de dentro com `table-layout: fixed` e largura em `%`: a mínima dela não
    conta o texto. Na dúvida, não contam: não cobrir a coluna vizinha vale mais que a proporção.

Tabela sem nenhum `%` segue o caminho atual, sem passada a mais.

**Alcance no PG:** 38 livros e 110 capítulos usam `%`, 8 livros só por atributo. A soma passa de 100 em 15 capítulos;
células de várias colunas com `%` aparecem em 5. Um protótipo em 340 px mudou ao menos 41 capítulos de 17 livros em
mais de 1 px, e 20 capítulos em mais de 20 px. É piso: ele não lia o atributo e deixava como estava o caso da regra 6.

**Risco:** em tela estreita, obedecer ao `%` pode apertar uma coluna que hoje respira. A regra 5 impede partir palavra,
não impede mais quebras.

**Portão antes do merge:** imagens de antes e depois dos 110 capítulos em 340 e 600 px. Nenhuma tabela pode passar a
ficar espremida. As dez maiores mudanças vão ao usuário.

**Depois do merge:** refazer a contagem dos alvos de toque duplo da spec irmã, que depende das larguras.

**Testes:** as onze regras, com os números conferidos à mão e em dois navegadores; `<col>` contra célula, com e sem largura na tabela, `border-spacing`, tabela aninhada,
direita para a esquerda, `fixed` sem mudança, layout inteiro igual ao fatiado, e o fuzz de conservação.

## Erros e semântica

Nenhuma exceção nova. Valor inválido é ignorado. Só a parte 1 muda o que o leitor de tela ouve; os contadores
passam a ser lidos como as aspas geradas.

## Medição

- `bench-pr`: no máximo +0,5% de instruções por caso; capítulo sem os recursos, nenhuma diferença além do ruído.
- Corpus público, antes e depois: páginas por capítulo iguais em todo capítulo que não usa os recursos. Diferença
  fora da lista esperada é defeito.
- Memória dos conjuntos de estilo no capítulo com mais atributos.

## Divisão em PRs

A numeração é a da spec irmã, que tem a ordem completa.

| PR | Conteúdo | Depende de |
|---|---|---|
| 1 | Conteúdo fora da tela | — |
| 8 | Contadores | — |
| 9a | Atributos de alinhamento e letra: `align`, `valign`, `font size`, e a regra do `th` | — |
| 9b | Atributos de borda e tamanho: `border`, `width`, `height`, `table align`, imagem ilegível; `cellpadding`, `cellspacing` | 9a (a camada na cascata) e 3 da irmã (mesmo arquivo) |
| 10 | `%` em célula e coluna | 9b (a `<col width>`) e 3 da irmã (mesmo arquivo) |

O 9a cria a camada e quase não mexe em larguras (só o `font size`, ausente do corpus); o 9b mexe. Os PRs 9a, 9b e 10 saem
na mesma versão, para o aspecto e o número de páginas mudarem uma vez só. Cada PR leva teste que
falha antes, regressão nos vizinhos, CHANGELOG, format, analyze e instruções.

## A critério do construtor

- A estrutura do estado dos contadores, sem recursão.
- Onde fica a conversão dos atributos, dentro de `style`, e como a regra do `th` vê o alinhamento do pai.
- Como a regra "a imagem não tem tamanho em CSS" é conferida na cascata.
- A ordem interna das passadas de largura, desde que as onze regras valham.
