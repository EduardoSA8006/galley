# Galley — Subprojeto 7: Recursos de leitura

- **Data:** 2026-12-02
- **Status:** rascunho para aprovação
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md` (§2 meta 4, §6, §7 etapa 5, §8 item 7)
- **Depende de:** SP1 a SP6, mergeados (SP6: PR #9, `e427fee`).
- **Entregas:** 7a (base de texto, seleção, marcações, notas) e 7b (busca e TTS), cada uma com plano e PR próprios (§9).

Legenda das decisões: **[U]** decisão do usuário; **[C]** proposta do coordenador apresentada ao usuário, sem objeção; **[A]** chamada do autor deste spec, com o motivo, para revisão (lista na §12).

## 1. Intenção e porquê

O SP6 entregou um leitor de texto corrido. Falta o que o leitor de um app de verdade faz além de mostrar páginas: selecionar e copiar, destacar, abrir notas de rodapé, buscar no livro e ler em voz alta. O primeiro cliente é o **readlivra**, que vai ser quase refeito e migrar para o Galley depois do SP7; hoje ele tem seleção por bloco (`SelectionArea`) e destaques em 4 cores, e não tem links, notas, busca nem TTS (SP6 §2). **[U]** O SP7 cobre os cinco recursos do spec de arquitetura (§2 meta 4, §8 item 7): "seria interessante ter tudo".

O Galley entrega o **mecanismo**; menus, barra de busca, painéis e o contêiner do popup são do app **[U]** (não-meta do pai §3).

## 2. Metas

1. **Base de texto correta:** mapeamento posição ↔ texto exato com bidi/RTL, `text-transform` que muda o tamanho (`ß` → `SS`), U+00AD do livro × inserido, `<br>` e intervalos que atravessam páginas; um modelo do **texto em ordem de leitura** por capítulo que liga cada caractere a um `DocumentPosition`.
2. **Seleção** com long-press, alças arrastáveis e travessia de páginas dentro do capítulo, nas duas vistas; o app recebe texto, par de posições e retângulo âncora.
3. **Marcações:** o app passa a lista; o Galley desenha (fundo ou sublinhado) e avisa o toque.
4. **Notas de rodapé:** detectar a chamada (semântica e heurística), extrair a nota sem marcador nem "↩" e desenhá-la com a formatação do livro numa largura dada pelo app; tirar do fluxo as notas de rodapé semânticas com chamada; o resto dos links internos vira aviso ao app.
5. **Busca** no livro inteiro em segundo plano, incremental, cancelável, sem caixa nem acento por padrão.
6. **TTS:** frases em ordem de leitura a partir de uma posição, com a posição de cada uma; destaque da frase falada e páginas que acompanham.
7. **O toque que para um fling não dispara `onTap`** (pendência do SP6 "atacar no começo do SP7").
8. Benchmarks novos com gate (busca, texto de leitura, notas) e informativos (seleção, abertura de nota).

## 3. Não-metas

- **UI:** menu de seleção, barra e lista de busca, painel de marcações, balão/bottom sheet da nota, controles de TTS **[U]**.
- **CFI** e conversor `DocumentPosition` ↔ CFI **[U]** (decisão anterior; PENDENCIAS "Geometria e ganchos do SP7").
- **Persistência** de marcações e da busca: o app salva **[U]**.
- **Síntese de voz:** fica com o app (`flutter_tts` etc.); o Galley não ganha dependência **[C]**.
- Seleção dentro do popup de nota e anotação de texto livre na marcação (a nota do usuário é dado do app, ligado pelo `id`) **[A]**: o readlivra não usa; entra se a migração pedir.
- Seleção e marcações por leitor de tela (ver §8.7).
- Texto vertical, layout fixo (SP8).

## 4. Anti-metas

- Um widget por linha ou por trecho para seleção ou destaque (o problema do flutter_html).
- Repaginar ou regravar o `Picture` da página para desenhar seleção, destaque, resultado de busca ou frase falada.
- Busca ou montagem de texto pesada no isolate raiz; travar a virada de página enquanto a busca roda.
- Mapeamento posição ↔ texto "quase certo": um caractere a menos depois de um U+00AD do livro é o tipo de erro que estraga destaques salvos.
- Notas que somem do livro sem aviso, ou link interno que salta sozinho sem o app decidir.
- Dependência nova (ICU, normalização Unicode, segmentador de frases).

## 5. Restrições

- Dart puro no núcleo; `dart:ui` só no raiz (pai §7); feature-first + core + shared + MVVM; sem Riverpod no pacote.
- API pública só por `lib/galley.dart`, guardada pelo `tool/api_surface/test/public_surface_test.dart`; `test/architecture/layering_test.dart` vale para a feature nova.
- Desempenho: gates `instructions` (> 0,5%) e `ab` (≥ 5%) contra a `main`; orçamento de ~4 ms por fatia do agendador; nada pesado no raiz.
- Escritas da 1.0: latino, cirílico, grego, CJK horizontal, RTL/bidi; seleção bidi-ciente desde o início (pai §7).
- Acessibilidade do SP6 (rótulo por página, nós de imagem, ações de virar) não pode piorar.
- O worker é um isolate por livro que atende **um pedido de cada vez**, por prioridade `target` > `prefetch` > `background` (`ChapterSource`).
- O job `size` já está vermelho (+2,44 MiB); o SP7 mede o que acrescenta e não piora sem registrar.

## 6. Abordagens consideradas

Discutidas na conversa; **[U] escolhida a 2**.

| Abordagem | Troca | Decisão |
|---|---|---|
| 1. Um SP, um plano, um PR | um contexto só; PR enorme (cinco recursos + correções de base), revisão difícil, nada utilizável até o fim | descartada |
| **2. Um spec, duas entregas (7a + 7b)** | um desenho coerente para o modelo de texto, que serve aos cinco recursos; dois planos e dois PRs revisáveis; o readlivra pode começar a ensaiar a migração com 7a | **escolhida** |
| 3. Base de texto primeiro (um SP só para ela), recursos depois | base isolada e testada; mas a base sem cliente tende a errar a forma (o que a seleção, a busca e o TTS pedem só aparece com eles), e são três ciclos de spec | descartada |

A publicação da 0.x espera 7a **e** 7b **[U]** (PENDENCIAS, "Plano de publicação").

## 7. Como funciona hoje (o que o SP7 toca)

- **Posição:** `DocumentPosition(spine, nó em pré-ordem, deslocamento UTF-16)`, elementos com deslocamento 0; `pathOf` dá o caminho por índices.
- **Layout → página:** cada linha emite `PositionSpan` (`_lineSpans` em `block_layout.dart`) por trecho contíguo do nó, a partir do `SourceMap` do parágrafo, que sabe exatamente o que vem do documento (`fromDocument`), o que é expansão de `text-transform` (trecho "fixo") e o fim de um elemento (`sourceEndAt`). Mas a página **só guarda** o `MeasuredParagraph` e o `textStart`: o `SourceMap` fica para trás.
- **Geometria (`page_geometry.dart`):** `positionAtPoint` e `rectsForRange` reconstroem o mapeamento pelo texto do parágrafo, tratando todo U+00AD/U+FFFC como inserido (`isInsertedText`). Daí vêm os erros listados em PENDENCIAS: U+00AD do livro, `ß` → `SS`, `(br, 1)`, ordem visual = lógica.
- **Sessão:** `ReaderSession.setViewGeometry` recebe as páginas na tela e seus retângulos; `positionAt`/`rectsFor` do controller percorrem essas páginas e chamam `pageGeometryOf` sem cache.
- **Pintura:** `RenderGalleyPage` pinta camadas `aboveText: false`, depois o `Picture`, depois `aboveText: true`. O `Picture` (`paintPage`) começa **pintando o fundo da página**, então uma camada "por baixo do texto" fica escondida: o gancho do SP6 não funciona como prometido.
- **Gestos:** a paginada tem um `GestureDetector` opaco com `onTapUp` e arraste horizontal; a rolagem tem um `GestureDetector` translúcido em volta do `Scrollable` com `onTapUp` — por isso o toque que para um fling vira `onTap`.
- **Worker:** `ChapterSource` entrega `ChapterInput` (documento, estilo, caixas, resumo, paleta). Na abertura, `stats()` já percorre o livro inteiro com cascata (estimativa do total). `nodeOfId` resolve âncoras.
- **Documento:** `DocumentTree.epubTypesOf`, `attribute`, `elementById`; nada de links no layout nem no leitor.

## 8. Desenho

### 8.1 Feature nova e onde mora cada parte

`lib/src/features/reading/` **[A]** (os recursos são de leitura, não de render; o `reader` continua dono de widgets, controller e sessão):
- `domain/`: `ReadingText` e o construtor (Dart puro), tabela de links e detector de notas, normalização de busca, buscador, segmentador de frases.
- `data/`: tabelas geradas (dobra de caixa e diacríticos), pedidos novos do worker.
- `presentation/`: estado de seleção e de marcas (view models), camada interna de marcas, alças, `GalleyNoteView`.

### 8.2 Base de texto (7a)

**a) Geometria exata pelo `SourceMap`.** A página passa a guardar, para cada parágrafo medido, o `SourceMap` dele (internamente, paralelo a `PageContent.paragraphs`; o `_LayoutSpan` já leva o parágrafo). `positionAtPoint`, `rectsForRange` e a semântica (`page_semantics.dart`) trocam `isInsertedText`/`nodeOffsetForTextOffset`/`textOffsetForNodeOffset` pelas consultas do mapa (`fromDocument`, `nodeOffsetAt`, `offsetOf`, `sourceEndAt`). Isso resolve:
- **U+00AD do livro** (`hyphens: manual`): o mapa distingue o inserido (ignorado) do original (vem do documento).
- **`ß` → `SS`**: os dois caracteres do trecho fixo valem a mesma posição do nó; ponto no meio da expansão cai no início dela, e o fim do intervalo é o `sourceEndAt` (depois do `ß`). Um intervalo nunca corta uma expansão ao meio.
- **`<br>`**: regra única **[A]** — posição dentro de um elemento é sempre `(elemento, 0)`; o ponto depois de um `br` é o primeiro ponto visível seguinte (`sourceEndAt` passa a tratar o `br` como os outros elementos: fim = nó depois da subárvore). Assim `(br, 1)` deixa de existir.
- O custo de memória (os mapas são arranjos tipados por parágrafo) entra no `memory_counter_test`.

**b) Bidi.** `offsetAt` e `boxesFor` do medidor real já são bidi-cientes (`getPositionForOffset`/`getBoxesForRange`); o erro está no agrupamento por `textStart`, que supõe ordem visual = lógica. O agrupamento da linha passa a escolher o trecho pelo **deslocamento lógico** devolvido pelo `offsetAt` (busca no mapa), nunca pela posição horizontal do trecho. O `FakeTextMeasurer` ganha um modo bidi mínimo (runs RTL espelhados) para testes sem `dart:ui`; os testes de verdade usam o medidor real em `flutter_test`.

**c) Intervalo em várias páginas do mesmo capítulo.** **[U]** Seleção, marcações, `textBetween` e o índice de marcações são **por capítulo** (item do spine), padrão Kindle/Apple Books: um intervalo nunca atravessa capítulos. `rectsFor` já percorre as páginas na tela; passa a ter teste no lado a lado (metade em cada página, que o SP6 já pareia por capítulo) e na rolagem (faixas consecutivas do mesmo capítulo). Um intervalo vindo do app com `start` e `end` em itens diferentes é cortado no fim do capítulo de `start`, com `reading.positionOutOfText`; em `textBetween`, é `ArgumentError` (erro de programação). `ReaderSession` guarda a `PageGeometry` por `PageKey` (cache invalidado com a página), limpa a geometria quando a vista sai da árvore e expõe as páginas visíveis com o intervalo `[início, fim)` de cada uma (fim = início da página seguinte no `PageIndex`).

**d) Fundo fora do `Picture`.** O `Picture` deixa de pintar o fundo da página; `RenderGalleyPage` (e o sliver da rolagem) pintam fundo → camadas de baixo → `Picture` → camadas de cima. Sem isso não há destaque por baixo do texto. Fundos de caixa (`BoxDecorationItem`) continuam no `Picture` e cobrem um destaque por baixo deles (caso raro: texto em caixa sombreada); registrado em PENDENCIAS.

**e) Texto em ordem de leitura (`ReadingText`).** Um por capítulo, montado **no worker** a partir do documento e do estilo calculado (Dart puro), e entregue junto com o `ChapterInput` **[A]** (a cascata já está pronta ali; copiar o texto custa ~0,01 ms pela medição do SP6):
- `text`: os nós de texto visíveis em pré-ordem, sem `display: none`/`visibility: hidden` e sem as notas de rodapé tiradas do fluxo (§8.5), com espaço colapsado como o CSS manda (`white-space` do nó; `pre` preserva), `\n` em fronteira de bloco e em `<br>`, U+00AD do livro **fora** (não atrapalha busca nem fala), U+FFFC por imagem (com o `alt` guardado à parte). `text-transform` **não** é aplicado: busca, cópia e fala usam o texto do livro.
- Trechos (`Int32List`): início no `text`, nó, deslocamento no nó — mesma ideia do `SourceMap`, por capítulo. Operações: `positionAt(int)`, `offsetOf(DocumentPosition)` (próximo ponto visível), `textBetween(a, b)`.
- Papéis por faixa: `noteRef`, `noteBody`, `rubyAnnotation`, `link` (para TTS pular, busca destacar, seleção copiar sem o número da chamada se o app quiser).
- Tabela de links do capítulo (§8.5) vai junto.
- No raiz, um cache por item do spine (os capítulos da janela de memória do SP5); capítulo fora dele → pedido `readingText(spine)` ao worker.

**f) Toque que para um fling.** Na rolagem, o `onTapUp` olha se a posição estava em atividade balística no `PointerDown` (`ScrollPosition.activity?.isScrolling`, guardado no down); se estava, o toque só para a rolagem e reporta `ReaderInteraction(scroll)`, sem `onTap`. Na paginada **[U]** (revisa a regra do coordenador), um toque que pega a página no meio da animação de virada nunca chega ao `onTap`, e o que ele faz depende de onde cai:
- **Numa zona de borda** (`EdgeTapZones`), anda mais uma vista na direção da borda **a partir da página de destino** da virada em curso, como o arremesso no mesmo sentido. Toques rápidos acumulam, como no Kindle e no Apple Books: três toques na borda direita a partir da página 1 levam à 4. Na direção oposta (borda esquerda numa virada para a frente), o passo parte do destino e volta à página de origem; a mesma virada é desfeita de onde parou, sem salto. No lado a lado, um passo é um par; em RTL as bordas se invertem. A rolagem contínua não tem zonas de borda.
- **Fora das bordas** (meio da página), a vista **assenta na página mais próxima** do ponto em que está (animação curta), em vez de saltar para o fim (outro item de PENDENCIAS).
- **Com seleção ativa**, o toque só limpa a seleção e assenta, em qualquer lugar (ruling F22, §8.4).

Se o toque virar arraste, o usuário passa a controlar a página a partir de onde ela está. `PageChanged(gesture)` só sai se a página atual de fato mudar: um toque que chega antes de a sessão virar soma ao pedido pendente, sem evento intermediário. Com teste de widget que confere o `reportInteraction` e os toques rápidos.

### 8.3 Seleção (7a)

**Gestos [C]:** long-press seleciona a **palavra** sob o dedo; segurar e arrastar sem soltar estende; soltar mostra as alças. As alças (início e fim, desenhadas como widgets num `Stack` sobre as páginas, alvo de toque de 48 px) arrastam cada ponta; arrastar uma além da outra troca os papéis. Um toque fora das alças com seleção ativa **limpa** a seleção e não vai ao `onTap`, às bordas nem às marcações **[A]** (padrão de Kindle e Apple Books).

**Palavra:** `MeasuredParagraph.wordBoundaryAt(int)` **[A]** — no medidor real, `ui.Paragraph.getWordBoundary` (ICU da plataforma: CJK, tailandês, apóstrofo); no falso, letras/dígitos. Convertida para posições pelo mapa. Em imagem, seleciona o elemento.

**Travessia de páginas [C], só dentro do capítulo [U]:**
- **Paginada:** com uma alça segura a menos de ~24 px da borda lateral por ~500 ms, a página vira (origem `gesture`) e a alça continua na página nova; a parte selecionada na página anterior continua (a seleção é um par de posições). No lado a lado, as duas páginas da vista são uma área só. Na última página do capítulo (ou na primeira, arrastando para trás) a página não vira: a alça para na última (primeira) posição do capítulo.
- **Rolagem:** perto do topo ou do fim da viewport, rola sozinha com velocidade proporcional à proximidade; a alça e a autorrolagem param na fronteira do capítulo.
- Arrastar alça nunca vira página por swipe: o reconhecedor das alças ganha a arena no `down` **[A]**; o long-press vence o arraste horizontal pelo arena padrão do Flutter (arraste antes do tempo do long-press continua virando página).
- Durante transição de página ou repaginação, alças escondidas; a seleção (posições) sobrevive a `reconfigure`, tema e rotação.

**Desenho:** uma camada interna acima do texto (cor translúcida do sistema por padrão, configurável no `GalleyReader`), pelos `rectsFor` de cada página visível; nada regrava `Picture`.

**Estado para o app:**
- `controller.selection`: `ValueListenable<ReaderSelection?>` com `start`, `end` (`DocumentPosition`), `text` (do `ReadingText`, sem U+00AD nem hífen de hifenização), `anchorRect` (união das caixas visíveis da seleção, em coordenadas do `GalleyReader`, para posicionar o menu), `isAdjusting` (alça ou long-press em curso: o app esconde o menu).
- `controller.select(start, end)` e `controller.clearSelection()`.
- `ReaderInteraction(InteractionKind.select)` a cada gesto de seleção (atividade da sessão do readlivra).

**Semântica:** a seleção não muda o rótulo da página; long-press não vira ação de acessibilidade (§8.7).

### 8.4 Marcações (7a)

**Modelo [U]/[C]:** a marcação persistida pelo app é par de posições + `fileHash` + trecho de texto; o Galley não calcula `fileHash` (o app já tem o arquivo) **[A]**. O que o Galley recebe:

> Revisto em 2026-12-10 (#17): o Galley passou a fornecer `contentFingerprint` (`EpubBook`/`EpubInfo`); o `fileHash` fica opcional, para quem precisa de integridade do arquivo.

```dart
controller.highlights = [
  Highlight(id: 'h1', start: a, end: b, style: const HighlightStyle.background(0x66FFEB3B)),
  Highlight(id: 'h2', start: c, end: d, style: const HighlightStyle.underline(0xFF1E88E5)),
];
```

- Cores ARGB `int`, como `ReaderTheme` **[A]**. Fundo → camada por baixo do texto (por isso o §8.2d); sublinhado → por cima, na base das caixas da linha.
- Cada marcação fica dentro de um capítulo **[U]** (§8.2c). Índice interno por item do spine, ordenado por início: a página consulta só as marcações que cruzam `[início, fim)` dela (busca binária). Trocar a lista inteira é o único jeito de mudar **[A]** (simples, diffável, sem estado escondido); o custo é refazer o índice, O(n log n) para alguns milhares.
- **Toque [C]:** toque que cai numa marcação → evento `HighlightTapped(ids, anchorRect)`, com os ids de todas as que contêm o ponto, a mais recente na lista primeiro **[A]**; o toque não chega ao `onTap`.
- **Ordem de prioridade do toque [A]:** seleção ativa (limpa) → alças → link/nota → marcação → zonas das bordas → `onTap` do app.
- **Conferência:** `Future<String> controller.textBetween(start, end)` (pede ao worker se o capítulo não está no raiz) para o app conferir o trecho salvo e detectar edição diferente; relocalizar marcação que não confere fica com o app (com a busca do 7b) **[A]**. **[U 2026-12-10]** Revertido pela #18: o motor relocaliza (`resolveAnchor`, `resolveAnchors`); o `textBetween` continua para ler o trecho.

### 8.5 Notas de rodapé e links (7a)

**Tabela de links (worker):** para cada `<a href>` (e `epub:type`/`role` de chamada): intervalo no capítulo, alvo resolvido (`href` relativo ao item → item do spine + `nodeOfId`; externo → `Uri`) e classificação.

**Detecção [U]:**
1. **Semântica:** chamada com `epub:type="noteref"` ou `role="doc-noteref"`; ou alvo com `epub:type` `footnote`/`endnote`/`rearnote`/`note` ou `role` `doc-footnote`/`doc-endnote` (o próprio alvo ou um ancestral até o bloco).
2. **Heurística, sem marcação:** soma de sinais **[A]** — link interno com texto curto (≤ 4 caracteres depois de tirar colchetes/parênteses; dígitos, letras isoladas, romanos, `*`, `†`, `‡`); dentro de `<sup>` ou com `vertical-align: super`; alvo pequeno (o bloco do alvo com ≤ ~1.500 caracteres, não é título, não é início de capítulo nem alvo do sumário); alvo com link de volta para o `id` da chamada; `class` com `note`/`footnote`/`endnote`. Nota se o texto é curto **e** pelo menos mais um sinal forte (sobrescrito ou link de volta). Limiares finais calibrados no corpus (§10).
3. **Senão:** link interno comum → `InternalLinkTapped(target)`; o app decide se salta (`controller.goTo(target)`) **[U]**. Link externo → `ExternalLinkTapped(uri)`.

**Extração [U]:** o conteúdo é o **bloco** que contém o alvo (o próprio `aside`/`li`/`div`/`p` com o `id`; se o `id` está num `<a>` ou `<span>` dentro de um `<p>`, o `<p>`). Saem: o marcador inicial (link de volta com número, ou texto inicial que é só o número da nota: `1`, `1.`, `[1]`, `1)`), os links de volta (`epub:type="backlink"`, `role="doc-backlink"`, alvo = a chamada, ou texto ↩ ↑ ⤴ `^`) e os espaços que sobram nas bordas. Se o alvo é um `li` de `ol`, o número do item também fica fora. Uma nota que ocupa vários blocos (alvo é `aside`/`section`/`li` com vários `p`) leva todos.

**Render do fragmento [U]:** o worker monta a árvore de caixas **só da subárvore da nota** com as faixas excluídas, com o estilo do capítulo dela (itálico, negrito, links, imagens, fontes do livro), forçando `display` visível na raiz do fragmento (livros que escondem `aside` com CSS) **[A]**. O raiz pagina o fragmento em modo rolagem numa largura só (uma faixa, altura livre), pela mesma máquina do SP5, e pinta com o mesmo `RenderGalleyPage` e o tema atual. Nota grande é fatiada pelo agendador como qualquer página.

**Widget público [A]:** sim — `GalleyNoteView(controller: c, note: n)`. Toma a largura das restrições que recebe (a "largura dada pelo app"), mede a altura do conteúdo e se dimensiona por ela; o app põe dentro do contêiner que quiser (com rolagem, se precisar). `placeholder` opcional enquanto o fragmento chega. Links dentro da nota (nota que cita outra, link externo) geram os mesmos eventos, com `fromNote: true`. Motivo do widget: expor só a geometria obrigaria o app a reimplementar pintura, imagens e semântica; um widget fino reaproveita tudo e cabe em balão ou bottom sheet.

**Evento:** `NoteTapped(note)`, com `ReaderNote`: `id` (opaco, estável para a sessão), `reference` (intervalo da chamada), `target` (`DocumentPosition` do alvo — o app pode oferecer "ir para a nota"), `anchorRect` (caixa da chamada, para o balão apontar), `detection` (`semantic`/`heuristic`).

**Notas fora do fluxo [U, padrão de mercado — Apple Books/Kobo]:**
- **Quem sai:** só o `aside` (ou elemento equivalente) marcado **semanticamente** como nota de rodapé (`epub:type~="footnote"` ou `role="doc-footnote"`) **e** referido por uma chamada. Ficam no fluxo: notas de fim (`endnote`/`rearnote`, seção "Notas" no fim do capítulo ou do livro) e notas detectadas só pela heurística (EPUB 2 sem marcação).
- **Onde se decide "referida por chamada":** no worker, numa **passagem de links antes da cascata**, sobre a `DocumentTree` do capítulo (a mesma que monta a tabela de links). Ela junta os alvos dos links internos do próprio documento (`href="#id"` ou para o mesmo arquivo) e marca como ocultos os elementos-alvo de nota de rodapé semântica. Uma regra de folha de estilo não dá conta, porque "ser alvo de um link" não é seletor CSS. O conjunto vai à cascata como **sobreposição do agente de usuário depois do casamento** (força `display: none` nesses nós, e o CSS da editora não os traz de volta). Ele só depende do documento, fica guardado com o `MatchedDocument` e vale entre `restyle`s. Uma nota referida só de outro arquivo fica no fluxo **[A]**: a convenção de nota de rodapé é o mesmo documento, e decidir entre arquivos exigiria uma passagem do livro inteiro antes da primeira página.
- **Texto de leitura:** a nota oculta **não** entra no `ReadingText` de fluxo, então nem a busca nem o TTS a veem (sem geometria não há resultado mostrável). Ela só aparece pelo popup (`GalleyNoteView`), cujo conteúdo vem da extração acima: o fragmento ignora a sobreposição de oculto na raiz dele.
- **Conservação:** o verificador de conservação do SP5 recebe o conjunto de nós ocultos e os isenta como isenta `display: none`; o teste de conservação de texto (§10) exclui as notas ocultas dos dois lados. Um teste à parte confere que toda nota oculta tem chamada e extração não vazia, para nenhuma nota sumir do livro.
- **Paginação e benchmarks:** livros com notas de rodapé semânticas ficam com menos linhas e, às vezes, menos páginas. Os snapshots de layout do corpus (`hm-*.txt` e afins) e os checksums dos benchmarks de layout afetados mudam. É efeito esperado e aceitável: o PR da 7a registra a mudança, com o benchmark de carga alterada ganhando id novo (`-v2`) ou o rótulo `perf-regression-accepted` por decisão do usuário, como manda o pai §6.

### 8.6 Busca (7b)

**Onde roda [A]:** no worker existente, não num isolate novo. Na passagem `stats()` da abertura (que já faz a cascata de cada capítulo), o worker monta e guarda o `ReadingText` de todos os capítulos (cache com teto em bytes, ~32 MiB; acima, refaz sob demanda). A busca vira um pedido `search(chapter, query, options, token)` por capítulo, com prioridade `background`: um pedido `target` (virada de página) espera no máximo a busca de **um** capítulo, que com o texto em cache é varredura linear (alvo: < 5 ms por capítulo grande; o benchmark confere). Motivo: um segundo isolate duplicaria os bytes do livro (origem por bytes) e a cascata; se o benchmark mostrar espera do `target` acima de ~16 ms, isolate próprio vira o plano B.

**Normalização [C]:** por padrão ignora caixa e acentos ("acao" acha "ação"). Sem dependência: uma tabela gerada por `tool/` a partir do UnicodeData (decomposição canônica → letra base, faixas de marcas combinantes) e dobra de caixa completa, cobrindo latino, grego, cirílico, árabe (harakat) e hebraico (niqqud); `ß` → `ss`, ligaduras `ﬁ` → `fi`; `ё` → `е`, mas `й` fica `й` (letras distintas no russo) **[A]**. O texto normalizado leva um mapa (`Int32List`) normalizado → original, para devolver posições exatas. Espaços e quebras colapsam em um espaço (casa através de nós e linhas do mesmo bloco), U+00AD já não está no texto; fronteira de bloco não casa. Com qualquer opção, `‘ ’ ‚ ‛ ʼ ‹ ›` valem `'` e `“ ” „ ‟ « »` valem `"` (simples e duplas seguem distintas; `「」` não dobram), e U+200B, U+2060 e U+FEFF são ignorados (0.2.5; só na busca, não nas citações salvas). CJK: substring direta.

