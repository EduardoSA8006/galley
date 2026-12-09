// Heurística da guarda de dartdoc público (spec §7.6, D3, A15): referências
// internas e marcas de português são sinalizadas; código entre crases, blocos
// cercados e URLs não contam.
import 'package:test/test.dart';

import 'support/public_docs.dart';

void main() {
  group('sinaliza', () {
    const flagged = {
      'Abre o livro e devolve a sessão.': 'portuguese',
      'Vai para o início do item.': 'portuguese',
      'Isto é bom.': 'portuguese',
      'Added in SP6.': 'internal reference',
      'See the spec.': 'internal reference',
      'Task 12 ruling.': 'internal reference',
      'See §8.2.': 'internal reference',
      'Found by readlivra.': 'internal reference',
    };
    for (final MapEntry(key: text, value: kind) in flagged.entries) {
      test(text, () {
        expect(docProblem('/// $text'), startsWith('$kind: '));
      });
    }
  });

  group('aceita', () {
    const clean = [
      'Opens the book and returns a session.',
      'Searches for `ação` ignoring accents.',
      'See https://galley.eduardoalves.online/docs/en/.',
      'Specifies the font.',
      'A 2D offset.',
      'Returns null when the book is closed.',
    ];
    for (final text in clean) {
      test(text, () {
        expect(docProblem('/// $text'), isNull);
      });
    }
  });

  test('ignora blocos cercados', () {
    const doc =
        '/// Example:\n'
        '///\n'
        '/// ```dart\n'
        '/// final sessão = await abre(livro); // SP6\n'
        '/// ```\n'
        '/// Returns the session.';
    expect(docProblem(doc), isNull);
  });
}
