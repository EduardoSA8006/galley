import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../domain/cascade.dart';
import '../domain/css_value.dart';
import '../domain/properties.dart';
import '../domain/stylesheet.dart';

/// Atributos de apresentação do HTML antigo como declarações CSS, para a
/// camada da cascata entre a folha padrão e as do livro (HTML §15.3):
/// `align`, `valign`, `font size`, `border`, `cellpadding`, `cellspacing`,
/// `width` (tabela, célula, `col` e `img`) e `height` (`img`).
///
/// `null` se [tree] não tem nenhum elemento XHTML que os lê ou nenhum dos
/// nomes de atributo: o documento comum não paga nada por elemento. O mesmo
/// par atributo-valor dá sempre os mesmos objetos (constantes, ou guardados
/// por capítulo), então os conjuntos de estilo continuam compartilhados.
/// Valor inválido é ignorado.
HintsOf? presentationalHints(DocumentTree tree) {
  final names = tree.names;
  // Primeiro só os nomes de atributo, que quase nenhum capítulo tem.
  List<List<int>>? ids;
  for (var id = 0; id < names.length; id++) {
    final local = names.localNameOf(id);
    if (!_mayBeAttribute(local)) continue;
    if (names.namespaceOf(id) != Namespaces.none) continue;
    // Como os nomes de tipo do CSS, sem diferença de caixa.
    final attribute = switch (asciiLower(local)) {
      'align' => _Attribute.align,
      'valign' => _Attribute.valign,
      'size' => _Attribute.size,
      'width' => _Attribute.width,
      'height' => _Attribute.height,
      'border' => _Attribute.border,
      'cellpadding' => _Attribute.cellpadding,
      'cellspacing' => _Attribute.cellspacing,
      _ => null,
    };
    if (attribute == null) continue;
    ids ??= List.filled(_Attribute.values.length, const []);
    ids[attribute.index] = [...ids[attribute.index], id];
  }
  if (ids == null) return null;

  final targets = List<_Target?>.filled(names.length, null);
  var any = false;
  for (var id = 0; id < names.length; id++) {
    if (names.namespaceOf(id) != Namespaces.xhtml) continue;
    final target = _targets[asciiLower(names.localNameOf(id))];
    if (target == null) continue;
    // A linha e o grupo entram sempre: a célula passa por eles até a tabela.
    targets[id] = target;
    any = any || target.reads.any((a) => ids![a.index].isNotEmpty);
  }
  return any ? _HintReader(tree, ids, targets).of : null;
}

/// Se [name] pode ser um dos atributos lidos, pelo comprimento e pela
/// primeira letra: descarta quase todos os nomes sem comparar textos.
bool _mayBeAttribute(String name) {
  switch (name.length) {
    case 4:
      return name.codeUnitAt(0) | 0x20 == 0x73; // size
    case 5:
      final c = name.codeUnitAt(0) | 0x20;
      return c == 0x61 || c == 0x77; // align, width
    case 6:
      final c = name.codeUnitAt(0) | 0x20;
      return c == 0x62 || c == 0x68 || c == 0x76; // border, height, valign
    case 11:
      return name.codeUnitAt(0) | 0x20 == 0x63; // cellpadding, cellspacing
    default:
      return false;
  }
}

/// Os atributos lidos.
enum _Attribute {
  align,
  valign,
  size,
  width,
  height,
  border,
  cellpadding,
  cellspacing,
}

/// O que cada elemento lê.
enum _Target {
  /// `td` e `th`: `align` (com `middle` e `absmiddle`), `valign` e `width`;
  /// e, da tabela, `border` e `cellpadding`.
  cell([_Attribute.align, _Attribute.valign, _Attribute.width]),

  /// `tr`: `align` e `valign`, como na célula; e, da tabela com `border`, a
  /// cor da borda, que passa por ela até a célula.
  row([_Attribute.align, _Attribute.valign]),

  /// `thead`, `tbody` e `tfoot`: como a linha.
  group([_Attribute.align, _Attribute.valign]),

  /// `table`: `align` (a posição dela, não o texto), `width`, `border`,
  /// `cellpadding` (para as células) e `cellspacing`.
  table([
    _Attribute.align,
    _Attribute.width,
    _Attribute.border,
    _Attribute.cellpadding,
    _Attribute.cellspacing,
  ]),

  /// `col`: `width`.
  col([_Attribute.width]),

  /// `img`: `width` e `height`.
  image([_Attribute.width, _Attribute.height]),

  /// `div`: `align` (com `middle`).
  div([_Attribute.align]),

  /// Parágrafo e título: `align`.
  text([_Attribute.align]),

  /// `font`: `size`.
  font([_Attribute.size]);

  const _Target(this.reads);

  /// Atributos que o próprio elemento tem.
  final List<_Attribute> reads;
}

