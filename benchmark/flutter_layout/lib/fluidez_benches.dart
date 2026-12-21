// ignore_for_file: implementation_imports, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member

/// Medição da fluidez da rolagem contínua (perf/fluidez-medicao): quanto
/// custa preparar uma faixa (layout, `ui.Paragraph` de pintura, gravação do
/// `Picture`, raster), quanta memória ela ocupa, e o que um arremesso de
/// verdade mostra quadro a quadro. Só instrumentação: nada aqui é do motor.
///
/// - `fluidez/strip-costs`: o paginador com o medidor real e a Noto Serif,
///   sem `runApp` (o raster é o `Picture.toImage`).
/// - `fluidez/fling`: o leitor inteiro (`runApp`), arremessos de 2.000,
///   5.000 e 8.000 px/s dentro de um capítulo posto e cruzando a fronteira
///   logo depois de um salto (com uma animação do app: o ocioso não roda).
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf, readerSchedulerOf, readerSourceOf;
import 'package:galley/src/features/reader/data/chapter_supervisor.dart'
    show SupervisedChapterSource;
import 'package:galley/src/features/reader/presentation/page_store.dart'
    show kDefaultPaintContext;
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/scroll/strip_skeleton.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;

import 'paging.dart';
import 'render_benches.dart';
import 'render_book.dart';

/// Os benchmarks da fluidez.
final List<RenderBench> fluidezBenches = [
  (id: 'fluidez/strip-costs', run: _stripCosts),
  (id: 'fluidez/fling', run: _fling),
  (id: 'fluidez/memory', run: _memory),
];

const double _w = 412;
const double _h = 720;

double _ms(int us) => us / 1000;

String _f(num v, [int d = 2]) => v.toStringAsFixed(d);

String _stats(List<num> xs, String unit) {
  if (xs.isEmpty) return 'n=0';
  final s = [...xs]..sort();
  num p(double q) => s[((q * s.length).ceil() - 1).clamp(0, s.length - 1)];
  final mean = s.fold<num>(0, (a, b) => a + b) / s.length;
  return 'n=${s.length} média=${_f(mean)}$unit p50=${_f(p(0.5))}$unit '
      'p90=${_f(p(0.9))}$unit máx=${_f(s.last)}$unit';
}

void _log(String line) => stdout.writeln('fluidez: $line');

final class _Counting implements TextMeasurer {
  static const FlutterTextMeasurer _inner = FlutterTextMeasurer();
  int calls = 0;
  int chars = 0;
  final Stopwatch watch = Stopwatch();

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    calls++;
    chars += spec.text.length;
    watch.start();
    try {
      return _inner.layout(spec, width);
    } finally {
      watch.stop();
    }
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    calls++;
    watch.start();
    try {
      return _inner.relayout(previous, width);
    } finally {
      watch.stop();
    }
  }
}

_Counting _counter = _Counting();

BookPaginator _paginatorFor(ChapterInput chapter, ReadingMode mode) =>
    BookPaginator(
      chapterCount: 1,
      provider: (_) async => chapter,
      measurer: _counter = _Counting(),
      config: LayoutConfig(
        viewportWidth: _w,
        viewportHeight: _h,
        mode: mode,
        fonts: const FontContext(fallbackFamilies: [kBenchSerif]),
      ),
      resources: (_) async => null,
      imageSizes: (_, _) async => const {},
      hyphenators: HyphenationCatalog.forLanguage,
      bookLanguage: 'pt-BR',
    );

const DocumentPosition _origin = DocumentPosition(0, 0, 0);

/// O capítulo como o worker entrega: com a árvore de caixas e o resumo
/// (feitos no isolate do worker, fora do isolate da UI); o tempo deles vai
/// em [workerMicros].
ChapterInput _workerInput(int words, List<int> workerMicros) {
  final base = styledChapter(chapterXhtml(words));
  final sw = Stopwatch()..start();
  final boxes = buildBoxTree(
    base.document,
    base.styled,
    sink: const NullDiagnosticSink(),
  );
  final summary = ChapterSummary.of(base);
  sw.stop();
  workerMicros.add(sw.elapsedMicroseconds);
  return ChapterInput(
    document: base.document,
    styled: base.styled,
    boxes: boxes,
    summary: summary,
  );
}

