# Issues do readlivra (#15–#19): decisões aprovadas

Data: 2026-12-10. Estado: **aprovado pelo usuário** (decisões comentadas nas issues e aprovadas depois da avaliação no readlivra). Implementação adiada; planos em `docs/superpowers/plans/2026-12-10-galley-issue-*.md`.

## Por quê

As issues #15 a #19 travam a migração do app readlivra para o Galley. Cada uma foi avaliada contra o código da `main` (8174123). As afirmações da issue foram conferidas, a nomenclatura ajustada ao padrão do pacote e o escopo cortado onde conflitava com "pacote leve e limpo" ou com decisões anteriores.

## Restrições globais

- **Um PR por issue.** A #18 tem dois: (1) âncoras e re-ancoragem; (2) interop Readium/Web Annotation.
- **Ordem:** #15 ∥ #17 → #18 (PR 1, depois PR 2) → #16 → #19. A #17, a #18 e a #16 tocam os mesmos arquivos, por isso vão em sequência.
- **Versão:** tudo sai na **0.2.0**. A #15 acrescenta valores a um enum público, o que quebra `switch` exaustivo nos apps.
- **Testes:**
  - todo defeito ou falha é provado com um teste que falha antes da correção;
  - os vizinhos do código mexido ganham testes de regressão.
- **Sem dependências novas.** Nenhum tipo público além dos listados aqui. `tool/api_surface` é atualizado em cada PR.
- **Documentação:** EN e pt-BR mudam no mesmo commit (`doc/en`, `doc/pt-BR`). Quando muda API pública, também `CHANGELOG.md`.
- **Pendências:** as de `docs/PENDENCIAS.md` ligadas a cada área entram no PR dela. As decisões de não fazer ficam registradas lá.
- **Gates:** os PRs que tocam layout, leitura ou container passam pelo bench-pr (`instructions` e `ab`).

## Decisões revertidas ou revistas

- **SP7 §8.4** ("relocalizar marcação que não confere fica com o app"): **revertida** pela #18. O motor passa a re-ancorar.
- **Spec de metadados, não-objetivo "chave de identidade":** **revista** pela #17. A impressão é identidade de conteúdo da edição. Ela não deduplica a estante e não é chave primária obrigatória.
- **SP6** (o pacote emite eventos e o app marca a atividade): **mantida**. Por isso a #19 vira uma receita no guia, sem API nova.

Os detalhes por issue estão abaixo, com o texto publicado nas issues. Em conflito, as respostas posteriores prevalecem sobre a decisão inicial.

## #15 — Sinais de atividade completos: fala (TTS) e teclado/atalhos em ReaderInteraction


Aceita, com ajustes. Sai na **0.2.0**, porque acrescentar valores a um enum quebra `switch` exaustivo em quem usa o pacote.

**API**
```dart
enum InteractionKind { tap, drag, scroll, accessibility, select, speech, key }

// GalleyController
void reportInteraction(InteractionKind kind);
```
- Cada `showSpoken` emite `ReaderInteraction(speech)`, mesmo sem virar a página. Se a página virar, a ordem é `ReaderInteraction(speech)` e depois `PageChanged(speech)`.
- A fala **não** cancela um toque em link ou nota que esteja pendente. Assim, com o TTS ligado, um toque em nota durante a leitura em voz alta continua funcionando.
- Teclado, botões de volume, controle remoto e pedal entram como `key`. Um botão na tela do app entra como `tap`.
- `reportInteraction` sem livro aberto ou depois de `dispose` não faz nada e não lança erro.

**Fora do escopo**
- **Origem "usuário" em `next`/`goTo` (item 3):** descartada. No app, `controller.reportInteraction(InteractionKind.key)` seguido de `controller.next()` resolve sem API nova. Isso também faz valer o que o comentário de `reader_session.dart` já dizia: uma virada pelo teclado cancela o link pendente.

**Entram junto**
- A pendência de `showSpoken` com `end` antes de `start`.
- Uma seção sobre enums no `stability.md`.
- Receitas no guia: teclado e botões, e TTS com detecção de ociosidade.

## #16 — Evento de posição salvável (assentada, com dedup) e snapshot serializável da leitura


Aceita, com ajustes.

