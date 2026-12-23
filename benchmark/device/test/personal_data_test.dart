import 'dart:io';

import 'package:galley_device_meter/src/core/personal_data.dart';
import 'package:test/test.dart';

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
      ('fulana${at}exemplo.com', 'e-mail'),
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
  });

  test('saída estranha do adb é erro, não lista vazia', () {
    expect(() => connectedSerials('error: closed\n'), throwsStateError);
  });

  group('repositório', () {
    late Directory repo;
    setUp(() {
      repo = Directory.systemTemp.createTempSync('medidor-dados');
      gitOutput(repo, ['init', '-q', '-b', 'main']);
    });
    tearDown(() => repo.deleteSync(recursive: true));

    File file(String path) =>
        File('${repo.path}/$path')..createSync(recursive: true);

    void commit(String message) {
      gitOutput(repo, ['add', '-A']);
      gitOutput(repo, [
        '-c',
        'user.name=teste',
        '-c',
        'user.email=teste',
        '-c',
        'commit.gpgsign=false',
        '-c',
        'core.hooksPath=/dev/null',
        'commit',
        '-q',
        '--allow-empty',
        '-m',
        message,
      ]);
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

      Link('${repo.path}/quebrado').createSync('nada');
      expect(() => repositoryFiles(repo), throwsStateError);
    });

    test('dado acrescentado e apagado no commit seguinte é acusado', () {
      commit('base');
      gitOutput(repo, ['tag', 'base']);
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
      gitOutput(repo, ['tag', 'base']);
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

    test('falha do git é erro, nunca "limpo"', () {
      commit('base');
      expect(() => commits('nada..HEAD'), throwsStateError);
      final outside = Directory('${repo.path}/.git');
      expect(() => repositoryFiles(outside), throwsStateError);
    });
  });
}