**API:**

```dart
final search = controller.search('ação', options: const SearchOptions(
  matchCase: false, matchDiacritics: false, maxResults: 1000));
search.results;   // Stream<SearchHit>, em ordem do livro
search.progress;  // ValueListenable<SearchProgress> (capítulos feitos/total, truncated)
await search.done;// SearchSummary (total, truncated, cancelled)
search.cancel();
controller.showSearchHit(hit);   // vai até ele e o destaca
controller.clearSearchHighlight();
```

- `SearchHit`: `start`, `end`, `spineIndex`, `chapter` (`ReaderChapter` com a entrada do sumário), `excerpt` (≈ 40 caracteres antes e 80 depois, cortado em fronteira de palavra, com "…"), `matchStart`/`matchEnd` no `excerpt`.
- Ordem do livro, do primeiro capítulo ao último, sem dar a volta a partir da posição atual **[U]**. Uma busca nova cancela a anterior do mesmo controller **[A]**. Cancelar descarta os pedidos de capítulo ainda na fila e o worker confere o `token` entre capítulos.
- Teto de resultados padrão 1.000 **[U]**: são os **primeiros** 1.000 do livro, e `truncated` avisa que há mais (uma busca por "a" não inunda a UI nem a memória).
- Destaque: o resultado escolhido usa um estilo próprio (camada de marcas); `SearchOptions.highlightAll` pinta também, mais fraco, os resultados das páginas visíveis.

