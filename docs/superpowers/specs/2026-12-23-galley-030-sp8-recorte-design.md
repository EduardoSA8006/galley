# SP8 na 0.3.0: conteúdo fora da tela, contadores e larguras de tabela

Data: 2026-12-23. Estado: **recorte aprovado pelo usuário em 2026-12-22 e decisões de base em 2026-12-23**; o
desenho completo, aqui, ainda espera a aprovação dele. Nenhum código antes disso.

Base: `origin/main` em 5b8187b5 (0.2.5). Linhas citadas dessa revisão, relativas a `lib/src/features/`.
"Corpus público" são 20 livros variados e 300 do Project Gutenberg (PG). **(minha)** marca escolha do autor da spec
que o usuário ainda não viu.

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
7. Ler o atributo `width`, junto dos demais atributos de apresentação já previstos em `docs/PENDENCIAS.md`.

## Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Fora da tela | `display: none` no cálculo do estilo | Invisível, mas lido: a busca e a fala saltariam para algo que não se vê |
| Contadores | Estado com escopo, no `restyle` | Mapa global por nome: dá número errado no livro medido |
| `%` | Uma passada a mais ao resolver as larguras | Tratar como px antes: a largura da tabela ainda não é conhecida |
| Atributos | Declarações entre a folha padrão e as do livro | Seletores de atributo na folha padrão: não calculam valor. Ler no layout: venceria o CSS |

## 1. Conteúdo fora da tela

**Regra:** elemento com `position: absolute` e `left` ou `top` calculado em −900 px ou menos tem `display: none`
**(o limiar é meu)**.

- Pega `-999em`, `-999px` e `-9999px`; não pega `-2em`.
- É fixo em px, sem relação com a tela: girar o aparelho não pode fazer texto sumir.
- Entra em `style/domain/value_computer.dart:220`, onde `position` já muda `float` e `display`. Caixas, texto de
  leitura, links, busca, fala e semântica seguem sem outra mudança.

**Efeitos medidos:**

- Âncora no elemento escondido vai ao primeiro texto visível depois dele, na mesma página.
- Posições salvas continuam válidas: os nós do documento não mudam.
- Destaque salvo no trecho deixa de aparecer.

**Perda aceita:** o leitor de tela deixa de ouvir o título de colofão e da página de imprint. O nome da seção continua
no sumário. Fica registrada em `docs/PENDENCIAS.md`.

**Capítulo só com conteúdo escondido:** igual a um capítulo sem conteúdo visível hoje.

**Testes:** as três formas acima, `top`, `-2em` visível, −899 e −900 px, `absolute` por `style=`, `relative` com o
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
- `display: none` não conta. `::before` e `::after` contam, na ordem do documento.
- Contador que não existe vale 0. Cada arquivo começa do zero.
- **Estilos:** os que o marcador de lista já faz (decimal, alfabético, romano, símbolos). O número puro, sem o ponto
  final, sai de `listMarker` (`layout/domain/box_builder.dart:1635`) para a camada de estilo. Estilo desconhecido
  vira decimal.
- `counter(list-item)`: fora. O marcador de lista tem contagem própria (`box_builder.dart:1170`). Continua gerando
  texto vazio, como hoje.
- O texto gerado segue o tratamento das aspas geradas (`content: open-quote`) em leitura, busca e posição.

**Custo para quem não usa:** nenhum. A folha padrão põe `counter-reset` em toda lista, então o gatilho é existir algum
`content` com `counter`, conferido uma vez nos conjuntos de estilo do capítulo.

**Limites:** número grande não pode estourar (saturar em 32 bits); muitos níveis de `counters()` não podem gerar
texto sem fim: corta em 1.000 caracteres **(minha)**.

**Testes:** o caso do livro (com texto inventado); listas aninhadas; `reset` no pai, no irmão e no próprio elemento;
`display: none`; pseudo-elementos; valores negativos e fora da faixa do romano; duas listas seguidas; reestilização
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
| `img` `width`, `height` | `width`, `height` |
| `table` `width`; `td`, `th` `width`; `col`, `colgroup` `width` | `width`, em px ou `%` |
| `table` `align` | `center`: margens laterais `auto`; `left`, `right`: `float` |
| `td`, `th`, `tr`, `thead`, `tbody`, `tfoot` `align` | `text-align` |
| os mesmos, `valign` | `vertical-align` |
| `table` `border` | borda da tabela com N px e, com N > 0, borda de 1 px nas células |
| `p`, `div`, `h1` a `h6` `align` | `text-align` |
| `font` `size` | `font-size`: 1 a 7, e relativos com `+` e `-` |

- **Valores:** número com ou sem casas, `px` opcional, `%` onde a tabela permite. Vazio, negativo ou ilegível: o
  atributo é ignorado, sem diagnóstico. `width="0"` em tabela e célula também. `align` e `valign` sem diferença de
  maiúsculas.
- `tr` e grupos de linhas passam o valor às células pela herança normal do CSS; o `th` continua centralizado, como no
  navegador. `colgroup` passa o `width` às colunas que não têm o próprio.
- `div align="center"` centraliza o texto, não os blocos de dentro. O navegador centraliza os dois; fica como
  limite conhecido **(minha)**.

