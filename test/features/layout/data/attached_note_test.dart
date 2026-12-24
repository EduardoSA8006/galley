// A chamada de nota colada ao texto (`palavra<sup>1</sup>`) não se separa
// dele no fim da linha: só há quebra ali onde haveria sem ela.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/attached_note.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/counting_measurer.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const String _css =
    'body{margin:0;font-family:Serif,ArabicF,CJKF;font-size:16px} p{margin:0} '
    'sup{font-size:12px;vertical-align:super} '
    'sub{font-size:12px;vertical-align:sub}';

typedef _Line = ({String text, double width, bool hyphenated});

/// As linhas de [p] em [width] px, com `@` no lugar de cada caixa; confere
/// que elas cobrem o texto sem buraco nem repetição.
List<_Line> _lines(
  InlineParagraph p,
  TextMeasurer measurer,
  double width, {
  int chunkChars = kDefaultChunkChars,
  Hyphenator? hyphenator,
}) {
  final laid = layoutParagraph(
    p,
    measurer: measurer,
    slots: (_, _) => LineSlot(0, width),
    chunkChars: chunkChars,
    overflow: (_) => (hyphenator: hyphenator),
  );
  var at = 0;
  final out = <_Line>[];
  for (final l in laid.lines) {
    expect(l.sourceStart, at);
    at = l.sourceEnd;
    out.add((
      text: p.spec.text
          .substring(l.sourceStart, l.sourceEnd)
          .replaceAll('\uFFFC', '@'),
      width: l.width,
      hyphenated: l.hyphenated,
    ));
  }
  expect(at, p.spec.text.length);
  laid.dispose();
  return out;
}

List<String> _texts(List<_Line> lines) => [for (final l in lines) l.text];

