// A tabela como alvo de ativação (0.3.0): qual responde sob um ponto, o que
// vence a tabela, o evento que sai e o que o leitor de tela recebe.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/table/galley_table_view.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/activation_rig.dart';
import '../../../support/reader_fixture.dart';

const _table = {ActivationTarget.table};
const _image = {ActivationTarget.image};
const _both = {ActivationTarget.image, ActivationTarget.table};
const _paged = GalleyLayout();
const _scroll = GalleyLayout(mode: ReadingMode.scroll);
const _modes = [('páginas', _paged), ('rolagem', _scroll)];

final class _NoReadings extends ProbeChapterSource {
  _NoReadings(super.inner);

  @override
  ChapterReading? peekReading(int spine) => null;
}

/// [n] palavras de [tag].
String _words(String tag, int n) =>
    [for (var i = 0; i < n; i++) '$tag$i'].join(' ');

/// Uma linha com [a] na primeira célula e texto que quebra na segunda.
String _row(String a, [int words = 30]) =>
    '<tr><td>$a</td><td>${_words('w', words)}</td></tr>';

/// Uma tabela que quebra linhas demais na página: vale ampliar.
String _wide(String first, {String attrs = '', String head = ''}) =>
    '<table $attrs>$head${_row(first)}${_row('dois')}${_row('três')}</table>';

Widget Function(ActivationRig) _reader(
  Set<ActivationTarget> targets, {
  EdgeTapZones? edges,
  String? label,
}) =>
    (r) => GalleyReader(
      controller: r.c,
      onTap: r.taps.add,
      edgeTaps: edges,
      doubleTapTargets: targets,
      tableSemanticLabel: label,
    );

Future<ActivationRig> _open(
  WidgetTester tester,
  String body, {
  Set<ActivationTarget> targets = _table,
  GalleyLayout layout = _paged,
  EdgeTapZones? edges,
  String? label,
  Size size = const Size(448, 624),
  bool readings = true,
  int w = 60,
  int h = 60,
}) => ActivationRig.open(
  tester,
  body: (_) => body,
  reader: _reader(targets, edges: edges, label: label),
  layout: layout,
  extra: {'OEBPS/m.png': pngOf(w, h)},
  size: size,
  wrap: readings ? null : _NoReadings.new,
);

extension on ActivationRig {
  /// As regiões de tabela na tela, na área do leitor.
  List<(PageKey, TableRegionItem, Rect)> get regions => [
    for (final (key, rect) in session.viewGeometry)
      for (final item in h.engine.pages!.snapshotOf(key)!.content.items)
        if (item is TableRegionItem)
          (
            key,
            item,
            Rect.fromLTWH(
              item.rect.left,
              item.rect.top,
              item.rect.width,
              item.rect.height,
            ).shift(rect.topLeft),
          ),
  ];

  Rect get tableRect => regions.first.$3;

  ActivationHit? at(Offset p, [Set<ActivationTarget> targets = _table]) =>
      session.activationAt(p, targets);

  /// O meio da primeira palavra [word] desenhada.
  Offset word(String word) {
    for (final (key, rect) in session.viewGeometry) {
      final page = h.engine.pages!.snapshotOf(key)!.content;
      for (final item in page.items) {
        if (item is! TextLinesItem) continue;
        final p = page.paragraphs[item.paragraph];
        final i = p.spec.text.indexOf(word);
        if (i < 0) continue;
        final box = p.boxesFor(i, i + word.length).first;
        return rect.topLeft +
            Offset(
              item.dx + box.left + box.width / 2,
              item.dy + box.top + box.height / 2,
            );
      }
    }
    throw StateError('sem "$word" na tela');
  }

  List<TableActivated> get activated => events<TableActivated>();

  Future<void> twice(Offset a, [Offset? b]) async {
    await tester.tapAt(a);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(b ?? a);
    await tester.pump();
  }

