/// Motor de hifenização de Liang sobre padrões TeX (`\patterns{…}` e
/// `\hyphenation{…}`), com a trie em arranjos tipados.
library;

import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:meta/meta.dart';

/// Palavra só de letras, com apóstrofos (`'`, U+2019) apenas entre letras.
final RegExp _letterWord = RegExp(
  "^\\p{L}+(?:['\u2019]\\p{L}+)*\$",
  unicode: true,
);

const int _apostrophe = 0x27;
const int _rightQuote = 0x2019;
const int _dot = 0x2E;

/// Code points abaixo deste limite têm índice do alfabeto numa tabela
/// direta; os demais, num mapa.
const int _fastLimit = 0x3000;

/// Ver [LiangHyphenator.buildSteps].
int _buildSteps = 0;

/// Hifenizador pelo algoritmo de Liang (o do TeX).
///
/// A trie dos padrões fica em forma compacta (CSR): os filhos de cada nó
/// ocupam uma faixa contígua de [_childChar]/[_childNode], em ordem de
/// caractere, e a busca do filho é binária. Os valores entre letras de cada
/// padrão ficam num único [Uint8List].
final class LiangHyphenator implements Hyphenator {
  LiangHyphenator._({
    required this.leftMin,
    required this.rightMin,
    required this._fastIndex,
    required this._slowIndex,
    required this._childStart,
    required this._childChar,
    required this._childNode,
    required this._valueStart,
    required this._valueLength,
    required this._values,
    required this._exceptions,
  });

  /// Monta o hifenizador a partir do texto de um arquivo de padrões TeX.
  ///
  /// Lê o conteúdo de `\patterns{…}` e de `\hyphenation{…}` (exceções, com
  /// os hífens nos pontos permitidos), ignora comentários `%`, os grupos de
  /// outros comandos (`\message{…}`) e tudo depois de `\endinput`.
  factory LiangHyphenator.fromTex(
    String source, {
    required int leftMin,
    required int rightMin,
  }) {
    final patterns = <String>[];
    final exceptionWords = <String>[];
    _scanTex(source, patterns, exceptionWords);

    // Alfabeto: índice denso por code point que aparece nos padrões.
    final fastIndex = Int16List(_fastLimit)..fillRange(0, _fastLimit, -1);
    final slowIndex = <int, int>{};
    var alphabetSize = 0;
    int indexOf(int rune) {
      if (rune < _fastLimit) {
        final known = fastIndex[rune];
        if (known >= 0) return known;
        return fastIndex[rune] = alphabetSize++;
      }
      return slowIndex[rune] ??= alphabetSize++;
    }

    // Primeiro passo: letras (já como índices) e valores de cada padrão.
    final letterLists = <List<int>>[];
    final valueLists = <List<int>>[];
    for (final pattern in patterns) {
      _buildSteps++;
      final letters = <int>[];
      final digits = <int>[0];
      for (final rune in pattern.runes) {
        _buildSteps++;
        if (rune >= 0x30 && rune <= 0x39) {
          digits[digits.length - 1] = rune - 0x30;
        } else {
          letters.add(indexOf(rune));
          digits.add(0);
        }
      }
      if (letters.isEmpty) continue;
      letterLists.add(letters);
      valueLists.add(digits);
    }

    // Segundo passo: trie com arestas num mapa (pai × alfabeto + letra).
    final width = alphabetSize == 0 ? 1 : alphabetSize;
    final edges = <int, int>{};
    var nodeCount = 1;
    final nodeValues = <int, List<int>>{};
    for (var p = 0; p < letterLists.length; p++) {
      _buildSteps++;
      var node = 0;
      for (final letter in letterLists[p]) {
        _buildSteps++;
        node = edges[node * width + letter] ??= nodeCount++;
      }
      final values = valueLists[p];
      final previous = nodeValues[node];
      if (previous == null) {
        nodeValues[node] = values;
      } else {
        // Padrão repetido: o TeX guarda o maior valor de cada posição.
        for (var i = 0; i < values.length; i++) {
          _buildSteps++;
          if (values[i] > previous[i]) previous[i] = values[i];
        }
      }
    }

    // Terceiro passo: CSR. A ordem das chaves (pai, letra) já agrupa os
    // filhos de cada nó em ordem de letra.
    final keys = edges.keys.toList()..sort();
    final childStart = Int32List(nodeCount + 1);
    final childChar = Int32List(keys.length);
    final childNode = Int32List(keys.length);
    for (var e = 0; e < keys.length; e++) {
      _buildSteps++;
      final key = keys[e];
      final parent = key ~/ width;
      childStart[parent + 1]++;
      childChar[e] = key - parent * width;
      childNode[e] = edges[key]!;
    }
    for (var n = 0; n < nodeCount; n++) {
      _buildSteps++;
      childStart[n + 1] += childStart[n];
    }

    final valueStart = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
    final valueLength = Uint8List(nodeCount);
    var poolSize = 0;
    for (final v in nodeValues.values) {
      _buildSteps++;
      poolSize += v.length;
    }
    final values = Uint8List(poolSize);
    var cursor = 0;
    nodeValues.forEach((node, v) {
      _buildSteps++;
      if (!v.any((x) => x > 0)) return;
      valueStart[node] = cursor;
      valueLength[node] = v.length;
      values.setAll(cursor, v);
      cursor += v.length;
    });

    final exceptions = <String, List<int>>{};
    for (final entry in exceptionWords) {
      _buildSteps++;
      final points = <int>[];
      final letters = StringBuffer();
      var count = 0;
      for (final rune in entry.runes) {
        _buildSteps++;
        if (rune == 0x2D) {
          points.add(count);
        } else {
          letters.writeCharCode(rune);
          count++;
        }
      }
      exceptions[_lowerKey(letters.toString())] = points;
    }

    return LiangHyphenator._(
      leftMin: leftMin,
      rightMin: rightMin,
      fastIndex: fastIndex,
      slowIndex: slowIndex,
      childStart: childStart,
      childChar: childChar,
      childNode: childNode,
      valueStart: valueStart,
      valueLength: valueLength,
      values: values,
      exceptions: exceptions,
    );
  }

