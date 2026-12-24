// Toque longo em link (0.3.0): o evento sai com o tipo, o texto, o trecho e a
// caixa do link; o interno espera o worker, e nada sai sobre outra página.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/link_long_press_recognizer.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reading/domain/notes.dart' show subtreeEnd;
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/activation_rig.dart';

const _paged = GalleyLayout();
const _scroll = GalleyLayout(mode: ReadingMode.scroll);

/// Links de todo tipo na primeira página de um capítulo comprido; os outros
/// capítulos são só texto.
String _body(int spine) => spine > 0
    ? fillerText('c$spine', words: 900)
    : '<p>Veja <a href="http://x" id="ext">o site</a> e a '
          '<a href="#s2" id="sec">seção dois</a>.</p>'
          '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> corria '
          'para o mar<a epub:type="noteref" href="#n2" id="r2">2</a>.</p>'
          '<p>Antes do elo <a href="#s2" id="long">um elo bem comprido que '
          'não cabe no resto desta linha e continua na linha de baixo</a>.</p>'
          '<p dir="rtl">אבג <a href="#s2" id="rtl">דהו זחט</a> יכל</p>'
          '<p>Vai <a href="fora.xhtml" id="out">lá fora</a>.</p>'
          '<div><a href="http://y" id="fig"><img src="m.png" alt="Figura"/>'
          '</a></div>'
          '<div><a href="http://z" id="mute"><img src="m.png"/></a></div>'
          '<h2 id="s2">Seção dois</h2>'
          '${fillerText('p', words: 900)}'
          '<aside epub:type="footnote" id="n1"><p>A primeira nota.</p></aside>'
          '<aside epub:type="footnote" id="n2"><p>A segunda nota.</p></aside>';

Widget _plain(ActivationRig r) =>
    GalleyReader(controller: r.c, onTap: r.taps.add);

const _links = {LongPressTarget.link};
const _off = <LongPressTarget>{};

Widget Function(ActivationRig) _reader({
  Set<LongPressTarget> targets = _links,
  Set<ActivationTarget> doubles = const {},
  EdgeTapZones? edges,
  bool select = true,
}) =>
    (r) => GalleyReader(
      controller: r.c,
      onTap: r.taps.add,
      longPressTargets: targets,
      doubleTapTargets: doubles,
      edgeTaps: edges,
      enableSelection: select,
    );

Future<ActivationRig> _open(
  WidgetTester tester, {
  String Function(int spine) body = _body,
  int chapters = 3,
  Widget Function(ActivationRig) reader = _plain,
  GalleyLayout layout = _paged,
}) async {
  final r = await ActivationRig.open(
    tester,
    body: body,
    chapters: chapters,
    reader: reader,
    layout: layout,
    extra: {'OEBPS/m.png': pngOf(60, 50)},
  );
  await r.answer();
  r.h.events.clear();
  return r;
}

extension on ActivationRig {
  DocumentTree get tree => readerPaginatorOf(c)!.treeOf(0)!;

  int byId(String id) => tree.elementById(id)!;

  (DocumentPosition, DocumentPosition) rangeOf(String id) {
    final n = byId(id);
    return (
      DocumentPosition(0, n, 0),
      DocumentPosition(0, subtreeEnd(tree, n), 0),
    );
  }

  List<Rect> boxesOf(String id) {
    final (start, end) = rangeOf(id);
    final boxes = c.rectsFor(start, end);
    expect(boxes, isNotEmpty, reason: '$id está na tela');
    return boxes;
  }

  Rect boxOf(String id) => boxesOf(id).reduce((a, b) => a.expandToInclude(b));

  /// Um ponto em cima do link [id].
  Offset pointOf(String id) => boxesOf(id).first.center;

  LinkHit hitOf(String id) => session.linkHitAt(pointOf(id))!;

  void hold(String id) =>
      session.longPressHit(hitOf(id), via: InteractionKind.tap);

  List<LinkLongPressed> get held => events<LinkLongPressed>();