Future<int> _rssKb() async {
  // Duas voltas do laço de eventos: deixa o GC de Dart soltar o que puder.
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return ProcessInfo.currentRss ~/ 1024;
}

Future<List<RenderMetric>> _stripCosts(RenderHost host, RenderParams p) async {
  // Aquece o medidor e o shaper (a primeira montagem paga caches de fonte).
  {
    final warm = styledChapter(chapterXhtml(2000));
    final pw = _paginatorFor(warm, ReadingMode.scroll);
    await completePaginator(pw);
  }

  for (final words in const [3000, 15000, 60000]) {
    final worker = <int>[];
    final chapter = _workerInput(words, worker);
    final paragraphs = (words / 60).ceil();

    // 1. Layout do capítulo inteiro (rolagem: uma página de altura infinita
    //    fatiada em faixas no fim) e da primeira página no modo paginado (o
    //    custo de emitir só o começo: a "faixa parcial").
    final scroll = _paginatorFor(chapter, ReadingMode.scroll);
    final t0 = Stopwatch()..start();
    await completePaginator(scroll);
    t0.stop();
    final strips = scroll.index.pageCountOf(0);

    final scrollMeasure =
        '${_counter.calls}chamadas/${_counter.chars}car/${_f(_ms(_counter.watch.elapsedMicroseconds))}ms';
    final paged = _paginatorFor(chapter, ReadingMode.singlePage);
    final t1 = Stopwatch()..start();
    while (paged.index.length < 1) {
      final r = await paged.step(target: _origin, budgetMicros: 1 << 30);
      if (r == LayoutStep.complete) break;
    }
    t1.stop();
    final firstMeasure =
        '${_counter.calls}chamadas/${_counter.chars}car/${_f(_ms(_counter.watch.elapsedMicroseconds))}ms';
    // Com orçamento de 4 ms (como no leitor): passos até a primeira página.
    final paged4 = _paginatorFor(chapter, ReadingMode.singlePage);
    var steps4 = 0;
    final t4 = Stopwatch()..start();
    while (paged4.index.length < 1) {
      steps4++;
      final r = await paged4.step(target: _origin, budgetMicros: 4000);
      if (r == LayoutStep.complete) break;
    }
    t4.stop();
    if (words == 15000) {
      final probe = _paginatorFor(chapter, ReadingMode.singlePage);
      final trace = <String>[];
      for (var i = 0; i < 60 && probe.index.length < 4; i++) {
        await probe.step(target: _origin, budgetMicros: 1000);
        trace.add('${_counter.calls}:${probe.index.length}');
      }
      _log('sonda-1ms chamadas:páginas ${trace.join(' ')}');
    }
    final pagedAll = Stopwatch()..start();
    await completePaginator(paged4);
    pagedAll.stop();
    _log(
      'layout palavras=$words parágrafos≈$paragraphs faixas=$strips '
      'caixas+resumo(worker)=${_f(_ms(worker.first))}ms '
      'capítulo-inteiro-rolagem=${_f(_ms(t0.elapsedMicroseconds))}ms '
      '(${_f(_ms(t0.elapsedMicroseconds) / math.max(1, strips))}ms/faixa) '
      'primeira-página-paginado=${_f(_ms(t1.elapsedMicroseconds))}ms '
      'primeira-página-em-fatias-4ms=${_f(_ms(t4.elapsedMicroseconds))}ms/$steps4 passos '
      'resto-paginado=${_f(_ms(pagedAll.elapsedMicroseconds))}ms '
      'páginas=${paged4.index.length} '
      'medição-rolagem=$scrollMeasure medição-1ª-página=$firstMeasure',
    );

    // 2. Por faixa: montar os parágrafos de pintura, gravar o Picture,
    //    rasterizar (toImage), bytes do Picture.
    final colors = ChapterColors.of(
      chapter.styled,
      tree: chapter.document.tree,
    );
    final build = <num>[];
    final record = <num>[];
    final raster = <num>[];
    final skeletonExact = <num>[];
    final skeletonGeneric = <num>[];
    final bytes = <num>[];
    final units = <num>[];
    final chars = <num>[];
    final perChar = <num>[];
    final n = math.min(strips, 40);
    final heldParagraphs = <PagePaintParagraphs>[];
    final heldPictures = <ui.Picture>[];
    final rss0 = await _rssKb();
    for (var i = 0; i < n; i++) {
      final page = await scroll.page(i);
      final size = ui.Size(_w, scroll.scrollStripHeightOf(i));
      final sw = Stopwatch()..start();
      final builder = PagePaintParagraphsBuilder(
        page,
        colors,
        fallbackText: 0xFF000000,
      );
      builder.step(1 << 30);
      final result = builder.result;
      sw.stop();
      build.add(_ms(sw.elapsedMicroseconds));
      var c = 0;
      final seen = <int>{};
      for (final it in page.items) {
        if (it is TextLinesItem && seen.add(it.paragraph)) {
          c += page.paragraphs[it.paragraph].spec.text.length;
        }
      }
      units.add(seen.length);
      chars.add(c);
      perChar.add(sw.elapsedMicroseconds / math.max(1, c));

      sw
        ..reset()
        ..start();
      final recorder = ui.PictureRecorder();
      paintPage(
        ui.Canvas(recorder),
        page,
        size,
        result,
        colors,
        kDefaultPaintContext,
      );
      final picture = recorder.endRecording();
      sw.stop();
      record.add(_ms(sw.elapsedMicroseconds));

      // O esqueleto da faixa (exato e genérico) num PictureRecorder.
      final strip = ui.Rect.fromLTWH(0, 0, size.width, size.height);
      sw
        ..reset()
        ..start();
      final skRecorder = ui.PictureRecorder();
      paintStripSkeleton(
        ui.Canvas(skRecorder),
        strip,
        page,
        theme: kDefaultPaintContext,
        margins: const PageInsets.all(24),
        lineHeight: 24,
      );
      skRecorder.endRecording().dispose();
      sw.stop();
      skeletonExact.add(_ms(sw.elapsedMicroseconds));
      sw
        ..reset()
        ..start();
      final skRecorder2 = ui.PictureRecorder();
      paintStripSkeleton(
        ui.Canvas(skRecorder2),
        strip,
        null,
        theme: kDefaultPaintContext,
        margins: const PageInsets.all(24),
        lineHeight: 24,
      );
      skRecorder2.endRecording().dispose();
      sw.stop();
      skeletonGeneric.add(_ms(sw.elapsedMicroseconds));
      bytes.add(picture.approximateBytesUsed);

      sw
        ..reset()
        ..start();
      final image = await picture.toImage(_w.round(), size.height.ceil());
      sw.stop();
      raster.add(_ms(sw.elapsedMicroseconds));
      image.dispose();
      heldParagraphs.add(result);
      heldPictures.add(picture);
    }
    final rss1 = await _rssKb();
    for (final pp in heldParagraphs) {
      pp.dispose();
    }
    final rss2 = await _rssKb();
    for (final pic in heldPictures) {
      pic.dispose();
    }
    final rss3 = await _rssKb();
    _log('faixa palavras=$words parágrafos-por-faixa ${_stats(units, '')}');
    _log('faixa palavras=$words caracteres-por-faixa ${_stats(chars, '')}');
    _log('faixa palavras=$words montar-paragrafos ${_stats(build, 'ms')}');
    _log('faixa palavras=$words µs-por-caractere ${_stats(perChar, '')}');
    _log('faixa palavras=$words gravar-picture ${_stats(record, 'ms')}');
    _log('faixa palavras=$words esqueleto ${_stats(skeletonExact, 'ms')}');
    _log(
      'faixa palavras=$words esqueleto-genérico ${_stats(skeletonGeneric, 'ms')}',
    );
    _log('faixa palavras=$words raster-toImage ${_stats(raster, 'ms')}');
    _log('faixa palavras=$words picture-bytes ${_stats(bytes, 'B')}');
    _log(
      'memória palavras=$words faixas=$n rss-antes=${rss0}KB '
      'com-paragrafos+pictures=${rss1}KB (+${(rss1 - rss0) / n}KB/faixa) '
      'sem-paragrafos=${rss2}KB (parágrafos ≈${(rss1 - rss2) / n}KB/faixa) '
      'sem-pictures=${rss3}KB (pictures ≈${(rss2 - rss3) / n}KB/faixa)',
    );

    // 3. Os medidos do capítulo inteiro em memória (o que a rolagem prende).
    final rssA = await _rssKb();
    final again = _paginatorFor(
      _workerInput(words, worker),
      ReadingMode.scroll,
    );
    await completePaginator(again);
    final pages = <PageContent>[
      for (var i = 0; i < again.index.pageCountOf(0); i++) await again.page(i),
    ];
    final rssB = await _rssKb();
    _log(
      'memória-medidos palavras=$words faixas=${pages.length} '
      'rss+${rssB - rssA}KB (≈${_f((rssB - rssA) / math.max(1, pages.length))}KB/faixa)',
    );
  }

  // 4. dart:ui fora do isolate da UI.
  final iso = await Isolate.run(() {
    final out = <String>[];
    try {
      final sw = Stopwatch()..start();
      final b = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 16))
        ..addText('teste ' * 200);
      final para = b.build()..layout(const ui.ParagraphConstraints(width: 400));
      sw.stop();
      out.add('paragraph=ok altura=${para.height} ${sw.elapsedMicroseconds}us');
      try {
        final r = ui.PictureRecorder();
        ui.Canvas(r).drawParagraph(para, ui.Offset.zero);
        final pic = r.endRecording();
        out.add('picture=ok bytes=${pic.approximateBytesUsed}');
      } on Object catch (e) {
        out.add('picture=falha $e');
      }
    } on Object catch (e) {
      out.add('paragraph=falha $e');
    }
    return out.join(' ');
  });
  _log('isolate-de-fundo $iso');
  return [];
}

