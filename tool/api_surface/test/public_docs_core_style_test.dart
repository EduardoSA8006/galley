// Guarda de dartdoc público da área `core_style` (spec §7.6, D2): o dartdoc
// dos símbolos exportados dela e o comentário de biblioteca de
// `lib/galley.dart` estão em inglês e sem referências internas. Nasce pulado;
// a fatia de tradução da área tira o `skip`.
import 'package:test/test.dart';

import 'support/public_docs.dart';

void main() {
  test(
    'dartdoc público da área core_style em inglês e sem referências internas',
    () async {
      expect(await publicDocProblems('core_style'), isEmpty);
    },
    skip: 'tradução da área core_style pendente (Task 11)',
  );
}
