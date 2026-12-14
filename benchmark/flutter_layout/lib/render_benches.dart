// ignore_for_file: implementation_imports, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member

/// Benchmarks de render do app `flutter_layout` (SP6 §8.13): o leitor
/// inteiro (`GalleyController` + `GalleyReader`, worker em isolate, medidor
/// real, pintura) sobre um livro sintético grande, com quadros medidos por
/// `addTimingsCallback`.
///
/// Os benchmarks falam com um [RenderHost]: o app roda quadros de verdade
/// (`runApp`, perfil, `xvfb-run` no CI); os testes usam um `WidgetTester`
/// (quadros sob demanda e tempos sintéticos).
///
/// Além da API pública, o app lê partes internas do motor (regra A13 do
/// SP6, permitida só aqui): o tempo de cálculo do worker (`timings` do
/// supervisor), a geração de cor do `PageStore` e os contadores do
/// agendador (`sliceOverruns`, `maxSliceMicros`).
///
/// **Estouros de fatia:** o agendador mede o trabalho síncrono de cada
/// fatia, e o tempo de um ouvinte de `changes` (o `PageStore`, a rolagem, o
/// app) roda dentro dela; um estouro pode ser do ouvinte, não do layout. O
/// `max-slice` é o maior desde a abertura do livro (o contador não zera),
/// então nos benchmarks depois da abertura inclui a abertura.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf, readerSchedulerOf, readerSourceOf;
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';

import 'paging.dart' show chapterXhtml, kBenchSerif;
import 'render_book.dart';

/// Quadro com `vsyncOverhead + build` ou raster acima deste tempo é jank: o
/// intervalo de quadro a 60 Hz, em µs. O `vsyncOverhead` (o atraso da thread
/// de UI entre o vsync e o começo do build: desserializar a resposta do
/// worker, GC, tarefas de mensagem) entra; o tempo total do quadro (vsync ao
/// fim do raster) não, porque inclui a espera do raster.
const int kJankMicros = 16667;

/// Orçamento do agendador por quadro (SP6: 4 ms), em µs; só para o relatório.
const int kRenderFrameBudgetMicros = 4000;

/// Área do leitor de uma página.
const Size kSingleViewport = Size(412, 720);

/// Área do leitor lado a lado.
const Size kSpreadViewport = Size(900, 720);

/// Parâmetros dos benchmarks (os testes usam valores pequenos).
final class RenderParams {
  /// Cria os parâmetros.
  const RenderParams({
    this.chapters = kBookChapters,
    this.wordsPerChapter = kBookWordsPerChapter,
    this.turns = 60,
    this.screens = 20,
    this.switches = 20,
    this.rssTurns = 100,
    this.dragFrames = 60,
    this.noteOpens = 5,
    this.receiveSizes = const {'100k': 100 * 1024, '1m': 1024 * 1024},
    this.receiveRepeats = 5,
    this.timeout = const Duration(minutes: 3),
    this.searchBookPath,
    this.searchTerm,
    this.searchChapters = 12,
    this.searchWordsPerChapter = 130000,
  });

  /// Capítulos do livro grande.
  final int chapters;

  /// Palavras por capítulo do livro grande.
  final int wordsPerChapter;

  /// Viradas de `render/page-turn`.
  final int turns;

  /// Telas de `render/scroll`.
  final int screens;

  /// Trocas de tema de `render/theme-switch`.
  final int switches;

  /// Viradas de `render/rss`.
  final int rssTurns;

  /// Quadros de arraste de `render/selection-drag`.
  final int dragFrames;

  /// Aberturas de nota depois da primeira em `render/note-open`.
  final int noteOpens;

  /// Capítulos de `render/chapter-receive`: rótulo → bytes de XHTML.
  final Map<String, int> receiveSizes;

  /// Pedidos de cada tamanho em `render/chapter-receive` (mediana).
  final int receiveRepeats;

  /// Espera máxima de cada passo que depende do motor.
  final Duration timeout;

  /// EPUB de `render/search-book` (`GALLEY_SEARCH_BOOK`): o app não embute
  /// o corpus público; sem ele, vale o livro sintético.
  final String? searchBookPath;

  /// Termo de `render/search-book` (`GALLEY_SEARCH_TERM`); sem ele,
  /// [kSearchBookTerm] (que ocorre no livro sintético).
  final String? searchTerm;

  /// Capítulos do livro sintético de `render/search-book`.
  final int searchChapters;

  /// Palavras por capítulo dele (o padrão dá ~1 MiB de XHTML, o capítulo
  /// grande: o `target` atrás de uma busca precisa de capítulos que pesem).
  final int searchWordsPerChapter;
}

/// O custo de um quadro, em µs: build, raster, o atraso da thread de UI
/// depois do vsync e o total (só informativo).
typedef FrameCost = ({int build, int raster, int vsync, int total});

/// O tempo de um quadro para jank e maior quadro: o maior entre o lado da
/// UI (atraso do vsync + build) e o raster (as threads rodam em paralelo).
int frameTime(FrameCost f) => math.max(f.vsync + f.build, f.raster);

/// FrameCost de um [FrameTiming].
FrameCost frameCostOf(FrameTiming t) => (
  build: t.buildDuration.inMicroseconds,
  raster: t.rasterDuration.inMicroseconds,
  vsync: t.vsyncOverhead.inMicroseconds,
  total: t.totalSpan.inMicroseconds,
);

/// Uma medida: `metric=<name> value=<value> unit=<unit>`.
typedef RenderMetric = ({String name, num value, String unit});

