// Toque duplo sobre alvos (0.3.0): a espera só existe em cima de um alvo
// pedido, nenhum toque simples se perde, e os outros gestos seguem iguais.
// Dois detalhes do Flutter sustentam isto (a recusa pelo filtro de botões
// devolve o primeiro toque na hora; o segundo toque longe demais seria
// ignorado sem soltar o primeiro): se mudarem, "dois alvos" e "a mais de
// 100 px" falham.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/target_double_tap_recognizer.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';

import '../../../support/activation_rig.dart';

const _image = {ActivationTarget.image};
const _off = <ActivationTarget>{};
const _paged = GalleyLayout();
const _scroll = GalleyLayout(mode: ReadingMode.scroll);

/// Uma imagem de 400 × 300 no começo de um capítulo comprido, entre dois
/// textos.
String _body(int spine) =>
    '<p>Linha de cima.</p><div><img src="m.png" alt="Mapa"/></div>'
    '${fillerText('p', words: 700)}';

Widget Function(ActivationRig) _reader(
  Set<ActivationTarget> targets, {
  EdgeTapZones? edges,
  PageTransition transition = PageTransitions.slide,
}) =>
    (r) => GalleyReader(
      controller: r.c,
      onTap: r.taps.add,
      edgeTaps: edges,
      transition: transition,
      doubleTapTargets: targets,
    );

Future<ActivationRig> _open(
  WidgetTester tester, {
  Set<ActivationTarget> targets = _image,
  GalleyLayout layout = _paged,
  EdgeTapZones? edges,
  String Function(int spine) body = _body,
  Map<String, Object> extra = const {},
  int w = 400,
  int h = 300,
  String spineAttrs = '',
  Size size = const Size(448, 624),
  PageTransition transition = PageTransitions.slide,
}) => ActivationRig.open(
  tester,
  body: body,
  reader: _reader(targets, edges: edges, transition: transition),
  layout: layout,
  extra: {'OEBPS/m.png': pngOf(w, h), ...extra},
  spineAttrs: spineAttrs,
  size: size,
);

const _short = Duration(milliseconds: 60);
const _past = Duration(milliseconds: 301);

extension on ActivationRig {
  List<ImageActivated> get activated => events<ImageActivated>();

  /// Dois toques com [gap] entre eles.
  Future<void> twice(Offset a, [Offset? b, Duration gap = _short]) async {
    await tester.tapAt(a);
    await tester.pump(gap);
    await tester.tapAt(b ?? a);
    await tester.pump();
  }

  /// O relógio passa da espera e os eventos chegam.
  Future<void> wait() async {
    await tester.pump(_past);
    await tester.pump();
  }

  ScrollPosition get scroll => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(GalleyScrollView),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  int get recognizers => tester
      .widgetList<RawGestureDetector>(find.byType(RawGestureDetector))
      .where((d) => d.gestures.containsKey(TargetDoubleTapRecognizer))
      .length;
}

