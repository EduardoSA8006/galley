// Controller do leitor sobre os fakes (SP6, Task 17): worker em processo
// (`InProcessChapterSource` sob a `ProbeChapterSource`), medidor e relógio
// falsos, agendador por `FakeFrameDriver` e hifenização síncrona.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import 'fake_frame_driver.dart';
import 'memory_probe.dart' show TrackingMeasurer;
import 'reader_fixture.dart';
import 'worker_faults.dart';

/// Pool de hifenização síncrono (sem isolate: os testes rodam em zonas
/// falsas).
final HyphenatorPool kSyncHyphenators = HyphenatorPool(
  build: (key) async => HyphenationCatalog.buildForKey(key),
);

/// O controller e os fakes dele.
final class ControllerHarness {
  ControllerHarness({
    GalleyLayout layout = const GalleyLayout(),
    ReaderPreferences preferences = ReaderPreferences.none,
    TextMeasurer? measurer,
    PaintParagraphFactory? paintFactory,
    GalleyImageDecoder? imageDecoder,
    int? imageCacheMaxBytes,
    FontLoader? fontLoader,
    FontLoadCache? fontCache,
    this.wrap,
    this.failSource,
    this.sourceFactory,
    this.raw = false,
    bool trackMeasurer = false,
    TextMeasurer Function(TextMeasurer inner)? wrapMeasurer,
  }) {
    var base = measurer ?? FakeTextMeasurer(clock: clock, microsPerChar: 1);
    if (wrapMeasurer != null) base = wrapMeasurer(base);
    this.measurer = trackMeasurer ? TrackingMeasurer(base) : base;
    driver = FakeFrameDriver(clock: clock);
    controller = debugGalleyController(
      layout: layout,
      preferences: preferences,
      diagnostics: sink,
      measurer: this.measurer,
      driver: driver,
      paintFactory: paintFactory,
      imageDecoder: imageDecoder,
      imageCacheMaxBytes: imageCacheMaxBytes,
      fontLoader: fontLoader,
      fontCache: fontCache,
      clock: clock,
      hyphenators: kSyncHyphenators,
      sourceFactory: _source,
    );
    controller.addListener(() => states.add(controller.value));
    controller.events.listen(events.add);
  }

  final FakeClock clock = FakeClock();
  late final TextMeasurer measurer;
  late final FakeFrameDriver driver;
  late final GalleyController controller;
  final CollectingDiagnosticSink sink = CollectingDiagnosticSink();
  final List<ReaderState> states = [];
  final List<ReaderEvent> events = [];

  /// Troca a sonda por outra (ex.: uma que falha).
  final ProbeChapterSource Function(ChapterSource inner)? wrap;

  /// Sem sonda: o controller recebe a `InProcessChapterSource` (uma
  /// `SupervisedChapterSource`, com a liberação de épocas ligada).
  final bool raw;

  /// Se dado, a criação da fonte lança isto.
  final Object? failSource;

  /// Se dado, cria a fonte no lugar da `InProcessChapterSource` (sem
  /// sonda: [sources] e [inners] ficam vazios).
  final Future<ChapterSource> Function(
    EpubBook book,
    ReaderPreferences preferences,
    StyleEnvironment environment,
  )?
  sourceFactory;

  /// As fontes criadas, em ordem.
  final List<ProbeChapterSource> sources = [];

  /// Fontes em processo criadas (a de baixo de cada sonda).
  final List<InProcessChapterSource> inners = [];

  ProbeChapterSource get source => sources.last;

  Future<ChapterSource> _source(
    EpubBook book,
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) async {
    final error = failSource;
    if (error != null) throw error;
    final factory = sourceFactory;
    if (factory != null) return factory(book, preferences, environment);
    final inner = await InProcessChapterSource.start(
      book,
      preferences: preferences,
      environment: environment,
      respawnWaits: kNoRespawnWaits,
    );
    inners.add(inner);
    if (raw) return inner;
    final probe = wrap?.call(inner) ?? ProbeChapterSource(inner);
    sources.add(probe);
    return probe;
  }

  ReaderEngine get engine => readerEngineOf(controller);

  ReaderState get state => controller.value;

  /// Diagnósticos com [code].
  List<Diagnostic> diagnostics(String code) =>
      sink.diagnostics.where((d) => d.code == code).toList();

  /// Os `PageChanged` emitidos.
  List<PageChanged> get pageChanges => events.whereType<PageChanged>().toList();

  /// Os `PositionSettled` emitidos.
  List<PositionSettled> get settles =>
      events.whereType<PositionSettled>().toList();

  /// Abre [book] (com [at]) e espera ficar pronto, com o tamanho dado.
  Future<void> openReady(
    EpubBook book, {
    DocumentPosition? at,
    double width = 448,
    double height = 624,
  }) async {
    controller.engineAttach(width, height);
    final f = controller.open(book, at: at);
    await untilReady();
    await f;
  }

  /// Fatias até o leitor ficar pronto (ou falhar).
  Future<void> untilReady() async {
    for (var i = 0; i < 20000; i++) {
      final s = state.status;
      if (s is ReaderReady || s is ReaderFailed) return;
      await settle();
      await driver.pump();
    }
    fail('o leitor não ficou pronto: $state');
  }

  /// Fatias até nenhum pedido ficar pendente (com teto).
  Future<void> drain() async {
    await settle();
    await driver.drain();
    await settle();
  }

  /// Roda [action] (um pedido ao controller) com fatias até ele completar
  /// e depois até não haver trabalho pendente.
  Future<void> run(Future<void> Function() action) async {
    var done = false;
    final f = action().whenComplete(() => done = true);
    for (var i = 0; i < 20000 && !done; i++) {
      await settle();
      await driver.pump();
    }
    await f;
    await drain();
  }

  /// Fatias até [test] valer (com teto).
  Future<void> until(bool Function() test, {int max = 20000}) async {
    for (var i = 0; i < max; i++) {
      if (test()) return;
      await settle();
      await driver.pump();
    }
    if (!test()) fail('condição não alcançada: $state');
  }

  /// Como esperar as microtarefas e os eventos pendentes (num
  /// `testWidgets`, `tester.pump`: o relógio é falso).
  Future<void> Function()? settler;

  /// Deixa as microtarefas e os eventos pendentes rodarem.
  Future<void> settle() => settler?.call() ?? pumpEventQueue(times: 5);

  /// O número global da página na tela (índice do paginador).
  int? get globalPage {
    final key = engine.session?.currentPage;
    final paginator = readerPaginatorOf(controller);
    if (key == null || paginator == null) return null;
    return paginator.index.firstPageOfChapter(key.spine) + key.local;
  }

  /// O início da página na tela (a posição que o estado publica).
  DocumentPosition? get visibleStart {
    final n = globalPage;
    final paginator = readerPaginatorOf(controller);
    if (n == null || paginator == null) return null;
    return paginator.positionOf(n);
  }

  /// A âncora interna (a posição mantida nas repaginações).
  DocumentPosition? get anchor => engine.session?.anchor;

  /// A página na tela mostra [p] (pelo índice do paginador).
  bool showing(DocumentPosition p) =>
      readerPaginatorOf(controller)?.pageOf(p) == globalPage;

  /// A chave da página na tela.
  PageKey? get currentPage => engine.session?.currentPage;

  Future<void> close() async {
    controller.dispose();
    await settle();
  }
}

/// Atalho: `attachViewport` com densidade 1.
extension EngineAttach on GalleyController {
  void engineAttach(double width, double height) =>
      readerEngineOf(this).attachViewport(width, height, 1);
}
