import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/style/data/css_tokenizer.dart';

List<CssTokenType> types(String s) =>
    tokenizeCss(s).map((t) => t.type).toList();

CssToken one(String s) {
  final t = tokenizeCss(s);
  expect(t, hasLength(1), reason: s);
  return t.single;
}

void main() {
  group('tokenizeCss', () {
    test('regra simples', () {
      expect(types('a{color:red}'), [
        CssTokenType.ident,
        CssTokenType.leftBrace,
        CssTokenType.ident,
        CssTokenType.colon,
        CssTokenType.ident,
        CssTokenType.rightBrace,
      ]);
    });

    test('números', () {
      var t = one('12');
      expect((t.type, t.number, t.isInteger), (CssTokenType.number, 12, true));
      t = one('+.5e1');
      expect((t.number, t.isInteger), (5.0, false));
      t = one('10%');
      expect((t.type, t.number), (CssTokenType.percentage, 10));
      t = one('1e3px');
      expect((t.type, t.number, t.unit), (CssTokenType.dimension, 1000, 'px'));
      expect(one('1EM').unit, 'EM');
      t = one('-1.5em');
      expect((t.number, t.unit), (-1.5, 'em'));
    });

    test('sinal explícito do número', () {
      expect(one('+5').hasSign, isTrue);
      expect(one('-5').hasSign, isTrue);
      expect(one('5').hasSign, isFalse);
      expect(one('+2n').hasSign, isTrue);
      expect(one('2n').hasSign, isFalse);
      expect(one('-1%').hasSign, isTrue);
    });

    test('strings e escapes', () {
      expect(one(r'"a\62 c"').value, 'abc');
      expect(one("'a\\\nb'").value, 'ab');
      expect(tokenizeCss('"ab\ncd"').first.type, CssTokenType.badString);
      final t = one(r'\31 0');
      expect((t.type, t.value), (CssTokenType.ident, '10'));
      expect(one(r'"\0"').value, '�');
      expect(one(r'"\110000"').value, '�');
      expect(one(r'"\D800"').value, '�');
    });

    test('nomes com e sem escape (corte direto e caminho com buffer)', () {
      // Sem escape: corte direto do texto.
      var t = one('abc-_9é');
      expect(
        (t.type, t.value, t.start, t.end),
        (CssTokenType.ident, 'abc-_9é', 0, 7),
      );
      // Escape no meio.
      t = one(r'a\62 c');
      expect((t.type, t.value), (CssTokenType.ident, 'abc'));
      // Escape no fim.
      t = one(r'ab\63');
      expect((t.type, t.value), (CssTokenType.ident, 'abc'));
      // Escape de caractere comum seguido de mais nome.
      expect(one(r'a\.b').value, 'a.b');
      // Barra sem escape válido (antes de nova linha) termina o nome.
      expect(types('ab\\\n').first, CssTokenType.ident);
      expect(tokenizeCss('ab\\\n').first.value, 'ab');
      // Função, at-keyword e hash passam pelo mesmo caminho.
      t = tokenizeCss(r'f\6f o(').single;
      expect((t.type, t.value), (CssTokenType.function, 'foo'));
      t = one(r'@me\64 ia');
      expect((t.type, t.value), (CssTokenType.atKeyword, 'media'));
      t = one(r'#i\64');
      expect((t.type, t.value, t.isIdHash), (CssTokenType.hash, 'id', true));
      t = one('#abc');
      expect((t.type, t.value), (CssTokenType.hash, 'abc'));
    });

    test('url', () {
      final t = one('url( a.png )');
      expect((t.type, t.value), (CssTokenType.url, 'a.png'));
      expect(tokenizeCss('url(a b)').first.type, CssTokenType.badUrl);
      expect(types('url("a.png")'), [
        CssTokenType.function,
        CssTokenType.string,
        CssTokenType.rightParen,
      ]);
      expect(one('URL(x)').type, CssTokenType.url);
    });

    test('hash, cdo, cdc, comentário, NUL', () {
      expect(one('#id').isIdHash, isTrue);
      expect(one('#1a').isIdHash, isFalse);
      expect(types('<!-- -->'), [
        CssTokenType.cdo,
        CssTokenType.whitespace,
        CssTokenType.cdc,
      ]);
      expect(tokenizeCss('/* x'), isEmpty);
      final t = one('\u0000');
      expect((t.type, t.value), (CssTokenType.ident, '�'));
    });

    test('at-keyword, função e delim', () {
      expect(one('@media').value, 'media');
      expect(one('rgb(').type, CssTokenType.function);
      expect(one('@').type, CssTokenType.delim);
      expect(one('!').value, '!');
    });

    test('offsets valem no texto pré-processado', () {
      final src = 'a\r\nb';
      expect(preprocessCss(src), 'a\nb');
      final t = tokenizeCss(src);
      expect(t.map((e) => (e.start, e.end)), [(0, 1), (1, 2), (2, 3)]);
      expect(preprocessCss('a\fb\rc\u0000'), 'a\nb\nc�');
      expect(preprocessCss('x'), same('x'));
    });

    test('entradas de 1 MiB sem fim são lineares', () {
      const mib = 1024 * 1024;
      for (final src in [
        '"${'a' * mib}',
        '/*${'a' * mib}',
        r'\' * mib,
        'url(${'a' * mib}',
      ]) {
        final sw = Stopwatch()..start();
        tokenizeCss(src);
        expect(sw.elapsedMilliseconds, lessThan(2000));
      }
    });
  });

  group('CssToken', () {
    // A fábrica escolhe a representação; os getters têm de devolver
    // exatamente o que foi dado, em toda combinação de campos.
    test('toda combinação de campos volta igual pelos getters', () {
      var n = 0;
      for (final type in CssTokenType.values) {
        for (final value in ['', 'abc']) {
          // NaN e 1e400 (infinito) também têm de voltar como vieram.
          for (final number in [0.0, -0.0, 1.5, -2.0, double.nan, 1e400]) {
            for (final unit in ['', 'Em']) {
              for (var flags = 0; flags < 8; flags++) {
                final isInteger = flags & 1 != 0;
                final hasSign = flags & 2 != 0;
                final isIdHash = flags & 4 != 0;
                final t = CssToken(
                  type,
                  3,
                  9,
                  value: value,
                  number: number,
                  isInteger: isInteger,
                  unit: unit,
                  isIdHash: isIdHash,
                  hasSign: hasSign,
                );
                final what = '$type "$value" $number "$unit" $flags';
                expect(t.type, type, reason: what);
                expect((t.start, t.end), (3, 9), reason: what);
                expect(t.value, value, reason: what);
                if (number.isNaN) {
                  expect(t.number.isNaN, isTrue, reason: what);
                } else {
                  expect(t.number, number, reason: what);
                }
                expect(t.number.isNegative, number.isNegative, reason: what);
                expect(t.unit, unit, reason: what);
                expect(t.isInteger, isInteger, reason: what);
                expect(t.hasSign, hasSign, reason: what);
                expect(t.isIdHash, isIdHash, reason: what);
                n++;
              }
            }
          }
        }
      }
      expect(n, CssTokenType.values.length * 2 * 6 * 2 * 8);
    });

    test('padrões sem argumentos opcionais', () {
      final t = CssToken(CssTokenType.whitespace, 0, 1);
      expect(
        (t.value, t.number, t.unit, t.isInteger, t.hasSign, t.isIdHash),
        ('', 0, '', false, false, false),
      );
      // Number sem número dado continua um number com 0.
      final z = CssToken(CssTokenType.number, 0, 1);
      expect((z.type, z.number, z.isInteger), (CssTokenType.number, 0, false));
    });

    test('tokens do tokenizador: hash, dimension com sinal, delim', () {
      final h = one('#a1');
      expect((h.type, h.value, h.isIdHash), (CssTokenType.hash, 'a1', true));
      final g = one('#1a');
      expect((g.value, g.isIdHash), ('1a', false));
      final d = one('-3Em');
      expect(
        (d.type, d.number, d.unit, d.isInteger, d.hasSign),
        (CssTokenType.dimension, -3.0, 'Em', true, true),
      );
      final p = one('+0%');
      expect(
        (p.type, p.number, p.hasSign, p.unit),
        (CssTokenType.percentage, 0.0, true, ''),
      );
      // 1e400 estoura o double: o tokenizador limita ao maior finito, e o
      // token o guarda sem perder o tipo.
      final big = one('1e400');
      expect(
        (big.type, big.number, big.isInteger),
        (CssTokenType.number, double.maxFinite, false),
      );
      final x = one('!');
      expect((x.type, x.value), (CssTokenType.delim, '!'));
    });
  });
}
