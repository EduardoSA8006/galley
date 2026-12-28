import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/work_counter.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../../../core/xml/xml_exception.dart';
import '../../../../core/xml/xml_grammar.dart';
import '../../../../core/xml/xml_tokenizer.dart';

/// Elementos vazios do HTML, para o documento de navegação.
const Set<String> htmlVoidElements = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'source',
  'track',
  'wbr',
};

/// Lê pelo modo tolerante um documento do pacote (container.xml, OPF, NCX
/// ou nav) que o `parseXml` estrito recusou.
///
/// Só roda depois da falha do estrito: o caminho de um XML válido não muda.
/// A árvore é do mesmo tipo, montada a partir do [XmlTokenizer], com estes
/// reparos:
///
/// - antes da leitura, um passe de preparo põe as tags na forma canônica
///   (valores sem aspas ou com `<` incluídos), tira comentários,
///   instruções e doctype, e faz de todo `<` que não abre marcação completa
///   texto (comentário, CDATA, instrução ou doctype sem terminador, tag que
///   não fecha, com o `<` dos valores dela);
/// - um fechamento fecha o elemento aberto de mesmo nome mais interno (sem
///   diferença de caixa, se não houver um exato) e os que estão acima dele;
///   sem nenhum, é descartado;
/// - um elemento de [leaves] (nome local) não tem filhos: a abertura de
///   outro elemento o fecha. Um de [siblings] é fechado pela abertura de
///   outro de mesmo nome local (o `li` do HTML);
/// - comentários, instruções, doctype e declarações são descartados, e o
///   texto fora da raiz é ignorado. Um elemento depois do fechamento da
///   raiz reabre a raiz.
///
/// Linear no tamanho de [text]. `null` se não há elemento raiz.
///
/// [debugWork] recebe as unidades de texto examinadas, buscadas e copiadas
/// pelo preparo, os passos do [XmlTokenizer] e os elementos que entram e saem
/// da pilha.
XmlDocument? parseTolerantXml(
  String text, {
  Set<String> leaves = const {},
  Set<String> siblings = const {},
  WorkCounter? debugWork,
}) {
  final source = _Preparer(text, debugWork).run();
  final builder = _Builder(leaves, siblings, debugWork);
  final tokens = XmlTokenizer(source);
  while (true) {
    try {
      if (!tokens.moveNext()) break;
    } on XmlException {
      // A leitura segue uma unidade depois; a que falhou é texto.
      builder.text(source[tokens.start]);
      continue;
    }
    switch (tokens.kind) {
      case XmlTokenKind.startElement:
        builder.start(tokens);
      case XmlTokenKind.endElement:
        builder.end(tokens.name);
      case XmlTokenKind.text:
        builder.text(tokens.value);
      case XmlTokenKind.cdata:
        builder.cdata(tokens.value);
      case XmlTokenKind.comment:
      case XmlTokenKind.processing:
      case XmlTokenKind.doctype:
      case XmlTokenKind.declaration:
        break;
    }
  }
  assert(debugWork == null || debugWork.add(tokens.debugSteps));
  return builder.finish();
}

/// `document.recovered` (warning) de um documento do pacote em [path], na
/// linha de [failure] (o erro do estrito), como nos capítulos.
Diagnostic recoveredDiagnostic(XmlException failure, String path) {
  final line = failure.line;
  return Diagnostic(
    severity: DiagnosticSeverity.warning,
    code: DiagnosticCodes.recovered,
    message:
        'malformed document (${failure.message}); '
        'read in lenient mode',
    location: line == null ? path : '$path:$line',
  );
}

final class _Builder {
  _Builder(this.leaves, this.siblings, this._work);

  final WorkCounter? _work;

  final Set<String> leaves;
  final Set<String> siblings;
  final XmlDocument _document = XmlDocument();
  XmlElement? _root;

  /// Pilha dos elementos abertos, com o nome qualificado e o mesmo em
  /// minúsculas de cada um.
  final List<XmlElement> _open = [];
  final List<String> _names = [];
  final List<String> _folded = [];

  /// Por nome (exato e em minúsculas), as posições na pilha dos abertos com
  /// esse nome, da mais externa para a mais interna: um fechamento acha o
  /// par em O(1), sem varrer a pilha (`'<a>' * n + '</z>' * n` seria
  /// quadrático).
  final Map<String, List<int>> _byName = {};
  final Map<String, List<int>> _byFolded = {};

  /// Texto contíguo ainda não gravado: vira um nó só, como no estrito.
  final StringBuffer _text = StringBuffer();

