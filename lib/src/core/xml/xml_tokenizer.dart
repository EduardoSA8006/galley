import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'linear_html5_entities.dart';
import 'xml_exception.dart';
import 'xml_grammar.dart';

/// Tipo de um token do [XmlTokenizer].
enum XmlTokenKind {
  /// `<a b="c">` ou `<a/>`.
  startElement,

  /// `</a>`.
  endElement,

  /// Texto entre marcações.
  text,

  /// `<![CDATA[…]]>`.
  cdata,

  /// `<!--…-->`.
  comment,

  /// `<?alvo …?>`.
  processing,

  /// `<!DOCTYPE …>`.
  doctype,

  /// `<?xml …?>`.
  declaration,
}

/// Atributo de um token de abertura ou de declaração.
final class XmlTokenAttribute {
  /// Cria o atributo.
  const XmlTokenAttribute(this.name, this.value, {required this.singleQuoted});

  /// Nome qualificado.
  final String name;

  /// Valor com as entidades decodificadas; `''` no atributo sem valor.
  final String value;

  /// Se o valor estava entre aspas simples.
  final bool singleQuoted;
}

/// Leitor de XML com a gramática do `parseEvents` do `package:xml` 6.6.1,
/// peculiaridades e posições de erro incluídas, sem validar aninhamento nem
/// a ordem do documento.
///
/// Depois de um erro a leitura pode continuar: recomeça uma unidade depois do
/// início do token que falhou. O tempo é linear no texto mesmo assim, em
/// qualquer entrada (ver [_Search] e [_subsetEnd]). O doctype é lido e
/// descartado: nada é buscado fora, e entidade declarada nele não é expandida.
final class XmlTokenizer {
  /// Lê [source] a partir de [offset].
  XmlTokenizer(this.source, {int offset = 0})
    : assert(0 <= offset && offset <= source.length),
      _next = offset,
      _start = offset,
      _end = offset;

  /// O texto lido.
  final String source;

  int _next;
  int _start;
  int _end;
  XmlTokenKind _kind = XmlTokenKind.text;
  String _name = '';
  String _value = '';
  List<XmlTokenAttribute> _attributes = const [];
  bool _isSelfClosing = false;

  /// O ponto mais distante que as formas tentadas do token atual alcançaram
  /// antes de falhar, e o que faltou ali.
  int _errorAt = 0;
  String _error = '';

  late final _doubleQuote = _Search(this, '"');
  late final _singleQuote = _Search(this, "'");
  late final _commentEnd = _Search(this, '-->');
  late final _cdataEnd = _Search(this, ']]>');
  late final _processingEnd = _Search(this, '?>');

  /// Ver [_memoized]. Criadas no primeiro subconjunto interno.
  late final _subsetEnds = _Ends(source.length);
  late final _declarationEnds = _Ends(source.length);

  /// O que o último passo de [_memoized] examinou além de uma unidade.
  int _cost = 0;

  /// Unidades de texto examinadas, para os testes de tempo linear; só conta
  /// com os `assert` ligados.
  @internal
  int debugSteps = 0;

  /// Fins guardados por [_memoized], para os testes de memória.
  @internal
  int get debugMarks =>
      _subsetEnds.marks.length + _declarationEnds.marks.length;

  bool _count(int steps) {
    debugSteps += steps;
    return true;
  }

  /// Tipo do token atual.
  XmlTokenKind get kind => _kind;

  /// Início do token atual em [source].
  int get start => _start;

  /// Fim (exclusivo) do token atual em [source].
  int get end => _end;

  /// Nome do elemento, alvo da instrução ou nome do doctype; `''` nos outros.
  String get name => _name;

  /// Texto com as entidades decodificadas; em CDATA, comentário e instrução,
  /// o conteúdo como está; `''` nos outros.
  String get value => _value;

  /// Atributos da abertura ou da declaração, na ordem, repetidos incluídos.
  List<XmlTokenAttribute> get attributes => _attributes;

