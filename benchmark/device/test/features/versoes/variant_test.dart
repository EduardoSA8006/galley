import 'dart:io';

import 'package:galley_device_meter/src/features/versoes/variant.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('medidor-origem'));
  tearDown(() => tmp.deleteSync(recursive: true));

  void git(List<String> args) {
    final r = Process.runSync('git', [
      '-c',
      'user.name=teste',
      '-c',
      'user.email=teste',
      '-c',
      'commit.gpgsign=false',
      ...args,
    ], workingDirectory: tmp.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  void galleyPackage() =>
      File(p.join(tmp.path, 'pubspec.yaml'))
          .writeAsStringSync('name: galley\nversion: 9.9.9\n');

  test('versão publicada', () {
    final s = GalleySource.parse('0.2.4') as PublishedGalley;
    expect(s.version, '0.2.4');
    expect(s.dependency, '  galley: 0.2.4');
    expect(s.guaranteed, isTrue);
    expect(
      (GalleySource.parse('0.1.0') as PublishedGalley).guaranteed,
      isFalse,
    );
    expect(GalleySource.parse('0.3.0-dev.1'), isA<PublishedGalley>());
  });

  test('pasta local: commit e mudança não commitada', () {
    galleyPackage();
    git(['init', '-q']);
    git(['add', '.']);
    git(['commit', '-q', '-m', 'x']);
    final clean = GalleySource.parse(tmp.path) as LocalGalley;
    expect(clean.commit, matches(RegExp(r'^[0-9a-f]{40}$')));
    expect(clean.dirty, isFalse);
    expect(clean.dependency, contains('path: '));

    File(p.join(tmp.path, 'novo.dart')).writeAsStringSync('');
    expect((GalleySource.parse(tmp.path) as LocalGalley).dirty, isTrue);
  });

  test('pasta fora do git conta como mudada', () {
    galleyPackage();
    // Barra a busca por um repositório acima da pasta temporária.
    File(p.join(tmp.path, '.git')).writeAsStringSync('gitdir: nada');
    final s = GalleySource.parse(tmp.path) as LocalGalley;
    expect(s.commit, 'desconhecido');
    expect(s.dirty, isTrue);
  });

  test('o que não é versão nem pasta do Galley é recusado', () {
    for (final v in ['', '0.2', 'v0.2.4', p.join(tmp.path, 'nada')]) {
      expect(() => GalleySource.parse(v), throwsFormatException, reason: v);
    }
    File(p.join(tmp.path, 'pubspec.yaml')).writeAsStringSync('name: outro\n');
    expect(() => GalleySource.parse(tmp.path), throwsFormatException);
  });
}
