import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';

void main() {
  group('DocumentPosition JSON', () {
    test('ida e volta com href', () {
      const p = DocumentPosition(1, 2, 3, href: 'a.xhtml');
      final back = DocumentPosition.fromJson(
        jsonDecode(jsonEncode(p.toJson())),
      );
      expect(back, p);
      expect(back.href, 'a.xhtml');
    });

    test('ida e volta sem href', () {
      const p = DocumentPosition(1, 2, 3);
      final map = p.toJson();
      expect(map, {'v': 1, 'spine': 1, 'href': null, 'node': 2, 'offset': 3});
      final back = DocumentPosition.fromJson(jsonDecode(jsonEncode(map)));
      expect(back, p);
      expect(back.href, isNull);
    });

    test('href fica fora de igualdade, hash e ordem', () {
      const a = DocumentPosition(1, 2, 3, href: 'a');
      const b = DocumentPosition(1, 2, 3);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.compareTo(b), 0);
      expect(a.withHref('z').href, 'z');
      expect(a.withHref(null).href, isNull);
    });

    test('fromJson aceita href ausente', () {
      final p = DocumentPosition.fromJson({
        'v': 1,
        'spine': 0,
        'node': 0,
        'offset': 0,
      });
      expect(p.href, isNull);
    });

    test('fromJson rejeita entradas inválidas', () {
      final ruins = <Object?>[
        {'v': 2, 'spine': 0, 'node': 0, 'offset': 0},
        {'v': 1, 'spine': 0, 'node': -1, 'offset': 0},
        {'v': 1, 'spine': '1', 'node': 0, 'offset': 0},
        {'v': 1, 'spine': 0, 'node': 0, 'offset': 1.5},
        {'v': 1, 'spine': 0, 'node': 0, 'offset': 0, 'href': 3},
        {'spine': 0, 'node': 0, 'offset': 0},
        null,
        <Object?>[],
      ];
      for (final ruim in ruins) {
        expect(
          () => DocumentPosition.fromJson(ruim),
          throwsA(isA<InvalidPositionException>()),
          reason: '$ruim',
        );
      }
    });
  });
}
