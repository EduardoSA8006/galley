import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../domain/cascade.dart';
import '../domain/css_value.dart';
import '../domain/properties.dart';
import '../domain/stylesheet.dart';

/// Atributos de apresentação do HTML antigo (`align`, `valign` e
/// `font size`) como declarações CSS, para a camada da cascata entre a
/// folha padrão e as do livro (HTML §15.3).
///
/// `null` se [tree] não tem nenhum elemento XHTML que os lê ou nenhum dos
/// nomes de atributo: o documento comum não paga nada por elemento. As
/// declarações são constantes, então o mesmo par atributo-valor dá sempre
/// os mesmos objetos e os conjuntos de estilo continuam compartilhados.
/// Valor inválido é ignorado.
HintsOf? presentationalHints(DocumentTree tree) {
  final names = tree.names;
  // Primeiro só os nomes de atributo, que quase nenhum capítulo tem; o
  // comprimento descarta os outros sem tocar no texto.
  var alignIds = const <int>[];
  var valignIds = const <int>[];
  var sizeIds = const <int>[];
  for (var id = 0; id < names.length; id++) {
    final local = names.localNameOf(id);
    final length = local.length;
    if (length < 4 || length > 6) continue;
    if (names.namespaceOf(id) != Namespaces.none) continue;
    // Como os nomes de tipo do CSS, sem diferença de caixa.
    switch (asciiLower(local)) {
      case 'align':
        alignIds = [...alignIds, id];
      case 'valign':
        valignIds = [...valignIds, id];
      case 'size':
        sizeIds = [...sizeIds, id];
    }
  }
  if (alignIds.isEmpty && valignIds.isEmpty && sizeIds.isEmpty) return null;

  final targets = List<_Target?>.filled(names.length, null);
  var any = false;
  for (var id = 0; id < names.length; id++) {
    if (names.namespaceOf(id) != Namespaces.xhtml) continue;
    final target = _targets[asciiLower(names.localNameOf(id))];
    final reads = switch (target) {
      null => false,
      _Target.font => sizeIds.isNotEmpty,
      _Target.cell => alignIds.isNotEmpty || valignIds.isNotEmpty,
      _Target.div || _Target.text => alignIds.isNotEmpty,
    };
    if (!reads) continue;
    targets[id] = target;
    any = true;
  }
  if (!any) return null;

  String? valueOf(int element, List<int> ids) {
    if (ids.isEmpty) return null;
    if (ids.length == 1) return tree.attributeById(element, ids.first);
    // `ALIGN` e `align` no capítulo: vale o primeiro do elemento.
    for (final (:name, :value) in tree.attributesOf(element)) {
      if (ids.contains(name)) return value;
    }
    return null;
  }

  return (element) {
    final target = targets[tree.nameOf(element)];
    if (target == null) return null;
    if (target == _Target.font) return _fontSize(valueOf(element, sizeIds));
    final align = _align(
      valueOf(element, alignIds),
      middle: target != _Target.text,
      absmiddle: target == _Target.cell,
    );
    if (target != _Target.cell) return align;
    final valign = _valign(valueOf(element, valignIds));
    if (align == null) return valign;
    return valign == null ? align : [...align, ...valign];
  };
}

/// O que cada elemento lê.
enum _Target {
  /// Célula, linha e grupo de linhas: `align` (com `middle` e `absmiddle`)
  /// e `valign`.
  cell,

  /// `div`: `align` (com `middle`).
  div,

  /// Parágrafo e título: `align`.
  text,

  /// `font`: `size`.
  font,
}

const Map<String, _Target> _targets = {
  'td': _Target.cell,
  'th': _Target.cell,
  'tr': _Target.cell,
  'thead': _Target.cell,
  'tbody': _Target.cell,
  'tfoot': _Target.cell,
  'div': _Target.div,
  'p': _Target.text,
  'h1': _Target.text,
  'h2': _Target.text,
  'h3': _Target.text,
  'h4': _Target.text,
  'h5': _Target.text,
  'h6': _Target.text,
  'font': _Target.font,
};