/// Onde os benchmarks rodam: o app (quadros de verdade) ou um teste.
abstract interface class RenderHost {
  /// Monta [app] como a raiz e espera o primeiro quadro.
  Future<void> mount(Widget app);

  /// Força um quadro e completa depois dele.
  Future<void> frame();

  /// Deixa o tempo passar por cerca de um quadro **sem forçar** quadro: o
  /// motor pede os que precisa. O agendador cede o trabalho ocioso
  /// enquanto há quadro agendado; forçar quadros em laço o deixaria sem
  /// vez, e o benchmark mediria um leitor que nunca fica ocioso.
  Future<void> tick();

  /// Começa a coletar o custo dos quadros.
  void startFrames();

  /// Para e devolve o custo dos quadros desde [startFrames] (espera as
  /// entregas atrasadas do motor).
  Future<List<FrameCost>> stopFrames();
}

/// O host do app: `runApp` e `addTimingsCallback`.
final class AppRenderHost implements RenderHost {
  final List<FrameCost> _frames = [];
  bool _collecting = false;
  bool _attached = false;

  void _onTimings(List<FrameTiming> timings) {
    if (!_collecting) return;
    for (final t in timings) {
      _frames.add(frameCostOf(t));
    }
  }

  @override
  Future<void> mount(Widget app) async {
    runApp(app);
    await frame();
  }

  @override
  Future<void> frame() {
    final binding = WidgetsBinding.instance..scheduleFrame();
    return binding.endOfFrame;
  }

  @override
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 16));

  @override
  void startFrames() {
    if (!_attached) {
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
      _attached = true;
    }
    _frames.clear();
    _collecting = true;
  }

  @override
  Future<List<FrameCost>> stopFrames() async {
    // O motor entrega os tempos em lotes (até ~100 ms de atraso): uma
    // espera antes de fechar a coleta.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    _collecting = false;
    return List.of(_frames);
  }
}

/// Percentil [p] (0 a 1) de [xs], pelo posto mais próximo; 0 se vazia.
int percentile(List<int> xs, double p) {
  if (xs.isEmpty) return 0;
  final s = [...xs]..sort();
  final i = (p * s.length).ceil().clamp(1, s.length) - 1;
  return s[i];
}

/// Quadros com [frameTime] acima de [kJankMicros].
int jankFrames(List<FrameCost> frames) =>
    frames.where((f) => frameTime(f) > kJankMicros).length;

/// O maior [frameTime] (0 se vazia).
int maxFrame(List<FrameCost> frames) =>
    frames.fold(0, (m, f) => math.max(m, frameTime(f)));

/// O maior atraso da thread de UI depois do vsync (0 se vazia).
int maxVsync(List<FrameCost> frames) =>
    frames.fold(0, (m, f) => math.max(m, f.vsync));

/// Medidas de quadros de [id]: quadros, jank, maior quadro, o atraso do
/// vsync (máximo e p99) e p50/p90/p99 de build e raster.
List<RenderMetric> frameMetrics(String id, List<FrameCost> frames) => [
  (name: '$id/frames', value: frames.length, unit: 'count'),
  (name: '$id/jank-frames', value: jankFrames(frames), unit: 'count'),
  (name: '$id/max-frame', value: maxFrame(frames), unit: 'us'),
  (name: '$id/vsync-overhead-max', value: maxVsync(frames), unit: 'us'),
  (
    name: '$id/vsync-overhead-p99',
    value: percentile([for (final f in frames) f.vsync], 0.99),
    unit: 'us',
  ),
  for (final (label, p) in [('p50', 0.5), ('p90', 0.9), ('p99', 0.99)]) ...[
    (
      name: '$id/build-$label',
      value: percentile([for (final f in frames) f.build], p),
      unit: 'us',
    ),
    (
      name: '$id/raster-$label',
      value: percentile([for (final f in frames) f.raster], p),
      unit: 'us',
    ),
  ],
];

/// Estouros de fatia desde [overrunsBefore] e o maior trabalho síncrono de
/// uma fatia desde a abertura (`max-slice`); com [maxBefore] (o valor no
/// início da medição), `max-slice-before` o acompanha: se os dois são
/// iguais, nenhuma fatia da medição passou do maior da abertura.
List<RenderMetric> sliceMetrics(
  String id,
  LayoutScheduler scheduler,
  int overrunsBefore, {
  int? maxBefore,
}) => [
  if (maxBefore != null)
    (name: '$id/max-slice-before', value: maxBefore, unit: 'us'),
  (
    name: '$id/slice-overruns',
    value: scheduler.sliceOverruns - overrunsBefore,
    unit: 'count',
  ),
  (name: '$id/max-slice', value: scheduler.maxSliceMicros, unit: 'us'),
];

const ReaderTheme _light = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF000000,
  link: 0xFF0000EE,
);

const ReaderTheme _dark = ReaderTheme(
  background: 0xFF121212,
  text: 0xFFE0E0E0,
  link: 0xFF8AB4F8,
);

/// Preferências do benchmark: a Noto Serif embutida no lugar das famílias
/// genéricas (nada de fontes do sistema) e [theme].
ReaderPreferences renderPreferences(ReaderTheme theme) => ReaderPreferences(
  genericFamilies: const {
    'serif': kBenchSerif,
    'sans-serif': kBenchSerif,
    'monospace': kBenchSerif,
  },
  theme: Preference(theme),
);

GalleyLayout _layout(ReadingMode mode) =>
    GalleyLayout(mode: mode, fallbackFamilies: const [kBenchSerif]);

/// Um leitor montado no [RenderHost].
final class _Reader {
  _Reader._(this.host, this.params, this.controller, this.viewport);

