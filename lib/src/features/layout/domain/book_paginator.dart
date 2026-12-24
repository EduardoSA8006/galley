/// Paginador por livro (spec §8.1, §8.6, §8.10, §8.12 itens 4, 5 e 6):
/// puxa os capítulos de um provedor assíncrono, faz o layout em passos
/// retomáveis dentro de um orçamento, mantém o índice de páginas do livro,
/// converte posição ↔ página, monta os três modos de leitura, guarda as
/// páginas perto da atual ([MemoryWindow]) e o layout de cada capítulo por
/// configuração ([ChapterCache]) e repagina mantendo a posição de leitura.
/// Total e progresso para exibir somam a estimativa dos capítulos ainda
/// não paginados (§8.7, `estimate.dart`).
/// O worker em isolate e o agendamento por quadro são do SP6; aqui, as
/// operações fatiadas pelo orçamento (`step`, `reconfigure` sem medir,
/// `preparePage`) e as páginas retidas (`retain`).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_cache.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/estimate.dart'
    show kDefaultEmPerChar;
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart'
    show SourceMap;
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/layout/domain/memory_window.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/strip_cutter.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart'
    show StableHasher;
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart'
    show FontFaceRule, PageMargins;
import 'package:meta/meta.dart';

/// O que o provedor entrega de um item do spine: o documento (SP3) e o
/// estilo (SP4) e, se já vieram prontos (o worker manda), as caixas, o
/// resumo e a paleta.
final class ChapterInput {
  /// Cria a entrada. Com [boxes] e [summary] prontos, o paginador não
  /// monta a árvore de caixas nem calcula o hash do estilo no isolate
  /// raiz; sem eles, calcula (como antes).
  const ChapterInput({
    required this.document,
    required this.styled,
    this.boxes,
    this.summary,
    this.colors,
    this.styleEpoch = 0,
  });

  /// O documento.
  final ParsedDocument document;

  /// O estilo calculado.
  final StyledDocument styled;

  /// A árvore de caixas de [styled], se já montada.
  final BoxTree? boxes;

  /// O resumo de [styled], se já calculado.
  final ChapterSummary? summary;

  /// A paleta de [styled] (vai junto: sem segunda ida ao worker). O
  /// paginador só a carrega; não a usa.
  final ChapterColors? colors;

  /// Identifica este [styled]; é copiada para `PageContent.styleEpoch` de
  /// toda página posta com ele.
  final int styleEpoch;
}

/// O que se sabe de um capítulo sem refazer o layout: o hash do estilo que
/// afeta o layout, o número de nós, o `@page` e o tamanho da fonte da raiz.
final class ChapterSummary {
  /// Cria o resumo.
  const ChapterSummary({
    required this.styleHash,
    required this.nodeCount,
    required this.pageMargins,
    required this.rootFontSize,
  });

  /// Calcula o resumo de [input].
  factory ChapterSummary.of(ChapterInput input) => ChapterSummary(
    styleHash: layoutStyleHash(input.styled),
    nodeCount: input.document.tree.nodeCount,
    pageMargins: input.styled.pageMargins,
    rootFontSize: _rootFontSizeOf(input),
  );

  /// Hash do estilo que afeta o layout.
  final int styleHash;

  /// Número de nós da árvore do documento.
  final int nodeCount;

  /// Margens do `@page`, se há.
  final PageMargins? pageMargins;

  /// Tamanho da fonte do elemento raiz (px).
  final double rootFontSize;
}

/// Entrega o resumo do capítulo [spineIndex].
typedef ChapterSummaryProvider = Future<ChapterSummary> Function(
  int spineIndex,
);

/// Tamanho da fonte do elemento raiz de [input] (16 sem ele).
double _rootFontSizeOf(ChapterInput input) {
  final tree = input.document.tree;
  final styles = input.styled.elementStyles;
  for (var c = tree.firstChildOf(0); c != -1; c = tree.nextSiblingOf(c)) {
    if (tree.kindOf(c) != NodeKind.element) continue;
    if (c >= styles.length) return 16;
    final i = styles[c];
    if (i < 0 || i >= input.styled.styles.length) return 16;
    final v = input.styled.styles[i][PropertyId.fontSize];
    return v is CssLength && v.px.isFinite && v.px > 0 ? v.px : 16;
  }
  return 16;
}

/// Entrega o capítulo [spineIndex]; uma `GalleyException` quer dizer que
/// ele não pode ser lido (o capítulo fica com 1 página sintética, a do
/// aviso: [PageContent.unavailableSpine]).
typedef ChapterProvider = Future<ChapterInput> Function(int spineIndex);

/// Resultado de um [BookPaginator.step].
enum LayoutStep {
  /// Avançou; as páginas em volta do alvo ainda não estão prontas.
  progressed,

  /// A página do alvo, duas à frente e uma atrás estão no índice.
  targetReady,

  /// O livro inteiro está paginado.
  complete,
}

/// Páginas à frente da página do alvo que o passo prioriza.
const int kPriorityPagesAhead = 2;

/// Páginas atrás da página do alvo que o passo prioriza.
const int kPriorityPagesBehind = 1;

/// Custo inicial previsto por unidade UTF-16 medida, em µs (antes da
/// primeira medição observada).
const double kInitialMicrosPerChar = 1;

/// Fração do orçamento que [BookPaginator.step] e
/// [BookPaginator.preparePage] usam: param quando a previsão da próxima
/// unidade passa dela (folga para o erro da previsão e o ruído do relógio).
///
/// Pior caso por fatia: até 0,9 × orçamento mais uma unidade — a primeira
/// unidade que mede texto sempre roda, e a previsão erra. Uma unidade mede
/// até `chunkChars` caracteres (`clamp(orçamento / 2 ÷ µs por caractere,
/// 200, 6000)`), mas `widows`/`orphans` podem fazê-la medir de novo o
/// trecho (até ~o dobro); uma unidade mais cara que o orçamento conta em
/// `budgetOverruns`. Fora da conta (e do relógio do passo): pedir o
/// capítulo ao provedor, fontes, árvore de caixas e tamanhos das imagens
/// (`_prepare`/`_ensureResources`) e montar o layout (`_makeFlow`).
const double kBudgetSafetyFraction = 0.9;

/// Menor pedaço de parágrafo do paginador (unidades UTF-16).
const int kMinChunkChars = 200;

/// Maior pedaço de parágrafo do paginador (unidades UTF-16).
const int kMaxChunkChars = 6000;

/// Tamanho da fonte do layout simples (erro interno).
const double kSimpleLayoutFontSize = 16;

/// Na rolagem, um capítulo com até tantos parágrafos fica inteiro posto
/// enquanto é o atual (Ruling T13); acima disso, só as faixas da janela
/// ficam e as outras são refeitas do início do capítulo (pendência:
/// fluxo retomável no meio do capítulo).
const int kScrollHoldMaxParagraphs = 2000;

/// Capítulos pedidos na repaginação (antes do de `keep`, fora do cache)
/// guardados para o layout não os pedir de novo.
const int _kPrefetchedChapters = 4;

/// Quedas do worker por fontes ou imagens, no livro, a partir das quais o
/// pedido perdido não é repetido.
const int _kMaxRetryDeaths = 3;

/// Quedas do worker por fontes ou imagens, no livro, a partir das quais
/// nenhuma fonte ou imagem nova é pedida: o orçamento da sessão
/// (`kSessionDeathBudget`); a queda seguinte encerraria o leitor.
const int _kMaxResourceDeaths = 4;

/// Folga da previsão de uma unidade que não mede texto: granularidade do
/// relógio, para ruído de 1–2 µs não contar como estouro.
const double _clockSlackMicros = 2;

/// Paginador de um livro.
///
/// Prioridade de [step] (§8.6): o capítulo do alvo até a página dele, mais
/// [kPriorityPagesAhead] páginas à frente (atravessando capítulos) e
/// [kPriorityPagesBehind] atrás (a última do capítulo anterior com
/// páginas, se a do alvo abre o capítulo); depois, o resto do livro em
/// ordem do spine. Cada capítulo começa em página nova.
///
/// Orçamento (§8.12.4): carregar um capítulo (provedor, árvore de caixas,
/// tamanhos das imagens, fontes) fica **fora** dele; o trabalho síncrono
/// anda por unidades do `FlowLayouter` (bloco, pedaço de parágrafo, fase de
/// tabela), olhando o relógio entre elas e prevendo a próxima por
/// `caracteres × µs/caractere observado` (média móvel). O passo faz sempre
/// ao menos uma unidade que mede texto — se ela passa do orçamento,
/// [budgetOverruns] conta. Os pedaços de parágrafo têm
/// `clamp(orçamento / 2 ÷ µs por caractere, 200, 6000)` caracteres.
///
/// Modos (§8.1): [ReadingMode.singlePage] e [ReadingMode.spread] paginam
/// igual (no lado a lado a página tem meia tela; [spreadOf] dá os pares,
/// com a página par à direita em `rtl`). [ReadingMode.scroll] (§8.12.5):
/// o capítulo é posto com altura infinita — nenhuma regra de fragmentação,
/// quebra forçada vira espaço de 2em da fonte da raiz (F-24), floats
/// nunca adiados — e a faixa contínua
/// (margem de cima, conteúdo, margem de baixo e, exceto no último
/// capítulo, [kScrollChapterGap]) é cortada em "páginas" da altura da tela,
/// alinhadas ao início de cada capítulo (os capítulos são paginados fora de
/// ordem e guardados no cache um a um, então a faixa não atravessa
/// capítulos; a última faixa de cada capítulo é mais baixa). As bordas são
/// invisíveis: um item que cruza a borda está nas duas faixas, cada uma em
/// coordenadas próprias (topo da faixa = 0) e recortada pelo `clip`
/// (`(margem esquerda, 0, largura do conteúdo, altura da faixa)`). Ruling
/// T13: o capítulo atual (até [kScrollHoldMaxParagraphs] parágrafos) fica
/// inteiro posto na [memory] — as faixas são fatias dele, sem layout por
/// faixa — e os de fora de `atual ± 1` são descartados.
///
/// Capítulo que não dá para ler (Revisão 5): provedor que lança
/// `GalleyException` → `layout.chapterUnavailable` e 1 página sintética
/// ([PageContent.unavailableSpine], sem itens nem posições; na rolagem, 1
/// faixa da altura da tela), onde cai toda posição do capítulo; fontes ou
/// imagens que não chegam, nem na repetição → o capítulo segue com o texto
/// (fonte reserva e `layout.fontUnusable`; `alt` e `layout.imageUnreadable`),
/// e com o livro fechado ou na falha fatal, `layout.chapterUnavailable` e 0
/// páginas; outra exceção do provedor → `layout.internalError` e 0
/// páginas; exceção inesperada no layout → `layout.internalError` e o capítulo é refeito
/// pelo layout simples (cada nó de texto não vazio vira um parágrafo de
/// 16 px `serif` sem estilo; se ele também falhar, 0 páginas); sem
/// conteúdo visível → 0 páginas. A posição num capítulo sem páginas vai
/// para a primeira página seguinte (sem nenhuma, a última).
///
/// Memória (§8.6, §8.12.6): árvore e estilo só dos capítulos da janela do
/// alvo (e do capítulo em andamento); `PageContent` só das páginas da
/// [memory] (`[atual − 1, atual + 2]`; no lado a lado, `atual − 2`). [page]
/// de uma página fora dela refaz o layout do capítulo do início até ela
/// (pedindo o capítulo de novo ao provedor, se descarregado) e devolve as
/// mesmas páginas do índice; as páginas antes dela ficam na reserva da
/// [memory] (ler para trás não refaz a cada virada). [preparePage] faz o
/// mesmo em fatias do orçamento (SP6 §8.14.4). [retain] prende uma página
/// para quem a pinta: os parágrafos dela não são descartados enquanto
/// presa.
///
/// Cache e repaginação (§8.6): ao terminar, cada capítulo guarda as páginas
/// dele no [ChapterCache] sob a [ChapterLayoutKey] (estilo que afeta o
/// layout, tamanho, modo, margens efetivas — F-09); [reconfigure] troca a
/// configuração e/ou o provedor (estilos novos) e mira na posição mantida
/// sem medir — a página sai pelos [step] seguintes. Um capítulo cuja chave
/// já está no cache não é medido de novo; trocar só o tema (mesmo
/// `layoutStyleHash`) dá as mesmas páginas e só as da janela são refeitas;
/// [recolor] (caminho "só cor", SP6 §8.14.5) nem essas refaz.
final class BookPaginator {
  /// Paginador de [chapterCount] capítulos vindos de [provider].
  ///
  /// [imageSizes] lê as dimensões das imagens por [resources] (a camada de
  /// dados injeta `resolveImageSizes`); [resources] deve desofuscar fontes
  /// (adaptador sobre `EpubBook.resource`, nunca o zip cru) — o mesmo
  /// usado por [fonts]. [hyphenators] dá os padrões por idioma (sem ele,
  /// `hyphens: auto` vale como `manual`, com `layout.hyphenationUnavailable`
  /// uma vez por idioma). [bookLanguage] (`dc:language`) é o idioma de
  /// reserva da hifenização. Sem [clock], um cronômetro real. Com
  /// [summaries] (resumos dos capítulos pelo mesmo estilo do [provider]),
  /// [reconfigure] com provedor novo pede resumos, não capítulos, para
  /// achar no cache os capítulos antes do da posição mantida.
  BookPaginator({
    required this.chapterCount,
    required this._provider,
    required this._measurer,
    required this._config,
    required this._resources,
    required this._imageSizes,
    this.direction = PageProgressionDirection.unspecified,
    this.bookLanguage,
    DiagnosticSink? sink,
    LayoutClock? clock,
    this._fonts,
    HyphenatorLookup? hyphenators,
    this._summaries,
    this.holdsWhole = false,
  }) : _sink = sink ?? const NullDiagnosticSink(),
       _clock = clock ?? StopwatchClock(),
       _hyphenation = HyphenationContext(hyphenators ?? _noHyphenator),
       index = PageIndex(chapterCount),
       _internalErrors = List.filled(math.max(0, chapterCount), false),
       _simple = List.filled(math.max(0, chapterCount), false),
       _failed = List.filled(math.max(0, chapterCount), false),
       _margins = List.filled(math.max(0, chapterCount), null),
       _known = List.filled(math.max(0, chapterCount), null),
       _caches = List.generate(
         math.max(0, chapterCount),
         (_) => ChapterCache(),
       );

  /// Quantidade de itens do spine.
  final int chapterCount;