  /// Abre o elemento do token atual de [token].
  void start(XmlTokenizer token) {
    _flush();
    // De um atributo repetido vale o primeiro.
    final seen = <String>{};
    final element = XmlElement(
      XmlName(token.name),
      attributes: [
        for (final a in token.attributes)
          if (seen.add(a.name))
            XmlAttribute(
              XmlName(a.name),
              a.value,
              singleQuoted: a.singleQuoted,
            ),
      ],
    );
    final root = _root;
    if (root == null) {
      _root = element;
      _document.append(element);
    } else {
      if (_open.isEmpty) _push(root);
      if (_open.length > 1) {
        final top = _open.last.name.local;
        if (leaves.contains(top) ||
            (top == element.name.local && siblings.contains(top))) {
          _popTo(_open.length - 1);
        }
      }
      _open.last.append(element);
    }
    if (!token.isSelfClosing) _push(element);
  }

  void end(String name) {
    assert(_work == null || _work.add(1));
    _flush();
    final exact = _byName[name];
    if (exact != null && exact.isNotEmpty) {
      _popTo(exact.last);
      return;
    }
    final folded = _byFolded[name.toLowerCase()];
    if (folded != null && folded.isNotEmpty) _popTo(folded.last);
  }

  void _push(XmlElement element) {
    assert(_work == null || _work.add(1));
    final name = element.name.qualified;
    final folded = name.toLowerCase();
    (_byName[name] ??= []).add(_open.length);
    (_byFolded[folded] ??= []).add(_open.length);
    _open.add(element);
    _names.add(name);
    _folded.add(folded);
  }

  /// Fecha os elementos acima da posição [length] da pilha (cada um sai uma
  /// vez: O(1) amortizado por abertura).
  void _popTo(int length) {
    while (_open.length > length) {
      assert(_work == null || _work.add(1));
      _byName[_names.removeLast()]!.removeLast();
      _byFolded[_folded.removeLast()]!.removeLast();
      _open.removeLast();
    }
  }

  void text(String value) {
    assert(_work == null || _work.add(value.length));
    if (_open.isNotEmpty) _text.write(value);
  }

  void cdata(String value) {
    _flush();
    if (_open.isNotEmpty) _open.last.append(XmlCDATA(value));
  }

  XmlDocument? finish() {
    _flush();
    return _root == null ? null : _document;
  }

  void _flush() {
    if (_text.isEmpty) return;
    _open.last.append(XmlText(_text.toString()));
    _text.clear();
  }
}

/// Primeira ocorrência de [pattern] a partir de uma posição, com a última
/// resposta guardada: perguntas em posições crescentes custam O(n) no total.
/// Só aceita posições crescentes (conferido em debug): uma posição menor
/// refaria a busca e o custo deixaria de ser linear.
final class _Finder {
  _Finder(this.text, this.pattern, this._work);

  final WorkCounter? _work;
  final String text;
  final String pattern;
  int _from = -1;
  int _at = -1;

  int next(int from) {
    assert(from >= _from, '$pattern: busca em $from depois de $_from');
    if (_from >= 0 && from >= _from && (_at < 0 || _at >= from)) return _at;
    _from = from;
    _at = text.indexOf(pattern, from);
    assert(
      _work == null || _work.add((_at < 0 ? text.length : _at) - from + 1),
    );
    return _at;
  }
}

/// O passe de preparo de [parseTolerantXml], linear. Na saída, todo `<` ou
/// abre uma unidade que o [XmlTokenizer] lê inteira, num token só, ou vira
/// `&lt;` (texto): a leitura nunca falha nem volta a um trecho, então não
/// pode ler como marcação o que o preparo tratou como conteúdo.
///
/// - Tag de abertura: reescrita na forma canônica (valores entre aspas
///   duplas, `<` e `"` como entidades), se os nomes são nomes XML; senão,
///   todo `<` dela vira `&lt;`.
/// - Fechamento: `</nome>`, se o nome é válido; senão, texto.
/// - Comentário, instrução (alvo com nome válido seguido de espaço ou `?>`)
///   e doctype terminados saem (a leitura os descartaria); CDATA terminado
///   fica. Sem terminador, ou com alvo inválido, viram texto.
/// - Qualquer outro `<` vira texto.
final class _Preparer {
  _Preparer(this.s, this._work)
    : _lt = _Finder(s, '<', _work),
      _quote = _Finder(s, '"', _work),
      _apostrophe = _Finder(s, "'", _work),
      _greaterThan = _Finder(s, '>', _work),
      _bracketOpen = _Finder(s, '[', _work),
      _bracketClose = _Finder(s, ']', _work),
      _commentEnd = _Finder(s, '-->', _work),
      _cdataEnd = _Finder(s, ']]>', _work),
      _processingEnd = _Finder(s, '?>', _work);

