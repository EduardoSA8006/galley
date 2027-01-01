// Frase falada (SP7b, Task 10): `GalleyController.showSpoken` desenha a
// faixa na camada de marcas (sem regravar a página) e, com `follow`, vira
// a página ou rola quando o **início** da faixa sai da vista
// (`PageChanged` com origem `speech`); `clearSpoken` apaga. Sem estado de
// "seguir": uma virada manual não é desfeita até a próxima `showSpoken`
// fora da vista.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../../../support/worker_faults.dart';

const double _w = 448;
const double _h = 624;

/// O leitor numa árvore de widgets, com a harness.
Future<ControllerHarness> _openView(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
  ReaderPreferences preferences = ReaderPreferences.none,
  double width = _w,
  TextMeasurer? measurer,
}) async {
  tester.view
    ..physicalSize = Size(width, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(
    layout: layout,
    preferences: preferences,
    measurer: measurer,
  )..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: _h,
          child: GalleyReader(controller: h.controller),
        ),
      ),
    ),
  );
  await h.openReady(book, width: width);
  await _settle(tester, h);
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

Future<void> _settle(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

/// Espera [f] com fatias (o relógio do `testWidgets` é falso).
Future<T> _wait<T>(ControllerHarness h, Future<T> f) async {
  var done = false;
  late T value;
  Object? error;
  unawaited(
    f.then(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e) {
        error = e;
        done = true;
      },
    ),
  );
  await h.until(() => done);
  if (error != null) throw error!;
  return value;
}

/// `showSpoken` até completar, e a tela assentada.
Future<void> _speak(
  WidgetTester tester,
  ControllerHarness h,
  DocumentPosition start,
  DocumentPosition end, {
  bool follow = true,
}) async {
  await _wait(h, h.controller.showSpoken(start, end, follow: follow));
  await _settle(tester, h);
}

/// O início da página global [n] (índice do paginador).
DocumentPosition _pageStart(ControllerHarness h, int n) =>
    readerPaginatorOf(h.controller)!.positionOf(n);

/// [p] andado [n] unidades no mesmo nó.
DocumentPosition _plus(DocumentPosition p, int n) =>
    DocumentPosition(p.spineIndex, p.node, p.offset + n);

/// As frases de [h] a partir de [from], até [count] (ou o fim).
Future<List<Sentence>> _sentences(
  ControllerHarness h,
  DocumentPosition from, {
  int count = 1 << 20,
}) async {
  final reader = await _wait(h, h.controller.sentencesFrom(from));
  final out = <Sentence>[];
  while (out.length < count) {
    final s = await _wait(h, reader.next());
    if (s == null) break;
    out.add(s);
  }
  await _wait(h, reader.dispose());
  return out;
}

List<PageChanged> _speech(ControllerHarness h) => [
  for (final e in h.pageChanges)
    if (e.origin == PageChangeOrigin.speech) e,
];

/// Os tipos de `ReaderInteraction` emitidos até agora.
List<InteractionKind> _kinds(ControllerHarness h) => [
  for (final e in h.events)
    if (e is ReaderInteraction) e.kind,
];

Future<EpubBook> _book(WidgetTester tester, {String spineAttrs = ''}) async =>
    (await tester.runAsync(
      () => readerBook(css: kRigCss, spineAttrs: spineAttrs),
    ))!;

/// Um `Canvas` que só anota os retângulos pintados e as cores.
final class _RectCanvas implements ui.Canvas {
  final List<(ui.Rect, int)> rects = [];

