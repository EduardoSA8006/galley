import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';
import '../../../support/text_search_reference.dart';

/// Capítulo montado do corpo [body], com a folha padrão.
ReadingText _rt(String body) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return buildReadingText(0, matched.tree, styled, links);
}

/// Os pedaços do texto aleatório: latim com caixa e acentos (NFC e NFD),
/// `ß`/`ẞ` e as ligaduras (expansões), `й` em NFC e NFD, marcas soltas,
/// grego e cirílico, maiúsculas turcas, CJK com terminadores, pares
/// substitutos (inteiros e órfãos), brancos Unicode, controles, U+00AD,
/// U+FFFC, aspas, apóstrofos e invisíveis de largura zero, a borda da
/// tabela direta (U+1FFF/U+2000) e a faixa das ligaduras (U+FB00–U+FB4F).
const List<String> _pieces = [
  'a', 'a', 'e', 'o', 's', 'ss', 'th', 'an', 'ana', 'Th', //
  'A', 'E', 'O', 'S', 'SS', 'É', 'é', 'é', 'Ç', 'ç', 'ã', 'õ', //
  'ß', 'ẞ', 'ﬁ', 'ﬂ', 'ﬀ', 'ﬃ', 'ﬆ', 'fi', 'ff', 'ﬓ', 'ﬔ', 'יִ', 'ﭏ', //
  'й', 'й', 'Й', 'Й', 'и', 'И', '̆', '́', '̈', '̧', //
  'Ω', 'ω', 'Ώ', 'ΐ', 'ς', 'Σ', 'Ж', 'ж', 'Ё', 'ё', //
  'İ', 'ı', 'I', 'i', 'İ', //
  '漢', '字', '。', '！', '？', 'か', 'が', 'が', //
  '😀', '\u{1D400}', '\uD83D', '\uDE00', //
  ' ', ' ', ' ', ' ', '\t', ' ', '　', ' ', ' ', //
  "'", '"', '\u2018', '\u2019', '\u201C', '\u201D', '\u00AB', '\u00BB', //
  '\u2039', '\u203A', '\u02BC', '\u0149', //
  '\u200B', '\u200B', '\u2060', '\uFEFF', '\u200C', '\u200D', //
  '\u0080', '\u0081', '\u0085', '\u008E', '\u0093', '\u009A', '\u009F', //
  '…', '€', 'Ž', 'š', 'Ÿ', //
  '\u0007', '\u0085', '­', '\u007F', '￼', //
  '῿', '῾', ' ', 'Ω', 'K', 'ẞ', //
];

/// Os pedaços com `\n` (quebras de linha soltas, que não são bloco) para
/// os textos crus.
const List<String> _rawPieces = [..._pieces, '\n', '\n', '\r\n'];

String _randomText(Random r, List<String> pieces, int count) =>
    [for (var i = 0; i < count; i++) pieces[r.nextInt(pieces.length)]].join();

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;');

/// Um corpo aleatório: parágrafos, `<br/>`, `<pre>`, `<span>`, `<i>` e
/// imagens, para as quebras de bloco, de `br` e de `pre` reais.
String _randomBody(Random r) {
  final out = StringBuffer();
  final blocks = 1 + r.nextInt(6);
  for (var b = 0; b < blocks; b++) {
    final pre = r.nextInt(5) == 0;
    out.write(pre ? '<pre>' : '<p>');
    final parts = 1 + r.nextInt(5);
    for (var p = 0; p < parts; p++) {
      final text = _escape(
        _randomText(r, pre ? _rawPieces : _pieces, 1 + r.nextInt(12)),
      );
      switch (r.nextInt(6)) {
        case 0:
          out.write('<span>$text</span>');
        case 1:
          out.write('<i>$text</i>');
        case 2:
          out.write('$text<br/>');
        case 3:
          out.write('$text<img src="x.png" alt=""/>');
        default:
          out.write(text);
      }
    }
    out.write(pre ? '</pre>' : '</p>');
  }
  return out.toString();
}

const List<(bool, bool)> _modes = [
  (false, false),
  (true, false),
  (false, true),
  (true, true),
];

void _expectSame(NormalizedText actual, NormalizedText expected, String why) {
  expect(actual.text, expected.text, reason: why);
  expect(actual.toOriginal, expected.toOriginal, reason: why);
}

/// Uma consulta: um trecho do texto (às vezes com a caixa trocada) ou
/// pedaços aleatórios.
String _randomQuery(Random r, String text) {
  if (text.isEmpty || r.nextInt(3) == 0) {
    return _randomText(r, _pieces, 1 + r.nextInt(3));
  }
  final from = r.nextInt(text.length);
  final to = min(text.length, from + 1 + r.nextInt(6));
  final s = text.substring(from, to);
  return r.nextBool() ? s.toUpperCase() : s;
}

