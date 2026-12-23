import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'css_value.dart';
import 'properties.dart';
import 'value_computer.dart';

/// Estilo calculado de um elemento (ou pseudo-elemento): o valor calculado
/// de cada uma das [kPropertyCount] propriedades (spec §8.5, §8.6).
///
/// Imutável e internado ([StyleInterner]): igualdade por valor e
/// [stableHash] igual entre isolates e entre execuções, para o cache de
/// medição do layout usar o valor do estilo e não o índice.
@immutable
final class ComputedStyle {
  /// Cria o estilo a partir de [values] (um valor por `PropertyId`).
  ComputedStyle(List<CssValue> values)
    : assert(values.length == kPropertyCount, 'um valor por propriedade'),
      _values = List.unmodifiable(values),
      stableHash = _hashValues(values);

  final List<CssValue> _values;

  /// Valor calculado da propriedade [property] (um id de `PropertyId`).
  CssValue operator [](int property) => _values[property];

  /// Os valores, por id de `PropertyId` (lista imutável).
  List<CssValue> get values => _values;

  /// Hash de 32 bits por valor; não depende de `Object.hash` nem de
  /// `String.hashCode`, que mudam entre isolates e execuções.
  ///
  /// É a soma, módulo 2^32, de um hash por propriedade ([_termOf]: o id e a
  /// codificação canônica do valor, no [StableHasher]). A soma deixa partir
  /// da do estilo inicial e trocar só o que difere dele: dos ~100 valores de
  /// um estilo, quase todos são o próprio objeto inicial.
  final int stableHash;

  /// [stableHash] sem as propriedades [ignored] (ids distintos): igual entre
  /// estilos que só diferem nelas.
  int hashWithout(List<int> ignored) {
    var sum = stableHash;
    for (final p in ignored) {
      final value = _values[p];
      sum -= identical(value, ValueComputer.initialValues[p])
          ? _initialTerms[p]
          : _termOf(p, value);
    }
    return sum & 0xFFFFFFFF;
  }

  @override
  int get hashCode => stableHash;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ComputedStyle &&
        other.stableHash == stableHash &&
        listEquals(other._values, _values);
  }

  /// Bytes retidos pelo estilo em si (cabeçalho e referências; os valores
  /// costumam ser compartilhados).
  int get retainedBytes => 48 + _values.length * 8;

  @override
  String toString() => 'ComputedStyle(#$stableHash)';

  /// A parcela de cada propriedade no estilo inicial, e a soma delas.
  static final List<int> _initialTerms = List.unmodifiable([
    for (var p = 0; p < kPropertyCount; p++)
      _termOf(p, ValueComputer.initialValues[p]),
  ]);
  static final int _initialSum =
      _initialTerms.fold(0, (a, b) => a + b) & 0xFFFFFFFF;

  static int _termOf(int property, CssValue value) =>
      (StableHasher()
            ..addInt32(property)
            ..addValue(value))
          .value;

  static int _hashValues(List<CssValue> values) {
    final initial = ValueComputer.initialValues;
    var sum = _initialSum;
    for (var p = 0; p < values.length; p++) {
      final value = values[p];
      // Só atalho: um valor igual que não seja o mesmo objeto dá a mesma
      // parcela.
      if (identical(value, initial[p])) continue;
      sum += _termOf(p, value) - _initialTerms[p];
    }
    return sum & 0xFFFFFFFF;
  }
}

/// Tabela de estilos distintos de um documento: estilos iguais por valor
/// viram o mesmo objeto (e o mesmo índice em [styles]).
final class StyleInterner {
  final Map<ComputedStyle, int> _indices = {};
  final List<ComputedStyle> _styles = [];

  /// Estilos distintos, na ordem em que apareceram.
  List<ComputedStyle> get styles => _styles;

  /// O estilo internado igual a [values].
  ComputedStyle intern(List<CssValue> values) => _styles[indexOf(values)];

  /// Índice em [styles] do estilo igual a [values] (criado se novo).
  int indexOf(List<CssValue> values) {
    final style = ComputedStyle(values);
    final known = _indices[style];
    if (known != null) return known;
    _styles.add(style);
    return _indices[style] = _styles.length - 1;
  }
}

/// Hash de 32 bits sobre uma codificação canônica de [CssValue]: marca do
/// tipo, inteiros em 64 bits, números como os bits IEEE de 64 bits (com
/// `-0.0` normalizado para `0.0`, coerente com `==`) e textos pelo tamanho e
/// pelas unidades de código UTF-16. Determinístico entre isolates,
/// plataformas e execuções; nunca é gravado em disco (só chaves de cache em
/// memória), então o valor pode mudar entre versões.
///
/// Mistura por palavra de 32 bits no esquema do MurmurHash3 (cada palavra
/// passa por multiplicação, rotação e multiplicação antes de entrar no
/// estado, que é rodado e multiplicado), não byte a byte: o hash de um
/// `ComputedStyle` passa por ~100 valores e o FNV por byte era o custo
/// dominante do `restyle`. [value] aplica o `fmix32` do MurmurHash3, para
/// que um bit trocado em qualquer palavra, inclusive na última, mude em
/// média metade do hash. Uma mistura só com `h * primo; h ^= h >> 15`
/// colidia sempre que duas palavras seguidas diferiam por 0x80000000 e
/// 0x80010000, o que importa porque o cache de layout compara só o hash.
final class StableHasher {
  static const int _offsetBasis = 0x811C9DC5;

  /// Primo do FNV de 32 bits (`0x01000193` = `2^24 + 0x193`).
  static const int _primeLow = 0x193;

