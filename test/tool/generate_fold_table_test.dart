import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/text_fold.dart';

import '../../tool/unicode_fold/generate_fold_table.dart';

/// Trecho de `UnicodeData.txt` 16.0.0.
const String _unicodeData = '''
00C7;LATIN CAPITAL LETTER C WITH CEDILLA;Lu;0;L;0043 0327;;;;N;LATIN CAPITAL LETTER C CEDILLA;;;00E7;
00DF;LATIN SMALL LETTER SHARP S;Ll;0;L;;;;;N;;;1E9E;;1E9E
00E7;LATIN SMALL LETTER C WITH CEDILLA;Ll;0;L;0063 0327;;;;N;LATIN SMALL LETTER C CEDILLA;;00C7;;00C7
0306;COMBINING BREVE;Mn;230;NSM;;;;;N;NON-SPACING SHORT;;;;
0327;COMBINING CEDILLA;Mn;202;NSM;;;;;N;NON-SPACING CEDILLA;;;;
0623;ARABIC LETTER ALEF WITH HAMZA ABOVE;Lo;0;AL;0627 0654;;;;N;ARABIC LETTER HAMZAH ON ALEF;;;;
0627;ARABIC LETTER ALEF;Lo;0;AL;;;;;N;;;;;
0654;ARABIC HAMZA ABOVE;Mn;230;NSM;;;;;N;;;;;
03C2;GREEK SMALL LETTER FINAL SIGMA;Ll;0;L;;;;;N;;;03A3;;03A3
0419;CYRILLIC CAPITAL LETTER SHORT I;Lu;0;L;0418 0306;;;;N;CYRILLIC CAPITAL LETTER SHORT II;;;0439;
0439;CYRILLIC SMALL LETTER SHORT I;Ll;0;L;0438 0306;;;;N;CYRILLIC SMALL LETTER SHORT II;;0419;;0419
FB01;LATIN SMALL LIGATURE FI;Ll;0;L;<compat> 0066 0069;;;;N;;;;;
''';

/// Trecho de `CaseFolding.txt` 16.0.0.
const String _caseFolding = '''
# comentário
00C7; C; 00E7; # LATIN CAPITAL LETTER C WITH CEDILLA
00DF; F; 0073 0073; # LATIN SMALL LETTER SHARP S
03C2; C; 03C3; # GREEK SMALL LETTER FINAL SIGMA
0419; C; 0439; # CYRILLIC CAPITAL LETTER SHORT I
1E9E; F; 0073 0073; # LATIN CAPITAL LETTER SHARP S
1E9E; S; 00DF; # LATIN CAPITAL LETTER SHARP S
FB01; F; 0066 0069; # LATIN SMALL LIGATURE FI
''';

void main() {
  final data = buildFoldData(_unicodeData, _caseFolding);
  final table = FoldTable.decode(
    data.caseData,
    data.baseData,
    data.decompositionData,
  );
  String? fold(int unit, {bool c = false, bool d = false}) =>
      table.foldUnit(unit, foldCase: c, foldDiacritics: d);

  test('ç: base c, decomposição c + U+0327', () {
    expect(fold(0xE7, d: true), 'c');
    expect(fold(0xE7), 'ç');
  });

  test('marcas Mn das faixas viram vazio na base', () {
    expect(fold(0x0327, d: true), '');
    expect(fold(0x0306, d: true), '');
  });

  test('й/Й sem registro de base, mas com decomposição e caixa', () {
    expect(fold(0x439, d: true), isNull);
    expect(fold(0x419, d: true), isNull);
    expect(fold(0x419, c: true, d: true), 'й');
    expect(fold(0x439), 'й');
  });

  test('caixa C + F: ß → ss, ẞ → ss (F vence S), ς → σ', () {
    expect(fold(0xDF, c: true), 'ss');
    expect(fold(0x1E9E, c: true), 'ss');
    expect(fold(0x3C2, c: true), 'σ');
    expect(fold(0xDF), isNull);
  });

  test('أ: base ا, decomposição ا + U+0654; a marca solta sai', () {
    expect(fold(0x623, d: true), '\u0627');
    expect(fold(0x623), '\u0627\u0654');
    expect(fold(0x654, d: true), '');
  });

  test('letra decomponível com marca removida fora das faixas: falha', () {
    // U+0628 fora das faixas, com decomposição em U+0654 (fictícia).
    const ud =
        '0628;FAKE;Lo;0;AL;0627 0654;;;;N;;;;;\n'
        '0654;ARABIC HAMZA ABOVE;Mn;230;NSM;;;;;N;;;;;\n';
    expect(() => buildFoldData(ud, ''), throwsStateError);
  });

  test('ﬁ → fi na seção "sempre"', () {
    expect(fold(0xFB01), 'fi');
    expect(fold(0xFB01, c: true, d: true), 'fi');
    final sep = data.caseData.indexOf('\u0000');
    expect(sep, greaterThanOrEqualTo(0));
    expect(data.caseData.substring(sep + 1), 'ﬁ2fi');
    expect(data.caseData.substring(0, sep), isNot(contains('ﬁ')));
  });

  test('renderização: estável e igual ao arquivo commitado', () {
    final file = File('lib/src/features/reading/data/fold_table_data.dart');
    final committed = file.readAsStringSync();
    final header = RegExp(
      r'^// Unicode (\S+); SHA-1 das entradas: '
      r'UnicodeData\.txt ([0-9a-f]{40}), CaseFolding\.txt ([0-9a-f]{40})\.$',
      multiLine: true,
    ).firstMatch(committed)!;
    final rendered = renderFoldTableFile(
      unicodeVersion: header[1]!,
      unicodeDataSha1: header[2]!,
      caseFoldingSha1: header[3]!,
      data: (
        caseData: kCaseFoldData,
        baseData: kBaseFoldData,
        decompositionData: kDecompositionData,
      ),
    );
    expect(rendered, committed);
  });

  // Regeneração completa: só com as entradas do Unicode à mão
  // (`GALLEY_UNICODE_DIR=<dir com UnicodeData.txt e CaseFolding.txt>`).
  final dir = Platform.environment['GALLEY_UNICODE_DIR'];
  test('regenerar das entradas reproduz o arquivo commitado', () {
    final ud = File('$dir/UnicodeData.txt').readAsStringSync();
    final cf = File('$dir/CaseFolding.txt').readAsStringSync();
    final committed = File('lib/src/features/reading/data/fold_table_data.dart')
        .readAsStringSync();
    expect(generateFoldTableFile(ud, cf), committed);
  }, skip: dir == null ? 'sem GALLEY_UNICODE_DIR' : false);
}
