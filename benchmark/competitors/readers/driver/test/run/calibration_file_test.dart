import 'dart:convert';
import 'dart:io';

import 'package:galley_bench_readers/src/analysis/ink.dart';
import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:galley_bench_readers/src/run/calibration_file.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// `calibration.json` de fixture (formato da Task 18).
Map<String, Object?> calibrationFixture() => {
  'videoScale': 0.5,
  'syncPoint': {'x': 540, 'y': 1300},
  'touchSignature': {'lumMin': 200, 'lumMax': 255, 'minPixels': 120},
  'touchOverText': true,
  'diffThreshold': 2.0,
  'bars': [
    {'left': 0, 'top': 0, 'width': 540, 'height': 35},
  ],
  'baseline': {
    'stableRoi': {'left': 0, 'top': 70, 'width': 1080, 'height': 2296},
    'buttonPoint': {'x': 540, 'y': 2150},
    'geometry': {
      'roi': {'left': 0, 'top': 35, 'width': 540, 'height': 1148},
      'bars': <Object?>[],
      'band': null,
      'touchBoxes': {
        'sync': {'left': 250, 'top': 630, 'width': 41, 'height': 41},
        'button': {'left': 250, 'top': 1055, 'width': 41, 'height': 41},
      },
    },
    'luminanceThreshold': 128,
  },
  'readers': {
    'galley': {
      'jankSource': 'bufferTx',
      'fontScale': 1.0,
      'books': {
        'small': {
          'geometry': {
            'roi': {'left': 20, 'top': 60, 'width': 500, 'height': 1000},
            'bars': [
              {'left': 0, 'top': 0, 'width': 540, 'height': 35},
            ],
            'band': {'left': 0, 'top': 520, 'width': 540, 'height': 81},
            'touchBoxes': {
              'sync': {'left': 250, 'top': 630, 'width': 41, 'height': 41},
              'button': {'left': 250, 'top': 1055, 'width': 41, 'height': 41},
              'gestureStart': {
                'left': 430,
                'top': 540,
                'width': 41,
                'height': 41,
              },
              'gestureEnd': {'left': 70, 'top': 540, 'width': 41, 'height': 41},
            },
          },
          'luminanceThreshold': 120,
          'turnsToFirstChapter': 2,
          'textStableMedianMs': 900.0,
          'animationMs': 250.0,
          'advanceSwipe': 'rtl',
        },
      },
    },
  },
};

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('calibration_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  CalibrationFile load() {
    final f = File(p.join(dir.path, 'calibration.json'))
      ..writeAsStringSync(jsonEncode(calibrationFixture()));
    return CalibrationFile.load(f.path);
  }

  test('geometryFor devolve a ROI gravada', () {
    final c = load();
    final g = c.geometryFor('galley', 'small');
    expect(g.roi, const Rect(20, 60, 500, 1000));
    expect(g.band, const Rect(0, 520, 540, 81));
    expect(g.touchBoxes.keys, containsAll(['sync', 'gestureStart']));
    expect(c.inkLuminance('galley', 'small'), 120);
    expect(c.jankSource('galley'), JankSource.bufferTx);
    expect(c.touchOverText, isTrue);
    expect(c.touchSignature.minPixels, 120);
    expect(c.turnsToFirstChapter('galley', 'small'), 2);
    expect(c.textStableMedianMs('galley', 'small'), 900);
  });

  test('stableRoi do baseline é a mesma em todos os livros', () {
    final c = load();
    expect(c.stableRoi('baseline', 'large'), c.stableRoi('baseline', 'small'));
    expect(c.stableRoi('baseline', 'small'), const Rect(0, 70, 1080, 2296));
  });

  test('stableRoi do leitor sem valor gravado = a ROI em px do aparelho', () {
    expect(
      load().stableRoi('galley', 'small'),
      const Rect(40, 120, 1000, 2000),
    );
  });

  test('swipe de virada pelo meio da ROI, no sentido que avança', () {
    final s = load().turnSwipe('galley', 'small', distancePx: 720);
    expect(s, (x1: 900, y1: 1120, x2: 180, y2: 1120));
    final sc = load().scrollSwipe('galley', 'small', distancePx: 1200);
    expect(sc, (x1: 540, y1: 1720, x2: 540, y2: 520));
  });

  test('leitor ou livro ausente → StateError', () {
    final c = load();
    expect(() => c.geometryFor('galley', 'ja'), throwsStateError);
    expect(() => c.jankSource('epub_view'), throwsStateError);
  });

  test('save → load preserva o arquivo', () {
    final c = load();
    final out = p.join(dir.path, 'copia.json');
    c.save(out);
    expect(
      jsonDecode(File(out).readAsStringSync()),
      jsonDecode(jsonEncode(calibrationFixture())),
    );
  });
}
