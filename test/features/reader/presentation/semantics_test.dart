// Acessibilidade do leitor (SP6 §8.10, Task 21): o nó de semântica de cada
// página (texto de leitura no idioma do livro, imagens com `alt` como
// filhos), as ações de virar da vista paginada (origem `accessibility`,
// `rtl` e o anúncio da página nova) e os nós por faixa da rolagem, com a
// rolagem pelas ações do `CustomScrollView` informando `accessibility`.
//
// As diretrizes (`meetsGuideline`) rodam, mas não são a prova: um
// `RenderBox` próprio passa nelas sem semântica nenhuma. A prova são as
// asserções explícitas de rótulo, idioma, filhos e ações.
import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

// ---- PNG montado no teste (RGBA 8 bits, sem filtro) ----

int _crc(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

List<int> _chunk(String type, List<int> data) {
  final body = [...type.codeUnits, ...data];
  return [
    ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
    ...body,
    ...(ByteData(4)..setUint32(0, _crc(body))).buffer.asUint8List(),
  ];
}

Uint8List _png(int w, int h) {
  final raw = Uint8List((w * 4 + 1) * h);
  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ..._chunk('IHDR', ihdr.buffer.asUint8List()),
    ..._chunk('IDAT', ZLibCodec().encode(raw)),
    ..._chunk('IEND', const []),
  ]);
}

/// Capítulo [spine] com palavras distintas (`w<spine>x<k>`): o começo de
/// cada página é reconhecível.
String _words(int spine, {int count = 900}) =>
    '<p>${List.generate(count, (k) => 'w${spine}x$k').join(' ')}</p>';