  final RenderHost host;
  final RenderParams params;
  final GalleyController controller;
  final Size viewport;

  /// Monta o `GalleyReader` (ainda sem livro) numa área de [viewport].
  static Future<_Reader> mount(
    RenderHost host,
    RenderParams params, {
    ReadingMode mode = ReadingMode.singlePage,
    Size viewport = kSingleViewport,
    ReaderTheme theme = _light,
    ValueNotifier<ReaderNote?>? noteSlot,
    DiagnosticSink? diagnostics,
  }) async {
    final controller = GalleyController(
      layout: _layout(mode),
      preferences: renderPreferences(theme),
      diagnostics: diagnostics,
    );
    await host.mount(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.fromSize(
            size: viewport,
            child: noteSlot == null
                ? GalleyReader(controller: controller)
                : Stack(
                    children: [
                      Positioned.fill(
                        child: GalleyReader(controller: controller),
                      ),
                      // A nota aberta, por cima do leitor (como um balão).
                      ValueListenableBuilder<ReaderNote?>(
                        valueListenable: noteSlot,
                        builder: (_, note, _) => note == null
                            ? const SizedBox.shrink()
                            : Positioned(
                                left: 20,
                                right: 20,
                                top: 200,
                                child: GalleyNoteView(
                                  controller: controller,
                                  note: note,
                                ),
                              ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    // O tamanho chega ao controller no layout do primeiro quadro.
    await host.frame();
    return _Reader._(host, params, controller, viewport);
  }

  LayoutScheduler get scheduler => readerSchedulerOf(controller)!;
  PageStore get store => readerEngineOf(controller).pages!;
  ReaderSession get session => readerEngineOf(controller).session!;
  SupervisedChapterSource get source =>
      readerSourceOf(controller)! as SupervisedChapterSource;

  /// Espera [f] completar (o motor depende dos quadros que pede). Com
  /// [force], força um quadro a cada passo: mede a recepção de um capítulo
  /// com o leitor ocupado (sem isso, nenhum quadro acontece enquanto o
  /// raiz só espera a resposta).
  Future<T> drive<T>(Future<T> f, {bool force = false}) async {
    var done = false;
    late T value;
    Object? error;
    StackTrace? stack;
    unawaited(
      f.then(
        (v) {
          value = v;
          done = true;
        },
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          done = true;
        },
      ),
    );
    final watch = Stopwatch()..start();
    while (!done) {
      if (watch.elapsed > params.timeout) {
        throw TimeoutException('passo do benchmark', params.timeout);
      }
      await (force ? host.frame() : host.tick());
    }
    if (error != null) Error.throwWithStackTrace(error!, stack!);
    return value;
  }

  /// Roda quadros até [condition] ser verdadeira.
  Future<void> until(
    bool Function() condition, {
    String Function()? why,
  }) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsed > params.timeout) {
        throw TimeoutException(
          'condição do benchmark${why == null ? '' : ': ${why()}'}',
          params.timeout,
        );
      }
      await host.tick();
    }
  }

  /// O tempo de [n] quadros (sem forçá-los).
  Future<void> frames(int n) async {
    for (var i = 0; i < n; i++) {
      await host.tick();
    }
  }

  /// Quadros que cobrem uma virada de página (a duração mais folga).
  int get turnFrames => (280 / 16).ceil() + 6;

  /// Abre [book] e espera o leitor ficar pronto.
  Future<void> open(EpubBook book) async {
    await drive(controller.open(book));
    if (controller.value.status is! ReaderReady) {
      throw StateError('o leitor não abriu: ${controller.value.status}');
    }
  }

  /// [count] viradas `slide`, [turnFrames] quadros depois de cada uma.
  Future<void> turn(int count) async {
    for (var i = 0; i < count; i++) {
      await drive(controller.next());
      await frames(turnFrames);
    }
  }

  void dispose() => controller.dispose();
}

Future<EpubBook> _largeBook(RenderParams p) => EpubBook.fromBytes(
  buildLargeRenderBook(
    chapters: p.chapters,
    wordsPerChapter: p.wordsPerChapter,
  ),
);

/// Um benchmark: o id e o corpo.
typedef RenderBench = ({
  String id,
  Future<List<RenderMetric>> Function(RenderHost host, RenderParams p) run,
});

/// Os benchmarks de render, em ordem.
final List<RenderBench> renderBenches = [
  (id: 'render/first-page', run: _firstPage),
  (id: 'render/open-jank', run: _openJank),
  (id: 'render/chapter-receive', run: _chapterReceive),
  (id: 'render/page-turn', run: _pageTurn),
  (id: 'render/scroll', run: _scroll),
  (id: 'render/theme-switch', run: _themeSwitch),
  (id: 'render/rss', run: _rss),
  (id: 'render/selection-drag', run: _selectionDrag),
  (id: 'render/note-open', run: _noteOpen),
  (id: 'render/note-open-other-file', run: _noteOpenOtherFile),
  (id: 'render/search-book', run: _searchBook),
];

/// Do `open` ao primeiro quadro com a página pintada.
Future<List<RenderMetric>> _firstPage(RenderHost host, RenderParams p) async {
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p);
  try {
    final watch = Stopwatch()..start();
    await r.open(book);
    await host.frame();
    watch.stop();
    return [
      (
        name: 'render/first-page/first-page',
        value: watch.elapsedMicroseconds,
        unit: 'us',
      ),
    ];
  } finally {
    r.dispose();
  }
}

/// Quadros do `open` até o worker entregar as estatísticas de todos os
/// capítulos (o worker percorre o livro; a coleta de lixo do grupo de
/// isolates entra).
Future<List<RenderMetric>> _openJank(RenderHost host, RenderParams p) async {
  const id = 'render/open-jank';
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p);
  try {
    host.startFrames();
    final watch = Stopwatch()..start();
    await r.open(book);
    final spine = book.spine.items.length;
    await r.until(() => r.source.statsDelivered >= spine);
    watch.stop();
    final frames = await host.stopFrames();
    return [
      ...frameMetrics(id, frames),
      (name: '$id/until-stats', value: watch.elapsedMicroseconds, unit: 'us'),
      ...sliceMetrics(id, r.scheduler, 0),
    ];
  } finally {
    r.dispose();
  }
}

