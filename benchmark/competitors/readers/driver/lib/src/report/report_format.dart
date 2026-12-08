// Formatação do relatório (pt-BR): números com vírgula, tabelas Markdown e
// rótulos. Nada aqui imprime NaN ou ∞: valor não finito vira "—".

/// Marcador de ausência.
const String dash = '—';

/// Sinal de menos tipográfico (U+2212), o mesmo das frases.
const String minus = '−';

/// Número com [decimals] casas e vírgula decimal; não finito → [dash].
String fmtNum(double x, {int decimals = 1}) =>
    x.isFinite ? x.toStringAsFixed(decimals).replaceAll('.', ',') : dash;

/// Número com até [decimals] casas, sem zeros à direita (`1,32`, `0,758`).
String fmtTrim(double x, {int decimals = 3}) {
  if (!x.isFinite) return dash;
  var s = x.toStringAsFixed(decimals);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s.replaceAll('.', ',');
}

/// Inteiro com separador de milhar (`1.234.567`).
String fmtInt(num x) {
  if (!x.isFinite) return dash;
  final neg = x < 0;
  final s = x.abs().round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${neg ? minus : ''}$b';
}

/// Número com sinal explícito (`+1,2`, `−0,3`, `0,0`).
String fmtSigned(double x, {int decimals = 1}) {
  if (!x.isFinite) return dash;
  final s = decimals == 0
      ? fmtInt(x.abs())
      : fmtNum(x.abs(), decimals: decimals);
  final zero = double.parse(x.abs().toStringAsFixed(decimals)) == 0;
  if (zero) return s;
  return x < 0 ? '$minus$s' : '+$s';
}

/// Valor com a unidade do `runs.csv` (`ms`, `kB`, `pp` → `%`, ...).
String fmtValue(double x, String unit) {
  switch (unit) {
    case 'ms':
      return fmtNum(x);
    case 'pp':
      return '${fmtNum(x)}%';
    case 'kB':
    case 'bytes':
    case 'px':
      return fmtInt(x);
    case 'fraction':
      return fmtNum(x, decimals: 2);
    default:
      return fmtNum(x);
  }
}

/// Sufixo de unidade para o título da tabela.
String unitLabel(String unit) => switch (unit) {
  'pp' => '%',
  '' => '',
  _ => unit,
};

/// Escapa o texto de uma célula Markdown.
String mdCell(String s) => s.replaceAll('|', r'\|').replaceAll('\n', ' ');

/// Tabela Markdown.
String mdTable(List<String> header, List<List<String>> rows) {
  final b = StringBuffer()
    ..writeln('| ${header.map(mdCell).join(' | ')} |')
    ..writeln('| ${header.map((_) => '---').join(' | ')} |');
  for (final r in rows) {
    if (r.length != header.length) {
      throw ArgumentError('linha com ${r.length} colunas (${header.length})');
    }
    b.writeln('| ${r.map(mdCell).join(' | ')} |');
  }
  return b.toString();
}

/// Motivo curto (`sem-quadro-estavel: 2` → `sem-quadro-estavel`).
String reasonKeyOf(String reason) => reason.split(':').first.trim();
