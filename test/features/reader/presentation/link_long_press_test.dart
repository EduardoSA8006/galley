// Toque longo em link (0.3.0): o evento sai com o tipo, o texto, o trecho e a
// caixa do link; o interno espera o worker, e nada sai sobre outra página.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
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

    for (final MapEntry(key: name, value: move) in _moves.entries) {
      testWidgets('$name na espera: nada; o toque simples sai como hoje', (
        t,
      ) async {
        for (final long in [true, false]) {
          final r = await _open(t);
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

    testWidgets('goTo pedido antes do toque longo e pousado na espera: nada; '
        'sem ele, um evento', (t) async {
      for (final jump in [true, false]) {
        final r = await _open(t);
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
}
