// O trabalho em fatias do `GalleyNoteView` interrompido no meio: erro ao
// montar, largura, tema e nota trocados com trabalho em curso, fragmento que
// deixa de valer e livro trocado. Todo cenário termina sem parágrafo medido
// nem de pintura vivo.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reading/domain/notes.dart'
    show NoteDetection;
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart';
import '../../../support/notes_fixture.dart';

const Key _placeholder = Key('placeholder');

/// Medidor falso que gasta o relógio; com [broken], a leitura das linhas
/// falha dentro de `FragmentLayout.measure` (fora das proteções do paginador
/// e da pintura).
final class _Measurer implements TextMeasurer {
  late final FakeTextMeasurer inner;
  bool broken = false;

  /// Falha no layout: o paginador relata e deixa a nota sem faixa.
  bool brokenLayout = false;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) => brokenLayout
      ? throw StateError('quebrou')
      : _Measured(inner.layout(spec, width), this);

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _Measured(inner.relayout((previous as _Measured).inner, width), this);
}

final class _Measured implements MeasuredParagraph {
  _Measured(this.inner, this.owner);

  final MeasuredParagraph inner;
  final _Measurer owner;

  @override
  LineInfo lineAt(int index) {
    if (owner.broken &&
        '${StackTrace.current}'.contains('FragmentLayout.measure')) {
      throw StateError('quebrou');
    }
    return inner.lineAt(index);
  }

  @override
  ParagraphSpec get spec => inner.spec;
  @override
  double get width => inner.width;
  @override
  double get height => inner.height;
  @override
  int get lineCount => inner.lineCount;
  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes => inner.paintedPlaceholderBoxes;
  @override
  int offsetAt(double x, double y) => inner.offsetAt(x, y);
  @override
  List<LayoutRect> boxesFor(int start, int end) => inner.boxesFor(start, end);
  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);
  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth;
  @override
  void dispose() => inner.dispose();
}

/// Pintura que gasta o relógio: um parágrafo por fatia.
final class _SlowPaint implements PaintParagraphFactory {
  _SlowPaint(this.inner);

  final CountingPaintFactory inner;
  late final FakeClock clock;

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    clock.advance(100000);
    return inner.build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
  }
}

/// `r1` leva a uma nota de várias faixas; `r2`, a uma curta.
Future<NotesBook> _book([String word = 'Linha']) => notesBook({
  'cap1.xhtml':
      '<p>O barco<a epub:type="noteref" href="#n1" id="r1">1</a> partiu '
      'cedo<a epub:type="noteref" href="#n2" id="r2">2</a>.</p>'
      '<aside epub:type="footnote" id="n1">'
      '${[for (var i = 0; i < 25; i++) '<p>$word $i com texto comprido que quebra em várias linhas na vista.</p>'].join()}'
      '</aside>'
      '<aside epub:type="footnote" id="n2"><p>Outra nota curta.</p></aside>',
});

final class _Rig {
  _Rig(this.tester, this.h, this.measurer, this.paint, this.notes);

  final WidgetTester tester;
  final ControllerHarness h;
  final _Measurer measurer;
  final CountingPaintFactory paint;
  final NotesBook notes;

  static Future<_Rig> open(WidgetTester tester) async {
    final notes = (await tester.runAsync(_book))!;
    final measurer = _Measurer();
    final paint = CountingPaintFactory();
    final slow = _SlowPaint(paint);
    final h = ControllerHarness(
      measurer: measurer,
      paintFactory: slow,
      trackMeasurer: true,
    )..settler = tester.pump;
    measurer.inner = FakeTextMeasurer(clock: h.clock, microsPerChar: 60);
    slow.clock = h.clock;
    await h.openReady(notes.book);
    await h.drain();
    return _Rig(tester, h, measurer, paint, notes);
  }

