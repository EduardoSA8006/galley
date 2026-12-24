import 'dart:collection';

/// Itens que muitos objetos têm em comum, guardados uma vez só.
///
/// Num livro forjado, milhares de elementos dividem milhares de valores;
/// copiar a lista para cada um custaria o produto dos dois, em tempo e
/// memória.
final class SharedItems<E> {
  /// Guarda uma cópia de [items].
  SharedItems(Iterable<E> items) : _items = List.of(items, growable: false);

  final List<E> _items;
  late final Set<E> _set = _items.toSet();

  /// Se [item] é um deles, sem percorrer a lista.
  bool contains(Object? item) => _set.contains(item);

  /// Os itens, numa lista não modificável e sem cópia.
  late final List<E> list = _SharedList(_items, this);

  /// Os itens e [last] no fim, numa lista não modificável e sem cópia.
  List<E> listWith(E last) => _SharedList(_Appended(_items, last), this, last);
}

final class _SharedList<E> extends UnmodifiableListView<E> {
  _SharedList(List<E> super.source, this._shared, [this._last]);

  final SharedItems<E> _shared;
  final E? _last;

  @override
  bool contains(Object? element) =>
      _shared.contains(element) || (element != null && element == _last);
}

final class _Appended<E> extends ListBase<E> {
  _Appended(this._head, this._last);

  final List<E> _head;
  final E _last;

  @override
  int get length => _head.length + 1;

  @override
  set length(int value) => throw UnsupportedError('unmodifiable');

  @override
  E operator [](int index) => index == _head.length ? _last : _head[index];

  @override
  void operator []=(int index, E value) =>
      throw UnsupportedError('unmodifiable');
}