### 8.7 TTS (7b)

**Frases [C]:** sem dependência, por regras sobre o `ReadingText`:
- Terminadores `.` `!` `?` `…` e os de CJK (`。` `！` `？`), árabe (`؟` `۔`); aspas e parênteses de fechamento logo depois entram na frase.
- Não quebra: abreviações por idioma (listas curtas para pt, en, es, fr, de: `Sr.`, `Dra.`, `pág.`, `Mr.`, `e.g.`, `Nr.`, `M.` …), iniciais (`J. R. R.`), números (`3.14`, `1.º`), reticências seguidas de minúscula.
- Fronteira de bloco e `<br>` sempre quebram; frase acima de ~300 caracteres é partida em `;` `:` `,` ou espaço (limite dos motores de TTS) **[A]**.
- Idioma de cada frase: `xml:lang`/`lang` do nó, senão o do livro (já lido pelo `languages`).

**Iterador:**

```dart
final reader = await controller.sentencesFrom(position, options: const SpeechOptions(skipNotes: true));
final s = await reader.next();   // Sentence? — null no fim do livro
s.text; s.start; s.end; s.language; s.positionAt(textOffset);
await reader.dispose();
```

- Atravessa capítulos (pede o `ReadingText` do seguinte ao worker antes de acabar o atual). Pula chamadas e corpos de nota e anotações de ruby por padrão; `readImageAlt` opcional **[A]**.
- `Sentence.positionAt` converte o deslocamento que o motor de TTS informa (o `onProgress` do `flutter_tts` dá início/fim da palavra) em posição, para destaque por palavra.