  ReaderNote note(String id) {
    final call = notes.byId('cap1.xhtml', id);
    return ReaderNote(
      id: '0:$call',
      referenceStart: DocumentPosition(0, call, 0),
      referenceEnd: DocumentPosition(0, call + 1, 0),
      target: const DocumentPosition(0, 0, 0),
      anchorRect: Rect.zero,
      detection: NoteDetection.semantic,
    );
  }

  Future<void> show(String id, double width) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: GalleyNoteView(
              controller: h.controller,
              note: note(id),
              placeholder: const SizedBox(key: _placeholder, height: 7),
            ),
          ),
        ),
      ),
    ),
  );

  List<PageSnapshot> get strips => [
    for (final p in tester.widgetList<GalleyPage>(find.byType(GalleyPage)))
      p.snapshot!,
  ];

  String get text => [
    for (final s in strips)
      for (final p in s.content.paragraphs) p.spec.text,
  ].join('\n');

  /// Um quadro e uma fatia.
  Future<void> frame() async {
    await tester.pump();
    await h.driver.pump();
  }

  /// Quadros até [test] valer.
  Future<void> until(bool Function() test) async {
    for (var i = 0; !test(); i++) {
      if (i > 500) fail('não chegou lá em 500 quadros');
      await frame();
    }
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  /// Desmonta tudo e confere que nada ficou vivo.
  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(paint.live, 0, reason: 'parágrafos de pintura');
    expect((h.measurer as TrackingMeasurer).live, 0, reason: 'medidos');
  }
}

