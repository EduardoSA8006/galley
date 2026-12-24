import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _own = 'package:galley_device_meter/src/';

/// `core`, `shared` ou `features/<nome>`.
String _layer(String path) =>
    path.split('/').take(path.startsWith('features/') ? 2 : 1).join('/');

/// Imports de [source], em [path], que quebram `core` ← `shared` ←
/// `features`. O pacote só usa import `package:`: relativo também é acusado.
List<String> _violations(String path, String source) {
  final from = _layer(path);
  return [
    for (final m in RegExp(
      r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    ).allMatches(source))
      if (!m[1]!.contains(':'))
        m[1]!
      else if (m[1]!.startsWith(_own))
        if (_layer(m[1]!.substring(_own.length)) case final to
            when to != from &&
                to != 'core' &&
                !(to == 'shared' && from.startsWith('features/')))
          to,
  ];
}

void main() {
  test('as camadas só importam para baixo', () {
    final files = [
      for (final f in Directory('lib/src').listSync(recursive: true))
        if (f is File) f,
    ];
    expect(files, isNotEmpty);
    for (final f in files) {
      final path = p.split(p.relative(f.path, from: 'lib/src')).join('/');
      expect(_violations(path, f.readAsStringSync()), isEmpty, reason: path);
    }
  });

  test('controle: imports proibidos são acusados', () {
    for (final (path, target, bad) in [
      ('core/a.dart', '${_own}shared/b.dart', true),
      ('shared/a.dart', '${_own}features/x/b.dart', true),
      ('features/x/a.dart', '${_own}features/y/b.dart', true),
      ('features/x/a.dart', 'b.dart', true),
      ('features/x/a.dart', '${_own}features/x/b.dart', false),
      ('features/x/a.dart', '${_own}shared/b.dart', false),
      ('shared/a.dart', 'dart:io', false),
    ]) {
      expect(
        _violations(path, "import '$target';"),
        bad ? hasLength(1) : isEmpty,
        reason: '$path -> $target',
      );
    }
  });
}