**Destaque e acompanhamento [C]:** `controller.showSpoken(start, end, {follow = true})` desenha a faixa falada (estilo próprio) e, com `follow`, vira a página (paginada) ou rola (rolagem) quando o **início** da faixa sai da vista; origem nova `PageChangeOrigin.speech`. `clearSpoken()` apaga. Se o usuário virar a página à mão, o Galley não volta sozinho até a próxima `showSpoken` fora da vista — pausar ou continuar é decisão do app. Desde a 0.2.0, cada `showSpoken` válido emite `ReaderInteraction(speech)` (antes do `PageChanged`, se virar a página); isso não cria estado de "seguir".

### 8.8 Acessibilidade

- Links e chamadas de nota viram **nós de semântica filhos** da página (como `pageImageNodes`), com o texto do link como rótulo e ação `tap` que gera o mesmo evento do toque **[A]**. Assim TalkBack/VoiceOver abrem notas.
- Seleção, marcações, busca e frase falada não mudam o rótulo da página. `GalleyNoteView` expõe o texto da nota como rótulo, no idioma do livro.
- Seleção e marcação por leitor de tela ficam em PENDENCIAS (o Flutter não oferece um caminho bom para seleção em `RenderObject` próprio sem `SemanticsConfiguration.textSelection` com campo editável).
- Testes com `meetsGuideline` antes e depois dos recursos ligados.

