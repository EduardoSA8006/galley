// O exemplo da §8.2 do spec do SP6, só com `package:galley/galley.dart`:
// EpubBook real, worker (isolate) e medidor reais, GalleyReader com
// transição e zonas de toque, navegação, troca de preferências e layout e
// ida e volta da posição por JSON.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../support/epub_builder.dart';
import '../support/metadata_fixtures.dart';

String _chapter(int i) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c$i</title></head>'
    '<body><h1>Capítulo $i</h1>'
    '<p>${List.filled(400, 'palavra').join(' ')}</p></body></html>';

Future<EpubBook> _book() => EpubBook.fromBytes(
  buildEpub({
    for (var i = 0; i < 2; i++) 'OEBPS/ch$i.xhtml': _chapter(i),
    'OEBPS/content.opf': opf3(
      manifest: [
        for (var i = 0; i < 2; i++)
          '<item id="c$i" href="ch$i.xhtml" '
              'media-type="application/xhtml+xml"/>',
      ].join(),
      spine: [for (var i = 0; i < 2; i++) '<itemref idref="c$i"/>'].join(),
    ),
  }),
);

/// Livro de capítulos com os corpos [bodies] (XHTML do `<body>`).
Future<EpubBook> _bookOf(List<String> bodies) => EpubBook.fromBytes(
  buildEpub({
    for (var i = 0; i < bodies.length; i++)
      'OEBPS/ch$i.xhtml':
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c$i'
          '</title></head><body>${bodies[i]}</body></html>',
    'OEBPS/content.opf': opf3(
      manifest: [
        for (var i = 0; i < bodies.length; i++)
          '<item id="c$i" href="ch$i.xhtml" '
              'media-type="application/xhtml+xml"/>',
      ].join(),
      spine: [for (var i = 0; i < bodies.length; i++) '<itemref idref="c$i"/>']
          .join(),
    ),
  }),
);

/// Corpo curto: 3 parágrafos de uma linha.
String _short(int i) => [for (var k = 0; k < 3; k++) '<p>p $i $k</p>'].join();

