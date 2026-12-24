// Modos de leitura, janela de memória, cache por capítulo e repaginação
// (Task 13; spec §8.1, §8.6, §8.12 item 5).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/memory_window.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/style_fixture.dart' show checkedMatch, checkedStyle;

const LayoutConfig _single = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

const LayoutConfig _spread = LayoutConfig(
  viewportWidth: 896,
  viewportHeight: 624,
  mode: ReadingMode.spread,
);

const LayoutConfig _scroll = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
  mode: ReadingMode.scroll,
);

/// Altura de uma linha de 16 px no medidor falso.
const double _line = 19.2;

ChapterInput _input(TestChapter c) =>
    ChapterInput(document: c.document, styled: c.styled);

TestChapter _lines(int n) => chapter('<p>${wordsForLines(n)}</p>');

/// [paragraphs] parágrafos de [lines] linhas, com a folha [css].
TestChapter _paras(
  int paragraphs,
  int lines, {
  String css = 'body{margin:0} p{margin:0}',
}) => chapter(
  List.filled(paragraphs, '<p>${wordsForLines(lines)}</p>').join(),
  css: css,
);

Future<ChapterInput> Function(int) _provider(List<TestChapter> book) =>
    (s) async => _input(book[s]);

Future<Map<String, ImageSize?>> _fixedSizes(
  Iterable<String> paths,
  ResourceBytes _,
) async => {for (final p in paths) p: const ImageSize(120, 80)};

BookPaginator _paginator(
  List<TestChapter> book, {
  LayoutConfig config = _single,
  TextMeasurer? measurer,
  PageProgressionDirection direction = PageProgressionDirection.unspecified,
  DiagnosticSink? sink,
  bool progressive = false,
}) => BookPaginator(
  progressiveScroll: progressive,
  chapterCount: book.length,
  provider: _provider(book),
  measurer: measurer ?? FakeTextMeasurer(),
  config: config,
  resources: (_) async => null,
  imageSizes: _fixedSizes,
  direction: direction,
  sink: sink,
);

/// Um caso da rolagem com as faixas de uma vez e em partes: a mesma
/// expectativa.
void _bothWays(String name, Future<void> Function(bool progressive) body) {
  test(name, () => body(false));
  test('$name (em partes)', () => body(true));
}

Future<void> _finish(
  BookPaginator p, {
  DocumentPosition target = const DocumentPosition(0, 0, 0),
}) async {
  for (var i = 0; i < 100000; i++) {
    if (await p.step(target: target, budgetMicros: 1 << 30) ==
        LayoutStep.complete) {
      return;
    }
  }
  fail('a paginação não termina');
}

int _textNode(DocumentTree t, String needle) {
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.text && t.textOf(n).contains(needle)) {
      return n;
    }
  }
  fail('sem nó de texto com "$needle"');
}

bool _shown(PositionSpan s, PageContent page) =>
    s.rect.bottom > page.clip.top + 0.01 &&
    s.rect.top < page.clip.bottom - 0.01;

bool _showsPos(PageContent page, DocumentPosition pos) {
  for (final s in page.positions) {
    if (!_shown(s, page) || s.node != pos.node) continue;
    if (s.start == s.end
        ? pos.offset == s.start
        : pos.offset >= s.start && pos.offset < s.end) {
      return true;
    }
  }
  return false;
}

List<(int, int, double, double)> _textItems(PageContent page) => [
  for (final i in page.items.whereType<TextLinesItem>())
    (i.firstLine, i.lineCount, i.dx, i.dy),
];

/// Medidor que acompanha os parágrafos vivos e falha no descarte duplo ou
/// no uso depois do descarte.
final class _TrackingMeasurer implements TextMeasurer {
  final FakeTextMeasurer inner = FakeTextMeasurer();
  int live = 0;
  int disposed = 0;

  int get layoutCalls => inner.layoutCalls;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    live++;
    return _Tracked(this, inner.layout(spec, width));
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    final p = previous as _Tracked;
    p.check();
    p.gone = true;
    return _Tracked(this, inner.relayout(p.inner, width));
  }
}

final class _Tracked implements MeasuredParagraph {
  _Tracked(this.owner, this.inner);

  final _TrackingMeasurer owner;
  final MeasuredParagraph inner;
  bool gone = false;

  void check() {
    if (gone) throw StateError('parágrafo usado depois do descarte');
  }

  @override
  ParagraphSpec get spec => (this..check()).inner.spec;
  @override
  int offsetAt(double x, double y) => (this..check()).inner.offsetAt(x, y);
  @override
  List<LayoutRect> boxesFor(int start, int end) =>
      (this..check()).inner.boxesFor(start, end);
  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      (this..check()).inner.wordBoundaryAt(offset);
  @override
  double get width => (this..check()).inner.width;
  @override
  double get height => (this..check()).inner.height;
  @override
  int get lineCount => (this..check()).inner.lineCount;
  @override
  LineInfo lineAt(int index) => (this..check()).inner.lineAt(index);
  @override
  int lineNumberAt(int offset) => (this..check()).inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes =>
      (this..check()).inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      (this..check()).inner.paintedPlaceholderBoxes;
  @override
  double get minIntrinsicWidth => (this..check()).inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => (this..check()).inner.maxIntrinsicWidth;

  @override
  void dispose() {
    check();
    gone = true;
    owner.live--;
    owner.disposed++;
  }
}

Directory _corpusRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('corpus/handmade');
    dir = parent;
  }
}

const List<String> _hmBooks = [
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
];

List<TestChapter> _hmBook(String book) {
  final root = _corpusRoot();
  final dir = Directory('${root.path}/$book');
  final names =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.xhtml'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();
  final context = BookStyleContext(
    resolve: (path) {
      final f = File('${root.path}/$path');
      return f.existsSync() ? Uint8List.fromList(f.readAsBytesSync()) : null;
    },
    bookKey: 'hm/$book',
  );
  return [
    for (final name in names)
      () {
        final path = '$book/$name';
        final document = parseDocumentBytes(
          File('${root.path}/$path').readAsBytesSync(),
          path: path,
        );
        final styled = checkedStyle(
          restyle(
            checkedMatch(
              matchDocument(context, document, kLayoutTestEnvironment),
            ),
            ReaderPreferences.none,
          ),
        );
        return TestChapter(document, styled);
      }(),
  ];
}

/// Falhas já conhecidas do verificador (Task 21: `sup`/`sub`, chamada de
/// nota e base de `ruby` sem `PositionSpan`), toleradas mas não exigidas
/// (a Task 21b as corrige).
const Map<String, Set<(ConservationKind, int)>> _known = {
  'typography/cap1.xhtml': {
    (ConservationKind.textHole, 30),
    (ConservationKind.textHole, 33),
  },
  'notes/cap1.xhtml': {
    (ConservationKind.textHole, 21),
    (ConservationKind.textHole, 24),
    (ConservationKind.textHole, 30),
  },
  'cjk/cap1.xhtml': {(ConservationKind.textHole, 24)},
};