  List<ReaderEvent> get tapped => [
    ...events<NoteTapped>(),
    ...events<InternalLinkTapped>(),
    ...events<ExternalLinkTapped>(),
  ];

  /// O dedo (ou [kind]) desce em [p] e passa do prazo, sem soltar.
  Future<TestGesture> press(
    Offset p, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
    int buttons = kPrimaryButton,
  }) async {
    final g = await tester.startGesture(p, kind: kind, buttons: buttons);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    return g;
  }

  /// O texto logo antes do link `ext`.
  Offset get besideLink => boxOf('ext').centerLeft - const Offset(20, 0);

  int get recognizers => tester
      .widgetList<RawGestureDetector>(find.byType(RawGestureDetector))
      .where((d) => d.gestures.containsKey(LinkLongPressRecognizer<LinkHit>))
      .length;

  ScrollPosition get scroll => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(GalleyScrollView),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  /// Quadros e fatias até a resposta do worker chegar.
  Future<void> answer() async {
    await settle();
    await settle();
  }
}

/// O que tira o link da tela, ou refaz a página, com a resposta por vir.
final _moves = <String, Future<void> Function(ActivationRig r)>{
  'goTo': (r) => r.h.run(() => r.c.goToSpine(2)),
  'next': (r) => r.h.run(r.c.next),
  'letra nova': (r) async {
    final style = r.session.styleGeneration;
    r.c.preferences = const ReaderPreferences(fontSize: Preference(1.5));
    await r.h.until(() => r.session.styleGeneration != style);
    await r.settle();
  },
  'fala noutra página': (r) => r.h.run(
    () => r.c.showSpoken(
      const DocumentPosition(1, 0, 0),
      const DocumentPosition(1, 5, 0),
    ),
  ),
};

/// O que, num livro de uma página só, não muda nada na tela.
final _stays = <String, Future<void> Function(GalleyController c)>{
  'next no fim do livro': (c) => c.next(),
  'previous no começo': (c) => c.previous(),
  'goTo para a mesma página': (c) => c.goToSpine(0),
};

