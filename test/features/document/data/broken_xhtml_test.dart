import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';

import '../../../support/broken_xhtml.dart';

ParsedDocument _read(BrokenCase c) => parseDocumentBytes(
  c.bytes,
  path: 'x.xhtml',
  mediaType: c.html ? 'text/html' : 'application/xhtml+xml',
);

void main() {
  for (final c in [...brokenCases(), ...encodingCases()]) {
    test(c.id, () {
      final d = _read(c);
      expect(shortTree(d.tree), c.today);
      expect(d.recovered, c.recovered);
      if (c.diagnostics != null) expect(shortDiagnostics(d), c.diagnostics);
      expect(d.internalError, isNull);
    });
  }

  test('a coleção está inteira', () {
    final all = brokenCases();
    expect(all, hasLength(100));
    expect(encodingCases(), hasLength(15));
    expect({for (final c in all) c.id}, hasLength(100));
    int of(int? pr) => all.where((c) => c.pr == pr).length;
    expect([of(3), of(4), of(5), of(null)], [17, 30, 4, 49]);
    for (final c in all) {
      expect(c.target == null, c.pr == null, reason: c.id);
      if (c.target != null) {
        expect(c.target, isNot(c.today.replaceAll('*', '')), reason: c.id);
        // Bem formado nunca muda.
        expect(c.recovered, isTrue, reason: c.id);
      }
    }
  });
}