  /// Na rolagem, o capítulo fica inteiro preso mesmo acima de
  /// [kScrollHoldMaxParagraphs]: para quem vai prender todas as faixas (um
  /// fragmento). Sem isso, pedi-las uma a uma refaz o capítulo a cada
  /// [kScrollHoldMaxParagraphs] parágrafos, e o trabalho cresce com o
  /// quadrado do tamanho.
  final bool holdsWhole;

  /// Um capítulo de [paragraphs] parágrafos fica preso inteiro na rolagem.
  bool _holds(int paragraphs) =>
      holdsWhole || paragraphs <= kScrollHoldMaxParagraphs;

  /// Rolagem: corta o capítulo só no fim, com o mesmo limite de subida: a
  /// referência dos testes para as faixas em partes.
  @visibleForTesting
  bool debugCutOnce = false;

  /// Chamado antes de cada corte, dentro da guarda de erros do layout: os
  /// testes lançam daqui.
  @visibleForTesting
  void Function()? debugOnCut;

  /// Rolagem: o layout do capítulo lançou depois de publicar faixas, e elas
  /// saíram do índice; o layout simples as repõe logo depois, na mesma
  /// operação. No máximo uma vez por capítulo e configuração. Chamado no meio
  /// dela: quem ouve não espera nenhum pedido ao paginador.
  void Function(int spine)? onPublishedReset;

  /// Rolagem: as faixas de um capítulo entram no índice e na [memory]
  /// conforme ficam prontas, não todas no fim dele ([partialScrollOf]). O
  /// conteúdo com margem negativa sobe no máximo uma tela acima do ponto mais
  /// baixo já posto ([FlowLayouter.riseLimit]).
  bool get publishesInParts => _scroll && !debugCutOnce;

  /// Direção de progressão das páginas (ordem do lado a lado).
  final PageProgressionDirection direction;

  /// Idioma do livro (`dc:language`).
  final String? bookLanguage;

  /// Índice de páginas do livro.
  final PageIndex index;

  /// Janela de memória: as páginas guardadas em volta da atual.
  late final MemoryWindow memory = MemoryWindow(index, pageOf)
    ..pagesBehind = _pagesBehind(_config);

  /// Páginas atrás da atual na [memory]: a vista anterior inteira no lado a
  /// lado.
  static int _pagesBehind(LayoutConfig c) => c.mode == ReadingMode.spread
      ? kSpreadWindowPagesBehind
      : kWindowPagesBehind;

  /// Quantas vezes o paginador montou a árvore de caixas (entrada sem
  /// `boxes`); só para teste.
  @visibleForTesting
  static int debugBoxTreeBuilds = 0;

  /// Quantas vezes o paginador calculou o resumo (entrada sem `summary`);
  /// só para teste.
  @visibleForTesting
  static int debugSummaryBuilds = 0;

  LayoutConfig _config;
  ChapterProvider _provider;
  ChapterSummaryProvider? _summaries;
  final TextMeasurer _measurer;
  final ResourceBytes _resources;
  final ImageSizeResolver _imageSizes;
  final DiagnosticSink _sink;
  final LayoutClock _clock;
  final FontRegistry? _fonts;
  final HyphenationContext _hyphenation;
  final List<bool> _internalErrors;

  /// As páginas do índice do capítulo vieram do layout simples.
  final List<bool> _simple;

  /// O layout do capítulo lançou nesta configuração: ele fica no layout
  /// simples até o próximo [reconfigure], também se sair da memória e voltar.
  final List<bool> _failed;

  /// Tamanho de cada imagem já resolvida, por caminho (`null`: ilegível).
  /// Refazer uma página usa os do índice, sem pedir de novo. O livro não
  /// muda: um [reconfigure] só esquece as ilegíveis, que são pedidas de
  /// novo.
  final Map<String, ImageSize?> _sizes = {};

  /// Fontes (`FontRegistry.faceKey`) e imagens (caminho) que não chegaram.
  /// Nenhum capítulo as pede de novo: com `false`, até o próximo
  /// [reconfigure], que refaz o índice (uma fonte que chegasse antes
  /// mudaria a medida das páginas já numeradas); com `true` (perdida numa
  /// queda do worker, ou depois do teto de [_deaths]), neste livro.
  final Map<String, bool> _lost = {};

  /// Quedas do worker em pedidos de fontes e imagens deste livro. Cada uma
  /// gasta o orçamento da sessão (`kSessionDeathBudget`, 4): com
  /// [_kMaxRetryDeaths] o pedido perdido não é mais repetido, e com
  /// [_kMaxResourceDeaths] nada novo é pedido. Assim as fontes e imagens
  /// sozinhas nunca encerram o leitor. Não zera no [reconfigure].
  int _deaths = 0;
  final List<PageInsets?> _margins;
  final List<ChapterSummary?> _known;
  final List<ChapterCache> _caches;

  /// Capítulos com estado em memória (carregados, em andamento ou sendo
  /// refeitos).
  final Map<int, _Chapter> _chapters = {};

  /// Capítulos pedidos por [reconfigure] e ainda não paginados.
  final Map<int, _Chapter> _prefetched = {};

  /// Diagnósticos já reportados, por (capítulo, código, mensagem, local):
  /// um novo layout do capítulo (outra configuração) não repete os
  /// idênticos, mas reporta os novos (ex.: `layout.oversizedContent` de um
  /// bloco que deixou de caber). Zera quando o provedor muda.
  final Set<(int, String, String, String?)> _reported = {};

  DocumentPosition _target = const DocumentPosition(0, 0, 0);
  double _microsPerChar = kInitialMicrosPerChar;
  double _microsPerUnit = 0;
  int _budgetOverruns = 0;
  int _recolorMismatches = 0;

  /// Capítulos com resumo (e talvez páginas no índice ou no cache) do
  /// provedor anterior a um [recolor], ainda não conferidos com o atual:
  /// o primeiro pedido de cada um ao provedor confere a chave de layout.
  final Set<int> _unverified = {};
  Future<void> _tail = Future.value();
  List<int>? _estimates;

  /// Área de conteúdo (px²) da configuração em que [_estimates] foi feita.
  double _estimateArea = 0;

  /// Conta os [reconfigure]: um [preparePage] pedido antes de um deles
  /// devolve `null` (vale o último pedido).
  int _generation = 0;

  /// Os [reconfigure] que já começaram a rodar: diferente de
  /// [_generation], há um à espera, e o que a operação atual põe será
  /// descartado.
  int _applied = 0;

  /// Capítulo da página do último [preparePage] ainda não pronta: o
  /// refazer dele não é largado por [step] (senão, passos entre as fatias
  /// o recomeçariam sempre). Só um; sai quando a página fica pronta, com
  /// outro pedido ou no [reconfigure].
  int? _preparing;

  /// Os capítulos de [keepChapters].
  Set<int> _kept = const {};

  /// A página sintética dos capítulos que o provedor não entregou, na
  /// configuração atual. Fica fora da [memory] e do [ChapterCache]: não
  /// tem parágrafos a descartar, não é layout do capítulo (não vale noutra
  /// configuração) nem estado dele a conferir num [recolor].
  final Map<int, PageContent> _unavailable = {};

  static Hyphenator? _noHyphenator(String _) => null;

  /// Configuração de layout atual (muda por [reconfigure]).
  LayoutConfig get config => _config;

  /// O livro inteiro está paginado.
  bool get complete => index.allComplete;

  /// Passos que passaram do orçamento (a unidade mínima não coube).
  int get budgetOverruns => _budgetOverruns;

  /// Custo observado por unidade UTF-16 medida (média móvel), em µs.
  double get microsPerChar => _microsPerChar;

  bool get _scroll => _config.mode == ReadingMode.scroll;

  /// O layout do capítulo [spine] teve erro interno (F-23): caiu no layout
  /// simples ou ficou com 0 páginas.
  bool hadInternalError(int spine) => _internalErrors[spine];

  /// Margens efetivas do capítulo [spine] (F-09: as do app combinadas com
  /// o `@page` dele), depois de carregado; parte da chave de cache.
  PageInsets? marginsOf(int spine) => _margins[spine];

  /// As duas páginas da vista lado a lado que contém [page], pares **por
  /// capítulo** (cada capítulo abre numa vista nova): a página local par
  /// abre a vista e a seguinte, do mesmo capítulo, a fecha; capítulo com
  /// número ímpar de páginas termina com o outro lado `null`. Em `ltr`/sem
  /// direção a que abre fica à esquerda; em `rtl`, à direita. O par de uma
  /// página nunca muda (se a que fecha ainda não existe no índice, é `null`
  /// até existir).
  Spread spreadOf(int page) {
    final total = index.length;
    if (page < 0 || page >= total) {
      throw RangeError.range(page, 0, total - 1, 'page');
    }
    final spine = index.spineOf(page);
    final first = index.firstPageOfChapter(spine);
    final local = page - first;
    final open = first + local - local % 2;
    final close = (open - first) + 1 < index.pageCountOf(spine)
        ? open + 1
        : null;
    return direction == PageProgressionDirection.rtl
        ? Spread(left: close, right: open)
        : Spread(left: open, right: close);
  }

  /// Número de nós do documento do capítulo [spine], depois de carregado
  /// (`null` antes).
  int? nodeCountOf(int spine) => _known[spine]?.nodeCount;

  /// A árvore do documento do capítulo [spine], enquanto ele está
  /// carregado (`null` antes, ou depois de sair da memória).
  DocumentTree? treeOf(int spine) =>
      (_chapters[spine] ?? _prefetched[spine])?.input.document.tree;

  /// O estilo calculado do capítulo [spine], enquanto ele está carregado
  /// (`null` antes, ou depois de sair da memória).
  StyledDocument? styledOf(int spine) =>
      (_chapters[spine] ?? _prefetched[spine])?.input.styled;

  /// As dimensões da imagem em [path], já lidas para o layout (`null` se
  /// ainda não foram pedidas ou se ela é ilegível).
  ImageSize? imageSizeOf(String path) => _sizes[path];

  /// Rolagem: altura exata da faixa do capítulo [spine] (margens e
  /// [kScrollChapterGap] incluídos); `null` antes de o capítulo completar
  /// (ou fora da rolagem); 0 sem páginas.
  double? scrollExtentOf(int spine) {
    if (!_scroll || !index.isComplete(spine)) return null;
    if (index.pageCountOf(spine) == 0) return 0;
    return index.scrollExtentOf(spine);
  }

  /// Rolagem em partes ([publishesInParts]): as faixas já prontas do
  /// capítulo [spine], ainda em montagem, e a altura somada delas; `null` se
  /// nenhuma, ou com o capítulo completo ([scrollExtentOf]). O capítulo tem
  /// ainda pelo menos uma tela depois delas.
  ({int strips, double extent})? partialScrollOf(int spine) {
    if (!_scroll || index.isComplete(spine)) return null;
    final n = index.pageCountOf(spine);
    return n == 0 ? null : (strips: n, extent: n * _config.pageHeight);
  }

  /// Rolagem: altura da faixa [page] (a da tela, exceto a última do
  /// capítulo, que leva o resto).
  double scrollStripHeightOf(int page) {
    final spine = index.spineOf(page);
    final local = page - index.firstPageOfChapter(spine);
    final h = _config.pageHeight;
    if (!index.isComplete(spine)) return h;
    return math.max(1.0, math.min(h, index.scrollExtentOf(spine) - local * h));
  }

  /// Número (base 0) de [page] para exibir: as páginas dos capítulos
  /// anteriores (a conta de [estimatedTotalPages]) mais a página local.
  int estimatedPageNumberOf(int page) {
    final spine = index.spineOf(page);
    var before = 0;
    for (var c = 0; c < spine; c++) {
      before += _pagesFor(c);
    }
    return before + (page - index.firstPageOfChapter(spine));
  }

  /// Avança a paginação em direção a [target] gastando até [budgetMicros]
  /// µs de trabalho síncrono (meta, não limite: ao menos uma unidade). A
  /// janela de memória passa a se centrar em [target].
  ///
  /// Para quando o orçamento acaba ou quando as páginas em volta do alvo
  /// ficam prontas neste passo; com elas já prontas no início, adianta o
  /// resto do livro. Nunca lança exceção que não seja `GalleyException`.
  ///
  /// Contrato do agendador (SP6 §8.14.4): chamar [step] até `targetReady`
  /// (ou `complete`); aí, se [pageIfReady] da página do alvo é `null` — o
  /// capítulo dela voltou do cache ou terminou fora da janela, e o passo
  /// não cria `PageContent` de capítulo já paginado —, chamar
  /// [preparePage] até não ser `null`; e [retain] assim que a página
  /// chegar (a página pedida fica solta, e o próximo foco de um [step] a
  /// descarta).
  Future<LayoutStep> step({
    required DocumentPosition target,
    int budgetMicros = 4000,
  }) => _serial(() {
    memory.focusPosition(target);
    return _step(target, budgetMicros);
  });

  /// Mira em [target] como o começo de [step] — a janela de memória se
  /// centra nele, o alvo muda e os capítulos fora da janela nova são
  /// liberados —, sem nenhuma unidade de layout. Completa com `true` se as
  /// páginas em volta do alvo já estão prontas (o agendador não precisa de
  /// [step]); com `false`, falta paginar a janela.
  Future<bool> retarget(DocumentPosition target) => _serial(() async {
    memory.focusPosition(target);
    _target = target;
    if (chapterCount <= 0) return true;
    final window = _window();
    _release(window.chapters, {?window.job, ?_firstIncomplete(), ?_preparing});
    return window.job == null;
  });

  /// Avança o capítulo [spine] (carregando-o se preciso) gastando até
  /// [budgetMicros] µs de trabalho síncrono (meta, não limite: ao menos
  /// uma unidade), sem mudar o alvo nem a janela de memória. `complete`
  /// quando o capítulo está completo, `progressed` antes.
  ///
  /// Fora da janela do alvo, o progresso só sobrevive ao próximo [step]
  /// ou [retarget] se o capítulo estiver em [keepChapters].
  ///
  /// Pedido antes de um [reconfigure] (a operação roda depois dele, em
  /// série): `progressed` sem trabalho — o capítulo é da configuração velha
  /// (vale o último pedido, como em [preparePage]).
  Future<LayoutStep> stepChapter(int spine, {int budgetMicros = 4000}) {
    final generation = _generation;
    return _serial(() async {
      if (generation != _generation) return LayoutStep.progressed;
      if (spine < 0 || spine >= chapterCount) {
        throw RangeError.range(spine, 0, chapterCount - 1, 'spine');
      }
      final budget = math.max(1, budgetMicros);
      final run = _Run(budget);
      while (!index.isComplete(spine)) {
        final ch = _chapters[spine];
        if (ch == null || !index.isStarted(spine)) {
          await _load(spine);
          continue;
        }
        if (_runUnits(ch, run, null)) break;
      }
      if (run.spent > budget) _budgetOverruns++;
      return index.isComplete(spine)
          ? LayoutStep.complete
          : LayoutStep.progressed;
    });
  }