void main() {
  setUpAll(loadRealFonts);

  for (final (name, measurer) in <(String, TextMeasurer)>[
    ('medidor de testes', FakeTextMeasurer()),
    ('motor real', const FlutterTextMeasurer()),
  ]) {
    group(name, () {
      InlineParagraph p(String body, {String style = ''}) =>
          paragraphOf('<p style="$style">$body</p>', css: _css);

      test('espaço que não quebra não fica sozinho na linha', () {
        final para = p('\u00a05<sup>14</sup>/<sub>45</sub>');
        expect(_texts(_lines(para, measurer, 20)).first, '\u00a05');
      });

      /// Em toda largura em que [unit] cabe, as linhas de [body] nunca partem
      /// [unit] e nenhuma fica vazia.
      void whole(String body, String unit, {String style = ''}) {
        final para = p(body, style: style);
        final m = measurer.layout(joinNotes(para.spec), double.infinity);
        final from = m.minIntrinsicWidth;
        final to = m.maxIntrinsicWidth;
        m.dispose();
        var broken = 0;
        for (var w = from + 0.5; w < to; w += 1) {
          final lines = _texts(_lines(para, measurer, w));
          if (lines.length > 1) broken++;
          expect(
            lines.where((l) => l.contains(unit)),
            hasLength(1),
            reason: '$w $lines',
          );
          expect(lines.where((l) => l.trim().isEmpty), isEmpty);
        }
        expect(broken, greaterThan(5), reason: 'nenhuma largura quebrou');
      }

      for (final (what, body, unit) in [
        ('depois da palavra', 'uma palavra<sup>1</sup> outra', 'palavra@ '),
        ('antes de ponto', 'uma palavra<sup>1</sup>. Outra', 'palavra@. '),
        ('antes de vírgula', 'uma palavra<sup>1</sup>, outra', 'palavra@, '),
        ('antes de aspas', 'uma “palavra<sup>1</sup>” outra', '“palavra@” '),
        ('antes de parêntese', 'uma (palavra<sup>1</sup>) ou', '(palavra@) '),
        ('depois de vírgula', 'uma palavra,<sup>1</sup> outra', 'palavra,@ '),
        ('depois de aspas', 'uma “palavra”<sup>1</sup> ou', '“palavra”@ '),
        ('entre colchetes', 'uma palavra[<sup>1</sup>] outra', 'palavra[@] '),
        ('colchete na nota', 'uma palavra<sup>[1]</sup> outra', 'palavra@ '),
        (
          'duas seguidas',
          'uma palavra<sup>1</sup><sup>2</sup> outra',
          'palavra@@ ',
        ),
        ('link dentro', 'uma palavra<sup><a>1</a></sup> ou', 'palavra@ '),
        ('link fora', 'uma palavra<a><sup>1</sup></a> ou', 'palavra@ '),
        ('fórmula', 'com muita H<sub>2</sub>O aqui', 'H@O '),
        ('ordinal', 'pela 1<sup>o</sup> vez aqui', '1@ '),
        ('antes da palavra', 'aqui estou <sup>12</sup>No meio', '@No '),
        ('no meio da palavra', 'aqui pala<sup>1</sup>vra e', 'pala@vra '),
        ('no fim do texto', 'uma outra palavra<sup>1</sup>', 'palavra@'),
        ('depois de travessão', 'uma palavra—<sup>1</sup> ou', '—@ '),
      ]) {
        test(what, () => whole(body, unit));
      }

      test('justificado e da direita para a esquerda', () {
        whole(
          'uma palavra<sup>1</sup>. Outra',
          'palavra@. ',
          style: 'text-align:justify',
        );
        whole('אחת מילה<sup>1</sup>. אחרת', 'מילה@. ', style: 'direction:rtl');
        whole('سلام كتاب<sup>1</sup>. سلام', 'كتاب@. ', style: 'direction:rtl');
      });

      test('com espaço lateral em linha a nota não desce sozinha', () {
        for (final direction in ['ltr', 'rtl']) {
          final para = p(
            'uma palavra<a style="padding:0 3px"><sup>1</sup></a> outra',
            style: 'direction:$direction',
          );
          for (var w = 90.0; w < 200; w++) {
            final lines = _texts(_lines(para, measurer, w));
            expect(
              lines.where((l) => l.contains('palavra') && l.contains('@')),
              hasLength(1),
              reason: '$direction $w $lines',
            );
          }
        }
      });

      test('com espaço ao lado da nota a linha quebra ali', () {
        final before = p('uma palavra <sup>1</sup>outra');
        final after = p('uma palavra<sup>1</sup> outra');
        final seen = <String>{};
        for (var w = 80.0; w < 200; w++) {
          seen
            ..addAll(_texts(_lines(before, measurer, w)))
            ..addAll(_texts(_lines(after, measurer, w)));
        }
        expect(seen, containsAll(['@outra', 'outra', 'uma palavra ']));
      });

      test('CJK: quebra dos dois lados da nota, menos antes de 。', () {
        final para = p('漢字漢字漢字<sup>1</sup>漢字漢字');
        final seen = <String>{};
        for (var w = 33.0; w < 170; w++) {
          seen.addAll(_texts(_lines(para, measurer, w)));
        }
        expect(seen.any((l) => l.startsWith('@')), isTrue);
        expect(seen.any((l) => l.endsWith('@')), isTrue);
        final stop = p('漢字漢字漢字<sup>1</sup>。漢字漢字');
        for (var w = 50.0; w < 170; w++) {
          final lines = _texts(_lines(stop, measurer, w));
          expect(
            lines.where((l) => l.contains('字@。')),
            hasLength(1),
            reason: '$w $lines',
          );
        }
      });

      test('palavra com a nota maior que a linha é partida', () {
        final h = HyphenationCatalog.forLanguage('pt')!;
        for (final tail in ['', '.', ' fim']) {
          final para = p('extraordinariamente<sup>1</sup>$tail');
          final word = _lines(p('extraordinariamente'), measurer, 1e4);
          for (var w = 60.0; w < word.single.width + 5; w++) {
            for (final hyphenator in [h, null]) {
              final lines = _lines(para, measurer, w, hyphenator: hyphenator);
              final at = lines.indexWhere((l) => l.text.contains('@'));
              final reason = '$w ${_texts(lines)}';
              expect(
                lines[at].text.indexOf('@'),
                greaterThan(1),
                reason: reason,
              );
              expect(lines.first.hyphenated, hyphenator != null);
              for (final l in lines) {
                expect(l.width, lessThanOrEqualTo(w + 0.01), reason: reason);
                expect(l.text.trim(), isNot(anyOf('', '.')), reason: reason);
              }
            }
          }
        }
      });

      test('a sílaba depois da nota não cabe: a palavra desce inteira', () {
        final h = HyphenationCatalog.forLanguage('pt')!;
        for (final (body, unit) in [
          // Cortada pelo medidor no meio do que vem depois da nota.
          ('casa palavra<sup>1</sup>extraordinariamente fim', 'palavra@'),
          // Cortada num U+00AD em que o hífen não cabe.
          ('casa palavra<sup>1</sup>ex\u00ADtra\u00ADor fim', 'palavra@'),
          // No começo do parágrafo, depois do recuo e do espaço lateral.
          (
            '<i style="padding-left:4px">palavra</i><sup>1</sup>, de tarde',
            'palavra@,',
          ),
        ]) {
          for (final indent in [0, 20]) {
            final para = p(body, style: 'text-indent:${indent}px');
            for (var w = 100.0; w < 220; w++) {
              final lines = _texts(_lines(para, measurer, w, hyphenator: h));
              final reason = '$indent $w $lines';
              for (final l in lines) {
                expect(l, isNot(startsWith('@,')), reason: reason);
                expect(l, isNot(endsWith('palavra')), reason: reason);
                expect(l, isNot(endsWith(unit)), reason: reason);
              }
            }
          }
        }
      });

      test('reticências ou aspas antes da palavra, em coluna estreita', () {
        final h = HyphenationCatalog.forLanguage('pt')!;
        for (final open in ['…', '...', '«…', '“']) {
          for (final indent in [0, 20]) {
            final para = p(
              '${open}palavra<sup>1</sup>, fim',
              style: 'text-indent:${indent}px',
            );
            for (var w = 55.0 + indent; w < 140; w++) {
              for (final hyphenator in [h, null]) {
                final lines = _texts(
                  _lines(para, measurer, w, hyphenator: hyphenator),
                );
                expect(
                  lines.skip(1).where((l) => l.startsWith(RegExp('[@,]'))),
                  isEmpty,
                  reason: '$w $lines',
                );
              }
            }
          }
        }
      });

      test('nowrap: a nota segue o texto; só a quebra forçada vale', () {
        final para = p(
          'uma palavra<sup>1</sup>. Outra<br/>fim<sup>2</sup>',
          style: 'white-space:nowrap',
        );
        for (final w in [20.0, 60.0, 90.0]) {
          expect(_texts(_lines(para, measurer, w)), [
            'uma\u00A0palavra@.\u00A0Outra\n',
            'fim@',
          ]);
        }
        // O layout de blocos quebra nos espaços do livro.
        final wrapped = para.wrapping((_) => true);
        final m = measurer.layout(joinNotes(wrapped.spec), double.infinity);
        final from = m.minIntrinsicWidth + 0.5;
        m.dispose();
        for (var w = from; w < 180; w++) {
          final lines = _texts(_lines(wrapped, measurer, w));
          expect(
            lines.where((l) => l.contains('palavra@. ')),
            hasLength(1),
            reason: '$w $lines',
          );
        }
      });

      test('U+00AD: a linha volta à sílaba, com o hífen', () {
        final para = p('foi extra\u00ADordi\u00ADnário<sup>1</sup>, sim');
        var hyphens = 0;
        for (var w = 60.0; w < 160; w++) {
          for (final l in _lines(para, measurer, w)) {
            expect(l.width, lessThanOrEqualTo(w + 0.01));
            expect(l.text, isNot(startsWith('@')));
            expect(l.text, isNot(startsWith(',')));
            if (l.hyphenated) hyphens++;
          }
        }
        expect(hyphens, greaterThan(0));
      });

      test('justificado: a linha refeita chega à borda', () {
        final para = p(
          'uma boa palavra<sup>1</sup>. Outra',
          style: 'text-align:justify',
        );
        var filled = 0;
        for (var w = 60.0; w < 200; w++) {
          final lines = _lines(para, measurer, w);
          if (lines.first.text == 'uma boa ') {
            if ((lines.first.width - w).abs() < 0.05) filled++;
          }
        }
        expect(filled, greaterThan(3));
      });

      test('imagem e inline-block em linha quebram como antes', () {
        for (final box in [
          '<img src="i.png" alt=""/>',
          '<span style="display:inline-block">x</span>',
        ]) {
          final para = paragraphOf(
            '<p>uma palavra$box. Outra</p>',
            css: _css,
            atomicSize: (_) => (width: 12, height: 10, baseline: 10),
          );
          expect(joinNotes(para.spec), same(para.spec));
          final texts = {
            for (var w = 60.0; w < 200; w++)
              ..._texts(_lines(para, measurer, w)),
          };
          expect(texts.any((t) => t.startsWith('@')), isTrue);
        }
      });

      test('largura mínima: a palavra e a nota juntas', () {
        double min(String body) {
          final m = measurer.layout(joinNotes(p(body).spec), double.infinity);
          addTearDown(m.dispose);
          return m.minIntrinsicWidth;
        }

        final word = min('palavra');
        expect(min('a palavra<sup>1</sup> b'), closeTo(word + 6, 0.05));
        expect(min('a palavra <sup>1</sup> b'), closeTo(word, 0.05));
        expect(min('كتاب<sup>1</sup> ب'), closeTo(min('كتاب') + 6, 0.05));
      });

      test('sorteio: quebras de texto comum, em qualquer pedaço', () {
        for (var seed = 0; seed < 150; seed++) {
          final body = _body(Random(seed));
          final para = p(body, style: seed.isEven ? 'text-align:justify' : '');
          final joined = joinNotes(para.spec);
          final m = measurer.layout(joined, double.infinity);
          final width = m.minIntrinsicWidth + 1.5 + 7 * (seed % 23);
          m.dispose();
          final reference = measurer.layout(joined, width);
          final expected = [
            for (var i = 0; i < reference.lineCount; i++)
              para.spec.text
                  .substring(reference.lineAt(i).start, reference.lineAt(i).end)
                  .replaceAll('\uFFFC', '@'),
          ];
          reference.dispose();
          for (final chunk in [kDefaultChunkChars, 1500, 200, 40, 7]) {
            final lines = _lines(para, measurer, width, chunkChars: chunk);
            expect(_texts(lines), expected, reason: '$seed, $chunk: $body');
            for (final l in lines) {
              expect(l.width, lessThanOrEqualTo(width + 0.05));
            }
          }
          // Estreito: nada se perde e nada passa da linha.
          for (final chunk in [kDefaultChunkChars, 40]) {
            for (final l in _lines(para, measurer, 40, chunkChars: chunk)) {
              expect(l.width, lessThanOrEqualTo(40.05), reason: body);
              expect(l.text.trim(), isNotEmpty);
            }
          }
        }
      });
    });
  }

  // Um laço sem fim não seria interrompido pelo prazo do teste (é síncrono):
  // o medidor lança depois de um número fixo de medidas.
  for (final (name, inner) in <(String, TextMeasurer)>[
    ('medidor de testes', FakeTextMeasurer()),
    ('motor real', const FlutterTextMeasurer()),
  ]) {
    test('sempre termina, $name', () {
      for (final body in [
        'pala\u00ADvra<sup>1</sup>. fim',
        'foi pala\u00ADvra<sup>1</sup>, sim',
        '<span style="font-size:0">pala\u00ADvra</span><sup>1</sup>. fim',
        '<span style="font-size:0">foi pala\u00ADvra<sup>1</sup>. fim</span>',
        'foi pala<span style="font-size:0">\u00AD</span>vra<sup>1</sup>. fim',
        // O hífen se vê, as letras não.
        '<span style="font-size:0">pala</span>\u00AD'
            '<span style="font-size:0">vra</span><sup>1</sup>. fim',
        'a <sup>1</sup><sup>2</sup>\u00AD<sup>3</sup>b<sup>4</sup>',
        '<sup>1</sup>\u00AD<sup>2</sup>\u00AD<sup>3</sup>.',
        'a<sup>1</sup>' * 40,
        '\u00ADab<sup>1</sup>' * 40,
      ]) {
        final para = paragraphOf('<p>$body</p>', css: _css);
        for (final width in [0.0, 0.001, 1.0, 5.0, 8.0, 12.0, 30.0, 61.0]) {
          for (final chunk in [kDefaultChunkChars, 7]) {
            for (final flat in [false, true]) {
              final m = _LimitedMeasurer(inner, 5000, flatHyphen: flat);
              _lines(para, m, width, chunkChars: chunk);
            }
          }
        }
      }
    });
  }

  // Onde quebrar depende do vizinho da nota (UAX #14): o que vale é o que o
  // motor faz com uma letra no lugar dela.
  test('ao lado de cada caractere, as quebras de um texto comum', () {
    const measurer = FlutterTextMeasurer();
    for (final c in [
      // Não deixam quebrar.
      '\u00A0;', '\u00A0', '\u00A0C', '\u202F;', '\u202F»', '\u2060', //
      '\u2011', '\u2007',
      '°', '‘', '’', '“', '”', '«', '»', '‹', '›', "'", '"', '…', '...', //
      '%', '/', '*', '€', '§', '·', '•', '†', '×', '¿', '¡', '′', '™',
      '-', '‐', '–', '—', '(', '(a)', '[2]', //
      '\u200B', '\u2003', '\u3000', '。', '」', '「', '々',
    ]) {
      for (final body in [
        'aaaa bbb palavra<sup>7</sup>${c}outra dddd',
        // Depois de um espaço, o parêntese aberto se cola ao que segue.
        if (!'(¿¡'.contains(c)) 'aaaa bbb palavra<sup>7</sup>$c outra dddd',
        'aaaa bbb palavra$c<sup>7</sup> outra dddd',
        'aaaa bbb palavra$c<sup>7</sup>outra dddd',
        'aaaa bbb $c<sup>7</sup>outra dddd',
      ]) {
        final para = paragraphOf('<p>$body</p>', css: _css);
        final joined = joinNotes(para.spec);
        final all = measurer.layout(joined, double.infinity);
        final from = all.minIntrinsicWidth + 1;
        final to = all.maxIntrinsicWidth;
        all.dispose();
        for (var w = from; w < to; w += 2.3) {
          final m = measurer.layout(joined, w);
          final expected = [
            for (var i = 0; i < m.lineCount; i++)
              para.spec.text
                  .substring(m.lineAt(i).start, m.lineAt(i).end)
                  .replaceAll('\uFFFC', '@'),
          ];
          m.dispose();
          expect(
            _texts(_lines(para, measurer, w)),
            expected,
            reason: '$w $body',
          );
        }
      }
    }
  });

  test('árabe partido: a letra final, mais larga, não passa da coluna', () {
    const measurer = FlutterTextMeasurer();
    for (final body in [
      '«ação<sup>7</sup>»«كتاب. fim',
      '«كتاب<sup>7</sup>كتاب fim',
      '«ação).كتاب, fim',
      'كتابكتاب<sup>7</sup>, كتاب',
    ]) {
      for (final style in ['', 'direction:rtl', 'text-align:justify']) {
        final para = paragraphOf('<p style="$style">$body</p>', css: _css);
        for (var w = 40.0; w < 130; w++) {
          for (final l in _lines(para, measurer, w)) {
            expect(
              l.width,
              lessThanOrEqualTo(w + 0.01),
              reason: '$w ${l.text}',
            );
          }
        }
      }
    }
  });

  test('custo linear no número de notas', () {
    int cost(int words, String word) {
      final m = CountingMeasurer();
      final para = paragraphOf('<p>${word * words}</p>', css: _css);
      _lines(para, m, 150);
      return m.chars;
    }

    for (final word in [
      'palavra<sup>1</sup>. ',
      'pa<sup>1</sup>',
      '<sup>1</sup>',
      'abcd<sup>1</sup>',
      '<sup>1</sup><sup>2</sup>.',
    ]) {
      expect(cost(6400, word) / cost(1600, word), lessThan(5), reason: word);
    }
  });
}

