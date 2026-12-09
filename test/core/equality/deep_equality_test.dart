import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/equality/deep_equality.dart';

void main() {
  group('deepListEquals / deepListHash', () {
    test('listas aninhadas iguais: iguais e com o mesmo hash', () {
      final a = [
        1,
        [2, 3],
        {'k': 'v'},
      ];
      final b = [
        1,
        [2, 3],
        {'k': 'v'},
      ];
      expect(deepListEquals(a, b), isTrue);
      expect(deepListHash(a), deepListHash(b));
    });

    test('item interno diferente', () {
      expect(
        deepListEquals(
          [
            1,
            [2, 3],
          ],
          [
            1,
            [2, 4],
          ],
        ),
        isFalse,
      );
    });

    test('tamanhos e ordem diferentes', () {
      expect(deepListEquals([1], [1, 2]), isFalse);
      expect(deepListEquals([1, 2], [2, 1]), isFalse);
    });
  });

  group('deepMapEquals / deepMapHash', () {
    test('mesmo conteúdo em outra ordem: iguais e com o mesmo hash', () {
      final a = {'a': '1', 'b': '2'};
      final b = {'b': '2', 'a': '1'};
      expect(deepMapEquals(a, b), isTrue);
      expect(deepMapHash(a), deepMapHash(b));
    });

    test('valor, chave ou tamanho diferentes', () {
      expect(deepMapEquals({'a': '1'}, {'a': '2'}), isFalse);
      expect(deepMapEquals({'a': '1'}, {'b': '1'}), isFalse);
      expect(deepMapEquals({'a': '1'}, {'a': '1', 'b': '2'}), isFalse);
    });
  });
}
