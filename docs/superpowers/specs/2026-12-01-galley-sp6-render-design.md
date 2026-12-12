# Galley — Subprojeto 6: Render e API pública

- **Data:** 2026-12-01
- **Status:** aprovado (2026-12-01)
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md` (§7 etapa 5, §8 item 6)
- **Depende de:** SP1 a SP5, mergeados (SP5: PR #8, 2026-11-28).
- **Dados:** inventário do leitor do app readlivra (`readlivra-monorepo/mobile`, main 4133392, 2026-12-01); padrão de motores de leitura (Readium, foliate-js, epub.js, epub_view, FolioReader) na §2.

## 1. Intenção

Transformar as páginas do SP5 em **um leitor utilizável de texto corrido**: pintar cada página no `Canvas` com um `RenderObject` próprio e expor, pela primeira vez, uma API pública de leitura — widget, controller, preferências, navegação e posição de leitura.

O primeiro cliente é o app **readlivra** (`readlivra-monorepo/mobile`), que hoje renderiza com `epub_pro` + `flutter_html` e vai migrar inteiro para o Galley **depois do SP7** (seleção, destaques, links e notas). O SP6 entrega tudo o que não depende de seleção e deixa os ganchos que o SP7 usa. O app não está em produção: não há dado salvo para preservar, e o formato de posição é livre.

## 2. O que o levantamento mostrou

**Leitor atual do readlivra (o que o Galley precisa cobrir até o fim do SP7):**

| Área | Hoje no app | Fica no |
|---|---|---|
| Modos | Rolagem contínua entre capítulos; paginado próprio, 1 página, quebra só entre blocos (bloco maior que a tela vira página com rolagem interna) | SP6 (já no layout do SP5, inclusive 2 páginas) |
| Virar página | Toque nas bordas (28 %), swipe, arrastar além da borda muda de capítulo; animações slide, fade e curl (experimental) | SP6 |
| Interface | Barras que somem sozinhas, toque no centro alterna | App |
| Preferências | Fonte do sistema ou qualquer Google Font baixada; tamanho 12–28, entrelinha 1.1–2.2, letras −0,5–3, parágrafo 0–36, margem 8–44; alinhamento; temas claro, sépia, escuro e personalizado (3 cores) | SP6 (SP4 já tem quase tudo) |
| Navegação | Sumário plano; slider e "página/total" só do capítulo | SP6 (com total do livro) |
| Posição | `{chapterIndex, blockIndex, blockAlignment}` no aparelho, sem sync | SP6 (`DocumentPosition`) |
| Atividade | Toques e rolagens sem ponteiro (TalkBack, virada programática) marcam atividade da sessão de leitura | SP6 (eventos) |
| Acessibilidade | De graça (widgets de texto do flutter_html) | SP6 (semântica própria) |
| Seleção, copiar, destaques 4 cores, marcadores com nota | `SelectionArea` por bloco | SP7 |
| Links e notas de rodapé, busca, TTS | Não tem | SP7 |
| Imagens | `Image.memory`, WebP e AVIF | SP6 (AVIF por gancho) |
| SVG vetorial | Não renderiza | SP8 (como hoje no Galley) |

**Problemas do leitor atual que o Galley já resolve:** capítulos em branco e travamentos com listas e tabelas grandes (flutter_html); CSS da editora descartado; paginação só entre blocos; progresso só por capítulo; `<ol start>`; NCX malformado lança exceção; sem RTL, ruby e hifenização.

**Padrão dos motores de leitura:** o motor faz a paginação, o swipe e a animação simples (slide); o toque nas bordas é opcional e configurável (no Readium, um auxiliar que o app liga); nenhum motor sério embute o curl; UI pronta só em pacotes "tudo incluso".

## 3. Metas

1. **Pintura fiel** dos quatro itens do SP5 (`TextLinesItem`, `ImageItem`, `BoxDecorationItem`, `ListMarkerItem`) com o clip e o fundo de cada página.
2. **Widget e controller** para os três modos: página única, página dupla e rolagem contínua.
3. **Virar página** com swipe e transições slide (padrão) e fade embutidas, `PageTransition` plugável, toque nas bordas opcional com zonas configuráveis.
4. **Preferências** do SP4 expostas pela API pública, aplicadas sem reabrir o livro (o `reconfigure` e o `restyle` já existem).
5. **Navegação e progresso:** próxima, anterior, ir para posição, capítulo ou item do sumário; página e total estimados do livro; progresso global; capítulo atual.
6. **Posição de leitura serializável** e estável.
7. **Acessibilidade:** TalkBack e VoiceOver leem a página e viram páginas.
8. **Layout sem travar a tela:** fatias de ~4 ms por quadro, o resto em quadros ociosos.
9. **Ganchos para o SP7:** camadas de pintura sobre o texto e consulta de posição sob um ponto.
10. **App de exemplo** que é um leitor de verdade, e o benchmark de render (FPS/jank, memória real).

## 4. Não-metas

- Seleção, cópia, destaques, marcadores, CFI, links, notas de rodapé, busca e TTS (SP7).
- Layout fixo, texto vertical, SVG vetorial e lacunas de CSS (SP8).
- UI pronta: barras, menus, sumário, painel de preferências (o app constrói).
- Persistência e sincronização: o pacote só produz estados serializáveis.
- Transição curl embutida (o app escreve como `PageTransition`).
- Web e DRM (pai §3).

## 5. Anti-metas

- **Um widget por bloco ou por linha** (`RichText`, `Text.rich`): é o problema do flutter_html que o Galley existe para resolver.
- **Páginas como bitmap** (`ui.Image`): 4–10 MB por página, texto borrado, nova rasterização a cada troca de tema.
- **Pular quadros** ao virar página ou ao abrir um livro grande por causa do layout ou da decodificação de imagem.
- **Elemento que some sem diagnóstico** (regra do SP5, vale também para a pintura).
- **API que vaza tipos internos** (`MeasuredParagraph`, `PaintItem`, `BookPaginator`) para o app.

## 6. Restrições

- Flutter ≥ 3.47 (mínimo atual do pubspec); o contorno do hífen do SP5 continua até o mínimo ser ≥ 3.51.
- `dart:ui` só no isolate raiz (flutter/flutter#30604): medição e pintura ficam lá.
- Sem Riverpod dentro do pacote (pai §5): estado por `ChangeNotifier`/`ValueListenable`. O exemplo usa Riverpod 3 + go_router.
- `lib/galley.dart` é a única API pública; o resto fica em `lib/src`.
- Arquitetura feature-first + core + shared + MVVM: o SP6 cria `features/reader/{domain,data,presentation}` (o controller é o view model; o widget só renderiza).
- Tipos `MeasuredParagraph` precisam de `dispose` (SP5); páginas pedidas podem ser descartadas por um `step` posterior.

## 7. Abordagens

Decisões tomadas na conversa com o usuário:

- **Ordem dos subprojetos:** SP6 e SP7 em sequência, com o escopo que já tinham; o readlivra migra depois do SP7. Descartadas: (A) migrar após o SP6 sem destaques — o app perderia recursos na transição; (B) trazer seleção e destaques para o SP6 — o SP6 ficaria grande demais.
- **Quem vira a página — opção C:** o Galley tem gestos e transições prontos, mas a transição é uma interface plugável. Descartadas: (A) leitor completo com todas as animações embutidas — pacote opinativo e inchado; (B) só o widget de uma página, gestos e animações no app — cada app reimplementa o mesmo, e o Galley teria de expor a pintura de várias páginas de qualquer forma. Ajuste pelo padrão do mercado: slide e fade de fábrica, toque nas bordas como auxiliar opcional, curl fora do pacote.
- **Como montar o render — opção A:** um `RenderObject` por página ou vista, composto com widgets do Flutter; cada página grava a pintura num `ui.Picture` e o repete durante animações. Descartadas: (B) um único `RenderObject` que faz tudo — reimplementa física de rolagem e gestos, semântica difícil, transição plugável vira API de pintura de baixo nível; (C) páginas como bitmap — contra a meta de memória; widgets de texto por linha — anti-meta.

## 8. Desenho

### 8.1 Onde a etapa se encaixa

```
[worker isolate]  EpubBook (SP1) → DocumentTree (SP3) → StyledDocument (SP4)
[isolate raiz]    → BookPaginator/PageContent (SP5)
   → [SP6] GalleyController (estado, agendamento) → GalleyReader (widgets) → RenderGalleyPage (Canvas)
