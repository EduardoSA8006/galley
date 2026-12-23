import 'css_value.dart';

/// Texto do número [n] no estilo de contador [style] (id em
/// [CssKeywords]), sem o ponto dos marcadores de lista: `disc` `•`,
/// `circle` `◦`, `square` `▪`, `lower/upper-alpha|latin`,
/// `lower/upper-roman`; `none` → vazio; os demais (e alfabético ou romano
/// fora da faixa) → decimal.
String counterText(int style, int n) => switch (style) {
  CssKeywords.none => '',
  CssKeywords.disc => '•',
  CssKeywords.circle => '◦',
  CssKeywords.square => '▪',
  CssKeywords.lowerAlpha || CssKeywords.lowerLatin when n > 0 => _alpha(n),
  CssKeywords.upperAlpha ||
  CssKeywords.upperLatin when n > 0 => _alpha(n).toUpperCase(),
  CssKeywords.lowerRoman when n > 0 && n < 4000 => _roman(n).toLowerCase(),
  CssKeywords.upperRoman when n > 0 && n < 4000 => _roman(n),
  _ => '$n',
};

String _alpha(int n) {
  final out = <int>[];
  var v = n;
  while (v > 0) {
    v--;
    out.add(0x61 + v % 26);
    v ~/= 26;
  }
  return String.fromCharCodes(out.reversed);
}

String _roman(int n) {
  const values = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const symbols = [
    'M',
    'CM',
    'D',
    'CD',
    'C',
    'XC',
    'L',
    'XL',
    'X',
    'IX',
    'V',
    'IV',
    'I',
  ];
  final out = StringBuffer();
  var v = n;
  for (var i = 0; i < values.length; i++) {
    while (v >= values[i]) {
      out.write(symbols[i]);
      v -= values[i];
    }
  }
  return out.toString();
}