  final String s;
  final WorkCounter? _work;
  final _Finder _lt;
  final _Finder _quote;
  final _Finder _apostrophe;
  final _Finder _greaterThan;
  final _Finder _bracketOpen;
  final _Finder _bracketClose;
  final _Finder _commentEnd;
  final _Finder _cdataEnd;
  final _Finder _processingEnd;
  final StringBuffer _out = StringBuffer();
  int _copied = 0;

  String run() {
    var i = _lt.next(0);
    while (i >= 0) {
      i = _lt.next(_step(i));
    }
    if (_copied == 0) return s;
    _out.write(_slice(_copied));
    return _out.toString();
  }

  /// Trata o `<` em [i] e devolve de onde seguir, sempre adiante de tudo o
  /// que este passo examinou: nada é examinado duas vezes.
  int _step(int i) {
    assert(_count(1));
    if (s.startsWith('<!--', i)) {
      final end = _commentEnd.next(i + 4);
      return end < 0 ? _escape(i) : _drop(i, end + 3);
    }
    if (s.startsWith('<![CDATA[', i)) {
      final end = _cdataEnd.next(i + 9);
      return end < 0 ? _escape(i) : end + 3;
    }
    if (s.startsWith('<!DOCTYPE', i)) return _doctype(i);
    if (s.startsWith('<?', i)) return _processing(i);
    if (s.startsWith('</', i)) return _endTag(i);
    return _startTag(i);
  }

  /// `<` em [i] vira texto; segue depois dele.
  int _escape(int i) {
    _replace(i, i + 1, '&lt;');
    return i + 1;
  }

  /// Tira [start, end) do texto; segue em [end].
  int _drop(int start, int end) {
    _replace(start, end, '');
    return end;
  }

  /// Instrução ou declaração em [i]: sai se o alvo é um nome XML seguido de
  /// espaço ou `?>` e há `?>` adiante; senão, o `<` vira texto (a leitura
  /// falharia nele e leria o resto como conteúdo).
  int _processing(int i) {
    final nameEnd = _nameEnd(i + 2);
    if (nameEnd < 0) return _escape(i);
    if (!s.startsWith('?>', nameEnd) && !_isSpaceAt(nameEnd)) {
      return _escape(i);
    }
    final end = _processingEnd.next(nameEnd);
    return end < 0 ? _escape(i) : _drop(i, end + 2);
  }

  /// O doctype em [i] sai (a leitura o descartaria). Sem `>` (ou, com
  /// subconjunto interno, sem `]` e `>`), vira texto.
  int _doctype(int i) {
    final from = i + 9;
    final gt = _greaterThan.next(from);
    final open = _bracketOpen.next(from);
    if (open < 0 || (gt >= 0 && gt < open)) {
      return gt < 0 ? _escape(i) : _drop(i, gt + 1);
    }
    final close = _bracketClose.next(open + 1);
    if (close < 0) return _escape(i);
    final end = _greaterThan.next(close + 1);
    if (end >= 0) return _drop(i, end + 1);
    // Com `]` e sem `>` depois: todo `<` até o `]` vira texto e o preparo
    // segue depois dele. Seguir em i + 1 voltaria a buscar `>` em posições
    // menores, e cada doctype seguinte varreria até o fim (quadrático).
    _replace(i, close + 1, _slice(i, close + 1).replaceAll('<', '&lt;'));
    return close + 1;
  }

  /// Fechamento em [i]: `</nome>` se o nome é válido e só há espaço até o
  /// `>`; senão, o `<` vira texto.
  int _endTag(int i) {
    final nameEnd = _nameEnd(i + 2);
    if (nameEnd < 0) return _escape(i);
    final gt = _skipSpace(nameEnd);
    if (gt >= s.length || s.codeUnitAt(gt) != 0x3E) return _escape(i);
    _replace(i, gt + 1, '</${_slice(i + 2, nameEnd)}>');
    return gt + 1;
  }

