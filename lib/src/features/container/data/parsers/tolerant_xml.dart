import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/xml/linear_html5_entities.dart';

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
/// ou nav) que o `XmlDocument.parse` estrito recusou.
///
/// Só roda depois da falha do estrito: o caminho de um XML válido não muda.
/// A árvore é a do `package:xml`, montada a partir do `parseEvents` não
/// validante (entidades HTML5, como no estrito), com estes reparos:
///
/// - antes da leitura, as tags de abertura são reescritas com os valores
///   entre aspas (atributo sem aspas, ou com `<` no valor), o doctype sai,
///   e um comentário, CDATA, instrução ou doctype sem terminador vira texto;
/// - um fechamento fecha o elemento aberto de mesmo nome mais interno (sem
///   diferença de caixa, se não houver um exato) e os que estão acima dele;
///   sem nenhum, é descartado;
/// - um elemento de [leaves] (nome local) não tem filhos: a abertura de
///   outro elemento o fecha. Um de [siblings] é fechado pela abertura de
///   outro de mesmo nome local (o `li` do HTML);
/// - um `<` que não inicia marcação fica no texto;
/// - comentários, instruções, doctype e declarações são descartados, e o
///   texto fora da raiz é ignorado. Um elemento depois do fechamento da
///   raiz reabre a raiz.
///
/// Linear no tamanho de [text]. `null` se não há elemento raiz.
XmlDocument? parseTolerantXml(
  String text, {
  Set<String> leaves = const {},
  Set<String> siblings = const {},
}) {
  final source = _Preparer(text).run();
  final builder = _Builder(leaves, siblings);
  final iterator = parseEvents(
    source,
    entityMapping: linearHtml5Entities,
    withLocation: true,
  ).iterator;
  // Fim do último evento: num erro, o `package:xml` pula esse caractere.
  var cursor = 0;
  while (true) {
    final XmlEvent event;
    try {
      if (!iterator.moveNext()) break;
      event = iterator.current;
    } on XmlException {
      builder.text(source[cursor]);
      cursor++;
      continue;
    }
    cursor = event.stop!;
    switch (event) {
      case XmlStartElementEvent():
        builder.start(event);
      case XmlEndElementEvent():
        builder.end(event.name);
      case XmlTextEvent():
        builder.text(event.value);
      case XmlCDATAEvent():
        builder.cdata(event.value);
      case XmlCommentEvent():
      case XmlProcessingEvent():
      case XmlDoctypeEvent():
      case XmlDeclarationEvent():
        break;
    }
  }
  return builder.finish();
}

/// `document.recovered` (warning) de um documento do pacote em [path], na
/// linha de [failure] (o erro do estrito), como nos capítulos.
Diagnostic recoveredDiagnostic(XmlException failure, String path) {
  final line = switch (failure) {
    XmlFormatException(buffer: _?, position: _?, :final line) => line,
    _ => null,
  };
  return Diagnostic(
    severity: DiagnosticSeverity.warning,
    code: DiagnosticCodes.recovered,
    message:
        'documento malformado (${failure.message}); '
        'lido pelo modo tolerante',
    location: line == null ? path : '$path:$line',
  );
}

final class _Builder {
  _Builder(this.leaves, this.siblings);

  final Set<String> leaves;
  final Set<String> siblings;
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

  void start(XmlStartElementEvent event) {
    _flush();
    var attributes = event.attributes;
    final seen = <String>{};
    if (!attributes.every((a) => seen.add(a.name))) {
      // Atributo repetido: vale o primeiro.
      seen.clear();
      attributes = [
        for (final a in attributes)
          if (seen.add(a.name)) a,
      ];
    }
    // Montado como no `XmlDocument.parse` (`XmlElement.tag` com um `map`
    // dos atributos do evento): outra forma de montar o elemento torna
    // polimórficos laços do `package:xml` que o estrito também usa, e a
    // abertura de um livro válido custava +0,08% em instruções.
    final element = XmlElement.tag(
      event.name,
      attributes: attributes.map(
        (a) =>
            XmlAttribute(XmlName.fromString(a.name), a.value, a.attributeType),
      ),
    );
    final root = _root;
    if (root == null) {
      _root = element;
    } else {
      if (_open.isEmpty) _push(root);
      if (_open.length > 1) {
        final top = _open.last.name.local;
        if (leaves.contains(top) ||
            (top == element.name.local && siblings.contains(top))) {
          _popTo(_open.length - 1);
        }
      }
      _open.last.children.add(element);
    }
    if (!event.isSelfClosing) _push(element);
  }

