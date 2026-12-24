// Linhas sem nada visível num parágrafo com espaço lateral em linha.
import 'dart:math';

import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// O texto do documento em cada linha de [p] numa coluna de [width] px.
List<String> laidTexts(InlineParagraph p, TextMeasurer measurer, double width) {
  final laid = layoutParagraph(
    p,
    measurer: measurer,
    slots: (_, _) => LineSlot(0, width),
    overflow: (_) => (hyphenator: null),
  );
  final out = [
    for (final l in laid.lines)
      [
        for (var i = l.sourceStart; i < l.sourceEnd; i++)
          if (p.source.fromDocument(i)) p.spec.text[i],
      ].join(),
  ];
  for (final piece in laid.pieces) {
    piece.dispose();
  }
  return out;
}

/// Quantas das linhas [texts] não mostram nada.
int blankLines(List<String> texts) =>
    texts.where((t) => t.trim().isEmpty).length;

/// Um parágrafo sorteado, com os espaços ([spaced]) ou sem eles; o texto é o
/// mesmo nos dois. As palavras cabem na coluna de [width] px, com o recuo.
String spacedBody(
  int seed, {
  required bool spaced,
  required bool rtl,
  required int width,
}) {
  final r = Random(seed);
  final letters = rtl ? 'אבגדהוז' : 'abcdefg';
  String word() => letters.substring(0, 1 + r.nextInt(letters.length));
  String style(String tag) {
    // Sorteado sempre, para a sequência ser a mesma sem os espaços.
    final start = r.nextInt(3) == 0 ? r.nextInt(width ~/ 3) : 0;
    final end = r.nextInt(2) == 0 ? r.nextInt(width) : 0;
    final (left, right) = rtl ? (end, start) : (start, end);
    return spaced
        ? '<$tag style="padding-left:${left}px;margin-right:${right}px">'
        : '<$tag>';
  }

  String inline(int depth) {
    final b = StringBuffer();
    for (var k = 0; k <= r.nextInt(3); k++) {
      switch (r.nextInt(depth > 2 ? 2 : 6)) {
        case 0:
          b.write(word());
        case 1:
          b.write('${word()} ');
        case 2:
          b.write('${word()}<br/>');
        case 3:
          b.write('${style('i')}</i>');
        default:
          b.write('${style('span')}${inline(depth + 1)}</span>');
      }
    }
    return '$b';
  }

  final indent = r.nextInt(3) == 0 ? 0 : r.nextInt(width ~/ 4);
  final align = r.nextBool() ? 'text-align:justify;' : '';
  return '<p style="${align}text-indent:${indent}px;'
      '${rtl ? 'direction:rtl' : ''}">${word()}${inline(0)}</p>';
}