void main() {
  for (final (mode, layout) in [('páginas', _paged), ('rolagem', _scroll)]) {
    group(mode, () {
      testWidgets('toque duplo no alvo: um evento, nenhum onTap', (t) async {
        final r = await _open(t, layout: layout);
        r.h.events.clear();
        await r.twice(r.imageRect().center);
        await r.wait();
        expect(r.h.events, [
          const ReaderInteraction(kind: InteractionKind.tap),
          isA<ImageActivated>(),
        ]);
        expect(r.activated.single.anchorRect, r.imageRect());
        expect(r.taps, isEmpty);
        // Outro duplo em seguida, no mesmo alvo.
        await r.twice(r.imageRect().center);
        await r.wait();
        expect(r.activated, hasLength(2));
        expect(r.taps, isEmpty);
        await r.close();
      });

      testWidgets('toque simples: fora do alvo na hora, no alvo depois da '
          'espera', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        const text = Offset(200, 500);
        await t.tapAt(text);
        expect(r.taps, [text]);
        await t.tapAt(c);
        await t.pump(const Duration(milliseconds: 299));
        expect(r.taps, [text]);
        await t.pump(const Duration(milliseconds: 2));
        expect(r.taps, [text, c]);
        expect(r.activated, isEmpty);
        await r.close();
      });

      testWidgets('desligado: nenhum reconhecedor, onTap na hora, dois '
          'toques são dois onTap', (t) async {
        final r = await _open(t, layout: layout, targets: _off);
        final c = r.imageRect().center;
        expect(r.recognizers, 0);
        await t.tapAt(c);
        expect(r.taps, [c]);
        await t.tapAt(c);
        expect(r.taps, [c, c]);
        await r.wait();
        expect(r.activated, isEmpty);
        // Controle: ligado, o reconhecedor está lá.
        await r.pumpReader(_reader(_image));
        expect(r.recognizers, 1);
        await r.close();
      });

      testWidgets('toque duplo fora do alvo: dois onTap, sem espera', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        await t.tapAt(const Offset(200, 500));
        await t.pump(_short);
        await t.tapAt(const Offset(200, 500));
        expect(r.taps, hasLength(2));
        await r.close();
      });

      testWidgets(
        'alvo e depois texto (e o contrário): dois toques, na ordem',
        (t) async {
          final r = await _open(t, layout: layout);
          final a = r.imageRect().bottomCenter - const Offset(0, 10);
          final b = a + const Offset(0, 40);
          await t.tapAt(a);
          await t.pump(_short);
          await t.tapAt(b);
          // O segundo toque solta o primeiro, sem esperar o relógio.
          expect(r.taps, [a, b]);
          await t.tapAt(b);
          await t.tapAt(a);
          await r.wait();
          expect(r.taps, [a, b, b, a]);
          expect(r.activated, isEmpty);
          expect(t.takeException(), isNull);
          await r.close();
        },
      );

      testWidgets('dois alvos: dois toques simples', (t) async {
        final r = await _open(
          t,
          layout: layout,
          body: (_) =>
              '<div><img src="m.png"/></div><div><img src="n.png"/></div>'
              '${fillerText('p', words: 700)}',
          w: 200,
          h: 80,
          extra: {'OEBPS/n.png': pngOf(200, 80)},
        );
        final a = r.imageRect().center;
        final b = r.imageRect('n.png').center;
        expect((a - b).distance, lessThan(kDoubleTapSlop));
        await r.twice(a, b);
        await r.wait();
        expect(r.taps, [a, b]);
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
        // Um toque em A e, passada a espera, um duplo em B.
        await t.tapAt(a);
        await t.pump(_past);
        await r.twice(b);
        await r.wait();
        expect(r.taps, [a, b, a]);
        expect(r.activated.single.image.href, 'OEBPS/n.png');
        await r.close();
      });

      testWidgets('no mesmo alvo: 99 px é duplo, 101 px são dois toques', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await r.twice(c, c + const Offset(99, 0));
        await r.wait();
        expect(r.activated, hasLength(1));
        expect(r.taps, isEmpty);
        await r.twice(c, c + const Offset(101, 0));
        await r.wait();
        expect(r.activated, hasLength(1));
        expect(r.taps, [c, c + const Offset(101, 0)]);
        expect(t.takeException(), isNull);
        // Longe do primeiro toque, já entregue: um duplo novo.
        await t.tapAt(c - const Offset(101, 0));
        await t.pump(_past);
        await r.twice(c);
        await r.wait();
        expect(r.activated, hasLength(2));
        expect(r.taps, hasLength(3));
        await r.close();
      });

      testWidgets('toques rápidos demais (menos de 40 ms) não se perdem', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await r.twice(c, c, const Duration(milliseconds: 20));
        await r.wait();
        expect(r.taps, [c, c]);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('dois dedos juntos no alvo: nenhum evento, sem exceção', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        final g1 = await t.startGesture(c - const Offset(30, 0));
        final g2 = await t.startGesture(c + const Offset(30, 0), pointer: 77);
        await g1.up();
        await g2.up();
        await r.wait();
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
        // O reconhecedor ficou limpo.
        await r.twice(c);
        await r.wait();
        expect(r.activated, hasLength(1));
        await r.close();
      });

      testWidgets('toque longo sobre a imagem seleciona, também logo depois '
          'de um toque', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await t.longPressAt(c);
        await r.settle();
        expect(r.session.selection.isActive, isTrue);
        // Com seleção, o toque a limpa na hora.
        await t.tapAt(c);
        expect(r.session.selection.isActive, isFalse);
        expect(r.taps, isEmpty);
        await t.tapAt(c);
        await t.pump(_short);
        await t.longPressAt(c);
        await r.settle();
        expect(r.session.selection.isActive, isTrue);
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
        // O toque engolido pelo toque longo não marca o seguinte.
        r.c.clearSelection();
        r.taps.clear();
        await t.tapAt(const Offset(200, 500));
        expect(r.taps, hasLength(1));
        await r.close();
      });

      testWidgets('link na imagem: na hora, sem espera nem evento de imagem', (
        t,
      ) async {
        final r = await _open(
          t,
          layout: layout,
          body: (_) =>
              '<div><a href="http://x"><img src="m.png"/></a></div>'
              '${fillerText('p')}',
        );
        await t.tapAt(r.imageRect().center);
        await t.pump();
        expect(r.events<ExternalLinkTapped>(), hasLength(1));
        await t.tapAt(r.imageRect().center);
        await r.wait();
        expect(r.events<ExternalLinkTapped>(), hasLength(2));
        expect(r.activated, isEmpty);
        expect(r.taps, isEmpty);
        await r.close();
      });

      testWidgets('destaque sobre a imagem: o toque simples chega a ele '
          'depois da espera; o duplo abre a imagem', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        final range = r.session.wordAt(c)!;
        r.c.highlights = [
          Highlight(
            id: 'h',
            start: range.start,
            end: range.end,
            style: const HighlightStyle.background(0xFFFFFF00),
          ),
        ];
        await r.settle();
        await t.tapAt(c);
        await t.pump(_short);
        expect(r.events<HighlightTapped>(), isEmpty);
        await r.wait();
        expect(r.events<HighlightTapped>(), hasLength(1));
        await r.twice(c);
        await r.wait();
        expect(r.events<HighlightTapped>(), hasLength(1));
        expect(r.activated, hasLength(1));
        await r.close();
      });

      testWidgets('desligar durante a espera: o app pode reconstruir no '
          'onTap', (t) async {
        final r = await _open(t, layout: layout);
        // O mesmo tipo de árvore antes e depois: só os alvos mudam.
        Widget Function(ActivationRig) stateful(
          Set<ActivationTarget> targets,
        ) =>
            (r) => StatefulBuilder(
              builder: (context, setState) => GalleyReader(
                controller: r.c,
                onTap: (p) => setState(() => r.taps.add(p)),
                doubleTapTargets: targets,
              ),
            );
        await r.pumpReader(stateful(_image));
        await r.settle();
        final c = r.imageRect().center;
        await t.tapAt(c);
        await t.pump(_short);
        expect(r.taps, isEmpty);
        await r.pumpReader(stateful(_off));
        expect(t.takeException(), isNull);
        expect(r.taps, [c]);
        await r.close();
      });

      testWidgets('alvos trocados para {} durante a espera: o toque chega e o '
          'segundo é simples', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await t.tapAt(c);
        await t.pump(_short);
        await r.pumpReader(_reader(_off));
        expect(r.taps, [c]);
        await t.tapAt(c);
        await r.wait();
        expect(r.taps, [c, c]);
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('leitor fora da árvore durante a espera: nada sai', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        await t.tapAt(r.imageRect().center);
        await t.pump(_short);
        await t.pumpWidget(const SizedBox());
        await t.pump(_past);
        expect(r.taps, isEmpty);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('livro trocado entre os dois toques: nenhum evento', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await t.tapAt(c);
        await t.pump(_short);
        unawaited(r.c.open(r.book));
        await r.ready();
        r.taps.clear();
        r.h.events.clear();
        await t.tapAt(c);
        await r.wait();
        expect(r.activated, isEmpty);
        expect(r.taps, [c]);
        // O toque no livro antigo não conta no novo.
        expect(r.events<ReaderInteraction>(), hasLength(1));
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('o toque noutro lugar não herda a espera da imagem', (
        t,
      ) async {
        final r = await _open(t, layout: layout);
        final rect = r.imageRect();
        final c = rect.bottomCenter - const Offset(0, 6);
        final below = rect.bottomCenter + const Offset(0, 6);
        // O segundo toque na imagem vira toque longo: o primeiro se perde.
        await t.tapAt(c);
        await t.pump(_short);
        await t.longPressAt(c);
        await r.settle();
        r.c.clearSelection();
        r.taps.clear();
        await t.tapAt(below);
        expect(r.taps, [below]);
        // Um dedo no texto enquanto outro toca a imagem.
        r.taps.clear();
        const text = Offset(200, 500);
        final finger = await t.startGesture(text);
        await t.tapAt(c, pointer: 78);
        await t.pump(_past);
        await finger.up();
        expect(r.taps, [text]);
        await r.close();
      });

      testWidgets('controller descartado com o segundo dedo na tela: nenhum '
          'evento', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await t.tapAt(c);
        await t.pump(_short);
        final g = await t.startGesture(c);
        await t.pumpWidget(const SizedBox());
        r.c.dispose();
        await g.up();
        await t.pump(const Duration(seconds: 11));
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
      });

      testWidgets('arraste a partir da imagem e alvos desligados: o toque '
          'seguinte chega na hora', (t) async {
        final r = await _open(t, layout: layout);
        final c = r.imageRect().center;
        await t.dragFrom(
          c,
          layout == _scroll ? const Offset(0, -350) : const Offset(-300, 0),
        );
        await t.pumpAndSettle();
        await r.pumpReader(_reader(_off));
        await t.pump(const Duration(minutes: 1));
        r.taps.clear();
        await t.tapAt(c);
        expect(r.taps, [c]);
        await r.close();
      });

      testWidgets('toque descartado pela mudança de página conta como '
          'interação', (t) async {
        final r = await _open(t, layout: layout);
        r.h.events.clear();
        await t.tapAt(r.imageRect().center);
        await t.pump(_short);
        await r.h.run(r.c.next);
        await r.wait();
        await t.pumpAndSettle();
        await r.settle();
        expect(r.taps, isEmpty);
        expect(r.events<ReaderInteraction>(), [
          const ReaderInteraction(kind: InteractionKind.tap),
        ]);
        await r.close();
      });

      testWidgets('link que não leva a lugar nenhum não tira a imagem', (
        t,
      ) async {
        final r = await _open(
          t,
          layout: layout,
          body: (_) =>
              '<div><a href="fora.xhtml"><img src="m.png"/></a></div>'
              '${fillerText('p')}',
        );
        await r.twice(r.imageRect().center);
        await r.wait();
        expect(r.activated, hasLength(1));
        await r.close();
      });

      testWidgets('ligar e desligar no meio do capítulo não mexe na leitura', (
        t,
      ) async {
        final r = await _open(t, layout: layout, targets: _off);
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
        for (final targets in [_image, _off, _image]) {
          await r.pumpReader(_reader(targets));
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

  group('páginas', () {
    testWidgets('borda sobre a imagem vira na hora; o centro abre; sem '
        'edgeTaps a borda abre', (t) async {
      final r = await _open(t, edges: const EdgeTapZones());
      final rect = r.imageRect();
      final edge = Offset(rect.right - 5, rect.center.dy);
      await r.twice(rect.center);
      await r.wait();
      expect(r.activated, hasLength(1));
      r.h.events.clear();
      await t.tapAt(edge);
      await t.pump();
      expect(r.events<PageChanged>(), hasLength(1));
      await t.pumpAndSettle();
      await r.h.run(r.c.previous);
      await t.pumpAndSettle();
      await r.pumpReader(_reader(_image));
      await r.twice(edge);
      await r.wait();
      expect(r.activated, hasLength(1));
      expect(r.taps, isEmpty);
      await r.close();
    });

    for (final transition in [PageTransitions.slide, PageTransitions.none]) {
      testWidgets('página que muda durante a espera '
          '(${transition == PageTransitions.none ? 'seca' : 'animada'}): o '
          'toque é descartado', (t) async {
        final r = await _open(t, transition: transition);
        final c = r.imageRect().center;
        await t.tapAt(c);
        await t.pump(_short);
        await r.h.run(r.c.next);
        expect(r.h.state.page, 2);
        await r.wait();
        await t.pumpAndSettle();
        expect(r.taps, isEmpty);
        expect(r.activated, isEmpty);
        // O toque seguinte, noutra página, é um toque comum.
        await t.tapAt(c);
        expect(r.taps, [c]);
        await r.close();
      });
    }

    testWidgets('virada do app com o segundo dedo na tela: nenhum evento', (
      t,
    ) async {
      final r = await _open(t);
      final c = r.imageRect().center;
      for (final late in [Duration.zero, _short]) {
        await t.tapAt(c);
        await t.pump(_short);
        final g = await t.startGesture(c);
        await r.h.run(r.c.next);
        await t.pump(late);
        await g.up();
        await r.wait();
        await t.pumpAndSettle();
        await r.settle();
        expect(r.activated, isEmpty);
        await r.h.run(() => r.c.goToSpine(0));
        await t.pumpAndSettle();
        await r.settle();
      }
      expect(t.takeException(), isNull);
      await r.close();
    });

    testWidgets('toque durante a virada não é o primeiro de um duplo', (
      t,
    ) async {
      final r = await _open(t);
      await r.h.run(r.c.next);
      await t.pump(const Duration(milliseconds: 60));
      const c = Offset(224, 200);
      // Assenta de volta na página da imagem.
      await t.tapAt(c);
      await t.pumpAndSettle(const Duration(milliseconds: 20));
      expect(r.h.state.page, 1);
      await t.tapAt(c);
      await r.wait();
      expect(r.activated, isEmpty);
      expect(r.taps, [c]);
      await r.close();
    });

    testWidgets('arrastar a partir da imagem vira a página, também logo '
        'depois de um toque', (t) async {
      final r = await _open(t);
      final c = r.imageRect().center;
      await t.flingFrom(c, const Offset(-300, 0), 2000);
      await t.pumpAndSettle();
      expect(r.h.state.page, 2);
      await r.h.run(r.c.previous);
      await t.pumpAndSettle();
      await t.tapAt(c);
      await t.pump(_short);
      await t.flingFrom(c, const Offset(-300, 0), 2000);
      await t.pumpAndSettle();
      expect(r.h.state.page, 2);
      expect(r.activated, isEmpty);
      // O toque que o arraste engoliu não marca o seguinte.
      r.taps.clear();
      await t.tapAt(const Offset(200, 500));
      expect(r.taps, hasLength(1));
      await r.close();
    });

    testWidgets('página dupla da direita para a esquerda: abre a imagem da '
        'página tocada; a borda vira', (t) async {
      final r = await _open(
        t,
        body: (_) =>
            '<div><img src="m.png"/></div>'
            '<div style="page-break-before:always"><img src="n.png"/></div>'
            '${fillerText('p', words: 900)}',
        extra: {'OEBPS/n.png': pngOf(400, 300)},
        layout: const GalleyLayout(mode: ReadingMode.spread),
        spineAttrs: 'page-progression-direction="rtl"',
        size: const Size(900, 624),
        edges: const EdgeTapZones(fraction: 0.1),
      );
      final right = r.imageRect();
      final left = r.imageRect('n.png');
      expect(left.right, lessThan(right.left));
      for (final rect in [right, left]) {
        await r.twice(rect.center);
        await r.wait();
        expect(r.activated.last.anchorRect, rect);
      }
      expect(r.activated.map((e) => e.image.href), [
        'OEBPS/m.png',
        'OEBPS/n.png',
      ]);
      r.h.events.clear();
      await t.tapAt(Offset(40, left.center.dy));
      await t.pump();
      expect(r.events<PageChanged>().single.origin, PageChangeOrigin.gesture);
      await t.pumpAndSettle();
      await r.close();
    });
  });

  group('rolagem', () {
    testWidgets('os dois toques em faixas diferentes da mesma imagem: um '
        'evento', (t) async {
      final r = await _open(
        t,
        layout: _scroll,
        body: (_) =>
            '${fillerText('a', words: 220)}<div><img src="m.png"/></div>'
            '${fillerText('b')}',
        w: 300,
        h: 500,
      );
      r.scroll.jumpTo(r.imageRectInBook(0) - 60);
      await r.settle();
      final parts = r.images();
      expect(parts, hasLength(2));
      final border = r.session.viewGeometry
          .firstWhere((g) => g.$1 == parts.last.$1)
          .$2
          .top;
      final x = parts.first.$2.center.dx;
      await r.twice(Offset(x, border - 20), Offset(x, border + 20));
      await r.wait();
      expect(r.activated, hasLength(1));
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('o toque que para o arremesso não é o primeiro de um duplo', (
      t,
    ) async {
      final r = await _open(
        t,
        layout: _scroll,
        body: (_) => '<div><img src="m.png"/></div>' * 30,
      );
      await t.fling(find.byType(GalleyScrollView), const Offset(0, -300), 1500);
      await t.pump(const Duration(milliseconds: 16));
      const c = Offset(200, 300);
      await t.tapAt(c);
      await t.pump(_short);
      expect(r.scroll.isScrollingNotifier.value, isFalse);
      expect(r.hit(c), isNotNull);
      await t.tapAt(c);
      await r.wait();
      expect(r.activated, isEmpty);
      expect(r.taps, [c]);
      await r.close();
    });

    testWidgets('rolar a partir da imagem, também logo depois de um toque', (
      t,
    ) async {
      final r = await _open(t, layout: _scroll);
      final c = r.imageRect().center;
      await t.dragFrom(c, const Offset(0, -100));
      await t.pumpAndSettle();
      expect(r.scroll.pixels, greaterThan(50));
      final before = r.scroll.pixels;
      await t.tapAt(r.imageRect().center);
      await t.pump(_short);
      await t.dragFrom(r.imageRect().center, const Offset(0, -100));
      await t.pumpAndSettle();
      expect(r.scroll.pixels, greaterThan(before + 50));
      expect(r.activated, isEmpty);
      await r.close();
    });

    testWidgets('salto do app durante a espera: o toque é descartado', (
      t,
    ) async {
      final r = await _open(t, layout: _scroll);
      final c = r.imageRect().center;
      await t.tapAt(c);
      await t.pump(_short);
      await r.h.run(r.c.next);
      await r.wait();
      expect(r.taps, isEmpty);
      await r.close();
    });
  });
}