/// O leitor paginado sobre a harness.
final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;

  static Future<_Rig> open(
    WidgetTester tester, {
    int chapters = 3,
    String spineAttrs = '',
    String Function(int spine)? body,
    Map<String, Object> extra = const {},
    GalleyLayout layout = const GalleyLayout(),
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: chapters,
        css: kRigCss,
        spineAttrs: spineAttrs,
        body: body ?? _words,
        extra: extra,
      ),
    ))!;
    final h = ControllerHarness(layout: layout)..settler = tester.pump;
    final rig = _Rig(tester, h);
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
    final f = h.controller.open(book);
    await rig.until(() => h.state.status is ReaderReady);
    await f;
    await h.drain();
    await tester.pumpAndSettle();
    return rig;
  }

  Future<void> until(bool Function() test) async {
    for (var i = 0; i < 20000 && !test(); i++) {
      await tester.pump();
      await h.driver.pump();
    }
    expect(test(), isTrue);
    await tester.pump();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// O texto da primeira linha desenhada de [page] (sem os caracteres
/// inseridos pelo layout).
String _firstLine(PageContent page) {
  final item = page.items.whereType<TextLinesItem>().first;
  final m = page.paragraphs[item.paragraph];
  final line = m.lineAt(item.firstLine);
  return m.spec.text
      .substring(line.start, line.end)
      .replaceAll(RegExp('[­￼]'), '')
      .trim();
}

List<SemanticsNode> _children(SemanticsNode node) {
  final out = <SemanticsNode>[];
  node.visitChildren((c) {
    out.add(c);
    return true;
  });
  return out;
}

/// Todos os nós da árvore de semântica abaixo de [root].
List<SemanticsNode> _descendants(SemanticsNode root) {
  final out = <SemanticsNode>[];
  void visit(SemanticsNode n) {
    for (final c in _children(n)) {
      out.add(c);
      visit(c);
    }
  }

  visit(root);
  return out;
}

SemanticsNode _root(WidgetTester tester) =>
    tester.getSemantics(find.byType(GalleyScrollView));

/// Anúncios enviados no canal de acessibilidade (`message` de cada um).
List<String> _captureAnnouncements(WidgetTester tester) {
  final out = <String>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message is Map && message['type'] == 'announce') {
        final data = message['data'] as Map;
        out.add(data['message'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          null,
        ),
  );
  return out;
}

void main() {
  testWidgets('página: rótulo = texto de leitura a partir da primeira linha, '
      'idioma pt do livro, ltr; imagem com alt é filho', (tester) async {
    final handle = tester.ensureSemantics();
    final r = await _Rig.open(
      tester,
      body: (i) => i == 0
          ? '<p>Antes da figura.</p>'
                '<div><img src="m.png" alt="Mapa"/></div>'
                '<div><img src="n.png"/></div>'
                '${_words(0, count: 40)}'
          : _words(i),
      extra: {'OEBPS/m.png': _png(40, 30), 'OEBPS/n.png': _png(40, 30)},
    );
    final page = tester.widget<GalleyPage>(find.byType(GalleyPage));
    expect(page.language, 'pt-BR');
    final content = page.snapshot!.content;
    final node = tester.getSemantics(find.byType(GalleyPage));

    expect(node.label, startsWith(_firstLine(content)));
    expect(node.label, startsWith('Antes da figura.\nw0x0 w0x1'));
    expect(node.label, semanticsText(pageSemanticsParts(content)));
    expect(node.textDirection, TextDirection.ltr);
    final attribute = node.attributedLabel.attributes.single;
    expect(attribute, isA<LocaleStringAttribute>());
    final locale = (attribute as LocaleStringAttribute).locale;
    expect(locale.languageCode, 'pt');
    expect(locale.countryCode, 'BR');
    expect(attribute.range, TextRange(start: 0, end: node.label.length));

    // Só a imagem com alt vira filho, rotulada e marcada como imagem,
    // dentro da página.
    final children = _children(node);
    expect(children, hasLength(1));
    expect(children.single, isSemantics(label: 'Mapa', isImage: true));
    final image = content.items.whereType<ImageItem>().firstWhere(
      (i) => i.alt == 'Mapa',
    );
    expect(children.single.rect.top, closeTo(image.rect.top, 1e-6));
    expect(children.single.rect.width, closeTo(image.rect.width, 1e-6));
    expect(
      (children.single.attributedLabel.attributes.single
              as LocaleStringAttribute)
          .locale
          .languageCode,
      'pt',
    );

    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await r.close();
    // O prazo da decodificação das imagens (que nunca chega no relógio
    // falso).
    await tester.pump(const Duration(seconds: 11));
    handle.dispose();
  });

  testWidgets('busca (SP7b): o destaque do resultado não muda o rótulo da '
      'página; diretrizes antes e depois', (tester) async {
    final handle = tester.ensureSemantics();
    final r = await _Rig.open(tester);
    final c = r.h.controller;
    final label = tester.getSemantics(find.byType(GalleyPage)).label;
    expect(label, startsWith('w0x0 w0x1'));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    final search = c.search(
      'w0x5',
      options: const SearchOptions(highlightAll: true),
    );
    final hits = <SearchHit>[];
    search.results.listen(hits.add);
    var finished = false;
    unawaited(search.done.whenComplete(() => finished = true));
    await r.until(() => finished);
    final before = r.h.pageChanges.length;
    await c.showSearchHit(hits.first);
    await tester.pump();
    expect(r.h.pageChanges.length, before, reason: 'já visível');
    expect(r.h.engine.session!.marks.searchHit, isNotNull);
    expect(tester.getSemantics(find.byType(GalleyPage)).label, label);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    c.clearSearchHighlight();
    await tester.pump();
    expect(tester.getSemantics(find.byType(GalleyPage)).label, label);
    await r.close();
    handle.dispose();
  });

  testWidgets('fala (SP7b): a frase falada e o resultado de busca não '
      'mudam o rótulo da página; diretrizes antes e depois', (tester) async {
    final handle = tester.ensureSemantics();
    final r = await _Rig.open(tester);
    final c = r.h.controller;
    final label = tester.getSemantics(find.byType(GalleyPage)).label;
    expect(label, startsWith('w0x0 w0x1'));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    // Busca com highlightAll e o resultado escolhido.
    final search = c.search(
      'w0x5',
      options: const SearchOptions(highlightAll: true),
    );
    final hits = <SearchHit>[];
    search.results.listen(hits.add);
    var finished = false;
    unawaited(search.done.whenComplete(() => finished = true));
    await r.until(() => finished);
    await c.showSearchHit(hits.first);
    await tester.pump();
    expect(r.h.engine.session!.marks.searchHits, isNotEmpty);

    // A frase falada na mesma página (sem virar).
    final before = r.h.pageChanges.length;
    final start = c.positionAt(const Offset(_w / 2, _h / 2))!;
    final end = DocumentPosition(
      start.spineIndex,
      start.node,
      start.offset + 6,
    );
    await c.showSpoken(start, end);
    await tester.pump();
    expect(r.h.pageChanges.length, before, reason: 'já visível');
    expect(r.h.engine.session!.marks.spoken, (start: start, end: end));
    expect(tester.getSemantics(find.byType(GalleyPage)).label, label);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    c
      ..clearSpoken()
      ..clearSearchHighlight();
    await tester.pump();
    expect(tester.getSemantics(find.byType(GalleyPage)).label, label);
    await r.close();
    handle.dispose();
  });

  testWidgets('paginado: scrollLeft → próxima página, PageChanged e '
      'interação accessibility, anúncio do início da página nova', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final announcements = _captureAnnouncements(tester);
    final r = await _Rig.open(tester);
    expect(r.h.currentPage, const PageKey(0, 0, 0));
    var view = tester.getSemantics(find.byType(GalleyPagedView));
    // Na primeira página só dá para avançar.
    expect(
      view,
      isSemantics(hasScrollLeftAction: true, hasScrollRightAction: false),
    );
    final before = r.h.pageChanges.length;

    view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
    await r.until(
      () =>
          r.h.currentPage == const PageKey(0, 1, 0) && announcements.isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(r.h.pageChanges.length, before + 1);
    expect(r.h.pageChanges.last.origin, PageChangeOrigin.accessibility);
    expect(r.h.pageChanges.last.page, 2);
    expect(
      r.h.events.whereType<ReaderInteraction>().last.kind,
      InteractionKind.accessibility,
    );
    final page = tester.widget<GalleyPage>(find.byType(GalleyPage));
    expect(page.snapshot!.key, const PageKey(0, 1, 0));
    final first = _firstLine(page.snapshot!.content);
    expect(announcements, hasLength(1));
    expect(announcements.single, startsWith(first));
    expect(announcements.single.length, lessThanOrEqualTo(160));
    expect(
      tester.getSemantics(find.byType(GalleyPage)).label,
      startsWith(first),
    );

    // No meio do livro, os dois sentidos; scrollRight volta.
    view = tester.getSemantics(find.byType(GalleyPagedView));
    expect(
      view,
      isSemantics(hasScrollLeftAction: true, hasScrollRightAction: true),
    );
    view.owner!.performAction(view.id, SemanticsAction.scrollRight);
    await r.until(() => r.h.currentPage == const PageKey(0, 0, 0));
    await tester.pumpAndSettle();
    expect(r.h.pageChanges.last.origin, PageChangeOrigin.accessibility);
    expect(announcements, hasLength(2));
    expect(announcements.last, startsWith('w0x0 w0x1'));
    await r.close();
    handle.dispose();
  });

  testWidgets('anúncio da página nova: sup e sub no lugar', (tester) async {
    final handle = tester.ensureSemantics();
    final announcements = _captureAnnouncements(tester);
    final r = await _Rig.open(
      tester,
      body: (i) =>
          '<p>${List.filled(600, 'H<sub>2</sub>O<sup>[3]</sup>').join(' ')}'
          '</p>',
    );
    final view = tester.getSemantics(find.byType(GalleyPagedView));
    view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
    await r.until(() => announcements.isNotEmpty);
    await tester.pumpAndSettle();
    expect(announcements.single, startsWith('H2O[3] H2O[3] H2O[3]'));
    await r.close();
    handle.dispose();
  });

  testWidgets('paginado: ação de rolar da acessibilidade → 1 '
      'PositionSettled(accessibility)', (tester) async {
    final handle = tester.ensureSemantics();
    _captureAnnouncements(tester);
    final r = await _Rig.open(tester);
    await r.h.settle();
    expect(r.h.settles, isEmpty);
    final view = tester.getSemantics(find.byType(GalleyPagedView));
    view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
    await r.until(() => r.h.currentPage == const PageKey(0, 1, 0));
    await tester.pumpAndSettle();
    await r.h.drain();
    await tester.pumpAndSettle();
    await r.h.settle();
    expect(r.h.settles, hasLength(1));
    final s = r.h.settles.single;
    expect(s.origin, PageChangeOrigin.accessibility);
    expect(s.position, r.h.state.resumePosition);
    expect(s.progress, r.h.state.progress);
    await r.close();
    handle.dispose();
  });

  testWidgets('paginado rtl: scrollRight avança, scrollLeft volta', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final announcements = _captureAnnouncements(tester);
    final r = await _Rig.open(
      tester,
      spineAttrs: 'page-progression-direction="rtl"',
    );
    var view = tester.getSemantics(find.byType(GalleyPagedView));
    expect(
      view,
      isSemantics(hasScrollRightAction: true, hasScrollLeftAction: false),
    );
    view.owner!.performAction(view.id, SemanticsAction.scrollRight);
    await r.until(
      () =>
          r.h.currentPage == const PageKey(0, 1, 0) && announcements.isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(r.h.pageChanges.last.origin, PageChangeOrigin.accessibility);

    view = tester.getSemantics(find.byType(GalleyPagedView));
    view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
    await r.until(() => r.h.currentPage == const PageKey(0, 0, 0));
    await tester.pumpAndSettle();
    expect(r.h.pageChanges.last.origin, PageChangeOrigin.accessibility);
    await r.close();
    handle.dispose();
  });

  group('lado a lado: a página que abre é lida primeiro', () {
    const spread = GalleyLayout(mode: ReadingMode.spread, spreadGap: 20);

    for (final rtl in [false, true]) {
      testWidgets(rtl ? 'rtl (abre à direita)' : 'ltr', (tester) async {
        final handle = tester.ensureSemantics();
        final r = await _Rig.open(
          tester,
          layout: spread,
          spineAttrs: rtl ? 'page-progression-direction="rtl"' : '',
        );
        final opening = find.byWidgetPredicate(
          (w) => w is GalleyPage && w.snapshot?.key == const PageKey(0, 0, 0),
        );
        final closing = find.byWidgetPredicate(
          (w) => w is GalleyPage && w.snapshot?.key == const PageKey(0, 1, 0),
        );
        final open = _firstLine(
          tester.widget<GalleyPage>(opening).snapshot!.content,
        );
        final close = _firstLine(
          tester.widget<GalleyPage>(closing).snapshot!.content,
        );
        // A que abre está mesmo do lado certo.
        expect(
          tester.getRect(opening).left > tester.getRect(closing).left,
          rtl,
        );
        final order = [
          for (final n in tester.semantics.simulatedAccessibilityTraversal())
            if (n.label.startsWith('w')) n.label,
        ];
        expect(order, hasLength(2));
        expect(order[0], startsWith(open));
        expect(order[1], startsWith(close));
        await r.close();
        handle.dispose();
      });
    }
  });

  testWidgets('ações de virar: só a borda conhecida do livro as tira, não a '
      'vizinha ainda não montada', (tester) async {
    final handle = tester.ensureSemantics();
    final r = await _Rig.open(tester, chapters: 1);
    var view = tester.getSemantics(find.byType(GalleyPagedView));
    expect(r.h.state.isFirstPage, isTrue);
    expect(
      view,
      isSemantics(hasScrollLeftAction: true, hasScrollRightAction: false),
    );
    // Vai até a última página: lá, só voltar.
    for (var i = 0; i < 50 && !r.h.state.isLastPage; i++) {
      view = tester.getSemantics(find.byType(GalleyPagedView));
      final target = r.h.currentPage!.local + 1;
      view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
      await r.until(() => r.h.currentPage?.local == target);
      await tester.pumpAndSettle();
    }
    expect(r.h.state.isLastPage, isTrue);
    view = tester.getSemantics(find.byType(GalleyPagedView));
    expect(
      view,
      isSemantics(hasScrollLeftAction: false, hasScrollRightAction: true),
    );
    await r.close();
    handle.dispose();
  });

  testWidgets('snapshots retidos: depois de virar e de 50 fatias ociosas, '
      'a semântica das páginas montadas sai sem erro', (tester) async {
    final handle = tester.ensureSemantics();
    final r = await _Rig.open(tester, chapters: 5);
    for (var i = 0; i < 4; i++) {
      final view = tester.getSemantics(find.byType(GalleyPagedView));
      final target = r.h.currentPage!.local + 1;
      view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
      await r.until(() => r.h.currentPage?.local == target);
      await tester.pumpAndSettle();
    }
    for (var i = 0; i < 50; i++) {
      await r.h.driver.pump();
      await tester.pump();
    }
    final session = r.h.engine.session!;
    final pages = r.h.engine.pages!;
    var checked = 0;
    for (final k in session.mountedPages) {
      final s = pages.snapshotOf(k);
      if (s == null) continue;
      expect(pageSemanticsParts(s.content), isNotEmpty, reason: '$k');
      checked++;
    }
    expect(checked, greaterThanOrEqualTo(2));
    expect(
      tester.getSemantics(find.byType(GalleyPage)).label,
      startsWith(
        _firstLine(
          tester.widget<GalleyPage>(find.byType(GalleyPage)).snapshot!.content,
        ),
      ),
    );
    await r.close();
    handle.dispose();
  });

  group('links (Task 15)', () {
    /// Os nós de link abaixo de [root].
    List<SemanticsNode> links(SemanticsNode root) => [
      for (final n in _descendants(root))
        if (n.getSemanticsData().flagsCollection.isLink) n,
    ];

    Future<void> frames(WidgetTester tester, ControllerHarness h) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await h.drain();
      }
      await tester.pump();
    }

    testWidgets('paginado: cada link visível é filho da página (rótulo = '
        'texto, ação tap pelo mesmo caminho); rótulo da página igual', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.view
        ..physicalSize = const Size(_w, _h)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notes = (await tester.runAsync(notesSemanticAside))!;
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
      await h.openReady(notes.book);
      await frames(tester, h);

      final page = tester.widget<GalleyPage>(find.byType(GalleyPage));
      final content = page.snapshot!.content;
      final node = tester.getSemantics(find.byType(GalleyPage));
      expect(node.label, semanticsText(pageSemanticsParts(content)));
      final nodes = links(node);
      expect(nodes.map((n) => n.label), ['1', '2']);
      final one = nodes.first;
      expect(one.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(
        (one.attributedLabel.attributes.single as LocaleStringAttribute)
            .locale
            .languageCode,
        'pt',
      );
      // A caixa do nó é a da chamada na página.
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      final call = tree.elementById('r1')!;
      final rects = h.controller.rectsFor(
        DocumentPosition(0, call, 0),
        DocumentPosition(0, call + 2, 0),
      );
      expect(one.rect, rects.reduce((a, b) => a.expandToInclude(b)));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      one.owner!.performAction(one.id, SemanticsAction.tap);
      await frames(tester, h);
      final tapped = h.events.whereType<NoteTapped>().single.note;
      expect(tapped.referenceStart, DocumentPosition(0, call, 0));
      expect(tapped.target, DocumentPosition(0, tree.elementById('n1')!, 0));
      expect(
        h.events.whereType<ReaderInteraction>().last.kind,
        InteractionKind.accessibility,
      );
      final after = tester.getSemantics(find.byType(GalleyPage));
      expect(after.label, node.label);
      expect(links(after).map((n) => n.label), ['1', '2']);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });

    testWidgets('chamada dentro e em volta de sup: lida no lugar no rótulo '
        'da página, com nó e ação próprios', (tester) async {
      final handle = tester.ensureSemantics();
      tester.view
        ..physicalSize = const Size(_w, _h)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notes = (await tester.runAsync(
        () => notesBook({
          'cap1.xhtml':
              '<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> '
              'corria para o mar<a epub:type="noteref" href="#n2">'
              '<sup>2</sup></a>.</p>'
              '<aside epub:type="footnote" id="n1"><p>Um.</p></aside>'
              '<aside epub:type="footnote" id="n2"><p>Dois.</p></aside>',
        }),
      ))!;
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
      await h.openReady(notes.book);
      await frames(tester, h);

      final node = tester.getSemantics(find.byType(GalleyPage));
      expect(node.label, 'O rio1 corria para o mar2.');
      final nodes = links(node);
      expect(nodes.map((n) => n.label), ['1', '2']);
      for (final (i, id) in ['n1', 'n2'].indexed) {
        final n = nodes[i];
        expect(n.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        n.owner!.performAction(n.id, SemanticsAction.tap);
        await frames(tester, h);
        final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
        expect(
          h.events.whereType<NoteTapped>().last.note.target,
          DocumentPosition(0, tree.elementById(id)!, 0),
        );
      }

      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });

    testWidgets('link só com imagem: o alt é o rótulo; sem alt, sem nó', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final r = await _Rig.open(
        tester,
        chapters: 1,
        body: (_) =>
            '<p>Veja <a href="http://x"><img src="m.png" alt="Figura"/></a> '
            'e <a href="http://y"><img src="n.png"/></a>.</p>',
        extra: {'OEBPS/m.png': _png(40, 30), 'OEBPS/n.png': _png(40, 30)},
      );
      await frames(tester, r.h);
      final node = tester.getSemantics(find.byType(GalleyPage));
      final nodes = links(node);
      expect(nodes.map((n) => n.label), ['Figura']);
      expect(
        nodes.single.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      nodes.single.owner!.performAction(nodes.single.id, SemanticsAction.tap);
      await frames(tester, r.h);
      expect(
        r.h.events.whereType<ExternalLinkTapped>().single.uri,
        Uri.parse('http://x'),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await r.close();
      await tester.pump(const Duration(seconds: 11));
      handle.dispose();
    });

    testWidgets('rolagem: os links da faixa são filhos dela, deslocados com '
        'ela', (tester) async {
      final handle = tester.ensureSemantics();
      tester.view
        ..physicalSize = const Size(_w, _h)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notes = (await tester.runAsync(notesSemanticAside))!;
      final h = await _openScroll(tester, book: notes.book);
      final strip = [
        for (final n in _descendants(_root(tester)))
          if (n.label.startsWith('Capítulo 1')) n,
      ].single;
      final nodes = links(strip);
      expect(nodes.map((n) => n.label), ['1', '2']);
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      final call = tree.elementById('r2')!;
      final rects = h.controller.rectsFor(
        DocumentPosition(0, call, 0),
        DocumentPosition(0, call + 2, 0),
      );
      expect(nodes.last.rect, rects.reduce((a, b) => a.expandToInclude(b)));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      nodes.last.owner!.performAction(nodes.last.id, SemanticsAction.tap);
      await frames(tester, h);
      expect(
        h.events.whereType<NoteTapped>().single.note.referenceStart,
        DocumentPosition(0, call, 0),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });
  });

  for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
    testWidgets('${mode.name}: com o alvo de link, a ação de toque longo no '
        'link que leva a algum lugar', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await _Rig.open(
        tester,
        body: (i) => i > 0
            ? _words(i)
            : '<p>Veja <a href="http://x">o site</a>, <a href="#s2">a '
                  'seção</a> e <a href="fora.xhtml">lá fora</a>.</p>'
                  '<h2 id="s2">Seção</h2>${_words(0)}',
        layout: GalleyLayout(mode: mode),
      );
      Future<void> show(Set<LongPressTarget> targets) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: _w,
                height: _h,
                child: GalleyReader(
                  controller: r.h.controller,
                  longPressTargets: targets,
                ),
              ),
            ),
          ),
        );
        await r.h.drain();
        await tester.pump();
      }

      List<(String, bool, bool)> actions() => [
        for (final n in _descendants(
          tester.getSemantics(find.byType(GalleyReader)),
        ))
          if (n.getSemanticsData() case final d when d.flagsCollection.isLink)
            (
              d.label,
              d.hasAction(SemanticsAction.tap),
              d.hasAction(SemanticsAction.longPress),
            ),
      ];

      const off = [
        ('o site', true, false),
        ('a seção', true, false),
        ('lá fora', true, false),
      ];
      const on = [
        ('o site', true, true),
        ('a seção', true, true),
        ('lá fora', true, false),
      ];
      await show(const {});
      expect(actions(), off);
      r.h.events.clear();
      await show(const {LongPressTarget.link});
      expect(actions(), on);
      expect(r.h.events, isEmpty, reason: 'ligar não vira a página');

      tester.semantics.longPress(find.semantics.byLabel('a seção'));
      await r.h.drain();
      await tester.pump();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.accessibility),
        isA<LinkLongPressed>()
            .having((e) => e.link, 'link', isA<InternalLink>())
            .having((e) => e.link.text, 'texto', 'a seção')
            .having((e) => e.anchorRect.isEmpty, 'caixa vazia', isFalse),
      ]);
      r.h.events.clear();
      tester.semantics.tap(find.semantics.byLabel('o site'));
      await tester.pump();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.accessibility),
        isA<ExternalLinkTapped>(),
      ]);

      await show(const {});
      expect(actions(), off);
      await r.close();
      handle.dispose();
    });
  }

  testWidgets('rolagem: links que falham não derrubam o nó da faixa', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final h = await _openScroll(tester);
    final sliver = tester.allRenderObjects
        .whereType<RenderGalleyScrollSliver>()
        .single;
    final throwing = _ThrowingLinks();
    sliver.links = throwing;
    throwing.ping();
    await tester.pump();
    final strips = [
      for (final n in _descendants(_root(tester)))
        if (n.label.startsWith('w0x0')) n,
    ];
    expect(strips, hasLength(1));
    expect(throwing.calls, greaterThan(0));
    sliver.links = null;
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
    handle.dispose();
  });

  group('rolagem', () {
    Future<void> close(WidgetTester tester, ControllerHarness h) async {
      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    }

    /// Os nós das faixas (os que têm o texto de uma faixa).
    List<SemanticsNode> stripNodes(WidgetTester tester) => [
      for (final n in _descendants(_root(tester)))
        if (n.label.startsWith('w')) n,
    ];

    String textOf(ControllerHarness h, PageKey key) => semanticsText(
      pageSemanticsParts(h.engine.pages!.snapshotOf(key)!.content),
    );

    testWidgets('cada faixa visível é um nó com o texto dela', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await _openScroll(tester);
      final gen = h.engine.session!.generation;
      var nodes = stripNodes(tester);
      expect(nodes, hasLength(1));
      expect(nodes.single.label, textOf(h, PageKey(0, 0, gen)));
      expect(nodes.single.label, startsWith('w0x0 w0x1'));
      expect(
        (nodes.single.attributedLabel.attributes.single
                as LocaleStringAttribute)
            .locale
            .languageCode,
        'pt',
      );
      expect(nodes.single.rect, const Rect.fromLTWH(0, 0, _w, _h));

      tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position
          .jumpTo(300);
      await frames(tester, h);
      nodes = stripNodes(tester);
      expect(nodes, hasLength(2));
      expect(nodes[0].label, textOf(h, PageKey(0, 0, gen)));
      expect(nodes[0].rect.top, closeTo(-300, 1e-6));
      expect(nodes[1].label, textOf(h, PageKey(0, 1, gen)));
      expect(nodes[1].rect.top, closeTo(_h - 300, 1e-6));
      await close(tester, h);
      handle.dispose();
    });

    testWidgets('a rolagem pelas ações de rolar da vista troca de faixa '
        'com PageChanged(accessibility)', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await _openScroll(tester);
      final before = h.pageChanges.length;
      final scrollable = find.semantics.scrollable();
      // Cada ação rola 80% da altura: a segunda passa para a faixa 1.
      for (var i = 0; i < 2; i++) {
        tester.semantics.performAction(scrollable, SemanticsAction.scrollUp);
        await frames(tester, h);
      }
      final pixels = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position
          .pixels;
      expect(pixels, greaterThan(_h));
      expect(h.pageChanges.length, before + 1);
      expect(h.pageChanges.last.origin, PageChangeOrigin.accessibility);
      expect(h.pageChanges.last.page, 2);
      expect(
        h.events.whereType<ReaderInteraction>().last.kind,
        InteractionKind.accessibility,
      );

      // Sem ações duplicadas: um só nó rola.
      expect([
        for (final n in _descendants(_root(tester)))
          if (n.getSemanticsData().hasAction(SemanticsAction.scrollUp)) n,
      ], hasLength(1));

      // Um arraste de verdade depois volta a ser `gesture`.
      await tester.drag(find.byType(GalleyScrollView), const Offset(0, -700));
      await frames(tester, h);
      expect(h.pageChanges.last.origin, PageChangeOrigin.gesture);
      expect(
        h.events.whereType<ReaderInteraction>().last.kind,
        InteractionKind.scroll,
      );
      await close(tester, h);
      handle.dispose();
    });
  });

  testWidgets('rolagem: arrastar o polegar da barra é `gesture`, não '
      'acessibilidade (o `RawScrollbar` arrasta sem tipo de ponteiro)', (
    tester,
  ) async {
    final h = await _openScroll(tester, scrollbar: true);
    final before = h.pageChanges.length;
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    // O polegar, sempre visível (depois do esmaecimento de entrada), na
    // borda direita, no topo.
    await tester.pump(const Duration(seconds: 1));
    final g = await tester.startGesture(const Offset(_w - 3, 8));
    // O reconhecedor do polegar aceita a pressão depois do prazo dele.
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 15));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await frames(tester, h);
    expect(position.pixels, greaterThan(_h));
    expect(h.pageChanges.length, greaterThan(before));
    expect(h.pageChanges.last.origin, PageChangeOrigin.gesture);
    expect(
      h.events.whereType<ReaderInteraction>().last.kind,
      InteractionKind.scroll,
    );
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  test('localeOfLanguageTag', () {
    expect(localeOfLanguageTag(null), isNull);
    expect(localeOfLanguageTag(''), isNull);
    expect(localeOfLanguageTag('pt-BR'), const Locale('pt', 'BR'));
    expect(
      localeOfLanguageTag('zh_hant_tw'),
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
    );
    expect(localeOfLanguageTag('en-x-private'), const Locale('en'));
    expect(localeOfLanguageTag('123'), isNull);
  });
}