**API**
```dart
final class PositionSettled extends ReaderEvent {
  PageChangeOrigin get origin;
  DocumentPosition get position;   // = value.resumePosition
  double get progress;
}

// ReaderState
DocumentPosition get resumePosition;
```
- `PositionSettled` sai quando a posição assenta: no fim da virada, no fim da rolagem (um fling longo gera um evento só) e depois dos saltos (`goTo`, sumário). Uma virada desfeita no meio do gesto não emite, e a mesma posição não sai duas vezes seguidas.
- **Correção que a issue não citava.** No paginado, `value.position` é o início da página e não o ponto em que o leitor parou. Quem grava esse valor vê a posição recuar um pouco a cada reabertura, ainda mais entre aparelhos. A posição certa para gravar passa a ser `value.resumePosition`, e é ela que o evento leva.
- A abertura (`open` com ou sem `at`) não emite `PositionSettled`. O `PageChanged(restore/program)` da abertura continua saindo, para não quebrar quem já o escuta.
- Repaginar em segundo plano (fonte, tamanho) não emite: a posição não muda, só o `progress`.

**Fora do escopo**
- **`ReadingSnapshot`/`snapshot()`:** sai. Repetiria o `controller.value` e congelaria num JSON campos que mudam com o layout (página, total). Para gravar ao ir para segundo plano, use `value.resumePosition` no `AppLifecycleState.paused`.
- **`progressIsStale` e reemitir quando o progresso muda:** sai pelo mesmo motivo.
- **Identidade da edição dentro do snapshot:** sai. O app grava a posição junto com a impressão da #17.

**Entram junto**
- `DocumentPosition.fromJson` passa a rejeitar `v: 1.0`.
- A comparação de página passa a considerar a geração, para um `next()` durante a repaginação não engolir o evento.
- O guia "reading-position" é reescrito com a receita nova.

## #17 — Identidade estável da edição do livro (impressão digital barata + Release Identifier)


Aceita, com uma API menor que a proposta: **sem a classe `EpubEdition`**, que repetiria dados que já estão nos metadados.

**API**
```dart
// EpubBook
String get contentFingerprint;        // calculada só quando lida

// EpubInfo (sai do readInfo e vai no JSON)
String? get contentFingerprint;       // null em JSON v1 gravado antes deste campo

// EpubMetadata
String? get releaseIdentifier;        // "<unique-identifier>@<dcterms:modified>", derivada como isbn/date
```
- **O que entra na impressão:** os bytes do OPF mais, para cada item do manifest, caminho resolvido + CRC-32 + tamanho descomprimido lidos do diretório central do zip (sem descomprimir; item ausente entra com marca de ausente), ordenados por caminho. Arquivos fora do manifest (`calibre_bookmarks.txt`, `.DS_Store`, entradas de diretório) ficam de fora sem lista de exclusões. Como o OPF entra, **editar só os metadados também muda a impressão**.
- **Hash:** FNV-1a de 64 bits, em hexadecimal. Custa cerca de 1% no `readInfo`; o SHA-1 custaria de 6 a 7%. O uso não é criptográfico e o pacote não roda na web.
- **JSON:** a chave fica opcional no `EpubInfo` e a versão `v` não sobe. `releaseIdentifier` fica fora do JSON e do `==`.

**Fora do escopo**
- **`open(book, from: snapshot)` e `reader.positionMismatch`:** saem. O app compara a impressão gravada com a do livro aberto antes de restaurar.

**Entra junto**
- Hoje as fontes embutidas de um livro são registradas no Flutter com um prefixo tirado do identificador do livro. Dois livros sem identificador, com o OPF no mesmo caminho, recebem o mesmo prefixo. O prefixo passa a vir da impressão. O PR inclui um teste que prova a colisão antes da correção.

### Resposta posterior (prevalece)

#### Correção do comentário anterior e resposta ao custo

Meu comentário de decisão estava errado neste ponto. A impressão **não lê os bytes dos itens e não descomprime nada.** É a sua alternativa (b):

- os bytes do OPF, que o `readInfo` já lê;
- mais, para cada item do manifest: o caminho resolvido, o **CRC-32** e o **tamanho descomprimido**, tirados do diretório central do zip, que também já é lido. Um item que falta no zip entra com uma marca de ausente.
- A lista vai ordenada por caminho e passa por FNV-1a de 64 bits.

O "~1%" foi medido assim, só com o hash sobre esses metadados (3 KB num manifest típico, 100 KB com uns 2 mil itens), sem inflate. O custo não cresce com o tamanho das imagens, só com o número de itens.

O PR vai trazer a medição do `readInfo` antes e depois em três livros reais: um pequeno, um médio e um grande com muitas imagens.

Anotado também que editar os metadados muda a impressão, e que o readlivra aceita isso porque passa pela re-ancoragem da #18.