  int _h = _offsetBasis;

  /// O hash acumulado (32 bits, sem sinal), depois da avalanche final
  /// (`fmix32` do MurmurHash3).
  int get value {
    var h = _h;
    h ^= h >> 16;
    h = _mul32(h, 0x85EBCA6B);
    h ^= h >> 13;
    h = _mul32(h, 0xC2B2AE35);
    return h ^ (h >> 16);
  }

  /// `x * 0x01000193` módulo 2^32, com [x] de 32 bits. Em duas parcelas
  /// para nenhum produto passar de 2^53: o resultado é o mesmo na VM e na
  /// web (onde os inteiros são doubles).
  static int _mulPrime(int x) =>
      (((x & 0xFF) << 24) + x * _primeLow) & 0xFFFFFFFF;

  /// Inteiros da web (doubles): `identical(0, 0.0)` só é verdade lá, e é
  /// constante, então o ramo que não serve some na compilação.
  static const bool _webInts = identical(0, 0.0);

  /// `x * c` módulo 2^32, com [x] e [c] de 32 bits. Na VM o produto passa
  /// de 2^63 com o resto módulo 2^64, e os 32 bits baixos saem certos; na
  /// web vai em duas parcelas ([mul32Split]) pelo motivo de [_mulPrime].
  static int _mul32(int x, int c) =>
      _webInts ? mul32Split(x, c) : (x * c) & 0xFFFFFFFF;

  /// [_mul32] em duas parcelas de 16 bits de [c], sem produto acima de
  /// 2^53. Público só para o teste conferir que bate com o produto direto.
  @visibleForTesting
  static int mul32Split(int x, int c) =>
      (x * (c & 0xFFFF) + (((x * (c >> 16)) & 0xFFFF) << 16)) & 0xFFFFFFFF;

  /// Rotação de [x] (32 bits) por [r] bits para a esquerda.
  static int _rotl(int x, int r) => ((x << r) & 0xFFFFFFFF) | (x >> (32 - r));

  /// Acrescenta um byte.
  void addByte(int b) {
    _h = _mulPrime(_h ^ (b & 0xFF));
  }

  /// Acrescenta um inteiro de 32 bits (os 32 bits baixos de [v]).
  void addInt32(int v) {
    final k = _mul32(_rotl(_mul32(v & 0xFFFFFFFF, 0xCC9E2D51), 15), 0x1B873593);
    _h = (_rotl(_h ^ k, 13) * 5 + 0xE6546B64) & 0xFFFFFFFF;
  }

  /// Acrescenta um inteiro de 64 bits.
  void addInt64(int v) {
    addInt32(v);
    addInt32(v >> 32);
  }

  // Bits do double lidos como duas palavras; todas as plataformas do Dart
  // são little-endian, então `_words[0]` é sempre a palavra baixa.
  static final Float64List _double = Float64List(1);
  static final Uint32List _words = _double.buffer.asUint32List();

  /// Acrescenta um número pelos seus bits IEEE de 64 bits.
  void addDouble(double v) {
    _double[0] = v == 0 ? 0.0 : v;
    addInt32(_words[0]);
    addInt32(_words[1]);
  }

  /// Acrescenta um texto: tamanho e unidades de código.
  void addString(String s) {
    addInt32(s.length);
    for (var i = 0; i < s.length; i++) {
      addInt32(s.codeUnitAt(i));
    }
  }

  /// Acrescenta um valor de CSS.
  void addValue(CssValue v) {
    switch (v) {
      case CssKeyword(:final id):
        addByte(1);
        addInt32(id);
      case CssLengthSpec():
        addByte(2);
        addDouble(v.px);
        addDouble(v.em);
        addDouble(v.ex);
        addDouble(v.rem);
        addDouble(v.percent);
        addDouble(v.vw);
        addDouble(v.vh);
      case CssLength():
        addByte(3);
        addDouble(v.px);
        addDouble(v.percent);
        addDouble(v.vw);
        addDouble(v.vh);
      case CssNumber(:final value):
        addByte(4);
        addDouble(value);
      case CssColor(:final argb):
        addByte(5);
        addInt64(argb);
      case CssFontFamilies(:final families):
        addByte(6);
        addInt32(families.length);
        for (final f in families) {
          addByte(f.generic ? 1 : 0);
          addString(f.name);
        }
      case CssString(:final value):
        addByte(7);
        addString(value);
      case CssUrl(:final path):
        addByte(8);
        addString(path);
      case CssContent(:final items):
        addByte(9);
        addInt32(items.length);
        for (final item in items) {
          _addContentItem(item);
        }
      case CssQuotes(:final pairs):
        addByte(10);
        addInt32(pairs.length);
        for (final (open, close) in pairs) {
          addString(open);
          addString(close);
        }
      case CssCounterChanges(:final changes):
        addByte(11);
        addInt32(changes.length);
        for (final (name, value) in changes) {
          addString(name);
          addInt64(value);
        }
      case CssList(:final items):
        addByte(12);
        addInt32(items.length);
        for (final item in items) {
          addValue(item);
        }
    }
  }

  void _addContentItem(ContentItem item) {
    switch (item) {
      case ContentText(:final text):
        addByte(1);
        addString(text);
      case ContentQuote(:final kind):
        addByte(2);
        addByte(kind.index);
      case ContentAttr(:final name):
        addByte(3);
        addString(name);
      case ContentCounter(:final name, :final style, :final separator):
        addByte(separator == null ? 4 : 5);
        addString(name);
        addInt32(style);
        if (separator != null) addString(separator);
    }
  }
}
