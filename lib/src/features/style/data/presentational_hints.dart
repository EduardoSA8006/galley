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
  final alignIds = <int>[];
  final valignIds = <int>[];
  final sizeIds = <int>[];
  final targets = <int, _Target>{};
  for (var id = 0; id < names.length; id++) {
    // Como os nomes de tipo do CSS, sem diferença de caixa.
    final local = asciiLower(names.localNameOf(id));
    switch (names.namespaceOf(id)) {
      case Namespaces.none:
        switch (local) {
          case 'align':
            alignIds.add(id);
          case 'valign':
            valignIds.add(id);
          case 'size':
            sizeIds.add(id);
        }
      case Namespaces.xhtml:
        final target = _targets[local];
        if (target != null) targets[id] = target;
    }
  }
  targets.removeWhere(
    (_, target) => switch (target) {
      _Target.font => sizeIds.isEmpty,
      _Target.cell => alignIds.isEmpty && valignIds.isEmpty,
      _Target.div || _Target.text => alignIds.isEmpty,
    },
  );
  if (targets.isEmpty) return null;

  String? valueOf(int element, List<int> ids) {
    for (final id in ids) {
      final value = tree.attributeById(element, id);
      if (value != null) return value;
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
    );
    if (target != _Target.cell) return align;
    final valign = _valign(valueOf(element, valignIds));
    if (align == null) return valign;
    return valign == null ? align : [...align, ...valign];
  };
}

/// O que cada elemento lê.
enum _Target {
  /// Célula, linha e grupo de linhas: `align` (com `middle`) e `valign`.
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

/// Maior valor de `align` e `valign` que vale a pena comparar (`baseline`).
const int _longestKeyword = 8;

List<Declaration>? _align(String? value, {required bool middle}) {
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