  @override
  void drawRect(ui.Rect rect, ui.Paint paint) =>
      rects.add((rect, paint.color.toARGB32()));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('paginada', () {
    testWidgets('faixa na página 1: nenhum PageChanged; marks.spoken é a '
        'faixa; sem regravar', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      final end = _plus(start, 8);
      final before = h.pageChanges.length;
      final kinds = _kinds(h).length;
      final records = h.engine.pictures!.recordCount;
      await _speak(tester, h, start, end);
      expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
      expect(h.pageChanges.length, before);
      expect(h.state.page, 1);
      expect(h.engine.session!.marks.spoken, (start: start, end: end));
      expect(h.engine.pictures!.recordCount, records, reason: 'só a camada');
      await _close(tester, h);
    });

    testWidgets('faixa que começa na página 2: vira, um PageChanged(speech)', (
      tester,
    ) async {
      final h = await _openView(tester, await _book(tester));
      final start = _pageStart(h, 1);
      final before = h.pageChanges.length;
      await _speak(tester, h, start, _plus(start, 8));
      expect(h.state.page, 2);
      expect(h.pageChanges.length, before + 1);
      expect(h.pageChanges.last.origin, PageChangeOrigin.speech);
      await _close(tester, h);
    });

    testWidgets('faixa na página 2: ReaderInteraction(speech) antes de '
        'PageChanged(speech)', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = _pageStart(h, 1);
      final before = h.events.length;
      await _speak(tester, h, start, _plus(start, 8));
      final seq = [
        for (final e in h.events.skip(before))
          if (e is ReaderInteraction || e is PageChanged) e,
      ];
      expect(seq, hasLength(2));
      expect(seq[0], isA<ReaderInteraction>());
      expect((seq[0] as ReaderInteraction).kind, InteractionKind.speech);
      expect(seq[1], isA<PageChanged>());
      expect((seq[1] as PageChanged).origin, PageChangeOrigin.speech);
      await _close(tester, h);
    });

    testWidgets('showSpoken(follow: true) que vira: ReaderInteraction(speech), '
        'PageChanged(speech), PositionSettled(speech), nessa ordem', (
      tester,
    ) async {
      final h = await _openView(tester, await _book(tester));
      final start = _pageStart(h, 1);
      final before = h.events.length;
      await _speak(tester, h, start, _plus(start, 8));
      await h.settle();
      expect(h.state.page, 2);
      final seq = [
        for (final e in h.events.skip(before))
          if (e is ReaderInteraction ||
              e is PageChanged ||
              e is PositionSettled)
            e,
      ];
      expect(seq, hasLength(3));
      expect((seq[0] as ReaderInteraction).kind, InteractionKind.speech);
      expect((seq[1] as PageChanged).origin, PageChangeOrigin.speech);
      final settled = seq[2] as PositionSettled;
      expect(settled.origin, PageChangeOrigin.speech);
      expect(settled.position, h.state.resumePosition);
      expect(settled.progress, h.state.progress);
      await _close(tester, h);
    });

