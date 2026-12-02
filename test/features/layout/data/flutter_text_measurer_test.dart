import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart'
    show StableHasher;

import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const String kPt =
    'Era um dia extraordinariamente de sol, um extraordinariamente bonito '
    'momento. A responsabilidade internacional das telecomunicações exige '
    'uma interpretação constitucionalmente cuidadosa dos procedimentos '
    'administrativos, sobretudo quando as circunstâncias são '
    'extraordinariamente desfavoráveis.';
const String kArabicMix = 'Ontem ele disse مرحبا بالعالم e saiu ontem.';
const String kCjkText = '吾輩は猫である名前はまだ無い日本語の文字と漢字東京都大学生';

FlutterMeasuredParagraph measure(ParagraphSpec spec, double width) =>
    FlutterTextMeasurer().layout(spec, width) as FlutterMeasuredParagraph;

/// Linhas de [m] em ordem.
List<LineInfo> linesOf(MeasuredParagraph m) => [
  for (var i = 0; i < m.lineCount; i++) m.lineAt(i),
];

void expectContiguous(MeasuredParagraph m, int length) {
  var cover = 0;
  var sum = 0.0;
  LineInfo? prev;
  for (var i = 0; i < m.lineCount; i++) {
    final l = m.lineAt(i);
    expect(l.start, cover, reason: 'início da linha $i');
    expect(l.end, greaterThanOrEqualTo(l.start));
    cover = l.end;
    sum += l.height;
    if (prev != null) {
      expect(
        (prev.top + prev.height - l.top).abs(),
        lessThan(0.001),
        reason: 'linha $i encosta na anterior',
      );
    }
    prev = l;
  }
  expect(cover, length);
  expect(m.lineAt(0).top, 0);
  expect(sum, closeTo(m.height, 0.01));
}

int fingerprint(MeasuredParagraph m) {
  final h = StableHasher()..addInt32(m.lineCount);
  for (final l in linesOf(m)) {
    h
      ..addInt32(l.start)
      ..addInt32(l.end)
      ..addDouble(l.top)
      ..addDouble(l.height)
      ..addDouble(l.baseline)
      ..addDouble(l.left)
      ..addDouble(l.width)
      ..addByte(l.hardBreak ? 1 : 0);
  }
  h
    ..addDouble(m.height)
    ..addDouble(m.minIntrinsicWidth)
    ..addDouble(m.maxIntrinsicWidth);
  return h.value;
}

