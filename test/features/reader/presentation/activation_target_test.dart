// O alvo de ativação sob um ponto (0.3.0): que imagens respondem ao toque
// duplo, o que vence a imagem e o retângulo que o evento leva.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/activation_rig.dart';
import '../../../support/counting_byte_source.dart';
import '../../../support/reader_fixture.dart';

/// O texto dos capítulos não está no raiz (como logo depois de trocar a
/// fonte): os links ainda não são conhecidos.
final class _NoReadings extends ProbeChapterSource {
  _NoReadings(super.inner);

  @override
  ChapterReading? peekReading(int spine) => null;
}

Widget _reader(ActivationRig r) => GalleyReader(controller: r.c);

Future<ActivationRig> _open(
  WidgetTester tester,
  String body, {
  GalleyLayout layout = const GalleyLayout(),
  int w = 200,
  int h = 150,
  Map<String, Object> extra = const {},
  String spineAttrs = '',
  Size size = const Size(448, 624),
  bool readings = true,
  ByteSource Function(ByteSource inner)? source,
}) => ActivationRig.open(
  tester,
  body: (_) => body,
  reader: _reader,
  layout: layout,
  extra: {'OEBPS/m.png': pngOf(w, h), ...extra},
  spineAttrs: spineAttrs,
  size: size,
  wrap: readings ? null : _NoReadings.new,
  source: source,
);