    testWidgets('showSpoken sem virar: 0 PositionSettled', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      await _speak(tester, h, start, _plus(start, 8));
      await h.settle();
      expect(h.state.page, 1);
      expect(h.settles, isEmpty);
      // Controle positivo: a frase da página seguinte vira e emite.
      final next = _pageStart(h, 1);
      await _speak(tester, h, next, _plus(next, 8));
      await h.settle();
      expect(h.state.page, 2);
      expect(h.settles, hasLength(1));
      expect(h.settles.single.origin, PageChangeOrigin.speech);
      await _close(tester, h);
    });

    testWidgets('follow: false: desenha e fica na página 1', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = _pageStart(h, 1);
      final end = _plus(start, 8);
      final before = h.pageChanges.length;
      final kinds = _kinds(h).length;
      await _speak(tester, h, start, end, follow: false);
      expect(h.state.page, 1);
      expect(h.pageChanges.length, before);
      expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
      expect(h.engine.session!.marks.spoken, (start: start, end: end));
      await _close(tester, h);
    });

    testWidgets('três chamadas follow: false: três ReaderInteraction(speech), '
        'nenhum PageChanged', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = _pageStart(h, 1);
      final before = h.pageChanges.length;
      final kinds = _kinds(h).length;
      for (var i = 0; i < 3; i++) {
        await _speak(
          tester,
          h,
          _plus(start, i),
          _plus(start, i + 4),
          follow: false,
        );
      }
      expect(_kinds(h).skip(kinds), [
        InteractionKind.speech,
        InteractionKind.speech,
        InteractionKind.speech,
      ]);
      expect(h.pageChanges.length, before);
      await _close(tester, h);
    });

    testWidgets('fim em outro capítulo: cortado no fim do capítulo do '
        'início', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      await _speak(tester, h, start, const DocumentPosition(1, 3, 4));
      expect(h.engine.session!.marks.spoken, (
        start: start,
        end: const DocumentPosition(0, 1 << 30, 0),
      ));
      await _close(tester, h);
    });

    testWidgets('end num capítulo anterior: marks.spoken fica como veio e '
        'nada é desenhado', (tester) async {
      final h = await _openView(tester, await _book(tester));
      await _wait(h, h.controller.goToSpine(1));
      await _settle(tester, h);
      expect(h.state.chapter!.spineIndex, 1);
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      expect(start.spineIndex, 1);
      const end = DocumentPosition(0, 0, 0);
      final kinds = _kinds(h).length;
      await _speak(tester, h, start, end);
      final session = h.engine.session!;
      final marks = session.marks;
      expect(marks.spoken, (start: start, end: end));
      expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
      final vp = session.visiblePages.single;
      final content = h.engine.pages!.snapshotOf(vp.key)!.content;
      final canvas = _RectCanvas();
      marks.paint(canvas, content, vp.start, vp.end, below: true);
      expect(canvas.rects.where((x) => x.$2 == marks.spokenColor), isEmpty);
      await _close(tester, h);
    });

    testWidgets('start > end no mesmo capítulo: nada desenhado', (
      tester,
    ) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      await _speak(tester, h, _plus(start, 8), start);
      final session = h.engine.session!;
      final marks = session.marks;
      final vp = session.visiblePages.single;
      final content = h.engine.pages!.snapshotOf(vp.key)!.content;
      final canvas = _RectCanvas();
      marks.paint(canvas, content, vp.start, vp.end, below: true);
      expect(canvas.rects.where((x) => x.$2 == marks.spokenColor), isEmpty);
      await _close(tester, h);
    });

    testWidgets('virada manual não é desfeita; a próxima showSpoken fora da '
        'vista volta', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      final end = _plus(start, 8);
      await _speak(tester, h, start, end);
      await _wait(h, h.controller.next());
      await _settle(tester, h);
      expect(h.state.page, 2);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.pump();
      }
      expect(h.state.page, 2);
      final before = h.pageChanges.length;
      await _speak(tester, h, start, end);
      expect(h.state.page, 1);
      expect(h.pageChanges.length, before + 1);
      expect(h.pageChanges.last.origin, PageChangeOrigin.speech);
      await _close(tester, h);
    });

    testWidgets('restyle: depois de fontSize 24, a posição que passou para a '
        'página seguinte é a mostrada', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final next = _pageStart(h, 1);
      // Perto do fim da página 1.
      final p = _plus(next, -12);
      expect(readerPaginatorOf(h.controller)!.pageOf(p), 0);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(24, policy: PreferencePolicy.force),
      );
      await _settle(tester, h);
      expect(h.state.page, 1);
      expect(readerPaginatorOf(h.controller)!.pageOf(p), greaterThan(0));
      expect(h.engine.session!.isInView(p), isFalse);
      final before = h.pageChanges.length;
      await _speak(tester, h, p, _plus(p, 4));
      expect(h.showing(p), isTrue);
      expect(h.state.page, greaterThan(1));
      expect(h.pageChanges.length, before + 1);
      expect(h.pageChanges.last.origin, PageChangeOrigin.speech);
      await _close(tester, h);
    });

    testWidgets('palavra: showSpoken(positionAt(0), positionAt(5)) desenha '
        'só as caixas da palavra', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final s = (await _sentences(
        h,
        h.controller.positionAt(const Offset(_w / 2, _h / 2))!,
        count: 1,
      )).single;
      final a = s.positionAt(0);
      final b = s.positionAt(5);
      await _speak(tester, h, a, b);
      final session = h.engine.session!;
      final marks = session.marks;
      final vp = session.visiblePages.single;
      final content = h.engine.pages!.snapshotOf(vp.key)!.content;
      final canvas = _RectCanvas();
      marks.paint(canvas, content, vp.start, vp.end, below: true);
      final drawn = [
        for (final (r, c) in canvas.rects)
          if (c == marks.spokenColor) r.shift(vp.rect.topLeft),
      ];
      final expected = h.controller.rectsFor(a, b);
      expect(expected, isNotEmpty);
      expect(drawn, expected);
      final whole = h.controller.rectsFor(s.start, s.end);
      double width(List<Rect> rs) => rs.fold(0, (w, r) => w + r.width);
      expect(width(drawn), lessThan(width(whole)));
      // Nada desenhado por cima do texto.
      final above = _RectCanvas();
      marks.paint(above, content, vp.start, vp.end, below: false);
      expect(above.rects.where((x) => x.$2 == marks.spokenColor), isEmpty);
      await _close(tester, h);
    });

    testWidgets('clearSpoken: marks.spoken nulo, sem regravar', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      await _speak(tester, h, start, _plus(start, 8));
      final records = h.engine.pictures!.recordCount;
      final marks = h.engine.session!.marks;
      var repaints = 0;
      marks.addListener(() => repaints++);
      h.controller.clearSpoken();
      await _settle(tester, h);
      expect(marks.spoken, isNull);
      expect(repaints, 1);
      expect(h.engine.pictures!.recordCount, records);
      await _close(tester, h);
    });

    testWidgets('trocar só speechHighlight: só repintura (sem restyle, sem '
        'regravar)', (tester) async {
      const base = ReaderTheme(
        background: 0xFFFFFFFF,
        text: 0xFF000000,
        link: 0xFF0000EE,
      );
      final h = await _openView(
        tester,
        await _book(tester),
        preferences: const ReaderPreferences(theme: Preference(base)),
      );
      final marks = h.engine.session!.marks;
      final restyles = h.source.restylePreferences.length;
      final records = h.engine.pictures!.recordCount;
      final context = h.engine.paintContext;
      var repaints = 0;
      marks.addListener(() => repaints++);
      h.controller.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFFFFFFFF,
            text: 0xFF000000,
            link: 0xFF0000EE,
            speechHighlight: 0x5500FF00,
          ),
        ),
      );
      await _settle(tester, h);
      expect(marks.spokenColor, 0x5500FF00);
      expect(repaints, 1);
      expect(h.source.restylePreferences, hasLength(restyles));
      expect(h.engine.pictures!.recordCount, records);
      expect(identical(h.engine.paintContext, context), isTrue);
      expect(h.state.isRepaginating, isFalse);
      await _close(tester, h);
    });
  });

  testWidgets('lado a lado: faixa na página da direita → nenhum '
      'PageChanged', (tester) async {
    const width = 2 * _w;
    final h = await _openView(
      tester,
      await _book(tester),
      layout: const GalleyLayout(mode: ReadingMode.spread),
      width: width,
    );
    final pages = h.engine.session!.visiblePages;
    expect(pages, hasLength(2));
    final right = pages.firstWhere((p) => p.rect.left >= width / 2);
    final start = h.controller.positionAt(right.rect.center)!;
    final before = h.pageChanges.length;
    final kinds = _kinds(h).length;
    await _speak(tester, h, start, _plus(start, 8));
    expect(h.pageChanges.length, before);
    expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
    expect(h.engine.session!.marks.spoken, isNotNull);
    expect(h.controller.rectsFor(start, _plus(start, 8)), isNotEmpty);
    await _close(tester, h);
  });

  group('partida no meio de uma palavra composta', () {
    // O medidor de verdade: o falso não quebra a linha depois do hífen. Com
    // 22 caracteres por linha, elas começam ora em "guarda", ora em "chuva";
    // a primeira, à parte, põe "chuva" no topo das páginas.
    const word = 'guarda-chuva';
    Future<ControllerHarness> open(
      WidgetTester tester,
      ReadingMode mode,
    ) async {
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 1,
          css: 'body{margin:0} p{margin:0}',
          body: (_) => '<p>Um.</p><p>${List.filled(1500, word).join(' ')}</p>',
        ),
      ))!;
      return _openView(
        tester,
        book,
        layout: GalleyLayout(mode: mode),
        width: mode == ReadingMode.spread ? 800 : 400,
        measurer: const FlutterTextMeasurer(),
      );
    }

    /// Onde a posição [p] está na palavra dela.
    int within(DocumentPosition p) => p.offset % (word.length + 1);

    Future<DocumentPosition> spokenFrom(
      ControllerHarness h,
      DocumentPosition p,
    ) async => (await _sentences(h, p, count: 1)).single.start;

    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      testWidgets('${mode.name}: não passa do início da página', (
        tester,
      ) async {
        final h = await open(tester, mode);
        final pages = readerPaginatorOf(h.controller)!.index.length;
        final cut = [
          for (var n = 1; n < pages; n++)
            if (within(_pageStart(h, n)) == 7) n,
        ];
        expect(cut, isNotEmpty, reason: 'alguma página começa em "chuva"');
        for (final n in cut) {
          final top = _pageStart(h, n);
          // Com a página fora da tela e com ela na tela.
          expect(await spokenFrom(h, top), top);
          await h.run(() => h.controller.goTo(top));
          await _settle(tester, h);
          final page = h.state.page;
          for (final p in [top, _plus(top, 3)]) {
            final start = await spokenFrom(h, p);
            expect(start, top);
            await _speak(tester, h, start, _plus(start, 5));
            expect(h.state.page, page);
          }
          // Mais adiante na página, a palavra inteira.
          expect(await spokenFrom(h, _plus(top, 6 + 9)), _plus(top, 6));
        }
        expect(_speech(h), isEmpty);
        await _close(tester, h);
      });
    }

    testWidgets('rolagem: não passa do topo visível', (tester) async {
      final h = await open(tester, ReadingMode.scroll);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      var found = 0;
      for (var i = 0; i < 40; i++) {
        scroll.jumpTo(scroll.pixels + 20);
        await _settle(tester, h);
        final top = h.state.position!;
        if (within(top) != 7) continue;
        found++;
        final pixels = scroll.pixels;
        final start = await spokenFrom(h, top);
        expect(start, top);
        await _speak(tester, h, start, _plus(start, 5));
        expect(scroll.pixels, pixels);
        expect(await spokenFrom(h, _plus(top, 6 + 9)), _plus(top, 6));
      }
      expect(found, greaterThan(0));
      // Acima do topo visível, nada limita: a palavra inteira.
      final top = h.state.position!;
      final above = _plus(top, 9 - within(top) - 2 * (word.length + 1));
      expect(await spokenFrom(h, above), _plus(above, -9));
      await _close(tester, h);
    });
  });

  group('rolagem', () {
    testWidgets('faixa já na vista: não rola nem emite PageChanged', (
      tester,
    ) async {
      final h = await _openView(
        tester,
        await _book(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final pixels = position.pixels;
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      final before = h.pageChanges.length;
      final kinds = _kinds(h).length;
      await _speak(tester, h, start, _plus(start, 8));
      expect(position.pixels, pixels);
      expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
      expect(h.pageChanges.length, before);
      expect(h.engine.session!.marks.spoken, isNotNull);
      await _close(tester, h);
    });

    testWidgets('faixa abaixo da viewport: rola, a faixa aparece e sai '
        'PageChanged(speech)', (tester) async {
      final h = await _openView(
        tester,
        await _book(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final start = _pageStart(h, 2);
      final end = _plus(start, 8);
      final session = h.engine.session!;
      expect(session.isInView(start), isFalse);
      final before = _speech(h).length;
      final kinds = _kinds(h).length;
      await _speak(tester, h, start, end);
      // A rolagem da fala não pode sair como gesto de rolagem.
      expect(_kinds(h).skip(kinds), [InteractionKind.speech]);
      expect(_speech(h).length, greaterThan(before));
      expect(session.isInView(start), isTrue);
      expect(h.controller.rectsFor(start, end), isNotEmpty);
      await _close(tester, h);
    });

    testWidgets('fala fora da vista na mesma faixa: rola sem trocar de faixa '
        'e 0 PositionSettled', (tester) async {
      final h = await _openView(
        tester,
        await _book(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      // Uma frase perto do topo da faixa 0, que sai de cima da tela.
      final start = h.controller.positionAt(const Offset(_w / 2, 40))!;
      position.jumpTo(300);
      await _settle(tester, h);
      // O repouso da rolagem sai depois da pausa sem rolagem nova.
      await tester.pump(const Duration(milliseconds: 300));
      await _settle(tester, h);
      await h.settle();
      expect(h.settles, hasLength(1), reason: 'controle: a rolagem emite');
      final session = h.engine.session!;
      final key = session.currentPage;
      expect(session.isInView(start), isFalse);
      final changes = h.pageChanges.length;
      await _speak(tester, h, start, _plus(start, 8));
      await h.settle();
      expect(position.pixels, lessThan(300), reason: 'rolou até a frase');
      expect(session.isInView(start), isTrue);
      expect(session.currentPage, key, reason: 'mesma faixa');
      expect(h.pageChanges, hasLength(changes));
      expect(h.settles, hasLength(1));
      await _close(tester, h);
    });

    testWidgets('fala que troca de faixa: ReaderInteraction(speech), '
        'PageChanged(speech) e 1 PositionSettled(speech), nessa ordem', (
      tester,
    ) async {
      final h = await _openView(
        tester,
        await _book(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final start = _plus(_pageStart(h, 2), 3);
      final before = h.events.length;
      await _speak(tester, h, start, _plus(start, 8));
      await h.settle();
      final seq = [
        for (final e in h.events.skip(before))
          if (e is ReaderInteraction ||
              e is PageChanged ||
              e is PositionSettled)
            e,
      ];
      expect(seq, hasLength(3), reason: '$seq');
      expect((seq[0] as ReaderInteraction).kind, InteractionKind.speech);
      expect((seq[1] as PageChanged).origin, PageChangeOrigin.speech);
      final settled = seq[2] as PositionSettled;
      expect(settled.origin, PageChangeOrigin.speech);
      expect(settled.position, h.state.resumePosition);
      expect(settled.position, h.state.position);
      expect(settled.progress, h.state.progress);
      await _close(tester, h);
    });

    testWidgets('I3: frase na metade de baixo de uma faixa da qual só os '
        '20 px de cima aparecem → rola e emite PageChanged(speech)', (
      tester,
    ) async {
      final h = await _openView(
        tester,
        await _book(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(position.pixels + 20);
      await _settle(tester, h);
      final session = h.engine.session!;
      final strips = session.visiblePages;
      expect(strips, hasLength(2));
      final second = strips.last.rect;
      expect(second.top, closeTo(_h - 20, 1));
      final p = h.controller.positionAt(
        Offset(_w / 2, second.top + second.height * 0.75),
      )!;
      expect(session.isInView(p), isFalse);
      final before = _speech(h).length;
      await _speak(tester, h, p, _plus(p, 4));
      expect(_speech(h).length, greaterThan(before));
      expect(session.isInView(p), isTrue);
      await _close(tester, h);
    });
  });

  group('entre capítulos (M12)', () {
    Future<void> crossChapter(
      WidgetTester tester, {
      GalleyLayout layout = const GalleyLayout(),
      double width = _w,
      String spineAttrs = '',
    }) async {
      final h = await _openView(
        tester,
        await _book(tester, spineAttrs: spineAttrs),
        layout: layout,
        width: width,
      );
      expect(h.state.chapter!.spineIndex, 0);
      final s = (await _sentences(
        h,
        const DocumentPosition(1, 0, 0),
        count: 3,
      )).last;
      expect(s.start.spineIndex, 1);
      final before = _speech(h).length;
      await _speak(tester, h, s.start, s.end);
      expect(h.state.chapter!.spineIndex, 1);
      expect(_speech(h).length, greaterThan(before));
      expect(h.engine.session!.isInView(s.start), isTrue);
      await _close(tester, h);
    }

    testWidgets('paginada', (tester) => crossChapter(tester));

    testWidgets(
      'lado a lado',
      (tester) => crossChapter(
        tester,
        layout: const GalleyLayout(mode: ReadingMode.spread),
        width: 2 * _w,
      ),
    );

    testWidgets(
      'rolagem',
      (tester) => crossChapter(
        tester,
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      ),
    );

    testWidgets(
      'paginada RTL (page-progression-direction="rtl")',
      (tester) =>
          crossChapter(tester, spineAttrs: 'page-progression-direction="rtl"'),
    );
  });

  testWidgets('aceitação: TTS do início ao fim com as páginas acompanhando', (
    tester,
  ) async {
    final h = await _openView(
      tester,
      (await tester.runAsync(() => readerBook(chapters: 2)))!,
    );
    final reader = await _wait(
      h,
      h.controller.sentencesFrom(h.state.position!),
    );
    final starts = <DocumentPosition>[];
    for (var guard = 0; guard < 5000; guard++) {
      final s = await _wait(h, reader.next());
      if (s == null) break;
      starts.add(s.start);
      await _speak(tester, h, s.start, s.end);
      expect(h.showing(s.start), isTrue, reason: '${s.start}');
    }
    expect(starts, isNotEmpty);
    expect(
      _kinds(h).where((k) => k == InteractionKind.speech).length,
      starts.length,
    );
    expect(h.state.chapter!.spineIndex, 1);
    expect(h.state.isLastPage, isTrue);
    final paginator = readerPaginatorOf(h.controller)!;
    // As páginas (base 1) com início de frase, fora a primeira (já na tela).
    final withStart = {
      for (final p in starts) paginator.pageOf(p)! + 1,
    }.where((n) => n > 1).toList()..sort();
    final visited = [for (final e in _speech(h)) e.page];
    // Ao menos um PageChanged(speech) por página com início de frase, sem
    // pular página nem voltar.
    expect(visited, withStart);
    for (var i = 1; i < visited.length; i++) {
      expect(visited[i], visited[i - 1] + 1, reason: '$visited');
    }
    expect(visited.first, 2);
    await _wait(h, reader.dispose());
    await _close(tester, h);
  });

  group('cores', () {
    Future<ControllerHarness> openPlain(ReaderPreferences preferences) async {
      final h = ControllerHarness(preferences: preferences);
      addTearDown(h.close);
      await h.openReady(await readerBook());
      return h;
    }

    test('speechHighlight 0x5500FF00 → spokenColor sem restyle', () async {
      final h = await openPlain(
        const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFFFFFFFF,
              text: 0xFF000000,
              link: 0xFF0000EE,
              speechHighlight: 0x5500FF00,
            ),
          ),
        ),
      );
      expect(h.engine.session!.marks.spokenColor, 0x5500FF00);
      expect(h.source.restylePreferences, isEmpty);
    });

    test('sem o campo, no tema escuro → 0x24E0E0E0', () async {
      final h = await openPlain(
        const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF121212,
              text: 0xFFE0E0E0,
              link: 0xFF8AB4F8,
            ),
          ),
        ),
      );
      expect(h.engine.session!.marks.spokenColor, 0x24E0E0E0);
    });
  });

  group('chamadas ignoradas', () {
    testWidgets('spine fora do intervalo: nenhum ReaderInteraction', (
      tester,
    ) async {
      final h = await _openView(tester, await _book(tester));
      final kinds = _kinds(h).length;
      await _speak(
        tester,
        h,
        const DocumentPosition(99, 0, 0),
        const DocumentPosition(99, 0, 4),
      );
      expect(_kinds(h).skip(kinds), isEmpty);
      expect(h.engine.session!.marks.spoken, isNull);
      await _close(tester, h);
    });

    testWidgets('depois de dispose: não lança, nenhum evento', (tester) async {
      final h = await _openView(tester, await _book(tester));
      final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      await _close(tester, h);
      final before = h.events.length;
      await h.controller.showSpoken(start, _plus(start, 4));
      await tester.pump();
      expect(h.events.length, before);
    });

    test('livro falho (ReaderFailed): não emite nem desenha', () async {
      final book = await readerBook(chapters: 6, linesPerChapter: 100);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      expect(
        await crashUntilFailed(h.inners.single, h.settle),
        kSessionDeathBudget + 1,
      );
      await h.drain();
      expect(h.state.status, isA<ReaderFailed>());
      final antes = h.events.length;
      await h.controller.showSpoken(
        const DocumentPosition(0, 0, 0),
        const DocumentPosition(0, 0, 4),
      );
      await h.settle();
      await h.drain();
      expect(h.events.length, antes);
      expect(h.engine.session?.marks.spoken, isNull);
    });
  });

  testWidgets('SentenceReader.next() repetido não emite evento', (
    tester,
  ) async {
    final h = await _openView(tester, await _book(tester));
    final start = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
    final before = h.events.length;
    final sentences = await _sentences(h, start, count: 5);
    expect(sentences, hasLength(5));
    await _settle(tester, h);
    expect(h.events.length, before);
    await _close(tester, h);
  });

  test(
    'sem livro: showSpoken completa sem efeito; clearSpoken não lança',
    () async {
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.controller.showSpoken(
        const DocumentPosition(0, 0, 0),
        const DocumentPosition(0, 0, 4),
      );
      h.controller.clearSpoken();
      expect(h.pageChanges, isEmpty);
    },
  );
}
