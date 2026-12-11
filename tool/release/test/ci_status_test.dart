import 'dart:convert';
import 'dart:io';

import 'package:release/release.dart';
import 'package:test/test.dart';

const sha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Map<String, Object?> run_({
  int number = 1,
  int attempt = 1,
  String head = sha,
  String event = 'push',
  String status = 'completed',
  String? conclusion = 'success',
  String url = 'https://github.com/x/y/actions/runs/1',
}) => {
  'run_number': number,
  'run_attempt': attempt,
  'head_sha': head,
  'event': event,
  'status': status,
  'conclusion': conclusion,
  'html_url': url,
};

Object json(List<Map<String, Object?>> runs) => {
  'total_count': runs.length,
  'workflow_runs': runs,
};

CiProblem problem(Object? j) {
  final v = ciVerdict(j, sha);
  expect(v, isA<CiProblem>());
  return v as CiProblem;
}

void main() {
  group('ciVerdict', () {
    test('completed/success → ok', () {
      expect(ciVerdict(json([run_()]), sha), isA<CiOk>());
    });

    test('nenhuma execução para o sha → problema com sha e push na main', () {
      final p = problem(json([run_(head: 'b' * 40)]));
      expect(p.message, contains(sha));
      expect(p.message, contains('push na main'));
    });

    test('completed/failure → problema com failure e a url', () {
      final p = problem(
        json([run_(conclusion: 'failure', url: 'https://x/run/9')]),
      );
      expect(p.message, contains('failure'));
      expect(p.message, contains('https://x/run/9'));
    });

    test('execução mais nova verde vence a antiga falha', () {
      final runs = [run_(number: 11), run_(number: 10, conclusion: 'failure')];
      expect(ciVerdict(json(runs), sha), isA<CiOk>());
      expect(ciVerdict(json(runs.reversed.toList()), sha), isA<CiOk>());
    });

    test('mesma run_number: a tentativa maior vence', () {
      final runs = [run_(attempt: 2), run_(attempt: 1, conclusion: 'failure')];
      expect(ciVerdict(json(runs), sha), isA<CiOk>());
    });

    test('mais nova falha vence a antiga verde', () {
      final p = problem(
        json([run_(number: 3, conclusion: 'failure'), run_(number: 2)]),
      );
      expect(p.message, contains('failure'));
    });

    for (final status in ['in_progress', 'queued']) {
      test('mais nova $status → pede para esperar', () {
        final p = problem(
          json([run_(number: 2, status: status, conclusion: null), run_()]),
        );
        expect(p.message, contains('reexecute o release.yml'));
      });
    }

    for (final c in ['cancelled', 'skipped', 'timed_out', 'neutral']) {
      test('completed/$c → problema', () {
        final p = problem(json([run_(conclusion: c)]));
        expect(p.message, contains(c));
      });
    }

    test('completed sem conclusão → problema', () {
      problem(json([run_(conclusion: null)]));
    });

    test('execuções de outro sha ou de outro event são ignoradas', () {
      final runs = [
        run_(number: 5, head: 'b' * 40, conclusion: 'failure'),
        run_(number: 6, event: 'pull_request', conclusion: 'failure'),
        run_(number: 1),
      ];
      expect(ciVerdict(json(runs), sha), isA<CiOk>());
    });

    test('execução lixo de outro sha não invalida a verde do commit', () {
      final runs = <Object?>[
        'lixo',
        {'head_sha': 'b' * 40, 'event': 'push'},
        {'head_sha': 'b' * 40, 'event': 'push', 'run_number': 'x'},
        run_(),
      ];
      expect(
        ciVerdict({'total_count': 4, 'workflow_runs': runs}, sha),
        isA<CiOk>(),
      );
    });

    test('execução do commit com números inválidos → problema', () {
      problem({
        'workflow_runs': [
          {'head_sha': sha, 'event': 'push', 'run_number': 'x'},
        ],
      });
    });

    test('sem html_url não imprime null', () {
      final r = run_(conclusion: 'failure')..remove('html_url');
      expect(problem(json([r])).message, isNot(contains('null')));
    });

    test('JSON malformado → problema, sem lançar', () {
      for (final j in <Object?>[
        null,
        'x',
        [1],
        <String, Object?>{},
        {'workflow_runs': 'x'},
        {
          'workflow_runs': ['x'],
        },
        {
          'workflow_runs': [
            {'head_sha': sha, 'event': 'push'},
          ],
        },
      ]) {
        expect(ciVerdict(j, sha), isA<CiProblem>(), reason: '$j');
      }
    });
  });

  group('ciWarnings', () {
    test('total_count maior que o array → aviso em português', () {
      final w = ciWarnings({
        'total_count': 150,
        'workflow_runs': [run_()],
      });
      expect(w, hasLength(1));
      expect(w.single, contains('150'));
      expect(w.single, contains('per_page=100'));
    });

    test('total_count igual ou ausente → sem aviso', () {
      expect(ciWarnings(json([run_()])), isEmpty);
      expect(ciWarnings({'workflow_runs': <Object?>[]}), isEmpty);
      expect(ciWarnings('x'), isEmpty);
    });
  });

  group('ci-status (CLI)', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('release_ci_'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<({int code, String err})> go(List<String> args) async {
      final err = StringBuffer();
      final code = await runRelease(args, out: StringBuffer(), err: err);
      return (code: code, err: err.toString());
    }

    String write(Object j) {
      final f = File('${dir.path}/runs.json')..writeAsStringSync(jsonEncode(j));
      return f.path;
    }

    test('arquivo ok → 0', () async {
      final r = await go([
        'ci-status',
        '--runs',
        write(json([run_()])),
        '--sha',
        sha,
      ]);
      expect(r.code, 0);
    });

    test('falha → 1 com a mensagem', () async {
      final f = write(json([run_(conclusion: 'failure')]));
      final r = await go(['ci-status', '--runs', f, '--sha', sha]);
      expect(r.code, 1);
      expect(r.err, contains('failure'));
    });

    test(
      'total_count > array → aviso no stderr, veredito inalterado',
      () async {
        final f = write({
          'total_count': 9,
          'workflow_runs': [run_()],
        });
        final r = await go(['ci-status', '--runs', f, '--sha', sha]);
        expect(r.code, 0);
        expect(r.err, contains('aviso'));
      },
    );

    test('arquivo inexistente → 1', () async {
      final r = await go([
        'ci-status',
        '--runs',
        '${dir.path}/nao.json',
        '--sha',
        sha,
      ]);
      expect(r.code, 1);
    });

    test('arquivo que não é JSON → 1', () async {
      final f = File('${dir.path}/ruim.json')..writeAsStringSync('{');
      final r = await go(['ci-status', '--runs', f.path, '--sha', sha]);
      expect(r.code, 1);
    });

    test('falta --sha → 64; falta --runs → 64', () async {
      expect((await go(['ci-status', '--runs', write(json([]))])).code, 64);
      expect((await go(['ci-status', '--sha', sha])).code, 64);
    });
  });
}