void main() {
  group('é alvo', () {
    final cases = {
      'em bloco': '<div><img src="m.png" alt="Mapa"/></div>',
      'sem alt': '<div><img src="m.png"/></div>',
      'em linha': '<p>Antes <img src="m.png" alt="Mapa"/> depois.</p>',
      'em célula':
          '<table><tr><td>Um</td><td><img src="m.png" alt="Mapa"/></td></tr>'
          '<tr><td>Dois</td><td>Três</td></tr></table>',
      'com moldura':
          '<div><img style="border:4px solid;padding:10px" src="m.png"/></div>',
      'em float':
          '<div><img style="float:left" src="m.png"/>'
          '${fillerText('f', words: 60)}</div>',
      'SVG que embrulha':
          '<div><svg xmlns="http://www.w3.org/2000/svg" '
          'xmlns:xlink="http://www.w3.org/1999/xlink" width="300" '
          'height="200"><image width="300" height="200" '
          'xlink:href="m.png"/></svg></div>',
      'âncora sem href': '<div><a id="x"><img src="m.png"/></a></div>',
    };
    for (final MapEntry(key: name, value: body) in cases.entries) {
      testWidgets(name, (tester) async {
        final r = await _open(tester, '<p>Começo.</p>$body<p>Fim.</p>');
        final rect = r.imageRect();
        final hit = r.hit(rect.center);
        expect(hit, isNotNull);
        expect(hit!.target, ActivationTarget.image);
        expect(hit.anchorRect, rect);
        // Fora da imagem, nada (controle do ponto).
        expect(r.hit(Offset(rect.center.dx, rect.top - 3)), isNull);
        expect(r.h.events.where((e) => '$e'.contains('Tapped')), isEmpty);
        await r.close();
      });
    }

    testWidgets('de exatamente 48 px', (tester) async {
      final r = await _open(
        tester,
        '<div><img src="m.png"/></div>',
        w: 48,
        h: 20,
      );
      expect(r.hit(r.imageRect().center), isNotNull);
      await r.close();
    });
  });

  group('não é alvo', () {
    testWidgets('com 47 px', (tester) async {
      final r = await _open(
        tester,
        '<div><img src="m.png"/></div>',
        w: 47,
        h: 47,
      );
      expect(r.hit(r.imageRect().center), isNull);
      await r.close();
    });

    testWidgets('enfeite, com alt vazio', (tester) async {
      final r = await _open(tester, '<div><img src="m.png" alt=""/></div>');
      expect(r.hit(r.imageRect().center), isNull);
      await r.close();
    });

    testWidgets('que não pôde ser lida', (tester) async {
      const wrap =
          '<svg xmlns="http://www.w3.org/2000/svg" '
          'xmlns:xlink="http://www.w3.org/1999/xlink" width="300" '
          'height="200"><image width="300" height="200" '
          'xlink:href="ruim.png"/></svg>';
      final r = await _open(
        tester,
        // Sem bytes legíveis, a `<img>` só reserva o espaço; o `<svg>` dá o
        // tamanho e ainda produz um item.
        '<div><img src="ruim.png" width="300" height="200"/></div>'
        '<div>$wrap</div>',
        extra: {'OEBPS/ruim.png': List.filled(64, 7)},
      );
      expect(r.images('ruim.png'), hasLength(1));
      for (final y in [100.0, r.imageRect('ruim.png').center.dy]) {
        expect(r.hit(Offset(150, y)), isNull);
      }
      await r.close();
    });

    for (final arrived in [false, true]) {
      testWidgets('dentro de link, ${arrived ? 'com' : 'antes de chegar'} o '
          'texto do capítulo', (tester) async {
        final r = await _open(
          tester,
          '<div><a href="http://x"><img src="m.png" alt="Mapa"/></a></div>',
          readings: arrived,
        );
        final p = r.imageRect().center;
        expect(r.session.hasLinkAt(p), arrived);
        expect(r.hit(p), isNull);
        expect(r.h.events.where((e) => '$e'.contains('Tapped')), isEmpty);
        await r.close();
      });
    }

    testWidgets('com seleção ativa; sem ela, volta a ser', (tester) async {
      final r = await _open(
        tester,
        '<p>Algum texto aqui.</p><div><img src="m.png"/></div>',
      );
      final p = r.imageRect().center;
      final start = r.c.value.position!;
      r.c.select(
        start,
        DocumentPosition(0, start.node, start.offset + 5, href: start.href),
      );
      await r.settle();
      expect(r.session.selection.isActive, isTrue);
      expect(r.hit(p), isNull);
      r.c.clearSelection();
      expect(r.hit(p), isNotNull);
      await r.close();
    });

    testWidgets('sem o alvo pedido', (tester) async {
      final r = await _open(tester, '<div><img src="m.png"/></div>');
      final p = r.imageRect().center;
      expect(r.session.activationAt(p, const {}), isNull);
      expect(r.hit(p), isNotNull);
      await r.close();
    });
  });

  for (final rtl in [false, true]) {
    testWidgets('página dupla${rtl ? ' da direita para a esquerda' : ''}: o '
        'retângulo é o da página tocada', (tester) async {
      final r = await _open(
        tester,
        '<div><img src="m.png"/></div>'
        '<div style="page-break-before:always"><img src="n.png"/></div>',
        extra: {'OEBPS/n.png': pngOf(200, 150)},
        layout: const GalleyLayout(mode: ReadingMode.spread),
        spineAttrs: rtl ? 'page-progression-direction="rtl"' : '',
        size: const Size(900, 624),
      );
      final first = r.imageRect();
      final second = r.imageRect('n.png');
      expect(first.left > 450, rtl);
      expect(second.left > 450, !rtl);
      expect(r.hit(first.center)!.anchorRect, first);
      expect(r.hit(second.center)!.anchorRect, second);
      expect(r.hit(first.center)!.isSameAs(r.hit(second.center)), isFalse);
      await r.close();
    });
  }

  testWidgets('rolagem: imagem que cruza faixas e a borda de cima: um alvo '
      'só, recortado na área do leitor', (tester) async {
    final r = await _open(
      tester,
      '${fillerText('a', words: 220)}<div><img src="m.png"/></div>'
      '${fillerText('b')}',
      w: 300,
      h: 500,
      layout: const GalleyLayout(mode: ReadingMode.scroll),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(GalleyScrollView),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    // A imagem inteira na tela, em duas faixas.
    position.jumpTo(r.imageRectInBook(position.pixels) - 60);
    await r.settle();
    final parts = r.images();
    expect(parts, hasLength(2), reason: 'cruza a divisa das faixas');
    final border = r.session.viewGeometry
        .firstWhere((g) => g.$1 == parts.last.$1)
        .$2
        .top;
    final above = r.hit(Offset(parts.first.$2.center.dx, border - 5))!;
    final below = r.hit(Offset(parts.first.$2.center.dx, border + 5))!;
    expect(above.isSameAs(below), isTrue);
    expect(above.page, isNot(below.page));
    final whole = parts.first.$2;
    void close(Rect a, Rect b) {
      expect(a.left, closeTo(b.left, 0.01));
      expect(a.top, closeTo(b.top, 0.01));
      expect(a.right, closeTo(b.right, 0.01));
      expect(a.bottom, closeTo(b.bottom, 0.01));
    }

    close(above.anchorRect, whole);
    close(below.anchorRect, whole);
    // Rolada até o topo cortar a imagem.
    position.jumpTo(position.pixels + 200);
    await r.settle();
    final cut = r.hit(const Offset(150, 20))!;
    expect(cut.anchorRect.top, 0);
    expect(cut.anchorRect.bottom, closeTo(whole.bottom - 200, 0.01));
    await r.close();
  });

  group('evento', () {
    testWidgets('campos, ordem e bytes; nada é lido antes de load()', (
      tester,
    ) async {
      late CountingByteSource source;
      final bytes = pngOf(200, 150);
      final r = await _open(
        tester,
        '<p>Começo.</p><div><img src="m.png" alt=" Mapa "/></div>',
        source: (inner) => source = CountingByteSource(inner),
      );
      final rect = r.imageRect();
      final hit = r.hit(rect.center)!;
      r.h.events.clear();
      final reads = source.reads;
      r.session.activate(hit, via: InteractionKind.tap);
      await r.settle();
      expect(r.h.events, hasLength(2));
      expect(
        r.h.events.first,
        const ReaderInteraction(kind: InteractionKind.tap),
      );
      final e = r.h.events.last as ImageActivated;
      expect(e.anchorRect, rect);
      expect(e.image.href, 'OEBPS/m.png');
      expect(e.image.alt, 'Mapa');
      expect(e.image.naturalSize, const Size(200, 150));
      expect(e.image.position, DocumentPosition(0, hit.node, 0));
      expect(e.image.position.href, 'OEBPS/ch0.xhtml');
      expect(e.image.bookFingerprint, r.book.contentFingerprint);
      expect(source.reads, reads);
      expect(await tester.runAsync(e.image.load), bytes);
      expect(source.reads, greaterThan(reads));
      await r.close();
      // O leitor fechou, o livro não: os bytes continuam ao alcance.
      expect(await tester.runAsync(e.image.load), bytes);
      await tester.runAsync(r.book.close);
      await tester.runAsync(
        () => expectLater(e.image.load(), throwsA(isA<BookClosedException>())),
      );
    });

    testWidgets('SVG que embrulha: o arquivo de dentro e o tamanho dele', (
      tester,
    ) async {
      final r = await _open(
        tester,
        '<div><svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" width="300" '
        'height="100"><image width="300" height="100" '
        'xlink:href="m.png"/></svg></div>',
      );
      r.session.activate(
        r.hit(r.imageRect().center)!,
        via: InteractionKind.tap,
      );
      await r.settle();
      final image = r.events<ImageActivated>().single.image;
      expect(image.href, 'OEBPS/m.png');
      expect(image.naturalSize, const Size(200, 150));
      expect(image.alt, isNull);
      await r.close();
    });

    testWidgets('igual depois de trocar a fonte e de reabrir o livro; o alvo '
        'antigo não vale no livro reaberto', (tester) async {
      final r = await _open(tester, '<div><img src="m.png"/></div>');
      Future<ImageActivated> activate() async {
        r.h.events.clear();
        r.session.activate(
          r.hit(r.imageRect().center)!,
          via: InteractionKind.tap,
        );
        await r.settle();
        return r.events<ImageActivated>().single;
      }

      final before = (await activate()).image;
      r.c.preferences = const ReaderPreferences(
        fontSize: Preference(24, policy: PreferencePolicy.force),
      );
      await r.settle();
      expect((await activate()).image, before);
      final old = r.hit(r.imageRect().center)!;
      unawaited(r.c.open(r.book));
      await r.ready();
      expect((await activate()).image, before);
      r.h.events.clear();
      r.session.activate(old, via: InteractionKind.tap);
      await r.settle();
      expect(r.h.events, isEmpty);
      await r.close();
    });

    testWidgets('alvo do livro anterior, com a mesma página: nada', (
      tester,
    ) async {
      final r = await _open(tester, '<div><img src="m.png"/></div>');
      final old = r.hit(r.imageRect().center)!;
      unawaited(r.c.open(r.book));
      await r.ready();
      expect(r.hit(r.imageRect().center)!.page, old.page);
      r.h.events.clear();
      r.session.activate(old, via: InteractionKind.tap);
      await r.settle();
      expect(r.h.events, isEmpty);
      await r.close();
    });
  });

  testWidgets('link desenhado por cima da imagem vence no ponto dele', (
    tester,
  ) async {
    final r = await _open(
      tester,
      '<div><img src="m.png"/></div><p style="margin-top:-60px">'
      '<a href="http://x">Um link por cima</a></p>',
    );
    final rect = r.imageRect();
    Offset? over;
    for (var y = rect.top; y < rect.bottom; y += 4) {
      final p = Offset(rect.left + 20, y);
      if (r.session.hasLinkAt(p)) over ??= p;
    }
    expect(over, isNotNull);
    expect(r.hit(over!), isNull);
    expect(r.hit(rect.topLeft + const Offset(20, 5)), isNotNull);
    await r.close();
  });

  for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
    testWidgets('${mode.name}: object-fit: só a parte pintada da caixa é alvo, '
        'e o anchorRect é ela', (tester) async {
      Future<(ActivationRig, Rect)> open(String fit, int w, int h) async {
        final r = await _open(
          tester,
          '<div><img src="m.png" style="width:400px;height:300px;'
          'object-fit:$fit"/></div>',
          layout: GalleyLayout(mode: mode),
          w: w,
          h: h,
        );
        final box = r.imageRect();
        expect(box.size, const Size(400, 300));
        return (r, box);
      }

      final (r, box) = await open('contain', 60, 300);
      final hit = r.hit(box.center)!;
      expect(
        hit.anchorRect,
        Rect.fromCenter(center: box.center, width: 60, height: 300),
      );
      // O branco ao lado é página: toque comum.
      expect(r.hit(box.centerLeft + const Offset(10, 0)), isNull);
      r.h.events.clear();
      r.session.activate(hit, via: InteractionKind.tap);
      await r.settle();
      expect(r.events<ImageActivated>().single.anchorRect, hit.anchorRect);
      await r.close();

      // `cover` passa da caixa e é cortado nela.
      final (cover, coverBox) = await open('cover', 60, 300);
      expect(cover.hit(coverBox.center)!.anchorRect, coverBox);
      await cover.close();

      // O mínimo de 48 px vale para a parte pintada.
      final (none, noneBox) = await open('none', 20, 20);
      expect(none.hit(noneBox.center), isNull);
      await none.close();
    });
  }
}
