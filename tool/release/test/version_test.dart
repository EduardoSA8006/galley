import 'dart:io';

import 'package:release/release.dart';
import 'package:test/test.dart';

void main() {
  group('Version.parse', () {
    test('aceita x.y.z', () {
      final v = Version.parse('0.2.0')!;
      expect([v.major, v.minor, v.patch], [0, 2, 0]);
      expect(v.toString(), '0.2.0');
    });
    test('recusa sufixo, prefixo v e versão incompleta', () {
      expect(Version.parse('0.2.0-dev'), isNull);
      expect(Version.parse('v0.2.0'), isNull);
      expect(Version.parse('0.2'), isNull);
    });
  });

  group('Version.fromTag', () {
    test('aceita só vX.Y.Z', () {
      expect(Version.fromTag('v0.2.0'), Version.parse('0.2.0'));
    });
    test('recusa tag sem v, com sufixo ou incompleta', () {
      expect(Version.fromTag('0.2.0'), isNull);
      expect(Version.fromTag('v0.2.0-beta.1'), isNull);
      expect(Version.fromTag('v0.2'), isNull);
    });
  });

  test('ordem semântica: 0.10.0 > 0.9.0', () {
    expect(Version.parse('0.10.0')!.compareTo(Version.parse('0.9.0')!), 1);
    expect(Version.parse('0.9.0')!.compareTo(Version.parse('0.10.0')!), -1);
    expect(Version.parse('1.0.0')!.compareTo(Version.parse('1.0.0')!), 0);
    expect(Version.parse('1.0.0').hashCode, Version.parse('1.0.0').hashCode);
  });

  group('pubspecVersion', () {
    test('pubspec real da raiz tem versão no formato x.y.z', () {
      final text = File('../../pubspec.yaml').readAsStringSync();
      expect(pubspecVersion(text), matches(RegExp(r'^\d+\.\d+\.\d+$')));
    });
    test('sem linha version: devolve null', () {
      expect(pubspecVersion('name: x\n'), isNull);
    });
    test('remove aspas ao redor do valor', () {
      expect(pubspecVersion('version: "0.2.0"\n'), '0.2.0');
      expect(pubspecVersion("version: '0.2.0'\n"), '0.2.0');
    });
    test('ignora linhas indentadas', () {
      expect(
        pubspecVersion('name: x\nenvironment:\n  version: 9.9.9\n'),
        isNull,
      );
    });
  });
}
