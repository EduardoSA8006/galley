import 'dart:collection';

import 'linear_html5_entities.dart';

/// Árvore mínima de um XML, com os nomes e as peculiaridades do `package:xml`
/// 6.6.1, só com o que os parsers do pacote usam.
///
/// Nenhum percurso é recursivo: a profundidade do documento não estoura a
/// pilha.
sealed class XmlNode {
  XmlNode? _parent;

  /// O nó que contém este; nulo na raiz da árvore.
  XmlNode? get parent => _parent;

  /// O elemento que contém este nó; nulo se o pai é o documento.
  XmlElement? get parentElement {
    final parent = _parent;
    return parent is XmlElement ? parent : null;
  }

  /// O documento da árvore (o próprio nó, se for ele); nulo sem documento.
  XmlDocument? get document {
    var node = this;
    for (var parent = node._parent; parent != null; parent = node._parent) {
      node = parent;
    }
    return node is XmlDocument ? node : null;
  }

  /// Os filhos, na ordem. Só para leitura: quem inclui é o [append].
  List<XmlNode> get children => const [];

  /// O conteúdo de texto, CDATA, comentário e instrução; nulo nos outros.
  String? get value => null;

  /// Os filhos que são elementos.
  Iterable<XmlElement> get childElements => children.whereType();

  /// Os elementos abaixo deste nó, na ordem do documento.
  Iterable<XmlElement> get descendantElements => _Descendants(this).whereType();

  /// Os [descendantElements] com o nome qualificado [qualified].
  Iterable<XmlElement> findAllElements(String qualified) =>
      descendantElements.where((e) => e.name.qualified == qualified);

  /// Todo o texto e CDATA abaixo deste nó.
  String get innerText {
    final out = StringBuffer();
    for (final node in _Descendants(this)) {
      if (node is XmlText || node is XmlCDATA) out.write(node.value);
    }
    return out.toString();
  }

  /// O XML dos filhos, escrito como o `XmlWriter` do `package:xml`: cada
  /// atributo com as aspas do original, `<i></i>` distinto de `<br/>`.
  String get innerXml {
    final out = StringBuffer();
    // Nós a escrever e, já prontos, os fechamentos dos elementos abertos.
    final pending = <Object>[...children.reversed];
    while (pending.isNotEmpty) {
      switch (pending.removeLast()) {
        case final String endTag:
          out.write(endTag);
        case final XmlElement e:
          final name = e.name.qualified;
          out.write('<$name');
          for (final a in e.attributes) {
            out
              ..write(' ${a.name.qualified}=')
              ..write(
                encodeXmlAttribute(a.value, singleQuoted: a.singleQuoted),
              );
          }
          if (e.children.isEmpty && e.selfClosing) {
            out.write('/>');
          } else {
            out.write('>');
            pending
              ..add('</$name>')
              ..addAll(e.children.reversed);
          }
        case XmlText(:final value):
          out.write(encodeXmlText(value));
        case XmlCDATA(:final value):
          out.write('<![CDATA[$value]]>');
        case XmlComment(:final value):
          out.write('<!--$value-->');
        case XmlProcessing(:final target, :final value):
          out.write(value.isEmpty ? '<?$target?>' : '<?$target $value?>');
      }
    }
    return out.toString();
  }

  /// Inclui [child], ainda sem pai, depois dos outros filhos.
  void append(XmlNode child) =>
      throw UnsupportedError('$runtimeType has no children');
}

/// Nó com filhos.
sealed class _XmlParent extends XmlNode {
  @override
  List<XmlNode> children = const [];

  @override
  void append(XmlNode child) {
    assert(child is! XmlDocument && child._parent == null);
    child._parent = this;
    if (children.isEmpty) {
      children = [child];
    } else {
      children.add(child);
    }
  }
}

/// Um documento. A declaração e o doctype não entram na árvore.
final class XmlDocument extends _XmlParent {
  /// O primeiro elemento; lança [StateError] num documento sem nenhum.
  XmlElement get rootElement => childElements.first;
}

