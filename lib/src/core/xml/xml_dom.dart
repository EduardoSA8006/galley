import 'dart:collection';

import 'package:meta/meta.dart';

import 'linear_html5_entities.dart';
import 'xml_scope.dart';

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

  List<XmlNode> get _children => const [];

  /// O conteúdo de texto, CDATA, comentário e instrução; nulo nos outros.
  String? get value => null;

  /// Os filhos que são elementos.
  Iterable<XmlElement> get childElements => _children.whereType();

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
    final pending = <Object>[..._children.reversed];
    while (pending.isNotEmpty) {
      switch (pending.removeLast()) {
        case final String endTag:
          out.write(endTag);
        case final XmlElement e:
          final name = e.name.qualified;
          out.write('<$name');
          for (final a in e._attributes) {
            out
              ..write(' ${a.name.qualified}=')
              ..write(
                encodeXmlAttribute(a.value, singleQuoted: a.singleQuoted),
              );
          }
          if (e._children.isEmpty && e.selfClosing) {
            out.write('/>');
          } else {
            out.write('>');
            pending
              ..add('</$name>')
              ..addAll(e._children.reversed);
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
  List<XmlNode> _children = const [];

  /// A visão de leitura de [_children], criada no primeiro acesso.
  List<XmlNode>? _view;

  @override
  List<XmlNode> get children =>
      _children.isEmpty ? const [] : _view ??= UnmodifiableListView(_children);

  @override
  void append(XmlNode child) {
    assert(child is! XmlDocument && child._parent == null);
    child._parent = this;
    if (_children.isEmpty) {
      _children = [child];
    } else {
      _children.add(child);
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
  }) : _attributes = List.of(attributes, growable: false) {
    name._attach(this);
    for (final a in _attributes) {
      a.name._attach(this);
      if (a.name._isDeclaration) _declares = true;
    }
  }

  /// Se algum atributo declara um namespace.
  bool _declares = false;

  /// Os namespaces que valem aqui. Um elemento sem pai só tem os dele; ao
  /// entrar noutro ([append]), passa a ter também os de cima.
  XmlScope get _scope => _resolvedScope ??= _scopeIn(XmlScope.empty);
  XmlScope? _resolvedScope;

  XmlScope _scopeIn(XmlScope outer) {
    if (!_declares) return outer;
    var scope = outer;
    // De trás para a frente: do atributo repetido vale o primeiro.
    for (final a in _attributes.reversed) {
      if (!a.name._isDeclaration) continue;
      scope = a.name.prefix == null
          ? scope.withDefault(a.value)
          : scope.withPrefix(a.name.local, a.value);
    }
    return scope;
  }

  /// Passos gastos com os namespaces desta árvore, para os testes de tempo
  /// linear.
  @visibleForTesting
  int get debugScopeSteps => _scope.debugSteps;

  /// Inclui [child] depois dos outros filhos.
  ///
  /// Um elemento entra sem filhos e os recebe depois: os namespaces dele são
  /// resolvidos aqui, e os dos filhos partem deles. Já com filhos, lança
  /// [StateError].
  @override
  void append(XmlNode child) {
    if (child is XmlElement) {
      if (child._children.isNotEmpty) {
        throw StateError('Append an element before adding its children');
      }
      child._resolvedScope = child._scopeIn(_scope);
    }
    super.append(child);
  }

  /// O nome.
  final XmlName name;

  /// Os atributos, na ordem, repetidos incluídos.
  List<XmlAttribute> get attributes => _attributes.isEmpty
      ? const []
      : _attributesView ??= UnmodifiableListView(_attributes);

  final List<XmlAttribute> _attributes;
  List<XmlAttribute>? _attributesView;

  /// Se o [innerXml] do pai o escreve como `<a/>` quando não tem filhos.
  bool selfClosing;

  /// O valor do primeiro atributo com o nome qualificado [qualified].
  String? getAttribute(String qualified) {
    for (final a in _attributes) {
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

  /// Se um atributo com este nome declara um namespace.
  ///
  /// O começo primeiro: quase nenhum atributo passa dele, e isto roda em
  /// todos.
  bool get _isDeclaration =>
      qualified.startsWith('xmlns') &&
      (prefix == null ? qualified == 'xmlns' : prefix == 'xmlns');

  void _attach(XmlElement owner) {
    assert(_owner == null, '$qualified já é de outro elemento');
    _owner = owner;
  }

  /// O namespace declarado no elemento ou acima dele, como no `package:xml`:
  /// atributo sem prefixo também herda o namespace padrão (a norma diz que
  /// não), e `xml:` sem declaração dá nulo.
  String? get namespaceUri => _owner?._scope.lookup(prefix);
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
  _DescendantsIterator(XmlNode start)
    : _pending = [...start._children.reversed];

  final List<XmlNode> _pending;

  @override
  late XmlNode current;

  @override
  bool moveNext() {
    if (_pending.isEmpty) return false;
    current = _pending.removeLast();
    final children = current._children;
    if (children.isNotEmpty) _pending.addAll(children.reversed);
    return true;
  }
}
