import 'package:flutter_test/flutter_test.dart';

import '../lib/open_mark.dart';
import '../lib/run_flow.dart';

final class _FakeOpening implements Opening {
  _FakeOpening(this.id, this.log, this.calledUs, this._mark);
  final int id;
  final List<String> log;
  final OpenMark _mark;
  @override
  final int calledUs;
  @override
  Future<OpenMark> get mark async => _mark;
  @override
  Future<void> close() async => log.add('fecha $id');
}

void main() {
  late List<String> log;

  /// Roda com as marcas dadas; a abertura `i` é mandada em `(i + 1)` s e o
  /// processo começou em 0,4 s.
  Future<({Map<String, Object?> cold, List<Map<String, Object?>> warm})> run(
    List<OpenMark> marks, {
    int? firstFrameUs = 900000,
    int processStartUs = 400000,
  }) async {
    log = [];
    var i = 0;
    final out = await measureRun(
      processStartUs: processStartUs,
      firstFrameUs: () => firstFrameUs,
      open: (observe) {
        final id = i++;
        log.add('abre $id, observa ${observe.inSeconds} s');
        return _FakeOpening(id, log, (id + 1) * 1000000, marks[id]);
      },
      wait: (d) async => log.add('vazia ${d.inMilliseconds} ms'),
      warmOpens: 3,
      observation: const Duration(seconds: 2),
      blankPage: const Duration(milliseconds: 500),
    );
    return (
      cold: out['cold']! as Map<String, Object?>,
      warm: (out['warm']! as List).cast<Map<String, Object?>>(),
    );
  }

  const cold = OpenMark.at(1702100, focusedSinceUs: 1602100);
  const warm = [
    OpenMark.at(2210400, changedAtUs: 2510400),
    OpenMark.at(3200000),
    OpenMark.at(4190000),
  ];

  test('fria e três quentes, com abertura nova em cada uma', () async {
    final r = await run([cold, ...warm]);
    expect(log, [
      'abre 0, observa 2 s',
      'fecha 0',
      'vazia 500 ms',
      'abre 1, observa 2 s',
      'fecha 1',
      'vazia 500 ms',
      'abre 2, observa 0 s',
      'fecha 2',
      'vazia 500 ms',
      'abre 3, observa 0 s',
      // A última fica aberta: o PC lê a memória com a página na tela.
    ]);
    expect(r.cold, {
      'markMonoUs': 1702100,
      'ms': 1302.1,
      'openToMarkMs': 702.1,
      'firstFrameMs': 500.0,
      'focusAfterMarkMs': -100.0,
      'changedAfterMs': null,
      'invalid': null,
    });
    expect(r.warm.first, {
      'markMonoUs': 2210400,
      'ms': 210.4,
      'changedAfterMs': 300.0,
      'invalid': null,
    });
    expect([for (final w in r.warm) w['ms']], [210.4, 200.0, 190.0]);
  });

  test('quente inválida não apaga as outras', () async {
    final r = await run([
      cold,
      warm[0],
      const OpenMark.invalid('sem-foco'),
      warm[2],
    ]);
    expect([for (final w in r.warm) w['ms']], [210.4, null, 190.0]);
    expect(r.warm[1]['invalid'], 'sem-foco');
    expect(r.warm[1]['markMonoUs'], isNull);
  });

  test('fria inválida encerra sem quentes', () async {
    final r = await run([const OpenMark.invalid('pagina-errada')]);
    expect(r.warm, isEmpty);
    expect(r.cold['invalid'], 'pagina-errada');
    expect(r.cold['ms'], isNull);
    expect(refusedCold('livro-ausente').keys, r.cold.keys);
  });

  test('relógios incoerentes: fria inválida, sem número', () async {
    for (final r in [
      await run([cold], firstFrameUs: 1702101),
      await run([const OpenMark.at(999999)]),
    ]) {
      expect(r.cold['invalid'], 'marca-ausente');
      expect(r.cold['ms'], isNull);
      expect(r.warm, isEmpty);
    }
  });

  test(
    'quente com a marca antes da chamada, e chamada antes do processo',
    () async {
      final early = await run([
        cold,
        const OpenMark.at(2000000),
        ...warm.skip(1),
      ]);
      expect(early.warm.first['invalid'], 'marca-ausente');
      expect(early.warm.first['ms'], isNull);
      expect(early.warm[1]['invalid'], isNull);

      // Início do processo em outro relógio, depois da chamada.
      final r = await run([cold], processStartUs: 1000001);
      expect(r.cold['invalid'], 'marca-ausente');
      expect(r.cold['ms'], isNull);
    },
  );

  test('o que serve para uma abertura fria', () {
    String? refusal({
      int activityUs = 3000000,
      bool first = true,
      bool hasBook = true,
    }) => coldRefusal((
      extras: const {},
      filesDir: '',
      processStartUs: 1000000,
      activityUs: activityUs,
      firstActivity: first,
    ), hasBook: hasBook);
    expect(refusal(), isNull);
    expect(refusal(activityUs: 3000001), 'processo-antigo');
    expect(refusal(first: false), 'processo-antigo');
    expect(refusal(hasBook: false), 'livro-ausente');
  });

  test('pedido do PC', () {
    final r = LaunchRequest.parse({'run': 'p01-a', 'mode': 'run'});
    expect((r.run, r.hold, r.book), ('p01-a', false, 'large'));
    expect(LaunchRequest.parse({'mode': 'hold'}).run, isNull);
    for (final bad in [
      <String, Object?>{},
      {'mode': 'run'},
      {'run': '', 'mode': 'run'},
      {'run': '../x', 'mode': 'run'},
      {'run': 'P1', 'mode': 'run'},
      {'run': 'a' * 41, 'mode': 'run'},
      {'run': 'p1', 'mode': 'outro'},
      {'run': '../x', 'mode': 'hold'},
    ]) {
      expect(
        () => LaunchRequest.parse(bad),
        throwsFormatException,
        reason: '$bad',
      );
    }
  });
}
