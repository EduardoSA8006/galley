import 'dart:io';

import 'package:archive/archive.dart';
import 'package:galley_bench_readers/src/analysis/apk_size.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('apk_size_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File zip(Map<String, int> sizes) {
    final archive = Archive();
    sizes.forEach((name, n) {
      archive.add(ArchiveFile.noCompress(name, n, List.filled(n, 7)));
    });
    final f = File('${tmp.path}/a.apk');
    f.writeAsBytesSync(ZipEncoder().encode(archive));
    return f;
  }

  test('measureApk: soma por grupo', () {
    final f = zip({
      'lib/arm64-v8a/libapp.so': 1000,
      'lib/armeabi-v7a/libapp.so': 777,
      'classes.dex': 200,
      'classes2.dex': 300,
      'assets/x': 50,
      'AndroidManifest.xml': 9,
    });
    final s = measureApk(f, abi: 'arm64-v8a');
    expect(s.libBytes, 1000);
    expect(s.dexBytes, 500);
    expect(s.assetsBytes, 50);
    expect(s.fileBytes, f.lengthSync());
  });

  test('measureApk: lib é da ABI pedida (split armeabi-v7a)', () {
    final f = zip({'lib/armeabi-v7a/libapp.so': 777, 'classes.dex': 1});
    expect(measureApk(f, abi: 'armeabi-v7a').libBytes, 777);
    expect(measureApk(f, abi: 'arm64-v8a').libBytes, 0);
  });

  test('zip inválido → FormatException', () {
    final f = File('${tmp.path}/b.apk')..writeAsBytesSync([1, 2, 3]);
    expect(() => measureApk(f, abi: 'armeabi-v7a'), throwsFormatException);
  });

  test('parseDownloadSize', () {
    expect(parseDownloadSize('12345678\n'), 12345678);
    expect(parseDownloadSize('erro\n'), isNull);
  });

  group('apkDeltas', () {
    ApkSize size(int n) =>
        ApkSize(fileBytes: n, libBytes: 0, dexBytes: 0, assetsBytes: 0);

    test('contra o baseline', () {
      expect(
        apkDeltas({'baseline': size(100), 'galley': size(130), 'x': size(90)}),
        {'galley': 30, 'x': -10},
      );
    });

    test('sem baseline → StateError', () {
      expect(() => apkDeltas({'galley': size(1)}), throwsStateError);
    });
  });
}
