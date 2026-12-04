import 'dart:io';
import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:galley_bench_readers/src/build/build_host.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/frames.dart';

void main() {
  test('parseFramePts: segundos → ms, uma linha por quadro', () {
    expect(parseFramePts('0.000000\n0.016667\n'), [0.0, 16.667]);
    expect(parseFramePts('0.500000,\n\n1.250000\n'), [500.0, 1250.0]);
    expect(() => parseFramePts('N/A\n'), throwsStateError);
  });

  group('extractFrames', () {
    const size = frameW * frameH;
    final bytes = Uint8List(3 * size);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = (i ~/ size) * 100 + i % 7;
    }

    ProcessRunner probe(String pts) => (exe, args, {workingDirectory}) async {
      expect(exe, 'ffprobe');
      expect(args, contains('v.mp4'));
      if (args.contains('stream=width,height')) {
        return ProcessResult(1, 0, '$frameW,$frameH\n', '');
      }
      expect(
        args,
        containsAllInOrder([
          '-show_entries',
          'frame=best_effort_timestamp_time',
        ]),
      );
      return ProcessResult(1, 0, pts, '');
    };

    ProcessStarter ffmpeg(List<List<int>> chunks, {int exit = 0}) =>
        (exe, args, {workingDirectory}) async {
          expect(exe, 'ffmpeg');
          expect(
            args,
            containsAllInOrder([
              '-i',
              'v.mp4',
              '-vf',
              'format=gray',
              '-fps_mode',
              'passthrough',
              '-f',
              'rawvideo',
              '-',
            ]),
          );
          return FakeProcess(chunks, exitCode: exit, stderrText: 'erro x');
        };

    // 2,5 quadros e depois 0,5: pedaços desalinhados com os quadros.
    final cut = (size * 5) ~/ 2;
    final chunks = [bytes.sublist(0, cut), bytes.sublist(cut)];
    const pts = '0.000000\n0.500000\n1.016667\n';

    test('corta o fluxo em quadros com os tempos certos', () async {
      final frames = await extractFrames(
        'v.mp4',
        run: probe(pts),
        start: ffmpeg(chunks),
      ).toList();
      expect(frames.map((f) => f.tMs), [0.0, 500.0, 1016.667]);
      for (var i = 0; i < 3; i++) {
        expect(frames[i].width, frameW);
        expect(frames[i].height, frameH);
        expect(frames[i].pixels, bytes.sublist(i * size, (i + 1) * size));
      }
    });

    test('pedaços pequenos e um pedaço com vários quadros', () async {
      final mixed = [
        for (var i = 0; i < 100; i++) [bytes[i]],
        bytes.sublist(100),
      ];
      final frames = await extractFrames(
        'v.mp4',
        run: probe(pts),
        start: ffmpeg(mixed),
      ).toList();
      expect(frames.length, 3);
      expect(frames[0].pixels, bytes.sublist(0, size));
      expect(frames[2].pixels, bytes.sublist(2 * size));
    });

    test('memória limitada: só lê o stdout conforme os quadros saem', () async {
      // 40 quadros, cada um em 4 pedaços; o produtor conta quantos pedaços já
      // entregou quando o consumidor recebe cada quadro.
      const frames = 40;
      var produced = 0;
      Stream<List<int>> producer() async* {
        for (var i = 0; i < frames * 4; i++) {
          produced++;
          yield Uint8List(size ~/ 4);
        }
      }

      ProcessStarter lazy() =>
          (exe, args, {workingDirectory}) async =>
              FakeProcess.stream(producer());
      final ptsText = [
        for (var i = 0; i < frames; i++) (i / 60).toStringAsFixed(6),
      ].join('\n');
      final ahead = <int>[];
      var received = 0;
      await for (final _ in extractFrames(
        'v.mp4',
        run: probe(ptsText),
        start: lazy(),
      )) {
        received++;
        // Dá tempo ao produtor de correr na frente, se o fluxo não pausar.
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        ahead.add(produced - received * 4);
      }
      expect(received, frames);
      // Nunca mais que alguns pedaços (~1 quadro) à frente do consumidor.
      expect(ahead.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(4));
    });

    test('3 tempos e 2,5 quadros de bytes → StateError', () {
      expect(
        extractFrames(
          'v.mp4',
          run: probe(pts),
          start: ffmpeg([bytes.sublist(0, cut)]),
        ).toList(),
        throwsStateError,
      );
    });

    test('mais quadros que tempos → StateError', () {
      expect(
        extractFrames(
          'v.mp4',
          run: probe('0.000000\n0.500000\n'),
          start: ffmpeg(chunks),
        ).toList(),
        throwsStateError,
      );
    });

    test('ffmpeg com saída ≠ 0 → StateError', () {
      expect(
        extractFrames(
          'v.mp4',
          run: probe(pts),
          start: ffmpeg(chunks, exit: 1),
        ).toList(),
        throwsStateError,
      );
    });
  });

  test('consumidor que para no meio mata o ffmpeg', () async {
    const size = frameW * frameH;
    final killed = <bool>[];
    final proc = FakeProcess.stream(
      Stream.fromIterable([for (var i = 0; i < 5; i++) Uint8List(size)]),
      onKill: () => killed.add(true),
    );
    final first = await extractFrames(
      'v.mp4',
      run: (exe, args, {workingDirectory}) async =>
          args.contains('stream=width,height')
          ? ProcessResult(1, 0, '$frameW,$frameH', '')
          : ProcessResult(1, 0, '0\n0.1\n0.2\n0.3\n0.4\n', ''),
      start: (exe, args, {workingDirectory}) async => proc,
    ).first;
    expect(first.tMs, 0);
    expect(killed, [true]);
  });

  test(
    'vídeo esparso do ffmpeg: primeira mudança a 500 ms',
    tags: ['tools'],
    () async {
      final tmp = Directory.systemTemp.createTempSync('video_frames_test');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final video = p.join(tmp.path, 'sparse.mp4');
      final gen = await Process.run('ffmpeg', [
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=white:s=540x1204:r=60:d=2,'
            'drawbox=x=100:y=300:w=200:h=100:color=black:t=fill:'
            "enable='gte(t,0.5)',"
            'mpdecimate',
        '-fps_mode',
        'vfr',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        video,
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');

      const g = AnalysisGeometry(
        roi: Rect(0, 60, 540, 1084),
        bars: [Rect(0, 0, 540, 60), Rect(0, 1144, 540, 60)],
        touchBoxes: {},
      );
      final fs = await summarizeFrames(
        extractFrames(video, run: runProcess, start: startProcess),
        g,
        thresholds,
        inkLuminance: inkLum,
      );
      // Esparso: bem menos quadros que 2 s × 60.
      expect(fs.length, lessThan(2 * 60));
      final first = fs.skip(1).firstWhere((f) => f.changed);
      expect(first.tMs, closeTo(500, 16.7));
      expect(first.changedOutsideBars, isTrue);
    },
  );
}