  /// Se a abertura termina em `/>`.
  bool get isSelfClosing => _isSelfClosing;

  /// Lê o próximo token; `false` no fim do texto.
  ///
  /// Marcação inválida lança [XmlException], com a posição do
  /// `package:xml`; a chamada seguinte continua uma unidade depois do início
  /// dela.
  bool moveNext() {
    final at = _next;
    if (at >= source.length) return false;
    _start = at;
    _name = _value = '';
    _attributes = const [];
    _isSelfClosing = false;
    _errorAt = -1;
    final end = _isAt(at, 0x3C) ? _markup(at) : _text(at);
    if (end < 0) {
      _next = at + 1;
      throw XmlException(_error, source: source, offset: _errorAt);
    }
    _end = _next = end;
    return true;
  }

  // Cada leitor abaixo devolve o fim do que leu, ou −1 se falhou.

  int _text(int at) {
    final lt = source.indexOf('<', at);
    final end = lt < 0 ? source.length : lt;
    _kind = XmlTokenKind.text;
    _value = _decoded(at, end);
    return end;
  }

  int _markup(int at) {
    if (at + 1 < source.length) {
      switch (source.codeUnitAt(at + 1)) {
        case 0x2F: // /
          return _endTag(at);
        case 0x3F: // ?
          return _question(at);
        case 0x21: // !
          if (source.startsWith('<!--', at)) {
            return _raw(XmlTokenKind.comment, at + 4, _commentEnd);
          }
          if (source.startsWith('<![CDATA[', at)) {
            return _raw(XmlTokenKind.cdata, at + 9, _cdataEnd);
          }
          if (source.startsWith('<!DOCTYPE', at)) return _doctype(at);
      }
    }
    return _startTag(at);
  }

  /// Comentário ou CDATA com o conteúdo a partir de [from].
  int _raw(XmlTokenKind kind, int from, _Search terminator) {
    final close = terminator.next(from);
    if (close < 0) return _fail(from, '"${terminator.pattern}" expected');
    _kind = kind;
    _value = _slice(from, close);
    return close + 3;
  }

  int _startTag(int at) {
    final nameEnd = _nameEnd(at + 1);
    if (nameEnd < 0) return _fail(at + 1, 'Name expected');
    final close = _skipSpace(_readAttributes(nameEnd));
    final selfClosing = _isAt(close, 0x2F) && _isAt(close + 1, 0x3E);
    if (!selfClosing && !_isAt(close, 0x3E)) {
      return _fail(close, '">" expected');
    }
    _kind = XmlTokenKind.startElement;
    _name = _slice(at + 1, nameEnd);
    _isSelfClosing = selfClosing;
    return close + (selfClosing ? 2 : 1);
  }

  int _endTag(int at) {
    final nameEnd = _nameEnd(at + 2);
    if (nameEnd < 0) return _fail(at + 2, 'Name expected');
    final close = _skipSpace(nameEnd);
    if (!_isAt(close, 0x3E)) return _fail(close, '">" expected');
    _kind = XmlTokenKind.endElement;
    _name = _slice(at + 2, nameEnd);
    return close + 1;
  }

  /// Declaração ou, se ela falha, instrução (inclusive com o alvo `xml`).
  int _question(int at) {
    if (source.startsWith('<?xml', at)) {
      final close = _skipSpace(_readAttributes(at + 5));
      if (source.startsWith('?>', close)) {
        _kind = XmlTokenKind.declaration;
        return close + 2;
      }
      _attributes = const [];
      _fail(close, '"?>" expected');
    }
    final nameEnd = _nameEnd(at + 2);
    if (nameEnd < 0) return _fail(at + 2, 'Name expected');
    final from = _skipSpace(nameEnd);
    final close = _processingClose(nameEnd, from, _processingEnd.next);
    if (close < 0) return _fail(nameEnd, '"?>" expected');
    _kind = XmlTokenKind.processing;
    _name = _slice(at + 2, nameEnd);
    _value = _slice(from, close);
    return close + 2;
  }