  void end(String name) {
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
      _byName[_names.removeLast()]!.removeLast();
      _byFolded[_folded.removeLast()]!.removeLast();
      _open.removeLast();
    }
  }

  void text(String value) {
    if (_open.isNotEmpty) _text.write(value);
  }

  void cdata(String value) {
    _flush();
    if (_open.isNotEmpty) _open.last.children.add(XmlCDATA(value));
  }

  XmlDocument? finish() {
    _flush();
    final root = _root;
    return root == null ? null : XmlDocument([root]);
  }

  void _flush() {
    if (_text.isEmpty) return;
    _open.last.children.add(XmlText(_text.toString()));
    _text.clear();
  }
}

/// Primeira ocorrência de [pattern] a partir de uma posição, com a última
/// resposta guardada: perguntas em posições crescentes custam O(n) no total.
final class _Finder {
  _Finder(this.text, this.pattern);

  final String text;
  final String pattern;
  int _from = -1;
  int _at = -1;

  int next(int from) {
    if (_from >= 0 && from >= _from && (_at < 0 || _at >= from)) return _at;
    _from = from;
    _at = text.indexOf(pattern, from);
    return _at;
  }
}

/// O passe de preparo de [parseTolerantXml], linear: reescreve as tags de
/// abertura que o `package:xml` não leria (valor sem aspas ou com `<`) e
/// troca por `&lt;` o `<` de um comentário, CDATA ou instrução sem
/// terminador. Pula o conteúdo dos que terminam.
final class _Preparer {
  _Preparer(this.s)
    : _lt = _Finder(s, '<'),
      _quote = _Finder(s, '"'),
      _apostrophe = _Finder(s, "'"),
      _greaterThan = _Finder(s, '>'),
      _bracketOpen = _Finder(s, '['),
      _bracketClose = _Finder(s, ']'),
      _sections = [
        ('<!--', _Finder(s, '-->')),
        ('<![CDATA[', _Finder(s, ']]>')),
        ('<?', _Finder(s, '?>')),
      ];

  final String s;
  final _Finder _lt;
  final _Finder _quote;
  final _Finder _apostrophe;
  final _Finder _greaterThan;
  final _Finder _bracketOpen;
  final _Finder _bracketClose;
  final List<(String, _Finder)> _sections;

  /// Onde seguir depois de um [_readTag] que falhou: a primeira posição que
  /// ele não examinou (nada é examinado duas vezes).
  int _resume = 0;

  /// Se o `<` do [_readTag] que falhou nunca abre uma tag (aspas sem
  /// fechamento até o fim): vira texto já aqui.
  bool _hopeless = false;
  final StringBuffer _out = StringBuffer();
  int _copied = 0;

  String run() {
    var i = _lt.next(0);
    while (i >= 0) {
      i = _lt.next(_step(i));
    }
    if (_copied == 0) return s;
    _out.write(s.substring(_copied));
    return _out.toString();
  }

  /// Trata o `<` em [i] e devolve de onde seguir, sempre adiante de tudo o
  /// que este passo examinou: o preparo é linear.
  int _step(int i) {
    for (final (open, close) in _sections) {
      if (!s.startsWith(open, i)) continue;
      final end = close.next(i + open.length);
      if (end >= 0) return end + close.pattern.length;
      _replace(i, i + 1, '&lt;');
      return i + 1;
    }
    if (s.startsWith('<!DOCTYPE', i)) return _doctype(i);
    final tag = _readTag(i);
    if (tag == null) {
      if (_hopeless) _replace(i, i + 1, '&lt;');
      return _resume;
    }
    if (tag.repaired) _replace(i, tag.end, tag.toXml());
    return tag.end;
  }

  /// O doctype em [i] sai do texto (a leitura o descartaria). Sem `>` (ou,
  /// com subconjunto interno, sem `]` e `>`), vira texto: o `package:xml`
  /// varreria até o fim a cada tentativa.
  int _doctype(int i) {
    final from = i + 9;
    final gt = _greaterThan.next(from);
    final open = _bracketOpen.next(from);
    var end = gt;
    if (open >= 0 && (gt < 0 || open < gt)) {
      final close = _bracketClose.next(open + 1);
      end = close < 0 ? -1 : _greaterThan.next(close + 1);
    }
    if (end < 0) {
      _replace(i, i + 1, '&lt;');
      return i + 1;
    }
    _replace(i, end + 1, '');
    return end + 1;
  }