void main() {
  group('sessão', () {
    testWidgets('externo: a interação e o evento, na hora, sem worker', (
      t,
    ) async {
      final r = await _open(t);
      final box = r.boxOf('ext');
      r.hold('ext');
      await t.idle();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.tap),
        LinkLongPressed(
          link: ExternalLink(
            start: r.rangeOf('ext').$1,
            end: r.rangeOf('ext').$2,
            text: 'o site',
            uri: Uri.parse('http://x'),
          ),
          anchorRect: box,
        ),
      ]);
      expect(r.held.single.link.start.href, 'OEBPS/ch0.xhtml');
      expect(r.held.single.link.end.href, 'OEBPS/ch0.xhtml');
      expect(r.h.source.noteCalls, isEmpty);
      await r.close();
    });

    testWidgets('interno e nota: o mesmo destino e a mesma nota do toque '
        'simples; a nota abre', (t) async {
      final r = await _open(t);
      r.session.tapLink(r.pointOf('sec'));
      await r.answer();
      r.hold('sec');
      await r.answer();
      final internal = r.held.single.link as InternalLink;
      expect(internal.target, r.events<InternalLinkTapped>().single.target);
      expect(internal.target.node, r.byId('s2'));
      expect(internal.text, 'seção dois');

      r.h.events.clear();
      r.session.tapLink(r.pointOf('r1'));
      await r.answer();
      r.hold('r1');
      await r.answer();
      final event = r.held.single;
      final note = (event.link as NoteLink).note;
      expect(note, r.events<NoteTapped>().single.note);
      expect(event.link.text, '1');
      expect((event.fromNote, event.fromTable), (false, false));

      await r.pumpReader(
        (r) => Stack(
          children: [
            Positioned.fill(child: GalleyReader(controller: r.c)),
            Positioned(
              left: 0,
              top: 0,
              width: 300,
              child: GalleyNoteView(controller: r.c, note: note),
            ),
          ],
        ),
      );
      await r.answer();
      expect(
        find.descendant(
          of: find.byType(GalleyNoteView),
          matching: find.byType(GalleyPage),
        ),
        findsWidgets,
      );
      await r.close();
    });

    for (final layout in [_paged, _scroll]) {
      testWidgets('trecho e caixa: numa linha, em duas e da direita para a '
          'esquerda (${layout.mode.name})', (t) async {
        final r = await _open(t, layout: layout);
        expect(
          r.boxesOf('long').map((b) => b.top).toSet().length,
          greaterThan(1),
          reason: 'quebra em duas linhas',
        );
        for (final (id, text) in [
          ('sec', 'seção dois'),
          (
            'long',
            'um elo bem comprido que não cabe no resto desta linha e '
                'continua na linha de baixo',
          ),
          ('rtl', 'דהו זחט'),
        ]) {
          r.h.events.clear();
          r.hold(id);
          await r.answer();
          final event = r.held.single;
          expect(event.link.text, text);
          expect((event.link.start, event.link.end), r.rangeOf(id));
          expect(event.anchorRect, r.boxOf(id));
        }
        await r.close();
      });
    }

    testWidgets('link só com imagem: o alt; sem alt, vazio', (t) async {
      final r = await _open(t);
      r.hold('fig');
      r.hold('mute');
      await t.idle();
      expect(r.held.map((e) => e.link.text), ['Figura', '']);
      await r.close();
    });

    for (final layout in [_paged, _scroll]) {
      final mode = layout.mode.name;
      for (final MapEntry(key: name, value: move) in _moves.entries) {
        testWidgets('$name na espera ($mode): nada; o toque simples sai como '
            'hoje', (t) async {
          for (final long in [true, false]) {
            final r = await _open(t, layout: layout);
            final hold = r.h.source.holdNote = Completer<void>();
            if (long) {
              r.hold('r1');
            } else {
              r.session.tapLink(r.pointOf('r1'));
            }
            await move(r);
            hold.complete();
            await r.answer();
            expect(r.held, isEmpty);
            expect(r.tapped, hasLength(long ? 0 : 1));
            expect(t.takeException(), isNull);
            await r.close();
          }
        });
      }

      for (final MapEntry(key: name, value: stay) in _stays.entries) {
        testWidgets('$name na espera ($mode): a tela não muda, e o evento '
            'sai', (t) async {
          final r = await _open(
            t,
            layout: layout,
            chapters: 1,
            body: (_) =>
                '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> '
                'corria.</p>'
                '<aside epub:type="footnote" id="n1"><p>Nota.</p></aside>',
          );
          final box = r.boxOf('r1');
          final hold = r.h.source.holdNote = Completer<void>();
          r.hold('r1');
          await r.h.run(() => stay(r.c));
          expect(r.boxOf('r1'), box, reason: 'controle: nada mudou');
          hold.complete();
          await r.answer();
          expect(r.held.single.anchorRect, box);
          await r.close();
        });
      }

      testWidgets('goTo pedido antes do toque longo e pousado na espera '
          '($mode): nada; sem ele, um evento', (t) async {
        for (final jump in [true, false]) {
          final r = await _open(t, layout: layout);
          final hold = r.h.source.holdNote = Completer<void>();
          if (jump) {
            unawaited(r.c.goToSpine(2));
            expect(r.session.hasPendingRequest, isTrue);
          }
          r.hold('r1');
          if (jump) await r.h.until(() => r.h.currentPage?.spine == 2);
          hold.complete();
          await r.answer();
          expect(r.held, hasLength(jump ? 0 : 1));
          await r.close();
        }
      });

      testWidgets('a resposta chega com um salto ainda por pousar ($mode): '
          'nada; o externo, que não espera, sai', (t) async {
        final r = await _open(t, layout: layout);
        final hold = r.h.source.holdNote = Completer<void>();
        r.hold('r1');
        unawaited(r.c.goToSpine(2));
        hold.complete();
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.idle();
        expect(r.session.hasPendingRequest, isTrue);
        r.hold('ext');
        await t.idle();
        expect(r.held.map((e) => e.link), [isA<ExternalLink>()]);
        await r.answer();
        expect(r.held, hasLength(1));
        await r.close();
      });
    }

    testWidgets('rolagem, pelo leitor de tela: o link fora da tela não emite; '
        'à vista, sai', (t) async {
      final r = await _open(t, layout: _scroll);
      final (start, end) = r.rangeOf('ext');
      final box = r.boxOf('ext');
      final key = r.session.viewGeometry.first.$1;
      final action = r.session.linkLongPressActionOf(key, r.byId('ext'))!;
      for (final (by, count) in [(10.0, 1), (300.0, 0), (6000.0, 0)]) {
        r.scroll.jumpTo(by);
        await r.settle();
        // Controle: à vista; acima da tela, com a faixa ainda montada; e sem
        // caixa nenhuma.
        expect(r.c.rectsFor(start, end), switch (by) {
          10 => [box.shift(const Offset(0, -10))],
          300 => [box.shift(const Offset(0, -300))],
          _ => isEmpty,
        });
        r.h.events.clear();
        action();
        await t.idle();
        expect(r.held, hasLength(count), reason: '$by');
      }
      await r.close();
    });

    testWidgets('fala à vista na espera: o evento sai', (t) async {
      final r = await _open(t);
      final hold = r.h.source.holdNote = Completer<void>();
      r.hold('r1');
      final (start, end) = r.rangeOf('sec');
      await r.h.run(() => r.c.showSpoken(start, end));
      hold.complete();
      await r.answer();
      expect(r.held, hasLength(1));
      await r.close();
    });

    testWidgets('o worker falha: InternalLink com o destino', (t) async {
      final r = await _open(t);
      r.h.source.noteError = WorkerFailedException('caiu', fatal: false);
      r.hold('r1');
      await r.answer();
      expect((r.held.single.link as InternalLink).target.node, r.byId('n1'));
      expect(t.takeException(), isNull);
      await r.close();
    });

    testWidgets('toque simples noutro link na espera: só o dele', (t) async {
      final r = await _open(t);
      final hold = r.h.source.holdNote = Completer<void>();
      r.hold('r1');
      r.session.tapLink(r.pointOf('r2'));
      hold.complete();
      await r.answer();
      expect(r.held, isEmpty);
      expect(
        r.events<NoteTapped>().single.note.referenceStart.node,
        r.byId('r2'),
      );
      await r.close();
    });

    testWidgets('controller descartado na espera: nada, sem exceção', (
      t,
    ) async {
      final r = await _open(t);
      final hold = r.h.source.holdNote = Completer<void>();
      r.hold('r1');
      await r.close();
      hold.complete();
      await t.pump(const Duration(seconds: 1));
      expect(r.held, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('link fora do spine e seleção ativa: o link não toma o gesto', (
      t,
    ) async {
      final r = await _open(t);
      final out = r.pointOf('out');
      expect(r.session.linkHitAt(out), isNull);
      final entry = r.h.engine.readings!.peek(0)!.links.linkAt(r.byId('out'))!;
      expect(
        r.session.longPressLink(
          0,
          entry,
          text: 'lá fora',
          anchorRect: () => Rect.largest,
          via: InteractionKind.tap,
        ),
        isFalse,
      );
      await t.idle();
      expect(r.h.events, isEmpty);

      final sec = r.pointOf('sec');
      expect(r.session.linkHitAt(sec), isNotNull);
      final (start, end) = r.rangeOf('ext');
      r.c.select(start, end);
      await r.answer();
      expect(r.session.linkHitAt(sec), isNull);
      await r.close();
    });

    testWidgets('link que fecha o capítulo: o trecho seleciona o texto dele', (
      t,
    ) async {
      final r = await _open(
        t,
        chapters: 2,
        body: (i) => i > 0
            ? '<p>Outro.</p>'
            : '<p>Texto e <a href="http://x" id="last">último elo</a></p>',
      );
      r.hold('last');
      await t.idle();
      final link = r.held.single.link;
      r.c.select(link.start, link.end);
      await r.answer();
      expect(r.c.selection.value!.text, 'último elo');
      expect(link.text, 'último elo');
      await r.close();
    });
  });

  for (final layout in [_paged, _scroll]) {
    group('gesto, ${layout.mode.name}:', () {
      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
        testWidgets('${kind.name}: o evento sai antes de soltar; arrastar e '
            'soltar não fazem mais nada', (t) async {
          final r = await _open(t, layout: layout, reader: _reader());
          final p = r.pointOf('ext');
          final g = await r.press(p, kind: kind);
          expect(r.h.events, [
            const ReaderInteraction(kind: InteractionKind.tap),
            isA<LinkLongPressed>().having(
              (e) => e.anchorRect,
              'caixa',
              r.boxOf('ext'),
            ),
          ]);
          expect(r.c.selection.value, isNull);
          await g.moveBy(const Offset(120, 60));
          await t.pump();
          await g.up();
          await r.answer();
          expect(r.h.events, hasLength(2));
          expect(r.c.selection.value, isNull);
          expect(r.taps, isEmpty);
          // O toque simples segue igual.
          await t.tapAt(p, kind: kind);
          await t.pump();
          expect(r.events<ExternalLinkTapped>(), hasLength(1));
          await r.close();
        });
      }

      testWidgets('soltar antes da resposta: o evento sai quando ela chega', (
        t,
      ) async {
        final r = await _open(t, layout: layout, reader: _reader());
        final hold = r.h.source.holdNote = Completer<void>();
        final g = await r.press(r.pointOf('r1'));
        await g.up();
        await r.answer();
        expect(r.held, isEmpty);
        hold.complete();
        await r.answer();
        expect(r.held.single.link, isA<NoteLink>());
        expect(r.tapped, isEmpty);
        await r.close();
      });

      testWidgets('fora do link e com seleção ativa, seleciona', (t) async {
        final r = await _open(t, layout: layout, reader: _reader());
        await (await r.press(r.besideLink)).up();
        await r.answer();
        expect(r.c.selection.value!.text, 'Veja');
        await (await r.press(r.boxOf('sec').centerLeft + const Offset(8, 0)))
            .up();
        await r.answer();
        expect(r.c.selection.value!.text, 'seção');
        expect(r.held, isEmpty);
        await r.close();
      });

      testWidgets('link sem destino no livro: seleciona a palavra', (t) async {
        final r = await _open(t, layout: layout, reader: _reader());
        await (await r.press(r.boxOf('out').centerLeft + const Offset(4, 0)))
            .up();
        await r.answer();
        expect(r.c.selection.value!.text, 'lá');
        expect(r.held, isEmpty);
        await r.close();
      });

      testWidgets('o link vence a imagem e a tabela do toque duplo', (t) async {
        const doubles = {ActivationTarget.image, ActivationTarget.table};
        String row(String cell) =>
            '<tr><td>${List.filled(30, 'uma').join(' ')}</td><td>$cell</td>'
            '</tr>';
        final wide = List.filled(30, 'outra').join(' ');
        final r = await _open(
          t,
          layout: layout,
          reader: _reader(doubles: doubles),
          body: (_) =>
              '<div><a href="http://y" id="fig"><img src="m.png"/></a></div>'
              '<table>${row(wide)}${row(wide)}'
              '${row('<a href="http://t" id="cell">um elo</a> $wide')}</table>',
        );
        final cell = r.pointOf('cell');
        expect(
          r.session.activationAt(cell + const Offset(0, 40), doubles)?.target,
          ActivationTarget.table,
          reason: 'controle: a tabela é alvo',
        );
        for (final id in ['fig', 'cell']) {
          await (await r.press(r.pointOf(id))).up();
          await r.answer();
        }
        expect(r.held.map((e) => (e.link as ExternalLink).uri.host), [
          'y',
          't',
        ]);
        expect(r.events<ImageActivated>(), isEmpty);
        expect(r.events<TableActivated>(), isEmpty);
        await r.close();
      });

      testWidgets('sem seleção: o evento no link; fora, segurar e soltar é um '
          'toque', (t) async {
        final r = await _open(
          t,
          layout: layout,
          reader: _reader(select: false),
        );
        await (await r.press(r.pointOf('ext'))).up();
        await r.answer();
        expect(r.held, hasLength(1));
        expect(r.tapped, isEmpty);
        final p = r.besideLink;
        await (await r.press(p)).up();
        await r.answer();
        expect(r.taps, [p]);
        expect(r.held, hasLength(1));
        await r.close();
      });

      testWidgets('botão direito: nada', (t) async {
        final r = await _open(t, layout: layout, reader: _reader());
        final g = await r.press(
          r.pointOf('ext'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await g.up();
        await r.answer();
        expect(r.held, isEmpty);
        await r.close();
      });

      testWidgets('um segundo dedo fora do link não tira o gesto dele', (
        t,
      ) async {
        final r = await _open(t, layout: layout, reader: _reader());
        final g = await t.startGesture(r.pointOf('ext'));
        await t.pump(const Duration(milliseconds: 100));
        final other = await t.startGesture(const Offset(200, 500), pointer: 77);
        await t.pump(const Duration(milliseconds: 450));
        expect(r.held, hasLength(1));
        await other.up();
        await g.up();
        await r.answer();
        expect(r.held, hasLength(1));
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('o app vira a página com o dedo na tela: nada', (t) async {
        final r = await _open(t, layout: layout, reader: _reader());
        final g = await t.startGesture(r.pointOf('ext'));
        await t.pump(const Duration(milliseconds: 100));
        await r.h.run(r.c.next);
        await t.pump(const Duration(milliseconds: 600));
        await g.up();
        await t.pump(const Duration(seconds: 1));
        await r.answer();
        expect(r.held, isEmpty);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('a letra muda com o dedo na tela e outro link fica sob '
          'ele: nada; sem mudar, sai', (t) async {
        for (final change in [true, false]) {
          final r = await _open(
            t,
            layout: layout,
            reader: _reader(),
            body: (_) =>
                [for (var i = 0; i < 300; i++) '<a href="http://h$i">elo$i</a>']
                    .join(' '),
          );
          const p = Offset(150, 200);
          var at = p;
          while (r.session.linkHitAt(at) == null) {
            at += const Offset(0, 3);
            expect(at.dy, lessThan(260));
          }
          final before = r.session.linkHitAt(at)!;
          final g = await t.startGesture(at);
          await t.pump(const Duration(milliseconds: 50));
          if (change) {
            final style = r.session.styleGeneration;
            r.c.preferences = const ReaderPreferences(
              fontSize: Preference(1.5),
            );
            await r.h.until(() => r.session.styleGeneration != style);
            await r.settle();
            final now = r.session.linkHitAt(at);
            expect(now, isNotNull, reason: 'controle: há um link ali');
            expect(before.isSameAs(now), isFalse, reason: 'e é outro');
          }
          expect(r.held, isEmpty);
          await t.pump(const Duration(milliseconds: 600));
          await g.up();
          await r.answer();
          expect(r.held, hasLength(change ? 0 : 1));
          await r.close();
        }
      });

      testWidgets('desligado: nenhum reconhecedor, e segurar o link '
          'seleciona', (t) async {
        final r = await _open(t, layout: layout);
        expect(r.recognizers, 0);
        final p = r.boxOf('sec').centerLeft + const Offset(8, 0);
        await (await r.press(p)).up();
        await r.answer();
        expect(r.c.selection.value!.text, 'seção');
        expect(r.held, isEmpty);
        // Controle: ligado, o reconhecedor está lá.
        await r.pumpReader(_reader());
        expect(r.recognizers, 1);
        await r.close();
      });

      testWidgets('desligar com o dedo na tela: nada, sem exceção', (t) async {
        final r = await _open(t, layout: layout, reader: _reader());
        final g = await t.startGesture(r.pointOf('ext'));
        await t.pump(const Duration(milliseconds: 100));
        await r.pumpReader(_reader(targets: _off));
        await t.pump(const Duration(milliseconds: 600));
        await g.up();
        await r.answer();
        expect(r.held, isEmpty);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('ligar e desligar no meio do capítulo não mexe na leitura', (
        t,
      ) async {
        final r = await _open(
          t,
          layout: layout,
          reader: _reader(targets: _off),
        );
        ScrollPosition? before;
        if (layout == _scroll) {
          before = r.scroll..jumpTo(700);
        } else {
          await r.h.run(r.c.next);
          await t.pumpAndSettle();
        }
        await r.settle();
        await t.pump(const Duration(seconds: 1));
        final position = r.c.value.resumePosition;
        final pixels = before?.pixels;
        r.h.events.clear();
        for (final targets in [_links, _off, _links]) {
          await r.pumpReader(_reader(targets: targets));
          await r.settle();
          await t.pump(const Duration(seconds: 1));
          expect(r.recognizers, targets.length);
          expect(r.c.value.resumePosition, position);
          if (before != null) {
            expect(r.scroll, same(before));
            expect(r.scroll.pixels, pixels);
          }
        }
        expect(r.h.events, isEmpty);
        await r.close();
      });
    });
  }

  testWidgets('páginas: segurar um link na borda de virar é do link', (
    t,
  ) async {
    const edges = EdgeTapZones(fraction: 0.4);
    final r = await _open(t, reader: _reader(edges: edges));
    final p = r.pointOf('ext');
    expect(p.dx, lessThan(448 * 0.4));
    await (await r.press(p)).up();
    await r.answer();
    expect(r.held, hasLength(1));
    expect(r.events<PageChanged>(), isEmpty);
    await r.close();
  });

  testWidgets(
    'páginas: o dedo desce durante a virada: o link não toma o gesto, '
    'que fica com o app',
    (t) async {
      var outer = 0;
      // Um link só, por várias páginas: o mesmo sob o dedo do começo ao fim.
      final r = await _open(
        t,
        reader: (r) => GestureDetector(
          onLongPress: () => outer++,
          child: _reader(select: false)(r),
        ),
        body: (i) => i > 0
            ? _body(i)
            : '<p><a href="http://x">'
                  '${List.filled(900, 'elo').join(' ')}</a></p>',
      );
      var p = const Offset(150, 200);
      while (r.session.linkHitAt(p) == null) {
        p += const Offset(0, 3);
        expect(p.dy, lessThan(260));
      }
      await r.h.run(r.c.next);
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(r.session.linkHitAt(p), isNotNull, reason: 'controle');
      // O dedo segura a virada no meio: ela segue em movimento até soltar.
      await (await r.press(p)).up();
      await t.pumpAndSettle();
      await r.answer();
      expect(r.held, isEmpty);
      expect(outer, 1);
      // Controle: parada, o evento sai.
      await (await r.press(p)).up();
      await r.answer();
      expect(r.held, hasLength(1));
      expect(outer, 1);
      await r.close();
    },
  );

  testWidgets('rolagem: o toque que para o arremesso: nada', (t) async {
    final r = await _open(
      t,
      layout: _scroll,
      reader: _reader(),
      body: (_) => List.filled(
        80,
        '<p><a href="http://x">um elo que ocupa a linha quase toda</a></p>',
      ).join(),
    );
    await t.fling(find.byType(GalleyScrollView), const Offset(0, -300), 1500);
    await t.pump(const Duration(milliseconds: 16));
    expect(r.scroll.isScrollingNotifier.value, isTrue);
    const p = Offset(150, 300);
    await (await r.press(p)).up();
    await r.answer();
    expect(r.scroll.isScrollingNotifier.value, isFalse);
    expect(r.held, isEmpty);
    // Controle: parada, o link sob o mesmo ponto responde.
    r.c.clearSelection();
    var at = p;
    while (r.session.linkHitAt(at) == null) {
      at += const Offset(0, 4);
      expect(at.dy, lessThan(340));
    }
    await (await r.press(at)).up();
    await r.answer();
    expect(r.held, hasLength(1));
    await r.close();
  });
}
