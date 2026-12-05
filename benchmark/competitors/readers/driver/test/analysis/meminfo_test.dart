import 'dart:io';

import 'package:galley_bench_readers/src/analysis/meminfo.dart';
import 'package:test/test.dart';

String fixture(String name) =>
    File('test/fixtures/dumpsys/$name').readAsStringSync();

void main() {
  test('parseMeminfo: Android 14', () {
    final m = parseMeminfo(fixture('meminfo_android14.txt'));
    expect(m.totalPssKb, 123456);
    expect(m.totalSwapPssKb, 2048);
    expect(m.graphicsKb, 45000);
    expect(m.glMtrackKb, 20000);
    expect(m.nativeHeapKb, 30000);
    expect(pssPlusSwapKb(m), 125504);
  });

  test('campo ausente → FormatException com o nome', () {
    final sem = fixture('meminfo_android14.txt')
        .replaceAll('TOTAL SWAP PSS:', 'OUTRA COISA:');
    expect(
      () => parseMeminfo(sem),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('TOTAL SWAP PSS'),
        ),
      ),
    );
  });
}
