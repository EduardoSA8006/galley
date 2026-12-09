// Guarda de dartdoc público da área `container` (spec §7.6, D2): o dartdoc
// dos símbolos exportados dela está em inglês e sem referências internas.
// Nasce pulado; a fatia de tradução da área tira o `skip`.
import 'package:test/test.dart';

import 'support/public_docs.dart';

void main() {
  test(
    'dartdoc público da área container em inglês e sem referências internas',
    () async {
      expect(await publicDocProblems('container'), isEmpty);
    },
    skip: 'tradução da área container pendente (Task 8)',
  );
}
