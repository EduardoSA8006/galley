import 'dart:io';

import 'package:galley_device_meter/src/core/personal_data.dart';
import 'package:test/test.dart';

import 'support/git.dart';

void main() {
  test('nenhum arquivo do pacote tem dado pessoal', () {
    expect(
      repositoryFiles(Directory.current),
      contains('lib/src/core/personal_data.dart'),
    );
    expect(scanFiles(Directory.current), isEmpty);
  });

  // Os valores são montados aos pedaços para este arquivo passar na regra.
  final invented = ['R9XT', '40ABCDE'].join();
  final at = String.fromCharCode(64);
  final home = ['', 'home', ''].join('/');

  test('controle: cada tipo de dado é acusado', () {
    for (final (text, what) in [
      ('adb -s $invented shell', 'serial'),
      ("run('adb', ['-s', '$invented', 'shell'])", 'serial'),
      ('$invented\tdevice\n', 'serial'),
      ('$invented\\tdevice', 'serial'),
      ('${home}fulana/projetos', 'pasta pessoal'),
      ('/${'Users'}/fulana/projetos', 'pasta pessoal'),
      ('C:\\${'Users'}\\fulana\\projetos', 'pasta pessoal'),
      ('/home/${'é'}lida/projetos', 'pasta pessoal'),
      ('C:\\\\${'Users'}\\\\fulana', 'pasta pessoal'),
      ('fulana${at}exemplo.com', 'e-mail'),
      ('$invented      device usb:1-1 product:x', 'serial'),
      ('ANDROID_SERIAL=$invented', 'serial'),
      ('[ro.serialno]: [$invented]', 'serial'),
      ('getprop ro.boot.serialno $invented', 'serial'),
      ('{"serial":"$invented"}', 'serial'),
    ]) {
      expect(personalDataIn(text), [what], reason: what);
    }
  });

  test('os seriais falsos e as variáveis passam', () {
    for (final ok in [
      'adb -s APARELHO-FALSO-1 shell',
      'APARELHO-FALSO-2\tdevice',
      r'adb -s $serial shell',
      'adb -s <serial> shell',
      "['-s', serial]",
      '/home/<nome>/',
      'actions/checkout${at}v7',
    ]) {
      expect(personalDataIn(ok), isEmpty, reason: ok);
    }
  });

  test('serial de aparelho ligado: só os físicos, sem emulador', () {
    expect(
      connectedSerials(
        'List of devices attached\n'
        'APARELHO-FALSO-1\tdevice\n'
        'emulator-5554\tdevice\n'
        'APARELHO-FALSO-2\tunauthorized\n\n',
      ),
      ['APARELHO-FALSO-1', 'APARELHO-FALSO-2'],
    );
    expect(
      connectedSerials(
        'List of devices attached\n'
        'adb-${fakeSerials.first}-AbCd._adb-tls-connect._tcp\tdevice\n'
        '\tdevice\n',
      ),
      [startsWith('adb-'), 'APARELHO-FALSO-1'],
    );
  });

  test('saída estranha do adb é erro, não lista vazia', () {
    expect(() => connectedSerials('error: closed\n'), throwsStateError);
  });

  group('repositório', () {
    late Directory repo;
    setUp(() {
      repo = Directory.systemTemp.createTempSync('medidor-dados');
      git(repo, ['init', '-q', '-b', 'main']);
    });
    tearDown(() => repo.deleteSync(recursive: true));

    File file(String path) =>
        File('${repo.path}/$path')..createSync(recursive: true);

    void commit(String message) {
      git(repo, ['add', '-A']);
      git(repo, ['commit', '-q', '--allow-empty', '-m', message]);
    }

    List<String> commits(String range, {List<String> serials = const []}) =>
        scanCommits(
          repo,
          range: range,
          patternPaths: const ['medidor/'],
          serials: serials,
        );

    test('arquivo com acento no nome é lido', () {
      file('gravação é.txt').writeAsStringSync('${home}fulana/x');
      expect(scanFiles(repo), ['gravação é.txt: pasta pessoal']);
      commit('x');
      expect(scanFiles(repo), ['gravação é.txt: pasta pessoal']);
    });

    test('só o arquivo que o git diz apagado pode faltar', () {
      final gone = file('apagado.txt');
      file('fica.txt');
      commit('x');
      gone.deleteSync();
      expect(repositoryFiles(repo), ['fica.txt']);

      // Um repositório dentro do outro: o git lista a pasta, não os arquivos.
      final inner = Directory('${repo.path}/fulana${at}exemplo.com')
        ..createSync();
      git(inner, ['init', '-q']);
      File('${inner.path}/x').createSync();
      git(inner, ['add', 'x']);
      expect(
        () => repositoryFiles(repo),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('***'), isNot(contains('fulana'))),
          ),
        ),
      );
    });

    test('dado acrescentado e apagado no commit seguinte é acusado', () {
      commit('base');
      git(repo, ['tag', 'base']);
      final f = file('medidor/gravação.txt')
        ..writeAsStringSync('++ fulana${at}exemplo.com\n');
      commit('entra');
      f.writeAsStringSync('limpo\n');
      commit('sai');

      expect(scanFiles(repo), isEmpty);
      final found = commits('base..HEAD');
      expect(found, [
        allOf(startsWith('commit '), endsWith('medidor/gravação.txt: e-mail')),
      ]);
      expect(found.single, isNot(contains('fulana')));
      // A linha apagada não conta: só quem a acrescentou.
      expect(commits('HEAD~1..HEAD'), isEmpty);
    });

    test('mensagem do commit e serial ligado em qualquer pasta', () {
      commit('base');
      git(repo, ['tag', 'base']);
      file('fora/x.txt').writeAsStringSync('${home}fulana e $invented');
      commit('veio de fulana${at}exemplo.com');
      expect(commits('base..HEAD'), [endsWith('mensagem: e-mail')]);
      final found = commits('base..HEAD', serials: [invented]);
      expect(found, [
        endsWith('mensagem: e-mail'),
        endsWith('fora/x.txt: serial de aparelho ligado'),
      ]);
      expect(found.join(), isNot(contains(invented)));
    });

    test('dado no nome do arquivo sai mascarado', () {
      commit('base');
      git(repo, ['tag', 'base']);
      file('medidor/fulana${at}exemplo.com/x.txt');
      file('medidor/$invented.txt');
      commit('entra');
      for (final found in [
        scanFiles(repo, serials: [invented]),
        [
          for (final f in commits('base..HEAD', serials: [invented]))
            f.split(', ').last,
        ],
      ]) {
        expect(found, [
          'medidor/***: serial de aparelho ligado',
          'medidor/***/x.txt: e-mail',
        ]);
      }
    });

    test('UTF-16, binário e destino de link', () {
      commit('base');
      git(repo, ['tag', 'base']);
      final text = '$invented fulana${at}exemplo.com';
      file('medidor/utf16.txt').writeAsBytesSync([
        0xFF,
        0xFE,
        for (final c in text.codeUnits) ...[c, 0],
      ]);
      file('medidor/bin').writeAsBytesSync([0, 1, 255, ...text.codeUnits]);
      Link('${repo.path}/medidor/link').createSync('${home}fulana');
      commit('entra');
      const expected = [
        'medidor/bin: e-mail',
        'medidor/bin: serial de aparelho ligado',
        'medidor/link: pasta pessoal',
        'medidor/utf16.txt: e-mail',
        'medidor/utf16.txt: serial de aparelho ligado',
      ];
      expect(scanFiles(repo, serials: [invented]), expected);
      expect([
        for (final f in commits('base..HEAD', serials: [invented]))
          f.split(', ').last,
      ], expected);
    });

    test('arquivo renomeado e dado posto só no merge', () {
      file('fora/velho.txt').writeAsStringSync('${home}fulana e mais texto\n');
      commit('base');
      git(repo, ['tag', 'base']);
      Directory('${repo.path}/medidor').createSync();
      git(repo, ['mv', 'fora/velho.txt', 'medidor/novo.txt']);
      commit('move');
      expect(commits('base..HEAD'), [
        endsWith('medidor/novo.txt: pasta pessoal'),
      ]);

      git(repo, ['rm', '-q', 'medidor/novo.txt']);
      commit('limpa');
      git(repo, ['tag', '-f', 'base']);
      git(repo, ['checkout', '-q', '-b', 'lado']);
      file('medidor/a.txt').writeAsStringSync('limpo');
      commit('lado');
      git(repo, ['checkout', '-q', 'main']);
      commit('principal');
      git(repo, ['merge', '-q', '--no-ff', '--no-commit', 'lado']);
      file('medidor/a.txt').writeAsStringSync('fulana${at}exemplo.com');
      commit('junta');
      expect(commits('base..HEAD'), [endsWith('medidor/a.txt: e-mail')]);
    });

    test('falha do git é erro, nunca "limpo"', () {
      commit('base');
      expect(() => commits('nada..HEAD'), throwsStateError);
      final outside = Directory('${repo.path}/.git');
      expect(() => repositoryFiles(outside), throwsStateError);
    });
  });

  test(
    '--sem-adb confere sem chamar o adb',
    () async {
      final tmp = Directory.systemTemp.createTempSync('medidor-scan');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final called = File('${tmp.path}/chamado');
      final adb = File('${tmp.path}/adb')
        ..writeAsStringSync('#!/bin/sh\n: > "${called.path}"\n');
      Process.runSync('chmod', ['+x', adb.path]);
      // O PATH só tem o `adb` falso e o `git`: onde a pasta temporária não deixa
      // executar, o teste falha, em vez de chegar ao `adb` de verdade.
      Link('${tmp.path}/git').createSync(
        Platform.environment['PATH']!
            .split(':')
            .map((dir) => '$dir/git')
            .firstWhere((path) => File(path).existsSync()),
      );
      for (final (args, calls) in [
        (['--sem-adb'], false),
        (<String>[], true),
      ]) {
        final r = await Process.run(
          Platform.resolvedExecutable,
          ['tool/scan_personal.dart', ...args],
          environment: {'PATH': tmp.path},
        );
        expect(called.existsSync(), calls, reason: '$args ${r.stderr}');
      }
    },
    testOn: 'linux',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
