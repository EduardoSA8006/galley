// O `GalleyTableView`: a tabela inteira na largura de que ela precisa, os
// toques que são do app, o que fica no `placeholder` e as trocas (tema,
// letra, tela, livro) com a vista aberta. Todo cenário termina sem parágrafo
// medido nem de pintura vivo.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/fragment/fragment_view.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/table/galley_table_view.dart';
import 'package:galley/src/features/reader/presentation/table/reader_table.dart';
import 'package:galley/src/features/reader/presentation/table/table_waiting.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart';
import '../../../support/reader_fixture.dart';

const Key _placeholder = Key('placeholder');

const String _css =
    'body{margin:0} p{margin:0} table{border-spacing:0} td{padding:0}';

/// [n] palavras, todas diferentes.
String _words(int n, String prefix) =>
    [for (var i = 0; i < n; i++) '$prefix$i'].join(' ');

/// Medidor falso que falha ao medir enquanto [broken].
final class _Measurer implements TextMeasurer {
  _Measurer({this.microsPerChar = 1});

  final double microsPerChar;
  late final FakeTextMeasurer inner;
  bool broken = false;

  /// Falha só no layout, com a largura já escolhida: medir passa.
  bool brokenLayout = false;
  int calls = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    calls++;
    return broken || brokenLayout && width.isFinite
        ? throw StateError('quebrou')
        : inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}

final class _Rig {
  _Rig(this.tester, this.h, this.measurer, this.paint, this.book);

  final WidgetTester tester;
  final ControllerHarness h;
  final _Measurer measurer;
  final CountingPaintFactory paint;
  final EpubBook book;

  static Future<_Rig> open(
    WidgetTester tester,
    String body, {
    String css = '',
    int chapters = 1,
    double microsPerChar = 1,
    bool raw = false,
  }) async {
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: chapters,
        css: '$_css $css',
        body: (i) => i == 0 ? body : '<p id="outro">Outro.</p>',
      ),
    ))!;
    final measurer = _Measurer(microsPerChar: microsPerChar);
    final paint = CountingPaintFactory();
    final h = ControllerHarness(
      measurer: measurer,
      paintFactory: paint,
      trackMeasurer: true,
      raw: raw,
    )..settler = tester.pump;
    measurer.inner = FakeTextMeasurer(
      clock: h.clock,
      microsPerChar: microsPerChar,
    );
    await h.openReady(book, width: 340 + 48, height: 600);
    await h.drain();
    return _Rig(tester, h, measurer, paint, book);
  }

  double get page => h.engine.shownLayoutConfig!.pageWidth;

  Future<int> _node(String id, {int spine = 0}) async => (await tester.runAsync(
    () async => (await parseDocument(
      book,
      readerChapterPath(spine),
    )).tree.elementById(id)!,
  ))!;

  Future<ReaderTable> table(
    String id, {
    String? fingerprint,
    String? href = 'OEBPS/ch0.xhtml',
  }) async => ReaderTable(
    position: DocumentPosition(0, await _node(id), 0, href: href),
    naturalWidth: 0,
    isSqueezed: false,
    bookFingerprint: fingerprint ?? book.contentFingerprint,
  );

  GalleyTableView view(
    ReaderTable table, {
    Key? key,
    Set<LongPressTarget> longPressTargets = const {},
  }) => GalleyTableView(
    key: key,
    controller: h.controller,
    table: table,
    longPressTargets: longPressTargets,
    placeholder: const SizedBox(key: _placeholder, width: 7, height: 7),
  );

  Future<void> pump(Widget child) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
  );

  /// Como o app monta: sem limite de largura.
  Future<void> pumpFree(Widget child) =>
      pump(InteractiveViewer(constrained: false, minScale: 0.1, child: child));

  Future<void> frame() async {
    await tester.pump();
    await h.driver.pump();
  }

  Future<void> until(bool Function() test) async {
    for (var i = 0; !test(); i++) {
      if (i > 2000) fail('não chegou lá em 2000 quadros');
      await frame();
    }
  }

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  Future<void> show(Widget child) async {
    await pumpFree(child);
    await settle();
  }

  List<PageSnapshot> strips([Finder? of]) => [
    for (final p in tester.widgetList<GalleyPage>(
      of == null
          ? find.byType(GalleyPage)
          : find.descendant(of: of, matching: find.byType(GalleyPage)),
    ))
      p.snapshot!,
  ];

  String get text => [
    for (final s in strips())
      for (final p in s.content.paragraphs) p.spec.text,
  ].join(' ');

  double get width => tester.getSize(find.byType(GalleyTableView)).width;

  bool get waiting => find.byKey(_placeholder).evaluate().isNotEmpty;

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(paint.live, 0, reason: 'parágrafos de pintura');
    expect((h.measurer as TrackingMeasurer).live, 0, reason: 'medidos');
  }
}

/// Uma linha de [a] e [b] palavras de uma letra e um número.
String _wide(int a, int b) =>
    '<p>Antes.</p><table id="t"><tr><td>${_words(a, 'a')}</td>'
    '<td>${_words(b, 'b')}</td></tr></table><p>Depois.</p>';

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
  ),
);