  /// Os capítulos que a liberação de [step] e [retarget] mantém além da
  /// janela do alvo (o progresso deles não é descartado). Vazio solta.
  ///
  /// O paginador não limita o tamanho do conjunto: o limite é do chamador
  /// (o agendador passa os capítulos pedidos pela vista, no máximo
  /// `kMaxChapterDemands` = 2). Na rolagem, cada capítulo guardado e
  /// incompleto segura todos os parágrafos medidos dele até completar.
  /// [reconfigure] e [dispose] zeram o conjunto.
  void keepChapters(Set<int> spines) {
    _kept = Set.unmodifiable(spines);
  }

  /// O conjunto de [keepChapters] de agora (testes).
  @visibleForTesting
  Set<int> get debugKeptChapters => _kept;

  Future<LayoutStep> _step(DocumentPosition target, int budgetMicros) async {
    _target = target;
    if (chapterCount <= 0) return LayoutStep.complete;
    final budget = math.max(1, budgetMicros);
    var window = _window();
    final wasReady = window.job == null;
    _release(window.chapters, {?window.job, ?_firstIncomplete(), ?_preparing});
    final run = _Run(budget);
    while (true) {
      window = _window();
      if (!wasReady && window.job == null) break;
      final job = window.job ?? _nextIncomplete();
      if (job == null) break;
      final ch = _chapters[job];
      if (ch == null || !index.isStarted(job)) {
        await _load(job);
        continue;
      }
      final stop = _runUnits(ch, run, wasReady ? null : _windowReady);
      if (stop) break;
    }
    if (run.spent > budget) _budgetOverruns++;
    if (index.allComplete) return LayoutStep.complete;
    return _window().job == null
        ? LayoutStep.targetReady
        : LayoutStep.progressed;
  }

  /// A página [n] para pintar: a guardada na [memory], ou refeita a partir
  /// do índice (o capítulo do início até ela; descarregado, pedido de novo
  /// ao provedor, sem orçamento). Fora da janela, fica guardada só até o
  /// próximo foco. Se o capítulo não puder mais ser lido, a página do aviso
  /// ou uma vazia ([_lostPage]).
  Future<PageContent> page(int n) => _serial(() async {
    final total = index.length;
    if (n < 0 || n >= total) throw RangeError.range(n, 0, total - 1, 'n');
    final spine = index.spineOf(n);
    final local = n - index.firstPageOfChapter(spine);
    final kept = _ready(spine, local);
    if (kept != null) {
      if (_preparing == spine) _preparing = null;
      return kept;
    }
    final start = index.startOf(n);
    var ch = _chapters[spine];
    if (ch == null) {
      final prepared = await _prepare(spine);
      ch = prepared.chapter;
      if (ch == null) return _lostPage(n, unavailable: prepared.unavailable);
      _chapters[spine] = ch;
      // O layout do capítulo mudou (ver [recolorMismatches]): a página [n]
      // não vale mais; os passos o repaginam.
      if (!index.isStarted(spine)) {
        return _blankPage(spine, start, epoch: ch.input.styleEpoch);
      }
    }
    final page = await _replay(ch, local);
    // A página que um preparePage esperava ficou pronta por aqui.
    if (page != null && _preparing == spine) _preparing = null;
    return page ?? _blankPage(spine, start, epoch: ch.input.styleEpoch);
  });

  /// A página [n], se já está pronta (sem trabalho): guardada na [memory]
  /// ou a de um capítulo indisponível; `null` fora do índice ou enquanto
  /// não está.
  PageContent? pageIfReady(int n) {
    if (n < 0 || n >= index.length) return null;
    final spine = index.spineOf(n);
    return _ready(spine, n - index.firstPageOfChapter(spine));
  }

  PageContent? _ready(int spine, int local) =>
      _unavailable[spine] ?? memory.lookup(spine, local);

  /// Como [page], fatiado (§8.14.4): refaz a página [n] gastando até
  /// [budgetMicros] µs de trabalho síncrono (pedir o capítulo de novo ao
  /// provedor e montar as caixas ficam fora, como em [step]) e devolve a
  /// página quando ela fica pronta; `null` enquanto não — chamar de novo
  /// continua de onde parou. Também `null` se [n] não está no índice
  /// quando a operação roda, ou se um [reconfigure] foi pedido depois
  /// desta chamada (vale o último pedido). Capítulo que não pode mais ser
  /// lido: como em [page]. A página fica na [memory] só até o próximo
  /// foco (ou enquanto na janela): quem a pinta deve chamar [retain] assim
  /// que ela chegar (contrato do agendador em [step]). Pior caso por
  /// fatia: ver [kBudgetSafetyFraction].
  Future<PageContent?> preparePage(int n, {int budgetMicros = 4000}) {
    final generation = _generation;
    return _serial(() async {
      if (generation != _generation) return null;
      if (n < 0 || n >= index.length) return null;
      final spine = index.spineOf(n);
      final local = n - index.firstPageOfChapter(spine);
      final kept = _ready(spine, local);
      if (kept != null) {
        if (_preparing == spine) _preparing = null;
        return kept;
      }
      _preparing = spine;
      final start = index.startOf(n);
      var ch = _chapters[spine];
      if (ch == null) {
        final prepared = await _prepare(spine);
        ch = prepared.chapter;
        // Um reconfigure pedido durante a espera: esta página já é velha.
        if (generation != _generation) return _stale();
        if (ch == null) {
          _preparing = null;
          return _lostPage(n, unavailable: prepared.unavailable);
        }
        _chapters[spine] = ch;
        // O layout do capítulo mudou (ver [recolorMismatches]): a página
        // [n] não vale mais; os passos o repaginam.
        if (!index.isStarted(spine)) {
          _preparing = null;
          return _blankPage(spine, start, epoch: ch.input.styleEpoch);
        }
      }
      final run = _Run(math.max(1, budgetMicros));
      final page = await _replay(ch, local, run: run);
      if (run.spent > run.budget) _budgetOverruns++;
      if (generation != _generation) return _stale();
      if (page != null) {
        _preparing = null;
        return page;
      }
      // Parou pelo orçamento: o refazer continua no próximo pedido.
      if (ch.replay != null && ch.replayNext <= local) return null;
      _preparing = null;
      return _blankPage(spine, start, epoch: ch.input.styleEpoch);
    });
  }

  /// Resultado de um [preparePage] superado por um [reconfigure] pedido
  /// durante as esperas dele.
  PageContent? _stale() {
    _preparing = null;
    return null;
  }

  /// Prende [page] para [owner] (quem a pinta: o widget, a página que sai
  /// numa transição): os parágrafos dela não são descartados por [step],
  /// [page], [preparePage], [reconfigure] nem pela janela da [memory]
  /// enquanto presa, mesmo fora da janela. Uma página por dono: prender
  /// outra solta a anterior; `null` só solta (os parágrafos que nenhuma
  /// página guardada ou presa mostra são descartados na hora).
  void retain(Object owner, PageContent? page) => memory.pin(owner, page);

  /// Página que mostra [p] (Ruling T12 modelo de posição: a primeira que
  /// mostra; posição não mostrada → a da próxima mostrada; num capítulo
  /// sem páginas, a primeira seguinte, ou a última do livro), ou `null`
  /// enquanto não dá para saber (capítulo de [p] ainda não paginado até
  /// ali, ou livro sem páginas). Ver [PageIndex.pageOf].
  int? pageOf(DocumentPosition p) {
    if (chapterCount <= 0) return null;
    final c = p.spineIndex.clamp(0, chapterCount - 1);
    if (p.spineIndex >= chapterCount) {
      if (!complete) return null;
    } else if (p.spineIndex >= 0) {
      if (!index.isComplete(c)) {
        if (!index.isDetermined(c, p)) {
          return null;
        }
      } else if (index.pageCountOf(c) == 0) {
        // Primeira página seguinte, se os capítulos até ela já se sabem.
        for (var d = c + 1; d < chapterCount; d++) {
          if (index.pageCountOf(d) > 0) break;
          if (!index.isComplete(d)) return null;
        }
      }
    }
    final page = index.pageOf(p);
    return page < 0 ? null : page;
  }

  /// Páginas estimadas por capítulo (§8.7), vindas de fora
  /// (`estimatePageCount`, no worker do SP6). Só entram em
  /// [estimatedTotalPages] e [progressOf] — nunca em [pageOf] nem em
  /// [positionOf]. Depois de [reconfigure], até a próxima chamada, valem
  /// reescaladas pela razão entre a capacidade (linhas por página ×
  /// caracteres por linha, cada um ao menos 1) de quando foram feitas e a
  /// atual (com teto por capítulo); quem configura deve estimar de novo
  /// quando mudam tamanho, modo ou fontes. Toda zero (nenhum capítulo com
  /// estatística, por exemplo) não diz nada: vale como nenhuma.
  void setEstimates(List<int> pagesPerChapter) {
    if (pagesPerChapter.length != chapterCount) {
      throw ArgumentError.value(
        pagesPerChapter.length,
        'pagesPerChapter',
        'expected one value per chapter ($chapterCount)',
      );
    }
    _estimates = pagesPerChapter.any((n) => n > 0)
        ? [for (final n in pagesPerChapter) math.max(0, n)]
        : null;
    _estimateArea = _contentArea(_config);
  }

  /// Total de páginas para exibir: o exato nos capítulos paginados e, nos
  /// outros, o maior entre a estimativa e as páginas já feitas (sem
  /// estimativa, só as feitas). Com o livro completo, é `index.length`.
  int get estimatedTotalPages {
    var total = 0;
    for (var c = 0; c < chapterCount; c++) {
      total += _pagesFor(c);
    }
    return total;
  }

  /// Progresso de leitura em `[0, 1]` para exibir: páginas antes de [p]
  /// (as de [_pagesFor] dos capítulos anteriores mais a página local de
  /// [p], se já se sabe; senão, as páginas já feitas do capítulo dele) ÷
  /// [estimatedTotalPages]. Antes do livro, 0; depois, 1; sem total, 0.
  /// Sem estimativa, os capítulos por paginar contam 0: para uma posição
  /// qualquer, ver [knownProgressOf].
  double progressOf(DocumentPosition p) {
    if (p.spineIndex < 0 || chapterCount <= 0) return 0;
    if (p.spineIndex >= chapterCount) return 1;
    return _progressOf(p, estimatedTotalPages);
  }

  /// Há com que responder [knownProgressOf]: a estimativa do livro
  /// ([setEstimates]) ou o livro completo. Sem isso, a conta só veria as
  /// páginas já feitas, e um capítulo adiante daria 1.
  bool get progressKnown =>
      (_estimates != null && estimatedTotalPages > 0) || complete;

  /// [progressOf] quando dá para saber ([progressKnown]), ou `null` (#39);
  /// `null` também para uma posição fora do livro.
  double? knownProgressOf(DocumentPosition p) =>
      p.spineIndex < 0 || p.spineIndex >= chapterCount || !progressKnown
      ? null
      : _progressOf(p, estimatedTotalPages);

  /// A conta de [progressOf], com [p] num capítulo do livro e [total] =
  /// [estimatedTotalPages].
  double _progressOf(DocumentPosition p, int total) {
    if (total <= 0) return 0;
    var before = 0;
    for (var c = 0; c < p.spineIndex; c++) {
      before += _pagesFor(c);
    }
    final c = p.spineIndex;
    final done = index.pageCountOf(c);
    if (done > 0 && (index.isComplete(c) || index.isDetermined(c, p))) {
      before += index.localPageOf(c, p);
    } else {
      before += done;
      // O capítulo já passou da estimativa e ainda não chegou a [p]: falta
      // ao menos a página dela (sem isto, no último capítulo daria 1).
      if (before >= total && !index.isComplete(c)) return before / (before + 1);
      // Capítulo vazio no fim do livro: quem o mostra é a última página.
      if (before >= total) before = total - 1;
    }
    return (before / total).clamp(0.0, 1.0);
  }

  /// Páginas do capítulo [spine] para exibir: as exatas, se já paginado;
  /// senão o maior entre a estimativa (reescalada, ver [setEstimates]) e as
  /// já feitas. É a parcela dele em [estimatedTotalPages].
  int estimatedPagesOf(int spine) => _pagesFor(spine);

  int _pagesFor(int c) {
    final done = index.pageCountOf(c);
    if (index.isComplete(c)) return done;
    final estimate = _estimates?[c] ?? 0;
    if (estimate == 0) return done;
    final scale = _estimateArea / _contentArea(_config);
    final pages = math.min(estimate * scale, _maxChapterEstimate);
    return math.max(done, (pages - 1e-9).ceil());
  }

  /// Teto das páginas estimadas de um capítulo (a soma no total não estoura
  /// o `int`).
  static const double _maxChapterEstimate = 1e12;

  /// Capacidade da área de conteúdo para a reescala (Revisão final, carry
  /// T14): linhas por página × caracteres por linha, cada um no mínimo 1 —
  /// o layout põe ao menos uma linha por página e uma palavra por linha,
  /// então uma área menor que uma linha não multiplica as páginas sem
  /// limite (em 30×30, a área 1×1 dava escala ~2e5). Linha de 1,2 × 16 px
  /// e caractere de [kDefaultEmPerChar] × 16 px; nas áreas comuns, a razão
  /// é a mesma das áreas.
  static double _contentArea(LayoutConfig config) {
    final r = config.contentAreaFor(config.margins);
    const line = 1.2 * 16;
    const char = kDefaultEmPerChar * 16;
    return math.max(1.0, r.width / char) * math.max(1.0, r.height / line);
  }

  /// A posição de leitura da página [page]: a menor posição em fluxo que
  /// ela é a primeira a mostrar (`pageOf(positionOf(p)) == p` para toda
  /// página que mostra alguma posição). Não é necessariamente crescente
  /// entre páginas (floats e células).
  DocumentPosition positionOf(int page) => index.startOf(page);