/// A vista de rolagem aberta e assentada; com [scrollbar], o polegar da
/// barra sempre visível.
Future<ControllerHarness> _openScroll(
  WidgetTester tester, {
  bool scrollbar = false,
  EpubBook? book,
}) async {
  book ??= (await tester.runAsync(
    () => readerBook(css: kRigCss, body: _words),
  ))!;
  final h = ControllerHarness(
    layout: const GalleyLayout(mode: ReadingMode.scroll),
  )..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: _h,
          child: ScrollConfiguration(
            behavior: scrollbar
                ? const _VisibleThumb()
                : const ScrollBehavior(),
            child: GalleyScrollView(controller: h.controller),
          ),
        ),
      ),
    ),
  );
  await h.openReady(book);
  await frames(tester, h);
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

/// Barra de rolagem com o polegar sempre visível (como no desktop).
class _VisibleThumb extends ScrollBehavior {
  const _VisibleThumb();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => RawScrollbar(
    controller: details.controller,
    thumbVisibility: true,
    child: child,
  );
}

/// Quadros e fatias até assentar.
Future<void> frames(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pump();
}

/// Links que sempre lançam (a consulta da sessão falhou).
final class _ThrowingLinks extends ChangeNotifier implements PageLinkSemantics {
  int calls = 0;

  @override
  List<PageLinkNode> linksOf(PageKey key) {
    calls++;
    throw StateError('falha de teste');
  }

  void ping() => notifyListeners();
}
