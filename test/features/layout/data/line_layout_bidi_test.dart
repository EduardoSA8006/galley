// Bidi das linhas partidas (defeito 1 do motor): um trecho latino num
// parágrafo RTL (ou um hebraico num LTR) que quebra entre linhas, com o
// medidor real e as fontes de `test/fixtures/fonts/`. A ordem visual de cada
// linha segue o UAX #9 (níveis resolvidos no parágrafo inteiro, reordenação
// L2 por linha), conferida contra a mesma linha no pedaço base — que o
// próprio motor de texto resolve no contexto do parágrafo.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const String _css =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0}';

/// Árabe com um título latino longo, quebrável em U+00AD.
const String _arabicLatin =
    'قالت أمينة المكتبة وهي تبتسم: «وصل هذا الكتاب أمس من لندن، وعنوانه '
    'The Thou&#173;sand and One Ara&#173;bian Nights, En&#173;ter&#173;'
    'tain&#173;ments بالإنجليزية، لكنّ حكاياته عربية الأصل». ثم وضعته على '
    'الطاولة بعناية، وفتحته على الصفحة الأولى.';

/// Português com uma frase árabe longa (o caso espelhado).
const String _latinArabic =
    'Ontem ele disse مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم مرحبا '
    'بالعالم e saiu cedo para a estação, sem olhar para trás.';

InlineParagraph _paragraph(String body, {String style = ''}) => paragraphOf(
  '<p$style>$body</p>',
  css: _css,
  fonts: const FontContext(fallbackFamilies: [kArabic, kCjk]),
);

ParagraphLayout _lay(InlineParagraph p, double width) => layoutParagraph(
  p,
  measurer: const FlutterTextMeasurer(),
  slots: (top, hint) => LineSlot(0, width),
);

bool _rtlUnit(int c) => c >= 0x0590 && c <= 0x08FF;

bool _letter(int c) =>
    _rtlUnit(c) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7);

/// Caixas, no pedaço que pinta [line], do caractere da fonte [offset].
List<LayoutRect> _boxes(ParagraphLayout l, LaidLine line, int offset) {
  final remount = line.remountedPiece;
  if (remount != null) {
    final base = line.sourceStart;
    return l.pieces[remount].boxesFor(offset - base, offset - base + 1);
  }
  final m = l.pieces[line.piece];
  final base = line.sourceStart - m.lineAt(line.lineInPiece).start;
  return m.boxesFor(offset - base, offset - base + 1);
}

/// Caixas do caractere [offset] da linha [index] do pedaço base de [line].
List<LayoutRect> _baseBoxes(ParagraphLayout l, LaidLine line, int offset) {
  final m = l.pieces[line.piece];
  final base = line.sourceStart - m.lineAt(line.lineInPiece).start;
  return m.boxesFor(offset - base, offset - base + 1);
}

/// Os caracteres visíveis (nem espaço nem U+00AD) da linha, da esquerda para
/// a direita, como pintados ([painted]) ou como no pedaço base.
List<int> _visualOrder(
  ParagraphLayout l,
  InlineParagraph p,
  LaidLine line, {
  required bool painted,
}) {
  final text = p.spec.text;
  final xs = <(double, int)>[];
  for (var k = line.sourceStart; k < line.sourceEnd; k++) {
    final c = text.codeUnitAt(k);
    if (c == 0x20 || c == 0xAD) continue;
    final b = painted ? _boxes(l, line, k) : _baseBoxes(l, line, k);
    if (b.isEmpty || b.first.width <= 0) continue;
    xs.add((b.first.left + b.first.width / 2, k));
  }
  xs.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final x in xs) x.$2];
}