### 8.9 API pública nova e estabilidade

Formas propostas; os nomes finais ficam para quem implementa, a forma não.

- **7a:** `ReaderSelection`, `Highlight`, `HighlightStyle`, `ReaderNote`, `NoteDetection`, `GalleyNoteView`; eventos `HighlightTapped`, `NoteTapped`, `InternalLinkTapped`, `ExternalLinkTapped`; `InteractionKind.select`; no controller `selection`, `select`, `clearSelection`, `highlights`, `textBetween`; no `GalleyReader`, `selectionColor` e `enableSelection` (padrão `true`).
- **7b:** `GalleySearch`, `SearchOptions`, `SearchHit`, `SearchProgress`, `SearchSummary`, `SentenceReader`, `Sentence`, `SpeechOptions`, `PageChangeOrigin.speech`; no controller `search`, `showSearchHit`, `clearSearchHighlight`, `sentencesFrom`, `showSpoken`, `clearSpoken`.
- **Sai de `@experimental` [A]:** `GalleyController.positionAt` e `rectsFor` (com §8.2 corrigido e testado, e já usados pela seleção). **Continuam `@experimental`:** `PageOverlay` e `PageGeometry` — com marcações e seleção feitas pelo Galley, a camada vira ponto de extensão para casos raros, e a forma dela só se prova com o readlivra (passo 3 do plano de publicação). A política entra no item "Política de estabilidade da API" de PENDENCIAS.
- O teste de superfície e o `public_usage_test` ganham cada símbolo novo.