  /// Troca a configuração ([config]) e/ou o provedor ([provider] — estilos
  /// novos: fonte, tamanho, espaçamentos, tema) e mira na posição de
  /// leitura [keep], **sem medir** (§8.14.4): a página que a mostra sai
  /// pelos [step] seguintes (com `target: keep`), cada um no orçamento —
  /// ou, se o capítulo de [keep] voltou do cache, o [step] devolve
  /// `targetReady` sem criar a página e ela sai por [preparePage]
  /// (contrato do agendador em [step]).
  ///
  /// O índice recomeça; cada capítulo cuja chave ([ChapterLayoutKey]) está
  /// no cache volta de lá sem ser medido. Sem provedor novo, a chave sai do
  /// que já se sabe do capítulo; com provedor novo, os capítulos até o de
  /// [keep] são consultados (fora do orçamento) para saber o hash do
  /// estilo: pelos resumos ([summaries], aqui ou os do construtor), se há;
  /// senão, pedindo o capítulo ao provedor. Um provedor de resumos tem de
  /// refletir o estilo do provedor de capítulos atual: [provider] novo sem
  /// [summaries] descarta os resumos que havia (volta a pedir capítulos). As páginas guardadas são
  /// descartadas — exceto as presas por [retain], que continuam usáveis
  /// (a tela mostra a atual até a nova estar pronta); a janela passa a se
  /// centrar em [keep]. Um [preparePage] pedido antes devolve `null`.
  ///
  /// Revisão 4: [keep] num nó que não existe no capítulo (índice ≥ número
  /// de nós do documento novo) vale o início do capítulo.
  Future<void> reconfigure({
    LayoutConfig? config,
    ChapterProvider? provider,
    ChapterSummaryProvider? summaries,
    required DocumentPosition keep,
  }) {
    _generation++;
    return _serial(() async {
      await _reconfigure(config, provider, summaries, keep);
    });
  }

  /// Como [reconfigure] e depois pagina até a página de [keep] sem
  /// orçamento por passo (o comportamento do SP5); devolve a página que a
  /// mostra no índice novo (a numeração global conta só os capítulos já
  /// paginados). Para testes e benchmark: no app, um quadro não pode
  /// esperar por ele.
  @internal
  Future<int> reconfigureNow({
    LayoutConfig? config,
    ChapterProvider? provider,
    ChapterSummaryProvider? summaries,
    required DocumentPosition keep,
  }) {
    _generation++;
    return _serial(() async {
      final target = await _reconfigure(config, provider, summaries, keep);
      for (var guard = 0; guard < 1 << 30; guard++) {
        if (pageOf(target) != null || index.allComplete) break;
        await _step(target, 1 << 20);
      }
      return pageOf(target) ?? 0;
    });
  }

  /// Caminho "só cor" (§8.14.5): troca o provedor por [provider] (o mesmo
  /// livro restilizado, por exemplo com outro tema) **sem repaginar nem
  /// medir**, se o layout dos capítulos com estado em memória não muda.
  /// Na troca de tema, o chamador deve passar [summaries]: sem eles, os
  /// capítulos em memória são pedidos ao [provider] só para conferir (o
  /// custo dobra).
  ///
  /// Confere, para cada capítulo com estado em memória (carregado, em
  /// andamento ou com página guardada na [memory]), a chave de layout
  /// (o `styleHash` e o que dele sai: margens efetivas do `@page`, fonte da
  /// raiz) pelo resumo novo — de [summaries], se dado; senão pedindo o
  /// capítulo a [provider] (fora do orçamento). Algum diferente, ou o
  /// provedor falhou → `false` sem mudar nada (o chamador cai no
  /// [reconfigure]). Senão troca o provedor (e os resumos, com a mesma
  /// regra do [reconfigure]: [provider] sem [summaries] descarta os
  /// antigos) e mantém índice, caches, páginas guardadas e presas e os
  /// layouts em andamento — o layout não tem cor, nada é medido de novo.
  ///
  /// Época: uma página carrega a `styleEpoch` do estilo com que foi posta
  /// (os `styleRef` dela são índices desse estilo); a cor nova chega ao
  /// pintor pela paleta remapeada para essa época. Por isso os capítulos
  /// que ficam em memória continuam pondo páginas com a época antiga (as
  /// caixas deles são as antigas); os carregados depois vêm do [provider]
  /// novo, com a época nova.
  ///
  /// Um capítulo fora da memória cujo estilo novo muda o layout (o
  /// provedor novo não é só cor para ele) é descoberto quando é pedido de
  /// novo ao provedor ([page] ou [preparePage] dele, que então devolvem
  /// uma página vazia): conta em [recolorMismatches], é zerado no índice e
  /// repaginado pelos [step] seguintes.
  Future<bool> recolor({
    required ChapterProvider provider,
    ChapterSummaryProvider? summaries,
  }) => _serial(() async {
    final fresh = <int, ChapterSummary>{};
    for (final spine in _spinesInMemory()) {
      final ChapterSummary next;
      try {
        if (summaries != null) {
          next = await summaries(spine);
        } else {
          final input = await provider(spine);
          final ready = input.summary;
          if (ready == null) debugSummaryBuilds++;
          next = ready ?? ChapterSummary.of(input);
        }
      } on Object {
        // Sem como conferir: o reconfigure reporta a falha.
        return false;
      }
      final known = _known[spine];
      final key =
          _chapters[spine]?.key ??
          (known == null ? null : _keyFor(spine, known));
      if (key == null || _keyFor(spine, next) != key) return false;
      fresh[spine] = next;
    }
    // Os pedidos esperados não mexeram em _chapters (operação serial).
    _provider = provider;
    _summaries = summaries;
    // Prontos por reconfigure, mas do estilo antigo: o provedor novo os dá.
    _prefetched.clear();
    for (var c = 0; c < chapterCount; c++) {
      if (fresh.containsKey(c)) {
        _known[c] = fresh[c];
        _unverified.remove(c);
      } else if (_known[c] != null) {
        _unverified.add(c);
      }
    }
    return true;
  });

  /// Capítulos com estado em memória: carregados, em andamento ou com
  /// página guardada na [memory].
  List<int> _spinesInMemory() {
    final out = <int>{..._chapters.keys};
    for (var c = 0; c < chapterCount; c++) {
      if (out.contains(c)) continue;
      final count = index.pageCountOf(c);
      for (var l = 0; l < count; l++) {
        if (memory.lookup(c, l) != null) {
          out.add(c);
          break;
        }
      }
    }
    return out.toList()..sort();
  }

  /// Épocas de estilo (`ChapterInput.styleEpoch`) ainda vivas no
  /// paginador: as dos capítulos com estado em memória (carregados, em
  /// andamento ou pedidos por [reconfigure]) — que ainda vão pôr páginas
  /// com ela — e as das páginas guardadas na [memory] e presas por
  /// [retain] (inclusive as de antes de um [reconfigure]).
  ///
  /// Contrato com quem guarda a paleta por época (o worker):
  /// depois de [recolor], os capítulos em memória continuam pondo páginas
  /// da época antiga sem prazo; quem chama `release(época)` confere antes
  /// que ela não está aqui (nem nas páginas que ele mesmo segura fora do
  /// paginador). A cada tema, a paleta de todas as épocas vivas é refeita.
  Set<int> get liveEpochs => {
    for (final ch in _chapters.values) ch.input.styleEpoch,
    for (final ch in _prefetched.values) ch.input.styleEpoch,
    for (final page in memory.livePages) page.styleEpoch,
  };

  /// Capítulos carregados depois de um [recolor] cuja chave de layout não
  /// batia com a das páginas do índice (zerados e repaginados).
  int get recolorMismatches => _recolorMismatches;

  /// Zera, restaura do cache e mira; devolve o alvo (Revisão 4 aplicada).
  Future<DocumentPosition> _reconfigure(
    LayoutConfig? config,
    ChapterProvider? provider,
    ChapterSummaryProvider? summaries,
    DocumentPosition keep,
  ) async {
    _applied++;
    for (final ch in _chapters.values) {
      _dropFlows(ch);
    }
    _chapters.clear();
    _prefetched.clear();
    _preparing = null;
    _unavailable.clear();
    memory.clear();
    _lastBandWant = null;
    _kept = const {};
    if (config != null) _config = config;
    if (summaries != null) {
      _summaries = summaries;
    } else if (provider != null) {
      // Os resumos antigos refletem o estilo antigo: o hash velho
      // restauraria do cache layouts do estilo antigo para o novo. Sem
      // resumos novos, a chave sai do capítulo pedido ao provedor novo.
      _summaries = null;
    }
    memory.pagesBehind = _pagesBehind(_config);
    if (provider != null) {
      _provider = provider;
      _known.fillRange(0, _known.length, null);
      _unverified.clear();
      _reported.clear();
    }
    _lost.removeWhere((_, killsWorker) => !killsWorker);
    _sizes.removeWhere((_, size) => size == null);
    for (var c = 0; c < chapterCount; c++) {
      index.resetChapter(c);
      _internalErrors[c] = false;
      _simple[c] = false;
      _failed[c] = false;
      _margins[c] = null;
      final known = _known[c];
      if (known != null) _tryRestore(c, _keyFor(c, known));
    }
    var target = keep;
    final k = keep.spineIndex;
    if (k >= 0 && k < chapterCount) {
      final summarize = _summaries;
      for (var c = 0; c <= k; c++) {
        if (index.isStarted(c)) continue;
        if (summarize != null) {
          // Só o resumo: o capítulo sai do cache ou é pedido pelo passo.
          // Antes do de keep, cache vazio não tem o que restaurar: o resumo
          // (parse + cascata no worker) seria só custo, e no capítulo 150
          // seriam ~150 em série antes do alvo. O de keep fica: o
          // `nodeCount` dele confere a posição.
          if (c < k && _caches[c].length == 0) continue;
          if (_known[c] == null) {
            try {
              _known[c] = await summarize(c);
            } on Object {
              // Sem resumo: o passo pede o capítulo (e reporta, se falhar).
              continue;
            }
          }
          _tryRestore(c, _keyFor(c, _known[c]!));
          continue;
        }
        final prepared = await _prepare(c);
        final ch = prepared.chapter;
        if (ch == null) {
          _withoutInput(c, unavailable: prepared.unavailable);
          continue;
        }
        if (_tryRestore(c, ch.key)) continue;
        if (c == k) {
          _chapters[c] = ch;
        } else if (_prefetched.length < _kPrefetchedChapters) {
          _prefetched[c] = ch;
        }
      }
      final known = _known[k];
      if (known != null && keep.node >= known.nodeCount) {
        target = DocumentPosition(k, 0, 0);
      }
    }
    _target = target;
    memory.focusPosition(target);
    return target;
  }

  // ------------------------------------------------------------- janela

  /// Capítulo do alvo, dentro do livro.
  int get _targetChapter => _target.spineIndex.clamp(0, chapterCount - 1);

  /// Posição do alvo no capítulo [_targetChapter] (antes do livro → o
  /// início do primeiro; depois → o fim do último).
  DocumentPosition get _targetInBook {
    if (_target.spineIndex < 0) return const DocumentPosition(0, -1, 0);
    if (_target.spineIndex >= chapterCount) {
      return DocumentPosition(chapterCount - 1, 1 << 30, 0);
    }
    return _target;
  }

  bool _windowReady() => _window().job == null;

  /// O próximo capítulo a paginar para as páginas em volta do alvo (`null`
  /// se já estão prontas) e os capítulos que elas tocam.
  ({int? job, Set<int> chapters}) _window() {
    final c = _targetChapter;
    final t = _targetInBook;
    final chapters = <int>{c};
    // Rolagem (#52): sem as faixas em partes, a vista só desenha (e só salta
    // para) capítulo completo.
    if (!index.isComplete(c) &&
        (_scroll && debugCutOnce || !index.isDetermined(c, t))) {
      return (job: c, chapters: chapters);
    }
    // À frente: as páginas depois da do alvo no capítulo dele, depois os
    // capítulos seguintes (com 0 páginas, a do alvo é a primeira seguinte).
    var needed = kPriorityPagesAhead;
    var local = 0;
    if (index.pageCountOf(c) > 0) {
      local = index.localPageOf(c, t);
      needed -= index.pageCountOf(c) - 1 - local;
      if (needed > 0 && !index.isComplete(c)) {
        return (job: c, chapters: chapters);
      }
    } else {
      needed += 1;
    }
    for (var d = c + 1; needed > 0 && d < chapterCount; d++) {
      final n = index.pageCountOf(d);
      if (n > 0) chapters.add(d);
      if (!index.isComplete(d)) {
        if (n >= needed) break;
        return (job: d, chapters: chapters);
      }
      needed -= n;
    }
    // Rolagem em partes: a faixa de cima não segura o alvo. Um capítulo
    // anterior sairia inteiro antes dele, só pelo fim que encosta no topo; a
    // vista o pede quando está perto.
    if (publishesInParts) return (job: null, chapters: chapters);
    // Atrás: a página anterior à do alvo.
    if (index.pageCountOf(c) == 0 || local < kPriorityPagesBehind) {
      for (var d = c - 1; d >= 0; d--) {
        if (!index.isComplete(d)) {
          chapters.add(d);
          return (job: d, chapters: chapters);
        }
        if (index.pageCountOf(d) > 0) {
          chapters.add(d);
          break;
        }
      }
    }
    return (job: null, chapters: chapters);
  }

  /// O capítulo a adiantar com a janela pronta: na rolagem em partes, o do
  /// alvo antes dos outros.
  int? _nextIncomplete() {
    if (publishesInParts && !index.isComplete(_targetChapter)) {
      return _targetChapter;
    }
    return _firstIncomplete();
  }

  int? _firstIncomplete() {
    for (var c = 0; c < chapterCount; c++) {
      if (!index.isComplete(c)) return c;
    }
    return null;
  }

  /// Descarta o estado dos capítulos fora da janela [keep] e de [jobs] (o
  /// trabalho da janela e o capítulo de fundo — o primeiro incompleto, que
  /// é retomado, nunca recomeçado): um capítulo em andamento fora deles
  /// (uma janela antiga) volta a "não paginado". Os de [keepChapters]
  /// ficam como estão. As páginas guardadas na [memory] de capítulos
  /// terminados ficam.
  void _release(Set<int> keep, Set<int> jobs) {
    final drop = [
      for (final s in _chapters.keys)
        if (!keep.contains(s) && !jobs.contains(s) && !_kept.contains(s)) s,
    ];
    for (final s in drop) {
      _dropFlows(_chapters.remove(s)!);
      if (!index.isComplete(s)) {
        index.resetChapter(s);
        memory.dropChapter(s);
      }
    }
  }

  /// Solta os layouts em andamento de [ch] (e as páginas presas por eles).
  void _dropFlows(_Chapter ch) {
    _abandon(ch.flow);
    _abandon(ch.replay);
    ch
      ..flow = null
      ..cut = null
      ..replay = null
      ..replayCut = null;
  }