```

O SP6 é o primeiro a ligar todas as etapas: hoje nenhuma API pública abre um livro e devolve páginas. Ele monta o `ChapterProvider` (documento + estilo por item do spine), registra as fontes do livro, passa os hifenizadores ao paginador e agenda o `step` por quadro.

### 8.2 API pública (`lib/galley.dart`)

Formas propostas; os nomes finais ficam para o construtor, a forma não.

```dart
final controller = GalleyController(
  layout: const GalleyLayout(mode: ReadingMode.singlePage, margins: PageInsets.all(24)),
  preferences: const ReaderPreferences(...),        // SP4, exportado
  diagnostics: CollectingDiagnosticSink(),          // opcional
);
await controller.open(book, at: savedPosition);    // EpubBook do SP1
GalleyReader(
  controller: controller,
  transition: PageTransitions.slide,                // .fade, .none ou do app
  edgeTaps: const EdgeTapZones(fraction: 0.28),     // null = desligado
);
controller.next(); controller.previous();
controller.goTo(position); controller.goToTocEntry(entry); controller.goToSpine(i);
controller.preferences = prefs; controller.layout = layout;   // reconfigura
```

**Estado observável** (`GalleyController` é `ChangeNotifier`; o estado é um objeto imutável):
- `status`: sealed `ReaderStatus` — `idle`, `opening`, `ready`, `failed(GalleyException)`.
- `position` (`DocumentPosition` do início da página/vista visível), `chapter` (item do spine e entrada do sumário), `page` e `estimatedTotalPages` do livro, `progress` (0–1, global), `pagesLeftInChapter`, `isFirstPage`, `isLastPage`, `layoutComplete`.
- **Eventos** (`Stream<ReaderEvent>`): `pageChanged(origem)` com origem `gesture`, `program`, `accessibility` ou `restore`; `interaction` (qualquer toque, arraste ou ação de acessibilidade). O readlivra usa os dois para marcar atividade da sessão.
- Diagnósticos continuam pelo `DiagnosticSink` do SP1.
- Nota (0.2.0): o evento `PositionSettled` e `ReaderState.resumePosition` (o lugar a salvar) foram acrescentados; `position` segue sendo o que está na tela.

O que fica **interno**: `BookPaginator`, `PageContent`, `PaintItem`, `MeasuredParagraph`, `TextMeasurer`.

### 8.3 Render

- `RenderGalleyPage` (um por página, ou por vista no modo duplo): pinta o fundo da página, aplica o clip e pinta os itens na ordem do `PageContent`, deslocados pelas margens.
- Cada página grava a pintura uma vez num `ui.Picture` (cache por página, descartado com a página e quando tema ou preferências mudam); durante transições e rolagem só o `Picture` é repetido.
- Cada página fica sob um `RepaintBoundary`.
- **Itens:**
  - `TextLinesItem`: pinta o intervalo de linhas do `MeasuredParagraph` com clip na faixa das linhas (o clip é da página, acentos vazam da caixa da linha — SP5 §2). Linhas terminadas em U+00AD: pinta só o pedaço remontado e recorta o pedaço base pela faixa da linha (pendência do SP5).
  - `BoxDecorationItem`: fundo, bordas e raios; cor `-1` (`currentcolor`) resolvida pela cor do texto do nó.
  - `ListMarkerItem`: o texto do marcador na linha de base.
  - `ImageItem`: ver §8.8.
- O tema troca as cores sem repaginar quando só cor mudou (o SP4 separa cor de métrica).

### 8.4 Virar página (paginado e duplo)

- O widget mantém montadas a página atual e as vizinhas (anterior e próxima), já com `Picture`.
- **Swipe:** arrastar move a página com o dedo; soltar decide pela distância e pela velocidade; a física é a do Flutter.
- **`PageTransition`:** interface que recebe a página de saída, a de entrada, a direção e o progresso (0–1) e devolve os widgets compostos. De fábrica: `slide` (padrão), `fade` e `none`. O curl do readlivra é uma `PageTransition` do app.
- **Toque nas bordas** (`EdgeTapZones`): opcional, fração configurável de cada lado; o centro e qualquer toque fora das zonas chegam ao app (`onTap` com a posição), que decide barras e menus.
- **Direção:** `page-progression-direction="rtl"` do OPF inverte a direção de gestos e transições.
- Na borda do livro, o arraste resiste e para (sem mudar de capítulo por "arrastar além": a paginação já é contínua entre capítulos).

### 8.5 Rolagem contínua

- Um `CustomScrollView` com um sliver de faixas do modo `scroll` do SP5 (capítulo atual preso; faixas como fatias).
- A posição salva é a do topo visível; restaurar rola até ela.
- Mudar de capítulo durante a rolagem é contínuo; o layout do próximo capítulo é agendado antes de a rolagem chegar ao fim do atual.

### 8.6 Controller, agendamento e memória

- **Agendamento por quadro:** o controller chama `BookPaginator.step` em fatias de ~4 ms com `SchedulerBinding` (pós-quadro), priorizando a página-alvo; quando a página-alvo está pronta, o resto do livro continua em quadros ociosos até `complete`.
- **Abrir:** `open` mostra a página-alvo assim que ela fica pronta; a estimativa do total aparece antes do layout completo e é refinada.
- **Preferências e layout novos:** `reconfigure` do SP5, mantendo a posição.
- **Hifenizadores:** passados ao paginador por idioma (`HyphenationCatalog.forLanguage` + idioma do livro). A montagem da trie (38–98 ms no de-1996) sai do quadro: é feita fora do caminho crítico (isolate ou pré-montagem ociosa) — decisão de como para o construtor, com a restrição de nunca estourar um quadro.
- **Fontes do livro:** registradas uma vez por processo, por hash dos bytes (resolve o crescimento de memória ao reabrir o livro — pendência do SP5).
- **Memória:** a janela do SP5 (reserva de páginas para ler para trás) mais o cache de `Picture` e de imagens decodificadas, com tetos verificados no `memory_counter_test`.
- **Ciclo de vida:** `dispose` do controller libera parágrafos, `Picture` e imagens; `open` de outro livro descarta o anterior.

### 8.7 Preferências e fontes do app

- As preferências do SP4 (`ReaderPreferences`, `Preference<T>` com política por propriedade, temas com cores livres) passam a ser exportadas.
- **Fontes do app:** o Galley mede com o motor de texto do Flutter; uma família registrada pelo app (Google Fonts, `FontLoader`, assets) funciona pelo nome em `fontFamily`, sem API nova. Documentar e testar com uma fonte registrada em teste.
- **"Centralizar títulos"** do readlivra: não vira preferência. O Galley preserva o alinhamento da editora nos títulos e ajusta só o texto corrido (SP4).
- Preferência não finita (NaN, infinito) é rejeitada com diagnóstico (pendência do SP4).

### 8.8 Imagens

- Bytes pelo `EpubBook.resource` (desofusca); decodificação assíncrona com `ui.instantiateImageCodec` no tamanho de destino (não no tamanho original); cache LRU por caminho e tamanho com teto em bytes.
- A página pinta assim que o texto está pronto; a imagem entra quando decodificada (só aquela página repinta). Sem quadro perdido.
- **Gancho de decodificação** (`GalleyImageDecoder`): o app pode decodificar formatos que o Flutter não decodifica (AVIF no readlivra). Sem gancho, formato não decodificável vira `layout.imageUnreadable` e o espaço reservado continua.
- SVG vetorial continua só reservando espaço, com diagnóstico (SP8).

### 8.9 Posição de leitura

- `DocumentPosition` (item do spine, nó em pré-ordem, deslocamento UTF-16) ganha `toJson`/`fromJson` estáveis e versionados, mais o `href` do item do spine para conferir que o livro é o mesmo. Posição que não casa mais (livro diferente, nó inexistente) cai no início do capítulo mais próximo, com diagnóstico.
- O CFI fica para o SP7.

### 8.10 Acessibilidade

- Cada página expõe um nó de semântica com o texto visível na ordem de leitura (a partir dos `PositionSpan`), as imagens com o `alt` como rótulo e o idioma do livro.
- Ações de acessibilidade: próxima e anterior (paginado), rolar (rolagem). Virar por acessibilidade gera `pageChanged(accessibility)`.
- Testes com `SemanticsTester`/`meetsGuideline` do `flutter_test`.

### 8.11 Ganchos para o SP7

- **Camadas de pintura:** a página aceita camadas por cima e por baixo do texto (`PageOverlay`), pintadas com as mesmas coordenadas; o SP7 desenha destaques e seleção por elas, sem refazer o layout.
- **Consulta de posição:** `positionAt(Offset)` e `rectsFor(DocumentPosition, DocumentPosition)` sobre os `PositionSpan` e o `getBoxesForRange` do parágrafo. Podem ficar `@experimental` até o SP7.

### 8.12 App de exemplo

`example/` vira um leitor: biblioteca mínima (o EPUB embutido), leitor com barras que somem, sumário, painel de preferências e os três modos. Riverpod 3 + go_router (pai §5). Serve de referência para a migração do readlivra.

### 8.13 Benchmark e testes

- **Benchmark (pai §6):** FPS e jank ao virar páginas e rolar (app `flutter_layout`, perfil), memória real (RSS) com livro aberto, tempo até a primeira página; comparação com leitores que renderizam (o leitor atual do readlivra serve de referência local). Medição em dispositivo físico: Android e iOS.
- **Testes:** goldens de páginas (texto, imagem, decoração, marcador, hífen, RTL, tema); widget tests de gestos e transições; semântica; controller (estados, eventos, reconfigure mantendo posição); JSON da posição; tetos de memória; o fuzz do SP5 continua.

### 8.14 Respostas à checagem do construtor

1. **Etapas 1–3 em isolate (worker).** O SP6 cria o worker que o SP5 §8.12.6 deixou para ele: um isolate de longa duração por livro aberto, que recebe os bytes do EPUB uma vez (ou o caminho do arquivo, quando houver) e devolve, por item do spine, o `DocumentTree` e o `StyledDocument` prontos (pai §7 e SP4). O `ChapterProvider` do paginador vira uma fila de pedidos ao worker, com prioridade para o capítulo da página-alvo e pré-busca do seguinte. Preferências novas vão ao worker como `restyle` (o casamento de seletores já está guardado, SP4). Nada de leitura de XML ou cascata no isolate raiz.
2. **Total estimado.** Ao abrir, o worker calcula `chapterStats` de todos os capítulos (barato, SP5 T14) e o raiz faz `calibrate` + `estimatePageCount` + `setEstimates`; repete depois de cada `reconfigure`. O total aparece antes da primeira página estar pronta e é refinado conforme os capítulos são paginados.
3. **Identidade de página.** A chave interna é (item do spine, página local no capítulo) — estável enquanto a configuração não muda; vizinhas montadas e cache de `Picture` usam essa chave. O número global de página e o total exibidos são **provisórios** até `layoutComplete` e o estado diz isso (`pageIsEstimate`), para o app mostrar "~" se quiser. **Lado a lado forma pares por capítulo** (cada capítulo começa numa vista nova), não pela paridade global: o par de uma página nunca muda durante a leitura. É uma mudança no `spreadOf` do SP5.
4. **Nunca perder quadro.** O SP6 fatia, no SP5, o `reconfigure` e o `page(n)` fora da janela: ambos passam a ser trabalho agendado pelo mesmo orçamento de ~4 ms por quadro. Enquanto a página-alvo não fica pronta, o widget continua mostrando a página atual (sem tela branca); se passar de ~300 ms, o estado expõe `isRepaginating` para o app mostrar um indicador discreto. Salto longe (`goTo`, sumário) segue a mesma regra.
5. **Tema sem repaginar.** Um tema só troca cores. O caminho "só cor": o worker faz `restyle` só das propriedades de cor; se nenhuma métrica mudou, o paginador mantém o layout e só os `Picture` são refeitos com as cores novas. Se alguma métrica mudou (por exemplo, a política do tema mexe em outra coisa), cai no `reconfigure` normal.
6. **Rolagem contínua.** Sliver próprio (`RenderSliver`) com extensão estimada a partir do total estimado, corrigida conforme as faixas são paginadas, sem pular o conteúdo visível (a correção é aplicada acima da viewport). A posição salva é `positionAt` do ponto no topo visível (não o início da faixa), então restaurar volta à linha exata.
7. **Tamanho da tela.** O widget mede o espaço disponível (`LayoutBuilder`) e informa ao controller; `open` antes de haver tamanho fica pendente e começa quando o primeiro tamanho chega. Rotação e mudança de tamanho viram `reconfigure`, mantendo a posição.
8. **Benchmark em aparelho físico.** Medição manual com checklist no `benchmark/README.md` (pai §6), não gate do CI. No CI entram FPS/jank e memória no app `flutter_layout` (Linux, perfil), como o SP5 já faz.
9. **Posição que não casa mais.** Procura o item pelo `href`; se o `href` não existe mais, usa o índice do spine limitado ao tamanho do spine; cai no início desse item, com diagnóstico.

### 8.15 Pendências que o primeiro PR do SP6 atualiza

- `docs/PENDENCIAS.md`: a correção do `LineMetrics.width` foi enviada como Skia CL 1444996 (flutter/flutter#197467); a entrada "Migrar xml 6.6.1 → 7.x" está errada — a 7.1.0 é de 2026-09-27 e não traz dart-xml #222/#224/#225 (o mantenedor promete release antes do fim do ano).
- Itens do SP6 resolvidos no SP6 saem do arquivo no mesmo commit.

## 9. Decisões do usuário (registradas)

1. O primeiro cliente é o readlivra; ele migra depois do SP7 (SP6 e SP7 em sequência, escopos mantidos).
2. Virar página pela opção C, ajustada ao padrão do mercado (slide e fade de fábrica, `PageTransition` plugável, toque nas bordas opcional, curl fora do pacote).
3. Render pela opção A (`RenderObject` por página + `ui.Picture`).
4. Widget, controller, preferências, posição serializável e ganchos do SP7 como na §8 (aprovado em 2026-11-30).
5. Eventos de atividade e acessibilidade (TalkBack/VoiceOver) entram no SP6.
6. O formato de posição é livre (app fora de produção, nada a migrar).

## 10. Chamadas minhas (para revisão)

1. "Centralizar títulos" não vira preferência (§8.7).
2. Fontes do app só pelo nome da família, sem API de registro (§8.7).
3. AVIF por gancho de decodificação do app, não dentro do pacote (§8.8).
4. Sem "arrastar além da borda muda de capítulo": a paginação já é contínua entre capítulos (§8.4).
5. Posição serializada com `href` do spine para detectar livro diferente (§8.9).
6. Cache em disco do layout fica fora do SP6 (só se a medição mostrar necessidade; a chave precisa de hash de 64 bits e da versão do motor — pendência do SP5).
7. Ganchos do SP7 podem nascer `@experimental`.
8. Worker em isolate para documento e estilo dentro do SP6 (§8.14.1).
9. Lado a lado forma pares por capítulo, mudando o `spreadOf` do SP5 (§8.14.3).
10. `reconfigure` e `page(n)` fatiados por orçamento, mudando o SP5; a página atual fica na tela até a alvo estar pronta (§8.14.4).
11. Caminho "só cor" para tema (§8.14.5).
12. Benchmark em aparelho físico manual, não gate (§8.14.8).

## 11. O que fica para o construtor

- Nomes finais da API (mantida a forma da §8.2).
- Como a trie de hifenização sai do quadro (isolate ou pré-montagem ociosa), dentro da restrição de nunca perder quadro.
- Estrutura exata de widgets das transições e do sliver de rolagem.
- Tetos de memória dos caches de `Picture` e de imagens (medidos).
- Ordem das tasks e o que roda em paralelo.