  /// O `?>` da instrução com o alvo até [nameEnd] e o conteúdo a partir de
  /// [from]; sem espaço depois do alvo, tem de estar colado nele.
  int _processingClose(int nameEnd, int from, int Function(int) search) {
    if (from > nameEnd) return search(from);
    return source.startsWith('?>', nameEnd) ? nameEnd : -1;
  }

  /// Lê os atributos a partir de [i] e devolve o fim do último. O atributo é
  /// opcional e, nele, o `= valor` também: valor inválido deixa o atributo
  /// com `''`, e quem falha é o `>` esperado no lugar do `=`.
  int _readAttributes(int i) {
    List<XmlTokenAttribute>? read;
    while (true) {
      final nameStart = _skipSpace(i);
      if (nameStart == i) break;
      final nameEnd = _nameEnd(nameStart);
      if (nameEnd < 0) break;
      i = nameEnd;
      var value = '';
      var singleQuoted = false;
      final equals = _skipSpace(nameEnd);
      if (_isAt(equals, 0x3D)) {
        final from = _skipSpace(equals + 1);
        final end = _attributeValue(from);
        if (end >= 0) {
          i = end;
          singleQuoted = _isAt(from, 0x27);
          value = singleQuoted || _isAt(from, 0x22)
              ? _decoded(from + 1, end - 1)
              : _slice(from, end);
        }
      }
      (read ??= []).add(
        XmlTokenAttribute(
          _slice(nameStart, nameEnd),
          value,
          singleQuoted: singleQuoted,
        ),
      );
    }
    if (read != null) _attributes = read;
    return i;
  }

  /// Fim do valor em [i]: entre aspas ou, sem elas, um nome.
  int _attributeValue(int i) {
    final double = _isAt(i, 0x22);
    if (!double && !_isAt(i, 0x27)) return _nameEnd(i);
    final close = (double ? _doubleQuote : _singleQuote).next(i + 1);
    return close < 0 ? -1 : close + 1;
  }

  /// O identificador externo e o subconjunto são opcionais: se um falha, quem
  /// falha é o `>` esperado no lugar dele.
  int _doctype(int at) {
    final nameStart = _skipSpace(at + 9);
    if (nameStart == at + 9) return _fail(nameStart, 'Whitespace expected');
    final nameEnd = _nameEnd(nameStart);
    if (nameEnd < 0) return _fail(nameStart, 'Name expected');
    final externalEnd = _externalId(nameEnd);
    var close = _skipSpace(externalEnd < 0 ? nameEnd : externalEnd);
    if (_isAt(close, 0x5B)) {
      final subsetEnd = _subsetEnd(close + 1);
      if (subsetEnd >= 0) close = subsetEnd;
    }
    if (!_isAt(close, 0x3E)) return _fail(close, '">" expected');
    _kind = XmlTokenKind.doctype;
    _name = _slice(nameStart, nameEnd);
    return close + 1;
  }

  /// Fim do ` SYSTEM valor` ou ` PUBLIC valor valor` em [i].
  int _externalId(int i) {
    final keyword = _skipSpace(i);
    if (keyword == i) return -1;
    final public = source.startsWith('PUBLIC', keyword);
    if (!public && !source.startsWith('SYSTEM', keyword)) return -1;
    var end = keyword + 6;
    for (var values = public ? 2 : 1; values > 0; values--) {
      final from = _skipSpace(end);
      if (from == end) return -1;
      end = _attributeValue(from);
      if (end < 0) return -1;
    }
    return end;
  }

  /// Fim do subconjunto interno com o conteúdo a partir de [from], já com os
  /// espaços depois do `]`: se fossem lidos por doctype, muitos doctypes que
  /// acabam no mesmo `]` os releriam.
  int _subsetEnd(int from) => _memoized(_subsetEnds, from, _subsetStep);