/// Caixa do `-` desenhado no fim da linha hifenizada [line] (remontada).
LayoutRect _hyphenBox(ParagraphLayout l, LaidLine line) {
  final remount = l.pieces[line.remountedPiece!];
  final at = remount.spec.text.indexOf('-');
  expect(at, greaterThanOrEqualTo(0), reason: 'linha sem "-": $line');
  final boxes = remount.boxesFor(at, at + 1);
  expect(boxes, hasLength(1));
  return boxes.single;
}

/// O `-` de cada linha hifenizada fica colado ao fim lógico da palavra: à
/// direita da última letra latina, à esquerda da última letra RTL.
/// Devolve quantas linhas hifenizadas foram conferidas.
int _expectHyphensAttached(ParagraphLayout l, InlineParagraph p) {
  final text = p.spec.text;
  var checked = 0;
  for (final line in l.lines.where((x) => x.hyphenated)) {
    var k = line.sourceEnd - 2;
    while (k > line.sourceStart && !_letter(text.codeUnitAt(k))) {
      k--;
    }
    final letter = _boxes(l, line, k).single;
    final hyphen = _hyphenBox(l, line);
    final rtl = _rtlUnit(text.codeUnitAt(k));
    final gap = rtl
        ? letter.left - (hyphen.left + hyphen.width)
        : hyphen.left - (letter.left + letter.width);
    expect(
      gap.abs(),
      lessThan(1),
      reason:
          'linha "${text.substring(line.sourceStart, line.sourceEnd)}": '
          '"-" em ${hyphen.left}, última letra em ${letter.left}'
          '+${letter.width}',
    );
    checked++;
  }
  return checked;
}

/// Ordem visual das palavras de cada linha como pintada (UAX #9): duas
/// palavras vizinhas da escrita oposta à do parágrafo seguem a ordem dela
/// (um trecho embutido); qualquer outro par segue a do parágrafo. Devolve
/// quantas linhas misturam as duas escritas.
int _expectWordOrder(
  ParagraphLayout l,
  InlineParagraph p, {
  required bool rtl,
}) {
  final text = p.spec.text;
  var mixed = 0;
  for (final line in l.lines) {
    final words = <(int, int, bool)>[];
    var k = line.sourceStart;
    while (k < line.sourceEnd) {
      final c = text.codeUnitAt(k);
      if (!_letter(c)) {
        k++;
        continue;
      }
      final r = _rtlUnit(c);
      var e = k;
      while (e < line.sourceEnd) {
        final d = text.codeUnitAt(e);
        if (d != 0xAD && (!_letter(d) || _rtlUnit(d) != r)) break;
        e++;
      }
      words.add((k, e, r));
      k = e;
    }
    if (words.any((w) => w.$3) && words.any((w) => !w.$3)) mixed++;
    double x(int offset) => _boxes(l, line, offset).first.left;
    for (var j = 0; j + 1 < words.length; j++) {
      final a = words[j];
      final b = words[j + 1];
      final embedded = a.$3 != rtl && b.$3 != rtl;
      final ascending = embedded ? rtl : !rtl;
      expect(
        ascending ? x(a.$1) < x(b.$1) : x(a.$1) > x(b.$1),
        isTrue,
        reason:
            'linha "${text.substring(line.sourceStart, line.sourceEnd)}": '
            '"${text.substring(a.$1, a.$2)}" e '
            '"${text.substring(b.$1, b.$2)}"',
      );
    }
  }
  return mixed;
}