Revisto em 2026-12-11: `galley-cf1` usa só metadados do zip (CRC-32 + tamanho do OPF e de cada item do manifesto, na ordem do manifesto), por custo; ver o PR.

## #18 — Âncoras por texto (TextQuote) e re-ancoragem de posições/marcações, com import/export de Locator Readium e Web Annotation


Aceita, com ajustes. Isso reverte uma decisão do spec do SP7 (§8.4), que dizia que relocalizar uma marcação que não confere ficava com o app. Com a API de hoje o app não consegue fazer isso direito: a busca não casa entre parágrafos, não filtra por capítulo e para em 1.000 resultados.

**API**
```dart
final class TextQuote { TextQuote(String exact, {String prefix = '', String suffix = ''}); }

final class TextAnchor {
  TextAnchor({required DocumentPosition start, required DocumentPosition end, required TextQuote quote,
              int? spineIndex, String? href, double? progression});
  // toJson / fromJson (JSON v1)
}

enum AnchorStatus { exact, relocated, ambiguous, notFound }

final class AnchorResolution { AnchorStatus status; DocumentPosition? start, end; }

// GalleyController
Future<TextAnchor> anchorBetween(DocumentPosition start, DocumentPosition end);
Future<AnchorResolution> resolveAnchor(TextAnchor anchor);
Stream<AnchorResolution> resolveAnchors(Iterable<TextAnchor> anchors);
```
- **`exact`:** as posições ainda conferem com o texto.
- **`relocated`:** a citação foi achada em outro lugar. Usa `spineIndex`/`href`/`progression` como dica e o prefixo e o sufixo para decidir entre candidatos.
- **`ambiguous`:** há mais de um candidato e o contexto não decide. Devolve o mais próximo da dica.
- **`notFound`:** nenhum candidato.
- **A citação casa entre parágrafos e sobre imagens em linha.** Hoje uma marcação assim nunca seria achada: a fronteira de parágrafo vira um separador na busca e o marcador de imagem fica no texto buscado.
- **Nomes:** `anchorBetween` acompanha `textBetween`. As dicas não levam o sufixo `Hint`. A API não tem `score` público.

**PRs**
1. Âncoras e re-ancoragem (o que trava a migração).
2. Logo depois, importação e exportação de Locator Readium e Web Annotation (`toReadiumLocator`/`fromReadiumLocator`, `toWebAnnotationTarget`/`fromWebAnnotationTarget`), marcadas `@experimental`, sem depender de `EpubBook`.

**Fora do escopo**
- **Casar uma citação longa pelo início e pelo fim, quando o meio foi editado:** vai para as pendências.

**Entram junto**
- A documentação de `Highlight`: início e fim no mesmo capítulo, `id` únicos.
- `textBetween` deixa de cortar texto sem avisar.
- `DocumentPosition.fromJson` passa a rejeitar `v: 1.0`.
- O guia de marcações troca o exemplo `stillMatches` pela re-ancoragem.

### Resposta posterior (prevalece)

#### Resposta aos pedidos da migração

#### 1. Âncora sem posições: entra, como API permanente
Faltou no meu comentário de decisão, mas `TextAnchor.fromQuote` já estava no desenho. O `fromReadiumLocator` também precisa dele.
```dart
TextAnchor.fromQuote(TextQuote quote, {int? spineIndex, String? href, double? progression});
```
Sem posições, o `resolveAnchor` pula a etapa `exact` e vai direto para a busca, que dá `relocated`, `ambiguous` ou `notFound`. Os dois critérios de aceite propostos entram como testes.

#### 2. Citação truncada: entra sem `length` no `TextQuote`, com uma primitiva genérica
- **Por que não no `TextQuote`:** ele é a forma Galley do `TextQuoteSelector` da W3C, em que `exact` é o texto inteiro. Com `length`, `exact` às vezes seria só um prefixo, a exportação para Web Annotation e Readium sairia errada, e o campo ficaria no JSON v1 para sempre por causa de uma migração que roda uma vez.
- **Por que não temporário:** API que entra para depois sair custa um ciclo de depreciação e uma versão que quebra os apps. Uma primitiva permanente e genérica custa menos.

**API nova**
```dart
// GalleyController
/// A posição [length] caracteres (UTF-16 do texto de leitura) depois de [start],
/// atravessando parágrafos e capítulos; para no fim do livro.
Future<DocumentPosition> positionAfter(DocumentPosition start, int length);
```
Ela também serve para estender uma seleção ou para o TTS.

