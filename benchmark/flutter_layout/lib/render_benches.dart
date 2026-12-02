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
import 'dart:io';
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

import 'paging.dart' show kBenchSerif;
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
    this.receiveSizes = const {'100k': 100 * 1024, '1m': 1024 * 1024},
    this.receiveRepeats = 5,
    this.timeout = const Duration(minutes: 3),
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

  /// Capítulos de `render/chapter-receive`: rótulo → bytes de XHTML.
  final Map<String, int> receiveSizes;

  /// Pedidos de cada tamanho em `render/chapter-receive` (mediana).
  final int receiveRepeats;

  /// Espera máxima de cada passo que depende do motor.
  final Duration timeout;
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
  }) async {
    final controller = GalleyController(
      layout: _layout(mode),
      preferences: renderPreferences(theme),
    );
    await host.mount(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.fromSize(
            size: viewport,
            child: GalleyReader(controller: controller),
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