void main() {
  setUpAll(loadRealFonts);

  group('linha hifenizada (Task 6 com o medidor real)', () {
    const slot = 202.93;

    test('hífen dentro da margem, justificadas à borda, sem tinta fora', () async {
      final p = paragraphOf(
        '<p lang="pt">$kPt</p>',
        css:
            'body{margin:0} p{margin:0; font-family: "Serif"; font-size: 18px; '
            'text-align: justify; hyphens: auto}',
        fonts: const FontContext(fallbackFamilies: [kArabic, kCjk]),
      );
      expect(p.spec.baseStyle.fontFamilies, kRealFamilies);
      expect(p.spec.text, contains('­'));
      final layout = layoutParagraph(
        p,
        measurer: FlutterTextMeasurer(),
        slots: (top, hint) => const LineSlot(0, slot),
      );
      addTearDown(layout.dispose);
      final remounted = [
        for (final l in layout.lines)
          if (l.remountedPiece != null) l,
      ];
      expect(remounted.where((l) => l.hyphenated), isNotEmpty);
      for (final l in remounted) {
        final piece =
            layout.pieces[l.remountedPiece!] as FlutterMeasuredParagraph;
        if (l.hyphenated) {
          final n = piece.spec.text.length;
          expect(piece.spec.text[n - 1], '-');
          final box = piece.paragraph.getBoxesForRange(n - 1, n).last;
          expect(
            l.left + box.right,
            lessThanOrEqualTo(slot + 0.01),
            reason: '$l',
          );
        }
        if (!identical(l, layout.lines.last)) {
          expect(l.left + l.width, closeTo(slot, 0.01), reason: '$l');
        }
      }

      // Pintura pela regra da Task 6 e conferência da tinta.
      const imageWidth = 260;
      final imageHeight = layout.height.ceil() + 8;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (final l in layout.lines) {
        final r = l.remountedPiece;
        if (r != null) {
          final piece = layout.pieces[r] as FlutterMeasuredParagraph;
          canvas.drawParagraph(
            piece.paragraph,
            ui.Offset(l.left, l.baseline - piece.lineAt(0).baseline),
          );
        } else {
          final piece = layout.pieces[l.piece] as FlutterMeasuredParagraph;
          final info = piece.lineAt(l.lineInPiece);
          canvas
            ..save()
            ..clipRect(
              ui.Rect.fromLTWH(0, l.top, imageWidth.toDouble(), l.height),
            )
            ..drawParagraph(
              piece.paragraph,
              ui.Offset(l.left - info.left, l.top - info.top),
            )
            ..restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(imageWidth, imageHeight);
      final data = (await image.toByteData())!;
      var rightmost = -1;
      for (var y = 0; y < imageHeight; y++) {
        for (var x = imageWidth - 1; x > rightmost; x--) {
          if (data.getUint8((y * imageWidth + x) * 4 + 3) != 0) {
            rightmost = x;
            break;
          }
        }
      }
      image.dispose();
      picture.dispose();
      expect(rightmost, lessThan(203));
      expect(rightmost, greaterThan(195), reason: 'há tinta perto da borda');
    });
  });

  group('corte entre páginas', () {
    test('2.000 palavras em 360 px: linhas contíguas cobrindo o texto', () {
      final text = pseudoWords(2000);
      final m = measure(realParagraph(text), 360);
      addTearDown(m.dispose);
      expect(m.lineCount, greaterThan(200));
      expectContiguous(m, text.length);
      for (var i = 0; i < m.lineCount; i++) {
        expect(m.lineNumberAt(m.lineAt(i).start), i);
      }
    });

    // Revisão final: contagem em vez de tempo; Rodada 2 (Minor 1): conta
    // todo acesso ao motor, não só a busca binária.
    test('lineAt: ≤ log2(texto) + 3 acessos ao motor por linha (busca '
        'binária, sem trabalho O(linhas) por linha)', () {
      final text = pseudoWords(2000, seed: 11);
      final m = measure(realParagraph(text), 360);
      addTearDown(m.dispose);
      final before = FlutterMeasuredParagraph.engineCalls;
      for (var i = 0; i < m.lineCount; i++) {
        m.lineAt(i);
      }
      final queries = FlutterMeasuredParagraph.engineCalls - before;
      final perLine = (math.log(text.length) / math.ln2).ceil() + 1;
      expect(queries, greaterThan(0));
      expect(queries, lessThanOrEqualTo(m.lineCount * (perLine + 2) + 4));
      // Em cache: a segunda volta não consulta o motor.
      for (var i = 0; i < m.lineCount; i++) {
        m.lineAt(i);
      }
      expect(FlutterMeasuredParagraph.engineCalls - before, queries);
    });
  });

  group('placeholders', () {
    test('40×60 na linha de base → caixa de 60 de altura', () {
      final m = measure(
        realParagraph(
          'ab ￼ cd',
          placeholders: const [
            PlaceholderSpec(
              width: 40,
              height: 60,
              baselineOffset: 60,
              kind: PlaceholderKind.image,
            ),
          ],
        ),
        360,
      );
      addTearDown(m.dispose);
      expect(m.placeholderBoxes, hasLength(1));
      expect(m.placeholderBoxes[0].height, closeTo(60, 0.5));
      expect(m.placeholderBoxes[0].width, closeTo(40, 0.5));
      // Normalização: a primeira linha começa em 0 (o motor dá −0,27).
      expect(m.lineAt(0).top, 0);
      expect(m.lineAt(0).height, closeTo(m.height, 0.01));
      expect(m.lineAt(0).baseline, closeTo(60, 0.5));
    });

    test('F-18: offsets iguais aos do medidor falso (U+FFFC = 1 unidade)', () {
      const text = 'ab￼ cd\n￼ef gh\nij ￼';
      const ph = PlaceholderSpec(
        width: 20,
        height: 10,
        baselineOffset: 8,
        kind: PlaceholderKind.image,
      );
      final spec = realParagraph(text, placeholders: const [ph, ph, ph]);
      final real = measure(spec, 1000);
      final fake = FakeTextMeasurer().layout(spec, 1000);
      addTearDown(real.dispose);
      expect(real.lineCount, fake.lineCount);
      for (var i = 0; i < real.lineCount; i++) {
        final r = real.lineAt(i);
        final f = fake.lineAt(i);
        expect((r.start, r.end, r.hardBreak), (f.start, f.end, f.hardBreak));
      }
      for (var k = 0; k <= text.length; k++) {
        expect(real.lineNumberAt(k), fake.lineNumberAt(k), reason: 'offset $k');
      }
      expect(real.placeholderBoxes, hasLength(3));
    });

    test('rtl: o real espelha o placeholder (o falso não)', () {
      final spec = realParagraph(
        '￼abc def',
        placeholders: const [
          PlaceholderSpec(
            width: 30,
            height: 20,
            baselineOffset: 16,
            kind: PlaceholderKind.image,
          ),
        ],
        direction: TextDirectionSpec.rtl,
      );
      final real = measure(spec, 300);
      addTearDown(real.dispose);
      final box = real.placeholderBoxes[0];
      // Primeiro em ordem lógica = mais à direita em rtl.
      expect(box.left + box.width, closeTo(300, 0.5));
      final fake = FakeTextMeasurer().layout(spec, 300);
      final line = fake.lineAt(0);
      // Diferença documentada: o falso não reordena dentro da linha.
      expect(fake.placeholderBoxes[0].left, line.left);
    });
  });

  test('determinismo: 3 textos × 3 larguras, 20 repetições', () {
    const widths = [300.0, 360.0, 412.5];
    final specs = [
      realParagraph(pseudoWords(150), style: realStyle(lineHeight: 1.4)),
      realParagraph(kArabicMix * 4),
      realParagraph(kCjkText * 3),
    ];
    int run() {
      final h = StableHasher();
      for (final spec in specs) {
        for (final w in widths) {
          final m = measure(spec, w);
          h.addInt32(fingerprint(m));
          m.dispose();
        }
      }
      return h.value;
    }

    final first = run();
    for (var i = 0; i < 19; i++) {
      expect(run(), first, reason: 'repetição ${i + 2}');
    }
  });

  test('bidi: ltr com trecho árabe e o mesmo texto em rtl', () {
    final ltr = measure(realParagraph(kArabicMix), 360);
    final rtl = measure(
      realParagraph(kArabicMix, direction: TextDirectionSpec.rtl),
      360,
    );
    addTearDown(ltr.dispose);
    addTearDown(rtl.dispose);
    expect(ltr.lineCount, 1);
    expect(rtl.lineCount, 1);
    for (final m in [ltr, rtl]) {
      expect((m.lineAt(0).start, m.lineAt(0).end), (0, kArabicMix.length));
      for (var k = 0; k <= kArabicMix.length; k++) {
        expect(m.lineNumberAt(k), 0);
      }
    }
    expect(rtl.lineAt(0).width, closeTo(ltr.lineAt(0).width, 0.01));
    expect(rtl.lineAt(0).left + rtl.lineAt(0).width, closeTo(360, 0.01));
  });

  test('fallback: CJK com [Serif, ArabicF, CJKF] = com [CJKF]', () {
    final viaFallback = measure(realParagraph(kCjkText), double.infinity);
    final direct = measure(
      realParagraph(kCjkText, style: realStyle(families: const [kCjk])),
      double.infinity,
    );
    addTearDown(viaFallback.dispose);
    addTearDown(direct.dispose);
    expect(direct.lineAt(0).width, greaterThan(100));
    expect(viaFallback.lineAt(0).width, direct.lineAt(0).width);
  });

  group('wordSpacing', () {
    test('conta só U+0020, como o falso', () {
      const text = 'a b c　d e f';
      double width(TextMeasurer t, double ws) {
        final m = t.layout(
          realParagraph(text, style: realStyle(wordSpacing: ws)),
          double.infinity,
        );
        try {
          return m.lineAt(0).width;
        } finally {
          m.dispose();
        }
      }

      final real = FlutterTextMeasurer();
      expect(width(real, 5) - width(real, 0), closeTo(5, 0.01));
      final fake = FakeTextMeasurer();
      expect(width(fake, 5) - width(fake, 0), closeTo(5, 1e-6));
    });

    // T16 M1/M2: todos os espaços Zs, U+0009 e U+000D, um a um.
    test('cada espaço Zs, U+0009 e U+000D: diferença igual à do falso', () {
      const spaces = [
        0x0009, 0x000D, 0x0020, 0x00A0, 0x1680, //
        0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007,
        0x2008, 0x2009, 0x200A, 0x202F, 0x205F, 0x3000,
      ];
      double width(TextMeasurer t, String text, double ws) {
        final m = t.layout(
          realParagraph(text, style: realStyle(wordSpacing: ws)),
          double.infinity,
        );
        try {
          var w = 0.0;
          for (final l in linesOf(m)) {
            w += l.width;
          }
          return w;
        } finally {
          m.dispose();
        }
      }

      final real = FlutterTextMeasurer();
      final fake = FakeTextMeasurer();
      for (final c in spaces) {
        final text = 'a${String.fromCharCode(c)}b';
        final name = 'U+${c.toRadixString(16).padLeft(4, '0').toUpperCase()}';
        expect(
          width(real, text, 5) - width(real, text, 0),
          closeTo(width(fake, text, 5) - width(fake, text, 0), 0.01),
          reason: name,
        );
      }
    });
  });

  // T16 M4: o getter da pintura falha com StateError (não só assert).
  test('paragraph depois de dispose ou de relayout → StateError', () {
    final m = measure(realParagraph('abc'), 300);
    final again = FlutterTextMeasurer().relayout(m, 200);
    addTearDown(again.dispose);
    expect(() => m.paragraph, throwsStateError);
    final gone = measure(realParagraph('abc'), 300)..dispose();
    expect(() => gone.paragraph, throwsStateError);
    expect((again as FlutterMeasuredParagraph).paragraph, isNotNull);
  });

  group('normalizações', () {
    test('texto vazio → uma linha vazia', () {
      final m = measure(realParagraph(''), 300);
      addTearDown(m.dispose);
      expect(m.lineCount, 1);
      final l = m.lineAt(0);
      expect((l.start, l.end, l.hardBreak, l.top), (0, 0, false, 0.0));
      expect(l.height, greaterThan(0));
      expect(m.height, closeTo(l.height, 0.01));
      expect(m.lineNumberAt(0), 0);
    });

    test('hardBreak só nas linhas que terminam em \\n', () {
      final m = measure(realParagraph('ab\ncd'), 300);
      addTearDown(m.dispose);
      expect(m.lineCount, 2);
      expect(m.lineAt(0).hardBreak, isTrue);
      expect(m.lineAt(1).hardBreak, isFalse);
      expect((m.lineAt(1).start, m.lineAt(1).end), (3, 5));
      // getLineNumberAt devolve null no fim: vira a última linha.
      expect(m.lineNumberAt(5), 1);
      expect(m.lineNumberAt(99), 1);
    });

    test('\\n final gera linha vazia, como o falso', () {
      final m = measure(realParagraph('ab\n'), 300);
      final f = FakeTextMeasurer().layout(realParagraph('ab\n'), 300);
      addTearDown(m.dispose);
      expect(
        [for (final l in linesOf(m)) (l.start, l.end, l.hardBreak)],
        [for (final l in linesOf(f)) (l.start, l.end, l.hardBreak)],
      );
    });

    test('largura infinita em rtl e centralizado → linhas com left 0', () {
      for (final (dir, align) in [
        (TextDirectionSpec.rtl, TextAlignSpec.start),
        (TextDirectionSpec.ltr, TextAlignSpec.center),
        (TextDirectionSpec.ltr, TextAlignSpec.right),
      ]) {
        final m = measure(
          realParagraph('abc def', direction: dir, align: align),
          double.infinity,
        );
        expect(m.lineCount, 1, reason: '$dir $align');
        expect(m.lineAt(0).left, 0);
        expect(m.lineAt(0).width, greaterThan(30));
        m.dispose();
      }
    });

    test('justify é medido como start: largura natural', () {
      final text = pseudoWords(80);
      final j = measure(realParagraph(text, align: TextAlignSpec.justify), 300);
      final s = measure(realParagraph(text), 300);
      addTearDown(j.dispose);
      addTearDown(s.dispose);
      expect(j.lineCount, greaterThan(3));
      expect(
        [for (final l in linesOf(j)) (l.start, l.end, l.left, l.width)],
        [for (final l in linesOf(s)) (l.start, l.end, l.left, l.width)],
      );
      expect(j.lineAt(0).width, lessThan(300 - 0.5));
    });

    test('estilo por trecho com fallback: árabe mede igual ao direto', () {
      const text = 'abc مرحبا';
      final mixed = ParagraphSpec(
        text: text,
        runs: [
          TextRunSpec(0, 4, realStyle()),
          TextRunSpec(4, text.length, realStyle(families: const [kArabic])),
        ],
        direction: TextDirectionSpec.ltr,
        baseStyle: realStyle(),
      );
      final a = measure(mixed, double.infinity);
      final b = measure(realParagraph(text), double.infinity);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      expect(a.lineAt(0).width, closeTo(b.lineAt(0).width, 0.01));
    });
  });

  group('relayout', () {
    test('reaproveita o ui.Paragraph e iguala um layout novo', () {
      final spec = realParagraph(pseudoWords(150));
      final measurer = FlutterTextMeasurer();
      final first = measurer.layout(spec, 360) as FlutterMeasuredParagraph;
      final paragraph = first.paragraph;
      final again = measurer.relayout(first, 250) as FlutterMeasuredParagraph;
      addTearDown(again.dispose);
      expect(identical(again.paragraph, paragraph), isTrue);
      final fresh = measure(spec, 250);
      addTearDown(fresh.dispose);
      expect(fingerprint(again), fingerprint(fresh));
      expect(again.width, 250);
      // A instância anterior ficou inválida (verificado com asserts).
      expect(() => first.lineCount, throwsA(isA<AssertionError>()));
    });

    test('rtl para largura infinita remonta e continua com linhas', () {
      final spec = realParagraph('abc def', direction: TextDirectionSpec.rtl);
      final measurer = FlutterTextMeasurer();
      final first = measurer.layout(spec, 300);
      final again = measurer.relayout(first, double.infinity);
      addTearDown(again.dispose);
      expect(again.lineCount, 1);
      expect(again.lineAt(0).width, greaterThan(30));
    });

    test('dispose é idempotente', () {
      final m = measure(realParagraph('abc'), 100);
      m.dispose();
      m.dispose();
    });
  });
  group('consultas da pintura (SP6)', () {
    test('spec, offsetAt e boxesFor iguais às do motor', () {
      final m = measure(plainParagraph(kPt, style: realStyle()), 300);
      try {
        expect(m.spec.text, kPt);
        final engine = m.paragraph;
        for (final (x, y) in [
          (9.0, 1.0),
          (0.0, 0.0),
          (150.0, 30.0),
          (299.0, 60.0),
          (-10.0, -10.0),
          (1e5, 1e5),
        ]) {
          expect(
            m.offsetAt(x, y),
            engine.getPositionForOffset(ui.Offset(x, y)).offset,
            reason: '($x, $y)',
          );
        }
        for (final (a, b) in [(0, 4), (10, 80), (0, kPt.length), (5, 5)]) {
          final boxes = engine.getBoxesForRange(a, b);
          expect(m.boxesFor(a, b), [
            for (final r in boxes)
              LayoutRect(r.left, r.top, r.right - r.left, r.bottom - r.top),
          ], reason: '[$a, $b)');
        }
      } finally {
        m.dispose();
      }
    });

    test('effectiveAlign: justify mede como start; largura infinita, left', () {
      final justify = plainParagraph(
        'abc',
        style: realStyle(),
        align: TextAlignSpec.justify,
      );
      expect(effectiveAlign(justify, 100), ui.TextAlign.start);
      expect(effectiveAlign(justify, double.infinity), ui.TextAlign.left);
      final center = plainParagraph(
        'abc',
        style: realStyle(),
        align: TextAlignSpec.center,
      );
      expect(effectiveAlign(center, 100), ui.TextAlign.center);
    });

    test('buildParagraph: cor e alinhamento parametrizados, mesma medida', () {
      final spec = plainParagraph(kPt, style: realStyle());
      final m = measure(spec, 300);
      final painted = buildParagraph(
        spec,
        ui.TextAlign.start,
        textColor: (_) => 0xFFFF0000,
        decorationColor: (_) => 0xFF00FF00,
      )..layout(const ui.ParagraphConstraints(width: 300));
      try {
        expect(painted.height, m.height);
        expect(painted.computeLineMetrics().length, m.lineCount);
      } finally {
        painted.dispose();
        m.dispose();
      }
    });
  });
}
