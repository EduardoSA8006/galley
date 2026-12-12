import 'dart:io';

import 'package:site/src/icons.dart';
import 'package:test/test.dart';

/// O repositório real (os testes rodam em `tool/site`).
final Directory _repo = Directory('../..');

void main() {
  test('icon() embute SVG decorativo em currentColor', () {
    for (final name in ['copy', 'github', 'dart', 'check']) {
      final svg = icon(name, repoRoot: _repo);
      expect(svg, startsWith('<svg '), reason: name);
      expect(svg, contains('class="icon icon-$name"'), reason: name);
      expect(svg, contains('aria-hidden="true"'), reason: name);
      expect(svg, contains('focusable="false"'), reason: name);
      expect(svg, contains('currentColor'), reason: name);
      expect(svg, isNot(contains('#')), reason: name);
      expect(svg, isNot(contains('<title')), reason: name);
      expect(svg, isNot(contains('role=')), reason: name);
      expect(svg, isNot(contains('<!--')), reason: name);
      expect(svg, contains('width="20" height="20"'), reason: name);
      expect(svg, endsWith('</svg>'), reason: name);
    }
    expect(
      icon('github', repoRoot: _repo, size: 16),
      contains('width="16" height="16"'),
    );
    // Marca (Simple Icons): preenchida; interface (Lucide): só traço.
    expect(icon('github', repoRoot: _repo), contains('fill="currentColor"'));
    expect(icon('copy', repoRoot: _repo), contains('fill="none"'));
    expect(icon('copy', repoRoot: _repo), contains('stroke="currentColor"'));
  });

  test('nome inexistente ou fora do padrão lança ArgumentError', () {
    for (final name in ['nao-existe', '', '../site', 'Copy', 'a/b']) {
      expect(
        () => icon(name, repoRoot: _repo),
        throwsArgumentError,
        reason: name,
      );
    }
  });

  test('iconValues dá um valor icon_<nome> por SVG vendorizado', () {
    final values = iconValues(_repo);
    expect(values.keys, contains('icon_book_open'));
    expect(values.keys, contains('icon_external_link'));
    expect(values.keys, contains('icon_github'));
    for (final MapEntry(:key, :value) in values.entries) {
      expect(key, startsWith('icon_'));
      expect(value, startsWith('<svg '), reason: key);
    }
  });

  test('todo SVG vendorizado tem licença anotada', () {
    final dir = Directory('icons');
    final licenses = File('icons/LICENSES.md').readAsStringSync();
    expect(licenses, contains('ISC'));
    expect(licenses, contains('CC0'));
    expect(licenses, contains('lucide-static'));
    expect(licenses, contains('simple-icons'));
    expect(licenses, matches(RegExp(r'lucide-static@\d+\.\d+\.\d+')));
    expect(licenses, matches(RegExp(r'simple-icons@\d+\.\d+\.\d+')));
    final files = [
      for (final e in dir.listSync(recursive: true))
        if (e is File && e.path.endsWith('.svg'))
          e.path.substring(dir.path.length + 1),
    ];
    expect(files, isNotEmpty);
    for (final path in files) {
      final pack = path.startsWith('lucide/')
          ? 'lucide'
          : path.startsWith('simple-icons/')
          ? 'simple-icons'
          : fail('SVG fora de lucide/ e simple-icons/: $path');
      expect(licenses, contains('`$path`'), reason: '$pack: $path');
    }
  });
}