/// [inner], que lança depois de [_left] medidas; com [flatHyphen], o `-`
/// não tem largura.
final class _LimitedMeasurer implements TextMeasurer {
  _LimitedMeasurer(this.inner, this._left, {required this.flatHyphen});

  final TextMeasurer inner;
  final bool flatHyphen;
  int _left;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    if (_left-- == 0) throw StateError('o layout não termina: ${spec.text}');
    if (flatHyphen && spec.text == '-') {
      return inner.layout(
        ParagraphSpec(
          text: '\u200E',
          runs: const [],
          direction: spec.direction,
          baseStyle: spec.baseStyle,
        ),
        width,
      );
    }
    return inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}

/// Palavras curtas com notas antes, depois e no meio delas.
String _body(Random r) {
  final b = StringBuffer();
  for (var i = 0; i < 60; i++) {
    b
      ..write(const ['', '', '', '“', '('][r.nextInt(5)])
      ..write('abcdefghi'.substring(0, 1 + r.nextInt(9)));
    if (r.nextInt(3) == 0) {
      b.write(
        '<sup>${'12'.substring(r.nextInt(2))}</sup>' * (1 + r.nextInt(2)),
      );
    }
    b
      ..write(const ['', '', '.', ',', '”', 'de'][r.nextInt(6)])
      ..write(r.nextInt(8) == 0 ? ' <sup>3</sup>' : '')
      ..write(' ');
  }
  return '$b';
}
