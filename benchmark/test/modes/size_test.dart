import 'dart:io';
import 'dart:typed_data';

import 'package:galley_benchmark/src/bencher.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:galley_benchmark/src/modes/size.dart';
import 'package:test/test.dart';

void main() {
  group('sizeDelta e sizeWithinBudget', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('galley-size-'));
    tearDown(() => dir.deleteSync(recursive: true));

    File apk(String name, int bytes) =>
        File('${dir.path}/$name')..writeAsBytesSync(List.filled(bytes, 1));

    test('delta é a diferença de bytes entre os APKs', () {
      expect(sizeDelta(apk('a', 1500), apk('b', 1000)), 500);
    });

    test('teto de 3.600 KiB: 3.686.400 passa e 3.686.401 reprova', () {
      expect(sizeBudgetBytes, 3686400);
      expect(sizeWithinBudget(3686400), isTrue);
      expect(sizeWithinBudget(3686401), isFalse);
      expect(sizeWithinBudget(0), isTrue);
    });

    test('o teto é parametrizável', () {
      expect(sizeWithinBudget(10, budget: 9), isFalse);
      expect(sizeWithinBudget(9, budget: 9), isTrue);
    });
  });

  group('elfSectionSizes e codeBytes', () {
    test('lê o tamanho das seções pelo nome (ELF64 little-endian)', () {
      final elf = _elf64({'.text': 3000, '.rodata': 1200, '.dynsym': 48});
      expect(elfSectionSizes(elf), {
        '': 0,
        '.text': 3000,
        '.rodata': 1200,
        '.dynsym': 48,
        '.shstrtab': _shstrtab(['.text', '.rodata', '.dynsym']).length,
      });
      expect(codeBytes(elf), 4200);
    });

    test('o preenchimento de alinhamento não conta (só sh_size)', () {
      // Mesmo conteúdo, arquivo maior: o delta de conteúdo não muda.
      final small = _elf64({'.text': 100, '.rodata': 50}, padding: 0);
      final padded = _elf64({'.text': 100, '.rodata': 50}, padding: 65536);
      expect(padded.length, greaterThan(small.length + 65000));
      expect(codeBytes(padded), codeBytes(small));
    });

    test('sem .text ou .rodata: MeasurementFailure', () {
      expect(
        () => codeBytes(_elf64({'.text': 10})),
        throwsA(isA<MeasurementFailure>()),
      );
    });

    test('não ELF, ELF32 ou big-endian: MeasurementFailure', () {
      expect(
        () => elfSectionSizes(Uint8List.fromList(List.filled(80, 0))),
        throwsA(isA<MeasurementFailure>()),
      );
      final elf32 = _elf64({'.text': 1})..[4] = 1;
      expect(() => elfSectionSizes(elf32), throwsA(isA<MeasurementFailure>()));
      final be = _elf64({'.text': 1})..[5] = 2;
      expect(() => elfSectionSizes(be), throwsA(isA<MeasurementFailure>()));
    });

    test('cabeçalho de seções fora do arquivo: MeasurementFailure', () {
      final elf = _elf64({'.text': 1});
      final cut = Uint8List.sublistView(elf, 0, elf.length - 10);
      expect(() => elfSectionSizes(cut), throwsA(isA<MeasurementFailure>()));
    });

    test('nome de seção fora da .shstrtab: MeasurementFailure', () {
      final elf = _elf64({'.text': 1});
      final data = ByteData.sublistView(elf);
      final shoff = data.getUint64(0x28, Endian.little);
      // sh_name da seção 1 apontando além do fim da .shstrtab.
      data.setUint32(shoff + 64, 0x7FFFFFFF, Endian.little);
      expect(() => elfSectionSizes(elf), throwsA(isA<MeasurementFailure>()));
    });
  });

  group('sizeBmf', () {
    test('conteúdo do libapp.so (gate), APK e brotli (informativos)', () {
      expect(sizeBmf(code: 1234, apk: 65536, brotli: 400), {
        'size/galley-libapp-arm64': {
          'size-bytes': {'value': 1234.0},
        },
        'size/galley-delta-arm64': {
          'size-bytes': {'value': 65536.0},
        },
        'size/galley-download-brotli-arm64': {
          'size-bytes': {'value': 400.0},
        },
      });
    });

    test('sem brotli, a medida fica de fora', () {
      expect(sizeBmf(code: 1, apk: 2).keys, [
        'size/galley-libapp-arm64',
        'size/galley-delta-arm64',
      ]);
    });
  });

  group('bencherCommand', () {
    test('comando mínimo', () {
      expect(bencherCommand(testbed: 'local-dev', bmf: File('/tmp/x.json')), [
        'bencher',
        'run',
        '--project',
        'galley',
        '--testbed',
        'local-dev',
        '--adapter',
        'json',
        '--file',
        '/tmp/x.json',
      ]);
    });

    test('com branch e start point', () {
      expect(
        bencherCommand(
          testbed: 'github-ubuntu-nightly',
          bmf: File('out.json'),
          branch: 'baseline',
          startPoint: 'main',
        ),
        [
          'bencher',
          'run',
          '--project',
          'galley',
          '--testbed',
          'github-ubuntu-nightly',
          '--adapter',
          'json',
          '--file',
          'out.json',
          '--branch',
          'baseline',
          '--start-point',
          'main',
        ],
      );
    });
  });

  group('bencherCommand com hash', () {
    test('--hash entra depois do branch', () {
      final cmd = bencherCommand(
        testbed: 'local-dev',
        bmf: File('b.json'),
        branch: 'feat-x',
        hash: 'a' * 40,
      );
      expect(cmd.sublist(cmd.length - 4), [
        '--branch',
        'feat-x',
        '--hash',
        'a' * 40,
      ]);
    });
  });

  group('sanitizeBencherBranch', () {
    test('mantém nomes comuns', () {
      expect(sanitizeBencherBranch('main'), 'main');
      expect(sanitizeBencherBranch('sp2/benchmark'), 'sp2/benchmark');
      expect(sanitizeBencherBranch('fix_1.2-a'), 'fix_1.2-a');
    });

    test('troca caracteres fora de [A-Za-z0-9._/-] por hífen', () {
      expect(sanitizeBencherBranch(r'feat/a b$`x'), 'feat/a-b--x');
      expect(sanitizeBencherBranch('ação'), 'a--o');
    });

    test('limita a 64 caracteres', () {
      expect(sanitizeBencherBranch('x' * 100), 'x' * 64);
    });

    test('vazio, só símbolos ou HEAD (destacado) viram main', () {
      expect(sanitizeBencherBranch(''), 'main');
      expect(sanitizeBencherBranch('   '), 'main');
      expect(sanitizeBencherBranch('HEAD'), 'main');
      expect(sanitizeBencherBranch('-'), 'main');
    });

    test('não começa com hífen nem ponto (não vira opção da CLI)', () {
      expect(sanitizeBencherBranch('--token=x'), 'token-x');
      expect(sanitizeBencherBranch('.oculto'), 'oculto');
    });
  });

  group('bencherRun', () {
    final bmf = File('/tmp/x.json');

    test('sem BENCHER_API_KEY pula com aviso e não executa nada', () async {
      var calls = 0;
      final r = await bencherRun(
        testbed: 'local-dev',
        bmf: bmf,
        environment: const {},
        runner: (cmd, env) async {
          calls++;
          return 0;
        },
      );
      expect(r.status, BencherStatus.skipped);
      expect(r.exitCode, 0);
      expect(calls, 0);
      expect(r.message, contains('BENCHER_API_KEY'));
    });

    test('chave vazia também pula', () async {
      final r = await bencherRun(
        testbed: 'local-dev',
        bmf: bmf,
        environment: const {'BENCHER_API_KEY': ''},
        runner: (cmd, env) async => fail('não deveria executar'),
      );
      expect(r.status, BencherStatus.skipped);
    });

    test('com a chave executa o comando exato; chave só no ambiente', () async {
      List<String>? seen;
      Map<String, String>? seenEnv;
      final r = await bencherRun(
        testbed: 'github-ubuntu-ab',
        bmf: bmf,
        branch: 'main',
        environment: const {'BENCHER_API_KEY': 's3cr3t'},
        runner: (cmd, env) async {
          seen = cmd;
          seenEnv = env;
          return 0;
        },
      );
      expect(r.status, BencherStatus.uploaded);
      expect(
        seen,
        bencherCommand(testbed: 'github-ubuntu-ab', bmf: bmf, branch: 'main'),
      );
      expect(seen!.join(' '), isNot(contains('s3cr3t')));
      expect(seenEnv!['BENCHER_API_KEY'], 's3cr3t');
    });

    test('código de saída diferente de 0 vira failed', () async {
      final r = await bencherRun(
        testbed: 'local-dev',
        bmf: bmf,
        environment: const {'BENCHER_API_KEY': 't'},
        runner: (cmd, env) async => 3,
      );
      expect(r.status, BencherStatus.failed);
      expect(r.exitCode, 3);
    });

    test('CLI ausente (ProcessException) vira failed com mensagem', () async {
      final r = await bencherRun(
        testbed: 'local-dev',
        bmf: bmf,
        environment: const {'BENCHER_API_KEY': 't'},
        runner: (cmd, env) async =>
            throw const ProcessException('bencher', [], 'not found'),
      );
      expect(r.status, BencherStatus.failed);
      expect(r.exitCode, isNot(0));
      expect(r.message, contains('bencher'));
    });
  });
}

