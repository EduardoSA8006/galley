/// Os namespaces declarados num ponto da árvore, imutáveis: o elemento que não
/// declara nenhum usa o escopo do pai, e o que declara cria outro a partir
/// dele.
///
/// Os prefixos ficam numa árvore de busca balanceada que os escopos
/// compartilham: declarar e consultar custam O(log n), sem copiar os de cima
/// nem subir por eles, mesmo com um prefixo novo por nível.
final class XmlScope {
  const XmlScope._(this._defaultUri, this._prefixes, this._steps);

  /// Sem nenhuma declaração.
  static const empty = XmlScope._(null, null, null);

  final String? _defaultUri;
  final _Binding? _prefixes;

  /// Contador dos testes de tempo linear, um por árvore; nulo sem `assert`.
  final _Steps? _steps;

  /// Passos gastos para montar e consultar os escopos desta árvore; só conta
  /// com os `assert` ligados, a partir da primeira declaração.
  int get debugSteps => _steps?.count ?? 0;

  /// Este escopo com [uri] no namespace padrão.
  XmlScope withDefault(String uri) =>
      XmlScope._(uri, _prefixes, _counted(_steps));

  /// Este escopo com [prefix] ligado a [uri].
  XmlScope withPrefix(String prefix, String uri) {
    final steps = _counted(_steps);
    return XmlScope._(
      _defaultUri,
      _Binding.insert(_prefixes, prefix, uri, steps),
      steps,
    );
  }

  /// O namespace de [prefix] (nulo: o padrão), ou nulo se não foi declarado.
  String? lookup(String? prefix) {
    assert(_count(_steps));
    if (prefix == null) return _defaultUri;
    for (var node = _prefixes; node != null;) {
      assert(_count(_steps));
      final order = prefix.compareTo(node.prefix);
      if (order == 0) return node.uri;
      node = order < 0 ? node.left : node.right;
    }
    return null;
  }

  static _Steps? _counted(_Steps? steps) {
    var counter = steps;
    assert(() {
      counter ??= _Steps();
      return _count(counter);
    }());
    return counter;
  }
}

final class _Steps {
  int count = 0;
}

bool _count(_Steps? steps) {
  steps?.count++;
  return true;
}

/// Nó de uma árvore AA imutável (a inserção copia só o caminho até o nó).
final class _Binding {
  const _Binding(this.prefix, this.uri, this.level, this.left, this.right);

  final String prefix;
  final String uri;
  final int level;
  final _Binding? left;
  final _Binding? right;

  /// Recursiva na altura da árvore, até 2·log2 do número de prefixos.
  static _Binding insert(
    _Binding? node,
    String prefix,
    String uri,
    _Steps? steps,
  ) {
    assert(_count(steps));
    if (node == null) return _Binding(prefix, uri, 1, null, null);
    final order = prefix.compareTo(node.prefix);
    if (order == 0) return node._with(uri, node.level, node.left, node.right);
    return order < 0
        ? node
              ._with(
                node.uri,
                node.level,
                insert(node.left, prefix, uri, steps),
                node.right,
              )
              ._skew()
              ._split()
        : node
              ._with(
                node.uri,
                node.level,
                node.left,
                insert(node.right, prefix, uri, steps),
              )
              ._skew()
              ._split();
  }

  _Binding _with(String uri, int level, _Binding? left, _Binding? right) =>
      _Binding(prefix, uri, level, left, right);

  _Binding _skew() {
    final l = left;
    if (l == null || l.level != level) return this;
    return l._with(l.uri, l.level, l.left, _with(uri, level, l.right, right));
  }

  _Binding _split() {
    final r = right;
    if (r == null || r.right?.level != level) return this;
    return r._with(
      r.uri,
      r.level + 1,
      _with(uri, level, left, r.left),
      r.right,
    );
  }
}
