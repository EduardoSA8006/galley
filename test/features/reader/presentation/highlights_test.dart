// Marcações (Task 12): `controller.highlights` desenhadas pelo Galley nas
// páginas (só as camadas repintam), toque com sobreposição
// (`HighlightTapped`), ajuste preguiçoso ao texto do capítulo com
// `reading.positionOutOfText` e `controller.textBetween`.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/presentation/marks_painter.dart';

import '../../../support/controller_harness.dart';
import '../../../support/paint_fixture.dart' show Pixels;
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;
const int _yellow = 0x66FFEB3B;
const int _blue = 0xFF1E88E5;

final GlobalKey _boundaryKey = GlobalKey();

/// Capítulo 0 com os nós dos testes; os outros, um parágrafo comprido.
String _body(int spine) => spine == 0
    ? '<p><span>Um</span> dois <span>três</span> quatro</p>'
          '<aside style="display: none">oculto aqui</aside>'
          '<p>um<br/>cinco</p>'
          '<p>${wordsForLines(10)}</p>'
    : '<p>${wordsForLines(60)}</p>';

Future<EpubBook> _book(WidgetTester tester, {int chapters = 3}) async =>
    (await tester.runAsync(
      () => readerBook(chapters: chapters, css: kRigCss, body: _body),
    ))!;

/// O leitor aberto, com os toques que chegaram ao `onTap`.
final class _Rig {
  _Rig(this.h, this.taps);
  final ControllerHarness h;
  final List<Offset> taps;

  GalleyController get c => h.controller;
}

Future<_Rig> _open(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final taps = <Offset>[];
  final h = ControllerHarness(layout: layout)..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: _boundaryKey,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _w,
            height: _h,
            child: GalleyReader(controller: h.controller, onTap: taps.add),
          ),
        ),
      ),
    ),
  );
  await h.openReady(book);
  await _settle(tester, h);
  expect(h.state.status, isA<ReaderReady>());
  return _Rig(h, taps);
}

Future<void> _settle(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pump();
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

DocumentTree _tree(ControllerHarness h, int spine) =>
    readerPaginatorOf(h.controller)!.treeOf(spine)!;

int _textNode(DocumentTree tree, String text) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(text)) {
      return n;
    }
  }
  throw StateError('nó "$text" não encontrado');
}

int _element(DocumentTree tree, String name) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == name) {
      return n;
    }
  }
  throw StateError('<$name> não encontrado');
}

/// O que a página na tela desenha de marcações: as do capítulo dela que
/// cruzam o intervalo dela.
List<Highlight> _drawn(ControllerHarness h) {
  final session = h.engine.session!;
  final key = session.currentPage!;
  final content = h.engine.pages!.snapshotOf(key)!.content;
  final range = drawnRangeOf(content)!;
  return session.marks.drawable(key.spine, range.start, range.end);
}

List<String> _outOfText(ControllerHarness h) => [
  for (final d in h.diagnostics(DiagnosticCodes.readingPositionOutOfText))
    d.message,
];

Future<Pixels> _pixels(WidgetTester tester) async {
  final boundary =
      _boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      return await Pixels.of(image);
    } finally {
      image.dispose();
    }
  }))!;
}

/// Pixels da cor [argb] na faixa do sublinhado de [r].
int _underlineInk(Pixels px, Rect r, int argb) =>
    px.count(Rect.fromLTRB(r.left, r.bottom - 4, r.right, r.bottom + 1), argb);

Highlight _hl(
  String id,
  DocumentPosition a,
  DocumentPosition b, {
  int color = _yellow,
  bool underline = false,
}) => Highlight(
  id: id,
  start: a,
  end: b,
  style: underline
      ? HighlightStyle.underline(color)
      : HighlightStyle.background(color),
);