const Map<String, _Target> _targets = {
  'td': _Target.cell,
  'th': _Target.cell,
  'tr': _Target.row,
  'thead': _Target.group,
  'tbody': _Target.group,
  'tfoot': _Target.group,
  'table': _Target.table,
  'col': _Target.col,
  'img': _Target.image,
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

/// Lê os atributos de um capítulo.
final class _HintReader {
  _HintReader(this._tree, this._ids, this._targets)
    : _bordersRead = _ids[_Attribute.border.index].isNotEmpty,
      _cellsRead =
          _ids[_Attribute.border.index].isNotEmpty ||
          _ids[_Attribute.cellpadding.index].isNotEmpty;

  final DocumentTree _tree;

  /// Nomes de cada atributo (`ALIGN` e `align` são dois).
  final List<List<int>> _ids;

  /// Por nome de elemento.
  final List<_Target?> _targets;

  /// Se alguma tabela pode dar borda.
  final bool _bordersRead;

  /// Se alguma tabela pode dar borda ou `padding` às células.
  final bool _cellsRead;

  /// A última tabela procurada por uma célula e o que ela dá às suas.
  int _table = -1;
  List<Declaration>? _tableCells;
  bool _tableBordered = false;

  // Declarações com valor, uma por texto de atributo.
  final Map<String, List<Declaration>?> _widths = {};
  final Map<String, List<Declaration>?> _nonzeroWidths = {};
  final Map<String, List<Declaration>?> _paddings = {};
  final Map<String, List<Declaration>?> _spacings = {};
  final Map<int, List<Declaration>> _borders = {};
  final Map<(String?, String?), List<Declaration>?> _images = {};

  List<Declaration>? of(int element) {
    final target = _targets[_tree.nameOf(element)];
    if (target == null) return null;
    switch (target) {
      case _Target.font:
        return _fontSize(_valueOf(element, _Attribute.size));
      case _Target.image:
        return _image(element);
      case _Target.col:
        return _width(element, _widths, zero: true);
      case _Target.table:
        return _tableHints(element);
      case _Target.div || _Target.text:
        return _align(
          _valueOf(element, _Attribute.align),
          middle: target == _Target.div,
          absmiddle: false,
        );
      case _Target.row || _Target.group:
        return _join(
          _cellAlign(element),
          _bordersRead && _findTable(element) && _tableBordered
              ? _inheritedBorderColor
              : null,
        );
      case _Target.cell:
        return _join(
          _join(
            _cellAlign(element),
            _width(element, _nonzeroWidths, zero: false),
          ),
          _cellsRead && _findTable(element) ? _tableCells : null,
        );
    }
  }

  String? _valueOf(int element, _Attribute attribute) {
    final ids = _ids[attribute.index];
    if (ids.isEmpty) return null;
    if (ids.length == 1) return _tree.attributeById(element, ids.first);
    // `ALIGN` e `align` no capítulo: vale o primeiro do elemento.
    for (final (:name, :value) in _tree.attributesOf(element)) {
      if (ids.contains(name)) return value;
    }
    return null;
  }

  List<Declaration>? _cellAlign(int element) => _join(
    _align(_valueOf(element, _Attribute.align), middle: true, absmiddle: true),
    _valign(_valueOf(element, _Attribute.valign)),
  );

  /// `width` de tabela e célula, em que o `0` não vale, e de `col`.
  List<Declaration>? _width(
    int element,
    Map<String, List<Declaration>?> known, {
    required bool zero,
  }) {
    final text = _valueOf(element, _Attribute.width);
    if (text == null) return null;
    return known.putIfAbsent(text, () {
      final value = parseLegacyDimension(text);
      if (value == null) return null;
      if (!zero && value.px == 0 && value.percent == 0) return null;
      return [Declaration(PropertyId.width, value)];
    });
  }

  List<Declaration>? _tableHints(int element) {
    final spacing = _valueOf(element, _Attribute.cellspacing);
    final border = _valueOf(element, _Attribute.border);
    return _join(
      _join(
        _tableAlign(_valueOf(element, _Attribute.align)),
        _width(element, _nonzeroWidths, zero: false),
      ),
      _join(
        spacing == null
            ? null
            : _spacings.putIfAbsent(spacing, () {
                final px = _pixels(spacing);
                if (px == null) return null;
                final value = CssLengthSpec(px: px.toDouble());
                return [
                  Declaration(
                    PropertyId.borderSpacing,
                    CssList([value, value]),
                  ),
                ];
              }),
        border == null ? null : _tableBorder(border),
      ),
    );
  }

  List<Declaration>? _tableBorder(String text) {
    // Ilegível ou vazio vale 1.
    final px = _nonNegativeInteger(text) ?? 1;
    if (px == 0) return null;
    return _borders[px] ??= _border(
      px.toDouble(),
      CssKeywords.outset,
      CssKeywords.attributeBorder,
    );
  }

  /// Acha a tabela de [part] (célula, linha ou grupo) e lê o que ela dá às
  /// células: `cellpadding`, e a borda se `border` não é `0`. A tabela é a da
  /// estrutura (linha e grupo no máximo uma vez), sem procurar mais acima.
  bool _findTable(int part) {
    var table = _tree.parentOf(part);
    if (_targetOf(table) == _Target.row) table = _tree.parentOf(table);
    if (_targetOf(table) == _Target.group) table = _tree.parentOf(table);
    if (_targetOf(table) != _Target.table) return false;
    if (table == _table) return true;
    _table = table;
    final padding = _valueOf(table, _Attribute.cellpadding);
    final border = _valueOf(table, _Attribute.border);
    _tableBordered = border != null && _nonNegativeInteger(border) != 0;
    _tableCells = _join(
      padding == null
          ? null
          : _paddings.putIfAbsent(padding, () {
              final px = _pixels(padding);
              if (px == null) return null;
              final value = CssLengthSpec(px: px.toDouble());
              return [
                Declaration(PropertyId.paddingTop, value),
                Declaration(PropertyId.paddingRight, value),
                Declaration(PropertyId.paddingBottom, value),
                Declaration(PropertyId.paddingLeft, value),
              ];
            }),
      _tableBordered ? _cellBorder : null,
    );
    return true;
  }

  _Target? _targetOf(int node) => _tree.kindOf(node) == NodeKind.element
      ? _targets[_tree.nameOf(node)]
      : null;

  /// `width` e `height` da imagem. Com os dois, ela entra inteira no espaço,
  /// sem distorcer. A cascata descarta todas juntas se o livro dá `width` ou
  /// `height` à imagem.
  List<Declaration>? _image(int element) {
    final width = _valueOf(element, _Attribute.width);
    final height = _valueOf(element, _Attribute.height);
    if (width == null && height == null) return null;
    return _images.putIfAbsent((width, height), () {
      final w = width == null ? null : parseLegacyDimension(width);
      final h = height == null ? null : parseLegacyDimension(height);
      if (w == null && h == null) return null;
      return [
        if (w != null) Declaration(PropertyId.width, w),
        if (h != null) Declaration(PropertyId.height, h),
        if (w != null && h != null)
          const Declaration(
            PropertyId.objectFit,
            CssKeyword(CssKeywords.contain),
          ),
      ];
    });
  }
}

List<Declaration>? _join(List<Declaration>? a, List<Declaration>? b) {
  if (a == null) return b;
  return b == null ? a : [...a, ...b];
}

List<Declaration> _border(double px, int style, int color) {
  final width = CssLengthSpec(px: px);
  final line = CssKeyword(style);
  return [
    Declaration(PropertyId.borderTopWidth, width),
    Declaration(PropertyId.borderRightWidth, width),
    Declaration(PropertyId.borderBottomWidth, width),
    Declaration(PropertyId.borderLeftWidth, width),
    Declaration(PropertyId.borderTopStyle, line),
    Declaration(PropertyId.borderRightStyle, line),
    Declaration(PropertyId.borderBottomStyle, line),
    Declaration(PropertyId.borderLeftStyle, line),
    ..._borderColor(color),
  ];
}

List<Declaration> _borderColor(int color) => [
  for (final p in const [
    PropertyId.borderTopColor,
    PropertyId.borderRightColor,
    PropertyId.borderBottomColor,
    PropertyId.borderLeftColor,
  ])
    Declaration(p, CssKeyword(color)),
];

/// A cor vem da tabela, pela linha e pelo grupo, como nos navegadores: a que
/// o livro dá a um deles vale para as células.
final List<Declaration> _cellBorder = _border(
  1,
  CssKeywords.inset,
  CssKeywords.inherit,
);

final List<Declaration> _inheritedBorderColor = _borderColor(
  CssKeywords.inherit,
);

/// `align` de `table`: a posição da tabela na linha.
List<Declaration>? _tableAlign(String? value) {
  if (value == null || value.length > _longestKeyword) return null;
  return switch (asciiLower(value)) {
    'left' => const [
      Declaration(PropertyId.float, CssKeyword(CssKeywords.left)),
    ],
    'right' => const [
      Declaration(PropertyId.float, CssKeyword(CssKeywords.right)),
    ],
    'center' => const [
      Declaration(PropertyId.marginLeft, CssKeyword(CssKeywords.auto)),
      Declaration(PropertyId.marginRight, CssKeyword(CssKeywords.auto)),
    ],
    _ => null,
  };
}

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

/// Inteiro de `border`, `cellpadding` e `cellspacing` (HTML, "rules for
/// parsing non-negative integers"), até [kCssMaxMagnitude]; o que vier
/// depois dos dígitos é ignorado. `null` se vazio, negativo ou ilegível.
int? _nonNegativeInteger(String text) {
  var i = _skipSpace(text);
  final sign = i < text.length ? text.codeUnitAt(i) : 0;
  if (sign == 0x2B || sign == 0x2D) i++;
  final start = i;
  var n = 0;
  for (; i < text.length && _isDigit(text.codeUnitAt(i)); i++) {
    if (n < kCssMaxMagnitude) n = n * 10 + text.codeUnitAt(i) - 0x30;
  }
  if (i == start || (sign == 0x2D && n != 0)) return null;
  return n < kCssMaxMagnitude ? n : kCssMaxMagnitude.toInt();
}

/// [_nonNegativeInteger] de `cellpadding` e `cellspacing`, em que a
/// porcentagem é ignorada: a norma leria `50%` como 50 px.
int? _pixels(String text) =>
    text.contains('%') ? null : _nonNegativeInteger(text);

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
