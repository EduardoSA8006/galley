// Os hosts só diferem no `reader_page.dart` (e no `package` da activity): a
// casca (`bench_shell.dart`) e o canal da `MainActivity` são os mesmos, para
// que a medida compare só os leitores.

import 'dart:io';

import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final hostsDir = Directory(p.join(readersRoot().path, 'hosts'));
  final hosts = hostsDir.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final baseline = p.join(hostsDir.path, 'baseline');

  File mainActivity(String host) {
    final kotlin = Directory(
      p.join(host, 'android', 'app', 'src', 'main', 'kotlin'),
    );
    final found = kotlin
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => p.basename(f.path) == 'MainActivity.kt')
        .toList();
    expect(found, hasLength(1), reason: host);
    return found.single;
  }

  String withoutPackage(File f) =>
      f.readAsLinesSync().where((l) => !l.startsWith('package ')).join('\n');

  test('há hosts além do baseline', () {
    expect(hosts.length, greaterThan(1));
  });

  for (final h in hosts) {
    final id = p.basename(h.path);
    test('$id: bench_shell.dart idêntico ao do baseline', () {
      expect(
        File(p.join(h.path, 'lib', 'bench_shell.dart')).readAsBytesSync(),
        File(p.join(baseline, 'lib', 'bench_shell.dart')).readAsBytesSync(),
      );
    });

    test('$id: MainActivity.kt igual ao do baseline tirando o package', () {
      final mine = mainActivity(h.path);
      expect(withoutPackage(mine), withoutPackage(mainActivity(baseline)));
      expect(
        mine.readAsLinesSync().first,
        'package online.eduardoalves.galleybench.$id',
      );
    });
  }
}