/// Um elemento.
final class XmlElement extends _XmlParent {
  /// Cria o elemento, sem pai nem filhos. O nome e os atributos passam a ser
  /// dele e não podem ser usados noutro.
  XmlElement(
    this.name, {
    Iterable<XmlAttribute> attributes = const [],
    this.selfClosing = true,
  }) : attributes = List.of(attributes, growable: false) {
    name._attach(this);
    for (final a in this.attributes) {
      a.name._attach(this);
    }
  }

  /// O nome.
  final XmlName name;

  /// Os atributos, na ordem, repetidos incluídos.
  final List<XmlAttribute> attributes;

  /// Se o [innerXml] do pai o escreve como `<a/>` quando não tem filhos.
  bool selfClosing;

  /// O valor do primeiro atributo com o nome qualificado [qualified].
  String? getAttribute(String qualified) {
    for (final a in attributes) {
      if (a.name.qualified == qualified) return a.value;
    }
    return null;
  }
}

/// Um atributo.
final class XmlAttribute {
  /// Cria o atributo.
  XmlAttribute(this.name, this.value, {this.singleQuoted = false});

  /// O nome.
  final XmlName name;

  /// O valor, com as entidades decodificadas.
  final String value;

  /// Se o valor é escrito entre aspas simples.
  final bool singleQuoted;
}

/// Nome de um elemento ou atributo.
final class XmlName {
  /// Separa [qualified] no primeiro `:`, que só é de prefixo se não está no
  /// começo.
  factory XmlName(String qualified) {
    final colon = qualified.indexOf(':');
    return colon > 0
        ? XmlName._(
            qualified,
            qualified.substring(0, colon),
            qualified.substring(colon + 1),
          )
        : XmlName._(qualified, null, qualified);
  }

  XmlName._(this.qualified, this.prefix, this.local);

  /// O nome como escrito, com o prefixo.
  final String qualified;

  /// O prefixo; nulo sem ele.
  final String? prefix;

  /// O nome sem o prefixo.
  final String local;

  XmlElement? _owner;

  void _attach(XmlElement owner) {
    assert(_owner == null, '$qualified já é de outro elemento');
    _owner = owner;
  }

  /// O namespace declarado no elemento ou acima dele, como no `package:xml`:
  /// atributo sem prefixo também herda o namespace padrão (a norma diz que
  /// não), e `xml:` sem declaração dá nulo.
  String? get namespaceUri {
    final declaration = prefix == null ? 'xmlns' : 'xmlns:$prefix';
    for (var e = _owner; e != null; e = e.parentElement) {
      final uri = e.getAttribute(declaration);
      if (uri != null) return uri;
    }
    return null;
  }
}

/// Texto, com as entidades decodificadas.
final class XmlText extends XmlNode {
  /// Cria o texto.
  XmlText(this.value);

  @override
  final String value;
}

/// Uma seção CDATA.
final class XmlCDATA extends XmlNode {
  /// Cria a seção.
  XmlCDATA(this.value);

  @override
  final String value;
}

/// Um comentário.
final class XmlComment extends XmlNode {
  /// Cria o comentário.
  XmlComment(this.value);

  @override
  final String value;
}

/// Uma instrução de processamento.
final class XmlProcessing extends XmlNode {
  /// Cria a instrução.
  XmlProcessing(this.target, this.value);

  /// O alvo.
  final String target;

  @override
  final String value;
}

/// Os nós abaixo de um, na ordem do documento, sem ele.
final class _Descendants extends IterableBase<XmlNode> {
  _Descendants(this._start);

  final XmlNode _start;

  @override
  Iterator<XmlNode> get iterator => _DescendantsIterator(_start);
}

final class _DescendantsIterator implements Iterator<XmlNode> {
  _DescendantsIterator(XmlNode start) : _pending = [...start.children.reversed];

  final List<XmlNode> _pending;

  @override
  late XmlNode current;

  @override
  bool moveNext() {
    if (_pending.isEmpty) return false;
    current = _pending.removeLast();
    final children = current.children;
    if (children.isNotEmpty) _pending.addAll(children.reversed);
    return true;
  }
}