  /// Larga o layout [flow]: solta a página presa por ele e descarta os
  /// parágrafos que ele mediu e nenhuma página guardada mostra (também os
  /// ainda não emitidos).
  void _abandon(FlowLayouter? flow) {
    if (flow == null) return;
    memory.pin(flow, null);
    final m = flow.context.measurer;
    if (m is _FlowMeasurer) m.abandon();
  }

  // ------------------------------------------------------- carregamento

  /// Carrega o capítulo [spine] (fora do orçamento): do cache, se a chave
  /// dele está lá; senão abre o layout dele no índice. Sem documento, o
  /// capítulo termina ali ([_withoutInput]).
  Future<void> _load(int spine) async {
    var ch = _chapters[spine] ?? _prefetched.remove(spine);
    if (ch == null) {
      final prepared = await _prepare(spine);
      ch = prepared.chapter;
      if (ch == null) {
        _withoutInput(spine, unavailable: prepared.unavailable);
        return;
      }
    }
    if (_tryRestore(spine, ch.key)) {
      _chapters[spine] = ch;
      return;
    }
    if (!await _ensureResources(ch, quiet: false)) {
      _chapters.remove(spine);
      _emptyChapter(spine);
      return;
    }
    _simple[spine] = false;
    if (_failed[spine]) {
      ch.simple = true;
      _internalErrors[spine] = true;
    }
    ch
      ..cut = null
      ..flow = _makeFlow(ch, quiet: false);
    _chapters[spine] = ch;
    memory.dropChapter(spine);
    index.beginChapter(spine);
  }

  /// Termina o capítulo [spine], que o provedor não entregou:
  /// [unavailable] (`GalleyException`) → a página do aviso; senão (erro
  /// interno), 0 páginas.
  void _withoutInput(int spine, {required bool unavailable}) =>
      unavailable ? _unavailableChapter(spine) : _emptyChapter(spine);

  /// Termina o capítulo [spine] com a página sintética do aviso (na
  /// rolagem, uma faixa da altura da tela). O índice não tem posições dele:
  /// toda posição do capítulo cai nela.
  void _unavailableChapter(int spine) {
    memory.dropChapter(spine);
    // O resumo de quando ele se lia traria do cache, numa repaginação, as
    // páginas de um capítulo que já não dá para pôr.
    _known[spine] = null;
    final page = _blankPage(
      spine,
      DocumentPosition(spine, 0, 0),
      unavailable: true,
    );
    _unavailable[spine] = page;
    index
      ..beginChapter(spine)
      ..addPage(spine, const [], fallback: page.start);
    if (_scroll) index.setScrollExtent(spine, _config.pageHeight);
    index.completeChapter(spine);
  }

  void _emptyChapter(int spine) {
    memory.dropChapter(spine);
    index
      ..beginChapter(spine)
      ..completeChapter(spine);
  }

  /// Põe no índice as páginas do capítulo [spine] guardadas no cache sob
  /// [key]; `false` se não há.
  bool _tryRestore(int spine, ChapterLayoutKey key) {
    final pages = _caches[spine].lookup(key);
    if (pages == null) return false;
    memory.dropChapter(spine);
    index.restoreChapter(spine, pages);
    _simple[spine] = pages.simple;
    if (pages.simple) _internalErrors[spine] = true;
    final known = _known[spine];
    if (known != null) {
      _margins[spine] = _config.effectiveMargins(
        known.pageMargins,
        rootFontSize: known.rootFontSize,
      );
    }
    return true;
  }

  /// Chave de cache do capítulo [spine] na configuração atual.
  ChapterLayoutKey _keyFor(int spine, ChapterSummary known) {
    final m = _config.effectiveMargins(
      known.pageMargins,
      rootFontSize: known.rootFontSize,
    );
    final h = StableHasher()
      ..addInt64(_config.layoutHash)
      ..addDouble(m.top)
      ..addDouble(m.right)
      ..addDouble(m.bottom)
      ..addDouble(m.left);
    // Na rolagem, o último capítulo não tem o espaço até o seguinte.
    if (_scroll) h.addByte(spine == chapterCount - 1 ? 1 : 0);
    return ChapterLayoutKey(
      styleHash: known.styleHash,
      width: _config.pageWidth,
      height: _config.pageHeight,
      mode: _config.mode,
      configHash: h.value,
    );
  }