### 8.10 Diagnósticos novos

`reading.linkTargetMissing` (link interno para arquivo ou `id` inexistente; warning, uma vez por alvo), `reading.noteUnresolved` (chamada semântica sem alvo legível), `reading.noteHeuristic` (info, uma vez por livro: notas detectadas só por heurística — ajuda a calibrar), `reading.positionOutOfText` (posição de marcação ou de `select` que não cai em texto do capítulo; ajustada ao próximo ponto visível), `reading.textCacheLimited` (info: cache de texto do worker passou do teto). Todos com `location` por `nodeLocation`.

## 9. Divisão 7a / 7b

| | 7a | 7b |
|---|---|---|
| Base | geometria pelo `SourceMap`, bidi, `br`, intervalos em páginas, cache de geometria, fundo fora do `Picture`, `ReadingText` por capítulo entregue com o `ChapterInput` | cache do `ReadingText` do livro inteiro no worker (passagem `stats()`) |
| Recursos | toque × fling e toque na virada (primeira task), seleção por capítulo, marcações, links e notas, notas de rodapé fora do fluxo, `GalleyNoteView`, semântica de links | busca (normalização, pedidos por capítulo, cancelamento, destaque), frases e TTS (iterador, `showSpoken`, acompanhamento) |
| Benchmarks | `reading/text-build-large`, `reading/notes-detect`, `render/selection-drag`, `render/note-open` | `reading/search-common`, `reading/search-rare`, `reading/normalize-large`, `reading/sentences-large`, `render/search-book` |
| Saída | `positionAt`/`rectsFor` estáveis; app de exemplo com seleção, cores de destaque e popup de nota | app de exemplo com busca e TTS (`flutter_tts` só no exemplo) |

