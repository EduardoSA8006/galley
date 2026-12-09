import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/language_tables.dart';
import 'package:galley/src/features/container/domain/metadata/language_tag.dart';

void main() {
  group('normalizeLanguageTag', () {
    test('normaliza a caixa e o separador', () {
      expect(normalizeLanguageTag('pt_BR'), 'pt-BR');
      expect(normalizeLanguageTag('pt-br'), 'pt-BR');
      expect(normalizeLanguageTag('en-us'), 'en-US');
      expect(normalizeLanguageTag('zh-hant-tw'), 'zh-Hant-TW');
      expect(normalizeLanguageTag('  pt-BR '), 'pt-BR');
    });

    test('converte três letras quando há equivalente de duas', () {
      expect(normalizeLanguageTag('eng'), 'en');
      expect(normalizeLanguageTag('por'), 'pt');
      expect(normalizeLanguageTag('jpn'), 'ja');
      expect(normalizeLanguageTag('fre'), 'fr');
      expect(normalizeLanguageTag('fra'), 'fr');
      expect(normalizeLanguageTag('ger'), 'de');
      expect(normalizeLanguageTag('deu'), 'de');
      expect(normalizeLanguageTag('chi'), 'zh');
      expect(normalizeLanguageTag('zho'), 'zh');
      expect(normalizeLanguageTag('por-br'), 'pt-BR');
    });

    test('mantém o que já é válido', () {
      expect(normalizeLanguageTag('pt'), 'pt');
      expect(normalizeLanguageTag('es-419'), 'es-419');
      expect(normalizeLanguageTag('haw'), 'haw');
      expect(normalizeLanguageTag('de-DE-1996'), 'de-DE-1996');
      expect(normalizeLanguageTag('en-u-ca-gregory'), 'en-u-ca-gregory');
      expect(normalizeLanguageTag('en-x-Priv'), 'en-x-priv');
      expect(normalizeLanguageTag('zh-cmn-Hans-CN'), 'zh-cmn-Hans-CN');
    });

    test('rejeita o inválido', () {
      for (final raw in [
        'x-klingon',
        'und',
        'UND',
        'Português',
        '',
        '  ',
        'xx_YY',
        'pt--BR',
        'e',
        'pt-',
        'pt-B',
        'pt-BR-BR-BR-x',
      ]) {
        expect(normalizeLanguageTag(raw), isNull, reason: raw);
      }
    });
  });

  group('languagesView', () {
    test('usa o idioma do package quando nenhum vale', () {
      expect(languagesView(['Português'], 'pt-BR'), ['pt-BR']);
      expect(languagesView([], 'pt_br'), ['pt-BR']);
    });

    test('ignora o package quando algum idioma vale', () {
      expect(languagesView(['en'], 'pt-BR'), ['en']);
    });

    test('tira repetidos mantendo a ordem', () {
      expect(languagesView(['pt', 'por', 'pt-br'], null), ['pt', 'pt-BR']);
    });

    test('vazio quando nada vale', () {
      expect(languagesView([], 'xx'), isEmpty);
      expect(languagesView(['und'], null), isEmpty);
    });
  });

  group('debugSetLanguageTables', () {
    tearDown(debugSetLanguageTables);

    test('troca e restaura as tabelas', () {
      expect(normalizeLanguageTag('xx'), isNull);
      debugSetLanguageTables(iso639_1: {...kIso639_1, 'xx'});
      expect(normalizeLanguageTag('xx'), 'xx');
      debugSetLanguageTables();
      expect(normalizeLanguageTag('xx'), isNull);
    });

    test('troca o mapa de três letras', () {
      debugSetLanguageTables(iso639_2To1: {'zzz': 'pt'});
      expect(normalizeLanguageTag('zzz'), 'pt');
      expect(normalizeLanguageTag('eng'), 'eng');
    });
  });

  test('tabelas const têm o tamanho esperado', () {
    expect(kIso639_1, hasLength(184));
    expect(kIso639_2To1.values.toSet().difference(kIso639_1), isEmpty);
  });
}
