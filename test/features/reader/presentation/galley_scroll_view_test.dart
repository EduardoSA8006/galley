// Rolagem contínua (SP6 §8.5, §8.14.6; Task 19): a vista de rolagem sobre o
// controller dos fakes, testada direto (sem o `GalleyReader`). Posição do
// topo visível, troca de faixa, capítulo seguinte agendado antes do fim,
// restauração na mesma linha, correção acima da viewport sem pulo, camadas
// do SP7 por faixa, capítulo vazio, rolagem mais rápida que o layout e
// tamanho mudando ou degenerado.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart'
    show FakeClock;
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart'
    show ParagraphSpec;
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/scroll_extent.dart';
import 'package:galley/src/features/reader/domain/scroll_window.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart'
    show MountLane, PageStore;
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/scroll/strip_skeleton.dart'
    show kSkeletonLineAlpha;
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/paint_fixture.dart' show Pixels;
import '../../../support/memory_probe.dart' show pngHeader;
import '../../../support/overlay_listeners.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../../../support/spin_guard.dart';
import '../../../support/work_clock.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

const double _w = 448;
const double _h = 624;

/// A vista em [size]. Com [padding], a área segura do `MediaQuery` (a
/// barra de status de um app edge-to-edge; para trocá-la sem recriar a
/// vista, passe sempre um, mesmo `EdgeInsets.zero`); com [safeArea], um
/// `SafeArea` em volta da vista a consome. [locale]: o idioma do app
/// (`null`: app sem `Localizations`).
Widget _host(
  ControllerHarness h, {
  List<PageOverlay> overlays = const [],
  Size size = const Size(_w, _h),
  EdgeInsets? padding,
  bool safeArea = false,
  Locale? locale,
}) {
  Widget view = GalleyScrollView(controller: h.controller, overlays: overlays);
  if (safeArea) view = SafeArea(child: view);
  if (padding != null) {
    final inner = view;
    view = Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: padding, viewPadding: padding),
        child: inner,
      ),
    );
  }
  if (locale != null) {
    view = Localizations(
      locale: locale,
      delegates: const [DefaultWidgetsLocalizations.delegate],
      child: view,
    );
  }
  return Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(
      key: _boundaryKey,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: size.width, height: size.height, child: view),
      ),
    ),
  );
}

final GlobalKey _boundaryKey = GlobalKey();

/// O `GalleyReader` (que mede a área) em _w × _h, com [padding] no
/// `MediaQuery` (sem `SafeArea`: um app edge-to-edge).
Widget _readerWith(ControllerHarness h, EdgeInsets padding) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: _w,
      height: _h,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(padding: padding, viewPadding: padding),
          child: GalleyReader(controller: h.controller),
        ),
      ),
    ),
  ),
);

/// Camada opaca que cobre a página inteira.
final class _RedLayer extends PageOverlay {
  const _RedLayer() : super(aboveText: false);

  @override
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry) {
    canvas.drawRect(
      Offset.zero & pageSize,
      Paint()..color = const Color(0xFFFF0000),
    );
  }
}

Future<EpubBook> _book(
  WidgetTester tester, {
  int chapters = 3,
  int lines = 100,
  String Function(int spine)? body,
  Map<String, Object> extra = const {},
}) async => (await tester.runAsync(
  () => readerBook(
    chapters: chapters,
    linesPerChapter: lines,
    css: kRigCss,
    body: body,
    extra: extra,
  ),
))!;

/// Abre [book] na vista de rolagem. Com [urgentOnly], só fatias urgentes
/// (o ocioso não pagina o resto do livro); senão, até não haver trabalho.
/// [atReady] roda no `ReaderReady` (só com [urgentOnly]), antes dos quadros.
/// Com [faults], o worker falha pelo plano; [locale], ver [_host].
Future<ControllerHarness> _open(
  WidgetTester tester,
  EpubBook book, {
  DocumentPosition? at,
  List<PageOverlay> overlays = const [],
  bool urgentOnly = false,
  void Function(ControllerHarness h)? atReady,
  EdgeInsets? padding,
  bool safeArea = false,
  Size size = const Size(_w, _h),
  FaultPlan? faults,
  Locale? locale,
}) async {
  final h = ControllerHarness(
    layout: const GalleyLayout(mode: ReadingMode.scroll),
    sourceFactory: faults == null
        ? null
        : (b, _, _) =>
              FaultChapterSource.open(b, faults, ManualSupervisorClock()),
  )..settler = tester.pump;
  await tester.pumpWidget(
    _host(
      h,
      overlays: overlays,
      padding: padding,
      safeArea: safeArea,
      size: size,
      locale: locale,
    ),
  );
  if (urgentOnly) {
    h.controller.engineAttach(_w, _h);
    final f = h.controller.open(book, at: at);
    for (var i = 0; i < 2000 && h.state.status is! ReaderReady; i++) {
      await tester.pump();
      await h.driver.urgentOnly();
    }
    await f;
    atReady?.call(h);
    await _frames(tester, h, urgentOnly: true);
  } else {
    await h.openReady(book, at: at);
    await _frames(tester, h);
  }
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

/// Quadros e fatias até assentar.
Future<void> _frames(
  WidgetTester tester,
  ControllerHarness h, {
  bool urgentOnly = false,
}) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    if (urgentOnly) {
      await h.driver.urgentOnly();
    } else {
      await h.drain();
    }
  }
  await tester.pump();
}

/// Espera o repouso da rolagem: o aviso sai depois de uma pausa sem
/// rolagem nova.
Future<void> _rest(WidgetTester tester, ControllerHarness h) async {
  await tester.pump(const Duration(milliseconds: 300));
  await _frames(tester, h);
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position;

BookPaginator _paginator(ControllerHarness h) =>
    readerPaginatorOf(h.controller)!;

int _gen(ControllerHarness h) => h.engine.session!.generation;

PageContent _content(ControllerHarness h, PageKey key) {
  final p = _paginator(h);
  final n = p.index.firstPageOfChapter(key.spine) + key.local;
  final content = h.engine.pages!.snapshotOf(key)?.content ?? p.pageIfReady(n);
  expect(content, isNotNull, reason: 'faixa $key sem conteúdo');
  return content!;
}

/// A caixa da linha de [p] em [page].
LayoutRect? _lineOf(PageContent page, DocumentPosition p) {
  final rects = rectsForRange(
    page,
    p,
    DocumentPosition(p.spineIndex, p.node, p.offset + 1),
  );
  return rects.isEmpty ? null : rects.first;
}

Map<PageKey, Rect> _geometry(ControllerHarness h) => {
  for (final (k, r) in h.engine.session!.viewGeometry) k: r,
};

/// A linha de [pos] é a do topo visível no deslocamento [px], no capítulo
/// [spine] que começa em [chapterTop].
void _expectTopLine(
  ControllerHarness h,
  DocumentPosition pos,
  double px, {
  int spine = 0,
  double chapterTop = 0,
}) {
  final local = ((px - chapterTop) / _h).floor();
  final page = _content(h, PageKey(spine, local, _gen(h)));
  final y = px - chapterTop - local * _h + 1;
  final line = _lineOf(page, pos);
  expect(line, isNotNull, reason: '$pos fora da faixa $local em $px');
  expect(line!.top, lessThanOrEqualTo(y), reason: 'em $px');
  expect(line.bottom, greaterThan(y), reason: 'em $px');
}

/// Abre [book] na rolagem só com fatias urgentes e para no `ReaderReady`,
/// antes do primeiro quadro depois dele: o salto da abertura ainda não
/// foi feito pela vista (#41). [opening] roda logo depois do `open`.
Future<ControllerHarness> _openBeforeFirstFrame(
  WidgetTester tester,
  EpubBook book, {
  DocumentPosition? at,
  void Function(GalleyController controller)? opening,
  EdgeInsets? padding,
}) async {
  final h = ControllerHarness(
    layout: const GalleyLayout(mode: ReadingMode.scroll),
  )..settler = tester.pump;
  await tester.pumpWidget(_host(h, padding: padding));
  h.controller.engineAttach(_w, _h);
  final f = h.controller.open(book, at: at);
  opening?.call(h.controller);
  for (var i = 0; i < 2000 && h.state.status is! ReaderReady; i++) {
    await tester.pump();
    await h.driver.urgentOnly();
  }
  expect(h.state.status, isA<ReaderReady>());
  // Sem `await`: esperar a abertura deixaria a microtarefa rodar, mas não
  // pode haver quadro antes do pedido do teste.
  // ignore: unawaited_futures
  f;
  return h;
}

/// Quadros e fatias até o pedido [done] terminar e a vista assentar.
Future<void> _landRequest(
  WidgetTester tester,
  ControllerHarness h,
  bool Function() done,
) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    await tester.pump();
    await h.drain();
  }
  expect(done(), isTrue, reason: 'o pedido terminou');
  await _rest(tester, h);
}

Future<void> _jump(
  WidgetTester tester,
  ControllerHarness h,
  double pixels, {
  bool urgentOnly = false,
}) async {
  _position(tester).jumpTo(pixels);
  await _frames(tester, h, urgentOnly: urgentOnly);
}

/// Camada que registra cada pintura e pinta as caixas de [target].
final class _RecordingOverlay extends PageOverlay {
  final ChangeNotifier _repaint = ChangeNotifier();
  DocumentPosition? target;
  final List<({DocumentPosition start, Size size, int rects})> calls = [];

  void notify() {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    _repaint.notifyListeners();
  }

  @override
  Listenable get repaint => _repaint;

  @override
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry) {
    final t = target;
    final rects = t == null
        ? const <Rect>[]
        : geometry.rectsFor(
            t,
            DocumentPosition(t.spineIndex, t.node, t.offset + 1),
          );
    calls.add((start: geometry.start, size: pageSize, rects: rects.length));
    for (final r in rects) {
      canvas.drawRect(r, Paint()..color = const Color(0x80FF0000));
    }
  }
}

/// O leitor de produção (worker em isolate e `SchedulerFrameDriver`) num
/// capítulo longo, já posto, no começo dele: o rig do harness da fluidez
/// (`scroll_fling_blank_strips_widget_test.dart`), com `onFrame`. Os
/// quadros andam no relógio falso; o worker, no tempo real.
///
/// Com `holdPaint`, a montagem dos parágrafos de pintura fica segura
/// ([PageStore.debugHoldBuilds]) e a vista salta para longe das faixas
/// montadas: as visíveis ficam com o conteúdo e sem snapshot
/// ([_LongRig.holdAndJump]).
///
/// `placeholders` é o `showTextPlaceholders` do `GalleyReader`;
/// [_LongRig.rebuild] reconstrói o leitor com outro valor, sem reabrir.
final class _LongRig {
  _LongRig._(this.tester, this.controller, this.spin, this.placeholders);

  final WidgetTester tester;
  final GalleyController controller;
  final bool spin;
  bool placeholders;

  Widget get widget => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        GalleyReader(
          controller: controller,
          showTextPlaceholders: placeholders,
        ),
        if (spin) const _Spinner(),
      ],
    ),
  );

  /// Reconstrói o leitor com o interruptor [placeholders] (o mesmo
  /// controller, sem reabrir) e pinta um quadro.
  Future<void> rebuild({required bool placeholders}) async {
    this.placeholders = placeholders;
    await tester.pumpWidget(widget);
  }

  /// Abre o livro (capítulos de 20, 400 e 20 parágrafos) e vai ao começo
  /// do capítulo longo. Com [spin], uma animação do app ao lado (sempre há
  /// quadro pedido: o ocioso não anda e o livro não fica inteiro posto);
  /// sem, espera o livro inteiro posto.
  static Future<_LongRig> open(
    WidgetTester tester, {
    bool spin = false,
    bool holdPaint = false,
    bool placeholders = true,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String body(int i) => [
      for (var p = 0; p < const [20, 400, 20][i]; p++)
        '<p id="p$p">Capítulo $i, parágrafo $p. ${'palavra ' * 30}</p>',
    ].join();
    final book = (await tester.runAsync(
      () => readerBook(chapters: 3, body: body),
    ))!;
    addTearDown(() => tester.runAsync(book.close));
    // O orçamento em trabalho: em que quadro uma troca de fonte ou um
    // capítulo fica pronto não depende da carga da máquina.
    final controller = workClockController()
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    final r = _LongRig._(tester, controller, spin, placeholders);
    // Também se o teste falhar antes do [close].
    addTearDown(r.close);
    await tester.pumpWidget(r.widget);
    unawaited(controller.open(book));
    for (var i = 0; i < 800 && controller.value.status is! ReaderReady; i++) {
      await r.frames(1);
    }
    expect(controller.value.status, isA<ReaderReady>());
    if (!spin) {
      // O livro inteiro posto (o ocioso anda sem quadro pedido).
      for (var i = 0; i < 3000 && !r.paginator.complete; i++) {
        await r.frames(1);
      }
      expect(r.paginator.complete, isTrue);
    }
    var done = false;
    unawaited(
      controller
          .goTo(const DocumentPosition(1, 0, 0))
          .whenComplete(() => done = true),
    );
    for (var i = 0; i < 1000 && !done; i++) {
      await r.frames(1);
    }
    expect(done, isTrue);
    await r.frames(20);
    if (holdPaint) await r.holdAndJump();
    return r;
  }

  /// Segura a montagem dos parágrafos de pintura e salta para o meio do
  /// capítulo longo, longe das faixas montadas: quadros até as visíveis
  /// terem o conteúdo (sem snapshot).
  Future<void> holdAndJump() async {
    final store = pages..debugHoldBuilds = true;
    addTearDown(() => store.debugHoldBuilds = false);
    position.jumpTo(position.pixels + 40 * position.viewportDimension);
    bool held() {
      final visible = sliver.visibleStrips;
      return visible.isNotEmpty &&
          visible.every(
            (k) => pages.snapshotOf(k) == null && pages.contentOf(k) != null,
          );
    }

    for (var i = 0; i < 200 && !held(); i++) {
      await frames(1);
    }
    expect(held(), isTrue, reason: 'faixas com conteúdo e sem snapshot');
    // Um quadro com o estado de agora.
    sliver.markNeedsPaint();
    await tester.pump();
  }

  /// Solta a montagem e espera as visíveis com snapshot.
  Future<void> release() async {
    pages.debugHoldBuilds = false;
    for (
      var i = 0;
      i < 500 && sliver.visibleStrips.any((k) => pages.snapshotOf(k) == null);
      i++
    ) {
      await frames(1);
    }
    await frames(2);
  }

  ReaderSession get session => readerEngineOf(controller).session!;

  PageStore get pages => readerEngineOf(controller).pages!;

  BookPaginator get paginator => readerEngineOf(controller).paginator!;

  LayoutScheduler get scheduler => readerEngineOf(controller).scheduler!;

  RenderGalleyScrollSliver get sliver =>
      tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

  ScrollPosition get position =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  /// O worker anda no tempo real; os quadros, no falso.
  Future<void> frames(int n) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Arremesso para baixo a [speed] px/s (arraste de 120 px em 4 passos e
  /// soltura) e quadros até a inércia parar; [onFrame] depois de cada um.
  Future<void> fling(double speed, {void Function(int frame)? onFrame}) async {
    const dy = 120.0;
    const steps = 4;
    final dt = (dy / steps / speed * 1e6).round();
    final g = await tester.createGesture();
    await g.down(const Offset(200, 490), timeStamp: Duration.zero);
    for (var i = 1; i <= steps; i++) {
      await g.moveBy(
        const Offset(0, -dy / steps),
        timeStamp: Duration(microseconds: dt * i),
      );
    }
    await g.up(timeStamp: Duration(microseconds: dt * steps));
    for (var i = 0; i < 600; i++) {
      await frames(1);
      onFrame?.call(i);
      if (!position.isScrollingNotifier.value) break;
    }
  }

  bool _closed = false;

  /// Desmonta o leitor e descarta o controller (uma vez só).
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Animação contínua do app: sempre há quadro pedido.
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

/// A fábrica de pintura de produção que avança [clock] 2 ms por parágrafo.
final class _TickingFactory implements PaintParagraphFactory {
  FakeClock? clock;

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    clock?.advance(2000);
    return const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
  }
}

const ReaderTheme _dark = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFFFFFFF,
  link: 0xFF8888FF,
);

