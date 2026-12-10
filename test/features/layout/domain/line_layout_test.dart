import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';

/// Medidor falso que guarda cada [ParagraphSpec] medido.
final class SpyMeasurer implements TextMeasurer {
  final FakeTextMeasurer inner = FakeTextMeasurer();
  final List<ParagraphSpec> specs = [];

  int get calls => inner.layoutCalls;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    specs.add(spec);
    return inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}

LineSlots fixedSlot(double width, {double left = 0}) =>
    (top, hint) => LineSlot(left, width);

ParagraphLayout lay(
  InlineParagraph p, {
  TextMeasurer? measurer,
  LineSlots? slots,
  int fromSourceOffset = 0,
  int maxLines = 1 << 30,
  int chunkChars = kDefaultChunkChars,
}) => layoutParagraph(
  p,
  measurer: measurer ?? FakeTextMeasurer(),
  slots: slots ?? fixedSlot(kTestContentWidth),
  fromSourceOffset: fromSourceOffset,
  maxLines: maxLines,
  chunkChars: chunkChars,
);

/// As linhas cobrem `[0, length)` sem buraco nem repetição.
void expectCoverage(ParagraphLayout l, int length) {
  expect(l.lines, isNotEmpty);
  expect(l.lines.first.sourceStart, 0);
  for (var i = 1; i < l.lines.length; i++) {
    expect(
      l.lines[i].sourceStart,
      l.lines[i - 1].sourceEnd,
      reason: 'linha $i',
    );
    expect(l.lines[i].sourceEnd, greaterThan(l.lines[i].sourceStart));
  }
  expect(l.lines.last.sourceEnd, length);
}

/// Spec de uma linha remontada com hífen (não a medição do próprio `-`): o
/// `-` é o último caractere fora a marca de direção que pode vir depois.
bool isRemount(ParagraphSpec s) {
  final at = insertedHyphenIndex(s.text);
  return at > 0 && s.text[at] == '-';
}

String textOf(InlineParagraph p, LaidLine line) =>
    p.spec.text.substring(line.sourceStart, line.sourceEnd);