void main() {
  testWidgets('erro ao montar: placeholder e um diagnóstico; a '
      'reconstrução recupera; com conteúdo na tela, ele fica', (tester) async {
    final r = await _Rig.open(tester);
    r.measurer.broken = true;
    await r.show('r1', 300);
    await r.settle();
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(
      [
        for (final d in r.h.diagnostics(DiagnosticCodes.readerLayoutFailed))
          d.message,
      ],
      ['Failed to lay out the note: Bad state: quebrou'],
    );

    r.measurer.broken = false;
    await r.show('r1', 300);
    await r.settle();
    final shown = r.strips;
    expect(shown, isNotEmpty);

    r.measurer.broken = true;
    await r.show('r1', 200);
    await r.settle();
    expect(r.strips.first, same(shown.first));
    expect(r.h.diagnostics(DiagnosticCodes.readerLayoutFailed), hasLength(2));
    await r.close();
  });

  testWidgets('o layout falha na primeira abertura: a nota fica vazia, sem '
      'laço', (tester) async {
    final r = await _Rig.open(tester);
    r.measurer.brokenLayout = true;
    await r.show('r1', 300);
    await r.settle();
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.getSize(find.byType(GalleyNoteView)).height, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    r.measurer.brokenLayout = false;
    await r.close();
  });

  testWidgets('largura trocada no meio do trabalho: só a última aparece', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    for (var i = 0; i < 4; i++) {
      await r.frame();
    }
    expect(find.byKey(_placeholder), findsOneWidget, reason: 'em curso');
    await r.show('r1', 220);
    await r.until(() => r.strips.isNotEmpty);
    expect(r.strips.first.pageSize.width, 220);
    await r.settle();
    await r.close();
  });

  testWidgets('volta à largura da tela no meio do trabalho: o conteúdo não '
      'muda nenhuma vez', (tester) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    await r.settle();
    final shown = r.strips.first;
    await r.show('r1', 150);
    await r.frame();
    await r.show('r1', 300);
    for (var i = 0; i < 120; i++) {
      await r.frame();
      expect(r.strips.first, same(shown));
    }
    await r.close();
  });

  testWidgets('as faixas têm a altura da página e a largura dada, sem '
      'margens', (tester) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    await r.settle();
    final page = r.h.engine.shownLayoutConfig!.pageHeight;
    expect(r.strips.length, greaterThan(1));
    expect(r.strips.first.pageSize.height, greaterThan(page * 0.75));
    expect(r.strips.first.pageSize.height, lessThanOrEqualTo(page));
    expect(r.strips.first.content.paragraphs.first.width, 300);
    await r.close();
  });

  testWidgets('trabalho cancelado com faixas já pintadas: tudo é solto', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    final before = r.paint.live;
    await r.show('r1', 300);
    await r.settle();
    final perStrip = r.strips.first.content.paragraphs.length;
    final total = r.paint.live - before;
    expect(total, greaterThan(perStrip + 1));
    await r.show('r2', 300);
    await r.settle();

    // De novo a longa, até passar da primeira faixa sem chegar ao fim.
    final built = r.paint.built;
    await r.show('r1', 300);
    await r.until(() => r.paint.built - built > perStrip);
    expect(r.paint.built - built, lessThan(total));
    expect(find.byKey(_placeholder), findsOneWidget, reason: 'em curso');
    await r.close();
  });

  testWidgets('o fragmento deixa de valer: a vista pede outro sem esperar '
      'mais nada', (tester) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    await r.settle();
    expect(r.h.source.noteCalls, hasLength(1));
    readerNoteKitOf(r.h.controller)!.session.releaseNote(r.note('r1'));
    await r.settle();
    expect(r.h.source.noteCalls, hasLength(2));
    expect(find.byKey(_placeholder), findsNothing);
    await r.close();
  });

  testWidgets('a recarga falha: a nota antiga fica, sem laço nem quadro '
      'pedido; a próxima troca tenta de novo', (tester) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    await r.settle();
    final shown = r.strips.first;
    r.h.source.noteError = StateError('caiu');
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.5),
    );
    await r.settle();
    await r.show('r1', 300);
    await r.settle();
    expect(r.strips.first, same(shown));
    expect(r.h.source.noteCalls, hasLength(2), reason: 'sem laço');
    expect(tester.binding.hasScheduledFrame, isFalse);
    r.h.source.noteError = null;
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.25),
    );
    await r.settle();
    expect(r.h.source.noteCalls, hasLength(3));
    expect(r.strips.first.content, isNot(same(shown.content)));
    await r.close();
  });

  testWidgets('letra trocada com o pedido no worker: a nota aparece', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    final gate = r.h.source.holdNote = Completer<void>();
    await r.show('r1', 300);
    await r.settle();
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.5),
    );
    await r.settle();
    gate.complete();
    r.h.source.holdNote = null;
    await r.settle();
    expect(find.byKey(_placeholder), findsNothing);
    expect(r.h.source.noteCalls, hasLength(2));
    await r.close();
  });

  testWidgets('tema trocado duas vezes no meio: só o último aparece', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    for (final background in [0xFF101010, 0xFF202020]) {
      r.h.controller.preferences = ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: background,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      );
      await r.frame();
      await r.frame();
    }
    await r.until(() => r.strips.isNotEmpty);
    expect(r.strips.first.paintContext!.fallbackBackground, 0xFF202020);
    await r.settle();
    await r.close();
  });

  testWidgets('A→B→A com o primeiro pedido de A chegando por último: a nota '
      'na tela não é devolvida', (tester) async {
    final r = await _Rig.open(tester);
    final hold = r.h.source.holdNote = Completer<void>();
    await r.show('r1', 300);
    await r.frame();
    r.h.source.holdNote = null;
    await r.show('r2', 300);
    await r.settle();
    await r.show('r1', 300);
    await r.settle();
    final shown = r.strips.first;
    final calls = r.h.source.noteCalls.length;
    expect(calls, 3);

    hold.complete();
    await r.settle();
    expect(r.h.source.noteCalls, hasLength(calls));
    expect(r.strips.first, same(shown));
    await r.close();
  });

  testWidgets('outro livro com a mesma chamada: a nota mostrada é a dele', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.show('r1', 300);
    await r.settle();
    expect(r.text, contains('Linha 0'));
    final other = (await tester.runAsync(() => _book('Verso')))!;
    await r.h.openReady(other.book);
    await r.settle();
    expect(r.text, contains('Verso 0'));
    expect(r.text, isNot(contains('Linha')));
    await r.close();
  });
}