  /// Pede o capítulo ao provedor e calcula o que a chave de cache precisa
  /// (hash do estilo, margens efetivas); sem capítulo se o provedor não o
  /// entrega.
  Future<_Prepared> _prepare(int spine) async {
    final ChapterInput input;
    try {
      input = await _provider(spine);
    } on GalleyException catch (e) {
      _report(
        spine,
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: DiagnosticCodes.layoutChapterUnavailable,
          message: 'chapter $spine unavailable (${e.runtimeType})',
          location: 'spine[$spine]',
        ),
      );
      return const _Prepared.unavailable();
    } on Object catch (e) {
      _internalError(spine, e, 'spine[$spine]', simple: false);
      return const _Prepared.failed();
    }
    final ChapterSummary known;
    try {
      final ready = input.summary;
      if (ready == null) debugSummaryBuilds++;
      known = ready ?? ChapterSummary.of(input);
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      _internalError(spine, e, input.document.path, simple: false);
      return const _Prepared.failed();
    }
    final old = _known[spine];
    if (_unverified.remove(spine) &&
        old != null &&
        index.isStarted(spine) &&
        _keyFor(spine, old) != _keyFor(spine, known)) {
      // As páginas do índice são do layout do provedor anterior ao
      // recolor, que não era só cor para este capítulo: conta e repagina,
      // nunca as usa.
      _recolorMismatches++;
      _prefetched.remove(spine);
      memory.dropChapter(spine);
      index.resetChapter(spine);
      _internalErrors[spine] = false;
      _simple[spine] = false;
    }
    _known[spine] = known;
    final margins = _config.effectiveMargins(
      known.pageMargins,
      rootFontSize: known.rootFontSize,
    );
    _margins[spine] = margins;
    final ch = _Chapter(
      spine,
      input,
      _config.contentAreaFor(margins),
      _keyFor(spine, known),
    );
    return _Prepared(ch);
  }

  /// Fontes, árvore de caixas e tamanhos das imagens de [ch] (uma vez);
  /// `false` se o layout não deve seguir ([_stops]). Uma fonte ou imagem
  /// que não chega ([_retryEach]) não apaga o capítulo: ele segue com o texto,
  /// na fonte reserva ou com o `alt`. Erro interno na árvore →
  /// [_Chapter.simple]. [quiet]: refazendo o layout (diagnósticos do
  /// capítulo já reportados).
  Future<bool> _ensureResources(_Chapter ch, {required bool quiet}) async {
    if (ch.ready) return true;
    final spine = ch.spine;
    final input = ch.input;
    final location = input.document.path;
    // Só espera quando há o que pedir, e o pedido das imagens que dá certo é
    // esperado aqui mesmo: cada função `async` a mais pesa em todo capítulo.
    final fonts = _fonts;
    if (fonts != null &&
        input.styled.fontFaces.isNotEmpty &&
        !await _ensureFonts(ch, fonts)) {
      return false;
    }
    final BoxTree boxes;
    try {
      final ready = input.boxes;
      if (ready == null) debugBoxTreeBuilds++;
      boxes =
          ready ??
          buildBoxTree(
            input.document,
            input.styled,
            sink: quiet
                ? const NullDiagnosticSink()
                : _ChapterSink(this, spine),
          );
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      if (quiet) {
        _internalErrors[spine] = true;
      } else {
        _internalError(spine, e, location, simple: true);
      }
      ch
        ..simple = true
        ..ready = true;
      return true;
    }
    final paths = boxes.imagePaths;
    if (paths.isNotEmpty) {
      final wanted = [
        for (final path in paths)
          if (!_sizes.containsKey(path) && !_isLost(ch, path)) path,
      ];
      Map<String, ImageSize?>? got;
      if (wanted.isNotEmpty) {
        try {
          got = await _imageSizes(wanted, _resources);
          _keepSizes(wanted, got);
        } on GalleyException catch (e) {
          if (!await _retrySizes(ch, wanted, e)) return false;
        } on Object {
          // Ilegíveis: o layout as reporta.
          _keepSizes(wanted, const {});
        }
      }
      // A perdida fica sem tamanho: `alt` e `layout.imageUnreadable`.
      ch.sizes = got != null && wanted.length == paths.length
          ? got
          : {for (final path in paths) path: _sizes[path]};
    }
    ch
      ..boxes = boxes
      ..ready = true;
    return true;
  }

  /// Registra em [fonts] as fontes do livro que [ch] usa; `false` como em
  /// [_retryEach].
  Future<bool> _ensureFonts(_Chapter ch, FontRegistry fonts) async {
    final styled = ch.input.styled;
    final used = _usedFamilies(styled);
    // Por chave: a mesma face declarada duas vezes é um pedido só.
    final wanted = <String, FontFaceRule>{};
    for (final face in styled.fontFaces) {
      if (!used.contains(face.internalFamily)) continue;
      final key = FontRegistry.faceKey(face);
      if (fonts.isSettled(key)) continue;
      if (_isLost(ch, key)) {
        fonts.reportUnusable(face);
      } else {
        wanted[key] = face;
      }
    }
    if (wanted.isEmpty) return true;
    GalleyException? error;
    try {
      if (await fonts.ensure([...wanted.values], used)) return true;
    } on GalleyException catch (e) {
      error = e;
    }
    if (!await _retryEach(ch, 'fonts', error, [
      ...wanted.keys,
    ], (key) => fonts.ensure([wanted[key]!], used))) {
      return false;
    }
    // As que o pedido perdido chegou a carregar valem.
    for (final MapEntry(:key, value: face) in wanted.entries) {
      if (!fonts.isSettled(key) && _isLost(ch, key)) fonts.reportUnusable(face);
    }
    return true;
  }

  /// Guarda em [_sizes] a resposta [got] ao pedido das imagens [paths] (a
  /// que falta nela é ilegível).
  void _keepSizes(List<String> paths, Map<String, ImageSize?> got) {
    for (final path in paths) {
      _sizes[path] = got[path];
    }
  }

  /// Repete o pedido das imagens [wanted] de [ch], que falhou com [error];
  /// `false` como em [_retryEach].
  Future<bool> _retrySizes(
    _Chapter ch,
    List<String> wanted,
    GalleyException error,
  ) async {
    if (!await _retryEach(ch, 'images', error, wanted, _readSize)) {
      return false;
    }
    for (final path in wanted) {
      if (!_sizes.containsKey(path)) _isLost(ch, path);
    }
    return true;
  }

  /// O tamanho da imagem [path], pedida sozinha.
  Future<bool> _readSize(String path) async {
    try {
      _sizes[path] = (await _imageSizes([path], _resources))[path];
    } on GalleyException {
      rethrow;
    } on Object {
      _sizes[path] = null;
    }
    return true;
  }

  /// A fonte ou imagem [key], que não se tem, está em [_lost] (ou entra
  /// nele, passado o teto de [_deaths]): não pedir. Se pode voltar no
  /// próximo [reconfigure], o layout de [ch] não vai ao cache.
  bool _isLost(_Chapter ch, String key) {
    if (_deaths >= _kMaxResourceDeaths) _lost.putIfAbsent(key, () => true);
    if (_lost.isEmpty) return false;
    final forGood = _lost[key];
    if (forGood == false) ch.provisional = true;
    return forGood != null;
  }

  /// Repete um pedido que falhou com [error] (`null`: sem exceção), das
  /// fontes ou das imagens [keys] de [ch] ([what]), uma vez e um a um, para
  /// achar o culpado: o que falha de novo ([ask] lança `GalleyException` ou
  /// devolve `false`) vai a [_lost] e os outros ficam. Com
  /// [_kMaxRetryDeaths] quedas no livro não há repetição: os que faltam
  /// vão a [_lost], os sãos junto. `false` se o layout deve parar
  /// ([_stops]).
  Future<bool> _retryEach(
    _Chapter ch,
    String what,
    GalleyException? error,
    List<String> keys,
    Future<bool> Function(String key) ask,
  ) async {
    if (_stops(ch, what, error)) return false;
    for (final key in keys) {
      var died = error is WorkerFailedException;
      if (_deaths < _kMaxRetryDeaths) {
        try {
          if (await ask(key)) continue;
          if (_stops(ch, what, null)) return false;
          died = false;
        } on GalleyException catch (e) {
          if (_stops(ch, what, e)) return false;
          died = e is WorkerFailedException;
        }
      }
      _lost[key] = died;
    }
    return true;
  }

  /// Depois da falha [e] (`null`: sem exceção) no pedido de [what] de
  /// [ch], o layout deve parar: livro fechado ou falha fatal (reportada);
  /// ou, sem reportar, paginador descartado ou um [reconfigure] à espera —
  /// o que sairia daqui não vai à tela, e o layout novo pede de novo. Conta
  /// a queda em [_deaths]: chamar uma vez por falha.
  bool _stops(_Chapter ch, String what, GalleyException? e) {
    if (e is WorkerFailedException) _deaths++;
    if (_disposed || _applied != _generation) return true;
    if (e is! BookClosedException && !(e is WorkerFailedException && e.fatal)) {
      return false;
    }
    _report(
      ch.spine,
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.layoutChapterUnavailable,
        message:
            '$what of chapter ${ch.spine} unavailable '
            '(${e.runtimeType})',
        location: ch.input.document.path,
      ),
    );
    return true;
  }

  /// Mede as células da tabela ampliada (a raiz das caixas do capítulo 0,
  /// com `LayoutConfig.enlargedTable`), gastando até [budgetMicros] µs: ao
  /// menos uma caixa de texto por chamada. `null` enquanto falta; depois, as
  /// medidas. O paginador que mede não pagina.
  ///
  /// Lança se o capítulo não veio, se faltam os recursos dele ou se a medida
  /// falha.
  Future<TableMeasures?> measureTable({int budgetMicros = 4000}) =>
      _serial(() async {
        var ch = _chapters[0];
        if (ch == null) {
          ch = (await _prepare(0)).chapter;
          if (ch == null || !await _ensureResources(ch, quiet: false)) {
            throw StateError('the table is unavailable');
          }
          ch.flow = _makeFlow(ch, quiet: false);
          _chapters[0] = ch;
        }
        if (_disposed) throw StateError('disposed');
        final flow = ch.flow;
        if (flow == null) throw StateError('the table has no boxes');
        final run = _Run(math.max(1, budgetMicros));
        while (true) {
          final chars = flow.nextUnitChars;
          if (_wouldOverrun(run, chars)) return null;
          final start = _clock.elapsedMicros;
          final done = flow.measureUnit();
          (flow.context.measurer as _FlowMeasurer).prune();
          _account(run, chars, _clock.elapsedMicros - start);
          if (done) return flow.measures;
        }
      });

  /// Um `FlowLayouter` novo para [ch] (paginado, ou com altura infinita na
  /// rolagem); `null` com o capítulo no layout simples (erro interno).
  FlowLayouter? _makeFlow(_Chapter ch, {required bool quiet}) {
    final boxes = ch.boxes;
    if (ch.simple || boxes == null) {
      ch.simple = true;
      return null;
    }
    final input = ch.input;
    final area = ch.area;
    try {
      return FlowLayouter(
        boxes,
        input.document,
        input.styled,
        LayoutContext(
          measurer: _FlowMeasurer(_measurer, memory),
          fonts: _config.fonts,
          imageSizes: ch.sizes,
          viewportWidth: _config.enlargedTable?.pageWidth ?? _config.pageWidth,
          viewportHeight: _config.pageHeight,
          bookLanguage: bookLanguage,
          sink: quiet
              ? const NullDiagnosticSink()
              : _ChapterSink(this, ch.spine),
          clock: _clock,
          hyphenation: _hyphenation,
          chunkChars: kMaxChunkChars,
        ),
        spineIndex: ch.spine,
        contentWidth: area.width,
        fragmentainerHeight: _scroll ? double.infinity : area.height,
        originLeft: area.left,
        originTop: area.top,
        // F-24: na rolagem, quebra forçada = espaço de 2em da raiz.
        unpagedBreakGap: _scroll
            ? 2 * (_known[ch.spine]?.rootFontSize ?? 16)
            : 0,
        enlargedTable: _config.enlargedTable,
        riseLimit: _scroll ? _config.pageHeight : double.infinity,
        toStrips: _scroll,
      );
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      if (quiet) {
        _internalErrors[ch.spine] = true;
      } else {
        _internalError(ch.spine, e, input.document.path, simple: true);
      }
      ch.simple = true;
      return null;
    }
  }

  static Set<String> _usedFamilies(StyledDocument styled) {
    final out = <String>{};
    for (final s in styled.styles) {
      final v = s[PropertyId.fontFamily];
      if (v is CssFontFamilies) {
        for (final f in v.families) {
          if (!f.generic) out.add(f.name);
        }
      }
    }
    return out;
  }

  void _internalError(
    int spine,
    Object e,
    String location, {
    required bool simple,
  }) {
    _internalErrors[spine] = true;
    _report(
      spine,
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.layoutInternalError,
        message: simple
            ? 'internal error laying out chapter $spine '
                  '(${e.runtimeType}); chapter in plain layout'
            : 'internal error getting chapter $spine (${e.runtimeType}); '
                  'chapter without pages',
        location: location,
      ),
    );
  }

  // ------------------------------------------------------------ unidades

  /// Faz unidades do capítulo [ch] dentro do orçamento de [run]; `true` se
  /// o passo deve parar (orçamento acabou ou [ready] ficou verdadeiro),
  /// `false` se o capítulo terminou com orçamento sobrando.
  ///
  /// Rolagem: com [ready], as faixas saem assim que ficam prontas, para parar
  /// na que ele espera. Sem ele, saem juntas quando o orçamento acaba: de fora
  /// só se vê o que há entre um passo e outro, e cada publicação tem um custo
  /// fixo.
  bool _runUnits(_Chapter ch, _Run run, bool Function()? ready) {
    while (true) {
      final flow = ch.flow;
      if (flow == null) {
        final t0 = _clock.elapsedMicros;
        _runSimple(ch);
        run
          ..spent += _clock.elapsedMicros - t0
          ..didAny = true
          ..didCostly = true;
        return run.spent >= run.budget;
      }
      flow.chunkChars = _chunkFor(run.budget);
      final chars = flow.nextUnitChars;
      final over = _wouldOverrun(run, chars);
      if (over && !_scroll) return true;
      final t0 = _clock.elapsedMicros;
      // `null`: só publicar.
      final FlowStep? r;
      var cut = false;
      try {
        r = over ? null : flow.unit();
        if (_scroll && (over || ready != null || r is FlowEnd)) {
          final open = ch.cut ??= _ScrollCut();
          // Uma tentativa por fatia não precisa de espera.
          if (over) open.retry = 0;
          cut = _cutSettled(ch, flow, open, r is FlowEnd);
        }
      } on GalleyException {
        rethrow;
      } on Object catch (e) {
        _failLayout(ch, e);
        continue;
      }
      var stop = false;
      var ended = false;
      switch (r) {
        case FlowPage(page: final raw):
          final page = _unwrap(raw, ch.input.styleEpoch);
          memory.pin(flow, page);
          _addPaged(ch, page);
          (flow.context.measurer as _FlowMeasurer).prune();
          stop = ready != null && ready();
        case FlowEnd():
          _finishChapter(ch);
          ended = true;
        case FlowPaused():
          stop = cut && ready != null && ready();
        case null:
          run.spent += _clock.elapsedMicros - t0;
          return true;
      }
      _account(run, chars, _clock.elapsedMicros - t0);
      if (stop) return true;
      if (ended) return false;
    }
  }

  /// O layout de [ch] lançou [e]: o que ele publicou sai do índice, e o
  /// capítulo passa ao layout simples ([_failed]).
  void _failLayout(_Chapter ch, Object e) {
    final spine = ch.spine;
    _internalError(spine, e, ch.input.document.path, simple: true);
    _failed[spine] = true;
    final published = _scroll && index.pageCountOf(spine) > 0;
    memory.dropChapter(spine);
    // Também o refazer: continuaria com as faixas do layout que falhou.
    _dropFlows(ch);
    ch.simple = true;
    index.beginChapter(spine);
    if (!published) return;
    // Os pedidos à espera são pelos números das páginas que saíram.
    _generation++;
    _applied++;
    onPublishedReset?.call(spine);
  }

  /// A próxima unidade (de [chars] caracteres medidos; 0 se não mede
  /// texto) não cabe no que sobra de [kBudgetSafetyFraction] do orçamento
  /// de [run]. Previsão: caracteres × µs/caractere; unidade que não mede
  /// texto, o custo médio observado dessas mais a granularidade do relógio
  /// (2 µs). A primeira unidade que mede texto sempre roda (o passo
  /// progride).
  bool _wouldOverrun(_Run run, int chars) {
    final predicted = chars > 0
        ? chars * _microsPerChar
        : _microsPerUnit + _clockSlackMicros;
    return run.didAny &&
        (chars == 0 || run.didCostly) &&
        run.spent + predicted > run.budget * kBudgetSafetyFraction;
  }

  /// Conta em [run] uma unidade de [chars] caracteres medidos que levou
  /// [dt] µs e atualiza as médias móveis da previsão.
  void _account(_Run run, int chars, int dt) {
    run
      ..spent += dt
      ..didAny = true;
    if (chars > 0) {
      run.didCostly = true;
      final sample = dt / chars;
      _microsPerChar = _microsPerChar * 0.75 + sample * 0.25;
      if (!(_microsPerChar > 0.001)) _microsPerChar = 0.001;
    } else {
      _microsPerUnit = _microsPerUnit * 0.75 + dt * 0.25;
    }
  }

  /// `clamp(orçamento / 2 ÷ µs por caractere, 200, 6000)`.
  int _chunkFor(int budget) {
    final v = budget / 2 / _microsPerChar;
    if (!v.isFinite) return kMaxChunkChars;
    return v.floor().clamp(kMinChunkChars, kMaxChunkChars);
  }

  /// Registra [page] no índice (Ruling T12 modelo de posição): o índice
  /// guarda as faixas de posições que a página mostra (só o que está dentro
  /// do recorte) e devolve a posição de leitura dela — a menor posição em
  /// fluxo (fora de float) que ela é a primeira a mostrar; ver [PageIndex].
  /// Devolve a página com essa posição.
  PageContent _addPage(_Chapter ch, PageContent page) {
    final shown = [
      for (final sp in page.positions)
        if (spanShownOnPage(sp, page)) sp,
    ];
    final start = index.addPage(
      ch.spine,
      shown,
      fallback: page.start,
      outOfFlow: ch.outOfFlow ??= _outOfFlowFlags(ch.input),
    );
    return start == page.start ? page : _withStart(page, start);
  }

  /// Modo paginado: registra [page] no índice e a oferece à [memory].
  void _addPaged(_Chapter ch, PageContent page) {
    final local = index.pageCountOf(ch.spine);
    memory.offer(ch.spine, local, _addPage(ch, page));
  }

  /// Rolagem: passa ao cortador o que [flow] pôs, se já há faixa nova pronta
  /// (ou no fim, [ended]), e publica as prontas; `true` se publicou.
  bool _cutSettled(_Chapter ch, FlowLayouter flow, _ScrollCut cut, bool ended) {
    if (!ended && (debugCutOnce || !cut.due(flow.reachedY))) return false;
    debugOnCut?.call();
    final spine = ch.spine;
    final first = index.pageCountOf(spine);
    final raw = _takeSettled(ch, flow, cut, ended);
    if (raw.isEmpty) return false;
    final strips = [for (final s in raw) _addPage(ch, s)];
    if (ended) {
      index.setScrollExtent(spine, ch.extent);
      _deliverScroll(spine, first, strips, cut.paragraphs(flow), null);
      // Os que a vista espera ficam até o foco chegar a eles.
      if (!_kept.contains(spine)) memory.closeHold(spine);
      return true;
    }
    index.setOpenLimit(spine, cut.openLimit(flow));
    memory.batch(() {
      memory.pin(flow, cut.crossing(strips));
      _deliverScroll(spine, first, strips, cut.paragraphs(flow), null);
    });
    (flow.context.measurer as _FlowMeasurer).prune();
    return true;
  }

  /// As faixas de [ch] prontas desde a última vez: as que têm mais uma tela
  /// de conteúdo assentado abaixo delas ([FlowLayouter.settledY]) — a altura
  /// do capítulo nunca fica aquém do que elas mostram — ou, no fim ([ended]),
  /// as que faltam.
  List<PageContent> _takeSettled(
    _Chapter ch,
    FlowLayouter flow,
    _ScrollCut cut,
    bool ended,
  ) {
    final h = _config.pageHeight;
    if (!ended) {
      final settled = flow.settledY;
      final count = (settled / h - 1).ceil() - 1;
      // Algo aberto segura a altura assentada: tenta de novo mais adiante.
      if (count <= (cut.started ? cut.cutter.published : 0)) {
        cut.retry = flow.reachedY + h / 4;
        return const [];
      }
      if (!cut.started) {
        cut.start(_cutterFor(ch, flow, tracked: identical(flow, ch.flow)));
      }
      final cutter = cut.cutter;
      flow.drainTo(cutter);
      // Sem o começo do texto, a posição de leitura da 1ª faixa não se sabe.
      if (!cutter.hasContent || !flow.hasStart) {
        cut.retry = flow.reachedY + h / 4;
        return const [];
      }
      flow.drainOpenBoxes(cutter, count - 1);
      cut.next = (count + 3) * h;
      return cutter.takeUntil(count, settled, flow.contentStart);
    }
    if (!cut.started) cut.start(_cutterFor(ch, flow));
    final cutter = cut.cutter;
    flow.drainTo(cutter);
    if (!cutter.hasContent) return const [];
    final bottom = flow.contentBottom;
    return cutter.finish(_extentTo(ch, bottom), bottom, flow.contentStart);
  }

  /// [tracked]: as faixas saem em partes e a [memory] prende os parágrafos que
  /// as seguintes ainda usam ([_ScrollCut.crossing]).
  StripCutter _cutterFor(
    _Chapter ch,
    FlowLayouter? flow, {
    bool tracked = false,
  }) => StripCutter(
    stripHeight: _config.pageHeight,
    clip: LayoutRect(
      flow?.originLeft ?? ch.area.left,
      0,
      flow?.contentWidth ?? ch.area.width,
      0,
    ),
    styleEpoch: ch.input.styleEpoch,
    unwrap: (p) => p is _Owned ? p.inner : p,
    markers: flow?.hasMarkers ?? false,
    tracked: tracked,
  );

  /// Extensão da faixa contínua de [ch] com o conteúdo até [bottom]: mais a
  /// margem de baixo e, exceto no último capítulo, [kScrollChapterGap].
  double _extentTo(_Chapter ch, double bottom) => ch.extent =
      bottom +
      math.max(0.0, _config.pageHeight - ch.area.bottom) +
      (ch.spine < chapterCount - 1 ? kScrollChapterGap : 0.0);

  /// Rolagem: as faixas da página única [page] do layout simples de [ch] e
  /// quantos parágrafos ela tem.
  (List<PageContent>, int) _simpleStrips(_Chapter ch, PageContent page) {
    final cutter = _cutterFor(ch, null)..addPage(page);
    final bottom = page.clip.bottom;
    return (
      cutter.finish(_extentTo(ch, bottom), bottom, page.start),
      page.paragraphs.length,
    );
  }

  /// A última faixa pedida da rolagem (capítulo, página local): dá o
  /// sentido em que se rola.
  (int, int)? _lastBandWant;

  /// Entrega as faixas [strips] (a primeira é a página local [first]) do
  /// capítulo [spine], que tem até aqui [paragraphs] parágrafos: o capítulo
  /// inteiro preso, se cabe no teto ([hold]); senão as faixas uma a uma, e
  /// num refazer (com a pedida [want]) uma faixa em volta da pedida, com até
  /// [kScrollHoldMaxParagraphs] parágrafos e [kReplayReserveMaxPages]
  /// páginas ([_bandAround]): sem ela, cada faixa fora da janela refazia o
  /// capítulo inteiro.
  void _deliverScroll(
    int spine,
    int first,
    List<PageContent> strips,
    int paragraphs,
    int? want, {
    bool hold = true,
  }) {
    if (hold && _holds(paragraphs)) {
      if (first == 0) {
        memory.hold(spine, strips, requested: want != null);
        return;
      }
      if (memory.holdMore(spine, first, strips)) return;
    } else if (hold && first > 0) {
      memory.releaseHold(spine);
    }
    var lo = 0;
    var hi = -1;
    if (want != null && want >= first && want < first + strips.length) {
      final last = _lastBandWant;
      final backward = last != null && last.$1 == spine && want < last.$2;
      _lastBandWant = (spine, want);
      (lo, hi) = _bandAround(strips, want - first, backward: backward);
      memory.beginBand(spine, first + lo, first + hi);
    }
    // Soltas em lote: o descarte é avaliado uma vez, no fim (#52).
    memory.batch(() {
      for (var i = 0; i < strips.length; i++) {
        memory.offer(
          spine,
          first + i,
          strips[i],
          requested: want == first + i,
          band: i >= lo && i <= hi,
        );
      }
    });
  }

  /// Faixa (primeira, última) de [strips] em volta de [want], com até
  /// [kScrollHoldMaxParagraphs] parágrafos somados e
  /// [kReplayReserveMaxPages] páginas (a só de imagem conta 0 parágrafo):
  /// ¾ dos tetos à frente (ou atrás, se [backward]) e ¼ do outro lado; o
  /// que um lado não usa vai para o outro.
  static (int, int) _bandAround(
    List<PageContent> strips,
    int want, {
    required bool backward,
  }) {
    int size(int i) => strips[i].paragraphs.length;
    int share(int total) => (backward ? total * 3 : total) ~/ 4;
    var budget = kScrollHoldMaxParagraphs - size(want);
    var pages = kReplayReserveMaxPages - 1;
    var behind = share(budget);
    var pagesBehind = share(pages);
    budget -= behind;
    pages -= pagesBehind;
    var lo = want;
    var hi = want;
    while (lo > 0 && pagesBehind > 0 && size(lo - 1) <= behind) {
      behind -= size(--lo);
      pagesBehind--;
    }
    budget += behind;
    pages += pagesBehind;
    while (hi < strips.length - 1 && pages > 0 && size(hi + 1) <= budget) {
      budget -= size(++hi);
      pages--;
    }
    while (lo > 0 && pages > 0 && size(lo - 1) <= budget) {
      budget -= size(--lo);
      pages--;
    }
    return (lo, hi);
  }

  /// [page] com os parágrafos medidos (sem o invólucro do layout).
  /// [page] com a época de estilo [epoch] (a do `StyledDocument` do
  /// capítulo).
  static PageContent _unwrap(PageContent page, int epoch) {
    var wrapped = false;
    for (final p in page.paragraphs) {
      if (p is _Owned) {
        wrapped = true;
        break;
      }
    }
    if (!wrapped && page.styleEpoch == epoch) return page;
    return PageContent(
      paragraphs: [for (final p in page.paragraphs) p is _Owned ? p.inner : p],
      sources: page.sources,
      items: page.items,
      positions: page.positions,
      clip: page.clip,
      start: page.start,
      styleEpoch: epoch,
    );
  }

  static PageContent _withStart(PageContent page, DocumentPosition start) =>
      PageContent(
        paragraphs: page.paragraphs,
        sources: page.sources,
        items: page.items,
        positions: page.positions,
        clip: page.clip,
        start: start,
        styleEpoch: page.styleEpoch,
      );

  /// Por nó: 1 se está dentro de um float (fora do fluxo para a posição de
  /// leitura da página). Pré-ordem: o pai vem antes.
  static Uint8List _outOfFlowFlags(ChapterInput input) {
    final tree = input.document.tree;
    final n = tree.nodeCount;
    final flags = Uint8List(n);
    final es = input.styled.elementStyles;
    final styles = input.styled.styles;
    for (var i = 1; i < n; i++) {
      final parent = tree.parentOf(i);
      var f = parent >= 0 && parent < i ? flags[parent] : 0;
      if (f == 0 && tree.kindOf(i) == NodeKind.element && i < es.length) {
        final si = es[i];
        if (si >= 0 && si < styles.length) {
          final float = styles[si][PropertyId.float];
          if (float is CssKeyword && float.id != CssKeywords.none) f = 1;
        }
      }
      flags[i] = f;
    }
    return flags;
  }

  /// O capítulo terminou: guarda as páginas dele no cache (menos as
  /// [_Chapter.provisional]) e, fora da janela, descarta o estado dele.
  void _finishChapter(_Chapter ch) {
    _abandon(ch.flow);
    ch
      ..flow = null
      ..cut = null;
    index.completeChapter(ch.spine);
    if (!ch.provisional) {
      _caches[ch.spine].store(
        ch.key,
        index.snapshotChapter(ch.spine, simple: _simple[ch.spine])!,
      );
    }
    if (!_window().chapters.contains(ch.spine) && ch.spine != _preparing) {
      _dropFlows(ch);
      _chapters.remove(ch.spine);
    }
  }

  // ------------------------------------------------------- layout simples

  /// Layout simples do capítulo inteiro (uma unidade); se falhar, o
  /// capítulo fica com 0 páginas.
  void _runSimple(_Chapter ch) {
    _simple[ch.spine] = true;
    final owner = Object();
    try {
      final pages = _simpleLayout(ch);
      for (final raw in pages) {
        final p = _unwrap(raw, ch.input.styleEpoch);
        memory.pin(owner, p);
        if (_scroll) {
          final (raw, paragraphs) = _simpleStrips(ch, p);
          final strips = [for (final s in raw) _addPage(ch, s)];
          index.setScrollExtent(ch.spine, ch.extent);
          _deliverScroll(ch.spine, 0, strips, paragraphs, null);
        } else {
          _addPaged(ch, p);
        }
      }
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      _internalErrors[ch.spine] = true;
      _report(
        ch.spine,
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.layoutInternalError,
          message:
              'internal error in the plain layout of chapter ${ch.spine} '
              '(${e.runtimeType}); chapter without pages',
          location: ch.input.document.path,
        ),
      );
      memory.dropChapter(ch.spine);
      index.beginChapter(ch.spine);
    }
    memory.pin(owner, null);
    _finishChapter(ch);
  }

  /// Cada nó de texto não vazio do corpo (ou do documento, sem `<head>`)
  /// vira um parágrafo de 16 px `serif`, sem estilo, empilhado em páginas
  /// (uma linha por página no mínimo; na rolagem, uma página só). Iterativo.
  /// Se lança, descarta o que mediu.
  List<PageContent> _simpleLayout(_Chapter ch) {
    final measured = <MeasuredParagraph>[];
    try {
      return _simplePages(ch, measured);
    } on Object {
      memory.disposeUnused(measured);
      rethrow;
    }
  }

  List<PageContent> _simplePages(
    _Chapter ch,
    List<MeasuredParagraph> measured,
  ) {
    final tree = ch.input.document.tree;
    final area = ch.area;
    final style = TextStyleSpec(
      fontFamilies: ['serif', ..._config.fonts.fallbackFamilies],
      fontSize: kSimpleLayoutFontSize,
    );
    final out = _SimplePages(
      ch.spine,
      area,
      _scroll ? double.infinity : area.height,
    );
    var root = 0;
    var head = -1;
    final html = _firstElementChild(tree, 0);
    if (html != -1) {
      for (
        var c = tree.firstChildOf(html);
        c != -1;
        c = tree.nextSiblingOf(c)
      ) {
        if (tree.kindOf(c) != NodeKind.element) continue;
        final name = tree.localNameOf(c);
        if (name == 'body') root = c;
        if (name == 'head') head = c;
      }
    }
    // Pré-ordem iterativa da subárvore de [root].
    var n = root;
    while (n != -1) {
      var descend = true;
      if (n == head) {
        descend = false;
      } else if (tree.kindOf(n) == NodeKind.element) {
        final name = tree.localNameOf(n);
        if (name == 'script' || name == 'style' || name == 'title') {
          descend = false;
        }
      } else if (tree.kindOf(n) == NodeKind.text) {
        final raw = tree.textOf(n);
        if (raw.trim().isNotEmpty) {
          final text = raw.replaceAll(_controlSpace, ' ');
          final spec = ParagraphSpec(
            text: text,
            runs: [TextRunSpec(0, text.length, style)],
            direction: TextDirectionSpec.ltr,
            baseStyle: style,
          );
          final p = _measurer.layout(spec, area.width);
          measured.add(p);
          out.add(n, p);
        }
      }
      final first = descend ? tree.firstChildOf(n) : -1;
      if (first != -1) {
        n = first;
        continue;
      }
      while (n != -1 && n != root && tree.nextSiblingOf(n) == -1) {
        n = tree.parentOf(n);
      }
      n = (n == -1 || n == root) ? -1 : tree.nextSiblingOf(n);
    }
    return out.finish();
  }

  static int _firstElementChild(DocumentTree tree, int n) {
    for (var c = tree.firstChildOf(n); c != -1; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) == NodeKind.element) return c;
    }
    return -1;
  }

  // ------------------------------------------------------------- refazer

  /// Refaz o layout de [ch] do início até a página local [local] (sem
  /// mexer no índice), continuando um refazer anterior se ele ainda não
  /// passou dali; as páginas feitas vão para a [memory] (a pedida fica até
  /// o próximo foco) com as posições de leitura do índice. Sem [run], sem
  /// orçamento; com ele, para quando a próxima unidade não cabe (o refazer
  /// fica em `ch.replay` para continuar). `null` se a página não sai
  /// (capítulo ilegível, layout diferente ou orçamento esgotado).
  Future<PageContent?> _replay(_Chapter ch, int local, {_Run? run}) async {
    final spine = ch.spine;
    // Reserva (Revisão final B-I1): metade do caminho até a página pedida.
    final behind = math.max(kReplayPagesBehindMin, local ~/ 2);
    memory.beginReserve(spine, local, behind);
    var flow = ch.replay;
    if (flow != null &&
        (ch.replayNext > local || local < (ch.replayCut?.first ?? 0))) {
      _abandon(flow);
      flow = ch.replay = null;
    }
    if (flow == null) {
      if (!await _ensureResources(ch, quiet: true)) return null;
      ch
        ..replayNext = 0
        ..replayCut = null;
      if (_simple[spine]) ch.simple = true;
      flow = _makeFlow(ch, quiet: true);
      if (flow == null) {
        // Capítulo no layout simples: refeito inteiro numa vez (uma
        // unidade).
        final owner = Object();
        final t0 = _clock.elapsedMicros;
        try {
          for (final raw in _simpleLayout(ch)) {
            final p = _unwrap(raw, ch.input.styleEpoch);
            memory.pin(owner, p);
            _deliverReplayed(ch, p, local, behind);
          }
        } on GalleyException {
          rethrow;
        } on Object {
          // O primeiro layout já reportou; fica com o que houver.
        }
        memory.pin(owner, null);
        ch.replayNext = 0;
        run
          ?..spent += _clock.elapsedMicros - t0
          ..didAny = true
          ..didCostly = true;
        return memory.lookup(spine, local);
      }
      ch.replay = flow;
    }
    try {
      for (var guard = 0; ch.replayNext <= local && guard < 1 << 30; guard++) {
        final FlowStep r;
        if (run == null) {
          r = flow.unit();
        } else {
          flow.chunkChars = _chunkFor(run.budget);
          final chars = flow.nextUnitChars;
          if (_wouldOverrun(run, chars)) return null;
          final t0 = _clock.elapsedMicros;
          r = flow.unit();
          _account(run, chars, _clock.elapsedMicros - t0);
        }
        if (r is FlowPage) {
          final page = _unwrap(r.page, ch.input.styleEpoch);
          memory.pin(flow, page);
          _deliverReplayed(ch, page, local, behind);
          (flow.context.measurer as _FlowMeasurer).prune();
        } else if (_scroll) {
          final cut = ch.replayCut ??= _ScrollCut();
          if (_replaySettled(ch, flow, cut, local, r is FlowEnd)) {
            _abandon(flow);
            ch
              ..replay = null
              ..replayCut = null;
            break;
          }
        } else if (r is FlowEnd) {
          _abandon(flow);
          ch.replay = null;
          break;
        }
      }
    } on GalleyException {
      rethrow;
    } on Object {
      // O primeiro layout já reportou; fica com o que houver.
      _abandon(flow);
      ch
        ..replay = null
        ..replayCut = null;
    }
    return memory.lookup(spine, local);
  }

  /// Rolagem, refazendo [ch] até a faixa [want]: junta as faixas prontas e,
  /// quando bastam, as entrega à [memory] (`true`: o refazer acabou). Bastam
  /// todas, no capítulo completo que cabe no teto (fica preso inteiro);
  /// senão, a pedida e as que cabem à frente dela ([_bandAround]), sem passar
  /// das que o índice tem do capítulo em montagem.
  bool _replaySettled(
    _Chapter ch,
    FlowLayouter flow,
    _ScrollCut cut,
    int want,
    bool ended,
  ) {
    if (!ended && (debugCutOnce || !cut.due(flow.reachedY))) return false;
    final parts = cut.parts..addAll(_takeSettled(ch, flow, cut, ended));
    if (parts.isEmpty) return ended;
    final paragraphs = cut.paragraphs(flow);
    final spine = ch.spine;
    final partial = !index.isComplete(spine);
    final known = index.pageCountOf(spine);
    // Com o capítulo ainda em montagem, o refazer pode chegar ao fim do fluxo:
    // uma caixa que segura tudo até fechar perto dele, com pedaços maiores que
    // os da montagem. Valem só as faixas que o índice já tem, e nada fica
    // preso como capítulo inteiro.
    if (!ended) {
      if (!partial && _holds(paragraphs)) return false;
      cut.dropBehind(want);
      if (!cut.reaches(want) && cut.first + parts.length < known) return false;
    }
    if (partial && cut.first + parts.length > known) {
      parts.length = math.max(0, known - cut.first);
    }
    final first = cut.first;
    ch.replayNext = first + parts.length;
    _deliverScroll(
      spine,
      first,
      [
        for (var i = 0; i < parts.length; i++)
          _indexedStart(ch, first + i, parts[i]),
      ],
      paragraphs,
      want,
      hold: !partial && first == 0 && ended,
    );
    return true;
  }

  /// Entrega à [memory] a página refeita [page] de [ch] (na rolagem, as
  /// faixas dela; o capítulo preso inteiro, se cabe no teto), com as
  /// posições de leitura guardadas no índice; [want] é a pedida, e as
  /// [behind] páginas antes dela vão para a reserva da [memory].
  void _deliverReplayed(_Chapter ch, PageContent page, int want, int behind) {
    if (!_scroll) {
      final l = ch.replayNext++;
      memory.offer(
        ch.spine,
        l,
        _indexedStart(ch, l, page),
        requested: l == want,
        reserve: l < want && l >= want - behind,
      );
      return;
    }
    final (raw, paragraphs) = _simpleStrips(ch, page);
    final strips = [for (final s in raw) _indexedStart(ch, ch.replayNext++, s)];
    _deliverScroll(ch.spine, 0, strips, paragraphs, want);
  }

  /// [page] (local [l] de [ch]) com a posição de leitura do índice.
  PageContent _indexedStart(_Chapter ch, int l, PageContent page) {
    if (l >= index.pageCountOf(ch.spine)) return page;
    final start = index.startOf(index.firstPageOfChapter(ch.spine) + l);
    return page.start == start ? page : _withStart(page, start);
  }

  /// A página [n] de um capítulo já paginado que o provedor deixou de
  /// entregar: a do aviso ([unavailable], `GalleyException`) ou uma vazia
  /// (erro interno), com o início dela. O índice não muda (o livro não se
  /// renumera) e nada é guardado: o próximo pedido tenta o provedor de novo,
  /// e uma falha passageira se cura. Isso vale para o próximo pedido ao
  /// paginador: a página já entregue à vista fica até sair da janela dela.
  PageContent _lostPage(int n, {required bool unavailable}) => _blankPage(
    index.spineOf(n),
    index.startOf(n),
    unavailable: unavailable,
    // A última faixa é mais baixa: o bloco se centra no que aparece dela.
    stripHeight: _scroll ? scrollStripHeightOf(n) : null,
  );

  /// Página vazia do capítulo [spine] em [start], com a época [epoch] (a
  /// do capítulo, quando ele está carregado: não parece "velha" perto das
  /// outras páginas dele). [unavailable]: a do aviso do capítulo.
  /// [stripHeight]: na rolagem, a altura da faixa (sem ela, a da tela).
  PageContent _blankPage(
    int spine,
    DocumentPosition start, {
    int epoch = 0,
    bool unavailable = false,
    double? stripHeight,
  }) {
    final m = _margins[spine] ?? _config.margins;
    final area = _config.contentAreaFor(m);
    return PageContent(
      paragraphs: const [],
      items: const [],
      positions: const [],
      clip: _scroll
          ? LayoutRect(
              area.left,
              0,
              area.width,
              stripHeight ?? _config.pageHeight,
            )
          : area,
      start: start,
      styleEpoch: epoch,
      unavailableSpine: unavailable ? spine : null,
    );
  }

  // ------------------------------------------------------------- internos

  /// Reporta [d] do capítulo [spine], sem repetir um idêntico (mesmo
  /// capítulo, código, mensagem e local) já reportado.
  void _report(int spine, Diagnostic d) {
    if (_reported.add((spine, d.code, d.message, d.location))) {
      _sink.report(d);
    }
  }

  /// Uma operação por vez (um passo não corre junto com [page]).
  Future<T> _serial<T>(Future<T> Function() f) {
    final result = _tail.then((_) => f());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    // Descartado: o que a operação mediu sai assim que ela termina.
    if (_disposed) _tail = _tail.then((_) => _releaseAll());
    return result;
  }

  /// Solta o que o paginador guarda (idempotente; Task 25): os layouts em
  /// andamento e as páginas da janela, descartando os parágrafos medidos
  /// que nenhuma página presa mostra (as presas por [retain] ficam com os
  /// donos até eles as soltarem). Quem fecha o livro chama depois de
  /// parar o agendador. A liberação espera a operação em andamento (as
  /// operações são em série: nada é solto no meio de um layout), e as
  /// pedidas depois do descarte soltam o que mediram ao terminar.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _tail = _tail.then((_) => _releaseAll());
  }

  bool _disposed = false;

  void _releaseAll() {
    for (final ch in [..._chapters.values, ..._prefetched.values]) {
      _dropFlows(ch);
    }
    _chapters.clear();
    _prefetched.clear();
    _preparing = null;
    _kept = const {};
    _unavailable.clear();
    memory.clear();
  }
}