  int _subsetStep(int i) {
    final c = source.codeUnitAt(i);
    if (c == 0x5D) {
      final end = _skipSpace(i + 1);
      _cost = end - i;
      return ~end;
    }
    if (c != 0x3C || i + 1 >= source.length) return i + 1;
    // Declaração, comentário e instrução completos são saltados: um `]`
    // dentro deles não termina o subconjunto. Incompletos, são restos.
    var end = -1;
    final next = source.codeUnitAt(i + 1);
    if (next == 0x3F) {
      final nameEnd = _nameEnd(i + 2);
      if (nameEnd >= 0) {
        final from = _skipSpace(nameEnd);
        _cost = from - i;
        final close = _processingClose(
          nameEnd,
          from,
          _processingEnd.nextIndexed,
        );
        if (close >= 0) end = close + 2;
      }
    } else if (next == 0x21) {
      if (source.startsWith('--', i + 2)) {
        final close = _commentEnd.nextIndexed(i + 4);
        if (close >= 0) end = close + 3;
      } else {
        for (final keyword in _declarations) {
          if (!source.startsWith(keyword, i + 2)) continue;
          end = _memoized(
            _declarationEnds,
            i + 2 + keyword.length,
            _declarationStep,
          );
          break;
        }
      }
    }
    return end < 0 ? i + 1 : end;
  }

  static const _declarations = ['ELEMENT', 'ATTLIST', 'ENTITY', 'NOTATION'];

  /// Numa declaração, só o par de aspas esconde o `>`; aspa sem par é um
  /// caractere qualquer.
  int _declarationStep(int i) {
    final c = source.codeUnitAt(i);
    if (c == 0x3E) return ~(i + 1);
    if (c != 0x22 && c != 0x27) return i + 1;
    final close = (c == 0x22 ? _doubleQuote : _singleQuote).next(i + 1);
    if (close < 0) return i + 1;
    _cost = close - i;
    return close + 1;
  }

  /// Anda por [step] a partir de [from] até o fim, que [step] indica com o
  /// complemento (`~fim`), ou devolve −1 se o texto acaba antes.
  ///
  /// O resultado de uma posição só depende do texto dali em diante, e dois
  /// percursos que chegam à mesma posição andam juntos até o fim. Por isso
  /// [ends] guarda pouco e o tempo continua linear, inclusive entre um doctype
  /// que falha e os que estão dentro dele:
  ///
  /// - do percurso que falha, um bit em toda posição: o seguinte para na
  ///   primeira que encontra;
  /// - do que acha o fim, uma posição a cada [_markEvery] unidades de trabalho:
  ///   o seguinte refaz no máximo isso. Conta o que o passo examinou ([_cost]),
  ///   não as posições: um passo pode ler um nome enorme.
  int _memoized(_Ends ends, int from, int Function(int) step) {
    final marks = <int>[];
    var result = -1;
    var total = 0;
    var unmarked = 0;
    for (var i = from; i < source.length;) {
      assert(_count(1));
      if (ends.failed(i)) break;
      final known = ends.marks[i];
      if (known != null) {
        result = known;
        break;
      }
      _cost = 0;
      final next = step(i);
      total += _cost + 1;
      unmarked += _cost + 1;
      if (unmarked >= _markEvery) {
        marks.add(i);
        unmarked = 0;
      }
      i = next;
      if (i < 0) {
        result = ~i;
        break;
      }
    }
    if (result < 0) {
      // De novo pelo mesmo caminho, em vez de guardá-lo: ele pode ter uma
      // posição por caractere do texto.
      for (var i = from; i < source.length && !ends.failed(i); i = step(i)) {
        assert(_count(1));
        ends.fail(i);
      }
    } else {
      for (final i in marks) {
        ends.marks[i] = result;
      }
    }
    _cost = total;
    return result;
  }

  static const _markEvery = 64;

