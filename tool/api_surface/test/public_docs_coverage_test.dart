// Cobertura das áreas da guarda de dartdoc (D2, D7, A16): todo arquivo que
// declara um símbolo exportado por `lib/galley.dart` (e o próprio
// `lib/galley.dart`, pelo comentário de biblioteca) cai numa área, e todo
// prefixo de área casa ao menos um desses arquivos.
import 'package:test/test.dart';

import 'support/public_docs.dart';

void main() {
  late Set<String> files;

  setUpAll(() async {
    files = {...(await exportedSourceFiles()).values, kLibraryFile};
  });

  test('todo arquivo exportado cai numa área', () {
    final orphans = [
      for (final f in files)
        if (areaOf(f) == null) f,
    ];
    expect(orphans, isEmpty);
  });

  test('todo prefixo de área casa algum arquivo exportado da área', () {
    final unused = [
      for (final MapEntry(key: area, value: prefixes) in kDocAreas.entries)
        for (final prefix in prefixes)
          if (!files.any((f) => f.startsWith(prefix) && areaOf(f) == area))
            '$area: $prefix',
    ];
    expect(unused, isEmpty);
  });
}
