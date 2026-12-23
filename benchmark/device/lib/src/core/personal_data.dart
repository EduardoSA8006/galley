/// Procura dado pessoal nos arquivos do medidor: serial de aparelho, pasta
/// de usuário e e-mail. As mensagens dizem o tipo, nunca o valor.
library;

import 'dart:convert';
import 'dart:io';

/// Seriais que os testes podem usar.
const List<String> fakeSerials = ['APARELHO-FALSO-1', 'APARELHO-FALSO-2'];

final List<RegExp> _serialPlaces = [
  // Linha de comando do adb; `$variavel` e `<serial>` não casam.
  RegExp(r'''\badb\b[^\n]*?\s-s\s+['"]?([A-Za-z0-9][\w.:-]*)'''),
  // Lista de argumentos em código.
  RegExp(r'''['"]-s['"]\s*,\s*['"]([^'"$<]+)['"]'''),
  // Saída de `adb devices`, crua ou como texto de código (`\t`).
  RegExp(
    r'(?<![\w$.:-])([A-Za-z0-9][\w.:-]*)(?:\t|\\t)(?:device|unauthorized|offline)\b',
  ),
];

final RegExp _home = RegExp(r'(?:/home/|/Users/|[A-Za-z]:\\Users\\)[\w.-]+');

final RegExp _email = RegExp(r'\b[\w.+-]+@[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b');

/// Seriais falsos e emuladores: o nome destes é a porta, não identifica
/// ninguém.
bool _harmless(String serial) =>
    fakeSerials.contains(serial) || serial.startsWith('emulator-');

/// Os tipos de dado pessoal em [text], sem repetir e sem mostrar o valor.
List<String> personalDataIn(String text) => [
  if (_serialPlaces.any(
    (re) => re.allMatches(text).any((m) => !_harmless(m[1]!)),
  ))
    'serial',
  if (_home.hasMatch(text)) 'pasta pessoal',
  if (_email.hasMatch(text)) 'e-mail',
];

/// Arquivos do pacote (pasta atual) que estão ou podem entrar no git: os
/// rastreados e os novos não ignorados.
List<File> packageFiles() {
  final r = Process.runSync('git', [
    'ls-files',
    '-co',
    '--exclude-standard',
  ], stdoutEncoding: utf8);
  if (r.exitCode != 0) throw StateError('git ls-files falhou: ${r.stderr}');
  return [
    for (final path in const LineSplitter().convert(r.stdout as String))
      if (File(path).existsSync()) File(path),
  ];
}

/// O conteúdo de [f] para a busca; bytes inválidos não a interrompem.
String readForScan(File f) =>
    utf8.decode(f.readAsBytesSync(), allowMalformed: true);

/// Seriais em [devicesOutput] (`adb devices`), sem os emuladores.
List<String> connectedSerials(String devicesOutput) => [
  for (final line in const LineSplitter().convert(devicesOutput))
    if (line.split('\t') case [final serial, _]
        when serial.isNotEmpty && !serial.startsWith('emulator-'))
      serial,
];
