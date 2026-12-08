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
    expect(mainPssKb(m), 123456);
  });

  test('sem a linha GL mtrack (One UI 6 no A13) → 0, o resto lido', () {
    final sem = fixture('meminfo_android14.txt')
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('GL mtrack'))
        .join('\n');
    final m = parseMeminfo(sem);
    expect(m.glMtrackKb, 0);
    expect(m.totalPssKb, 123456);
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

  test('mais de um processo na saída → FormatException', () {
    final f = fixture('meminfo_android14.txt');
    expect(() => parseMeminfo('$f\n$f'), throwsFormatException);
  });

  group('totalMatchesComponents', () {
    test('fixture consistente: componentes somam o TOTAL PSS', () {
      final c = totalMatchesComponents(fixture('meminfo_android14.txt'));
      expect(c.totalKb, 123456);
      expect(c.componentsKb, 123456);
      expect(c.matches, isTrue);
    });

    test('divergência é reportada, não escondida', () {
      final sem = fixture('meminfo_android14.txt')
          .replaceAll('System:    23356', 'System:    20000');
      final c = totalMatchesComponents(sem);
      expect(c.matches, isFalse);
      expect(c.componentsKb, 120100);
    });

    test('linha do resumo ausente → FormatException com o nome', () {
      final sem = fixture('meminfo_android14.txt')
          .replaceAll('Private Other:', 'Outro:');
      expect(
        () => totalMatchesComponents(sem),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Private Other'),
          ),
        ),
      );
    });
  });

  // Dumps reais do A13 (Task 18): sem a linha GL mtrack; o TOTAL PSS é a soma
  // exata das linhas do App Summary (o SwapPss já está dentro do total).
  group('A13 real', () {
    for (final (name, pss, swap) in [
      ('real-flutter_epub_viewer-meminfo-app.txt', 178803, 822),
      ('real-flutter_epub_viewer-meminfo-renderer.txt', 19637, 594),
      ('real-flutter_readium-meminfo-app.txt', 146837, 274),
      ('real-flutter_readium-meminfo-renderer.txt', 44309, 625),
    ]) {
      test(name, () {
        final m = parseMeminfo(fixture(name));
        expect(m.totalPssKb, pss);
        expect(m.totalSwapPssKb, swap);
        expect(m.glMtrackKb, 0);
        final c = totalMatchesComponents(fixture(name));
        expect(c.matches, isTrue, reason: '$c');
      });
    }
  });
}
