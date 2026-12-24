// Tabelas aninhadas que não cabem: decidir o que o padding cede olha o
// conteúdo das células, e o trabalho não pode crescer com a profundidade (um
// livro pode aninhar quantas quiser: a árvore não tem limite).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const _word = 'desenvolvimentodesenvolvimentodesenvolvimentodesenvolvimento';

/// [depth] tabelas, cada uma no `@` de [shape].
String _nested(String shape, int depth) {
  final cut = shape.indexOf('@');
  return shape.substring(0, cut) * depth +
      _word +
      shape.substring(cut + 1) * depth;
}

/// Caixas visitadas por tabela ao paginar [depth] níveis de [shape].
double _visits(String shape, int depth, String css) {
  final c = chapter(_nested(shape, depth), css: 'td{padding:0 21px} $css');
  TableLayouter.debugOverhangVisits = 0;
  final result = paginate(c.document, c.styled);
  expect(result.pages, isNotEmpty);
  return TableLayouter.debugOverhangVisits / depth;
}

void main() {
  for (final (name, shape, css) in [
    ('uma célula', '<table><tr><td>@</td></tr></table>', ''),
    (
      'uma célula, com %',
      '<table><tr><td><div>@</div></td></tr></table>',
      'table{width:100%} td{width:90%} div{margin:0 -3%;text-indent:-2%}',
    ),
    ('duas células', '<table><tr><td>a</td><td>@</td></tr></table>', ''),
    (
      'duas células, a primeira aninha',
      '<table><tr><td>@</td><td>a</td></tr></table>',
      '',
    ),
    (
      'título',
      '<table><caption>@</caption><tr><td>$_word</td></tr></table>',
      '',
    ),
    (
      'título, dentro de uma célula',
      '<table><tr><td><table><caption>@</caption><tr><td>a</td></tr></table>'
          '</td></tr></table>',
      '',
    ),
    (
      'colspan',
      '<table><tr><td>a</td><td>b</td></tr>'
          '<tr><td colspan="2">@</td></tr></table>',
      '',
    ),
    (
      'float',
      '<table><tr><td><div style="float:left">@</div></td></tr></table>',
      '',
    ),
    ('lista', '<table><tr><td><ul><li>@</li></ul></td></tr></table>', ''),
  ]) {
    test('visitas por tabela não crescem com a profundidade: $name', () {
      // Raso primeiro: a visita que dobra por nível falha aqui, sem travar.
      for (final depth in [14, 200, 1000]) {
        final visits = _visits(shape, depth, css);
        printOnFailure('$depth: $visits');
        expect(visits, inExclusiveRange(0, 100), reason: '$depth níveis');
      }
    });
  }
}
