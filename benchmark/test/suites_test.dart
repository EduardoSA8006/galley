import 'dart:async';

import 'package:galley_benchmark/src/bench.dart';
import 'package:galley_benchmark/src/catalog.dart';
import 'package:galley_benchmark/src/modes/instructions.dart';
import 'package:galley_benchmark/src/runner.dart';
import 'package:test/test.dart';

final _kebabId = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*(/[a-z0-9]+(-[a-z0-9]+)*)+$');

const _micro = <String>[
  'container/crc32-1mib',
  'container/zip-central-dir-2000',
  'container/inflate-1mib',
  'container/opf-parse-large',
  'container/nav-parse-large',
  'container/ncx-parse-large',
  'container/deobfuscate-idpf',
  'container/decode-text-utf16',
  'container/cover-page-scan',
  'container/cover-page-scan-64k',
  'container/description-text-large',
  'container/metadata-json-roundtrip',
];

const _shelf = <String>[
  'container/shelf-300',
  'container/shelf-300-with-cover',
];

const _books = <String>[
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
  'notes-epub2',
];

final class _Throwing implements Bench {
  _Throwing({this.inSetUp = false});

  final bool inSetUp;
  bool tornDown = false;

  @override
  String get id => 'test/throwing';

  @override
  Future<void> setUp() async {
    if (inSetUp) throw StateError('falha no setUp');
  }

  @override
  FutureOr<int> run() => throw StateError('falha no run');

  @override
  Future<void> tearDown() async => tornDown = true;
}

void main() {
  final all = Catalog.all();

  test('ids únicos e em kebab-case', () {
    final ids = [for (final b in all) b.id];
    expect(ids.toSet().length, ids.length);
    for (final id in ids) {
      expect(_kebabId.hasMatch(id), isTrue, reason: id);
    }
  });

  test('o catálogo contém todos os ids esperados', () {
    final ids = {for (final b in all) b.id};
    expect(ids, containsAll(_micro));
    expect(ids, containsAll(_shelf));
    for (final b in _books) {
      expect(ids, contains('container/read-info-$b'));
      expect(ids, contains('container/open-$b'));
      expect(ids, contains('container/open-read-spine-$b'));
    }
    expect(ids.any((i) => i.contains('malformed')), isFalse);
  });

  for (final bench in all.where((b) => b.id != 'harness/noop')) {
    test(
      '${bench.id}: 2 execuções dão o mesmo checksum diferente de 0',
      () async {
        await bench.setUp();
        try {
          final first = await bench.run();
          final second = await bench.run();
          expect(second, first);
          expect(first, isNot(0));
        } finally {
          await bench.tearDown();
        }
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }

  group('runBench', () {
    test(
      'exceção em run sai com 70, escreve no stderr e faz tearDown',
      () async {
        final bench = _Throwing();
        final err = StringBuffer();
        final code = await runBench(
          bench,
          2,
          stdoutSink: StringBuffer(),
          stderrSink: err,
        );
        expect(code, 70);
        expect(err.toString(), contains('falha no run'));
        expect(bench.tornDown, isTrue);
      },
    );

    test('exceção em setUp também sai com 70 e faz tearDown', () async {
      final bench = _Throwing(inSetUp: true);
      final err = StringBuffer();
      final code = await runBench(
        bench,
        1,
        stdoutSink: StringBuffer(),
        stderrSink: err,
      );
      expect(code, 70);
      expect(err.toString(), contains('falha no setUp'));
      expect(bench.tornDown, isTrue);
    });

    test('sucesso imprime checksum e sai com 0', () async {
      final out = StringBuffer();
      final code = await runBench(
        const NoopBench(),
        3,
        stdoutSink: out,
        stderrSink: StringBuffer(),
      );
      expect(code, 0);
      expect(out.toString().trim(), 'checksum=0');
    });

    test('com lastro e sem settleHeap também sai com 0', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runBench(
        const NoopBench(),
        2,
        stdoutSink: out,
        stderrSink: err,
        settle: false,
        ballast: 1000,
      );
      expect(code, 0);
      expect(out.toString().trim(), 'checksum=0');
      expect(err.toString(), isEmpty);
    });
  });

  group('settleHeapApplies', () {
    test('só com --no_concurrent_mark em DART_VM_OPTIONS', () {
      expect(
        settleHeapApplies({'DART_VM_OPTIONS': deterministicVmOptions}),
        isTrue,
      );
      expect(settleHeapApplies(const {}), isFalse);
      expect(
        settleHeapApplies(const {'DART_VM_OPTIONS': '--random_seed=1'}),
        isFalse,
      );
      expect(
        settleHeapApplies(const {'DART_VM_OPTIONS': '--no_concurrent_mark_x'}),
        isFalse,
      );
    });
  });

  group('runBench e settleHeap', () {
    test('settleHeap sem a coleta esperada sai com 70 e diz a causa', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runBench(
        const NoopBench(),
        2,
        stdoutSink: out,
        stderrSink: err,
        settle: true,
        settler: () => false,
      );
      expect(code, exitBenchFailure);
      expect(out.toString(), isEmpty);
      expect(err.toString(), contains('settleHeap'));
    });

    test('exceção no settleHeap sai com 70 e diz a causa', () async {
      final err = StringBuffer();
      final code = await runBench(
        const NoopBench(),
        2,
        stdoutSink: StringBuffer(),
        stderrSink: err,
        settle: true,
        settler: () => throw StateError('sem serviço da VM'),
      );
      expect(code, exitBenchFailure);
      expect(err.toString(), contains('sem serviço da VM'));
    });

    test('com --timing (modo ab) o settleHeap não roda', () async {
      var calls = 0;
      final out = StringBuffer();
      final code = await runBench(
        const NoopBench(),
        2,
        stdoutSink: out,
        stderrSink: StringBuffer(),
        timing: true,
        settle: true,
        settler: () {
          calls++;
          return true;
        },
      );
      expect(code, 0);
      expect(calls, 0);
      expect(out.toString(), contains('checksum=0'));
    });

    test(
      'sem --timing (modo instructions) o settleHeap roda uma vez',
      () async {
        var calls = 0;
        final code = await runBench(
          const NoopBench(),
          2,
          stdoutSink: StringBuffer(),
          stderrSink: StringBuffer(),
          settle: true,
          settler: () {
            calls++;
            return true;
          },
        );
        expect(code, 0);
        expect(calls, 1);
      },
    );
  });
}