  @override
  final int leftMin;

  @override
  final int rightMin;

  final Int16List _fastIndex;
  final Map<int, int> _slowIndex;
  final Int32List _childStart;
  final Int32List _childChar;
  final Int32List _childNode;
  final Int32List _valueStart;
  final Uint8List _valueLength;
  final Uint8List _values;
  final Map<String, List<int>> _exceptions;

  /// Iterações dos laços de montagem (leitura do TeX, padrões, trie, CSR,
  /// valores e exceções) de todas as montagens do processo: o trabalho
  /// determinístico de [LiangHyphenator.fromTex] nos testes.
  @visibleForTesting
  static int get buildSteps => _buildSteps;

  /// Nós da trie (com a raiz): o tamanho determinístico da montagem.
  @visibleForTesting
  int get trieNodeCount => _childStart.length - 1;

  /// Arestas da trie.
  @visibleForTesting
  int get trieEdgeCount => _childChar.length;

  /// Bytes dos valores entre letras guardados.
  @visibleForTesting
  int get valuePoolSize => _values.length;

  /// Os padrões têm `'` (francês: `2'2`, `'a4`…): o apóstrofo conta como
  /// letra da palavra. Senão, é fronteira entre pedaços.
  late final bool _apostropheIsLetter = _fastIndex[_apostrophe] >= 0;

  @override
  List<int> breakpoints(String word) {
    if (word.length < leftMin + rightMin) return const [];
    if (!_letterWord.hasMatch(word)) return const [];
    if (_apostropheIsLetter) return _piece(word);
    // Padrões sem apóstrofo (pt, en-us, es, de-1996): como no TeX, o
    // apóstrofo é fronteira — cada pedaço é uma palavra, com os próprios
    // mínimos (`shouldn't` não quebra; `An-drea's`).
    final out = <int>[];
    var start = 0;
    for (var i = 0; i <= word.length; i++) {
      if (i < word.length) {
        final c = word.codeUnitAt(i);
        if (c != _apostrophe && c != _rightQuote) continue;
      }
      if (i > start) {
        for (final p in _piece(word.substring(start, i))) {
          out.add(start + p);
        }
      }
      start = i + 1;
    }
    return out;
  }

  /// [breakpoints] de um pedaço já validado (sem apóstrofo, ou com ele
  /// quando os padrões o tratam como letra).
  List<int> _piece(String word) {
    if (word.length < leftMin + rightMin) return const [];
    final lower = _lowerKey(word);
    final runes = lower.runes.toList();
    final n = runes.length;
    if (n < leftMin + rightMin) return const [];

    final exception = _exceptions[lower];
    final List<int> runePoints;
    if (exception != null) {
      runePoints = [
        for (final p in exception)
          if (p >= leftMin && p <= n - rightMin) p,
      ];
    } else {
      runePoints = _liang(runes);
    }
    if (runePoints.isEmpty || word.length == n) return runePoints;

    // Há pares substitutos: converte índice de code point em UTF-16.
    final out = <int>[];
    var unit = 0;
    var rune = 0;
    var k = 0;
    while (k < runePoints.length) {
      if (rune == runePoints[k]) {
        out.add(unit);
        k++;
        continue;
      }
      unit += runes[rune] > 0xFFFF ? 2 : 1;
      rune++;
    }
    return out;
  }