// ------------------------------------------------------------- arremesso

RenderGalleyScrollSliver? _sliver() {
  RenderGalleyScrollSliver? found;
  void visit(RenderObject r) {
    if (found != null) return;
    if (r is RenderGalleyScrollSliver) {
      found = r;
      return;
    }
    r.visitChildren(visit);
  }

  for (final v in RendererBinding.instance.renderViews) {
    visit(v);
  }
  return found;
}

ScrollPosition? _position() {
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

/// Animação contínua do app (sempre há quadro pedido).
class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    width: 4,
    height: 4,
    child: RotationTransition(turns: _turns, child: const SizedBox.expand()),
  );
}

final ValueNotifier<bool> _spin = ValueNotifier(false);

/// Ticks do relógio de CPU por segundo (`getconf CLK_TCK`), lido uma vez.
Future<int>? _clkTck;

Future<int> _ticksPerSecond() => _clkTck ??= () async {
  final r = await Process.run('getconf', ['CLK_TCK']);
  return int.tryParse('${r.stdout}'.trim()) ?? 100;
}();

/// CPU do processo até agora, em ticks: `utime + stime` de
/// `/proc/self/stat` (campos 14 e 15). O nome do processo, entre
/// parênteses, pode ter espaços: os campos contam do último `)`.
int _cpuTicks() {
  final stat = File('/proc/self/stat').readAsStringSync();
  final rest = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  // `rest[0]` é o campo 3 (estado).
  return int.parse(rest[14 - 3]) + int.parse(rest[15 - 3]);
}

