/// The reader's public controller: opens the book, publishes the state and
/// the events, navigates, and changes preferences and layout. The engine
/// sits behind it, in internal types.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/diagnostics/limited_diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/data/isolate_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/data/scheduler_frame_driver.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/estimate_job.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_image.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/domain/saved_position.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart'
    show normalizeAlignment;
import 'package:galley/src/features/reader/domain/spine_titles.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reader/presentation/anchors/anchor_resolver.dart';
import 'package:galley/src/features/reader/presentation/search/galley_search.dart';
import 'package:galley/src/features/reader/presentation/speech/sentence_reader.dart';
import 'package:galley/src/features/reader/presentation/third_party_licenses.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/domain/highlight_colors.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/presentation/reader_selection.dart';
import 'package:galley/src/features/style/domain/preference_validation.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

/// Cria a fonte de capítulos de um livro (o worker).
typedef ChapterSourceFactory = Future<ChapterSource> Function(
  EpubBook book,
  ReaderPreferences preferences,
  StyleEnvironment environment,
);

Future<ChapterSource> _spawnWorker(
  EpubBook book,
  ReaderPreferences preferences,
  StyleEnvironment environment,
) => IsolateChapterSource.spawn(
  book,
  preferences: preferences,
  environment: environment,
);

/// As dependências trocáveis (só os testes trocam).
final class _Deps {
  const _Deps({
    this.measurer,
    this.driver,
    this.paintFactory,
    this.sourceFactory,
    this.clock,
    this.hyphenators,
    this.fontLoader,
    this.fontCache,
    this.imageCacheMaxBytes,
  });

  final TextMeasurer? measurer;
  final FrameDriver? driver;
  final PaintParagraphFactory? paintFactory;
  final ChapterSourceFactory? sourceFactory;
  final LayoutClock? clock;
  final HyphenatorPool? hyphenators;
  final FontLoader? fontLoader;
  final FontLoadCache? fontCache;
  final int? imageCacheMaxBytes;
}

/// O livro aberto e o motor montado sobre ele.
final class _Book {
  _Book({
    required this.token,
    required this.book,
    required this.source,
    required this.paginator,
    required this.scheduler,
    required this.store,
    required this.session,
    required this.readings,
    required this.estimate,
    required this.pictures,
    required this.images,
    required this.newProvider,
    required this.preferences,
    required this.environment,
  });

  final int token;
  final EpubBook book;
  final ChapterSource source;
  final BookPaginator paginator;
  final LayoutScheduler scheduler;
  final PageStore store;
  final ReaderSession session;
  final ReadingCache readings;
  final EstimateJob estimate;
  final PagePictureCache pictures;
  final DecodedImageCache images;
  final List<StreamSubscription<Object?>> subscriptions = [];

  /// Pausa o vigia do worker com o app oculto (só sobre uma
  /// `SupervisedChapterSource` e com o binding iniciado); solto ao fechar.
  AppLifecycleListener? lifecycle;

  /// Um provedor de capítulos novo sobre a fonte, com as amarrações do
  /// paginador (prioridade, falha fatal, paletas).
  final ChapterProvider Function() newProvider;

  /// O provedor do estilo atual dado ao paginador (`null`: o com que ele
  /// nasceu). Depois de um `restyle` de métricas, um novo (as pré-buscas
  /// do antigo são do estilo velho); depois de um só de cor, o mesmo serve.
  ChapterProvider? provider;

  /// Preferências e ambiente do último `restyle` aplicado ao worker.
  ReaderPreferences preferences;
  StyleEnvironment environment;

  int generation = 0;
  int colorGeneration = 0;

  /// A configuração de cada geração de layout que ainda pode estar na tela
  /// (a vista segue a geração mostrada até a nova ficar pronta).
  final Map<int, LayoutConfig> configs = {};

  bool failed = false;

  /// Completa quando o livro fecha (os leitores de frase pendentes falham
  /// com [BookClosedException]).
  final Completer<void> closed = Completer<void>();

  /// O que o `GalleyNoteView` usa deste livro.
  late final NoteLayoutKit noteKit;
}

/// O que o `GalleyNoteView` usa do livro aberto (interno): a sessão (o
/// cache de fragmentos, os links), o texto de leitura, o agendador do
/// livro (as fatias da nota), a fonte (paletas), as imagens, a pintura, o
/// relógio e os diagnósticos, e um paginador de um capítulo só montado
/// com as mesmas dependências do livro ([paginatorFor]).
@internal
final class NoteLayoutKit {
  NoteLayoutKit._({
    required this.session,
    required this.readings,
    required this.scheduler,
    required this.source,
    required this.images,
    required this.paintFactory,
    required this.clock,
    required this.sink,
    required this.bookLanguage,
    required this.bookFingerprint,
    required this.spineOf,
    required this.releaseEpoch,
    required this._colorGeneration,
    required this._config,
    required this._targetConfig,
    required this._paginatorFor,
  });

  /// A sessão do livro.
  final ReaderSession session;

  /// O texto de leitura (a tabela de links do capítulo da nota).
  final ReadingCache readings;

  /// O agendador do livro: a nota é paginada e montada nas fatias dele.
  final LayoutScheduler scheduler;

  /// A fonte de capítulos (a paleta da nota depois de uma troca de tema).
  final ChapterSource source;

  /// O cache de imagens do livro.
  final DecodedImageCache images;

  /// A fábrica dos parágrafos de pintura.
  final PaintParagraphFactory paintFactory;

  /// O relógio das fatias.
  final LayoutClock clock;

  /// Os diagnósticos do controller.
  final DiagnosticSink sink;

  /// Idioma do livro (`dc:language`).
  final String? bookLanguage;

  /// `EpubBook.contentFingerprint` do livro.
  final String bookFingerprint;

  /// O capítulo de uma posição, ou `null` se ela não é do livro.
  final int? Function(DocumentPosition position) spineOf;

  /// Devolve ao worker a época de um fragmento que não está mais em uso.
  final void Function(int styleEpoch) releaseEpoch;

  final int Function() _colorGeneration;
  final LayoutConfig Function() _config;
  final LayoutConfig Function() _targetConfig;
  final BookPaginator Function(ChapterInput, int, LayoutConfig) _paginatorFor;

  /// A geração de cor da loja (0 até a primeira troca só de tema).
  int get colorGeneration => _colorGeneration();

  /// A configuração de layout do livro (a da vista na tela).
  LayoutConfig get config => _config();

  /// A configuração que o app pediu, também antes de a vista na tela segui-la
  /// (a página girou, e o livro ainda repagina).
  LayoutConfig get targetConfig => _targetConfig();

  /// Um paginador de um capítulo só (o fragmento [input], saído do item
  /// [spine]) com [config], sobre as dependências do livro (medidor,
  /// hifenização, fontes, recursos e tamanhos das imagens pelo worker). As
  /// margens do `@page` da editora não valem no fragmento (só as de
  /// [config]).
  BookPaginator paginatorFor(
    ChapterInput input,
    int spine,
    LayoutConfig config,
  ) {
    final error = debugPaginatorError;
    if (error != null) throw error;
    return _paginatorFor(input, spine, config);
  }

  /// Se dado, [paginatorFor] lança isto.
  @visibleForTesting
  Object? debugPaginatorError;
}

/// [input] sem as margens do `@page` (a nota não é uma página do livro).
ChapterInput _withoutPageMargins(ChapterInput input) {
  final known = input.summary ?? ChapterSummary.of(input);
  return ChapterInput(
    document: input.document,
    styled: input.styled,
    boxes: input.boxes,
    colors: input.colors,
    styleEpoch: input.styleEpoch,
    summary: ChapterSummary(
      styleHash: known.styleHash,
      nodeCount: known.nodeCount,
      pageMargins: null,
      rootFontSize: known.rootFontSize,
    ),
  );
}

/// Tentativas seguidas de aplicar preferências/layout que caem sem ser
/// fatais (`WorkerFailedException(fatal: false)`) antes de o leitor falhar
/// com `ReaderFailed`.
@internal
const int kMaxChangeAttempts = 3;

/// Recuo antes da primeira nova tentativa; dobra a cada falha seguida.
@internal
const Duration kChangeRetryDelay = Duration(milliseconds: 100);