  /// Pontos (em índices de code point) pelos padrões.
  List<int> _liang(List<int> runes) {
    final n = runes.length;
    // Palavra com os delimitadores `.` nas pontas, como índices do alfabeto.
    final letters = Int32List(n + 2);
    final dot = _indexOf(_dot);
    letters[0] = dot;
    letters[n + 1] = dot;
    for (var i = 0; i < n; i++) {
      letters[i + 1] = _indexOf(runes[i]);
    }
    // points[g] = valor da fresta antes de letters[g].
    final points = Uint8List(n + 3);
    for (var i = 0; i < n + 2; i++) {
      var node = 0;
      for (var j = i; j < n + 2; j++) {
        final c = letters[j];
        if (c < 0) break;
        node = _child(node, c);
        if (node < 0) break;
        final start = _valueStart[node];
        if (start < 0) continue;
        final length = _valueLength[node];
        for (var m = 0; m < length; m++) {
          final v = _values[start + m];
          if (v > points[i + m]) points[i + m] = v;
        }
      }
    }
    // Quebra antes da letra q da palavra = fresta q + 1.
    return [
      for (var q = leftMin; q <= n - rightMin; q++)
        if (points[q + 1].isOdd) q,
    ];
  }

  int _indexOf(int rune) {
    if (rune == _rightQuote) rune = _apostrophe;
    if (rune < _fastLimit) return _fastIndex[rune];
    return _slowIndex[rune] ?? -1;
  }

  int _child(int node, int c) {
    var lo = _childStart[node];
    var hi = _childStart[node + 1] - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final m = _childChar[mid];
      if (m == c) return _childNode[mid];
      if (m < c) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return -1;
  }
}

/// Minúsculas preservando o número de code points (necessário para os
/// índices): se a conversão da palavra inteira mudar o tamanho (`İ`), cai
/// para conversão letra a letra, mantendo a letra que não vira uma só.
/// U+2019 vira `'`, a forma usada nos padrões.
String _lowerKey(String word) {
  var lower = word.toLowerCase();
  if (lower.length != word.length) {
    final buf = StringBuffer();
    for (final rune in word.runes) {
      final one = String.fromCharCode(rune);
      final low = one.toLowerCase();
      buf.write(low.runes.length == 1 ? low : one);
    }
    lower = buf.toString();
  }
  return lower.replaceAll('\u2019', "'");
}

/// Varre o texto TeX e separa as palavras de `\patterns{}` e de
/// `\hyphenation{}`.
void _scanTex(String s, List<String> patterns, List<String> exceptions) {
  final length = s.length;
  var i = 0;

  // Pula espaços e comentários; devolve a nova posição.
  int skipBlank(int at) {
    while (at < length) {
      _buildSteps++;
      final c = s.codeUnitAt(at);
      if (c == 0x25) {
        while (at < length && s.codeUnitAt(at) != 0x0A) {
          _buildSteps++;
          at++;
        }
      } else if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        at++;
      } else {
        break;
      }
    }
    return at;
  }

  while (i < length) {
    _buildSteps++;
    final c = s.codeUnitAt(i);
    if (c == 0x25) {
      i = skipBlank(i);
      continue;
    }
    if (c != 0x5C) {
      i++;
      continue;
    }
    // Comando: `\` + letras ASCII.
    var j = i + 1;
    while (j < length && _isAsciiLetter(s.codeUnitAt(j))) {
      _buildSteps++;
      j++;
    }
    final name = s.substring(i + 1, j);
    if (name == 'endinput') return;
    i = skipBlank(j);
    if (i >= length || s.codeUnitAt(i) != 0x7B) continue;
    i++;
    final target = switch (name) {
      'patterns' => patterns,
      'hyphenation' => exceptions,
      _ => null,
    };
    if (target == null) {
      // Grupo de outro comando: pula com chaves equilibradas.
      var depth = 1;
      while (i < length && depth > 0) {
        _buildSteps++;
        final d = s.codeUnitAt(i);
        if (d == 0x25) {
          i = skipBlank(i);
          continue;
        }
        if (d == 0x7B) depth++;
        if (d == 0x7D) depth--;
        i++;
      }
      continue;
    }
    // Palavras separadas por espaço até `}`.
    while (true) {
      _buildSteps++;
      i = skipBlank(i);
      if (i >= length) return;
      if (s.codeUnitAt(i) == 0x7D) {
        i++;
        break;
      }
      final start = i;
      while (i < length) {
        _buildSteps++;
        final d = s.codeUnitAt(i);
        if (d == 0x20 ||
            d == 0x09 ||
            d == 0x0A ||
            d == 0x0D ||
            d == 0x25 ||
            d == 0x7D) {
          break;
        }
        i++;
      }
      target.add(s.substring(start, i));
    }
  }
}

bool _isAsciiLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
