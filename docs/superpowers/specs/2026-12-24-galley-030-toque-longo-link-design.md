# Toque longo em link na 0.3.0

Data: 2026-12-24. Estado: **escrito, espera a aprovação do usuário**. As decisões de base foram aprovadas em
2026-12-24. **(minha)** marca escolha do autor da spec que o usuário ainda não viu.

Spec irmã do toque duplo: `2026-12-23-galley-030-ampliar-imagem-tabela-design.md`. Nada aqui foi testado em aparelho
nem com leitor de tela real.

## Intenção

Quem lê segura um link para saber aonde ele leva antes de sair da página. Hoje o toque longo no link seleciona a
palavra e, com a seleção desligada, abre o link ao soltar. O Galley passa a avisar o app, que mostra o que quiser:
a nota, um menu para copiar ou abrir o endereço, um "ir para".

## Objetivos

- Toque longo em link emite um evento, se o app pedir.
- O evento diz o tipo do link, o texto, o trecho e a caixa na tela, para o app posicionar um balão ou menu.
- Quem não liga o recurso não sente nada: nem gesto, nem trabalho, nem memória.

## Não objetivos

- Prévia pronta do destino de um link comum. O evento entrega o destino; o conteúdo fica para depois da 0.3.0.
- Menu, balão ou vibração no pacote: são do app. O exemplo mostra uma versão simples.
- Botão direito do mouse.
- Mudar o toque longo fora de links.

## Decisões do usuário (2026-12-24)

1. Opcional, desligado por padrão.
2. Prévia de link comum fora da 0.3.0.

## Abordagens

| Ponto | Escolhida | Descartadas |
|---|---|---|
| Ligar | `longPressTargets`, vazio por padrão, como `doubleTapTargets` | Ligado por padrão: tira a seleção sobre links de todo app, mesmo do que ignora o evento |
| Entrega | Evento em `controller.events` | Callback no widget: foge do padrão dos links e notas, e a resposta do worker chega depois do gesto |
| Conjunto **(minha)** | Enum próprio, `LongPressTarget` | `ActivationTarget.link`: `doubleTapTargets: {link}` compilaria sem sentido |

## API pública

```dart
GalleyReader(longPressTargets: {LongPressTarget.link})
GalleyNoteView(longPressTargets: {LongPressTarget.link})
GalleyTableView(longPressTargets: {LongPressTarget.link})

enum LongPressTarget { link }

final class LinkLongPressed extends ReaderEvent {
  final ReaderLink link;
  final Rect anchorRect;
  final bool fromNote, fromTable;
}

sealed class ReaderLink { DocumentPosition get start, end; String get text; }
final class ExternalLink extends ReaderLink { final Uri uri; }
final class InternalLink extends ReaderLink { final DocumentPosition target; }
final class NoteLink extends ReaderLink { final ReaderNote note; }
```

- `anchorRect` usa as coordenadas do widget que recebeu o gesto. Em nota e tabela, a vista a calcula.
  `note.anchorRect` continua relativo ao `GalleyReader`; para posicionar, use o do evento.
- `text` é o texto do link ou, sem texto, os `alt` das imagens dele, como no leitor de tela. Pode ser vazio.
- `start` e `end` deixam o app oferecer "selecionar texto" com `controller.select`.
- O gesto vale quando o toque longo é reconhecido, com o dedo ainda na tela. Sai um `ReaderInteraction(tap)`, ou
  `accessibility` pelo leitor de tela, e depois o evento.
- Link externo sai na hora. Link interno espera o worker dizer se é nota, como no toque simples.
- Os tipos novos têm `==`, `hashCode` e `toString`, como os eventos atuais.
- O evento não navega nem abre nada.

## Comportamento

| Situação, com o alvo ligado | O que acontece |
|---|---|
| Dedo desce num link e segura | O link fica com o gesto; arrastar depois não seleciona, e soltar não abre |
| Dedo desce fora do link | Seleciona, como hoje |
| Já há seleção ativa | Seleciona, como hoje |
| Link em imagem ou tabela que são alvo de toque duplo | O link vence |
| `enableSelection: false` | O evento sai no link; fora dele, segurar e soltar continua valendo como toque |
| O dedo desce com a vista em movimento, ou para uma rolagem | Não toma o gesto: vale o comportamento de hoje |
| A vista se move, ou o link é outro, quando o toque longo vence | Não emite |
| Virada, salto ou repaginação antes da resposta, ou link fora da tela | Não emite |
| Nota ou tabela fechada, ou com outro conteúdo, antes da resposta | Não emite |
| Link sem destino no livro | Não toma o gesto: vale o comportamento de hoje |
| Leitor de tela | O link que tomaria o gesto ganha a ação de toque longo |
| Mouse | Botão principal segurado, igual ao dedo |

Para selecionar o texto de um link com o alvo ligado, o leitor começa por uma palavra vizinha e puxa a alça. O guia
diz isso.

## Partes

- **Gesto:** só entra na disputa quando o dedo desce num link válido. Sem o alvo, o reconhecedor não é criado.
  Ele fica por dentro do da seleção, que tem o mesmo prazo e perderia por isso; um teste fixa que segurar um link não
  seleciona.
- **Sessão:** acha o link com o que já serve ao toque simples, monta o trecho e a caixa e pergunta ao worker se é
  nota. A pergunta é a mesma; mudam o evento e a conferência na chegada: hoje `goTo`,
  `next()`, fala e troca de letra não cancelam a resposta. A caixa é a do momento do evento. O toque simples não muda.
- **Vistas de nota e tabela:** a base comum recebe o conjunto e emite com `fromNote` ou `fromTable`.
- **Semântica:** ação de toque longo no nó do link, só com o alvo ligado.

## O que muda para quem vem da 0.2

Nada muda sem ligar. `switch` exaustivo sobre `ReaderEvent` precisa de um caso novo, como já acontece com
`ImageActivated` e `TableActivated`; entra no guia de migração.

## Testes

- Cada linha da tabela de comportamento, em páginas, rolagem, nota e tabela, com dedo e mouse.
- Com o conjunto vazio, os testes atuais de seleção e de toque passam sem mudança.
- Nota, link interno e externo com texto, trecho e caixa certos, inclusive link quebrado em duas linhas e da direita
  para a esquerda.
- Página que muda entre o gesto e a resposta: nenhum evento.
- Semântica com e sem o alvo.
- Instruções dentro do limite de +0,5%, com meta de +0,3%.

## Entrega

Um PR. Inclui o exemplo, os guias em português e inglês e a linha do CHANGELOG. Mudam
junto a dartdoc de `GalleyTableView`, que hoje deixa os outros gestos para o app, e a lista de enums que podem crescer
na página de estabilidade. Independe da spec do alinhamento.