**Dependências:** 7b depende de 7a (`ReadingText`, camada de marcas, estilos de destaque). 7a não depende de 7b. Os pedidos novos do worker (`readingText`, `noteFragment`, depois `search`) entram no `chapter_worker_protocol.dart` de forma que 7b só acrescente.

## 10. Benchmarks e testes

**Benchmarks** (suíte nova `benchmark/lib/src/suites/reading_suites.dart`, registrada no `Catalog`; Dart puro, sob os gates `instructions` e `ab`):
- `reading/text-build-large`: `ReadingText` + tabela de links do capítulo sintético de 1 MiB já estilizado.
- `reading/notes-detect`: detecção e extração num capítulo sintético com ~500 notas (metade semântica, metade só heurística).
- `reading/normalize-large`: normalização de 1 MiB de texto misto (latino acentuado, grego, cirílico).
- `reading/search-common` e `reading/search-rare`: busca normalizada no livro sintético inteiro com o texto em cache (palavra frequente com teto de resultados; palavra rara).
- `reading/sentences-large`: segmentação de 1 MiB em pt e en.
- Informativos no app `flutter_layout` (`render/*`): `render/selection-drag` (custo por quadro de `positionAt` + `rectsFor` + repintura das camadas num arraste de alça; meta < 1 ms), `render/note-open` (do toque ao fragmento pintado), `render/search-book` (tempo até o primeiro resultado e até o fim, e a maior espera de um pedido `target` durante a busca).
- O §8.2a e o §8.2d mexem no caminho do layout e da pintura: se os gates acusarem, o PR registra a causa como no SP6 (rótulo `perf-regression-accepted` só por decisão do usuário). Checklist em `benchmark/README.md` atualizado.