void main() {
  testWidgets('toque sobreposto: HighlightTapped com a mais recente '
      'primeiro e âncora da primeira; fora → onTap', (tester) async {
    final r = await _open(tester, await _book(tester));
    final tree = _tree(r.h, 0);
    final um = _textNode(tree, 'Um');
    final dois = _textNode(tree, ' dois');
    final tres = _textNode(tree, 'três');
    final h1 = _hl(
      'h1',
      DocumentPosition(0, um, 0),
      DocumentPosition(0, tres, 4),
    );
    final h2 = _hl(
      'h2',
      DocumentPosition(0, dois, 1),
      DocumentPosition(0, dois, 5),
      underline: true,
      color: _blue,
    );
    r.c.highlights = [h1, h2];
    expect(r.c.highlights, [h1, h2]);
    await tester.pump();

    final rects = r.c.rectsFor(h2.start, h2.end);
    expect(rects, isNotEmpty);
    await tester.tapAt(rects.first.center);
    await tester.pumpAndSettle();
    final tapped = r.h.events.whereType<HighlightTapped>().toList();
    expect(tapped, hasLength(1));
    expect(tapped.single.ids, ['h2', 'h1']);
    expect(
      tapped.single.anchorRect,
      r.h.engine.session!.unionRect(h2.start, h2.end),
    );
    expect(
      tapped.single.anchorRect,
      rects.reduce((a, b) => a.expandToInclude(b)),
    );
    expect(r.taps, isEmpty);

    await tester.tapAt(const Offset(_w / 2, _h - 30));
    await tester.pumpAndSettle();
    expect(r.taps, hasLength(1));
    expect(r.h.events.whereType<HighlightTapped>(), hasLength(1));
    // Fora da vista: Rect.zero.
    expect(
      r.h.engine.session!.unionRect(
        const DocumentPosition(2, 0, 0),
        const DocumentPosition(2, 1, 0),
      ),
      Rect.zero,
    );
    await _close(tester, r.h);
  });

  testWidgets('ajuste preguiçoso: nada no setter; o capítulo chega → '
      'ajustada e 1 aviso; voltar e ir de novo → nenhum novo', (tester) async {
    final r = await _open(tester, await _book(tester, chapters: 12));
    // O livro inteiro foi paginado; o raiz guarda só os últimos.
    expect(r.h.engine.readings!.peek(2), isNull);
    r.c.highlights = [
      _hl(
        'n',
        const DocumentPosition(2, 0, 0),
        const DocumentPosition(2, 99999, 0),
      ),
    ];
    expect(_outOfText(r.h), isEmpty);

    await r.h.run(() => r.c.goToSpine(2));
    await _settle(tester, r.h);
    expect(r.h.currentPage?.spine, 2);
    final text = r.h.engine.readings!.peek(2)!.text;
    final drawn = _drawn(r.h);
    expect(drawn, hasLength(1));
    expect(drawn.single.start, text.positionAt(0));
    expect(drawn.single.end, text.end);
    expect(_outOfText(r.h), hasLength(1));
    expect(_outOfText(r.h).single, contains('n'));

    await r.h.run(() => r.c.goToSpine(0));
    await _settle(tester, r.h);
    await r.h.run(() => r.c.goToSpine(2));
    await _settle(tester, r.h);
    expect(_drawn(r.h), hasLength(1));
    expect(_outOfText(r.h), hasLength(1));
    await _close(tester, r.h);
  });

  testWidgets('bordas: fim no capítulo seguinte → até o fim do capítulo; '
      'start == end → nada, sem aviso; início no aside oculto → ajustado e '
      '1 aviso', (tester) async {
    final r = await _open(tester, await _book(tester));
    final tree = _tree(r.h, 0);
    final um = _textNode(tree, 'Um');
    final dois = _textNode(tree, ' dois');
    final oculto = _textNode(tree, 'oculto');
    final umBr = _textNode(tree, 'um');
    final cinco = _textNode(tree, 'cinco');
    r.c.highlights = [
      _hl(
        'seguinte',
        DocumentPosition(0, um, 0),
        const DocumentPosition(1, 0, 0),
      ),
      _hl('vazia', DocumentPosition(0, dois, 2), DocumentPosition(0, dois, 2)),
      _hl(
        'oculta',
        DocumentPosition(0, oculto, 3),
        DocumentPosition(0, cinco, 2),
      ),
    ];
    await tester.pump();
    final text = r.h.engine.readings!.peek(0)!.text;
    final drawn = {for (final h in _drawn(r.h)) h.id: h};
    expect(drawn.keys, unorderedEquals(['seguinte', 'oculta']));
    expect(drawn['seguinte']!.start, DocumentPosition(0, um, 0));
    expect(drawn['seguinte']!.end, text.end);
    expect(drawn['oculta']!.start, DocumentPosition(0, umBr, 0));
    expect(drawn['oculta']!.end, DocumentPosition(0, cinco, 2));
    final warned = _outOfText(r.h);
    expect(warned, hasLength(2));
    expect(warned.where((m) => m.contains('seguinte')), hasLength(1));
    expect(warned.where((m) => m.contains('oculta')), hasLength(1));
    expect(warned.where((m) => m.contains('vazia')), isEmpty);
    await _close(tester, r.h);
  });

  testWidgets('textBetween: o texto entre dois nós; (br, 1) = (br, 0); '
      'capítulo fora do cache pede o texto; capítulos diferentes → '
      'ArgumentError na chamada; dispose → BookClosedException', (
    tester,
  ) async {
    final r = await _open(tester, await _book(tester, chapters: 12));
    final tree = _tree(r.h, 0);
    final um = _textNode(tree, 'Um');
    final tres = _textNode(tree, 'três');
    final br = _element(tree, 'br');
    final cinco = _textNode(tree, 'cinco');
    Future<String> between(DocumentPosition a, DocumentPosition b) async =>
        (await tester.runAsync(() => r.c.textBetween(a, b)))!;

    expect(
      await between(DocumentPosition(0, um, 0), DocumentPosition(0, tres, 4)),
      'Um dois três',
    );
    expect(
      await between(DocumentPosition(0, br, 1), DocumentPosition(0, cinco, 5)),
      await between(DocumentPosition(0, br, 0), DocumentPosition(0, cinco, 5)),
    );

    // O livro inteiro foi paginado; o raiz guarda só os últimos.
    expect(r.h.engine.readings!.peek(2), isNull);
    final far = await between(
      const DocumentPosition(2, 0, 0),
      const DocumentPosition(2, 99999, 0),
    );
    expect(far, startsWith('aaaa aaaa'));
    expect(r.h.source.readingCalls.map((c) => c.spine), contains(2));

    expect(
      () => r.c.textBetween(
        const DocumentPosition(0, 0, 0),
        const DocumentPosition(1, 0, 0),
      ),
      throwsArgumentError,
    );

    // Durante: o capítulo 3 ainda não veio quando o controller é
    // descartado.
    expect(r.h.engine.readings!.peek(3), isNull);
    Object? error;
    var completed = false;
    r.c
        .textBetween(
          const DocumentPosition(3, 0, 0),
          const DocumentPosition(3, 9, 0),
        )
        .then<void>(
          (_) {},
          onError: (Object e) {
            error = e;
          },
        )
        .whenComplete(() => completed = true);
    r.c.dispose();
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 20 && !completed; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(error, isA<BookClosedException>());
    await tester.runAsync(
      () => expectLater(
        r.c.textBetween(
          const DocumentPosition(0, 0, 0),
          const DocumentPosition(0, 1, 0),
        ),
        throwsA(isA<BookClosedException>()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('textBetween: início no aside oculto → texto cortado e um '
      'aviso reading.positionOutOfText por chamada; sem corte, sem aviso', (
    tester,
  ) async {
    final r = await _open(tester, await _book(tester));
    final tree = _tree(r.h, 0);
    final oculto = _textNode(tree, 'oculto');
    final um = _textNode(tree, 'Um');
    final tres = _textNode(tree, 'três');
    final cinco = _textNode(tree, 'cinco');
    Future<String> between(DocumentPosition a, DocumentPosition b) async {
      final text = (await tester.runAsync(() => r.c.textBetween(a, b)))!;
      await _settle(tester, r.h);
      return text;
    }

    expect(_outOfText(r.h), isEmpty);
    expect(
      await between(DocumentPosition(0, um, 0), DocumentPosition(0, tres, 4)),
      'Um dois três',
    );
    expect(_outOfText(r.h), isEmpty);
    expect(
      await between(
        DocumentPosition(0, oculto, 3),
        DocumentPosition(0, cinco, 2),
      ),
      'um\nci',
    );
    expect(_outOfText(r.h), hasLength(1));
    // As duas pontas no aside oculto: um aviso só para a chamada.
    expect(
      await between(
        DocumentPosition(0, oculto, 1),
        DocumentPosition(0, oculto, 6),
      ),
      '',
    );
    expect(_outOfText(r.h), hasLength(2));
    // Pontas invertidas e no texto: trocar não é corte, sem aviso.
    expect(
      await between(DocumentPosition(0, tres, 4), DocumentPosition(0, um, 0)),
      'Um dois três',
    );
    expect(_outOfText(r.h), hasLength(2));
    await _close(tester, r.h);
  });

  testWidgets('paginado: trocar highlights não regrava o Picture e o '
      'sublinhado aparece', (tester) async {
    final r = await _open(tester, await _book(tester));
    final tree = _tree(r.h, 0);
    final dois = _textNode(tree, ' dois');
    final h = _hl(
      'u',
      DocumentPosition(0, dois, 1),
      DocumentPosition(0, dois, 5),
      underline: true,
      color: _blue,
    );
    final rect = r.c.rectsFor(h.start, h.end).single;
    expect(_underlineInk(await _pixels(tester), rect, _blue), 0);
    final records = r.h.engine.pictures!.recordCount;
    r.c.highlights = [h];
    await tester.pump();
    expect(r.h.engine.pictures!.recordCount, records);
    expect(_underlineInk(await _pixels(tester), rect, _blue), greaterThan(0));
    r.c.highlights = const [];
    await tester.pump();
    expect(r.h.engine.pictures!.recordCount, records);
    expect(_underlineInk(await _pixels(tester), rect, _blue), 0);
    await _close(tester, r.h);
  });

  testWidgets('rolagem: a faixa repinta com a marcação nova sem regravar o '
      'Picture', (tester) async {
    final r = await _open(
      tester,
      await _book(tester),
      layout: const GalleyLayout(mode: ReadingMode.scroll),
    );
    final tree = _tree(r.h, 0);
    final dois = _textNode(tree, ' dois');
    final h = _hl(
      'u',
      DocumentPosition(0, dois, 1),
      DocumentPosition(0, dois, 5),
      underline: true,
      color: _blue,
    );
    final rect = r.c.rectsFor(h.start, h.end).single;
    expect(_underlineInk(await _pixels(tester), rect, _blue), 0);
    final records = r.h.engine.pictures!.recordCount;
    r.c.highlights = [h];
    await tester.pump();
    expect(r.h.engine.pictures!.recordCount, records);
    expect(_underlineInk(await _pixels(tester), rect, _blue), greaterThan(0));

    // O toque na rolagem também vai à marcação.
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(r.h.events.whereType<HighlightTapped>().map((e) => e.ids), [
      ['u'],
    ]);
    expect(r.taps, isEmpty);
    await _close(tester, r.h);
  });
}
