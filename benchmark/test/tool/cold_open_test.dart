import 'package:test/test.dart';

import '../../tool/cold_open.dart';

void main() {
  test('mediana e custo por etapa', () {
    expect(median([5, 1, 3]), 3);
    expect(median([4, 1, 3, 2]), 2.5);
    expect(stepCosts({'none': 10, 'zip': 13, 'container': 20, 'opf': 21}), {
      'zip': 3,
      'container': 7,
      'opf': 1,
    });
  });

  test('espera a carga cair, com limite', () async {
    final loads = [2.0, 0.9, 0.4];
    var slept = Duration.zero;
    Future<void> sleep(Duration d) async => slept += d;
    expect(
      await waitQuiet(
        load: () => loads.removeAt(0),
        limit: const Duration(minutes: 1),
        sleep: sleep,
      ),
      isTrue,
    );
    expect(slept, const Duration(seconds: 20));

    slept = Duration.zero;
    expect(
      await waitQuiet(
        load: () => 3,
        limit: const Duration(minutes: 1),
        sleep: sleep,
      ),
      isFalse,
    );
    expect(slept, const Duration(minutes: 1));
  });
}