/// Recepção de capítulos grandes no raiz: o pedido à resposta menos o
/// cálculo que o worker informa (cópia + desserialização) e o maior quadro
/// durante a recepção; mediana de [RenderParams.receiveRepeats] pedidos (`first-receive-*` é o
/// primeiro, a frio: o worker pode guardar o capítulo para os seguintes).
Future<List<RenderMetric>> _chapterReceive(
  RenderHost host,
  RenderParams p,
) async {
  const id = 'render/chapter-receive';
  final sizes = p.receiveSizes.entries.toList();
  final book = await EpubBook.fromBytes(
    buildRenderBook([
      chapterXhtmlOfSize(8 * 1024),
      for (final s in sizes) chapterXhtmlOfSize(s.value),
    ]),
  );
  final r = await _Reader.mount(host, p);
  try {
    await r.open(book);
    final out = <RenderMetric>[];
    for (var i = 0; i < sizes.length; i++) {
      final spine = i + 1;
      final receive = <int>[];
      final worker = <int>[];
      var biggestFrame = 0;
      var biggestVsync = 0;
      for (var n = 0; n < p.receiveRepeats; n++) {
        ChapterTiming? timing;
        final sub = r.source.timings.listen((t) {
          if (t.spine == spine) timing = t;
        });
        host.startFrames();
        await r.drive(r.source.chapter(spine), force: true);
        final frames = await host.stopFrames();
        await sub.cancel();
        final t = timing;
        if (t == null) throw StateError('sem ChapterTiming do capítulo $spine');
        receive.add(math.max(0, t.replyMicros - t.workerMicros));
        worker.add(t.workerMicros);
        biggestFrame = math.max(biggestFrame, maxFrame(frames));
        biggestVsync = math.max(biggestVsync, maxVsync(frames));
      }
      final label = sizes[i].key;
      out.addAll([
        (
          name: '$id/receive-$label',
          value: percentile(receive, 0.5),
          unit: 'us',
        ),
        (name: '$id/first-receive-$label', value: receive.first, unit: 'us'),
        (name: '$id/worker-$label', value: percentile(worker, 0.5), unit: 'us'),
        (name: '$id/max-frame-$label', value: biggestFrame, unit: 'us'),
        (
          name: '$id/vsync-overhead-max-$label',
          value: biggestVsync,
          unit: 'us',
        ),
      ]);
    }
    return out;
  } finally {
    r.dispose();
  }
}

/// [RenderParams.turns] viradas `slide`.
Future<List<RenderMetric>> _pageTurn(RenderHost host, RenderParams p) async {
  const id = 'render/page-turn';
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p);
  try {
    await r.open(book);
    await r.frames(r.turnFrames);
    final before = r.scheduler.sliceOverruns;
    final maxBefore = r.scheduler.maxSliceMicros;
    host.startFrames();
    await r.turn(p.turns);
    final frames = await host.stopFrames();
    return [
      ...frameMetrics(id, frames),
      (name: '$id/turns', value: p.turns, unit: 'count'),
      ...sliceMetrics(id, r.scheduler, before, maxBefore: maxBefore),
    ];
  } finally {
    r.dispose();
  }
}

ScrollPosition? _scrollPosition() {
  ScrollPosition? found;
  void visit(Element e) {
    if (found != null) return;
    if (e is StatefulElement && e.state is ScrollableState) {
      found = (e.state as ScrollableState).position;
      return;
    }
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return found;
}

/// Rolagem animada de [RenderParams.screens] telas.
Future<List<RenderMetric>> _scroll(RenderHost host, RenderParams p) async {
  const id = 'render/scroll';
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p, mode: ReadingMode.scroll);
  try {
    await r.open(book);
    await r.frames(10);
    final position = _scrollPosition();
    if (position == null) throw StateError('o leitor não tem Scrollable');
    final before = r.scheduler.sliceOverruns;
    final maxBefore = r.scheduler.maxSliceMicros;
    host.startFrames();
    for (var i = 0; i < p.screens; i++) {
      await r.drive(
        position.animateTo(
          position.pixels + r.viewport.height,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
        ),
      );
    }
    final frames = await host.stopFrames();
    return [
      ...frameMetrics(id, frames),
      (name: '$id/screens', value: p.screens, unit: 'count'),
      ...sliceMetrics(id, r.scheduler, before, maxBefore: maxBefore),
    ];
  } finally {
    r.dispose();
  }
}

