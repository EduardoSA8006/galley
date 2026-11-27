/// Paginador por livro (spec §8.6, §8.10, §8.12 itens 4 e 6): puxa os
/// capítulos de um provedor assíncrono, faz o layout em passos retomáveis
/// dentro de um orçamento, mantém o índice de páginas do livro e converte
/// posição ↔ página. O worker em isolate, o agendamento por quadro e a
/// política de retenção fina (janela de parágrafos, cache) são do SP6 e da
/// Task 13.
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
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

/// O que o provedor entrega de um item do spine: o documento (SP3) e o
/// estilo (SP4).
final class ChapterInput {
  /// Cria a entrada.
  const ChapterInput({required this.document, required this.styled});

  /// O documento.
  final ParsedDocument document;

  /// O estilo calculado.
  final StyledDocument styled;
}

/// Entrega o capítulo [spineIndex]; uma `GalleyException` quer dizer que
/// ele não pode ser lido (o capítulo fica com 0 páginas).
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

/// Menor pedaço de parágrafo do paginador (unidades UTF-16).
const int kMinChunkChars = 200;

/// Maior pedaço de parágrafo do paginador (unidades UTF-16).
const int kMaxChunkChars = 6000;

/// Tamanho da fonte do layout simples (erro interno).
const double kSimpleLayoutFontSize = 16;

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
/// Capítulo que não dá para ler (Revisão 5): provedor que lança
/// `GalleyException` → `layout.chapterUnavailable` e 0 páginas; outra
/// exceção do provedor → `layout.internalError` e 0 páginas; exceção
/// inesperada no layout → `layout.internalError` e o capítulo é refeito
/// pelo layout simples (cada nó de texto não vazio vira um parágrafo de
/// 16 px `serif` sem estilo; se ele também falhar, 0 páginas); sem
/// conteúdo visível → 0 páginas. A posição num capítulo sem páginas vai
/// para a primeira página seguinte (sem nenhuma, a última).
///
/// Memória (§8.12.6): guarda árvore, estilo e páginas só dos capítulos da
/// janela do alvo (e do capítulo em andamento); [page] de um capítulo
/// descarregado pede o capítulo de novo ao provedor e refaz o layout dele.
final class BookPaginator {
  /// Paginador de [chapterCount] capítulos vindos de [provider].
  ///
  /// [imageSizes] lê as dimensões das imagens por [resources] (a camada de
  /// dados injeta `resolveImageSizes`); [resources] deve desofuscar fontes
  /// (adaptador sobre `EpubBook.resource`, nunca o zip cru) — o mesmo
  /// usado por [fonts]. [hyphenators] dá os padrões por idioma (sem ele,
  /// `hyphens: auto` vale como `manual`, com `layout.hyphenationUnavailable`
  /// uma vez por idioma). [bookLanguage] (`dc:language`) é o idioma de
  /// reserva da hifenização. Sem [clock], um cronômetro real.
  BookPaginator({
    required this.chapterCount,
    required this._provider,
    required this._measurer,
    required this.config,
    required this._resources,
    required this._imageSizes,
    this.direction = PageProgressionDirection.unspecified,
    this.bookLanguage,
    DiagnosticSink? sink,
    LayoutClock? clock,
    this._fonts,
    HyphenatorLookup? hyphenators,
  }) : _sink = sink ?? const NullDiagnosticSink(),
       _clock = clock ?? StopwatchClock(),
       _hyphenation = HyphenationContext(hyphenators ?? _noHyphenator),
       index = PageIndex(chapterCount),
       _internalErrors = List.filled(math.max(0, chapterCount), false),
       _margins = List.filled(math.max(0, chapterCount), null);

  /// Quantidade de itens do spine.
  final int chapterCount;

  /// Configuração de layout.
  final LayoutConfig config;

  /// Direção de progressão das páginas (lado a lado, Task 13).
  final PageProgressionDirection direction;