void main() {
  group('linha hifenizada', () {
    test('cabe com hífen em justify → remontada com "-" e wordSpacing', () {
      final spy = SpyMeasurer();
      final p = paragraphOf(
        '<p style="text-align:justify">${'aaaa ' * 8}bbbbbb­cccccc '
        '${wordsForLines(1)}</p>',
      );
      final l = lay(p, measurer: spy);
      final line0 = l.lines[0];
      expect(line0.hyphenated, isTrue);
      expect(line0.remountedPiece, isNotNull);
      // F-17: a linha existe no pedaço base e no remontado.
      expect(line0.piece, 0);
      expect(line0.lineInPiece, 0);
      expect(l.pieces[line0.piece].lineAt(0).end, 47);
      final remount = spy.specs.singleWhere(isRemount);
      expect(remount.text, 'aaaa aaaa aaaa aaaa aaaa aaaa aaaa aaaa bbbbbb-');
      expect(remount.runs.map((r) => r.style.wordSpacing).toSet(), {3.0});
      expect(remount.direction, TextDirectionSpec.ltr);
      // 376 natural + 8 espaços × 3,0 = 400: justificada à borda.
      final rl = l.pieces[line0.remountedPiece!].lineAt(0);
      expect(rl.width, 376 + 8 * 3.0);
      expect(line0.width, 400);
      expect(line0.left, 0);
      expect(line0.sourceStart, 0);
      expect(line0.sourceEnd, 47);
      expect(textOf(p, l.lines[1]), startsWith('cccccc'));
      expect(l.lines.skip(1).every((x) => !x.hyphenated), isTrue);
      expectCoverage(l, p.spec.text.length);
    });

    test('sem justify → remontada sem wordSpacing', () {
      final spy = SpyMeasurer();
      final p = paragraphOf('<p>${'aaaa ' * 8}bbbbbb­cccccc</p>');
      final l = lay(p, measurer: spy);
      expect(l.lines[0].hyphenated, isTrue);
      final remount = spy.specs.singleWhere(isRemount);
      expect(remount.runs.map((r) => r.style.wordSpacing).toSet(), {0.0});
      expect(l.lines[0].width, 376);
    });

    test('não cabe com hífen (408 > 400) → refeita em 392', () {
      final spy = SpyMeasurer();
      final p = paragraphOf('<p>${'aaaa ' * 9}bbbbb­cccccc</p>');
      final l = lay(p, measurer: spy);
      expect(l.lines[0].hyphenated, isFalse);
      expect(l.lines[0].sourceEnd, 45);
      expect(textOf(p, l.lines[0]).trimRight(), ('aaaa ' * 9).trimRight());
      expect(l.lines[1].sourceStart, 45);
      expect(textOf(p, l.lines[1]), startsWith('bbbbb'));
      expect(l.lines[0].width, 9 * 4 * 8 + 8 * 8);
      expect(spy.specs.any(isRemount), isFalse);
      expectCoverage(l, p.spec.text.length);
    });

    test('refeita em justify → justificada à borda por wordSpacing', () {
      final spy = SpyMeasurer();
      final p = paragraphOf(
        '<p style="text-align:justify">${'aaaa ' * 9}bbbbb­cccccc '
        '${wordsForLines(1)}</p>',
      );
      final l = lay(p, measurer: spy);
      final line0 = l.lines[0];
      expect(line0.hyphenated, isFalse);
      expect(line0.sourceEnd, 45);
      expect(line0.remountedPiece, isNotNull);
      expect(line0.width, closeTo(400, 1e-6));
      expectCoverage(l, p.spec.text.length);
    });

    test('linha sem U+00AD no fim não é remontada', () {
      final l = lay(paragraphOf('<p>${wordsForLines(5)}</p>'));
      expect(l.pieces, hasLength(1));
      expect(l.lines, hasLength(5));
      expect(l.lines.every((x) => !x.hyphenated), isTrue);
      expect(l.lines.every((x) => x.remountedPiece == null), isTrue);
      expect(l.height, closeTo(5 * 19.2, 1e-6));
    });

    test('rtl: um emoji (par substituto) depois do U+00AD não conta como '
        'forte; o árabe que segue tem a direção da base, então sem marca', () {
      final spy = SpyMeasurer();
      final p = paragraphOf(
        '<p style="direction:rtl">${'aaaa ' * 8}'
        'bbbbbb\u00AD\u{1F600}دهو ${wordsForLines(1)}</p>',
      );
      final l = lay(p, measurer: spy);
      expect(l.lines[0].hyphenated, isTrue);
      final remount = spy.specs.singleWhere(isRemount);
      expect(remount.text, endsWith('bbbbbb-'));
    });

    test('rtl: a linha remontada mantém direction rtl', () {
      final spy = SpyMeasurer();
      final p = paragraphOf(
        '<p style="direction:rtl;text-align:justify">${'aaaa ' * 8}'
        'bbbbbb­cccccc ${wordsForLines(1)}</p>',
      );
      final l = lay(p, measurer: spy);
      expect(l.lines[0].hyphenated, isTrue);
      final remount = spy.specs.singleWhere(isRemount);
      expect(remount.direction, TextDirectionSpec.rtl);
      // A palavra continua latina ("cccccc"): o LRM depois do `-` o mantém
      // colado a "bbbbbb", como no parágrafo inteiro (UAX #9, N1).
      expect(remount.text, endsWith('bbbbbb-\u200E'));
      expect(l.lines[0].left, closeTo(0, 1e-6));
    });
  });

  group('parágrafo partido (mecanismo 1)', () {
    test('slots estreitos ao lado de um float, depois largura cheia', () {
      final p = paragraphOf('<p>${wordsForLines(10)}</p>');
      final spy = SpyMeasurer();
      final l = lay(
        p,
        measurer: spy,
        slots: (top, hint) =>
            top < 100 ? const LineSlot(100, 300) : const LineSlot(0, 400),
      );
      for (var i = 0; i < 6; i++) {
        expect(l.lines[i].left, 100, reason: 'linha $i');
        expect(
          l.lines[i].sourceEnd - l.lines[i].sourceStart,
          lessThanOrEqualTo(37),
        );
      }
      for (var i = 6; i < l.lines.length - 1; i++) {
        expect(l.lines[i].left, 0);
        expect(l.lines[i].sourceEnd - l.lines[i].sourceStart, 50);
      }
      expect(l.lines[6].top, closeTo(6 * 19.2, 1e-6));
      // Novo pedaço na fronteira do float.
      expect(l.lines[6].piece, greaterThan(l.lines[5].piece));
      expect(l.lines[6].lineInPiece, 0);
      // O segundo pedaço declara a direção explicitamente.
      expect(spy.specs[1].direction, TextDirectionSpec.ltr);
      expectCoverage(l, p.spec.text.length);
    });

    test('maxLines e retomada por fromSourceOffset', () {
      final p = paragraphOf('<p>${wordsForLines(5)}</p>');
      final a = lay(p, maxLines: 2);
      expect(a.lines, hasLength(2));
      final b = lay(p, fromSourceOffset: a.lines.last.sourceEnd);
      expect(b.lines, hasLength(3));
      expect(b.lines.first.sourceStart, 100);
      expect(b.lines.first.top, 0);
      expect(b.lines.last.sourceEnd, p.spec.text.length);
    });

    test('dispose libera todos os pedaços', () {
      final l = lay(paragraphOf('<p>${wordsForLines(3)}</p>'));
      l.dispose();
      l.dispose();
    });

    test('text-indent negativo: 1ª linha mais larga e deslocada', () {
      final p = paragraphOf(
        '<p style="text-indent:-40px">${wordsForLines(3)}</p>',
      );
      final l = lay(p);
      expect(l.lines[0].left, -40);
      // U+FFFC do recuo + 11 palavras: 432 ≤ 400 + 40.
      expect(l.lines[0].sourceEnd, 56);
      expect(l.lines[1].left, 0);
      expectCoverage(l, p.spec.text.length);
    });
  });

  group('parágrafos gigantes em pedaços', () {
    test('50.000 caracteres com chunkChars 2000', () {
      final p = paragraphOf('<p>${wordsForLines(1000)}</p>');
      expect(p.spec.text.length, greaterThan(49000));
      final spy = SpyMeasurer();
      final l = lay(p, measurer: spy, chunkChars: 2000);
      for (final s in spy.specs) {
        expect(s.text.length, lessThanOrEqualTo(2100));
      }
      expectCoverage(l, p.spec.text.length);
      final whole = lay(p, chunkChars: 1 << 30);
      final head = l.lines.where((x) => x.sourceEnd <= 1900).toList();
      expect(head, isNotEmpty);
      for (var i = 0; i < head.length; i++) {
        expect(head[i].sourceStart, whole.lines[i].sourceStart);
        expect(head[i].sourceEnd, whole.lines[i].sourceEnd);
        expect(head[i].top, closeTo(whole.lines[i].top, 1e-6));
      }
      expect(l.lines, hasLength(whole.lines.length));
      expect(l.height, closeTo(whole.height, 1e-3));
    });
  });

  group('conteúdo sem ponto de quebra (Revisão 1)', () {
    test("'x' × 300 sem espaço → 6 linhas de 50", () {
      final p = paragraphOf('<p>${'x' * 300}</p>');
      final l = lay(p);
      expect(l.lines, hasLength(6));
      for (final line in l.lines) {
        expect(line.sourceEnd - line.sourceStart, 50);
      }
    });

    test('URL de 300 caracteres em nowrap → 1 linha de 2400', () {
      final url = 'https://exemplo.com/${'x' * 280}';
      expect(url.length, 300);
      final p = paragraphOf('<p style="white-space:nowrap">$url</p>');
      expect(p.noWrap, isTrue);
      final l = lay(p);
      expect(l.lines, hasLength(1));
      expect(l.lines.single.width, 2400);
      expect(l.lines.single.sourceEnd, 300);
    });

    test('slot menor que um caractere → 1 caractere por linha', () {
      final p = paragraphOf('<p>${'x' * 20}</p>');
      final l = lay(p, slots: fixedSlot(4));
      expect(l.lines, hasLength(20));
      for (final line in l.lines) {
        expect(line.sourceEnd - line.sourceStart, 1);
      }
    });

    test('chamadas de 1 linha sempre avançam (URL, pre, slot mínimo)', () {
      final cases = [
        (paragraphOf('<p>${'x' * 120}</p>'), fixedSlot(4)),
        (paragraphOf('<p>https://exemplo.com/${'y' * 200}</p>'), null),
        (paragraphOf('<pre>${'z' * 500}\n${'w' * 30}</pre>'), null),
        (paragraphOf('<p style="white-space:nowrap">${'q' * 9000}</p>'), null),
      ];
      for (final (p, slots) in cases) {
        var from = 0;
        var calls = 0;
        while (from < p.spec.text.length) {
          final l = lay(p, slots: slots, fromSourceOffset: from, maxLines: 1);
          expect(l.lines, hasLength(1));
          expect(l.lines.single.sourceEnd, greaterThan(from));
          from = l.lines.single.sourceEnd;
          l.dispose();
          expect(++calls, lessThan(1000));
        }
      }
    });

    test('slot de largura negativa ou NaN não trava', () {
      final p = paragraphOf('<p>ab cd</p>');
      expect(lay(p, slots: fixedSlot(-50)).lines.last.sourceEnd, 5);
      expect(lay(p, slots: fixedSlot(double.nan)).lines.last.sourceEnd, 5);
    });
  });

  group('::first-line', () {
    test('letter-spacing:8px → linha 0 com 25 caracteres; resto sem '
        'estilo; 2 medições', () {
      final p = paragraphOf(
        '<p>${wordsForLines(2)}</p>',
        css: 'body{margin:0} p{margin:0} p::first-line{letter-spacing:8px}',
      );
      expect(p.firstLineStyle?.letterSpacing, 8);
      final spy = SpyMeasurer();
      final l = lay(p, measurer: spy);
      expect(l.lines[0].sourceEnd, 25);
      expect(l.lines[0].width, closeTo(24 * 16, 1e-6));
      expect(l.lines[1].sourceStart, 25);
      expect(l.lines[1].sourceEnd, 75);
      expect(l.lines, hasLength(3));
      expect(spy.calls, 2);
      expect(
        spy.specs[1].runs.every((r) => r.style.letterSpacing == 0),
        isTrue,
      );
      expectCoverage(l, p.spec.text.length);
    });
  });

  group('specFrom', () {
    test('recorta texto, trechos e placeholders do intervalo', () {
      final p = paragraphOf(
        '<p style="text-indent:2em;direction:rtl">ab <em>cd</em> ef</p>',
      );
      expect(p.spec.placeholders, hasLength(1));
      final whole = specFrom(p, 0);
      expect(whole.text, p.spec.text);
      expect(whole.placeholders, hasLength(1));
      final tail = specFrom(p, 4, sourceEnd: 6, suffix: '-', wordSpacing: 2);
      expect(tail.text, 'cd-');
      expect(tail.placeholders, isEmpty);
      expect(tail.direction, TextDirectionSpec.rtl);
      expect(tail.runs.first.start, 0);
      expect(tail.runs.last.end, 3);
      expect(tail.runs.first.style.italic, isTrue);
      // O sufixo usa o estilo do caractere em sourceEnd (o espaço, fora do em).
      expect(tail.runs.last.style.italic, isFalse);
      expect(tail.runs.every((r) => r.style.wordSpacing == 2), isTrue);
    });
  });

  group('fix round 1', () {
    test('I1: hífen da linha 0 medido com o estilo do ::first-line', () {
      final spy = SpyMeasurer();
      final p = paragraphOf(
        '<p style="text-align:justify">${'aaaa ' * 4}bbb­cccc '
        '${wordsForLines(1)}</p>',
        css: 'body{margin:0} p{margin:0} p::first-line{letter-spacing:8px}',
      );
      final l = lay(p, measurer: spy);
      final line0 = l.lines[0];
      expect(line0.hyphenated, isTrue);
      expect(line0.sourceEnd, 24);
      // 23 × 16 + hífen 16 = 384; 4 espaços × 4,0 → 400, sem passar.
      expect(line0.width, lessThanOrEqualTo(400 + 1e-6));
      expect(line0.width, closeTo(400, 1e-6));
      final remount = spy.specs.singleWhere(isRemount);
      expect(remount.runs.last.style.letterSpacing, 8);
      expect(remount.runs.first.style.wordSpacing, closeTo(4, 1e-9));
    });

    for (final size in [5000, 50000]) {
      test('I2: linhas refeitas em sequência medem ≤ 2× o texto ($size)', () {
        final unit = '${'aaaa ' * 9}bbbbb­cccccc ';
        final body = (unit * (size ~/ unit.length + 1)).substring(0, size);
        final p = paragraphOf('<p>$body</p>');
        final spy = SpyMeasurer();
        final l = lay(p, measurer: spy);
        final measured = spy.specs.fold<int>(0, (a, s) => a + s.text.length);
        expect(measured, lessThanOrEqualTo(2 * p.spec.text.length));
        expectCoverage(l, p.spec.text.length);
        expect(l.lines.where((x) => x.hyphenated), isNotEmpty);
        // Referência sem janela: uma chamada por linha, cada uma medindo o
        // restante inteiro (até o limite de pedaço).
        var from = 0;
        var k = 0;
        while (from < p.spec.text.length) {
          final one = lay(p, fromSourceOffset: from, maxLines: 1);
          final a = one.lines.single;
          final b = l.lines[k++];
          expect(
            (b.sourceStart, b.sourceEnd, b.hyphenated, b.width),
            (a.sourceStart, a.sourceEnd, a.hyphenated, a.width),
            reason: 'linha ${k - 1}',
          );
          from = a.sourceEnd;
          one.dispose();
        }
        expect(k, l.lines.length);
      });
    }

    test('slot NaN/infinito/≤ 0 saneado; slot 0 sem linha só de "-"', () {
      final p = paragraphOf('<p>ab­cd ef­gh</p>');
      for (final w in [0.0, -3.0, double.nan, double.negativeInfinity]) {
        final spy = SpyMeasurer();
        final l = lay(p, measurer: spy, slots: fixedSlot(w));
        expectCoverage(l, p.spec.text.length);
        for (final line in l.lines) {
          final t = textOf(p, line).replaceAll('­', '').trim();
          expect(t, isNotEmpty, reason: '$w: $line');
        }
        expect(spy.specs.where(isRemount), isEmpty, reason: '$w');
      }
      final inf = lay(p, slots: fixedSlot(double.infinity));
      expect(inf.lines, hasLength(1));
      expect(inf.lines.single.left, 0);
      final nanLeft = lay(p, slots: (t, h) => const LineSlot(double.nan, 400));
      expect(nanLeft.lines.single.left, 0);
    });

    test('float com slot NaN não fica quadrático', () {
      final p = paragraphOf('<p>${wordsForLines(40)}</p>');
      final spy = SpyMeasurer();
      lay(
        p,
        measurer: spy,
        slots: (t, h) => LineSlot(0, t < 200 ? double.nan : 400),
      );
      final measured = spy.specs.fold<int>(0, (a, s) => a + s.text.length);
      expect(measured, lessThanOrEqualTo(3 * p.spec.text.length));
    });

    test('medidor ou slots que lançam: tudo descartado', () {
      final p = paragraphOf(
        '<p style="text-align:justify">${'aaaa ' * 8}bbbbbb­cccccc '
        '${'aaaa ' * 9}bbbbb­cccccc ${wordsForLines(4)}</p>',
      );
      LineSlots floatSlots() =>
          (t, h) => t < 60 ? const LineSlot(50, 350) : const LineSlot(0, 400);
      for (var k = 1; k < 40; k++) {
        final m = TrackingMeasurer(throwAt: k);
        try {
          lay(p, measurer: m, slots: floatSlots()).dispose();
        } on StateError catch (_) {}
        expect(m.disposed, m.created, reason: 'medidor lança na chamada $k');
      }
      for (var k = 1; k < 40; k++) {
        final m = TrackingMeasurer();
        var calls = 0;
        final inner = floatSlots();
        LineSlot slots(double t, double h) {
          if (++calls == k) throw StateError('slots');
          return inner(t, h);
        }

        try {
          lay(p, measurer: m, slots: slots).dispose();
        } on StateError catch (_) {}
        expect(m.disposed, m.created, reason: 'slots lança na chamada $k');
      }
    });
  });
}