  Future<void> wait() async {
    await tester.pump(const Duration(milliseconds: 301));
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
}

void _close(Rect a, Rect b) {
  expect(a.left, closeTo(b.left, 0.01));
  expect(a.top, closeTo(b.top, 0.01));
  expect(a.right, closeTo(b.right, 0.01));
  expect(a.bottom, closeTo(b.bottom, 0.01));
}

/// Os nós com ação de toque que não são link nem imagem.
List<SemanticsData> _nodes(WidgetTester tester) {
  final out = <SemanticsData>[];
  void visit(SemanticsNode n) {
    final d = n.getSemanticsData();
    final flags = d.flagsCollection;
    if (d.hasAction(SemanticsAction.tap) && !flags.isLink && !flags.isImage) {
      out.add(d);
    }
    n.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(tester.getSemantics(find.byType(GalleyReader)));
  return out;
}

void main() {
  group('sob o ponto', () {
    testWidgets('a tabela que vale ampliar; fora dela, sem pedir ou com '
        'seleção, nada', (t) async {
      final r = await _open(t, '<p>Começo.</p>${_wide('um')}<p>Fim.</p>');
      final rect = r.tableRect;
      final hit = r.at(rect.center)!;
      expect(hit.target, ActivationTarget.table);
      expect(hit.anchorRect, rect);
      expect(r.at(rect.topCenter - const Offset(0, 5)), isNull);
      expect(r.at(rect.center, _image), isNull);
      expect(r.at(rect.center, const {}), isNull);
      final start = r.c.value.position!;
      r.c.select(
        start,
        DocumentPosition(0, start.node, start.offset + 5, href: start.href),
      );
      await r.settle();
      expect(r.session.selection.isActive, isTrue);
      expect(r.at(rect.center), isNull);
      await r.close();
    });

    testWidgets('a que cabe e o sumário não são alvo', (t) async {
      final toc = [
        for (var i = 0; i < 4; i++)
          _row(i.isEven ? '<a href="http://x/$i">cap$i</a>' : 'cap$i'),
      ].join();
      final r = await _open(
        t,
        '<table><tr><td>curta</td><td>b</td></tr>'
        '<tr><td>c</td><td>d</td></tr></table><table>$toc</table>',
      );
      expect(r.at(r.word('curta')), isNull);
      expect(r.at(r.word('cap1')), isNull);
      await r.close();
    });

    testWidgets('link em célula vence; ao lado dele, a tabela', (t) async {
      final r = await _open(t, _wide('<a href="http://x">elo</a> resto'));
      expect(r.at(r.word('elo')), isNull);
      expect(r.at(r.word('resto')), isNotNull);
      await r.close();
    });

    testWidgets('imagem em célula: a imagem, se pedida; senão, a tabela; '
        'pequena, a tabela', (t) async {
      for (final (side, small) in [(60, false), (20, true)]) {
        final r = await _open(
          t,
          _wide('<img src="m.png" alt="Mapa"/>'),
          w: side,
          h: side,
        );
        final p = r.imageRect().center;
        expect(
          r.at(p, _both)!.target,
          small ? ActivationTarget.table : ActivationTarget.image,
        );
        expect(r.at(p)!.target, ActivationTarget.table);
        expect(r.at(p, _image), small ? isNull : isNotNull);
        await r.close();
      }
    });

    testWidgets('imagem com link, antes de o texto do capítulo chegar: o '
        'link', (t) async {
      final r = await _open(
        t,
        _wide('<a href="http://x"><img src="m.png"/></a>'),
        readings: false,
      );
      final p = r.imageRect().center;
      expect(r.session.hasLinkAt(p), isFalse);
      expect(r.at(p, _both), isNull);
      expect(r.at(p), isNull);
      expect(r.at(r.word('dois')), isNotNull);
      await r.close();
    });

    testWidgets('aninhada: a de fora que é alvo; dentro de uma de '
        'diagramação, a de dentro', (t) async {
      for (final layoutOnly in [false, true]) {
        final inner = _wide('dentro');
        final r = await _open(
          t,
          layoutOnly
              ? '<table><tr><td>$inner</td></tr></table>'
              : '<table>${_row('fora')}<tr><td>meio</td><td>$inner</td></tr>'
                    '</table>',
        );
        final nodes = {for (final (_, item, _) in r.regions) item.node};
        expect(nodes, hasLength(layoutOnly ? 1 : 2));
        expect(r.at(r.word('dentro'))!.node, nodes.first);
        await r.close();
      }
    });

    testWidgets('partida em página dupla: o retângulo da página tocada, a '
        'mesma tabela', (t) async {
      final rows = [for (var i = 0; i < 30; i++) _row('linha$i')].join();
      final r = await _open(
        t,
        '<table>$rows</table>',
        layout: const GalleyLayout(mode: ReadingMode.spread),
        size: const Size(900, 624),
      );
      final parts = r.regions;
      expect(parts, hasLength(2));
      final a = r.at(parts.first.$3.center)!;
      final b = r.at(parts.last.$3.center)!;
      expect(a.anchorRect, parts.first.$3);
      expect(b.anchorRect, parts.last.$3);
      expect(a.anchorRect.overlaps(b.anchorRect), isFalse);
      expect(a.isSameAs(b), isTrue);
      await r.close();
    });

    testWidgets('rolagem: a parte à vista, somando as faixas', (t) async {
      final rows = [for (var i = 0; i < 40; i++) _row('linha$i')].join();
      final r = await _open(
        t,
        '<p>Antes.</p><table>$rows</table>',
        layout: _scroll,
      );
      r.scroll.jumpTo(300);
      await r.settle();
      final parts = r.regions;
      expect(parts, hasLength(2), reason: 'cruza a divisa das faixas');
      final hit = r.at(const Offset(200, 20))!;
      expect(hit.isSameAs(r.at(const Offset(200, 600))), isTrue);
      _close(
        hit.anchorRect,
        Rect.fromLTRB(parts.first.$3.left, 0, parts.first.$3.right, 624),
      );
      await r.close();
    });
  });

  for (final (mode, layout) in _modes) {
    group(mode, () {
      final body =
          '<p>Linha de cima.</p>${_wide('um')}${fillerText('p', words: 700)}';

      testWidgets('toque duplo: um evento, com os dados da tabela, e nenhum '
          'onTap; o simples espera', (t) async {
        final r = await _open(t, body, layout: layout);
        final (_, item, rect) = r.regions.single;
        r.h.events.clear();
        await r.twice(rect.center);
        await r.wait();
        expect(r.h.events, [
          const ReaderInteraction(kind: InteractionKind.tap),
          isA<TableActivated>(),
        ]);
        expect(r.taps, isEmpty);
        final e = r.activated.single;
        expect(e.anchorRect, rect);
        expect(e.table.position, DocumentPosition(0, item.node, 0));
        expect(e.table.position.href, 'OEBPS/ch0.xhtml');
        expect(e.table.naturalWidth, item.naturalWidth);
        expect(e.table.isSqueezed, item.squeezed);
        expect(e.table.bookFingerprint, r.book.contentFingerprint);

        await t.tapAt(rect.center);
        await t.pump(const Duration(milliseconds: 299));
        expect(r.taps, isEmpty);
        await t.pump(const Duration(milliseconds: 2));
        expect(r.taps, [rect.center]);
        // Fora da tabela, na hora.
        const text = Offset(200, 600);
        await t.tapAt(text);
        expect(r.taps, [rect.center, text]);
        await r.close();
      });

      testWidgets('tabela não pedida: onTap na hora, sem evento', (t) async {
        final r = await _open(t, body, layout: layout, targets: _image);
        final p = r.tableRect.center;
        await t.tapAt(p);
        expect(r.taps, [p]);
        await t.tapAt(p);
        expect(r.taps, [p, p]);
        await r.wait();
        expect(r.activated, isEmpty);
        await r.close();
      });

      testWidgets('dois toques na mesma tabela, longe um do outro: dois '
          'onTap', (t) async {
        final r = await _open(t, body, layout: layout);
        final rect = r.tableRect;
        expect(rect.width, greaterThan(kDoubleTapSlop + 20));
        final a = rect.centerLeft + const Offset(5, 0);
        final b = rect.centerRight - const Offset(5, 0);
        await r.twice(a, b);
        await r.wait();
        expect(r.taps, [a, b]);
        expect(r.activated, isEmpty);
        expect(t.takeException(), isNull);
        await r.close();
      });

      testWidgets('link na célula: na hora, com fromTable falso; destaque: '
          'depois da espera', (t) async {
        final r = await _open(
          t,
          _wide('<a href="http://x">elo</a> resto'),
          layout: layout,
        );
        r.h.events.clear();
        await t.tapAt(r.word('elo'));
        await t.pump();
        expect(r.events<ExternalLinkTapped>().single.fromTable, isFalse);
        final p = r.word('resto');
        final at = r.c.positionAt(p)!;
        r.c.highlights = [
          Highlight(
            id: 'h',
            start: DocumentPosition(0, at.node, 0, href: at.href),
            end: DocumentPosition(0, at.node, 6, href: at.href),
            style: const HighlightStyle.background(0xFFFFFF00),
          ),
        ];
        await r.settle();
        await t.tapAt(p);
        await t.pump();
        expect(r.events<HighlightTapped>(), isEmpty);
        await r.wait();
        expect(r.events<HighlightTapped>(), hasLength(1));
        await r.close();
      });

      testWidgets('a tabela do evento é igual com outra letra e com o livro '
          'reaberto, e abre no GalleyTableView', (t) async {
        final r = await _open(t, body, layout: layout);
        Future<TableActivated> activate() async {
          r.h.events.clear();
          await r.twice(r.tableRect.center);
          await r.wait();
          return r.activated.single;
        }

        final before = (await activate()).table;
        r.c.preferences = const ReaderPreferences(fontSize: Preference(1.25));
        await r.settle();
        final after = (await activate()).table;
        expect(after, before);
        expect(after.naturalWidth, isNot(before.naturalWidth));
        unawaited(r.c.open(r.book));
        await r.ready();
        expect((await activate()).table, before);

        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: InteractiveViewer(
              constrained: false,
              child: GalleyTableView(controller: r.c, table: before),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await r.settle();
        }
        expect(
          find.descendant(
            of: find.byType(GalleyTableView),
            matching: find.byType(GalleyPage),
          ),
          findsWidgets,
        );
        await r.close();
      });

      group('leitor de tela:', () {
        testWidgets('rótulo pela legenda, pelo nome do app e pelo começo do '
            'texto; a ação é na hora; desligado, nenhum nó', (t) async {
          final handle = t.ensureSemantics();
          final long = _words('palavra', 40);
          final r = await _open(
            t,
            '${_wide('um', head: '<caption> Tabela\n 1 </caption>')}'
            '<table><tr><td>Ano</td><td>$long</td></tr>${_row('b')}</table>',
            layout: layout,
            targets: _image,
          );
          expect(_nodes(t), isEmpty);

          await r.pumpReader(_reader(_table));
          await t.pump();
          final labels = [for (final d in _nodes(t)) d.label];
          expect(labels, hasLength(2));
          expect(labels.first, 'Tabela 1');
          expect(labels.last, startsWith('Ano palavra0 palavra1 '));
          expect(labels.last, endsWith('…'));
          expect(labels.last.length, lessThanOrEqualTo(121));

          await r.pumpReader(_reader(_table, label: 'Tabela do app'));
          await t.pump();
          expect(
            [for (final d in _nodes(t)) d.label],
            ['Tabela 1', 'Tabela do app'],
          );
          await expectLater(t, meetsGuideline(labeledTapTargetGuideline));

          r.h.events.clear();
          t.semantics.tap(find.semantics.byLabel('Tabela 1'));
          await t.pump();
          expect(r.h.events, [
            const ReaderInteraction(kind: InteractionKind.accessibility),
            isA<TableActivated>().having(
              (e) => e.anchorRect,
              'anchorRect',
              r.tableRect,
            ),
          ]);

          await r.pumpReader(_reader(const {}));
          await t.pump();
          expect(_nodes(t), isEmpty);
          await r.close();
          handle.dispose();
        });

        testWidgets('a legenda vai no idioma do livro; o nome do app, não', (
          t,
        ) async {
          final handle = t.ensureSemantics();
          final r = await _open(
            t,
            '${_wide('um', head: '<caption>Tabela 1</caption>')}'
            '${_wide('outra')}',
            layout: layout,
            label: 'Tabela do app',
          );
          final names = {
            for (final d in _nodes(t))
              d.label: d.attributedLabel.attributes
                  .whereType<LocaleStringAttribute>()
                  .map((a) => a.locale.languageCode)
                  .toList(),
          };
          expect(names, {
            'Tabela 1': ['pt'],
            'Tabela do app': isEmpty,
          });
          await r.close();
          handle.dispose();
        });

        testWidgets('link e imagem de dentro continuam com a ação deles; a '
            'tabela aninhada é da de fora', (t) async {
          final handle = t.ensureSemantics();
          final r = await _open(
            t,
            '<table>${_row('<a href="http://x">elo</a>')}'
            '${_row('<img src="m.png" alt="Mapa"/>')}'
            '<tr><td>meio</td><td>${_wide('dentro')}</td></tr></table>',
            layout: layout,
            targets: _both,
            label: 'Tabela',
          );
          expect(r.regions.length, greaterThan(1));
          expect([for (final d in _nodes(t)) d.label], ['Tabela']);
          r.h.events.clear();
          t.semantics.tap(find.semantics.byLabel('elo'));
          t.semantics.tap(find.semantics.byLabel('Mapa'));
          await t.pump();
          expect(r.events<ExternalLinkTapped>(), hasLength(1));
          expect(r.events<ImageActivated>(), hasLength(1));
          // Quem toca na tela com o leitor de tela acha o de dentro: os nós
          // de link e de imagem vêm depois do da tabela.
          final order = <String>[];
          final table = find.semantics.byLabel('Tabela').evaluate().single;
          table.parent!.visitChildren((n) {
            order.add(n.label);
            return true;
          });
          expect(order.indexOf('Tabela'), lessThan(order.indexOf('elo')));
          expect(order.indexOf('Tabela'), lessThan(order.indexOf('Mapa')));
          await r.close();
          handle.dispose();
        });

        testWidgets('só com imagens: os alt; sem nada que ler, sem nó mudo', (
          t,
        ) async {
          final handle = t.ensureSemantics();
          for (final alt in ['alt="Mapa"', '']) {
            const cell = '<td><img src="m.png" ALT/></td>';
            final row = '<tr>${cell * 20}</tr>'.replaceAll('ALT', alt);
            final r = await _open(t, '<table>$row$row</table>', layout: layout);
            expect(r.regions, isNotEmpty);
            final labels = [for (final d in _nodes(t)) d.label];
            if (alt.isEmpty) {
              expect(labels, isEmpty);
            } else {
              expect(labels.single, startsWith('Mapa Mapa'));
            }
            await r.close();
          }
          handle.dispose();
        });
      });
    });
  }

  testWidgets('rolagem: a faixa que sai da tela solta os nós da tabela', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    final r = await _open(
      t,
      '${_wide('um')}${'<p>${_words('p', 80)}</p>' * 60}',
      layout: _scroll,
      label: 'Tabela',
    );
    final found = find.semantics.byLabel('Tabela');
    int id() => found.evaluate().first.id;
    final first = id();
    // Controle: com a faixa na tela, o nó é reaproveitado.
    r.scroll.jumpTo(20);
    await r.settle();
    expect(id(), first);
    r.scroll.jumpTo(6000);
    await r.settle();
    expect(found, findsNothing);
    r.scroll.jumpTo(0);
    await r.settle();
    expect(id(), isNot(first));
    await r.close();
    handle.dispose();
  });

  testWidgets('a borda de virar vence a tabela, na hora; o centro abre', (
    t,
  ) async {
    final r = await _open(
      t,
      '${_wide('um')}${fillerText('p', words: 700)}',
      edges: const EdgeTapZones(),
    );
    final rect = r.tableRect;
    await r.twice(rect.center);
    await r.wait();
    expect(r.activated, hasLength(1));
    r.h.events.clear();
    await t.tapAt(Offset(rect.right - 5, rect.center.dy));
    await t.pump();
    expect(r.events<PageChanged>(), hasLength(1));
    await t.pumpAndSettle();
    expect(r.activated, isEmpty);
    await r.close();
  });

  testWidgets('a página muda durante a espera: o toque é descartado', (
    t,
  ) async {
    final r = await _open(t, '${_wide('um')}${fillerText('p', words: 700)}');
    await t.tapAt(r.tableRect.center);
    await r.h.run(r.c.next);
    await t.pumpAndSettle();
    await r.wait();
    expect(r.taps, isEmpty);
    expect(r.activated, isEmpty);
    await r.close();
  });
}
