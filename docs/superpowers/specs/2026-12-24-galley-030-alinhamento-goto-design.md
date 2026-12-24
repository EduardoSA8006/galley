# Onde o trecho aparece depois do `goTo` (#88)

Data: 2026-12-24. Estado: **aprovado pelo usuário em 2026-12-24**. **(minha)** marca escolha do autor
da spec.

Parte da rolagem progressiva completa. Nada aqui foi testado em aparelho.

## Intenção

Na rolagem, ir para um destaque, uma citação ou um resultado de busca cola o trecho no topo da tela, sem nenhuma
linha antes. O leitor precisa rolar para se situar. O app passa a dizer a que altura o trecho deve ficar.

## Objetivos

- O app escolhe a altura do alvo em cada salto; o padrão continua no topo.
- O lugar salvo depois de um salto é o trecho pedido, até o leitor se mexer.
- Um salto continua sem quadro em branco e emite um só `PageChanged`. Exceção: com o alvo num último capítulo mais
  curto que a tela, ou ao lado de um ainda estimado, pode sair um segundo quando o vizinho fica pronto e o topo muda.

## Não objetivos

- Padrão único para o leitor inteiro: sumário quer o topo e destaque quer contexto.
- Marcar o destino por um instante: o app já pode usar as decorações.
- Mudar o modo de páginas ou o lado a lado, que ignoram o alinhamento.
- Conhecer as barras do app. A um terço da tela, o alvo costuma escapar delas.

## Decisões do usuário (2026-12-24)

1. `alignment` por chamada.
2. O lugar salvo é o trecho de destino, não o topo da tela.
3. O defeito do fim do livro é corrigido antes, em PR próprio.

## Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Forma | Número de 0 a 1, o vocabulário do Flutter | Margem em px: o contexto não acompanha a tela. Enum: outro valor vira API nova |
| Lugar salvo | O alvo | O topo visível: o livro reabriria antes do destaque, e trocar a letra afastaria o alvo |

## API pública

```dart
goTo(DocumentPosition position, {double alignment = 0})
showSearchHit(SearchHit hit, {double alignment = 0})
```

`0` é o topo, `0.5` o meio e `1` a base da área visível, já descontada a área segura. Valor fora da faixa é
limitado, e `NaN` vale `0` **(minha)**. O bloco mostra só o parâmetro novo; o resto da assinatura não muda.

## PR 1: guardar o alvo

**Defeito.** Na rolagem, `goTo` no último parágrafo do livro não consegue levá-lo ao topo, porque o livro acaba. O
lugar salvo vira então o topo visível, e saem dois `PageChanged`. A documentação já promete "a posição pedida até o
leitor se mexer".

**Conserto.** Hoje uma variável só é o destino do salto, o lugar salvo e a base da repaginação, e o topo visível
escreve por cima dela. A sessão passa a guardar o alvo separado do topo.

| Dado | Depois do salto | Depois que o leitor se mexe |
|---|---|---|
| `resumePosition`, `PositionSettled` | O alvo | O topo visível |
| `position` | O topo visível | O topo visível |
| Base ao trocar letra, margem ou modo, ou girar | O alvo | O topo visível |

**Quando o alvo é solto.** Quando a rolagem do leitor muda o deslocamento (arraste e a inércia dele, roda, tecla,
alça da seleção, ação do leitor de tela), quando ele vira a página, ou quando outro salto o substitui. Encostar no fim
do livro ou tocar sem mover não solta. Correção automática da rolagem, repaginação, resultado de busca e frase falada
já à vista também não. O sinal é o movimento, não a origem do evento, que é herdada do último gesto. Virada desfeita
continua a devolver o lugar assentado. Abrir o livro num lugar salvo conta como salto.

**Repaginar guarda a sua base como alvo**, no topo se não havia outro. Assim o lugar salvo não muda sem o leitor se
mexer. Hoje, girar no fim do livro para uma tela mais alta o muda e emite um `PageChanged`; isto fecha essa pendência.

**Salto durante um arremesso.** Hoje o salto pousa, mas a inércia segue dali e o alvo se perde sem ninguém tocar na
tela. Um salto pedido pelo app para a inércia antes de pousar; um dedo arrastando continua a vencer.
Confirmado pelo usuário.

**Para construir:**

- A vista descobre o salto comparando a âncora com o topo informado. Com os dois separados, saltaria sem parar: o
  salto passa a ser armado por um contador de pedidos atendidos, que sobe também quando o alvo já está na tela. Soltar
  é um aviso próprio à sessão, mesmo com o topo na mesma linha.
- A sessão e a vista acham a linha do alvo de dois jeitos. Passa a ser uma função comum, como já é a conta do pouso.
  Só assim sai um `PageChanged` só, com a página e a `position` do topo visível no pouso, inclusive em `next()` no fim
  do livro.

## PR 2: `alignment`

**Conta.** Topo da tela = topo da linha − recuo de cima − `alignment` × (altura visível − altura da linha). Ela já
mora num lugar só (`scrollLanding`), usado pela vista e pela sessão; as duas continuam a usar a mesma.

O modo de páginas não usa o alinhamento, mas o guarda com o alvo: ao trocar para a rolagem, ele vale.

**Ao repaginar**, o alvo volta à mesma altura enquanto não for solto. **Ao reabrir o livro**, ele vai ao topo, a
menos que o app chame `goTo` com alinhamento: a altura não faz parte da posição salva **(minha)**.

| Caso | O que acontece |
|---|---|
| Começo do capítulo do alvo | Não sobe além do topo dele: o capítulo anterior pode ainda não estar montado |
| Fim do livro | O alvo fica mais baixo que o pedido |
| Linha ou imagem mais alta que a tela | Topo |
| Destaque longo | Alinha a primeira linha |
| Alvo já na tela | `goTo` alinha e espera as faixas que entram; `showSearchHit` não rola, como hoje |
| Mesmo alvo com outro alinhamento | Rola de novo |
| Capítulo com aviso de erro | Topo |
| Fala, sumário | Topo, como hoje |

A espera pelas faixas usa a mesma conta do salto; senão, o que entra acima do alvo apareceria em branco.

## O que muda para quem vem da 0.2

- Quem chama os métodos: nada.
- Quem implementa ou estende `GalleyController`, como um falso de teste: precisa do parâmetro novo. Entra no guia de
  migração.
- Perto do fim do livro, `resumePosition` passa a ser o trecho pedido. Entra no CHANGELOG como correção.

## Testes

- **PR 1:** primeiro o teste que falha, `goTo` no último parágrafo (lugar salvo e um só `PageChanged`). Depois, cada
  forma de soltar e de não soltar o alvo, salto durante arremesso, giro no fim do livro, e ida e volta de letra, margem, giro e modo.
- **PR 2:** 0, 1/3, 1/2 e 1, com e sem área segura; cada linha da tabela de casos; nenhum quadro em branco no salto,
  com o alvo longe, perto e já na tela; mesma altura depois de repaginar.
- Com o padrão, os testes atuais de salto passam sem mudança, fora os que fixavam o defeito.
- Instruções dentro do limite de +0,5%, com meta de +0,3%.

## Entrega

Dois PRs, nesta ordem, depois da última parte da rolagem. O segundo leva o exemplo (destaques e busca a um terço),
os guias em português e inglês e o CHANGELOG. A issue #88 fecha com ele.