/// Medidor que conta parágrafos vivos e pode lançar na chamada [throwAt].
final class TrackingMeasurer implements TextMeasurer {
  TrackingMeasurer({this.throwAt = -1});

  final int throwAt;
  final FakeTextMeasurer inner = FakeTextMeasurer();
  int calls = 0;
  int created = 0;
  int disposed = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    if (++calls == throwAt) throw StateError('medidor');
    created++;
    return _Tracked(this, inner.layout(spec, width));
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      throw UnimplementedError();
}

final class _Tracked implements MeasuredParagraph {
  _Tracked(this.owner, this.inner);

  final TrackingMeasurer owner;
  final MeasuredParagraph inner;

  @override
  ParagraphSpec get spec => inner.spec;
  @override
  int offsetAt(double x, double y) => inner.offsetAt(x, y);
  @override
  List<LayoutRect> boxesFor(int start, int end) => inner.boxesFor(start, end);
  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);
  @override
  double get width => inner.width;
  @override
  double get height => inner.height;
  @override
  int get lineCount => inner.lineCount;
  @override
  LineInfo lineAt(int index) => inner.lineAt(index);
  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes => inner.paintedPlaceholderBoxes;
  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth;
  @override
  void dispose() {
    owner.disposed++;
    inner.dispose();
  }
}
