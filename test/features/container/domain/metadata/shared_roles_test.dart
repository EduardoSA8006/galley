import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/shared_roles.dart';
import 'package:galley/src/features/container/domain/models/epub_contributor.dart';

void main() {
  test('o colaborador com papéis partilhados é igual ao comum', () {
    for (final raw in [
      <String>[],
      [''],
      ['  '],
      ['AUT', ' trl ', 'aut'],
      ['edt'],
    ]) {
      final shared = SharedRoles(raw);
      for (final own in [null, '', ' ', 'Aut', 'ILL', 'trl']) {
        final reason = '$raw + $own';
        // Primeiro as perguntas, que respondem sem montar as listas.
        final actual = EpubContributor.shared(
          name: 'N',
          sharedRoles: shared,
          ownRole: own,
          alternateScripts: const [],
        );
        final expected = EpubContributor(name: 'N', rawRoles: [...raw, ?own]);
        expect(actual.isAuthor, expected.isAuthor, reason: reason);
        for (final role in ['aut', 'trl', 'ill', 'x']) {
          expect(actual.hasRole(role), expected.roles.contains(role));
          expect(expected.hasRole(role), expected.roles.contains(role));
        }
        expect(actual.rawRoles, expected.rawRoles, reason: reason);
        expect(actual.roles, expected.roles, reason: reason);
        expect(actual, expected, reason: reason);
        expect(actual.hashCode, expected.hashCode, reason: reason);
        expect(actual.toJson(), expected.toJson(), reason: reason);
        expect(() => actual.roles.add('x'), throwsUnsupportedError);
        expect(() => actual.rawRoles.add('x'), throwsUnsupportedError);
      }
    }
  });

  test('não acompanha mudanças na lista de origem', () {
    final raw = ['aut'];
    final shared = SharedRoles(raw);
    raw.add('trl');
    expect(shared.rawWith(null), ['aut']);
    expect(shared.normalizedWith(null), ['aut']);
  });
}