  int _fail(int at, String message) {
    if (at >= _errorAt) {
      _errorAt = at;
      _error = message;
    }
    return -1;
  }

  bool _isAt(int i, int c) => i < source.length && source.codeUnitAt(i) == c;

  int _nameEnd(int i) {
    final end = xmlNameEnd(source, i);
    assert(_count(end < 0 ? 1 : end - i));
    return end;
  }

  int _skipSpace(int i) {
    var k = i;
    while (k < source.length && isXmlSpace(source.codeUnitAt(k))) {
      k++;
    }
    assert(_count(k - i + 1));
    return k;
  }

  String _slice(int from, int to) {
    assert(_count(to - from));
    return source.substring(from, to);
  }

  String _decoded(int from, int to) =>
      linearHtml5Entities.decode(_slice(from, to));
}

/// O que [XmlTokenizer._memoized] lembra de um tipo de percurso.
final class _Ends {
  _Ends(this._length);

  final int _length;

  /// Posição de onde se acha o fim → o fim.
  final Map<int, int> marks = {};

  /// Um bit por posição de onde não se acha; criado na primeira.
  Uint8List? _failed;

  bool failed(int i) {
    final failed = _failed;
    return failed != null && failed[i >> 3] & (1 << (i & 7)) != 0;
  }

  void fail(int i) =>
      (_failed ??= Uint8List((_length >> 3) + 1))[i >> 3] |= 1 << (i & 7);
}

/// Busca de [pattern] no texto de um [XmlTokenizer], sem reler o texto a cada
/// erro.
final class _Search {
  _Search(this._tokenizer, this.pattern)
    : _absentFrom = _tokenizer.source.length;

  final XmlTokenizer _tokenizer;
  final String pattern;

  /// Daqui em diante não há [pattern].
  int _absentFrom;

  /// As ocorrências até [_scanned], em ordem; só com [nextIndexed].
  final List<int> _found = [];
  int _scanned = 0;

  /// A primeira ocorrência a partir de [from], ou −1.
  ///
  /// Para as buscas em que só a que não acha precisa ser lembrada, que são
  /// todas menos as de `-->` e `?>` no subconjunto do doctype:
  ///
  /// - o que acha o fim de um comentário, CDATA ou instrução consome o trecho;
  /// - um valor é examinado por no máximo três tags. Fora de aspas, entre
  ///   duplas e entre simples são os três estados possíveis de uma tag em
  ///   leitura, cada aspa os permuta, e um `<` fora de aspas encerra a tag:
  ///   duas tags que passam pelo mesmo ponto estão em estados diferentes;
  /// - numa declaração do subconjunto, cada aspa é examinada uma vez só (ver
  ///   [XmlTokenizer._memoized]), e a busca de uma acaba na seguinte igual;
  /// - a busca de aspa que não acha partiu da última do texto, que é uma só.
  int next(int from) => from >= _absentFrom ? -1 : _indexOf(from);

  /// O mesmo, em tempo O(log n) mais uma varredura só do texto, para `-->` e
  /// `?>` no subconjunto do doctype: na retomada, as posições voltam atrás e
  /// repetem buscas longas que acham.
  int nextIndexed(int from) {
    while (_scanned >= 0 && (_found.isEmpty || _found.last < from)) {
      final at = _indexOf(_scanned);
      if (at >= 0) _found.add(at);
      _scanned = at < 0 ? -1 : at + 1;
    }
    var low = 0;
    var high = _found.length;
    while (low < high) {
      assert(_tokenizer._count(1));
      final middle = (low + high) >> 1;
      if (_found[middle] < from) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < _found.length ? _found[low] : -1;
  }

  int _indexOf(int from) {
    final source = _tokenizer.source;
    final at = source.indexOf(pattern, from);
    assert(_tokenizer._count((at < 0 ? source.length : at) - from + 1));
    if (at < 0 && from < _absentFrom) _absentFrom = from;
    return at;
  }
}