  /// Idioma do livro (`dc:language`).
  final String? bookLanguage;

  /// Índice de páginas do livro.
  final PageIndex index;

  final ChapterProvider _provider;
  final TextMeasurer _measurer;
  final ResourceBytes _resources;
  final ImageSizeResolver _imageSizes;
  final DiagnosticSink _sink;
  final LayoutClock _clock;
  final FontRegistry? _fonts;
  final HyphenationContext _hyphenation;
  final List<bool> _internalErrors;
  final List<PageInsets?> _margins;

  /// Capítulos com estado em memória (carregados, em andamento ou com
  /// páginas guardadas).
  final Map<int, _Chapter> _chapters = {};

  DocumentPosition _target = const DocumentPosition(0, 0, 0);
  double _microsPerChar = kInitialMicrosPerChar;
  double _microsPerUnit = 0;
  int _budgetOverruns = 0;
  Future<void> _tail = Future.value();

  static Hyphenator? _noHyphenator(String _) => null;

  /// O livro inteiro está paginado.
  bool get complete => index.allComplete;

  /// Passos que passaram do orçamento (a unidade mínima não coube).
  int get budgetOverruns => _budgetOverruns;

  /// Custo observado por unidade UTF-16 medida (média móvel), em µs.
  double get microsPerChar => _microsPerChar;

  /// O layout do capítulo [spine] teve erro interno (F-23): caiu no layout
  /// simples ou ficou com 0 páginas.
  bool hadInternalError(int spine) => _internalErrors[spine];

  /// Margens efetivas do capítulo [spine] (F-09: as do app combinadas com
  /// o `@page` dele), depois de carregado; parte da chave de cache.
  PageInsets? marginsOf(int spine) => _margins[spine];