/// [RenderParams.switches] trocas claro ↔ escuro no lado a lado (6 páginas
/// montadas): jank, maior quadro e tempo até a geração de cor nova estar
/// toda na tela (N3).
Future<List<RenderMetric>> _themeSwitch(RenderHost host, RenderParams p) async {
  const id = 'render/theme-switch';
  final book = await _largeBook(p);
  final r = await _Reader.mount(
    host,
    p,
    mode: ReadingMode.spread,
    viewport: kSpreadViewport,
  );
  try {
    await r.open(book);
    await r.drive(r.controller.goToSpine(math.min(2, p.chapters - 1)));
    // Para o meio do capítulo: sem página sozinha no começo do par, as 6
    // páginas (vista anterior, atual e seguinte) ficam montadas.
    for (var i = 0; i < 3; i++) {
      await r.drive(r.controller.next());
    }
    bool allReady() {
      final pages = r.session.mountedPages;
      return pages.length == 6 &&
          pages.every(
            (k) =>
                r.store.snapshotOf(k)?.colorGeneration ==
                r.store.colorGeneration,
          );
    }

    String why() =>
        'páginas ${r.session.mountedPages.length}, geração '
        '${r.store.colorGeneration}, snapshots '
        '${[for (final k in r.session.mountedPages) r.store.snapshotOf(k)?.colorGeneration]}, '
        '${r.controller.value}';
    await r.until(allReady, why: why);
    await r.frames(4);
    final mounted = r.session.mountedPages.length;
    final before = r.scheduler.sliceOverruns;
    final maxBefore = r.scheduler.maxSliceMicros;
    final until = <int>[];
    host.startFrames();
    for (var i = 0; i < p.switches; i++) {
      final generation = r.store.colorGeneration;
      final watch = Stopwatch()..start();
      r.controller.preferences = renderPreferences(i.isEven ? _dark : _light);
      await r.until(
        () => r.store.colorGeneration > generation && allReady(),
        why: why,
      );
      await host.frame();
      watch.stop();
      until.add(watch.elapsedMicroseconds);
      await r.frames(3);
    }
    final frames = await host.stopFrames();
    return [
      ...frameMetrics(id, frames),
      (name: '$id/mounted-pages', value: mounted, unit: 'count'),
      (name: '$id/until-p50', value: percentile(until, 0.5), unit: 'us'),
      (name: '$id/until-max', value: percentile(until, 1), unit: 'us'),
      ...sliceMetrics(id, r.scheduler, before, maxBefore: maxBefore),
    ];
  } finally {
    r.dispose();
  }
}

/// RSS depois de abrir, depois de [RenderParams.rssTurns] viradas e o
/// pico.
Future<List<RenderMetric>> _rss(RenderHost host, RenderParams p) async {
  const id = 'render/rss';
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p);
  try {
    await r.open(book);
    await r.frames(r.turnFrames);
    final afterOpen = ProcessInfo.currentRss;
    await r.turn(p.rssTurns);
    return [
      (name: '$id/after-open', value: afterOpen, unit: 'bytes'),
      (name: '$id/after-turns', value: ProcessInfo.currentRss, unit: 'bytes'),
      (name: '$id/max', value: ProcessInfo.maxRss, unit: 'bytes'),
    ];
  } finally {
    r.dispose();
  }
}

/// Quadros de [RenderParams.dragFrames] de arraste de alça: por quadro, a
/// consulta (`positionAt` + `rectsFor`, síncrona), o `select` (síncrono) e,
/// pelos quadros medidos do motor, o build e o raster da repintura das
/// camadas, em µs. Meta informativa: a consulta abaixo de 1 ms. (O tempo de
/// parede do quadro não entra: é o do vsync.)
Future<List<RenderMetric>> _selectionDrag(
  RenderHost host,
  RenderParams p,
) async {
  const id = 'render/selection-drag';
  final book = await _largeBook(p);
  final r = await _Reader.mount(host, p);
  try {
    await r.open(book);
    await r.frames(r.turnFrames);
    final anchor = r.controller.positionAt(const Offset(60, 100));
    if (anchor == null) throw StateError('sem texto sob o ponto de partida');
    // Aquece: o texto do capítulo precisa estar no cache da sessão.
    final first = r.controller.positionAt(const Offset(300, 200));
    if (first == null) throw StateError('sem texto sob o ponto de teste');
    r.session.select(anchor, first, adjusting: true);
    await r.until(
      () => r.controller.selection.value != null,
      why: () => 'seleção publicada',
    );
    final n = p.dragFrames;
    final query = <int>[];
    final selectUs = <int>[];
    var last = first;
    host.startFrames();
    for (var i = 0; i < n; i++) {
      final t = i / math.max(1, n - 1);
      final point = Offset(60 + 290 * t, 100 + 560 * t);
      final watch = Stopwatch()..start();
      final end = r.controller.positionAt(point) ?? last;
      final rects = r.controller.rectsFor(anchor, end);
      final queryUs = watch.elapsedMicroseconds;
      if (rects.isEmpty && end > anchor) {
        throw StateError('o intervalo arrastado não tem caixas');
      }
      last = end;
      watch
        ..reset()
        ..start();
      r.session.select(anchor, end, adjusting: true);
      selectUs.add(watch.elapsedMicroseconds);
      query.add(queryUs);
      await host.frame();
    }
    final frames = await host.stopFrames();
    r.session.settleSelection();
    return [
      (name: '$id/drag-frames', value: n, unit: 'count'),
      (name: '$id/query-p50', value: percentile(query, 0.5), unit: 'us'),
      (name: '$id/query-p90', value: percentile(query, 0.9), unit: 'us'),
      (name: '$id/query-max', value: percentile(query, 1), unit: 'us'),
      (name: '$id/select-p50', value: percentile(selectUs, 0.5), unit: 'us'),
      (name: '$id/select-p90', value: percentile(selectUs, 0.9), unit: 'us'),
      (name: '$id/select-max', value: percentile(selectUs, 1), unit: 'us'),
      ...frameMetrics(id, frames),
    ];
  } finally {
    r.dispose();
  }
}