void main() {
  group('diferencial contra a implementação anterior', () {
    test('cada unidade de U+0000 a U+206F, das ligaduras e U+FEFF, nos 4 '
        'modos', () {
      for (final (foldCase, foldDiacritics) in _modes) {
        for (final range in [(0, 0x2070), (0xFB00, 0xFB50), (0xFEFF, 0xFF00)]) {
          for (var u = range.$1; u < range.$2; u++) {
            final s = 'a${String.fromCharCode(u)}b';
            final why = 'U+${u.toRadixString(16)} $foldCase/$foldDiacritics';
            _expectSame(
              normalizeForSearch(
                s,
                kFoldTable,
                foldCase: foldCase,
                foldDiacritics: foldDiacritics,
              ),
              normalizeForSearchReference(
                s,
                kFoldTable,
                foldCase: foldCase,
                foldDiacritics: foldDiacritics,
              ),
              why,
            );
            _expectSame(
              normalizeForQuote(
                s,
                kFoldTable,
                foldCase: foldCase,
                foldDiacritics: foldDiacritics,
              ),
              normalizeForQuoteReference(
                s,
                kFoldTable,
                foldCase: foldCase,
                foldDiacritics: foldDiacritics,
              ),
              why,
            );
          }
        }
      }
    });

    test('textos crus aleatórios: busca, citação e consulta', () {
      final r = Random(20261214);
      for (var round = 0; round < 3000; round++) {
        final s = _randomText(r, _rawPieces, r.nextInt(40));
        // Quebra de bloco num `\n` qualquer, como o `ReadingText` dá.
        final breaks = <int>{
          for (var i = 0; i < s.length; i++)
            if (s.codeUnitAt(i) == 0x0A && r.nextBool()) i,
        };
        bool isBlockBreak(int i) => breaks.contains(i);
        for (final (foldCase, foldDiacritics) in _modes) {
          final why = '"$s" $foldCase/$foldDiacritics';
          _expectSame(
            normalizeForSearch(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
              isBlockBreak: isBlockBreak,
            ),
            normalizeForSearchReference(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
              isBlockBreak: isBlockBreak,
            ),
            why,
          );
          _expectSame(
            normalizeForQuote(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
            ),
            normalizeForQuoteReference(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
            ),
            why,
          );
          expect(
            normalizeQuery(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
            ),
            normalizeQueryUntrimmedReference(
              s,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
              quote: false,
            ).replaceAll(RegExp(r'^ +| +$'), ''),
            reason: why,
          );
        }
      }
    });

    test('capítulos aleatórios (p, br, pre, imagem): normalizado e '
        'resultados iguais', () {
      final r = Random(7);
      var compared = 0;
      for (var round = 0; round < 600; round++) {
        final t = _rt(_randomBody(r));
        for (final (foldCase, foldDiacritics) in _modes) {
          final why = '${t.text} $foldCase/$foldDiacritics';
          final normalized = normalizeForSearch(
            t.text,
            kFoldTable,
            foldCase: foldCase,
            foldDiacritics: foldDiacritics,
            isBlockBreak: t.isBlockBreak,
          );
          _expectSame(
            normalized,
            normalizeForSearchReference(
              t.text,
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
              isBlockBreak: t.isBlockBreak,
            ),
            why,
          );
          for (var q = 0; q < 4; q++) {
            final query = normalizeQuery(
              _randomQuery(r, t.text),
              kFoldTable,
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
            );
            final limit = 1 + r.nextInt(6);
            final actual = searchChapter(t, normalized, query, limit: limit);
            final expected = searchChapterReference(
              t,
              normalized,
              query,
              limit: limit,
            );
            expect(actual.matches, expected.matches, reason: '$why "$query"');
            expect(actual.more, expected.more, reason: '$why "$query"');
            compared += expected.matches.length;
          }
        }
      }
      // Controle positivo: a comparação viu resultados de verdade.
      expect(compared, greaterThan(1000));
    });

    test('consulta no fim, maior que o texto, repetida e sobreposta', () {
      final t = _rt('<p>aaaa ana banana ß ss</p><p>fim</p>');
      final n = normalizeForSearch(
        t.text,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
        isBlockBreak: t.isBlockBreak,
      );
      for (final query in [
        'a', 'aa', 'aaa', 'ana', 'nana', 'ss', 's', 'fim', 'im', 'm', //
        'aaaa ana banana ss ss\u0000fim', 'aaaa ana banana ss ss\u0000fimx', //
        'x', 'banana ss ss',
      ]) {
        for (final limit in [1, 2, 100]) {
          final actual = searchChapter(t, n, query, limit: limit);
          final expected = searchChapterReference(t, n, query, limit: limit);
          expect(actual.matches, expected.matches, reason: query);
          expect(actual.more, expected.more, reason: query);
        }
      }
      // Controle positivo: casa até o fim do texto normalizado.
      expect(searchChapter(t, n, 'fim', limit: 9).matches, hasLength(1));
      expect(searchChapter(t, n, 'aa', limit: 9).matches, hasLength(2));
    });
  });
}
