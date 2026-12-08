import 'dart:io';
import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

/// Trilha V2 sintética no meio de [padding] bytes quaisquer.
Uint8List box({
  int version = 2,
  int offset = 1000,
  List<int> ts = const [5000000000, 5016670000, 5050000000],
  int padding = 40,
}) {
  final b = BytesBuilder()
    ..add(List.filled(padding, 7))
    ..add(winscopeMagicV2.codeUnits);
  final h = ByteData(16)
    ..setUint32(0, version, Endian.little)
    ..setInt64(4, offset, Endian.little)
    ..setUint32(12, ts.length, Endian.little);
  b.add(h.buffer.asUint8List());
  for (final t in ts) {
    b.add((ByteData(8)..setUint64(0, t, Endian.little)).buffer.asUint8List());
  }
  b.add(List.filled(padding, 9));
  return b.toBytes();
}

void main() {
  const fixture = 'test/fixtures/screenrecord/baseline_taps.mp4';

  test('caixa sintética: offset, quadros e conversões', () {
    final m = parseScreenrecordMeta(box());
    expect(m.realToBootOffsetNs, 1000);
    expect(m.frameBootNs, [5000000000, 5016670000, 5050000000]);
    expect(m.startBootNs, 5000000000);
    expect(m.realtimeToBoot(5016671000), 5016670000);
    expect(m.bootToVideoMs(5050000000), closeTo(50, 1e-9));
    m.checkAgainst([0, 16.67, 50]);
    expect(() => m.checkAgainst([0, 16.67]), throwsA(isA<StateError>()));
    expect(() => m.checkAgainst([0, 16.67, 51]), throwsA(isA<StateError>()));
  });

  test('sem a trilha, versão errada, vazia, cortada ou fora de ordem → '
      'sem-trilha-winscope', () {
    final bad = [
      Uint8List.fromList(List.filled(200, 1)),
      box(version: 1),
      box(ts: const []),
      box(ts: const [3, 2]),
      Uint8List.sublistView(box(), 0, 70),
    ];
    for (final b in bad) {
      expect(
        () => parseScreenrecordMeta(b),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith(noWinscopeReason),
          ),
        ),
      );
    }
  });

  test('MP4 real do A13 (Android 14): 25 quadros e o offset gravado', () {
    final m = readScreenrecordMeta(fixture);
    expect(m.realToBootOffsetNs, 1796190347620444371);
    expect(m.frameBootNs, hasLength(25));
    expect(m.startBootNs, 510481862882622);
    expect(m.frameBootNs.last, 510495727010622);
    expect(m.bootToVideoMs(m.frameBootNs[1]), closeTo(1279.262, 1e-3));
  });

  test('MP4 real: a trilha bate com os tempos do ffprobe', () async {
    final r = await Process.run('ffprobe', [
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-show_entries',
      'frame=best_effort_timestamp_time',
      '-of',
      'csv=p=0',
      fixture,
    ]);
    readScreenrecordMeta(fixture)
        .checkAgainst(parseFramePts(r.stdout as String));
  }, tags: ['tools']);
}