/// XHTML do capítulo da nota: a chamada na primeira linha (sem recuo, na
/// borda esquerda), o texto e o `aside` da nota no fim.
Uint8List _noteChapterXhtml(int words) {
  final body = utf8.decode(chapterXhtml(words));
  return Uint8List.fromList(
    utf8.encode(
      body
          .replaceFirst(
            '<html xmlns="http://www.w3.org/1999/xhtml"',
            '<html xmlns="http://www.w3.org/1999/xhtml" '
                'xmlns:epub="http://www.idpf.org/2007/ops"',
          )
          .replaceFirst(
            '<body>',
            '<body><p style="text-indent:0"><a epub:type="noteref" '
                'href="#nota1" id="ref1">[1]</a> Texto da chamada.</p>',
          )
          .replaceFirst(
            '</body>',
            '<aside epub:type="footnote" id="nota1"><p>Nota de rodapé do '
                'benchmark, com algumas palavras para ocupar duas ou três '
                'linhas quando paginada na largura do balão.</p></aside>'
                '</body>',
          ),
    ),
  );
}

/// Latência de abrir uma nota: do toque na chamada ao fragmento pintado
/// (classificação no worker, o fragmento, o layout pelo agendador e o
/// quadro), em µs. A primeira (`first`) é a fria; `p50` das
/// [RenderParams.noteOpens] seguintes. Acima de 100 ms é problema.
Future<List<RenderMetric>> _noteOpen(RenderHost host, RenderParams p) async {
  const id = 'render/note-open';
  final book = await EpubBook.fromBytes(
    buildRenderBook([
      _noteChapterXhtml(p.wordsPerChapter),
      for (var i = 1; i < p.chapters; i++) chapterXhtml(p.wordsPerChapter),
    ]),
  );
  final slot = ValueNotifier<ReaderNote?>(null);
  final r = await _Reader.mount(host, p, noteSlot: slot);
  try {
    await r.open(book);
    await r.frames(r.turnFrames);
    final notes = StreamIterator<ReaderEvent>(
      r.controller.events.where((e) => e is NoteTapped),
    );
    // Acha a chamada: o primeiro toque consumido (o texto do capítulo
    // chega do worker; até lá o toque não consome).
    Offset? point;
    int? firstUs;
    final watch = Stopwatch();
    final scan = Stopwatch()..start();
    while (point == null) {
      for (var y = 4.0; y < 60 && point == null; y += 4) {
        for (var x = 2.0; x < 80; x += 3) {
          watch
            ..reset()
            ..start();
          if (r.session.tapLink(Offset(x, y))) {
            point = Offset(x, y);
            firstUs = await _awaitNote(r, notes, slot, watch);
            break;
          }
        }
      }
      if (point == null) {
        if (scan.elapsed > p.timeout) {
          throw TimeoutException('chamada de nota não achada', p.timeout);
        }
        await r.host.tick();
      }
    }
    final warm = <int>[];
    for (var i = 0; i < p.noteOpens; i++) {
      slot.value = null;
      await host.frame();
      watch
        ..reset()
        ..start();
      if (!r.session.tapLink(point)) throw StateError('toque não consumido');
      warm.add(await _awaitNote(r, notes, slot, watch));
    }
    await notes.cancel();
    return [
      (name: '$id/first', value: firstUs!, unit: 'us'),
      (name: '$id/p50', value: percentile(warm, 0.5), unit: 'us'),
      (name: '$id/max', value: percentile(warm, 1), unit: 'us'),
      (name: '$id/opens', value: warm.length + 1, unit: 'count'),
    ];
  } finally {
    r.dispose();
    slot.dispose();
  }
}

/// Notas de fim do arquivo de notas de `render/note-open-other-file`.
const int _kOtherFileNotes = 400;

/// XHTML do capítulo de `render/note-open-other-file`: [calls] chamadas,
/// uma por parágrafo no começo (sem recuo, na borda esquerda), para as
/// notas `e1`… de [notesFile], e o texto.
Uint8List _otherFileCallsXhtml(int words, int calls, String notesFile) {
  final body = utf8.decode(chapterXhtml(words));
  return Uint8List.fromList(
    utf8.encode(
      body
          .replaceFirst(
            '<html xmlns="http://www.w3.org/1999/xhtml"',
            '<html xmlns="http://www.w3.org/1999/xhtml" '
                'xmlns:epub="http://www.idpf.org/2007/ops"',
          )
          .replaceFirst(
            '<body>',
            <String>[
              '<body>',
              for (var i = 1; i <= calls; i++)
                '<p style="text-indent:0"><a epub:type="noteref" '
                    'href="$notesFile#e$i" id="r$i">[$i]</a> Chamada $i.</p>',
            ].join(),
          ),
    ),
  );
}

/// XHTML do arquivo de notas: [_kOtherFileNotes] notas de fim em `ol/li`
/// (~250 KiB, o caso EPUB 3 comum de `notas.xhtml`).
Uint8List _otherFileNotesXhtml() {
  final sb = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Notas</title>'
    '</head><body><section epub:type="endnotes"><h1>Notas</h1><ol>',
  );
  for (var i = 1; i <= _kOtherFileNotes; i++) {
    sb.write(
      '<li id="e$i" epub:type="endnote"><p>Nota de fim $i do benchmark, '
      '${'com texto bastante para ocupar algumas linhas no balão. ' * 8}'
      '<a href="c0.xhtml#r$i" epub:type="backlink">↩</a></p></li>',
    );
  }
  sb.write('</ol></section></body></html>');
  return Uint8List.fromList(utf8.encode(sb.toString()));
}