/// The reader's controller: one open book at a time, an immutable state
/// ([value], a [ReaderState]) and a stream of events ([events]).
///
/// Create one, pass it to a `GalleyReader`, and call [open]. Call [dispose]
/// when done; the `EpubBook` stays yours to close afterwards.
///
/// - [open]: the state goes to `opening`. A saved position is checked against
///   the spine (by `href`; a missing item falls back to the start of the
///   nearest chapter with a `reader.positionMismatch` diagnostic). Without the
///   reader's size (the `GalleyReader` reports it), the opening waits for it.
///   Once the requested page and its painting paragraphs are ready, the state
///   becomes `ready` and a `PageChanged` is emitted (`restore` with a saved
///   position, otherwise `program`).
/// - Navigation ([next], [previous], [goTo], [goToSpine], [goToTocEntry]):
///   the current page stays on screen until the requested one is ready; after
///   about 300 ms the state reports `isRepaginating`. Requests made before the
///   page is ready are merged (the last one wins). At the edge of the book,
///   nothing happens.
/// - [preferences] and [layout]: invalid values are reported as
///   `reader.invalidPreference`. A color-only change keeps the layout and
///   swaps the colors in slices (the old `Picture` stays on screen until the
///   new one is ready); anything else repaginates while keeping the position.
/// - Failures: only a `GalleyException` reaches the state (as `ReaderFailed`);
///   anything recoverable becomes a diagnostic (at most 20 per code, plus a
///   summary on [dispose] or on the next [open]).
/// - Licenses: creating a controller registers the notices of the bundled
///   third-party components with Flutter's `LicenseRegistry`, once per
///   isolate, so they appear on the app's licenses page.
///
/// Testing: in `testWidgets` the fake clock hangs against the real worker
/// isolate, so tests that open a book must run on the live binding
/// (`LiveTestWidgetsFlutterBinding`) or inside `tester.runAsync`. Likewise
/// [next] and [goToSpine] only complete as frames are pumped.
class GalleyController extends ChangeNotifier
    implements ValueListenable<ReaderState> {
  /// Creates a controller with the given [layout] and [preferences].
  ///
  /// Recoverable problems are reported to [diagnostics]; a sink that throws
  /// does not bring the reader down. [imageDecoder] is an optional hook for
  /// image formats Flutter cannot decode.
  GalleyController({
    GalleyLayout layout = const GalleyLayout(),
    ReaderPreferences preferences = ReaderPreferences.none,
    DiagnosticSink? diagnostics,
    GalleyImageDecoder? imageDecoder,
  }) : this._(
         layout: layout,
         preferences: preferences,
         diagnostics: diagnostics,
         imageDecoder: imageDecoder,
         deps: const _Deps(),
       );

  GalleyController._({
    required this._layout,
    required ReaderPreferences preferences,
    required DiagnosticSink? diagnostics,
    required this._imageDecoder,
    required this._deps,
  }) : _sink = LimitedDiagnosticSink(
         _SafeSink(diagnostics ?? const NullDiagnosticSink()),
       ) {
    // Avisos de terceiros na tela de licenças: só a partir do primeiro
    // controller, uma vez por isolate (guarda estática).
    registerThirdPartyLicenses();
    _preferences = sanitizePreferences(preferences, _sink);
    _engine = ReaderEngine(
      onViewport: _attachViewport,
      paintContext: _paintContextFor(_preferences),
    );
  }

  GalleyLayout _layout;
  late ReaderPreferences _preferences;
  final LimitedDiagnosticSink _sink;
  final GalleyImageDecoder? _imageDecoder;
  final _Deps _deps;
  late final ReaderEngine _engine;

  ReaderState _value = ReaderState.initial;
  final StreamController<ReaderEvent> _events =
      StreamController<ReaderEvent>.broadcast();

  _Book? _book;

  /// Conta as aberturas: o trabalho de uma abertura superada (outro
  /// `open` ou `dispose`) é largado.
  int _token = 0;

  /// Completa quando a abertura em andamento sai de `opening` (ou foi
  /// superada, ou espera o tamanho).
  Completer<void>? _opening;

  /// Completa quando a sessão da abertura em andamento existe (ou a
  /// abertura acabou sem ela).
  Completer<void>? _sessionCreated;

  /// Completa quando chega um tamanho útil (ver [_usable]).
  Completer<void>? _viewportArrived;

  double _width = double.nan;
  double _height = double.nan;
  double _dpr = 1;
  bool _hasViewport = false;

  /// Há tamanho informado e a área de conteúdo dele, com o layout em
  /// vigor, é útil (`kMinUsableContentExtent`).
  bool get _usable =>
      _hasViewport &&
      hasUsableContentArea(layoutConfigOf(_layout, _width, _height));

  void _completeArrival() {
    final arrived = _viewportArrived;
    _viewportArrived = null;
    if (arrived != null && !arrived.isCompleted) arrived.complete();
  }

  /// Conta os pedidos de navegação (um `goToTocEntry` que espera o worker
  /// é largado se outro pedido chegou).
  int _navigation = 0;

  bool _changesRunning = false;
  bool _changesDirty = false;

  /// Falhas não fatais seguidas ao aplicar mudanças (zera num sucesso).
  int _changeFailures = 0;

  /// Nova tentativa agendada depois de uma falha não fatal.
  Timer? _changeRetry;
  bool _disposed = false;

  /// The current state.
  @override
  ReaderState get value => _value;

  /// Page changes, interactions and taps, delivered asynchronously.
  Stream<ReaderEvent> get events => _events.stream;

  /// The preferences in effect (already validated).
  ReaderPreferences get preferences => _preferences;

  /// Replaces the preferences. Invalid values (non-finite, size <= 0) are
  /// discarded with a `reader.invalidPreference` diagnostic; consecutive
  /// changes are merged (the last one wins).
  set preferences(ReaderPreferences value) {
    if (_disposed) return;
    final sanitized = sanitizePreferences(value, _sink);
    if (sanitized == _preferences) return;
    _preferences = sanitized;
    if (_book == null) _engine.paintContext = _paintContextFor(sanitized);
    _requestChanges();
  }

  /// The layout in effect.
  GalleyLayout get layout => _layout;

  /// Replaces the layout (mode, margins, ...); repaginates while keeping the
  /// position.
  set layout(GalleyLayout value) {
    if (_disposed || value == _layout) return;
    _layout = value;
    if (_usable) _completeArrival();
    _requestChanges();
  }

  // --------------------------------------------------------------- abrir

  /// Opens [book] at position [at] (as saved with `DocumentPosition.toJson`),
  /// or at the start.
  ///
  /// In [ReadingMode.scroll], [alignment] is where the line of [at] lands, by
  /// the rules of [goTo]: pass the `ReaderState.resumeAlignment` saved with the
  /// position to get the line back at the same height. Without it the line
  /// lands at the top. It is ignored without [at], and when the book no longer
  /// has the chapter or the element of [at]: the reader then opens at the start
  /// of a chapter. An offset past the end of the text becomes the end of it,
  /// and [alignment] still applies.
  ///
  /// Discards the previous book; [book] stays the app's and is not closed
  /// here. The future completes when the reader is ready or has failed, or
  /// right away if the reader area has no size yet (the opening then
  /// continues once the `GalleyReader` reports it). Failures never throw from
  /// here: they arrive only through `ReaderFailed` in [value].
  Future<void> open(
    EpubBook book, {
    DocumentPosition? at,
    double alignment = 0,
  }) {
    if (_disposed) return Future.value();
    _closeBook();
    final token = ++_token;
    _navigation++;
    final hrefs = [for (final s in book.spine.items) s.item.path];
    final DocumentPosition anchor;
    var height = 0.0;
    if (at != null) {
      final saved = resolveSavedPosition(at, hrefs, sink: _sink);
      anchor = saved.position;
      // Noutro lugar do livro, a altura era a da linha que não existe mais.
      if (saved.exact) height = normalizeAlignment(alignment);
    } else {
      anchor = DocumentPosition(0, 0, 0, href: hrefs.firstOrNull);
    }
    final origin = at != null
        ? PageChangeOrigin.restore
        : PageChangeOrigin.program;
    final opening = _opening = Completer<void>();
    _sessionCreated = Completer<void>();
    _setValue(
      ReaderState(
        status: const ReaderOpening(),
        position: hrefs.isEmpty ? null : anchor,
      ),
    );
    unawaited(_start(token, book, anchor, origin, height));
    return opening.future;
  }

  Future<void> _start(
    int token,
    EpubBook book,
    DocumentPosition anchor,
    PageChangeOrigin origin,
    double alignment,
  ) async {
    // Os desta abertura (um `open` seguinte cria outros).
    final created = _sessionCreated;
    try {
      while (!_usable) {
        // Sem tamanho útil: o open devolve e a abertura espera o primeiro.
        _completeOpening(token);
        final arrived = _viewportArrived ??= Completer<void>();
        await arrived.future;
        if (_stale(token)) return;
      }
      // O worker não vê as cores de destaque (só repintura, nunca estilo).
      final preferences = _withoutHighlightColors(_preferences);
      final config = layoutConfigOf(_layout, _width, _height);
      final environment = _environmentOf(config, preferences);
      final ChapterSource source;
      try {
        source = await (_deps.sourceFactory ?? _spawnWorker)(
          book,
          preferences,
          environment,
        );
      } on GalleyException catch (e) {
        if (!_stale(token)) _fail(token, e);
        return;
      } on Object catch (e) {
        if (!_stale(token)) {
          _fail(
            token,
            WorkerFailedException('Failed to create the worker: $e'),
          );
        }
        return;
      }
      if (_stale(token)) {
        unawaited(_quietly(source.dispose()));
        return;
      }
      _mount(token, book, source, config, preferences, environment);
      final b = _book!;
      // Os ouvintes do estado podem fechar o livro já na primeira
      // publicação.
      b.session.start(anchor, origin: origin, alignment: alignment);
      if (created != null && !created.isCompleted) created.complete();
      if (_stale(token)) return;
      unawaited(b.estimate.start().catchError((Object _) {}));
      // O tamanho, as preferências ou o layout mudaram durante a criação.
      _requestChanges();
    } finally {
      // Sem sessão (falhou ou foi superada): quem esperava por ela segue.
      if (created != null && !created.isCompleted) created.complete();
    }
  }

  /// Monta paginador, agendador, estimativa, loja e sessão sobre [source]
  /// (a amarração da Task 16: o paginador lê a prioridade do agendador).
  void _mount(
    int token,
    EpubBook book,
    ChapterSource source,
    LayoutConfig config,
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) {
    final clock = _deps.clock ?? StopwatchClock();
    final measurer = _deps.measurer ?? const FlutterTextMeasurer();
    final pool = _deps.hyphenators ?? HyphenatorPool.process;
    late final LayoutScheduler scheduler;
    late final PageStore store;
    final pictures = PagePictureCache(sink: _sink);
    final images = DecodedImageCache(
      read: source.resource,
      decoder: _imageDecoder,
      mediaTypeOf: (path) => book.manifestItemByPath(path)?.mediaType,
      sink: _sink,
      maxBytes: _deps.imageCacheMaxBytes ?? kImageCacheMaxBytes,
    );
    ChapterProvider provider() => chapterProviderOver(
      source,
      pool,
      priorityOf: (s) => scheduler.priorityOf(s),
      onFatal: (e) => _fail(token, e),
      onInput: (s, input) => store.rememberInput(s, input),
      // A época de uma pré-busca descartada não pôs página nenhuma.
      release: source is SupervisedChapterSource ? source.release : null,
      chapterCount: book.spine.items.length,
      bookLanguage: book.metadata.language,
      sink: _sink,
    );
    final paginator = buildPaginator(
      book: book,
      source: source,
      pool: pool,
      config: config,
      measurer: measurer,
      priorityOf: (s) => scheduler.priorityOf(s),
      onFatal: (e) => _fail(token, e),
      onInput: (s, input) => store.rememberInput(s, input),
      sink: _sink,
      clock: clock,
      fontLoader: _deps.fontLoader ?? const FlutterFontLoader(),
      fontCache: _deps.fontCache,
    );
    paginator.onPublishedReset = (spine) => _onPublishedReset(token, spine);
    scheduler = LayoutScheduler(
      paginator: paginator,
      driver: _deps.driver ?? SchedulerFrameDriver(),
      source: source,
      clock: clock,
      sink: _sink,
    );
    store = PageStore(
      paginator: paginator,
      source: source,
      scheduler: scheduler,
      pictures: pictures,
      images: images,
      factory: _deps.paintFactory ?? const FlutterPaintParagraphFactory(),
      clock: clock,
      sink: _sink,
      paintContext: _engine.paintContext,
      devicePixelRatio: _dpr,
    );
    late final ReaderSession session;
    final estimate = EstimateJob(
      source: source,
      paginator: paginator,
      measurer: measurer,
      config: () => paginator.config,
      fonts: () => paginator.config.fonts,
      schedule: scheduler.addIdleWork,
      onEstimate: scheduler.estimatesChanged,
      onStatsDone: () => session.tocStatsDone(),
    );
    final readings = ReadingCache(source);
    session = ReaderSession(
      paginator: paginator,
      scheduler: scheduler,
      pages: store,
      spine: book.spine.items,
      manifest: book.manifest,
      toc: book.navigation.toc,
      onStateChanged: () => _onSessionState(token),
      onProgressKnown: () {
        if (!_stale(token)) notifyListeners();
      },
      onViewChanged: _engine.viewChanged,
      sink: _sink,
      readings: readings,
      onSelectionChanged: (s) => _onSelection(token, s),
      chapters: source,
      releaseEpoch: source is SupervisedChapterSource ? source.release : null,
      imageOf: readerImagesOf(book),
      bookFingerprint: book.contentFingerprint,
    );
    session.highlights = _highlights;
    _repaintHighlightColors(session, _preferences);
    final b = _book = _Book(
      token: token,
      book: book,
      source: source,
      paginator: paginator,
      scheduler: scheduler,
      store: store,
      session: session,
      readings: readings,
      estimate: estimate,
      pictures: pictures,
      images: images,
      newProvider: provider,
      preferences: preferences,
      environment: environment,
    );
    b.configs[0] = config;
    LayoutConfig targetConfig() {
      final target = layoutConfigOf(_layout, _width, _height);
      return hasUsableContentArea(target) ? target : paginator.config;
    }

    if (source is SupervisedChapterSource) {
      b.lifecycle = _watchLifecycle(source);
    }
    final paths = [for (final i in book.spine.items) i.item.path];
    b.noteKit = NoteLayoutKit._(
      session: session,
      readings: readings,
      scheduler: scheduler,
      source: source,
      images: images,
      paintFactory: _deps.paintFactory ?? const FlutterPaintParagraphFactory(),
      clock: clock,
      sink: _sink,
      bookLanguage: book.metadata.language,
      bookFingerprint: book.contentFingerprint,
      spineOf: (p) => spineIndexOf(p, paths),
      releaseEpoch: source is SupervisedChapterSource ? source.release : (_) {},
      colorGeneration: () => store.colorGeneration,
      config: () => _engine.shownLayoutConfig ?? paginator.config,
      targetConfig: targetConfig,
      paginatorFor: (input, spine, fragmentConfig) => BookPaginator(
        chapterCount: 1,
        holdsWhole: true,
        provider: (_) async {
          try {
            await pool.ensure(
              await hyphenationLanguagesOf(
                source,
                spine,
                input,
                bookLanguage: book.metadata.language,
              ),
            );
          } on Object {
            // Sem os idiomas: o fragmento sai sem hifenizar neles.
          }
          return _withoutPageMargins(input);
        },
        measurer: measurer,
        config: fragmentConfig,
        resources: source.resource,
        imageSizes: (paths, _) => source.imageSizes(paths.toList()),
        hyphenators: pool.lookup,
        bookLanguage: book.metadata.language,
        direction: book.spine.direction,
        sink: _sink,
        clock: clock,
        fonts: FontRegistry(
          _deps.fontLoader ?? const FlutterFontLoader(),
          source.resource,
          sink: _sink,
          cache: _deps.fontCache ?? FontLoadCache.process,
          digest: source.digest,
        ),
      ),
    );
    b.subscriptions
      ..add(source.diagnostics.listen((d) => _onWorkerDiagnostic(token, d)))
      ..add(session.events.listen(_forward));
    // Pedido a cada pintura do bloco de aviso: o sumário é lido uma vez por
    // item, e o mapa dos caminhos, uma vez, no primeiro título.
    final titles = <int, String?>{};
    late final spineOfPath = spineIndexByPath(book.spine.items, book.manifest);
    _engine.install(
      ReaderEngineParts(
        session: session,
        readings: b.readings,
        pages: store,
        pictures: pictures,
        images: images,
        config: () => paginator.config,
        configOf: (g) => b.configs[g],
        targetConfig: targetConfig,
        titleOf: (spine) => titles.putIfAbsent(
          spine,
          () => spineTitle(
            book.navigation.toc,
            paths,
            spine,
            spineOfPath: spineOfPath,
          ),
        ),
        direction: book.spine.direction,
        bookLanguage: book.metadata.language,
        paginator: paginator,
        scheduler: scheduler,
        layoutChanges: scheduler.changes,
      ),
    );
  }

  void _onSelection(int token, ReaderSelection? selection) {
    if (_stale(token)) return;
    _selection.value = selection;
  }

  void _forward(ReaderEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _onSessionState(int token) {
    final b = _book;
    if (b == null || b.token != token || _disposed) return;
    _setValue(b.session.state);
    final status = b.session.state.status;
    if (status is ReaderReady || status is ReaderFailed) {
      _completeOpening(token);
    }
  }

  void _onWorkerDiagnostic(int token, Diagnostic d) {
    if (_stale(token)) return;
    _sink.report(d);
    if (d.code == DiagnosticCodes.readerWorkerFailed) {
      _fail(token, WorkerFailedException(d.message));
    }
  }

  /// O leitor não pode continuar: `ReaderFailed`, agendador parado (as
  /// páginas na tela ficam).
  void _fail(int token, GalleyException error) {
    if (_stale(token)) return;
    final b = _book;
    if (b != null) {
      if (b.failed) return;
      b.failed = true;
      _search?.fail(error);
      _search = null;
      b.scheduler.dispose();
      b.session.fail(error);
    } else {
      if (_value.status is ReaderFailed) return;
      _setValue(_value.copyWith(status: ReaderFailed(error)));
    }
    _completeOpening(token);
  }

  void _completeOpening(int token) {
    if (token != _token) return;
    final opening = _opening;
    if (opening != null && !opening.isCompleted) opening.complete();
  }

  bool _stale(int token) => _disposed || token != _token;

  /// Liga o vigia de [source] ao ciclo de vida do app: fora de `resumed`,
  /// o prazo não corre (o SO pode congelar o processo). Aplica já o estado
  /// atual (o livro pode abrir com o app oculto). `null` sem binding (o
  /// controller usado fora de um app Flutter).
  AppLifecycleListener? _watchLifecycle(SupervisedChapterSource source) {
    // O Flutter não tem um "binding existe?" fora da depuração
    // (`BindingBase.debugBindingType` só vale com asserts): o getter
    // `instance` lança sem binding. Em depuração, `checkInstance` lança
    // `FlutterError`; em release, o `instance!` lança `TypeError`. Só essas
    // duas são a ausência do binding; qualquer outra coisa sobe.
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } on FlutterError {
      return null;
    } on TypeError {
      return null;
    }
    void apply(AppLifecycleState? state) {
      // Sem estado ainda (antes do 1º aviso da plataforma): visível.
      if (state == null || state == AppLifecycleState.resumed) {
        source.resumeWatchdog();
      } else {
        source.pauseWatchdog();
      }
    }

    apply(binding.lifecycleState);
    return AppLifecycleListener(binding: binding, onStateChange: apply);
  }

  /// Descarta o livro aberto (sessão, agendador, loja, paginador, caches e
  /// worker).
  void _closeBook() {
    final opening = _opening;
    if (opening != null && !opening.isCompleted) opening.complete();
    final created = _sessionCreated;
    if (created != null && !created.isCompleted) created.complete();
    _changeRetry?.cancel();
    _changeRetry = null;
    _changeFailures = 0;
    final b = _book;
    _book = null;
    if (b == null) return;
    _search?.fail(const BookClosedException());
    _search = null;
    _selection.value = null;
    _engine.install(null);
    for (final s in b.subscriptions) {
      unawaited(s.cancel());
    }
    b.lifecycle?.dispose();
    b.closed.complete();
    b.session.dispose();
    b.readings.dispose();
    b.scheduler.dispose();
    b.store.dispose();
    // Depois da loja (que solta as retenções): os parágrafos medidos saem.
    b.paginator.dispose();
    b.pictures.dispose();
    b.images.dispose();
    unawaited(_quietly(b.source.dispose()));
    _sink.flush();
  }

  // ------------------------------------------------------------ navegação

  /// Goes to the next view (page, or spread in side-by-side mode).
  Future<void> next() => _turn(1);

  /// Goes to the previous view.
  Future<void> previous() => _turn(-1);

  Future<void> _turn(int delta) {
    _navigation++;
    return _withBook((b) => b.session.turn(delta, PageChangeOrigin.program));
  }

  /// The document position under [viewportPoint], in the coordinate space of
  /// the `GalleyReader` area, using the last geometry the views registered.
  ///
  /// Returns `null` if the point falls on no page (between the pages of a
  /// spread, outside the area) or the page has no text. With the book closed
  /// or the controller disposed, returns `null` (it does not throw).
  DocumentPosition? positionAt(Offset viewportPoint) =>
      _book?.session.positionAt(viewportPoint);

  /// The boxes of the range `[start, end)` on the visible pages, in the
  /// coordinate space of the `GalleyReader` area (in side-by-side mode, those
  /// on the right page are offset by `pageWidth + spreadGap`).
  ///
  /// Returns an empty list for a range outside the visible pages, a closed
  /// book or a disposed controller.
  List<Rect> rectsFor(DocumentPosition start, DocumentPosition end) =>
      _book?.session.rectsFor(start, end) ?? const [];

  /// The reading progress at [position], from 0 to 1 across the book, without
  /// going there: for a list of bookmarks, highlights or search results.
  ///
  /// It is the calculation behind [ReaderState.progress]: the pages before the
  /// one that shows [position], over the total. With the reader at rest,
  /// `progressOf(value.position!)` equals `value.progress` once it is known.
  /// An estimate while [ReaderState.pageIsEstimate].
  ///
  /// Returns `null` when there is no answer yet, never a guess: until the page
  /// estimate of the whole book arrives, soon after opening (or the whole book
  /// is laid out, if that comes first). Also returns `null` without an open
  /// book (none, still opening, failed to open, closed, disposed) and for a
  /// position that is not in the book. The chapter is found as in [chapterOf].
  ///
  /// This controller notifies its listeners when the answer stops being `null`
  /// and when the layout of the book completes
  /// ([ReaderState.layoutComplete]): ask again then. In between, the answer can
  /// get more precise without a notification, as chapters away from the screen
  /// are laid out.
  ///
  /// Limits:
  ///
  /// - Every position in a chapter not laid out yet gives the progress of the
  ///   start of that chapter. In one partly laid out, a position past the
  ///   pages that are ready gives the end of those pages.
  /// - The precision is one page (in scroll mode, one screen). In side-by-side
  ///   mode, [ReaderState.progress] is that of the first page of the pair, so
  ///   a position on the second page gives one page more.
  /// - In scroll mode, a jump can leave its target below the top of the screen
  ///   (near the end of the book, for instance). The target can then give more
  ///   than [ReaderState.progress], which is that of the top.
  /// - During a repagination [ReaderState.progress] can stay at its previous
  ///   value while this method already answers for the new layout.
  ///
  /// It does not navigate, emit events or diagnostics, or ask the worker for
  /// anything. The cost grows with the number of chapters, not with the size
  /// of the book.
  double? progressOf(DocumentPosition position) =>
      _book?.session.progressOf(position);

  /// The chapter of the text at [position], without going there: its file, and
  /// the last table-of-contents entry that starts at or before it.
  ///
  /// `chapterOf(value.position!)` can be the chapter before `value.chapter`,
  /// which is the one that starts on the page on screen ([ReaderState.chapter]).
  ///
  /// [ReaderChapter.tocEntry] is `null` for a moment after opening in a file
  /// whose entries have a fragment (`chapter.xhtml#part2`), until the worker has
  /// read that file. This controller notifies its listeners when all files have
  /// been read: ask again then. If the reader fails before that, it stays `null`
  /// in the files not read.
  ///
  /// A file with no entry takes the last one of the closest earlier file that
  /// has any. While that file has not been read, this is a guess, not `null`:
  /// its last entry in the order of the table of contents, which is the wrong
  /// one if that order is not the order of the text. It is corrected when the
  /// file is read; if the reader fails before that, it stays.
  ///
  /// It does not depend on the layout: it answers as soon as the book is open.
  /// The `href` of the position wins over its index, as in [goTo]; without an
  /// `href`, the index is used. Unlike [goTo], an `href` that is not in the
  /// book gives `null` instead of the nearest chapter, which would be the
  /// wrong name to show.
  ///
  /// Also returns `null` without an open book (none, still opening, failed to
  /// open, closed, disposed) and for an index outside the spine. It does not navigate, emit
  /// events or diagnostics, or ask the worker for anything.
  ReaderChapter? chapterOf(DocumentPosition position) =>
      _book?.session.chapterAt(position);

  // ------------------------------------------------------------ marcações

  List<Highlight> _highlights = const [];

  /// The highlights drawn by Galley, in the given order (the last one is on
  /// top and is the first one reported in a `HighlightTapped`).
  List<Highlight> get highlights => _highlights;

  /// Replaces the whole list of highlights; this is the only way to change
  /// them, so to add or remove one, assign the updated list.
  ///
  /// Each highlight lives in the chapter of its start: an end in another
  /// chapter is cut at the end of the chapter, and a position outside the
  /// text moves to the nearest visible point. Both cases report
  /// `reading.positionOutOfText`, once per highlight, when the chapter is
  /// loaded. Only the layers repaint.
  set highlights(List<Highlight> value) {
    if (_disposed) return;
    _highlights = List.unmodifiable(value);
    _book?.session.highlights = _highlights;
  }

  // ------------------------------------------------------------ seleção

  /// Não é descartado no [dispose]: um ouvinte do app pode sair depois do
  /// controller.
  final ValueNotifier<ReaderSelection?> _selection = ValueNotifier(null);

  /// The current text selection, or `null`: its two ends, the reading text
  /// between them, the anchor rectangle (the union of the visible boxes of the
  /// selection, in the coordinate space of the `GalleyReader`; [Rect.zero] if
  /// none of it is on screen, recomputed when the pages on screen change), and
  /// whether the user is still adjusting it.
  ///
  /// A selection never crosses chapters and survives repagination, theme and
  /// rotation changes; closing the book clears it.
  ValueListenable<ReaderSelection?> get selection => _selection;

  /// Selects from [start] to [end] (in either order), in the chapter of the
  /// first one.
  ///
  /// An end in another chapter stops at the end of the chapter, and a position
  /// outside the text moves to the nearest visible point; both report
  /// `reading.positionOutOfText`. If the chapter text is not yet in the main
  /// isolate, [selection] changes when it arrives from the worker. Does
  /// nothing without an open book. Throws [ArgumentError] if [start] is in a
  /// chapter outside the spine.
  void select(DocumentPosition start, DocumentPosition end) {
    final b = _book;
    if (_disposed || b == null) return;
    final first = start <= end ? start : end;
    if (first.spineIndex < 0 || first.spineIndex >= b.book.spine.items.length) {
      throw ArgumentError.value(first, 'start', 'chapter outside the spine');
    }
    b.session.select(start, end);
  }

  /// Clears the selection.
  void clearSelection() => _book?.session.clearSelection();

  /// Reports an interaction the app handled itself (a key, a button, its own
  /// speech) as a [ReaderInteraction] on [events].
  ///
  /// It moves nothing: the position, the page and the selection stay as they
  /// are. Every [kind] except [InteractionKind.speech] also drops the pending
  /// answer to a link or note tap, as a tap does. Does nothing without an open
  /// book, with a failed reader or after [dispose].
  ///
  /// To count a key press as activity, report it before turning the page:
  /// `reportInteraction(InteractionKind.key)`, then [next].
  void reportInteraction(InteractionKind kind) {
    final b = _book;
    if (_disposed || b == null || b.failed) return;
    b.session.reportInteraction(kind);
  }

  /// The reading text between [start] and [end] (in either order), so the app
  /// can check the passage of a saved highlight. Asks the worker for the
  /// chapter text if it is not yet in the main isolate.
  ///
  /// Either position, when it does not fall on visible text (hidden
  /// content, a node past the end of the chapter), is moved to the nearest
  /// visible point, and the call reports a `reading.positionOutOfText`
  /// warning to the diagnostics sink, once per call.
  ///
  /// - [start] and [end] in different chapters: throws [ArgumentError] right
  ///   at the call (a range never crosses chapters).
  /// - Controller disposed or book closed, before or during the call: fails
  ///   with [BookClosedException].
  Future<String> textBetween(DocumentPosition start, DocumentPosition end) {
    if (start.spineIndex != end.spineIndex) {
      throw ArgumentError(
        'textBetween: start and end in different chapters ($start, $end)',
      );
    }
    final b = _book;
    if (_disposed || b == null) {
      return Future.error(const BookClosedException());
    }
    final spine = start.spineIndex;
    if (spine < 0 || spine >= b.book.spine.items.length) {
      throw ArgumentError.value(start, 'start', 'chapter outside the spine');
    }
    return _textBetween(b, start, end);
  }

  Future<String> _textBetween(
    _Book b,
    DocumentPosition start,
    DocumentPosition end,
  ) async {
    final reading = await _readingOf(b, start.spineIndex);
    final range = _clampRange(b, reading, start, end);
    if (range.adjusted) {
      _warn(
        DiagnosticCodes.readingPositionOutOfText,
        'textBetween($start, $end) does not fit in the text of chapter '
        '${reading.spine}; cut to ${range.start}..${range.end}.',
      );
    }
    return reading.text.textBetween(range.start, range.end);
  }

  /// O texto de [spine] pedido ao [ReadingCache]; livro fechado ou trocado
  /// durante a espera → [BookClosedException].
  Future<ChapterReading> _readingOf(_Book b, int spine) async {
    final ChapterReading reading;
    try {
      reading = await b.readings.get(spine);
    } on BookClosedException {
      rethrow;
    } on Object {
      if (_disposed || !identical(_book, b)) throw const BookClosedException();
      rethrow;
    }
    if (_disposed || !identical(_book, b)) throw const BookClosedException();
    return reading;
  }

  /// [a]..[b] cortado ao capítulo de [reading] (`clampToChapter`), com as
  /// posições salvas antes da 7a (`(br, 1)`) normalizadas para
  /// `(elemento, 0)` (regra [A]); uma ponta de outro capítulo não é
  /// normalizada (a árvore é a deste).
  ({DocumentPosition start, DocumentPosition end, bool adjusted}) _clampRange(
    _Book b,
    ChapterReading reading,
    DocumentPosition a,
    DocumentPosition z,
  ) {
    final spine = reading.spine;
    final tree = b.paginator.treeOf(spine);
    if (tree != null) {
      if (a.spineIndex == spine) a = normalizeElementOffset(a, tree);
      if (z.spineIndex == spine) z = normalizeElementOffset(z, tree);
    }
    return clampToChapter(a, z, reading.text);
  }

  void _warn(String code, String message) {
    try {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: code,
          message: message,
        ),
      );
    } on Object {
      // Um sink defeituoso não derruba a leitura.
    }
  }

  /// Error for a call that needs the book: `null` while a book is open and
  /// working.
  Object? _unavailable(_Book? b) {
    if (_disposed || b == null) return const BookClosedException();
    if (b.failed) {
      final status = _value.status;
      return status is ReaderFailed
          ? status.error
          : const BookClosedException();
    }
    return null;
  }

  /// A [TextAnchor] for the text between [start] and [end] (in either
  /// order), to save a passage so it can be found again later, even in
  /// another edition of the book.
  ///
  /// The anchor keeps the positions, the quoted text (the same as
  /// [textBetween]), up to 32 characters of context on each side (never
  /// from another chapter), the chapter's spine index and href, and the
  /// approximate place of the start within its chapter. The returned positions
  /// carry the chapter href.
  ///
  /// A range lives in one chapter: when the two positions are in different
  /// chapters, the later of the two positions is cut at the end of the
  /// earlier one's chapter, as with highlights. Ends on hidden content are
  /// moved to the nearest visible text, without a diagnostic.
  ///
  /// - [start] in a chapter outside the spine: throws [ArgumentError] right
  ///   at the call.
  /// - A range with no text (empty, or only images or spaces): fails with
  ///   [ArgumentError].
  /// - Controller disposed or no book open, before or during the call: fails
  ///   with [BookClosedException]; with a failed reader, with the reader's
  ///   error.
  Future<TextAnchor> anchorBetween(
    DocumentPosition start,
    DocumentPosition end,
  ) {
    // A menor ponta é o início; a maior é cortada no capítulo dela (D2).
    if (start > end) (start, end) = (end, start);
    final b = _book;
    final error = _unavailable(b);
    if (error != null) return Future.error(error);
    final spine = start.spineIndex;
    if (spine < 0 || spine >= b!.book.spine.items.length) {
      throw ArgumentError.value(start, 'start', 'chapter outside the spine');
    }
    return _anchorBetween(b, start, end);
  }

  Future<TextAnchor> _anchorBetween(
    _Book b,
    DocumentPosition start,
    DocumentPosition end,
  ) async {
    final reading = await _readingOf(b, start.spineIndex);
    // O corte é esperado aqui (D2): sem aviso (ruling F8).
    final range = _clampRange(b, reading, start, end);
    final text = reading.text;
    final from = text.offsetOf(range.start);
    final to = text.endOffsetOf(range.end);
    final quote = anchorQuote(text, from, to);
    final href = b.book.spine.items[reading.spine].item.path;
    return TextAnchor(
      start: range.start.withHref(href),
      end: range.end.withHref(href),
      quote: quote,
      spineIndex: reading.spine,
      href: href,
      progression: from / text.text.length,
    );
  }

  /// The position [length] characters after [start] in the reading text,
  /// crossing paragraphs and chapters, so the app can turn a saved
  /// "position plus length" into a range for [anchorBetween].
  ///
  /// Counting starts at the visible point of [start] (a position on hidden
  /// content counts from the next visible text). Characters are UTF-16
  /// units of the reading text, as in [textBetween]: images do not count,
  /// a paragraph break counts as one, and moving to the next chapter counts
  /// as zero. So, within a chapter,
  /// `textBetween(start, positionAfter(start, n))` has `n` characters,
  /// except in two cases: when the result falls right after a paragraph
  /// break, it is the start of the next paragraph and the text has `n - 1`;
  /// and when the count stops between the two halves of a character outside
  /// the Basic Multilingual Plane (an emoji, for example), the whole
  /// character is included and the text has `n + 1` UTF-16 units. Stops at
  /// the end of the book. The result carries the chapter href.
  ///
  /// The result never ends inside a character.
  ///
  /// - [length] negative, or [start] in a chapter outside the spine:
  ///   throws [ArgumentError] right at the call.
  /// - Controller disposed or no book open, before or during the call: fails
  ///   with [BookClosedException]; with a failed reader, with the reader's
  ///   error.
  Future<DocumentPosition> positionAfter(DocumentPosition start, int length) {
    if (length < 0) {
      throw ArgumentError.value(length, 'length', 'must not be negative');
    }
    final b = _book;
    final error = _unavailable(b);
    if (error != null) return Future.error(error);
    final spine = start.spineIndex;
    if (spine < 0 || spine >= b!.book.spine.items.length) {
      throw ArgumentError.value(start, 'start', 'chapter outside the spine');
    }
    return _positionAfter(b, start, length);
  }

  Future<DocumentPosition> _positionAfter(
    _Book b,
    DocumentPosition start,
    int length,
  ) async {
    final items = b.book.spine.items;
    var reading = await _readingOf(b, start.spineIndex);
    var text = reading.text;
    var at = text.offsetOf(_clampRange(b, reading, start, start).start);
    var left = length;
    // Conta as unidades do texto sem os U+FFFC (D6); a troca de capítulo
    // vale 0.
    while (true) {
      final s = text.text;
      if (left == 0) {
        return text.positionAt(at).withHref(items[text.spine].item.path);
      }
      while (at < s.length) {
        final c = s.codeUnitAt(at++);
        if (c != 0xFFFC && --left == 0) {
          // Não termina no meio de um par substituto: a metade baixa entra.
          if (c >= 0xD800 &&
              c <= 0xDBFF &&
              at < s.length &&
              s.codeUnitAt(at) >= 0xDC00 &&
              s.codeUnitAt(at) <= 0xDFFF) {
            at++;
          }
          return text.endPositionAt(at).withHref(items[text.spine].item.path);
        }
      }
      if (text.spine + 1 >= items.length) {
        return text.end.withHref(items[text.spine].item.path);
      }
      reading = await _readingOf(b, text.spine + 1);
      text = reading.text;
      at = 0;
    }
  }

  /// Finds [anchor] in the open book; the same as the first result of
  /// [resolveAnchors] for `[anchor]` (see there for the rules and the
  /// errors).
  Future<AnchorResolution> resolveAnchor(TextAnchor anchor) =>
      resolveAnchors([anchor]).first;

  /// Finds each of [anchors] in the open book, in the background on the
  /// worker, so saved highlights and notes can follow the text when the
  /// book changes (another edition, a corrected file).
  ///
  /// Each result is an [AnchorResolution]:
  ///
  /// - [AnchorStatus.exact]: the saved positions still match the quoted
  ///   text. An anchor made with [TextAnchor.fromQuote] has no positions and
  ///   skips this check.
  /// - [AnchorStatus.relocated]: the text was found somewhere else; the
  ///   anchor's `href`, `spineIndex` and `progression` are hints, and the
  ///   quote's prefix and suffix decide between places.
  /// - [AnchorStatus.ambiguous]: more than one place matches and the
  ///   context does not decide; the result is the place closest to the
  ///   hints.
  /// - [AnchorStatus.notFound]: the text was not found in the chapters that
  ///   could be read.
  ///
  /// The quote matches across paragraphs and over inline images, ignoring
  /// extra spaces, soft hyphens and the difference between composed and
  /// decomposed accents; when it is not found as written, case and accents
  /// are ignored too (that match counts less than one that keeps them).
  ///
  /// The search goes in steps. The hint chapter is the one whose href is
  /// the anchor's `href` or, failing that, the anchor's `spineIndex` (an
  /// index outside the book is no hint). First the hint chapter (where the
  /// saved positions are checked), then the chapters up to two before and
  /// after it, then the rest of the book; an anchor without a hint chapter
  /// is searched in the whole book at once. The search for an anchor stops
  /// at the first step that finds the text: a quote found only once in the
  /// hint chapter is [AnchorStatus.relocated] there even if the same text
  /// also appears in another chapter.
  ///
  /// A chapter that cannot be read does not stop the search: the anchor can
  /// still be found elsewhere, and [AnchorResolution.skippedChapters] lists
  /// the chapters searched for it that could not be read. A result with a
  /// non-empty list is incomplete (the text may be in one of those
  /// chapters): keep the anchor you have instead of saving the result. An
  /// empty list does not prove that the text is gone: a damaged file that can
  /// still be opened counts as read, and part of its text may be missing. A
  /// request lost in the first non-fatal worker crash of a chapter in the
  /// session is repeated, and does not count.
  ///
  /// Results arrive as each step ends, **not** in the order of [anchors]:
  /// use [AnchorResolution.anchor] to tell which anchor each one belongs
  /// to. The positions carry the chapter href. The stream closes after the
  /// last anchor, right away for an empty [anchors]. The work starts when
  /// the stream is listened to, and cancelling the subscription removes the
  /// pending requests from the worker.
  ///
  /// - No open book or a disposed controller: the stream fails with
  ///   [BookClosedException]; with a failed reader, with the reader's error.
  /// - Book closed or controller disposed while the stream runs: the stream
  ///   fails with [BookClosedException] and closes.
  /// - Fatal worker failure: the stream fails with the worker error and
  ///   closes.
  Stream<AnchorResolution> resolveAnchors(Iterable<TextAnchor> anchors) {
    final b = _book;
    final error = _unavailable(b);
    if (error != null) return Stream.error(error);
    return resolveAnchorsWith(
      source: b!.source,
      spineHrefs: [for (final item in b.book.spine.items) item.item.path],
      anchors: anchors,
      closed: b.closed.future,
    );
  }

  // ------------------------------------------------------------ fala

  /// The sentences of the book in reading order from [position], for the app
  /// to speak (text to speech). The app supplies the speech engine; Galley
  /// only provides the sentences.
  ///
  /// The first sentence starts at the beginning of the word at [position] (in
  /// CJK text, at the character itself; in a word with hyphens or apostrophes
  /// split between two pages, at the part on the page of [position]), and the
  /// reader continues across chapters to the end of the book. [options] says
  /// what to skip (by default, note calls and note bodies and ruby
  /// annotations; back links are never read).
  ///
  /// - [position] in a chapter outside the spine: fails with
  ///   [InvalidPositionException].
  /// - [position] in a chapter that cannot be opened in this session (it
  ///   brought the worker down repeatedly): the reader starts at the next
  ///   chapter that can, as [SentenceReader.next] does.
  /// - Any other failure to load the chapter of [position]: fails with that
  ///   error.
  /// - No open book, a disposed controller, or a book closed before the
  ///   answer: fails with [BookClosedException].
  Future<SentenceReader> sentencesFrom(
    DocumentPosition position, {
    SpeechOptions options = const SpeechOptions(),
  }) async {
    final b = _book;
    if (_disposed || b == null) throw const BookClosedException();
    final spine = position.spineIndex;
    final count = b.book.spine.items.length;
    if (spine < 0 || spine >= count) {
      throw InvalidPositionException(
        'sentencesFrom: chapter $spine outside the spine (0..${count - 1})',
      );
    }
    // Capítulos envenenados na sessão: a fala os pula.
    final source = b.source;
    final unavailable = source is SupervisedChapterSource
        ? source.isUnavailable
        : null;
    SentenceReader readerAt(int from) => newSentenceReader(
      readings: b.readings,
      spineCount: count,
      spine: spine,
      from: from,
      options: options,
      bookLanguage: b.book.metadata.language,
      closed: b.closed.future,
      unavailable: unavailable,
    );
    final ChapterReading reading;
    try {
      reading = await b.readings.get(spine, priority: ChapterPriority.target);
    } on BookClosedException {
      rethrow;
    } on Object catch (e) {
      if (_disposed || !identical(_book, b)) throw const BookClosedException();
      final fatal = e is WorkerFailedException && e.fatal;
      // Capítulo de partida indisponível: o `next()` o pula.
      if (!fatal && unavailable != null && unavailable(spine)) {
        return readerAt(0);
      }
      rethrow;
    }
    if (_disposed || !identical(_book, b)) throw const BookClosedException();
    final tree = b.paginator.treeOf(spine);
    final p = tree == null ? position : normalizeElementOffset(position, tree);
    final text = reading.text;
    final start = clampToChapter(p, p, text).start;
    final top = b.session.viewStartOf(start);
    return readerAt(
      speechStartOffset(
        text.text,
        text.offsetOf(start),
        limit: top == null ? 0 : text.offsetOf(top),
      ),
    );
  }

  /// Draws the spoken range `[start, end)` with its own style, under the text
  /// and above the search result; only the layers repaint, the page is not
  /// re-recorded. The range lives in the chapter of [start]: an [end] in a
  /// later chapter is cut at the end of that chapter, as with highlights, and
  /// an [end] before [start] draws nothing.
  ///
  /// Every valid call emits a [ReaderInteraction] with
  /// [InteractionKind.speech], even when the page does not turn, so speech
  /// counts as reading activity. When the call turns the page, the
  /// interaction comes before the `PageChanged`. A call with a position
  /// outside the book, without an open book, with a failed reader, or
  /// after `dispose` emits nothing.
  ///
  /// With [follow], if the **start** of the range is not in view, turns the
  /// page (paged mode) or scrolls (scroll mode: the line of the start counts,
  /// not the whole range) to it, emitting a `PageChanged` with origin
  /// [PageChangeOrigin.speech]; completes when the page is on screen. There
  /// is no "following" state: a manual turn by the user is not undone, and
  /// only the next call outside the view brings it back (pausing or resuming
  /// speech is the app's decision). Does nothing without an open book.
  Future<void> showSpoken(
    DocumentPosition start,
    DocumentPosition end, {
    bool follow = true,
  }) async {
    final b = _book;
    if (_disposed || b == null || b.failed) return;
    final spine = start.spineIndex;
    if (spine < 0 || spine >= b.book.spine.items.length) return;
    reportInteraction(InteractionKind.speech);
    // Só um fim em capítulo posterior é cortado; um fim anterior ao início
    // fica como veio (start > end) e não desenha nada.
    final clipped = end.spineIndex > spine
        ? DocumentPosition(spine, kUnknownChapterEnd, 0)
        : end;
    b.session.marks.spoken = (start: start, end: clipped);
    if (!follow || b.session.isInView(start)) return;
    _navigation++;
    await b.session.request(start, PageChangeOrigin.speech);
  }

  /// Clears the spoken range (only the layers repaint).
  void clearSpoken() => _book?.session.marks.spoken = null;

  // ------------------------------------------------------------ busca

  /// The search in progress (the last one created by [search]).
  SearchRun? _search;

  /// Searches the book for [query], from the first chapter to the last (it
  /// does not wrap around from the current position), in the background on
  /// the worker; a page turn never waits for more than one chapter's search.
  ///
  /// By default the match folds case and accents (Unicode 16), so "acao"
  /// finds "ação". Only the first `options.maxResults` results in the book
  /// count (`truncated` reports that there are more), and the returned search
  /// reports its progress. With `options.highlightAll`, the results are
  /// painted, more faintly, as they arrive.
  ///
  /// Cancels this controller's previous search (its `done` completes with
  /// `cancelled: true`) and clears its highlight. Without an open book, or
  /// with a disposed controller, returns a search that has already finished
  /// with a [BookClosedException].
  GalleySearch search(
    String query, {
    SearchOptions options = const SearchOptions(),
  }) {
    _search?.cancel();
    _search = null;
    clearSearchHighlight();
    final b = _book;
    if (_disposed || b == null) {
      return failedSearch(const BookClosedException());
    }
    if (b.failed) {
      final status = _value.status;
      return failedSearch(
        status is ReaderFailed ? status.error : const BookClosedException(),
      );
    }
    final marks = b.session.marks;
    final run = _search = startSearch(
      source: b.source,
      query: query,
      options: options,
      chapterCount: b.book.spine.items.length,
      chapterOf: b.session.chapterAtPosition,
      onHits: options.highlightAll
          ? (hits) => marks.addSearchHits([
              for (final h in hits) (start: h.start, end: h.end),
            ])
          : null,
    );
    return run.search;
  }

  /// Highlights [hit] (the chosen result, with its own style, under the
  /// text) and, if its start is not in view, goes to it (a `PageChanged`
  /// with origin `program`). Completes when its page is on screen. Only the
  /// layers repaint: the page is not re-recorded. Does nothing without an
  /// open book.
  ///
  /// [alignment] is where the start of [hit] lands on the screen, as in
  /// [goTo]. A result already in view does not move, whatever its height.
  Future<void> showSearchHit(SearchHit hit, {double alignment = 0}) async {
    final b = _book;
    if (_disposed || b == null || b.failed) return;
    final spine = hit.start.spineIndex;
    if (spine < 0 || spine >= b.book.spine.items.length) return;
    b.session.marks.searchHit = (start: hit.start, end: hit.end);
    // Antes de conferir: a inércia levaria o resultado para fora da tela.
    b.session.stopMotion();
    if (b.session.isInView(hit.start)) return;
    _navigation++;
    await b.session.request(
      hit.start,
      PageChangeOrigin.program,
      alignment: alignment,
    );
  }

  /// Clears the search highlight: the chosen result and all the others
  /// (`highlightAll`).
  void clearSearchHighlight() {
    final marks = _book?.session.marks;
    if (marks == null) return;
    marks
      ..searchHit = null
      ..searchHits = const [];
  }

  /// Goes to [position], checked against the spine as in [open].
  ///
  /// In [ReadingMode.scroll], [alignment] is where the line of [position]
  /// lands in the area the system bars leave uncovered: 0, the default, is
  /// the top, 0.5 the middle and 1 the bottom. A value outside that range is
  /// clamped to it. The other modes show the page of [position] and ignore
  /// it.
  ///
  /// The line lands higher near the start of a chapter, since the jump shows
  /// nothing of the chapter before, and lower near the end of the book, where
  /// the scrolling stops. A line or an image taller than the area lands at
  /// the top.
  ///
  /// `ReaderState.resumePosition` is then [position], and
  /// `ReaderState.position` the top of the screen. The line keeps its height
  /// when the text is laid out again (a new font size, a rotation) until the
  /// reader moves. `ReaderState.resumeAlignment` is the [alignment] to save
  /// with `resumePosition`: pass both to [open] to get the line back at the
  /// same height. When the book no longer has the chapter or the element of
  /// [position], [alignment] is ignored.
  ///
  /// In [ReadingMode.scroll], [goTo], [next], [previous], [goToSpine],
  /// [goToTocEntry] and [showSearchHit] stop a fling in progress. A finger
  /// dragging the text wins over the jump.
  Future<void> goTo(DocumentPosition position, {double alignment = 0}) {
    _navigation++;
    return _withBook((b) async {
      final hrefs = [for (final s in b.book.spine.items) s.item.path];
      final resolved = resolveSavedPosition(position, hrefs, sink: _sink);
      await b.session.request(
        resolved.position,
        PageChangeOrigin.program,
        alignment: resolved.exact ? alignment : 0,
      );
    });
  }

  /// Goes to the start of spine item [index]; the index is clamped to the
  /// spine.
  Future<void> goToSpine(int index) {
    _navigation++;
    return _withBook((b) async {
      final count = b.book.spine.items.length;
      if (count == 0) return;
      final i = index.clamp(0, count - 1);
      await b.session.request(
        DocumentPosition(i, 0, 0),
        PageChangeOrigin.program,
      );
    });
  }

  /// Goes to the table-of-contents [entry]: the item of its `path` and, if it
  /// has a `fragment`, the element with that `id` (when missing, the start
  /// of the item). Until the reader moves, [entry] is then the
  /// [ReaderChapter.tocEntry] of [ReaderState.chapter], even when other entries
  /// start on the same page. This is only for the entries of
  /// `book.navigation.toc`: one from the page list or the landmarks, or made by
  /// the app, navigates the same way, and the chapter is that of the place.
  ///
  /// An entry whose `path` is not in the spine does nothing. While the `id`
  /// is looked up in the worker, another navigation request supersedes this
  /// one, and so does a user gesture that moves the reading (a page turn,
  /// drag or scroll, by touch or through accessibility): the jump is
  /// dropped.
  Future<void> goToTocEntry(NavPoint entry) {
    final token = ++_navigation;
    return _withBook((b) async {
      final items = b.book.spine.items;
      final path = entry.path;
      final spine = path == null
          ? null
          : spineIndexByPath(items, b.book.manifest)[path];
      if (spine == null) return;
      var node = 0;
      final fragment = entry.fragment;
      if (fragment != null && fragment.isNotEmpty) {
        // Um gesto do usuário durante a busca vence o salto, como outro
        // pedido da API. A inércia de antes, não: para já.
        b.session.stopMotion();
        final moves = b.session.userMoves;
        try {
          node = await b.source.nodeOfId(spine, fragment) ?? 0;
        } on GalleyException {
          node = 0;
        }
        if (token != _navigation ||
            !identical(_book, b) ||
            b.failed ||
            b.session.userMoves != moves) {
          return;
        }
      }
      await b.session.request(
        DocumentPosition(spine, node, 0),
        PageChangeOrigin.program,
        tocEntry: entry,
      );
    });
  }

  /// Roda [action] sobre o livro aberto — **na hora**, se a sessão já
  /// existe (pedidos síncronos em sequência se fundem na sessão, na ordem
  /// em que foram feitos); senão, quando a abertura em andamento criar a
  /// sessão (os que esperam seguem na ordem de chegada). Sem livro, ou com
  /// a abertura falha, nada.
  Future<void> _withBook(Future<void> Function(_Book b) action) async {
    if (_disposed) return;
    var b = _book;
    if (b == null) {
      final created = _sessionCreated;
      if (created == null || created.isCompleted) return;
      await created.future;
      b = _book;
      if (_disposed || b == null) return;
    }
    if (b.failed) return;
    await action(b);
  }

  // ------------------------------------------------- tamanho e preferências

  void _attachViewport(double width, double height, double dpr) {
    if (_disposed) return;
    final ratio = dpr.isFinite && dpr > 0 ? dpr : 1.0;
    if (ratio != _dpr) {
      _dpr = ratio;
      _book?.store.devicePixelRatio = ratio;
    }
    final same =
        _hasViewport &&
        _sameDouble(width, _width) &&
        _sameDouble(height, _height);
    if (same) return;
    _width = width;
    _height = height;
    _hasViewport = true;
    // Só um tamanho útil abre o livro ou repagina (`_applyChanges` confere
    // de novo): uma área degenerada transitória não pagina nada.
    if (_usable) _completeArrival();
    _requestChanges();
  }

  static bool _sameDouble(double a, double b) => a == b || (a.isNaN && b.isNaN);

  /// Agenda a aplicação das mudanças (preferências, layout, tamanho):
  /// as feitas em sequência se fundem.
  void _requestChanges() {
    _changesDirty = true;
    if (_changesRunning || _book == null) return;
    _changesRunning = true;
    scheduleMicrotask(_runChanges);
  }

  Future<void> _runChanges() async {
    try {
      while (_changesDirty && !_disposed) {
        _changesDirty = false;
        final b = _book;
        if (b == null || b.failed) break;
        try {
          await _applyChanges(b);
          if (identical(_book, b)) _changeFailures = 0;
        } on GalleyException catch (e) {
          if (identical(_book, b)) _handleChangeError(b, e);
        } on Object catch (e) {
          // Erro de programação no meio de uma repaginação: o paginador
          // pode ter ficado num estado intermediário e a sessão pausada.
          // Decisão (Fix round 1): o leitor falha com uma
          // `WorkerFailedException` fatal (a única `GalleyException` de
          // "não dá para continuar"); nada fica pausado em silêncio.
          if (identical(_book, b)) {
            _fail(
              b.token,
              WorkerFailedException(
                'Internal failure applying preferences or layout: $e',
              ),
            );
          }
        }
      }
    } finally {
      _changesRunning = false;
      if (_changesDirty && !_disposed && _book != null) _requestChanges();
    }
  }

  void _handleChangeError(_Book b, GalleyException e) {
    if (e is BookClosedException) return;
    if (e is WorkerFailedException && !e.fatal) {
      // Só o pedido em execução caiu: tenta de novo depois de um recuo
      // (100 ms, 200 ms…), sem martelar o worker. Uma falha determinística
      // esgota o teto e vira `ReaderFailed`, em vez de um laço sem fim.
      _changeFailures++;
      if (_changeFailures >= kMaxChangeAttempts) {
        _changeFailures = 0;
        _fail(
          b.token,
          WorkerFailedException(
            'Preferences or layout not applied after '
            '$kMaxChangeAttempts attempts: ${e.message}',
          ),
        );
        return;
      }
      _changeRetry?.cancel();
      _changeRetry = Timer(
        kChangeRetryDelay * (1 << (_changeFailures - 1)),
        () {
          _changeRetry = null;
          if (_disposed || !identical(_book, b) || b.failed) return;
          _requestChanges();
        },
      );
      return;
    }
    _fail(b.token, e);
  }

  /// Aplica uma vez o que mudou: as cores de destaque (busca, fala) só
  /// repintam as camadas; `restyle` do worker (preferências sem elas, ou
  /// ambiente novos); só cor → `recolor`; o resto → `reconfigure`
  /// mantendo a posição.
  Future<void> _applyChanges(_Book b) async {
    // Só repintura ([U 12-03]): as cores de destaque não vão ao worker nem
    // regravam o `Picture`; uma troca só delas para aqui.
    _repaintHighlightColors(b.session, _preferences);
    final preferences = _withoutHighlightColors(_preferences);
    final config = layoutConfigOf(_layout, _width, _height);
    // Sem tamanho útil (área degenerada transitória): nada muda; a tela
    // fica como está e a próxima mudança de tamanho ou layout repete.
    if (!hasUsableContentArea(config)) return;
    final environment = _environmentOf(config, preferences);
    RestyleKind? kind;
    if (preferences != b.preferences || environment != b.environment) {
      kind = await b.source.restyle(preferences, environment);
      if (!identical(_book, b) || b.failed) return;
      b
        ..preferences = preferences
        ..environment = environment;
    }
    final configChanged = config != b.paginator.config;
    if (kind == null && !configChanged) return;
    final context = _paintContextFor(preferences);

    // Só cor, mas o layout de algum capítulo mudou: repagina com as
    // estatísticas recolhidas de novo, como numa mudança de métrica.
    var recolorFailed = false;
    if (kind == RestyleKind.colorsOnly && !configChanged) {
      final ok = await b.paginator.recolor(
        provider: b.provider ??= b.newProvider(),
        summaries: b.source.summary,
      );
      if (!identical(_book, b) || b.failed) return;
      if (ok) {
        // O contexto vai junto com a geração: cada snapshot novo leva o
        // seu; os antigos, o deles (sem mistura de tema e paleta).
        b.store.paintContext = context;
        _engine.paintContext = context;
        b.session.forgetUrgedNeighbor();
        await b.store.recolor(++b.colorGeneration);
        return;
      }
      recolorFailed = true;
    }

    // Repaginação: estilo novo (provedor novo) e/ou configuração nova.
    ChapterProvider? provider;
    if (kind != null) {
      provider = b.provider = b.newProvider();
    }
    final generation = ++b.generation;
    b.session.beginReconfigure();
    b.store.paintContext = context;
    _engine.paintContext = context;
    // A âncora (a posição pedida até o usuário virar), não o início da
    // página: a posição não deriva a cada repaginação.
    final keep = b.session.anchor;
    await b.paginator.reconfigure(
      config: configChanged ? config : null,
      provider: provider,
      summaries: provider == null ? null : b.source.summary,
      keep: keep,
    );
    if (!identical(_book, b) || b.failed) return;
    if (provider != null) b.store.trustInputPalettes();
    _startGeneration(b, generation);
    b.estimate.restart(
      recollectStats: kind == RestyleKind.metrics || recolorFailed,
    );
  }

  /// O índice do paginador é o da geração [generation]: a sessão mira na
  /// posição mantida, com a tela antiga até ela ficar pronta.
  void _startGeneration(_Book b, int generation) {
    b.configs[generation] = b.paginator.config;
    final shown = b.session.currentPage?.generation ?? generation;
    b.configs.removeWhere((g, _) => g < shown);
    b.scheduler.invalidatePages();
    b.session.reconfigured(generation);
  }

  /// O layout do capítulo [spine] lançou depois de publicar faixas, e o layout
  /// simples vem a seguir ([BookPaginator.onPublishedReset]). Com ele na tela,
  /// uma geração nova, sem `reconfigure` nem estimativa nova: o texto antigo
  /// fica até a posição de leitura estar pronta. Fora dela nada se move: só as
  /// faixas dele já montadas são trocadas.
  void _onPublishedReset(int token, int spine) {
    final b = _book;
    if (b == null || b.token != token || b.failed) return;
    // Uma repaginação à espera recomeça tudo.
    if (b.session.paused) return;
    if (b.session.showsChapter(spine)) {
      final generation = ++b.generation;
      b.session.beginReconfigure(restyled: false);
      _startGeneration(b, generation);
      return;
    }
    b.store.forgetChapter(spine);
    b.scheduler.invalidatePages();
    b.session.chapterReset();
  }

  /// O ambiente de estilo para [config]: a largura de **uma** página (no
  /// lado a lado, a metade), a altura dela e o esquema de cor do fundo do
  /// tema (escuro se a luminância < 0,5).
  static StyleEnvironment _environmentOf(
    LayoutConfig config,
    ReaderPreferences preferences,
  ) {
    final background = preferences.theme?.value.background;
    final dark = background != null && _luminance(background) < 0.5;
    return StyleEnvironment(
      pageWidth: config.pageWidth,
      pageHeight: config.pageHeight,
      colorScheme: dark ? ColorScheme.dark : ColorScheme.light,
    );
  }

  /// Luminância relativa (sRGB) de [argb].
  static double _luminance(int argb) {
    double channel(int v) {
      final c = v / 255;
      return c <= 0.03928
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    final r = channel((argb >> 16) & 0xFF);
    final g = channel((argb >> 8) & 0xFF);
    final b = channel(argb & 0xFF);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  /// As cores de destaque de [preferences] no [MarksPainter] de [session]
  /// (só as camadas repintam, e só se mudaram).
  static void _repaintHighlightColors(
    ReaderSession session,
    ReaderPreferences preferences,
  ) {
    final colors = highlightColorsFor(preferences.theme?.value);
    session.marks
      ..setSearchColors(hit: colors.searchHit, other: colors.searchOther)
      ..spokenColor = colors.spoken;
  }

  /// [preferences] sem as cores de destaque do tema (`searchHighlight`,
  /// `speechHighlight`): o que o worker e o estilo veem.
  static ReaderPreferences _withoutHighlightColors(
    ReaderPreferences preferences,
  ) {
    final theme = preferences.theme;
    if (theme == null) return preferences;
    final t = theme.value;
    if (t.searchHighlight == null && t.speechHighlight == null) {
      return preferences;
    }
    return preferences.copyWith(
      theme: Preference(
        ReaderTheme(background: t.background, text: t.text, link: t.link),
        policy: theme.policy,
      ),
    );
  }

  (int, int)? _contextColors;
  PagePaintContext _context = kDefaultPaintContext;

  /// O contexto de pintura do tema de [preferences] (sem tema: fundo
  /// branco, texto preto) — o mesmo objeto enquanto o fundo e o texto do
  /// tema não mudam (os widgets comparam por identidade; as cores de
  /// destaque não entram). O `onItemError` não reporta: o cache de
  /// `Picture` já reporta `reader.paintFailed`.
  PagePaintContext _paintContextFor(ReaderPreferences preferences) {
    final theme = preferences.theme?.value;
    final colors = theme == null ? null : (theme.background, theme.text);
    if (colors == _contextColors) return _context;
    _contextColors = colors;
    return _context = theme == null
        ? kDefaultPaintContext
        : PagePaintContext(
            fallbackBackground: theme.background,
            fallbackText: theme.text,
            imageOf: kDefaultPaintContext.imageOf,
            onItemError: kDefaultPaintContext.onItemError,
          );
  }

  void _setValue(ReaderState next) {
    if (_disposed || next == _value) return;
    _value = next;
    notifyListeners();
  }

  /// Releases the reader's state: the open book in the reader, the worker,
  /// caches and paragraphs. The [EpubBook] stays the app's, which closes it
  /// (`await book.close()`) after this `dispose`. Pending requests complete;
  /// nothing throws.
  @override
  void dispose() {
    if (_disposed) return;
    _closeBook();
    _disposed = true;
    _token++;
    _completeArrival();
    _engine.dispose();
    unawaited(_events.close());
    _sink.flush();
    super.dispose();
  }
}

Future<void> _quietly(Future<void> f) => f.catchError((Object _) {});

/// Um sink do app que lança não derruba o leitor.
final class _SafeSink implements DiagnosticSink {
  const _SafeSink(this._inner);
  final DiagnosticSink _inner;

  @override
  void report(Diagnostic diagnostic) {
    try {
      _inner.report(diagnostic);
    } on Object {
      // O diagnóstico se perde, a leitura não.
    }
  }
}

/// Controller com as dependências dos testes: medidor, agendador,
/// fábrica de pintura, fonte de capítulos, relógio, hifenização e o
/// registro das fontes do livro (carregador e cache).
@visibleForTesting
GalleyController debugGalleyController({
  GalleyLayout layout = const GalleyLayout(),
  ReaderPreferences preferences = ReaderPreferences.none,
  DiagnosticSink? diagnostics,
  GalleyImageDecoder? imageDecoder,
  TextMeasurer? measurer,
  FrameDriver? driver,
  PaintParagraphFactory? paintFactory,
  Future<ChapterSource> Function(EpubBook, ReaderPreferences, StyleEnvironment)?
  sourceFactory,
  LayoutClock? clock,
  HyphenatorPool? hyphenators,
  FontLoader? fontLoader,
  FontLoadCache? fontCache,
  int? imageCacheMaxBytes,
}) => GalleyController._(
  layout: layout,
  preferences: preferences,
  diagnostics: diagnostics,
  imageDecoder: imageDecoder,
  deps: _Deps(
    measurer: measurer,
    driver: driver,
    paintFactory: paintFactory,
    sourceFactory: sourceFactory,
    clock: clock,
    hyphenators: hyphenators,
    fontLoader: fontLoader,
    fontCache: fontCache,
    imageCacheMaxBytes: imageCacheMaxBytes,
  ),
);

/// O motor de [c] para os widgets do leitor.
@internal
ReaderEngine readerEngineOf(GalleyController c) => c._engine;

/// [c] já foi descartado (o motor dele não aceita mais ouvintes).
@internal
bool readerControllerDisposed(GalleyController c) => c._disposed;

/// O que o `GalleyNoteView` usa do livro aberto em [c] (`null` sem livro
/// ou com o controller descartado).
@internal
NoteLayoutKit? readerNoteKitOf(GalleyController c) =>
    c._disposed ? null : c._book?.noteKit;

/// O paginador do livro aberto em [c] (testes e benchmark).
@visibleForTesting
BookPaginator? readerPaginatorOf(GalleyController c) => c._book?.paginator;

/// O agendador do livro aberto em [c] (benchmark: estouros de fatia).
@internal
LayoutScheduler? readerSchedulerOf(GalleyController c) => c._book?.scheduler;

/// A fonte de capítulos do livro aberto em [c] (benchmark: `timings`).
@internal
ChapterSource? readerSourceOf(GalleyController c) => c._book?.source;
