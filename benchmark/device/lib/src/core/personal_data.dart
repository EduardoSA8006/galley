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

/// Roda o git em [dir]; qualquer falha lança, para a busca nunca sair "limpa"
/// por engano.
String gitOutput(Directory dir, List<String> args) {
  final r = Process.runSync(
    'git',
    args,
    workingDirectory: dir.path,
    stdoutEncoding: const Utf8Codec(allowMalformed: true),
    stderrEncoding: const Utf8Codec(allowMalformed: true),
  );
  if (r.exitCode != 0) {
    throw StateError('git ${args.first} saiu com ${r.exitCode}: ${r.stderr}');
  }
  return r.stdout as String;
}

/// Arquivos abaixo de [dir] que estão ou podem entrar no git: os rastreados e
/// os novos não ignorados, com o caminho a partir de [dir]. Só um arquivo
/// que o git diz ter sido apagado pode faltar.
List<String> repositoryFiles(Directory dir) {
  List<String> list(List<String> options) => [
    // Com `-z` os nomes vêm crus; sem ele, acento sai escapado.
    for (final path in gitOutput(dir, [
      'ls-files',
      '-z',
      ...options,
    ]).split('\x00'))
      if (path.isNotEmpty) path,
  ];
  final deleted = list(['-d']).toSet();
  final out = <String>[];
  for (final path in list(['-co', '--exclude-standard'])) {
    if (File('${dir.path}/$path').existsSync()) {
      out.add(path);
    } else if (!deleted.contains(path)) {
      throw StateError('o git lista um arquivo que não dá para ler: $path');
    }
  }
  return out;
}

/// O que há de pessoal nos arquivos de [dir] (nome e conteúdo), como
/// `caminho: tipo`. Procura também os [serials], e com [patterns] falso só
/// eles.
List<String> scanFiles(
  Directory dir, {
  List<String> serials = const [],
  bool patterns = true,
}) => [
  for (final path in repositoryFiles(dir))
    for (final what in _found(
      '$path\n${readForScan(File('${dir.path}/$path'))}',
      serials,
      patterns: patterns,
    ))
      '$path: $what',
];

/// O que há de pessoal em cada commit de [range] no repositório [root]: na
/// mensagem e nas linhas acrescentadas, mesmo que um commit seguinte as
/// apague. Os padrões valem na mensagem e nos arquivos de [patternPaths]; os
/// [serials], em tudo.
List<String> scanCommits(
  Directory root, {
  required String range,
  required List<String> patternPaths,
  List<String> serials = const [],
}) {
  final out = <String>[];
  for (final commit in const LineSplitter().convert(
    gitOutput(root, ['rev-list', range]),
  )) {
    final where = 'commit ${commit.substring(0, 12)}';
    final message = gitOutput(root, [
      'show',
      '--no-patch',
      '--format=%B',
      commit,
    ]);
    for (final what in _found(message, serials)) {
      out.add('$where, mensagem: $what');
    }
    final patch = gitOutput(root, [
      '-c',
      'core.quotePath=false',
      'show',
      '--format=',
      '--diff-merges=first-parent',
      '--unified=0',
      '--text',
      '--no-renames',
      '--no-color',
      '--no-ext-diff',
      '--no-textconv',
      '--src-prefix=a/',
      '--dst-prefix=b/',
      commit,
    ]);
    for (final MapEntry(key: path, value: added) in _addedLines(
      patch,
    ).entries) {
      for (final what in _found(
        '$path\n$added',
        serials,
        patterns: patternPaths.any(path.startsWith),
      )) {
        out.add('$where, $path: $what');
      }
    }
  }
  return out;
}

List<String> _found(
  String text,
  List<String> serials, {
  bool patterns = true,
}) => [
  if (patterns) ...personalDataIn(text),
  if (serials.any(text.contains)) 'serial de aparelho ligado',
];

/// Linhas acrescentadas por arquivo em [patch] (sem contexto).
Map<String, String> _addedLines(String patch) {
  final out = <String, StringBuffer>{};
  String? path;
  var inHunk = false;
  for (final line in patch.split('\n')) {
    if (line.startsWith('diff --git ')) {
      path = null;
      inHunk = false;
    } else if (line.startsWith('@@ ')) {
      if (path == null) throw StateError('patch do git fora do esperado');
      inHunk = true;
    } else if (inHunk) {
      if (line.startsWith('+')) {
        out[path!]!.writeln(line.substring(1));
      } else if (line.isNotEmpty && !line.startsWith(RegExp(r'[-\\]'))) {
        throw StateError('patch do git fora do esperado');
      }
    } else if (line.startsWith('+++ ')) {
      // Nome com caractere de controle vem entre aspas; com espaço, seguido
      // de tabulação.
      path = line
          .substring(4)
          .replaceFirst(RegExp(r'^"?b/'), '')
          .replaceFirst(RegExp(r'\t$'), '');
      out[path] = StringBuffer();
    }
  }
  return {for (final e in out.entries) e.key: '${e.value}'};
}

/// O conteúdo de [f] para a busca; bytes inválidos não a interrompem.
String readForScan(File f) =>
    utf8.decode(f.readAsBytesSync(), allowMalformed: true);

/// Seriais em [devicesOutput] (`adb devices`), sem os emuladores. Lança se a
/// saída não é uma lista de aparelhos.
List<String> connectedSerials(String devicesOutput) {
  final lines = const LineSplitter().convert(devicesOutput);
  final header = lines.indexOf('List of devices attached');
  if (header < 0) throw StateError('saída inesperada do adb devices');
  return [
    for (final line in lines.skip(header + 1))
      if (line.split('\t') case [final serial, _]
          when serial.isNotEmpty && !serial.startsWith('emulator-'))
        serial,
  ];
}