  /// Avança a paginação em direção a [target] gastando até [budgetMicros]
  /// µs de trabalho síncrono (meta, não limite: ao menos uma unidade).
  ///
  /// Para quando o orçamento acaba ou quando as páginas em volta do alvo
  /// ficam prontas neste passo; com elas já prontas no início, adianta o
  /// resto do livro. Nunca lança exceção que não seja `GalleyException`.
  Future<LayoutStep> step({
    required DocumentPosition target,
    int budgetMicros = 4000,
  }) => _serial(() async {
    _target = target;
    if (chapterCount <= 0) return LayoutStep.complete;
    final budget = math.max(1, budgetMicros);
    var window = _window();
    final wasReady = window.job == null;
    _release(window.chapters, {?window.job, ?_firstIncomplete()});
    final run = _Run(budget);
    while (true) {
      window = _window();
      if (!wasReady && window.job == null) break;
      final job = window.job ?? _firstIncomplete();
      if (job == null) break;
      final ch = _chapters[job];
      if (ch == null) {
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
  });

  /// A página [n] para pintar. De um capítulo descarregado, pede o
  /// capítulo de novo ao provedor e refaz o layout dele (sem orçamento);
  /// se ele não puder mais ser lido, uma página vazia.
  Future<PageContent> page(int n) => _serial(() async {
    final total = index.length;
    if (n < 0 || n >= total) throw RangeError.range(n, 0, total - 1, 'n');
    final spine = index.spineOf(n);
    final local = n - index.firstPageOfChapter(spine);
    // Só um capítulo descarregado é refeito (uma vez); um capítulo em
    // memória já tem todas as páginas do índice.
    final ch = _chapters[spine] ?? await _relayout(spine);
    if (ch != null && local < ch.pages.length) return ch.pages[local];
    return _blankPage(spine, index.startOf(n));
  });

  /// Página que contém [p] (Revisão 4: a maior com início ≤ [p]; num
  /// capítulo sem páginas, a primeira seguinte, ou a última do livro), ou
  /// `null` enquanto não dá para saber (capítulo de [p] ainda não paginado
  /// até ali, ou livro sem páginas).
  int? pageOf(DocumentPosition p) {
    if (chapterCount <= 0) return null;
    final c = p.spineIndex.clamp(0, chapterCount - 1);
    if (p.spineIndex >= chapterCount) {
      if (!complete) return null;
    } else if (p.spineIndex >= 0) {
      if (!index.isComplete(c)) {
        if (index.pageCountOf(c) == 0 || !index.hasPageAfter(c, p)) {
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

  /// Onde a página [page] começa (a posição de leitura dela).
  DocumentPosition positionOf(int page) => index.startOf(page);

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
    if (!index.isComplete(c) &&
        (index.pageCountOf(c) == 0 || !index.hasPageAfter(c, t))) {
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

  int? _firstIncomplete() {
    for (var c = 0; c < chapterCount; c++) {
      if (!index.isComplete(c)) return c;
    }
    return null;
  }

  /// Descarta o que não está na janela [keep] nem em [jobs] (o trabalho da
  /// janela e o capítulo de fundo — o primeiro incompleto, que é retomado,
  /// nunca recomeçado): um capítulo em andamento fora deles (uma janela
  /// antiga) volta a "não paginado" — a memória fica limitada à janela e
  /// ao capítulo de fundo.
  void _release(Set<int> keep, Set<int> jobs) {
    final drop = [
      for (final s in _chapters.keys)
        if (!keep.contains(s) && !jobs.contains(s)) s,
    ];
    for (final s in drop) {
      final ch = _chapters.remove(s)!;
      _disposePages(ch.dropPages());
      if (!index.isComplete(s)) index.resetChapter(s);
    }
  }

  // ------------------------------------------------------- carregamento

  /// Carrega o capítulo [spine] (fora do orçamento) e o abre no índice; sem
  /// documento, o capítulo termina com 0 páginas.
  Future<void> _load(int spine) async {
    final ch = await _prepare(spine, quiet: false);
    if (ch == null) {
      index
        ..beginChapter(spine)
        ..completeChapter(spine);
      return;
    }
    _chapters[spine] = ch;
    index.beginChapter(spine);
  }

  /// Pede o capítulo ao provedor e prepara o layout: fontes, margens
  /// efetivas, árvore de caixas, tamanhos das imagens e o `FlowLayouter`
  /// (ou o layout simples, em erro interno). `null` se o provedor não
  /// entrega o capítulo. [quiet]: refazendo o layout (diagnósticos do
  /// capítulo já reportados).
  Future<_Chapter?> _prepare(int spine, {required bool quiet}) async {
    final ChapterInput input;
    try {
      input = await _provider(spine);
    } on GalleyException catch (e) {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: DiagnosticCodes.layoutChapterUnavailable,
          message: 'capítulo $spine indisponível (${e.runtimeType})',
          location: 'spine[$spine]',
        ),
      );
      return null;
    } on Object catch (e) {
      _internalError(spine, e, 'spine[$spine]', simple: false);
      return null;
    }
    final location = input.document.path;
    try {
      await _fonts?.ensure(input.styled.fontFaces, _usedFamilies(input.styled));
    } on GalleyException catch (e) {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: DiagnosticCodes.layoutChapterUnavailable,
          message: 'fontes do capítulo $spine indisponíveis (${e.runtimeType})',
          location: location,
        ),
      );
      return null;
    }
    final sink = quiet ? const NullDiagnosticSink() : _sink;
    final margins = config.effectiveMargins(
      input.styled.pageMargins,
      rootFontSize: _rootFontSize(input),
    );
    _margins[spine] = margins;
    final ch = _Chapter(spine, input, config.contentAreaFor(margins));
    try {
      final boxes = buildBoxTree(input.document, input.styled, sink: sink);
      Map<String, ImageSize?> sizes;
      try {
        sizes = await _imageSizes(boxes.imagePaths, _resources);
      } on GalleyException catch (e) {
        _sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: DiagnosticCodes.layoutChapterUnavailable,
            message:
                'imagens do capítulo $spine indisponíveis '
                '(${e.runtimeType})',
            location: location,
          ),
        );
        return null;
      } on Object {
        sizes = const {};
      }
      final area = ch.area;
      ch.flow = FlowLayouter(
        boxes,
        input.document,
        input.styled,
        LayoutContext(
          measurer: _measurer,
          fonts: config.fonts,
          imageSizes: sizes,
          viewportWidth: config.pageWidth,
          viewportHeight: config.pageHeight,
          bookLanguage: bookLanguage,
          sink: sink,
          clock: _clock,
          hyphenation: _hyphenation,
          chunkChars: kMaxChunkChars,
        ),
        spineIndex: spine,
        contentWidth: area.width,
        fragmentainerHeight: area.height,
        originLeft: area.left,
        originTop: area.top,
      );
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      if (!quiet) _internalError(spine, e, location, simple: true);
      ch.simple = true;
    }
    return ch;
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

  /// Tamanho da fonte do elemento raiz (base de `em`/`rem` no `@page`).
  static double _rootFontSize(ChapterInput input) {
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

  void _internalError(
    int spine,
    Object e,
    String location, {
    required bool simple,
  }) {
    _internalErrors[spine] = true;
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.layoutInternalError,
        message: simple
            ? 'erro interno no layout do capítulo $spine '
                  '(${e.runtimeType}); capítulo no layout simples'
            : 'erro interno ao obter o capítulo $spine (${e.runtimeType}); '
                  'capítulo sem páginas',
        location: location,
      ),
    );
  }

  // ------------------------------------------------------------ unidades

  /// Faz unidades do capítulo [ch] dentro do orçamento de [run]; `true` se
  /// o passo deve parar (orçamento acabou ou [ready] ficou verdadeiro),
  /// `false` se o capítulo terminou com orçamento sobrando.
  bool _runUnits(_Chapter ch, _Run run, bool Function()? ready) {
    while (true) {
      if (ch.simple) {
        final t0 = _clock.elapsedMicros;
        _runSimple(ch);
        run
          ..spent += _clock.elapsedMicros - t0
          ..didAny = true
          ..didCostly = true;
        return run.spent >= run.budget;
      }
      final flow = ch.flow!;
      flow.chunkChars = _chunkFor(run.budget);
      final chars = flow.nextUnitChars;
      // Previsão: caracteres × µs/caractere; unidade que não mede texto,
      // o custo médio observado dessas mais a granularidade do relógio
      // (2 µs). A primeira unidade que mede texto sempre roda (o passo
      // progride).
      final predicted = chars > 0
          ? chars * _microsPerChar
          : _microsPerUnit + _clockSlackMicros;
      if (run.didAny &&
          (chars == 0 || run.didCostly) &&
          run.spent + predicted > run.budget) {
        return true;
      }
      final t0 = _clock.elapsedMicros;
      FlowStep r;
      try {
        r = flow.unit();
      } on GalleyException {
        rethrow;
      } on Object catch (e) {
        _internalError(ch.spine, e, ch.input.document.path, simple: true);
        _disposePages(ch.dropPages());
        ch
          ..flow = null
          ..simple = true;
        index.beginChapter(ch.spine);
        continue;
      }
      var stop = false;
      var ended = false;
      switch (r) {
        case FlowPage(:final page):
          _addPage(ch, page);
          stop = ready != null && ready();
        case FlowEnd():
          _finishChapter(ch);
          ended = true;
        case FlowPaused():
          break;
      }
      final dt = _clock.elapsedMicros - t0;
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
      if (stop) return true;
      if (ended) return false;
    }
  }

  /// `clamp(orçamento / 2 ÷ µs por caractere, 200, 6000)`.
  int _chunkFor(int budget) {
    final v = budget / 2 / _microsPerChar;
    if (!v.isFinite) return kMaxChunkChars;
    return v.floor().clamp(kMinChunkChars, kMaxChunkChars);
  }

  /// Recebe a página [page] do capítulo [ch]: a anterior, que esperava
  /// por ela (olhar uma página adiante), vai para o índice.
  void _addPage(_Chapter ch, PageContent page) {
    final pending = ch.pending;
    ch.pending = page;
    if (pending != null) _commit(ch, pending, page);
  }

  /// Registra a página que espera (a última do capítulo).
  void _flushPending(_Chapter ch) {
    final pending = ch.pending;
    ch.pending = null;
    if (pending != null) _commit(ch, pending, null);
  }

  /// Registra [page] no índice, olhando a seguinte [next] (`null` no fim).
  ///
  /// Início (Ruling T12, determinístico): a primeira página do capítulo
  /// começa onde o fluxo diz. Nas outras, o menor ponto **em fluxo** (fora
  /// de float e de célula de tabela) mostrado na página e estritamente
  /// depois do início da anterior; float/célula só como candidato seguinte
  /// (página sem conteúdo em fluxo depois dele, como numa tabela partida
  /// ou na continuação de um float). Um candidato só vale se [next] mostra
  /// alguma posição maior que ele (senão a seguinte ficaria sem início
  /// próprio). Revisão 4: o ponto logo depois do último visível da
  /// anterior, se vem antes, fica como início (o invisível entre as duas
  /// vai para esta).
  void _commit(_Chapter ch, PageContent page, PageContent? next) {
    var start = page.start;
    final previous = ch.lastStart;
    if (previous != null) {
      final flags = ch.outOfFlow ??= _outOfFlowFlags(ch.input);
      DocumentPosition? inFlow;
      DocumentPosition? outFlow;
      for (final sp in page.positions) {
        if (!_shown(sp, page)) continue;
        final p = DocumentPosition(ch.spine, sp.node, sp.start);
        if (p <= previous) continue;
        final out =
            sp.node >= 0 && sp.node < flags.length && flags[sp.node] != 0;
        if (out) {
          if (outFlow == null || p < outFlow) outFlow = p;
        } else if (inFlow == null || p < inFlow) {
          inFlow = p;
        }
      }
      bool valid(DocumentPosition c) {
        if (next == null) return true;
        for (final sp in next.positions) {
          if (!_shown(sp, next)) continue;
          if (DocumentPosition(ch.spine, sp.node, sp.start) > c) return true;
        }
        return false;
      }

      final candidates = [?inFlow, ?outFlow];
      DocumentPosition? chosen;
      for (final c in candidates) {
        if (valid(c)) {
          chosen = c;
          break;
        }
      }
      chosen ??= candidates.isNotEmpty
          ? candidates.first
          : (page.start > previous ? page.start : previous);
      final after = ch.afterLast;
      if (after != null && after > previous && after < chosen) {
        chosen = after;
      }
      start = chosen;
    }
    final stored = start == page.start
        ? page
        : PageContent(
            paragraphs: page.paragraphs,
            items: page.items,
            positions: page.positions,
            clip: page.clip,
            background: page.background,
            start: start,
          );
    ch
      ..pages.add(stored)
      ..lastStart = start
      ..afterLast = _afterVisible(ch, page) ?? ch.afterLast;
    index.addPage(ch.spine, start.node, start.offset);
  }

  /// Por nó: 1 se está dentro de um float ou de uma célula de tabela
  /// (fora do fluxo para o início de página). Pré-ordem: o pai vem antes.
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

  /// O trecho [s] aparece dentro do recorte de [page] (um float cortado
  /// repete as posições das linhas das páginas anteriores, acima do
  /// recorte).
  static bool _shown(PositionSpan s, PageContent page) =>
      s.rect.bottom > page.clip.top + 0.01 &&
      s.rect.top < page.clip.bottom - 0.01;

  /// O ponto logo depois do último conteúdo visível de [page] (`null` sem
  /// posições).
  static DocumentPosition? _afterVisible(_Chapter ch, PageContent page) {
    var node = -1;
    var end = 0;
    for (final s in page.positions) {
      if (!_shown(s, page)) continue;
      if (s.node > node || (s.node == node && s.end > end)) {
        node = s.node;
        end = s.end;
      }
    }
    if (node < 0) return null;
    final tree = ch.input.document.tree;
    if (node >= tree.nodeCount) return null;
    if (tree.kindOf(node) == NodeKind.text) {
      final length = tree.textEndOf(node) - tree.textStartOf(node);
      if (end < length) return DocumentPosition(ch.spine, node, end);
      return DocumentPosition(ch.spine, node + 1, 0);
    }
    // Elemento (imagem): o primeiro nó depois da subárvore dele.
    for (var n = node; n >= 0; n = tree.parentOf(n)) {
      final next = tree.nextSiblingOf(n);
      if (next != -1) return DocumentPosition(ch.spine, next, 0);
    }
    return DocumentPosition(ch.spine, tree.nodeCount, 0);
  }

  void _finishChapter(_Chapter ch) {
    _flushPending(ch);
    ch.flow = null;
    index.completeChapter(ch.spine);
    if (!_window().chapters.contains(ch.spine)) {
      _chapters.remove(ch.spine);
      _disposePages(ch.pages);
    }
  }

  // ------------------------------------------------------- layout simples

  /// Layout simples do capítulo inteiro (uma unidade); se falhar, o
  /// capítulo fica com 0 páginas.
  void _runSimple(_Chapter ch) {
    try {
      final pages = _simpleLayout(ch);
      for (final p in pages) {
        _addPage(ch, p);
      }
    } on GalleyException {
      rethrow;
    } on Object catch (e) {
      _internalErrors[ch.spine] = true;
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.layoutInternalError,
          message:
              'erro interno no layout simples do capítulo ${ch.spine} '
              '(${e.runtimeType}); capítulo sem páginas',
          location: ch.input.document.path,
        ),
      );
      _disposePages(ch.dropPages());
      index.beginChapter(ch.spine);
    }
    ch.simple = false;
    _finishChapter(ch);
  }

  /// Cada nó de texto não vazio do corpo (ou do documento, sem `<head>`)
  /// vira um parágrafo de 16 px `serif`, sem estilo, empilhado em páginas
  /// (uma linha por página no mínimo). Iterativo.
  List<PageContent> _simpleLayout(_Chapter ch) {
    final tree = ch.input.document.tree;
    final area = ch.area;
    final style = TextStyleSpec(
      fontFamilies: ['serif', ...config.fonts.fallbackFamilies],
      fontSize: kSimpleLayoutFontSize,
    );
    final out = _SimplePages(ch.spine, area);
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
          out.add(n, _measurer.layout(spec, area.width));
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

  /// Refaz o layout do capítulo [spine] (descarregado) inteiro, sem
  /// orçamento e sem mexer no índice; as páginas ficam guardadas até o
  /// próximo [step] que o deixe fora da janela.
  Future<_Chapter?> _relayout(int spine) async {
    final old = _chapters.remove(spine);
    if (old != null) _disposePages(old.dropPages());
    final ch = await _prepare(spine, quiet: true);
    if (ch == null) return null;
    // Capítulo que teve erro interno: as páginas do índice vieram do
    // layout simples, então o refazer também vem dele.
    if (_internalErrors[spine]) {
      ch
        ..simple = true
        ..flow = null;
    }
    try {
      if (ch.simple) {
        ch.pages.addAll(_simpleLayout(ch));
      } else {
        final flow = ch.flow!;
        for (var guard = 0; guard < 1 << 30; guard++) {
          final r = flow.unit();
          if (r is FlowPage) ch.pages.add(r.page);
          if (r is FlowEnd) break;
        }
      }
    } on GalleyException {
      rethrow;
    } on Object {
      // O primeiro layout já reportou; fica com o que houver.
    }
    ch.flow = null;
    // Os inícios guardados no índice valem (Revisão 4).
    final first = index.firstPageOfChapter(spine);
    final count = math.min(ch.pages.length, index.pageCountOf(spine));
    for (var i = 0; i < count; i++) {
      final start = index.startOf(first + i);
      final p = ch.pages[i];
      if (p.start != start) {
        ch.pages[i] = PageContent(
          paragraphs: p.paragraphs,
          items: p.items,
          positions: p.positions,
          clip: p.clip,
          background: p.background,
          start: start,
        );
      }
    }
    _chapters[spine] = ch;
    return ch;
  }

  PageContent _blankPage(int spine, DocumentPosition start) {
    final m = _margins[spine] ?? config.margins;
    return PageContent(
      paragraphs: const [],
      items: const [],
      positions: const [],
      clip: config.contentAreaFor(m),
      background: null,
      start: start,
    );
  }

  // ------------------------------------------------------------- internos

  /// Descarta os parágrafos de [pages] (cada um uma vez: um parágrafo
  /// partido aparece em duas páginas).
  static void _disposePages(List<PageContent> pages) {
    final seen = Set<MeasuredParagraph>.identity();
    for (final p in pages) {
      for (final paragraph in p.paragraphs) {
        if (seen.add(paragraph)) paragraph.dispose();
      }
    }
  }

  /// Uma operação por vez (um passo não corre junto com [page]).
  Future<T> _serial<T>(Future<T> Function() f) {
    final result = _tail.then((_) => f());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

final RegExp _controlSpace = RegExp('[\t\n\r\f]');

/// Estado de um capítulo em memória.
final class _Chapter {
  _Chapter(this.spine, this.input, this.area);

  final int spine;
  final ChapterInput input;

  /// Área de conteúdo (margens efetivas como origem).
  final LayoutRect area;
  FlowLayouter? flow;

  /// Refazer pelo layout simples (erro interno).
  bool simple = false;

  /// Páginas guardadas (todas as do capítulo, em ordem).
  final List<PageContent> pages = [];

  /// Início da última página registrada.
  DocumentPosition? lastStart;

  /// Ponto logo depois do último conteúdo visível já registrado.
  DocumentPosition? afterLast;

  /// A última página recebida, esperando a seguinte para entrar no
  /// índice.
  PageContent? pending;

  /// Nós fora do fluxo (float, célula), calculados uma vez.
  Uint8List? outOfFlow;

  /// Esquece as páginas (devolve as que precisam de descarte).
  List<PageContent> dropPages() {
    final all = [...pages, ?pending];
    pages.clear();
    pending = null;
    lastStart = null;
    afterLast = null;
    return all;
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

/// Montagem das páginas do layout simples.
final class _SimplePages {
  _SimplePages(this.spine, this.area);

  final int spine;
  final LayoutRect area;
  final List<PageContent> pages = [];
  List<MeasuredParagraph> _paragraphs = [];
  List<PaintItem> _items = [];
  List<PositionSpan> _positions = [];
  DocumentPosition? _start;
  double _y = 0;

  void add(int node, MeasuredParagraph p) {
    var first = -1;
    var count = 0;
    var origin = 0.0;
    void close() {
      if (count == 0) return;
      final index = _paragraphs.length;
      _paragraphs.add(p);
      _items.add(TextLinesItem(index, first, count, area.left, origin));
      count = 0;
    }

    for (var i = 0; i < p.lineCount; i++) {
      final line = p.lineAt(i);
      if (_y + line.height > area.height + 0.01 && _positions.isNotEmpty) {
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
        items: _items,
        positions: _positions,
        clip: area,
        background: null,
        start: _start ?? DocumentPosition(spine, 0, 0),
      ),
    );
    _paragraphs = [];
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
