// Contrato das marcas de direção de uma linha remontada (defeito 1): o `-`
// inserido é o último caractere fora as marcas finais, e a ligação com o
// documento ([ParagraphSource]) não passa do fim do texto do livro.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

void main() {
  test('isDirectionMark: só U+200E e U+200F', () {
    expect(isDirectionMark(0x200E), isTrue);
    expect(isDirectionMark(0x200F), isTrue);
    for (final u in [0x200D, 0x2010, 0x202A, 0x00AD, 0x2D, 0x20]) {
      expect(isDirectionMark(u), isFalse, reason: u.toRadixString(16));
    }
  });

  test('insertedHyphenIndex: pula as marcas finais (uma, várias, nenhuma)', () {
    expect(insertedHyphenIndex('abc-'), 3);
    expect(insertedHyphenIndex('abc-\u200E'), 3);
    expect(insertedHyphenIndex('abc-\u200F\u200E'), 3);
    // Marca no meio não conta: só as do fim.
    expect(insertedHyphenIndex('a\u200Ebc-'), 4);
    expect(insertedHyphenIndex('\u200E\u200F'), -1);
    expect(insertedHyphenIndex(''), -1);
  });

  test('ParagraphSource.clamp: limita ao textEnd; sem ele, nada muda', () {
    final map = SourceMap.textNode(3, 10);
    expect(ParagraphSource(map, 0).clamp(12), 12);
    final bounded = ParagraphSource(map, 0, hyphen: true, textEnd: 6);
    expect(bounded.clamp(5), 5);
    expect(bounded.clamp(6), 6);
    expect(bounded.clamp(7), 6);
  });
}
