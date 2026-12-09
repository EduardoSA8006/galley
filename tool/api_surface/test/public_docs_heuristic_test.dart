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
      // Referências internas sem caixa.
      'Spec 7.6 requires it.': 'internal reference',
      'Added in task 3.': 'internal reference',
      'Per the RULING.': 'internal reference',
      // Palavras e letras acentuadas acrescentadas à lista do brief.
      'Gravidade de um [Diagnostic].': 'portuguese',
      'Cria um diagnóstico.': 'portuguese',
      'Registra um [diagnostic].': 'portuguese',
      'Nenhum candidato a capa (info).': 'portuguese',
      'Parágrafo.': 'portuguese',
      'Itens dos capítulos.': 'portuguese',
      'Sempre depois da abertura.': 'portuguese',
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
      // Palavras inglesas que colidem com português ficaram fora da lista.
      'Does nothing when no book is open.',
      'Returns the value as a string.',
      'Uses the OS font; size in em.',
      'A Specified value.',
      'The task queue (see `Task 3` in code).',
    ];
    for (final text in clean) {
      test(text, () {
        expect(docProblem('/// $text'), isNull);
      });
    }
  });

  test('crase solta não apaga o resto do comentário', () {
    const doc =
        '/// The ` marker.\n'
        '/// Cria um item.\n'
        '/// Uses `x`.';
    expect(docProblem(doc), startsWith('portuguese: '));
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