**Imagem.** Os dois atributos só valem se o livro não declara `width` nem `height` em CSS **(minha)**. Sem isso,
`<img width="600" height="800" style="width: 100%">` esticaria a imagem, como no navegador. Imagem maior que a página
já encolhe na proporção (`_imageContentSize`, `layout/domain/block_layout.dart:3156`). Imagem ilegível com os dois
atributos passa a reservar o espaço, o que fecha a pendência do SP5.

### O que muda nos livros

Medido no corpus público, com a cascata real da 0.2.5, numa página de 340 × 600:

| Atributo | Livros | Capítulos | Observação |
|---|---:|---:|---|
| `td align` | 46 | 77 | nenhuma das 7.234 células tem `text-align` próprio no CSS; em **43 livros e 69 capítulos** o alinhamento muda |
| `td valign` | 27 | 32 | nenhum coberto por CSS |
| `table border` | 65 | 191 | quase tudo `0`, que nada muda; `1` ou `3` sem borda no CSS da tabela em até 6 livros e 40 capítulos |
| `col width` | 8 | 17 | 111 de 115 em `%`: só tem efeito com a parte 4 |
| `th align` | 4 | 4 | muda em 1 livro |
| `tr valign` | 1 | 1 | |
| `img width`, `height` | 1 | 94 | 326 de 335 iguais ao tamanho do arquivo: mudam 9 |
| `td width`, `table width`, `table align`, `p align`, `font size` | 0 | 0 | lidos por coerência; livro antigo de fora do corpus usa |

- O ganho maior não é o `width`, e sim o **`align`**: colunas de números hoje à esquerda ou centralizadas passam à
  direita, como a editora fez.
- Nos 30 livros locais, nenhum usa esses atributos. São poucos e parecidos entre si.
- Mudar só `align` não muda quebra de linha. `border`, `width` e `valign` podem mudar páginas.

### Fora da lista aprovada: `cellpadding` e `cellspacing`

São os mais usados do corpus: **66 livros e 163 capítulos** com `cellpadding`, 60 e 154 com `cellspacing`. Não estavam
na lista prevista, então **não entram sem o usuário aprovar**. Recomendo incluir no mesmo PR: a camada já existe, e
sem eles a tabela fica com as colunas mais juntas do que a editora fez. Não medi quantas células já têm
`padding` no CSS. `bgcolor`, `font color`, `font face`, `hspace` e `vspace` ficam fora; não aparecem no corpus.

**Testes:** cada linha da tabela de conversão; CSS do livro vence por elemento, classe e `*`; valores inválidos;
herança de `tr`, grupo e `colgroup`; imagem com um e dois atributos, com CSS em um lado, maior que a página e
ilegível; `align` contra o alinhamento escolhido pelo leitor; capítulo sem atributos não cria nada.

## 4. `%` em célula e coluna

Hoje o `%` só vale com `table-layout: fixed`. No modo comum, `_bounds` (`layout/domain/table_layout.dart:1495`) pede
a largura sem base e o ignora.

**Regras:**

1. Cada coluna fica com o maior `%` entre a `<col>` e as células de uma coluna só.
2. Célula que cobre várias colunas reparte o que falta entre as cobertas que não têm `%`.
3. Soma acima de 100: vale da esquerda para a direita, até completar 100. As seguintes ficam só com o mínimo.
4. `resolveWidths` (`:691`) dá a cada coluna o seu `%` da largura da tabela, **nunca menos que o mínimo dela**. O
   resto vai para as colunas sem `%`, como hoje.
5. Se os `%` e os mínimos não cabem juntos, os mínimos vencem e o excesso sai das colunas com `%`, na proporção.
6. Tabela sem largura própria cresce até satisfazer os `%`, no máximo até a área.

Tabela sem nenhum `%` segue o caminho atual, sem passada a mais.

**Alcance no PG:** 38 livros e 110 capítulos usam `%`, 8 livros só por atributo. A soma passa de 100 em 15 capítulos;
células de várias colunas com `%` aparecem em 5. Um protótipo em 340 px mudou ao menos 41 capítulos de 17 livros em
mais de 1 px, e 20 capítulos em mais de 20 px. É piso: ele não lia o atributo e deixava como estava o caso da regra 5.

**Risco:** em tela estreita, obedecer ao `%` pode apertar uma coluna que hoje respira. A regra 4 impede partir palavra,
não impede mais quebras.

**Portão antes do merge:** imagens de antes e depois dos 110 capítulos em 340 e 600 px. Nenhuma tabela pode passar a
ficar espremida. As dez maiores mudanças vão ao usuário.

**Testes:** as seis regras, `<col>` contra célula, com e sem largura na tabela, `border-spacing`, tabela aninhada,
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
| 9 | Atributos de apresentação | — |
| 10 | `%` em célula e coluna | 9 (a `<col width>`) e 3 da irmã (mesmo arquivo) |

Os PRs 9 e 10 saem na mesma versão, para o aspecto e o número de páginas mudarem uma vez só. Cada PR leva teste que
falha antes, regressão nos vizinhos, CHANGELOG, format, analyze e instruções.

## A critério do construtor

- A estrutura do estado dos contadores, sem recursão.
- Onde fica a conversão dos atributos, dentro de `style`, e como o `colgroup` passa o `width` adiante.
- Como a regra "a imagem não tem tamanho em CSS" é conferida na cascata.
- A ordem interna das passadas de largura, desde que as seis regras valham.