/// Maior valor de `align` e `valign` que vale a pena comparar (`absmiddle`).
const int _longestKeyword = 9;

List<Declaration>? _align(
  String? value, {
  required bool middle,
  required bool absmiddle,
}) {
  if (value == null || value.length > _longestKeyword) return null;
  return switch (asciiLower(value)) {
    'left' => const [
      Declaration(PropertyId.textAlign, CssKeyword(CssKeywords.left)),
    ],
    'right' => const [
      Declaration(PropertyId.textAlign, CssKeyword(CssKeywords.right)),
    ],
    'center' => _center,
    'middle' when middle => _center,
    'absmiddle' when absmiddle => _center,
    'justify' => const [
      Declaration(PropertyId.textAlign, CssKeyword(CssKeywords.justify)),
    ],
    _ => null,
  };
}

const List<Declaration> _center = [
  Declaration(PropertyId.textAlign, CssKeyword(CssKeywords.center)),
];

List<Declaration>? _valign(String? value) {
  if (value == null || value.length > _longestKeyword) return null;
  return switch (asciiLower(value)) {
    'top' => const [
      Declaration(PropertyId.verticalAlign, CssKeyword(CssKeywords.top)),
    ],
    'middle' => const [
      Declaration(PropertyId.verticalAlign, CssKeyword(CssKeywords.middle)),
    ],
    'bottom' => const [
      Declaration(PropertyId.verticalAlign, CssKeyword(CssKeywords.bottom)),
    ],
    'baseline' => const [
      Declaration(PropertyId.verticalAlign, CssKeyword(CssKeywords.baseline)),
    ],
    _ => null,
  };
}

/// `size` de `font` (HTML, "rules for parsing a legacy font size"): `+N` e
/// `-N` somam a 3, e o resultado fica entre 1 e 7.
List<Declaration>? _fontSize(String? value) {
  if (value == null) return null;
  var i = _skipSpace(value);
  final sign = i < value.length ? value.codeUnitAt(i) : 0;
  final relative = sign == 0x2B || sign == 0x2D;
  if (relative) i++;
  final start = i;
  var n = 0;
  for (; i < value.length && _isDigit(value.codeUnitAt(i)); i++) {
    // Acima de 9 o resultado já é um dos extremos.
    if (n < 10) n = n * 10 + value.codeUnitAt(i) - 0x30;
  }
  if (i == start) return null;
  if (relative) n = sign == 0x2B ? 3 + n : 3 - n;
  return _fontSizes[n.clamp(1, 7) - 1];
}

const List<List<Declaration>> _fontSizes = [
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.xSmall))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.small))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.medium))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.large))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.xLarge))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.xxLarge))],
  [Declaration(PropertyId.fontSize, CssKeyword(CssKeywords.xxxLarge))],
];

/// Comprimento de um atributo do HTML, em px ou `%` (HTML, "rules for
/// parsing dimension values"): dígitos, com casas ou não, e `%` opcional; o
/// que vier depois é ignorado. `null` se vazio, negativo ou ilegível.
CssLengthSpec? parseLegacyDimension(String text) {
  final start = _skipSpace(text);
  var i = start;
  while (i < text.length && _isDigit(text.codeUnitAt(i))) {
    i++;
  }
  if (i == start) return null;
  // `12.` vale 12, e `12.%`, 12%: o ponto sem casas é pulado.
  if (i < text.length && text.codeUnitAt(i) == 0x2E) {
    i++;
    while (i < text.length && _isDigit(text.codeUnitAt(i))) {
      i++;
    }
  }
  // Dígitos demais dão infinito: o limite vale também para ele.
  final value = double.parse(text.substring(start, i))
      .clamp(0.0, kCssMaxMagnitude);
  return i < text.length && text.codeUnitAt(i) == 0x25
      ? CssLengthSpec(percent: value)
      : CssLengthSpec(px: value);
}

int _skipSpace(String s) {
  var i = 0;
  while (i < s.length) {
    switch (s.codeUnitAt(i)) {
      case 0x20 || 0x09 || 0x0A || 0x0C || 0x0D:
        i++;
      default:
        return i;
    }
  }
  return i;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