  void _replace(int start, int end, String value) {
    _out
      ..write(s.substring(_copied, start))
      ..write(value);
    _copied = end;
  }

  /// A tag de abertura que começa no `<` em [start], com atributos com ou
  /// sem aspas (sem valor, vazio), ou `null` se ali não há uma terminada
  /// antes do próximo `<` fora de aspas; nesse caso, [_resume] e
  /// [_hopeless] dizem como seguir.
  _Tag? _readTag(int start) {
    final n = s.length;
    _hopeless = false;
    var i = start + 1;
    _Tag? fail(int resume) {
      _resume = resume;
      return null;
    }

    if (i >= n || !_isNameStart(s.codeUnitAt(i))) return fail(i);
    final nameEnd = _nameEnd(i);
    final name = s.substring(i, nameEnd);
    i = nameEnd;
    final attributes = <(String, String)>[];
    var repaired = false;
    while (true) {
      i = _skipSpace(i);
      if (i >= n) return fail(n);
      final c = s.codeUnitAt(i);
      if (c == 0x3E) return _Tag(name, attributes, false, i + 1, repaired);
      if (c == 0x2F) {
        if (i + 1 < n && s.codeUnitAt(i + 1) == 0x3E) {
          return _Tag(name, attributes, true, i + 2, repaired);
        }
        i++;
        repaired = true;
        continue;
      }
      // O `<` ainda não foi examinado como início de tag.
      if (c == 0x3C) return fail(i);
      if (!_isNameStart(c)) {
        i++;
        repaired = true;
        continue;
      }
      final attributeEnd = _nameEnd(i);
      final attribute = s.substring(i, attributeEnd);
      i = _skipSpace(attributeEnd);
      var value = '';
      if (i < n && s.codeUnitAt(i) == 0x3D) {
        i = _skipSpace(i + 1);
        if (i >= n) return fail(n);
        final q = s.codeUnitAt(i);
        if (q == 0x22 || q == 0x27) {
          final close = (q == 0x22 ? _quote : _apostrophe).next(i + 1);
          if (close < 0) {
            _hopeless = true;
            return fail(i + 1);
          }
          value = s.substring(i + 1, close);
          if (value.contains('<')) repaired = true;
          i = close + 1;
        } else {
          repaired = true;
          final valueStart = i;
          while (i < n) {
            final v = s.codeUnitAt(i);
            if (_isSpace(v) || v == 0x3E || v == 0x3C) break;
            i++;
          }
          // `href=a.xhtml/>`: a barra é do auto-fechamento.
          if (i < n && s.codeUnitAt(i) == 0x3E && s.codeUnitAt(i - 1) == 0x2F) {
            i--;
          }
          value = s.substring(valueStart, i);
        }
      } else {
        repaired = true;
      }
      attributes.add((attribute, value));
    }
  }

  int _skipSpace(int i) {
    while (i < s.length && _isSpace(s.codeUnitAt(i))) {
      i++;
    }
    return i;
  }

  int _nameEnd(int i) {
    final n = s.length;
    while (i < n) {
      final c = s.codeUnitAt(i);
      if (_isSpace(c) ||
          c == 0x3E ||
          c == 0x2F ||
          c == 0x3C ||
          c == 0x3D ||
          c == 0x22 ||
          c == 0x27) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

  static bool _isNameStart(int c) =>
      (c >= 0x61 && c <= 0x7A) ||
      (c >= 0x41 && c <= 0x5A) ||
      c == 0x5F ||
      c == 0x3A ||
      c >= 0xC0;
}

/// Tag de abertura lida pelo [_Preparer]; [end] é a posição depois do `>`.
final class _Tag {
  _Tag(this.name, this.attributes, this.selfClosing, this.end, this.repaired);

  final String name;

  /// Valores crus (entidades ainda não decodificadas).
  final List<(String, String)> attributes;
  final bool selfClosing;
  final int end;

  /// Se o `package:xml` não leria a tag como está.
  final bool repaired;

  /// A tag com os valores entre aspas; `<` e `"` no valor viram entidades.
  String toXml() {
    final b = StringBuffer('<$name');
    for (final (name, value) in attributes) {
      b.write(' $name="');
      b.write(value.replaceAll('<', '&lt;').replaceAll('"', '&quot;'));
      b.write('"');
    }
    return (b..write(selfClosing ? '/>' : '>')).toString();
  }
}