Future<List<RenderMetric>> _fling(RenderHost host, RenderParams p) async {
  final controller = GalleyController(
    layout: const GalleyLayout(
      mode: ReadingMode.scroll,
      fallbackFamilies: [kBenchSerif],
    ),
    preferences: renderPreferences(
      const ReaderTheme(
        background: 0xFFFFFFFF,
        text: 0xFF000000,
        link: 0xFF0000EE,
      ),
    ),
  );
  await host.mount(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox.fromSize(
          size: const Size(_w, _h),
          child: Stack(
            children: [
              Positioned.fill(child: GalleyReader(controller: controller)),
              ValueListenableBuilder<bool>(
                valueListenable: _spin,
                builder: (_, on, _) =>
                    on ? const _Spinner() : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await host.frame();
  final book = await EpubBook.fromBytes(
    buildLargeRenderBook(chapters: 12, wordsPerChapter: 15000),
  );
  final watch = Stopwatch()..start();
  Future<void> until(
    bool Function() c, {
    Duration max = const Duration(minutes: 5),
  }) async {
    final w = Stopwatch()..start();
    while (!c()) {
      if (w.elapsed > max) throw TimeoutException('fluidez: espera');
      await host.tick();
    }
  }

  Future<void> drive(Future<Object?> f) async {
    var done = false;
    unawaited(f.whenComplete(() => done = true));
    await until(() => done);
  }

  try {
    await drive(controller.open(book));
    final engine = readerEngineOf(controller);
    final paginator = engine.paginator!;
    _log('aberto em ${watch.elapsedMilliseconds}ms');
    // O livro inteiro posto no ocioso (sem quadro pedido).
    final tLayout = Stopwatch()..start();
    await until(() => paginator.complete);
    _log(
      'livro inteiro posto no ocioso em ${tLayout.elapsedMilliseconds}ms '
      '(${paginator.chapterCount} capítulos, ${paginator.index.length} faixas)',
    );

    Future<Map<String, num>> flingOnce(String label, double speed) async {
      final position = _position()!;
      final sliver = _sliver()!;
      final seen = <PageKey, int>{};
      final painted = <PageKey>{};
      final latMs = <num>[];
      var frames = 0;
      var blankFrames = 0;
      var backgroundFrames = 0;
      var skeletonFrames = 0;
      var uncoveredFrames = 0;
      var maxBlank = 0.0;
      var newStrips = 0;
      final clock = Stopwatch()..start();
      var active = true;
      final start = position.pixels;
      final scheduler = readerSchedulerOf(controller)!;
      engine.pages!.debugBuiltKeys.clear();
      final tck = await _ticksPerSecond();
      void observe(Duration _) {
        if (!active) return;
        final strips = sliver.strips;
        if (strips == null) return;
        final now = clock.elapsedMicroseconds;
        final top = sliver.layoutScrollOffset;
        final bottom = top + sliver.viewportExtent;
        var covered = 0.0;
        var blank = 0.0;
        var anyBlank = false;
        var anyBackground = false;
        var anySkeleton = false;
        final paints = sliver.debugStripPaint;
        for (final k in sliver.visibleStrips) {
          final a = math.max(top, strips.topOf(k));
          final b = math.min(bottom, strips.topOf(k) + strips.heightOf(k));
          final part = math.max(0.0, b - a);
          covered += part;
          final has = engine.pages!.snapshotOf(k) != null;
          if (!seen.containsKey(k)) {
            seen[k] = now;
            if (frames > 0) newStrips++;
          }
          if (has) {
            if (painted.add(k) && frames > 0) {
              latMs.add((now - seen[k]!) / 1000);
            }
          } else {
            anyBlank = true;
            blank += part;
            final how = paints[k];
            if (how == StripPaint.background) anyBackground = true;
            if (how == StripPaint.exactSkeleton ||
                how == StripPaint.genericSkeleton) {
              anySkeleton = true;
            }
          }
        }
        final uncovered = math.max(0.0, sliver.viewportExtent - covered);
        if (anyBlank) blankFrames++;
        if (anyBackground) backgroundFrames++;
        if (anySkeleton) skeletonFrames++;
        if (uncovered > 0.5) uncoveredFrames++;
        maxBlank = math.max(maxBlank, blank + uncovered);
        frames++;
      }

      var registered = true;
      SchedulerBinding.instance.addPersistentFrameCallback((d) {
        if (registered) observe(d);
      });
      // Janela das medidas de CPU, igual para todas: do soltar
      // (`startFrames` e `goBallistic` em seguida) até o fim do
      // `stopFrames`, que espera 500 ms depois de parar. Fatias (soma,
      // maior e estouros), build e raster (os `FrameTiming` entregues nessa
      // janela) e `utime + stime` do processo. Só montadas e desperdiçadas
      // são lidas na parada, como no harness.
      scheduler.debugResetSliceStats();
      host.startFrames();
      final slices0 = scheduler.totalSliceMicros;
      final cpu0 = _cpuTicks();
      (position as ScrollPositionWithSingleContext).goBallistic(speed);
      await until(() => !position.isScrollingNotifier.value);
      await host.tick();
      active = false;
      registered = false;
      // Montadas e desperdiçadas no arremesso (como no harness): as que
      // começaram a montar e as que nunca chegaram à tela.
      final built = engine.pages!.debugBuiltKeys.length;
      final wasted = engine.pages!.debugBuiltKeys
          .where((k) => !seen.containsKey(k))
          .length;
      final timings = await host.stopFrames();
      final cpu1 = _cpuTicks();
      final slices = scheduler.totalSliceMicros - slices0;
      final never = seen.keys.where((k) => !painted.contains(k)).length;
      final builds = [for (final t in timings) t.build / 1000];
      final rasters = [for (final t in timings) t.raster / 1000];
      _log(
        '$label ${speed.round()}px/s percurso=${(position.pixels - start).round()}px '
        'quadros=$frames quadros-faixa-vazia=$blankFrames '
        'quadros-fundo=$backgroundFrames quadros-esqueleto=$skeletonFrames '
        'quadros-sem-faixa=$uncoveredFrames maior-vazio=${maxBlank.round()}px '
        'faixas-novas=$newStrips nunca-pintadas=$never '
        'estouros-de-fatia=${scheduler.sliceOverruns} '
        'max-fatia=${_f(_ms(scheduler.maxSliceMicros))}ms',
      );
      _log(
        '$label ${speed.round()}px/s atraso-primeira-tinta ${_stats(latMs, 'ms')}',
      );
      _log('$label ${speed.round()}px/s build ${_stats(builds, 'ms')}');
      _log('$label ${speed.round()}px/s raster ${_stats(rasters, 'ms')}');
      final buildSum = timings.fold<int>(0, (a, t) => a + t.build);
      final rasterSum = timings.fold<int>(0, (a, t) => a + t.raster);
      _log(
        '$label ${speed.round()}px/s cpu '
        'fatias-ms=${_f(_ms(slices))} '
        'maior-fatia-ms=${_f(_ms(scheduler.maxSliceMicros))} '
        'build-ms=${_f(_ms(buildSum))} '
        'raster-ms=${_f(_ms(rasterSum))} '
        'processo-ms=${_f((cpu1 - cpu0) * 1000 / tck, 0)} '
        'montadas=$built desperdicadas=$wasted',
      );
      return {'blank': blankFrames};
    }

    for (final speed in const [2000.0, 5000.0, 8000.0]) {
      // Dentro do capítulo 3, já posto, com o livro todo posto.
      await drive(controller.goTo(const DocumentPosition(3, 0, 0)));
      await host.tick();
      await host.tick();
      await flingOnce('longo', speed);
    }

    // Fronteira: outro livro, capítulos alternando curtos (3.000 palavras)
    // e longos (60.000), aberto com a animação do app ligada (o ocioso não
    // roda). Para cada velocidade: repagina (margem), salta para o começo
    // de um capítulo curto, espera ele ficar exato, pula para a penúltima
    // faixa dele e arremessa logo (o longo seguinte ainda em layout).
    _spin.value = true;
    final book2 = await EpubBook.fromBytes(
      buildRenderBook([
        for (var i = 0; i < 8; i++) chapterXhtml(i.isOdd ? 60000 : 3000),
      ]),
    );
    await drive(controller.open(book2));
    final arrivals = Stopwatch()..start();
    final timingSub = (readerSourceOf(controller)! as SupervisedChapterSource)
        .timings
        .listen(
          (t) => _log(
            'worker: capítulo ${t.spine} em ${arrivals.elapsedMilliseconds}ms '
            '(fila=${_f(_ms(t.queueMicros))}ms '
            'cálculo=${_f(_ms(t.workerMicros))}ms '
            'resposta=${_f(_ms(t.replyMicros))}ms ${t.priority.name})',
          ),
        );
    // Leva a leitura à penúltima faixa do capítulo [spine] e espera a vista
    // chegar lá. O `goTo` completa antes de a vista pousar nele (o pouso
    // espera o conteúdo da faixa, alguns quadros): um `jumpTo` nesse meio
    // tempo é sobrescrito pelo pouso, e a leitura fica no começo do
    // capítulo, longe da borda. Devolve as faixas do capítulo e as telas
    // da vista até o fim dele.
    Future<({int count, double screens})> toPenultimate(int spine) async {
      await drive(controller.goTo(DocumentPosition(spine, 0, 0)));
      await until(() => (_sliver()?.strips?.countOf(spine) ?? 0) > 0);
      bool inStrip(int local) {
        final sliver = _sliver()!;
        final strips = sliver.strips!;
        final key = PageKey(spine, local, strips.generation);
        final top = strips.topOf(key);
        final at = sliver.layoutScrollOffset;
        return at >= top - 1 && at < top + strips.heightOf(key);
      }

      // O pouso do `goTo` na 1ª faixa.
      await until(() => inStrip(0), max: const Duration(seconds: 30));
      final strips = _sliver()!.strips!;
      final count = strips.countOf(spine);
      _position()!.jumpTo(
        strips.topOf(PageKey(spine, count - 2, strips.generation)),
      );
      await until(() => inStrip(count - 2), max: const Duration(seconds: 30));
      final sliver = _sliver()!;
      final model = sliver.strips!.model;
      final end = model.offsetOf(spine) + model.extentOf(spine);
      final bottom = sliver.layoutScrollOffset + sliver.viewportExtent;
      return (count: count, screens: (end - bottom) / sliver.viewportExtent);
    }

    var spine = 0;
    for (final speed in const [2000.0, 5000.0, 8000.0]) {
      spine += 2;
      controller.layout = GalleyLayout(
        mode: ReadingMode.scroll,
        fallbackFamilies: const [kBenchSerif],
        margins: PageInsets.all(24 + speed / 1000),
      );
      for (var i = 0; i < 10; i++) {
        await host.tick();
      }
      final (:count, :screens) = await toPenultimate(spine);
      final strips = _sliver()!.strips!;
      _log(
        'fronteira: capítulo $spine com $count faixas; '
        'fim a ${_f(screens)} telas; capítulos exatos: '
        '${[for (var c = 0; c < 8; c++)
          if (strips.countOf(c) > 0) c]}',
      );
      final t = Stopwatch()..start();
      _log('fronteira: arremesso começa em ${arrivals.elapsedMilliseconds}ms');
      await flingOnce('fronteira', speed);
      final waited = Stopwatch()..start();
      while (strips.countOf(spine + 1) == 0 &&
          waited.elapsed < const Duration(seconds: 20)) {
        await host.tick();
      }
      _log(
        'fronteira: depois de parar, capítulo ${spine + 1} '
        '${strips.countOf(spine + 1) > 0 ? 'exato' : 'AINDA ESTIMADO'} '
        '(alvo pronto=${readerSchedulerOf(controller)!.targetReady}, '
        'livro completo=${readerEngineOf(controller).paginator!.complete})',
      );
      _log(
        'fronteira: fim da espera ${t.elapsedMilliseconds}ms depois do '
        'arremesso começar (${arrivals.elapsedMilliseconds}ms)',
      );
    }
    // Parado a 1 faixa da borda (sem arremesso): o tempo até a 1ª faixa do
    // capítulo seguinte, posta pela demanda de fundo com a animação ligada.
    {
      controller.layout = GalleyLayout(
        mode: ReadingMode.scroll,
        fallbackFamilies: const [kBenchSerif],
        margins: PageInsets.all(24 + 9 / 1000),
      );
      for (var i = 0; i < 10; i++) {
        await host.tick();
      }
      final t0 = Stopwatch()..start();
      final (count: _, :screens) = await toPenultimate(2);
      final strips = _sliver()!.strips!;
      _log(
        'parado a 1 faixa da borda: fim a ${_f(screens)} telas '
        '(pouso e salto em ${t0.elapsedMilliseconds}ms)',
      );
      final t = Stopwatch()..start();
      while (strips.countOf(3) == 0 &&
          t.elapsed < const Duration(seconds: 20)) {
        await host.tick();
      }
      _log(
        'parado a 1 faixa da borda: 1ª faixa do seguinte em '
        '${t.elapsedMilliseconds}ms '
        '(${strips.countOf(3) > 0 ? 'exato' : 'AINDA ESTIMADO'})',
      );
    }
    await timingSub.cancel();
    _spin.value = false;
  } finally {
    controller.dispose();
  }
  return [];
}

/// Memória num processo novo: os parágrafos medidos do capítulo inteiro (o
/// que a rolagem prende), os de pintura de todas as faixas e os `Picture`.
Future<List<RenderMetric>> _memory(RenderHost host, RenderParams p) async {
  final words = int.parse(Platform.environment['FLUIDEZ_WORDS'] ?? '60000');
  final worker = <int>[];
  final chapter = _workerInput(words, worker);
  final colors = ChapterColors.of(chapter.styled, tree: chapter.document.tree);
  final r0 = await _rssKb();
  final scroll = _paginatorFor(chapter, ReadingMode.scroll);
  await completePaginator(scroll);
  final n = scroll.index.pageCountOf(0);
  final pages = <PageContent>[for (var i = 0; i < n; i++) await scroll.page(i)];
  final r1 = await _rssKb();
  final paint = <PagePaintParagraphs>[];
  for (final page in pages) {
    final b = PagePaintParagraphsBuilder(page, colors, fallbackText: 0xFF000000)
      ..step(1 << 30);
    paint.add(b.result);
  }
  final r2 = await _rssKb();
  final pictures = <ui.Picture>[];
  var pictureBytes = 0;
  for (var i = 0; i < n; i++) {
    final recorder = ui.PictureRecorder();
    paintPage(
      ui.Canvas(recorder),
      pages[i],
      ui.Size(_w, scroll.scrollStripHeightOf(i)),
      paint[i],
      colors,
      kDefaultPaintContext,
    );
    final pic = recorder.endRecording();
    pictureBytes += pic.approximateBytesUsed;
    pictures.add(pic);
  }
  final r3 = await _rssKb();
  // Raster de todas (texturas de 412×720×4 ≈ 1,13 MiB cada, na GPU).
  final images = <ui.Image>[];
  for (var i = 0; i < math.min(n, 40); i++) {
    images.add(await pictures[i].toImage(_w.round(), _h.round()));
  }
  final r4 = await _rssKb();
  _log(
    'memória palavras=$words faixas=$n rss-base=${r0}KB '
    'medidos=+${r1 - r0}KB (${_f((r1 - r0) / n)}KB/faixa) '
    'pintura=+${r2 - r1}KB (${_f((r2 - r1) / n)}KB/faixa) '
    'pictures=+${r3 - r2}KB (${_f((r3 - r2) / n)}KB/faixa; '
    'approximateBytesUsed ${_f(pictureBytes / n / 1024)}KB/faixa) '
    'imagens(${images.length})=+${r4 - r3}KB '
    '(${_f((r4 - r3) / math.max(1, images.length))}KB/faixa)',
  );
  for (final i in images) {
    i.dispose();
  }
  return [];
}
