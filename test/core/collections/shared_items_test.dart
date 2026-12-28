import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/collections/shared_items.dart';

void main() {
  test('as listas se comportam como as não modificáveis comuns', () {
    for (final items in [
      <String>[],
      ['a'],
      ['a', 'b', 'a'],
    ]) {
      final shared = SharedItems(items);
      for (final (actual, expected) in [
        (shared.list, items),
        (shared.listWith('z'), [...items, 'z']),
        (shared.listWith('a'), [...items, 'a']),
      ]) {
        expect(actual, expected);
        expect('$actual', '$expected');
        expect(actual.length, expected.length);
        expect(actual.toList(), expected);
        expect(actual.reversed, expected.reversed);
        for (final x in ['a', 'b', 'z', null, 1]) {
          expect(actual.contains(x), expected.contains(x), reason: '$x');
        }
        expect(() => actual.add('x'), throwsUnsupportedError);
        expect(actual.clear, throwsUnsupportedError);
        expect(() => actual[0] = 'x', throwsUnsupportedError);
        expect(() => actual[actual.length], throwsRangeError);
        expect(() => actual[-1], throwsRangeError);
      }
    }
  });

  test('não acompanha mudanças na lista de origem', () {
    final items = ['a'];
    final shared = SharedItems(items);
    items.add('b');
    expect(shared.list, ['a']);
  });
}