/// Latência de abrir notas de fim num arquivo próprio, fora da janela de
/// leitura (o último item do spine): do toque ao fragmento pintado, em
/// µs, cada toque numa chamada diferente (o cache de fragmentos da sessão
/// não serve; cada nota vai ao worker). `first` é a fria (lê e casa o
/// arquivo de notas); `p50` e `max` das [RenderParams.noteOpens] chamadas
/// seguintes (o worker guarda o arquivo de notas). Acima de 100 ms é
/// problema.
Future<List<RenderMetric>> _noteOpenOtherFile(
  RenderHost host,
  RenderParams p,
) async {
  const id = 'render/note-open-other-file';
  final calls = p.noteOpens + 1;
  // Com 1 capítulo de texto o arquivo de notas seria o vizinho (retido).
  final chapters = math.max(3, p.chapters);
  final notesFile = 'c$chapters.xhtml';
  final book = await EpubBook.fromBytes(
    buildRenderBook([
      _otherFileCallsXhtml(p.wordsPerChapter, calls, notesFile),
      for (var i = 1; i < chapters; i++) chapterXhtml(p.wordsPerChapter),
      _otherFileNotesXhtml(),
    ]),
  );
  final slot = ValueNotifier<ReaderNote?>(null);
  final r = await _Reader.mount(host, p, noteSlot: slot);
  try {
    await r.open(book);
    await r.frames(r.turnFrames);
    final notes = StreamIterator<ReaderEvent>(
      r.controller.events.where((e) => e is NoteTapped),
    );
    // Varre as linhas do começo da página: cada toque consumido abre uma
    // nota; só a primeira abertura de cada chamada conta (as outras linhas
    // da mesma chamada saem do cache da sessão).
    final seen = <String>{};
    final times = <int>[];
    final watch = Stopwatch();
    final scan = Stopwatch()..start();
    var y = 4.0;
    while (times.length < calls) {
      if (y > r.viewport.height) {
        if (scan.elapsed > p.timeout) {
          throw TimeoutException('chamadas de nota não achadas', p.timeout);
        }
        // O texto do capítulo ainda não chegou: recomeça.
        await r.host.tick();
        y = 4;
        continue;
      }
      for (var x = 2.0; x < 80; x += 3) {
        watch
          ..reset()
          ..start();
        if (!r.session.tapLink(Offset(x, y))) continue;
        final us = await _awaitNote(r, notes, slot, watch);
        if (seen.add(slot.value!.id)) times.add(us);
        slot.value = null;
        await host.frame();
        break;
      }
      y += 4;
    }
    await notes.cancel();
    final warm = times.sublist(1);
    return [
      (name: '$id/first', value: times.first, unit: 'us'),
      (name: '$id/p50', value: percentile(warm, 0.5), unit: 'us'),
      (name: '$id/max', value: percentile(warm, 1), unit: 'us'),
      (name: '$id/opens', value: times.length, unit: 'count'),
    ];
  } finally {
    r.dispose();
    slot.dispose();
  }
}

/// Espera o `NoteTapped`, monta a nota em [slot] e espera o fragmento
/// pintado (o `GalleyNoteView` com altura e um quadro depois); [watch] já
/// está correndo (começou no toque). µs.
Future<int> _awaitNote(
  _Reader r,
  StreamIterator<ReaderEvent> notes,
  ValueNotifier<ReaderNote?> slot,
  Stopwatch watch,
) async {
  final tapped = await r.drive(notes.moveNext());
  if (!tapped) throw StateError('sem NoteTapped');
  slot.value = (notes.current as NoteTapped).note;
  await r.until(() => _noteViewHeight() > 0, why: () => 'nota pintada');
  await r.host.frame();
  return watch.elapsedMicroseconds;
}

