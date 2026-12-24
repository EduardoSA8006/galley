/// Layout de blocos (spec §8.2–8.5, §8.8): percorre a árvore de caixas com
/// uma pilha explícita e põe blocos, parágrafos, imagens, `inline-block`,
/// tabelas e marcadores de lista num fluxo, que vira páginas de itens de
/// pintura.
///
/// Coordenadas (F-08): (0, 0) é o canto superior esquerdo da **área de
/// conteúdo** da página, deslocado na saída por
/// ([FlowLayouter.originLeft], [FlowLayouter.originTop]) — as margens, que o
/// paginador passa; com origem 0, coordenadas da área de conteúdo.
///
/// Fluxo e fragmentação (Task 11, `fragmentation.dart`): o fluxo é
/// contínuo (`y` cresce sem saltos). Com `fragmentainerHeight` finito, cada
/// unidade do fluxo principal oferece um ponto de corte antes dela — entre
/// blocos (antes da primeira linha de um parágrafo, de uma imagem ou de uma
/// tabela, subindo até a borda dos blocos que abrem ali) ou entre linhas —
/// com penalidades: `orphans`/`widows` do parágrafo (padrão 2), título
/// (`h1`–`h6`) como último bloco, `break-before/after: avoid` e
/// `break-inside: avoid` de um bloco aberto. Quando uma unidade não cabe,
/// [chooseBreak] escolhe o ponto (relaxando as regras em ordem); o que já
/// foi posto depois dele passa para a página seguinte sem ser refeito
/// (corte por `y` das entradas da página: linhas pelo centro, fundos
/// recortados), e a página seguinte começa ali — a margem que encostava no
/// corte fica na anterior (truncada). `break-before/after: page` (e
/// `left`/`right`/`recto`/`verso`/`always`, `page-break-*`) cortam no fim
/// do conteúdo, sem página em branco, mantendo as margens de depois.
/// Imagens nunca são cortadas: reduzidas à altura da página (ou ao espaço
/// abaixo das margens numa página ainda vazia; em linha, pelo excesso da
/// linha). Uma tabela que não cabe no resto da página é partida entre
/// linhas pelo [TableFragmenter]. Linha, bloco `avoid` ou linha de tabela
/// maiores que a página são cortados como último recurso, com
/// `layout.oversizedContent` cuja `location` aponta o nó cortado
/// (`nodeLocation`). Fundo e bordas de um bloco partido viram um item por
/// página (com o nó de origem), sem a borda do lado do corte; o fim da
/// caixa (padding, altura mínima, borda de baixo) também é partido quando
/// passa da página, e a página com só a borda de baixo dela sai (o fim não
/// some). Com `double.infinity`, tudo vai para uma página só e nenhuma
/// regra se aplica.
///
/// Sem recursão: blocos, parágrafos, caixas atômicas em linha e tabelas
/// (inclusive aninhadas) são quadros numa pilha explícita; o conteúdo de um
/// `inline-block`, de uma célula ou de uma legenda é posto num contexto
/// local (fragmento) e embutido no pai por deslocamento, sem cópia — os
/// fragmentos só são achatados (iterativamente) ao montar a página. As
/// larguras intrínsecas (shrink-to-fit, tabelas) são calculadas por uma
/// passada em pós-ordem com pilha própria e guardadas por caixa, então cada
/// subárvore é medida uma vez.
///
/// Floats (Task 9, `float_layout.dart`): cada contexto de formatação de
/// bloco tem um [FloatContext]; o float é posto como um contexto local
/// (shrink-to-fit, como o `inline-block`) e as linhas dos parágrafos ao
/// lado são medidas na faixa estreita ([FloatContext.slotAt] como
/// [LineSlots]; ao passar do float, o restante segue pelo corte de
/// `line_layout` na largura cheia). Tabelas, imagens de bloco e blocos que
/// formam contexto próprio (`flow-root`, `overflow` ≠ `visible`) não se
/// sobrepõem a floats: ficam ao lado, se couberem na faixa do seu topo, ou
/// abaixo. `clear` desce o bloco (ou float) até [FloatContext.clearY]. Uma
/// linha só fica ao lado de floats se a faixa comporta a sua primeira
/// unidade inquebrável (palavra, ou trecho até um ponto de hifenização);
/// senão desce para baixo do float que aperta. Paginado: um float que não
/// cabe no resto da página vai para o topo da seguinte (com os floats
/// seguintes, em ordem) e o texto continua na página atual na largura
/// cheia; `clear`, um bloco de contexto próprio que abre e o fecho do
/// contexto do float adiado põem os adiados antes (corte de página); um
/// conteúdo que desce para baixo de um float cortado faz sair as páginas
/// intermediárias com as fatias dele; um float mais alto que a
/// página inteira é cortado pelas bordas das páginas como último recurso
/// (`layout.oversizedContent`; no máximo [_maxFloatPages] páginas) — a
/// parte ainda não vista continua no topo da página seguinte. Costura da
/// Task 11: [FlowLayouter._tryPlaceFloat] decide o adiamento e
/// [FlowLayouter._cut] repõe os floats adiados e os que atravessam o corte.
///
/// Simplificações (documentadas para as tasks seguintes): não se recua o
/// corte para um ponto atravessado por um float (só o corte guloso); as
/// margens pendentes antes de uma quebra forçada são descartadas (também a de um pai que abre ali);
/// uma tabela partida mantém a posição horizontal da primeira página e os
/// floats adiados esperam o fim dela; um bloco de contexto próprio evita todos os floats
/// vivos que terminam abaixo do seu topo (conservador: a altura dele não é
/// conhecida) e a largura dele é a da faixa; o float fica no `y` corrente com as margens
/// pendentes já colapsadas (sem resolvê-las); margens negativas que puxem
/// conteúdo para cima de floats já passados não os veem; a
/// linha de base de `inline-table` é a borda de baixo da margem;
/// `visibility`, `position: relative` e `max-height` não mudam o layout;
/// num contêiner `rtl`, margens `auto` e restrição excessiva seguem a regra
/// `ltr`.
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/attached_note.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/float_layout.dart';
import 'package:galley/src/features/layout/domain/fragmentation.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/layout/domain/overflow_word.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/strip_cutter.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:meta/meta.dart';

/// O que o layout de um capítulo recebe de fora (F-10: as dimensões das
/// imagens chegam resolvidas, lidas pela camada de dados).
final class LayoutContext {
  /// Cria o contexto.
  ///
  /// [viewportWidth] × [viewportHeight] são as bases de `vw`/`vh` (as
  /// mesmas do SP4: a página do `StyleEnvironment`). [imageSizes] dá o
  /// tamanho de cada caminho de imagem (`null` = ilegível). Sem
  /// [hyphenation], `hyphens: auto` vale como `manual`. [chunkChars] é o
  /// tamanho dos pedaços de parágrafo (Task 12 recalibra). Sem [clock], o
  /// orçamento de [FlowLayouter.step] usa um cronômetro real.
  LayoutContext({
    required this.measurer,
    required this.fonts,
    required Map<String, ImageSize?> imageSizes,
    required this.viewportWidth,
    required this.viewportHeight,
    this.bookLanguage,
    required this.sink,
    this.clock,
    this.hyphenation,
    this.chunkChars = kDefaultChunkChars,
  }) : imageSizes = Map.unmodifiable(imageSizes);

  /// Medidor de texto.
  final TextMeasurer measurer;

  /// Fontes de reserva do leitor.
  final FontContext fonts;

  /// Tamanho de cada imagem por caminho; `null` (ou ausente) = ilegível.
  final Map<String, ImageSize?> imageSizes;

  /// Base de `vw`.
  final double viewportWidth;

  /// Base de `vh`.
  final double viewportHeight;

  /// Idioma do livro (`dc:language`), para a hifenização.
  final String? bookLanguage;

  /// Destino dos diagnósticos `layout.*`.
  final DiagnosticSink sink;

  /// Relógio do orçamento.
  final LayoutClock? clock;

  /// Hifenizadores por idioma (um por livro).
  final HyphenationContext? hyphenation;

  /// Tamanho dos pedaços de parágrafo, em unidades UTF-16.
  final int chunkChars;
}

/// Resultado de um [FlowLayouter.step].
sealed class FlowStep {
  const FlowStep();
}

/// Uma página pronta.
final class FlowPage extends FlowStep {
  /// Cria o passo.
  const FlowPage(this.page);

  /// A página.
  final PageContent page;
}

/// O orçamento acabou antes de uma página ficar pronta; chame de novo.
final class FlowPaused extends FlowStep {
  /// Cria o passo.
  const FlowPaused();
}

/// Fim do capítulo: não há mais páginas.
final class FlowEnd extends FlowStep {
  /// Cria o passo.
  const FlowEnd();
}

/// Layout retomável do fluxo de um capítulo.
///
/// Regras (CSS 2.1 §8–§10): largura `auto` = disponível − margens − bordas
/// − padding; `width`/`min-width`/`max-width` com `box-sizing`; `%` sobre a
/// largura do bloco contêiner; `height`/`min-height` só como mínimo (o
/// conteúdo que passa não é cortado); margens horizontais `auto`
/// centralizam; margens verticais colapsam (irmãos adjacentes, pai e
/// primeiro/último filho sem borda, padding ou altura entre eles, bloco
/// vazio que colapsa através; positivas → a maior, negativas → a mais
/// negativa, mistas → soma das duas); `flow-root`, `inline-block`,
/// `overflow` ≠ `visible`, células e legendas não colapsam com os filhos.
/// Marcador `outside` fora da caixa (à esquerda em `ltr`, à direita em
/// `rtl`) na linha de base da primeira linha do item; `inside` entra como
/// texto gerado no início da primeira linha. Imagens: largura `auto` =
/// intrínseca; `width`/`height` CSS valem (um só dado → proporção); depois
/// reduzidas, mantendo a proporção, para caber na largura disponível e na
/// altura do fragmentador; sem tamanho legível → `layout.imageUnreadable`
/// e o `alt` como texto (sem `alt`, o espaço de `width` e `height` em px).
/// `inline-block`: largura shrink-to-fit
/// (`min(max(mínima, disponível), máxima)`), layout interno, vira
/// placeholder no parágrafo. Áreas ≤ 0 (ou não finitas) viram 1 px.
final class FlowLayouter {
  /// Prepara o layout de [tree] (de [document] com [styled]) numa área de
  /// conteúdo de [contentWidth] px e páginas de [fragmentainerHeight] px
  /// (`double.infinity` = sem páginas: tudo numa só).
  FlowLayouter(
    this.tree,
    this.document,
    this.styled,
    this.context, {
    required this.spineIndex,
    required double contentWidth,
    required double fragmentainerHeight,
    this.originLeft = 0,
    this.originTop = 0,
    this.unpagedBreakGap = 0,
    this.riseLimit = double.infinity,
    this.toStrips = false,
    this.warmIntrinsics = true,
    this.enlargedTable,
  }) : chunkChars = context.chunkChars,
       contentWidth = _area(contentWidth),
       fragmentainerHeight = fragmentainerHeight == double.infinity
           ? double.infinity
           : _area(fragmentainerHeight) {
    if (enlargedTable?.measures case final measures?) {
      _intrinsic.addAll(measures.text);
    }
    _rootCtx = _Ctx(_Out(), paged: true);
    final root = tree.root;
    final wrapper = root is BlockBox
        ? root
        : BlockBox(
            node: root.node,
            style: -1,
            kind: BlockKind.anonymous,
            children: [root],
          );
    // Fundo da página: o do `html`; sem ele, o do `body` (propagado).
    final html = root.node > 0 ? document.tree.parentOf(root.node) : -1;
    final htmlStyle = html >= 0 && html < styled.elementStyles.length
        ? styled.elementStyles[html]
        : -1;
    // Sem cor nas páginas (N2): a cor é `ChapterColors.pageBackground`;
    // aqui só se decide se o fundo do `body` vai para a página.
    final propagated =
        !styled.hasBackground(htmlStyle) && styled.hasBackground(wrapper.style);
    _stack.add(
      _openBlock(
        _rootCtx,
        wrapper,
        0,
        this.contentWidth,
        suppressBackground: propagated,
      ),
    );
  }

  /// A árvore de caixas do capítulo.
  final BoxTree tree;

  /// O documento (SP3).
  final ParsedDocument document;

  /// O estilo (SP4).
  final StyledDocument styled;

  /// Dependências injetadas.
  final LayoutContext context;

  /// Item do spine (para as [DocumentPosition]).
  final int spineIndex;

  /// Largura da área de conteúdo (≥ 1).
  final double contentWidth;

  /// Altura de cada página (≥ 1 ou `double.infinity`).
  final double fragmentainerHeight;

  /// Canto esquerdo da área de conteúdo na página (F-08: o paginador passa
  /// a margem esquerda); os itens, as posições e o `clip` das páginas saem
  /// deslocados por ele.
  final double originLeft;

  /// Topo da área de conteúdo na página (a margem de cima).
  final double originTop;

  /// Sem páginas (`fragmentainerHeight` infinito — rolagem contínua, spec
  /// §8.1/F-24): uma quebra forçada (`break-before/after: page`…) depois de
  /// algum conteúdo vira este espaço vertical, em px, somado depois das
  /// margens pendentes (o paginador passa 2em da fonte da raiz).
  final double unpagedBreakGap;

  /// Sem páginas: o quanto o conteúdo seguinte pode subir (margem negativa)
  /// acima do ponto mais baixo a que o fluxo principal já chegou, em px; o
  /// que subiria mais desce ([DiagnosticCodes.layoutContentLimited]), como
  /// no topo de uma página. É o que deixa mostrar o começo de um capítulo
  /// antes do fim dele ([settledY]). Infinito: sem limite.
  final double riseLimit;

  /// Sem páginas: o conteúdo sai por [drainTo], não numa [FlowPage] no fim.
  final bool toStrips;

  /// Mede as larguras intrínsecas em unidades antes de abrir um bloco que
  /// pode pedi-las ([_startWarm], Task 16b). `false` só em testes: o
  /// caminho antigo (medidas no lugar), para comparar.
  @visibleForTesting
  final bool warmIntrinsics;

  /// A raiz de [tree] é uma tabela mostrada ampliada, centralizada se for mais
  /// estreita que a área.
  final EnlargedTable? enlargedTable;

  bool _isEnlarged(LayoutBox box) =>
      enlargedTable != null && identical(box, tree.root);

  TableLayouter _newTableLayouter(TableBox table) =>
      TableLayouter(table, _tableStyles, enlarged: _isEnlarged(table));

  /// Tamanho dos pedaços de parágrafo, em unidades UTF-16 (começa no de
  /// [LayoutContext.chunkChars]; o paginador recalibra entre passos pelo
  /// custo observado). Vale a partir do próximo pedaço.
  int chunkChars;

  late final TableStyles _tableStyles = TableStyles(
    styled,
    viewportWidth: context.viewportWidth,
    viewportHeight: context.viewportHeight,
    markerWidth: (item) => _markerWidths[(item.style, item.markerText!)] ??=
        _markerMetrics(item, item.markerText!).width,
  );

  /// Largura dos marcadores já medidos, por estilo e texto.
  final Map<(int, String), double> _markerWidths = {};
  late final _Ctx _rootCtx;

  final List<_Frame> _stack = [];
  final Queue<PageContent> _ready = Queue();
  bool _finished = false;
  LayoutClock? _clock;

  double _pageTop = 0;
  bool _pageHasContent = false;

  /// Cortes seguidos recuados para fatias de pintura sem conteúdo
  /// ([_paintedCut]).
  int _edgeRun = 0;

  /// Nós já relatados pelo teto de [_paintedCut].
  final Set<int> _edgeReported = {};
  DocumentPosition? _pageStart;

  final Map<InlineContentBox, InlineContentBox> _rewrites = Map.identity();

  /// Linhas mais largas que a página já relatadas, pela faixa delas no
  /// documento: os parágrafos anônimos de um mesmo bloco (antes e depois
  /// de um bloco embutido) contam o texto cada um do zero, e duas linhas
  /// podem começar no mesmo ponto (a primeira só com o recuo).
  final Set<NodeRange> _wideLines = {};

  /// Nós com margem/padding já limitados ([_keepInside]: um diagnóstico por
  /// nó).
  final Set<int> _limitedNodes = {};
  final Set<ImageBox> _unreadable = Set.identity();
  bool _svgReported = false;
  final Map<LayoutBox, (double, double)> _intrinsic = Map.identity();

  /// [_widestImage] e [_shrunkMin] de cada caixa já pedida: vazios enquanto
  /// nenhuma margem precisa ser reduzida.
  late final Map<LayoutBox, double> _imageWidths = Map.identity();
  late final Map<LayoutBox, double> _shrunkMins = Map.identity();

  /// Larguras intrínsecas medidas em unidades antes de abrir uma caixa
  /// ([_startWarm]); `null` fora disso.
  _Warmup? _warm;

  /// Caixas que já tiveram as larguras intrínsecas medidas em unidades
  /// (uma vez por caixa: o que ficou de fora é medido no lugar).
  final Set<LayoutBox> _warmed = Set.identity();

  /// Numa unidade de [_warmStep]: o espaçamento limitado só é anotado em
  /// [_warmLimited], não relatado.
  bool _warmQuiet = false;
  bool _warmLimited = false;
  final Map<TableBox, TableLayouter> _tableLayouters = Map.identity();

  /// Floats do fluxo principal adiados para a próxima página, em ordem.
  final Queue<_PendingFloat> _pendingFloats = Queue();

  /// Floats do fluxo principal que podem atravessar um corte de página.
  List<_TrackedFloat> _trackedFloats = [];

  /// Algum float do fluxo principal mudou (posto, retirado ou continuado)
  /// desde que a flag foi zerada: as linhas já medidas abaixo dali são
  /// refeitas.
  bool _floatsChanged = false;

  /// Maior fundo de um float do fluxo principal.
  double _flowFloatBottom = double.negativeInfinity;

  /// Início da página que só continua um float cortado (sem conteúdo novo).
  DocumentPosition? _carryStart;

  /// Pontos de corte da página corrente (Task 11), em `y` crescente.
  final List<_Candidate> _candidates = [];

  /// O último ponto oferecido (também quando não entrou em
  /// [_candidates] por a página ainda estar sem conteúdo).
  _Candidate? _lastOffer;

  /// Penalidades que os blocos fechados desde a última unidade deixam
  /// para o corte antes da próxima (`keepHeading`, `avoidAfter`).
  int _afterBits = 0;

  /// Blocos abertos do fluxo principal com `break-inside: avoid`.
  int _avoidDepth = 0;

  /// Um `break-after` forçado espera o próximo conteúdo.
  bool _forcedPending = false;

  /// Regras de fragmentação valem (fluxo paginado).
  bool get _fragmenting => fragmentainerHeight.isFinite;

  DocumentTree get _tree => document.tree;

  /// Unidades de trabalho feitas até agora (cada abrir/fechar bloco, pedaço
  /// de parágrafo, fase ou volta de tabela, cada corte de página com as
  /// entradas que ele fatia e as iterações do fragmentador de tabela):
  /// medida determinística do custo, para testes e fuzz (independe da
  /// máquina).
  int workUnits = 0;

  /// `true` depois que o último [step] devolveu [FlowEnd].
  bool get done => _finished && _ready.isEmpty;

  /// Avança o layout: devolve a próxima página pronta, [FlowPaused] se o
  /// orçamento de [budgetMicros] µs acabou antes (sempre depois de ao menos
  /// uma unidade de trabalho — um bloco aberto ou fechado, um pedaço de
  /// parágrafo, uma fase de tabela), ou [FlowEnd] no fim. Sem
  /// [budgetMicros], vai até a próxima página ou o fim.
  FlowStep step({int? budgetMicros}) {
    if (_ready.isNotEmpty) return FlowPage(_ready.removeFirst());
    if (_finished) return const FlowEnd();
    final clock = budgetMicros == null
        ? null
        : (_clock ??= context.clock ?? StopwatchClock());
    final start = clock?.elapsedMicros ?? 0;
    while (_stack.isNotEmpty || _warm != null) {
      _advance();
      if (_ready.isNotEmpty) return FlowPage(_ready.removeFirst());
      if (clock != null && clock.elapsedMicros - start >= budgetMicros!) {
        return const FlowPaused();
      }
    }
    _finish();
    if (_ready.isNotEmpty) return FlowPage(_ready.removeFirst());
    return const FlowEnd();
  }

  /// Faz exatamente uma unidade de trabalho (a mesma de [step]: um bloco
  /// aberto ou fechado, um pedaço de parágrafo, uma fase de tabela, uma
  /// página de tabela partida) e devolve a próxima página pronta,
  /// [FlowPaused] se nenhuma ficou pronta, ou [FlowEnd] no fim. O
  /// paginador (Task 12) controla o orçamento por fora, unidade a unidade,
  /// prevendo o custo da próxima por [nextUnitChars].
  FlowStep unit() {
    if (_ready.isNotEmpty) return FlowPage(_ready.removeFirst());
    if (_finished) return const FlowEnd();
    if (_stack.isNotEmpty || _warm != null) {
      _advance();
    } else {
      _finish();
    }
    if (_ready.isNotEmpty) return FlowPage(_ready.removeFirst());
    return _finished ? const FlowEnd() : const FlowPaused();
  }

  /// Unidades UTF-16 que a próxima unidade de trabalho vai medir (um pedaço
  /// de parágrafo: o restante do texto, até [chunkChars]); 0 para as
  /// unidades que não medem texto (abrir/fechar bloco, montar o parágrafo,
  /// fases de tabela; das larguras intrínsecas medidas em unidades, o
  /// texto da próxima caixa medida). Base da previsão de custo do
  /// paginador.
  int get nextUnitChars {
    if (_ready.isNotEmpty) return 0;
    final w = _warm;
    if (w != null) return w.nextChars;
    if (_stack.isEmpty) return 0;
    final f = _stack.last;
    if (f is! _ParagraphFrame || f.state < 2) return 0;
    final p = f.p;
    if (p == null) return 0;
    final rest = p.spec.text.length - f.resume;
    if (rest <= 0) return 0;
    return math.min(rest, math.max(1, chunkChars));
  }

  /// Fim do fluxo: floats que sobram e a última página.
  void _finish() {
    _finished = true;
    if (fragmentainerHeight.isFinite) {
      // Floats adiados e floats cortados que passam da última página.
      while (_pendingFloats.isNotEmpty ||
          _trackedFloats.any(
            (t) => t.bottom > _pageTop + fragmentainerHeight + _epsilon,
          )) {
        _skipEmptyPages();
        _cut(_pageTop + fragmentainerHeight);
      }
    }
    if (toStrips) return;
    final out = _rootCtx.out;
    if (_pageHasContent || out.entries.any((e) => e != null)) {
      final h = fragmentainerHeight.isFinite
          ? fragmentainerHeight
          : math.max(1.0, math.max(_rootCtx.y, _flowFloatBottom) - _pageTop);
      _emitPage(h);
    }
  }

  /// No fim do fluxo, com a página atual vazia, nenhum float cortado
  /// atravessando o fim dela e o primeiro float adiado começando (pela
  /// origem no fluxo, que ele nunca sobe — N2) várias páginas abaixo:
  /// avança [_pageTop] pela grade de páginas até a anterior à dele. As
  /// páginas puladas sairiam vazias (não são emitidas), então o resultado
  /// é o mesmo de cortar uma a uma — sem o laço proporcional à distância
  /// (margem de 1e9 px numa página de 1 px: 1e9 cortes; Task 17).
  void _skipEmptyPages() {
    final h = fragmentainerHeight;
    if (_pendingFloats.isEmpty ||
        _pageHasContent ||
        _stack.isNotEmpty ||
        _rootCtx.out.entries.any((e) => e != null) ||
        _rootCtx.out.positions.isNotEmpty ||
        _trackedFloats.any((t) => t.bottom > _pageTop + h + _epsilon)) {
      return;
    }
    final pages = (_pendingFloats.first.minY - _pageTop) / h;
    if (!pages.isFinite || pages < 2) return;
    _pageTop += (pages.floor() - 1) * h;
  }

  // ------------------------------------------------------ rolagem em partes

  /// O ponto mais baixo a que o fluxo principal já chegou.
  double _low = 0;
  double _lowest() {
    final y = _rootCtx.y;
    if (y > _low) _low = y;
    return _low;
  }

  /// O topo acima do qual nada entra no fluxo principal: o da página ou, sem
  /// páginas, o de [riseLimit].
  double get _ceiling => riseLimit == double.infinity
      ? _pageTop
      : math.max(_pageTop, _lowest() - riseLimit);

  /// O que [riseLimit] deixa subir. Sem o topo do capítulo, que só segura a
  /// caixa: o conteúdo dela que passa dele não muda faixa publicada nenhuma.
  double get _limit => _lowest() - riseLimit;

  /// Entradas do fluxo principal já entregues, a ordem de pintura das que
  /// eram lugares reservados e as que ganharam tamanho depois.
  int _drained = 0;
  final Map<int, int> _slotOrders = {};
  final List<(int, BoxDecorationItem)> _lateBoxes = [];

  /// O capítulo tem marcador de lista.
  bool get hasMarkers {
    final stack = <LayoutBox>[tree.root];
    while (stack.isNotEmpty) {
      switch (stack.removeLast()) {
        case final BlockBox b:
          if (b.kind == BlockKind.listItem && b.markerText != null) {
            return true;
          }
          stack.addAll(b.children);
        case FloatBox(:final content):
          stack.add(content);
        case TableBox(:final rows, :final caption):
          stack.addAll(rows);
          if (caption != null) stack.add(caption);
        case TableRowBox(:final cells):
          stack.addAll(cells);
        case InlineContentBox(:final segments):
          for (final s in segments) {
            if (s is AtomicSegment) stack.add(s.box);
          }
        case ImageBox():
          break;
      }
    }
    return false;
  }

  /// Até onde o fluxo principal já desceu, na faixa contínua (com
  /// [originTop]).
  double get reachedY => originTop + _lowest();

  /// O fim do conteúdo posto, na faixa contínua.
  double get contentBottom =>
      originTop + math.max(1.0, math.max(_rootCtx.y, _flowFloatBottom));

  /// Já há conteúdo que dá o início do capítulo ([contentStart]).
  bool get hasStart => _pageStart != null || _carryStart != null;

  /// O início do capítulo: o do primeiro conteúdo.
  DocumentPosition get contentStart =>
      _pageStart ??
      _carryStart ??
      DocumentPosition(spineIndex, tree.root.node, 0);

  /// Nada que ainda vai ser posto muda o que está acima daqui, na faixa
  /// contínua (com [riseLimit]). Além do limite de subida, seguram as caixas
  /// abertas cujo desenho em cima depende do que falta: o marcador de lista
  /// por pôr, o canto arredondado que a altura ainda pode encolher (e a
  /// curva do pé) e a borda esquerda tracejada, traçada do pé para o topo.
  double get settledY {
    final floor = _lowest() - riseLimit;
    var y = floor;
    for (final f in _stack) {
      if (f is _ParagraphFrame && !f.ceiling.isNaN) y = math.min(y, f.ceiling);
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.top.isNaN) {
        continue;
      }
      if (f.marker != null) y = math.min(y, f.top);
      if (f.slot < 0) continue;
      final s = f.style!;
      final (w, style) = _borderProps[3];
      if (_nonNegative(_length(s[w], double.nan)) > 0) {
        final line = _keyword(s, style, CssKeywords.none);
        if (line == CssKeywords.dashed || line == CssKeywords.dotted) {
          y = math.min(y, f.top);
        }
      }
      var radius = 0.0;
      for (final p in _radiusProps) {
        radius = math.max(radius, _nonNegative(_length(s[p], f.width)));
      }
      if (radius > 0) {
        y = math.min(
          y,
          floor - f.top >= 2 * f.width
              ? floor - math.min(radius, f.width)
              : f.top,
        );
      }
    }
    return originTop + y;
  }

  /// A primeira posição do que está em montagem e ainda não foi posto: um
  /// float, uma tabela, um átomo em linha ou o resto do parágrafo aberto;
  /// `null` se nada.
  ({int node, int offset})? get pendingStart {
    for (final f in _stack) {
      switch (f) {
        case _BlockFrame():
          if (!identical(f.ctx, _rootCtx)) return _startOf(f.box);
        case _ParagraphFrame():
          return f.state < 2 ? _startOf(f.box) : _resumeOf(f);
        case _TableFrame():
          return _startOf(f.table);
        case _SplitFrame():
          break;
      }
    }
    return null;
  }

  /// Passa a [cutter] o que o fluxo principal pôs desde a última vez, com as
  /// posições finais ([toStrips]). Cada entrada é entregue uma vez e
  /// esquecida.
  void drainTo(StripCutter cutter) {
    final out = _rootCtx.out;
    final entries = out.entries;
    for (final (slot, item) in _lateBoxes) {
      if (!cutter.hasContent) {
        cutter.hasContent = _paintsIn(
          _moved(item, originLeft, originTop, 0) as BoxDecorationItem,
          originTop,
          double.infinity,
        );
      }
      cutter.addLateBox(
        _slotOrders.remove(slot)!,
        item,
        dx: originLeft,
        dy: originTop,
      );
    }
    _lateBoxes.clear();
    final height = _finished ? contentBottom - originTop : double.infinity;
    final embeds = <(_Out, double, double)>[];
    void paint(PaintItem item, _Out from, double dx, double dy) {
      final order = cutter.nextOrder++;
      switch (item) {
        case TextLinesItem(:final paragraph):
          cutter
            ..hasContent = true
            ..add(
              order,
              item,
              dx: dx,
              dy: dy,
              paragraph: from.paragraphs[paragraph],
              source: from.sources[paragraph],
            );
        case TableRegionItem():
          // Não pinta: não conta como conteúdo.
          // Com limite de subida, quem a recorta no fim do capítulo é sempre
          // o cortador, tenha ela saído antes do fim ou não.
          final part = _regionOnPage(
            item,
            dx,
            dy,
            riseLimit == double.infinity ? height : double.infinity,
          );
          if (part != null) cutter.add(order, part);
        case BoxDecorationItem():
          if (!cutter.hasContent) {
            final moved = _moved(item, dx, dy, 0) as BoxDecorationItem;
            cutter.hasContent = _paintsIn(moved, originTop, originTop + height);
          }
          cutter.add(order, item, dx: dx, dy: dy);
        case ImageItem() || ListMarkerItem():
          cutter
            ..hasContent = true
            ..add(order, item, dx: dx, dy: dy);
      }
    }

    final stack = <_Flatten>[];
    void open(_Embed e, double x, double y, {required bool here}) {
      if (e.solid && !_blank(e.fragment)) cutter.hasContent = true;
      final inPlace = here && !e.continuation;
      // A ordem das somas é a de [_emitPage]: o último dígito decide a faixa
      // do que cai na divisa de duas.
      final dx = x + (e.dx + _pageShift(e, x + e.dx));
      final dy =
          y + (e.dy + (inPlace ? _pageShiftV(e, y + e.dy, height) : 0.0));
      cutter.paragraphs += e.fragment.paragraphs.length;
      embeds.add((e.fragment, dx, dy));
      stack.add(_Flatten(e.fragment, dx, dy, 0)..here = inPlace);
    }

    for (; _drained < entries.length; _drained++) {
      final entry = entries[_drained];
      if (entry == null) {
        _slotOrders[_drained] = cutter.nextOrder++;
        continue;
      }
      entries[_drained] = null;
      if (entry is PaintItem) {
        paint(entry, out, originLeft, originTop);
        continue;
      }
      open(
        entry as _Embed,
        originLeft,
        originTop,
        here: entry.anchor >= -_epsilon,
      );
      while (stack.isNotEmpty) {
        final top = stack.last;
        final list = top.out.entries;
        if (top.index >= list.length) {
          stack.removeLast();
          continue;
        }
        final e = list[top.index++];
        if (e is PaintItem) {
          paint(e, top.out, top.dx, top.dy);
        } else if (e is _Embed) {
          open(e, top.dx, top.dy, here: top.here);
        }
      }
      for (final (fragment, dx, dy) in embeds) {
        for (final p in fragment.positions) {
          cutter.addPosition(
            p,
            dx: dx,
            dy: dy,
            paragraph: p is _LayoutSpan ? p.measured : null,
            embedded: true,
          );
        }
        if (fragment.positions.isNotEmpty) cutter.hasContent = true;
      }
      embeds.clear();
    }
    final positions = out.positions;
    if (positions.isEmpty) return;
    cutter.hasContent = true;
    for (final p in positions) {
      cutter.addPosition(
        p,
        dx: originLeft,
        dy: originTop,
        paragraph: p is _LayoutSpan ? p.measured : null,
      );
    }
    positions.clear();
  }

  /// Parágrafos do fluxo principal já postos (sem os dos embutidos).
  int get rootParagraphs => _rootCtx.out.paragraphs.length;

  /// Põe em [cutter], nas faixas ainda abertas até [strip], as caixas do
  /// fluxo principal que não fecharam, com uma altura provisória que passa
  /// do pé de [strip]: o desenho até ali é o final ([settledY]).
  void drainOpenBoxes(StripCutter cutter, int strip) {
    for (final f in _stack) {
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.top.isNaN) {
        continue;
      }
      final order = _slotOrders[f.slot];
      if (order == null) continue;
      final foot = (strip + 1) * cutter.stripHeight - originTop;
      final item = _boxOf(f, foot + 2 * f.width + cutter.stripHeight);
      if (item != null) {
        cutter.addLateBox(
          order,
          item,
          dx: originLeft,
          dy: originTop,
          upTo: strip,
        );
      }
    }
  }

  // ------------------------------------------------------------- despacho

  void _advance() {
    workUnits++;
    final w = _warm;
    if (w != null) {
      _warmStep(w);
      return;
    }
    final f = _stack.last;
    switch (f) {
      case _BlockFrame():
        if (f.child < f.children.length && _pastLocalCap(f.ctx)) {
          _reportPastCap(f.ctx, f.box, _startOf(f.children[f.child]));
          f.child = f.children.length;
        }
        if (f.child < f.children.length) {
          final child = f.children[f.child];
          // As larguras intrínsecas do filho primeiro, em unidades; ele abre
          // depois delas.
          if (_startWarm(
            child,
            f.ctx.absMax + f.contentLeft,
            f.contentWidth,
            floats: f.floats,
          )) {
            return;
          }
          f.child++;
          _openChild(f, child);
        } else {
          _breakRulesOnClose(f);
          _closeBlock(f);
          _stack.removeLast();
        }
      case _ParagraphFrame():
        _advanceParagraph(f);
      case _TableFrame():
        _advanceTable(f);
      case _SplitFrame():
        _advanceSplit(f);
    }
  }

  void _openChild(_BlockFrame parent, LayoutBox child) {
    final ctx = parent.ctx;
    if (_fragmenting && identical(ctx, _rootCtx)) {
      // Quebra forçada: `break-after` do que fechou antes ou
      // `break-before` deste filho (sem página em branco, §4).
      var forced = _forcedPending;
      if (child is BlockBox || child is TableBox || child is ImageBox) {
        forced |= _forced(_own(child), PropertyId.breakBefore);
      }
      if (forced) {
        _forcedPending = false;
        _forcedBreak();
      }
    }
    if (!_fragmenting && identical(ctx, _rootCtx)) {
      var forced = _forcedPending;
      if (child is BlockBox || child is TableBox || child is ImageBox) {
        forced |= _forced(_own(child), PropertyId.breakBefore);
      }
      _forcedPending = false;
      if (forced &&
          _pageHasContent &&
          unpagedBreakGap.isFinite &&
          unpagedBreakGap > 0) {
        _resolve(ctx);
        ctx.y += unpagedBreakGap;
      }
    }
    switch (child) {
      case InlineContentBox():
        _stack.add(_ParagraphFrame(ctx, child, parent));
      case TableBox():
        _stack.add(
          _TableFrame(
            ctx,
            child,
            _isEnlarged(child)
                ? (_Edges()
                    ..mlAuto = true
                    ..mrAuto = true)
                : _keptEdges(
                    child,
                    parent.contentWidth,
                    outerMin: ctx.absMin + parent.contentLeft,
                    outerMax: ctx.absMax + parent.contentLeft,
                    overhang: identical(ctx, _rootCtx),
                  ),
            parent.contentLeft,
            parent.contentWidth,
            floats: parent.floats,
          ),
        );
      case BlockBox():
        _stack.add(
          _openBlock(
            ctx,
            child,
            parent.contentLeft,
            parent.contentWidth,
            outer: parent.floats,
          ),
        );
      case ImageBox():
        _blockImage(parent, child);
      case FloatBox():
        _openFloat(parent, child);
      case TableRowBox():
        break;
    }
  }

  // --------------------------------------------------------------- blocos

  /// Abre o bloco [box] num contêiner de conteúdo em [cl] com [cw] px.
  ///
  /// [root]: raiz de um contexto local (`inline-block`, legenda): a caixa
  /// de borda fica em (0, 0) e as margens vão para quem embute. [plain]:
  /// conteúdo de célula (sem margens, bordas nem padding próprios — a
  /// tabela cuida deles). [shrink]: largura `auto` shrink-to-fit. [outer]:
  /// floats do contexto em que o bloco está (para `clear` e, se o bloco
  /// forma contexto próprio, para ficar ao lado ou abaixo deles).
  _BlockFrame _openBlock(
    _Ctx ctx,
    BlockBox box,
    double cl,
    double cw, {
    bool root = false,
    bool plain = false,
    bool shrink = false,
    bool suppressBackground = false,
    void Function(_Fragment)? deliver,
    FloatContext? outer,
    double outerMin = 0,
    double outerMax = 0,
    bool atom = false,
  }) {
    // Bloco de `clear` de um `<br>` ou pseudo-elemento: só o `clear` do
    // estilo vale (sem caixa própria; Ruling T17e, I1).
    final clearance = box.kind == BlockKind.clearance;
    final s = plain || clearance ? null : _own(box);
    final e = _edges(s, cw);
    final kind = box.kind;
    final bfc = root || plain || _ownContext(box, s);
    if (!root && (!plain || clearance)) {
      _addMargin(ctx, e.mt);
      if (outer != null) {
        final clear = _clearOf(clearance ? _own(box) : s);
        // `clear` e um bloco de contexto próprio (que pode atravessar a
        // página) vêm depois dos floats adiados do seu contexto.
        final side = bfc ? CssKeywords.both : clear;
        if (side != CssKeywords.none && _hasPending(ctx, outer, side)) {
          _resolve(ctx);
          _flushPending(outer, side);
        }
        if (clear != CssKeywords.none && !outer.isEmpty) {
          final y = outer.clearY(clear);
          if (y > ctx.y + ctx.strutPos + ctx.strutNeg) {
            _resolve(ctx);
            // O limite de subida pode tê-lo deixado abaixo dos floats.
            ctx.y = _limited(ctx) ? math.max(ctx.y, y) : y;
          }
        }
        if (bfc && !outer.isEmpty) {
          // Não se sobrepõe a nenhum float vivo do contexto, nem aos que
          // começam mais abaixo (a altura do bloco ainda não é conhecida):
          // ao lado, se couber, ou abaixo.
          _resolve(ctx);
          final fit = outer.fit(
            ctx.y,
            _bfcMinWidth(box, s, cw),
            double.infinity,
            containerLeft: cl,
            containerWidth: cw,
          );
          ctx.y = fit.y;
          cl += fit.slot.left;
          cw = fit.slot.width;
        }
      }
    }
    // Posição absoluta possível do contêiner: no fluxo, a do contexto mais
    // `cl`; raiz de contexto local, a dada por quem a abre ([outerMin] —
    // [outerMax]); num átomo em linha, a posição na linha só se sabe ao
    // embuti-lo ([_placeholders]).
    if (!plain) {
      _keepInside(
        box,
        e,
        cw,
        outerMin: root ? outerMin : ctx.absMin + cl,
        outerMax: root ? outerMax : ctx.absMax + cl,
        atom: atom,
        autoWidth:
            (!root || (shrink && !atom)) &&
            _keyword(s, PropertyId.width, CssKeywords.auto) == CssKeywords.auto,
      );
    }
    double bbw;
    if (plain) {
      bbw = _nonNegative(cw);
    } else if (shrink) {
      final (mn, mx) = _borderBoxIntrinsic(box);
      // Margens `auto` de uma caixa shrink-to-fit valem 0 (CSS 2.1
      // §10.3.9): o `inline-block` não ocupa a linha inteira.
      bbw = _blockWidth(s, e, cw, shrinkMin: mn, shrinkMax: mx);
    } else {
      bbw = _blockWidth(s, e, cw);
    }
    if (!plain && bbw.isFinite) {
      // A caixa de borda não passa da borda direita da página (largura
      // explícita, padding enorme, float empurrado): primeiro a margem
      // esquerda, depois a largura até a área mínima do conteúdo (a
      // largura mínima dele — Ruling r7), o padding e a borda da direita e
      // da esquerda, e só então a área abaixo dela, até 1 px (Task 21b,
      // I2).
      double rightMax() {
        if (atom) {
          // O átomo cabe no espaço da linha até a borda direita da página
          // (a partir do começo da área do bloco, onde as linhas depois da
          // primeira começam).
          return outerMax + bbw;
        }
        if (root) {
          final w = cw.isFinite ? cw : 0.0;
          return math.max(outerMax + w - e.mr, outerMax + e.ml + bbw);
        }
        return ctx.absMax + cl + e.ml + bbw;
      }

      var over = _intoSpan(
        box.node,
        0,
        rightMax(),
        'box wider than the page: reduced to fit in it',
      ).down;
      if (over > 0 && !atom && e.ml > 0) {
        e.ml -= math.min(e.ml, over);
        over = math.max(0.0, rightMax() - contentWidth);
      }
      if (over > 0) {
        final need = _areaFor(box, bbw - e.h - over, atom: atom);
        final cut = math.min(over, math.max(0.0, bbw - e.h - need));
        bbw -= cut;
        over -= cut;
        double take(double v) {
          if (v <= 0 || over <= 0) return v;
          final t = math.min(v, over);
          over -= t;
          bbw -= t;
          return v - t;
        }

        e
          ..pr = take(e.pr)
          ..br = take(e.br)
          ..pl = take(e.pl)
          ..bl = take(e.bl);
        if (over > 0) bbw -= math.min(over, math.max(0.0, bbw - e.h - 1));
      }
    }
    final left = root || plain ? 0.0 : cl + e.ml;
    if (root) {
      // A origem do contexto local é a caixa de borda: onde ela pode ficar
      // no contêiner (mais à esquerda: a margem esquerda; mais à direita:
      // encostada na borda direita).
      // Átomo em linha: a posição na linha só se sabe ao embuti-lo — no
      // mínimo, o começo possível da linha com a margem dele (nunca antes
      // da página); a página o ajusta ao ser montada ([_pageShift]).
      if (atom) ctx.inAtom = true;
      ctx
        ..absMin = atom ? math.max(0.0, outerMin + e.ml) : outerMin + e.ml
        // Átomo: só o mínimo vale (as travas da direita dentro dele não
        // valem; a página o ajusta ao ser montada).
        ..absMax = atom
            ? ctx.absMin
            : math.max(
                outerMax + e.ml,
                outerMax + (cw.isFinite ? cw : 0) - e.mr - bbw,
              );
    }
    final f = _BlockFrame(
      ctx,
      box,
      s,
      e,
      left: left,
      width: bbw,
      contentLeft: left + e.bl + e.pl,
      contentWidth: _nonNegative(bbw - e.h),
      bfc: bfc,
      local: root || plain,
      minHeight: _minBorderBoxHeight(s, e),
      deliver: deliver,
      floats: bfc || outer == null ? FloatContext() : outer,
    )..suppressBackground = suppressBackground;
    if (_fragmenting && identical(ctx, _rootCtx) && !root && !plain) {
      f
        ..avoidInside = _avoids(s, PropertyId.breakInside)
        ..avoidBefore = _avoids(s, PropertyId.breakBefore);
      if (f.avoidInside) _avoidDepth++;
    }
    if (root || plain) {
      f.top = 0;
      ctx.y = e.bt + e.pt;
    } else {
      if (e.bt > 0 || e.pt > 0 || bfc) {
        _resolve(ctx);
        f.top = ctx.y;
        ctx.y += e.bt + e.pt;
      } else {
        ctx.unresolved++;
      }
    }
    if (!plain && _decorated(s, box.style)) f.slot = ctx.out.reserve();
    final marker = box.markerText;
    if (kind == BlockKind.listItem && marker != null && marker.isNotEmpty) {
      f
        ..marker = marker
        ..markerInside =
            _keyword(s, PropertyId.listStylePosition, CssKeywords.outside) ==
            CssKeywords.inside;
      ctx.pendingMarkers++;
      if (f.markerInside) ctx.pendingInside++;
    }
    return f;
  }

  /// Margens, borda e padding de [e] (caixa [box] num contêiner de [cw] px
  /// cuja borda esquerda fica, na página, entre [outerMin] e [outerMax])
  /// trazidos para a página ([_intoSpan]): a margem esquerda negativa até a
  /// borda esquerda dela (não num átomo em linha, cuja posição só se sabe
  /// ao embuti-lo); margem, padding e borda da esquerda até sobrar 1 px de
  /// área no contêiner e na página (a margem primeiro); a margem direita
  /// negativa até a borda direita da página. Vale para blocos, floats,
  /// `inline-block`, legendas, tabelas e imagens (Task 21b, I2).
  ///
  /// O texto nunca passa das margens do livro: a palavra larga quebra na
  /// coluna (#109, #112). Só a tabela do fluxo principal ([overhang]) avança
  /// sobre elas, se não cobrir nada ([_overhang]).
  void _keepInside(
    LayoutBox box,
    _Edges e,
    double cw, {
    required double outerMin,
    required double outerMax,
    bool atom = false,
    bool autoWidth = false,
    bool overhang = false,
  }) {
    const what =
        'margin/padding that put content outside the page: reduced to keep '
        'it inside';
    final node = box.node;
    // Esquerda: a caixa de borda não começa antes da página.
    if (!atom && outerMin.isFinite) {
      final up = _intoSpan(node, outerMin + e.ml, 0, what).up;
      if (up > 0) e.ml += up;
    }
    if (!cw.isFinite) return;
    // O que o conteúdo pede, se margens, bordas e padding deixam [available].
    double need(double available) => _areaFor(box, available, atom: atom);

    double take(double v, double Function() left, void Function(double) set) {
      if (v <= 0) return v;
      final t = math.min(v, left());
      set(t);
      return v - t;
    }

    void reduceLeft(double excess) {
      var x = excess;
      double sub(double v) => take(v, () => x, (t) => x -= t);
      e
        ..ml = sub(e.ml)
        ..pl = sub(e.pl)
        ..bl = sub(e.bl);
      if (x > 0 && autoWidth) {
        e
          ..mr = sub(e.mr)
          ..pr = sub(e.pr)
          ..br = sub(e.br);
      }
    }

    // Quanto a tabela passa do contêiner, sobre as margens de fora.
    final over = box is TableBox && !atom
        ? _overhang(box, e, cw, outerMin, outerMax, what, advance: overhang)
        : 0.0;
    // Página: o começo da área mais a área mínima cabem até a borda direita.
    if (outerMax.isFinite && !atom) {
      final begin = outerMax + e.ml + e.bl + e.pl;
      if (begin > _epsilon) {
        final down = _intoSpan(
          node,
          0,
          begin + need(contentWidth - begin),
          what,
        ).down;
        if (down > 0) reduceLeft(down);
      }
    }
    // Contêiner: margens, bordas e padding deixam a área mínima nele (o que
    // não cabe nem assim passa do contêiner, mas fica na página — acima).
    double pos(double v) => v > 0 ? v : 0;
    final edges =
        pos(e.ml) +
        pos(e.bl) +
        pos(e.pl) +
        (autoWidth ? pos(e.mr) + pos(e.br) + pos(e.pr) : 0);
    if (edges > _epsilon) {
      final down = _intoSpan(
        node,
        0,
        edges + math.min(need(cw + over - edges), cw + over),
        what,
        right: math.max(0.0, cw + over),
      ).down;
      if (down > 0) reduceLeft(down);
    }
    // Direita: a margem direita negativa não estende a caixa (largura
    // `auto`, tabela) além da borda direita da página — a trava da largura
    // em [_openBlock] não alcança a tabela nem o que ela põe nas células
    // (Ruling r7, caso da semente 11). O átomo é limitado em [_atom].
    if (!atom && outerMax.isFinite && e.mr < 0) {
      final down = _intoSpan(node, 0, outerMax + cw - e.mr, what).down;
      if (down > 0) e.mr = math.min(0.0, e.mr + down);
    }
  }

  /// Uma tabela cujo conteúdo não cabe no espaço entre as margens [e] dela,
  /// num contêiner de [cw] px (posição na página: [_keepInside]), mas cabe na
  /// página: cede as margens dela, e depois, com [advance], avança sobre as
  /// de fora, se não cobrir nada ([_nothingAround]). Primeiro no fim da
  /// linha, para começar alinhada ao texto. Devolve quanto passou do
  /// contêiner, com um diagnóstico [what]. A que não avança, ou não cabe nem
  /// na página, fica no contêiner, com as colunas reduzidas.
  double _overhang(
    TableBox box,
    _Edges e,
    double cw,
    double outerMin,
    double outerMax,
    String what, {
    required bool advance,
  }) {
    // A margem negativa já usou parte da de fora.
    final start = math.max(0.0, outerMin + math.min(0.0, e.ml));
    final end = math.max(
      0.0,
      contentWidth - outerMax - cw + math.min(0.0, e.mr),
    );
    // Nada a ceder: a tabela é medida ao ser montada, como sempre.
    if (start + end <= _epsilon && e.ml <= 0 && e.mr <= 0) return 0;
    final width = _tableMin(box);
    var miss = width - (cw - e.ml - e.mr);
    if (miss <= _epsilon || width > contentWidth + _epsilon) return 0;
    _reportLimited(box.node, what);
    final rtl =
        _keyword(_own(box), PropertyId.direction, CssKeywords.ltr) ==
        CssKeywords.rtl;
    void yieldEdge(bool left, double room) {
      final v = math.min(miss, room);
      if (v <= 0) return;
      miss -= v;
      if (left) {
        e.ml -= v;
      } else {
        e.mr -= v;
      }
    }

    yieldEdge(rtl, rtl ? e.ml : e.mr);
    yieldEdge(!rtl, rtl ? e.mr : e.ml);
    if (miss <= _epsilon || !advance) return 0;
    if (miss > start + end + _epsilon || !_nothingAround(e)) return 0;
    final over = miss;
    yieldEdge(rtl, rtl ? start : end);
    yieldEdge(!rtl, rtl ? end : start);
    // Já sem folga para centralizar: a posição sai das margens.
    e
      ..mlAuto = false
      ..mrAuto = false;
    return over - miss;
  }

  /// Uma caixa do fluxo principal (margens [e]) que passe do contêiner, a
  /// partir de onde o fluxo está, não cobre nada: nenhum float vivo ou
  /// adiado, em nenhum contexto aberto, nenhum bloco aberto com borda ou
  /// fundo que ela atravessaria, nem marcador de lista à espera da linha.
  bool _nothingAround(_Edges e) {
    if (_pendingFloats.isNotEmpty) return false;
    final y = _rootCtx.y + _rootCtx.strutNeg + math.min(0.0, e.mt);
    for (final f in _stack) {
      if (f is! _BlockFrame) continue;
      if (f.marker != null || _paints(f)) return false;
      if (f.floats.maxBottom > y + _epsilon) return false;
    }
    return true;
  }

  /// A largura mínima do conteúdo da tabela [box], sem as larguras
  /// declaradas (dela, das colunas e das células): elas cedem antes.
  double _tableMin(TableBox box) {
    final (declared, _) = _contentIntrinsic(box);
    return _tableLayouters[box]?.minContentWidth ?? declared;
  }

  /// A área que o conteúdo de [box] pede, se margens, bordas e padding deixam
  /// [available] px: o que passa disso é tirado deles. Do bloco, a do texto
  /// ([_textArea]); da tabela, da imagem e do átomo em linha ([atom]), a
  /// largura mínima, com as imagens encolhidas se são elas que não cabem.
  double _areaFor(LayoutBox box, double available, {required bool atom}) {
    if (!atom && box is BlockBox) return _textArea(box, available);
    final s = _own(box);
    return _shrunkArea(box, s, available, _minArea(box, s));
  }

  /// A área mínima do conteúdo de [box] (estilo [s]): a largura mínima
  /// dele, no mínimo 1em, até a página inteira (Ruling r7).
  double _minArea(LayoutBox box, ComputedStyle? s) {
    final em = math.min(_emOf(s), contentWidth);
    final mn = switch (box) {
      TableBox() => _tableMin(box),
      _ => _hasEntry(box) ? _contentIntrinsic(box).$1 : 0.0,
    };
    return math.min(contentWidth, math.max(em, mn));
  }

  /// A área mínima de [box] quando a natural ([natural], de [_minArea]) não
  /// cabe em [available] px (algo seria reduzido): se é por causa de uma
  /// imagem, ela encolhe até a coluna, e só as margens, bordas e padding dela
  /// contam ([_shrunkMin]).
  double _shrunkArea(
    LayoutBox box,
    ComputedStyle? s,
    double available,
    double natural,
  ) {
    if (natural <= available + _epsilon) return natural;
    if (_widestImage(box) <= available + _epsilon) return natural;
    final em = math.min(_emOf(s), contentWidth);
    return math.min(natural, math.max(em, _shrunkMin(box)));
  }

  /// Coluna de texto, em em, abaixo da qual as margens cedem.
  static const double _minColumn = 4;

  /// Até onde [_columnFor] olha antes de dar a coluna mínima: caixas, e
  /// unidades UTF-16 de texto (o menor pedaço de parágrafo que o paginador
  /// pede numa unidade).
  static const int _columnBoxes = 32;
  static const int _columnChars = 200;

  /// A área mínima de um bloco: 1em, sem medir nada. Só numa coluna
  /// estreita — menos que [_minColumn], em que o texto sairia letra a letra,
  /// ou que meia página, em que um título de dentro pode sair assim — ela vai
  /// até a palavra mais larga caber ou a coluna chegar a [_minColumn].
  ///
  /// O em é no mínimo o de um texto comum: os blocos de dentro podem ter
  /// fonte maior que a deste, e uma coluna de largura quase zero os perderia.
  double _textArea(BlockBox box, double available) {
    final em = math.max(_emOf(_own(box)), _emOf(null));
    final least = math.min(em, contentWidth);
    if (available >= math.max(_columnOf(em), contentWidth / 2) - _epsilon) {
      return least;
    }
    return math.max(least, _columnFor(box, available));
  }

  /// [_minColumn] de uma fonte de [em] px, até a página.
  double _columnOf(double em) => math.min(_minColumn * em, contentWidth);

  /// A largura que o conteúdo de [box] pede numa coluna de [available] px:
  /// de cada parágrafo, a mínima, com as imagens encolhidas, até
  /// [_minColumn] na fonte dele. Olha só o começo do bloco ([_columnBoxes],
  /// [_columnChars]): a abertura custa o mesmo num capítulo inteiro e em
  /// blocos aninhados, e não depende de como o fluxo foi fatiado. O que não
  /// foi visto, a tabela e o `inline-block` pedem [_minColumn].
  double _columnFor(BlockBox box, double available) {
    var widest = 0.0;
    var boxes = _columnBoxes;
    var chars = _columnChars;
    double limit(BlockBox b) =>
        _columnOf(math.max(_emOf(_own(b)), _emOf(null)));
    // Cada caixa com a coluna mínima do bloco em que está.
    final stack = <(LayoutBox, double)>[(box, limit(box))];
    while (stack.isNotEmpty) {
      final (b, column) = stack.removeLast();
      if (boxes-- == 0) return math.max(widest, column);
      switch (b) {
        case BlockBox(:final children):
          final own = limit(b);
          // Mais filhos que isto não chegam a ser olhados.
          for (
            var i = math.min(children.length, _columnBoxes) - 1;
            i >= 0;
            i--
          ) {
            final c = children[i];
            stack.add((c is FloatBox ? c.content : c, own));
          }
        case InlineContentBox(:final segments):
          // Já tem a coluna mínima dele, ou outro já pediu mais.
          if (column <= math.max(available, widest) + _epsilon) continue;
          chars = _charsLeft(segments, chars);
          if (chars < 0) return math.max(widest, column);
          widest = math.max(widest, math.min(column, _shrunkMin(b)));
        case TableBox():
          widest = math.max(widest, column);
        default:
          break;
      }
    }
    return widest;
  }

  /// O que sobra de [left] depois do texto de [segments]; negativo se não
  /// basta ou se há uma caixa em linha que não é imagem.
  static int _charsLeft(List<InlineSegment> segments, int left) {
    var n = left;
    for (final s in segments) {
      switch (s) {
        case TextSegment(:final start, :final end):
          n -= end - start;
        case GeneratedTextSegment(:final text):
          n -= text.length;
        case RubySegment(:final base, :final annotation):
          n = _charsLeft(base, n - annotation.length);
        case AtomicSegment(:final box) when box is! ImageBox:
          return -1;
        default:
          n--;
      }
      if (n < 0) return -1;
    }
    return n;
  }

  /// 1em de [s] (o `font-size`; 16 sem estilo).
  double _emOf(ComputedStyle? s) {
    if (s == null) return 16;
    final v = _length(s[PropertyId.fontSize], double.nan);
    return v.isFinite && v > 0 ? v : 16;
  }

  /// A trava vertical comum (Ruling T17c), simétrica a [_intoSpan]: um
  /// fragmento cujo topo, em coordenadas ABSOLUTAS do fluxo principal,
  /// fica em [top] desce o que for preciso para não começar acima do topo
  /// da área da página ([_pageTop]) — com `layout.contentLimited` em
  /// [node]. No meio da página não age: margem negativa que não tira nada
  /// da página fica como está. Um contexto local (float, célula) é travado
  /// por quem o põe no fluxo principal, com a posição conhecida e olhando
  /// o conteúdo inteiro dele, aninhado inclusive ([_deepV] em
  /// [_tryPlaceFloat] e nos itens das células, [_itemsOf]), átomos em
  /// linha e legendas inclusive; no fluxo principal, a linha com átomos
  /// ([_lineRise]) e a tabela com legenda descem do mesmo modo. A página
  /// só move algo ao ser montada como rede de segurança ([_pageShiftV]).
  double _intoPageV(int node, double top, String message) {
    final up = _ceiling - top;
    if (up <= _epsilon) return 0;
    _reportLimited(node, message);
    return up;
  }

  /// [ctx] é o fluxo principal com limite de subida ([riseLimit]).
  bool _limited(_Ctx ctx) =>
      riseLimit != double.infinity && identical(ctx, _rootCtx);

  /// Quanto [fragment], posto em [top] no fluxo principal, desce para o
  /// conteúdo dele (aninhado inclusive) não passar do limite de subida.
  double _intoLimit(int node, double top, _Out fragment) {
    final rise = _deepV(fragment, bare: true).top;
    if (!(rise < 0) || _limit - (top + rise) <= _epsilon) return 0;
    return _intoPageV(
      node,
      top + rise,
      'negative margin that put content too far above its place: reduced',
    );
  }

  /// Rede de segurança: deslocamento vertical que traz para a página um
  /// contexto local com dono ([embed]: float, átomo, legenda) cujo
  /// conteúdo (inteiro, aninhado inclusive), na posição real ([y], em
  /// coordenadas da página), começaria acima do topo da área dela
  /// ([originTop]).
  ///
  /// Em regra nada precisa disto: a trava vertical é de quem põe o
  /// conteúdo no fluxo principal, com a posição conhecida e antes do
  /// corte, olhando o conteúdo aninhado — átomos e legendas inclusive
  /// ([_tryPlaceFloat], [TableFragmenter], [_lineRise], a legenda em
  /// [_placeBlockFragment] e [_flowTall]; Ruling T17e, I2, e onda A2). A
  /// exceções conhecidas: a margem negativa de mais de uma página acima da
  /// origem de um contexto local (o limite do crescimento de uma célula,
  /// `3d4c8a8`), em que o float aninhado ali só é trazido aqui, e os
  /// átomos aninhados cuja subida somada passa de uma página (por exemplo
  /// 3 × −280 px), que o limite por nível não alcança e que também caem
  /// aqui, com `oversizedContent` mais o aviso da rede.
  ///
  /// Mover depois do corte pode levar conteúdo para além do pé da página
  /// ([height]): aí a perda é relatada com `layout.oversizedContent` na
  /// faixa do dono (onda A2); sem perda, `layout.contentLimited`.
  double _pageShiftV(_Embed embed, double y, double height) {
    // Só um contexto local com dono (float, átomo, legenda) ancorado nesta
    // página (quem chama confere): fragmentos de tabela e de célula
    // partidos, e átomos de linhas de páginas anteriores, repetem o
    // conteúdo já mostrado acima, recortado pela página.
    if (embed.continuation || embed.owner < 0) return 0;
    final deep = _deepV(embed.fragment);
    final top = deep.top;
    if (!top.isFinite) return 0;
    if (y + top >= originTop - _epsilon) return 0;
    final shift = originTop - (y + top);
    if (y + shift + deep.bottom > originTop + height + _epsilon) {
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message:
              'content moved onto the page while assembling it overflows the '
              'bottom: clipped',
          location: _subtreeLocation(embed.owner),
        ),
      );
    } else {
      _reportLimited(
        embed.owner,
        'negative margin that put content above the top of the page: '
        'reduced',
      );
    }
    return shift;
  }

  /// [_TrackedFloat.pointBelow] do float [placed] cujo último ponto fica em
  /// [point]: só um ponto no fim da caixa (com a folga do corte) estende
  /// o fim dela; conteúdo além do fim (corte de último recurso) não.
  static double _pointAtEnd(double point, PlacedFloat placed) =>
      (point - placed.bottom).abs() <= _epsilon
      ? point + 2 * _epsilon - placed.bottom
      : 0;

  /// A extensão vertical profunda de [out], sem recursão: o menor topo
  /// ([top]) e o maior pé ([bottom]) de texto, imagem e fundo/borda de
  /// [out] e dos fragmentos embutidos nele em qualquer nível — floats,
  /// células, tabelas, átomos em linha e legendas aninhados, cada um no
  /// seu deslocamento (onda A2: um átomo não se ajusta sozinho ao montar a
  /// página, depois do corte); um texto de altura 0 conta como ponto. E o maior topo de um ponto (posição de altura ~0,
  /// [_pointHeight]) em qualquer fragmento embutido ([point]). Vazio:
  /// (+∞, −∞, −∞).
  ///
  /// É a medida de quem põe um contexto local no fluxo principal: a trava
  /// vertical olha o conteúdo inteiro, aninhado inclusive (um float dentro
  /// de um float, uma tabela dentro de uma célula), porque o contexto
  /// aninhado não conhece a própria posição na página.
  ///
  /// [bare]: conta também o que não tem texto nem pintura própria — posição
  /// vazia (elemento, imagem), região de tabela e linha de base de marcador
  /// de lista. Com o limite de subida, nada pode subir além dele.
  static ({double top, double bottom, double point}) _deepV(
    _Out out, {
    bool bare = false,
  }) {
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    var point = double.negativeInfinity;
    void span(double top, double bottom) {
      if (top < lo) lo = top;
      if (bottom > hi) hi = bottom;
    }

    // (fragmento, deslocamento).
    final stack = <(_Out, double)>[(out, 0)];
    while (stack.isNotEmpty) {
      final (o, dy) = stack.removeLast();
      for (final p in o.positions) {
        if (p.rect.height < _pointHeight && dy + p.rect.top > point) {
          point = dy + p.rect.top;
        }
        if (p.end > p.start || bare) {
          span(dy + p.rect.top, dy + p.rect.bottom);
        }
      }
      for (final e in o.entries) {
        switch (e) {
          case _Embed():
            stack.add((e.fragment, dy + e.dy));
          case BoxDecorationItem():
            span(dy + e.rect.top, dy + e.rect.bottom);
          case ImageItem():
            span(dy + e.rect.top, dy + e.rect.bottom);
          case TableRegionItem() when bare:
            span(dy + e.rect.top, dy + e.rect.bottom);
          case ListMarkerItem() when bare:
            span(dy + e.baseline, dy + e.baseline);
          default:
            break;
        }
      }
    }
    return (top: lo, bottom: hi, point: point);
  }

  /// Nó do bloco mais interno aberto em [ctx] (o dono de um contexto
  /// local, ou −1).
  int _innermostNode(_Ctx ctx) {
    for (var i = _stack.length - 1; i >= 0; i--) {
      final f = _stack[i];
      if (f is _BlockFrame && identical(f.ctx, ctx)) return f.box.node;
    }
    return ctx.owner;
  }

  /// A trava horizontal comum: o item que vai de [leftMin] a [rightMax]
  /// precisa caber em `[0, right]` (padrão: a página, `[0, contentWidth]`;
  /// também a área de um contêiner) — devolve quanto o lado esquerdo sobe
  /// ([up]) e o direito desce ([down]) e, se algum for positivo, um
  /// `layout.contentLimited` no [node] (um por nó). Toda trava horizontal
  /// passa por aqui; [_pageShift] é a rede de segurança na montagem da
  /// página (move um contexto embutido inteiro pela posição real dele).
  ({double up, double down}) _intoSpan(
    int node,
    double leftMin,
    double rightMax,
    String message, {
    double? right,
  }) {
    final up = leftMin < -_epsilon ? -leftMin : 0.0;
    final over = rightMax - (right ?? contentWidth);
    final down = over > _epsilon ? over : 0.0;
    if (up > 0 || down > 0) _reportLimited(node, message);
    return (up: up, down: down);
  }

  /// Átomo em linha [box] ([fragment]): a margem negativa não deixa a
  /// largura dele na linha (margem + caixa + margem) negativa — a linha não
  /// encolhe nem recua por ele (Task 21b, I2); a posição na página é
  /// limitada ao embuti-lo ([_placeholders]).
  _Fragment _atom(LayoutBox box, _Fragment fragment, double cw) {
    final e = fragment.edges;
    final w = math.max(0.0, fragment.width);
    const what = 'inline box margin that put it outside the line: limited';
    // Cada margem por si, pela trava comum: a direita não recua além da
    // própria caixa (a caixa vai de 0 a w; a margem direita negativa a
    // "termina" em w + mr), e a esquerda não deixa a largura na linha
    // (margem + caixa + margem) negativa.
    // Altura na linha (margem + caixa + margem) nunca negativa, pela margem
    // de baixo (o conteúdo não se move; se ficar acima da página, a linha
    // ou o contexto que o contém desce — [_lineRise], [_deepV]). Margens
    // negativas moderadas
    // (ícone na linha de base) não mudam (Ruling T17c).
    final hh = math.max(0.0, fragment.height);
    // Conteúdo mais de uma página acima da linha: fora de qualquer página
    // possível, e a trava que o traz (a linha ou o contexto que o contém
    // descendo, [_lineRise], [_deepV]) levaria o resto para além do pé. As
    // margens verticais negativas saem já no layout, como as de um
    // contexto local em [_resolve] (`3d4c8a8`; onda A2, C1).
    final deep = _deepTop(fragment.out);
    if (fragmentainerHeight.isFinite &&
        deep.isFinite &&
        e.mt + deep < -fragmentainerHeight - _epsilon &&
        (e.mt < 0 || e.mb < 0)) {
      e
        ..mt = math.max(0.0, e.mt)
        ..mb = math.max(0.0, e.mb);
      _reportLimited(box.node, what);
    }
    if (e.mt + hh + e.mb < 0) {
      e.mb = -(e.mt + hh);
      _reportLimited(box.node, what);
    }
    final upR = _intoSpan(box.node, w + e.mr, 0, what).up;
    if (upR > 0) e.mr += upR;
    final upL = _intoSpan(box.node, e.ml + w + e.mr, 0, what).up;
    if (upL > 0) e.ml += upL;
    // A caixa de margem cabe na linha (a área do bloco, ou a própria caixa
    // se ela já é maior): margens positivas reduzidas, a direita primeiro.
    if (cw.isFinite) {
      var down = _intoSpan(
        box.node,
        0,
        e.ml + w + e.mr,
        what,
        right: math.max(w, cw),
      ).down;
      if (down > 0 && e.mr > 0) {
        final t = math.min(e.mr, down);
        e.mr -= t;
        down -= t;
      }
      if (down > 0 && e.ml > 0) e.ml -= math.min(e.ml, down);
    }
    return fragment;
  }

  /// Um `layout.contentLimited` em [node] (um só por nó, qualquer que seja
  /// o limite): nada foi cortado, o conteúdo só foi trazido para a área.
  void _reportLimited(int node, String message) {
    if (!_limitedNodes.add(node)) return;
    context.sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutContentLimited,
        message: message,
        location: nodeLocation(document.path, node),
      ),
    );
  }

  /// [_edges] de [box] num contêiner de [cw] px cuja borda esquerda fica,
  /// na página, entre [outerMin] e [outerMax], limitados por
  /// [_keepInside] ([atom]: átomo em linha; [overhang]: tabela do fluxo
  /// principal, que pode avançar sobre as margens de fora).
  _Edges _keptEdges(
    LayoutBox box,
    double cw, {
    required double outerMin,
    required double outerMax,
    bool atom = false,
    bool overhang = false,
  }) {
    final e = _edges(_own(box), cw);
    _keepInside(
      box,
      e,
      cw,
      outerMin: outerMin,
      outerMax: outerMax,
      atom: atom,
      overhang: overhang,
    );
    return e;
  }

  /// Fecha [f] (ainda no topo da pilha).
  void _closeBlock(_BlockFrame f) {
    final ctx = f.ctx;
    final e = f.e;
    final collapseBottom =
        !f.bfc && e.pb == 0 && e.bb == 0 && !(f.minHeight > 0);
    // Fim do conteúdo, antes das margens pendentes do último filho (que,
    // como o padding, podem ser cortadas — [_tailPages]).
    var contentEnd = ctx.y;
    if (f.top.isNaN) {
      if (collapseBottom && f.marker == null) {
        // Vazio: as margens de cima e de baixo colapsam através dele.
        ctx.unresolved--;
        _addMargin(ctx, e.mb);
        return;
      }
      _resolve(ctx);
      // A margem de cima negativa pendente sobe o topo: o fim do conteúdo
      // não fica abaixo dele (o corte do fim levaria a caixa — e o que
      // vem depois — para além do que foi posto; T17d).
      if (ctx.y < contentEnd) contentEnd = ctx.y;
    }
    if (!collapseBottom) _resolve(ctx);
    // A altura do conteúdo nunca é negativa (CSS 2.1 §10.6.3/§10.6.7): um
    // primeiro filho que sobe mais que o resto do conteúdo (margem
    // negativa grande) não leva o fim da caixa acima do topo do conteúdo —
    // a borda de baixo fica onde ele começa, e a caixa não some (onda A2,
    // C3).
    if (!collapseBottom && !f.top.isNaN) {
      final contentTop = f.top + e.bt + e.pt;
      if (ctx.y < contentTop) ctx.y = contentTop;
      if (contentEnd < contentTop) contentEnd = contentTop;
    }
    if (f.bfc) {
      // Contexto próprio: contém os seus floats — também os adiados para
      // a página seguinte, que são postos agora.
      if (_hasPending(ctx, f.floats, CssKeywords.both)) {
        _flushPending(f.floats, CssKeywords.both);
      }
      final floats = f.floats.maxBottom;
      if (floats > ctx.y) ctx.y = floats;
      if (floats > contentEnd) contentEnd = floats;
    }
    var bottom = ctx.y + e.pb + e.bb;
    if (f.minHeight > 0 && f.top + f.minHeight > bottom) {
      bottom = f.top + f.minHeight;
    }
    if (identical(ctx, _rootCtx) && _fragmenting && !f.local) {
      if (f.slot >= 0 && !f.hasContent && !f.top.isNaN) {
        // Caixa decorada sem conteúdo (<hr>, div só com borda/fundo): nada
        // dentro dela ofereceu o ponto de corte antes da borda de cima, e
        // o corte do fim ([_tailPages]) não sobe acima do fim do
        // "conteúdo" (a borda e o padding de cima). Ela é uma unidade
        // (até a altura da página): se não cabe no resto da página, vai
        // para a seguinte inteira — sem isso, a borda de cima ficava além
        // do pé, recortada, e a caixa perdia altura visível.
        final unit = math.min(bottom - f.top, fragmentainerHeight);
        // As penalidades pendentes (título antes, `break-after: avoid`)
        // valem também para o bloco depois da caixa: um <hr> logo depois do
        // título não o deixa sozinho no pé (o keep passa adiante).
        final pending = _afterBits;
        _offer(_blockStart(f.top, DocumentPosition(spineIndex, f.box.node, 0)));
        // Também numa página ainda sem conteúdo: a que fica para trás não
        // sai (não tem nada).
        if (f.top > _pageTop + _epsilon &&
            f.top + unit > _pageTop + fragmentainerHeight + _epsilon) {
          _cutBefore(f.top, unit);
        } else {
          _afterBits |= pending;
        }
      }
      _tailPages(f, contentEnd, bottom);
    }
    ctx.y = bottom;
    if (f.marker != null) _emitMarker(f, double.nan, f.top + e.bt + e.pt);
    if (f.slot >= 0) {
      final pageTop = ctx.paged ? _pageTop : double.negativeInfinity;
      final item = _boxOf(f, bottom);
      if (f.top < pageTop - _epsilon) {
        _continuation(item);
      } else if (item != null) {
        // Caixa decorada que começa aqui é conteúdo da página mesmo vazia
        // (<hr>, div decorada): uma quebra forçada depois dela corta.
        _mark(ctx, f.box.node, 0);
      }
      if (toStrips && identical(ctx, _rootCtx) && f.slot < _drained) {
        if (item != null) _lateBoxes.add((f.slot, item));
      } else {
        ctx.out.entries[f.slot] = item;
      }
    }
    final deliver = f.deliver;
    if (f.local) {
      final overflow = _keyword(
        f.style,
        PropertyId.overflow,
        CssKeywords.visible,
      );
      deliver?.call(
        _Fragment(
          ctx.out,
          f.width,
          bottom,
          overflow == CssKeywords.visible ? ctx.lastBaseline : double.nan,
          e,
        ),
      );
    } else {
      _addMargin(ctx, e.mb);
    }
  }

  /// Fundo e borda de [f], na página corrente, até [bottom]; `null` sem eles.
  BoxDecorationItem? _boxOf(_BlockFrame f, double bottom) {
    final pageTop = f.ctx.paged ? _pageTop : double.negativeInfinity;
    final top = math.max(f.top, pageTop);
    return _decoration(
      f.box.style,
      LayoutRect(f.left, top, f.width, math.max(0, bottom - top)),
      node: f.box.node,
      top: f.top >= pageTop - _epsilon,
      background: !f.suppressBackground,
    );
  }

  /// O fim de [f] (margem de baixo do último filho, padding de baixo,
  /// altura mínima e borda de baixo, de [contentEnd] até [bottom]) passa da
  /// página: é fragmentado (F4). A página corta no fim dela — antes da
  /// borda de baixo, se a borda não cabe e há espaço antes dela; nunca
  /// antes do fim do conteúdo — até o fim da caixa caber; o último pedaço,
  /// com a borda de baixo, sai na página em que a caixa termina (as do
  /// meio, só com o fundo dela, não saem — [_emitPage]).
  void _tailPages(_BlockFrame f, double contentEnd, double bottom) {
    final h = fragmentainerHeight;
    // Conteúdo que passa da página com floats contidos que atravessam o
    // corte: sem fim de caixa depois deles, o próximo conteúdo fatia as
    // páginas ([_floatPages]); com fim (padding, borda), as páginas com as
    // fatias dos floats saem já, até o fim do conteúdo (I3), e o fim da
    // caixa é partido depois. Sem floats (linha recortada como último
    // recurso), o corte fica no fim do conteúdo e o fim da caixa vai para
    // a página seguinte.
    if (contentEnd > _pageTop + h + _epsilon &&
        _trackedFloats.any((t) => t.bottom > _pageTop + h + _epsilon)) {
      if (!(bottom > contentEnd + _epsilon)) return;
      _floatPages(contentEnd);
    }
    final borderTop = bottom - f.e.bb;
    // Teto: [_maxFloatPages] páginas só com o fim da caixa (padding,
    // altura mínima, borda enormes); o resto fica recortado e relatado
    // (Ruling T20 r2, N2).
    for (var guard = 0; guard < _maxFloatPages; guard++) {
      if (!(bottom > _pageTop + h + _epsilon)) return;
      var at = _pageTop + h;
      if (borderTop < at - _epsilon && borderTop > _pageTop + _epsilon) {
        at = borderTop;
      }
      if (at < contentEnd) at = contentEnd;
      if (!(at > _pageTop + _epsilon)) break;
      _cut(at);
      _carryStart ??= DocumentPosition(spineIndex, f.box.node, 0);
    }
    // Teto de páginas (fim de caixa enorme, ou página degenerada): o resto
    // fica num item só, recortado — relatado com o nó.
    if (bottom > _pageTop + h + _epsilon) {
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message: 'box end too tall to split: clipped',
          location: nodeLocation(
            document.path,
            f.box.node,
            range: _elementOnly(f.box.node),
          ),
        ),
      );
    }
  }

  // ---------------------------------------------------- margens e cortes

  void _addMargin(_Ctx ctx, double m) {
    if (!m.isFinite) return;
    if (m > ctx.strutPos) ctx.strutPos = m;
    if (m < ctx.strutNeg) ctx.strutNeg = m;
  }

  /// Fecha as margens pendentes de [ctx] (há conteúdo a pôr): o `y` avança
  /// pela margem colapsada e os blocos com topo pendente ganham o topo.
  void _resolve(_Ctx ctx) {
    var y = ctx.y + ctx.strutPos + ctx.strutNeg;
    // Trava vertical comum ([_intoPageV]): no fluxo principal a posição é
    // absoluta; num contexto local, quem o põe no fluxo principal trava
    // ([_deepV]).
    if (ctx.strutNeg < 0 && identical(ctx, _rootCtx)) {
      y += _intoPageV(
        _innermostNode(ctx),
        y,
        'negative margin that put content above the top of the page: '
        'reduced',
      );
    } else if (ctx.strutNeg < 0 &&
        fragmentainerHeight.isFinite &&
        y < -fragmentainerHeight - _epsilon) {
      // A origem de um contexto local está na página: subir mais de uma
      // página acima dela tira o conteúdo de qualquer página. A margem
      // negativa sai já no layout (Ruling T17c). Não é redundante com a
      // trava ao pôr o float ou a célula (Ruling T17e, I2): ela limita a
      // menos de uma página o quanto o contexto cresce lá (sem ela, uma
      // margem de −1e6 px faria a célula crescer 1e6 px).
      _reportLimited(
        _innermostNode(ctx),
        'negative margin that put content above the top of the page: '
        'reduced',
      );
      y = ctx.y + ctx.strutPos;
    }
    ctx
      ..y = y
      ..strutPos = 0
      ..strutNeg = 0;
    for (var i = _stack.length - 1; i >= 0 && ctx.unresolved > 0; i--) {
      final f = _stack[i];
      if (f is _BlockFrame && identical(f.ctx, ctx) && f.top.isNaN) {
        f.top = ctx.y;
        ctx.unresolved--;
      }
    }
  }

  /// A unidade indivisível em [top] com [height] px precisa ir para a
  /// página seguinte (só no fluxo principal). Ponto de corte da Task 11.
  /// Também quando a unidade começa abaixo do fim da página (conteúdo que
  /// desceu para baixo de um float alto), mesmo numa página sem conteúdo.
  ///
  /// Uma unidade de altura ~0 (fonte de 1e-9 px) é um ponto (P1, Ruling
  /// T17c): exatamente no pé da página ela é o topo da seguinte, como no
  /// verificador — a página mostra `[topo, pé)`.
  bool _needsCut(_Ctx ctx, double top, double height) {
    if (!ctx.paged || !fragmentainerHeight.isFinite) return false;
    final bottom = _pageTop + fragmentainerHeight;
    return top > _pageTop + _epsilon &&
        _pastFoot(top, height) &&
        (_pageHasContent || top >= bottom - _epsilon);
  }

  /// A unidade em [top] com [height] px não cabe na página atual: passa
  /// do pé, ou é um ponto (altura ~0) exatamente nele ([_needsCut]).
  bool _pastFoot(double top, double height) {
    final bottom = _pageTop + fragmentainerHeight;
    return top + height > bottom + _epsilon ||
        (height < _pointHeight && top >= bottom - _pointTolerance);
  }

  /// Corta antes da unidade em [top] com [height] px (que precisa de
  /// corte, [_needsCut]). Se ela começa abaixo do fim da página e um float
  /// cortado continua no meio, as páginas intermediárias saem primeiro
  /// (cada uma com a sua fatia do float); depois, enquanto a unidade não
  /// cabe, a página corta no ponto escolhido por [chooseBreak] entre os
  /// candidatos dela ([_breakAt]) — o conteúdo depois do ponto vai para a
  /// página seguinte. Para depois de um corte que mudou os floats (quem
  /// chama mede de novo). Com [implicit], o próprio [top] (fim do
  /// conteúdo) é um candidato.
  ///
  /// Para também quando a página nova ficou sem conteúdo (o corte subiu até
  /// a borda de um bloco e o padding/borda empurra a unidade): cortar de
  /// novo deixaria uma página em branco (Fix round 1, I1); a unidade fica
  /// ali (imagem reduzida, ou recortada como último recurso).
  /// [minHeight]: a menor altura a que a unidade ainda pode ser reduzida
  /// (padrão: [height], não reduzível).
  void _cutBefore(
    double top,
    double height, {
    bool implicit = false,
    double? minHeight,
  }) {
    final h = fragmentainerHeight;
    _floatPages(top);
    for (var guard = 0; guard < 1 << 16; guard++) {
      if (!(top > _pageTop + _epsilon &&
          _pastFoot(top, height) &&
          (guard == 0 ||
              _pageHasContent ||
              top >= _pageTop + h - _epsilon ||
              // Só a fatia de um bloco decorado (borda/padding de cima)
              // antes da unidade: a página sai com ela, e a unidade vai
              // para a seguinte se lá couber.
              (height <= h + _epsilon &&
                  top + (minHeight ?? height) > _pageTop + h + _epsilon &&
                  _openPaintBefore(top))))) {
        return;
      }
      _floatsChanged = false;
      _breakAt(
        top,
        implicit: implicit,
        height: implicit ? 0 : height,
        minHeight: implicit ? 0 : (minHeight ?? height),
      );
      if (_floatsChanged) return;
    }
  }

  /// Páginas intermediárias com as fatias de floats cortados, até a que
  /// contém [top].
  void _floatPages(double top) {
    final h = fragmentainerHeight;
    while (top > _pageTop + h + _epsilon &&
        _trackedFloats.any((t) => t.bottom > _pageTop + h + _epsilon)) {
      _cut(_pageTop + h);
    }
  }

  /// Um corte de página antes de [top]: o melhor candidato da página
  /// ([chooseBreak]) até [top]. A unidade em [top] já ofereceu o seu
  /// candidato (o último da lista), salvo com [implicit]: aí um candidato
  /// em [top] com as penalidades pendentes entra no fim.
  ///
  /// Um ponto recuado depois do qual a unidade de [height] px em [top]
  /// ainda não caberia numa página não serve (cortar ali só a empurraria
  /// para uma página sem conteúdo antes dela), salvo o candidato da
  /// própria unidade, que vale com a altura a que ela ainda pode ser
  /// reduzida ([minHeight]).
  void _breakAt(
    double top, {
    bool implicit = false,
    double height = 0,
    double? minHeight,
  }) {
    final pool = <BreakCandidate>[];
    final starts = <DocumentPosition?>[];
    final last = _candidates.isEmpty ? null : _candidates.last;
    final h = fragmentainerHeight;
    for (final c in _candidates) {
      final y = c.c.y;
      if (y <= _pageTop + _epsilon || y > top + _epsilon) continue;
      // Ao lado de um float que atravessa o ponto não se recua (só o corte
      // da própria unidade, o guloso).
      if (c.crossed && (implicit || !identical(c, last))) continue;
      final need = identical(c, last) ? (minHeight ?? height) : height;
      if (y < top - _epsilon && top - y + need > h + _epsilon) continue;
      pool.add(c.c);
      starts.add(c.start);
    }
    if (implicit &&
        top > _pageTop + _epsilon &&
        (pool.isEmpty || pool.last.y < top - _epsilon)) {
      pool.add(
        BreakCandidate(
          top,
          BreakClass.betweenBlocks,
          _afterBits | (_avoidDepth > 0 ? BreakCandidate.avoidInside : 0),
        ),
      );
      starts.add(null);
    }
    if (pool.isEmpty) {
      // Página sem conteúdo e a unidade começa além dela: o corte sobe até
      // a borda dos blocos que abrem ali (senão a página sairia só com a
      // borda/fundo deles).
      final u = implicit ? null : _lastOffer;
      final at =
          u != null &&
              u.c.y > _pageTop + _epsilon &&
              u.c.y < top &&
              top - u.c.y + (minHeight ?? height) <= h + _epsilon
          ? u.c.y
          : top;
      _cut(at, start: u?.start, floatsFrom: top);
      return;
    }
    final chosen = chooseBreak(
      pool,
      math.max(_pageTop + fragmentainerHeight, top),
    );
    final i = pool.indexOf(chosen);
    if (chosen.penalty & BreakCandidate.avoidInside != 0) {
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message:
              'block with break-inside: avoid larger than the page: split '
              'between lines',
          // Nada se perde (só a quebra pedida não é cumprida): faixa
          // vazia, sem isenção.
          location: nodeLocation(
            document.path,
            _avoidNode(),
            range: _nothing(_avoidNode()),
          ),
        ),
      );
    }
    _cut(chosen.y, start: i >= 0 ? starts[i] : null, floatsFrom: top);
  }

  /// O corte em [at] nunca atravessa uma linha já posta no fluxo principal
  /// desta página (onda final A, doc 589): margens negativas sobrepõem
  /// linhas de blocos diferentes, e um ponto entre as linhas de um bloco
  /// pode cair dentro da linha de outro — ela iria para a página seguinte
  /// com o topo acima do recorte, ou ficaria nesta passando do pé (uma
  /// linha que fica nesta e termina antes do pé não perde nada). Vale
  /// para toda fonte de corte (candidato, fim de float, fatias): é o
  /// "corte entre linhas" estendido às linhas sobrepostas.
  ///
  /// Um ponto dentro de uma linha recua para o topo dela; se esse topo é o
  /// topo da página (nada antes dela), o corte avança para o pé da linha
  /// e, daí em diante, só avança (cascata de linhas sobrepostas). Progresso
  /// garantido: o corte fica sempre abaixo do topo da página. Avançando, o
  /// corte não passa do fim da página (nem do pedido, se este já passa
  /// dele): uma cascata mais alta que a página é cortada no fim como
  /// último recurso, com `layout.oversizedContent` na faixa da linha
  /// cortada.
  double _lineCut(double at) {
    if (!fragmentainerHeight.isFinite) return at;
    final out = _rootCtx.out;
    final lines = <(double, double)>[];
    for (final e in out.entries) {
      if (e is! TextLinesItem || e.lineCount <= 0) continue;
      final m = out.paragraphs[e.paragraph];
      for (var i = e.firstLine; i < e.firstLine + e.lineCount; i++) {
        final l = m.lineAt(i);
        final top = e.dy + l.top;
        if (l.height < _pointHeight || top < _pageTop - _epsilon) continue;
        // Com o conteúdo dos átomos dela acima ([_risenLines]): a linha
        // começa onde ele começa.
        var rise = 0.0;
        for (final (t, r) in _risenLines) {
          if ((t - top).abs() <= _epsilon) rise = r;
        }
        lines.add((top - rise, top + l.height));
      }
    }
    if (lines.isEmpty) return at;
    final foot = _pageTop + fragmentainerHeight;
    final cap = math.max(at, foot);
    var down = false;
    // Cada volta usa uma linha diferente em cada sentido (recuando, o corte
    // sobe de topo em topo; avançando, desce de pé em pé): no máximo duas
    // por linha.
    for (var guard = 0; guard <= 2 * lines.length; guard++) {
      (double, double)? hit;
      for (final l in lines) {
        // A linha perde uma parte com o corte em [at]: vai para a página
        // seguinte (pela âncora, como em [_slice]) com o topo acima do
        // corte, ou fica nesta passando do pé (salvo a linha mais alta que
        // a página, já recortada como último recurso).
        final anchor = _anchorY(l.$1, l.$2 - l.$1);
        final away = anchor >= at - _epsilon;
        final harmed = away
            ? l.$1 < at - _epsilon
            : l.$2 > foot + _epsilon &&
                  l.$2 - l.$1 <= fragmentainerHeight + _epsilon;
        if (harmed) {
          // Recuando, o topo mais alto; avançando, o pé mais baixo.
          if (hit == null || (down ? l.$2 > hit.$2 : l.$1 < hit.$1)) hit = l;
        }
      }
      if (hit == null) return at;
      if (!down && hit.$1 > _pageTop + _epsilon) {
        at = hit.$1;
        continue;
      }
      down = true;
      if (hit.$2 > cap + _epsilon) {
        _reportCutLine(hit.$1, cap);
        return cap;
      }
      at = hit.$2;
    }
    return at;
  }

  /// `layout.oversizedContent` da linha do fluxo principal em [top]
  /// cortada em [at] por [_lineCut] (cascata de linhas sobrepostas mais
  /// alta que a página): a faixa vai do primeiro ao último trecho dela.
  void _reportCutLine(double top, double at) {
    int? fromNode;
    var fromOffset = 0;
    int? toNode;
    var toOffset = 0;
    for (final p in _rootCtx.out.positions) {
      if ((p.rect.top - top).abs() > _epsilon || p.end <= p.start) continue;
      if (fromNode == null ||
          p.node < fromNode ||
          (p.node == fromNode && p.start < fromOffset)) {
        fromNode = p.node;
        fromOffset = p.start;
      }
      if (toNode == null ||
          p.node > toNode ||
          (p.node == toNode && p.end > toOffset)) {
        toNode = p.node;
        toOffset = p.end;
      }
    }
    if (fromNode == null || toNode == null) return;
    context.sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message:
            'overlapping lines (negative margin) taller than the page: '
            'the line crossing the end is clipped',
        location: nodeLocation(
          document.path,
          fromNode,
          range: (
            fromNode: fromNode,
            fromOffset: fromOffset,
            toNode: toNode,
            toOffset: toOffset,
          ),
        ),
      ),
    );
  }

  /// [at] trazido para antes da primeira pintura de um bloco decorado
  /// aberto do fluxo principal entre o fim da página e [at] ([_cut]).
  double _paintedCut(double at) {
    final foot = _pageTop + fragmentainerHeight;
    if (!(at > foot + _epsilon)) return at;
    var paint = at;
    for (final f in _stack) {
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.slot < 0) {
        continue;
      }
      if (f.top.isNaN || !(f.top < at - _epsilon) || !_paints(f)) continue;
      final y = math.max(f.top, foot);
      if (y < paint) paint = y;
    }
    if (!(paint < at - _epsilon)) return at;
    // Teto (Ruling T20 r2, N2): no máximo [_maxFloatPages] páginas seguidas
    // só com fatias de borda/padding/fundo (padding ou borda enormes); daí
    // em diante o corte vai direto a [at] — o conteúdo segue na página
    // seguinte e a pintura pulada é relatada com o nó.
    if (_edgeRun >= _maxFloatPages) {
      for (final f in _stack) {
        if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.slot < 0) {
          continue;
        }
        if (f.top.isNaN || !(f.top < at - _epsilon) || !_paints(f)) continue;
        if (!_edgeReported.add(f.box.node)) continue;
        context.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message:
                'border/padding taller than $_maxFloatPages pages: the '
                'rest is skipped',
            location: nodeLocation(
              document.path,
              f.box.node,
              range: _elementOnly(f.box.node),
            ),
          ),
        );
      }
      _edgeRun = 0;
      return at;
    }
    // Só recua por cima de margem/padding: conteúdo posto entre os dois
    // pontos (uma linha mais alta que a página, recortada como último
    // recurso) fica onde está — recuar o faria mudar de página. O corte
    // então vai para logo depois dele (a borda/padding de um bloco que
    // começa ali ainda passa para a página seguinte).
    final band = _slice(_rootCtx.out, paint, at);
    if (band.positions.isNotEmpty ||
        band.entries.any((e) => e is TextLinesItem || e is _Embed)) {
      if (band.positions.isEmpty) return at;
      var end = paint;
      for (final p in band.positions) {
        final b = p.rect.top + p.rect.height;
        if (b > end) end = b;
      }
      if (!(end < at - _epsilon)) return at;
      // Algum bloco decorado que começa depois do conteúdo?
      var next = at;
      for (final f in _stack) {
        if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.slot < 0) {
          continue;
        }
        if (f.top.isNaN || !_paints(f)) continue;
        if (f.top >= end - _epsilon && f.top < next) next = f.top;
      }
      return next < at - _epsilon ? math.max(next, end) : at;
    }
    return paint;
  }

  /// [f] pinta algo (fundo que não é suprimido, ou borda).
  bool _paints(_BlockFrame f) {
    final s = f.style;
    if (s == null) return false;
    if (!f.suppressBackground && styled.hasBackground(f.box.style)) return true;
    for (final (w, _) in _borderProps) {
      if (_nonNegative(_length(s[w], double.nan)) > 0) return true;
    }
    return false;
  }

  /// Um bloco decorado aberto do fluxo principal pinta nesta página antes
  /// de [y] (a fatia dele é conteúdo — Ruling T21b I1).
  bool _openPaintBefore(double y) {
    for (final f in _stack) {
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.slot < 0) {
        continue;
      }
      if (f.top.isNaN || !_paints(f)) continue;
      final top = math.max(f.top, _pageTop);
      if (top < y - _epsilon && top < _pageTop + fragmentainerHeight) {
        return true;
      }
    }
    return false;
  }

  /// O bloco aberto mais externo com `break-inside: avoid` do fluxo
  /// principal (o que foi cortado), ou a raiz.
  int _avoidNode() {
    for (final f in _stack) {
      if (f is _BlockFrame && identical(f.ctx, _rootCtx) && f.avoidInside) {
        return f.box.node;
      }
    }
    return tree.root.node;
  }

  /// Oferece um ponto de corte (só no fluxo principal paginado). Só conta
  /// com conteúdo antes dele na página: cortar ali não deixa página vazia.
  void _offer(_Candidate c) {
    final y = c.c.y;
    _lastOffer = c;
    if (!_pageHasContent || y <= _pageTop + _epsilon) return;
    while (_candidates.isNotEmpty && _candidates.last.c.y >= y - _epsilon) {
      _candidates.removeLast();
    }
    _candidates.add(c);
  }

  /// Candidato antes de uma unidade (primeira linha de um parágrafo,
  /// imagem, tabela) em [top]: sobe pelos blocos que abrem ali sem conteúdo
  /// ainda (o corte fica antes da borda deles; a margem de cima fica na
  /// página anterior, truncada) e leva as penalidades pendentes. [own]: o
  /// estilo da própria unidade (imagem, tabela).
  _Candidate _blockStart(
    double top,
    DocumentPosition start, {
    ComputedStyle? own,
  }) {
    var y = top;
    var penalty = _afterBits;
    var chainAvoid = 0;
    for (var i = _stack.length - 1; i >= 0; i--) {
      final f = _stack[i];
      if (f is _ParagraphFrame || f is _SplitFrame) continue;
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.hasContent) {
        break;
      }
      f.hasContent = true;
      if (!f.top.isNaN && f.top < y) y = f.top;
      if (f.avoidBefore) penalty |= BreakCandidate.avoidBefore;
      if (f.avoidInside) chainAvoid++;
    }
    if (_avoids(own, PropertyId.breakBefore)) {
      penalty |= BreakCandidate.avoidBefore;
    }
    if (_avoidDepth - chainAvoid > 0) penalty |= BreakCandidate.avoidInside;
    _afterBits = 0;
    return _Candidate(
      BreakCandidate(y, BreakClass.betweenBlocks, penalty),
      start,
      crossed: _crossed(y),
    );
  }

  /// Um float do fluxo principal atravessa [y].
  bool _crossed(double y) {
    for (final t in _trackedFloats) {
      if (t.placed.top < y - _epsilon && t.placed.bottom > y + _epsilon) {
        return true;
      }
    }
    return false;
  }

  /// Regras de quebra de [f] ao fechar (fluxo principal paginado):
  /// `break-inside`, título e `break-after`.
  void _breakRulesOnClose(_BlockFrame f) {
    if (!identical(f.ctx, _rootCtx)) return;
    if (!_fragmenting) {
      // Sem páginas: só o `break-after` forçado conta (vira espaço).
      if (!f.local && _forced(f.style, PropertyId.breakAfter)) {
        _forcedPending = true;
      }
      return;
    }
    if (f.avoidInside) _avoidDepth--;
    if (f.local) return;
    final s = f.style;
    if (f.hasContent && _isHeading(f.box)) {
      _afterBits |= BreakCandidate.keepHeading;
    }
    if (_avoids(s, PropertyId.breakAfter)) {
      _afterBits |= BreakCandidate.avoidAfter;
    }
    if (_forced(s, PropertyId.breakAfter)) _forcedPending = true;
  }

  bool _isHeading(BlockBox box) {
    final n = box.node;
    if (n < 0 || n >= _tree.nodeCount) return false;
    if (_tree.kindOf(n) != NodeKind.element) return false;
    final name = _tree.localNameOf(n);
    return name.length == 2 &&
        name.codeUnitAt(0) == 0x68 &&
        name.codeUnitAt(1) >= 0x31 &&
        name.codeUnitAt(1) <= 0x36;
  }

  /// `break-*` de [s] força página (`page`, `left`, `right`, `recto`,
  /// `verso`, `always`).
  static bool _forced(ComputedStyle? s, int p) =>
      switch (_keyword(s, p, CssKeywords.auto)) {
        CssKeywords.page ||
        CssKeywords.left ||
        CssKeywords.right ||
        CssKeywords.recto ||
        CssKeywords.verso ||
        CssKeywords.always => true,
        _ => false,
      };

  /// `break-*` de [s] pede para evitar o corte (`avoid`, `avoid-page`).
  static bool _avoids(ComputedStyle? s, int p) =>
      switch (_keyword(s, p, CssKeywords.auto)) {
        CssKeywords.avoid || CssKeywords.avoidPage => true,
        _ => false,
      };

  /// Quebra forçada antes do próximo conteúdo do fluxo principal: a página
  /// termina no fim do conteúdo (as margens pendentes antes da quebra são
  /// truncadas; as de depois, mantidas). Numa página sem conteúdo, nada.
  void _forcedBreak() {
    if (!_pageHasContent) return;
    final ctx = _rootCtx
      ..strutPos = 0
      ..strutNeg = 0;
    final at = ctx.y;
    _floatPages(at);
    if (at > _pageTop + _epsilon && _pageHasContent) _cut(at);
  }

  /// Há float adiado de [floats] do lado [side] (`left`, `right`, `both`)
  /// no fluxo principal [ctx].
  bool _hasPending(_Ctx ctx, FloatContext floats, int side) {
    if (!identical(ctx, _rootCtx) || _pendingFloats.isEmpty) return false;
    for (final p in _pendingFloats) {
      if (!identical(p.floats, floats)) continue;
      if (side == CssKeywords.both || (side == CssKeywords.right) == p.right) {
        return true;
      }
    }
    return false;
  }

  /// Põe já os floats adiados de [floats] do lado [side] (e os que estão
  /// antes deles na fila): a página corta no fim do conteúdo (ou, já no
  /// topo, numa página inteira por volta).
  void _flushPending(FloatContext floats, int side) {
    var at = _rootCtx.y;
    for (var guard = 0; guard < 1 << 16; guard++) {
      if (!_hasPending(_rootCtx, floats, side)) return;
      // Com as páginas intermediárias de um float cortado (N1).
      _cutBefore(
        at > _pageTop + _epsilon ? at : _pageTop + fragmentainerHeight,
        double.infinity,
        implicit: true,
      );
      at = _pageTop;
      // O conteúdo segue nesta página, nunca numa anterior.
      if (_rootCtx.y < _pageTop) _rootCtx.y = _pageTop;
    }
  }

  /// Termina a página corrente em [at] (coordenada do fluxo) e começa a
  /// próxima ali. O que já foi posto depois de [at] (um corte recuado por
  /// órfãs, viúvas, título...) passa para a página nova sem ser refeito: o
  /// fluxo é contínuo, então só muda de página ([_slice]). [start] é o
  /// início da página nova quando há conteúdo passado. Os floats adiados
  /// entram a partir de [floatsFrom] (depois do conteúdo passado), salvo
  /// com [placePending] `false` (uma tabela continua no topo). Com
  /// [bareStarts], os blocos abertos que começam nesta página sem borda de
  /// cima contam como continuação (a página só com o padding/fundo deles
  /// não sai).
  void _cut(
    double at, {
    DocumentPosition? start,
    double floatsFrom = double.negativeInfinity,
    bool placePending = true,
    bool bareStarts = false,
  }) {
    // Trabalho: um corte e as entradas que ele fatia (Ruling T17c — o
    // contador pega laços de cortes de páginas vazias).
    workUnits +=
        1 + _rootCtx.out.entries.length + _rootCtx.out.positions.length;
    // O corte nunca fica além do fim da página quando há pintura entre o
    // fim e ele (Ruling T20 fix, I-1): um bloco decorado aberto que já
    // atravessa o fim corta no fim (o resto dele vai para a página
    // seguinte); um que começa entre o fim e o corte corta no começo dele
    // (a margem antes dele é truncada, e a borda/padding de cima abrem a
    // página seguinte). Só margem entre o fim e o corte: o corte fica.
    final requested = at;
    at = _lineCut(_paintedCut(at));
    for (final f in _stack) {
      if (f is! _BlockFrame || !identical(f.ctx, _rootCtx) || f.slot < 0) {
        continue;
      }
      if (!f.top.isNaN && f.top < at) {
        final top = math.max(f.top, _pageTop);
        final item = _decoration(
          f.box.style,
          LayoutRect(f.left, top, f.width, at - top),
          node: f.box.node,
          top: f.top >= _pageTop - _epsilon,
          bottom: false,
          background: !f.suppressBackground,
        );
        // Com [bareStarts], o começo sem borda de cima de um bloco cujo
        // conteúdo todo foi para a página seguinte (só padding/fundo nesta)
        // também não segura a página (Fix round 2).
        if (f.top < _pageTop - _epsilon ||
            (bareStarts && item != null && item.sides[0].width <= 0)) {
          _continuation(item);
        }
        _rootCtx.out.entries[f.slot] = item;
      }
    }
    final old = _rootCtx.out;
    final moved = _slice(old, at, double.infinity);
    if (start != null && at < requested - _epsilon) {
      // Corte trazido para antes de [requested]: o que estava entre os dois
      // também passa, e o início da página nova é o primeiro dele.
      for (final p in moved.positions) {
        if (p.node < start!.node ||
            (p.node == start.node && p.start < start.offset)) {
          start = DocumentPosition(spineIndex, p.node, p.start);
        }
      }
    }
    final kept = _rootCtx.out = _slice(old, double.negativeInfinity, at);
    // Páginas seguidas só com fatias de pintura pelo recuo do corte: conta
    // o que fica nesta página — o conteúdo além do corte (a unidade que o
    // pede, passada adiante a cada volta) não a torna página de conteúdo
    // (T17d: margem de 1e9 px num bloco decorado, 65.536 páginas).
    final bare =
        kept.positions.isEmpty &&
        !kept.entries.any(
          (e) => e is TextLinesItem || e is _Embed || e is ImageItem,
        );
    if (at < requested - _epsilon && bare) {
      _edgeRun++;
    } else if (!bare) {
      _edgeRun = 0;
    }
    _emitPage(fragmentainerHeight);
    final clipBottom = _pageTop + fragmentainerHeight;
    final next = _rootCtx.out = _Out();
    _pageTop = at;
    final carried = moved.entries.isNotEmpty || moved.positions.isNotEmpty;
    _pageHasContent = carried;
    _pageStart = carried ? start : null;
    _carryStart = null;
    for (final f in _stack) {
      if (f is _BlockFrame && identical(f.ctx, _rootCtx) && f.slot >= 0) {
        f.slot = next.reserve();
      }
    }
    next.addAll(moved);
    var drop = 0;
    while (drop < _candidates.length &&
        _candidates[drop].c.y <= at + _epsilon) {
      drop++;
    }
    _candidates.removeRange(0, drop);
    _floatsAcrossCut(at, clipBottom);
    if (!placePending) return;
    // Floats adiados: no topo desta página (depois do conteúdo passado),
    // em ordem, enquanto couberem.
    final from = math.max(at, floatsFrom);
    while (_pendingFloats.isNotEmpty &&
        _tryPlaceFloat(_rootCtx, _pendingFloats.first, from)) {
      _pendingFloats.removeFirst();
    }
  }

  /// Floats do fluxo principal no corte em [at] (a página anterior foi
  /// pintada até [clipBottom]): os que terminaram nela saem; os que passam
  /// de [clipBottom] continuam no topo desta, a parte ainda não vista
  /// começando em [at]; os que começam depois de [at] passaram inteiros
  /// para esta página com o conteúdo ([_cut]).
  void _floatsAcrossCut(double at, double clipBottom) {
    if (_trackedFloats.isEmpty) return;
    final keep = <_TrackedFloat>[];
    // A parte não vista começa em [clipBottom]: sobe se o corte ficou antes
    // do pé ([at] < [clipBottom]) e desce se ficou depois — corte de último
    // recurso abaixo de uma unidade mais alta que a página: o float que
    // termina entre o pé e o corte também continua (nada some; T17d).
    final shift = clipBottom - at;
    for (final t in _trackedFloats) {
      final placed = t.placed;
      if (t.bottom <= math.min(at, clipBottom) + _epsilon) continue;
      if (placed.top >= at - _epsilon) {
        if (_pageStart == null) {
          _pageHasContent = true;
          _pageStart = DocumentPosition(spineIndex, t.node, 0);
        }
        keep.add(t);
        continue;
      }
      _floatsChanged = true;
      if (t.bottom <= clipBottom + _epsilon) {
        t.floats.retire(placed, at);
        continue;
      }
      t.floats.resume(
        placed,
        math.max(at, placed.top - shift),
        placed.bottom - shift,
      );
      t.dy -= shift;
      // Âncora no topo da página: a continuação pertence a esta página
      // mesmo que o conteúdo do float (abaixo de uma margem de cima
      // maior que a página) comece mais abaixo — senão o próximo corte a
      // levaria junto e uma nova seria acrescentada, acumulando cópias
      // (Task 17).
      _rootCtx.out.entries.add(
        _Embed(
          t.out,
          t.dx,
          t.dy,
          anchor: at,
          solid: true,
          owner: t.node,
          continuation: true,
        ),
      );
      _carryStart ??= DocumentPosition(spineIndex, t.node, 0);
      keep.add(t);
    }
    _trackedFloats = keep;
  }

  /// Marca conteúdo na página corrente (a primeira marca é o início dela).
  void _mark(_Ctx ctx, int node, int offset) {
    if (!ctx.paged || _pageHasContent) return;
    _pageHasContent = true;
    _pageStart = DocumentPosition(spineIndex, node, offset);
  }

  void _emitPage(double height) {
    final out = _rootCtx.out;
    final paragraphs = <MeasuredParagraph>[];
    final sources = <ParagraphSource?>[];
    final items = <PaintItem>[];
    final positions = <PositionSpan>[];
    final stack = <_Flatten>[
      _Flatten(out, originLeft, originTop - _pageTop, 0)..root = true,
    ];
    var solid = false;
    // Algo começa nesta página (texto, imagem, caixa decorada nova).
    var fresh = false;
    // Primeiro índice de cada parágrafo em [paragraphs] (o que os trechos
    // recebem); trechos cujo parágrafo ainda não entrou ficam para o fim.
    final index = Map<MeasuredParagraph, int>.identity();
    var pending = 0;
    void addParagraphs(_Out from) {
      final list = from.paragraphs;
      for (var i = 0; i < list.length; i++) {
        final m = list[i];
        index[m] ??= paragraphs.length;
        paragraphs.add(m);
        sources.add(from.sources[i]);
      }
    }

    addParagraphs(out);
    pending += _addPositions(
      positions,
      out,
      originLeft,
      originTop - _pageTop,
      index,
    );
    while (stack.isNotEmpty) {
      final top = stack.last;
      if (top.index >= top.out.entries.length) {
        stack.removeLast();
        continue;
      }
      final entry = top.out.entries[top.index++];
      switch (entry) {
        case null:
          break;
        case _Embed(:final fragment):
          // Um float sem nada dentro (nem texto, nem item, nem posição)
          // não segura a página: só espaço vazio (Task 17).
          if (entry.solid && !_blank(fragment)) solid = true;
          final dx = entry.dx + _pageShift(entry, top.dx + entry.dx);
          // Ancorado nesta página: no nível de cima, pela âncora; dentro
          // de um fragmento, pelo do pai.
          // A continuação de um float cortado repete conteúdo já mostrado:
          // nada dentro dela se move.
          final here =
              !entry.continuation &&
              (top.root
                  ? top.dy + entry.anchor >= originTop - _epsilon
                  : top.here);
          final dy =
              entry.dy +
              (here ? _pageShiftV(entry, top.dy + entry.dy, height) : 0.0);
          final base = paragraphs.length;
          addParagraphs(fragment);
          pending += _addPositions(
            positions,
            fragment,
            top.dx + dx,
            top.dy + dy,
            index,
          );
          stack.add(
            _Flatten(fragment, top.dx + dx, top.dy + dy, base)..here = here,
          );
        case TableRegionItem():
          // Não pinta: não segura a página. Só a parte que ela mostra.
          final part = _regionOnPage(entry, top.dx, top.dy, height);
          if (part != null) items.add(part);
        case PaintItem():
          final moved = _moved(entry, top.dx, top.dy, top.base);
          // Uma fatia de caixa com pintura visível na página (fundo ou
          // borda) é conteúdo dela, também a continuação de uma caixa
          // começada antes (Task 21b, I1): nada visível some.
          // Começo ou não, só segura a página o que aparece nela (um começo
          // abaixo do recorte — corte além da página — não mostra nada).
          if (moved is! BoxDecorationItem ||
              _paintsIn(moved, originTop, originTop + height)) {
            fresh = true;
          }
          items.add(moved);
      }
    }
    // Nunca uma página sem nada (M1: margem maior que a página): o fluxo
    // segue na próxima. Uma caixa decorada que começa aqui (tabela de
    // células vazias, <hr>, div decorada vazia) é conteúdo (Fix round 2), e
    // também qualquer fatia de caixa que pinta algo visível na página —
    // fundo ou borda, o meio ou o fim dela (Task 21b, I1); só fatias sem
    // pintura nenhuma não seguram a página.
    if (!solid && !fresh && positions.isEmpty) return;
    _ready.add(
      PageContent(
        paragraphs: paragraphs,
        sources: sources,
        items: items,
        positions: pending == 0 ? positions : _pagePositions(positions, index),
        clip: LayoutRect(originLeft, originTop, contentWidth, height),
        start:
            _pageStart ??
            _carryStart ??
            DocumentPosition(spineIndex, tree.root.node, 0),
      ),
    );
  }

  /// A parte de [region], deslocada de ([dx], [dy]), na área de conteúdo da
  /// página de [height] px; `null` se não aparece nela.
  TableRegionItem? _regionOnPage(
    TableRegionItem region,
    double dx,
    double dy,
    double height,
  ) {
    final r = region.rect;
    final left = math.max(r.left + dx, originLeft);
    final right = math.min(r.right + dx, originLeft + contentWidth);
    final top = math.max(r.top + dy, originTop);
    final bottom = math.min(r.bottom + dy, originTop + height);
    if (right - left <= _epsilon || bottom - top <= _epsilon) return null;
    return region.withRect(LayoutRect(left, top, right - left, bottom - top));
  }

  /// [positions] com o parágrafo medido de cada trecho que ainda o leva
  /// ([_LayoutSpan]) trocado pelo índice dele na página ([index]: primeiro
  /// índice de cada parágrafo; −1, e sem `textStart`, se ele não está na
  /// página).
  static List<PositionSpan> _pagePositions(
    List<PositionSpan> positions,
    Map<MeasuredParagraph, int> index,
  ) {
    // As linhas seguidas de um parágrafo apontam o mesmo: confere o último.
    MeasuredParagraph? last;
    var lastIndex = -1;
    final out = <PositionSpan>[];
    for (final p in positions) {
      if (p is! _LayoutSpan) {
        out.add(p);
        continue;
      }
      if (!identical(p.measured, last)) {
        last = p.measured;
        lastIndex = index[last] ?? -1;
      }
      out.add(
        PositionSpan(
          p.rect,
          p.node,
          p.start,
          p.end,
          paragraph: lastIndex,
          textStart: lastIndex < 0 ? -1 : p.textStart,
        ),
      );
    }
    return out;
  }

  /// Deslocamento horizontal que põe o conteúdo de um contexto local
  /// embutido (float, átomo, célula) na página, com a posição real dele
  /// ([x], absoluta): tudo o que ele põe fica entre a borda esquerda e a
  /// direita — a esquerda vence se as duas não cabem; os contextos embutidos nele se ajustam depois, cada um pela
  /// própria posição. É o fecho das travas horizontais ([_intoSpan], que limitam
  /// margens e recuos já no layout pela posição possível): só se move o
  /// contexto inteiro, sem refazer linhas (Task 21b, I2).
  double _pageShift(_Embed embed, double x) {
    final (minLeft, maxRight) = _extent(embed.fragment);
    if (minLeft > maxRight) return 0;
    final left = originLeft;
    final right = originLeft + contentWidth;
    var shift = 0.0;
    if (x + maxRight > right + _epsilon) shift = right - (x + maxRight);
    if (x + minLeft + shift < left - _epsilon) shift = left - (x + minLeft);
    if (shift.abs() > _epsilon && embed.owner >= 0) {
      _reportLimited(
        embed.owner,
        'local box content outside the page: moved onto it',
      );
    }
    return shift.abs() > _epsilon ? shift : 0;
  }

  /// O menor `left` e o maior `right` de texto, imagem e fundo/borda
  /// postos diretamente em [out] (os fragmentos embutidos nele
  /// se ajustam sozinhos ao serem achatados — [_pageShift]); guardado por
  /// fragmento. Vazio: (+∞, −∞).
  (double, double) _extent(_Out out) {
    final cached = _extents[out];
    if (cached != null) return cached;
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    void span(LayoutRect r, {bool point = false}) {
      if (r.width < 0 || (r.width == 0 && !point)) return;
      if (r.left < lo) lo = r.left;
      if (r.right > hi) hi = r.right;
    }

    // Texto de largura 0 (fonte de 1e-9 px) também conta: ele tem de cair
    // na página (Ruling T17b); e a posição de um elemento sem extensão (a
    // da imagem: a caixa dela) também — posição e pintura vão juntas
    // (Ruling T17c, P3).
    for (final p in out.positions) {
      span(p.rect, point: true);
    }
    for (final e in out.entries) {
      switch (e) {
        case BoxDecorationItem():
          span(e.rect);
        case ImageItem():
          span(e.rect);
        default:
          break;
      }
    }
    return _extents[out] = (lo, hi);
  }

  final Map<_Out, (double, double)> _extents = Map.identity();

  /// [d] pinta algo visível entre [top] e [bottom] (fundo, ou um lado de
  /// borda que cai na faixa).
  static bool _paintsIn(BoxDecorationItem d, double top, double bottom) {
    final r = d.rect;
    final a = math.max(r.top, top);
    final b = math.min(r.bottom, bottom);
    if (b < a - _epsilon) return false;
    final tall = b - a > _epsilon;
    if (tall &&
        (d.hasBackground || d.sides[1].width > 0 || d.sides[3].width > 0)) {
      return true;
    }
    // Caixa de altura ~0 com borda lateral (tabela vazia, bloco vazio): um
    // ponto de pintura — conta como conteúdo onde está (P1, Ruling T17c).
    if (!tall &&
        r.height <= _epsilon &&
        (d.hasBackground || d.sides[1].width > 0 || d.sides[3].width > 0)) {
      return true;
    }
    // Lados de cima e de baixo: a faixa da borda cruza a página.
    bool band(double a0, double b0) =>
        math.min(b0, bottom) - math.max(a0, top) > _epsilon;
    final wt = d.sides[0].width;
    if (wt > 0 && band(r.top, r.top + wt)) return true;
    final wb = d.sides[2].width;
    return wb > 0 && band(r.bottom - wb, r.bottom);
  }

  /// [out] não tem nada a pintar nem posição (nenhuma entrada, só
  /// lugares reservados vazios e regiões de tabela).
  static bool _blank(_Out out) =>
      out.paragraphs.isEmpty &&
      out.positions.isEmpty &&
      out.entries.every((e) => e == null || e is TableRegionItem);

  /// O que [src] (só o nível de cima; os fragmentos embutidos não são
  /// copiados) tem em `[lo, hi)`: linhas pelo centro (um item de várias
  /// linhas é partido), fragmentos embutidos pela âncora, marcadores pela
  /// linha de base, imagens e posições pelo centro; fundos, bordas e
  /// regiões de tabela recortados, sem a borda do lado cortado. Lugares
  /// reservados vazios ficam de fora.
  static _Out _slice(_Out src, double lo, double hi) {
    final out = _Out();
    for (final e in src.entries) {
      _sliceEntry(src, e, lo, hi, out);
    }
    for (final p in src.positions) {
      if (_inside(_anchorY(p.rect.top, p.rect.height), lo, hi)) {
        out.positions.add(p);
      }
    }
    return out;
  }

  /// `[lo, hi)` com a folga de [_epsilon].
  static bool _inside(double v, double lo, double hi) =>
      v >= lo - _epsilon && v < hi - _epsilon;

  /// A parte da entrada [e] de [src] em `[lo, hi)`, acrescentada a [out]
  /// (regras de [_slice]).
  static void _sliceEntry(_Out src, Object? e, double lo, double hi, _Out out) {
    bool inside(double v) => _inside(v, lo, hi);
    switch (e) {
      case _Embed():
        if (inside(e.anchor)) out.entries.add(e);
      case TextLinesItem():
        // As linhas de um pedaço descem em ordem: busca binária pelo
        // centro (uma célula alta é recortada a cada página sem varrer
        // todas as linhas dela).
        final m = src.paragraphs[e.paragraph];
        final a = e.firstLine;
        final b = e.firstLine + (e.lineCount > 0 ? e.lineCount : 0);
        int lower(double v) {
          var l = a;
          var h = b;
          while (l < h) {
            final mid = (l + h) >> 1;
            final line = m.lineAt(mid);
            if (_anchorY(e.dy + line.top, line.height) < v) {
              l = mid + 1;
            } else {
              h = mid;
            }
          }
          return l;
        }
        final first = lower(lo - _epsilon);
        final end = lower(hi - _epsilon);
        if (end > first) {
          out.entries.add(
            TextLinesItem(
              out.paragraph(m, src.sources[e.paragraph]),
              first,
              end - first,
              e.dx,
              e.dy,
            ),
          );
        }
      case BoxDecorationItem():
        final r = e.rect;
        if (r.height <= _epsilon) {
          if (inside(r.top)) out.entries.add(e);
          return;
        }
        final top = math.max(r.top, lo);
        final bottom = math.min(r.bottom, hi);
        if (bottom - top <= _epsilon) return;
        final cutTop = top > r.top + _epsilon;
        final cutBottom = bottom < r.bottom - _epsilon;
        if (!cutTop && !cutBottom) {
          out.entries.add(e);
          return;
        }
        final part = BoxDecorationItem(
          LayoutRect(r.left, top, r.width, bottom - top),
          e.hasBackground,
          List.unmodifiable([
            cutTop ? BorderSide.none : e.sides[0],
            e.sides[1],
            cutBottom ? BorderSide.none : e.sides[2],
            e.sides[3],
          ]),
          e.radii,
          node: e.node,
          styleRef: e.styleRef,
        );
        // A parte de baixo de uma caixa cortada (ou a continuação de uma
        // continuação) não é um começo de caixa.
        if (cutTop || _continued[e] == true) _continuation(part);
        out.entries.add(part);
      case ImageItem():
        if (inside(_anchorY(e.rect.top, e.rect.height))) out.entries.add(e);
      case ListMarkerItem():
        if (inside(e.baseline - 2 * _epsilon)) out.entries.add(e);
      case TableRegionItem():
        final part = _regionBetween(e, lo, hi);
        if (part != null) out.entries.add(part);
      default:
        return;
    }
  }

  /// A parte de [region], deslocada de ([dx], [dy]), entre [top] e [bottom];
  /// `null` se não há nenhuma.
  static TableRegionItem? _regionBetween(
    TableRegionItem region,
    double top,
    double bottom, {
    double dx = 0,
    double dy = 0,
  }) {
    final r = region.rect;
    final a = math.max(r.top + dy, top);
    final b = math.min(r.bottom + dy, bottom);
    if (b - a <= _epsilon) return null;
    if (dx == 0 && dy == 0 && a == r.top && b == r.bottom) return region;
    return region.withRect(LayoutRect(r.left + dx, a, r.width, b - a));
  }

  /// Itens indivisíveis do nível de cima de [out] (linhas e fragmentos
  /// embutidos, os que se sobrepõem unidos), em `y` crescente: os
  /// `cellLines` do [TableFragmenter].
  static List<(double, double)> _itemsOf(_Out? out) {
    if (out == null) return const [];
    final raw = <(double, double)>[];
    _rawItems(out, 0, raw);
    return _mergedItems(raw);
  }

  /// Os itens de [out] deslocados de [dy], sem ordenar nem unir, em [raw]
  /// ([_itemsOf]); com [images], também as imagens (indivisíveis).
  static void _rawItems(
    _Out out,
    double dy,
    List<(double, double)> raw, {
    bool images = false,
  }) {
    for (final e in out.entries) {
      switch (e) {
        case TextLinesItem():
          final m = out.paragraphs[e.paragraph];
          for (var i = e.firstLine; i < e.firstLine + e.lineCount; i++) {
            final l = m.lineAt(i);
            raw.add((dy + e.dy + l.top, dy + e.dy + l.top + l.height));
          }
        case ImageItem() when images:
          raw.add((dy + e.rect.top, dy + e.rect.bottom));
        case _Embed():
          // O topo é o do conteúdo inteiro, aninhado inclusive ([_deepV]):
          // uma tabela ou um float dentro da célula com margem negativa
          // começa acima do próprio topo, e o fragmentador (que traz o
          // conteúdo da célula para a página) e o [_cellsTop] o veem.
          final deep = _deepV(e.fragment).top;
          raw.add((
            dy + e.dy + (deep.isFinite ? math.min(0.0, deep) : 0.0),
            dy + e.dy + math.max(0.0, e.height),
          ));
        default:
          break;
      }
    }
  }

  /// [raw] em `y` crescente, com os itens que se sobrepõem unidos
  /// ([_itemsOf]).
  static List<(double, double)> _mergedItems(List<(double, double)> raw) {
    raw.sort((a, b) => a.$1.compareTo(b.$1));
    final items = <(double, double)>[];
    for (final it in raw) {
      if (!it.$1.isFinite || !it.$2.isFinite) continue;
      if (items.isNotEmpty && it.$1 < items.last.$2 - _epsilon) {
        final last = items.removeLast();
        items.add((last.$1, math.max(last.$2, it.$2)));
      } else {
        items.add(it);
      }
    }
    return items;
  }

  /// Acrescenta a [into] as posições de [out] deslocadas de ([dx], [dy]).
  /// O trecho com parágrafo ([_LayoutSpan]) já na página ([index]: primeiro
  /// índice de cada parágrafo) sai com o índice dele — o índice final, pois
  /// a página só acrescenta parágrafos; os outros seguem com o parágrafo,
  /// para [_pagePositions]. Devolve quantos seguiram.
  static int _addPositions(
    List<PositionSpan> into,
    _Out out,
    double dx,
    double dy,
    Map<MeasuredParagraph, int> index,
  ) {
    var pending = 0;
    // As linhas seguidas de um parágrafo apontam o mesmo: confere o último.
    MeasuredParagraph? last;
    int? lastIndex;
    for (final p in out.positions) {
      if (p is _LayoutSpan) {
        if (!identical(p.measured, last)) {
          last = p.measured;
          lastIndex = index[last];
        }
        if (lastIndex != null) {
          into.add(
            PositionSpan(
              p.rect.translate(dx, dy),
              p.node,
              p.start,
              p.end,
              paragraph: lastIndex,
              textStart: p.textStart,
            ),
          );
        } else {
          pending++;
          into.add(
            _LayoutSpan(
              p.rect.translate(dx, dy),
              p.node,
              p.start,
              p.end,
              p.measured,
              p.textStart,
            ),
          );
        }
      } else {
        into.add(
          PositionSpan(
            p.rect.translate(dx, dy),
            p.node,
            p.start,
            p.end,
            paragraph: p.paragraph,
            textStart: p.textStart,
            subtreeEnd: p.subtreeEnd,
          ),
        );
      }
    }
    return pending;
  }

  // Embutida: um caso a mais no `switch` tirava a chamada de [_emitPage] do
  // que o compilador embute, por item de toda página.
  @pragma('vm:prefer-inline')
  static PaintItem _moved(PaintItem item, double dx, double dy, int base) =>
      switch (item) {
        TextLinesItem() => TextLinesItem(
          item.paragraph + base,
          item.firstLine,
          item.lineCount,
          item.dx + dx,
          item.dy + dy,
        ),
        ImageItem() => ImageItem(
          item.path,
          item.rect.translate(dx, dy),
          item.objectFit,
          node: item.node,
          alt: item.alt,
        ),
        TableRegionItem() => item.withRect(item.rect.translate(dx, dy)),
        BoxDecorationItem() => BoxDecorationItem(
          item.rect.translate(dx, dy),
          item.hasBackground,
          item.sides,
          item.radii,
          node: item.node,
          styleRef: item.styleRef,
        ),
        ListMarkerItem() => ListMarkerItem(
          item.text,
          item.style,
          item.x + dx,
          item.baseline + dy,
          textStyle: item.textStyle,
          node: item.node,
        ),
      };

  // ------------------------------------------------------------ marcadores

  /// Põe os marcadores pendentes de [ctx] na linha de base [baseline] (ou,
  /// sem ela — NaN —, na do próprio marcador a partir de [top]).
  void _resolveMarkers(_Ctx ctx, double baseline, double top) {
    for (var i = _stack.length - 1; i >= 0 && ctx.pendingMarkers > 0; i--) {
      final f = _stack[i];
      if (f is _BlockFrame && identical(f.ctx, ctx) && f.marker != null) {
        _emitMarker(f, baseline, top);
      }
    }
  }

  void _emitMarker(_BlockFrame f, double baseline, double top) {
    final text = f.marker!;
    f.marker = null;
    f.ctx.pendingMarkers--;
    if (f.markerInside) f.ctx.pendingInside--;
    final m = _markerMetrics(f.box, text);
    final rtl =
        _keyword(f.style, PropertyId.direction, CssKeywords.ltr) ==
        CssKeywords.rtl;
    final right = f.contentLeft + f.contentWidth;
    final double x;
    if (f.markerInside) {
      x = rtl ? right - m.width : f.contentLeft;
    } else {
      x = rtl ? right + (m.width - m.textWidth) : f.contentLeft - m.width;
    }
    f.ctx.out.entries.add(
      ListMarkerItem(
        text,
        f.box.style,
        x,
        baseline.isNaN ? top + m.ascent : baseline,
        textStyle: m.style,
        node: f.box.node,
      ),
    );
  }

  /// Largura do marcador com o espaço que o separa do texto, largura só do
  /// texto e ascent, medidos com o estilo do item ([style], o do texto).
  ({double width, double textWidth, double ascent, TextStyleSpec style})
  _markerMetrics(BlockBox item, String text) {
    TextStyleSpec? style;
    (double, double) measure(String s) {
      final p = _build(
        InlineContentBox(
          node: item.node,
          segments: [GeneratedTextSegment(s, item.style, item.node)],
          startsBlock: false,
        ),
        0,
        null,
      );
      final runs = p.spec.runs;
      style ??= runs.isEmpty ? p.spec.baseStyle : runs.first.style;
      final m = context.measurer.layout(p.spec, double.infinity);
      try {
        return (m.maxIntrinsicWidth, m.lineAt(0).baseline);
      } finally {
        m.dispose();
      }
    }

    final (textWidth, ascent) = measure(text);
    final (width, _) = measure('$text ');
    return (width: width, textWidth: textWidth, ascent: ascent, style: style!);
  }

  // -------------------------------------------------------------- imagens

  /// Tamanho de [box] para o layout: o do arquivo ou, se ilegível, o do
  /// espaço que ela ainda ocupa ([_reservedSize]); `null` se nenhum.
  ImageSize? _sizeOf(ImageBox box) => _readableSize(box) ?? _reservedSize(box);

  /// Espaço de uma `<img>` ilegível sem `alt`, com `width` e `height` em px
  /// (do CSS ou dos atributos). Com `alt`, sai o texto dele; com `alt=""`,
  /// nada, porque o livro diz que ela é só enfeite.
  ImageSize? _reservedSize(ImageBox box) {
    if (box.alt != null || box.svgCover || box.path == document.path) {
      return null;
    }
    final s = _own(box);
    if (s == null) return null;
    double px(int property) {
      final v = s[property];
      return v is CssLength && v.percent == 0 && v.vw == 0 && v.vh == 0
          ? v.px
          : 0;
    }

    final width = px(PropertyId.width);
    final height = px(PropertyId.height);
    return width > 0 && height > 0 ? ImageSize(width, height) : null;
  }

  /// Tamanho intrínseco de [box] (o do `<svg>` prevalece), ou `null`.
  ImageSize? _readableSize(ImageBox box) {
    final s = box.intrinsicSize ?? context.imageSizes[box.path];
    if (s == null) return null;
    if (!(s.width > 0) || !(s.height > 0)) return null;
    if (!s.width.isFinite || !s.height.isFinite) return null;
    return s;
  }

  void _reportUnreadable(ImageBox box) {
    if (!_unreadable.add(box)) return;
    context.sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.layoutImageUnreadable,
        message: 'image without a readable size: ${box.path}',
        location: document.path,
      ),
    );
  }

  /// Imagem em nível de bloco.
  void _blockImage(_BlockFrame parent, ImageBox box) {
    final size = _sizeOf(box);
    if (size == null) {
      _reportUnreadable(box);
      final alt = box.alt;
      if (alt != null && alt.isNotEmpty) {
        _stack.add(
          _ParagraphFrame(
            parent.ctx,
            InlineContentBox(
              node: box.node,
              segments: [GeneratedTextSegment(alt, box.style, box.node)],
              startsBlock: false,
            ),
            parent,
          ),
        );
      }
      return;
    }
    final cw = parent.contentWidth;
    final outerMin = parent.ctx.absMin + parent.contentLeft;
    final outerMax = parent.ctx.absMax + parent.contentLeft;
    final pageLeft = identical(parent.ctx, _rootCtx)
        ? parent.contentLeft
        : null;
    final fragment = _imageFragment(
      box,
      size,
      cw,
      pageLeft: pageLeft,
      outerMin: outerMin,
      outerMax: outerMax,
    );
    _placeBlockFragment(
      parent.ctx,
      parent.contentLeft,
      cw,
      fragment,
      box.node,
      floats: parent.floats,
      style: _own(box),
      refit: (maxHeight) => _imageFragment(
        box,
        size,
        cw,
        pageLeft: pageLeft,
        maxHeight: math.max(1.0, maxHeight),
        outerMin: outerMin,
        outerMax: outerMax,
      ),
    );
  }

  /// Caixa da imagem (origem na caixa de borda) num contêiner de [cw] px,
  /// com a caixa de borda de no máximo [maxHeight] px de altura (padrão: a
  /// do fragmentador).
  _Fragment _imageFragment(
    ImageBox box,
    ImageSize size,
    double cw, {
    double? maxHeight,
    double outerMin = double.negativeInfinity,
    double outerMax = double.infinity,
    double? pageLeft,
  }) {
    final s = _own(box);
    final e = _edges(s, cw);
    // Átomo em linha (sem posição dada): só a área no contêiner; a posição
    // é limitada ao embuti-lo.
    _keepInside(
      box,
      e,
      cw,
      outerMin: outerMin,
      outerMax: outerMax,
      atom: !outerMin.isFinite,
    );
    // Trava vertical do átomo indivisível (Ruling T17c, P4): borda e
    // padding de cima e de baixo que sozinhos passam da página empurrariam
    // a imagem para fora dela — reduzidos à metade da página, na mesma
    // proporção, com `layout.contentLimited`.
    if (cw.isFinite && cw > 0 && e.h >= cw) {
      final k = cw / 2 / e.h;
      e
        ..bl *= k
        ..pl *= k
        ..pr *= k
        ..br *= k;
      _reportLimited(
        box.node,
        'image padding/border larger than the area: reduced to keep the '
        'image on the page',
      );
    }
    final page = maxHeight ?? fragmentainerHeight;
    if (page.isFinite && page > 0 && e.v >= page) {
      final k = page / 2 / e.v;
      e
        ..bt *= k
        ..pt *= k
        ..pb *= k
        ..bb *= k;
      _reportLimited(
        box.node,
        'image padding/border larger than the page: reduced to keep the '
        'image on the page',
      );
    }
    final (w, h) = _imageContentSize(
      s,
      e,
      size,
      cw,
      maxHeight: maxHeight,
      placed: outerMin.isFinite,
      pageLeft: pageLeft,
    );
    final bbw = w + e.h;
    final bbh = h + e.v;
    final out = _Out();
    final decoration = _decoration(
      box.style,
      LayoutRect(0, 0, bbw, bbh),
      node: box.node,
    );
    if (decoration != null) out.entries.add(decoration);
    final paintable = box.svgCover || box.path != document.path;
    if (_readableSize(box) == null) {
      // Só o espaço ([_reservedSize]).
      _reportUnreadable(box);
    } else if (paintable) {
      var fit = _keyword(s, PropertyId.objectFit, CssKeywords.fill);
      final par = box.svgCover ? box.intrinsicSize?.preserveAspectRatio : null;
      if (par != null) {
        fit = par.contains('slice')
            ? CssKeywords.cover
            : (par.trim() == 'none' ? CssKeywords.fill : CssKeywords.contain);
      }
      out.entries.add(
        ImageItem(
          box.path,
          LayoutRect(e.bl + e.pl, e.bt + e.pt, w, h),
          fit,
          node: box.node,
          alt: box.alt,
        ),
      );
    } else if (!_svgReported) {
      _svgReported = true;
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutUnsupported,
          message: 'embedded SVG: only its space is reserved',
          location: document.path,
        ),
      );
    }
    out.positions.add(
      PositionSpan(
        LayoutRect(0, 0, bbw, bbh),
        box.node,
        0,
        0,
        subtreeEnd: _subtreeEnd(box.node),
      ),
    );
    return _Fragment(out, bbw, bbh, double.nan, e);
  }

  /// Tamanho do conteúdo da imagem: `width`/`height` CSS (um só → pela
  /// proporção; nenhum → o intrínseco), `max-*`/`min-*`, e depois reduzida
  /// na proporção para caber em [cw] e na altura do fragmentador (ou em
  /// [maxHeight], a da caixa de borda). Lados ≤ 0 ou não finitos viram 1.
  (double, double) _imageContentSize(
    ComputedStyle? s,
    _Edges e,
    ImageSize size,
    double cw, {
    double? maxHeight,
    bool placed = false,
    double? pageLeft,
  }) {
    final borderBox =
        _keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox;
    double content(double v, double edges) => borderBox ? v - edges : v;
    var w = s == null
        ? double.nan
        : content(_length(s[PropertyId.width], cw), e.h);
    var h = s == null
        ? double.nan
        : content(_length(s[PropertyId.height], double.nan), e.v);
    final ratio = size.width / size.height;
    if (!w.isFinite && !h.isFinite) {
      w = size.width;
      h = size.height;
    } else if (!w.isFinite) {
      w = h * ratio;
    } else if (!h.isFinite) {
      h = w / ratio;
    }
    if (s != null) {
      final maxW = content(_length(s[PropertyId.maxWidth], cw), e.h);
      final maxH = content(_length(s[PropertyId.maxHeight], double.nan), e.v);
      if (maxW.isFinite && w > maxW && w > 0) {
        h *= maxW / w;
        w = maxW;
      }
      if (maxH.isFinite && h > maxH && h > 0) {
        w *= maxH / h;
        h = maxH;
      }
    }
    // A imagem cabe no espaço entre as margens: com a posição na página
    // dada ([placed], bloco), as margens negativas já vêm limitadas à
    // página pela trava horizontal e alargam a área (imagem que sangra,
    // Ruling T17c); num átomo em linha a posição só se sabe ao embutir,
    // então a margem negativa não alarga (senão 5000 px de margem dariam
    // uma imagem maior que a página).
    var availW = placed
        ? cw - e.ml - e.mr - e.h
        : cw - math.max(0.0, e.ml) - math.max(0.0, e.mr) - e.h;
    // No fluxo principal ([pageLeft]: onde o contêiner começa na página), a
    // margem negativa que leva a imagem até a borda esquerda da página a
    // deixa ir até a direita, também em linha. Num bloco estreitado por
    // `width` ou `max-width`, só a imagem com `width` próprio.
    if (pageLeft != null &&
        pageLeft > _epsilon &&
        e.ml <= -pageLeft + _epsilon &&
        (_length(s![PropertyId.width], cw).isFinite || !_inNarrowedBlock())) {
      availW = math.max(availW, contentWidth - math.max(0.0, e.mr) - e.h);
    }
    final availH = (maxHeight ?? fragmentainerHeight) - e.v;
    var scale = 1.0;
    if (availW.isFinite && w > availW && w > 0) scale = availW / w;
    if (availH.isFinite && h * scale > availH && h > 0) scale = availH / h;
    if (scale < 1) {
      w *= scale;
      h *= scale;
    }
    return (_atLeastOne(w), _atLeastOne(h));
  }

  /// Um dos blocos abertos no fluxo principal é mais estreito que o
  /// contêiner dele por ter `width` ou `max-width`.
  bool _inNarrowedBlock() {
    var available = contentWidth;
    for (final f in _stack) {
      if (f is! _BlockFrame) continue;
      final s = f.style;
      if (s != null &&
          f.width <
              available -
                  (f.e.mlAuto ? 0 : f.e.ml) -
                  (f.e.mrAuto ? 0 : f.e.mr) -
                  _epsilon &&
          (_length(s[PropertyId.width], available).isFinite ||
              _length(s[PropertyId.maxWidth], available).isFinite)) {
        return true;
      }
      available = f.contentWidth;
    }
    return false;
  }

  /// Põe um fragmento atômico (imagem, tabela) em nível de bloco, ao lado
  /// dos [floats] se couber na faixa, senão abaixo deles; `clear` de
  /// [style] desce até eles.
  ///
  /// No fluxo principal paginado: oferece o corte antes dele; [refit]
  /// refaz o fragmento com outra altura máxima da caixa de borda (imagem
  /// no início de uma página sem conteúdo, abaixo de margens: reduzida ao
  /// espaço que resta em vez de cortada — Carry T8); com [split] (tabela),
  /// um fragmento que não cabe no resto da página é partido: o corte antes
  /// dele só acontece se nem a primeira unidade ([_TableSplit.firstUnit])
  /// cabe.
  void _placeBlockFragment(
    _Ctx ctx,
    double cl,
    double cw,
    _Fragment fragment,
    int node, {
    FloatContext? floats,
    ComputedStyle? style,
    _Fragment Function(double maxHeight)? refit,
    _TableSplit? split,
    void Function()? then,
    double rise = 0,
    int? riseNode,
  }) {
    final e = fragment.edges;
    _addMargin(ctx, e.mt);
    _resolve(ctx);
    var top = ctx.y;
    var fcl = cl;
    var fcw = cw;
    final clearSide = _clearOf(style);
    if (floats != null &&
        clearSide != CssKeywords.none &&
        _hasPending(ctx, floats, clearSide)) {
      _flushPending(floats, clearSide);
      top = math.max(top, ctx.y);
    }
    void fit() {
      if (floats == null || floats.isEmpty) return;
      final clear = clearSide;
      if (clear != CssKeywords.none) {
        top = math.max(top, floats.clearY(clear));
      }
      final need =
          fragment.width + (e.mlAuto ? 0 : e.ml) + (e.mrAuto ? 0 : e.mr);
      final r = floats.fit(
        top,
        need,
        split?.firstUnit ?? fragment.height,
        containerLeft: cl,
        containerWidth: cw,
      );
      top = r.y;
      fcl = cl + r.slot.left;
      fcw = r.slot.width;
    }

    fit();
    final paged = _fragmenting && identical(ctx, _rootCtx);
    final unit = split?.firstUnit ?? fragment.height;
    _Candidate? candidate;
    // Um corte pode trazer floats adiados para o topo da página nova:
    // refaz a faixa (cada volta corta uma página; termina quando a caixa
    // fica no topo de uma página).
    for (var guard = 0; guard < 1 << 16; guard++) {
      if (paged) {
        _offer(
          candidate ??= _blockStart(
            top,
            DocumentPosition(spineIndex, node, 0),
            own: style,
          ),
        );
      }
      // Conteúdo indivisível acima da caixa ([rise], a legenda com margem
      // negativa interna) que chega ao topo da página: a caixa já está no
      // topo dela — cortar antes não a faz caber (na página seguinte ela
      // desceria o mesmo tanto).
      if (paged && rise > 0 && top - rise <= _pageTop + _epsilon) break;
      if (!_needsCut(ctx, top, unit)) break;
      _floatsChanged = false;
      _cutBefore(top, unit, minHeight: refit != null ? 1 : null);
      if (!_floatsChanged) break;
      fcl = cl;
      fcw = cw;
      fit();
    }
    if (_limited(ctx) && refit == null) {
      // Sem páginas a tabela não é partida: desce por todo o conteúdo dela.
      top += _intoLimit(node, top, fragment.out);
    }
    // Trava vertical comum, antes de pôr a caixa (onda A2, C1): o conteúdo
    // acima dela não começa acima do topo da página — a caixa desce.
    if (paged && rise > 0) {
      top += _intoPageV(
        riseNode ?? node,
        top - rise,
        'negative margin that put caption content above the top of the '
        'page: the table moves down',
      );
    }
    // Numa página ainda sem conteúdo, a caixa não muda de página (ficaria
    // em branco): é reduzida ao espaço que resta (também abaixo da fatia de
    // um float cortado — caso raro).
    if (paged &&
        refit != null &&
        !_pageHasContent &&
        top > _pageTop + _epsilon &&
        top < _pageTop + fragmentainerHeight &&
        top + fragment.height > _pageTop + fragmentainerHeight + _epsilon) {
      fragment = refit(_pageTop + fragmentainerHeight - top);
    }
    floats?.release(top);
    double left;
    if (e.mlAuto && e.mrAuto) {
      left = fcl + math.max(0, (fcw - fragment.width) / 2);
    } else if (e.mlAuto) {
      left = fcl + math.max(0, fcw - fragment.width - e.mr);
    } else {
      left = fcl + e.ml;
    }
    _mark(ctx, node, 0);
    if (ctx.pendingMarkers > 0) _resolveMarkers(ctx, double.nan, top);
    // Partida também quando o conteúdo de uma célula subiria acima do topo
    // da página: o fragmentador o traz para ela com a célula crescendo
    // (Ruling T17e, I2).
    if (split != null &&
        paged &&
        (top + fragment.height > _pageTop + fragmentainerHeight + _epsilon ||
            top + split.contentTop < _pageTop - _epsilon)) {
      // Partida página a página em unidades ([_SplitFrame]); o resto
      // (margem de baixo, [then]) quando ela termina.
      split.place(top, left, (y) {
        ctx.y = y;
        _addMargin(ctx, e.mb);
        then?.call();
      });
      return;
    }
    ctx.out.entries.add(
      _Embed(
        fragment.out,
        left,
        top,
        height: fragment.height,
        splitHeight: fragment.height,
      ),
    );
    ctx.y = top + fragment.height;
    _addMargin(ctx, e.mb);
    then?.call();
  }

  // ---------------------------------------------------------------- floats

  /// Abre o float [box] de [parent]: o conteúdo vira um contexto local
  /// (shrink-to-fit) e o fragmento é posto ao ser entregue.
  void _openFloat(_BlockFrame parent, FloatBox box) {
    final content = box.content;
    final cw = parent.contentWidth;
    void deliver(_Fragment fragment) => _placeFloat(parent, box, fragment);
    switch (content) {
      case ImageBox():
        final size = _sizeOf(content);
        if (size == null) {
          // Ilegível: o `alt` entra no fluxo como texto.
          _blockImage(parent, content);
          return;
        }
        deliver(
          _imageFragment(
            content,
            size,
            cw,
            outerMin: parent.ctx.absMin + parent.contentLeft,
            outerMax: parent.ctx.absMax + parent.contentLeft,
          ),
        );
      case TableBox():
        _stack.add(
          _TableFrame(
            _localTableCtx(
              content,
              cw,
              parent.ctx.absMin + parent.contentLeft,
              parent.ctx.absMax + parent.contentLeft,
            ),
            content,
            _keptEdges(
              content,
              cw,
              outerMin: parent.ctx.absMin + parent.contentLeft,
              outerMax: parent.ctx.absMax + parent.contentLeft,
            ),
            0,
            cw,
            deliver: deliver,
          ),
        );
      case BlockBox():
        _stack.add(
          _openBlock(
            _Ctx(_Out())
              ..owner = content.node
              ..inAtom = parent.ctx.inAtom
              ..rootFloat = identical(parent.ctx, _rootCtx),
            content,
            0,
            cw,
            root: true,
            shrink: true,
            deliver: deliver,
            outerMin: parent.ctx.absMin + parent.contentLeft,
            outerMax: parent.ctx.absMax + parent.contentLeft,
          ),
        );
      default:
        _openChild(parent, content);
    }
  }

  void _placeFloat(_BlockFrame parent, FloatBox box, _Fragment fragment) {
    final ctx = parent.ctx;
    final s = _own(box);
    final pending = _PendingFloat(
      box,
      fragment,
      parent.floats,
      parent.contentLeft,
      parent.contentWidth,
      right: _floatSide(box, s),
      clear: _clearOf(s),
      minY: ctx.y + ctx.strutPos + ctx.strutNeg,
    );
    final paged = ctx.paged && fragmentainerHeight.isFinite;
    // Um float não sobe acima de um anterior: com floats adiados, vai junto.
    if (paged && _pendingFloats.isNotEmpty) {
      _pendingFloats.add(pending);
      return;
    }
    if (!_tryPlaceFloat(ctx, pending, pending.minY)) {
      _pendingFloats.add(pending);
    }
  }

  /// Põe [p] no contexto dele a partir de [atY]; `false` (sem pôr) se, no
  /// fluxo paginado, ele não cabe no resto de uma página que já tem
  /// conteúdo — vai para a próxima (costura da Task 11).
  bool _tryPlaceFloat(_Ctx ctx, _PendingFloat p, double atY) {
    final fragment = p.fragment;
    final e = fragment.edges;
    final w = _nonNegative(e.ml + fragment.width + e.mr);
    final paged0 = ctx.paged && fragmentainerHeight.isFinite;
    // Margem de cima que levaria o conteúdo para além do teto de
    // [_maxFloatPages] páginas (onde ele não seria mostrado): reduzida
    // para o conteúdo caber no teto (Task 17: `ul` com fonte de 10000 px).
    var mt = e.mt;
    if (paged0) {
      // O conteúdo começa no máximo no topo da última página do teto (um
      // conteúdo de altura ~0 no fim exato do teto ficaria fora — P1).
      final room =
          _maxFloatPages * fragmentainerHeight -
          math.max(fragment.height, fragmentainerHeight);
      if (mt > room) mt = math.max(0.0, room);
    }
    // Um float adiado nunca sobe acima de onde apareceu no fluxo (N2).
    var y0 = math.max(atY, p.minY);
    if (p.clear != CssKeywords.none) {
      y0 = math.max(y0, p.floats.clearY(p.clear));
    }
    // Trava vertical comum ([_intoPageV]): nem a margem de cima negativa
    // do float nem a pendente no fluxo (de um irmão ou ancestral) o levam
    // acima do topo da página; num contexto local, quem embute ajusta.
    if (identical(ctx, _rootCtx)) {
      const what =
          'negative margin that put the float above the top of the page: '
          'reduced';
      y0 += _intoPageV(p.box.node, y0, what);
      if (mt < 0) mt += _intoPageV(p.box.node, y0 + mt, what);
    }
    if (_limited(ctx)) mt += _intoLimit(p.box.node, y0 + mt, fragment.out);
    // Margem de baixo negativa de um float mais alto que a página: a caixa
    // de margem não fica menor que o conteúdo (o corte entre páginas segue
    // a caixa de margem e o resto sumiria; Ruling T17b).
    var mb = e.mb;
    if (paged0 && mb < 0 && fragment.height > fragmentainerHeight + _epsilon) {
      mb = 0;
      _reportLimited(
        p.box.node,
        'negative bottom margin of a float taller than the page: reduced',
      );
    }
    // Conteúdo de altura ~0 (fonte de 1e-9 px) é um ponto que a caixa tem
    // de conter: a caixa não termina exatamente nele (P1, Ruling T17c).
    final fh = fragment.height < 2 * _epsilon && !_blank(fragment.out)
        ? 2 * _epsilon
        : fragment.height;
    var h = _nonNegative(mt + fh + mb);
    final paged = ctx.paged && fragmentainerHeight.isFinite;
    final oversized = paged && fragment.height > fragmentainerHeight + _epsilon;
    if (paged) {
      // Último recurso: cortado pelas páginas, até um teto.
      h = math.min(h, _maxFloatPages * fragmentainerHeight);
      var (y, _) = p.floats.locate(
        w,
        h,
        y0,
        containerLeft: p.cl,
        containerWidth: p.cw,
        right: p.right,
      );
      // Trava vertical do conteúdo, com a posição já conhecida (Ruling
      // T17e, I2): uma margem negativa dentro do float que poria o
      // conteúdo acima do topo da página desce o float no layout — a caixa
      // e o que ela ocupa crescem, e os cortes o veem (antes, a página o
      // movia ao ser montada, e a cauda passava do pé).
      if (identical(ctx, _rootCtx)) {
        final contentTop = _deepV(fragment.out).top;
        final need = contentTop.isFinite
            ? _pageTop - (y + mt + contentTop)
            : 0.0;
        if (need > _epsilon) {
          _reportLimited(
            p.box.node,
            'negative margin that put float content above the top of the '
            'page: reduced',
          );
          mt += need;
          h = math.min(
            _nonNegative(mt + fh + mb),
            _maxFloatPages * fragmentainerHeight,
          );
          (y, _) = p.floats.locate(
            w,
            h,
            y0,
            containerLeft: p.cl,
            containerWidth: p.cw,
            right: p.right,
          );
        }
      }
      // Não cabe no resto da página e não está no topo dela: vai para a
      // próxima (também numa página sem conteúdo — imagem não é cortada).
      if (y > _pageTop + _epsilon &&
          y + h > _pageTop + fragmentainerHeight + _epsilon) {
        return false;
      }
    }
    final placed = p.floats.place(
      p.box,
      w,
      h,
      y0,
      containerLeft: p.cl,
      containerWidth: p.cw,
      right: p.right,
    );
    final dx = placed.left + e.ml;
    final dy = placed.top + mt;
    // Num corte, o float muda de página pelo topo da caixa de margem (o
    // mesmo critério de [_floatsAcrossCut]). Num contexto local, pelo topo
    // do item ([_rawItems]), abaixo da margem: a faixa de uma página vai até
    // o topo do item seguinte, e um float ancorado na margem ficaria na
    // anterior, para lá do pé (#127).
    ctx.out.entries.add(
      _Embed(
        fragment.out,
        dx,
        dy,
        height: fragment.height,
        splitHeight: fragment.height,
        anchor: identical(ctx, _rootCtx)
            ? placed.top
            : math.max(placed.top, dy),
        solid: true,
        owner: p.box.node,
      ),
    );
    _floatsChanged = true;
    if (ctx.paged) {
      _mark(ctx, p.box.node, 0);
      if (placed.bottom > _flowFloatBottom) _flowFloatBottom = placed.bottom;
      if (paged) {
        _trackedFloats.add(
          _TrackedFloat(
            p.floats,
            placed,
            fragment.out,
            dx,
            dy,
            p.box.node,
            pointBelow: _pointAtEnd(dy + _deepV(fragment.out).point, placed),
          ),
        );
      }
      final local = _floatCapFrom.remove(p.box.content.node);
      if (oversized) {
        final beyond = _beyondFloatCap(
          p.box.node,
          fragment.out,
          _maxFloatPages * fragmentainerHeight - mt,
        );
        // Partido entre páginas até o teto de [_maxFloatPages] páginas: só
        // o que passa do teto não aparece — o que foi posto além dele
        // ([beyond]) e o que nem foi posto ([local], o teto do conteúdo
        // local). Um diagnóstico só, com a faixa do primeiro dos dois ao
        // fim do float. Sem nada além do teto, nada se perde: só
        // `layout.contentLimited`.
        var range = beyond.$1;
        if (local != null &&
            (_emptyRange(range) ||
                local.node < range.fromNode ||
                (local.node == range.fromNode &&
                    local.offset < range.fromOffset))) {
          range = (
            fromNode: local.node,
            fromOffset: local.offset,
            toNode: _subtreeEnd(p.box.node),
            toOffset: 0,
          );
        }
        if (_emptyRange(range)) {
          _reportLimited(
            p.box.node,
            'float taller than the page: split across pages',
          );
        } else {
          context.sink.report(
            Diagnostic(
              severity: DiagnosticSeverity.info,
              code: DiagnosticCodes.layoutOversizedContent,
              message:
                  'float taller than $_maxFloatPages pages '
                  '(${fragment.height} px): split across pages up to the '
                  'limit; the rest is not shown',
              location: nodeLocation(document.path, p.box.node, range: range),
            ),
          );
        }
        for (final box in beyond.$2) {
          context.sink.report(
            Diagnostic(
              severity: DiagnosticSeverity.info,
              code: DiagnosticCodes.layoutOversizedContent,
              message: 'float box beyond the page limit: clipped',
              location: nodeLocation(
                document.path,
                box,
                range: _elementOnly(box),
              ),
            ),
          );
        }
      } else if (local != null) {
        _reportLocalCap(p.box.content.node, local, atomic: false);
      }
    }
    return true;
  }

  /// Lado do float (`true` = direita): `inline-start`/`inline-end` pela
  /// direção do elemento (herdada do contêiner).
  bool _floatSide(FloatBox box, ComputedStyle? s) {
    final rtl =
        _keyword(s, PropertyId.direction, CssKeywords.ltr) == CssKeywords.rtl;
    return switch (_keyword(s, PropertyId.float, CssKeywords.none)) {
      CssKeywords.left => false,
      CssKeywords.right => true,
      CssKeywords.inlineStart => rtl,
      CssKeywords.inlineEnd => !rtl,
      _ => box.right,
    };
  }

  /// `clear` de [s] como `left`, `right`, `both` ou `none` (os lógicos
  /// pela direção do elemento).
  static int _clearOf(ComputedStyle? s) {
    final rtl =
        _keyword(s, PropertyId.direction, CssKeywords.ltr) == CssKeywords.rtl;
    return switch (_keyword(s, PropertyId.clear, CssKeywords.none)) {
      CssKeywords.left => CssKeywords.left,
      CssKeywords.right => CssKeywords.right,
      CssKeywords.both => CssKeywords.both,
      CssKeywords.inlineStart => rtl ? CssKeywords.right : CssKeywords.left,
      CssKeywords.inlineEnd => rtl ? CssKeywords.left : CssKeywords.right,
      _ => CssKeywords.none,
    };
  }

  /// [box] (estilo [s]) forma o próprio contexto de formatação: os floats
  /// de fora não entram nele.
  bool _ownContext(BlockBox box, ComputedStyle? s) {
    final kind = box.kind;
    if (kind == BlockKind.flowRoot ||
        kind == BlockKind.inlineBlock ||
        kind == BlockKind.tableCaption ||
        box is TableCellBox) {
      return true;
    }
    final overflow = _keyword(s, PropertyId.overflow, CssKeywords.visible);
    return overflow != CssKeywords.visible && overflow != CssKeywords.clip;
  }

  /// Largura (com as margens) que um bloco de contexto próprio precisa ao
  /// lado de floats: a da caixa com `width`, senão a mínima do conteúdo.
  double _bfcMinWidth(BlockBox box, ComputedStyle? s, double cw) {
    final e = _edges(s, cw);
    final width = s == null ? double.nan : _length(s[PropertyId.width], cw);
    final double bbw;
    if (width.isFinite) {
      bbw = _blockWidth(s, e, cw);
    } else {
      final (mn, _) = _borderBoxIntrinsic(box);
      bbw = mn;
    }
    return _nonNegative(bbw + e.ml + e.mr);
  }

  // ----------------------------------------------------------- parágrafos

  void _advanceParagraph(_ParagraphFrame f) {
    switch (f.state) {
      case 0:
        final original = f.box;
        f.box = _rewritten(original);
        _rewrites.remove(original);
        f.toLayout = _atomicsOf(f.box);
        f.state = 1;
      case 1:
        final cw = f.block.contentWidth;
        while (f.next < f.toLayout.length) {
          final box = f.toLayout[f.next];
          if (_startWarm(
            box,
            f.ctx.absMax + f.block.contentLeft,
            cw,
            atom: true,
          )) {
            return;
          }
          f.next++;
          switch (box) {
            case ImageBox():
              final size = _sizeOf(box);
              if (size != null) {
                f.atomics[box] = _atom(
                  box,
                  _imageFragment(box, size, cw, pageLeft: _pageLeft(f)),
                  cw,
                );
              }
            case BlockBox():
              final alone = f.flowAtoms ??= _atomsOnly(f);
              _stack.add(
                _openBlock(
                  _Ctx(_Out())
                    ..owner = box.node
                    // Numa célula que se abre, a linha dele também é partida
                    // (#133): teto de páginas, como o float dela.
                    ..atomic = !(alone && f.ctx.opens)
                    ..flowAtom = alone && !f.ctx.opens,
                  box,
                  0,
                  cw,
                  root: true,
                  shrink: true,
                  atom: true,
                  outerMin: _lineStartMin(f),
                  outerMax: f.ctx.absMax + f.block.contentLeft,
                  deliver: (fragment) =>
                      f.atomics[box] = _atom(box, fragment, cw),
                ),
              );
              return;
            case TableBox():
              _stack.add(
                _TableFrame(
                  _localTableCtx(
                    box,
                    cw,
                    _lineStartMin(f),
                    f.ctx.absMax + f.block.contentLeft,
                    atom: true,
                  )..atomic = true,
                  box,
                  _keptEdges(
                    box,
                    cw,
                    outerMin: f.ctx.absMin + f.block.contentLeft,
                    outerMax: f.ctx.absMax + f.block.contentLeft,
                    atom: true,
                  ),
                  0,
                  cw,
                  deliver: (fragment) =>
                      f.atomics[box] = _atom(box, fragment, cw),
                ),
              );
              return;
            default:
              break;
          }
        }
        _buildParagraph(f);
        f.state = 2;
      default:
        final past = _pastLocalCap(f.ctx);
        if (past) _reportPastCap(f.ctx, f.block.box, _resumeOf(f));
        if (past || _layoutChunk(f)) {
          _stack.removeLast();
        }
    }
  }

  /// O parágrafo [f] é do fluxo principal paginado, ou de uma célula que se
  /// abre ([_Ctx.opens]), e só tem átomos, branco
  /// e quebras ([_ParagraphFrame.flowAtoms]): o poema, o índice ou as
  /// colunas do PG em `inline-block`. Com texto visível ou ruby, o
  /// `inline-block` alto não seria partido ([_partitionable]) e o conteúdo
  /// além de uma página só custaria.
  bool _atomsOnly(_ParagraphFrame f) {
    final cell = f.ctx.opens;
    if (!_fragmenting || !(cell || identical(f.ctx, _rootCtx))) return false;
    // O marcador `inside` ainda por pôr é texto na primeira linha.
    if (cell && f.ctx.pendingInside > 0) return false;
    bool blank(String text, int start, int end) {
      for (var i = start; i < end; i++) {
        if (!_invisible(text.codeUnitAt(i))) return false;
      }
      return true;
    }

    for (final s in f.box.segments) {
      switch (s) {
        case TextSegment():
          if (!blank(_tree.textOf(s.node), s.start, s.end)) return false;
        case GeneratedTextSegment():
          if (!blank(s.text, 0, s.text.length)) return false;
        case RubySegment():
          return false;
        case InlineStart(:final style):
          // O átomo dentro de um trecho deslocado não é partido.
          if (cell && style >= 0 && shiftsInline(styled.styles[style])) {
            return false;
          }
        case AtomicSegment(:final box):
          // Numa célula, o `inline-table` tem sempre o teto de uma página.
          if (cell && box is TableBox) return false;
        case LineBreakSegment() || InlineEnd() || InlineSpace():
          break;
      }
    }
    return true;
  }

  /// Onde a área do bloco do parágrafo [f] começa na página, no fluxo
  /// principal; `null` num contexto local.
  double? _pageLeft(_ParagraphFrame f) =>
      identical(f.ctx, _rootCtx) ? f.block.contentLeft : null;

  /// Onde, na página, uma linha do parágrafo [f] pode começar no mínimo:
  /// o começo da área do bloco, recuado pelo `text-indent` negativo da
  /// primeira linha (que nunca passa da borda da página) — o átomo em linha
  /// fica dali para a direita.
  double _lineStartMin(_ParagraphFrame f) {
    final s = f.block.style;
    final ti = s == null
        ? 0.0
        : _length(s[PropertyId.textIndent], f.block.contentWidth);
    final start = f.ctx.absMin + f.block.contentLeft;
    return ti.isFinite && ti < 0 ? math.max(0.0, start + ti) : start;
  }

  /// O teto de altura do conteúdo do contexto local [ctx]
  /// ([_pastLocalCap]); infinito no fluxo principal e no `inline-block`
  /// de uma linha partida, que não têm teto.
  @pragma('vm:prefer-inline')
  double _localCap(_Ctx ctx) {
    // O `inline-block` de uma linha partida não tem teto de conteúdo: tudo
    // dele aparece, e o custo é o do que aparece (um teto em páginas
    // dependeria da fonte e da tela); o vão só de fatias tem o dele
    // ([_flowTallLine]).
    if (identical(ctx, _rootCtx) || !_fragmenting || ctx.flowAtom) {
      return double.infinity;
    }
    return ctx.atomic
        ? fragmentainerHeight
        : _maxFloatPages * fragmentainerHeight;
  }

  /// O conteúdo de [ctx] já passou do teto ([_localCap]): o resto não é
  /// posto, e quem para relata com [_reportPastCap]. À parte porque é
  /// conferido a cada bloco e pedaço de linha.
  @pragma('vm:prefer-inline')
  bool _pastLocalCap(_Ctx ctx) => ctx.y > _localCap(ctx) + _epsilon;

  /// Num contexto local (célula, float, `inline-block`, legenda), o
  /// conteúdo já passou do que pode aparecer — [_maxFloatPages] páginas (a
  /// linha da tabela e o float param nesse teto; o `inline-block` de uma
  /// linha partida entre páginas não tem teto), ou uma página num
  /// contexto atômico (`inline-block` aninhado e o que está dentro dele: o
  /// item é recortado na página) — e o resto não é posto: o custo fica limitado
  /// pelo que pode aparecer, com um `layout.oversizedContent` no dono do
  /// contexto (uma vez por contexto) cuja faixa vai de [from] (o primeiro
  /// conteúdo não posto) ao fim da subárvore do dono (Ruling r7).
  void _reportPastCap(_Ctx ctx, LayoutBox box, ({int node, int offset}) from) {
    if (!ctx.truncated) {
      ctx.truncated = true;
      // O float do fluxo principal relata o corte e o resto perdido num
      // diagnóstico só, ao ser posto ([_tryPlaceFloat]): guarda o começo
      // do que não foi posto.
      if (ctx.rootFloat) {
        _floatCapFrom[ctx.owner] = from;
        return;
      }
      _reportLocalCap(
        ctx.owner >= 0 ? ctx.owner : box.node,
        from,
        atomic: ctx.atomic,
      );
    }
  }

  /// O `layout.oversizedContent` do teto de um contexto local de [owner]
  /// ([_pastLocalCap]): a faixa vai de [from] (o primeiro conteúdo não
  /// posto) ao fim da subárvore do dono.
  void _reportLocalCap(
    int owner,
    ({int node, int offset}) from, {
    required bool atomic,
  }) {
    context.sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: atomic
            ? 'atomic box content taller than the page: the rest is not '
                  'placed (it would be clipped)'
            : 'local content taller than $_maxFloatPages pages: the '
                  'rest is not placed',
        location: nodeLocation(
          document.path,
          owner,
          range: (
            fromNode: from.node,
            fromOffset: from.offset,
            toNode: _subtreeEnd(owner),
            toOffset: 0,
          ),
        ),
      ),
    );
  }

  /// Começo do conteúdo não posto de um float do fluxo principal que
  /// passou do teto local, por nó do conteúdo do float: relatado junto com
  /// o corte do float ao pô-lo ([_tryPlaceFloat]).
  final Map<int, ({int node, int offset})> _floatCapFrom = {};

  /// [r] é a faixa vazia ([_nothing]).
  static bool _emptyRange(NodeRange r) =>
      r.fromNode == r.toNode && r.fromOffset == r.toOffset;

  /// Primeiro nó (pré-ordem) depois da subárvore de [node].
  int _subtreeEnd(int node) {
    for (var n = node; n >= 0; n = _tree.parentOf(n)) {
      final next = _tree.nextSiblingOf(n);
      if (next >= 0) return next;
    }
    return _tree.nodeCount;
  }

  /// A primeira posição de origem do conteúdo de [box] (o começo da faixa
  /// não posta quando um teto local corta antes dela).
  static ({int node, int offset}) _startOf(LayoutBox box) {
    var b = box;
    while (b is BlockBox &&
        b.kind == BlockKind.anonymous &&
        b.children.isNotEmpty) {
      b = b.children.first;
    }
    if (b is InlineContentBox) {
      for (final s in b.segments) {
        switch (s) {
          case TextSegment():
            return (node: s.node, offset: s.start);
          case AtomicSegment():
            return (node: s.box.node, offset: 0);
          case RubySegment():
            return (node: s.element, offset: 0);
          case LineBreakSegment():
            return (node: s.node, offset: 0);
          case InlineStart():
            return (node: s.element, offset: 0);
          case GeneratedTextSegment():
            return (node: s.element, offset: 0);
          case InlineEnd() || InlineSpace():
            continue;
        }
      }
    }
    return (node: b.node, offset: 0);
  }

  /// A posição de origem onde o parágrafo [f] retoma (o primeiro caractere
  /// ainda não posto).
  static ({int node, int offset}) _resumeOf(_ParagraphFrame f) {
    final p = f.p;
    if (p == null) return _startOf(f.box);
    final n = p.spec.text.length;
    if (f.resume >= n) return p.source.sourceEndAt(n - 1);
    return (
      node: p.source.nodeAt(f.resume),
      offset: p.source.nodeOffsetAt(f.resume),
    );
  }

  /// A faixa de origem da linha [start]..[end] do texto de [source]: do
  /// primeiro caractere ao fim do último que vem do documento (com a
  /// subárvore de um átomo no fim).
  static NodeRange _lineRange(SourceMap source, int start, int end) {
    final from = source.nodeAt(start);
    final fromOffset = source.nodeOffsetAt(start);
    var last = end - 1;
    while (last > start && !source.fromDocument(last)) {
      last--;
    }
    if (end <= start || !source.fromDocument(last)) {
      return (
        fromNode: from,
        fromOffset: fromOffset,
        toNode: from,
        toOffset: fromOffset,
      );
    }
    final to = source.sourceEndAt(last);
    return (
      fromNode: from,
      fromOffset: fromOffset,
      toNode: to.node,
      toOffset: to.offset,
    );
  }

  /// A faixa do float [node] que passa de [limit] px (no fragmento [out]):
  /// do menor ponto de origem de um trecho cujo fundo passa do limite ao
  /// fim da subárvore (vazia se nenhum trecho passa) e os nós das caixas
  /// cujo fundo/borda passa do limite — estas isentas só como caixa
  /// ([_elementOnly]), nunca o conteúdo delas antes do teto (Ruling T17c).
  (NodeRange, Set<int>) _beyondFloatCap(int node, _Out out, double limit) {
    var fromNode = -1;
    var fromOffset = 0;
    final boxes = <int>{};
    // Também as posições dos fragmentos embutidos (tabela, float ou átomo
    // dentro do float), cada um no seu deslocamento — sem recursão
    // (Ruling T17b: o conteúdo além do teto fica coberto pela faixa).
    final stack = <(_Out, double)>[(out, 0)];
    while (stack.isNotEmpty) {
      final (o, dy) = stack.removeLast();
      for (final ps in o.positions) {
        if (!(dy + ps.rect.top + ps.rect.height > limit + _epsilon)) continue;
        if (fromNode < 0 ||
            ps.node < fromNode ||
            (ps.node == fromNode && ps.start < fromOffset)) {
          fromNode = ps.node;
          fromOffset = ps.start;
        }
      }
      for (final e in o.entries) {
        if (e is _Embed) {
          stack.add((e.fragment, dy + e.dy));
        } else if (e is BoxDecorationItem &&
            e.node >= 0 &&
            dy + e.rect.top + e.rect.height > limit + _epsilon) {
          // Fundo/borda que passa do teto: a caixa dele também é cortada.
          boxes.add(e.node);
        }
      }
    }
    if (fromNode < 0) return (_nothing(node), boxes);
    return (
      (
        fromNode: fromNode,
        fromOffset: fromOffset,
        toNode: _subtreeEnd(node),
        toOffset: 0,
      ),
      boxes,
    );
  }

  /// `location` de [node] com a faixa da subárvore inteira dele (uma linha
  /// ou célula de tabela, uma tabela larga demais: o corte pode cair em
  /// qualquer parte dela).
  String _subtreeLocation(int node, {bool horizontal = false}) => nodeLocation(
    document.path,
    node,
    horizontal: horizontal,
    range: (
      fromNode: node,
      fromOffset: 0,
      toNode: _subtreeEnd(node),
      toOffset: 0,
    ),
  );

  /// Faixa só do elemento [node] (a caixa dele: fundo, bordas), sem o
  /// conteúdo.
  static NodeRange _elementOnly(int node) =>
      (fromNode: node, fromOffset: 0, toNode: node, toOffset: 1);

  /// Faixa vazia em [node]: o diagnóstico não isenta nada.
  static NodeRange _nothing(int node) =>
      (fromNode: node, fromOffset: 0, toNode: node, toOffset: 0);

  void _buildParagraph(_ParagraphFrame f) {
    final ctx = f.ctx;
    var box = f.box;
    // Marcadores `inside` pendentes entram no início do texto.
    // Só desce a pilha enquanto há `inside` pendente: os pendentes são
    // ancestrais sem conteúdo ainda, então cada quadro é visitado uma vez
    // (listas aninhadas fundas ficam lineares).
    if (ctx.pendingInside > 0) {
      final prefix = <InlineSegment>[];
      for (var i = _stack.length - 1; i >= 0 && ctx.pendingInside > 0; i--) {
        final g = _stack[i];
        if (g is! _BlockFrame || !identical(g.ctx, ctx)) continue;
        final text = g.marker;
        if (text == null || !g.markerInside) continue;
        g.marker = null;
        ctx.pendingMarkers--;
        ctx.pendingInside--;
        prefix.add(GeneratedTextSegment('$text ', g.box.style, g.box.node));
      }
      if (prefix.isNotEmpty) {
        box = InlineContentBox(
          node: box.node,
          segments: [...prefix.reversed, ...box.segments],
          startsBlock: box.startsBlock,
          firstLineStyle: box.firstLineStyle,
        );
        // Uma reconstrução (imagem reduzida) mantém o marcador.
        f.box = box;
      }
    }
    if (_fragmenting && identical(ctx, _rootCtx)) {
      final s = _styleOfNode(box.node) ?? f.block.style;
      f
        ..orphans = _count(s, PropertyId.orphans)
        ..widows = _count(s, PropertyId.widows);
    }
    final p = buildInlineParagraph(
      box,
      styled,
      _tree,
      containingWidth: f.block.contentWidth,
      columnWidth: contentWidth,
      viewportWidth: context.viewportWidth,
      viewportHeight: context.viewportHeight,
      fonts: context.fonts,
      measurer: context.measurer,
      bookLanguage: context.bookLanguage,
      hyphenation: context.hyphenation,
      sink: context.sink,
      onLimited: _spacingLimited,
      atomicSize: (segment) {
        final a = f.atomics[segment.box];
        if (a == null) return (width: 0, height: 0, baseline: 0);
        final e = a.edges;
        final height = e.mt + a.height + e.mb;
        return (
          width: e.ml + a.width + e.mr,
          height: height,
          baseline: a.baseline.isNaN ? height : e.mt + a.baseline,
        );
      },
    );
    // `white-space: nowrap`/`pre`: a linha não passa da área (o que passasse
    // da página sumiria — Task 21b, I2). Medida com limite, ela só quebra
    // quando não cabe: primeiro nos espaços do documento (como `pre-wrap`)
    // e, no meio de uma palavra, só quando ela sozinha não cabe.
    var q = p.noWrap ? p.wrapping((i) => _documentSpace(p.source, i)) : p;
    // `text-indent` negativo que poria a primeira linha antes do começo do
    // contexto: limitado (Task 21b, I2).
    // LTR: a linha começa `indent` antes do começo da área; RTL: termina
    // `indent` depois do fim dela — nos dois, até a borda da página, com a
    // posição absoluta possível do contexto ([_Ctx.absMin] — [absMax]).
    if (q.indent < 0) {
      final rtl = q.spec.direction == TextDirectionSpec.rtl;
      final areaLeftMin = f.ctx.absMin + f.block.contentLeft;
      final areaRightMax = f.ctx.inAtom
          ? double.infinity
          : f.ctx.absMax + f.block.contentLeft + f.block.contentWidth;
      final limit = _intoSpan(
        f.block.box.node,
        rtl ? 0 : areaLeftMin + q.indent,
        rtl ? areaRightMax - q.indent : 0,
        'negative text-indent put text outside the page: limited',
      );
      final back = rtl ? limit.down : limit.up;
      if (back > 0) q = q.withIndent(math.min(0.0, q.indent + back));
    }
    // `text-indent` positivo (LTR) que poria o começo da primeira linha
    // além da área ou da página: limitado a deixar 1 px.
    if (q.spec.direction != TextDirectionSpec.rtl) {
      final areaLeftMax = f.ctx.absMax + f.block.contentLeft;
      // Sobra ao menos 1em (até a área inteira) para a primeira palavra.
      final space = math.min(f.block.contentWidth, contentWidth - areaLeftMax);
      final em = _emOf(f.block.style);
      final room = math.max(0.0, space - math.min(em, space));
      final limited = q.withPositiveIndentAtMost(room);
      if (!identical(limited, q)) {
        q = limited;
        _reportLimited(
          f.block.box.node,
          'text-indent put text outside the page: limited',
        );
      }
    }
    f
      ..p = q
      ..unbroken = null;
    final text = p.spec.text;
    final objects = <int>[];
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0xFFFC) objects.add(i);
    }
    f.objects = Int32List.fromList(objects);
  }

  /// Faz um pedaço das linhas de [f]; `true` no fim do parágrafo.
  bool _layoutChunk(_ParagraphFrame f) {
    final p = f.p!;
    final n = p.spec.text.length;
    if (f.resume >= n) return true;
    final chunk = math.max(1, chunkChars);
    // Parágrafo maior que o pedaço: cada unidade mede uma janela de
    // [chunkChars] e para (custo ≈ caracteres previstos pelo paginador,
    // Task 12); o restante cabendo num pedaço vai de uma vez.
    final big = n - f.resume > chunk;
    final width = f.block.contentWidth;
    final cl = f.block.contentLeft;
    final floats = f.block.floats;
    final ctx = f.ctx;
    _resolve(ctx);
    var y0 = ctx.y;
    LineSlots slots = (_, _) => LineSlot(0, width);
    final besideFloats = !floats.isEmpty;
    bool narrowed(LineSlot slot) =>
        slot.left > _epsilon || slot.width < width - _epsilon;
    if (besideFloats) {
      final style = p.spec.baseStyle;
      final hint = _nonNegative((style.lineHeight ?? 1.2) * style.fontSize);
      // Ruling T9 I3: a linha só fica ao lado dos floats se a faixa
      // comporta a próxima unidade inquebrável; senão desce (cada volta
      // passa o fundo de um float).
      double? unit;
      while (true) {
        final slot = floats.slotAt(y0, hint, width, containerLeft: cl);
        if (!narrowed(slot)) break;
        if (slot.width > 0) {
          unit ??= _unitWidth(f, f.resume);
          if (slot.width >= unit - _epsilon) break;
        }
        final next = floats.bandEnd(y0, hint);
        if (!next.isFinite || next <= y0) break;
        y0 = next;
        floats.release(y0);
      }
      ctx.y = y0;
      floats.release(y0);
      final top0 = y0;
      slots = (top, h) =>
          floats.slotAt(top0 + top, h, width, containerLeft: cl);
    }
    // `widows` (F-17): um pedaço que não termina o parágrafo guarda as
    // últimas `widows − 2` linhas aceitas para o pedaço seguinte (a medida
    // já deixa a última de fora, ou o parágrafo segue depois do pedaço).
    // Assim toda linha pintada de um pedaço que não é o último tem ao
    // menos `widows` linhas dali ao fim do parágrafo, e a penalidade das
    // viúvas (que só o último pedaço vê) fica certa por construção — as
    // quebras não dependem do tamanho do pedaço. Um pedaço com linhas de
    // menos para guardar é medido de novo, maior (no máximo até o fim).
    final hold = f.widows > 2 ? f.widows - 2 : 0;
    var size = chunk;
    var measurements = big ? 1 : 1 << 30;
    ParagraphLayout layout;
    while (true) {
      layout = layoutParagraph(
        p,
        measurer: context.measurer,
        slots: slots,
        fromSourceOffset: f.resume,
        maxMeasurements: measurements,
        firstWindowChars: big ? math.min(size, f.window ?? size) : null,
        chunkChars: size,
        overflow: (offset) => _overflowRule(p, offset),
      );
      final l = layout.lines;
      if (hold == 0 ||
          l.isEmpty ||
          l.last.sourceEnd >= n ||
          l.length > hold ||
          measurements >= 1 << 30) {
        break;
      }
      layout.dispose();
      size = size >= n ? n : 2 * size;
      measurements = size >= n - f.resume ? 1 << 30 : 2 * measurements;
    }
    final lines = layout.lines;
    if (lines.isEmpty) {
      layout.dispose();
      return true;
    }
    final held = lines.last.sourceEnd >= n ? 0 : hold;
    if (big) {
      final used = lines.last.sourceEnd - f.resume;
      final window = f.window ?? chunk;
      f.window = 4 * used < window ? 2 * used : math.min(chunk, 2 * window);
    }
    if (_shrinkImages(f, layout, y0)) {
      layout.dispose();
      _buildParagraph(f);
      return false;
    }
    // Uma linha ao lado de floats que partiu a sua primeira unidade
    // inquebrável (a faixa não a comporta): ela e as seguintes são
    // refeitas abaixo do float que aperta.
    var limit = lines.length;
    if (besideFloats) {
      final end = floats.maxBottom;
      final text = y0 < end ? f.unbroken ??= _unbroken(p).text : '';
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final top = y0 + line.top;
        if (top >= end) break;
        final slot = floats.slotAt(top, line.height, width, containerLeft: cl);
        if (!narrowed(slot)) continue;
        // Partiu a primeira unidade, ou ela (palavra, átomo em linha) passa
        // da faixa.
        if (_holdsFirstUnit(text, line.sourceStart, line.sourceEnd) &&
            line.width <= slot.width + _unitTolerance) {
          continue;
        }
        if (i == 0) {
          // Já no início: desce para baixo do float e mede de novo (a
          // faixa estreitada tem float cruzando, então `next` > `top`).
          final next = floats.bandEnd(top, line.height);
          if (!next.isFinite || next <= y0) break;
          layout.dispose();
          ctx.y = next;
          floats.release(next);
          return false;
        }
        limit = i;
        break;
      }
    }
    // Ao menos uma linha (avanço garantido).
    if (held > 0) limit = math.min(limit, math.max(1, lines.length - held));
    // O teto de um contexto local vale por linha, não por pedaço: a primeira
    // que começa além dele já não é posta, e o que aparece não depende do
    // tamanho do pedaço (#127). O do átomo, recortado numa página, segue por
    // pedaço.
    if (!ctx.atomic && !identical(ctx, _rootCtx)) {
      final cap = _localCap(ctx) + _epsilon;
      if (y0 + layout.height > cap) {
        for (var i = 1; i < limit; i++) {
          if (y0 + lines[i].top > cap) {
            limit = i;
            break;
          }
        }
      }
    }
    final painted = _paintLines(f, layout, y0, limit);
    if (painted < lines.length) {
      final next = lines[painted];
      ctx.y = y0 + next.top;
      // Trava vertical comum: a linha que ficou acima do topo de uma página
      // nova (o corte passou do topo dela, [_lineCut]) recomeça nele.
      if (!f.ceiling.isNaN) {
        final lift = f.ceiling + f.rise - ctx.y;
        if (lift > 0) ctx.y += lift;
        _reportLimited(
          f.block.box.node,
          'negative margin that put inline box content too far above its '
          'line: the line moves down',
        );
      } else if (_fragmenting && identical(ctx, _rootCtx)) {
        ctx.y += _intoPageV(
          f.block.box.node,
          ctx.y,
          'line overlapped by a negative margin split by the page break: '
          'restarts at the top of the page',
        );
        // E o conteúdo dos átomos dela também ([_paintLines]).
        if (f.rise > 0) {
          ctx.y += _intoPageV(
            f.block.box.node,
            ctx.y - f.rise,
            'negative margin that put inline box content above the top of '
            'the page: the line moves down',
          );
        }
      }
      f.rise = 0;
      f.resume = next.sourceStart;
      return false;
    }
    ctx.y = y0 + layout.height;
    f.resume = lines.last.sourceEnd;
    return f.resume >= n;
  }

  /// Como partir a palavra de [p] em [offset], que não cabe na linha: na
  /// sílaba, com hífen, se há padrões para o idioma dela — com qualquer
  /// `hyphens`, porque ela seria cortada de todo modo. Código (`code`,
  /// `pre`..., fonte monoespaçada) não ganha hífen; em `white-space: pre` e
  /// `nowrap` fica o corte do medidor (`null`).
  OverflowRule? _overflowRule(InlineParagraph p, int offset) {
    final style = _runStyleAt(p.spec, offset);
    final ref = style.styleRef;
    if (ref >= 0) {
      final ws = styled.styles[ref][PropertyId.whiteSpace];
      if (ws is CssKeyword &&
          (ws.id == CssKeywords.nowrap || ws.id == CssKeywords.pre)) {
        return null;
      }
    }
    final lang = style.locale;
    if (lang == null ||
        style.fontFamilies.contains('monospace') ||
        _inCode(p.source.nodeAt(offset))) {
      return (hyphenator: null);
    }
    return (hyphenator: context.hyphenation?.peek(lang));
  }

  /// [node] está dentro de um elemento de código.
  bool _inCode(int node) {
    for (var n = node; n >= 0; n = _tree.parentOf(n)) {
      if (_tree.kindOf(n) == NodeKind.element &&
          _codeElements.contains(_tree.localNameOf(n))) {
        return true;
      }
    }
    return false;
  }

  static const Set<String> _codeElements = {
    'code',
    'kbd',
    'listing',
    'plaintext',
    'pre',
    'samp',
    'tt',
    'xmp',
  };

  /// Estilo do caractere de [spec] em [offset].
  static TextStyleSpec _runStyleAt(ParagraphSpec spec, int offset) {
    final runs = spec.runs;
    var lo = 0;
    var hi = runs.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (runs[mid].end <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < runs.length && runs[lo].start <= offset
        ? runs[lo].style
        : spec.baseStyle;
  }

  /// Carry T8: uma linha com imagem em linha que passaria da página (mais
  /// alta que ela, ou, na primeira linha de uma página ainda sem conteúdo,
  /// mais alta que o espaço abaixo das margens) tem as imagens reduzidas
  /// pelo excesso; `true` se reduziu (o parágrafo é refeito). Cada imagem
  /// é reduzida no máximo [_maxShrinks] vezes.
  bool _shrinkImages(_ParagraphFrame f, ParagraphLayout layout, double y0) {
    if (!_fragmenting || !identical(f.ctx, _rootCtx)) return false;
    final p = f.p!;
    final lines = layout.lines;
    final objects = f.objects;
    if (objects.isEmpty) return false;
    final h = fragmentainerHeight;
    var changed = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final top = y0 + line.top;
      var room = h;
      if (i == 0 && !_pageHasContent && top > _pageTop + _epsilon) {
        room = _pageTop + h - top;
      }
      final over = line.height - room;
      if (!(over > _epsilon) || room <= 0) continue;
      for (
        var g = _lowerBound(objects, line.sourceStart);
        g < objects.length && objects[g] < line.sourceEnd;
        g++
      ) {
        if (g >= p.spec.placeholders.length) break;
        final spec = p.spec.placeholders[g];
        if (spec.kind != PlaceholderKind.image) continue;
        final ref = spec.ref;
        if (ref < 0 || ref >= p.atomics.length) continue;
        final box = p.atomics[ref].box;
        if (box is! ImageBox || (f.shrunk[box] ?? 0) >= _maxShrinks) continue;
        final a = f.atomics[box];
        final size = _sizeOf(box);
        if (a == null || size == null || a.height <= over) continue;
        f.atomics[box] = _atom(
          box,
          _imageFragment(
            box,
            size,
            f.block.contentWidth,
            pageLeft: _pageLeft(f),
            maxHeight: a.height - over,
          ),
          f.block.contentWidth,
        );
        f.shrunk[box] = (f.shrunk[box] ?? 0) + 1;
        changed = true;
      }
    }
    return changed;
  }

  /// A menor altura a que [line] chega reduzindo as imagens em linha que
  /// ainda podem ser reduzidas (aproximação: a altura menos a da maior
  /// delas, com as margens); sem nenhuma, a própria altura.
  double _lineMinHeight(_ParagraphFrame f, LaidLine line) {
    final p = f.p!;
    final objects = f.objects;
    var tallest = 0.0;
    for (
      var g = _lowerBound(objects, line.sourceStart);
      g < objects.length && objects[g] < line.sourceEnd;
      g++
    ) {
      if (g >= p.spec.placeholders.length) break;
      final spec = p.spec.placeholders[g];
      if (spec.kind != PlaceholderKind.image) continue;
      final ref = spec.ref;
      if (ref < 0 || ref >= p.atomics.length) continue;
      final box = p.atomics[ref].box;
      if (box is! ImageBox || (f.shrunk[box] ?? 0) >= _maxShrinks) continue;
      final a = f.atomics[box];
      if (a == null) continue;
      final outer = a.edges.mt + a.height + a.edges.mb;
      if (outer > tallest) tallest = outer;
    }
    if (tallest <= 0) return line.height;
    final base = p.spec.baseStyle;
    final strut = _nonNegative((base.lineHeight ?? 1.2) * base.fontSize);
    return math.max(math.max(1.0, strut), line.height - tallest);
  }

  /// Largura da unidade inquebrável que começa em [start] (até o primeiro
  /// ponto de quebra: espaço, U+00AD — com o `-` desenhado —, hífen,
  /// ideograma ou objeto), medida sem limite.
  double _unitWidth(_ParagraphFrame f, int start) {
    final p = f.p!;
    final text = f.unbroken ??= _unbroken(p).text;
    final end = _unitEnd(text, start);
    final shy = end > start && text.codeUnitAt(end - 1) == 0xAD;
    final spec = specFrom(
      p,
      start,
      sourceEnd: shy ? end - 1 : end,
      suffix: shy ? '-' : null,
    );
    final m = context.measurer.layout(spec, double.infinity);
    try {
      return m.maxIntrinsicWidth;
    } finally {
      m.dispose();
    }
  }

  /// Pinta as linhas `[0, limit)` de [layout] a partir de [y0]; devolve
  /// quantas pintou (menos que [limit] se um corte de página mudou os
  /// floats: as seguintes precisam ser medidas de novo).
  int _paintLines(
    _ParagraphFrame f,
    ParagraphLayout layout,
    double y0,
    int limit,
  ) {
    final ctx = f.ctx;
    final p = f.p!;
    final cl = f.block.contentLeft;
    final pieces = layout.pieces;
    final used = List<bool>.filled(pieces.length, false);
    final extras = <Object>[];
    final subSpans = <PositionSpan>[];
    var gPiece = -1;
    var gFirst = 0;
    var gCount = 0;
    var gdx = 0.0;
    var gdy = 0.0;
    var gDelta = 0;

    bool inWord(int offset) => cutsWord(p.spec.text, offset);

    // A ligação [map] com o deslocamento [delta] só é criada na primeira
    // vez que o parágrafo entra na saída.
    int indexOf(
      MeasuredParagraph m,
      SourceMap? map, [
      int delta = 0,
      bool hyphen = false,
      int? textEnd,
    ]) {
      final out = ctx.out;
      if (!identical(f.indexOut, out)) {
        f
          ..indexOut = out
          ..index.clear();
      }
      return f.index[m] ??= out.paragraph(
        m,
        map == null
            ? null
            : ParagraphSource(
                map,
                delta,
                hyphen: hyphen,
                startsInWord: identical(map, p.source) && inWord(-delta),
                endsInWord:
                    !hyphen &&
                    identical(map, p.source) &&
                    inWord((textEnd ?? m.spec.text.length) - delta),
                textEnd: textEnd,
              ),
      );
    }

    void flush() {
      if (gPiece >= 0) {
        ctx.out.entries.add(
          TextLinesItem(
            indexOf(pieces[gPiece], p.source, gDelta),
            gFirst,
            gCount,
            gdx,
            gdy,
          ),
        );
        gPiece = -1;
      }
      ctx.out.entries.addAll(extras);
      extras.clear();
    }

    final paged = _fragmenting && identical(ctx, _rootCtx);
    // Só o parágrafo cujos átomos saíram sem o teto de uma página: esse teto é
    // conferido por pedaço, e abertos eles mostrariam o que coube em cada um.
    final opens = _fragmenting && ctx.opens && f.flowAtoms == true;
    final limited = _limited(ctx) && f.objects.isNotEmpty;
    // Linhas que faltam depois de cada uma, se o parágrafo termina nesta
    // medida (senão, viúvas satisfeitas: há mais pedaços).
    final ends =
        layout.lines.isNotEmpty &&
        layout.lines.last.sourceEnd >= p.spec.text.length;
    var painted = 0;
    for (; painted < limit; painted++) {
      final line = layout.lines[painted];
      final top = y0 + line.top;
      // Trava vertical comum, antes do corte (onda A2, C1): o conteúdo dos
      // átomos da linha que sobe acima dela ([rise]) não começa acima do
      // topo da página — se começaria, a linha desce (abaixo). Com ele
      // no topo da página, a linha está no topo dela: cortar antes não a
      // faz caber (na página seguinte ela desceria o mesmo tanto).
      final rise = paged || limited ? _lineRise(f, line, pieces) : 0.0;
      if (paged) {
        final start = DocumentPosition(
          spineIndex,
          p.source.nodeAt(line.sourceStart),
          p.source.nodeOffsetAt(line.sourceStart),
        );
        if (f.lineIndex == 0) {
          _offer(f.first ??= _blockStart(top, start));
        } else {
          var penalty = 0;
          if (f.lineIndex < f.orphans) penalty |= BreakCandidate.orphans;
          if (ends && layout.lines.length - painted < f.widows) {
            penalty |= BreakCandidate.widows;
          }
          if (_avoidDepth > 0) penalty |= BreakCandidate.avoidInside;
          _offer(
            _Candidate(
              BreakCandidate(top, BreakClass.betweenLines, penalty),
              start,
              crossed: _crossed(top),
            ),
          );
        }
      }
      // Com o conteúdo dos átomos acima dela, a linha não cabe numa página
      // (em posição nenhuma: no topo ela desce [rise]). Só átomos e branco
      // (o poema ou o índice do PG em `inline-block`, colunas lado a lado):
      // partida entre as linhas internas deles ([_flowTallLine]), e a
      // unidade que tem de caber para ela começar na página é só o começo
      // dela, até o primeiro item dos átomos ([_tallHead]); senão,
      // recortada como último recurso.
      final over = paged && line.height + rise > fragmentainerHeight + _epsilon;
      final tall = over && _partitionable(f, line);
      final unit = tall ? _tallHead(f, line, pieces) : line.height;
      // Página ainda sem conteúdo, a linha cabe numa página mas não abaixo
      // do padding/borda/margem dos blocos que abrem nela, nem reduzindo as
      // imagens: vai para o topo da seguinte (a que sobra só tem fundos e
      // bordas e não sai — [_emitPage]). O corte não passa da pintura além
      // do pé ([_cut]): pode precisar de mais de uma volta (uma página com
      // a fatia do bloco decorado, depois a linha no topo da seguinte).
      var lineMoved = false;
      for (var guard = 0; guard < 1 << 16; guard++) {
        if (!(paged &&
            !_pageHasContent &&
            top - rise > _pageTop + _epsilon &&
            unit <= fragmentainerHeight + _epsilon &&
            top + unit > _pageTop + fragmentainerHeight + _epsilon &&
            top - _pageTop + (tall ? unit : _lineMinHeight(f, line)) >
                fragmentainerHeight + _epsilon)) {
          break;
        }
        flush();
        _floatsChanged = false;
        _floatPages(top);
        final before = _pageTop;
        if (top > _pageTop + _epsilon) {
          _cut(top, floatsFrom: top, bareStarts: true);
        }
        if (_floatsChanged) {
          lineMoved = true;
          break;
        }
        if (!(_pageTop > before + _epsilon)) break;
      }
      if (lineMoved) break;
      if (top - rise > _pageTop + _epsilon && _needsCut(ctx, top, unit)) {
        flush();
        _floatsChanged = false;
        final minHeight = tall ? unit : _lineMinHeight(f, line);
        _cutBefore(top, unit, minHeight: minHeight);
        // O corte passou do topo da linha (ela atravessava uma linha já
        // posta, [_lineCut]): ela é medida de novo a partir do topo da
        // página nova ([_layoutChunk]), sem começar acima dele.
        if (_floatsChanged || top < _pageTop - _epsilon) break;
        // Subiu até a borda de um bloco e a linha ainda passa da página
        // nova (sem conteúdo): medida de novo, com as imagens reduzidas ao
        // espaço que resta (Carry T8).
        if (minHeight < unit - _epsilon &&
            !_pageHasContent &&
            top + unit > _pageTop + fragmentainerHeight + _epsilon) {
          break;
        }
      }
      // A linha desce: medida de novo a partir do topo novo
      // ([_layoutChunk], com [_ParagraphFrame.rise]).
      if (rise > 0) {
        // Sem páginas, o limite de subida conta do topo da linha: não
        // depende de em quantos pedaços o parágrafo é medido.
        final ceiling = !limited
            ? _pageTop
            : f.ceiling.isNaN
            ? math.max(_limit, top - riseLimit)
            : f.ceiling;
        if (ceiling - (top - rise) > _epsilon) {
          f.rise = rise;
          if (limited) f.ceiling = ceiling;
          break;
        }
      }
      if (limited) f.ceiling = double.nan;
      if (paged && rise > 0) {
        _risenLines
          ..removeWhere((l) => l.$1 < _pageTop - _epsilon)
          ..add((top, rise));
      }
      if (over && !tall) {
        context.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message:
                'line taller than the page (${line.height + rise} px): '
                'clipped at the edge',
            location: nodeLocation(
              document.path,
              f.block.box.node,
              range: _lineRange(p.source, line.sourceStart, line.sourceEnd),
            ),
          ),
        );
      }
      // Linha mais larga que a página inteira (um caractere ou átomo maior
      // que a largura): não há trava que a faça caber — corte de último
      // recurso, relatado uma vez por linha com a faixa dela (Ruling r7:
      // só ela fica isenta).
      final wide = line.width > contentWidth + _epsilon
          ? _lineRange(p.source, line.sourceStart, line.sourceEnd)
          : null;
      if (wide != null && _wideLines.add(wide)) {
        context.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message:
                'line wider than the page (${line.width} px): '
                'clipped at the edge',
            location: nodeLocation(
              document.path,
              f.block.box.node,
              range: wide,
              horizontal: true,
            ),
          ),
        );
      }
      f.lineIndex++;
      _mark(
        ctx,
        p.source.nodeAt(line.sourceStart),
        p.source.nodeOffsetAt(line.sourceStart),
      );
      if (ctx.pendingMarkers > 0) {
        _resolveMarkers(ctx, y0 + line.baseline, top);
      }
      // A linha partida é posta à parte e distribuída pelas páginas depois.
      // Numa célula (#133), por quem a parte ([_CellFlow]).
      final tallInCell =
          opens &&
          line.height > fragmentainerHeight + _epsilon &&
          _partitionable(f, line);
      _Out? flowOut;
      if (tall || tallInCell) {
        flush();
        flowOut = ctx.out;
        ctx.out = _Out();
      }
      final remounted = line.remountedPiece;
      final paint = remounted ?? line.piece;
      final m = pieces[paint];
      final info = m.lineAt(remounted == null ? line.lineInPiece : 0);
      // O texto do pedaço (ou da linha remontada) é o do parágrafo de
      // layout a partir de `line.sourceStart − info.start`.
      final textOffset = info.start - line.sourceStart;
      final double ox;
      final double oy;
      if (remounted != null) {
        flush();
        ox = cl + line.left;
        oy = y0 + line.baseline - info.baseline;
        used[remounted] = true;
        ctx.out.entries.add(
          TextLinesItem(
            indexOf(
              m,
              p.source,
              textOffset,
              line.hyphenated,
              // A marca de direção do fim não vale caractere do livro, nem o
              // `-` que não está no lugar de um U+00AD.
              insertedHyphenIndex(m.spec.text) +
                  (line.hyphenated &&
                          p.spec.text.codeUnitAt(line.sourceEnd - 1) != 0xAD
                      ? 0
                      : 1),
            ),
            0,
            1,
            ox,
            oy,
          ),
        );
      } else {
        ox = cl + line.left - info.left;
        oy = y0 + line.top - info.top;
        used[line.piece] = true;
        if (gPiece == line.piece &&
            gFirst + gCount == line.lineInPiece &&
            (gdx - ox).abs() <= _sameOrigin &&
            (gdy - oy).abs() <= _sameOrigin) {
          gCount++;
        } else {
          flush();
          gPiece = line.piece;
          gFirst = line.lineInPiece;
          gCount = 1;
          gdx = ox;
          gdy = oy;
          gDelta = textOffset;
        }
      }
      _placeholders(
        f,
        line,
        m,
        info,
        ox,
        oy,
        extras,
        subSpans,
        indexOf,
        stretched: _stretched(m, info, line.lineInPiece, remounted == null),
        opens: tallInCell,
      );
      if (remounted != null) flush();
      _lineSpans(
        ctx.out.positions,
        p.source,
        line.sourceStart,
        line.sourceEnd,
        _paintedLineRect(
          m,
          info,
          line.lineInPiece,
          remounted == null,
          ox,
          cl + line.left,
          top,
          line.width,
          line.height,
        ),
        paragraph: m,
        textOffset: textOffset,
      );
      // As do texto em placeholders depois das da linha (ordem de
      // documento dentro da linha não é garantida, como nos embutidos).
      ctx.out.positions.addAll(subSpans);
      subSpans.clear();
      if (flowOut != null) {
        flush();
        final parts = ctx.out;
        ctx.out = flowOut;
        if (tall) {
          _flowTallLine(f, line, parts);
        } else {
          // Nas coordenadas da célula, como as [parts].
          final bottom = top + line.height;
          ctx.out.entries.add(
            _Embed(
              parts..tallLine = true,
              0,
              0,
              height: bottom,
              splitHeight: bottom,
              anchor: top,
            ),
          );
        }
      }
      ctx.lastBaseline = y0 + line.baseline;
    }
    flush();
    for (var i = 0; i < pieces.length; i++) {
      if (!used[i]) pieces[i].dispose();
    }
    return painted;
  }

  /// A linha [line] de [f], mais alta que a página, pode ser partida
  /// entre páginas ([_flowTallLine]): além dos átomos, só branco (o
  /// `inline-block` sozinho na linha do PG, ou colunas lado a lado), e ao
  /// menos um `inline-block` (imagens já são reduzidas à página). Com texto,
  /// ruby ou `vertical-align` na linha, não: o texto fica na linha de
  /// base, numa faixa que os cortes entre os itens dos átomos não conhecem.
  bool _partitionable(_ParagraphFrame f, LaidLine line) {
    final p = f.p!;
    final text = p.spec.text;
    final objects = f.objects;
    var g = _lowerBound(objects, line.sourceStart);
    var block = false;
    final end = math.min(line.sourceEnd, text.length);
    for (var i = line.sourceStart; i < end; i++) {
      if (g < objects.length && objects[g] == i) {
        if (g >= p.spec.placeholders.length) return false;
        switch (p.spec.placeholders[g].kind) {
          case PlaceholderKind.inlineBlock:
            block = true;
          case PlaceholderKind.image ||
              PlaceholderKind.indent ||
              PlaceholderKind.spaceStart ||
              PlaceholderKind.spaceEnd:
            break;
          case PlaceholderKind.ruby || PlaceholderKind.verticalAlign:
            return false;
        }
        g++;
        continue;
      }
      if (!_invisible(text.codeUnitAt(i))) return false;
    }
    return block;
  }

  /// Branco (o de [checkConservation]) ou marca invisível (direção,
  /// largura zero).
  static bool _invisible(int c) =>
      c == 0x20 ||
      c == 0x09 ||
      c == 0x0A ||
      c == 0x0D ||
      c == 0x0C ||
      (c >= 0x200B && c <= 0x200F) ||
      c == kInlineSpace ||
      c == kInlineSpaceStart ||
      c == 0xFEFF;

  /// Altura, do topo de [line] (de [f], com os pedaços [pieces]), até o pé
  /// do primeiro item dos átomos dela — a mesma geometria de
  /// [_placeholders] e os itens de [_flowTallLine]: o começo da linha
  /// partida, que tem de caber na página para ela começar ali.
  double _tallHead(
    _ParagraphFrame f,
    LaidLine line,
    List<MeasuredParagraph> pieces,
  ) {
    final objects = f.objects;
    final p = f.p!;
    final remounted = line.remountedPiece;
    final m = pieces[remounted ?? line.piece];
    final info = m.lineAt(remounted == null ? line.lineInPiece : 0);
    // Origem dos placeholders da peça, relativa ao topo da linha.
    final oy = remounted != null
        ? line.baseline - info.baseline - line.top
        : -info.top;
    final base = _lowerBound(objects, line.sourceStart - info.start);
    final boxes = m.placeholderBoxes;
    final raw = <(double, double)>[];
    for (
      var g = _lowerBound(objects, line.sourceStart);
      g < objects.length && objects[g] < line.sourceEnd;
      g++
    ) {
      final local = g - base;
      if (local < 0 || local >= boxes.length) continue;
      if (g >= p.spec.placeholders.length) break;
      final spec = p.spec.placeholders[g];
      if (spec.kind != PlaceholderKind.image &&
          spec.kind != PlaceholderKind.inlineBlock) {
        continue;
      }
      final ref = spec.ref;
      if (ref < 0 || ref >= p.atomics.length) continue;
      final a = f.atomics[p.atomics[ref].box];
      if (a == null) continue;
      final dy = boxes[local].top + oy + a.edges.mt;
      final before = raw.length;
      _rawItems(a.out, dy, raw, images: true);
      if (raw.length == before) raw.add((dy, dy + a.height));
    }
    final items = _mergedItems(raw);
    return items.isEmpty ? line.height : math.max(0.0, items.first.$2);
  }

  /// Põe no fluxo principal a linha [line] de [f], mais
  /// alta que a página e só com átomos e branco ([_partitionable]), já
  /// posta à parte em [parts]: partida entre páginas pelos itens dos
  /// átomos (linhas, imagens e fragmentos embutidos deles, os que se
  /// sobrepõem — de colunas lado a lado — unidos), cada página com os que
  /// cabem, cada átomo recortado na faixa da página, como a linha de tabela
  /// maior que a página. Um item mais alto que a página vai sozinho,
  /// recortado. O texto da linha fora dos átomos (branco) vai na primeira
  /// página, com os trechos limitados a ela.
  void _flowTallLine(_ParagraphFrame f, LaidLine line, _Out parts) {
    final ctx = f.ctx;
    final h = fragmentainerHeight;
    final atoms = <_Embed>[];
    final text = _Out();
    final raw = <(double, double)>[];
    for (final e in parts.entries) {
      switch (e) {
        case _Embed():
          atoms.add(e);
          final before = raw.length;
          _rawItems(e.fragment, e.dy, raw, images: true);
          // Sem linhas (imagem, caixa vazia): o átomo inteiro. O pé da caixa
          // (padding, borda de baixo) é um ponto: além do pé da página, a
          // fatia dele sai na seguinte.
          if (raw.length == before) raw.add((e.dy, e.dy + e.height));
          final bottom = e.dy + math.max(0.0, e.height);
          raw.add((bottom, bottom));
        case TextLinesItem():
          text.entries.add(
            TextLinesItem(
              text.paragraph(
                parts.paragraphs[e.paragraph],
                parts.sources[e.paragraph],
              ),
              e.firstLine,
              e.lineCount,
              e.dx,
              e.dy,
            ),
          );
        case null:
          break;
        default:
          text.entries.add(e);
      }
    }
    final items = _mergedItems(raw);
    final slicers = [for (final a in atoms) _CellSlicer(a.fragment)];
    final p = f.p!;
    // O texto da linha na página corrente; os trechos dela (altos como a
    // linha) ficam entre o topo da página e [bottom]: nem a seleção nem o
    // toque os acham nas outras.
    void placeText(double bottom) {
      final top = _pageTop;
      for (final s in parts.positions) {
        final r = s.rect;
        final t = math.min(math.max(r.top, top), bottom);
        final b = math.max(t, math.min(r.bottom, bottom));
        final rect = LayoutRect(r.left, t, r.width, b - t);
        text.positions.add(
          s is _LayoutSpan
              ? _LayoutSpan(
                  rect,
                  s.node,
                  s.start,
                  s.end,
                  s.measured,
                  s.textStart,
                )
              : PositionSpan(
                  rect,
                  s.node,
                  s.start,
                  s.end,
                  paragraph: s.paragraph,
                  textStart: s.textStart,
                  subtreeEnd: s.subtreeEnd,
                ),
        );
      }
      if (text.entries.isNotEmpty || text.positions.isNotEmpty) {
        ctx.out.entries.add(_Embed(text, 0, 0, anchor: top));
      }
    }

    var lo = double.negativeInfinity;
    var k = 0;
    var first = true;
    var gap = 0;
    for (var guard = 0; guard < 1 << 24 && k < items.length; guard++) {
      var j = k;
      while (j < items.length && items[j].$2 <= _pageTop + h + _epsilon) {
        j++;
      }
      // A faixa desta página vai até o próximo item, sem passar do pé (o
      // fundo e as bordas dos átomos no vão continuam na seguinte); um item
      // que começa abaixo do pé deixa a página só com essa fatia. Teto
      // (como o de [_paintedCut]): [_maxFloatPages] páginas seguidas só com
      // fatias de um vão; daí o corte vai direto ao item, e o resto da
      // caixa no vão é pulado.
      var hi = j < items.length
          ? math.min(items[j].$1, _pageTop + h)
          : double.infinity;
      if (j == k && items[k].$1 > _pageTop + _epsilon) {
        if (gap++ >= _maxFloatPages) {
          hi = items[k].$1;
          _reportSkipped(atoms, math.max(lo, _pageTop + h), hi);
        }
      } else {
        gap = 0;
      }
      if (j == k && !(items[k].$1 > _pageTop + _epsilon)) {
        // Mais alto que a página: sozinho, recortado.
        j = k + 1;
        gap = 0;
        hi = j < items.length ? items[j].$1 : double.infinity;
        for (final a in atoms) {
          if (a.dy < items[k].$2 && a.dy + a.height > items[k].$1) {
            context.sink.report(
              Diagnostic(
                severity: DiagnosticSeverity.info,
                code: DiagnosticCodes.layoutOversizedContent,
                message:
                    'inline box item taller than the page: '
                    'clipped',
                location: _subtreeLocation(a.owner),
              ),
            );
          }
        }
      }
      // As faixas só descem ([_CellSlicer]): um corte trazido de volta ao
      // pé ([_paintedCut]) não as faz subir.
      if (hi < lo) hi = lo;
      final anchor = _pageTop;
      ({int node, int offset})? start;
      var placed = false;
      for (var i = 0; i < atoms.length; i++) {
        final a = atoms[i];
        final part = slicers[i].slice(lo - a.dy, hi - a.dy);
        if (_blank(part)) continue;
        placed = true;
        ctx.out.entries.add(
          _Embed(part, a.dx, a.dy, height: a.height, anchor: anchor),
        );
        for (final s in part.positions) {
          if (start == null ||
              s.node < start.node ||
              (s.node == start.node && s.start < start.offset)) {
            start = (node: s.node, offset: s.start);
          }
        }
      }
      if (first && placed) {
        first = false;
        placeText(math.min(hi, _pageTop + h));
      }
      if (placed) {
        _mark(
          ctx,
          start?.node ?? p.source.nodeAt(line.sourceStart),
          start?.offset ?? p.source.nodeOffsetAt(line.sourceStart),
        );
      }
      lo = hi;
      k = j;
      if (k < items.length) _cut(hi, placePending: false);
    }
    // Átomos sem nada a mostrar: o texto da linha fica na página corrente.
    if (first) placeText(_pageTop + h);
  }

  /// `layout.oversizedContent` das caixas (os átomos [atoms] e as caixas
  /// dentro deles, em qualquer nível) com fundo/borda em `[from, to)`, o vão
  /// pulado de uma linha partida ([_flowTallLine]): só como caixa
  /// ([_elementOnly]), uma vez por nó, como em [_paintedCut].
  void _reportSkipped(List<_Embed> atoms, double from, double to) {
    if (!(to > from + _epsilon)) return;
    final nodes = <int>{};
    final stack = <(_Out, double)>[for (final a in atoms) (a.fragment, a.dy)];
    for (final a in atoms) {
      if (a.dy < to && a.dy + a.height > from) nodes.add(a.owner);
    }
    while (stack.isNotEmpty) {
      final (o, dy) = stack.removeLast();
      for (final e in o.entries) {
        if (e is _Embed) {
          stack.add((e.fragment, dy + e.dy));
        } else if (e is BoxDecorationItem &&
            e.node >= 0 &&
            dy + e.rect.top < to &&
            dy + e.rect.bottom > from) {
          nodes.add(e.node);
        }
      }
    }
    for (final node in nodes) {
      if (node < 0 || !_edgeReported.add(node)) continue;
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message:
              'inline box border/padding taller than '
              '$_maxFloatPages pages: the rest is skipped',
          location: nodeLocation(
            document.path,
            node,
            range: _elementOnly(node),
          ),
        ),
      );
    }
  }

  /// Quanto o conteúdo dos átomos em linha de [line] (`inline-block` e
  /// imagens, também os dentro de ruby e de trechos com `vertical-align`)
  /// sobe acima do topo dela (≥ 0), com a extensão profunda de cada um
  /// ([_deepTop]) — a mesma geometria de [_placeholders], sem pintar.
  double _lineRise(
    _ParagraphFrame f,
    LaidLine line,
    List<MeasuredParagraph> pieces,
  ) {
    final objects = f.objects;
    var g = _lowerBound(objects, line.sourceStart);
    if (g >= objects.length || objects[g] >= line.sourceEnd) return 0;
    final p = f.p!;
    final remounted = line.remountedPiece;
    final m = pieces[remounted ?? line.piece];
    final info = m.lineAt(remounted == null ? line.lineInPiece : 0);
    // Origem dos placeholders da peça, relativa ao topo da linha.
    final oy = remounted != null
        ? line.baseline - info.baseline - line.top
        : -info.top;
    final base = _lowerBound(objects, line.sourceStart - info.start);
    final boxes = m.placeholderBoxes;
    var top = 0.0;
    final pending = <(ParagraphSpec, double)>[];
    void visit(PlaceholderSpec spec, double at) {
      final ref = spec.ref;
      switch (spec.kind) {
        case PlaceholderKind.indent ||
            PlaceholderKind.spaceStart ||
            PlaceholderKind.spaceEnd:
          break;
        case PlaceholderKind.image || PlaceholderKind.inlineBlock:
          if (ref < 0 || ref >= p.atomics.length) break;
          final a = f.atomics[p.atomics[ref].box];
          if (a == null) break;
          final deep = _deepTop(a.out);
          if (deep.isFinite) top = math.min(top, at + a.edges.mt + deep);
        case PlaceholderKind.ruby:
          if (ref < 0 || ref >= p.rubyTexts.length) break;
          final texts = p.rubyTexts[ref];
          if (texts.base.placeholders.isEmpty) break;
          final annotation = _oneLine(texts.annotation);
          pending.add((texts.base, at + annotation.height));
          annotation.dispose();
        case PlaceholderKind.verticalAlign:
          if (ref < 0 || ref >= p.shifted.length) break;
          if (p.shifted[ref].placeholders.isEmpty) break;
          pending.add((p.shifted[ref], at));
      }
    }

    for (; g < objects.length && objects[g] < line.sourceEnd; g++) {
      final local = g - base;
      if (local < 0 || local >= boxes.length) continue;
      if (g >= p.spec.placeholders.length) break;
      visit(p.spec.placeholders[g], boxes[local].top + oy);
    }
    for (var k = 0; k < pending.length; k++) {
      final (spec, dy) = pending[k];
      final sub = _oneLine(spec);
      final subBoxes = sub.placeholderBoxes;
      final n = math.min(spec.placeholders.length, subBoxes.length);
      for (var i = 0; i < n; i++) {
        visit(spec.placeholders[i], subBoxes[i].top + dy);
      }
      sub.dispose();
    }
    return -top;
  }

  /// O topo de [_deepV] de [out] (fragmento já entregue, que não muda),
  /// guardado por fragmento.
  double _deepTop(_Out out) =>
      _deepTops[out] ??= _deepV(out, bare: riseLimit != double.infinity).top;

  final Map<_Out, double> _deepTops = Map.identity();

  /// Linhas do fluxo principal postas com conteúdo de átomos acima delas:
  /// (topo, quanto ele sobe — [_lineRise]). O corte as vê começando onde
  /// esse conteúdo começa ([_lineCut]).
  final List<(double, double)> _risenLines = [];

  /// Pintura do que os placeholders da linha reservam: caixas atômicas,
  /// ruby (base e anotação centralizadas) e trechos com `vertical-align` —
  /// e, dentro destes, os placeholders deles (imagem num `sup`, ruby num
  /// `sub`...), numa fila sem recursão. O texto da base do ruby e dos
  /// trechos deslocados ganha as suas [PositionSpan] em [spans] (F1: o SP7
  /// mapeia e seleciona esse texto). Numa linha [stretched] (esticada pela
  /// pintura: [_stretched]), os placeholders da linha vão para onde o
  /// parágrafo justificado os pinta
  /// ([MeasuredParagraph.paintedPlaceholderBoxes]), não para a medida
  /// alinhada ao início. Com [opens], os `inline-block` da linha podem ser
  /// abertos ([_CellFlow]).
  void _placeholders(
    _ParagraphFrame f,
    LaidLine line,
    MeasuredParagraph m,
    LineInfo info,
    double ox,
    double oy,
    List<Object> extras,
    List<PositionSpan> spans,
    int Function(MeasuredParagraph, SourceMap?) indexOf, {
    required bool stretched,
    required bool opens,
  }) {
    final objects = f.objects;
    var g = _lowerBound(objects, line.sourceStart);
    if (g >= objects.length || objects[g] >= line.sourceEnd) return;
    final p = f.p!;
    final base = _lowerBound(objects, line.sourceStart - info.start);
    final boxes = m.placeholderBoxes;
    // Sub-parágrafos medidos (deslocados, bases de ruby) com a origem, cujos
    // placeholders faltam pintar.
    final pending = <(ParagraphSpec, MeasuredParagraph, double, double)>[];

    void paint(PlaceholderSpec spec, LayoutRect rect) {
      final ref = spec.ref;
      switch (spec.kind) {
        case PlaceholderKind.indent ||
            PlaceholderKind.spaceStart ||
            PlaceholderKind.spaceEnd:
          break;
        case PlaceholderKind.image || PlaceholderKind.inlineBlock:
          if (ref < 0 || ref >= p.atomics.length) break;
          final atom = p.atomics[ref].box;
          final a = f.atomics[atom];
          if (a == null) break;
          final x = rect.left + a.edges.ml;
          // Margem negativa que poria o átomo antes do começo do contexto:
          // limitada (Task 21b, I2).
          extras.add(
            _Embed(
              a.out,
              x,
              rect.top + a.edges.mt,
              height: a.height,
              splitHeight: opens && spec.kind == PlaceholderKind.inlineBlock
                  ? a.height
                  : double.nan,
              anchor: rect.top + rect.height / 2,
              owner: atom.node,
            ),
          );
        case PlaceholderKind.ruby:
          if (ref < 0 || ref >= p.rubyTexts.length) break;
          final texts = p.rubyTexts[ref];
          final annotation = _oneLine(texts.annotation);
          final rubyBase = _oneLine(texts.base);
          final aw = annotation.maxIntrinsicWidth;
          final bw = rubyBase.maxIntrinsicWidth;
          final bx = rect.left + (rect.width - bw) / 2;
          final by = rect.top + annotation.height;
          extras
            ..add(
              TextLinesItem(
                // A anotação não tem mapa: texto fora do documento.
                indexOf(annotation, null),
                0,
                annotation.lineCount,
                rect.left + (rect.width - aw) / 2,
                rect.top,
              ),
            )
            ..add(
              TextLinesItem(
                indexOf(rubyBase, texts.baseSource),
                0,
                rubyBase.lineCount,
                bx,
                by,
              ),
            );
          _subSpans(spans, rubyBase, texts.baseSource, bx, by);
          pending.add((texts.base, rubyBase, bx, by));
        case PlaceholderKind.verticalAlign:
          if (ref < 0 || ref >= p.shifted.length) break;
          final shifted = _oneLine(p.shifted[ref]);
          extras.add(
            TextLinesItem(
              indexOf(
                shifted,
                ref < p.shiftedSources.length ? p.shiftedSources[ref] : null,
              ),
              0,
              shifted.lineCount,
              rect.left,
              rect.top,
            ),
          );
          if (ref < p.shiftedSources.length) {
            _subSpans(
              spans,
              shifted,
              p.shiftedSources[ref],
              rect.left,
              rect.top,
            );
          }
          pending.add((p.shifted[ref], shifted, rect.left, rect.top));
      }
    }

    for (; g < objects.length && objects[g] < line.sourceEnd; g++) {
      final local = g - base;
      if (local < 0 || local >= boxes.length) continue;
      if (g >= p.spec.placeholders.length) break;
      final spec = p.spec.placeholders[g];
      var rect = boxes[local].translate(ox, oy);
      if (stretched &&
          spec.kind != PlaceholderKind.indent &&
          spec.kind != PlaceholderKind.spaceStart &&
          spec.kind != PlaceholderKind.spaceEnd) {
        // Numa linha que a pintura estica, o placeholder sai do lugar da
        // medida (alinhada ao início): o espaço reservado é o do parágrafo
        // pintado ([MeasuredParagraph.paintedPlaceholderBoxes]). Custo: o
        // medidor real monta o parágrafo justificado (uma vez por
        // parágrafo) já na paginação, mas só num parágrafo com placeholder
        // pintado (ruby, imagem, inline-block, vertical-align) numa linha
        // esticada; o recuo não pinta nada e fica de fora. A distribuição
        // do espaço extra é a do motor de texto (não reproduzível sem ele)
        // e os itens da página têm posição fixa, por isso o lugar não é
        // calculado só na pintura. Não usar aqui as consultas de geometria
        // ([MeasuredParagraph.boxesFor], da seleção e do toque): com elas
        // na paginação, o medidor falso retém a grade de avanços de cada
        // parágrafo e o gate de instruções sobe (+3,2% em
        // `layout/table-large`).
        final painted = m.paintedPlaceholderBoxes;
        if (local < painted.length) {
          rect = LayoutRect(
            painted[local].left + ox,
            rect.top,
            rect.width,
            rect.height,
          );
        }
      }
      paint(spec, rect);
    }
    for (var k = 0; k < pending.length; k++) {
      final (spec, sub, dx, dy) = pending[k];
      final subBoxes = sub.placeholderBoxes;
      final n = math.min(spec.placeholders.length, subBoxes.length);
      for (var i = 0; i < n; i++) {
        paint(spec.placeholders[i], subBoxes[i].translate(dx, dy));
      }
    }
  }

  /// As [PositionSpan] das linhas do sub-parágrafo [m] (ligado ao documento
  /// por [source]) desenhado com a origem em ([dx], [dy]).
  static void _subSpans(
    List<PositionSpan> into,
    MeasuredParagraph m,
    SourceMap source,
    double dx,
    double dy,
  ) {
    for (var i = 0; i < m.lineCount; i++) {
      final l = m.lineAt(i);
      _lineSpans(
        into,
        source,
        l.start,
        l.end,
        LayoutRect(dx + l.left, dy + l.top, math.max(0, l.width), l.height),
        paragraph: m,
      );
    }
  }

  /// O caractere [offset] do parágrafo de [source] é um branco no texto do
  /// documento (espaço, tab, quebra) — não texto gerado nem U+00A0 do livro.
  bool _documentSpace(SourceMap source, int offset) {
    if (!source.fromDocument(offset)) return false;
    final node = source.nodeAt(offset);
    if (node < 0 || node >= _tree.nodeCount) return false;
    if (_tree.kindOf(node) != NodeKind.text) return false;
    final at = _tree.textStartOf(node) + source.nodeOffsetAt(offset);
    if (at >= _tree.textEndOf(node)) return false;
    final c = _tree.text.codeUnitAt(at);
    return c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C;
  }

  /// Caixa da linha [info] (a [index] do pedaço [m]) como a pintura a desenha: a
  /// natural (`[left, left + width)`) e, numa linha que a pintura estica
  /// (`justify` em largura finita, não remontada, nem a última do pedaço
  /// nem terminada em quebra forçada: as regras do `TextAlign.justify`),
  /// também a largura inteira do pedaço a partir da origem [ox] — o espaço
  /// extra entre as palavras leva o fim da linha até a borda, e as caixas
  /// da geometria (`rectsForRange`) são limitadas a esta.
  static LayoutRect _paintedLineRect(
    MeasuredParagraph m,
    LineInfo info,
    int index,
    bool inPiece,
    double ox,
    double left,
    double top,
    double width,
    double height,
  ) {
    if (!_stretched(m, info, index, inPiece)) {
      return LayoutRect(left, top, width, height);
    }
    final l = math.min(left, ox);
    final r = math.max(left + width, ox + m.width);
    return LayoutRect(l, top, r - l, height);
  }

  /// A pintura estica a linha [info] (a [index] do pedaço [m]; [inPiece]:
  /// pintada do pedaço, não remontada): `justify` em largura finita, nem a
  /// última do pedaço nem terminada em quebra forçada — as regras do
  /// `TextAlign.justify`.
  static bool _stretched(
    MeasuredParagraph m,
    LineInfo info,
    int index,
    bool inPiece,
  ) =>
      inPiece &&
      m.spec.align == TextAlignSpec.justify &&
      m.width.isFinite &&
      !info.hardBreak &&
      index < m.lineCount - 1;

  /// Mede [spec] numa linha, alinhado à esquerda (largura = a do texto).
  MeasuredParagraph _oneLine(ParagraphSpec spec) {
    final m = context.measurer.layout(spec, double.infinity);
    final left = m.lineAt(0).left;
    if (left == 0) return m;
    return context.measurer.relayout(m, m.maxIntrinsicWidth);
  }

  /// Um [PositionSpan] por trecho contíguo de nó que a linha `[s, e)`
  /// atravessa (nó novo ou salto no texto do nó abrem outro), só com os
  /// caracteres que vêm do documento: um U+00AD inserido pela hifenização
  /// (ou texto gerado) vale, no [SourceMap], como o caractere seguinte — que
  /// é da linha seguinte — e não pode estender o fim da linha.
  ///
  /// [paragraph] é o parágrafo medido em que a linha foi posta (vira o
  /// índice na página em [_emitPage]; ver [_LayoutSpan]) e o deslocamento
  /// `o` de [source] é `o + textOffset` no texto dele.
  static void _lineSpans(
    List<PositionSpan> out,
    SourceMap source,
    int s,
    int e,
    LayoutRect rect, {
    MeasuredParagraph? paragraph,
    int textOffset = 0,
  }) {
    if (s >= e) return;
    PositionSpan span(int node, int start, int end, int at) => paragraph == null
        ? PositionSpan(rect, node, start, end)
        : _LayoutSpan(rect, node, start, end, paragraph, at + textOffset);
    var last = e - 1;
    while (last >= s && !source.fromDocument(last)) {
      last--;
    }
    var at = s;
    if (last < s) {
      // Só texto que não vem do documento: posição sem extensão.
      final start = source.nodeOffsetAt(s);
      out.add(span(source.nodeAt(s), start, start, at));
      return;
    }
    // O `start` é o do primeiro caractere do documento (o que não vem dele
    // vale pelo seguinte): o `textStart` também.
    while (!source.fromDocument(at)) {
      at++;
    }
    // Um trecho novo a cada troca de nó e a cada salto no texto do nó
    // (espaço colapsado ou texto removido entre dois caracteres da linha):
    // dentro de um trecho, cada caractere do documento é o seguinte do nó,
    // e o mapeamento texto do parágrafo ↔ nó (`page_geometry.dart`) é
    // exato. Uma expansão (`text-transform`) repete o deslocamento e não
    // parte o trecho.
    source.forEachRun(
      at,
      last,
      (node, start, end, at) => out.add(span(node, start, end, at)),
    );
  }

  /// [box] com as imagens em linha ilegíveis trocadas pelo `alt` (com um
  /// `layout.imageUnreadable` cada); guardado por caixa.
  InlineContentBox _rewritten(InlineContentBox box) {
    final cached = _rewrites[box];
    if (cached != null) return cached;
    var changed = false;
    List<InlineSegment> rewrite(List<InlineSegment> segments) {
      final out = <InlineSegment>[];
      for (final s in segments) {
        if (s is AtomicSegment) {
          final image = s.box;
          if (image is ImageBox && _sizeOf(image) == null) {
            changed = true;
            _reportUnreadable(image);
            final alt = image.alt;
            if (alt != null && alt.isNotEmpty) {
              out.add(GeneratedTextSegment(alt, image.style, image.node));
            }
            continue;
          }
        } else if (s is RubySegment) {
          final before = changed;
          changed = false;
          final base = rewrite(s.base);
          if (changed) {
            out.add(
              RubySegment(base, s.annotation, s.annotationStyle, s.element),
            );
            continue;
          }
          changed = before;
        }
        out.add(s);
      }
      return out;
    }

    final segments = rewrite(box.segments);
    final result = changed || segments.length != box.segments.length
        ? InlineContentBox(
            node: box.node,
            segments: segments,
            startsBlock: box.startsBlock,
            firstLineStyle: box.firstLineStyle,
          )
        : box;
    _rewrites[box] = result;
    return result;
  }

  /// Caixas atômicas de [box] (também nas bases de ruby), em ordem.
  static List<LayoutBox> _atomicsOf(InlineContentBox box) {
    final out = <LayoutBox>[];
    for (final s in box.segments) {
      if (s is AtomicSegment) {
        out.add(s.box);
      } else if (s is RubySegment) {
        for (final b in s.base) {
          if (b is AtomicSegment) out.add(b.box);
        }
      }
    }
    return out;
  }

  // ------------------------------------------------------------- tabelas

  void _advanceTable(_TableFrame f) {
    switch (f.phase) {
      case 0:
        var t = _tableLayouters.remove(f.table);
        final fresh = t == null;
        t ??= _newTableLayouter(f.table);
        f.t = t;
        if (fresh && t.needsIntrinsicWidths && t.cellCount > 0) {
          // Larguras intrínsecas uma célula por unidade (Task 12: uma
          // tabela grande não estoura a fatia).
          f
            ..cell = 0
            ..phase = 3;
          return;
        }
        _resolveTable(f);
      case 3:
        final t = f.t!;
        final i = f.cell++;
        final (mn, mx) = _contentIntrinsic(t.cellAt(i));
        t.setIntrinsicWidths(i, mn, mx);
        if (f.cell >= t.cellCount) {
          f.cell = 0;
          _resolveTable(f);
        }
      case 1:
        final t = f.t!;
        if (f.cell < t.cellCount) {
          final i = f.cell++;
          _stack.add(
            _openBlock(
              _Ctx(_Out())
                ..owner = t.cellAt(i).node
                ..isCell = true
                ..opens = f.ctx.opens || identical(f.ctx, _rootCtx)
                ..atomic = f.ctx.atomic
                ..inAtom = f.ctx.inAtom
                ..absMin = _tableMinX(f) + t.cellContentLeft(i)
                ..absMax = _tableMaxX(f) + t.cellContentLeft(i),
              t.cellAt(i),
              0,
              t.cellContentWidth(i),
              plain: true,
              deliver: (fragment) {
                f.cells[i] = fragment;
                t.setCellContentHeight(i, fragment.height);
              },
            ),
          );
          return;
        }
        f.phase = 2;
        final caption = f.table.caption;
        if (caption != null) {
          _stack.add(
            _openBlock(
              _Ctx(_Out())
                ..owner = caption.node
                ..atomic = f.ctx.atomic
                ..inAtom = f.ctx.inAtom,
              caption,
              0,
              t.width,
              root: true,
              outerMin: _tableMinX(f),
              outerMax: _tableMaxX(f),
              deliver: (fragment) => f.caption = fragment,
            ),
          );
        }
      default:
        _stack.removeLast();
        final t = f.t!;
        final caption = f.caption;
        // O conteúdo da legenda acima da caixa dela (margem negativa
        // interna, [_deepV]): também precisa caber na página.
        final captionTop = caption == null ? 0.0 : _deepTop(caption.out);
        // Legenda com o conteúdo mais de uma página acima da tabela: as
        // margens verticais negativas saem, como as de um átomo ([_atom]).
        if (caption != null &&
            fragmentainerHeight.isFinite &&
            captionTop.isFinite &&
            caption.edges.mt + captionTop < -fragmentainerHeight - _epsilon &&
            (caption.edges.mt < 0 || caption.edges.mb < 0)) {
          caption.edges
            ..mt = math.max(0.0, caption.edges.mt)
            ..mb = math.max(0.0, caption.edges.mb);
          _reportLimited(
            f.table.caption?.node ?? f.table.node,
            'negative margin that put the caption above the top of the page: '
            'reduced',
          );
        }
        final captionHeight = caption == null
            ? 0.0
            : caption.edges.mt + caption.height + caption.edges.mb;
        final captionRise = captionTop.isFinite
            ? math.max(0.0, -captionTop)
            : 0.0;
        // Legenda mais alta que a página no fluxo principal: sai da tabela e
        // corre pelo fluxo como um bloco, partida entre linhas (Fix round 1;
        // indivisível, seria recortada). Conta a caixa dela: margens
        // negativas não encolhem o que precisa caber (P2, Ruling T17c).
        final flowCaption =
            caption != null &&
            f.deliver == null &&
            _fragmenting &&
            identical(f.ctx, _rootCtx) &&
            math.max(captionHeight, caption.height + captionRise) >
                fragmentainerHeight + _epsilon;
        final g = t.finish(captionHeight: flowCaption ? 0 : captionHeight);
        final captionLeft =
            f.cl + (f.e.mlAuto ? 0 : f.e.ml) + (caption?.edges.ml ?? 0);
        if (flowCaption) {
          f.caption = null;
          if (!t.captionBottom) {
            _flowTall(
              f.ctx,
              captionLeft,
              caption,
              f.table.node,
              box: f.table.caption?.node,
            );
          }
        }
        final fragment = _tableFragment(f, g);
        final deliver = f.deliver;
        if (deliver != null) {
          deliver(fragment);
        } else {
          final rows = g.rowTops.length;
          // Quanto o conteúdo da legenda sobe acima da caixa da tabela.
          final rect = g.captionRect;
          final rise = f.caption != null && rect != null
              ? math.max(0.0, -(rect.top + caption!.edges.mt + captionTop))
              : 0.0;
          _placeBlockFragment(
            f.ctx,
            f.cl,
            f.cw,
            fragment,
            f.table.node,
            rise: rise,
            riseNode: f.table.caption?.node,
            floats: f.floats,
            style: _own(f.table),
            split: _fragmenting && identical(f.ctx, _rootCtx)
                ? _TableSplit(
                    rows == 0
                        ? fragment.height
                        : math.min(
                            fragment.height,
                            g.rowTops[0] + g.rowHeights[0],
                          ),
                    (top, left, done) => _splitTable(f, g, top, left, done),
                    contentTop: _cellsTop(f, g),
                  )
                : null,
            then: flowCaption && t.captionBottom
                ? () => _flowTall(
                    f.ctx,
                    captionLeft,
                    caption,
                    f.table.node,
                    box: f.table.caption?.node,
                  )
                : null,
          );
        }
    }
  }

  /// O topo mais alto do conteúdo das células de [f] na caixa da tabela
  /// ([g]), pelos itens que o fragmentador distribui.
  double _cellsTop(_TableFrame f, TableGeometry g) {
    var top = 0.0;
    for (var i = 0; i < g.cells.length; i++) {
      final items = _itemsOf(f.cells[i]?.out);
      if (items.isEmpty) continue;
      final t = g.contentRects[i].top + items.first.$1;
      if (t < top) top = t;
    }
    return top;
  }

  /// Onde a caixa da tabela [f] pode começar na página, no mínimo: a
  /// origem do contexto mais a borda esquerda do contêiner e a margem (no
  /// fluxo); a origem do próprio contexto (tabela entregue a um float ou
  /// átomo, posta por quem a embute).
  double _tableMinX(_TableFrame f) =>
      f.deliver != null ? f.ctx.absMin : f.ctx.absMin + f.cl + f.e.ml;

  /// ... e no máximo: encostada na borda direita do contêiner.
  double _tableMaxX(_TableFrame f) {
    if (f.deliver != null) return f.ctx.absMax;
    final w = f.t?.width ?? 0;
    return math.max(
      f.ctx.absMax + f.cl + f.e.ml,
      f.ctx.absMax + f.cl + f.cw - f.e.mr - w,
    );
  }

  /// Contexto de uma tabela entregue (float, átomo): a origem é a caixa da
  /// tabela, entre a margem esquerda dela no contêiner (que começa, na
  /// página, entre [outerMin] e [outerMax]) e a borda direita dele.
  _Ctx _localTableCtx(
    TableBox table,
    double cw,
    double outerMin,
    double outerMax, {
    bool atom = false,
  }) {
    final e = _edges(_own(table), cw);
    final lo = outerMin + e.ml;
    return _Ctx(_Out())
      ..owner = table.node
      ..inAtom = atom
      ..absMin = atom ? math.max(0.0, lo) : lo
      ..absMax = atom
          ? math.max(0.0, lo)
          : math.max(outerMax + e.ml, outerMax + cw - e.mr);
  }

  /// Larguras resolvidas: a tabela [f] passa a pôr as células.
  void _resolveTable(_TableFrame f) {
    final t = f.t!;
    f
      ..cells = List.filled(t.cellCount, null)
      ..phase = 1;
    // Margem que não deixa a tabela caber nem na largura mínima dela
    // (moldura e colunas no piso de 1em): reduzida — a da esquerda primeiro
    // — até ela caber (Task 21b, I2).
    final need = t.fitMinimum;
    var excess = need - (f.cw - f.e.ml - f.e.mr);
    if (excess > _epsilon && (f.e.ml > 0 || f.e.mr > 0)) {
      final l = math.min(math.max(0.0, f.e.ml), excess);
      f.e.ml -= l;
      excess -= l;
      if (excess > 0 && f.e.mr > 0) f.e.mr -= math.min(f.e.mr, excess);
      _reportLimited(
        f.table.node,
        'table margin left no room for its minimum width: reduced',
      );
    }
    t.resolveWidths(_nonNegative(f.cw - f.e.ml - f.e.mr));
    for (final i in t.limitedCells) {
      _reportLimited(
        t.cellAt(i).node,
        t.paddingYielded
            ? 'table wider than the area: side padding of the cell reduced'
            : 'cell padding/border larger than the column: reduced to keep the '
                  'content on the page',
      );
    }
    if (t.overflowing) {
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message:
              'table wider than the area even with 1em columns: '
              'clipped at the edge',
          location: _subtreeLocation(f.table.node, horizontal: true),
        ),
      );
    }
    if (t.spacingLimited) {
      _reportLimited(
        f.table.node,
        'border-spacing larger than the available width: reduced so that '
        'the table fits',
      );
    }
  }

  _Fragment _tableFragment(_TableFrame f, TableGeometry g) {
    final out = _Out();
    final table = f.table;
    final collapsed = g.collapsedBorders;
    void add(PaintItem? item) {
      if (item != null) out.entries.add(item);
    }

    _tableRegion(out, table, g, g.height);
    add(
      _decoration(
        table.style,
        g.gridRect,
        node: table.node,
        borders: collapsed == null,
      ),
    );
    // Fundo das linhas.
    final rows = table.rows;
    for (var r = 0; r < rows.length && r < g.rowTops.length; r++) {
      if (!styled.hasBackground(rows[r].style)) continue;
      out.entries.add(
        BoxDecorationItem(
          LayoutRect(
            g.gridRect.left,
            g.rowTops[r],
            g.gridRect.width,
            g.rowHeights[r],
          ),
          true,
          _noSides,
          _noRadii,
          node: rows[r].node,
          styleRef: rows[r].style,
        ),
      );
    }
    for (var i = 0; i < g.cells.length; i++) {
      add(
        _decoration(
          g.cells[i].style,
          g.cellRects[i],
          node: g.cells[i].node,
          borders: collapsed == null,
        ),
      );
    }
    if (collapsed != null) _collapsedBorders(out, g, collapsed, table.node);
    for (var i = 0; i < g.cells.length; i++) {
      final content = f.cells[i];
      if (content == null) continue;
      final r = g.contentRects[i];
      // Sem dono: no fluxo principal, a tabela cujo conteúdo subiria
      // acima da página é partida e o fragmentador o traz para ela
      // ([_TableSplit.contentTop]); num contexto local, quem embute a
      // tabela o vê (Ruling T17e, I2).
      out.entries.add(
        _Embed(content.out, r.left, r.top, splitHeight: content.height),
      );
    }
    final caption = f.caption;
    final captionRect = g.captionRect;
    if (caption != null && captionRect != null) {
      out.entries.add(
        _Embed(
          caption.out,
          captionRect.left + caption.edges.ml,
          captionRect.top + caption.edges.mt,
          splitHeight: caption.height,
          owner: f.table.caption?.node ?? -1,
        ),
      );
    }
    return _Fragment(out, g.width, g.height, double.nan, f.e);
  }

  /// Põe em [out], antes de tudo da tabela [table], a região dela com
  /// [height] px (a tabela inteira ou um fragmento), se vale ampliá-la.
  static void _tableRegion(
    _Out out,
    TableBox table,
    TableGeometry g,
    double height,
  ) {
    final natural = g.enlargeableWidth;
    if (natural == null) return;
    out.entries.add(
      TableRegionItem(
        node: table.node,
        rect: LayoutRect(0, 0, g.width, height),
        naturalWidth: natural,
        squeezed: g.squeezed,
      ),
    );
  }

  /// Põe no fluxo principal, a partir da borda esquerda [left], o
  /// fragmento local [fr] (legenda) mais alto que a página: partido entre
  /// os seus itens (linhas e átomos), cada página com os que cabem; um item
  /// mais alto que a página vai sozinho, recortado.
  void _flowTall(_Ctx ctx, double left, _Fragment fr, int node, {int? box}) {
    final e = fr.edges;
    _addMargin(ctx, e.mt);
    _resolve(ctx);
    var origin = ctx.y;
    final h = fragmentainerHeight;
    final items = _itemsOf(fr.out);
    final start = DocumentPosition(spineIndex, node, 0);
    _offer(_blockStart(origin, start));
    // Trava vertical comum ([_intoPageV]; onda A2, C2): o primeiro item
    // (linha, átomo — os itens vêm em ordem de topo) não começa acima do
    // topo da página; a legenda desce.
    if (items.isNotEmpty) {
      origin += _intoPageV(
        box ?? node,
        origin + items.first.$1,
        'negative margin that put caption content above the top of the '
        'page: the caption moves down',
      );
    }
    if (items.isEmpty) {
      // Só a caixa (fundo/borda), mais alta que a página: recortada na
      // página dela — o corte vertical vale para a caixa da legenda
      // (Ruling T17b).
      if (fr.height > h + _epsilon) {
        final owner = box ?? node;
        context.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message: 'empty caption taller than the page: clipped',
            location: nodeLocation(
              document.path,
              owner,
              range: _elementOnly(owner),
            ),
          ),
        );
      }
      ctx.out.entries.add(_Embed(fr.out, left, origin, height: fr.height));
      _mark(ctx, node, 0);
      ctx.y = origin + fr.height;
      _addMargin(ctx, e.mb);
      return;
    }
    final slicer = _CellSlicer(fr.out);
    var lo = double.negativeInfinity;
    var k = 0;
    for (var guard = 0; guard < 1 << 24 && k < items.length; guard++) {
      var j = k;
      while (j < items.length &&
          origin + items[j].$2 <= _pageTop + h + _epsilon) {
        j++;
      }
      if (j == k) {
        final at = origin + items[k].$1;
        if (at > _pageTop + _epsilon && _pageHasContent) {
          _cutBefore(at, items[k].$2 - items[k].$1);
          continue;
        }
        // O item começa além do pé (o corte anterior recuou para a pintura
        // de um bloco decorado em volta, [_cut]): mais uma página com a
        // fatia dela, até ele começar nesta — nunca posto fora da página.
        if (at >= _pageTop + h - _epsilon) {
          _cut(at, placePending: false);
          continue;
        }
        // Mais alto que a página: sozinho, recortado.
        j = k + 1;
        context.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message: 'caption line taller than the page: clipped',
            location: _subtreeLocation(node),
          ),
        );
      }
      final hi = j < items.length ? items[j].$1 : double.infinity;
      ctx.out.entries.add(
        _Embed(
          slicer.slice(lo, hi),
          left,
          origin,
          height: fr.height,
          anchor: origin + items[k].$1,
        ),
      );
      _mark(ctx, node, 0);
      lo = hi;
      k = j;
      if (k < items.length) {
        _cut(origin + items[k].$1, placePending: false);
      }
    }
    ctx.y = origin + fr.height;
    _addMargin(ctx, e.mb);
  }

  /// Põe a tabela [f] (geometria [g]) partida entre páginas a partir de
  /// [top] (já no fluxo principal, com a borda esquerda em [left]): cada
  /// página recebe o fragmento que o [TableFragmenter] distribui; entre
  /// fragmentos, a página corta no fim do anterior. Devolve o fim da
  /// tabela no fluxo.
  void _splitTable(
    _TableFrame f,
    TableGeometry g,
    double top,
    double left,
    void Function(double y) done,
  ) {
    final items = List<List<(double, double)>?>.filled(g.cells.length, null);
    final paint = _TablePaint(g.cells.length);
    final fr = TableFragmenter(
      g,
      cellLines: (i) => items[i] ??= _splitItems(paint, f, g, i, left),
      fragmentainerHeight: fragmentainerHeight,
      sink: context.sink,
      location: _subtreeLocation(f.table.node),
      rowLocation: (r) {
        final table = f.table;
        final node = r < 0
            ? table.caption?.node ?? table.node
            : (r < table.rows.length ? table.rows[r].node : table.node);
        return _subtreeLocation(node);
      },
      cellLocation: (i) => _subtreeLocation(g.cells[i].node),
    );
    _stack.add(_SplitFrame(_rootCtx, f, g, fr, paint, items, left, top, done));
  }

  /// Os itens da célula [cell] da tabela [f] (geometria [g], borda esquerda
  /// em [left]) para o [TableFragmenter]:
  /// os de [_itemsOf], ou os de um [_CellFlow] (guardado em [paint]) se um
  /// deles não cabe em página nenhuma e a célula tem um embutido que pode
  /// ser aberto (#127). O que cabe continua indivisível.
  List<(double, double)> _splitItems(
    _TablePaint paint,
    _TableFrame f,
    TableGeometry g,
    int cell,
    double left,
  ) {
    final out = f.cells[cell]?.out;
    final items = _itemsOf(out);
    if (out == null || !_needsFlow(items, out)) return items;
    final flow = _CellFlow(
      out,
      fragmentainerHeight,
      originLeft + left + g.contentRects[cell].left,
      _pageShift,
    );
    (paint.flows ??= {})[cell] = flow;
    workUnits += flow.items.length;
    if (flow.clipped) {
      context.sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message: 'cell item taller than the page: clipped',
          location: _subtreeLocation(g.cells[cell].node),
        ),
      );
    }
    return flow.items;
  }

  /// Se um dos [items] de [out] não cabe em página nenhuma e há um embutido
  /// que pode ser aberto.
  bool _needsFlow(List<(double, double)> items, _Out out) {
    var tall = false;
    for (var i = 0; i < items.length && !tall; i++) {
      final (top, bottom) = items[i];
      tall = bottom - top > fragmentainerHeight + _epsilon;
    }
    if (!tall) return false;
    for (final e in out.entries) {
      if (e is _Embed && e.splittable) return true;
    }
    return false;
  }

  /// Uma volta da partição de [s]: um fragmento (uma página da tabela) ou
  /// um corte antes; no fim, tira o quadro e chama a continuação.
  void _advanceSplit(_SplitFrame s) {
    final fr = s.fr;
    if (fr.done || s.guard++ >= 1 << 24) {
      _stack.removeLast();
      s.done(s.y);
      return;
    }
    final f = s.table;
    final g = s.g;
    final paint = s.paint;
    final ctx = _rootCtx;
    List<(double, double)> itemsOf(int i) =>
        s.items[i] ??= _splitItems(paint, f, g, i, s.left);
    final y = s.y;
    final left = s.left;
    final atTop = y <= _pageTop + _epsilon || !_pageHasContent;
    final work0 = fr.work;
    final frag = fr.next(
      _pageTop + fragmentainerHeight - y,
      atTop: atTop,
      above: y - _pageTop,
    );
    workUnits += fr.work - work0;
    if (frag.isEmpty) {
      // Nada coube no resto da página: corta antes (com os candidatos;
      // o título antes da tabela vai junto).
      _floatPages(y);
      if (y > _pageTop + _epsilon) {
        _breakAt(y);
      } else {
        _cut(_pageTop + fragmentainerHeight);
      }
      return;
    }
    // Um fragmento só com o meio de caixas (bordas e fundos de células
    // que atravessam a página) também sai: a pintura dele é visível
    // (Task 21b, I1).
    ctx.out.entries.add(
      _Embed(
        _tableFragmentOut(f, g, frag, paint, itemsOf),
        left,
        y,
        height: frag.height,
      ),
    );
    _mark(ctx, f.table.node, 0);
    s.y = y + frag.height;
    if (!fr.done) {
      // A página acabou dentro da tabela: a seguinte continua no topo
      // (os floats adiados esperam o fim dela).
      final at = math.max(s.y, _pageTop + _epsilon * 2);
      _cut(at, placePending: false);
      s.y = at;
    }
  }

  /// Pintura de um fragmento [frag] da tabela [f] (origem no topo do
  /// fragmento, `x` da caixa da tabela): bordas da tabela e das células só
  /// nos fragmentos em que começam/terminam, fundos de linhas, bordas
  /// colapsadas das linhas visíveis, conteúdo das células pelos itens
  /// distribuídos ([_slice]) e a legenda.
  _Out _tableFragmentOut(
    _TableFrame f,
    TableGeometry g,
    TableFragment frag,
    _TablePaint st,
    List<(double, double)> Function(int) itemsOf,
  ) {
    final out = _Out();
    final table = f.table;
    final collapsed = g.collapsedBorders;
    void add(PaintItem? item, {bool continued = false}) {
      if (item == null) return;
      if (continued && item is BoxDecorationItem) _continuation(item);
      out.entries.add(item);
    }

    _tableRegion(out, table, g, frag.height);
    final gridVisible = st.gridOpen || frag.tableTop != null;
    if (gridVisible) {
      final t = frag.tableTop ?? 0.0;
      final b = frag.tableBottom ?? frag.height;
      add(
        _decoration(
          table.style,
          LayoutRect(
            g.gridRect.left,
            t,
            g.gridRect.width,
            math.max(0.0, b - t),
          ),
          node: table.node,
          top: frag.tableTop != null,
          bottom: frag.tableBottom != null,
          borders: collapsed == null,
        ),
        continued: frag.tableTop == null,
      );
    }
    st.gridOpen = gridVisible && frag.tableBottom == null;
    final rows = table.rows;
    for (final rp in frag.rows) {
      if (rp.row >= rows.length) continue;
      if (!styled.hasBackground(rows[rp.row].style)) continue;
      add(
        BoxDecorationItem(
          LayoutRect(
            g.gridRect.left,
            rp.top,
            g.gridRect.width,
            math.max(0.0, rp.bottom - rp.top),
          ),
          true,
          _noSides,
          _noRadii,
          node: rows[rp.row].node,
          styleRef: rows[rp.row].style,
        ),
        continued: !rp.starts,
      );
    }
    for (final part in frag.parts) {
      final r = g.cellRects[part.cell];
      add(
        _decoration(
          g.cells[part.cell].style,
          LayoutRect(
            r.left,
            part.boxTop,
            r.width,
            math.max(0.0, part.boxBottom - part.boxTop),
          ),
          node: g.cells[part.cell].node,
          top: part.starts,
          bottom: part.ends,
          borders: collapsed == null,
        ),
        continued: !part.starts,
      );
    }
    if (collapsed != null) {
      _collapsedBordersPart(out, g, collapsed, frag.rows, table.node);
    }
    for (final part in frag.parts) {
      final content = f.cells[part.cell];
      if (content == null) continue;
      final its = itemsOf(part.cell);
      final _Out shown;
      final flow = st.flows?[part.cell];
      if (flow != null) {
        // Também sem item nesta página: as caixas abertas a atravessam.
        shown = flow.take(
          part.firstLine,
          part.firstLine + part.lineCount,
          -part.dy,
          part.boxBottom - part.dy,
        );
        workUnits += shown.entries.length;
        if (shown.entries.isEmpty && shown.positions.isEmpty) continue;
      } else if (its.isEmpty) {
        if (!part.starts) continue;
        shown = content.out;
      } else {
        if (part.lineCount <= 0) continue;
        final end = part.firstLine + part.lineCount;
        shown = (st.slicers[part.cell] ??= _CellSlicer(content.out)).slice(
          part.firstLine == 0
              ? double.negativeInfinity
              : its[part.firstLine].$1,
          end >= its.length ? double.infinity : its[end].$1,
        );
      }
      // O fragmentador já pôs o conteúdo na página (Ruling T17e, I2).
      out.entries.add(_Embed(shown, g.contentRects[part.cell].left, part.dy));
    }
    final caption = f.caption;
    final captionRect = g.captionRect;
    final captionTop = frag.captionTop;
    if (caption != null && captionRect != null && captionTop != null) {
      out.entries.add(
        _Embed(
          caption.out,
          captionRect.left + caption.edges.ml,
          captionTop + caption.edges.mt,
          owner: f.table.caption?.node ?? -1,
        ),
      );
    }
    return out;
  }

  /// Bordas colapsadas das linhas [rows] de um fragmento: horizontais onde
  /// uma linha começa (ou a última termina) aqui, verticais na extensão
  /// das linhas visíveis.
  static void _collapsedBordersPart(
    _Out out,
    TableGeometry g,
    TableCollapsedBorders b,
    List<TableRowPart> rows,
    int node,
  ) {
    final columns = b.columns;
    if (columns <= 0 || b.rows <= 0 || rows.isEmpty) return;
    final xs = Float64List(columns + 1);
    xs[0] = g.gridRect.left + b.columnLineWidths[0] / 2;
    for (var c = 0; c < columns && c < g.columnWidths.length; c++) {
      xs[c + 1] = xs[c] + g.columnWidths[c];
    }
    BorderSide side(TableBorder t) =>
        BorderSide(t.width, t.style, styleRef: t.styleRef);
    final byRow = <int, TableRowPart>{for (final r in rows) r.row: r};
    var r0 = rows.first.row;
    var r1 = rows.first.row;
    for (final r in rows) {
      if (r.row < r0) r0 = r.row;
      if (r.row > r1) r1 = r.row;
    }
    void horizontal(int line, double y) {
      if (line < 0 || line > b.rows) return;
      final (from, to) = b.horizontalRange(line);
      for (var i = from; i < to; i++) {
        final s = b.horizontalSegments[i];
        final w = _horizontalBorder(g, s.border.width);
        if (!(w > 0) || s.end > columns) continue;
        final item = BoxDecorationItem(
          LayoutRect(xs[s.start], y - w / 2, xs[s.end] - xs[s.start], w),
          false,
          _horizontalSides(side(s.border), bottom: line == b.rows),
          _noRadii,
          node: node,
          styleRef: -1,
        );
        out.entries.add(item);
      }
    }

    for (final r in rows) {
      if (r.starts) horizontal(r.row, r.top);
      // A linha de baixo da grade é o fim da tabela (lado de baixo, F3).
      if (r.ends && r.row == b.rows - 1) horizontal(b.rows, r.bottom);
    }
    for (var line = 0; line <= columns; line++) {
      final (from, to) = b.verticalRange(line);
      // Primeiro trecho que termina depois de r0.
      var lo = from;
      var hi = to;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (b.verticalSegments[mid].end <= r0) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      for (var i = lo; i < to; i++) {
        final s = b.verticalSegments[i];
        if (s.start > r1) break;
        if (!(s.border.width > 0)) continue;
        final first = byRow[math.max(s.start, r0)];
        final last = byRow[math.min(s.end - 1, r1)];
        if (first == null || last == null) continue;
        final (x, w) = _verticalBorder(g, xs[s.line], s.border.width);
        final item = BoxDecorationItem(
          LayoutRect(x, first.top, w, math.max(0.0, last.bottom - first.top)),
          false,
          [BorderSide.none, BorderSide.none, BorderSide.none, side(s.border)],
          _noRadii,
          node: node,
          styleRef: -1,
        );
        if (!first.starts) _continuation(item);
        out.entries.add(item);
      }
    }
  }

  /// Trecho vertical das bordas colapsadas centrado em [x] com largura
  /// [w], limitado à grade da tabela (Ruling T17b: uma borda de 1e6 px
  /// não sai da página — a grade já cabe nela): `(esquerda, largura)`.
  static (double, double) _verticalBorder(TableGeometry g, double x, double w) {
    final grid = g.gridRect;
    final width = math.min(w, math.max(0.0, grid.width));
    var left = x - width / 2;
    if (left + width > grid.right) left = grid.right - width;
    if (left < grid.left) left = grid.left;
    return (left, width);
  }

  /// Espessura de um trecho horizontal das bordas colapsadas, limitada à
  /// altura da grade (Ruling T17b).
  static double _horizontalBorder(TableGeometry g, double w) =>
      math.min(w, math.max(0.0, g.gridRect.height));

  /// Lados do trecho de uma linha horizontal das bordas colapsadas (o
  /// retângulo tem a altura da borda): o lado de cima, salvo a linha de
  /// baixo da grade, que é o lado de baixo — o fim da tabela.
  static List<BorderSide> _horizontalSides(
    BorderSide border, {
    required bool bottom,
  }) => bottom
      ? [BorderSide.none, BorderSide.none, border, BorderSide.none]
      : [border, BorderSide.none, BorderSide.none, BorderSide.none];

  /// Segmentos das bordas colapsadas, centrados nas linhas da grade.
  ///
  /// Nota para a pintura (Task 14): os trechos param em cada caixa dona
  /// (`TableBorder.owner`), então uma borda `dashed`/`dotted` desenhada
  /// trecho a trecho reinicia o padrão em cada célula.
  static void _collapsedBorders(
    _Out out,
    TableGeometry g,
    TableCollapsedBorders b,
    int node,
  ) {
    final columns = b.columns;
    final rows = b.rows;
    if (columns <= 0 || rows <= 0 || g.rowTops.length < rows) return;
    final xs = Float64List(columns + 1);
    xs[0] = g.gridRect.left + b.columnLineWidths[0] / 2;
    for (var c = 0; c < columns; c++) {
      xs[c + 1] = xs[c] + g.columnWidths[c];
    }
    final ys = Float64List(rows + 1);
    for (var r = 0; r < rows; r++) {
      ys[r] = g.rowTops[r];
    }
    ys[rows] = g.rowTops[rows - 1] + g.rowHeights[rows - 1];
    BorderSide side(TableBorder t) =>
        BorderSide(t.width, t.style, styleRef: t.styleRef);
    for (final s in b.verticalSegments) {
      if (!(s.border.width > 0) || s.line > columns || s.end > rows) continue;
      final (x, w) = _verticalBorder(g, xs[s.line], s.border.width);
      out.entries.add(
        BoxDecorationItem(
          LayoutRect(x, ys[s.start], w, ys[s.end] - ys[s.start]),
          false,
          [BorderSide.none, BorderSide.none, BorderSide.none, side(s.border)],
          _noRadii,
          node: node,
          styleRef: -1,
        ),
      );
    }
    for (final s in b.horizontalSegments) {
      final w = _horizontalBorder(g, s.border.width);
      if (!(w > 0) || s.line > rows || s.end > columns) continue;
      out.entries.add(
        BoxDecorationItem(
          LayoutRect(
            xs[s.start],
            ys[s.line] - w / 2,
            xs[s.end] - xs[s.start],
            w,
          ),
          false,
          _horizontalSides(side(s.border), bottom: s.line == rows),
          _noRadii,
          node: node,
          styleRef: -1,
        ),
      );
    }
  }

  // ------------------------------------------------- larguras intrínsecas

  /// Larguras intrínsecas (mínima, máxima) do **conteúdo** de [box] (um
  /// [BlockBox], [InlineContentBox] ou [TableBox] — a da tabela é a da
  /// caixa de borda).
  (double, double) _contentIntrinsic(LayoutBox box) {
    _ensureIntrinsic(box);
    return _intrinsic[box] ?? (0.0, 0.0);
  }

  static bool _hasEntry(LayoutBox box) =>
      box is BlockBox || box is InlineContentBox || box is TableBox;

  /// Pós-ordem iterativa: calcula e guarda a entrada de cada caixa da
  /// subárvore de [root] que ainda não tem.
  void _ensureIntrinsic(LayoutBox root) {
    if (!_hasEntry(root) || _intrinsic.containsKey(root)) return;
    final stack = <(LayoutBox, bool)>[(root, false)];
    while (stack.isNotEmpty) {
      final (box, ready) = stack.removeLast();
      if (_intrinsic.containsKey(box)) continue;
      if (ready) {
        _intrinsic[box] = _computeIntrinsic(box);
        continue;
      }
      stack.add((box, true));
      _pushUnmeasured(stack, box);
    }
  }

  /// Mede só as células da tabela da raiz ([enlargedTable]), uma caixa de
  /// texto por chamada; `true` quando não falta nenhuma ([measures]). É outro
  /// uso do layout: não se mistura com [unit].
  bool measureUnit() {
    workUnits++;
    final w = _warm;
    if (w == null) {
      final root = tree.root;
      if (!_warmed.add(root)) return true;
      final started = _Warmup(root);
      _settleWarm(started);
      if (started.done) return true;
      _warm = started;
      return false;
    }
    _warmStep(w);
    if (!w.done) return false;
    _warm = null;
    return true;
  }

  /// O que as células pedem, depois de [measureUnit].
  TableMeasures get measures {
    final root = tree.root as TableBox;
    _contentIntrinsic(root);
    final t = _tableLayouters[root]!;
    return TableMeasures(
      min: t.minContentWidth,
      max: t.naturalWidth,
      text: Map<LayoutBox, (double, double)>.identity()
        ..addEntries(
          _intrinsic.entries.where((e) => e.key is InlineContentBox),
        ),
    );
  }

  /// Começa a medir em unidades as larguras intrínsecas de [child] (num
  /// contêiner de [cw] px cuja área de conteúdo começa [offset] px depois da
  /// borda esquerda da página), se montá-lo as pede: a tabela; o float
  /// e o átomo em linha ([atom]), que têm a largura do conteúdo; e o bloco de
  /// contexto próprio ao lado de [floats] ([_bfcMinWidth]). Sem isso, a caixa
  /// inteira seria medida numa só unidade, fora da previsão do paginador
  /// (Task 16b). `true` se começou; o pai a monta depois.
  ///
  /// Os outros blocos não medem o conteúdo antes de abrir ([_textArea]): a
  /// 1ª página não espera o capítulo (#111).
  ///
  /// A condição é uma estimativa (antes de floats e margens negativas):
  /// errar só muda quando se mede — o que não foi medido aqui é medido no
  /// lugar, e medir a mais não muda a geometria (as larguras intrínsecas não
  /// dependem da ordem; a tabela medida deixa o [TableLayouter] com as mesmas
  /// larguras que a fase por célula de [_advanceTable] daria).
  ///
  /// Diagnósticos: montar o parágrafo para medi-lo ([_build]) emite
  /// `layout.hyphenationUnavailable` (um por idioma, mesma mensagem, sem
  /// local) e `layout.imageUnreadable` (um por imagem) — o aquecimento só
  /// pode antecipá-los. O que depende de quem relata primeiro fica para a
  /// medida no lugar, como antes: a caixa com espaçamento limitado num nó
  /// ainda não limitado ([_warmStep]; `layout.contentLimited` guarda a
  /// primeira mensagem por nó). Sai o mesmo multiconjunto de diagnósticos
  /// (código, local e mensagem), numa ordem determinística que pode diferir
  /// da antiga (a ordem não é contrato).
  bool _startWarm(
    LayoutBox child,
    double offset,
    double cw, {
    FloatContext? floats,
    bool atom = false,
  }) {
    final box = child is FloatBox ? child.content : child;
    if (!warmIntrinsics || !cw.isFinite) return false;
    switch (box) {
      case TableBox():
        // A de colunas fixas só mede as células se há margens a ceder.
        final s = _own(box);
        final e = _edges(s, cw);
        if (!_isEnlarged(box) &&
            _keyword(s, PropertyId.tableLayout, CssKeywords.auto) ==
                CssKeywords.fixed &&
            offset <= _epsilon &&
            contentWidth - offset - cw <= _epsilon &&
            e.ml <= 0 &&
            e.mr <= 0 &&
            e.bl <= 0 &&
            e.pl <= 0) {
          return false;
        }
      case BlockBox():
        if (!atom && child is! FloatBox) {
          if (floats == null || (floats.isEmpty && _pendingFloats.isEmpty)) {
            return false;
          }
          final s = _own(box);
          if (!_ownContext(box, s)) return false;
          if (s != null && _length(s[PropertyId.width], cw).isFinite) {
            return false;
          }
        }
      default:
        return false;
    }
    if (!_intrinsic.containsKey(box) && _warmed.add(box)) {
      final w = _Warmup(box);
      _settleWarm(w);
      if (!w.done) {
        _warm = w;
        return true;
      }
    }
    return atom && box is BlockBox && _startShrink(box, cw);
  }

  /// A segunda parte de [_startWarm], com as larguras naturais do átomo [box]
  /// já medidas: se uma imagem dele não cabe no que as bordas deixam, a
  /// abertura pede [_shrunkMin], medida aqui um parágrafo por unidade.
  bool _startShrink(BlockBox box, double cw) {
    final natural = _intrinsic[box];
    if (natural == null || _shrunkMins.containsKey(box)) return false;
    final e = _edges(_own(box), cw);
    final left = math.max(0.0, e.ml) + e.bl + e.pl;
    if (left <= _epsilon) return false;
    final available = cw - left;
    if (natural.$1 <= available + _epsilon ||
        _widestImage(box) <= available + _epsilon) {
      return false;
    }
    final w = _Warmup(box, shrink: true);
    _settleShrink(w.stack);
    if (w.done) return false;
    w.nextChars = _shrinkChars(w.stack);
    _warm = w;
    return true;
  }

  /// Unidades UTF-16 do parágrafo no topo de [stack] ([_settleShrink]).
  int _shrinkChars(List<(LayoutBox, bool)> stack) => switch (stack.lastOrNull) {
    (final InlineContentBox b, _) => _intrinsicChars(_rewritten(b)),
    _ => 0,
  };

  /// Uma unidade de [w]: mede a caixa de texto do topo e avança até a
  /// próxima.
  void _warmStep(_Warmup w) {
    if (w.done) {
      _warm = null;
      return;
    }
    if (w.shrink) {
      _measureShrunkTop(w.stack);
      _settleShrink(w.stack);
      w.nextChars = _shrinkChars(w.stack);
      return;
    }
    final (box, _) = w.stack.removeLast();
    // O espaçamento limitado não é relatado daqui: [_reportLimited] guarda
    // a primeira mensagem por nó, e relatá-lo antes trocaria a mensagem de
    // um nó que no caminho antigo saía com outra (a margem do próprio bloco,
    // em [_keepInside]). Se relataria, a medida é descartada: a caixa (e com
    // ela os ancestrais) fica para a medida no lugar, que relata como antes.
    _warmLimited = false;
    _warmQuiet = true;
    final (double, double) v;
    try {
      v = _computeIntrinsic(box);
    } finally {
      _warmQuiet = false;
    }
    if (!_warmLimited || _limitedNodes.contains(box.node)) _intrinsic[box] = v;
    _settleWarm(w);
  }

  /// A pós-ordem de [_ensureIntrinsic], parada antes de cada caixa de
  /// texto (o custo: uma unidade cada, [_Warmup.nextChars]); blocos e
  /// tabelas (máximos e somas dos filhos já medidos) vão junto.
  void _settleWarm(_Warmup w) {
    final stack = w.stack;
    while (stack.isNotEmpty) {
      final (box, ready) = stack.last;
      if (_intrinsic.containsKey(box)) {
        stack.removeLast();
        continue;
      }
      if (!ready) {
        stack.removeLast();
        stack.add((box, true));
        _pushUnmeasured(stack, box);
        continue;
      }
      if (!_childrenMeasured(box)) {
        // Um filho ficou de fora: esta também.
        stack.removeLast();
        continue;
      }
      if (box is InlineContentBox) {
        w.nextChars = _intrinsicChars(_rewritten(box));
        return;
      }
      stack.removeLast();
      _intrinsic[box] = _computeIntrinsic(box);
    }
    w.nextChars = 0;
  }

  /// Unidades UTF-16 que [_computeIntrinsic] mede em [box] (já reescrita):
  /// o texto, duas vezes com átomos (mínima e máxima).
  static int _intrinsicChars(InlineContentBox box) {
    var n = 0;
    var atomics = false;
    void count(List<InlineSegment> segments) {
      for (final s in segments) {
        switch (s) {
          case TextSegment(:final start, :final end):
            n += end - start;
          case GeneratedTextSegment(:final text):
            n += text.length;
          case RubySegment(:final base, :final annotation):
            n += annotation.length;
            count(base);
          case AtomicSegment():
            atomics = true;
            n++;
          default:
            n++;
        }
      }
    }

    count(box.segments);
    return math.max(1, atomics ? 2 * n : n);
  }

  /// Os filhos de [box] na pós-ordem das larguras intrínsecas: os do bloco
  /// (de um float, o conteúdo), os átomos da caixa de texto (já reescrita)
  /// e as células da tabela, em ordem. Laços explícitos (sem `sync*`: é o
  /// caminho de cada caixa do aquecimento, [_settleWarm]).
  ///
  /// Empilha em [stack] os que têm entrada e ainda não foram medidos.
  void _pushUnmeasured(List<(LayoutBox, bool)> stack, LayoutBox box) {
    switch (box) {
      case BlockBox(:final children):
        for (final c in children) {
          final child = c is FloatBox ? c.content : c;
          if (_hasEntry(child) && !_intrinsic.containsKey(child)) {
            stack.add((child, false));
          }
        }
      case InlineContentBox():
        for (final child in _atomicsOf(_rewritten(box))) {
          if (_hasEntry(child) && !_intrinsic.containsKey(child)) {
            stack.add((child, false));
          }
        }
      case TableBox():
        for (final row in box.rows) {
          for (final child in row.cells) {
            if (_hasEntry(child) && !_intrinsic.containsKey(child)) {
              stack.add((child, false));
            }
          }
        }
      default:
        break;
    }
  }

  /// Todos os filhos de [box] (os de [_pushUnmeasured]) com entrada já
  /// foram medidos.
  bool _childrenMeasured(LayoutBox box) {
    switch (box) {
      case BlockBox(:final children):
        for (final c in children) {
          final child = c is FloatBox ? c.content : c;
          if (_hasEntry(child) && !_intrinsic.containsKey(child)) return false;
        }
      case InlineContentBox():
        for (final child in _atomicsOf(_rewritten(box))) {
          if (_hasEntry(child) && !_intrinsic.containsKey(child)) return false;
        }
      case TableBox():
        for (final row in box.rows) {
          for (final child in row.cells) {
            if (_hasEntry(child) && !_intrinsic.containsKey(child)) {
              return false;
            }
          }
        }
      default:
        break;
    }
    return true;
  }

  (double, double) _computeIntrinsic(LayoutBox box) {
    switch (box) {
      case BlockBox(:final children):
        var mn = 0.0;
        var mx = 0.0;
        for (final c in children) {
          final (a, b) = _contribution(c);
          if (a > mn) mn = a;
          if (b > mx) mx = b;
        }
        return (mn, mx);
      case InlineContentBox():
        final r = _rewritten(box);
        final atomics = _atomicsOf(r);
        double measure(bool max) {
          final p = _build(
            r,
            0,
            atomics.isEmpty
                ? null
                : (segment) {
                    final (a, b) = _contribution(segment.box);
                    return (width: max ? b : a, height: 0, baseline: 0);
                  },
          );
          final m = context.measurer.layout(_unbroken(p), double.infinity);
          try {
            return max ? m.maxIntrinsicWidth : m.minIntrinsicWidth;
          } finally {
            m.dispose();
          }
        }
        if (atomics.isEmpty) {
          final p = _build(r, 0, null);
          final m = context.measurer.layout(_unbroken(p), double.infinity);
          try {
            return (
              _nonNegative(m.minIntrinsicWidth),
              _nonNegative(m.maxIntrinsicWidth),
            );
          } finally {
            m.dispose();
          }
        }
        return (_nonNegative(measure(false)), _nonNegative(measure(true)));
      case TableBox():
        final t = _newTableLayouter(box);
        if (t.needsIntrinsicWidths) {
          for (var i = 0; i < t.cellCount; i++) {
            final (mn, mx) = _intrinsic[t.cellAt(i)] ?? (0.0, 0.0);
            t.setIntrinsicWidths(i, mn, mx);
          }
        }
        _tableLayouters[box] = t;
        final w = t.intrinsicWidths;
        return (w.min, w.max);
      default:
        return (0, 0);
    }
  }

  /// O parágrafo [p] para medir as larguras intrínsecas: a palavra e a nota
  /// colada a ela contam juntas, como no layout das linhas.
  static ParagraphSpec _unbroken(InlineParagraph p) =>
      p.shifted.isEmpty ? p.spec : joinNotes(p.spec);

  /// Contribuição de [box] para a largura intrínseca do pai: caixa de
  /// margem (`%` e `auto` valem 0).
  (double, double) _contribution(LayoutBox box) {
    switch (box) {
      case FloatBox(:final content):
        return _contribution(content);
      case InlineContentBox():
        return _contentIntrinsic(box);
      case ImageBox():
        final size = _sizeOf(box);
        if (size == null) return (0, 0);
        final s = _own(box);
        final e = _edges(s, double.nan);
        final (w, _) = _imageContentSize(s, e, size, double.infinity);
        final total = w + e.h + e.ml + e.mr;
        // Na tabela ampliada, a imagem não alarga a coluna além da página: o
        // texto ao lado ficaria com uma palavra por linha.
        final page = enlargedTable?.pageWidth ?? double.infinity;
        return (math.min(total, page), total);
      case TableBox():
        final (mn, mx) = _contentIntrinsic(box);
        final e = _edges(_own(box), double.nan);
        return (mn + e.ml + e.mr, mx + e.ml + e.mr);
      case BlockBox():
        final (mn, mx) = _borderBoxIntrinsic(box);
        final e = _edges(_own(box), double.nan);
        return (mn + e.ml + e.mr, mx + e.ml + e.mr);
      default:
        return (0, 0);
    }
  }

  /// Sem imagem na caixa ([_widestImage]).
  static const double _noImage = double.negativeInfinity;

  /// A maior largura (caixa de margem, com as bordas dos blocos entre ela e
  /// [box]) que uma imagem pede ao conteúdo de [box]; [_noImage] se nenhuma
  /// pede. Não conta a imagem que não define a largura mínima: a de um bloco
  /// com `width` e a de uma tabela (as colunas dela não encolhem com a
  /// imagem). Não mede texto nem relata imagem ilegível.
  double _widestImage(LayoutBox box) {
    if (!_hasEntry(box)) return _noImage;
    final known = _imageWidths[box];
    if (known != null) return known;
    final stack = <(LayoutBox, bool)>[(box, false)];
    while (stack.isNotEmpty) {
      final (b, ready) = stack.removeLast();
      if (_imageWidths.containsKey(b)) continue;
      final children = _widthChildren(b);
      if (ready || children.isEmpty) {
        var widest = _noImage;
        for (final c in children) {
          widest = math.max(widest, _imageDemand(c));
        }
        _imageWidths[b] = widest;
        continue;
      }
      stack.add((b, true));
      for (final c in children) {
        final child = c is FloatBox ? c.content : c;
        if (_hasEntry(child)) stack.add((child, false));
      }
    }
    return _imageWidths[box]!;
  }

  /// O que forma a largura de [box] (bloco ou parágrafo); nada na tabela.
  List<LayoutBox> _widthChildren(LayoutBox box) => switch (box) {
    BlockBox(:final children) => children,
    InlineContentBox() => _atomicsOf(box),
    _ => const [],
  };

  /// A largura mínima do conteúdo de [box] com cada imagem encolhida até só
  /// sobrarem as margens, bordas e padding dela. Só parágrafos com imagem são
  /// medidos de novo, cada um uma vez. Pós-ordem com pilha explícita: a
  /// profundidade vem do livro.
  double _shrunkMin(LayoutBox box) {
    if (_widestImage(box) == _noImage) return _contentIntrinsic(box).$1;
    final known = _shrunkMins[box];
    if (known != null) return known;
    final stack = <(LayoutBox, bool)>[(box, false)];
    _settleShrink(stack);
    while (stack.isNotEmpty) {
      _measureShrunkTop(stack);
      _settleShrink(stack);
    }
    return _shrunkMins[box]!;
  }

  /// A pós-ordem de [_shrunkMin], parada antes de cada parágrafo (o custo);
  /// os blocos vão junto.
  void _settleShrink(List<(LayoutBox, bool)> stack) {
    while (stack.isNotEmpty) {
      final (b, ready) = stack.last;
      if (_shrunkMins.containsKey(b)) {
        stack.removeLast();
        continue;
      }
      if (ready) {
        if (b is InlineContentBox) return;
        stack.removeLast();
        _shrunkMins[b] = _widthChildren(b)
            .fold(0.0, (m, c) => math.max(m, _shrunkContribution(c)));
        continue;
      }
      stack.last = (b, true);
      for (final c in _widthChildren(b)) {
        final child = c is FloatBox ? c.content : c;
        if (_hasEntry(child) && _widestImage(child) != _noImage) {
          stack.add((child, false));
        }
      }
    }
  }

  /// Mede o parágrafo em que [_settleShrink] parou.
  void _measureShrunkTop(List<(LayoutBox, bool)> stack) {
    final box = stack.removeLast().$1 as InlineContentBox;
    _shrunkMins[box] = _measureShrunk(box);
  }

  /// A largura mínima do parágrafo [box] com as imagens encolhidas.
  double _measureShrunk(InlineContentBox box) {
    final p = _build(
      _rewritten(box),
      0,
      (segment) => (
        width: _nonNegative(_shrunkContribution(segment.box)),
        height: 0,
        baseline: 0,
      ),
    );
    final m = context.measurer.layout(_unbroken(p), double.infinity);
    try {
      return _nonNegative(m.minIntrinsicWidth);
    } finally {
      m.dispose();
    }
  }

  /// O que as imagens de [box] pedem ao pai ([_widestImage]).
  double _imageDemand(LayoutBox box) {
    switch (box) {
      case FloatBox(:final content):
        return _imageDemand(content);
      case ImageBox():
        return _sizeOf(box) == null ? _noImage : _contribution(box).$1;
      case InlineContentBox():
        return _imageWidths[box]!;
      case BlockBox():
        final widest = _imageWidths[box]!;
        if (widest == _noImage) return _noImage;
        // `width` (ou `min-width` maior) decide: a imagem não pede nada.
        final (mn, _) = _borderBoxIntrinsic(box, contentMin: widest);
        if (mn <= _borderBoxIntrinsic(box, contentMin: 0).$1) return _noImage;
        final e = _edges(_own(box), double.nan);
        return mn + e.ml + e.mr;
      default:
        return _noImage;
    }
  }

  /// [_contribution] (a mínima) com as imagens encolhidas ([_shrunkMin]).
  double _shrunkContribution(LayoutBox box) {
    switch (box) {
      case FloatBox(:final content):
        return _shrunkContribution(content);
      case ImageBox():
        if (_sizeOf(box) == null) return 0;
        final e = _edges(_own(box), double.nan);
        return e.h + e.ml + e.mr;
      case InlineContentBox():
        return _shrunkMins[box] ?? _contribution(box).$1;
      case BlockBox():
        // Sem valor próprio: nenhuma imagem nela ([_shrunkMin]).
        final (mn, _) = _borderBoxIntrinsic(box, contentMin: _shrunkMins[box]);
        final e = _edges(_own(box), double.nan);
        return mn + e.ml + e.mr;
      default:
        return _contribution(box).$1;
    }
  }

  /// Larguras intrínsecas da caixa de borda de [box] ([contentMin]: com esta
  /// largura mínima do conteúdo, em vez da medida; só a mínima vale).
  (double, double) _borderBoxIntrinsic(BlockBox box, {double? contentMin}) {
    final s = _own(box);
    final e = _edges(s, double.nan);
    final borderBox =
        _keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox;
    double toBorderBox(double v) => borderBox ? v : v + e.h;
    final width = s == null
        ? double.nan
        : _length(s[PropertyId.width], double.nan);
    double mn;
    double mx;
    if (width.isFinite) {
      mn = mx = toBorderBox(width);
    } else if (contentMin != null) {
      mn = mx = contentMin + e.h;
    } else {
      final (a, b) = _contentIntrinsic(box);
      mn = a + e.h;
      mx = b + e.h;
    }
    if (s != null) {
      final maxW = _length(s[PropertyId.maxWidth], double.nan);
      final minW = _length(s[PropertyId.minWidth], double.nan);
      if (maxW.isFinite) {
        mn = math.min(mn, toBorderBox(maxW));
        mx = math.min(mx, toBorderBox(maxW));
      }
      if (minW.isFinite) {
        mn = math.max(mn, toBorderBox(minW));
        mx = math.max(mx, toBorderBox(minW));
      }
    }
    mn = math.max(mn, e.h);
    mx = math.max(mx, mn);
    return (mn, mx);
  }

  InlineParagraph _build(
    InlineContentBox box,
    double containingWidth,
    AtomicSize? atomicSize,
  ) => buildInlineParagraph(
    box,
    styled,
    _tree,
    containingWidth: containingWidth,
    columnWidth: contentWidth,
    viewportWidth: context.viewportWidth,
    viewportHeight: context.viewportHeight,
    fonts: context.fonts,
    measurer: context.measurer,
    bookLanguage: context.bookLanguage,
    hyphenation: context.hyphenation,
    sink: context.sink,
    atomicSize: atomicSize,
    onLimited: _spacingLimited,
  );

  /// `letter-spacing`/`word-spacing` negativo (Ruling T17b) ou `padding`/
  /// `margin` lateral em linha reduzido ou descartado no parágrafo de
  /// [node].
  void _spacingLimited(int node) {
    if (_warmQuiet) {
      _warmLimited = true;
      return;
    }
    _reportLimited(
      node,
      'negative letter-spacing/word-spacing, or inline padding/margin too '
      'wide for the column: reduced or ignored',
    );
  }

  // --------------------------------------------------------------- estilo

  /// Estilo do elemento [node], se houver.
  ComputedStyle? _styleOfNode(int node) {
    if (node < 0 || node >= styled.elementStyles.length) return null;
    final i = styled.elementStyles[node];
    if (i < 0 || i >= styled.styles.length) return null;
    return styled.styles[i];
  }

  /// `orphans`/`widows` de [s] (inteiro ≥ 1; padrão 2).
  static int _count(ComputedStyle? s, int p) {
    final v = s?[p];
    if (v is! CssNumber || !v.value.isFinite) return 2;
    return v.value.clamp(1, 1000).toInt();
  }

  ComputedStyle? _own(LayoutBox box) {
    final i = box.style;
    if (i < 0 || i >= styled.styles.length) return null;
    return styled.styles[i];
  }

  /// [v] em px (`%` sobre [base]); NaN = `auto`/não comprimento.
  double _length(CssValue v, double base) => resolveLength(
    v,
    percentBase: base,
    viewportWidth: context.viewportWidth,
    viewportHeight: context.viewportHeight,
  );

  _Edges _edges(ComputedStyle? s, double cw) {
    final e = _Edges();
    if (s == null) return e;
    double margin(int p) {
      final v = s[p];
      if (v is CssKeyword && v.id == CssKeywords.auto) return double.nan;
      final px = _length(v, cw);
      return px.isFinite ? px : 0;
    }

    double positive(int p, double base) => _nonNegative(_length(s[p], base));
    final ml = margin(PropertyId.marginLeft);
    final mr = margin(PropertyId.marginRight);
    e
      ..mt = margin(PropertyId.marginTop)
      ..mb = margin(PropertyId.marginBottom)
      ..mlAuto = ml.isNaN
      ..mrAuto = mr.isNaN
      ..ml = ml.isNaN ? 0 : ml
      ..mr = mr.isNaN ? 0 : mr
      ..bt = positive(PropertyId.borderTopWidth, double.nan)
      ..br = positive(PropertyId.borderRightWidth, double.nan)
      ..bb = positive(PropertyId.borderBottomWidth, double.nan)
      ..bl = positive(PropertyId.borderLeftWidth, double.nan)
      ..pt = positive(PropertyId.paddingTop, cw)
      ..pr = positive(PropertyId.paddingRight, cw)
      ..pb = positive(PropertyId.paddingBottom, cw)
      ..pl = positive(PropertyId.paddingLeft, cw);
    if (e.mt.isNaN) e.mt = 0;
    if (e.mb.isNaN) e.mb = 0;
    return e;
  }

  /// Largura da caixa de borda num contêiner de [cw] px; ajusta as margens
  /// `auto` de [e]. Com [shrinkMin]/[shrinkMax] (caixa de borda), a largura
  /// `auto` é shrink-to-fit.
  double _blockWidth(
    ComputedStyle? s,
    _Edges e,
    double cw, {
    double? shrinkMin,
    double? shrinkMax,
  }) {
    final borderBox =
        _keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox;
    double toBorderBox(double v) => borderBox ? v : v + e.h;
    final width = s == null ? double.nan : _length(s[PropertyId.width], cw);
    final available = cw - e.ml - e.mr;
    final auto = !width.isFinite;
    double bbw;
    if (!auto) {
      bbw = toBorderBox(width);
    } else if (shrinkMin != null && shrinkMax != null) {
      // Disponível sem as margens `auto` (valem 0).
      // Shrink-to-fit nunca passa da área disponível (a mínima do conteúdo
      // maior que ela — margem enorme de um filho — é limitada dentro:
      // Task 21b, I2).
      final fit = math.min(math.max(shrinkMin, available), shrinkMax);
      bbw = available.isFinite && fit > available
          ? math.max(0.0, available)
          : fit;
    } else {
      bbw = available;
    }
    var constrained = !auto;
    if (s != null) {
      final maxW = _length(s[PropertyId.maxWidth], cw);
      final minW = _length(s[PropertyId.minWidth], cw);
      if (maxW.isFinite && bbw > toBorderBox(maxW)) {
        bbw = toBorderBox(maxW);
        constrained = true;
      }
      if (minW.isFinite && bbw < toBorderBox(minW)) {
        bbw = toBorderBox(minW);
        constrained = true;
      }
    }
    if (!bbw.isFinite) bbw = e.h;
    if (bbw < e.h) bbw = e.h;
    final shrink = shrinkMin != null && shrinkMax != null;
    if (constrained && !shrink && cw.isFinite) {
      final free = cw - bbw - e.ml - e.mr;
      if (e.mlAuto && e.mrAuto) {
        e
          ..ml = math.max(0, free / 2)
          ..mr = math.max(0, free / 2);
      } else if (e.mlAuto) {
        e.ml = math.max(0, free);
      } else if (e.mrAuto) {
        e.mr = math.max(0, free);
      }
    }
    return bbw;
  }

  /// Altura mínima da caixa de borda (`height` e `min-height`, ambos como
  /// mínimo); 0 sem nenhum.
  double _minBorderBoxHeight(ComputedStyle? s, _Edges e) {
    if (s == null) return 0;
    final borderBox =
        _keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox;
    var min = 0.0;
    for (final p in const [PropertyId.height, PropertyId.minHeight]) {
      final v = _length(s[p], double.nan);
      if (!v.isFinite || v <= 0) continue;
      final bb = borderBox ? math.max(v, e.v) : v + e.v;
      if (bb > min) min = bb;
    }
    return min;
  }

  static int _keyword(ComputedStyle? s, int p, int fallback) {
    if (s == null) return fallback;
    final v = s[p];
    return v is CssKeyword ? v.id : fallback;
  }

  /// Se [s] (o estilo de índice [style]) tem fundo ou borda.
  bool _decorated(ComputedStyle? s, int style) {
    if (s == null) return false;
    if (styled.hasBackground(style)) return true;
    for (final (w, _) in _borderProps) {
      if (_nonNegative(_length(s[w], double.nan)) > 0) return true;
    }
    return false;
  }

  /// Fundo e bordas do estilo [style] (índice em `StyledDocument.styles`,
  /// −1 = nenhum) na caixa [rect]; `null` sem nada a pintar. Sem cor (N2):
  /// o item aponta [style], dono do fundo e das bordas.
  BoxDecorationItem? _decoration(
    int style,
    LayoutRect rect, {
    required int node,
    bool top = true,
    bool bottom = true,
    bool background = true,
    bool borders = true,
  }) {
    if (style < 0 || style >= styled.styles.length) return null;
    final s = styled.styles[style];
    final bg = background && styled.hasBackground(style);
    final sides = List<BorderSide>.filled(4, BorderSide.none);
    var any = false;
    if (borders) {
      for (var i = 0; i < 4; i++) {
        if ((i == 0 && !top) || (i == 2 && !bottom)) continue;
        final (w, st) = _borderProps[i];
        final width = _nonNegative(_length(s[w], double.nan));
        if (width <= 0) continue;
        sides[i] = BorderSide(
          width,
          _keyword(s, st, CssKeywords.none),
          styleRef: style,
        );
        any = true;
      }
    }
    if (!bg && !any) return null;
    final radii = [
      for (final p in _radiusProps) _nonNegative(_length(s[p], rect.width)),
    ];
    return BoxDecorationItem(
      rect,
      bg,
      List.unmodifiable(sides),
      List.unmodifiable(radii),
      node: node,
      styleRef: style,
    );
  }
}

// ------------------------------------------------------------------ interno

const double _epsilon = kLayoutEpsilon;

/// [kPointHeight] (compartilhado com o verificador de conservação).
const double _pointHeight = kPointHeight;

/// [kPointTolerance] (compartilhado com o verificador).
const double _pointTolerance = kPointTolerance;

/// A altura em que um item de [height] px em [top] fica para os cortes
/// (comparada com a folga de [_epsilon] — `[lo − ε, hi − ε)`): o centro;
/// um ponto ([_pointHeight]) vale pelo topo, como no verificador — fica na
/// página que contém o topo, nunca na seguinte acima do topo dela (P1).
double _anchorY(double top, double height) =>
    height < _pointHeight ? top - _epsilon : top + height / 2;

/// Tolerância para duas linhas de um pedaço terem a mesma origem (o
/// deslocamento é o mesmo em aritmética exata; a soma em ponto flutuante
/// difere no último bit).
const double _sameOrigin = 1e-6;

const List<BorderSide> _noSides = [
  BorderSide.none,
  BorderSide.none,
  BorderSide.none,
  BorderSide.none,
];

const List<double> _noRadii = [0, 0, 0, 0];

const List<(int, int)> _borderProps = [
  (PropertyId.borderTopWidth, PropertyId.borderTopStyle),
  (PropertyId.borderRightWidth, PropertyId.borderRightStyle),
  (PropertyId.borderBottomWidth, PropertyId.borderBottomStyle),
  (PropertyId.borderLeftWidth, PropertyId.borderLeftStyle),
];

const List<int> _radiusProps = [
  PropertyId.borderTopLeftRadius,
  PropertyId.borderTopRightRadius,
  PropertyId.borderBottomRightRadius,
  PropertyId.borderBottomLeftRadius,
];

/// Folga para a largura medida de uma linha caber na faixa.
const double _unitTolerance = 0.5;

/// Teto da varredura de uma unidade inquebrável (uma palavra maior que
/// isso já não cabe ao lado de float nenhum).
const int _maxUnit = 512;

/// Quebra possível **antes** de [c]: espaço, quebra de linha, espaço de
/// largura zero.
bool _breaksBefore(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x200B;

/// Quebra possível **depois** de [c]: U+00AD e hífens.
bool _breaksAfter(int c) =>
    c == 0xAD || c == 0x2D || c == 0x2010 || c == 0x2013 || c == 0x2014;

/// Caractere que forma uma unidade sozinho: objeto (U+FFFC) e ideogramas/
/// kana/hangul (quebra entre quaisquer dois).
bool _alone(int c) =>
    c == 0xFFFC ||
    // Escritas sem espaço entre palavras (tailandês, lao, birmanês, khmer):
    // a quebra é do medidor; aqui, cada caractere conta como unidade (N4).
    (c >= 0x0E00 && c <= 0x0EFF) ||
    (c >= 0x1000 && c <= 0x109F) ||
    (c >= 0x1780 && c <= 0x17FF) ||
    (c >= 0x2E80 && c <= 0x9FFF) ||
    (c >= 0xAC00 && c <= 0xD7AF) ||
    (c >= 0xF900 && c <= 0xFAFF) ||
    (c >= 0xFF00 && c <= 0xFFEF);

/// Fim da unidade inquebrável que começa em [start] (no máximo
/// [_maxUnit] unidades UTF-16).
int _unitEnd(String text, int start) {
  final n = math.min(text.length, start + _maxUnit);
  for (var i = start; i < n; i++) {
    final c = text.codeUnitAt(i);
    if (_alone(c)) return i == start ? i + 1 : i;
    if (_breaksBefore(c)) return i == start ? i + 1 : i;
    if (_breaksAfter(c)) return i + 1;
  }
  return n;
}

/// A linha `[start, end)` contém inteira a sua primeira unidade
/// inquebrável (não foi partida no meio de uma palavra). Varre no máximo
/// a própria linha.
bool _holdsFirstUnit(String text, int start, int end) {
  final n = text.length;
  final stop = math.min(end, n);
  for (var i = start; i < stop; i++) {
    final c = text.codeUnitAt(i);
    if (_alone(c) || _breaksAfter(c)) return true;
    if (_breaksBefore(c) && i > start) return true;
  }
  if (end >= n) return true;
  final next = text.codeUnitAt(end);
  return _breaksBefore(next) || _alone(next);
}

/// Reduções de uma imagem em linha (à página; depois ao espaço abaixo do
/// padding/borda dos blocos que abrem no topo dela).
const int _maxShrinks = 2;

/// Teto, em páginas, de um float mais alto que a página (o resto não é
/// mostrado): evita milhões de páginas com `height` absurdo.
const int _maxFloatPages = 64;

/// Fundos e bordas que continuam uma caixa começada numa página anterior
/// (sem o lado de cima): uma página só com eles não é emitida.
final Expando<bool> _continued = Expando('continuation');

/// Marca [item] (se houver) como continuação.
void _continuation(BoxDecorationItem? item) {
  if (item != null) _continued[item] = true;
}

/// Tabela do fluxo principal que pode ser partida: a altura da primeira
/// unidade (legenda de cima e primeira linha) e quem a põe partida.
final class _TableSplit {
  _TableSplit(this.firstUnit, this.place, {this.contentTop = 0});

  final double firstUnit;

  /// O topo mais alto do conteúdo das células, na caixa da tabela (abaixo
  /// de 0: margem negativa que sobe o conteúdo acima da tabela).
  final double contentTop;

  /// Começa a partição em ([top], [left]); `done` recebe o fim da tabela
  /// no fluxo quando ela termina (em unidades seguintes).
  final void Function(double top, double left, void Function(double y) done)
  place;
}

/// Estado da pintura dos fragmentos de uma tabela.
final class _TablePaint {
  _TablePaint(int cells) : slicers = List.filled(cells, null);

  /// A caixa da tabela já começou e não terminou.
  bool gridOpen = false;

  /// Recorte incremental do conteúdo de cada célula.
  final List<_CellSlicer?> slicers;

  /// As células abertas nos itens de dentro, por índice; `null` enquanto
  /// não há nenhuma (quase sempre).
  Map<int, _CellFlow>? flows;
}

/// Recorte incremental do conteúdo de uma célula partida: os fragmentos
/// pedem faixas `[lo, hi)` em `y` crescente, então cada entrada e posição
/// entra uma vez numa fila ordenada pelo topo e sai quando a faixa passa do
/// fim dela (M3: linear no conteúdo, mais as entradas que atravessam várias
/// páginas — fundos de blocos aninhados).
final class _CellSlicer {
  _CellSlicer(this.src) {
    final n = src.entries.length;
    _tops = Float64List(n);
    _bottoms = Float64List(n);
    for (var i = 0; i < n; i++) {
      final (t, b) = _extent(src.entries[i]);
      _tops[i] = t;
      _bottoms[i] = b;
    }
    _order =
        [
          for (var i = 0; i < n; i++)
            if (_tops[i].isFinite) i,
        ]..sort((a, b) {
          final c = _tops[a].compareTo(_tops[b]);
          return c != 0 ? c : a.compareTo(b);
        });
    final ps = src.positions;
    _centers = Float64List(ps.length);
    for (var i = 0; i < ps.length; i++) {
      _centers[i] = _anchorY(ps[i].rect.top, ps[i].rect.height);
    }
    _posOrder = List<int>.generate(ps.length, (i) => i)
      ..sort((a, b) {
        final c = _centers[a].compareTo(_centers[b]);
        return c != 0 ? c : a.compareTo(b);
      });
  }

  final _Out src;
  late final Float64List _tops;
  late final Float64List _bottoms;
  late final List<int> _order;
  late final Float64List _centers;
  late final List<int> _posOrder;
  int _next = 0;
  int _posNext = 0;
  List<int> _active = [];

  /// Extensão de uma entrada pelo critério de [FlowLayouter._sliceEntry]
  /// (topo infinito = nunca entra).
  (double, double) _extent(Object? e) {
    switch (e) {
      case _Embed():
        return (e.anchor, e.anchor);
      case TextLinesItem():
        if (e.lineCount <= 0) return (double.infinity, double.infinity);
        final m = src.paragraphs[e.paragraph];
        final a = m.lineAt(e.firstLine);
        final b = m.lineAt(e.firstLine + e.lineCount - 1);
        return (
          _anchorY(e.dy + a.top, a.height),
          _anchorY(e.dy + b.top, b.height),
        );
      case BoxDecorationItem():
        return (e.rect.top, e.rect.bottom);
      case TableRegionItem():
        return (e.rect.top, e.rect.bottom);
      case ImageItem():
        final c = _anchorY(e.rect.top, e.rect.height);
        return (c, c);
      case ListMarkerItem():
        final c = e.baseline - 2 * _epsilon;
        return (c, c);
      default:
        return (double.infinity, double.infinity);
    }
  }

  /// O conteúdo em `[lo, hi)` (chamadas com `lo` crescente).
  _Out slice(double lo, double hi) {
    while (_next < _order.length && _tops[_order[_next]] < hi - _epsilon) {
      _active.add(_order[_next++]);
    }
    final out = _Out();
    final emit = <int>[];
    final keep = <int>[];
    for (final i in _active) {
      if (_bottoms[i] < lo - _epsilon) continue;
      emit.add(i);
      if (_bottoms[i] >= hi - _epsilon) keep.add(i);
    }
    _active = keep;
    emit.sort();
    for (final i in emit) {
      FlowLayouter._sliceEntry(src, src.entries[i], lo, hi, out);
    }
    final ps = src.positions;
    while (_posNext < _posOrder.length &&
        _centers[_posOrder[_posNext]] < lo - _epsilon) {
      _posNext++;
    }
    while (_posNext < _posOrder.length &&
        _centers[_posOrder[_posNext]] < hi - _epsilon) {
      out.positions.add(ps[_posOrder[_posNext++]]);
    }
    return out;
  }
}

/// Conteúdo de uma célula partida cujo item não cabe em página nenhuma por
/// causa de um float ou de uma tabela aninhada (#127), ou de uma linha só de
/// `inline-block` (#133). O embutido mais alto
/// que a página é aberto, em qualquer nível (com pilha, sem recursão), e o
/// conteúdo vira uma lista de unidades indivisíveis: linhas (com os seus
/// átomos e ruby), imagens, embutidos que cabem na página e as pontas das
/// caixas decoradas.
///
/// Colunas lado a lado (float e texto, células da tabela de dentro) podem
/// não ter um corte horizontal que não passe por uma linha. Por isso as
/// unidades não são unidas quando se sobrepõem nem cortadas por `y`: vão em
/// ordem de **pé**, e cada página leva as que terminam nela. O topo de um
/// item é o mais alto dos que ainda faltam, então o [TableFragmenter] põe o
/// que sobrou inteiro no topo da página seguinte, com as distâncias mantidas.
///
/// Custo: cada entrada é visitada uma vez e cada unidade sai uma vez; por
/// página, só mais as caixas que a atravessam.
final class _CellFlow {
  _CellFlow(_Out root, this._pageHeight, this._x, this._shift) {
    _open(root);
    _readContent();
    _readBoxes();
    _order();
  }

  final double _pageHeight;

  /// Onde o conteúdo da célula começa na página.
  final double _x;

  /// Quanto um embutido posto num `x` da página anda para caber nela
  /// ([FlowLayouter._pageShift]).
  final double Function(_Embed embed, double x) _shift;

  /// Os itens para o [TableFragmenter], um por unidade.
  late final List<(double, double)> items;

  /// Uma unidade mais alta que a página está ao lado de outras: só a
  /// primeira página dela aparece.
  bool clipped = false;

  final List<_OpenOut> _outs = [];
  final List<_FlowEntry> _entries = [];
  final List<_FlowUnit> _units = [];

  /// As caixas decoradas e as regiões de tabela.
  final List<_FlowBox> _boxes = [];

  /// Índices das regiões em [_entries].
  final List<int> _regions = [];

  /// Caixas em ordem de começo; as já começadas saem para [_active].
  int _nextBox = 0;
  List<_FlowBox> _active = [];

  bool _tall(double height) => height > _pageHeight + _epsilon;

  /// Topo e pé do conteúdo de cada fragmento, aninhado inclusive (como
  /// [FlowLayouter._deepV]), medidos uma vez, de baixo para cima.
  final Map<_Out, (double, double)> _spans = Map.identity();

  void _measure(_Out root) {
    final outs = [root];
    for (var i = 0; i < outs.length; i++) {
      for (final e in outs[i].entries) {
        if (e is _Embed) outs.add(e.fragment);
      }
    }
    for (final out in outs.reversed) {
      var top = double.infinity;
      var bottom = double.negativeInfinity;
      void span(double a, double b) {
        if (a < top) top = a;
        if (b > bottom) bottom = b;
      }

      for (final p in out.positions) {
        if (p.end > p.start) span(p.rect.top, p.rect.bottom);
      }
      for (final e in out.entries) {
        switch (e) {
          case _Embed():
            final (a, b) = _spans[e.fragment]!;
            span(e.dy + a, e.dy + b);
          case BoxDecorationItem():
            span(e.rect.top, e.rect.bottom);
          case ImageItem():
            span(e.rect.top, e.rect.bottom);
          default:
            break;
        }
      }
      _spans[out] = (top, bottom);
    }
  }

  /// O que [e] ocupa no fragmento em que está: a caixa dele e o conteúdo que
  /// passa dela (margem negativa). O átomo em linha, só para cima: embaixo
  /// vale a linha.
  (double, double) _rangeOf(_Embed e) {
    final (top, bottom) = _spans[e.fragment]!;
    final height = math.max(0.0, e.splittable ? e.splitHeight : e.height);
    return (
      e.dy + (top.isFinite ? math.min(0.0, top) : 0.0),
      e.dy +
          (e.splittable && bottom.isFinite ? math.max(height, bottom) : height),
    );
  }

  /// Acha os embutidos a abrir a partir de [root] e põe as entradas de
  /// todos em ordem de pintura.
  void _open(_Out root) {
    _measure(root);
    // De cima para baixo: os que não cabem na página, em qualquer nível.
    final found = <_OpenOut>[_OpenOut(root, 0, 0, null)];
    final byEmbed = Map<_Embed, _OpenOut>.identity();
    for (var i = 0; i < found.length; i++) {
      final o = found[i];
      for (final e in o.out.entries) {
        switch (e) {
          case TextLinesItem():
            if (e.lineCount > 0) o.hasContent = true;
          case ImageItem():
            o.hasContent = true;
          case _Embed():
            final (top, bottom) = _rangeOf(e);
            if (e.splittable && _tall(bottom - top)) {
              // O que está num `inline-block` pode passar da borda direita: só
              // é ajustado ao ser posto na página, cada embutido pela própria
              // posição. Aberto, o ajuste é feito aqui, igual em todas elas.
              final inBlock = o.inBlock || o.out.tallLine;
              final dx = o.dx + e.dx;
              final child = _OpenOut(
                e.fragment,
                inBlock ? dx + _shift(e, _x + dx) : dx,
                o.dy + e.dy,
                o,
              )..inBlock = inBlock;
              byEmbed[e] = child;
              found.add(child);
            } else if (!FlowLayouter._blank(e.fragment)) {
              o.hasContent = true;
            }
          default:
            break;
        }
      }
    }
    // De baixo para cima: um embutido só com caixas vazias não tem o que
    // continuar e segue inteiro.
    for (var i = found.length - 1; i > 0; i--) {
      if (found[i].hasContent) found[i].parent!.hasContent = true;
    }
    final stack = [found.first];
    _outs.add(found.first);
    while (stack.isNotEmpty) {
      final o = stack.last;
      if (o.cursor >= o.out.entries.length) {
        stack.removeLast();
        continue;
      }
      final e = o.out.entries[o.cursor++];
      if (e == null) continue;
      final child = byEmbed[e];
      if (child != null && child.hasContent) {
        child.index = _outs.length;
        _outs.add(child);
        stack.add(child);
        continue;
      }
      o.entries.add(_entries.length);
      if (e is TableRegionItem) _regions.add(_entries.length);
      _entries.add(_FlowEntry(o, e));
    }
  }

  /// As unidades de conteúdo de cada fragmento aberto e, nelas, as posições
  /// e os marcadores dele.
  void _readContent() {
    for (final o in _outs) {
      final lines = <_FlowUnit>[];
      final others = <_FlowUnit>[];
      for (final i in o.entries) {
        final e = _entries[i].entry;
        // O texto de uma linha partida é só branco, alto como ela: vai com o
        // primeiro conteúdo dos átomos (abaixo).
        if (o.out.tallLine && e is TextLinesItem) continue;
        void add(List<_FlowUnit> to, double top, double bottom, int line) {
          if (!top.isFinite || !bottom.isFinite) return;
          to.add(
            _FlowUnit(o.dy + top, o.dy + math.max(top, bottom))
              ..parts.add((i, line)),
          );
        }

        switch (e) {
          case TextLinesItem():
            final m = o.out.paragraphs[e.paragraph];
            for (var l = e.firstLine; l < e.firstLine + e.lineCount; l++) {
              final info = m.lineAt(l);
              final top = e.dy + info.top;
              add(lines, top, top + info.height, l);
            }
          case ImageItem():
            add(others, e.rect.top, e.rect.bottom, 0);
          case _Embed():
            final (top, bottom) = _rangeOf(e);
            add(e.splittable ? others : lines, top, bottom, 0);
          default:
            break;
        }
      }
      final own = _joined(lines);
      _units
        ..addAll(own)
        ..addAll(others);
      for (final u in own.followedBy(others)) {
        final first = o.firstUnit;
        if (first == null || u.bottom < first.bottom) o.firstUnit = u;
      }
      if (own.isEmpty) own.addAll(others..sort(_byTop));
      o.units = own;
    }
    // Os de dentro vêm depois do que os contém.
    for (var i = _outs.length - 1; i > 0; i--) {
      final u = _outs[i].firstUnit;
      final parent = _outs[i].parent!;
      final first = parent.firstUnit;
      if (u != null && (first == null || u.bottom < first.bottom)) {
        parent.firstUnit = u;
      }
    }
    // Nada mensurável (alturas não finitas): as posições ainda saem.
    if (_units.isEmpty) _units.add(_FlowUnit(0, 0));
    final all = [..._units]..sort(_byTop);
    for (final o in _outs) {
      if (o.out.tallLine) {
        final u = o.firstUnit ?? all.first;
        for (final i in o.entries) {
          final e = _entries[i].entry;
          if (e is! TextLinesItem) continue;
          for (var l = e.firstLine; l < e.firstLine + e.lineCount; l++) {
            u.parts.add((i, l));
          }
        }
        for (var i = 0; i < o.out.positions.length; i++) {
          u.positions.add((o, i));
        }
        continue;
      }
      final units = o.units.isEmpty ? all : o.units;
      for (final i in o.entries) {
        final e = _entries[i].entry;
        if (e is! ListMarkerItem) continue;
        _at(units, o.dy + e.baseline - 2 * _epsilon).parts.add((i, 0));
      }
      final ps = o.out.positions;
      for (var i = 0; i < ps.length; i++) {
        final r = ps[i].rect;
        _at(units, o.dy + r.top + r.height / 2).positions.add((o, i));
      }
    }
  }

  /// As linhas de um fragmento com os trechos que ficam dentro delas
  /// (átomos, ruby, `vertical-align`) unidos: uma contém o centro da outra.
  /// Linhas que só se tocam ou se sobrepõem um pouco (margem negativa)
  /// ficam separadas.
  static List<_FlowUnit> _joined(List<_FlowUnit> lines) {
    lines.sort(_byTop);
    final out = <_FlowUnit>[];
    for (final u in lines) {
      final last = out.isEmpty ? null : out.last;
      if (last != null &&
          ((u.top + u.bottom) / 2 < last.bottom - _epsilon ||
              (last.top + last.bottom) / 2 > u.top + _epsilon)) {
        last
          ..bottom = math.max(last.bottom, u.bottom)
          ..parts.addAll(u.parts);
        continue;
      }
      // Os pés descem com os topos: as linhas de um item saem em ordem.
      if (last != null) u.bottom = math.max(u.bottom, last.bottom);
      out.add(u);
    }
    return out;
  }

  static int _byTop(_FlowUnit a, _FlowUnit b) => a.top.compareTo(b.top);

  /// A última de [units] (em ordem de topo) que começa até [y]; antes de
  /// todas, a primeira.
  static _FlowUnit _at(List<_FlowUnit> units, double y) =>
      units[math.max(0, _after(units, y + _epsilon) - 1)];

  /// Índice da primeira de [units] (em ordem de topo) que começa depois de
  /// [y].
  static int _after(List<_FlowUnit> units, double y) {
    var lo = 0;
    var hi = units.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (units[mid].top <= y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// As pontas de cada caixa decorada: a de cima vai com o primeiro
  /// conteúdo dentro dela (uma borda sozinha no pé da página não diz nada);
  /// a de baixo, com a borda de baixo. Uma caixa sem conteúdo que cabe na
  /// página é uma unidade só.
  void _readBoxes() {
    // Os topos do conteúdo, um por altura (colunas começam juntas, a menos do
    // último bit), com o pé mais alto dos que começam ali.
    final content = <_FlowUnit>[];
    for (final u in [..._units]..sort(_byTop)) {
      if (content.isNotEmpty && u.top <= content.last.top + _epsilon) {
        content.last.bottom = math.min(content.last.bottom, u.bottom);
      } else {
        content.add(_FlowUnit(u.top, u.bottom));
      }
    }
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      final e = entry.entry;
      if (e is! BoxDecorationItem) continue;
      final top = entry.of.dy + e.rect.top;
      final bottom = top + math.max(0.0, e.rect.height);
      if (!top.isFinite || !bottom.isFinite) continue;
      final next = _after(content, top - 2 * _epsilon);
      final first =
          next < content.length && content[next].top < bottom - _epsilon
          ? content[next]
          : null;
      if (first == null && !_tall(bottom - top)) {
        final u = _FlowUnit(top, bottom);
        _units.add(u);
        _boxes.add(_FlowBox(i, top, bottom, u, u));
        continue;
      }
      double edge(int side) =>
          math.min(math.min(e.sides[side].width, bottom - top), _pageHeight);
      final start = _FlowUnit(
        top,
        first != null && !_tall(first.bottom - top)
            ? math.max(first.bottom, top + edge(0))
            : top + edge(0),
      );
      final end = _FlowUnit(bottom - edge(2), bottom);
      _units
        ..add(start)
        ..add(end);
      _boxes.add(_FlowBox(i, top, bottom, start, end));
    }
  }

  /// Ordena as unidades pelo pé e monta [items].
  void _order() {
    for (var i = 0; i < _units.length; i++) {
      _units[i].id = i;
    }
    int byBottom(_FlowUnit a, _FlowUnit b) {
      final c = a.bottom.compareTo(b.bottom);
      return c != 0 ? c : a.id.compareTo(b.id);
    }

    final n = _units.length;
    final tops = Float64List(n + 1);
    void sort() {
      _units.sort(byBottom);
      tops[n] = double.infinity;
      for (var k = n - 1; k >= 0; k--) {
        tops[k] = math.min(_units[k].top, tops[k + 1]);
      }
    }

    sort();
    // Uma unidade mais alta que a página, sozinha na sua altura, é recortada
    // pelo fragmentador, que tira a sobra. Ao lado de outras, ocupa uma
    // página: a sobra dela não pode levar as outras junto.
    var changed = false;
    for (var k = 0; k < n; k++) {
      final u = _units[k];
      if (!_tall(u.bottom - u.top)) continue;
      if ((k == 0 || _units[k - 1].bottom <= u.top + _epsilon) &&
          tops[k + 1] >= u.bottom - _epsilon) {
        continue;
      }
      u.cut = true;
      changed = true;
    }
    if (changed) {
      clipped = true;
      for (final u in _units) {
        if (u.cut) u.bottom = u.top + _pageHeight;
      }
      sort();
    }
    for (var k = 0; k < n; k++) {
      _units[k].rank = k;
    }
    items = [for (var k = 0; k < n; k++) (tops[k], _units[k].bottom)];
    if (_regions.isNotEmpty) _placeRegions();
    _boxes.sort((a, b) => a.start.rank.compareTo(b.start.rank));
  }

  /// As regiões vão da página da primeira à da última unidade da tabela
  /// delas que mostra algo, em qualquer nível; não criam unidades. A de uma tabela sem
  /// nenhuma fica de fora.
  void _placeRegions() {
    final first = List<int>.filled(_outs.length, _units.length);
    final last = List<int>.filled(_outs.length, -1);
    void cover(int out, int from, int to) {
      if (from < first[out]) first[out] = from;
      if (to > last[out]) last[out] = to;
    }

    for (final u in _units) {
      for (final (i, _) in u.parts) {
        final _FlowEntry(:of, :entry) = _entries[i];
        // Uma célula vazia não mostra nada da tabela.
        if (entry is _Embed && FlowLayouter._blank(entry.fragment)) continue;
        cover(of.index, u.rank, u.rank);
      }
    }
    for (final b in _boxes) {
      cover(_entries[b.entry].of.index, b.start.rank, b.end.rank);
    }
    // Os de dentro vêm depois do que os contém.
    for (var i = _outs.length - 1; i > 0; i--) {
      cover(_outs[i].parent!.index, first[i], last[i]);
    }
    for (final i in _regions) {
      final _FlowEntry(:of, :entry) = _entries[i];
      if (last[of.index] < 0) continue;
      final r = (entry as TableRegionItem).rect;
      _boxes.add(
        _FlowBox(
          i,
          of.dy + r.top,
          of.dy + r.bottom,
          _units[first[of.index]],
          _units[last[of.index]],
        ),
      );
    }
  }

  /// O conteúdo de uma página: as unidades `[from, to)` e as caixas que
  /// começam, continuam ou terminam nela. [top] e [foot] são o topo e o pé
  /// da página nas coordenadas da célula. As chamadas seguem a ordem das
  /// páginas.
  _Out take(int from, int to, double top, double foot) {
    final shown = <int>[];
    void show(int i, int line) {
      final entry = _entries[i];
      if (!entry.shown) {
        entry
          ..shown = true
          ..first = line
          ..last = line;
        shown.add(i);
      } else {
        if (line < entry.first) entry.first = line;
        if (line > entry.last) entry.last = line;
      }
    }

    final out = _Out();
    final positions = <(_OpenOut, int)>[];
    for (var k = from; k < to; k++) {
      final u = _units[k];
      for (final (i, line) in u.parts) {
        show(i, line);
      }
      positions.addAll(u.positions);
    }
    // Na ordem do conteúdo, como sem a partição (a das unidades alterna as
    // colunas).
    positions.sort((a, b) {
      final c = a.$1.index.compareTo(b.$1.index);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    for (final (o, i) in positions) {
      final p = o.out.positions[i];
      out.positions.add(
        o.out.tallLine
            // Alto como a linha: só até o pé desta página, para o toque e a
            // seleção não o acharem nas outras.
            ? _clippedPosition(p, o.dx, o.dy, top, foot)
            : _movedPosition(p, o.dx, o.dy),
      );
    }
    while (_nextBox < _boxes.length && _boxes[_nextBox].start.rank < to) {
      _active.add(_boxes[_nextBox++]);
    }
    final keep = <_FlowBox>[];
    for (final b in _active) {
      final starts = b.start.rank >= from;
      final ends = b.end.rank < to;
      if (!ends) keep.add(b);
      final entry = _entries[b.entry];
      final partTop = starts ? b.top : top;
      final partBottom = ends ? b.bottom : foot;
      entry.part = switch (entry.entry) {
        final TableRegionItem region => FlowLayouter._regionBetween(
          region,
          partTop,
          partBottom,
          dx: entry.of.dx,
          dy: entry.of.dy,
        ),
        final box => _boxPart(
          box as BoxDecorationItem,
          entry.of.dx,
          partTop,
          partBottom,
          starts: starts,
          ends: ends,
        ),
      };
      if (entry.part != null) shown.add(b.entry);
    }
    _active = keep;
    shown.sort();
    for (final i in shown) {
      final entry = _entries[i];
      final o = entry.of;
      switch (entry.entry) {
        case final TextLinesItem e:
          out.entries.add(
            TextLinesItem(
              out.paragraph(
                o.out.paragraphs[e.paragraph],
                o.out.sources[e.paragraph],
              ),
              entry.first,
              entry.last - entry.first + 1,
              e.dx + o.dx,
              e.dy + o.dy,
            ),
          );
        case final _Embed e:
          out.entries.add(
            _Embed(
              e.fragment,
              e.dx + o.dx,
              e.dy + o.dy,
              height: e.height,
              solid: e.solid,
              continuation: e.continuation,
              owner: e.owner,
            ),
          );
        case BoxDecorationItem() || TableRegionItem():
          out.entries.add(entry.part);
        case final PaintItem e:
          out.entries.add(FlowLayouter._moved(e, o.dx, o.dy, 0));
        default:
          break;
      }
      entry
        ..shown = false
        ..part = null;
    }
    return out;
  }

  /// A parte de [box] entre [top] e [bottom], sem a borda do lado em que
  /// ela continua em outra página.
  static BoxDecorationItem? _boxPart(
    BoxDecorationItem box,
    double dx,
    double top,
    double bottom, {
    required bool starts,
    required bool ends,
  }) {
    if (!(starts && ends) && bottom - top <= _epsilon) return null;
    final part = BoxDecorationItem(
      LayoutRect(
        box.rect.left + dx,
        top,
        box.rect.width,
        math.max(0, bottom - top),
      ),
      box.hasBackground,
      starts && ends
          ? box.sides
          : List.unmodifiable([
              starts ? box.sides[0] : BorderSide.none,
              box.sides[1],
              ends ? box.sides[2] : BorderSide.none,
              box.sides[3],
            ]),
      box.radii,
      node: box.node,
      styleRef: box.styleRef,
    );
    if (!starts || _continued[box] == true) _continuation(part);
    return part;
  }

  /// O trecho [p] de uma linha partida ([_Out.tallLine]), deslocado de ([dx],
  /// [dy]) e recortado em `[top, foot]`.
  static PositionSpan _clippedPosition(
    PositionSpan p,
    double dx,
    double dy,
    double top,
    double foot,
  ) {
    final r = p.rect;
    final a = math.min(math.max(r.top + dy, top), foot);
    final b = math.max(a, math.min(r.bottom + dy, foot));
    return _withRect(p, LayoutRect(r.left + dx, a, r.width, b - a));
  }

  static PositionSpan _movedPosition(PositionSpan p, double dx, double dy) =>
      _withRect(p, p.rect.translate(dx, dy));

  static PositionSpan _withRect(PositionSpan p, LayoutRect rect) {
    return p is _LayoutSpan
        ? _LayoutSpan(rect, p.node, p.start, p.end, p.measured, p.textStart)
        : PositionSpan(
            rect,
            p.node,
            p.start,
            p.end,
            paragraph: p.paragraph,
            textStart: p.textStart,
            subtreeEnd: p.subtreeEnd,
          );
  }
}

/// Um fragmento aberto de um [_CellFlow], na posição dele na célula.
final class _OpenOut {
  _OpenOut(this.out, this.dx, this.dy, this.parent);

  final _Out out;
  final double dx;
  final double dy;
  final _OpenOut? parent;

  /// Tem texto, imagem ou embutido com algo dentro, em qualquer nível.
  bool hasContent = false;

  /// Está dentro de um `inline-block` aberto, ou é um.
  bool inBlock = false;
  int cursor = 0;

  /// Lugar na ordem de pintura dos fragmentos abertos.
  int index = 0;

  /// Índices das entradas dele em [_CellFlow._entries].
  final List<int> entries = [];

  /// A unidade de pé mais alto, dele ou de um aberto dentro dele: a primeira
  /// a sair.
  _FlowUnit? firstUnit;

  /// As unidades em que ficam as posições dele, em ordem de topo.
  List<_FlowUnit> units = const [];
}

/// Entrada de um [_OpenOut], com o que a página corrente mostra dela.
final class _FlowEntry {
  _FlowEntry(this.of, this.entry);

  final _OpenOut of;
  final Object entry;
  bool shown = false;
  int first = 0;
  int last = 0;
  PaintItem? part;
}

/// Unidade indivisível de um [_CellFlow] (coordenadas da célula).
final class _FlowUnit {
  _FlowUnit(this.top, this.bottom);

  final double top;
  double bottom;
  int id = 0;
  int rank = 0;

  /// Mais alta que a página e ao lado de outras: vale por uma página.
  bool cut = false;

  /// (entrada, linha dela).
  final List<(int, int)> parts = [];

  /// (fragmento, índice da posição nele).
  final List<(_OpenOut, int)> positions = [];
}

/// Caixa decorada ou região de tabela de um [_CellFlow]: vai da página de
/// [start] à de [end].
final class _FlowBox {
  _FlowBox(this.entry, this.top, this.bottom, this.start, this.end);

  final int entry;
  final double top;
  final double bottom;
  final _FlowUnit start;
  final _FlowUnit end;
}

/// Float ainda por pôr (adiado para a próxima página) e o que é preciso
/// para pô-lo.
final class _PendingFloat {
  _PendingFloat(
    this.box,
    this.fragment,
    this.floats,
    this.cl,
    this.cw, {
    required this.right,
    required this.clear,
    required this.minY,
  });

  /// Onde o float apareceu no fluxo (com as margens pendentes): ele nunca
  /// é posto acima disso.
  final double minY;
  final FloatBox box;
  final _Fragment fragment;
  final FloatContext floats;
  final double cl;
  final double cw;
  final bool right;
  final int clear;
}

/// Float posto no fluxo principal paginado (para os cortes de página).
final class _TrackedFloat {
  _TrackedFloat(
    this.floats,
    this.placed,
    this.out,
    this.dx,
    this.dy,
    this.node, {
    required this.pointBelow,
  });

  final FloatContext floats;
  final PlacedFloat placed;

  /// Quanto o fim para os cortes passa do fim da caixa: com um ponto
  /// (conteúdo de altura ~0) no fim dela, fica logo abaixo dele — o ponto
  /// no pé da página é o topo da seguinte (P1, [FlowLayouter._needsCut]).
  final double pointBelow;

  /// Fim do float para os cortes (acompanha a caixa, que sobe a cada
  /// corte que ela atravessa).
  double get bottom => placed.bottom + pointBelow;
  final _Out out;
  final double dx;

  /// Deslocamento vertical do fragmento na página corrente (sobe a cada
  /// corte que ele atravessa).
  double dy;
  final int node;
}

/// Área degenerada (não finita, ≤ 0 ou < 1) vira 1 (Revisão 3).
double _area(double v) => v.isFinite && v >= 1 ? v : 1;

double _atLeastOne(double v) => v.isFinite && v > 0 ? v : 1;

// Embutida: [FlowLayouter._edges] a chama 8 vezes por caixa, e fora dela o
// compilador pode passar [v] numa caixa alocada, conforme quem mais a chama.
@pragma('vm:prefer-inline')
double _nonNegative(double v) => v.isFinite && v > 0 ? v : 0;

int _lowerBound(Int32List list, int value) {
  var lo = 0;
  var hi = list.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (list[mid] < value) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// Margens, bordas e padding resolvidos de uma caixa.
final class _Edges {
  double mt = 0;
  double mr = 0;
  double mb = 0;
  double ml = 0;
  bool mlAuto = false;
  bool mrAuto = false;

  double bt = 0;
  double br = 0;
  double bb = 0;
  double bl = 0;
  double pt = 0;
  double pr = 0;
  double pb = 0;
  double pl = 0;

  /// Bordas e padding horizontais.
  double get h => bl + pl + pr + br;

  /// Bordas e padding verticais.
  double get v => bt + pt + pb + bb;
}

/// [PositionSpan] ainda fora de uma página, com o parágrafo medido em que o
/// trecho foi posto: [FlowLayouter._pagePositions] troca o parágrafo pelo
/// índice dele na página (`paragraph` aqui só diz que há parágrafo).
final class _LayoutSpan extends PositionSpan {
  _LayoutSpan(
    super.rect,
    super.node,
    super.start,
    super.end,
    this.measured,
    int textStart,
  ) : super(paragraph: 0, textStart: textStart);

  /// O parágrafo medido do trecho.
  final MeasuredParagraph measured;
}

/// Saída em construção de um contexto: entradas em ordem de pintura
/// ([PaintItem], [_Embed] ou `null` — lugar reservado de um fundo ainda
/// sem tamanho), parágrafos e posições, nas coordenadas do contexto.
final class _Out {
  final List<Object?> entries = [];
  final List<MeasuredParagraph> paragraphs = [];

  /// A ligação de cada parágrafo de [paragraphs] com o documento
  /// (paralela a ele; `null` = sem mapa, como a anotação de um ruby).
  final List<ParagraphSource?> sources = [];
  final List<PositionSpan> positions = [];

  /// Uma linha de célula só de `inline-block` altos e branco, posta à parte
  /// para ser partida ([_CellFlow], #133).
  bool tallLine = false;
  final Map<MeasuredParagraph, int> _index = Map.identity();

  int reserve() {
    entries.add(null);
    return entries.length - 1;
  }

  /// Índice de [m] em [paragraphs] (cada parágrafo entra uma vez, com a
  /// ligação [source] dele).
  int paragraph(MeasuredParagraph m, ParagraphSource? source) =>
      _index[m] ??= () {
        paragraphs.add(m);
        sources.add(source);
        return paragraphs.length - 1;
      }();

  /// Acrescenta as entradas e posições de [other], com os índices dos
  /// parágrafos refeitos.
  void addAll(_Out other) {
    for (final e in other.entries) {
      entries.add(
        e is TextLinesItem
            ? TextLinesItem(
                paragraph(
                  other.paragraphs[e.paragraph],
                  other.sources[e.paragraph],
                ),
                e.firstLine,
                e.lineCount,
                e.dx,
                e.dy,
              )
            : e,
      );
    }
    positions.addAll(other.positions);
  }
}

/// Fragmento embutido em ([dx], [dy]) no contexto que o contém, com
/// [height] px; num corte, vai para a página de [anchor] (o topo, salvo os
/// átomos em linha: o centro, dentro da linha).
final class _Embed {
  _Embed(
    this.fragment,
    this.dx,
    this.dy, {
    this.height = 0,
    double? anchor,
    this.solid = false,
    this.continuation = false,
    this.owner = -1,
    this.splitHeight = double.nan,
  }) : anchor = anchor ?? dy;

  /// Nó dono do contexto local embutido (float, átomo), para o
  /// `layout.contentLimited` de quando a página o traz para dentro dela.
  final int owner;

  final _Out fragment;
  final double dx;
  final double dy;
  final double height;

  /// Altura do conteúdo de um embutido que pode ser aberto nos itens de
  /// dentro quando a célula em que está é partida ([_CellFlow]): float,
  /// tabela aninhada, célula e legenda dela, linha só de `inline-block`
  /// altos e cada um deles (#133). NaN nos outros (os demais átomos em
  /// linha): sem anulável, que alocaria um `double` por embutido.
  final double splitHeight;

  /// Pode ser aberto ([splitHeight]).
  bool get splittable => !splitHeight.isNaN;
  final double anchor;

  /// Conteúdo mesmo que só tenha fundos e bordas (float): a página que o
  /// mostra nunca é descartada.
  final bool solid;

  /// Continuação de um float cortado (o conteúdo acima da página é o que
  /// já saiu na anterior): [FlowLayouter._pageShiftV] não a move.
  final bool continuation;
}

/// Ponto de corte oferecido no fluxo principal: o [BreakCandidate], o
/// início da página que ele abriria e se um float o atravessa.
final class _Candidate {
  _Candidate(this.c, this.start, {this.crossed = false});

  final BreakCandidate c;
  final DocumentPosition? start;
  final bool crossed;
}

/// Estado do achatamento iterativo de uma página.
final class _Flatten {
  _Flatten(this.out, this.dx, this.dy, this.base);

  final _Out out;
  final double dx;
  final double dy;
  final int base;
  int index = 0;

  /// A saída do fluxo principal (o nível de cima da página).
  bool root = false;

  /// O fragmento está ancorado nesta página (não é a repetição de um
  /// fragmento partido que já saiu acima).
  bool here = true;
}

/// Resultado de um contexto local: a caixa de borda [width] × [height]
/// (origem no canto dela), a linha de base (NaN = nenhuma) e as margens.
final class _Fragment {
  _Fragment(this.out, this.width, this.height, this.baseline, this.edges);

  final _Out out;
  final double width;
  final double height;
  final double baseline;
  final _Edges edges;
}

/// Contexto de formatação: o fluxo principal ([paged]) ou um local.
final class _Ctx {
  _Ctx(this.out, {this.paged = false});

  _Out out;
  final bool paged;

  /// Fim do último conteúdo posto (sem as margens pendentes).
  double y = 0;

  /// Margens pendentes: a maior positiva e a mais negativa.
  double strutPos = 0;
  double strutNeg = 0;

  /// Blocos abertos com o topo ainda pendente.
  int unresolved = 0;

  /// Marcadores de lista ainda não postos.
  int pendingMarkers = 0;

  /// Quantos de [pendingMarkers] são `inside`.
  int pendingInside = 0;

  /// Linha de base da última linha posta.
  double lastBaseline = double.nan;

  /// O conteúdo passou do teto de um contexto local ([FlowLayouter]
  /// `_reportPastCap`) e o resto não foi posto.
  bool truncated = false;

  /// Nó dono de um contexto local (célula, float, átomo, legenda).
  int owner = -1;

  /// Intervalo absoluto possível da origem do contexto na página: `x` em
  /// `[absMin, absMax]` (o fluxo principal: 0; um contexto local —
  /// célula, float, átomo, legenda — vai de onde a caixa dele pode ficar
  /// mais à esquerda até onde pode ficar mais à direita, com as margens
  /// dela e as de todos os ancestrais). Toda trava horizontal compõe as
  /// posições sobre ele ([FlowLayouter._intoSpan]; Task 21b, I2).
  double absMin = 0;
  double absMax = 0;

  /// Dentro de um átomo em linha (ou de algo dentro dele): a posição na
  /// página só se sabe ao embutir o átomo, que a ajusta pelo começo do
  /// conteúdo; uma linha não pode passar da borda direita da área (o
  /// `text-indent` negativo RTL não a estende).
  bool inAtom = false;

  /// Contexto de um float posto no fluxo principal: o teto local dele é
  /// relatado junto com o corte do float ([FlowLayouter._tryPlaceFloat]).
  bool rootFloat = false;

  /// Contexto de célula de tabela.
  bool isCell = false;

  /// Célula de uma tabela do fluxo principal, ou de uma tabela posta direto
  /// noutra célula dessas: mais alta que a página, é aberta ([_CellFlow]) e
  /// a linha só de `inline-block` altos dela é partida (#133).
  bool opens = false;

  /// O conteúdo aparece como um item só, recortado numa página (átomo em
  /// linha, ou tabela dentro de um). A tabela dentro de uma célula não, nem
  /// o `inline-block` de uma linha partida dela: são abertos ([_CellFlow]).
  bool atomic = false;

  /// `inline-block` de uma linha do fluxo principal: se a linha passa da
  /// página, ela é partida entre as linhas internas dele
  /// ([FlowLayouter._flowTallLine]), então o conteúdo não tem teto (tudo
  /// aparece), em vez do de uma página.
  bool flowAtom = false;
}

/// Larguras intrínsecas de uma subárvore medidas em unidades
/// ([FlowLayouter._startWarm]): a pós-ordem pendente, com uma caixa de
/// texto pronta para medir no topo.
final class _Warmup {
  _Warmup(LayoutBox root, {this.shrink = false}) : stack = [(root, false)];

  /// Mede as mínimas com as imagens encolhidas ([FlowLayouter._shrunkMin]),
  /// não as naturais.
  final bool shrink;

  /// (caixa, filhos já empilhados).
  final List<(LayoutBox, bool)> stack;

  /// Unidades UTF-16 que a próxima unidade mede.
  int nextChars = 0;

  bool get done => stack.isEmpty;
}

sealed class _Frame {
  _Frame(this.ctx);

  final _Ctx ctx;
}

final class _BlockFrame extends _Frame {
  _BlockFrame(
    super.ctx,
    this.box,
    this.style,
    this.e, {
    required this.left,
    required this.width,
    required this.contentLeft,
    required this.contentWidth,
    required this.bfc,
    required this.local,
    required this.minHeight,
    required this.floats,
    this.deliver,
  }) : children = box.children;

  /// Floats do contexto em que os filhos são postos (o próprio, se o bloco
  /// forma contexto; senão o do pai).
  final FloatContext floats;

  final BlockBox box;
  final ComputedStyle? style;
  final _Edges e;
  final List<LayoutBox> children;
  final double left;
  final double width;
  final double contentLeft;
  final double contentWidth;
  final bool bfc;

  /// Raiz de um contexto local (entrega um [_Fragment]).
  final bool local;
  final double minHeight;
  final void Function(_Fragment)? deliver;

  double top = double.nan;
  int child = 0;
  int slot = -1;
  bool suppressBackground = false;
  String? marker;
  bool markerInside = false;

  /// Já pôs conteúdo (uma unidade) no fluxo principal.
  bool hasContent = false;

  /// `break-inside: avoid` (fluxo principal paginado).
  bool avoidInside = false;

  /// `break-before: avoid` (fluxo principal paginado).
  bool avoidBefore = false;
}

final class _ParagraphFrame extends _Frame {
  _ParagraphFrame(super.ctx, this.box, this.block);

  InlineContentBox box;
  final _BlockFrame block;
  int state = 0;
  List<LayoutBox> toLayout = const [];
  int next = 0;
  final Map<LayoutBox, _Fragment> atomics = Map.identity();
  InlineParagraph? p;

  /// O texto de [p] com cada nota colada trocada por uma letra ([joinNotes]);
  /// `null` = ainda não pedido.
  String? unbroken;
  Int32List objects = Int32List(0);
  int resume = 0;

  /// Janela da próxima medição de um parágrafo maior que o pedaço, em
  /// caracteres (`null`: o pedaço inteiro). Um corte interno (linha refeita)
  /// encerra a unidade e joga fora o resto da janela: com um corte por linha,
  /// medir sempre o pedaço custaria o pedaço por linha.
  int? window;
  _Out? indexOut;
  final Map<MeasuredParagraph, int> index = Map.identity();

  /// Linhas já pintadas (para `orphans`/`widows`).
  int lineIndex = 0;

  /// Quanto o conteúdo dos átomos da próxima linha sobe acima dela, quando
  /// ela tem de descer para ele não começar acima do topo da página
  /// ([FlowLayouter._lineRise]); 0 nos outros casos.
  double rise = 0;

  /// Com limite de subida ([FlowLayouter.riseLimit]), onde esse conteúdo
  /// passa a começar; NaN sem linha à espera.
  double ceiling = double.nan;
  int orphans = 2;
  int widows = 2;

  /// Candidato antes da primeira linha (calculado uma vez).
  _Candidate? first;

  /// Quantas vezes cada imagem em linha foi reduzida (Carry T8).
  final Map<ImageBox, int> shrunk = Map.identity();

  /// O parágrafo é do fluxo principal paginado ou de uma célula que se abre
  /// ([_Ctx.opens]) e só tem átomos e branco: a linha que passar da página
  /// pode ser partida ([FlowLayouter._flowTallLine], [_CellFlow]), então os
  /// `inline-block` dele não têm o teto de uma página (calculado uma vez, no
  /// primeiro).
  bool? flowAtoms;
}

/// Tabela do fluxo principal sendo partida entre páginas: uma página (um
/// fragmento do [TableFragmenter]) por unidade.
final class _SplitFrame extends _Frame {
  _SplitFrame(
    super.ctx,
    this.table,
    this.g,
    this.fr,
    this.paint,
    this.items,
    this.left,
    this.y,
    this.done,
  );

  final _TableFrame table;
  final TableGeometry g;
  final TableFragmenter fr;
  final _TablePaint paint;
  final List<List<(double, double)>?> items;
  final double left;

  /// Fim do que já foi posto (no fluxo).
  double y;
  int guard = 0;
  final void Function(double y) done;
}

final class _TableFrame extends _Frame {
  _TableFrame(
    super.ctx,
    this.table,
    this.e,
    this.cl,
    this.cw, {
    this.deliver,
    this.floats,
  });

  final TableBox table;
  final _Edges e;
  final double cl;
  final double cw;

  /// Floats do contexto (tabela de bloco).
  final FloatContext? floats;

  /// Tabela em linha: entrega o fragmento em vez de pô-lo no fluxo.
  final void Function(_Fragment)? deliver;
  TableLayouter? t;
  int phase = 0;
  int cell = 0;
  List<_Fragment?> cells = const [];
  _Fragment? caption;
}