**Testes:**
- **Base:** geometria com `hyphens: manual`, `text-transform: uppercase` com `ß`, `<br>` no meio e no fim, árabe e hebraico, linha mista LTR/RTL, CJK, ruby, intervalo no lado a lado e entre faixas da rolagem; propriedade: para cada caractere visível, `positionAt(centro da caixa)` devolve a posição e `rectsFor(p, p+1)` contém o ponto; ida e volta `ReadingText.positionAt`/`offsetOf`. O fuzz do SP5 ganha o invariante de geometria.
- **Conservação de texto:** no corpus público e no `wide`, o texto da semântica de todas as páginas de um capítulo bate com o `ReadingText` dele (módulo espaços, notas ocultas fora dos dois lados); divergência reprova como a conservação do SP5.
- **Notas fora do fluxo:** `aside` semântico com chamada sai; `endnote`, nota heurística e nota referida de outro arquivo ficam; editora com `aside { display: block !important }` não traz de volta; a nota oculta não aparece na busca nem no TTS e abre no popup.
- **Seleção (widget):** long-press em palavra (latino, CJK, RTL), alças, troca de papéis, travessia na paginada (borda segurada) e no lado a lado, autorrolagem, alça que para na fronteira do capítulo nas duas vistas, toque que pega a virada no meio e assenta na página mais próxima, toques rápidos na borda que acumulam a partir do destino, toque que limpa, seleção que sobrevive a tema e rotação; o toque que para fling não chama `onTap`.
- **Marcações:** goldens de fundo e sublinhado em claro e escuro, por baixo do texto e sob imagem; toque com sobreposição; índice com milhares de marcações.
- **Notas:** EPUBs feitos à mão no corpus — EPUB 3 com `aside` semântico, notas de fim em arquivo próprio (`ol`/`li`), EPUB 2 com `<sup><a>` e "↩", nota com itálico, link e imagem, nota de vários parágrafos, e falsos positivos (sumário interno, "ver capítulo 3", links de índice remissivo). Golden do `GalleyNoteView` sem marcador nem "↩". Taxa de acerto da heurística medida no corpus privado (só agregados).
- **Busca:** tabela de normalização (ação/acao, ß/ss, ﬁ, gregos com tonos, ё/е, й ≠ и, harakat), mapa normalizado → original, casamento através de nós e linhas, fronteira de bloco, cancelamento no meio, teto, nova busca cancela a anterior, virada de página durante a busca.
- **TTS:** segmentação por idioma (abreviações, iniciais, números, reticências, CJK, árabe), frase longa partida, iterador atravessando capítulos e pulando notas, `positionAt` por palavra, acompanhamento nas duas vistas e com `PageChangeOrigin.speech`.
- **API:** superfície e `public_usage_test` com os símbolos novos; semântica (`meetsGuideline`) com nós de link.

**Critérios de aceitação:**
- **7a:** itens de "Geometria e ganchos do SP7" de PENDENCIAS resolvidos ou registrados com motivo; seleção, marcações e notas funcionando no app de exemplo nas três vistas; nenhuma regressão de acessibilidade; `positionAt`/`rectsFor` fora de `@experimental`; gates verdes ou regressão aceita pelo usuário; conservação de texto verde no corpus público.
- **7b:** busca no maior livro do corpus público sem quadro perdido no raiz (informativo `render/search-book`) e sem pedido `target` esperando mais que ~16 ms; "acao" acha "ação"; TTS lê o livro de exemplo do início ao fim com páginas acompanhando; benchmarks de busca no catálogo; plano de publicação da 0.x destravado.

## 11. O que fica para quem implementa

- Nomes finais da API (mantida a forma da §8.9) e a estrutura dos widgets de alça e do `GalleyNoteView`.
- Onde exatamente o `SourceMap` fica na página (campo do `_LayoutSpan` ou lista paralela) e o teto de memória medido.
- Limiares da heurística de notas, calibrados no corpus; a lista de abreviações por idioma.
- O formato da tabela de normalização gerada (faixas compactas ou mapa) e o script em `tool/`.
- Tempo e faixa de borda para virar a página com a alça; curva da autorrolagem.
- Se o fragmento da nota usa o `BookPaginator` com um capítulo sintético ou um `BlockLayout` direto, contanto que reaproveite a pintura e o agendador.
- Ordem das tasks dentro de cada entrega (a de toque × fling é a primeira da 7a).

## 12. Chamadas do autor (para revisão)

**Chamadas [A]:**
1. Feature nova `features/reading/` (§8.1).
2. `ReadingText` montado no worker e entregue com o `ChapterInput`; texto do livro sem `text-transform` (§8.2e).
3. Posição dentro de elemento sempre `(elemento, 0)`, inclusive `br` (§8.2a).
4. Fundo da página sai do `Picture` para o destaque poder ficar por baixo do texto (§8.2d) — conserta o gancho `aboveText: false` do SP6, que hoje fica escondido.
5. Palavra pelo `getWordBoundary` do Flutter via `MeasuredParagraph.wordBoundaryAt` (§8.3).
6. Toque com seleção ativa só limpa; ordem de prioridade do toque (§8.4).
7. Cores ARGB `int`; marcações trocadas só pela lista inteira; `textBetween` para conferir trecho salvo (§8.4). **[U 2026-12-10]** Revertido pela #18: o motor relocaliza (`resolveAnchor`); o `textBetween` continua para ler o trecho.
8. `GalleyNoteView` público (§8.5); heurística por soma de sinais.
9. Busca no worker existente, com cache de texto do livro montado na passagem `stats()`; busca nova cancela a anterior; `й` não dobra para `и` (§8.6).
13. Nota de rodapé referida só de outro arquivo fica no fluxo (§8.5).
14. **[U]** (substitui a regra do coordenador) Toque no meio da animação de virada nunca vai ao `onTap`: na zona de borda, anda uma vista a partir do destino da virada (toques rápidos acumulam; na direção oposta, volta à origem); fora das bordas, assenta na página mais próxima; `PageChanged(gesture)` só se a página mudar (§8.2f).
10. Frases acima de ~300 caracteres partidas; TTS pula notas e ruby por padrão (§8.7).
11. Links como nós de semântica (§8.8).
12. `positionAt`/`rectsFor` estabilizam; `PageOverlay`/`PageGeometry` seguem `@experimental` (§8.9).

**Decididas pelo usuário depois do rascunho [U]:** notas de rodapé semânticas com chamada fora do fluxo (§8.5); seleção, marcações e `textBetween` sem atravessar capítulos (§8.2c, §8.3); busca em ordem do livro, com o teto valendo para os primeiros resultados (§8.6); toque na borda no meio da virada acumula a partir do destino (§8.2f, decisão 14).