final RegExp _controlSpace = RegExp('[\t\n\r\f]');

/// O que [BookPaginator._prepare] devolve. É classe, e não record: no AOT, o
/// `Future` de um record custa trabalho extra no runtime da VM a cada
/// capítulo (medido: até +1,6% de instruções em livros de capítulos curtos).
final class _Prepared {
  const _Prepared(_Chapter this.chapter) : unavailable = false;

  /// O provedor lançou uma `GalleyException`.
  const _Prepared.unavailable() : chapter = null, unavailable = true;

  /// Erro interno.
  const _Prepared.failed() : chapter = null, unavailable = false;

  final _Chapter? chapter;
  final bool unavailable;
}

/// Estado de um capítulo em memória.
final class _Chapter {
  _Chapter(this.spine, this.input, this.area, this.key);

  final int spine;
  final ChapterInput input;

  /// Área de conteúdo (margens efetivas como origem).
  final LayoutRect area;

  /// Chave de cache do layout na configuração em que foi carregado.
  final ChapterLayoutKey key;

  /// Fontes, árvore de caixas e tamanhos das imagens prontos.
  bool ready = false;
  BoxTree? boxes;
  Map<String, ImageSize?> sizes = const {};

  /// Falta uma fonte ou imagem que outra paginação pode ter.
  bool provisional = false;

