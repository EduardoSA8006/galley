import 'package:galley_device_meter/src/core/personal_data.dart';
import 'package:test/test.dart';

void main() {
  test('nenhum arquivo do pacote tem dado pessoal', () {
    final files = packageFiles();
    expect(
      files.map((f) => f.path.replaceAll(r'\', '/')),
      contains('lib/src/core/personal_data.dart'),
    );
    expect([
      for (final f in files)
        for (final what in personalDataIn(readForScan(f))) '${f.path}: $what',
    ], isEmpty);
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
}