  /// Tag de abertura em [start]: reescrita na forma canônica; se não é uma
  /// tag, todo `<` do trecho examinado vira texto.
  int _startTag(int start) {
    final n = s.length;
    // Fim do trecho examinado se a tag falha; os `<` nele estão em valores
    // entre aspas (um `<` fora de aspas encerra a tag).
    int fail(int end) {
      _replace(start, end, _slice(start, end).replaceAll('<', '&lt;'));
      return end;
    }

    final nameEnd = _nameEnd(start + 1);
    if (nameEnd < 0) return _escape(start);
    final attributes = <(String, String)>[];
    int finish(int gt, {bool selfClosing = false}) {
      final b = StringBuffer('<')..write(_slice(start + 1, nameEnd));
      for (final (name, value) in attributes) {
        b
          ..write(' ')
          ..write(name)
          ..write('="')
          ..write(value.replaceAll('<', '&lt;').replaceAll('"', '&quot;'))
          ..write('"');
      }
      b.write(selfClosing ? '/>' : '>');
      _replace(start, gt + 1, b.toString());
      return gt + 1;
    }

    var i = nameEnd;
    while (true) {
      i = _skipSpace(i);
      if (i >= n) return fail(n);
      final c = s.codeUnitAt(i);
      if (c == 0x3E) return finish(i);
      if (c == 0x2F && s.startsWith('/>', i)) {
        return finish(i + 1, selfClosing: true);
      }
      if (c == 0x3C) return fail(i);
      final attributeEnd = _nameEnd(i);
      if (attributeEnd < 0) {
        // Barra solta, aspa ou outro lixo entre os atributos: pulado.
        if (c == 0x22 || c == 0x27) {
          final (close, cut) = _quoted(i);
          if (cut >= 0) {
            return finish(cut, selfClosing: s.codeUnitAt(cut - 1) == 0x2F);
          }
          if (close < 0) return fail(i + 1);
          i = close + 1;
        } else {
          i++;
        }
        continue;
      }
      final attribute = _slice(i, attributeEnd);
      i = _skipSpace(attributeEnd);
      var value = '';
      if (i < n && s.codeUnitAt(i) == 0x3D) {
        i = _skipSpace(i + 1);
        if (i >= n) return fail(n);
        final q = s.codeUnitAt(i);
        if (q == 0x22 || q == 0x27) {
          final (close, cut) = _quoted(i);
          if (cut >= 0) {
            final slash = s.codeUnitAt(cut - 1) == 0x2F && cut - 1 > i;
            attributes.add((attribute, _slice(i + 1, slash ? cut - 1 : cut)));
            return finish(cut, selfClosing: slash);
          }
          if (close < 0) return fail(i + 1);
          value = _slice(i + 1, close);
          i = close + 1;
        } else {
          final valueStart = i;
          while (i < n) {
            final v = s.codeUnitAt(i);
            if (isXmlSpace(v) || v == 0x3E || v == 0x3C) break;
            i++;
          }
          assert(_count(i - valueStart));
          // `href=a.xhtml/>`: a barra é do auto-fechamento.
          if (i < n && s.codeUnitAt(i) == 0x3E && s.codeUnitAt(i - 1) == 0x2F) {
            i--;
          }
          value = _slice(valueStart, i);
        }
      }
      attributes.add((attribute, value));
    }
  }

  /// O valor entre aspas aberto em [i]: `(aspa de fechamento, −1)`, ou
  /// `(−1, posição de um >)` quando a aspa, ao que tudo indica, não fecha.
  ///
  /// Com um `<` antes da aspa de fechamento (ou sem ela) e um `>` antes
  /// desse `<`, a aspa é tida por perdida (`href="a.xhtml id="b"/>`, comum
  /// em OPF editado à mão) e a tag termina nesse `>`: sem isso, as aspas
  /// ficariam fora de fase até o fim do arquivo e levariam as tags
  /// seguintes. Sem `>` antes do `<` (`href="<item …/>"`), o valor vai até
  /// a aspa e o `<` dele é texto: não vira um elemento fantasma.
  (int, int) _quoted(int i) {
    final close = (s.codeUnitAt(i) == 0x22 ? _quote : _apostrophe).next(i + 1);
    final lt = _lt.next(i + 1);
    if (lt >= 0 && (close < 0 || lt < close)) {
      final gt = _greaterThan.next(i + 1);
      if (gt >= 0 && gt < lt) return (-1, gt);
    }
    return (close, -1);
  }

  void _replace(int start, int end, String value) {
    _out
      ..write(_slice(_copied, start))
      ..write(value);
    _copied = end;
  }

  int _skipSpace(int i) {
    var k = i;
    while (k < s.length && isXmlSpace(s.codeUnitAt(k))) {
      k++;
    }
    assert(_count(k - i + 1));
    return k;
  }

  int _nameEnd(int i) {
    final end = xmlNameEnd(s, i);
    assert(_count(end < 0 ? 1 : end - i));
    return end;
  }

  String _slice(int from, [int? to]) {
    assert(_count((to ?? s.length) - from));
    return s.substring(from, to);
  }

  bool _count(int steps) => _work == null || _work.add(steps);

  bool _isSpaceAt(int i) => i < s.length && isXmlSpace(s.codeUnitAt(i));
}