/// `.shstrtab` com um nulo inicial e os [names] terminados em nulo.
List<int> _shstrtab(List<String> names) => [
  0,
  for (final n in [...names, '.shstrtab']) ...[...n.codeUnits, 0],
];

/// ELF64 little-endian mínimo: cabeçalho, [padding] bytes de enchimento,
/// as seções de [sections] (nome → tamanho, conteúdo zerado), o
/// `.shstrtab` e, no fim, a tabela de cabeçalhos de seção (a nula, as de
/// [sections] e a `.shstrtab`).
Uint8List _elf64(Map<String, int> sections, {int padding = 0}) {
  final names = sections.keys.toList();
  final strtab = _shstrtab(names);
  final body = BytesBuilder()
    ..add(List.filled(64, 0))
    ..add(List.filled(padding, 0));
  final offsets = <int>[];
  for (final size in sections.values) {
    offsets.add(body.length);
    body.add(List.filled(size, 0));
  }
  final strtabOffset = body.length;
  body.add(strtab);
  final shoff = body.length;
  final count = names.length + 2;
  final bytes = Uint8List(shoff + 64 * count)
    ..setRange(0, shoff, body.takeBytes());
  final data = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, [0x7F, 0x45, 0x4C, 0x46]);
  bytes[4] = 2; // ELFCLASS64
  bytes[5] = 1; // little-endian
  bytes[6] = 1;
  data
    ..setUint64(0x28, shoff, Endian.little)
    ..setUint16(0x3A, 64, Endian.little)
    ..setUint16(0x3C, count, Endian.little)
    ..setUint16(0x3E, count - 1, Endian.little);
  void header(int index, int nameOffset, int offset, int size) {
    final at = shoff + 64 * index;
    data
      ..setUint32(at, nameOffset, Endian.little)
      ..setUint64(at + 0x18, offset, Endian.little)
      ..setUint64(at + 0x20, size, Endian.little);
  }

  var nameOffset = 1;
  for (var i = 0; i < names.length; i++) {
    header(i + 1, nameOffset, offsets[i], sections[names[i]]!);
    nameOffset += names[i].length + 1;
  }
  header(count - 1, nameOffset, strtabOffset, strtab.length);
  return bytes;
}