void main() {
  setUpAll(loadRealFonts);

  group('RTL com trecho latino que quebra (defeito 1)', () {
    test('o "-" da palavra latina hifenizada fica colado a ela', () {
      final p = _paragraph(_arabicLatin, style: ' dir="rtl" lang="ar"');
      var hyphenated = 0;
      for (var w = 200.0; w <= 360; w += 4) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        hyphenated += _expectHyphensAttached(l, p);
      }
      expect(hyphenated, greaterThan(0), reason: 'nenhuma linha hifenizada');
    });

    test('justify: pontuação no fim de uma linha refeita fica com o trecho '
        'latino que continua', () {
      final p = _paragraph(
        _arabicLatin,
        style: ' dir="rtl" lang="ar" style="text-align:justify"',
      );
      final text = p.spec.text;
      var checked = 0;
      for (var w = 150.0; w <= 400; w += 1) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        for (final line in l.lines) {
          if (line.remountedPiece == null || line.hyphenated) continue;
          var end = line.sourceEnd;
          while (end > line.sourceStart && text.codeUnitAt(end - 1) == 0x20) {
            end--;
          }
          final last = text.codeUnitAt(end - 1);
          if (_letter(last) || end - 2 < line.sourceStart) continue;
          final before = text.codeUnitAt(end - 2);
          if (!_letter(before) || _rtlUnit(before)) continue;
          final punct = _boxes(l, line, end - 1).single;
          final letter = _boxes(l, line, end - 2).single;
          expect(
            (punct.left - (letter.left + letter.width)).abs(),
            lessThan(1),
            reason:
                'w $w: "${text.substring(line.sourceStart, line.sourceEnd)}"',
          );
          checked++;
        }
      }
      expect(
        checked,
        greaterThan(0),
        reason:
            'nenhuma linha refeita com '
            'pontuação depois de letra latina',
      );
    });
  });

  group('regressão: bidi das linhas', () {
    test('justify: a linha remontada tem a ordem visual do pedaço base', () {
      final p = _paragraph(
        _arabicLatin,
        style: ' dir="rtl" lang="ar" style="text-align:justify"',
      );
      var remounted = 0;
      for (var w = 200.0; w <= 360; w += 4) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        for (final line in l.lines) {
          if (line.remountedPiece == null) continue;
          remounted++;
          expect(
            _visualOrder(l, p, line, painted: true),
            _visualOrder(l, p, line, painted: false),
            reason:
                'w $w: "${p.spec.text.substring(line.sourceStart, line.sourceEnd)}"',
          );
        }
      }
      expect(remounted, greaterThan(0), reason: 'nenhuma linha remontada');
    });

    test('RTL com trecho latino que continua na linha seguinte (o relato '
        'original): a continuação abre a linha pela direita (UAX #9)', () {
      final p = _paragraph(
        'قالت أمينة المكتبة: «وصل هذا الكتاب أمس، وعنوانه The Thousand '
        'and One Nights, or The Arabian Nights بالإنجليزية، لكنّ حكاياته '
        'عربية الأصل». ثم وضعته على الطاولة.',
        style: ' dir="rtl" lang="ar"',
      );
      var mixed = 0;
      for (var w = 150.0; w <= 400; w += 5) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        mixed += _expectWordOrder(l, p, rtl: true);
        for (final line in l.lines) {
          // Sem U+00AD nem justify: nenhuma linha remontada, nada de marca.
          expect(line.remountedPiece, isNull);
        }
      }
      expect(mixed, greaterThan(0));
    });

    test('RTL puro quebrando em várias linhas: da direita para a esquerda, '
        'alinhado à direita, sem marca', () {
      final p = _paragraph(
        List.filled(12, 'مرحبا بالعالم').join(' '),
        style: ' dir="rtl" lang="ar"',
      );
      final l = _lay(p, 220);
      addTearDown(l.dispose);
      expect(l.lines.length, greaterThan(2));
      expect(_expectWordOrder(l, p, rtl: true), 0);
      for (final line in l.lines.take(l.lines.length - 1)) {
        expect(line.left + line.width, closeTo(220, 1));
      }
      for (final m in l.pieces) {
        expect(m.spec.text, isNot(contains('\u200E')));
        expect(m.spec.text, isNot(contains('\u200F')));
      }
    });

    test('RTL numa linha só, sem quebra: a ordem de UAX #9 e nenhum '
        'pedaço novo', () {
      final p = _paragraph(
        'وعنوانه The Arabian Nights بالإنجليزية.',
        style: ' dir="rtl" lang="ar"',
      );
      final l = _lay(p, 1000);
      addTearDown(l.dispose);
      expect(l.lines, hasLength(1));
      expect(l.pieces, hasLength(1));
      expect(_expectWordOrder(l, p, rtl: true), 1);
    });

    test('LTR com frase árabe que quebra: a frase segue da direita para a '
        'esquerda em cada linha', () {
      final p = _paragraph(_latinArabic, style: ' lang="pt"');
      var mixed = 0;
      for (var w = 150.0; w <= 400; w += 5) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        mixed += _expectWordOrder(l, p, rtl: false);
      }
      expect(mixed, greaterThan(0));
    });

    test('LTR com palavra árabe partida em U+00AD: o "-" fica no fim lógico '
        'dela (à esquerda) e a linha leva a marca RLM', () {
      final p = _paragraph(
        'Ontem ele disse مرحبا بالعالم كتا&#173;بنا الجديد e saiu cedo '
        'para a estação, sem olhar para trás.',
        style: ' lang="pt"',
      );
      var hyphenated = 0;
      for (var w = 120.0; w <= 360; w += 2) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        hyphenated += _expectHyphensAttached(l, p);
        for (final line in l.lines.where((x) => x.hyphenated)) {
          expect(l.pieces[line.remountedPiece!].spec.text, endsWith('-\u200F'));
        }
      }
      expect(hyphenated, greaterThan(0), reason: 'nenhuma linha hifenizada');
    });

    test('LTR latino hifenizado (o caso comum): a linha remontada fica sem '
        'marca, como antes', () {
      final p = _paragraph(
        'Era um dia ex&#173;tra&#173;or&#173;di&#173;na&#173;ri&#173;a&#173;'
        'men&#173;te bo&#173;ni&#173;to de sol, e todos sa&#173;í&#173;ram.',
        style: ' lang="pt" style="text-align:justify"',
      );
      var hyphenated = 0;
      for (var w = 120.0; w <= 300; w += 3) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        hyphenated += _expectHyphensAttached(l, p);
        for (final line in l.lines) {
          final r = line.remountedPiece;
          if (r == null) continue;
          final t = l.pieces[r].spec.text;
          expect(t, isNot(contains('\u200E')));
          expect(t, isNot(contains('\u200F')));
        }
      }
      expect(hyphenated, greaterThan(0), reason: 'nenhuma linha hifenizada');
    });

    test('RTL com número depois da quebra: sem marca (W2/W7 dependem do que '
        'vem antes), e os dígitos ficam da esquerda para a direita', () {
      final p = _paragraph(
        'صدر الكتاب في لندن بعنوان The Ara&#173;bian Nights&#173;1865 '
        'ثم ترجم عام 1885 إلى لغات كثيرة.',
        style: ' dir="rtl" lang="ar"',
      );
      final text = p.spec.text;
      var checked = 0;
      for (var w = 100.0; w <= 400; w += 2) {
        final l = _lay(p, w);
        addTearDown(l.dispose);
        for (final line in l.lines) {
          final r = line.remountedPiece;
          if (r != null &&
              line.sourceEnd < text.length &&
              text.codeUnitAt(line.sourceEnd) == 0x31) {
            expect(l.pieces[r].spec.text, endsWith('-'));
            checked++;
          }
          // "1885" (e "1865" quando inteiro na linha): dígitos crescentes.
          for (final year in ['1885', '1865']) {
            final at = text.indexOf(year);
            if (at < line.sourceStart || at + 4 > line.sourceEnd) continue;
            final xs = [
              for (var k = at; k < at + 4; k++) _boxes(l, line, k).single.left,
            ];
            expect(xs, orderedEquals([...xs]..sort()), reason: year);
          }
        }
      }
      expect(checked, greaterThan(0), reason: 'nenhuma quebra antes de 1865');
    });
  });
}
