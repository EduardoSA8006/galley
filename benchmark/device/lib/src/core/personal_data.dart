/// Procura dado pessoal nos arquivos do medidor: serial de aparelho, pasta
/// de usuário e e-mail. As mensagens dizem o tipo, nunca o valor.
library;

import 'dart:convert';
import 'dart:io';

import 'package:galley_device_meter/src/core/git_environment.dart';

/// Seriais que os testes podem usar.
const List<String> fakeSerials = ['APARELHO-FALSO-1', 'APARELHO-FALSO-2'];

const String _start = r'(?<![\w$.:-])';
const String _value = r'([A-Za-z0-9][\w.:-]*)';

// `$variavel` e `<serial>` não casam com nenhum.
final List<RegExp> _serialPlaces = [
  // Linha de comando do adb.
  RegExp(
    r'''\badb\b[^\n]*?\s-s\s+['"]?'''
    '$_value',
  ),
  // Lista de argumentos em código.
  RegExp(r'''['"]-s['"]\s*,\s*['"]([^'"$<]+)['"]'''),
  // Saída de `adb devices`, crua ou como texto de código (`\t`), e com `-l`.
  RegExp(
    '$_start$_value'
    r'(?:\t|\\t)(?:device|unauthorized|offline)\b',
  ),
  RegExp(
    '$_start$_value'
    r'[ \t]+(?:device|unauthorized|offline)[ \t]+(?:usb|product|transport_id):',
  ),
  RegExp(
    r'''ANDROID_SERIAL\s*=\s*['"]?'''
    '$_value',
  ),
  // `getprop`, como lista ou como atribuição.
  RegExp(
    r'''ro\.(?:boot\.)?serialno['"\]]*\s*[:=]?\s*['"\[]*'''
    '$_value',
  ),
  RegExp(r'''["']serial["']\s*:\s*["']([^"'$<]+)["']'''),
];

final RegExp _home = RegExp(
  r'(?:/home/|/Users/|[A-Za-z]:\\{1,2}Users\\{1,2})[\p{L}\d_.-]+',
  unicode: true,
);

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

/// Roda o git em [dir] e devolve os bytes. Qualquer falha lança, para a busca
/// nunca sair "limpa" por engano, e sem a mensagem do git, que pode citar um
/// nome de arquivo.
List<int> _git(Directory dir, List<String> args) {
  final r = Process.runSync(
    'git',
    args,
    workingDirectory: dir.path,
    environment: gitEnvironment,
    stdoutEncoding: null,
  );
  if (r.exitCode != 0) {
    throw StateError('git ${args.first} saiu com ${r.exitCode}');
  }
  return r.stdout as List<int>;
}

/// Como [_git], em texto.
String gitOutput(Directory dir, List<String> args) => _text(_git(dir, args));

String _text(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

/// Os tipos achados num arquivo, já como `caminho: tipo`. O trecho do caminho
/// que tem o dado sai como `***`.
List<String> _report(
  String path,
  List<int> bytes, {
  required List<String> serials,
  required bool patterns,
}) {
  final content = _text(bytes);
  // Sem os NUL, o texto em UTF-16 também é buscado.
  final found = {
    ..._found(path, serials, patterns: patterns),
    ..._found(content, serials, patterns: patterns),
    ..._found(content.replaceAll('\x00', ''), serials, patterns: patterns),
  };
  return [for (final what in found) '${maskedPath(path, serials)}: $what'];
}

/// [path] com `***` no lugar de cada trecho que tem dado pessoal.
String maskedPath(String path, List<String> serials) {
  final masked = [
    for (final part in path.split('/'))
      _found(part, serials).isEmpty ? part : '***',
  ].join('/');
  return _found(masked, serials).isEmpty ? masked : '***';
}

List<String> _found(
  String text,
  List<String> serials, {
  bool patterns = true,
}) => [
  if (patterns) ...personalDataIn(text),
  if (serials.any(text.contains)) 'serial de aparelho ligado',
];

/// Arquivos abaixo de [dir] que estão ou podem entrar no git: os rastreados e
/// os novos não ignorados, com o caminho a partir de [dir]. Só um arquivo
/// que o git diz ter sido apagado pode faltar.
List<String> repositoryFiles(Directory dir, {List<String> serials = const []}) {
  // Com `-z` os nomes vêm crus; sem ele, acento sai escapado.
  List<String> list(List<String> options) => [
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
    final type = FileSystemEntity.typeSync(
      '${dir.path}/$path',
      followLinks: false,
    );
    if (type == FileSystemEntityType.file ||
        type == FileSystemEntityType.link) {
      out.add(path);
    } else if (!deleted.contains(path)) {
      throw StateError(
        'o git lista algo que não dá para ler: ${maskedPath(path, serials)}',
      );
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
  for (final path in repositoryFiles(dir, serials: serials))
    ..._report(
      path,
      _bytesOf('${dir.path}/$path'),
      serials: serials,
      patterns: patterns,
    ),
];

/// Os bytes que o git guarda para [path]: os de um link são o destino dele.
List<int> _bytesOf(String path) => FileSystemEntity.isLinkSync(path)
    ? utf8.encode(Link(path).targetSync())
    : File(path).readAsBytesSync();

/// O que há de pessoal em cada commit de [range] no repositório [root]: na
/// mensagem e em cada arquivo criado ou mudado, mesmo que um commit seguinte
/// o limpe. Os padrões valem na mensagem e nos arquivos de [patternPaths]; os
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
    out.addAll([
      for (final what in _found(message, serials)) '$where, mensagem: $what',
    ]);
    // Pares `:modo modo sha sha estado`, `caminho`.
    final changes = gitOutput(root, [
      'diff-tree',
      '-r',
      '-z',
      '--root',
      '--no-commit-id',
      '--no-renames',
      '--diff-filter=d',
      '--diff-merges=first-parent',
      commit,
    ]).split('\x00');
    for (var i = 0; i + 1 < changes.length; i += 2) {
      final fields = changes[i].split(' ');
      if (fields.length != 5 || !fields[0].startsWith(':')) {
        throw StateError('saída inesperada do git diff-tree');
      }
      final path = changes[i + 1];
      final patterns = patternPaths.any(path.startsWith);
      // Submódulo (160000) não tem arquivo aqui.
      if (fields[1] == '160000' || !patterns && serials.isEmpty) continue;
      out.addAll([
        for (final found in _report(
          path,
          _git(root, ['cat-file', 'blob', fields[3]]),
          serials: serials,
          patterns: patterns,
        ))
          '$where, $found',
      ]);
    }
  }
  return out;
}

/// Seriais em [devicesOutput] (`adb devices`), sem os emuladores; o de um
/// aparelho sem fio sai também sem o que o adb põe em volta. Lança se a saída
/// não é uma lista de aparelhos.
List<String> connectedSerials(String devicesOutput) {
  final lines = const LineSplitter().convert(devicesOutput);
  final header = lines.indexOf('List of devices attached');
  if (header < 0) throw StateError('saída inesperada do adb devices');
  return [
    for (final line in lines.skip(header + 1))
      if (line.split('\t') case [final serial, _]
          when serial.isNotEmpty && !serial.startsWith('emulator-')) ...[
        serial,
        ?RegExp(r'^adb-(.+)-[^-]+\._adb').firstMatch(serial)?[1],
      ],
  ];
}