  /// Layout que alimenta o índice (primeira paginação).
  FlowLayouter? flow;

  /// Layout que refaz páginas já no índice e a próxima página local dele.
  FlowLayouter? replay;
  int replayNext = 0;

  /// Rolagem: o corte de [flow] e o de [replay] em faixas.
  _ScrollCut? cut;
  _ScrollCut? replayCut;

  /// Refazer pelo layout simples (erro interno).
  bool simple = false;

  /// Nós fora do fluxo (float), calculados uma vez.
  Uint8List? outOfFlow;

  /// Rolagem: extensão da faixa do capítulo, da última vez que foi cortada.
  double extent = 0;
}

/// Destino dos diagnósticos do layout de um capítulo (sem repetições).
final class _ChapterSink implements DiagnosticSink {
  _ChapterSink(this._owner, this._spine);

  final BookPaginator _owner;
  final int _spine;

  @override
  void report(Diagnostic diagnostic) => _owner._report(_spine, diagnostic);
}

/// Medidor de um layout (`FlowLayouter`): guarda os parágrafos que ele
/// mede para, quando o layout é largado, descartar os que nenhuma página
/// guardada mostra — inclusive os medidos e ainda não emitidos. Os
/// parágrafos saem embrulhados ([_Owned], para saber quais o próprio layout
/// já descartou); as páginas são desembrulhadas antes de sair do paginador.
final class _FlowMeasurer implements TextMeasurer {
  _FlowMeasurer(this._inner, this._memory);

  final TextMeasurer _inner;
  final MemoryWindow _memory;
  final List<_Owned> _owned = [];

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    final p = _Owned(_inner.layout(spec, width), _memory);
    _owned.add(p);
    return p;
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    if (previous is! _Owned) return _inner.relayout(previous, width);
    // O novo herda os recursos do anterior, que não pode mais ser usado
    // nem descartado.
    previous.gone = true;
    final p = _Owned(_inner.relayout(previous.inner, width), _memory);
    _owned.add(p);
    return p;
  }

  /// Tamanho de [_owned] a partir do qual [prune] varre de novo.
  int _pruneAt = 64;

  /// Esquece os já descartados (depois de cada página emitida). Amortizado:
  /// só varre quando a lista dobrou desde a última varredura. Uma tabela
  /// mede todas as células antes da primeira página, e varrer a cada página
  /// era O(páginas × células). É só higiene: [abandon] pula os descartados.
  ///
  /// Depois de uma tabela que mede todas as células antes da primeira página,
  /// [_pruneAt] fica em 2×N (N = o tamanho de [_owned] então): os invólucros
  /// já descartados permanecem em [_owned] até o layout ser largado. É
  /// limitado e só memória Dart (os recursos nativos já foram liberados).
  void prune() {
    if (_owned.length < _pruneAt) return;
    _owned.removeWhere((p) => p.gone || _memory.isDisposed(p.inner));
    _pruneAt = math.max(64, 2 * _owned.length);
  }

  /// O layout foi largado: descarta o que ninguém mostra.
  void abandon() {
    _memory.disposeUnused([
      for (final p in _owned)
        if (!p.gone) p.inner,
    ]);
    _owned.clear();
  }
}

/// Parágrafo medido por um layout do paginador (delega a [inner]).
final class _Owned implements MeasuredParagraph {
  _Owned(this.inner, this._memory);

  final MeasuredParagraph inner;
  final MemoryWindow _memory;

  /// Descartado pelo layout (ou substituído por um `relayout`).
  bool gone = false;

  @override
  ParagraphSpec get spec => inner.spec;

  @override
  int offsetAt(double x, double y) => inner.offsetAt(x, y);

  @override
  List<LayoutRect> boxesFor(int start, int end) => inner.boxesFor(start, end);

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);

  @override
  double get width => inner.width;

  @override
  double get height => inner.height;

  @override
  int get lineCount => inner.lineCount;

  @override
  LineInfo lineAt(int index) => inner.lineAt(index);

  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);

  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;

  @override
  List<LayoutRect> get paintedPlaceholderBoxes => inner.paintedPlaceholderBoxes;

  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;

  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth;

  @override
  void dispose() {
    if (gone) return;
    gone = true;
    if (_memory.isDisposed(inner)) return;
    _memory.markDisposed(inner);
    inner.dispose();
  }
}

/// Contas do orçamento de um passo.
final class _Run {
  _Run(this.budget);

  final int budget;
  int spent = 0;
  bool didAny = false;
  bool didCostly = false;
}

/// O corte em faixas de um layout em andamento (rolagem).
final class _ScrollCut {
  /// Criado na primeira entrega: um capítulo que não chega a ter faixa antes
  /// do fim não paga nada até lá.
  late final StripCutter cutter;
  bool started = false;

  void start(StripCutter value) {
    cutter = value;
    started = true;
  }

  /// Altura do conteúdo a partir da qual pode haver faixa nova pronta.
  double next = 0;

  /// Algo aberto segurava a altura assentada: a altura a partir da qual vale
  /// tentar de novo, para não tentar a cada unidade.
  double retry = 0;

  /// Vale tentar com o conteúdo em [reachedY].
  bool due(double reachedY) => reachedY >= next && reachedY >= retry;

  /// Refazendo: as faixas prontas, a partir da faixa local [first].
  final List<PageContent> parts = [];
  int first = 0;

  /// Parágrafos entregues por faixas já publicadas que ainda são usados.
  List<MeasuredParagraph> _crossing = const [];

  /// Parágrafos que [flow] já pôs.
  int paragraphs(FlowLayouter flow) => cutter.paragraphs + flow.rootParagraphs;

  /// A primeira posição que falta mostrar ([PageIndex.setOpenLimit]).
  ({int node, int offset}) openLimit(FlowLayouter flow) {
    final open = cutter.firstOpen;
    final pending = flow.pendingStart;
    if (open == null) return pending ?? (node: 1 << 40, offset: 0);
    if (pending == null) return open;
    return pending.node < open.node ||
            (pending.node == open.node && pending.offset < open.offset)
        ? pending
        : open;
  }

  /// Página (só para prender) com os parágrafos das faixas publicadas
  /// ([strips] são as novas) que as faixas abertas ainda usam;
  /// `null` se nenhum.
  PageContent? crossing(List<PageContent> strips) {
    final out = cutter.stillOpen([
      _crossing,
      for (final s in strips) s.paragraphs,
    ]);
    _crossing = out;
    if (out.isEmpty) return null;
    final like = strips.first;
    return PageContent(
      paragraphs: out,
      items: const [],
      positions: const [],
      clip: like.clip,
      start: like.start,
      styleEpoch: like.styleEpoch,
    );
  }

  /// Larga de [parts] o que não cabe numa faixa em volta de [want], atrás
  /// dela.
  void dropBehind(int want) {
    var paragraphs = 0;
    var i = math.min(want - first, parts.length) - 1;
    for (var pages = 0; i >= 0 && pages < kReplayReserveMaxPages; pages++) {
      paragraphs += parts[i].paragraphs.length;
      if (paragraphs > kScrollHoldMaxParagraphs) break;
      i--;
    }
    if (i < 0) return;
    parts.removeRange(0, i + 1);
    first += i + 1;
  }

  /// [parts] tem [want] e tudo o que cabe à frente dela.
  bool reaches(int want) {
    var paragraphs = 0;
    for (var i = want - first; i >= 0 && i < parts.length; i++) {
      paragraphs += parts[i].paragraphs.length;
      if (paragraphs > kScrollHoldMaxParagraphs) return true;
    }
    return first + parts.length - want > kReplayReserveMaxPages;
  }
}

/// Montagem das páginas do layout simples.
final class _SimplePages {
  _SimplePages(this.spine, this.area, this.pageHeight);

  final int spine;
  final LayoutRect area;

  /// Altura útil da página (infinita na rolagem: uma página só).
  final double pageHeight;
  final List<PageContent> pages = [];
  List<MeasuredParagraph> _paragraphs = [];
  List<ParagraphSource?> _sources = [];
  List<PaintItem> _items = [];
  List<PositionSpan> _positions = [];
  DocumentPosition? _start;
  double _y = 0;

  void add(int node, MeasuredParagraph p) {
    var first = -1;
    var count = 0;
    var origin = 0.0;
    // O texto medido é o do nó, caractere a caractere.
    final source = ParagraphSource(
      SourceMap.textNode(node, p.spec.text.length),
      0,
    );
    void close() {
      if (count == 0) return;
      final index = _paragraphs.length;
      _paragraphs.add(p);
      _sources.add(source);
      _items.add(TextLinesItem(index, first, count, area.left, origin));
      count = 0;
    }

    for (var i = 0; i < p.lineCount; i++) {
      final line = p.lineAt(i);
      if (_y + line.height > pageHeight + 0.01 && _positions.isNotEmpty) {
        close();
        _flush();
      }
      if (count == 0) {
        first = i;
        origin = area.top + _y - line.top;
      }
      count++;
      _start ??= DocumentPosition(spine, node, line.start);
      _positions.add(
        PositionSpan(
          LayoutRect(
            area.left + line.left,
            area.top + _y,
            line.width,
            line.height,
          ),
          node,
          line.start,
          line.end,
          // O parágrafo entra na página no `close` seguinte, neste índice.
          paragraph: _paragraphs.length,
          textStart: line.start,
        ),
      );
      _y += line.height;
    }
    close();
    if (p.lineCount == 0) p.dispose();
  }

  void _flush() {
    pages.add(
      PageContent(
        paragraphs: _paragraphs,
        sources: _sources,
        items: _items,
        positions: _positions,
        clip: pageHeight.isFinite
            ? area
            : LayoutRect(area.left, area.top, area.width, _y),
        start: _start ?? DocumentPosition(spine, 0, 0),
      ),
    );
    _paragraphs = [];
    _sources = [];
    _items = [];
    _positions = [];
    _start = null;
    _y = 0;
  }

  List<PageContent> finish() {
    if (_positions.isNotEmpty) _flush();
    return pages;
  }
}