void main() {
  testWidgets('abre, navega, reconfigura e salva a posição', (tester) async {
    final book = (await tester.runAsync(_book))!;
    final sink = CollectingDiagnosticSink();
    final controller = GalleyController(
      layout: const GalleyLayout(
        mode: ReadingMode.singlePage,
        margins: PageInsets.all(24),
      ),
      preferences: const ReaderPreferences(fontSize: Preference(1.2)),
      diagnostics: sink,
    );
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    final events = <ReaderEvent>[];
    final sub = controller.events.listen(events.add);
    addTearDown(sub.cancel);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 600)),
          child: GalleyReader(
            controller: controller,
            transition: PageTransitions.slide,
            edgeTaps: const EdgeTapZones(fraction: 0.28),
          ),
        ),
      ),
    );

    // Deixa o worker (isolate) e os quadros andarem até a condição valer.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done(), isTrue);
    }

    final opening = controller.open(book);
    await until(() => controller.value.status is ReaderReady);
    await tester.runAsync(() => opening);

    final first = controller.value;
    expect(first.page, 1);
    expect(first.isFirstPage, isTrue);
    expect(first.position, isNotNull);

    unawaited(controller.next());
    await until(() => controller.value.page == 2);
    expect(controller.value.isFirstPage, isFalse);
    expect(
      events.whereType<PageChanged>().map((e) => e.origin),
      contains(PageChangeOrigin.program),
    );

    // Posição salva e restaurada por JSON.
    final saved = controller.value.position!;
    final restored = DocumentPosition.fromJson(
      jsonDecode(jsonEncode(saved.toJson())),
    );
    expect(restored, saved);

    unawaited(controller.previous());
    await until(() => controller.value.page == 1);
    unawaited(controller.goTo(restored));
    await until(() => controller.value.position == saved);
    // Com a altura na tela (#88): fora da rolagem, a mesma página.
    await controller.goTo(restored, alignment: 1 / 3);
    expect(controller.value.position, saved);

    // Capítulo e progresso de uma posição qualquer, sem ir até ela (#39).
    await until(() => controller.progressOf(saved) != null);
    final next = DocumentPosition(1, 0, 0, href: book.spine.items[1].item.path);
    expect(controller.progressOf(saved), controller.value.progress);
    expect(controller.chapterOf(saved), controller.value.chapter);
    expect(
      controller.progressOf(next),
      allOf(greaterThan(controller.value.progress), lessThan(1)),
    );
    final ReaderChapter? chapter = controller.chapterOf(next);
    expect(chapter!.spineIndex, 1);
    expect(controller.chapterOf(next.withHref('outro.xhtml')), isNull);
    expect(controller.progressOf(next.withHref('outro.xhtml')), isNull);
    expect(controller.value.position, saved);

    // Preferências e layout: reconfiguram sem fechar o livro. O pedido só
    // vai ao worker depois desta volta: `isRepaginating` ainda é `false`
    // aqui, e a espera é pelo layout que volta a incompleto e se completa.
    await until(() => controller.value.layoutComplete);
    var restarted = false;
    controller.addListener(() {
      if (!controller.value.layoutComplete) restarted = true;
    });
    controller.preferences = const ReaderPreferences(fontSize: Preference(1.5));
    controller.layout = controller.layout.copyWith(
      margins: const PageInsets.all(40),
      fallbackFamilies: ['serif'],
    );
    expect(controller.preferences.fontSize, const Preference<double>(1.5));
    expect(controller.layout.margins, const PageInsets.all(40));
    await until(() => restarted && controller.value.layoutComplete);
    expect(controller.value.isRepaginating, isFalse);
    expect(controller.value.status, isA<ReaderReady>());
    expect(
      sink.diagnostics.where((d) => d.severity == DiagnosticSeverity.error),
      isEmpty,
    );
    // No corpo: até o Flutter 3.47 o flutter_test confere os timers antes
    // dos `addTearDown`, e um pedido em voo no worker tem prazo armado.
    controller.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('navega pelo spine e pelo sumário só com a API pública', (
    tester,
  ) async {
    String chapter(int i, {bool alvo = false}) =>
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c$i</title>'
        '</head><body><h1>Capítulo $i</h1>'
        '${alvo ? [for (var k = 0; k < 3; k++) '<p>${List.filled(400, 'palavra').join(' ')}</p>'].join() : ''}'
        '<p id="alvo">Alvo $i</p></body></html>';
    final book = (await tester.runAsync(
      () => EpubBook.fromBytes(
        buildEpub({
          'OEBPS/ch0.xhtml': chapter(0),
          'OEBPS/ch1.xhtml': chapter(1),
          'OEBPS/ch2.xhtml': chapter(2, alvo: true),
          'OEBPS/content.opf': opf3(
            manifest: [
              for (var i = 0; i < 3; i++)
                '<item id="c$i" href="ch$i.xhtml" '
                    'media-type="application/xhtml+xml"/>',
            ].join(),
            spine: [for (var i = 0; i < 3; i++) '<itemref idref="c$i"/>']
                .join(),
          ),
        }),
      ),
    ))!;
    final controller = GalleyController(
      layout: const GalleyLayout(margins: PageInsets.all(24)),
    );
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 600)),
          child: GalleyReader(controller: controller),
        ),
      ),
    );

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done(), isTrue);
    }

    final opening = controller.open(book);
    await until(() => controller.value.status is ReaderReady);
    await tester.runAsync(() => opening);

    Future<void> go(
      Future<void> Function() action,
      bool Function() done,
    ) async {
      unawaited(action());
      await until(done);
    }

    int spine() => controller.value.chapter!.spineIndex;

    // O início do capítulo: a posição da página é a do primeiro texto
    // (depois de html/head/title/body/h1 na pré-ordem), não o nó 0.
    await go(() => controller.goToSpine(1), () => spine() == 1);
    final start = controller.value.position!;
    expect(start.offset, 0);

    await go(() => controller.goToSpine(999), () => spine() == 2);
    expect(spine(), 2);

    await go(() => controller.goToSpine(-1), () => spine() == 0);
    expect(spine(), 0);

    await go(
      () => controller.goToTocEntry(
        NavPoint(label: 'c1', path: book.spine.items[1].item.path),
      ),
      () => spine() == 1,
    );
    expect(controller.value.position!.node, start.node);

    await go(
      () => controller.goToTocEntry(
        NavPoint(
          label: 'alvo',
          path: book.spine.items[2].item.path,
          fragment: 'alvo',
        ),
      ),
      () => spine() == 2 && controller.value.position!.node > start.node,
    );
    expect(controller.value.position!.node, greaterThan(start.node));

    // path fora do spine: nada muda.
    final before = controller.value.position;
    await tester.runAsync(
      () => controller.goToTocEntry(NavPoint(label: 'x', path: 'fora.xhtml')),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.value.position, before);

    controller.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  test('tipos e eventos da 7a se constroem só pela API pública', () {
    const a = DocumentPosition(0, 0, 1, href: 'a.xhtml');
    const b = DocumentPosition(0, 0, 4, href: 'a.xhtml');
    const rect = Rect.fromLTWH(0, 0, 10, 10);
    const style = HighlightStyle.background(0xFFFFFF00);
    final note = ReaderNote(
      id: '0:n1',
      referenceStart: a,
      referenceEnd: b,
      target: b,
      anchorRect: rect,
      detection: NoteDetection.heuristic,
    );
    final selection = ReaderSelection(
      start: a,
      end: b,
      text: 'abc',
      anchorRect: rect,
      isAdjusting: false,
    );
    final events = <ReaderEvent>[
      HighlightTapped(ids: const ['h'], anchorRect: rect),
      NoteTapped(note: note),
      InternalLinkTapped(target: b),
      ExternalLinkTapped(uri: Uri.parse('https://example.org')),
      const BookEndReached(origin: PageChangeOrigin.gesture),
      ImageActivated(
        image: ReaderImage(
          href: 'm.png',
          position: a,
          naturalSize: const Size(20, 10),
          alt: 'Mapa',
          load: () async => Uint8List(0),
        ),
        anchorRect: rect,
      ),
      const TableActivated(
        table: ReaderTable(position: a, naturalWidth: 900, isSqueezed: true),
        anchorRect: rect,
      ),
      InternalLinkTapped(target: b, fromTable: true),
      for (final link in <ReaderLink>[
        ExternalLink(start: a, end: b, text: 'x', uri: Uri.parse('x:y')),
        const InternalLink(start: a, end: b, text: 'x', target: b),
        NoteLink(start: a, end: b, text: 'x', note: note),
      ])
        LinkLongPressed(link: link, anchorRect: rect, fromNote: true),
    ];
    expect(events, hasLength(11));
    // `ReaderLink` é `sealed`: o `switch` compila sem `_`.
    String kindOf(ReaderLink link) => switch (link) {
      ExternalLink(:final uri) => '$uri',
      InternalLink(:final target) => '$target',
      NoteLink(:final note) => note.id,
    };
    expect(events.whereType<LinkLongPressed>().map((e) => kindOf(e.link)), [
      'x:y',
      '$b',
      '0:n1',
    ]);
    expect(LongPressTarget.values, [LongPressTarget.link]);
    expect(selection.text, 'abc');
    expect(Highlight(id: 'h', start: a, end: b, style: style).style, style);
    expect(InteractionKind.select.name, 'select');
    expect(InteractionKind.speech.name, 'speech');
    expect(InteractionKind.key.name, 'key');
  });

  testWidgets('GalleyTableView só pela API pública: sem livro aberto, o '
      'errorBuilder; o GalleyReader com a tabela como alvo', (tester) async {
    final controller = GalleyController();
    addTearDown(controller.dispose);
    const table = ReaderTable(
      position: DocumentPosition(0, 3, 0, href: 'a.xhtml'),
      naturalWidth: 900,
      isSqueezed: false,
    );
    const failed = Key('failed');
    await tester.pumpWidget(
      GalleyTableView(
        controller: controller,
        table: table,
        placeholder: const SizedBox(),
        errorBuilder: (_) => const SizedBox(key: failed),
      ),
    );
    expect(find.byKey(failed), findsOneWidget);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyReader(
          controller: controller,
          doubleTapTargets: const {ActivationTarget.table},
          tableSemanticLabel: 'Table',
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('GalleyNoteView só pela API pública: sem livro aberto, o '
      'placeholder', (tester) async {
    final controller = GalleyController();
    addTearDown(controller.dispose);
    const a = DocumentPosition(0, 0, 0, href: 'a.xhtml');
    const note = ReaderNote(
      id: '0:1',
      referenceStart: a,
      referenceEnd: a,
      target: a,
      anchorRect: Rect.zero,
      detection: NoteDetection.semantic,
    );
    const placeholder = Key('placeholder');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 280,
            child: GalleyNoteView(
              controller: controller,
              note: note,
              placeholder: const SizedBox(key: placeholder, height: 20),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(placeholder), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('marcações e seleção: highlights =, textBetween, selection, '
      'select e clearSelection só pela API pública', (tester) async {
    final book = (await tester.runAsync(_book))!;
    final controller = GalleyController(
      layout: const GalleyLayout(margins: PageInsets.all(24)),
    );
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 600)),
          child: GalleyReader(
            controller: controller,
            selectionColor: const Color(0x663390FF),
            enableSelection: false,
          ),
        ),
      ),
    );

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done(), isTrue);
    }

    final opening = controller.open(book);
    await until(() => controller.value.status is ReaderReady);
    await tester.runAsync(() => opening);

    // O app passa a lista inteira e confere o texto de uma marcação salva.
    const point = Offset(40, 120);
    await until(() => controller.positionAt(point) != null);
    final start = controller.positionAt(point)!;
    final end = DocumentPosition(
      start.spineIndex,
      start.node,
      start.offset + 3,
      href: start.href,
    );
    controller.highlights = [
      Highlight(
        id: 'h1',
        start: start,
        end: end,
        style: const HighlightStyle.background(0x66FFEB3B),
      ),
    ];
    expect(controller.highlights.single.id, 'h1');
    await tester.pump();
    final excerpt = await tester.runAsync(
      () => controller.textBetween(start, end),
    );
    expect(excerpt, hasLength(3));
    expect('palavra', contains(excerpt!.trim()));

    // Âncora do trecho e a posição n caracteres adiante.
    final after = (await tester.runAsync(
      () => controller.positionAfter(start, 3),
    ))!;
    expect(
      await tester.runAsync(() => controller.textBetween(start, after)),
      excerpt,
    );
    final anchor = (await tester.runAsync(
      () => controller.anchorBetween(after, start),
    ))!;
    expect(anchor.quote.exact, excerpt);
    expect(anchor.start, start);
    expect(anchor.end, after);
    expect(anchor.href, isNotNull);
    expect(anchor.start!.href, anchor.href);
    expect(anchor.progression, inInclusiveRange(0, 1));

    // Re-ancoragem: a mesma edição confere as posições; o fluxo traz a
    // âncora de cada resultado.
    AnchorResolution? resolution;
    unawaited(controller.resolveAnchor(anchor).then((r) => resolution = r));
    await until(() => resolution != null);
    expect(resolution!.status, AnchorStatus.exact);
    expect(resolution!.anchor, anchor);
    expect(resolution!.start, anchor.start);
    final Stream<AnchorResolution> stream = controller.resolveAnchors([
      anchor,
      TextAnchor.fromQuote(TextQuote(excerpt), spineIndex: start.spineIndex),
    ]);
    final all = <AnchorResolution>[];
    var finished = false;
    stream.listen(all.add, onDone: () => finished = true);
    await until(() => finished);
    expect(all, hasLength(2));
    expect(all.map((r) => r.status), contains(AnchorStatus.exact));

    // Seleção pelo app (com os gestos desligados): texto e âncora.
    final selection = controller.selection;
    expect(selection, isA<ValueListenable<ReaderSelection?>>());
    expect(selection.value, isNull);
    controller.select(end, start);
    await until(() => selection.value != null);
    expect(selection.value!.start, start);
    expect(selection.value!.text, excerpt);
    expect(selection.value!.anchorRect, isNot(Rect.zero));
    expect(selection.value!.isAdjusting, isFalse);
    controller.clearSelection();
    expect(selection.value, isNull);

    // Fecha dentro do teste: nenhuma fatia do agendador fica pendente.
    controller.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('fala: sentencesFrom, next, positionAt, dispose, showSpoken e '
      'clearSpoken só pela API pública', (tester) async {
    final book = (await tester.runAsync(_book))!;
    final controller = GalleyController(
      layout: const GalleyLayout(margins: PageInsets.all(24)),
    );
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 600)),
          child: GalleyReader(controller: controller),
        ),
      ),
    );
    for (var i = 0; i < 400 && controller.value.status is! ReaderReady; i++) {
      if (i == 0) unawaited(controller.open(book));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.value.status, isA<ReaderReady>());

    final SentenceReader reader = (await tester.runAsync(
      () => controller.sentencesFrom(
        controller.value.position!,
        options: const SpeechOptions(readImageAlt: true),
      ),
    ))!;
    final Sentence? maybe = await tester.runAsync<Sentence?>(reader.next);
    final first = maybe!;
    expect(first.text, 'Capítulo 0');
    expect(first.language, 'pt-BR'); // o dc:language do livro
    expect(first.positionAt(0), first.start);
    expect(first.positionAt(first.text.length), first.end);
    expect(first.start < first.end, isTrue);
    final second = (await tester.runAsync(reader.next))!;
    expect(second.text, startsWith('palavra palavra'));
    // A frase já está na tela: só o destaque (sem virar); depois some.
    await controller.showSpoken(first.start, first.end);
    await controller.showSpoken(
      second.positionAt(0),
      second.positionAt(7),
      follow: false,
    );
    expect(controller.value.page, 1);
    controller.clearSpoken();
    final interactions = <ReaderEvent>[];
    final sub = controller.events.listen(interactions.add);
    controller.reportInteraction(InteractionKind.key);
    await tester.pump();
    // O future do cancel, na zona raiz, trava sob o tempo falso do testWidgets.
    unawaited(sub.cancel());
    expect(interactions, [
      isA<ReaderInteraction>().having(
        (e) => e.kind,
        'kind',
        InteractionKind.key,
      ),
    ]);
    await tester.runAsync(reader.dispose);
    expect(await tester.runAsync(reader.next), isNull);

    controller.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('busca: search, results, progress, done, cancel, '
      'showSearchHit e clearSearchHighlight só pela API pública', (
    tester,
  ) async {
    final book = (await tester.runAsync(_book))!;
    final controller = GalleyController(
      layout: const GalleyLayout(margins: PageInsets.all(24)),
    );
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 600)),
          child: GalleyReader(controller: controller),
        ),
      ),
    );
    for (var i = 0; i < 400 && controller.value.status is! ReaderReady; i++) {
      if (i == 0) unawaited(controller.open(book));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.value.status, isA<ReaderReady>());

    // "capitulo" acha "Capítulo" (caixa e acento ignorados).
    final GalleySearch search = controller.search(
      'capitulo',
      options: const SearchOptions(highlightAll: true),
    );
    final ValueListenable<SearchProgress> progress = search.progress;
    final hits = <SearchHit>[];
    search.results.listen(hits.add);
    SearchSummary? finished;
    unawaited(search.done.then((s) => finished = s));
    for (var i = 0; i < 400 && finished == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    final SearchSummary summary = finished!;
    expect(summary.total, 2);
    expect(summary.cancelled, isFalse);
    final List<int> unread = summary.skippedChapters;
    expect(unread, isEmpty);
    expect(progress.value.chaptersDone, 2);
    expect(hits.map((h) => h.spineIndex), [0, 1]);
    expect(
      hits.first.excerpt.substring(hits.first.matchStart, hits.first.matchEnd),
      'Capítulo',
    );
    // O resultado do capítulo 0 já está na tela: só o destaque.
    await controller.showSearchHit(hits.first, alignment: 1 / 3);
    expect(controller.value.chapter!.spineIndex, 0);
    controller.clearSearchHighlight();

    final again = controller.search('palavra');
    again.cancel();
    SearchSummary? cancelled;
    unawaited(again.done.then((s) => cancelled = s));
    await tester.pump();
    expect(cancelled!.cancelled, isTrue);

    controller.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  test('tipos de busca e fala (7b)', () {
    const options = SearchOptions(
      matchCase: true,
      matchDiacritics: true,
      maxResults: 10,
      highlightAll: true,
    );
    expect(options.maxResults, 10);
    const progress = SearchProgress(
      chaptersDone: 1,
      chaptersTotal: 2,
      found: 3,
      truncated: false,
    );
    expect(progress.found, 3);
    const summary = SearchSummary(total: 3, truncated: false, cancelled: true);
    expect(summary.cancelled, isTrue);
    expect(summary.skippedChapters, isEmpty);
    const partial = SearchSummary(
      total: 3,
      truncated: false,
      cancelled: false,
      skippedChapters: [1],
    );
    expect(partial.skippedChapters, [1]);
    const speech = SpeechOptions(
      skipNotes: false,
      skipRubyAnnotations: false,
      readImageAlt: true,
    );
    expect(speech.readImageAlt, isTrue);
    final hit = SearchHit(
      start: const DocumentPosition(0, 1, 2),
      end: const DocumentPosition(0, 1, 5),
      spineIndex: 0,
      chapter: ReaderChapter(
        spineIndex: 0,
        item: SpineItem(
          item: ManifestItem(
            id: 'c0',
            path: 'ch0.xhtml',
            mediaType: 'application/xhtml+xml',
          ),
        ),
      ),
      excerpt: 'um trecho',
      matchStart: 3,
      matchEnd: 8,
    );
    expect(hit.excerpt, 'um trecho');
    expect(hit.matchEnd - hit.matchStart, 5);
    const theme = ReaderTheme(
      background: 0xFFFFFFFF,
      text: 0xFF000000,
      link: 0xFF0000EE,
      searchHighlight: 0x80FF0000,
      speechHighlight: 0x2000FF00,
    );
    expect(theme.searchHighlight, 0x80FF0000);
    expect(theme.speechHighlight, 0x2000FF00);
    expect(PageChangeOrigin.speech, isA<PageChangeOrigin>());
  });

  test('metadados tipados só pela API pública', () async {
    final book = await EpubBook.fromBytes(
      buildEpub({
        'OEBPS/ch0.xhtml': _chapter(0),
        'OEBPS/content.opf': opf3(
          manifest:
              '<item id="c0" href="ch0.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c0"/>',
          extraMetadata:
              '<dc:creator id="a">Autora</dc:creator>'
              '<meta refines="#a" property="role">aut</meta>'
              '<dc:identifier id="i">978-85-359-0277-8</dc:identifier>'
              '<dc:description>&lt;p&gt;Sinopse.&lt;/p&gt;</dc:description>'
              '<meta id="s" property="belongs-to-collection">Saga</meta>'
              '<meta refines="#s" property="collection-type">series</meta>'
              '<meta refines="#s" property="group-position">2</meta>'
              '<meta property="schema:accessMode">textual</meta>',
        ),
      }),
    );
    addTearDown(book.close);
    final EpubMetadata metadata = book.metadata;
    final List<EpubContributor> authors = metadata.authors;
    expect(authors.single.name, 'Autora');
    expect(authors.single.roles, ['aut']);
    final EpubSeries? series = metadata.series;
    expect(series?.positionLabel, '2');
    expect(series?.type, EpubCollectionType.series);
    expect(metadata.isbn, '9788535902778');
    expect(metadata.descriptionText, 'Sinopse.');
    expect(metadata.metaValues('schema:accessMode'), ['textual']);
    final EpubTitle title = metadata.titles.first;
    expect(title.type, EpubTitleType.unspecified);
    final EpubDate? modified = metadata.modified;
    expect(modified?.precision, EpubDatePrecision.dateTime);
    expect(
      metadata.identifiers.map((i) => i.scheme),
      contains(EpubIdentifierScheme.isbn),
    );
    expect(metadata.meta.map((e) => e.kind), contains(EpubMetaKind.property));
  });

  test('capa só pela API pública', () async {
    final book = await EpubBook.fromBytes(gutenbergEpub());
    addTearDown(book.close);
    final EpubCover? cover = book.cover;
    expect(cover?.path, 'OEBPS/images/cover.jpg');
    final EpubCoverSource? source = cover?.source;
    expect(source, EpubCoverSource.coverPage);
    final EpubCoverConfidence? confidence = cover?.confidence;
    expect(confidence, EpubCoverConfidence.derived);
    expect(cover?.pagePath, 'OEBPS/wrap0000.xhtml');
    final EpubCoverImage? image = await book.readCover();
    expect(image?.mediaType, 'image/jpeg');
    expect(image?.declaredMediaType, 'image/jpeg');
    expect((image?.width, image?.height), (600, 900));
    expect(image?.isRaster, isTrue);
    expect(image?.cover, cover);
    expect(image?.bytes, isNotEmpty);
    expect(
      DiagnosticCodes.coverNone,
      isNot(isIn(book.diagnostics.map((d) => d.code))),
    );
  });

  test('leitura barata e JSON só pela API pública', () async {
    final dir = await Directory.systemTemp.createTemp('galley_usage');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/livro.epub';
    await File(path).writeAsBytes(gutenbergEpub());

    final EpubInfo info = await EpubBook.readInfo(path, withCover: true);
    final EpubCoverImage? image = info.coverImage;
    expect(image?.cover, info.cover);
    expect(info.drmProtected, isFalse);
    final List<Diagnostic> diagnostics = info.diagnostics;
    expect(diagnostics, isA<List<Diagnostic>>());

    final drm = await EpubBook.readInfoFromBytes(drmEpub());
    expect(drm.drmProtected, isTrue);
    expect(drm.cover, isNull);
    expect(
      drm.diagnostics.map((d) => d.code),
      contains(DiagnosticCodes.coverDrm),
    );

    final book = await EpubBook.open(path);
    addTearDown(book.close);
    final EpubInfo opened = book.info;
    expect(opened.coverImage, isNull);
    expect((await book.readCover())?.cover, info.cover);

    final Map<String, Object?> json = info.toJson();
    final restored = EpubInfo.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(restored, info);
    expect(restored.coverImage, isNull);
    final EpubCover? cover = restored.cover;
    expect(EpubCover.fromJson(cover!.toJson()), cover);

    final EpubMetadata metadata = EpubMetadata.fromJson(
      jsonDecode(jsonEncode(book.metadata.toJson())) as Map<String, Object?>,
    );
    expect(metadata, book.metadata);
    expect(
      () => EpubInfo.fromJson({...json, 'v': 2}),
      throwsA(isA<FormatException>()),
    );

    final EpubRendition rendition = book.rendition;
    expect(EpubRendition.fromJson(rendition.toJson()), rendition);
    expect(rendition, const EpubRendition());
    final ManifestItem item = book.manifest.values.first;
    expect(
      ManifestItem(
        id: item.id,
        path: item.path,
        mediaType: item.mediaType,
        fallbackId: item.fallbackId,
        properties: item.properties,
      ),
      item,
    );
  });

  testWidgets('arquivo que sumiu: ReaderFailed com o motivo', (tester) async {
    if (Platform.isWindows) {
      markTestSkipped('O Windows não renomeia arquivo aberto.');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('galley_api');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/livro.epub')..writeAsBytesSync(misfitEpub());
    final book = (await tester.runAsync(() => EpubBook.open(file.path)))!;
    final controller = GalleyController();
    addTearDown(() async {
      controller.dispose();
      await tester.runAsync(book.close);
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyReader(controller: controller),
      ),
    );
    // Entre o `EpubBook.open` e o `controller.open`, que o worker reabre.
    file.renameSync('${dir.path}/outro.epub');
    unawaited(controller.open(book));
    for (var i = 0; i < 400 && controller.value.status is! ReaderFailed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    final status = controller.value.status as ReaderFailed;
    final reason = switch (status.error) {
      BookFileUnavailableException(:final path, :final cause) =>
        '$path: ${cause is PathNotFoundException ? 'sumiu' : 'sem acesso'}',
      final other => '$other',
    };
    expect(reason, '${file.path}: sumiu');
  });

  test('âncoras: tipos públicos', () {
    final quote = TextQuote('alvo', prefix: 'antes ', suffix: ' depois');
    final anchor = TextAnchor(
      start: const DocumentPosition(1, 2, 3, href: 'c1.xhtml'),
      end: const DocumentPosition(1, 2, 7),
      quote: quote,
      progression: 0.5,
    );
    final loose = TextAnchor.fromQuote(quote, spineIndex: 1);
    for (final a in [anchor, loose]) {
      expect(TextAnchor.fromJson(jsonDecode(jsonEncode(a.toJson()))), a);
    }
    expect(anchor.href, 'c1.xhtml');
    // Locator do Readium (@experimental).
    final locator = anchor.toReadiumLocator(totalProgression: 0.1);
    expect(locator['href'], 'c1.xhtml');
    final imported = TextAnchor.fromReadiumLocator(locator);
    expect(imported.quote, quote);
    expect(imported.start, isNull);
    expect(
      () => TextAnchor.fromReadiumLocator(<String, Object?>{}),
      throwsA(isA<InvalidPositionException>()),
    );
    // Alvo de Web Annotation (@experimental).
    final target = anchor.toWebAnnotationTarget(source: 'http://x/c1');
    expect(TextAnchor.fromWebAnnotationTarget(target).quote, quote);
    expect(
      () => TextAnchor.fromWebAnnotationTarget('http://x/c1'),
      throwsA(isA<InvalidPositionException>()),
    );
    final found = AnchorResolution(
      anchor: anchor,
      status: AnchorStatus.exact,
      start: anchor.start,
      end: anchor.end,
    );
    expect(found.status, AnchorStatus.exact);
    expect(
      AnchorResolution(anchor: loose, status: AnchorStatus.notFound).start,
      isNull,
    );
    expect(found.skippedChapters, isEmpty);
    final incomplete = AnchorResolution(
      anchor: loose,
      status: AnchorStatus.notFound,
      skippedChapters: const [2],
    );
    expect(incomplete.skippedChapters, [2]);
    expect(AnchorStatus.values, hasLength(4));
  });

  group('#37: layoutComplete depois de o livro inteiro ser paginado', () {
    /// Abre [bodies] num `GalleyReader` de [size] e devolve o controller e
    /// os estados publicados; [until] anda worker e quadros.
    Future<
      ({
        GalleyController controller,
        List<ReaderState> states,
        List<ReaderEvent> events,
        Future<void> Function(bool Function()) until,
        Future<void> Function(Size) resize,
        Future<void> Function() close,
      })
    >
    open(WidgetTester tester, List<String> bodies) async {
      final book = (await tester.runAsync(() => _bookOf(bodies)))!;
      final controller = GalleyController();
      final states = <ReaderState>[];
      controller.addListener(() => states.add(controller.value));
      final events = <ReaderEvent>[];
      final sub = controller.events.listen(events.add);
      // Fecha dentro do teste: o driver de quadros não deixa timer
      // pendente.
      Future<void> close() async {
        // O future do cancel trava sob o tempo falso (ver a busca abaixo).
        unawaited(sub.cancel());
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        await tester.runAsync(book.close);
        await tester.pump(Duration.zero);
      }

      Future<void> resize(Size size) => tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: size,
              child: GalleyReader(controller: controller),
            ),
          ),
        ),
      );
      await resize(const Size(400, 600));
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 400 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(done(), isTrue, reason: '${controller.value}');
      }

      final opening = controller.open(book);
      await until(() => controller.value.status is ReaderReady);
      await tester.runAsync(() => opening);
      return (
        controller: controller,
        states: states,
        events: events,
        until: until,
        resize: resize,
        close: close,
      );
    }

    void expectComplete(ReaderState s) {
      expect(s.layoutComplete, isTrue);
      expect(s.pageIsEstimate, isFalse);
      expect(s.isRepaginating, isFalse);
    }

    testWidgets('capítulos curtos: fica completo; sem eventos de página a '
        'mais', (tester) async {
      final r = await open(tester, [_short(0), _short(1), _short(2)]);
      await r.until(() => r.controller.value.layoutComplete);
      expectComplete(r.controller.value);
      expect(r.controller.value.estimatedTotalPages, 3);
      final pages = r.events.whereType<PageChanged>().length;
      final settled = r.events.whereType<PositionSettled>().length;
      final states = r.states.length;
      // Mais quadros sem trabalho: nada muda.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(r.states, hasLength(states));
      expect(r.events.whereType<PageChanged>(), hasLength(pages));
      expect(r.events.whereType<PositionSettled>(), hasLength(settled));
      // Controle positivo: virar a página publica e emite.
      unawaited(r.controller.next());
      await r.until(
        () =>
            r.controller.value.page == 2 &&
            r.events.whereType<PageChanged>().length > pages,
      );
      expect(r.events.whereType<PageChanged>(), hasLength(pages + 1));
      expectComplete(r.controller.value);
      await r.close();
    });

    testWidgets('livro de um capítulo curto', (tester) async {
      final r = await open(tester, [_short(0)]);
      await r.until(() => r.controller.value.layoutComplete);
      expectComplete(r.controller.value);
      expect(r.controller.value.estimatedTotalPages, 1);
      await r.close();
    });

    testWidgets('último capítulo longo', (tester) async {
      final r = await open(tester, [
        _short(0),
        _short(1),
        [
          for (var k = 0; k < 40; k++)
            '<p>${List.filled(40, 'palavra').join(' ')}</p>',
        ].join(),
      ]);
      await r.until(() => r.controller.value.layoutComplete);
      expectComplete(r.controller.value);
      expect(r.controller.value.estimatedTotalPages, greaterThan(4));
      await r.close();
    });

    testWidgets('reconfiguração (fonte, tamanho, modo): volta a false e '
        'depois true', (tester) async {
      final r = await open(tester, [_short(0), _short(1), _short(2)]);
      await r.until(() => r.controller.value.layoutComplete);
      for (final change in <Future<void> Function()>[
        () async => r.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.4),
        ),
        () => r.resize(const Size(360, 560)),
        () async =>
            r.controller.layout = const GalleyLayout(mode: ReadingMode.scroll),
      ]) {
        final from = r.states.length;
        await change();
        await r.until(
          () =>
              r.states.skip(from).any((s) => !s.layoutComplete) &&
              r.controller.value.layoutComplete,
        );
        expectComplete(r.controller.value);
      }
      await r.close();
    });
  });
}