void main() {
  testWidgets('rolar 300 px: posição = linha no topo; PageChanged(gesture) '
      'só ao trocar de faixa', (tester) async {
    final book = await _book(tester);
    final h = await _open(tester, book);
    expect(_position(tester).pixels, 0);
    final before = h.pageChanges.length;

    await tester.drag(find.byType(GalleyScrollView), const Offset(0, -300));
    await _frames(tester, h);
    final px = _position(tester).pixels;
    expect(px, closeTo(300, 30));
    final top = h.state.position!;
    expect(top.spineIndex, 0);
    expect(top.href, readerChapterPath(0));
    final page = _content(h, PageKey(0, 0, _gen(h)));
    final line = _lineOf(page, top)!;
    // A linha da posição está no topo visível e a posição é o começo dela.
    expect(line.top, lessThanOrEqualTo(px + 1));
    expect(line.bottom, greaterThan(px + 1));
    expect(line.left, closeTo(page.clip.left, 0.5));
    expect(
      h.events.whereType<ReaderInteraction>().map((e) => e.kind),
      contains(InteractionKind.scroll),
    );
    // A faixa do topo não mudou: sem evento.
    expect(h.pageChanges, hasLength(before));

    await tester.drag(find.byType(GalleyScrollView), const Offset(0, -400));
    await _frames(tester, h);
    expect(_position(tester).pixels, greaterThan(_h));
    expect(h.pageChanges, hasLength(before + 1));
    expect(h.pageChanges.last.origin, PageChangeOrigin.gesture);
    expect(h.currentPage, PageKey(0, 1, _gen(h)));
    await _close(tester, h);
  });

  // Task 6.2: o 1 é posto pela demanda de capítulo (de fundo em repouso, a
  // ≤ 3 telas da borda), não pelo rearme do step nem pelo ocioso: só fatias
  // urgentes e de fundo, e nenhuma ociosa.
  testWidgets('pixel monotônico ao atravessar o fim do capítulo 0; o 1 é '
      'paginado pela demanda antes de a rolagem chegar ao fim do 0', (
    tester,
  ) async {
    final book = await _book(tester);
    final h = await _open(tester, book, urgentOnly: true);
    final p = _paginator(h);
    final extent0 = p.scrollExtentOf(0)!;
    final idle = h.driver.idleSlices;
    bool? readyWhenEndVisible;
    var ready1 = p.index.isComplete(1);
    var demanded1 = false;
    var last = h.state.position!;
    for (var px = 50.0; px <= extent0 + 400; px += 50) {
      _position(tester).jumpTo(px);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await h.driver.urgentOnly();
        if (h.engine.session!.debugDemands.any((d) => d.spine == 1)) {
          demanded1 = true;
        }
        await h.driver.backgroundOnly(slices: 1000);
      }
      await tester.pump();
      expect(_position(tester).pixels, px, reason: 'pulo em $px');
      final pos = h.state.position!;
      expect(pos >= last, isTrue, reason: '$pos < $last em $px');
      last = pos;
      // O fim do 0 entrou na tela: o 1 já estava paginado no passo
      // anterior.
      if (readyWhenEndVisible == null && px + _h > extent0) {
        readyWhenEndVisible = ready1;
      }
      ready1 = p.index.isComplete(1);
    }
    expect(readyWhenEndVisible, isTrue);
    expect(demanded1, isTrue, reason: 'pedido pela demanda');
    expect(h.driver.idleSlices, idle, reason: 'sem o ocioso');
    expect(last.spineIndex, 1);
    // Faixas contínuas: a primeira do 1 começa onde o 0 acaba.
    final px = _position(tester).pixels;
    final rect = _geometry(h)[PageKey(1, 0, _gen(h))]!;
    expect(rect.top, closeTo(extent0 - px, 0.5));
    await _close(tester, h);
  });

  testWidgets('restaurar open(at: meio do capítulo 1): mesmo nó, a linha '
      'dele no topo', (tester) async {
    final book = await _book(tester);
    final a = await _open(tester, book);
    final pa = _paginator(a);
    final s = pa.positionOf(pa.index.firstPageOfChapter(1) + 2);
    final at = DocumentPosition(
      1,
      s.node,
      s.offset + 5,
      href: readerChapterPath(1),
    );
    await _close(tester, a);

    final h = await _open(tester, book, at: at);
    final pos = h.state.position!;
    expect(pos.spineIndex, 1);
    expect(pos.node, at.node);
    // Exata: o salto não recua ao começo da linha.
    expect(pos, at);
    final key = h.currentPage!;
    final page = _content(h, key);
    final lineAt = _lineOf(page, at)!;
    expect(_lineOf(page, pos)!.top, closeTo(lineAt.top, 0.01));
    final rect = _geometry(h)[key]!;
    expect(rect.top + lineAt.top, closeTo(0, 0.5));
    await _close(tester, h);
  });

  testWidgets('correção acima da viewport durante a leitura: a linha do '
      'topo fica no mesmo pixel', (tester) async {
    // O capítulo 0 é longo: as fatias urgentes da abertura não o terminam.
    final book = await _book(
      tester,
      body: (i) => '<p>${wordsForLines(i == 0 ? 4000 : 100)}</p>',
    );
    final h = await _open(
      tester,
      book,
      at: DocumentPosition(2, 0, 0, href: readerChapterPath(2)),
      urgentOnly: true,
    );
    final p = _paginator(h);
    expect(p.index.isComplete(0), isFalse);
    await tester.drag(find.byType(GalleyScrollView), const Offset(0, -100));
    await _frames(tester, h, urgentOnly: true);
    final px0 = _position(tester).pixels;
    final top0 = h.state.position!;
    final key = h.currentPage!;
    expect(key.spine, 2);
    final rect0 = _geometry(h)[key]!;

    await _frames(tester, h);
    expect(p.index.isComplete(0), isTrue);
    expect(p.index.isComplete(1), isTrue);
    expect((_position(tester).pixels - px0).abs(), greaterThan(1));
    expect(h.state.position, top0);
    expect(_geometry(h)[key]!.top, closeTo(rect0.top, 0.5));
    await _close(tester, h);
  });

  testWidgets('camada do SP7: pinta as caixas na faixa certa', (tester) async {
    final book = await _book(tester);
    final overlay = _RecordingOverlay();
    final h = await _open(tester, book, overlays: [overlay]);
    await _jump(tester, h, 300);
    final p = _paginator(h);
    final strip1 = _content(h, PageKey(0, 1, _gen(h)));
    overlay
      ..target = positionAtPoint(strip1, strip1.clip.left + 1, 300)
      ..calls.clear()
      ..notify();
    await tester.pump();
    final starts = {for (final c in overlay.calls) c.start};
    expect(starts, containsAll([p.positionOf(0), p.positionOf(1)]));
    for (final c in overlay.calls) {
      expect(c.size, const Size(_w, _h));
      expect(c.rects > 0, c.start == p.positionOf(1), reason: '$c');
    }
    // Sem mudança, rolar não regrava as faixas (as camadas são reusadas).
    overlay.calls.clear();
    _position(tester).jumpTo(310);
    await tester.pump();
    expect(overlay.calls, isEmpty);
    await _close(tester, h);
  });

  testWidgets('repaint que devolve um Listenable novo a cada leitura: '
      'trocar e desmontar não deixam ouvinte pendurado', (tester) async {
    final book = await _book(tester);
    final a = CountingOverlay(fresh: true);
    final b = CountingOverlay(fresh: true);
    final h = await _open(tester, book, overlays: [a]);
    // Controle: ligou um ouvinte e ele repinta a camada.
    expect(a.ledger.live, 1);
    final before = a.paints;
    a.ledger.notify();
    await tester.pump();
    expect(a.paints, greaterThan(before));
    await tester.pumpWidget(_host(h, overlays: [b]));
    expect(a.ledger.live, 0);
    expect(b.ledger.live, 1);
    await _close(tester, h);
    expect(b.ledger.live, 0);
  });

  testWidgets('repaint estável continua repintando; trocar a camada religa '
      'na nova e solta a antiga', (tester) async {
    final book = await _book(tester);
    final a = CountingOverlay(fresh: false);
    final b = CountingOverlay(fresh: false);
    final h = await _open(tester, book, overlays: [a]);
    expect(a.ledger.live, 1);
    for (var i = 0; i < 2; i++) {
      final before = a.paints;
      a.ledger.notify();
      await tester.pump();
      expect(a.paints, greaterThan(before));
    }
    await tester.pumpWidget(_host(h, overlays: [b]));
    await tester.pump();
    expect(a.ledger.live, 0);
    expect(b.ledger.live, 1);
    final paintsA = a.paints;
    final paintsB = b.paints;
    a.ledger.notify();
    await tester.pump();
    expect(b.paints, paintsB, reason: 'a antiga não repinta mais');
    b.ledger.notify();
    await tester.pump();
    expect(b.paints, greaterThan(paintsB));
    expect(a.paints, paintsA);
    await _close(tester, h);
    expect(b.ledger.live, 0);
  });

  testWidgets('camada por baixo do texto aparece sobre o fundo: o fundo é '
      'pintado antes dela, fora do Picture', (tester) async {
    final book = await _book(tester);
    final h = await _open(tester, book, overlays: const [_RedLayer()]);
    final boundary =
        _boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final px = await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        return await Pixels.of(image);
      } finally {
        image.dispose();
      }
    });
    expect(px!.at(2, 2), 0xFFFF0000);
    expect(px.at(2, 300), 0xFFFF0000);
    await _close(tester, h);
  });

  testWidgets('capítulo de 0 páginas no meio: a rolagem passa sem faixa '
      'vazia nem exceção', (tester) async {
    final book = await _book(
      tester,
      body: (i) => i == 1 ? '' : '<p>${wordsForLines(100)}</p>',
    );
    final h = await _open(tester, book);
    final p = _paginator(h);
    expect(p.index.pageCountOf(1), 0);
    final extent0 = p.scrollExtentOf(0)!;
    final last0 = p.index.pageCountOf(0) - 1;
    for (var px = 0.0; px <= extent0 + 600; px += 150) {
      await _jump(tester, h, px);
      expect(tester.takeException(), isNull);
      final geometry = _geometry(h);
      expect(geometry.keys.where((k) => k.spine == 1), isEmpty);
      final a = geometry[PageKey(0, last0, _gen(h))];
      final b = geometry[PageKey(2, 0, _gen(h))];
      if (a != null && b != null) expect(b.top, closeTo(a.bottom, 0.5));
    }
    expect(h.state.position!.spineIndex, 2);
    await _close(tester, h);
  });

  testWidgets('rolagem mais rápida que o layout: fundo sem exceção, o '
      'capítulo alcançado é paginado e mostrado', (tester) async {
    final book = await _book(tester, chapters: 4);
    final h = await _open(tester, book, urgentOnly: true);
    final p = _paginator(h);
    expect(p.index.isStarted(3), isFalse);
    final max = _position(tester).maxScrollExtent;
    await _jump(tester, h, max, urgentOnly: true);
    expect(tester.takeException(), isNull);
    await _frames(tester, h, urgentOnly: true);
    expect(p.index.isComplete(3), isTrue);
    expect(_geometry(h).keys.where((k) => k.spine == 3), isNotEmpty);
    expect(h.state.position!.spineIndex, 3);
    await _close(tester, h);
  });

  testWidgets('debugStripPaint: ink com snapshot, esqueleto sem; área de '
      'capítulo estimado: genericSkeleton', (tester) async {
    final book = await _book(tester, chapters: 4);
    final h = await _open(tester, book, urgentOnly: true);
    final p = _paginator(h);
    final s = tester.allRenderObjects
        .whereType<RenderGalleyScrollSliver>()
        .single;
    // Parado no começo: toda faixa visível com snapshot, pintada com tinta,
    // e nenhuma área sem faixa.
    expect(s.debugStripPaint, isNotEmpty);
    expect(s.debugStripPaint.keys, s.visibleStrips);
    for (final k in s.visibleStrips) {
      expect(h.engine.pages!.snapshotOf(k), isNotNull);
    }
    expect(s.debugStripPaint.values, everyElement(StripPaint.ink));
    expect(s.debugUncoveredPaint, isNull);

    // Salto para o fim, num capítulo ainda estimado: no 1º quadro, a área
    // sem faixa fica com o esqueleto genérico (antes da Task 4.2: o fundo).
    expect(p.index.isStarted(3), isFalse);
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pump();
    expect(p.index.isStarted(3), isFalse, reason: 'capítulo 3 estimado');
    expect(s.debugUncoveredPaint, StripPaint.genericSkeleton);
    for (final MapEntry(:key, :value) in s.debugStripPaint.entries) {
      expect(
        value,
        h.engine.pages!.snapshotOf(key) != null
            ? StripPaint.ink
            : isIn([StripPaint.exactSkeleton, StripPaint.genericSkeleton]),
      );
    }
    // Barras (as da área sem faixa e as das faixas sem snapshot), todas
    // entre as margens da configuração.
    final margins = p.config.margins;
    final width = s.constraints.crossAxisExtent;
    var bars = 0;
    expect(
      s,
      paints..everything((method, args) {
        if (method != #drawRRect) return true;
        final r = args[0] as RRect;
        bars++;
        return r.left >= margins.left - 0.01 &&
            r.right <= width - margins.right + 0.01;
      }),
    );
    expect(bars, greaterThan(0));
    await _frames(tester, h, urgentOnly: true);
    expect(tester.takeException(), isNull);
    await _close(tester, h);
  });

  testWidgets('tamanho mudando (rotação) e degenerado: a linha do topo '
      'fica no topo', (tester) async {
    final book = await _book(tester);
    final h = await _open(tester, book);
    await _jump(tester, h, 1000);
    final top = h.state.position!;

    // Rotação.
    await tester.pumpWidget(_host(h, size: const Size(_h, _w)));
    h.controller.engineAttach(_h, _w);
    await _frames(tester, h);
    expect(tester.takeException(), isNull);
    var pos = h.state.position!;
    expect(pos.spineIndex, top.spineIndex);
    expect(pos.node, top.node);
    var key = h.currentPage!;
    expect(key.generation, greaterThan(0));
    var line = _lineOf(_content(h, key), top)!;
    expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
    // As linhas mudaram: a posição agora é o começo da linha no topo.
    final rotated = pos;

    // Degenerado: altura 0 (nada quebra) e de volta.
    await tester.pumpWidget(_host(h, size: const Size(_w, 0)));
    h.controller.engineAttach(_w, 0);
    await _frames(tester, h);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(_host(h));
    h.controller.engineAttach(_w, _h);
    await _frames(tester, h);
    expect(tester.takeException(), isNull);
    pos = h.state.position!;
    expect(pos.node, rotated.node);
    key = h.currentPage!;
    line = _lineOf(_content(h, key), rotated)!;
    expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
    await _close(tester, h);
  });

  testWidgets('três rotações seguidas mantêm a posição exata', (tester) async {
    final book = await _book(tester);
    final h = await _open(tester, book);
    await _jump(tester, h, 1000);
    final top = h.state.position!;
    var size = const Size(_w, _h);
    for (var i = 0; i < 3; i++) {
      size = Size(size.height, size.width);
      await tester.pumpWidget(_host(h, size: size));
      h.controller.engineAttach(size.width, size.height);
      await _frames(tester, h);
      expect(tester.takeException(), isNull);
      expect(h.state.position, top, reason: 'rotação ${i + 1}');
      final key = h.currentPage!;
      final line = _lineOf(_content(h, key), top)!;
      expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
    }
    await _close(tester, h);
  });

  testWidgets('salto sem o conteúdo da faixa espera por ele (não cai no '
      'topo da faixa)', (tester) async {
    final book = await _book(tester);
    final h = await _open(tester, book);
    final p = _paginator(h);
    final s = p.positionOf(p.index.firstPageOfChapter(1) + 2);
    final target = DocumentPosition(1, s.node, s.offset + 5);
    final view = tester.state<State<GalleyScrollView>>(
      find.byType(GalleyScrollView),
    );
    // A loja e o paginador "esquecem" o conteúdo até a liberação.
    debugHideStripContent(view, true);
    await h.run(() => h.controller.goTo(target));
    await _frames(tester, h);
    expect(h.state.position, target);
    debugHideStripContent(view, false);
    // O snapshot "chega": a loja avisa e a vista refaz o layout.
    debugPagesChanged(view);
    await _frames(tester, h);
    expect(h.state.position, target);
    final key = h.currentPage!;
    final line = _lineOf(_content(h, key), target)!;
    expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
    await _close(tester, h);
  });

  testWidgets('goTo: rola até a posição e o topo vem com origem program', (
    tester,
  ) async {
    final book = await _book(tester);
    final h = await _open(tester, book);
    final p = _paginator(h);
    final s = p.positionOf(p.index.firstPageOfChapter(2) + 1);
    final target = DocumentPosition(2, s.node, s.offset + 3);
    final before = h.pageChanges.length;
    await h.run(() => h.controller.goTo(target));
    await _frames(tester, h);
    final pos = h.state.position!;
    expect(pos.spineIndex, 2);
    expect(pos.node, target.node);
    expect(h.pageChanges.length, greaterThan(before));
    expect(
      h.pageChanges.skip(before).map((e) => e.origin),
      everyElement(PageChangeOrigin.program),
    );
    final key = h.currentPage!;
    final line = _lineOf(_content(h, key), target)!;
    expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
    await _close(tester, h);
  });

  testWidgets('relayout sem interação (a área cresce antes do '
      'reconfigure) não cancela um goTo pendente nem vira '
      'PageChanged(gesture)', (tester) async {
    final book = await _book(tester, chapters: 4);
    final h = await _open(tester, book);
    // A borda entre as faixas 0 e 1 a 50 px do pé da área (a superfície
    // de teste tem 600 px de altura).
    await _jump(tester, h, _h - 550);
    final gestures = h.pageChanges
        .where((e) => e.origin == PageChangeOrigin.gesture)
        .length;
    final keys = h.engine.session!.viewGeometry.length;
    // O app pede o capítulo 2 (pendente até as fatias montarem a página).
    final target = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
    var done = false;
    final f = h.controller.goTo(target).whenComplete(() => done = true);
    // A área encolhe: o sliver refaz o layout e a faixa 1 sai da tela, sem
    // gesto nenhum (o tamanho novo ainda não chegou ao controller).
    await tester.pumpWidget(_host(h, size: const Size(_w, 500)));
    await tester.pump();
    expect(h.engine.session!.viewGeometry.length, lessThan(keys));
    expect(
      h.pageChanges.where((e) => e.origin == PageChangeOrigin.gesture),
      hasLength(gestures),
      reason: 'nenhum gesto',
    );
    for (var i = 0; i < 2000 && !done; i++) {
      await tester.pump();
      await h.driver.pump();
    }
    await f;
    await _frames(tester, h);
    expect(h.state.position!.spineIndex, 2, reason: 'o goTo valeu');
    await _close(tester, h);
  });

  group('GalleyReader em modo rolagem', () {
    Widget reader(ControllerHarness h, List<Offset> taps) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: _h,
          child: GalleyReader(controller: h.controller, onTap: taps.add),
        ),
      ),
    );

    testWidgets('abrir, rolar, goTo e trocar paginado ↔ rolagem mantendo a '
        'posição', (tester) async {
      final book = await _book(tester);
      final h = ControllerHarness(
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      )..settler = tester.pump;
      final taps = <Offset>[];
      await tester.pumpWidget(reader(h, taps));
      // O GalleyReader mede a área e a informa (o open esperava por ela).
      final open = h.controller.open(book);
      await h.untilReady();
      await open;
      await _frames(tester, h);
      expect(find.byType(GalleyScrollView), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Rolar.
      await tester.drag(find.byType(GalleyReader), const Offset(0, -700));
      await _frames(tester, h);
      expect(h.currentPage, PageKey(0, 1, _gen(h)));
      expect(h.pageChanges.last.origin, PageChangeOrigin.gesture);

      // Toque vai ao app.
      await tester.tapAt(const Offset(200, 300));
      await _frames(tester, h);
      expect(taps, [const Offset(200, 300)]);

      // goTo: a posição exata, com a linha no topo.
      final p = _paginator(h);
      final s = p.positionOf(p.index.firstPageOfChapter(2) + 1);
      final target = DocumentPosition(2, s.node, s.offset + 7);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(h.state.position, target);
      var key = h.currentPage!;
      var line = _lineOf(_content(h, key), target)!;
      expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));

      // Rolagem → paginado: a página na tela mostra a posição.
      h.controller.layout = const GalleyLayout();
      await _frames(tester, h);
      await tester.pump();
      expect(find.byType(GalleyScrollView), findsNothing);
      expect(h.showing(target), isTrue);
      expect(tester.takeException(), isNull);

      // Paginado → rolagem: de volta à mesma posição, linha no topo.
      h.controller.layout = const GalleyLayout(mode: ReadingMode.scroll);
      await _frames(tester, h);
      await tester.pump();
      await _frames(tester, h);
      expect(find.byType(GalleyScrollView), findsOneWidget);
      expect(h.state.position, target);
      key = h.currentPage!;
      line = _lineOf(_content(h, key), target)!;
      expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
      expect(tester.takeException(), isNull);
      await _close(tester, h);
    });
  });

  group('topo num parágrafo longo (várias faixas)', () {
    testWidgets('rolar dentro do parágrafo: o topo acompanha a linha', (
      tester,
    ) async {
      // Fixture padrão: um parágrafo de 100 linhas por capítulo, que
      // atravessa várias faixas.
      final book = await _book(tester);
      final h = await _open(tester, book);
      final p = _paginator(h);
      expect(p.index.pageCountOf(0), greaterThan(2));
      // O começo do parágrafo: a abertura fica em (0,0,0), antes do texto.
      var last = _content(h, h.currentPage!).start;
      for (final px in [100.0, 700.0, 1560.0]) {
        await _jump(tester, h, px);
        final pos = h.state.position!;
        expect(pos.spineIndex, 0, reason: 'em $px');
        expect(pos.node, last.node, reason: 'mesmo parágrafo em $px');
        expect(pos > last, isTrue, reason: '$pos não passou de $last em $px');
        _expectTopLine(h, pos, px);
        expect(h.state.resumePosition, pos);
        last = pos;
      }
      await _close(tester, h);
    });

    testWidgets('âncora num caractere sem caixa (espaço colapsado): o topo '
        'acompanha a linha ao rolar na mesma faixa', (tester) async {
      final book = await _book(
        tester,
        body: (_) => '<p>bbbb  ${wordsForLines(100)}</p>',
      );
      final h = await _open(tester, book);
      // O nó do texto (a abertura fica em (0,0,0), antes dele).
      final n = _content(h, h.currentPage!).start.node;
      // Offset 5: o segundo espaço, colapsado (sem caixa própria).
      final target = DocumentPosition(0, n, 5, href: readerChapterPath(0));
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(h.state.position, target);
      var last = target;
      for (final px in [100.0, 300.0]) {
        await _jump(tester, h, px);
        final pos = h.state.position!;
        expect(pos > last, isTrue, reason: '$pos não passou de $last em $px');
        _expectTopLine(h, pos, px);
        last = pos;
      }
      await _close(tester, h);
    });

    testWidgets('rolar para cima dentro do parágrafo: o topo recua com a '
        'linha', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      await _jump(tester, h, 1560);
      var last = h.state.position!;
      _expectTopLine(h, last, 1560);
      for (final px in [700.0, 100.0]) {
        await _jump(tester, h, px);
        final pos = h.state.position!;
        expect(pos < last, isTrue, reason: '$pos não recuou de $last em $px');
        _expectTopLine(h, pos, px);
        last = pos;
      }
      await _close(tester, h);
    });

    testWidgets('parágrafos curtos: o topo segue a linha em cada faixa', (
      tester,
    ) async {
      final book = await _book(
        tester,
        body: (_) =>
            [for (var i = 0; i < 50; i++) '<p>${wordsForLines(2)}</p>'].join(),
      );
      final h = await _open(tester, book);
      var last = h.state.position!;
      for (final px in [100.0, 700.0, 1560.0]) {
        await _jump(tester, h, px);
        final pos = h.state.position!;
        expect(pos > last, isTrue, reason: '$pos não passou de $last em $px');
        _expectTopLine(h, pos, px);
        last = pos;
      }
      await _close(tester, h);
    });

    testWidgets('fronteira de capítulo: do parágrafo longo do 0 ao 1 e de '
        'volta à última faixa do 0', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final extent0 = _paginator(h).scrollExtentOf(0)!;
      final into1 = extent0 + 100;
      await _jump(tester, h, into1);
      final in1 = h.state.position!;
      expect(in1.spineIndex, 1);
      _expectTopLine(h, in1, into1, spine: 1, chapterTop: extent0);
      // A âncora agora é do 1; de volta ao 0, na última faixa dele.
      final back = extent0 - 120;
      await _jump(tester, h, back);
      final in0 = h.state.position!;
      expect(in0.spineIndex, 0);
      _expectTopLine(h, in0, back);
      // E dentro da última faixa do 0, a linha seguinte.
      await _jump(tester, h, back + 20);
      final next = h.state.position!;
      expect(next > in0, isTrue, reason: '$next não passou de $in0');
      _expectTopLine(h, next, back + 20);
      await _close(tester, h);
    });

    testWidgets('imagem em bloco entre parágrafos longos: o topo passa '
        'pelo texto, pela imagem e volta ao texto', (tester) async {
      final book = await _book(
        tester,
        body: (_) =>
            '<p>${wordsForLines(30)}</p>'
            '<div><img src="m.png" alt="m"/></div>'
            '<p>${wordsForLines(60)}</p>',
        extra: {'OEBPS/m.png': pngHeader(400, 300)},
      );
      final h = await _open(tester, book);
      final extent0 = _paginator(h).scrollExtentOf(0)!;
      var last = h.state.position!;
      final nodes = <int>{last.node};
      for (var px = 100.0; px < extent0 - _h; px += 100) {
        await _jump(tester, h, px);
        expect(tester.takeException(), isNull);
        final pos = h.state.position!;
        expect(pos.spineIndex, 0);
        expect(pos >= last, isTrue, reason: '$pos < $last em $px');
        _expectTopLine(h, pos, px);
        nodes.add(pos.node);
        last = pos;
      }
      // Passou pelos dois parágrafos (e a imagem não prendeu o topo).
      expect(nodes.length, greaterThanOrEqualTo(2));
      await _close(tester, h);
    });
  });

  group('resumePosition', () {
    testWidgets('rolagem: resumePosition == position depois de rolar', (
      tester,
    ) async {
      // Parágrafos curtos: o topo muda de nó a cada poucas linhas.
      final book = await _book(
        tester,
        body: (_) =>
            [for (var i = 0; i < 50; i++) '<p>${wordsForLines(2)}</p>'].join(),
      );
      final h = await _open(tester, book);
      expect(h.state.resumePosition, h.state.position);
      final before = h.state.position;
      await _jump(tester, h, 700);
      final v = h.state;
      expect(v.position, isNot(before));
      expect(v.resumePosition, v.position);
      expect(v.resumePosition!.href, v.position!.href);
      await _close(tester, h);
    });
  });

  group('PositionSettled', () {
    /// O evento confere com o estado publicado no instante (D2) e com a
    /// âncora de leitura.
    void expectFresh(ControllerHarness h, PositionSettled e) {
      expect(e.position, h.state.resumePosition);
      expect(e.progress, h.state.progress);
    }

    testWidgets('fling longo: N > 1 PageChanged(gesture) e exatamente 1 '
        'PositionSettled(gesture), depois do ScrollEnd', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final changes = h.pageChanges.length;
      await tester.fling(
        find.byType(GalleyScrollView),
        const Offset(0, -600),
        6000,
      );
      // No meio do arremesso: páginas trocando, nenhuma posição assentada.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await h.settle();
      expect(
        _position(tester).activity,
        isA<BallisticScrollActivity>(),
        reason: 'o arremesso ainda corre',
      );
      expect(h.settles, isEmpty);
      await tester.pumpAndSettle();
      await _rest(tester, h);
      final gestures = h.pageChanges
          .skip(changes)
          .where((e) => e.origin == PageChangeOrigin.gesture);
      expect(gestures.length, greaterThan(1));
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.gesture);
      expectFresh(h, e);
      // Depois do último PageChanged do arremesso.
      expect(
        h.events.lastIndexOf(e),
        greaterThan(h.events.lastIndexOf(h.pageChanges.last)),
      );
      await _close(tester, h);
    });

    testWidgets('rolar 300 px devagar e soltar: 1 PositionSettled, '
        'position == value.resumePosition == value.position', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final g = await tester.startGesture(const Offset(_w / 2, 400));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await h.settle();
      expect(h.settles, isEmpty, reason: 'o dedo ainda está na tela');
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      await tester.pumpAndSettle();
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.gesture);
      expect(e.position, h.state.position);
      expect(e.position, isNot(DocumentPosition(0, 0, 0)));
      expectFresh(h, e);
      await _close(tester, h);
    });

    testWidgets('goTo (salto, sem notificação de rolagem): 1 '
        'PositionSettled(program)', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final p = _paginator(h);
      final s = p.positionOf(p.index.firstPageOfChapter(2) + 1);
      final target = DocumentPosition(2, s.node, s.offset + 3);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.program);
      expect(e.position, target);
      expectFresh(h, e);
      // Outro salto para o mesmo lugar não sai de novo.
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('abertura com at: 0 PositionSettled', (tester) async {
      final book = await _book(tester);
      final p0 = await _open(tester, book);
      final pa = _paginator(p0);
      final s = pa.positionOf(pa.index.firstPageOfChapter(1) + 2);
      final at = DocumentPosition(1, s.node, s.offset + 5);
      await _close(tester, p0);

      final h = await _open(tester, book, at: at);
      await _frames(tester, h);
      expect(h.state.position, at);
      expect(h.pageChanges, isNotEmpty, reason: 'o PageChanged da abertura');
      expect(h.settles, isEmpty);
      // Controle: rolar emite.
      await _jump(tester, h, _position(tester).pixels + 300);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('abertura com at num capítulo ainda estimado, e os capítulos '
        'ficando exatos depois: 0 PositionSettled', (tester) async {
      final book = await _book(tester, chapters: 4);
      final p0 = await _open(tester, book);
      final pa = _paginator(p0);
      final s = pa.positionOf(pa.index.firstPageOfChapter(2) + 1);
      final at = DocumentPosition(2, s.node, s.offset + 5);
      await _close(tester, p0);

      // Controle no `ReaderReady`, antes dos quadros. Depois dele, a vista
      // (600 px de altura, faixas de 624) informa só a faixa do salto, e
      // não a de baixo que o salto esperou (#42); o `_focus` com outras
      // páginas rearma o `step` do agendador, que em fatia urgente adianta
      // o resto do livro e deixa o capítulo 1 exato.
      final h = await _open(
        tester,
        book,
        at: at,
        urgentOnly: true,
        atReady: (h) => expect(
          _paginator(h).index.isComplete(1),
          isFalse,
          reason: 'capítulo 1 estimado',
        ),
      );
      final p = _paginator(h);
      // O resto do livro pagina: os capítulos acima ficam exatos (correção
      // acima da viewport, relayout sem gesto).
      await _frames(tester, h);
      expect(p.index.isComplete(1), isTrue);
      expect(h.state.position!.spineIndex, 2);
      expect(h.settles, isEmpty);
      // Controle: rolar emite.
      await _jump(tester, h, _position(tester).pixels + 300);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('relayout sem gesto (a área muda) depois de uma rolagem: 0 '
        'PageChanged(gesture) e 0 PositionSettled', (tester) async {
      final book = await _book(tester, chapters: 4);
      final h = await _open(tester, book);
      // Controle: a rolagem emite (e a origem herdada passa a ser gesto).
      await _jump(tester, h, _h - 550);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      final gestures = h.pageChanges
          .where((e) => e.origin == PageChangeOrigin.gesture)
          .length;
      final keys = h.engine.session!.viewGeometry.length;
      // A área encolhe: a faixa 1 sai da tela, sem gesto nenhum.
      await tester.pumpWidget(_host(h, size: const Size(_w, 500)));
      await _frames(tester, h);
      expect(h.engine.session!.viewGeometry.length, lessThan(keys));
      expect(
        h.pageChanges.where((e) => e.origin == PageChangeOrigin.gesture),
        hasLength(gestures),
      );
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('repaginação sem gesto depois de uma rolagem: 0 '
        'PageChanged(gesture) e 0 PositionSettled', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      await _jump(tester, h, 900);
      await _rest(tester, h);
      expect(h.settles, hasLength(1), reason: 'controle');
      final gestures = h.pageChanges
          .where((e) => e.origin == PageChangeOrigin.gesture)
          .length;
      final generation = _gen(h);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.3),
      );
      await h.drain();
      await _frames(tester, h);
      await _frames(tester, h);
      expect(_gen(h), isNot(generation), reason: 'repaginou');
      expect(h.state.isRepaginating, isFalse);
      expect(
        h.pageChanges.where((e) => e.origin == PageChangeOrigin.gesture),
        hasLength(gestures),
      );
      expect(h.settles, hasLength(1));
      // Controle: rolar depois da repaginação emite.
      await _jump(tester, h, _position(tester).pixels + 300);
      await _rest(tester, h);
      expect(h.settles, hasLength(2));
      await _close(tester, h);
    });

    testWidgets('roda do mouse: 10 passos a 30 ms → 1 PositionSettled', (
      tester,
    ) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final at = tester.getCenter(find.byType(GalleyScrollView));
      for (var i = 0; i < 10; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: at, scrollDelta: const Offset(0, 60)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      await h.settle();
      expect(_position(tester).pixels, greaterThan(300));
      expect(h.settles, isEmpty, reason: 'a roda ainda gira');
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.gesture);
      expect(h.settles.single.position, h.state.resumePosition);
      await _close(tester, h);
    });

    testWidgets('teclas seguidas (rolagem animada de 100 ms, como a '
        'ScrollAction, a cada 120 ms): 1 PositionSettled', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final position = _position(tester);
      for (var i = 0; i < 10; i++) {
        // ignore: discarded_futures
        position.moveTo(
          position.pixels + 50,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeInOut,
        );
        // Cada animação acaba antes da tecla seguinte (um início e um fim
        // por tecla; a repetição mais rápida emenda as animações).
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();
      await h.settle();
      expect(h.settles, isEmpty, reason: 'a última tecla acabou de soltar');
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.position, h.state.resumePosition);
      await _close(tester, h);
    });

    testWidgets('repouso com a faixa do topo sem conteúdo: espera; o '
        'conteúdo chegando assenta a linha exata', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final view = tester.state<State<GalleyScrollView>>(
        find.byType(GalleyScrollView),
      );
      debugHideStripContent(view, true);
      await _jump(tester, h, 1000);
      await _rest(tester, h);
      // O topo é só o início da faixa: nada assentado ainda.
      final p = _paginator(h);
      expect(h.state.resumePosition, p.positionOf(1));
      expect(h.settles, isEmpty);
      debugHideStripContent(view, false);
      debugPagesChanged(view);
      await _frames(tester, h);
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.position, isNot(p.positionOf(1)));
      expect(e.position, h.state.resumePosition);
      _expectTopLine(h, e.position, _position(tester).pixels);
      await _close(tester, h);
    });

    testWidgets('repouso pendente (topo sem conteúdo) é descartado por uma '
        'rolagem nova: o aviso espera a pausa dela', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book);
      final view = tester.state<State<GalleyScrollView>>(
        find.byType(GalleyScrollView),
      );
      debugHideStripContent(view, true);
      await _jump(tester, h, 1000);
      await _rest(tester, h);
      expect(h.settles, isEmpty, reason: 'pendente');
      debugHideStripContent(view, false);
      // Rola de novo: o relatório logo depois do fim (topo exato) não
      // assenta pela pendência antiga; só a pausa desta rolagem assenta.
      await _jump(tester, h, 1300);
      expect(h.settles, isEmpty);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.position, h.state.resumePosition);
      await _close(tester, h);
    });

    testWidgets('ação de rolar da acessibilidade: depois da pausa, 1 '
        'PositionSettled(accessibility), com a posição e o progresso do '
        'estado', (tester) async {
      final handle = tester.ensureSemantics();
      final book = await _book(tester);
      final h = await _open(tester, book);
      tester.semantics.performAction(
        find.semantics.scrollable(),
        SemanticsAction.scrollUp,
      );
      await _frames(tester, h);
      await tester.pumpAndSettle();
      await h.settle();
      expect(h.settles, isEmpty, reason: 'a pausa de 200 ms ainda não passou');
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.accessibility);
      expect(e.position, h.state.resumePosition);
      expect(e.progress, h.state.progress);
      expect(e.position, isNot(DocumentPosition(0, 0, 0)));
      await _close(tester, h);
      handle.dispose();
    });
  });
  group('pedido do app antes do 1º quadro depois do ready (#41)', () {
    /// O pedido chegou: posição em [spine], 1 `PositionSettled(program)`
    /// com a posição publicada.
    void expectArrived(ControllerHarness h, int spine) {
      expect(h.state.position!.spineIndex, spine, reason: 'o pedido valeu');
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.program);
      expect(e.position, h.state.resumePosition);
      expect(e.position, h.state.position);
    }

    testWidgets('goToSpine: chega ao capítulo e assenta uma vez', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      final h = await _openBeforeFirstFrame(tester, book);
      var done = false;
      h.controller.goToSpine(3).whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expectArrived(h, 3);
      // Outro salto para o mesmo capítulo não assenta de novo.
      await h.run(() => h.controller.goToSpine(3));
      await _frames(tester, h);
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('goTo: a linha pedida no topo, assenta na posição', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      // A posição pedida, medida num leitor à parte.
      final probe = await _open(tester, book);
      final p = _paginator(probe);
      final s = p.positionOf(p.index.firstPageOfChapter(2) + 1);
      final target = DocumentPosition(2, s.node, s.offset + 3);
      await _close(tester, probe);

      final h = await _openBeforeFirstFrame(tester, book);
      var done = false;
      h.controller.goTo(target).whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expectArrived(h, 2);
      expect(h.state.position, target);
      await _close(tester, h);
    });

    testWidgets('goToTocEntry com fragmento: chega ao elemento', (
      tester,
    ) async {
      final book = await _book(
        tester,
        chapters: 4,
        body: (i) =>
            '<p>${wordsForLines(80)}</p>'
            '<p id="alvo">${wordsForLines(80)}</p>',
      );
      final h = await _openBeforeFirstFrame(tester, book);
      var done = false;
      h.controller
          .goToTocEntry(
            NavPoint(
              label: 'alvo',
              path: readerChapterPath(3),
              fragment: 'alvo',
            ),
          )
          .whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expectArrived(h, 3);
      expect(h.state.position!.node, greaterThan(0), reason: 'não o início');
      await _close(tester, h);
    });

    testWidgets('showSearchHit fora da tela: chega ao resultado', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      final h = await _openBeforeFirstFrame(tester, book);
      final start = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
      var done = false;
      h.controller
          .showSearchHit(
            SearchHit(
              start: start,
              end: DocumentPosition(2, 0, 4, href: readerChapterPath(2)),
              spineIndex: 2,
              chapter: ReaderChapter(spineIndex: 2, item: book.spine.items[2]),
              excerpt: 'aaaa',
              matchStart: 0,
              matchEnd: 4,
            ),
          )
          .whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expectArrived(h, 2);
      await _close(tester, h);
    });

    testWidgets('next depois de um goToSpine na abertura: avança e assenta', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      final h = await _openBeforeFirstFrame(
        tester,
        book,
        opening: (c) => c.goToSpine(1),
      );
      final before = h.state.position;
      var done = false;
      h.controller.next().whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expect(h.state.position, isNot(before));
      expectArrived(h, 1);
      await _close(tester, h);
    });

    testWidgets('previous depois de abrir com at: recua e assenta', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      final at = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
      final h = await _openBeforeFirstFrame(tester, book, at: at);
      var done = false;
      h.controller.previous().whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expectArrived(h, 1);
      await _close(tester, h);
    });

    testWidgets('salto velho descartado e pedido terminado sem salto novo: '
        'a rolagem seguinte é gesto e assenta (gesture)', (tester) async {
      final book = await _book(tester, chapters: 4);
      final h = await _openBeforeFirstFrame(tester, book);
      final opened = h.state.position!;
      // Pendente (capítulo 3 por paginar): o 1º quadro descarta o salto
      // da abertura.
      var done = false;
      h.controller.goToSpine(3).whenComplete(() => done = true);
      await tester.pump();
      expect(h.engine.session!.hasPendingRequest, isTrue);
      // O app volta à posição já na tela: o pedido termina na hora, sem
      // trocar a página nem a âncora, e a vista não arma salto novo.
      final changes = h.pageChanges.length;
      h.controller.goTo(opened).whenComplete(() => done = true);
      expect(h.engine.session!.hasPendingRequest, isFalse);
      // O topo seguinte é da rolagem do usuário, não do salto descartado.
      _position(tester).jumpTo(900);
      await _frames(tester, h, urgentOnly: true);
      expect(done, isTrue);
      await _rest(tester, h);
      expect(
        h.pageChanges.skip(changes).map((e) => e.origin),
        everyElement(PageChangeOrigin.gesture),
      );
      expect(h.pageChanges.length, greaterThan(changes), reason: 'trocou');
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.gesture);
      expect(h.settles.single.position, h.state.position);
      await _close(tester, h);
    });

    testWidgets('repaginação pedida antes do 1º quadro: fica na abertura, '
        '0 PositionSettled; rolar depois assenta (gesture)', (tester) async {
      final book = await _book(tester, chapters: 4);
      final h = await _openBeforeFirstFrame(tester, book);
      final generation = _gen(h);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.3),
      );
      await h.drain();
      await _frames(tester, h);
      await _frames(tester, h);
      expect(_gen(h), isNot(generation), reason: 'repaginou');
      expect(h.state.isRepaginating, isFalse);
      expect(h.state.position!.spineIndex, 0);
      expect(
        h.pageChanges.where((e) => e.origin == PageChangeOrigin.gesture),
        isEmpty,
      );
      await _rest(tester, h);
      expect(h.settles, isEmpty);
      // Controle: rolar depois da repaginação emite.
      await _jump(tester, h, 900);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.gesture);
      await _close(tester, h);
    });

    testWidgets('a rolagem do usuário continua cancelando o pedido pendente', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 4);
      final h = await _open(tester, book, urgentOnly: true);
      // O capítulo 3 não foi paginado (só fatias urgentes): o pedido fica
      // pendente.
      var done = false;
      h.controller.goToSpine(3).whenComplete(() => done = true);
      await tester.pump();
      expect(done, isFalse);
      expect(h.engine.session!.hasPendingRequest, isTrue);
      // O usuário rola antes: ele vence.
      await _jump(tester, h, 300, urgentOnly: true);
      expect(h.engine.session!.hasPendingRequest, isFalse);
      await _landRequest(tester, h, () => done);
      expect(
        h.state.position!.spineIndex,
        0,
        reason: 'ficou onde o usuário rolou',
      );
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.gesture);
      // Controle: o mesmo pedido, sem rolagem no meio, chega.
      done = false;
      h.controller.goToSpine(3).whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      expect(h.state.position!.spineIndex, 3);
      expect(h.settles, hasLength(2));
      expect(h.settles.last.origin, PageChangeOrigin.program);
      await _close(tester, h);
    });
  });

  group('salto para nó de elemento (#50)', () {
    /// Parágrafos curtos; no capítulo 1, um `<h2 id="alvo">` no meio. O
    /// `<h2>` (e cada `<p>`) é um nó de elemento: o texto dele é o nó
    /// seguinte.
    String body(int spine) => [
      for (var i = 0; i < 30; i++) '<p>${wordsForLines(2)}</p>',
      if (spine == 1) '<h2 id="alvo">Título alvo</h2>',
      for (var i = 0; i < 30; i++) '<p>${wordsForLines(2)}</p>',
    ].join();

    Future<int> heading(ControllerHarness h) async =>
        (await h.source.nodeOfId(1, 'alvo'))!;

    /// O salto assentou uma vez, em [target], e é o lugar de retomar.
    void expectLanded(ControllerHarness h, DocumentPosition target) {
      expect(h.settles, hasLength(1));
      final e = h.settles.single;
      expect(e.origin, PageChangeOrigin.program);
      expect(e.position, target);
      expect(h.state.resumePosition, target);
      expect(h.state.position, target);
    }

    /// A primeira linha depois de [target] (o texto do elemento) está no
    /// topo da tela.
    void expectLineOnTop(ControllerHarness h, DocumentPosition target) {
      final key = h.currentPage!;
      final rects = rectsForRange(
        _content(h, key),
        target,
        DocumentPosition(target.spineIndex, 1 << 30, 0),
      );
      expect(rects, isNotEmpty, reason: '$target sem conteúdo em $key');
      final top = rects.map((r) => r.top).reduce((a, b) => a < b ? a : b);
      expect(_geometry(h)[key]!.top + top, closeTo(0, 0.5));
    }

    testWidgets('goTo no <h2>: a linha dele no topo, assenta no pedido e o '
        'relayout sem gesto não troca a âncora', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      final target = DocumentPosition(1, await heading(h), 0);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expectLanded(h, target);
      expectLineOnTop(h, target);
      // Relayout sem gesto (a área encolhe sem reconfigurar): a âncora fica.
      await tester.pumpWidget(_host(h, size: const Size(_w, 500)));
      await _frames(tester, h);
      expect(h.state.resumePosition, target);
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('goToTocEntry com fragmento no <h2>: PositionSettled no '
        'elemento', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      final target = DocumentPosition(1, await heading(h), 0);
      await h.run(
        () => h.controller.goToTocEntry(
          NavPoint(label: 'alvo', path: readerChapterPath(1), fragment: 'alvo'),
        ),
      );
      await _frames(tester, h);
      expectLanded(h, target);
      expectLineOnTop(h, target);
      await _close(tester, h);
    });

    testWidgets('goTo no início da seção (1,0,0): o topo da faixa, e a '
        'posição fica (1,0,0)', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      const target = DocumentPosition(1, 0, 0);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expectLanded(h, target);
      expect(
        _position(tester).pixels,
        closeTo(_paginator(h).scrollExtentOf(0)!, 0.5),
        reason: 'o topo da 1ª faixa do capítulo (com a margem de cima)',
      );
      await _close(tester, h);
    });

    testWidgets('abertura sem lugar salvo: resumePosition fica (0,0,0), sem '
        'PositionSettled; rolar move', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      await _frames(tester, h);
      await _rest(tester, h);
      const start = DocumentPosition(0, 0, 0);
      expect(h.state.resumePosition, start);
      expect(h.state.position, start);
      expect(h.settles, isEmpty);
      // Controle: a rolagem do usuário move a âncora e assenta.
      await _jump(tester, h, 300);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.state.resumePosition, isNot(start));
      expect(h.state.resumePosition, h.state.position);
      await _close(tester, h);
    });

    testWidgets('elemento no vão entre duas faixas: o topo da faixa '
        'seguinte, e a posição fica no elemento', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      final p = _paginator(h);
      // A primeira faixa (depois da 1ª) que começa no texto de um `<p>`: o
      // elemento dele fica entre ela e a anterior.
      PageKey? key;
      DocumentPosition? target;
      for (var j = 1; j < p.index.pageCountOf(1); j++) {
        final k = PageKey(1, j, _gen(h));
        final start = _content(h, k).start;
        if (start.offset != 0) continue;
        final element = DocumentPosition(1, start.node - 1, 0);
        final before = _content(h, PageKey(1, j - 1, _gen(h)));
        if (rectsForRange(before, element, start).isNotEmpty) continue;
        key = k;
        target = element;
        break;
      }
      expect(target, isNotNull, reason: 'o livro tem um elemento no vão');
      await h.run(() => h.controller.goTo(target!));
      await _frames(tester, h);
      expectLanded(h, target!);
      expect(_geometry(h)[key]!.top, closeTo(0, 0.5));
      await _close(tester, h);
    });

    testWidgets('vizinho: goTo num nó de texto continua exato (a linha do '
        'caractere no topo)', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      final target = DocumentPosition(1, await heading(h) + 1, 3);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expectLanded(h, target);
      final key = h.currentPage!;
      final line = _lineOf(_content(h, key), target)!;
      expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
      await _close(tester, h);
    });

    testWidgets('vizinho: rolar depois do salto ao <h2> move a âncora e '
        'assenta de novo', (tester) async {
      final book = await _book(tester, body: body);
      final h = await _open(tester, book);
      final target = DocumentPosition(1, await heading(h), 0);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expectLanded(h, target);
      await _jump(tester, h, _position(tester).pixels + 300);
      await _rest(tester, h);
      expect(h.settles, hasLength(2));
      expect(h.settles.last.origin, PageChangeOrigin.gesture);
      final pos = h.state.resumePosition!;
      expect(pos > target, isTrue, reason: '$pos não passou de $target');
      expect(h.state.position, pos);
      expect(h.settles.last.position, pos);
      await _close(tester, h);
    });

    testWidgets('vizinho: no paginado, goTo no <h2> assenta no pedido', (
      tester,
    ) async {
      final book = await _book(tester, body: body);
      final h = ControllerHarness()..settler = tester.pump;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: _w,
              height: _h,
              child: GalleyReader(controller: h.controller),
            ),
          ),
        ),
      );
      final open = h.controller.open(book);
      await h.untilReady();
      await open;
      await _frames(tester, h);
      final target = DocumentPosition(1, await heading(h), 0);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.position, target);
      expect(h.state.resumePosition, target);
      expect(h.showing(target), isTrue);
      await _close(tester, h);
    });
  });

  group('faixa de baixo depois de um salto (#42)', () {
    RenderGalleyScrollSliver sliver(WidgetTester tester) =>
        tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

    /// Os quadros do último [blankFrames], do pedido ao fim.
    var lastFrames = 0;

    /// Salta para [target] quadro a quadro e conta, desde o primeiro
    /// quadro que mostra a faixa [key], os quadros com uma faixa visível
    /// sem snapshot (fundo em branco). Com [cover] (o recuo de cima da
    /// área segura), uma faixa inteira sob ele não conta: fica coberta.
    Future<int> blankFrames(
      WidgetTester tester,
      ControllerHarness h,
      DocumentPosition target,
      PageKey key, {
      double cover = 0,
      double alignment = 0,
    }) async {
      var done = false;
      final f = h.controller
          .goTo(target, alignment: alignment)
          .whenComplete(() => done = true);
      var blank = 0;
      var shown = 0;
      var complete = false;
      // Cada volta: um quadro (o que ele pintou é conferido logo depois
      // dele) e a fatia urgente que o `SchedulerFrameDriver` roda depois
      // do quadro. O ocioso não roda, como com o app animando. Até o salto
      // terminar e um quadro mostrar [key] com todas as faixas.
      lastFrames = 0;
      for (var i = 0; i < 400 && !(done && complete); i++) {
        await tester.pump();
        lastFrames++;
        final visible = [
          for (final (k, r) in sliver(tester).visibleRects)
            if (r.bottom > cover) k,
        ];
        complete = false;
        if (visible.contains(key)) {
          shown++;
          complete = visible.every(
            (k) => h.engine.pages!.snapshotOf(k) != null,
          );
          if (!complete) blank++;
        }
        await h.driver.urgentUpTo(1);
      }
      await f;
      expect(complete, isTrue, reason: 'o salto chegou a $key');
      expect(shown, greaterThan(0));
      return blank;
    }

    /// Uma posição no meio da faixa [local] do capítulo 1 (entre o começo
    /// dela e o da seguinte): a linha fica no topo e a faixa de baixo
    /// aparece embaixo.
    DocumentPosition middleOf(ControllerHarness h, int local) {
      final p = _paginator(h);
      final first = p.index.firstPageOfChapter(1);
      final a = p.positionOf(first + local);
      final b = p.positionOf(first + local + 1);
      // O capítulo é um parágrafo só (um nó de texto).
      expect(b.node, a.node);
      return DocumentPosition(1, a.node, (a.offset + b.offset) ~/ 2);
    }

    testWidgets('salto para o meio da seção: 0 quadros com a faixa de baixo '
        'em branco', (tester) async {
      final book = await _book(tester, lines: 300);
      final h = await _open(tester, book);
      final g = _gen(h);
      final target = middleOf(h, 5);
      final key = PageKey(1, 5, g);
      expect(await blankFrames(tester, h, target, key), 0);
      // Controle: o topo caiu no meio da faixa, e a de baixo está na tela.
      expect(sliver(tester).visibleStrips, [key, PageKey(1, 6, g)]);
      await _close(tester, h);
    });

    testWidgets('salto perto do fim da seção: 0 quadros com a 1ª faixa do '
        'capítulo seguinte em branco', (tester) async {
      final book = await _book(tester, lines: 300);
      final h = await _open(tester, book);
      final p = _paginator(h);
      final g = _gen(h);
      final last = p.index.pageCountOf(1) - 1;
      final s = p.positionOf(p.index.firstPageOfChapter(1) + last);
      final target = DocumentPosition(1, s.node, s.offset + 3);
      final key = PageKey(1, last, g);
      expect(await blankFrames(tester, h, target, key), 0);
      expect(sliver(tester).visibleStrips, [key, PageKey(2, 0, g)]);
      await _close(tester, h);
    });

    testWidgets('salto para o começo da seção: uma faixa na tela, 0 quadros '
        'em branco', (tester) async {
      final book = await _book(tester, lines: 300);
      final h = await _open(tester, book);
      final g = _gen(h);
      final key = PageKey(1, 0, g);
      final target = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      expect(await blankFrames(tester, h, target, key), 0);
      expect(sliver(tester).visibleStrips, [key]);
      // Custo zero: a faixa seguinte, fora da tela, não foi montada como
      // urgente nem esperada (só o ocioso a montaria, e ele não rodou).
      expect(h.engine.pages!.snapshotOf(PageKey(1, 1, g)), isNull);
      await _close(tester, h);
    });

    testWidgets('salto para o começo de um capítulo curto: 0 quadros com as '
        'faixas de baixo em branco', (tester) async {
      // O capítulo 1 cabe numa faixa mais baixa que a tela: as faixas do
      // capítulo 2 aparecem embaixo dela.
      final book = await _book(
        tester,
        body: (i) => '<p>${wordsForLines(i == 1 ? 8 : 300)}</p>',
      );
      final h = await _open(tester, book);
      final p = _paginator(h);
      final g = _gen(h);
      expect(p.index.pageCountOf(1), 1);
      final key = PageKey(1, 0, g);
      final target = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      expect(await blankFrames(tester, h, target, key), 0);
      // Controle: a faixa do capítulo curto e a 1ª do seguinte na tela.
      expect(sliver(tester).visibleStrips, [key, PageKey(2, 0, g)]);
      await _close(tester, h);
    });

    testWidgets('livro mais baixo que a tela: salto para o 2º capítulo, 0 '
        'quadros em branco', (tester) async {
      // Três capítulos curtos: o livro inteiro cabe na tela, a rolagem não
      // sai do topo e todas as faixas aparecem, a de cima do destino
      // inclusive.
      final book = await _book(
        tester,
        body: (i) => '<p>${wordsForLines(6)}</p>',
      );
      final h = await _open(tester, book);
      final p = _paginator(h);
      final g = _gen(h);
      for (var c = 0; c < 3; c++) {
        expect(p.index.pageCountOf(c), 1);
      }
      final key = PageKey(1, 0, g);
      final target = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      expect(await blankFrames(tester, h, target, key), 0);
      // Controle: as três faixas na tela.
      expect(sliver(tester).visibleStrips, [
        PageKey(0, 0, g),
        key,
        PageKey(2, 0, g),
      ]);
      await _close(tester, h);
    });

    testWidgets('salto para a última faixa do livro: 0 quadros com as faixas '
        'de cima em branco', (tester) async {
      // A rolagem para no fim do livro: a última faixa (mais baixa que a
      // tela) fica embaixo, e a de cima dela entra na tela.
      final book = await _book(tester, lines: 300);
      final h = await _open(tester, book);
      final p = _paginator(h);
      final g = _gen(h);
      final last = p.index.pageCountOf(2) - 1;
      final s = p.positionOf(p.index.firstPageOfChapter(2) + last);
      final target = DocumentPosition(2, s.node, s.offset + 3);
      final key = PageKey(2, last, g);
      expect(await blankFrames(tester, h, target, key), 0);
      // Controle: a de cima entrou na tela.
      expect(sliver(tester).visibleStrips, [PageKey(2, last - 1, g), key]);
      await _close(tester, h);
    });

    for (final a in [1 / 3, 0.5, 1.0]) {
      testWidgets('alinhamento $a (#88): outro capítulo, faixa vizinha e a '
          'da tela: 0 quadros em branco', (tester) async {
        // A vista inteira, com a altura da faixa (a tela padrão a cortaria).
        tester.view
          ..physicalSize = const Size(800, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final book = await _book(tester, lines: 300);
        final h = await _open(tester, book);
        final p = _paginator(h);
        final g = _gen(h);
        final first = p.index.firstPageOfChapter(1);
        for (final (name, local, offset) in [
          ('outro capítulo', 5, 3),
          ('a da tela', 5, 260),
          ('vizinha', 6, 3),
          ('longe, no mesmo capítulo', 2, 3),
        ]) {
          final s = p.positionOf(first + local);
          final target = DocumentPosition(1, s.node, s.offset + offset);
          final key = PageKey(1, local, g);
          expect(
            await blankFrames(tester, h, target, key, alignment: a),
            0,
            reason: name,
          );
          if (offset == 3) {
            // Controle: a faixa de cima entrou na tela.
            expect(
              sliver(tester).visibleStrips.first,
              PageKey(1, local - 1, g),
              reason: name,
            );
          }
        }
        await _close(tester, h);
      });
    }

    testWidgets('com a barra de status (#88): alvo na 1ª linha de uma faixa, '
        'a faixa de cima entra na tela, 0 quadros em branco', (tester) async {
      final book = await _book(tester, lines: 300);
      final h = await _open(
        tester,
        book,
        padding: const EdgeInsets.only(top: 48),
      );
      final p = _paginator(h);
      final g = _gen(h);
      final s = p.positionOf(p.index.firstPageOfChapter(1) + 5);
      final target = DocumentPosition(1, s.node, s.offset + 3);
      final key = PageKey(1, 5, g);
      expect(await blankFrames(tester, h, target, key, cover: 48), 0);
      // Controle: o topo da tela (sob a barra) caiu na faixa de cima.
      expect(sliver(tester).visibleStrips.first, PageKey(1, 4, g));
      expect(sliver(tester).visibleStrips, contains(key));
      await _close(tester, h);
    });

    testWidgets('com a barra de status (#88): salto para o começo da seção, '
        'a última faixa do capítulo anterior entra, 0 quadros em branco', (
      tester,
    ) async {
      final book = await _book(tester, lines: 300);
      final h = await _open(
        tester,
        book,
        padding: const EdgeInsets.only(top: 48),
      );
      final p = _paginator(h);
      final g = _gen(h);
      final key = PageKey(1, 0, g);
      final target = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      expect(await blankFrames(tester, h, target, key, cover: 48), 0);
      final before = PageKey(0, p.index.pageCountOf(0) - 1, g);
      expect(sliver(tester).visibleStrips, [before, key]);
      // A faixa sob a barra chega depois, sem bloquear o salto.
      await _frames(tester, h);
      expect(h.engine.pages!.snapshotOf(before), isNotNull);
      await _close(tester, h);
    });

    testWidgets('com a barra de status (#88): salto do sumário com o '
        'capítulo anterior longo fora da memória não espera a faixa sob a '
        'barra', (tester) async {
      // O capítulo 1 tem 1.500 parágrafos; lendo o 5, ele está fora da
      // memória, e a última faixa dele (sob a barra no salto ao começo do
      // 2) só sai refazendo o capítulo inteiro.
      final book = await _book(
        tester,
        chapters: 6,
        body: (i) => i == 1
            ? [for (var k = 0; k < 1500; k++) '<p>${wordsForLines(2)}</p>']
                  .join()
            : '<p>${wordsForLines(300)}</p>',
      );
      final h = await _open(
        tester,
        book,
        at: DocumentPosition(5, 0, 0, href: readerChapterPath(5)),
        padding: const EdgeInsets.only(top: 48),
      );
      final p = _paginator(h);
      final g = _gen(h);
      final before = PageKey(1, p.index.pageCountOf(1) - 1, g);
      expect(
        p.pageIfReady(p.index.firstPageOfChapter(1) + before.local),
        isNull,
        reason: 'o capítulo 1 fora da memória',
      );
      final key = PageKey(2, 0, g);
      final target = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
      expect(await blankFrames(tester, h, target, key, cover: 48), 0);
      // Como sem a barra (8 quadros, uma fatia urgente por quadro); esperar
      // a faixa sob a barra levava 47.
      expect(lastFrames, lessThanOrEqualTo(10));
      expect(sliver(tester).visibleStrips, [before, key]);
      await _close(tester, h);
    });
  });

  group('área segura: barra do sistema sobre a rolagem (#88)', () {
    // Um app edge-to-edge sem `SafeArea`: a barra de status (48 px, com
    // câmera) cobre o topo da área, e o `MediaQuery.padding` a anuncia.
    const bar = 48.0;
    const status = EdgeInsets.only(top: bar);

    /// Uma posição num nó de texto no meio do capítulo 1.
    DocumentPosition midChapter(ControllerHarness h) {
      final p = _paginator(h);
      final s = p.positionOf(p.index.firstPageOfChapter(1) + 2);
      return DocumentPosition(1, s.node, s.offset + 5);
    }

    DocumentPosition next(DocumentPosition p) =>
        DocumentPosition(p.spineIndex, p.node, p.offset + 1);

    /// A caixa de [p] na tela (coordenadas da área do leitor).
    Rect boxOf(ControllerHarness h, DocumentPosition p) {
      final rects = h.controller.rectsFor(p, next(p));
      expect(rects, isNotEmpty, reason: '$p fora da tela');
      return rects.first;
    }

    testWidgets('goTo: a linha do alvo pousa logo abaixo da barra, não '
        'debaixo dela', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      final target = midChapter(h);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(boxOf(h, target).top, closeTo(bar, 0.5));
      // A regra da #50 fica: a linha do alvo é a da sonda, a posição é a
      // pedida, e o salto assenta uma vez nela.
      expect(h.state.position, target);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.position, target);
      expect(h.settles.single.origin, PageChangeOrigin.program);
      await _close(tester, h);
    });

    testWidgets('resumePosition depois do salto aponta para uma linha '
        'visível', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await h.run(() => h.controller.goTo(midChapter(h)));
      await _frames(tester, h);
      final resume = h.state.resumePosition!;
      expect(boxOf(h, resume).top, greaterThanOrEqualTo(bar - 0.5));
      await _close(tester, h);
    });

    testWidgets('rolar: position é a 1ª linha abaixo da barra, não a coberta '
        'por ela', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await _jump(tester, h, 300);
      await _rest(tester, h);
      final pos = h.state.position!;
      _expectTopLine(h, pos, 300 + bar);
      expect(h.state.resumePosition, pos);
      expect(h.settles.last.position, pos);
      // Controle: a linha coberta pela barra é outra.
      final covered = h.controller.positionAt(const Offset(60, 10))!;
      expect(boxOf(h, covered).bottom, lessThanOrEqualTo(bar + 0.5));
      expect(boxOf(h, pos).top, greaterThan(boxOf(h, covered).top));
      await _close(tester, h);
    });

    testWidgets('isInView: o que está sob a barra de status não está na '
        'vista', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await _jump(tester, h, 300);
      final session = h.engine.session!;
      final covered = h.controller.positionAt(const Offset(60, 10))!;
      expect(boxOf(h, covered).bottom, lessThanOrEqualTo(bar + 0.5));
      expect(session.isInView(covered), isFalse);
      // Controle positivo: uma linha abaixo da barra.
      final shown = h.controller.positionAt(const Offset(60, 100))!;
      expect(session.isInView(shown), isTrue);
      await _close(tester, h);
    });

    testWidgets('isInView: o que está sob a barra de navegação '
        '(padding.bottom) não está na vista', (tester) async {
      final book = await _book(tester);
      final h = await _open(
        tester,
        book,
        padding: const EdgeInsets.only(bottom: bar),
      );
      await _jump(tester, h, 300);
      final session = h.engine.session!;
      final covered = h.controller.positionAt(const Offset(60, _h - 10))!;
      expect(boxOf(h, covered).top, greaterThanOrEqualTo(_h - bar - 0.5));
      expect(session.isInView(covered), isFalse);
      final shown = h.controller.positionAt(const Offset(60, _h - 100))!;
      expect(session.isInView(shown), isTrue);
      await _close(tester, h);
    });

    testWidgets('showSpoken(follow) com a frase sob a barra rola até ela', (
      tester,
    ) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await _jump(tester, h, 300);
      final start = h.controller.positionAt(const Offset(60, 10))!;
      final before = h.pageChanges.length;
      await h.run(
        () => h.controller.showSpoken(
          start,
          DocumentPosition(start.spineIndex, start.node, start.offset + 4),
        ),
      );
      await _frames(tester, h);
      expect(boxOf(h, start).top, closeTo(bar, 0.5));
      expect(h.engine.session!.isInView(start), isTrue);
      // Na mesma faixa a fala não emite (ver `_toward`): só rola.
      expect(h.pageChanges.length, before);
      await _close(tester, h);
    });

    testWidgets('abertura sem lugar salvo: o começo do livro fica sob a '
        'barra e o resumePosition fica (0,0,0)', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await _rest(tester, h);
      // A margem de cima do livro é medida da borda (como no paginado): a
      // rolagem não sobe além do começo, e a posição pedida fica.
      expect(_position(tester).pixels, 0);
      const start = DocumentPosition(0, 0, 0);
      expect(h.state.resumePosition, start);
      expect(h.state.position, start);
      expect(h.settles, isEmpty);
      await _close(tester, h);
    });

    testWidgets('goTo no começo da seção: a margem de cima dela abaixo da '
        'barra, e a posição fica no pedido', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      const target = DocumentPosition(1, 0, 0);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(
        _position(tester).pixels,
        closeTo(_paginator(h).scrollExtentOf(0)! - bar, 0.5),
      );
      expect(_geometry(h)[h.currentPage]!.top, closeTo(bar, 0.5));
      expect(h.state.resumePosition, target);
      expect(h.settles.single.position, target);
      await _close(tester, h);
    });

    testWidgets('salto ao começo de um capítulo com o anterior estimado: '
        'quando ele fica exato, o topo do capítulo fica abaixo da barra', (
      tester,
    ) async {
      // O capítulo 2 é longo: as fatias urgentes não o terminam antes do
      // salto ao capítulo 3, e o fim dele (estimado) fica sob a barra.
      final book = await _book(
        tester,
        chapters: 4,
        body: (i) => '<p>${wordsForLines(i == 2 ? 4000 : 100)}</p>',
      );
      final h = await _open(tester, book, urgentOnly: true, padding: status);
      final p = _paginator(h);
      expect(p.index.isComplete(2), isFalse, reason: 'capítulo 2 estimado');
      var done = false;
      final f = h.controller
          .goTo(DocumentPosition(3, 0, 0, href: readerChapterPath(3)))
          .whenComplete(() => done = true);
      // Quadro a quadro, só uma fatia urgente por quadro: até o salto
      // pousar na 1ª faixa do capítulo 3.
      PageKey key() => PageKey(3, 0, _gen(h));
      for (var i = 0; i < 400 && !(done && _geometry(h)[key()] != null); i++) {
        await tester.pump();
        await h.driver.urgentUpTo(1);
      }
      await f;
      await tester.pump();
      expect(p.index.isComplete(2), isFalse, reason: 'capítulo 2 estimado');
      expect(_geometry(h)[key()]!.top, closeTo(bar, 0.5));
      final px0 = _position(tester).pixels;

      await _frames(tester, h);
      expect(p.index.isComplete(2), isTrue);
      // A extensão do capítulo 2 mudou (a correção andou o deslocamento),
      // e o capítulo 3, o do topo visível, não se mexeu na tela.
      expect((_position(tester).pixels - px0).abs(), greaterThan(1));
      final rect = _geometry(h)[key()];
      expect(rect?.top, isNotNull, reason: 'o capítulo 3 saiu da tela');
      expect(rect!.top, closeTo(bar, 0.5));
      expect(h.state.position, const DocumentPosition(3, 0, 0));
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('"Voltar": guardar o resumePosition, saltar e voltar a ele '
        'devolve a mesma linha abaixo da barra', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      await _jump(tester, h, 900);
      await _rest(tester, h);
      final saved = h.state.resumePosition!;
      final line = boxOf(h, saved);
      expect(line.top, lessThanOrEqualTo(bar + 1));
      expect(line.bottom, greaterThan(bar + 1));
      final px = _position(tester).pixels;
      await h.run(() => h.controller.goTo(midChapter(h)));
      await _frames(tester, h);
      await h.run(() => h.controller.goTo(saved));
      await _frames(tester, h);
      expect(h.state.position, saved);
      expect(h.state.resumePosition, saved);
      expect(boxOf(h, saved).top, closeTo(bar, 0.5));
      // A tela volta à de antes, a menos da fração da linha que estava
      // acima da sonda.
      expect(
        (_position(tester).pixels - px).abs(),
        lessThan(line.height + 0.5),
      );
      await _close(tester, h);
    });

    testWidgets('a barra some sem gesto (modo imersivo): o conteúdo não se '
        'move e não sai PositionSettled', (tester) async {
      final book = await _book(tester);
      final h = await _open(tester, book, padding: status);
      final target = midChapter(h);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      final px = _position(tester).pixels;
      expect(h.settles, hasLength(1));
      await tester.pumpWidget(_host(h, padding: EdgeInsets.zero));
      await _frames(tester, h);
      await _rest(tester, h);
      expect(_position(tester).pixels, px);
      expect(boxOf(h, target).top, closeTo(bar, 0.5));
      expect(h.settles, hasLength(1));
      // Só o topo se refina: a 1ª linha visível agora é a do topo da área.
      final top = h.state.position!;
      expect(boxOf(h, top).top, lessThanOrEqualTo(1));
      expect(boxOf(h, top).bottom, greaterThan(1));
      await _close(tester, h);
    });

    testWidgets('controle: com SafeArea em volta, o padding chega 0 e o '
        'salto é o de sempre', (tester) async {
      final book = await _book(tester);
      final h = await _open(
        tester,
        book,
        padding: status,
        safeArea: true,
        // A área do leitor, dentro do SafeArea, continua _w × _h.
        size: const Size(_w, _h + bar),
      );
      final target = midChapter(h);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      final key = h.currentPage!;
      final line = _lineOf(_content(h, key), target)!;
      expect(_geometry(h)[key]!.top + line.top, closeTo(0, 0.5));
      expect(h.state.position, target);
      expect(h.settles.single.position, target);
      await _close(tester, h);
    });

    testWidgets('controle: recorte lateral (paisagem) não move o salto nem '
        'a sonda', (tester) async {
      final book = await _book(tester);
      final h = await _open(
        tester,
        book,
        padding: const EdgeInsets.symmetric(horizontal: bar),
      );
      final target = midChapter(h);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(boxOf(h, target).top, closeTo(0, 0.5));
      expect(h.state.position, target);
      expect(h.engine.session!.isInView(target), isTrue);
      await _close(tester, h);
    });

    testWidgets('GalleyReader: o padding do MediaQuery chega à rolagem', (
      tester,
    ) async {
      final book = await _book(tester);
      final h = ControllerHarness(
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      )..settler = tester.pump;
      await tester.pumpWidget(_readerWith(h, status));
      final open = h.controller.open(book);
      await h.untilReady();
      await open;
      await _frames(tester, h);
      final target = midChapter(h);
      await h.run(() => h.controller.goTo(target));
      await _frames(tester, h);
      expect(boxOf(h, target).top, closeTo(bar, 0.5));
      expect(h.state.resumePosition, target);
      await _close(tester, h);
    });

    testWidgets('paginado (documentado): o padding não entra nas margens, '
        'e a 1ª linha da página fica sob a barra', (tester) async {
      final book = await _book(tester);
      final h = ControllerHarness()..settler = tester.pump;
      await tester.pumpWidget(_readerWith(h, status));
      final open = h.controller.open(book);
      await h.untilReady();
      await open;
      await _frames(tester, h);
      final page = h.engine.session!.visiblePages.single;
      final rects = h.controller.rectsFor(page.start, page.end);
      final top = rects.map((r) => r.top).reduce((a, b) => a < b ? a : b);
      // A margem de cima (24 px) é medida da borda: o app usa `SafeArea`
      // ou margens maiores (somar a área segura fica para a 0.3.0).
      expect(top, closeTo(24, 0.5));
      expect(top, lessThan(bar));
      await _close(tester, h);
    });
  });

  group('janela da rolagem', () {
    // Capítulo longo, rolado até o meio dele e parado: há faixas dos dois
    // lados da vista.
    Future<ControllerHarness> openLong(WidgetTester tester) async {
      final book = await _book(tester, lines: 400);
      final h = await _open(tester, book);
      await _jump(tester, h, 5 * _h);
      await _rest(tester, h);
      final v = h.engine.session!.currentPage!;
      expect(v.local, greaterThanOrEqualTo(4));
      expect(
        _paginator(h).index.pageCountOf(v.spine),
        greaterThan(v.local + 4),
      );
      return h;
    }

    List<int> locals(ControllerHarness h) => [
      for (final k in h.engine.session!.scrollWindowPages) k.local,
    ];

    Map<PageKey, MountLane> lanes(ControllerHarness h) =>
        h.engine.pages!.debugLanes;

    void moving(ControllerHarness h, PageKey v, double velocity) =>
        h.engine.session!.focusScroll(
          h.engine.session!.anchor,
          [v],
          origin: PageChangeOrigin.gesture,
          moved: true,
          current: v,
          window: scrollWindowFor(velocity, stripHeight: _h),
        );

    testWidgets('a 8.000 px/s: 4 à frente e 1 atrás, na janela, em ordem', (
      tester,
    ) async {
      final h = await openLong(tester);
      final v = h.engine.session!.currentPage!;
      moving(h, v, 8000);
      expect(locals(h), [
        v.local + 1,
        v.local + 2,
        v.local + 3,
        v.local + 4,
        v.local - 1,
      ]);
      final l = lanes(h);
      expect(
        {for (final k in h.engine.session!.scrollWindowPages) l[k]},
        {MountLane.window},
      );
      expect(l[v], MountLane.current);
      // A montagem: a vista, as à frente e a de trás, em ordem de leitura.
      expect(
        [for (final k in h.engine.session!.mountedPages) k.local],
        [for (var i = -1; i <= 4; i++) v.local + i],
      );
      await _close(tester, h);
    });

    testWidgets('em repouso: ±1 como vizinhas (fundo)', (tester) async {
      final h = await openLong(tester);
      final s = h.engine.session!;
      final v = s.currentPage!;
      s.focusScroll(
        s.anchor,
        [v],
        origin: PageChangeOrigin.gesture,
        moved: false,
        current: v,
      );
      expect(locals(h), [v.local + 1, v.local - 1]);
      final l = lanes(h);
      expect({for (final k in s.scrollWindowPages) l[k]}, {MountLane.neighbor});
      expect(l.values, isNot(contains(MountLane.window)));
      await _close(tester, h);
    });

    testWidgets('inversão de sentido: a janela troca de lado', (tester) async {
      final h = await openLong(tester);
      final s = h.engine.session!;
      final v = s.currentPage!;
      moving(h, v, 8000);
      expect(lanes(h).keys.map((k) => k.local), contains(v.local + 4));
      s.updateScrollWindow(scrollWindowFor(-8000, stripHeight: _h));
      expect(locals(h), [
        v.local - 1,
        v.local - 2,
        v.local - 3,
        v.local - 4,
        v.local + 1,
      ]);
      final l = lanes(h);
      final mounted = {for (final k in l.keys) k.local};
      for (final far in [v.local + 2, v.local + 3, v.local + 4]) {
        expect(mounted, isNot(contains(far)), reason: 'faixa $far ficou');
      }
      expect({for (final k in s.scrollWindowPages) l[k]}, {MountLane.window});
      await _close(tester, h);
    });

    testWidgets('updateScrollWindow não emite PageChanged nem conta '
        'movimento', (tester) async {
      final h = await openLong(tester);
      final s = h.engine.session!;
      final v = s.currentPage!;
      final changes = h.pageChanges.length;
      final moves = s.userMoves;
      final anchor = s.anchor;
      s.updateScrollWindow(scrollWindowFor(8000, stripHeight: _h));
      expect(locals(h), hasLength(5));
      s.updateScrollWindow(kRestingWindow);
      expect(locals(h), [v.local + 1, v.local - 1]);
      // Os eventos chegam por microtarefas (sessão → controller → teste).
      Future<void> flush() async {
        for (var i = 0; i < 8; i++) {
          await Future<void>.microtask(() {});
        }
      }

      await flush();
      expect(h.pageChanges, hasLength(changes));
      expect(s.userMoves, moves);
      expect(s.anchor, anchor);
      // Controle: um topo novo noutra faixa emite um PageChanged.
      final next = PageKey(v.spine, v.local + 1, v.generation);
      s.focusScroll(
        _paginator(h).positionOf(
          _paginator(h).index.firstPageOfChapter(v.spine) + next.local,
        ),
        [next],
        origin: PageChangeOrigin.gesture,
        moved: true,
        current: next,
      );
      await flush();
      expect(h.pageChanges, hasLength(changes + 1));
      await _close(tester, h);
    });

    testWidgets('goTo, virada e repaginação voltam a janela ao repouso', (
      tester,
    ) async {
      final h = await openLong(tester);
      final s = h.engine.session!;

      void expectResting(String why) {
        expect(s.scrollWindowPages.length, lessThanOrEqualTo(2), reason: why);
        expect(lanes(h).values, isNot(contains(MountLane.window)), reason: why);
      }

      // goTo (pedido do app).
      var v = s.currentPage!;
      moving(h, v, 8000);
      expect(s.scrollWindowPages, hasLength(5));
      final p = _paginator(h);
      final there = p.positionOf(
        p.index.firstPageOfChapter(v.spine) + v.local + 2,
      );
      unawaited(s.request(there, PageChangeOrigin.program));
      expectResting('goTo');
      await _landRequest(tester, h, () => !s.hasPendingRequest);

      // Virada.
      v = s.currentPage!;
      moving(h, v, 8000);
      expect(s.scrollWindowPages, hasLength(5));
      unawaited(s.turn(1, PageChangeOrigin.program));
      expectResting('virada');
      await _landRequest(tester, h, () => !s.hasPendingRequest);

      // Repaginação (o controller chama os dois em volta do reconfigure).
      v = s.currentPage!;
      moving(h, v, 8000);
      expect(s.scrollWindowPages, hasLength(5));
      s.beginReconfigure();
      expectResting('beginReconfigure');
      moving(h, v, 8000); // pausada: ignora
      s.reconfigured(s.generation);
      expectResting('reconfigured');
      await _landRequest(tester, h, () => !s.hasPendingRequest);
      expectResting('depois da repaginação');
      await _close(tester, h);
    });

    testWidgets('bateria: rolagem parada, 0 quadros pedidos pelas fatias de '
        'fundo', (tester) async {
      final h = await openLong(tester);
      final s = h.engine.session!;
      // Salta para longe só com fatias urgentes: a vista nova fica pronta,
      // as ±1 dela não (são de fundo).
      _position(tester).jumpTo(20 * _h + 10);
      // Controle positivo: o contador vê um pedido de quadro.
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      await _frames(tester, h, urgentOnly: true);
      for (
        var i = 0;
        i < 20 && (tester.binding.hasScheduledFrame || h.driver.hasUrgent);
        i++
      ) {
        await tester.pump();
        await h.driver.urgentOnly();
      }
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'parada');
      expect(h.driver.hasUrgent, isFalse, reason: 'parada');
      final window = s.scrollWindowPages;
      expect(window, hasLength(2));
      bool neighborsReady() =>
          window.every((k) => h.engine.pages!.snapshotOf(k) != null);
      expect(neighborsReady(), isFalse, reason: 'as ±1 ainda sem snapshot');
      final before = h.driver.backgroundSlices;
      var frames = 0;
      for (var i = 0; i < 200 && !neighborsReady(); i++) {
        await h.driver.backgroundOnly();
        // Anda o relógio falso sem pedir quadro (os `Timer` da zona falsa
        // disparam aqui; C1).
        await tester.binding.delayed(const Duration(milliseconds: 5));
        if (tester.binding.hasScheduledFrame || h.driver.hasUrgent) {
          frames++;
          await tester.pump();
          await h.driver.urgentOnly();
        }
      }
      expect(neighborsReady(), isTrue); // controle: o fundo andou
      expect(h.driver.backgroundSlices, greaterThan(before));
      expect(frames, 0);
      await _close(tester, h);
    });
  });

  group('a vista informa a janela', () {
    Future<_LongRig> openLong(
      WidgetTester tester, {
      bool spin = false,
      bool holdPaint = false,
    }) => _LongRig.open(tester, spin: spin, holdPaint: holdPaint);

    // Capítulo longo, parado no meio dele (fakes).
    Future<ControllerHarness> openMid(WidgetTester tester) async {
      final book = await _book(tester, lines: 400);
      final h = await _open(tester, book);
      await _jump(tester, h, 6 * _h);
      await _rest(tester, h);
      expect(h.engine.session!.scrollWindowPages, hasLength(2));
      return h;
    }

    /// A 1ª faixa da janela vem depois da atual (para baixo).
    bool aheadDown(ControllerHarness h) {
      final s = h.engine.session!;
      final first = s.scrollWindowPages.first;
      final current = s.currentPage!;
      return first.spine > current.spine ||
          (first.spine == current.spine && first.local > current.local);
    }

    testWidgets('arremesso: a janela pela velocidade da inércia; a parada '
        'volta ao repouso', (tester) async {
      final h = await openMid(tester);
      final s = h.engine.session!;
      await tester.fling(
        find.byType(GalleyScrollView),
        const Offset(0, -200),
        6000,
      );
      final sizes = <int>[];
      for (
        var i = 0;
        i < 400 && _position(tester).isScrollingNotifier.value;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.urgentOnly();
        sizes.add(s.scrollWindowPages.length);
        if (s.scrollWindowPages.length > 2) {
          expect(aheadDown(h), isTrue, reason: 'quadro $i');
        }
      }
      expect(_position(tester).isScrollingNotifier.value, isFalse);
      // 6.000 px/s: ceil(6.000 × 0,25 ÷ 624) + 1 = 4 à frente e 1 atrás; a
      // janela encolhe com a inércia.
      expect(sizes.first, 5, reason: '$sizes');
      expect(sizes, contains(3), reason: '$sizes');
      await _frames(tester, h);
      expect(s.scrollWindowPages, hasLength(2));
      expect(
        h.engine.pages!.debugLanes.values,
        isNot(contains(MountLane.window)),
      );
      await _close(tester, h);
    });

    testWidgets('arraste: a janela pela média dos quadros; o dedo parado '
        'volta ao repouso sem soltar, sem quadro a mais', (tester) async {
      final h = await openMid(tester);
      final s = h.engine.session!;
      final g = await tester.startGesture(const Offset(_w / 2, _h * 0.8));
      // 50 px a cada quadro de 16 ms: ~3.125 px/s → 3 à frente e 1 atrás.
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(0, -50));
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.urgentOnly();
      }
      expect(s.scrollWindowPages, hasLength(4));
      expect(aheadDown(h), isTrue);
      // O dedo para: sem quadro novo, a velocidade é zerada depois de
      // ~100 ms e um relatório volta a janela ao repouso.
      await tester.pump(const Duration(milliseconds: 50));
      expect(s.scrollWindowPages, hasLength(4), reason: 'antes dos 100 ms');
      await tester.pump(const Duration(milliseconds: 100));
      expect(s.scrollWindowPages, hasLength(2));
      // Parado, não arma outro: o tempo anda sem quadro pedido.
      await tester.binding.delayed(const Duration(milliseconds: 500));
      expect(tester.binding.hasScheduledFrame, isFalse);
      // Volta a mexer: a janela volta.
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(0, -50));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(s.scrollWindowPages, hasLength(4));
      await g.up();
      await _rest(tester, h);
      expect(s.scrollWindowPages, hasLength(2));
      await _close(tester, h);
    });

    testWidgets('arraste para cima: a janela troca de lado', (tester) async {
      final h = await openMid(tester);
      final s = h.engine.session!;
      final g = await tester.startGesture(const Offset(_w / 2, _h * 0.2));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(0, 50));
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.urgentOnly();
      }
      expect(s.scrollWindowPages, hasLength(4));
      expect(aheadDown(h), isFalse);
      await g.up();
      await _rest(tester, h);
      await _close(tester, h);
    });

    testWidgets('snapshot que chega depois numa faixa pintada fora do topo: '
        'refaz o layout sem rolar', (tester) async {
      final book = await _book(tester, lines: 400);
      // Cada parágrafo de pintura custa 2 ms no relógio falso: a faixa é
      // montada em várias fatias, uma depois da outra.
      final factory = _TickingFactory();
      final h = ControllerHarness(
        layout: const GalleyLayout(mode: ReadingMode.scroll),
        paintFactory: factory,
      )..settler = tester.pump;
      factory.clock = h.clock;
      await tester.pumpWidget(_host(h));
      await h.openReady(book);
      await _frames(tester, h);
      final render = tester.allRenderObjects
          .whereType<RenderGalleyScrollSliver>()
          .single;
      final pages = h.engine.pages!;
      // Longe das faixas montadas, no meio de uma faixa: duas na tela,
      // nenhuma com snapshot (as fatias ainda não andaram).
      expect(_paginator(h).index.pageCountOf(0), greaterThan(10));
      final far = PageKey(0, 5, _gen(h));
      _position(tester).jumpTo(render.strips!.topOf(far) + _h / 2);
      await tester.pump();
      final shown = render.visibleStrips;
      expect(shown, hasLength(2));
      final [top, below] = shown;
      expect(pages.snapshotOf(top), isNull);
      expect(pages.snapshotOf(below), isNull);
      // Fatia a fatia até a de cima ter snapshot e a de baixo não; um
      // quadro registra a de baixo pintada sem conteúdo.
      for (var i = 0; i < 2000 && pages.snapshotOf(top) == null; i++) {
        await h.driver.urgentUpTo(1);
      }
      expect(pages.snapshotOf(top), isNotNull);
      expect(pages.snapshotOf(below), isNull, reason: 'precondição');
      await tester.pump();
      expect(render.visibleStrips, shown);
      expect(render.debugNeedsLayout, isFalse);
      // Chega o snapshot da de baixo: o layout é pedido sem rolagem.
      for (var i = 0; i < 2000 && pages.snapshotOf(below) == null; i++) {
        await h.driver.urgentUpTo(1);
      }
      expect(pages.snapshotOf(below), isNotNull);
      expect(render.debugNeedsLayout, isTrue);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await _close(tester, h);
    });

    testWidgets('arremesso no leitor de produção: as faixas à frente ficam '
        'prontas antes de entrar na tela', (tester) async {
      final r = await openLong(tester);
      var frames = 0;
      var readyAhead = 0;
      await r.fling(
        8000,
        onFrame: (i) {
          final window = r.session.scrollWindowPages;
          if (window.length <= 2) return;
          frames++;
          // As à frente (a última da janela é a de trás), fora da tela.
          final ahead = window.sublist(0, window.length - 1);
          if (ahead.any(
            (k) =>
                !r.sliver.visibleStrips.contains(k) &&
                r.pages.snapshotOf(k) != null,
          )) {
            readyAhead++;
          }
        },
      );
      expect(frames, greaterThan(10), reason: 'controle: janela em movimento');
      expect(
        readyAhead,
        greaterThan(frames ~/ 2),
        reason: '$readyAhead/$frames',
      );
      await r.close();
    });

    testWidgets('troca de tema com a janela cheia: nenhum quadro mistura '
        'temas', (tester) async {
      final r = await openLong(tester);
      final before = r.pages.colorGeneration;
      await r.fling(
        8000,
        onFrame: (i) {
          if (i == 10) {
            r.controller.preferences = const ReaderPreferences(
              theme: Preference(_dark),
            );
          }
          final gens = {
            for (final k in r.sliver.visibleStrips)
              r.pages.snapshotOf(k)?.colorGeneration,
          }..remove(null);
          expect(gens.length, lessThanOrEqualTo(1), reason: 'quadro $i');
        },
      );
      // Controle: a troca aconteceu.
      expect(r.pages.colorGeneration, greaterThan(before));
      await r.close();
    });

    testWidgets('guarda #198289: ≤ 2 consultas à schedulingStrategy por '
        'quadro e fila vazia', (tester) async {
      final spin = SpinGuard();
      final binding = SchedulerBinding.instance;
      final original = binding.schedulingStrategy;
      addTearDown(() => binding.schedulingStrategy = original);
      var calls = 0;
      binding.schedulingStrategy =
          ({required int priority, required SchedulerBinding scheduler}) {
            calls++;
            return original(priority: priority, scheduler: scheduler);
          };
      final r = await openLong(tester, spin: true);
      // Controle: há ocioso registrado (a animação não o deixa andar).
      expect(r.paginator.complete, isFalse);
      calls = 0;
      await r.fling(
        8000,
        onFrame: (i) {
          expect(calls, lessThanOrEqualTo(2), reason: 'quadro $i');
          calls = 0;
        },
      );
      expect(binding.handleEventLoopCallback(), isFalse);
      expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
      await r.close();
    });

    // A janela zera no quadro da troca (o pedido manda na montagem): sem
    // o zeramento, a janela do arremesso ficaria montada até o próximo
    // relatório. Na repaginação, durante todo o pedido (a sessão pausada não
    // ouve a vista); no goTo e na virada, logo no pedido (o arremesso, que
    // continua, cancela o pedido no relatório seguinte: o usuário vence).
    for (final trigger in const ['repaginação', 'goTo', 'virada']) {
      testWidgets('$trigger no meio do arremesso: a janela zera no quadro da '
          'troca', (tester) async {
        final r = await openLong(tester);
        var checked = 0;
        var triggered = false;
        await r.fling(
          8000,
          onFrame: (i) {
            final s = r.session;
            if (i == 10) {
              // Controle: a janela estava em movimento.
              expect(s.scrollWindowPages.length, greaterThan(2));
              triggered = true;
              switch (trigger) {
                case 'repaginação':
                  r.controller.preferences = const ReaderPreferences(
                    fontSize: Preference(22, policy: PreferencePolicy.force),
                  );
                case 'goTo':
                  unawaited(r.controller.goTo(const DocumentPosition(1, 0, 0)));
                  expect(s.scrollWindowPages.length, lessThanOrEqualTo(2));
                  expect(
                    r.pages.debugLanes.values,
                    isNot(contains(MountLane.window)),
                  );
                  checked++;
                case 'virada':
                  unawaited(r.controller.next());
                  expect(s.scrollWindowPages.length, lessThanOrEqualTo(2));
                  expect(
                    r.pages.debugLanes.values,
                    isNot(contains(MountLane.window)),
                  );
                  checked++;
              }
              return;
            }
            if (triggered && trigger == 'repaginação' && s.hasPendingRequest) {
              expect(
                s.scrollWindowPages.length,
                lessThanOrEqualTo(2),
                reason: 'quadro $i',
              );
              checked++;
            }
          },
        );
        expect(checked, greaterThan(0), reason: 'controle: conferido');
        await r.frames(60);
        await r.close();
      });
    }

    testWidgets('troca de fonte no meio do arremesso: nenhuma chave velha '
        'montada, visíveis com tinta depois', (tester) async {
      final r = await openLong(tester);
      final g0 = r.session.generation;
      int? switched;
      // Até a repaginação acabar, a tela fica com as faixas antigas
      // (§8.14.4); depois que a sessão troca de geração, nenhuma chave
      // velha montada — nem pela janela do arremesso que continua.
      void noStaleKeys(String why) {
        final s = r.session;
        if (s.hasPendingRequest || s.currentPage?.generation != s.generation) {
          return;
        }
        expect(
          r.pages.debugLanes.keys.every((k) => k.generation == s.generation),
          isTrue,
          reason: '$why: ${r.pages.debugLanes.keys}',
        );
      }

      await r.fling(
        8000,
        onFrame: (i) {
          if (i == 10) {
            r.controller.preferences = const ReaderPreferences(
              // 22 px no texto corrido (`adjust` seria 22× o do livro).
              fontSize: Preference(22, policy: PreferencePolicy.force),
            );
          }
          noStaleKeys('quadro $i');
          if (switched == null &&
              r.session.generation > g0 &&
              !r.session.hasPendingRequest) {
            switched = i;
          }
        },
      );
      expect(r.session.generation, greaterThan(g0));
      expect(switched, isNotNull, reason: 'a troca saiu durante o arremesso');
      expect(r.session.currentPage!.generation, r.session.generation);
      noStaleKeys('depois da troca');
      expect(r.pages.debugLanes.keys, isNotEmpty);
      for (var i = 0; i < 60; i++) {
        await r.frames(1);
        noStaleKeys('repouso $i');
      }
      expect(r.sliver.visibleStrips, isNotEmpty);
      expect(
        r.sliver.visibleStrips.every((k) => r.pages.snapshotOf(k) != null),
        isTrue,
      );
      await r.close();
    });
  });

  // Task 6.2, Review Focus 2 e 3: um pedido novo no meio do arremesso
  // (o `_report` não roda com o salto pedido) zera as demandas de capítulo
  // e solta o capítulo pedido.
  group('demanda de capítulo no arremesso', () {
    /// Capítulos de 40, 200, 200 e 200 parágrafos, com animação do app (o
    /// ocioso não anda), perto do fim do capítulo 0.
    Future<_LongRig> openBorder(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String body(int i) => [
        for (var p = 0; p < const [40, 200, 200, 200][i]; p++)
          '<p id="p$p">Capítulo $i, parágrafo $p. ${'palavra ' * 30}</p>',
      ].join();
      final book = (await tester.runAsync(
        () => readerBook(chapters: 4, body: body),
      ))!;
      addTearDown(() => tester.runAsync(book.close));
      final controller = workClockController()
        ..layout = const GalleyLayout(mode: ReadingMode.scroll);
      final r = _LongRig._(tester, controller, true, true);
      addTearDown(r.close);
      await tester.pumpWidget(r.widget);
      unawaited(controller.open(book));
      for (var i = 0; i < 800 && controller.value.status is! ReaderReady; i++) {
        await r.frames(1);
      }
      expect(controller.value.status, isA<ReaderReady>());
      var done = false;
      unawaited(
        controller
            .goTo(const DocumentPosition(0, 70, 0))
            .whenComplete(() => done = true),
      );
      for (var i = 0; i < 1000 && !done; i++) {
        await r.frames(1);
      }
      expect(done, isTrue);
      await r.frames(5);
      return r;
    }

    for (final trigger in const ['goTo', 'troca de fonte']) {
      testWidgets('$trigger no arremesso: demandas zeradas e capítulo '
          'solto', (tester) async {
        final r = await openBorder(tester);
        var demanded = false;
        var checked = 0;
        var triggered = false;
        // Enquanto o pedido espera (o salto ou a repaginação), nada pedido
        // nem guardado.
        void check(int i) {
          if (!r.session.hasPendingRequest) return;
          expect(r.scheduler.debugDemands, isEmpty, reason: 'quadro $i');
          expect(r.session.debugDemands, isEmpty, reason: 'quadro $i');
          expect(r.paginator.debugKeptChapters, isEmpty, reason: 'quadro $i');
          checked++;
        }

        await r.fling(
          8000,
          onFrame: (i) {
            if (!triggered) {
              if (r.scheduler.debugDemands.isNotEmpty &&
                  r.paginator.debugKeptChapters.isNotEmpty) {
                demanded = true;
              }
              // No 1º quadro com capítulo pedido (ou no 10º).
              if (!demanded && i < 10) return;
              triggered = true;
              switch (trigger) {
                case 'goTo':
                  unawaited(r.controller.goTo(const DocumentPosition(3, 0, 0)));
                case 'troca de fonte':
                  r.controller.preferences = const ReaderPreferences(
                    fontSize: Preference(22, policy: PreferencePolicy.force),
                  );
              }
              // No quadro da troca (o pedido já está de pé).
              check(i);
              return;
            }
            check(i);
          },
        );
        expect(demanded, isTrue, reason: 'controle: havia capítulo pedido');
        expect(checked, greaterThan(0), reason: 'controle: conferido');
        await r.frames(30);
        await r.close();
      });
    }
  });

  group('esqueleto das linhas (Task 4.2)', () {
    /// As chamadas de desenho do `paint` do sliver (repetido num canvas de
    /// gravação): os retângulos arredondados com a cor e o fundo.
    ({List<(RRect, Color)> rrects, List<Color> rects}) drawn(
      RenderGalleyScrollSliver sliver,
    ) {
      final rrects = <(RRect, Color)>[];
      final rects = <Color>[];
      expect(
        sliver,
        paints..everything((method, args) {
          if (method == #drawRRect) {
            rrects.add((args[0] as RRect, (args[1] as Paint).color));
          } else if (method == #drawRect) {
            rects.add((args[1] as Paint).color);
          }
          return true;
        }),
      );
      return (rrects: rrects, rects: rects);
    }

    /// Quantas linhas de texto das faixas visíveis caem na área de
    /// conteúdo (as que o esqueleto exato desenha).
    int linesOf(_LongRig r) {
      var n = 0;
      for (final k in r.sliver.visibleStrips) {
        final c = r.pages.contentOf(k)!;
        for (final item in c.items) {
          if (item is! TextLinesItem) continue;
          final m = c.paragraphs[item.paragraph];
          for (
            var i = item.firstLine;
            i < item.firstLine + item.lineCount;
            i++
          ) {
            final l = m.lineAt(i);
            final top = item.dy + l.top;
            if (l.width > 0 &&
                top + l.height > c.clip.top + 0.01 &&
                top < c.clip.bottom - 0.01) {
              n++;
            }
          }
        }
      }
      return n;
    }

    /// A cor das barras no tema [theme]: a do texto a 12% sobre o fundo.
    Color barColor(PagePaintContext theme) => Color.alphaBlend(
      Color(theme.fallbackText).withValues(alpha: kSkeletonLineAlpha),
      Color(theme.fallbackBackground),
    );

    // #117: as barras não pedem quadro nem se repintam sozinhas.
    testWidgets('esperando o capítulo: nenhum quadro pedido pelas barras, '
        'nenhuma repintura num quadro alheio', (tester) async {
      final book = (await tester.runAsync(readerBook))!;
      addTearDown(() => tester.runAsync(book.close));
      final hold = Completer<void>();
      final controller = debugGalleyController(
        sourceFactory: (b, p, e) async {
          final s = ProbeChapterSource(
            await InProcessChapterSource.start(
              b,
              preferences: p,
              environment: e,
            ),
          );
          for (var i = 0; i < 3; i++) {
            s.holdChapter[i] = hold;
          }
          return s;
        },
      )..layout = const GalleyLayout(mode: ReadingMode.scroll);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: controller),
        ),
      );
      unawaited(controller.open(book));
      Future<void> frames(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      RenderGalleyScrollSliver sliver() =>
          tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;
      for (
        var i = 0;
        i < 200 && sliver().debugUncoveredPaint != StripPaint.genericSkeleton;
        i++
      ) {
        await frames(1);
      }
      await frames(30);
      expect(sliver().debugUncoveredPaint, StripPaint.genericSkeleton);
      expect(sliver(), paints..rrect());

      var drawn = 0;
      var paintsSeen = 0;
      SchedulerBinding.instance.addPersistentFrameCallback((_) => drawn++);
      debugOnProfilePaint = (o) {
        if (o is RenderGalleyScrollSliver) paintsSeen++;
      };
      try {
        await frames(60);
        expect(drawn, 0, reason: 'parado, nenhum quadro pedido');
        for (var i = 0; i < 30; i++) {
          SchedulerBinding.instance.scheduleFrame();
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(drawn, 30, reason: 'controle: os quadros do app saíram');
        expect(paintsSeen, 0, reason: 'nada mudou: o desenho é o guardado');
        // Controle: o texto chegando repinta.
        hold.complete();
        for (
          var i = 0;
          i < 400 && !sliver().debugStripPaint.values.contains(StripPaint.ink);
          i++
        ) {
          await frames(1);
        }
        expect(paintsSeen, greaterThan(0));
        expect(sliver().debugStripPaint.values, contains(StripPaint.ink));
      } finally {
        debugOnProfilePaint = null;
      }
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('faixa visível sem snapshot: exactSkeleton e os rrects das '
        'linhas', (tester) async {
      final r = await _LongRig.open(tester, holdPaint: true);
      expect(r.sliver.debugStripPaint, isNotEmpty);
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.exactSkeleton),
      );
      // Antes: só o retângulo do fundo.
      expect(
        r.sliver,
        paints
          ..rect()
          ..rrect(),
      );
      final d = drawn(r.sliver);
      expect(d.rects, hasLength(1), reason: 'só o fundo (o livro sem imagem)');
      expect(d.rrects, hasLength(linesOf(r)));
      final bar = barColor(readerEngineOf(r.controller).paintContext);
      for (final (rr, color) in d.rrects) {
        expect(color, isSameColorAs(bar));
        expect(rr.height, inInclusiveRange(4, 40));
      }
      await r.release();
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      await r.close();
    });

    testWidgets('tema escuro: cor do esqueleto vem do tema mostrado', (
      tester,
    ) async {
      final r = await _LongRig.open(tester);
      final before = r.pages.colorGeneration;
      r.controller.preferences = const ReaderPreferences(
        theme: Preference(_dark),
      );
      for (
        var i = 0;
        i < 300 &&
            (r.pages.colorGeneration == before ||
                r.sliver.visibleStrips.any(
                  (k) =>
                      r.pages.snapshotOf(k)?.colorGeneration !=
                      r.pages.colorGeneration,
                ));
        i++
      ) {
        await r.frames(1);
      }
      expect(r.pages.colorGeneration, greaterThan(before));
      await r.holdAndJump();
      expect(
        r.sliver,
        paints
          ..rect(color: const Color(0xFF000000))
          // 12% (0x1F = 31/255) da cor do texto do tema sobre o fundo dele.
          ..rrect(color: const Color(0xFF1F1F1F)),
      );
      await r.close();
    });

    testWidgets('faixa em esqueleto não ganha nó de semântica', (tester) async {
      final semantics = tester.ensureSemantics();
      final r = await _LongRig.open(tester, holdPaint: true);
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.exactSkeleton),
      );
      expect(find.semantics.byLabel(RegExp('parágrafo')), findsNothing);
      // Controle: com snapshot, o nó existe.
      await r.release();
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      expect(find.semantics.byLabel(RegExp('parágrafo')), findsWidgets);
      await r.close();
      semantics.dispose();
    });

    testWidgets('showTextPlaceholders: false → faixa sem snapshot só com o '
        'fundo', (tester) async {
      final r = await _LongRig.open(
        tester,
        holdPaint: true,
        placeholders: false,
      );
      expect(r.sliver.debugStripPaint, isNotEmpty);
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.background),
      );
      expect(r.sliver, isNot(paints..rrect()));
      expect(r.sliver, paints..rect());
      await r.close();
    });

    testWidgets('trocar o interruptor em execução só repinta', (tester) async {
      final r = await _LongRig.open(tester, holdPaint: true);
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.exactSkeleton),
      );
      final g = r.session.generation;
      final lanes = {...r.pages.debugLanes};
      final target = r.scheduler.target;
      final visible = [...r.sliver.visibleStrips];
      final offset = r.position.pixels;
      await r.rebuild(placeholders: false);
      expect(r.session.generation, g);
      expect(r.pages.debugLanes, lanes);
      expect(r.scheduler.target, target);
      expect(r.sliver.visibleStrips, visible);
      expect(r.position.pixels, offset);
      // Controle: a troca chegou à pintura.
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.background),
      );
      await r.rebuild(placeholders: true);
      expect(r.session.generation, g);
      expect(r.pages.debugLanes, lanes);
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(StripPaint.exactSkeleton),
      );
      await r.close();
    });

    testWidgets('troca de tema no arremesso: esqueleto no tema novo, nenhum '
        'quadro misturado', (tester) async {
      final r = await _LongRig.open(tester);
      final engine = readerEngineOf(r.controller);
      final light = engine.paintContext;
      var skeletonFrames = 0;
      var newThemeSkeletons = 0;
      void check(int i) {
        final s = r.sliver;
        final gens = {
          for (final k in s.visibleStrips)
            r.pages.snapshotOf(k)?.colorGeneration,
        }..remove(null);
        expect(gens.length, lessThanOrEqualTo(1), reason: 'quadro $i');
        if (!s.debugStripPaint.values.any(
          (p) =>
              p == StripPaint.exactSkeleton || p == StripPaint.genericSkeleton,
        )) {
          return;
        }
        skeletonFrames++;
        // O tema do quadro: o das faixas com tinta, senão o do dono.
        final theme =
            s.visibleStrips
                .map((k) => r.pages.snapshotOf(k)?.paintContext)
                .nonNulls
                .firstOrNull ??
            engine.paintContext;
        if (theme.fallbackText != light.fallbackText) newThemeSkeletons++;
        final d = drawn(s);
        expect(d.rects.first.toARGB32(), theme.fallbackBackground);
        for (final (_, color) in d.rrects) {
          expect(
            color,
            isSameColorAs(barColor(theme)),
            reason: 'quadro $i: esqueleto no tema do fundo',
          );
        }
      }

      // A montagem segura do quadro 5 ao 25: as faixas que entram na tela
      // ficam em esqueleto, antes e depois da troca (quadro 10).
      await r.fling(
        8000,
        onFrame: (i) {
          if (i == 5) r.pages.debugHoldBuilds = true;
          if (i == 10) {
            r.controller.preferences = const ReaderPreferences(
              theme: Preference(_dark),
            );
          }
          if (i == 25) r.pages.debugHoldBuilds = false;
          check(i);
        },
      );
      for (var i = 0; i < 120; i++) {
        await r.frames(1);
        check(1000 + i);
      }
      expect(skeletonFrames, greaterThan(0), reason: 'controle: esqueleto');
      expect(newThemeSkeletons, greaterThan(0), reason: 'controle: tema novo');
      expect(
        r.sliver.visibleStrips.every(
          (k) =>
              r.pages.snapshotOf(k)?.paintContext?.fallbackText == 0xFFFFFFFF,
        ),
        isTrue,
        reason: 'no fim, tudo com tinta no tema novo',
      );
      await r.close();
    });
  });

  // O capítulo que o worker não consegue entregar é uma faixa da altura da
  // tela com o bloco de aviso.
  group('capítulo indisponível', () {
    const pt = 'Não foi possível abrir este capítulo.';
    const en = 'This chapter could not be opened.';

    RenderGalleyScrollSliver sliver(WidgetTester tester) =>
        tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

    /// O começo do capítulo [spine] na rolagem.
    double startOf(WidgetTester tester, int spine) =>
        sliver(tester).strips!.model.offsetOf(spine);

    Future<EpubBook> tocBook(WidgetTester tester, {int lines = 100}) async =>
        (await tester.runAsync(
          () => readerTocBook(linesPerChapter: lines, css: kRigCss),
        ))!;

    DocumentPosition at(int spine, [int node = 0, int offset = 0]) =>
        DocumentPosition(spine, node, offset, href: readerChapterPath(spine));

    /// Os rótulos dos nós de semântica da vista.
    List<String> labels(WidgetTester tester) {
      final out = <String>[];
      void visit(SemanticsNode n) {
        if (n.label.isNotEmpty) out.add(n.label);
        n.visitChildren((c) {
          visit(c);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(GalleyScrollView)));
      return out;
    }

    testWidgets('1 faixa exata com o bloco, sem esqueleto', (tester) async {
      final h = await _open(
        tester,
        await tocBook(tester),
        at: at(1),
        faults: FaultPlan()..crashOn(1, times: 2),
      );
      final s = sliver(tester);
      final model = s.strips!.model;
      final block = PageKey(1, 0, _gen(h));
      expect(_content(h, block).unavailableSpine, 1);
      expect(model.isExact(1), isTrue);
      expect(model.extentOf(1), _h);
      expect(s.strips!.countOf(1), 1);
      // Controle: os vizinhos têm várias faixas.
      expect(s.strips!.countOf(0), greaterThan(1));
      expect(s.debugStripPaint, {block: StripPaint.ink});
      expect(s.debugUncoveredPaint, isNull);
      // As duas bordas do bloco na tela: tudo com tinta.
      for (final px in [startOf(tester, 1) - 200, startOf(tester, 1) + 200]) {
        await _jump(tester, h, px);
        expect(s.debugStripPaint.length, greaterThan(1), reason: 'em $px');
        expect(s.debugStripPaint[block], StripPaint.ink);
        expect(s.debugStripPaint.values.toSet(), {StripPaint.ink});
        expect(s.debugUncoveredPaint, isNull, reason: 'em $px');
      }
      await _close(tester, h);
    });

    testWidgets('estimativa → bloco acima do topo: nada pula na tela', (
      tester,
    ) async {
      final book = await tocBook(tester);
      final plan = FaultPlan();
      final p0 = await _open(tester, book);
      final p = _paginator(p0);
      final target = p.positionOf(p.index.firstPageOfChapter(2) + 1);
      await _close(tester, p0);

      final h = await _open(
        tester,
        book,
        at: at(2, target.node, target.offset + 5),
        faults: plan,
        urgentOnly: true,
        atReady: (h) {
          // O capítulo 1 ainda não foi pedido: as próximas duas vezes caem.
          expect(_paginator(h).index.pageCountOf(1), 0);
          plan.crashOn(1, times: 2);
        },
      );
      final s = sliver(tester);

      /// O topo, na tela, da linha em que o livro abriu.
      double lineY() {
        final pos = at(2, target.node, target.offset + 5);
        for (final (key, rect) in s.visibleRects) {
          if (key.spine != 2) continue;
          final line = _lineOf(_content(h, key), pos);
          if (line != null) return rect.top + line.top;
        }
        fail('a linha saiu da tela');
      }

      final model = s.strips!.model;
      expect(model.isExact(1), isFalse, reason: 'capítulo 1 estimado');
      expect(model.extentOf(1), greaterThan(2 * _h));
      final y = lineY();
      final before = _position(tester).pixels;
      for (var i = 0; i < 200 && !model.isExact(1); i++) {
        await h.driver.pump();
        await tester.pump();
        expect(lineY(), moreOrLessEquals(y, epsilon: 1e-6), reason: '$i');
      }
      await _frames(tester, h);
      expect(model.extentOf(1), _h);
      expect(_content(h, PageKey(2, 0, _gen(h))).unavailable, isFalse);
      expect(lineY(), moreOrLessEquals(y, epsilon: 1e-6));
      // Controle: a extensão acima mudou e o deslocamento a acompanhou.
      expect(_position(tester).pixels, isNot(moreOrLessEquals(before)));
      expect(h.settles, isEmpty);
      await _close(tester, h);
    });

    testWidgets('rolagem que para no bloco: 1 PositionSettled', (tester) async {
      final h = await _open(
        tester,
        await tocBook(tester),
        faults: FaultPlan()..crashOn(1, times: 2),
      );
      await _jump(tester, h, startOf(tester, 1) + 100);
      await _rest(tester, h);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.gesture);
      expect(h.settles.single.position, at(1));
      expect(h.state.position, at(1));
      await _close(tester, h);
    });

    testWidgets('semântica da faixa: título e mensagem, no idioma do app', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final h = await _open(
        tester,
        await tocBook(tester),
        at: at(1),
        faults: FaultPlan()..crashOn(1, times: 2),
        locale: const Locale('pt', 'BR'),
      );
      expect(labels(tester), ['Capítulo 2. $pt']);
      // Trocar o idioma do app refaz o rótulo.
      await tester.pumpWidget(_host(h, locale: const Locale('en')));
      await tester.pump();
      expect(labels(tester), ['Capítulo 2. $en']);
      // O vizinho segue com o texto dele.
      await _jump(tester, h, startOf(tester, 1) + 200);
      expect(labels(tester), hasLength(2));
      expect(labels(tester).first, 'Capítulo 2. $en');
      expect(labels(tester).last, isNot(contains(en)));
      await _close(tester, h);
      handle.dispose();
    });

    testWidgets('semântica sem Localizations e sem sumário: só a mensagem em '
        'inglês', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await _open(
        tester,
        await _book(tester),
        at: at(1),
        faults: FaultPlan()..crashOn(1, times: 2),
      );
      expect(labels(tester), [en]);
      await _close(tester, h);
      handle.dispose();
    });

    testWidgets('lugar salvo no capítulo: abrir e rolar dentro do bloco o '
        'mantêm; sair e voltar dá o começo', (tester) async {
      final h = await _open(
        tester,
        await tocBook(tester),
        at: at(1, 5, 3),
        faults: FaultPlan()..crashOn(1, times: 2),
      );
      expect(h.state.resumePosition, at(1, 5, 3));
      expect(h.settles, isEmpty);
      final top = startOf(tester, 1);
      for (final dy in [40.0, 300.0, 10.0]) {
        await _jump(tester, h, top + dy);
        await _rest(tester, h);
        expect(h.currentPage!.spine, 1);
        expect(h.state.resumePosition, at(1, 5, 3), reason: 'rolado $dy');
      }
      await _jump(tester, h, startOf(tester, 2) + 100);
      await _rest(tester, h);
      expect(h.state.resumePosition!.spineIndex, 2);
      await _jump(tester, h, startOf(tester, 1) + 100);
      await _rest(tester, h);
      expect(h.state.resumePosition, at(1));
      expect(h.settles.last.position, at(1));
      await _close(tester, h);
    });

    testWidgets('capítulo de várias faixas que cai depois de paginado: a '
        'posição acompanha a rolagem, faixa a faixa', (tester) async {
      final book = (await tester.runAsync(
        () => readerTocBook(chapters: 8, linesPerChapter: 200, css: kRigCss),
      ))!;
      final plan = FaultPlan();
      final h = await _open(tester, book, at: at(7), faults: plan);
      final p = _paginator(h);
      final count = p.index.pageCountOf(1);
      expect(count, greaterThan(3));
      final first = p.index.firstPageOfChapter(1);
      expect(p.pageIfReady(first), isNull, reason: 'fora da memória');
      plan.crashOn(1, times: 2);
      final top = startOf(tester, 1);
      final seen = <DocumentPosition>[];
      for (var l = 0; l < count; l++) {
        await _jump(tester, h, top + l * _h + 20);
        await _rest(tester, h);
        final key = PageKey(1, l, _gen(h));
        expect(h.currentPage, key);
        expect(_content(h, key).unavailableSpine, 1, reason: 'faixa $l');
        final start = p.positionOf(first + l);
        expect(
          h.state.resumePosition,
          at(1, start.node, start.offset),
          reason: 'faixa $l',
        );
        seen.add(h.state.resumePosition!);
      }
      // Controle: são posições diferentes; e a de volta também acompanha.
      expect(seen.toSet(), hasLength(count));
      await _jump(tester, h, top + _h + 20);
      await _rest(tester, h);
      expect(h.state.resumePosition, seen[1]);
      await _close(tester, h);
    });

    testWidgets('goTo para um lugar do capítulo que caiu depois de paginado: '
        'a posição e o repouso são o alvo', (tester) async {
      final book = (await tester.runAsync(
        () => readerTocBook(chapters: 8, linesPerChapter: 200, css: kRigCss),
      ))!;
      final plan = FaultPlan();
      final h = await _open(tester, book, at: at(7), faults: plan);
      plan.crashOn(1, times: 2);
      await h.run(() => h.controller.goTo(at(1, 5, 3)));
      await _rest(tester, h);
      final block = PageKey(1, 0, _gen(h));
      expect(_content(h, block).unavailableSpine, 1);
      expect(h.currentPage, block);
      expect(h.state.resumePosition, at(1, 5, 3));
      expect(h.settles.map((e) => e.position), [at(1, 5, 3)]);
      // A faixa de cima, a menos de 1e-9 px da tela, não está na vista (nem
      // na semântica dela).
      expect(sliver(tester).visibleStrips, [block]);
      await _close(tester, h);
    });

    testWidgets('goTo para um lugar do capítulo que caiu depois de paginado: '
        'com alinhamento, o aviso no topo', (tester) async {
      final book = (await tester.runAsync(
        () => readerTocBook(chapters: 8, linesPerChapter: 200, css: kRigCss),
      ))!;
      final plan = FaultPlan();
      final h = await _open(tester, book, at: at(7), faults: plan);
      plan.crashOn(1, times: 2);
      await h.run(() => h.controller.goTo(at(1, 5, 3), alignment: 0.5));
      await _rest(tester, h);
      final block = PageKey(1, 0, _gen(h));
      expect(_content(h, block).unavailableSpine, 1);
      expect(h.currentPage, block);
      expect(h.state.resumePosition, at(1, 5, 3));
      expect(h.settles.map((e) => e.position), [at(1, 5, 3)]);
      // A faixa de cima, a menos de 1e-9 px da tela, não está na vista (nem
      // na semântica dela).
      expect(sliver(tester).visibleStrips, [block]);
      await _close(tester, h);
    });
  });

  // O topo da tela cai na área estimada de um capítulo que acaba mais baixo
  // que o deslocamento ali dentro: a leitura fica nesse capítulo, não no
  // seguinte.
  group('capítulo do topo menor que a estimativa', () {
    for (final notice in const [false, true]) {
      testWidgets(notice ? 'vira aviso' : 'capítulo normal', (tester) async {
        final plan = FaultPlan();
        final book = await _book(tester, chapters: 8);
        final h = await _open(tester, book, urgentOnly: true, faults: plan);
        final model = tester.allRenderObjects
            .whereType<RenderGalleyScrollSliver>()
            .single
            .strips!
            .model;
        expect(model.isExact(4), isFalse, reason: 'capítulo 4 estimado');
        final estimate = model.extentOf(4);
        const into = 2300.0;
        expect(estimate, greaterThan(into));
        // Só agora: a estimativa do 4 já chegou, e o pedido dele vai cair.
        if (notice) plan.crashOn(4, times: 2);
        _position(tester).jumpTo(model.offsetOf(4) + into);
        await tester.pump();
        expect(model.locate(_position(tester).pixels), (spine: 4, y: into));
        final next = DocumentPosition(5, 0, 0, href: readerChapterPath(5));

        await _rest(tester, h);
        expect(model.isExact(4), isTrue);
        // Controle: a altura real não chega aonde o topo estava.
        expect(model.extentOf(4), lessThan(into));
        if (notice) expect(model.extentOf(4), _h);
        expect(model.locate(_position(tester).pixels).spine, 4);
        expect(h.state.position?.spineIndex, 4);
        // #39: com o capítulo menor que a estimativa, a consulta segue a
        // conta do estado, e o capítulo seguinte continua depois dele.
        final progress = h.controller.progressOf(h.state.position!);
        expect(progress, h.state.progress);
        expect(h.controller.progressOf(next), greaterThan(progress!));
        expect(h.controller.chapterOf(h.state.position!)!.spineIndex, 4);
        // O capítulo está na tela, com conteúdo.
        expect(
          _geometry(h).keys.where((k) => k.spine == 4),
          isNotEmpty,
          reason: '${_geometry(h)}',
        );
        await _close(tester, h);
      });
    }

    /// O modelo da rolagem na tela.
    ScrollExtentModel modelOf(WidgetTester tester) => tester.allRenderObjects
        .whereType<RenderGalleyScrollSliver>()
        .single
        .strips!
        .model;

    /// Abre 8 capítulos e põe o topo visível [into] px dentro do [spine],
    /// ainda estimado (com [notice], ele vira aviso); devolve o leitor e a
    /// geometria de antes da mudança.
    Future<(ControllerHarness, {double start, double extent})> inside(
      WidgetTester tester, {
      required int spine,
      required double into,
      double bar = 0,
      String Function(int spine)? body,
      bool notice = false,
    }) async {
      final plan = FaultPlan();
      final h = await _open(
        tester,
        await _book(tester, chapters: 8, body: body),
        urgentOnly: true,
        padding: EdgeInsets.only(top: bar),
        faults: plan,
      );
      final model = modelOf(tester);
      expect(model.isExact(spine), isFalse, reason: 'controle: estimado');
      // Só agora: a estimativa dele já chegou, e o pedido dele vai cair.
      if (notice) plan.crashOn(spine, times: 2);
      _position(tester).jumpTo(model.offsetOf(spine) + into - bar);
      await tester.pump();
      return (h, start: model.offsetOf(spine), extent: model.extentOf(spine));
    }

    /// Fatias, sem quadro, até o [spine] ficar exato.
    Future<void> settleChapter(
      WidgetTester tester,
      ControllerHarness h,
      int spine,
    ) async {
      final model = modelOf(tester);
      for (var i = 0; i < 400 && !model.isExact(spine); i++) {
        await h.driver.pump();
      }
      expect(model.isExact(spine), isTrue);
    }

    // Um quadro só leva o gesto e a altura nova: uma correção, na proporção
    // do lugar aonde o dedo levou, e nada nos quadros seguintes.
    testWidgets('arrasto no mesmo quadro: uma correção só', (tester) async {
      final (h, :start, :extent) = await inside(tester, spine: 4, into: 2300);
      final model = modelOf(tester);
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await settleChapter(tester, h, 4);
      await gesture.moveBy(const Offset(0, -30));
      final dragged = _position(tester).pixels;
      final y = dragged - start;
      expect(y, greaterThan(model.extentOf(4)), reason: 'controle: fora dele');
      await tester.pump();
      final landed = _position(tester).pixels;
      expect(
        landed,
        moreOrLessEquals(
          model.offsetOf(4) + y * model.extentOf(4) / extent,
          epsilon: 0.01,
        ),
      );
      await tester.pump();
      expect(_position(tester).pixels, landed, reason: 'quadro seguinte');
      // O dedo segue valendo px por px a partir daí.
      await gesture.moveBy(const Offset(0, 25));
      await tester.pump();
      expect(_position(tester).pixels, moreOrLessEquals(landed - 25));
      await gesture.up();
      await _rest(tester, h);
      expect(h.state.position?.spineIndex, 4);
      await _close(tester, h);
    });

    /// O topo não passa do fim da rolagem: nenhum vazio embaixo.
    void expectNoVoid(WidgetTester tester, String reason) {
      final p = _position(tester);
      expect(
        p.pixels,
        lessThanOrEqualTo(p.maxScrollExtent + 0.01),
        reason: reason,
      );
    }

    // A proporção cairia além do fim. Mudado o deslocamento, a física não
    // prende mais ao fim: sem a correção parar nele, a tela mostraria um
    // vazio até a volta animada.
    for (final (name, bar, finger) in const [
      ('parado', 0.0, false),
      ('parado, com a barra de status', 38.095, false),
      ('dedo na tela', 0.0, true),
    ]) {
      testWidgets('último capítulo, $name: no fim já no 1º quadro', (
        tester,
      ) async {
        final (h, :start, :extent) = await inside(
          tester,
          spine: 7,
          into: 1500,
          bar: bar,
          notice: true,
        );
        final model = modelOf(tester);
        expect(start + extent, model.totalExtent);
        expect(extent, greaterThan(1500 + _h), reason: 'controle');
        TestGesture? gesture;
        if (finger) {
          gesture = await tester.startGesture(const Offset(200, 300));
          await gesture.moveBy(const Offset(0, -40));
          await tester.pump();
        }
        await settleChapter(tester, h, 7);
        expect(model.extentOf(7), _h, reason: 'controle: virou aviso');
        await tester.pump();
        final position = _position(tester);
        expect(
          position.pixels,
          moreOrLessEquals(position.maxScrollExtent, epsilon: 0.01),
        );
        final landed = position.pixels;
        await tester.pump(const Duration(milliseconds: 16));
        expect(position.pixels, landed, reason: 'quadro seguinte');
        if (gesture != null) {
          // O dedo segue valendo px por px.
          await gesture.moveBy(const Offset(0, 10));
          await tester.pump();
          expect(position.pixels, moreOrLessEquals(landed - 10));
          await gesture.up();
        }
        await _rest(tester, h);
        expectNoVoid(tester, 'em repouso');
        expect(model.locate(position.pixels + bar).spine, 7);
        expect(h.state.position?.spineIndex, 7);
        await _close(tester, h);
      });
    }

    testWidgets('capítulo do meio perto do fim do livro: nenhum quadro passa '
        'do fim', (tester) async {
      final (h, :start, :extent) = await inside(
        tester,
        spine: 6,
        into: 2000,
        body: (i) => i == 7 ? '<p>Oi.</p>' : '<p>${wordsForLines(100)}</p>',
        notice: true,
      );
      final model = modelOf(tester);
      expect(start, greaterThan(0));
      expect(extent, greaterThan(2000));
      for (var i = 0; i < 400 && !(model.isExact(6) && model.isExact(7)); i++) {
        await h.driver.pump();
        await tester.pump();
        expectNoVoid(tester, 'fatia $i');
      }
      expect(model.extentOf(6), _h, reason: 'controle: virou aviso');
      // Controle: a proporção pura passaria do fim.
      expect(
        model.offsetOf(6) + 2000 * _h / extent,
        greaterThan(_position(tester).maxScrollExtent),
      );
      await _rest(tester, h);
      expectNoVoid(tester, 'em repouso');
      expect(h.state.position?.spineIndex, 6);
      await _close(tester, h);
    });

    testWidgets('livro que acaba menor que a tela: no começo', (tester) async {
      final (h, :start, :extent) = await inside(tester, spine: 7, into: 1500);
      expect(start + extent, greaterThan(_h));
      final model = modelOf(tester);
      // Tudo posto: o quadro abaixo só vê as alturas trocadas aqui.
      await _rest(tester, h);
      expect(_position(tester).pixels, greaterThan(_h), reason: 'controle');
      for (var c = 0; c < model.chapterCount; c++) {
        model.setExact(c, 40);
      }
      // Antes do quadro: o relatório dele repõe as alturas do paginador.
      expect(model.totalExtent, 320, reason: 'controle');
      tester.allRenderObjects
          .whereType<RenderGalleyScrollSliver>()
          .single
          .markNeedsLayout();
      await tester.pump();
      expect(_position(tester).maxScrollExtent, 0);
      expect(_position(tester).pixels, 0);
      await _close(tester, h);
    });

    // No iOS o fim do livro estica com o dedo e volta por uma mola. Um
    // capítulo acima que muda de altura leva o conteúdo junto, e o esticado
    // fica como estava.
    group('fim do livro esticado (iOS), capítulo acima muda de altura', () {
      final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

      /// Quanto o deslocamento passa do fim.
      double over(WidgetTester tester) =>
          _position(tester).pixels - _position(tester).maxScrollExtent;

      /// Abre no fim do livro, tudo posto, e estica com o dedo.
      Future<(ControllerHarness, TestGesture)> stretch(
        WidgetTester tester,
      ) async {
        final h = await _open(tester, await _book(tester, chapters: 8));
        await _jump(tester, h, _position(tester).maxScrollExtent);
        await _rest(tester, h);
        expect(over(tester), moreOrLessEquals(0, epsilon: 0.01));
        final gesture = await tester.startGesture(const Offset(200, 400));
        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(const Offset(0, -40));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(over(tester), greaterThan(40), reason: 'controle: esticado');
        return (h, gesture);
      }

      /// Soma [by] à altura dos capítulos 1 e 2, até o quadro seguinte (o
      /// relatório dele repõe as do paginador, a mudança contrária).
      void change(WidgetTester tester, double by) {
        final model = modelOf(tester);
        for (final c in [1, 2]) {
          model.setExact(c, model.extentOf(c) + by);
        }
        tester.allRenderObjects
            .whereType<RenderGalleyScrollSliver>()
            .single
            .markNeedsLayout();
      }

      for (final (name, by) in const [('encolhe', -300.0), ('cresce', 300.0)]) {
        testWidgets('$name, dedo na tela: o esticado é o mesmo', (
          tester,
        ) async {
          final (h, gesture) = await stretch(tester);
          final before = over(tester);
          final end = _position(tester).maxScrollExtent;
          change(tester, by);
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            _position(tester).maxScrollExtent,
            moreOrLessEquals(end + 2 * by, epsilon: 0.01),
            reason: 'controle: o fim mudou',
          );
          expect(over(tester), moreOrLessEquals(before, epsilon: 0.01));
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(over(tester), moreOrLessEquals(before, epsilon: 0.01));
          }
          await gesture.up();
          await tester.pumpAndSettle();
          expect(over(tester), moreOrLessEquals(0, epsilon: 0.01));
          await _close(tester, h);
        }, variant: ios);

        testWidgets('$name, na volta da mola: ela segue até o fim, sem passar '
            'para dentro', (tester) async {
          final (h, gesture) = await stretch(tester);
          // Parado antes de soltar: só a mola move.
          await tester.pump(const Duration(milliseconds: 200));
          await gesture.up();
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          var last = over(tester);
          expect(last, greaterThan(20), reason: 'controle: ainda esticado');
          change(tester, by);
          await tester.pump(const Duration(milliseconds: 16));
          expect(over(tester), greaterThan(last / 2), reason: 'no quadro');
          for (var i = 0; i < 120; i++) {
            expect(over(tester), lessThanOrEqualTo(last + 0.01), reason: '$i');
            expect(over(tester), greaterThan(-0.5), reason: '$i');
            last = over(tester);
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(over(tester), moreOrLessEquals(0, epsilon: 0.5));
          await _close(tester, h);
        }, variant: ios);
      }
    });

    // O fim guardado do quadro anterior é o da tela baixa: ele não pode
    // passar por esticado, nem na tela nova nem depois da repaginação.
    for (final (from, to) in const [(300.0, 600.0), (600.0, 300.0)]) {
      testWidgets('altura da tela ${from.round()} → ${to.round()} no quadro em '
          'que um capítulo acima encolhe: sem vazio no fim', (tester) async {
        final book = await _book(tester, chapters: 8);
        final h = await _open(tester, book, size: Size(_w, from));
        await _jump(tester, h, _position(tester).maxScrollExtent);
        await _rest(tester, h);
        final model = modelOf(tester);
        final generation = _gen(h);
        final end = _position(tester).maxScrollExtent;
        expect(_position(tester).pixels, moreOrLessEquals(end, epsilon: 0.01));
        model.setExact(1, model.extentOf(1) - 300);
        await tester.pumpWidget(_host(h, size: Size(_w, to)));
        expect(
          _position(tester).maxScrollExtent,
          moreOrLessEquals(end - 300 + from - to, epsilon: 0.01),
          reason: 'controle: ainda as faixas antigas, na tela nova',
        );
        expectNoVoid(tester, 'no quadro da troca');
        h.controller.engineAttach(_w, to);
        for (var i = 0; i < 400 && _gen(h) == generation; i++) {
          await h.driver.pump();
          await tester.pump(const Duration(milliseconds: 16));
          expectNoVoid(tester, 'quadro $i');
        }
        expect(_gen(h), isNot(generation), reason: 'controle: repaginou');
        await _rest(tester, h);
        expectNoVoid(tester, 'em repouso');
        await _close(tester, h);
      });
    }

    testWidgets('com a barra de status: a proporção é a da linha abaixo '
        'dela', (tester) async {
      const bar = 38.095;
      final (h, :start, :extent) = await inside(
        tester,
        spine: 4,
        into: 2300,
        bar: bar,
      );
      final model = modelOf(tester);
      await _rest(tester, h);
      expect(start, greaterThan(0));
      expect(
        _position(tester).pixels + bar - model.offsetOf(4),
        moreOrLessEquals(2300 * model.extentOf(4) / extent, epsilon: 0.01),
      );
      expect(h.state.position?.spineIndex, 4);
      await _close(tester, h);
    });

    testWidgets('capítulo do topo que cresce: o topo não se move nele', (
      tester,
    ) async {
      final (h, :start, :extent) = await inside(
        tester,
        spine: 4,
        into: 300,
        body: (i) => i == 4
            ? '<p style="margin-top: 90px">Oi.</p>' * 60
            : '<p>${wordsForLines(60)}</p>',
      );
      final model = modelOf(tester);
      await _rest(tester, h);
      expect(start, greaterThan(0));
      expect(model.extentOf(4), greaterThan(extent), reason: 'controle');
      expect(
        _position(tester).pixels - model.offsetOf(4),
        moreOrLessEquals(300, epsilon: 0.01),
      );
      await _close(tester, h);
    });

    // O salto pousa pela linha pedida, não pela proporção.
    testWidgets('goTo para o capítulo que encolhe: a linha pedida', (
      tester,
    ) async {
      final p0 = await _open(tester, await _book(tester, chapters: 8));
      final p = _paginator(p0);
      final page = p.positionOf(p.index.firstPageOfChapter(4) + 1);
      await _close(tester, p0);

      final (h, :start, :extent) = await inside(tester, spine: 4, into: 2300);
      final to = DocumentPosition(
        4,
        page.node,
        page.offset + 5,
        href: readerChapterPath(4),
      );
      var done = false;
      final f = h.controller.goTo(to).whenComplete(() => done = true);
      await _landRequest(tester, h, () => done);
      await f;
      final model = modelOf(tester);
      expect(start, greaterThan(0));
      expect(model.extentOf(4), lessThan(extent), reason: 'controle');
      expect(h.state.resumePosition, to);
      _expectTopLine(
        h,
        to,
        _position(tester).pixels,
        spine: 4,
        chapterTop: model.offsetOf(4),
      );
      await _close(tester, h);
    });
  });

  // O salto põe o topo da faixa no topo da área descoberta, mas a conta em
  // ponto flutuante pode parar uma fração ínfima antes dele.
  group('salto ao começo do capítulo: arredondamento da borda', () {
    RenderGalleyScrollSliver sliver(WidgetTester tester) =>
        tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

    DocumentPosition at(int spine) =>
        DocumentPosition(spine, 0, 0, href: readerChapterPath(spine));

    testWidgets('abrir no começo de um capítulo, com recuo: a posição fica '
        'nele', (tester) async {
      final book = await _book(tester, chapters: 8);
      for (final bar in [0.0, 20.0, 24.3, 38.095, 47.6]) {
        final h = await _open(
          tester,
          book,
          at: at(5),
          padding: EdgeInsets.only(top: bar),
        );
        expect(h.state.resumePosition, at(5), reason: 'recuo $bar');
        expect(h.currentPage, PageKey(5, 0, _gen(h)), reason: 'recuo $bar');
        expect(h.settles, isEmpty, reason: 'recuo $bar');
        await _close(tester, h);
      }
    });

    testWidgets('rolar de verdade até a faixa anterior muda a posição', (
      tester,
    ) async {
      final book = await _book(tester, chapters: 8);
      for (final bar in [0.0, 38.095]) {
        final h = await _open(
          tester,
          book,
          at: at(5),
          padding: EdgeInsets.only(top: bar),
        );
        final start = sliver(tester).strips!.model.offsetOf(5) - bar;
        for (final back in [0.5, 1.0, 40.0]) {
          await _jump(tester, h, start - back);
          await _rest(tester, h);
          final reason = 'recuo $bar, $back px acima';
          expect(h.currentPage!.spine, 4, reason: reason);
          expect(h.state.resumePosition!.spineIndex, 4, reason: reason);
          expect(h.settles.last.position.spineIndex, 4, reason: reason);
        }
        await _jump(tester, h, start);
        await _rest(tester, h);
        expect(h.currentPage!.spine, 5);
        expect(h.state.resumePosition!.spineIndex, 5);
        await _close(tester, h);
      }
    });

    testWidgets('capítulo de cima ainda estimado fica exato: o do topo não '
        'pula', (tester) async {
      // Alturas com fração antes do capítulo 3; o 2 é longo: as fatias
      // urgentes não o terminam antes do salto.
      final book = await _book(
        tester,
        chapters: 4,
        body: (i) => i == 2
            ? '<p>${wordsForLines(4000)}</p>'
            : '<p>${wordsForLines(50)}</p>'
                  '<p style="margin-top: 7.3px">${wordsForLines(50)}</p>',
      );

      /// Salta ao capítulo 3 com o recuo [bar]; devolve onde ele começava na
      /// rolagem no pouso, com o 2 ainda estimado.
      Future<double> land(double bar) async {
        final h = await _open(
          tester,
          book,
          urgentOnly: true,
          padding: EdgeInsets.only(top: bar),
        );
        final index = _paginator(h).index;
        var done = false;
        final f = h.controller.goTo(at(3)).whenComplete(() => done = true);
        final key = PageKey(3, 0, _gen(h));
        for (var i = 0; i < 400 && !(done && _geometry(h)[key] != null); i++) {
          await tester.pump();
          await h.driver.urgentUpTo(1);
        }
        await f;
        await tester.pump();
        expect(index.isComplete(2), isFalse, reason: 'capítulo 2 estimado');
        final start = sliver(tester).strips!.model.offsetOf(3);
        expect(_geometry(h)[key]!.top, closeTo(bar, 0.5));

        await _frames(tester, h);
        expect(index.isComplete(2), isTrue);
        // Controle: a altura acima mudou.
        expect(
          (sliver(tester).strips!.model.offsetOf(3) - start).abs(),
          greaterThan(1),
        );
        expect(_geometry(h)[key]?.top, closeTo(bar, 0.5), reason: '$bar');
        expect(h.state.resumePosition, at(3), reason: 'recuo $bar');
        await _close(tester, h);
        return start;
      }

      final start = await land(24);
      // Os recuos em que a conta para antes do começo do capítulo.
      final short = [
        for (var bar = 20.0; bar < 80; bar += 0.137)
          if ((start - bar) + bar < start) bar,
      ];
      expect(short, isNotEmpty, reason: 'controle: há arredondamento');
      await land(short.first);
    });
  });
}