**Fluxo da migração no readlivra**
```dart
final r = await controller.resolveAnchor(
    TextAnchor.fromQuote(TextQuote(trechoSemReticencias), spineIndex: capitulo));
if (r.start != null) {
  final end = await controller.positionAfter(r.start!, endOffset - startOffset);
  final anchor = await controller.anchorBetween(r.start!, end); // grava esta
}
```
Depois da migração todos os dados ficam no formato novo, com citação completa, e o app não chama mais esse caminho. Os marcadores precisam só do `fromQuote`, porque só o `start` interessa.

**Ressalva:** os offsets antigos foram contados no texto do readlivra. O texto de leitura do Galley tira hífens opcionais e espaços repetidos, então o fim pode sair alguns caracteres deslocado num trecho longo. Para destaque isso é aceitável; se não for, o app pode ajustar o fim até o limite da palavra.

**Critério de aceite ajustado:** `resolveAnchor(fromQuote(prefixo de 160 caracteres))` seguido de `positionAfter(start, 400)` devolve um `end` 400 caracteres depois do início, atravessando parágrafos. O JSON v1 do `TextAnchor` não ganha campo novo.

## #19 — Relógio de leitura ativa opt-in em entrypoint separado (package:galley/reading_clock.dart)


**Não entra como API do pacote. Vira uma receita no guia.**

O spec do SP6 já definiu a divisão de papéis: o pacote emite os eventos e o app marca a atividade da sessão. Um relógio dentro do pacote traria sete tipos públicos que congelam na 1.0, e um observador de ciclo de vida disputando com o do app. Tempo de ociosidade, carência e o que conta como leitura são decisões do app.

O que de fato faltava ao app vem pela **#15**:
- a fala gerando atividade, com `ReaderInteraction(speech)`;
- `controller.reportInteraction(...)` para teclado e botões.

Com isso, tudo que conta como leitura sai em `controller.events`: o tipo de cada interação e a origem de cada `PageChanged`.

**O PR (depois da #15)**
- Receita "tempo de leitura ativa" em `doc/en` e `doc/pt-BR`, com o snippet compilado nos testes. Ela cobre:
  - escutar `events` e contar o tempo desde a última atividade, com `Stopwatch` (relógio monotônico);
  - pausar depois de N segundos sem atividade, com N definido pelo app;
  - pausar no `AppLifecycleState.paused` e gravar a posição com `value.resumePosition` (#16).
- A decisão registrada em `docs/PENDENCIAS.md`.

Se o readlivra precisar mesmo de um utilitário no pacote, dá para reabrir. A versão mínima receberia o stream de eventos, sem registrar observador e sem tick periódico.

## #18: refinamento (`positionAfter`)

O pedido de `length` no `TextQuote` foi substituído pela primitiva genérica `GalleyController.positionAfter`. Ela é permanente e não temporária: uma API que entra num pacote publicado para depois sair custa um ciclo de depreciação e uma versão que quebra os apps. O JSON v1 do `TextAnchor` não ganha campo novo.

## Pontos a confirmar com o usuário antes de executar

Decisões que os planos tomaram onde o spec não fala. Cada uma é assumida no plano da issue e precisa de OK antes da execução.

- **#15 D1:** `reportInteraction` com o livro em `ReaderFailed` não emite nada, igual ao `showSpoken`.
- **#15 D4:** em `showSpoken` com `end` num capítulo anterior ao de `start`, a faixa não é desenhada, mas a chamada emite `speech` e segue `start`. Sem `assert`, que lançaria em debug num app de TTS.
- **#16:** `resumePosition` é `DocumentPosition?`, como `position`, porque sem livro aberto não há valor. Uma virada desfeita no meio do gesto devolve a âncora à última posição assentada.
- **#17:** a impressão custa cerca de +1% em `read-info-*` e `shelf-300*`, acima do limite de 0,5% do gate de instruções. O usuário precisa aceitar esse custo no PR, com o rótulo `perf-regression-accepted`. Conferir se o EPUB 3.3 ainda define o termo *Release Identifier*.
- **#18:**
  - **D1:** `AnchorResolution` ganha o campo `anchor`, para cada item do stream de `resolveAnchors` dizer a que âncora pertence.
  - **D2:** `anchorBetween` corta o fim no capítulo do início, como `Highlight` já faz, em vez de lançar erro.
  - **D5:** uma citação vazia lança `ArgumentError`.
  - **D6:** `positionAfter` não conta imagens nem a fronteira entre capítulos.
