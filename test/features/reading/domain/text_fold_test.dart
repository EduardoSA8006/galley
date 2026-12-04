import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/text_fold.dart';

/// Dobra [s] unidade a unidade com a tabela gerada.
String _fold(
  String s, {
  bool foldCase = true,
  bool foldDiacritics = true,
  FoldTable? table,
}) {
  final t = table ?? kFoldTable;
  final out = StringBuffer();
  for (final unit in s.codeUnits) {
    final r = t.foldUnit(
      unit,
      foldCase: foldCase,
      foldDiacritics: foldDiacritics,
    );
    out.write(r ?? String.fromCharCode(unit));
  }
  return out.toString();
}

void main() {
  group('caixa e acentos ligados', () {
    final casos = <String, String>{
      'ação': 'acao',
      'straße': 'strasse',
      'ﬁm': 'fim',
      'ΆΝΘΡΩΠΟΣ': 'ανθρωποσ',
      'ς': 'σ',
      'ёлка': 'елка',
      'йод': 'йод',
      'ЙОД': 'йод',
      'İ': 'i',
      'كِتَاب': 'كتاب',
      'שָׁלוֹם': 'שלום',
      'שּׁ': 'ש',
      'ã': 'a',
      'ᾇ': 'α',
    };
    casos.forEach((entrada, esperado) {
      test('$entrada → $esperado', () {
        expect(_fold(entrada), esperado);
      });
    });
  });

  group('opções', () {
    test('só caixa: Ação → ação decomposto', () {
      expect(_fold('Ação', foldDiacritics: false), 'ação');
    });

    test('só acento: Ação → Acao', () {
      expect(_fold('Ação', foldCase: false), 'Acao');
    });

    test('nenhuma das duas: ligadura expande, ß fica', () {
      expect(_fold('ﬁ', foldCase: false, foldDiacritics: false), 'fi');
      expect(_fold('ß', foldCase: false, foldDiacritics: false), 'ß');
    });

    test('ã NFC e a + U+0303 dão a mesma saída, em toda combinação', () {
      for (final c in [true, false]) {
        for (final d in [true, false]) {
          expect(
            _fold('ã', foldCase: c, foldDiacritics: d),
            _fold('ã', foldCase: c, foldDiacritics: d),
          );
        }
      }
    });

    test('ᾇ decompõe em 4 unidades', () {
      final r = kFoldTable.foldUnit(
        0x1F87,
        foldCase: false,
        foldDiacritics: false,
      );
      expect(r, 'ᾇ');
      expect(
        kFoldTable.foldUnit(0x1F87, foldCase: true, foldDiacritics: false),
        'ἇι',
      );
    });

    test('inalterado devolve null; marca removida devolve vazio', () {
      expect(
        kFoldTable.foldUnit(0x61, foldCase: true, foldDiacritics: true),
        isNull,
      );
      expect(
        kFoldTable.foldUnit(0x0301, foldCase: true, foldDiacritics: true),
        '',
      );
      expect(
        kFoldTable.foldUnit(0x0301, foldCase: true, foldDiacritics: false),
        isNull,
      );
      // Fora das faixas (CJK): inalterado.
      expect(
        kFoldTable.foldUnit(0x4E2D, foldCase: true, foldDiacritics: true),
        isNull,
      );
    });
  });

  test('FoldTable.decode lê o formato de registros', () {
    // Caixa: A → a; seção "sempre" (depois de U+0000): ﬀ → ff.
    // Base: é → e. Decomposição: é → e + U+0301.
    final t = FoldTable.decode('A1a\u0000ﬀ2ff', 'é1é0', 'é2é');
    expect(_fold('Aéﬀ', table: t), 'aeff');
    expect(_fold('Aé', table: t, foldDiacritics: false), 'aé');
    expect(_fold('Aé', table: t, foldCase: false), 'Ae');
  });
}