void main() {
  group('duas lado a lado', () {
    test('896×624 com spreadGap 0 → página 448×624', () {
      expect(_spread.pageWidth, 448);
      expect(_spread.pageHeight, 624);
    });

    test('spreadOf: pares por capítulo; rtl espelha', () async {
      // Páginas de 448×624 (30 linhas): 3, 2 e 5 páginas.
      final book = [_lines(80), _lines(45), _lines(140)];
      final ltr = _paginator(book, config: _spread);
      final rtl = _paginator(
        book,
        config: _spread,
        direction: PageProgressionDirection.rtl,
      );
      await _finish(ltr);
      await _finish(rtl);
      expect([for (var c = 0; c < 3; c++) ltr.index.pageCountOf(c)], [3, 2, 5]);
      (int, int?) s(BookPaginator p, int n) {
        final v = p.spreadOf(n);
        return (v.left!, v.right);
      }

      expect(s(ltr, 0), (0, 1));
      expect(s(ltr, 1), (0, 1));
      // Capítulo ímpar termina com o outro lado vazio.
      expect(s(ltr, 2), (2, null));
      // Cada capítulo abre numa vista nova.
      expect(s(ltr, 3), (3, 4));
      expect(s(ltr, 4), (3, 4));
      expect(s(ltr, 5), (5, 6));
      expect(s(ltr, 8), (7, 8));
      expect(s(ltr, 9), (9, null));
      final r = rtl.spreadOf(3);
      expect((r.left, r.right), (4, 3));
      final alone = rtl.spreadOf(2);
      expect((alone.left, alone.right), (null, 2));
      expect(() => ltr.spreadOf(10), throwsRangeError);
    });

    test('o par de uma página não muda com a paginação incremental', () async {
      final p = _paginator([
        _lines(80),
        _lines(45),
        _lines(140),
      ], config: _spread);
      final seen = <int, (int?, int?)>{};
      for (var i = 0; i < 100000; i++) {
        final r = await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1,
        );
        for (var n = 0; n < p.index.length; n++) {
          final v = p.spreadOf(n);
          final open = v.left!;
          // O lado que abre é fixo; o que fecha só vai de vazio a página.
          final prev = seen[n];
          if (prev != null) {
            expect(open, prev.$1, reason: 'página $n');
            if (prev.$2 != null) expect(v.right, prev.$2);
          }
          seen[n] = (open, v.right);
        }
        if (r == LayoutStep.complete) break;
      }
      expect(p.complete, isTrue);
    });

    test('última página sozinha no par', () async {
      final p = _paginator([_lines(100)], config: _spread);
      await _finish(p);
      expect(p.index.length, 4);
      final odd = _paginator([_lines(70)], config: _spread);
      await _finish(odd);
      expect(odd.index.length, 3);
      expect((odd.spreadOf(2).left, odd.spreadOf(2).right), (2, null));
    });
  });

  group('rolagem contínua', () {
    test('capítulos de 100 e 45 linhas: faixas de 624 px por capítulo, '
        '48 px entre eles, sem página nova', () async {
      final p = _paginator([_lines(100), _lines(45)], config: _scroll);
      await _finish(p);
      // Capítulo 0: 24 + 1920 + 24 + 48 (espaço até o seguinte) = 2016.
      // Capítulo 1: 24 + 864 + 24 = 912 (o último, sem espaço depois).
      final heights = [
        for (var i = 0; i < p.index.length; i++)
          (await _focusPage(p, i)).clip.bottom,
      ];
      final total = heights.fold<double>(0, (a, b) => a + b);
      expect(total, closeTo(1920 + 48 + 864 + 4 * 24, 0.01));
      expect(p.index.pageCountOf(0), (2016 / 624).ceil());
      expect(p.index.pageCountOf(1), (912 / 624).ceil());
      expect(heights, [
        624,
        624,
        624,
        closeTo(2016 - 3 * 624, 0.01),
        624,
        closeTo(912 - 624, 0.01),
      ]);
    });

    test('scrollExtentOf: altura exata do capítulo; última faixa = resto; '
        'capítulo vazio = 0; nodeCountOf', () async {
      final book = [_lines(100), _lines(45)];
      final p = _paginator(book, config: _scroll);
      expect(p.scrollExtentOf(0), isNull);
      expect(p.nodeCountOf(0), isNull);
      await _finish(p);
      expect(p.scrollExtentOf(0), closeTo(2016, 0.01));
      expect(p.scrollExtentOf(1), closeTo(912, 0.01));
      expect(p.nodeCountOf(0), book[0].document.tree.nodeCount);
      expect(p.nodeCountOf(1), book[1].document.tree.nodeCount);
      final strips = [
        for (var i = 0; i < p.index.length; i++) p.scrollStripHeightOf(i),
      ];
      expect(strips, [
        624,
        624,
        624,
        closeTo(2016 - 3 * 624, 0.01),
        624,
        closeTo(912 - 624, 0.01),
      ]);
      // Reconfigurar até o cache devolve a mesma extensão.
      await p.reconfigureNow(
        config: const LayoutConfig(
          viewportWidth: 448,
          viewportHeight: 600,
          mode: ReadingMode.scroll,
        ),
        keep: const DocumentPosition(0, 0, 0),
      );
      await p.reconfigureNow(
        config: _scroll,
        keep: const DocumentPosition(0, 0, 0),
      );
      await _finish(p);
      expect(p.scrollExtentOf(0), closeTo(2016, 0.01));
    });

    test('scrollExtentOf: capítulo sem conteúdo visível vale 0', () async {
      final p = _paginator([chapter(''), _lines(10)], config: _scroll);
      await _finish(p);
      expect(p.index.pageCountOf(0), 0);
      expect(p.scrollExtentOf(0), 0);
    });

    test('scrollExtentOf: capítulo indisponível vale 1 faixa (a altura da '
        'tela), no meio e no fim do livro', () async {
      final p = BookPaginator(
        chapterCount: 3,
        provider: (s) async {
          if (s != 0) throw ResourceNotFoundException('capítulo $s');
          return _input(_lines(10));
        },
        measurer: FakeTextMeasurer(),
        config: _scroll,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
      );
      await _finish(p);
      for (final s in [1, 2]) {
        expect(p.index.pageCountOf(s), 1);
        expect(p.scrollExtentOf(s), 624);
        final n = p.index.firstPageOfChapter(s);
        expect(p.scrollStripHeightOf(n), 624);
        final strip = await p.page(n);
        expect(strip.unavailableSpine, s);
        expect(strip.start, DocumentPosition(s, 0, 0));
        expect(strip.clip, const LayoutRect(24, 0, 400, 624));
      }
    });

    test('capítulo já posto que fica indisponível: cada faixa com o aviso, '
        'e o recorte da última é a altura dela', () async {
      var failing = false;
      final p = BookPaginator(
        chapterCount: 4,
        provider: (s) async {
          if (failing) throw ResourceNotFoundException('capítulo $s');
          return _input(_lines(100));
        },
        measurer: FakeTextMeasurer(),
        config: _scroll,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
      );
      await _finish(p, target: const DocumentPosition(3, 0, 0));
      final count = p.index.pageCountOf(0);
      expect(count, greaterThan(1));
      final last = p.scrollStripHeightOf(count - 1);
      expect(last, lessThan(624));
      final extent = p.scrollExtentOf(0);
      failing = true;
      for (var n = 0; n < count; n++) {
        expect(p.pageIfReady(n), isNull);
        for (final strip in [await p.page(n), (await p.preparePage(n))!]) {
          expect(strip.unavailableSpine, 0);
          expect(strip.start, p.positionOf(n));
          expect(
            strip.clip,
            LayoutRect(24, 0, 400, n == count - 1 ? last : 624),
          );
        }
      }
      expect(p.index.pageCountOf(0), count);
      expect(p.scrollExtentOf(0), extent);
    });

    test(
      'stepChapter de capítulo indisponível: completa com 1 faixa',
      () async {
        final p = BookPaginator(
          chapterCount: 2,
          provider: (s) async => throw ResourceNotFoundException('capítulo $s'),
          measurer: FakeTextMeasurer(),
          config: _scroll,
          resources: (_) async => null,
          imageSizes: _fixedSizes,
        );
        expect(await p.stepChapter(1), LayoutStep.complete);
        expect(p.scrollExtentOf(1), 624);
        expect(p.index.isStarted(0), isFalse);
      },
    );

    test('break-before: page vira espaço de 2em (fonte da raiz), sem faixa '
        'nova', () async {
      final plain = _paginator([
        chapter('<p>${wordsForLines(40)}</p><p>${wordsForLines(40)}</p>'),
      ], config: _scroll);
      final forced = _paginator([
        chapter(
          '<p>${wordsForLines(40)}</p>'
          '<p style="break-before:page">${wordsForLines(40)}</p>',
        ),
      ], config: _scroll);
      final after = _paginator([
        chapter(
          '<p style="break-after:page">${wordsForLines(40)}</p>'
          '<p>${wordsForLines(40)}</p>',
        ),
      ], config: _scroll);
      await _finish(plain);
      await _finish(forced);
      await _finish(after);
      // 24 + 80 × 19,2 + 24 = 1584 (+ 32 = 1616) → 3 faixas.
      expect(plain.index.length, 3);
      expect(forced.index.length, 3);
      expect(after.index.length, 3);
      Future<List<double>> tops(BookPaginator p) async {
        final out = <double>[];
        for (var i = 0; i < p.index.length; i++) {
          final page = await _focusPage(p, i);
          for (final s in page.positions) {
            if (_shown(s, page) && s.rect.top >= -0.01) {
              out.add(s.rect.top + i * 624);
            }
          }
        }
        return out;
      }

      final a = await tops(plain);
      final b = await tops(forced);
      final c = await tops(after);
      expect(b.length, a.length);
      expect(c.length, a.length);
      for (var i = 0; i < a.length; i++) {
        // As 40 primeiras linhas não mudam; as seguintes descem 2em = 32.
        final shift = i < 40 ? 0.0 : 32.0;
        expect(b[i], closeTo(a[i] + shift, 0.01), reason: 'linha $i');
        expect(c[i], closeTo(a[i] + shift, 0.01), reason: 'linha $i');
      }
      final last = await _focusPage(forced, 2);
      expect(last.clip.bottom, closeTo(1616 - 2 * 624, 0.01));
    });

    test('marcador de lista na borda: inteiro na faixa da primeira linha '
        'do item', () async {
      final c = chapter(
        '<p>${wordsForLines(31)}</p><ul><li>item</li></ul>',
        css: 'body{margin:0} p{margin:0} ul{margin:0}',
      );
      final p = _paginator([c], config: _scroll);
      await _finish(p);
      // A linha do item: topo 24 + 31 × 19,2 = 619,2 (cruza 624); a linha
      // de base cai na faixa 1, mas o marcador também está na faixa 0.
      final s0 = await _focusPage(p, 0);
      final m0 = s0.items.whereType<ListMarkerItem>().toList();
      expect(m0, hasLength(1));
      expect(m0.single.baseline, greaterThan(624));
      final s1 = await _focusPage(p, 1);
      expect(s1.items.whereType<ListMarkerItem>(), hasLength(1));
    });

    test('uma linha que cruza y = 624 aparece nas faixas 0 e 1', () async {
      final c = _lines(100);
      final p = _paginator([c], config: _scroll);
      await _finish(p);
      final node = _textNode(c.document.tree, 'aaaa');
      // Linha 31: topo 24 + 31 × 19,2 = 619,2, fundo 638,4.
      final first = await _focusPage(p, 0);
      final crossing = first.positions.singleWhere(
        (s) => s.node == node && s.rect.top > 610 && s.rect.top < 624,
      );
      expect(crossing.rect.top, closeTo(24 + 31 * _line, 0.01));
      final second = await _focusPage(p, 1);
      final again = second.positions.singleWhere(
        (s) => s.node == node && s.start == crossing.start,
      );
      expect(again.rect.top, closeTo(24 + 31 * _line - 624, 0.01));
      // E a linha é pintada nas duas (recortada pelo clip de cada uma).
      bool painted(PageContent page, double y) =>
          page.items.whereType<TextLinesItem>().any((i) {
            final para = page.paragraphs[i.paragraph];
            for (var l = i.firstLine; l < i.firstLine + i.lineCount; l++) {
              final top = i.dy + para.lineAt(l).top;
              if ((top - y).abs() < 0.01) return true;
            }
            return false;
          });
      expect(painted(first, crossing.rect.top), isTrue);
      expect(painted(second, again.rect.top), isTrue);
      // A posição da linha cortada é da primeira faixa que a mostra.
      expect(p.pageOf(DocumentPosition(0, node, crossing.start)), 0);
      expect(p.pageOf(p.positionOf(1)), 1);
    });

    group('#52: alvo no meio de um capítulo', () {
      // Capítulos de 60 parágrafos de 5 linhas (≈ 10 faixas cada); o
      // parágrafo [i] começa por "marca$i ".
      TestChapter marked() => chapter(
        [for (var i = 0; i < 60; i++) '<p>marca$i ${wordsForLines(5)}</p>']
            .join(),
      );

      Future<LayoutStep> untilReady(BookPaginator p, DocumentPosition t) async {
        for (var i = 0; i < 1000; i++) {
          final r = await p.step(target: t, budgetMicros: 1 << 30);
          if (r != LayoutStep.progressed) return r;
        }
        fail('o alvo não fica pronto');
      }

      DocumentPosition at(TestChapter c, int spine, int paragraph) =>
          DocumentPosition(
            spine,
            _textNode(c.document.tree, 'marca$paragraph '),
            0,
          );

      test('rolagem: targetReady já com o capítulo do alvo completo; os '
          'vizinhos ficam para depois', () async {
        final book = [marked(), marked(), marked()];
        final p = _paginator(book, config: _scroll);
        final t = at(book[1], 1, 30);
        expect(await untilReady(p, t), LayoutStep.targetReady);
        expect(p.index.isComplete(1), isTrue);
        expect(p.scrollExtentOf(1), isNotNull);
        expect(p.index.pageCountOf(1), greaterThan(5));
        // O alvo está no meio: nem o capítulo de antes nem o de depois
        // entram no trabalho urgente.
        expect(p.index.localPageOf(1, t), greaterThan(1));
        expect(p.index.isStarted(0), isFalse);
        expect(p.index.isStarted(2), isFalse);
        // E o resto do livro termina nos passos seguintes.
        await _finish(p, target: t);
        expect(p.index.allComplete, isTrue);
      });

      test(
        'rolagem: alvo no começo do capítulo também fica completo',
        () async {
          final book = [marked(), marked(), marked()];
          final p = _paginator(book, config: _scroll);
          expect(
            await untilReady(p, const DocumentPosition(1, 0, 0)),
            LayoutStep.targetReady,
          );
          expect(p.index.isComplete(1), isTrue);
          expect(p.index.isStarted(2), isFalse);
        },
      );

      test('paginado: a janela não muda — pagina só até depois do alvo, '
          'sem completar o capítulo', () async {
        final book = [marked(), marked(), marked()];
        final p = _paginator(book);
        final t = at(book[1], 1, 10);
        expect(await untilReady(p, t), LayoutStep.targetReady);
        expect(p.index.isComplete(1), isFalse);
        expect(p.index.isStarted(0), isFalse);
        expect(p.index.isStarted(2), isFalse);
        expect(
          p.index.pageCountOf(1) - 1 - p.index.localPageOf(1, t),
          kPriorityPagesAhead,
        );
      });
    });

    group('capítulo pedido (stepChapter, keepChapters)', () {
      // 5 capítulos de 200 parágrafos; o alvo fica no capítulo 3, longe
      // do capítulo 1 (fora da janela dele e não o primeiro incompleto).
      const t = DocumentPosition(3, 0, 0);
      List<TestChapter> book() => [for (var i = 0; i < 5; i++) _paras(200, 3)];

      Future<void> untilReady(BookPaginator p) async {
        for (var i = 0; i < 1000; i++) {
          final r = await p.step(target: t, budgetMicros: 1 << 30);
          if (r != LayoutStep.progressed) return;
        }
        fail('o alvo não fica pronto');
      }

      /// Passos mínimos de [BookPaginator.stepChapter] no capítulo 1 até
      /// ele ter medido ao menos 5 parágrafos, sem completar.
      Future<void> partial(BookPaginator p, _TrackingMeasurer m) async {
        final calls = m.layoutCalls;
        for (var i = 0; i < 1000 && m.layoutCalls - calls < 5; i++) {
          expect(
            await p.stepChapter(1, budgetMicros: 1),
            LayoutStep.progressed,
          );
        }
        expect(m.layoutCalls - calls, greaterThanOrEqualTo(5));
        expect(p.index.isStarted(1), isTrue);
        expect(p.index.isComplete(1), isFalse);
      }

      /// Chama [BookPaginator.stepChapter] do capítulo 1 até ele completar.
      Future<void> finishChapter1(BookPaginator p) async {
        for (var i = 0; i < 100000; i++) {
          if (await p.stepChapter(1, budgetMicros: 1 << 30) ==
              LayoutStep.complete) {
            return;
          }
        }
        fail('o capítulo 1 não termina');
      }

      test('põe o capítulo pedido sem mudar o alvo; keepChapters o protege '
          'do step, que não o recomeça', () async {
        // Referência: o capítulo 1 paginado só por stepChapter, sem passo
        // do alvo no meio.
        final rm = _TrackingMeasurer();
        final ref = _paginator(book(), config: _scroll, measurer: rm);
        await untilReady(ref);
        var calls = rm.layoutCalls;
        await finishChapter1(ref);
        final refCost = rm.layoutCalls - calls;

        final m = _TrackingMeasurer();
        final p = _paginator(book(), config: _scroll, measurer: m);
        await untilReady(p);
        expect(p.index.isStarted(1), isFalse);
        // A página atual da memória, por posição (o número global muda
        // quando o capítulo 1 completa).
        final current = p.positionOf(p.memory.current!);
        p.keepChapters({1});
        calls = m.layoutCalls;
        await partial(p, m);
        final before = m.layoutCalls - calls;
        expect(p.positionOf(p.memory.current!), current);
        // Um passo do alvo (que agora pagina o capítulo 0, o primeiro
        // incompleto) não solta o capítulo 1 guardado.
        await p.step(target: t, budgetMicros: 1);
        expect(p.index.isStarted(1), isTrue);
        expect(p.index.isComplete(0), isFalse);
        // E o layout dele segue de onde estava: nenhum parágrafo medido de
        // novo.
        calls = m.layoutCalls;
        await finishChapter1(p);
        expect(before + m.layoutCalls - calls, refCost);
        expect(p.index.isComplete(1), isTrue);
        expect(p.positionOf(p.memory.current!), current);
        expect(p.index.pageCountOf(1), greaterThan(0));
        expect(p.index.pageCountOf(1), ref.index.pageCountOf(1));
        expect(p.scrollExtentOf(1), ref.scrollExtentOf(1));
        // Já completo, stepChapter só confirma.
        expect(await p.stepChapter(1), LayoutStep.complete);
      });

      test('controle: sem keepChapters, o step recomeça o capítulo pedido; '
          'keepChapters({}) solta', () async {
        final m = _TrackingMeasurer();
        final p = _paginator(book(), config: _scroll, measurer: m);
        await untilReady(p);
        await partial(p, m);
        await p.step(target: t, budgetMicros: 1);
        expect(p.index.isStarted(1), isFalse);
        expect(p.index.pageCountOf(1), 0);

        // Guardado e depois solto: o step seguinte o recomeça.
        p.keepChapters({1});
        await partial(p, m);
        await p.step(target: t, budgetMicros: 1);
        expect(p.index.isStarted(1), isTrue);
        p.keepChapters({});
        await p.step(target: t, budgetMicros: 1);
        expect(p.index.isStarted(1), isFalse);
      });

      test('keepChapters protege também do retarget (controle: sem ele, o '
          'retarget solta)', () async {
        final m = _TrackingMeasurer();
        final p = _paginator(book(), config: _scroll, measurer: m);
        await untilReady(p);
        p.keepChapters({1});
        await partial(p, m);
        await p.retarget(t);
        expect(p.index.isStarted(1), isTrue);
        p.keepChapters({});
        await p.retarget(t);
        expect(p.index.isStarted(1), isFalse);
      });

      test('stepChapter fora do livro: RangeError', () async {
        final p = _paginator(book(), config: _scroll);
        await untilReady(p);
        await expectLater(p.stepChapter(-1), throwsRangeError);
        await expectLater(p.stepChapter(p.chapterCount), throwsRangeError);
        // O paginador segue: o capítulo 1 ainda anda.
        expect(await p.stepChapter(1, budgetMicros: 1), LayoutStep.progressed);
      });

      test('stepChapter pedido antes de um reconfigure: nenhum trabalho na '
          'configuração velha; reconfigure zera keepChapters', () async {
        final m = _TrackingMeasurer();
        final p = _paginator(book(), config: _scroll, measurer: m);
        await untilReady(p);
        p.keepChapters({1});
        final calls = m.layoutCalls;
        final step = p.stepChapter(1, budgetMicros: 1 << 30);
        final reconfigure = p.reconfigure(keep: t);
        expect(await step, LayoutStep.progressed);
        expect(m.layoutCalls, calls, reason: 'nada medido no capítulo velho');
        expect(p.index.isStarted(1), isFalse);
        await reconfigure;
        expect(p.debugKeptChapters, isEmpty);
        // Controle: pedido depois do reconfigure, ele trabalha.
        expect(
          await p.stepChapter(1, budgetMicros: 1 << 30),
          LayoutStep.complete,
        );
        expect(m.layoutCalls, greaterThan(calls));
      });
    });

    test('float não é adiado: fica onde o fluxo está', () async {
      final body =
          '<p>${wordsForLines(29)}</p>'
          '<div style="float:left;width:100px">'
          '${List.filled(120, 'bbbb').join(' ')}</div>'
          '<p>${wordsForLines(20)}</p>';
      final c = chapter(body);
      final scroll = _paginator([c], config: _scroll);
      await _finish(scroll);
      final node = _textNode(c.document.tree, 'bbbb');
      final strip = await _focusPage(scroll, 0);
      final top = strip.positions
          .where((s) => s.node == node)
          .map((s) => s.rect.top)
          .reduce((a, b) => a < b ? a : b);
      // Logo depois das 29 linhas (24 + 29 × 19,2 = 580,8).
      expect(top, closeTo(24 + 29 * _line, 0.01));
      // Paginado, o mesmo float vai para a página seguinte.
      final paged = _paginator([c]);
      await _finish(paged);
      final page0 = await _focusPage(paged, 0);
      expect(page0.positions.where((s) => s.node == node), isEmpty);
    });
  });

  group('janela de memória', () {
    test('navegar das páginas 0 a 20 guarda no máximo 4 páginas e voltar '
        'refaz as mesmas páginas', () async {
      // 240 parágrafos de 3 linhas: 10 por página, 24 páginas.
      final book = [_paras(240, 3)];
      final ref = _paginator(book);
      await _finish(ref);
      expect(ref.index.length, greaterThanOrEqualTo(22));
      final perPage = [
        for (var i = 0; i < ref.index.length; i++)
          (await ref.page(i)).paragraphs.length,
      ];
      var bound = 0;
      for (var n = 0; n < perPage.length; n++) {
        var sum = 0;
        for (var j = n - kWindowPagesBehind; j <= n + kWindowPagesAhead; j++) {
          if (j >= 0 && j < perPage.length) sum += perPage[j];
        }
        if (sum > bound) bound = sum;
      }
      final measurer = _TrackingMeasurer();
      final p = _paginator(book, measurer: measurer);
      await _finish(p);
      expect(p.hadInternalError(0), isFalse);
      expect(p.memory.paragraphCount, lessThanOrEqualTo(bound));
      List<(int, int, double, double)>? page3;
      for (var n = 0; n <= 20; n++) {
        p.memory.focus(n);
        final page = await p.page(n);
        if (n == 3) page3 = _textItems(page);
        expect(
          p.memory.paragraphCount,
          lessThanOrEqualTo(bound),
          reason: 'página $n',
        );
      }
      expect(measurer.disposed, greaterThan(0));
      expect(p.hadInternalError(0), isFalse);
      // Página 3 está fora da janela de 20: refeita a partir do índice.
      p.memory.focus(3);
      expect(p.memory.paragraphCount, 0);
      final back = await p.page(3);
      expect(_textItems(back), page3);
      expect(back.start, p.positionOf(3));
      expect(p.memory.paragraphCount, lessThanOrEqualTo(bound));
      expect(p.hadInternalError(0), isFalse);
    });

    test('rolagem: o capítulo atual fica inteiro (contado), ler faixa a '
        'faixa mede cada parágrafo uma vez e trocar de capítulo libera o '
        'anterior', () async {
      final measurer = _TrackingMeasurer();
      final book = [_paras(200, 3), _paras(200, 3), _paras(200, 3), _lines(5)];
      final p = _paginator(book, config: _scroll, measurer: measurer);
      await _finish(p);
      final measured = measurer.layoutCalls;
      expect(p.index.pageCountOf(0), greaterThan(15));
      // Lê o capítulo 0 faixa a faixa, pintando a janela.
      final calls0 = measurer.layoutCalls;
      for (var n = 0; n < p.index.pageCountOf(0); n++) {
        p.memory.focus(n);
        for (var i = n; i <= n + 2 && i < p.index.length; i++) {
          await p.page(i);
        }
        expect(p.memory.heldChapters, contains(0));
        expect(p.memory.paragraphCount, greaterThanOrEqualTo(200));
      }
      // Linear: no máximo o capítulo 0 e o 1 medidos de novo uma vez.
      expect(measurer.layoutCalls - calls0, lessThanOrEqualTo(2 * 200 + 10));
      expect(measured, lessThan(4 * 200 + 10));
      // O capítulo preso conta no paragraphCount e nos vivos.
      expect(measurer.live, greaterThanOrEqualTo(p.memory.paragraphCount));
      // Vai para o capítulo 2: o 0 (fora de atual ± 1) é liberado.
      p.memory.focus(p.index.firstPageOfChapter(2) + 3);
      await p.page(p.index.firstPageOfChapter(2) + 3);
      expect(p.memory.heldChapters, isNot(contains(0)));
      expect(p.memory.heldChapters, contains(2));
      expect(p.memory.paragraphCount, lessThanOrEqualTo(2 * 200 + 5));
      expect(measurer.live, lessThanOrEqualTo(2 * 200 + 5));
      expect(p.hadInternalError(0), isFalse);
    });

    // D2: acima do teto, a paginação guarda só a janela; a faixa pedida
    // fora dela refaz o capítulo e guarda uma faixa em volta dela, com até
    // kScrollHoldMaxParagraphs parágrafos (antes, só a janela: cada ~3
    // faixas refaziam o capítulo inteiro).
    _bothWays(
      'rolagem: capítulo acima do teto de parágrafos guarda a janela e, '
      'ao refazer, no máximo kScrollHoldMaxParagraphs parágrafos',
      (progressive) async {
        final measurer = _TrackingMeasurer();
        final p = _paginator(
          // O dobro do teto: sem o limite da faixa, o capítulo inteiro ficaria.
          [_paras(2 * kScrollHoldMaxParagraphs, 1)],
          config: _scroll,
          progressive: progressive,
          measurer: measurer,
        );
        await _finish(p);
        expect(p.memory.heldChapters, isEmpty);
        // Paginar não refaz: só a janela.
        expect(p.memory.pageCount, lessThanOrEqualTo(4));
        // 624 px / 19,2 ≈ 33 parágrafos por faixa.
        expect(p.memory.paragraphCount, lessThanOrEqualTo(4 * 34));
        final strips = p.index.pageCountOf(0);
        for (final n in [0, 5, 6, strips - 1, strips ~/ 2]) {
          p.memory.focus(n);
          await p.page(n);
          expect(p.memory.heldChapters, isEmpty);
          expect(
            p.memory.paragraphCount,
            lessThanOrEqualTo(kScrollHoldMaxParagraphs + 4 * 34),
          );
          expect(measurer.live, p.memory.paragraphCount);
        }
        // Fora da faixa: a anterior sai (não somam).
        expect(p.memory.pageCount, lessThan(strips));
        expect(p.hadInternalError(0), isFalse);
      },
    );

    // Faixa só de imagens conta 0 parágrafo: a faixa tem teto também em
    // páginas. Controle: o teto é usado (a faixa existe) e, no trecho de
    // texto, quem limita são os parágrafos.
    _bothWays(
      'rolagem: a faixa do refazer tem teto de páginas num trecho longo '
      'só de imagens',
      (progressive) async {
        const image =
            '<img style="display:block;width:100px;height:600px" '
            'src="a.png" alt=""/>';
        final text = List.filled(
          kScrollHoldMaxParagraphs + 1,
          '<p>${wordsForLines(1)}</p>',
        ).join();
        final p = _paginator(
          [
            chapter(
              text + List.filled(700, image).join(),
              css: 'body{margin:0} p{margin:0}',
            ),
          ],
          config: _scroll,
          progressive: progressive,
        );
        await _finish(p);
        expect(p.memory.heldChapters, isEmpty);
        final strips = p.index.pageCountOf(0);
        expect(strips, greaterThan(2 * kReplayReserveMaxPages));
        for (final n in [strips - 1, strips - 300]) {
          p.memory.focus(n);
          await p.page(n);
          expect(p.memory.lookup(0, n), isNotNull);
          expect(
            p.memory.pageCount,
            inInclusiveRange(
              kReplayReserveMaxPages,
              kReplayReserveMaxPages + kWindowPagesBehind + kWindowPagesAhead,
            ),
            reason: 'faixa pedida $n de $strips',
          );
        }
        p.memory.focus(0);
        await p.page(0);
        expect(p.memory.pageCount, lessThan(70));
        expect(p.memory.paragraphCount, greaterThan(1900));
        expect(p.hadInternalError(0), isFalse);
      },
    );

    test('rolagem: reconfigurar esquece o sentido da rolagem (a faixa volta '
        'a pender para a frente)', () async {
      final p = _paginator([_paras(4000, 1)], config: _scroll);
      await _finish(p);
      final strips = p.index.pageCountOf(0);
      final middle = strips ~/ 2;
      Future<bool> leansForward() async {
        p.memory.focus(middle);
        await p.page(middle);
        // ~33 parágrafos por faixa: 1.500 à frente são ~45 faixas; 500, ~15.
        final ahead = p.memory.lookup(0, middle + 30) != null;
        expect(p.memory.lookup(0, middle - 30) != null, !ahead);
        return ahead;
      }

      p.memory.focus(strips - 1);
      await p.page(strips - 1);
      // Controle: vindo do fim, pende para trás.
      expect(await leansForward(), isFalse);
      p.memory.focus(strips - 1);
      await p.page(strips - 1);
      const start = DocumentPosition(0, 0, 0);
      await p.reconfigureNow(config: _scroll, keep: start);
      await _finish(p);
      expect(await leansForward(), isTrue);
    });

    // D2: rolar 4.000 parágrafos custava 123× o layout inicial (cada ~3
    // faixas fora da janela refaziam o capítulo inteiro).
    for (final backward in [false, true]) {
      const most = 4;
      _bothWays('rolagem: rolar ${backward ? 'para trás' : 'para a frente'} um '
          'capítulo de 4.000 parágrafos custa no máximo $most× o layout '
          'inicial', (progressive) async {
        final measurer = _TrackingMeasurer();
        final p = _paginator(
          [_paras(4000, 1)],
          config: _scroll,
          progressive: progressive,
          measurer: measurer,
        );
        await _finish(p);
        final initial = measurer.layoutCalls;
        expect(initial, greaterThanOrEqualTo(4000));
        final strips = p.index.pageCountOf(0);
        final limit = most * initial;
        var peak = 0;
        for (var k = 0; k < strips; k++) {
          final n = backward ? strips - 1 - k : k;
          p.memory.focus(n);
          for (var i = n; i <= n + 2 && i < strips; i++) {
            await p.page(i);
          }
          peak = math.max(peak, p.memory.paragraphCount);
          // Falha cedo: antes da correção passava de 100×.
          if (measurer.layoutCalls - initial > limit) break;
        }
        expect(measurer.layoutCalls - initial, lessThanOrEqualTo(limit));
        expect(peak, lessThanOrEqualTo(kScrollHoldMaxParagraphs + 4 * 34));
        expect(measurer.live, p.memory.paragraphCount);
        expect(p.hadInternalError(0), isFalse);
      });
    }

    // #52 (D13): cada faixa oferecida e descartada montava o conjunto de
    // parágrafos vivos inteiro (o capítulo, preso pelo layout): O(faixas ×
    // parágrafos). Com a contagem por parágrafo, soltar as faixas custa os
    // parágrafos delas.
    _bothWays('rolagem acima do teto: entregar as faixas visita os parágrafos '
        'delas, não os vivos a cada faixa', (progressive) async {
      final measurer = _TrackingMeasurer();
      final p = _paginator(
        [_paras(kScrollHoldMaxParagraphs + 1, 1)],
        config: _scroll,
        progressive: progressive,
        measurer: measurer,
      );
      await _finish(p);
      final strips = p.index.pageCountOf(0);
      // 624 px / 19,2 ≈ 33 parágrafos por faixa: ~61 faixas, quase todas
      // fora da janela (descartadas na entrega).
      expect(strips, greaterThan(50));
      final paragraphs = kScrollHoldMaxParagraphs + 1;
      expect(p.memory.paragraphVisits, lessThanOrEqualTo(4 * paragraphs));
      // Mesma semântica de descarte: só a janela fica viva.
      expect(measurer.live, p.memory.paragraphCount);
      // Controle: pedir uma faixa fora da janela refaz e solta as faixas de
      // novo (o contador anda).
      final before = p.memory.paragraphVisits;
      p.memory.focus(strips - 1);
      await p.page(strips - 1);
      expect(p.memory.paragraphVisits, greaterThan(before));
      expect(p.hadInternalError(0), isFalse);
    });

    // D3a: a tabela mede todas as células antes da primeira página; a
    // higiene depois de cada página (esquecer os já descartados) varria
    // todas elas: O(páginas × células).
    test('tabela grande: esquecer os parágrafos descartados custa linear '
        'nas células, não páginas × células', () async {
      final measurer = _TrackingMeasurer();
      final rows = List.filled(2000, '<tr><td>a</td><td>b</td></tr>').join();
      final p = _paginator([
        chapter('<table>$rows</table>', css: 'body{margin:0}'),
      ], measurer: measurer);
      await _finish(p);
      expect(p.index.pageCountOf(0), greaterThan(40));
      final cells = measurer.layoutCalls;
      expect(cells, greaterThanOrEqualTo(4000));
      expect(p.memory.disposedChecks, lessThanOrEqualTo(4 * cells));
      // Mesma semântica: só a janela fica viva.
      expect(measurer.live, p.memory.paragraphCount);
      expect(p.hadInternalError(0), isFalse);
    });

    test('layouts largados liberam os parágrafos: depois de repaginar, '
        'só a janela fica viva', () async {
      final measurer = _TrackingMeasurer();
      final book = [_paras(60, 3), _paras(60, 3), _paras(60, 3)];
      final p = _paginator(book, measurer: measurer);
      await _finish(p);
      expect(measurer.live, p.memory.paragraphCount);
      // Repagina no meio do capítulo 1 (o layout dele fica largado).
      final pos = p.positionOf(p.index.firstPageOfChapter(1) + 2);
      await p.step(target: pos, budgetMicros: 1);
      await p.reconfigureNow(config: _scroll, keep: pos);
      await _finish(p, target: pos);
      await p.reconfigureNow(
        config: const LayoutConfig(viewportWidth: 300, viewportHeight: 400),
        keep: pos,
      );
      await _finish(p, target: pos);
      expect(measurer.live, p.memory.paragraphCount);
    });

    // Revisão final B-I1: fora da janela a página é refeita do início do
    // capítulo; ler para trás não pode cair nisso a cada virada.
    // D1a: com o teto da reserva em 512 parágrafos, 4.000 parágrafos
    // custavam 6,4× (cada refazer adiantava só ~512 parágrafos).
    for (final (config, paragraphs) in [
      (_single, 960),
      (_spread, 960),
      (_single, 4000),
      (_spread, 4000),
    ]) {
      test('ler para trás (${config.mode.name}, $paragraphs parágrafos) custa '
          'no máximo 3× ler para a frente, com a memória no teto', () async {
        // Parágrafos de 3 linhas: 10 por página.
        final book = [_paras(paragraphs, 3)];
        final step = config.mode == ReadingMode.spread ? 2 : 1;
        Future<(int, int)> read({required bool backward}) async {
          final measurer = _TrackingMeasurer();
          final p = _paginator(book, config: config, measurer: measurer);
          await _finish(p);
          final n = p.index.length;
          expect(n, greaterThanOrEqualTo(paragraphs ~/ 10 - 6));
          final last = n - 1 - (n - 1) % step;
          final views = [for (var i = 0; i <= last; i += step) i];
          // Começa do lado oposto (página já pedida, fora da conta).
          final first = backward ? views.last : views.first;
          p.memory.focus(first);
          await p.page(first);
          final base = measurer.layoutCalls;
          var most = 0;
          for (final i in backward ? views.reversed : views) {
            p.memory.focus(i);
            for (var j = i; j < i + step && j < n; j++) {
              await p.page(j);
            }
            most = math.max(most, p.memory.paragraphCount);
          }
          expect(p.hadInternalError(0), isFalse);
          // Vivos: a janela e o refazer em andamento (uma página).
          expect(
            measurer.live,
            lessThanOrEqualTo(p.memory.paragraphCount + 2 * 10),
          );
          return (measurer.layoutCalls - base, most);
        }

        final (forward, _) = await read(backward: false);
        final (backward, most) = await read(backward: true);
        expect(forward, lessThanOrEqualTo(paragraphs + 10));
        expect(backward, lessThanOrEqualTo(3 * forward));
        expect(most, lessThanOrEqualTo(kReplayReserveMaxParagraphs + 6 * 10));
      });
    }

    // Rodada 2, I-1: a reserva só serve enquanto o foco não passa da página
    // que provocou o refazer.
    test(
      'salto: a reserva sai quando o foco passa da página saltada',
      () async {
        final measurer = _TrackingMeasurer();
        final p = _paginator([_paras(960, 3)], measurer: measurer);
        await _finish(p);
        p.memory.focus(60);
        await p.page(60);
        expect(p.memory.pageCount, greaterThan(20), reason: 'reserva criada');
        p.memory.focus(61);
        await p.page(61);
        // Só a janela: [60, 63], 10 parágrafos por página.
        expect(p.memory.pageCount, lessThanOrEqualTo(4));
        expect(p.memory.paragraphCount, lessThanOrEqualTo(4 * 10 + 2));
        expect(measurer.live, lessThanOrEqualTo(p.memory.paragraphCount + 20));
        // Voltar logo depois do salto ainda usa a reserva (antes de passar).
        p.memory.focus(80);
        await p.page(80);
        final before = measurer.layoutCalls;
        for (var n = 79; n >= 70; n--) {
          p.memory.focus(n);
          await p.page(n);
        }
        expect(measurer.layoutCalls, before);
      },
    );

    // Re-revisão (N-1, sonda oscillate_probe_test): a reserva fica até o
    // alvo, não só até atual + 2; voltar algumas páginas e avançar de novo
    // não refaz o capítulo a cada troca de direção.
    test('vai e volta perto do alvo não refaz o capítulo', () async {
      final measurer = _TrackingMeasurer();
      final p = _paginator([_paras(960, 3)], measurer: measurer);
      await _finish(p);
      var c = p.index.length - 1;
      Future<void> go(int i) async {
        c = i;
        p.memory.focus(i);
        await p.page(i);
      }

      await go(c);
      final base = measurer.layoutCalls;
      for (var k = 0; k < 20; k++) {
        await go(c - 1);
      }
      final back = measurer.layoutCalls - base;
      for (var round = 0; round < 5; round++) {
        for (var k = 0; k < 3; k++) {
          await go(c + 1);
        }
        for (var k = 0; k < 3; k++) {
          await go(c - 1);
        }
      }
      expect(back, 0);
      // Sem refazer: nenhuma medição nova (eram 3.955, ~4 capítulos).
      expect(measurer.layoutCalls - base - back, 0);
      expect(p.memory.paragraphCount, lessThanOrEqualTo(512 + 4 * 10));
    });

    // Rodada 2, Minor 4: página sem parágrafo (só imagem) conta 0 no teto de
    // parágrafos; a reserva tem teto também em páginas.
    test('reserva com teto de páginas num capítulo só de imagens', () async {
      final book = [
        chapter(
          List.filled(
            // Metade do caminho (a reserva) passa do teto de páginas.
            600,
            '<img style="display:block;width:100px;height:500px" '
            'src="a.png" alt=""/>',
          ).join(),
          css: 'body{margin:0}',
        ),
      ];
      final p = _paginator(book);
      await _finish(p);
      final n = p.index.length;
      expect(n, greaterThan(2 * kReplayReserveMaxPages + 8));
      p.memory.focus(n - 1);
      await p.page(n - 1);
      expect(
        p.memory.pageCount,
        lessThanOrEqualTo(kReplayReserveMaxPages + 1 + kWindowPagesAhead + 1),
      );
    });

    test('lado a lado: voltar uma vista depois de ler para a frente não '
        'refaz nada', () async {
      final measurer = _TrackingMeasurer();
      final p = _paginator(
        [_paras(400, 3)],
        config: _spread,
        measurer: measurer,
      );
      await _finish(p);
      for (var i = 0; i <= 20; i += 2) {
        p.memory.focus(i);
        await p.page(i);
        await p.page(i + 1);
      }
      final before = measurer.layoutCalls;
      p.memory.focus(18);
      await p.page(18);
      await p.page(19);
      expect(measurer.layoutCalls, before);
    });
  });

  group('repaginação', () {
    // 6 capítulos de 7 parágrafos de 10 linhas: 3 páginas cada em fonte 16.
    List<TestChapter> book(String css) => [
      for (var i = 0; i < 6; i++) _paras(7, 10, css: css),
    ];
    const css16 = 'body{margin:0} p{margin:0;font-size:16px}';
    const css24 = 'body{margin:0} p{margin:0;font-size:24px}';
    const red = 'body{margin:0} p{margin:0;font-size:16px;color:#c00}';

    test('fonte 16 → 24 mantém a posição; de volta a 16 → mesma página 10 '
        'pelo cache', () async {
      final b16 = book(css16);
      final b24 = book(css24);
      final measurer = FakeTextMeasurer();
      final p = _paginator(b16, measurer: measurer);
      await _finish(p);
      expect(p.index.length, 18);
      final pos = p.positionOf(10);
      final n = await p.reconfigureNow(provider: _provider(b24), keep: pos);
      bool contains(int page) =>
          p.positionOf(page) <= pos &&
          (page + 1 >= p.index.length || pos < p.positionOf(page + 1));
      expect(contains(n), isTrue, reason: 'página $n');
      expect(p.pageOf(pos), n);
      expect(_showsPos(await p.page(n), pos), isTrue);
      await _finish(p, target: pos);
      expect(p.index.length, greaterThan(18));
      final m = p.pageOf(pos)!;
      expect(contains(m), isTrue);
      // De volta a 16: os capítulos já vistos vêm do cache.
      final calls = measurer.layoutCalls;
      final back = await p.reconfigureNow(provider: _provider(b16), keep: pos);
      expect(back, 10);
      await _finish(p, target: pos);
      expect(measurer.layoutCalls, calls, reason: 'nada remedido');
      expect(p.index.length, 18);
      // Só a janela é refeita: capítulos 3 (páginas 9–11) e 4 (página 12).
      p.memory.focus(10);
      for (var i = 9; i <= 12; i++) {
        await p.page(i);
      }
      final windowCalls = measurer.layoutCalls - calls;
      expect(windowCalls, greaterThan(0));
      expect(windowCalls, lessThanOrEqualTo(2 * 7));
    });

    test('tema (só cores) não refaz a paginação: índice idêntico e só os '
        'parágrafos da janela medidos', () async {
      // Capítulos de uma página: a janela são 4 capítulos inteiros.
      final plain = [for (var i = 0; i < 12; i++) _paras(2, 10, css: css16)];
      final colored = [for (var i = 0; i < 12; i++) _paras(2, 10, css: red)];
      final measurer = FakeTextMeasurer();
      final p = _paginator(plain, measurer: measurer);
      await _finish(p);
      final before = [for (var i = 0; i < p.index.length; i++) p.positionOf(i)];
      final calls = measurer.layoutCalls;
      final n = await p.reconfigureNow(
        provider: _provider(colored),
        keep: p.positionOf(6),
      );
      expect(n, 6);
      await _finish(p, target: p.positionOf(6));
      expect(measurer.layoutCalls, calls);
      expect([
        for (var i = 0; i < p.index.length; i++) p.positionOf(i),
      ], before);
      p.memory.focus(6);
      var windowParagraphs = 0;
      for (var i = 5; i <= 8; i++) {
        windowParagraphs += (await p.page(i)).paragraphs.length;
      }
      expect(measurer.layoutCalls - calls, greaterThan(0));
      expect(measurer.layoutCalls - calls, lessThanOrEqualTo(windowParagraphs));
    });

    test('Revisão 4: keep num nó que não existe no capítulo restilizado → '
        'início do capítulo, sem exceção', () async {
      final big = [_lines(100), _lines(100)];
      // Estilo diferente (outro layoutStyleHash): restilo de verdade.
      final small = [
        _lines(100),
        chapter('<p>curto</p>', css: 'body{margin:0} p{font-size:20px}'),
      ];
      final p = _paginator(big);
      await _finish(p);
      final n = await p.reconfigureNow(
        provider: _provider(small),
        keep: const DocumentPosition(1, 1 << 20, 3),
      );
      await _finish(p, target: const DocumentPosition(1, 0, 0));
      expect(p.index.spineOf(n), 1);
      expect(n, p.index.firstPageOfChapter(1));
      expect(p.index.pageCountOf(1), 1);
    });

    test('provedor novo: capítulos antes de keep pedidos uma vez e '
        'indisponível reportado uma vez', () async {
      final calls = <int>[];
      final sink = CollectingDiagnosticSink();
      final base = [_lines(40), _lines(40), _lines(40), _lines(40)];
      Future<ChapterInput> Function(int) provider(String css) => (s) async {
        calls.add(s);
        if (s == 1) throw ResourceNotFoundException('capítulo 1');
        return _input(chapter('<p>${wordsForLines(40)}</p>', css: css));
      };
      final p = BookPaginator(
        chapterCount: base.length,
        provider: provider('body{margin:0} p{margin:0}'),
        measurer: FakeTextMeasurer(),
        config: _single,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
        sink: sink,
      );
      await _finish(p);
      const keep = DocumentPosition(3, 0, 0);
      for (final size in ['20px', '24px']) {
        calls.clear();
        await p.reconfigureNow(
          provider: provider('body{margin:0} p{margin:0;font-size:$size}'),
          keep: keep,
        );
        await _finish(p, target: keep);
        for (var c = 0; c < base.length; c++) {
          expect(calls.where((x) => x == c), hasLength(1), reason: 'cap $c');
        }
      }
      // Uma vez por provedor (N3: provedor novo zera os já reportados).
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutChapterUnavailable,
        ),
        hasLength(3),
      );
    });

    test('N1: diagnóstico novo de outra configuração sai; repetido '
        'idêntico não', () async {
      final sink = CollectingDiagnosticSink();
      final c = chapter(
        '<div style="break-inside:avoid">${wordsForLines(40)}</div>',
      );
      final p = _paginator(
        [c],
        config: const LayoutConfig(viewportWidth: 448, viewportHeight: 4000),
        sink: sink,
      );
      await _finish(p);
      int oversized() => sink.diagnostics
          .where((d) => d.code == DiagnosticCodes.layoutOversizedContent)
          .length;
      expect(oversized(), 0);
      const keep = DocumentPosition(0, 0, 0);
      await p.reconfigureNow(config: _single, keep: keep);
      await _finish(p, target: keep);
      expect(oversized(), 1);
      // Revisão final (T13 R2-1): ida e volta por configurações fora do
      // cache (4 por capítulo), cada uma medida de novo, e de volta a
      // 448×624 também refeita (saiu do cache): o mesmo diagnóstico
      // (mesma mensagem e local) não se repete.
      for (final h in <double>[625, 626, 627, 628, 624, 625]) {
        await p.reconfigureNow(
          config: LayoutConfig(viewportWidth: 448, viewportHeight: h),
          keep: keep,
        );
        await _finish(p, target: keep);
        expect(oversized(), 1, reason: 'altura $h');
      }
      // E do cache (448×625 e 448×624 estão lá): nada novo.
      await p.reconfigureNow(config: _single, keep: keep);
      await _finish(p, target: keep);
      expect(oversized(), 1);
    });

    test('N2: capítulo com erro interno refeito depois de repaginar continua '
        'com hadInternalError', () async {
      final good = chapter('<p>primeiro parágrafo</p><p>segundo</p>');
      final s = good.styled;
      final broken = StyledDocument(
        styles: s.styles,
        elementStyles: Int32List(2), // curto demais: índice fora
        pseudoElements: Int32List(0),
        pseudoKinds: Uint8List(0),
        pseudoStyles: Int32List(0),
        generatedTexts: const [],
        fontFaces: const [],
        pageMargins: null,
      );
      final sink = CollectingDiagnosticSink();
      final p = BookPaginator(
        chapterCount: 2,
        provider: (i) async => i == 1
            ? ChapterInput(document: good.document, styled: broken)
            : _input(_lines(10)),
        measurer: FakeTextMeasurer(),
        config: _single,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
        sink: sink,
      );
      await _finish(p);
      expect(p.hadInternalError(1), isTrue);
      const keep = DocumentPosition(1, 0, 0);
      await p.reconfigureNow(
        config: const LayoutConfig(viewportWidth: 300, viewportHeight: 500),
        keep: keep,
      );
      await _finish(p, target: keep);
      expect(p.hadInternalError(1), isTrue);
      expect(p.index.pageCountOf(1), greaterThan(0));
    });

    // Revisão final (T13 R2-3): o ramo quieto (refazer sem diagnóstico).
    test('N2, ramo quieto: erro interno só no refazer marca '
        'hadInternalError sem diagnóstico novo', () async {
      final good = chapter('<p>primeiro parágrafo</p><p>segundo</p>');
      final s = good.styled;
      final broken = StyledDocument(
        styles: s.styles,
        elementStyles: Int32List(2), // curto demais: índice fora
        pseudoElements: Int32List(0),
        pseudoKinds: Uint8List(0),
        pseudoStyles: Int32List(0),
        generatedTexts: const [],
        fontFaces: const [],
        pageMargins: null,
      );
      const bad = 4;
      var asked = 0;
      final sink = CollectingDiagnosticSink();
      final p = BookPaginator(
        chapterCount: 6,
        // O capítulo 4 sai bom na primeira vez e quebrado ao ser pedido de
        // novo (para refazer uma página descarregada).
        provider: (i) async => i == bad && ++asked > 1
            ? ChapterInput(document: good.document, styled: broken)
            : (i == bad ? _input(good) : _input(_lines(60))),
        measurer: FakeTextMeasurer(),
        config: _single,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
        sink: sink,
      );
      await _finish(p);
      expect(p.hadInternalError(bad), isFalse);
      expect(asked, 1);
      final reported = sink.diagnostics.length;
      final n = p.index.firstPageOfChapter(bad);
      p.memory.focus(n);
      await p.page(n);
      expect(asked, 2, reason: 'o capítulo foi pedido de novo');
      expect(p.hadInternalError(bad), isTrue);
      expect(sink.diagnostics.length, reported);
    });

    test('mudar só a configuração não pede os capítulos do cache', () async {
      final book = [_lines(100), _lines(100), _lines(100)];
      final calls = <int>[];
      final measurer = FakeTextMeasurer();
      final p = BookPaginator(
        chapterCount: 3,
        provider: (s) async {
          calls.add(s);
          return _input(book[s]);
        },
        measurer: measurer,
        config: _single,
        resources: (_) async => null,
        imageSizes: _fixedSizes,
      );
      await _finish(p);
      final pos = p.positionOf(6);
      await p.reconfigureNow(config: _scroll, keep: pos);
      await _finish(p, target: pos);
      calls.clear();
      final layouts = measurer.layoutCalls;
      final n = await p.reconfigureNow(config: _single, keep: pos);
      expect(n, 6);
      expect(p.complete, isTrue);
      expect(calls, isEmpty);
      expect(measurer.layoutCalls, layouts);
    });

    test('a posição se mantém entre os três modos e entre tamanhos', () async {
      final book = [
        ..._hmBook('typography'),
        ..._hmBook('tables'),
        chapter(
          '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
          '${List.filled(240, 'aaaa').join(' ')}</div>'
          '<p>${wordsForLines(60)}</p>',
        ),
      ];
      const small = LayoutConfig(viewportWidth: 260, viewportHeight: 320);
      const configs = [_single, _spread, _scroll, small, _single];
      final p = _paginator(book, config: configs.first);
      await _finish(p);
      for (var k = 1; k < configs.length; k++) {
        final pages = await _allPages(p);
        final positions = [
          for (var i = 0; i < pages.length; i++)
            if (pages[i].positions.any((s) => _shown(s, pages[i])))
              p.positionOf(i),
        ];
        for (final pos in positions) {
          final n = await p.reconfigureNow(config: configs[k], keep: pos);
          await _finish(p, target: pos);
          final m = p.pageOf(pos)!;
          final page = await p.page(m);
          expect(
            _showsPos(page, pos),
            isTrue,
            reason: '${configs[k - 1].mode} → ${configs[k].mode}: $pos',
          );
          expect(n, lessThanOrEqualTo(m));
          // Volta para a configuração de partida para a próxima posição.
          await p.reconfigureNow(config: configs[k - 1], keep: pos);
        }
        await p.reconfigureNow(config: configs[k], keep: positions.first);
        await _finish(p);
      }
    });
  });

  test('conservação: listas, bordas, imagens, tabelas e floats cruzando '
      'as bordas das faixas', () async {
    final rows = List.generate(
      30,
      (i) => '<tr><td>célula $i</td><td>${wordsForLines(1)}</td></tr>',
    ).join();
    final items = List.generate(40, (i) => '<li>item $i aaaa</li>').join();
    final c = chapter(
      '<p>${wordsForLines(12)}</p>'
      '<div style="border:3px solid #000;background:#eee;padding:4px">'
      '${wordsForLines(30)}</div><ul>$items</ul>'
      '<p><img src="a.png" alt="a"/></p><table>$rows</table>'
      '<div style="float:right;width:80px">${wordsForLines(20)}</div>'
      '<p>${wordsForLines(40)}</p>',
    );
    for (final config in const [
      _scroll,
      LayoutConfig(
        viewportWidth: 260,
        viewportHeight: 320,
        mode: ReadingMode.scroll,
      ),
      LayoutConfig(viewportWidth: 260, viewportHeight: 320),
    ]) {
      final sink = CollectingDiagnosticSink();
      final p = _paginator([c], config: config, sink: sink);
      await _finish(p);
      final pages = await _allPages(p);
      expect(pages.length, greaterThan(3));
      expectConserved(
        checkConservation(
          tree: c.document.tree,
          styled: c.styled,
          pages: pages,
          diagnostics: sink.diagnostics,
          documentPath: c.document.path,
          paragraphText: _frozenText,
          viewportWidth: config.pageWidth,
          viewportHeight: config.pageHeight,
        ),
        context: '${config.mode.name} ${config.pageWidth}',
      );
    }
  });

  group('conservação nos livros hm/* nos três modos', () {
    for (final name in _hmBooks) {
      test('hm/$name', () async {
        final book = _hmBook(name);
        final failures = <String>[];
        for (final config in const [
          _single,
          _spread,
          _scroll,
          // Tela pequena: várias páginas e faixas por capítulo.
          LayoutConfig(viewportWidth: 260, viewportHeight: 320),
          LayoutConfig(
            viewportWidth: 520,
            viewportHeight: 320,
            mode: ReadingMode.spread,
          ),
          LayoutConfig(
            viewportWidth: 260,
            viewportHeight: 320,
            mode: ReadingMode.scroll,
          ),
        ]) {
          for (var c = 0; c < book.length; c++) {
            // Um paginador por capítulo: os diagnósticos são só dele.
            final sink = CollectingDiagnosticSink();
            final p = _paginator([book[c]], config: config, sink: sink);
            await _finish(p);
            final pages = await _allPages(p);
            final report = checkConservation(
              tree: book[c].document.tree,
              styled: book[c].styled,
              pages: pages,
              diagnostics: sink.diagnostics,
              documentPath: book[c].document.path,
              paragraphText: _frozenText,
              viewportWidth: config.pageWidth,
              viewportHeight: config.pageHeight,
            );
            final known = _known[book[c].document.path] ?? const {};
            final fresh = report.violations
                .where((v) => !known.contains((v.kind, v.node)))
                .toList();
            if (fresh.isNotEmpty) {
              failures.add(
                '${book[c].document.path} @ ${config.mode.name} '
                '${config.pageWidth}×${config.pageHeight}: '
                '${fresh.join('; ')}',
              );
            }
          }
        }
        expect(failures, isEmpty, reason: failures.join('\n'));
      });
    }
  });
}