double _noteViewHeight() {
  double h = 0;
  void visit(Element e) {
    if (e.widget is GalleyNoteView) {
      h = (e.renderObject as RenderBox?)?.size.height ?? 0;
      return;
    }
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return h;
}

/// Conta os diagnósticos por código (o `render/search-book` quer saber do
/// `reading.textCacheLimited`).
final class _CountingSink implements DiagnosticSink {
  final Map<String, int> counts = {};

  @override
  void report(Diagnostic diagnostic) =>
      counts[diagnostic.code] = (counts[diagnostic.code] ?? 0) + 1;
}

/// Uma busca de [term] com os tempos do primeiro resultado e do `done`;
/// [onTick] recebe os µs desde o início da busca antes de cada espera de
/// quadro (a navegação concorrente), a primeira vez com 0.
Future<({int firstHit, int done, int found, bool truncated})> _timedSearch(
  _Reader r,
  String term, {
  required void Function(int micros) onTick,
}) async {
  final watch = Stopwatch()..start();
  int? firstHit;
  int? doneAt;
  var found = 0;
  var truncated = false;
  final search = r.controller.search(
    term,
    options: const SearchOptions(maxResults: 1 << 20),
  );
  final sub = search.results.listen((_) {
    found++;
    firstHit ??= watch.elapsedMicroseconds;
  });
  unawaited(
    search.done.then((s) {
      truncated = s.truncated;
      doneAt = watch.elapsedMicroseconds;
    }, onError: (Object _) => doneAt = watch.elapsedMicroseconds),
  );
  while (doneAt == null) {
    if (watch.elapsed > r.params.timeout) {
      search.cancel();
      throw TimeoutException('busca do benchmark', r.params.timeout);
    }
    onTick(watch.elapsedMicroseconds);
    await r.host.tick();
  }
  await sub.cancel();
  return (
    firstHit: firstHit ?? doneAt!,
    done: doneAt!,
    found: found,
    truncated: truncated,
  );
}

/// Intervalo mínimo entre os `goToSpine` para capítulos fora da janela
/// durante a busca (µs): vários pedidos `target` atrás dos capítulos da
/// busca. Cada salto só sai depois que o anterior completa.
const int _kJumpEveryMicros = 25000;

/// Intervalo entre os `next()` durante a busca (µs).
const int _kNextEveryMicros = 100000;

/// Busca no livro inteiro com o leitor em uso (informativo): abre o livro,
/// espera o fim do `stats()`, busca [RenderParams.searchTerm] enquanto vira
/// páginas (`next()` a cada 100 ms) e salta para capítulos fora da janela
/// (`goToSpine` a cada 25 ms, a começar no instante 0): são os pedidos
/// `target` que esperam atrás da busca. Repete a busca depois de um
/// `restyle` de `fontSize` (o texto guardado no worker tem de valer). Só os
/// `ChapterTiming` `target` recebidos **entre o início e o `done` da busca**
/// entram em `target-during-search` e `max-target-wait`. Metas: espera do
/// `target` <= 16 ms e nenhum quadro perdido no raiz.
Future<List<RenderMetric>> _searchBook(RenderHost host, RenderParams p) async {
  const id = 'render/search-book';
  final path = p.searchBookPath;
  final book = await EpubBook.fromBytes(
    path != null
        ? await File(path).readAsBytes()
        : buildSearchRenderBook(
            chapters: p.searchChapters,
            wordsPerChapter: p.searchWordsPerChapter,
          ),
  );
  final term = p.searchTerm ?? kSearchBookTerm;
  final sink = _CountingSink();
  final r = await _Reader.mount(host, p, diagnostics: sink);
  StreamSubscription<ChapterTiming>? timings;
  var searching = false;
  var maxTargetWait = 0;
  var targetDuring = 0;
  try {
    await r.open(book);
    timings = r.source.timings.listen((t) {
      if (!searching || t.priority != ChapterPriority.target) return;
      targetDuring++;
      maxTargetWait = math.max(maxTargetWait, t.queueMicros);
    });
    final spine = book.spine.items.length;
    await r.until(() => r.source.statsDelivered >= spine);
    await r.frames(5);
    final before = r.scheduler.sliceOverruns;
    final maxBefore = r.scheduler.maxSliceMicros;
    void swallow(Future<Object?> f) =>
        unawaited(f.then<void>((_) {}, onError: (Object _) {}));

    // Capítulos longe da janela de leitura, alternando extremos do livro.
    final targets = <int>[
      for (var i = 0; i < spine; i++) i.isEven ? spine - 1 - i ~/ 2 : i ~/ 2,
    ];
    var jump = 0;
    var lastJump = -_kJumpEveryMicros;
    var lastNext = 0;
    // O próximo salto só sai depois que o anterior completa: um salto novo
    // muda o foco e rebaixa o pedido do anterior a `background` (correto
    // para o leitor, que já saiu daquele capítulo). Sem esperar, o pedido
    // `target` preso atrás da primeira busca (lenta no JIT frio) era sempre
    // rebaixado e `target-during-first-search` dava 0 conforme a carga.
    var jumping = false;
    void onTick(int micros) {
      if (!jumping && micros - lastJump >= _kJumpEveryMicros) {
        lastJump = micros;
        jumping = true;
        unawaited(
          r.controller
              .goToSpine(targets[jump++ % targets.length])
              .then<void>((_) {}, onError: (Object _) {})
              .whenComplete(() => jumping = false),
        );
      }
      if (micros - lastNext >= _kNextEveryMicros) {
        lastNext = micros;
        swallow(r.controller.next());
      }
    }

    host.startFrames();
    searching = true;
    final first = await _timedSearch(r, term, onTick: onTick);
    searching = false;
    await r.frames(r.turnFrames);

    r.controller.preferences = renderPreferences(_light)
        .copyWith(fontSize: const Preference(22));
    await r.frames(10);
    lastJump = -_kJumpEveryMicros;
    lastNext = 0;
    final duringFirst = targetDuring;
    final waitFirst = maxTargetWait;
    searching = true;
    final second = await _timedSearch(r, term, onTick: onTick);
    searching = false;
    final frames = await host.stopFrames();
    return [
      ...frameMetrics(id, frames),
      (name: '$id/chapters', value: spine, unit: 'count'),
      (name: '$id/first-hit', value: first.firstHit, unit: 'us'),
      (name: '$id/done', value: first.done, unit: 'us'),
      (name: '$id/found', value: first.found, unit: 'count'),
      (name: '$id/truncated', value: first.truncated ? 1 : 0, unit: 'count'),
      (name: '$id/first-hit-after-restyle', value: second.firstHit, unit: 'us'),
      (name: '$id/done-after-restyle', value: second.done, unit: 'us'),
      (name: '$id/found-after-restyle', value: second.found, unit: 'count'),
      (name: '$id/max-target-wait', value: maxTargetWait, unit: 'us'),
      (name: '$id/max-target-wait-first', value: waitFirst, unit: 'us'),
      (name: '$id/target-during-search', value: targetDuring, unit: 'count'),
      (
        name: '$id/target-during-first-search',
        value: duringFirst,
        unit: 'count',
      ),
      (
        name: '$id/text-cache-limited',
        value: sink.counts[DiagnosticCodes.readingTextCacheLimited] ?? 0,
        unit: 'count',
      ),
      ...sliceMetrics(id, r.scheduler, before, maxBefore: maxBefore),
    ];
  } finally {
    await timings?.cancel();
    r.dispose();
  }
}
