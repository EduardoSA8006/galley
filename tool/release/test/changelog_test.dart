import 'package:release/release.dart';
import 'package:test/test.dart';

const base = '## 0.2.0\n\n* New.\n\n## 0.1.0\n\nFirst.\n';

void main() {
  test('seção fechada e com corpo é ok', () {
    expect(checkChangelog(base, '0.2.0'), isEmpty);
    expect(sectionsFor(base, '0.2.0').single.body, '* New.');
  });

  test('seção ausente cita a versão e o CHANGELOG.md', () {
    final p = checkChangelog(base, '0.3.0');
    expect(p, hasLength(1));
    expect(p.single, allOf(contains('0.3.0'), contains('CHANGELOG.md')));
  });

  group('títulos quase certos', () {
    test('(Unreleased) é problema', () {
      final p = checkChangelog('## 0.2.0 (Unreleased)\n\n* New.\n', '0.2.0');
      expect(p.single.toLowerCase(), contains('unreleased'));
    });
    test('Unreleased sem distinguir maiúsculas', () {
      final p = checkChangelog('## 0.2.0 - UNRELEASED\n\n* New.\n', '0.2.0');
      expect(p.single.toLowerCase(), contains('unreleased'));
    });
    for (final h in ['### 0.2.0', '## 0.2.00', '## 0.2.0-dev']) {
      test('"$h" conta como seção ausente', () {
        final p = checkChangelog('$h\n\n* New.\n', '0.2.0');
        expect(p.single, allOf(contains('0.2.0'), contains('ausente')));
      });
    }
    test('data depois da versão é ok', () {
      expect(
        checkChangelog('## 0.2.0 - 2026-12-20\n\n* New.\n', '0.2.0'),
        isEmpty,
      );
    });
    test('CRLF é ok e o corpo não tem \\r', () {
      final crlf = base.replaceAll('\n', '\r\n');
      expect(checkChangelog(crlf, '0.2.0'), isEmpty);
      final body = sectionsFor(crlf, '0.2.0').single.body;
      expect(body, '* New.');
      expect(body.contains('\r'), isFalse);
    });
  });

  test('corpo vazio é problema', () {
    final p = checkChangelog('## 0.2.0\n\n## 0.1.0\n\nFirst.\n', '0.2.0');
    expect(p.single, contains('vazia'));
  });

  test('seção duplicada é problema', () {
    final p = checkChangelog('## 0.2.0\n\n* A.\n\n## 0.2.0\n\n* B.\n', '0.2.0');
    expect(p.single, contains('duplicada'));
  });

  test('### dentro da seção faz parte do corpo', () {
    const text = '## 0.2.0\n\n### Breaking\n\n* X.\n\n## 0.1.0\n\nFirst.\n';
    expect(checkChangelog(text, '0.2.0'), isEmpty);
    expect(sectionsFor(text, '0.2.0').single.body, '### Breaking\n\n* X.');
  });

  test('só a seção pedida entra em sectionsFor', () {
    final s = sectionsFor(base, '0.2.0').single;
    expect(s.version, '0.2.0');
    expect(s.unreleased, isFalse);
    expect(s.body, isNot(contains('First')));
  });
}