/// A página [n], com a janela focada nela.
Future<PageContent> _focusPage(BookPaginator p, int n) {
  p.memory.focus(n);
  return p.page(n);
}

/// Todas as páginas do livro, em ordem, congeladas enquanto estão vivas
/// (a janela descarta os parágrafos das que ficam para trás): cada
/// parágrafo vira uma cópia da geometria e do texto, a mesma cópia para o
/// mesmo parágrafo.
Future<List<PageContent>> _allPages(BookPaginator p) async {
  final frozen = Map<MeasuredParagraph, _Frozen>.identity();
  return [
    for (var i = 0; i < p.index.length; i++)
      _freeze(await _focusPage(p, i), frozen),
  ];
}

PageContent _freeze(PageContent page, Map<MeasuredParagraph, _Frozen> f) =>
    PageContent(
      paragraphs: [for (final m in page.paragraphs) f[m] ??= _Frozen(m)],
      items: page.items,
      positions: page.positions,
      clip: page.clip,
      styleEpoch: page.styleEpoch,
      start: page.start,
    );

/// Texto dos parágrafos congelados (para o verificador).
String? _frozenText(MeasuredParagraph p) =>
    p is _Frozen ? p.text : fakeParagraphText(p);

/// Cópia da geometria (e do texto, no medidor falso) de um parágrafo.
final class _Frozen implements MeasuredParagraph {
  _Frozen(MeasuredParagraph m)
    : width = m.width,
      height = m.height,
      lineCount = m.lineCount,
      _lines = [for (var i = 0; i < m.lineCount; i++) m.lineAt(i)],
      placeholderBoxes = List.of(m.placeholderBoxes),
      minIntrinsicWidth = m.minIntrinsicWidth,
      maxIntrinsicWidth = m.maxIntrinsicWidth,
      spec = m.spec,
      text = fakeParagraphText(m);

  final List<LineInfo> _lines;
  final String? text;

  @override
  final ParagraphSpec spec;

  // Só a geometria foi copiada: as consultas da pintura não valem aqui.
  @override
  int offsetAt(double x, double y) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  List<LayoutRect> boxesFor(int start, int end) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      throw UnsupportedError('parágrafo congelado');

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  final double width;
  @override
  final double height;
  @override
  final int lineCount;
  @override
  final List<LayoutRect> placeholderBoxes;
  @override
  final double minIntrinsicWidth;
  @override
  final double maxIntrinsicWidth;

  @override
  LineInfo lineAt(int index) => _lines[index];

  @override
  int lineNumberAt(int offset) {
    for (var i = _lines.length - 1; i > 0; i--) {
      if (_lines[i].start <= offset) return i;
    }
    return 0;
  }

  @override
  void dispose() {}
}