void main() {
  testWidgets('só a tabela, com todas as palavras, também da célula alta com '
      'float', (tester) async {
    final r = await _Rig.open(
      tester,
      '<p>Antes.</p><table id="t"><caption>legenda</caption><tr>'
      '<td><div style="float:left;width:90px">${_words(150, 'f')}</div>'
      '${_words(300, 'c')}</td><td>${_words(3, 'd')}</td></tr></table>'
      '<p>Depois.</p>',
    );
    await r.show(r.view(await r.table('t')));
    final shown = r.text.split(RegExp(r'\s+')).toSet();
    final wanted = [
      'legenda',
      ..._words(150, 'f').split(' '),
      ..._words(300, 'c').split(' '),
      ..._words(3, 'd').split(' '),
    ];
    expect(shown, containsAll(wanted));
    expect(shown, isNot(contains('Antes.')));
    expect(shown, isNot(contains('Depois.')));
    expect(r.strips().length, greaterThan(1));
    await r.close();
  });

  testWidgets(
    'largura: da tabela, entre a área de texto e 2,5 páginas; o limite do '
    'app vale',
    (tester) async {
      // Palavras de 2 letras a 8 px: n palavras têm 24n − 8 px.
      for (final (a, b, width) in [
        (5, 5, 340.0),
        (10, 10, 464.0),
        (90, 10, 970.0),
      ]) {
        final r = await _Rig.open(
          tester,
          _wide(a, b).replaceAll(RegExp('(?<=[ab])[0-9]+'), 'x'),
        );
        await r.show(r.view(await r.table('t')));
        expect(r.page, 388);
        expect(r.width, width, reason: '$a, $b');
        expect(r.strips().first.pageSize.width, width);
        await r.pump(SizedBox(width: 300, child: r.view(await r.table('t'))));
        await r.settle();
        expect(r.width, 300);
        await r.close();
      }
    },
  );

  testWidgets('letra maior: a largura acompanha, sem piscar', (tester) async {
    final r = await _Rig.open(tester, _wide(12, 12));
    await r.show(r.view(await r.table('t')));
    final before = r.width;
    final shown = r.strips().first;
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.5),
    );
    await r.until(() {
      expect(r.waiting, isFalse);
      return !identical(r.strips().first, shown);
    });
    await r.settle();
    expect(r.width, closeTo(before * 1.5, 1));
    await r.close();
  });

  testWidgets('a tela gira: a vista vai à largura da página nova, sem piscar', (
    tester,
  ) async {
    final r = await _Rig.open(tester, _wide(5, 5));
    await r.show(r.view(await r.table('t')));
    expect(r.width, 340);
    r.h.controller.engineAttach(700, 340);
    await r.until(() {
      expect(r.waiting, isFalse);
      return r.width == 652;
    });
    await r.settle();
    expect(r.width, 652);
    await r.close();
  });

  testWidgets('tema novo: o conteúdo antigo fica até o novo; o layout e o '
      'fragmento são os mesmos', (tester) async {
    final r = await _Rig.open(tester, _wide(12, 12));
    await r.show(r.view(await r.table('t')));
    final before = r.strips().first;
    r.h.controller.preferences = _dark;
    var frames = 0;
    await r.until(() {
      frames++;
      expect(r.waiting, isFalse);
      return !identical(r.strips().first, before);
    });
    expect(frames, greaterThan(1));
    expect(r.strips().first.content, same(before.content));
    expect(r.strips().first.paintContext!.fallbackBackground, 0xFF101010);
    expect(r.h.source.tableCalls, hasLength(1));
    await r.close();
  });

  testWidgets('letra trocada no meio do pedido e no meio da medida: aparece '
      'só o estilo novo', (tester) async {
    final r = await _Rig.open(tester, _wide(40, 40), microsPerChar: 200);
    final table = await r.table('t');
    final gate = r.h.source.holdTable = Completer<void>();
    await r.pumpFree(r.view(table));
    await r.frame();
    expect(r.h.source.tableCalls, hasLength(1));
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.25),
    );
    for (var i = 0; i < 20; i++) {
      await r.frame();
    }
    r.h.source.holdTable = null;
    gate.complete();
    await r.until(() => r.h.source.tableCalls.length == 2);
    await r.frame();
    expect(r.waiting, isTrue);
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(2),
    );
    await r.until(() => !r.waiting);
    await r.settle();
    expect(
      r.strips().first.content.paragraphs.first.spec.runs.first.style.fontSize,
      32,
    );
    await r.close();
  });

  group('toques', () {
    const body =
        '<p id="alvo">Alvo.</p><table id="t"><tr>'
        '<td>antes <a href="#alvo" id="l">elo comprido</a></td>'
        '<td>depois</td></tr></table>';

    testWidgets('fora de link são do app; no link, só da vista', (
      tester,
    ) async {
      final r = await _Rig.open(tester, body);
      final semantics = tester.ensureSemantics();
      var taps = 0;
      var doubles = 0;
      final table = await r.table('t');
      await r.show(GestureDetector(onTap: () => taps++, child: r.view(table)));
      r.h.events.clear();
      final at = tester.getTopLeft(find.byType(GalleyTableView));
      final strip = r.strips().single;
      final line = strip.content.paragraphs.first;
      final inner = r.width / 2; // a tabela fica no meio da vista
      expect(line.spec.text, 'antes elo comprido');
      final link = find.semantics.byLabel('elo comprido');
      final node = link.evaluate().single;
      final rect = MatrixUtils.transformRect(
        node.transform ?? Matrix4.identity(),
        node.rect,
      );
      expect(rect.width, 12 * 8);

      // Vazio ao lado da tabela e texto fora do link.
      await tester.tapAt(at + const Offset(1, 1));
      await tester.tapAt(at + Offset(inner + 90, 8));
      await r.settle();
      expect(taps, 2);
      expect(r.h.events, isEmpty);

      await tester.tapAt(at + rect.center);
      await r.settle();
      expect(taps, 2);
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.tap),
        isA<InternalLinkTapped>()
            .having((e) => e.fromNote, 'nota', isFalse)
            .having((e) => e.fromTable, 'tabela', isTrue),
      ]);

      // O leitor de tela segue o link.
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      // Com toque duplo do app em volta, o par fora do link é dele.
      await r.show(
        GestureDetector(onDoubleTap: () => doubles++, child: r.view(table)),
      );
      await tester.tapAt(at + const Offset(1, 1));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(at + const Offset(1, 1));
      await r.settle();
      expect(doubles, 1);
      semantics.dispose();
      await r.close();
    });
  });

  group('placeholder, sem exceção:', () {
    testWidgets('antes de pronta', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      await r.pumpFree(r.view(await r.table('t')));
      expect(r.waiting, isTrue);
      await r.settle();
      expect(r.waiting, isFalse);
      await r.close();
    });

    testWidgets('sem livro aberto e com o controller descartado', (
      tester,
    ) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final table = await r.table('t');
      final other = ControllerHarness()..settler = tester.pump;
      await r.show(
        GalleyTableView(
          controller: other.controller,
          table: table,
          placeholder: const SizedBox(key: _placeholder),
        ),
      );
      expect(r.waiting, isTrue);
      await tester.pumpWidget(const SizedBox());
      other.controller.dispose();
      await r.pumpFree(
        GalleyTableView(
          controller: other.controller,
          table: table,
          placeholder: const SizedBox(key: _placeholder),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(r.waiting, isTrue);
      await r.close();
    });

    testWidgets('livro trocado, com uma tabela no mesmo lugar', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final table = await r.table('t');
      await r.show(r.view(table));
      expect(r.waiting, isFalse);
      final other = (await tester.runAsync(
        () => readerBook(chapters: 1, css: _css, body: (_) => _wide(6, 6)),
      ))!;
      await r.h.openReady(other);
      await r.settle();
      expect(r.waiting, isTrue);
      expect(find.byType(GalleyPage), findsNothing);
      // De volta ao livro dela, aparece de novo.
      await r.h.openReady(r.book);
      await r.settle();
      expect(r.waiting, isFalse);
      await r.close();
    });

    testWidgets('ReaderTable do app: `href` que não existe, nó que não é '
        'tabela, posição absurda; sem impressão, a certa vale', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5), chapters: 2);
      final node = (await r.table('t')).position.node;
      ReaderTable app(int spine, int node, {String? href}) => ReaderTable(
        position: DocumentPosition(spine, node, 0, href: href),
        naturalWidth: 0,
        isSqueezed: false,
      );
      for (final (i, table) in [
        app(0, node, href: 'nada.xhtml'),
        app(0, 1),
        app(0, -1),
        app(0, 1 << 40),
        app(7, node),
        app(-1, node),
        app(1, node, href: 'OEBPS/ch1.xhtml'),
      ].indexed) {
        await r.show(r.view(table));
        expect(r.waiting, isTrue, reason: '$i');
        expect(tester.takeException(), isNull, reason: '$i');
      }
      // O `href` manda sobre o índice.
      await r.show(const SizedBox());
      await r.show(r.view(app(1, node, href: 'OEBPS/ch0.xhtml')));
      expect(r.waiting, isFalse);
      expect(r.strips().first.key.spine, 0);
      await r.close();
    });

    testWidgets('o worker falha', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      r.h.source.tableError = StateError('caiu');
      await r.show(r.view(await r.table('t')));
      expect(r.waiting, isTrue);
      expect(r.h.source.tableCalls, hasLength(1), reason: 'sem laço');
      await r.close();
    });

    testWidgets('a medida falha: um diagnóstico, que diz tabela; com '
        'conteúdo na tela, ele fica', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final table = await r.table('t');
      r.measurer.broken = true;
      await r.show(r.view(table));
      expect(r.waiting, isTrue);
      expect(
        [
          for (final d in r.h.diagnostics(DiagnosticCodes.readerLayoutFailed))
            d.message,
        ],
        ['Failed to lay out the table: Bad state: quebrou'],
      );
      expect(r.h.source.tableCalls, hasLength(1), reason: 'sem laço');
      r.measurer.broken = false;
      await r.close();
    });
  });

  for (final own in [true, false]) {
    testWidgets('o layout falha na primeira abertura, com a medida boa: '
        '${own ? 'o placeholder do app fica' : 'o indicador some'}, sem laço; '
        'a próxima troca tenta de novo', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final table = await r.table('t');
      r.measurer.brokenLayout = true;
      await r.show(
        own
            ? r.view(table)
            : GalleyTableView(controller: r.h.controller, table: table),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(r.waiting, own);
      expect(find.byType(TableWaiting), findsOneWidget);
      expect(find.byType(TableSpinner), findsNothing);
      expect(
        tester.getSize(find.byType(GalleyTableView)).height,
        greaterThan(0),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(r.h.source.tableCalls, hasLength(1), reason: 'sem laço');
      // A falha do layout e a do layout simples: uma tentativa.
      expect(
        r.h.diagnostics(DiagnosticCodes.layoutInternalError),
        hasLength(2),
      );

      r.measurer.brokenLayout = false;
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.25),
      );
      await r.settle();
      expect(find.byType(TableWaiting), findsNothing);
      expect(r.strips(), isNotEmpty);
      await r.close();
    });
  }

  group('errorBuilder:', () {
    const error = Key('erro');
    const waiting = SizedBox(key: _placeholder);
    bool shows(Key key) => find.byKey(key).evaluate().isNotEmpty;
    GalleyTableView view(GalleyController c, ReaderTable table) =>
        GalleyTableView(
          controller: c,
          table: table,
          placeholder: waiting,
          errorBuilder: (_) => const SizedBox.expand(key: error),
        );

    for (final fault in ['worker', 'medida', 'layout', 'outro livro']) {
      testWidgets('$fault: na espera, o placeholder; na falha, o do app, na '
          'área visível; a próxima troca tenta de novo', (tester) async {
        final r = await _Rig.open(tester, _wide(5, 5));
        final table = await r.table(
          't',
          fingerprint: fault == 'outro livro' ? 'outro' : null,
        );
        if (fault == 'worker') r.h.source.tableError = StateError('caiu');
        if (fault == 'medida') r.measurer.broken = true;
        if (fault == 'layout') r.measurer.brokenLayout = true;
        await r.pumpFree(view(r.h.controller, table));
        expect((shows(_placeholder), shows(error)), (true, false));
        await r.settle();
        expect((shows(_placeholder), shows(error)), (false, true));
        expect(tester.getSize(find.byKey(error)), const Size(800, 600));
        expect(tester.binding.hasScheduledFrame, isFalse);

        r.h.source.tableError = null;
        r.measurer
          ..broken = false
          ..brokenLayout = false;
        r.h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.25),
        );
        await r.until(() => shows(_placeholder));
        expect(shows(error), isFalse);
        await r.settle();
        expect(shows(_placeholder), isFalse);
        expect(shows(error), fault == 'outro livro');
        await r.close();
      });
    }

    testWidgets('sem livro, a falha; com ele abrindo, a espera; depois, a '
        'tabela; com ele fechado, a falha', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final table = await r.table('t');
      final h = ControllerHarness()..settler = tester.pump;
      await r.show(view(h.controller, table));
      expect((shows(_placeholder), shows(error)), (false, true));
      // Antes de o leitor medir a área, o livro ainda não está montado.
      final opening = h.controller.open(r.book);
      await tester.pump();
      expect(h.state.status, isA<ReaderOpening>());
      expect(readerNoteKitOf(h.controller), isNull);
      expect((shows(_placeholder), shows(error)), (true, false));
      h.controller.engineAttach(388, 600);
      await tester.pump();
      expect((shows(_placeholder), shows(error)), (true, false));
      for (var i = 0; i < 200 && !shows(error); i++) {
        await tester.pump();
        await h.driver.pump();
        if (find.byType(GalleyPage).evaluate().isNotEmpty) break;
      }
      await opening;
      expect((shows(_placeholder), shows(error)), (false, false));
      h.controller.dispose();
      await r.show(view(h.controller, table));
      expect((shows(_placeholder), shows(error)), (false, true));
      await r.close();
    });

    testWidgets('a tabela na tela fica se a troca falha', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      await r.show(view(r.h.controller, await r.table('t')));
      r.h.source.tableError = StateError('caiu');
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.25),
      );
      await r.settle();
      expect(r.strips(), isNotEmpty);
      expect((shows(_placeholder), shows(error)), (false, false));
      await r.close();
    });
  });

  testWidgets('tabela sem nada: o placeholder fica, sem diagnóstico', (
    tester,
  ) async {
    final r = await _Rig.open(tester, '<p>Antes.</p><table id="t"></table>');
    await r.show(r.view(await r.table('t')));
    expect(r.waiting, isTrue);
    expect(r.h.diagnostics(DiagnosticCodes.readerLayoutFailed), isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await r.close();
  });

  testWidgets('duas vistas da mesma tabela: cada uma com o seu fragmento, '
      'devolvido ao fechar', (tester) async {
    final r = await _Rig.open(tester, _wide(12, 12), raw: true);
    final source = r.h.inners.single;
    final table = await r.table('t');
    const a = Key('a');
    const b = Key('b');
    final before = source.liveEpochs;
    Widget both({required bool second}) => Column(
      children: [
        r.view(table, key: a),
        if (second) r.view(table, key: b),
      ],
    );
    await r.show(both(second: true));
    expect(r.strips(find.byKey(a)), isNotEmpty);
    expect(r.strips(find.byKey(b)), isNotEmpty);
    expect(source.liveEpochs - before, 2);

    await r.show(both(second: false));
    expect(source.liveEpochs - before, 1);
    // A que ficou ainda troca de tema pela época dela.
    r.h.controller.preferences = _dark;
    await r.settle();
    expect(r.strips(find.byKey(a)).first.colors, isNotNull);
    expect(r.waiting, isFalse);

    await r.show(const SizedBox());
    expect(source.liveEpochs - before, 0);
    await r.close();
  });

  testWidgets('trocar de tabela devolve o fragmento da anterior; a mesma, com '
      'outra largura natural, não recarrega', (tester) async {
    final r = await _Rig.open(
      tester,
      '${_wide(5, 5)}<table id="u"><tr><td>outra</td></tr></table>',
    );
    final t = await r.table('t');
    await r.show(r.view(t));
    final strip = r.strips().first;
    await r.show(
      r.view(
        ReaderTable(
          position: t.position,
          naturalWidth: 99,
          isSqueezed: true,
          bookFingerprint: t.bookFingerprint,
        ),
      ),
    );
    expect(r.strips().first, same(strip));
    expect(r.h.source.tableCalls, hasLength(1));
    await r.show(r.view(await r.table('u')));
    expect(r.text, 'outra');
    await r.close();
  });

  group('tabela longa: só a parte à vista fica montada;', () {
    const rows = 400;
    const css = 'p{line-height:20px}';
    final body =
        '<p id="alvo">Alvo.</p><table id="t">'
        '${[for (var i = 0; i < rows; i++) '<tr><td><p>${i == 300 ? '<a href="#alvo">elo$i</a>' : 'linha$i'}</p></td><td><p>valor$i</p></td></tr>'].join()}'
        '</table>';

    Future<(_Rig, TransformationController)> open(WidgetTester tester) async {
      final r = await _Rig.open(tester, body, css: css);
      final at = TransformationController();
      addTearDown(at.dispose);
      await r.pump(
        InteractiveViewer(
          constrained: false,
          minScale: 0.01,
          transformationController: at,
          child: r.view(await r.table('t')),
        ),
      );
      await r.settle();
      return (r, at);
    }

    /// As faixas montadas cruzam a tela de cima a baixo sem buraco.
    bool isCovered(WidgetTester tester) {
      final boxes = [
        for (final e in find.byType(GalleyPage).evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ]..sort((a, b) => a.top.compareTo(b.top));
      final view = tester.getRect(find.byType(GalleyTableView));
      var y = math.max(0.0, view.top);
      for (final b in boxes) {
        if (b.top <= y + 0.5 && b.bottom > y) y = b.bottom;
      }
      return y >= math.min(600, view.bottom) - 0.5;
    }

    void covered(WidgetTester tester) => expect(isCovered(tester), isTrue);

    testWidgets('a altura e o texto do leitor de tela são os da tabela toda', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final (r, at) = await open(tester);
      final all = tester.getSize(find.byType(GalleyTableView)).height;
      expect(all, closeTo(rows * 20, 1));
      final mounted = r.strips().fold(0.0, (a, s) => a + s.pageSize.height);
      expect(mounted, lessThan(all / 3));
      covered(tester);
      final label = find.semantics
          .byLabel(RegExp('linha0'))
          .evaluate()
          .single
          .label;
      expect(label, contains('valor399'));
      // O Flutter tira da semântica o que o `InteractiveViewer` recorta: o
      // link vale quando a linha dele está à vista.
      expect(find.semantics.byLabel('elo300').evaluate(), isEmpty);
      at.value = Matrix4.translationValues(0, -5900, 0);
      await r.settle();
      expect(
        find.semantics
            .byLabel('elo300')
            .evaluate()
            .single
            .flagsCollection
            .isLink,
        isTrue,
      );
      semantics.dispose();
      await r.close();
    });

    testWidgets('andar monta o que aparece e solta o que ficou longe', (
      tester,
    ) async {
      final (r, at) = await open(tester);
      final first = r.strips().length;
      final paint = r.paint.live;
      for (final y in [900.0, 2500.0, 5000.0, 7400.0, 3000.0, 0.0]) {
        at.value = Matrix4.translationValues(0, -y, 0);
        await r.settle();
        covered(tester);
        expect(r.strips().length, lessThanOrEqualTo(first + 4), reason: '$y');
        expect(r.paint.live, lessThanOrEqualTo(paint * 4), reason: '$y');
      }
      expect(r.text, contains('linha0'));
      await r.close();
    });

    testWidgets('parada, não pede quadro', (tester) async {
      final (r, _) = await open(tester);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await r.close();
    });

    testWidgets('afastada, a tabela inteira; de volta, só a parte', (
      tester,
    ) async {
      final (r, at) = await open(tester);
      final first = r.strips().length;
      at.value = Matrix4.diagonal3Values(0.05, 0.05, 1);
      final all = tester.getSize(find.byType(GalleyTableView)).height;
      await r.until(
        () => r.strips().fold(0.0, (a, s) => a + s.pageSize.height) > all - 1,
      );
      at.value = Matrix4.identity();
      await r.settle();
      covered(tester);
      expect(r.strips().length, lessThanOrEqualTo(first + 2));
      await r.close();
    });

    testWidgets('numa rolagem, atrás de um RepaintBoundary', (tester) async {
      final r = await _Rig.open(tester, body, css: css);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await r.pump(
        SingleChildScrollView(
          controller: scroll,
          child: RepaintBoundary(child: r.view(await r.table('t'))),
        ),
      );
      await r.settle();
      scroll.jumpTo(6000);
      await r.settle();
      covered(tester);
      expect(r.text, isNot(contains('linha0 ')));
      expect(r.text, contains('linha310'));
      await r.close();
    });

    testWidgets('link longe do começo: o toque vale', (tester) async {
      final (r, at) = await open(tester);
      r.h.events.clear();
      at.value = Matrix4.translationValues(0, -5900, 0);
      await r.settle();
      // A linha 300 começa em 6000.
      await tester.tapAt(Offset(r.width / 2 - 50, 110));
      await r.settle();
      expect(r.h.events.whereType<InternalLinkTapped>(), hasLength(1));
      await r.close();
    });

    testWidgets('tema, letra e tela trocados no meio da tabela: sem buraco e '
        'sem a tela antiga', (tester) async {
      final (r, at) = await open(tester);
      at.value = Matrix4.translationValues(0, -4000, 0);
      await r.settle();
      final before = r.strips().map((s) => s.key).toSet();
      r.h.controller.preferences = _dark;
      await r.until(() {
        covered(tester);
        return r.strips().every((s) => !before.contains(s.key));
      });
      await r.settle();
      covered(tester);
      expect(r.strips(), hasLength(lessThan(10)));
      for (final s in r.strips()) {
        expect(s.paintContext!.fallbackBackground, 0xFF101010);
      }
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.5),
      );
      await r.settle();
      covered(tester);
      r.h.controller.engineAttach(700, 340);
      await r.settle();
      covered(tester);
      await r.close();
    });

    testWidgets('arrastar enquanto a letra nova não vem: sem buraco e sem '
        'guardar o que ficou longe', (tester) async {
      final (r, at) = await open(tester);
      final gate = r.h.source.holdTable = Completer<void>();
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.5),
      );
      await r.settle();
      expect(r.h.source.tableCalls, hasLength(2));
      for (final y in [900.0, 2500.0, 5000.0]) {
        at.value = Matrix4.translationValues(0, -y, 0);
        await r.settle();
        covered(tester);
        expect(r.strips().length, lessThan(10));
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      gate.complete();
      await r.settle();
      covered(tester);
      await r.close();
    });

    testWidgets('arrastar com o layout novo em curso: poucos quadros com '
        'buraco', (tester) async {
      final r = await _Rig.open(tester, body, css: css, microsPerChar: 60);
      final at = TransformationController();
      addTearDown(at.dispose);
      await r.pump(
        InteractiveViewer(
          constrained: false,
          transformationController: at,
          child: r.view(await r.table('t')),
        ),
      );
      await r.settle();
      final before = r.strips().first.colorGeneration;
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.5),
      );
      var y = 0.0;
      var holes = 0;
      var frames = 0;
      bool old() => r.strips().any((s) => s.colorGeneration == before);
      while (old()) {
        if (frames % 40 == 0) {
          y += 500;
          at.value = Matrix4.translationValues(0, -y, 0);
        }
        await r.frame();
        frames++;
        if (old() && !isCovered(tester)) holes++;
      }
      expect(frames, greaterThan(100));
      expect(holes, lessThan(frames / 4));
      await r.settle();
      covered(tester);
      await r.close();
    });

    for (final fault in ['worker', 'medida', 'paginador']) {
      testWidgets('a recarga falha ($fault): fica o que havia, sem buraco e '
          'sem pedir quadro; a próxima troca tenta de novo', (tester) async {
        final (r, at) = await open(tester);
        final content = r.strips().first.content;
        void broken(bool value) {
          final error = value ? StateError('caiu') : null;
          switch (fault) {
            case 'worker':
              r.h.source.tableError = error;
            case 'medida':
              r.measurer.broken = value;
            case 'paginador':
              readerNoteKitOf(r.h.controller)!.debugPaginatorError = error;
          }
        }

        // O livro não pode falhar junto: só depois de ele se refazer.
        final gate = r.h.source.holdTable = Completer<void>();
        r.h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.5),
        );
        if (fault == 'worker') broken(true);
        await r.settle();
        broken(true);
        gate.complete();
        r.h.source.holdTable = null;
        await r.settle();
        expect(r.strips().first.content, same(content));
        final calls = r.h.source.tableCalls.length;
        for (final y in [900.0, 5000.0]) {
          at.value = Matrix4.translationValues(0, -y, 0);
          await r.settle();
          covered(tester);
        }
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(r.h.source.tableCalls, hasLength(calls), reason: 'sem laço');
        expect(tester.takeException(), isNull);
        if (fault != 'worker') {
          expect(
            r.h.diagnostics(DiagnosticCodes.readerLayoutFailed),
            hasLength(1),
          );
        }

        broken(false);
        r.h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.25),
        );
        await r.settle();
        expect(r.h.source.tableCalls, hasLength(calls + 1));
        final gen = r.strips().first.content;
        expect(gen, isNot(same(content)));
        covered(tester);
        await r.close();
      });
    }

    testWidgets('o layout novo falha depois da medida: a tabela '
        'fica, sem laço', (tester) async {
      final (r, at) = await open(tester);
      final content = r.strips().first.content;
      final gate = r.h.source.holdTable = Completer<void>();
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.5),
      );
      await r.settle();
      r.measurer.brokenLayout = true;
      gate.complete();
      await r.settle();
      expect(r.strips().first.content, same(content));
      at.value = Matrix4.translationValues(0, -5000, 0);
      await r.settle();
      covered(tester);
      expect(tester.binding.hasScheduledFrame, isFalse);
      // A falha do layout e a do layout simples: uma tentativa.
      expect(
        r.h.diagnostics(DiagnosticCodes.layoutInternalError),
        hasLength(2),
      );
      r.measurer.brokenLayout = false;
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.25),
      );
      await r.settle();
      expect(r.strips().map((s) => s.content), isNot(contains(content)));
      expect(r.h.source.tableCalls, hasLength(3));
      covered(tester);
      await r.close();
    });

    testWidgets('uma faixa que não monta não prende as outras nem pede '
        'quadro', (tester) async {
      final (r, at) = await open(tester);
      final measured = r.h.measurer as TrackingMeasurer..brokenSpec = true;
      at.value = Matrix4.translationValues(0, -3000, 0);
      await r.settle();
      // Cada faixa à vista e vizinha falha uma vez.
      await r.settle();
      await r.settle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      final errors = measured.specErrors;
      expect(errors, isPositive);
      await r.settle();
      expect(measured.specErrors, errors, reason: 'sem laço');
      measured.brokenSpec = false;
      at.value = Matrix4.translationValues(0, -6500, 0);
      await r.settle();
      covered(tester);
      await r.close();
    });

    testWidgets('fechada, com o livro fechado ou o tema trocado no meio de uma '
        'faixa', (tester) async {
      for (final action in ['vista', 'livro', 'tema']) {
        for (final frames in [0, 1, 2]) {
          final (r, at) = await open(tester);
          at.value = Matrix4.translationValues(0, -5000, 0);
          await tester.pump();
          for (var i = 0; i < frames; i++) {
            await r.frame();
          }
          switch (action) {
            case 'vista':
              await r.pump(const SizedBox());
            case 'livro':
              r.h.controller.dispose();
              await tester.pump(const Duration(seconds: 1));
              await tester.pumpWidget(const SizedBox());
              expect(r.paint.live, 0);
              expect((r.h.measurer as TrackingMeasurer).live, 0);
              continue;
            case 'tema':
              r.h.controller.preferences = _dark;
              await r.settle();
              covered(tester);
          }
          await r.settle();
          await r.close();
        }
      }
    });
  });

  group('tabela feita para travar o leitor:', () {
    /// Quadros até a vista de [body] ficar pronta, com o texto custando tempo.
    Future<(_Rig, int)> open(WidgetTester tester, String body) async {
      final r = await _Rig.open(tester, body, microsPerChar: 20);
      final table = await r.table('t');
      r.measurer.calls = 0;
      r.paint.built = 0;
      await r.pumpFree(r.view(table));
      var frames = 0;
      await r.until(() {
        frames++;
        return !r.waiting;
      });
      return (r, frames);
    }

    testWidgets('200 tabelas uma dentro da outra', (tester) async {
      const depth = 200;
      final (r, frames) = await open(
        tester,
        '<table id="t"><tr><td>a</td><td>'
        '${'<table><tr><td>a</td><td>' * (depth - 1)}fundo'
        '${'</td></tr></table>' * depth}',
      );
      expect(r.measurer.calls, lessThan(8 * depth));
      expect(frames, lessThan(20 * depth));
      expect(tester.takeException(), isNull);
      await r.settle();
      await r.close();
    });

    testWidgets('milhares de células com link: afastada, cada link é calculado '
        'uma vez', (tester) async {
      const rows = 1500;
      final (r, _) = await open(
        tester,
        '<p id="alvo">Alvo.</p><table id="t">'
        '${'<tr><td><a href="#alvo">elo</a></td><td>v</td></tr>' * rows}'
        '</table>',
      );
      expect(r.measurer.calls, lessThan(3 * 2 * rows));
      // Só o que está à vista é pintado.
      expect(r.paint.built, lessThan(2 * rows / 5));
      FragmentView.debugLinkNodes = 0;
      final at = TransformationController(Matrix4.diagonal3Values(.01, .01, 1));
      addTearDown(at.dispose);
      await r.pump(
        InteractiveViewer(
          constrained: false,
          minScale: 0.01,
          transformationController: at,
          child: r.view(await r.table('t')),
        ),
      );
      double mounted() => r.strips().fold(0.0, (a, s) => a + s.pageSize.height);
      await r.until(
        () =>
            !r.waiting &&
            mounted() >=
                tester.getSize(find.byType(GalleyTableView)).height - 1,
      );
      expect(FragmentView.debugLinkNodes, greaterThanOrEqualTo(rows));
      expect(FragmentView.debugLinkNodes, lessThan(2 * rows));
      await r.close();
    });
  });

  testWidgets('tabela enorme: o placeholder fica à vista toda a espera, e o '
      'botão do app fecha no meio dela, parando o trabalho', (tester) async {
    const rows = 2000;
    final r = await _Rig.open(
      tester,
      '<table id="t">${'<tr><td>a</td><td>b</td></tr>' * rows}</table>',
      microsPerChar: 20,
    );
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    final view = r.view(await r.table('t'));
    r.measurer.calls = 0;
    await r.pump(
      ValueListenableBuilder(
        valueListenable: open,
        builder: (_, shown, _) => !shown
            ? const SizedBox()
            : Column(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => open.value = false,
                    child: const SizedBox(
                      key: Key('fechar'),
                      width: 40,
                      height: 40,
                    ),
                  ),
                  Expanded(
                    child: InteractiveViewer(constrained: false, child: view),
                  ),
                ],
              ),
      ),
    );
    // No meio da medida das células.
    await r.until(() {
      expect(r.waiting, isTrue);
      return r.measurer.calls > rows;
    });
    expect(r.measurer.calls, lessThan(2 * rows));
    await tester.tap(find.byKey(const Key('fechar')));
    await r.frame();
    expect(find.byType(GalleyTableView), findsNothing);
    final calls = r.measurer.calls;
    await r.settle();
    expect(r.measurer.calls, calls);

    open.value = true;
    await tester.pump();
    await r.until(() {
      expect(r.waiting, r.strips().isEmpty);
      return !r.waiting;
    });
    await r.close();
  });

  group('épocas do fragmento:', () {
    /// Épocas a mais que o livro sozinho, no fim do mesmo caminho.
    Future<int> epochs(
      WidgetTester tester,
      Future<void> Function(_Rig r) path, {
      required bool view,
    }) async {
      final r = await _Rig.open(
        tester,
        _wide(300, 300),
        raw: true,
        microsPerChar: 60,
      );
      if (view) await r.pumpFree(r.view(await r.table('t')));
      // Parada no meio da medida.
      r.measurer.calls = 0;
      if (view) await r.until(() => r.measurer.calls > 0);
      if (view) expect(r.waiting, isTrue);
      await path(r);
      await r.settle();
      final n = r.h.inners.single.liveEpochs;
      await r.close();
      return n;
    }

    for (final (name, path, held)
        in <(String, Future<void> Function(_Rig), int)>[
          ('fechada no meio da medida', (r) => r.pumpFree(const SizedBox()), 0),
          (
            // Letra ou tela nova não serve: a fonte larga as épocas sozinha.
            'margens trocadas no meio da medida',
            (r) async => r.h.controller.layout = const GalleyLayout(
              margins: PageInsets.all(40),
            ),
            1,
          ),
          ('a medida falha', (r) async => r.measurer.broken = true, 0),
        ]) {
      testWidgets(name, (tester) async {
        final alone = await epochs(tester, path, view: false);
        final open = await epochs(tester, path, view: true);
        expect(open - alone, held);
      });
    }
  });

  group('links:', () {
    const css = 'td{padding:0} p{margin:0}';
    const body =
        '<p id="alvo">Alvo.</p><table id="t"><tr><td><p>'
        '<a href="#alvo">elo</a></p><p>texto bem mais comprido que o elo'
        '</p></td></tr></table>';

    testWidgets('ao lado do link, na mesma linha, o toque é do app', (
      tester,
    ) async {
      final r = await _Rig.open(tester, body, css: css);
      final table = await r.table('t');
      var outer = 0;
      await r.pump(
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => outer++,
          child: InteractiveViewer(constrained: false, child: r.view(table)),
        ),
      );
      await r.settle();
      r.h.events.clear();
      await tester.tapAt(const Offset(200, 10));
      await r.settle();
      expect(outer, 1);
      expect(r.h.events.whereType<InternalLinkTapped>(), isEmpty);
      await tester.tapAt(const Offset(42, 10));
      await r.settle();
      expect(outer, 1);
      expect(r.h.events.whereType<InternalLinkTapped>(), hasLength(1));
      await r.close();
    });

    testWidgets('nota, link interno e externo: fromTable verdadeiro, pelo '
        'toque e pelo leitor de tela', (tester) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(
        tester,
        '<p id="alvo">Alvo.</p><table id="t"><tr>'
        '<td><a href="http://x">fora</a></td>'
        '<td><a href="#alvo">dentro</a></td>'
        '<td><a epub:type="noteref" href="#n">nota</a></td></tr></table>'
        '<aside epub:type="footnote" id="n"><p>Texto.</p></aside>',
        css: css,
      );
      await r.show(r.view(await r.table('t')));
      Object origin(ReaderEvent e) => switch (e) {
        ExternalLinkTapped() => ('fora', e.fromTable, e.fromNote),
        InternalLinkTapped() => ('dentro', e.fromTable, e.fromNote),
        NoteTapped() => ('nota', e.fromTable, e.fromNote),
        _ => e,
      };
      for (final label in ['fora', 'dentro', 'nota']) {
        final link = find.semantics.byLabel(label);
        final node = link.evaluate().single;
        r.h.events.clear();
        await tester.tapAt(
          MatrixUtils.transformRect(
            node.transform ?? Matrix4.identity(),
            node.rect,
          ).center,
        );
        await r.settle();
        tester.semantics.tap(link);
        await r.settle();
        expect(r.h.events.map(origin), [
          const ReaderInteraction(kind: InteractionKind.tap),
          (label, true, false),
          const ReaderInteraction(kind: InteractionKind.accessibility),
          (label, true, false),
        ]);
      }
      semantics.dispose();
      await r.close();
    });

    testWidgets('letra nova: a caixa do link acompanha', (tester) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, body, css: css);
      await r.show(r.view(await r.table('t')));
      Size box() => find.semantics.byLabel('elo').evaluate().single.rect.size;
      final before = box();
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(2),
      );
      await r.settle();
      expect(box().width, closeTo(2 * before.width, 1));
      expect(box().height, greaterThan(before.height));
      semantics.dispose();
      await r.close();
    });
  });

  group('toque longo em link:', () {
    const links = {LongPressTarget.link};
    const body =
        '<p id="alvo">Alvo.</p>'
        '<table id="t"><tr><td><p><a href="#alvo">elo</a></p>'
        '<p><a href="fora.xhtml">solto</a></p>'
        '<p>texto bem mais comprido que o elo</p></td></tr></table>'
        '<table id="u"><tr><td>outra</td></tr></table>';

    Future<TestGesture> press(
      WidgetTester tester,
      Offset p, [
      PointerDeviceKind kind = PointerDeviceKind.touch,
    ]) async {
      final g = await tester.startGesture(p, kind: kind);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pump();
      return g;
    }

    /// A caixa do link [label] nas coordenadas da vista.
    Rect boxOf(String label) =>
        _inParent(find.semantics.byLabel(label).evaluate().single);

    Offset global(WidgetTester tester, Offset local) => tester
        .renderObject<RenderBox>(find.byType(GalleyTableView))
        .localToGlobal(local);

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      testWidgets('${kind.name}: fromTable, com a caixa na vista, também '
          'ampliada; soltar não abre', (tester) async {
        final semantics = tester.ensureSemantics();
        final r = await _Rig.open(tester, body, css: 'td{padding:0}');
        final zoom = TransformationController();
        addTearDown(zoom.dispose);
        await r.pump(
          InteractiveViewer(
            constrained: false,
            transformationController: zoom,
            child: r.view(await r.table('t'), longPressTargets: links),
          ),
        );
        await r.settle();
        final box = boxOf('elo');
        for (final scale in [1.0, 2.0]) {
          zoom.value = Matrix4.diagonal3Values(scale, scale, 1);
          await r.settle();
          r.h.events.clear();
          final p = global(tester, box.center);
          expect(p, offsetMoreOrLessEquals(box.center * scale));
          final g = await press(tester, p, kind);
          await r.settle();
          await g.up();
          await r.settle();
          expect(r.h.events, [
            const ReaderInteraction(kind: InteractionKind.tap),
            isA<LinkLongPressed>(),
          ]);
          final e = r.h.events.whereType<LinkLongPressed>().single;
          expect((e.fromNote, e.fromTable), (false, true));
          expect(e.link.text, 'elo');
          expect((e.link as InternalLink).target.node, await r._node('alvo'));
          expect(e.anchorRect, rectMoreOrLessEquals(box));
        }
        semantics.dispose();
        await r.close();
      });
    }

    /// Uma linha de links, um por célula, bem mais larga que a tela.
    final many =
        '<table id="t"><tr>${[for (var i = 0; i < 40; i++) '<td><a href="http://h$i">elo$i</a></td>'].join()}</tr></table>';

    testWidgets('a vista ampliada ainda corre do arremesso: nada; parada, '
        'sai', (tester) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, many);
      final zoom = TransformationController();
      addTearDown(zoom.dispose);
      await r.pump(
        InteractiveViewer(
          constrained: false,
          boundaryMargin: const EdgeInsets.all(double.infinity),
          transformationController: zoom,
          child: r.view(await r.table('t'), longPressTargets: links),
        ),
      );
      await r.settle();
      double dx() => zoom.value.getTranslation().x;
      await tester.flingFrom(
        global(tester, boxOf('elo15').center),
        const Offset(-100, 0),
        1500,
      );
      await tester.pump(const Duration(milliseconds: 16));
      final p = global(tester, boxOf('elo15').center);
      r.h.events.clear();
      final before = dx();
      final g = await tester.startGesture(p);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(dx(), lessThan(before - 5), reason: 'controle: a vista andou');
      await r.settle();
      await g.up();
      await tester.pumpAndSettle();
      expect(r.h.events.whereType<LinkLongPressed>(), isEmpty);

      // Controle: parada, segurar um link emite.
      await (await press(tester, global(tester, boxOf('elo15').center))).up();
      await r.settle();
      expect(r.h.events.whereType<LinkLongPressed>(), hasLength(1));
      semantics.dispose();
      await r.close();
    });

    testWidgets('dois dedos parados: nada, em qualquer ordem; um só, sai', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, body, css: 'td{padding:0}');
      await r.show(r.view(await r.table('t'), longPressTargets: links));
      final link = global(tester, boxOf('elo').center);
      final beside = link + const Offset(100, 0);
      r.h.events.clear();
      for (final (first, second) in [(link, beside), (beside, link)]) {
        final a = await tester.startGesture(first, pointer: 71);
        await tester.pump(const Duration(milliseconds: 100));
        final b = await tester.startGesture(second, pointer: 72);
        await tester.pump(const Duration(milliseconds: 600));
        await a.up();
        await b.up();
        await r.settle();
        expect(r.h.events.whereType<LinkLongPressed>(), isEmpty);
      }
      // Os dedos subiram: um só volta a valer.
      await (await press(tester, link)).up();
      await r.settle();
      expect(r.h.events.whereType<LinkLongPressed>(), hasLength(1));
      semantics.dispose();
      await r.close();
    });

    testWidgets('a letra muda com o dedo na tela e outro link fica sob ele: '
        'nada; sem mudar, sai', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final change in [true, false]) {
        final r = await _Rig.open(tester, many);
        await r.show(r.view(await r.table('t'), longPressTargets: links));
        final box = boxOf('elo6');
        final g = await tester.startGesture(global(tester, box.center));
        await tester.pump(const Duration(milliseconds: 50));
        if (change) {
          r.h.controller.preferences = const ReaderPreferences(
            fontSize: Preference(1.5),
          );
          await r.until(() => boxOf('elo6') != box);
          await r.settle();
          final now = [
            for (var i = 0; i < 6; i++)
              if (boxOf('elo$i').contains(box.center)) i,
          ];
          expect(now, hasLength(1), reason: 'controle: outro link ali');
        }
        await tester.pump(const Duration(milliseconds: 600));
        await g.up();
        await r.settle();
        expect(
          r.h.events.whereType<LinkLongPressed>(),
          hasLength(change ? 0 : 1),
        );
        await r.close();
      }
      semantics.dispose();
    });

    testWidgets('fora do link e num link sem destino, o gesto é do app', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, body, css: 'td{padding:0}');
      var outer = 0;
      await r.show(
        GestureDetector(
          onLongPress: () => outer++,
          child: r.view(await r.table('t'), longPressTargets: links),
        ),
      );
      final link = global(tester, boxOf('elo').center);
      final broken = global(tester, boxOf('solto').center);
      r.h.events.clear();
      await (await press(tester, link)).up();
      await r.settle();
      expect(outer, 0);
      expect(r.h.events.whereType<LinkLongPressed>(), hasLength(1));
      await (await press(tester, link + const Offset(100, 0))).up();
      await (await press(tester, broken)).up();
      await r.settle();
      expect(outer, 2);
      expect(r.h.events.whereType<LinkLongPressed>(), hasLength(1));
      semantics.dispose();
      await r.close();
    });

    testWidgets('fechar, trocar de tabela ou de livro na espera: nada; sem '
        'isso, um evento', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final (name, change) in <(String, Future<void> Function(_Rig)?)>[
        ('nada', null),
        ('fechar', (r) => r.pumpFree(const SizedBox())),
        (
          'outra tabela',
          (r) async =>
              r.show(r.view(await r.table('u'), longPressTargets: links)),
        ),
        (
          'outro livro',
          (r) async {
            unawaited(r.h.controller.open(r.book));
            await r.h.untilReady();
          },
        ),
      ]) {
        final r = await _Rig.open(tester, body, css: 'td{padding:0}');
        await r.show(r.view(await r.table('t'), longPressTargets: links));
        final hold = r.h.source.holdNote = Completer<void>();
        await (await press(tester, global(tester, boxOf('elo').center))).up();
        r.h.source.holdNote = null;
        await change?.call(r);
        hold.complete();
        await r.settle();
        expect(
          r.h.events.whereType<LinkLongPressed>(),
          hasLength(change == null ? 1 : 0),
          reason: name,
        );
        await r.close();
      }
      semantics.dispose();
    });

    testWidgets('leitor de tela: a ação no link que leva a algum lugar', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, body, css: 'td{padding:0}');
      final table = await r.table('t');
      bool held(String label) => find.semantics
          .byLabel(label)
          .evaluate()
          .single
          .getSemanticsData()
          .hasAction(SemanticsAction.longPress);
      await r.show(r.view(table));
      expect((held('elo'), held('solto')), (false, false));
      await r.show(r.view(table, longPressTargets: links));
      expect((held('elo'), held('solto')), (true, false));
      r.h.events.clear();
      tester.semantics.longPress(find.semantics.byLabel('elo'));
      await r.settle();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.accessibility),
        isA<LinkLongPressed>()
            .having((e) => e.fromTable, 'tabela', isTrue)
            .having((e) => e.anchorRect, 'caixa', boxOf('elo')),
      ]);
      r.h.events.clear();
      tester.semantics.tap(find.semantics.byLabel('elo'));
      await r.settle();
      expect(r.h.events.whereType<InternalLinkTapped>(), hasLength(1));
      semantics.dispose();
      await r.close();
    });

    testWidgets('desligado: segurar e soltar abre, como hoje', (tester) async {
      final semantics = tester.ensureSemantics();
      final r = await _Rig.open(tester, body, css: 'td{padding:0}');
      await r.show(r.view(await r.table('t')));
      expect(
        tester
            .widgetList<RawGestureDetector>(find.byType(RawGestureDetector))
            .expand((d) => d.gestures.keys)
            .where((t) => '$t'.contains('LinkLongPressRecognizer')),
        isEmpty,
      );
      await (await press(tester, global(tester, boxOf('elo').center))).up();
      await r.settle();
      expect(r.h.events.whereType<InternalLinkTapped>(), hasLength(1));
      expect(r.h.events.whereType<LinkLongPressed>(), isEmpty);
      semantics.dispose();
      await r.close();
    });
  });

  group('na receita do dartdoc,', () {
    /// A receita: igual à do dartdoc de `GalleyTableView`.
    Widget recipe(Widget view, TransformationController at) => LayoutBuilder(
      builder: (context, viewport) => InteractiveViewer(
        constrained: false,
        maxScale: 8,
        transformationController: at,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: viewport.maxWidth,
            minHeight: viewport.maxHeight,
          ),
          child: Center(
            child: Padding(padding: const EdgeInsets.all(16), child: view),
          ),
        ),
      ),
    );

    Future<void> pinch(WidgetTester tester, double factor) async {
      const center = Offset(400, 300);
      final a = await tester.startGesture(
        center - const Offset(100, 0),
        pointer: 1,
      );
      final b = await tester.startGesture(
        center + const Offset(100, 0),
        pointer: 2,
      );
      // O começo do gesto gasta a folga do reconhecedor.
      for (var i = 1; i <= 10; i++) {
        final d = 100 + 100 * (factor - 1) * i / 10;
        await a.moveTo(center - Offset(d, 0));
        await b.moveTo(center + Offset(d, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
    }

    String cells(int n, int rows) =>
        '<tr>${'<td>palavra</td>' * n}</tr>' * rows;
    for (final (name, table, css, small) in [
      ('baixa e larga', '<table id="t">${cells(40, 2)}</table>', '', false),
      ('estreita', '<table id="t">${cells(1, 80)}</table>', '', false),
      ('de uma célula', '<table id="t">${cells(1, 1)}</table>', '', true),
      ('grande', '<table id="t">${cells(40, 80)}</table>', '', false),
      (
        'da direita para a esquerda',
        '<table id="t" dir="rtl">${cells(3, 2)}</table>',
        '',
        true,
      ),
    ]) {
      for (final direction in TextDirection.values) {
        testWidgets('tabela $name (${direction.name}): a pinça de 5% muda 5%', (
          tester,
        ) async {
          final r = await _Rig.open(tester, table, css: css);
          final at = TransformationController();
          addTearDown(at.dispose);
          await tester.pumpWidget(
            Directionality(
              textDirection: direction,
              child: recipe(r.view(await r.table('t')), at),
            ),
          );
          await r.settle();
          expect(r.waiting, isFalse);
          final rect = tester.getRect(find.byType(GalleyTableView));
          const screen = Size(800, 600);
          expect(
            rect.left,
            closeTo(math.max(16, (screen.width - rect.width) / 2), 0.01),
          );
          expect(
            rect.top,
            closeTo(math.max(16, (screen.height - rect.height) / 2), 0.01),
          );
          expect(rect.width < 800 && rect.height < 600, small);

          double scale() => at.value.getMaxScaleOnAxis();
          await pinch(tester, 1.05);
          expect(scale(), inInclusiveRange(1.0, 1.06));
          await pinch(tester, 0.95);
          expect(scale(), inInclusiveRange(0.89, 1.06));
          await pinch(tester, 2);
          expect(scale(), inInclusiveRange(1.5, 2.2));
          await r.settle();
          await r.close();
        });
      }
    }
  });

  testWidgets('com leitor de tela, numa rolagem nos dois sentidos: ele chega a '
      'todo link da tabela, também aos de fora da tela', (tester) async {
    final semantics = tester.ensureSemantics();
    final rows = [
      for (var i = 0; i < 200; i++)
        '<tr><td><a href="http://x/$i">elo$i</a></td>'
            '<td>${_words(120, 'w')}</td>'
            '<td><a href="http://y/$i">fim$i</a></td></tr>',
    ].join();
    final r = await _Rig.open(tester, '<table id="t">$rows</table>');
    final table = await r.table('t');
    await r.pump(
      LayoutBuilder(
        builder: (context, viewport) => SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: viewport.maxWidth,
                minHeight: viewport.maxHeight,
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: r.view(table),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await r.settle();
    expect(r.width, greaterThan(800));
    expect(find.semantics.byLabel('fim199'), findsNothing);
    // Como o leitor de tela: vai ao último link que existe, que a rolagem traz
    // para a tela, até não haver outro.
    final links = find.semantics.byFlag(SemanticsFlag.isLink);
    final seen = <String>{};
    for (var i = 0; i < 200 && !seen.contains('fim199'); i++) {
      final nodes = links.evaluate().toList();
      seen.addAll(nodes.map((n) => n.label));
      nodes.last.owner!.performAction(
        nodes.last.id,
        SemanticsAction.showOnScreen,
      );
      await tester.pumpAndSettle();
      await r.settle();
    }
    expect(seen, hasLength(400));
    final last = find.semantics.byLabel('fim199');
    r.h.events.clear();
    tester.semantics.tap(last);
    await r.settle();
    expect(r.h.events.whereType<ExternalLinkTapped>().single.uri.path, '/199');
    semantics.dispose();
    await r.close();
  });

  group('na espera,', () {
    Finder inView(Type t) => find.descendant(
      of: find.byType(GalleyTableView),
      matching: find.byType(t),
    );

    for (final (name, wrap) in <(String, Widget Function(Widget))>[
      (
        'num InteractiveViewer',
        (c) => InteractiveViewer(constrained: false, child: c),
      ),
      (
        'na receita do dartdoc',
        (c) => InteractiveViewer(
          constrained: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 500, minHeight: 400),
            child: Center(child: c),
          ),
        ),
      ),
      ('numa rolagem', (c) => SingleChildScrollView(child: c)),
      ('com o tamanho dado', (c) => c),
    ]) {
      testWidgets('o placeholder tem a área visível: $name', (tester) async {
        final r = await _Rig.open(tester, _wide(5, 5));
        r.h.source.holdTable = Completer<void>();
        final table = await r.table('t');
        const dot = Key('ponto');
        for (final child in [
          const Center(child: SizedBox(key: dot, width: 10, height: 10)),
          const SizedBox.expand(key: dot),
        ]) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 500,
                  height: 400,
                  child: wrap(
                    GalleyTableView(
                      controller: r.h.controller,
                      table: table,
                      placeholder: child,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(tester.getCenter(find.byKey(dot)), const Offset(250, 200));
        }
        r.h.source.holdTable!.complete();
        await r.settle();
        await r.close();
      });
    }

    testWidgets('sem placeholder: o indicador, na cor do tema, só depois de '
        '300 ms; some com a tabela', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      r.h.controller.preferences = _dark;
      await r.settle();
      final gate = r.h.source.holdTable = Completer<void>();
      final table = await r.table('t');
      await r.pumpFree(
        GalleyTableView(controller: r.h.controller, table: table),
      );
      await tester.pump(const Duration(milliseconds: 290));
      expect(inView(TableSpinner), findsNothing);
      await tester.pump(const Duration(milliseconds: 20));
      final spinner = tester.widget<TableSpinner>(inView(TableSpinner));
      expect(spinner.color.toARGB32(), 0xFFEEEEEE);
      expect(spinner.background.toARGB32(), 0xFF101010);
      expect(tester.getCenter(inView(TableSpinner)), const Offset(400, 300));
      gate.complete();
      await r.settle();
      expect(inView(TableSpinner), findsNothing);
      expect(r.strips(), isNotEmpty);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await r.close();
    });

    for (final (name, theme) in const <(String, ReaderTheme?)>[
      ('sem tema', null),
      // Os do app de exemplo.
      (
        'claro',
        ReaderTheme(background: 0xFFFFFFFF, text: 0xFF1A1A1A, link: 0xFF1A5FB4),
      ),
      (
        'sépia',
        ReaderTheme(background: 0xFFF4ECD8, text: 0xFF5B4636, link: 0xFF8A4B14),
      ),
      (
        'escuro',
        ReaderTheme(background: 0xFF121212, text: 0xFFD6D6D6, link: 0xFF8AB4F8),
      ),
      // O texto no limite de leitura (4,5:1).
      (
        'pouco contraste',
        ReaderTheme(background: 0xFFFFFFFF, text: 0xFF767676, link: 0xFF767676),
      ),
    ]) {
      testWidgets('o indicador tem contraste de 3:1 ou mais: $name', (
        tester,
      ) async {
        final r = await _Rig.open(tester, _wide(5, 5));
        if (theme != null) {
          r.h.controller.preferences = ReaderPreferences(
            theme: Preference(theme),
          );
          await r.settle();
        }
        final gate = r.h.source.holdTable = Completer<void>();
        await r.pumpFree(
          GalleyTableView(
            controller: r.h.controller,
            table: await r.table('t'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 310));
        final painted = <Symbol, Color>{};
        expect(
          find.descendant(
            of: inView(TableSpinner),
            matching: find.byType(CustomPaint),
          ),
          paints..everything((method, arguments) {
            for (final paint in arguments.whereType<Paint>()) {
              painted[method] = paint.color;
            }
            return true;
          }),
        );
        final disc = painted[#drawCircle]!;
        final arc = Color.alphaBlend(painted[#drawArc]!, disc);
        final (a, b) = (arc.computeLuminance(), disc.computeLuminance());
        final contrast = (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
        expect(disc.a, 1);
        expect(contrast, greaterThanOrEqualTo(3));
        gate.complete();
        await r.settle();
        await r.close();
      });
    }

    testWidgets('sem placeholder: pronta antes de 300 ms, nada pisca', (
      tester,
    ) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      await r.pumpFree(
        GalleyTableView(controller: r.h.controller, table: await r.table('t')),
      );
      while (r.strips().isEmpty) {
        await r.frame();
        expect(inView(TableSpinner), findsNothing);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(inView(TableSpinner), findsNothing);
      await r.close();
    });

    testWidgets('com as animações do sistema desligadas, o indicador fica '
        'parado', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      r.h.source.holdTable = Completer<void>();
      final table = await r.table('t');
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: GalleyTableView(controller: r.h.controller, table: table),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pump();
      expect(inView(TableSpinner), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      r.h.source.holdTable!.complete();
      await r.settle();
      await r.close();
    });

    for (final fault in ['worker', 'medida', 'paginador', 'livro fechado']) {
      testWidgets('falhou ($fault): o indicador some e nada mais pede quadro', (
        tester,
      ) async {
        final r = await _Rig.open(tester, _wide(5, 5));
        final table = await r.table('t');
        final gate = r.h.source.holdTable = Completer<void>();
        if (fault == 'worker') r.h.source.tableError = StateError('caiu');
        await r.pumpFree(
          GalleyTableView(controller: r.h.controller, table: table),
        );
        await tester.pump(const Duration(milliseconds: 310));
        await tester.pump();
        if (fault != 'worker') expect(inView(TableSpinner), findsOneWidget);
        if (fault == 'medida') r.measurer.broken = true;
        if (fault == 'paginador') {
          readerNoteKitOf(r.h.controller)!.debugPaginatorError = StateError(
            'caiu',
          );
        }
        if (fault == 'livro fechado') r.h.controller.dispose();
        gate.complete();
        await r.settle();
        await tester.pump(const Duration(seconds: 1));
        expect(inView(TableSpinner), findsNothing);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
        if (fault == 'livro fechado') {
          await tester.pumpWidget(const SizedBox());
        } else {
          await r.close();
        }
      });
    }
  });

  group('atrás da tabela, o fundo que ela tinha no livro:', () {
    const table = '<table id="t"><tr><td>dado</td><td>valor</td></tr></table>';
    int behind(_Rig r) {
      final s = r.strips().single;
      final page =
          s.colors.pageBackground ?? s.paintContext!.fallbackBackground;
      // Também fora das faixas montadas.
      final box = r.tester.widget<ColoredBox>(
        find.descendant(
          of: find.byType(GalleyTableView),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(box.color.toARGB32(), page);
      return page;
    }

    for (final (name, css, body, wanted) in [
      (
        'fundo escuro de um ancestral',
        '.e{background:#222;color:#fff}',
        '<div class="e"><div>$table</div></div>',
        0xFF222222,
      ),
      (
        'o mais de dentro',
        '.a{background:#222} .b{background:#ddeeff}',
        '<div class="a"><div class="b">$table</div></div>',
        0xFFDDEEFF,
      ),
      (
        'translúcido sobre o do body',
        'body{background:#ffffff} .e{background:rgba(0,0,0,0.5)}',
        '<div class="e">$table</div>',
        0xFF7F7F7F,
      ),
      (
        'célula da tabela de fora',
        'td.e{background:#334455}',
        '<table><tr><td class="e">$table</td><td>x</td></tr></table>',
        0xFF334455,
      ),
      ('body claro', 'body{background:#fffbe6;color:#111}', table, 0xFFFFFBE6),
      (
        'html e body',
        'html{background:#eeeeee} body{background:#204060}',
        table,
        0xFF204060,
      ),
      (
        'o de uma caixa em linha não conta',
        'span{background:#222}',
        '<p><span>a</span></p>$table',
        0xFFFFFFFF,
      ),
      (
        'página translúcida',
        'body{background:rgba(0,0,0,0.5)}',
        table,
        0xFF7F7F7F,
      ),
      ('nenhum', '', table, 0xFFFFFFFF),
    ]) {
      testWidgets(name, (tester) async {
        final r = await _Rig.open(tester, body, css: css);
        await r.show(r.view(await r.table('t')));
        expect(behind(r).toRadixString(16), wanted.toRadixString(16));
        await r.close();
      });
    }

    testWidgets('com tema, o do tema; a troca só refaz a pintura', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        '<div class="e">$table</div>',
        css: '.e{background:#222;color:#fff}',
      );
      await r.show(r.view(await r.table('t')));
      expect(behind(r), 0xFF222222);
      final content = r.strips().single.content;
      final size = tester.getSize(find.byType(GalleyTableView));
      r.h.controller.preferences = _dark;
      await r.settle();
      // O que o tema deixa do livro, igual ao da página.
      expect(behind(r), 0xFF101010);
      expect(r.strips().single.content, same(content));
      expect(tester.getSize(find.byType(GalleyTableView)), size);
      r.h.controller.preferences = const ReaderPreferences();
      await r.settle();
      expect(behind(r), 0xFF222222);
      await r.close();
    });
  });

  group('no meio do trabalho:', () {
    /// Passo do trabalho em que o cenário corta.
    for (final frames in [0, 1, 3, 8, 20, 45]) {
      testWidgets('livro fechado, vista fechada e tabela trocada ($frames '
          'quadros)', (tester) async {
        for (final action in ['livro', 'vista', 'tabela']) {
          final r = await _Rig.open(
            tester,
            '${_wide(300, 300)}<table id="u"><tr><td>outra</td></tr></table>',
            microsPerChar: 60,
          );
          await r.pumpFree(r.view(await r.table('t')));
          for (var i = 0; i < frames; i++) {
            await r.frame();
          }
          switch (action) {
            case 'livro':
              r.h.controller.dispose();
              await tester.pump(const Duration(seconds: 1));
              expect(tester.takeException(), isNull);
              expect(r.waiting, isTrue);
              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(seconds: 1));
              expect(r.paint.live, 0);
              expect((r.h.measurer as TrackingMeasurer).live, 0);
              expect(tester.takeException(), isNull);
            case 'vista':
              await r.pumpFree(const SizedBox());
              await r.settle();
              await r.close();
            case 'tabela':
              await r.pumpFree(r.view(await r.table('u')));
              await r.settle();
              expect(r.text, 'outra');
              await r.close();
          }
        }
      });
    }

    testWidgets('livro fechado com o pedido no worker', (tester) async {
      final r = await _Rig.open(tester, _wide(5, 5));
      final gate = r.h.source.holdTable = Completer<void>();
      await r.pumpFree(r.view(await r.table('t')));
      await r.frame();
      r.h.controller.dispose();
      await r.settle();
      gate.complete();
      await r.settle();
      expect(r.waiting, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('ReaderTable: igual pelo livro e pelo lugar', (tester) async {
    const t = ReaderTable(
      position: DocumentPosition(1, 2, 0),
      naturalWidth: 3,
      isSqueezed: true,
      bookFingerprint: 'x',
    );
    const same = ReaderTable(
      position: DocumentPosition(1, 2, 0, href: 'a'),
      naturalWidth: 9,
      isSqueezed: false,
      bookFingerprint: 'x',
    );
    const other = ReaderTable(
      position: DocumentPosition(1, 2, 0),
      naturalWidth: 3,
      isSqueezed: true,
    );
    expect(t, same);
    expect(t.hashCode, same.hashCode);
    expect(t, isNot(other));
  });
}

/// A caixa de [node] nas coordenadas do nó pai (a vista).
Rect _inParent(SemanticsNode node) =>
    MatrixUtils.transformRect(node.transform ?? Matrix4.identity(), node.rect);
