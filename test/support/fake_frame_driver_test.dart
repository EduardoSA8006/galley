import 'package:flutter_test/flutter_test.dart';

import 'fake_frame_driver.dart';

void main() {
  test('pump: urgente, depois fundo, e a ociosa só sem fundo', () async {
    final d = FakeFrameDriver();
    final log = <String>[];
    var u = 0;
    var f = 0;
    d
      ..idle((_) async {
        log.add('o');
        return false;
      })
      ..background((_) async {
        log.add('f');
        return ++f < 2;
      })
      ..urgent((_) async {
        log.add('u');
        return ++u < 2;
      });
    await d.pump(frames: 4);
    // Quadro 1: urgente (ainda pendente); 2: urgente e fundo; 3: fundo;
    // 4: ociosa.
    expect(log, ['u', 'u', 'f', 'f', 'o']);
    expect(d.urgentSlices, 2);
    expect(d.backgroundSlices, 2);
    expect(d.idleSlices, 1);
    expect(d.backgroundMicros, hasLength(2));
    expect(d.hasBackground, isFalse);
  });

  test('backgroundOnly roda só o fundo, e com urgente pendente nada; '
      'idleOnly espera os dois; drain inclui o fundo', () async {
    final d = FakeFrameDriver();
    var u = 0;
    var f = 0;
    var o = 0;
    d
      ..background((_) async => ++f < 3)
      ..idle((_) async => ++o < 2);
    await d.idleOnly();
    expect((u, f, o), (0, 0, 0));
    await d.backgroundOnly(slices: 2);
    expect((u, f, o), (0, 2, 0));
    d.urgent((_) async => ++u < 2);
    await d.backgroundOnly();
    expect((u, f, o), (0, 2, 0));
    expect(d.hasBackground, isTrue);
    await d.drain();
    expect((u, f, o), (2, 3, 2));
    expect(d.hasBackground, isFalse);
  });

  test('cancel esquece o fundo', () async {
    final d = FakeFrameDriver();
    var f = 0;
    d
      ..background((_) async => ++f < 3)
      ..cancel();
    await d.drain();
    expect(f, 0);
  });
}
