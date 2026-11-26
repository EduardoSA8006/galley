/// Gerador dos padrões de hifenização embutidos.
///
/// Uso: `dart run tool/hyphenation/import_patterns.dart <dir>`, onde `<dir>`
/// contém os `hyph-<idioma>.tex` do hyph-utf8 (ver
/// `lib/src/features/layout/data/hyphenation/ORIGEM.md`). Para cada idioma,
/// grava `lib/src/features/layout/data/hyphenation/hyph_<idioma>.dart` com o
/// arquivo `.tex` **verbatim** numa string crua, o SHA-1 dele e os mínimos
/// `left`/`right` de composição tirados dos metadados `hyphenmins` do próprio
/// cabeçalho. Recusa arquivo que não caiba numa string crua `r'''…'''`.
///
/// Fica fora do pacote publicado (`.pubignore`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:galley/src/features/container/data/crypto/sha1.dart';

/// Idiomas importados: chave do padrão → nome do arquivo Dart.
const Map<String, String> _languages = {
  'pt': 'pt',
  'en-us': 'en_us',
  'es': 'es',
  'fr': 'fr',
  'de-1996': 'de_1996',
};

const String _outDir = 'lib/src/features/layout/data/hyphenation';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('uso: dart run tool/hyphenation/import_patterns.dart <dir>');
    exitCode = 64;
    return;
  }
  final outputs = <File>[];
  for (final MapEntry(key: lang, value: fileName) in _languages.entries) {
    final file = File('${args[0]}/hyph-$lang.tex');
    final bytes = file.readAsBytesSync();
    final source = utf8.decode(bytes);
    if (source.contains("'''") || source.endsWith("'")) {
      stderr.writeln(
        "${file.path}: contém ''' ou termina em '; não cabe em r'''…'''",
      );
      exitCode = 65;
      return;
    }
    if (source.contains('\r')) {
      stderr.writeln('${file.path}: tem CR; a string crua não o preservaria');
      exitCode = 65;
      return;
    }
    final (left, right) = _hyphenMins(source, file.path);
    final digest = sha1(bytes)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final name = _camel(fileName);
    final out = File('$_outDir/hyph_$fileName.dart');
    out.writeAsStringSync(
      '// GERADO por tool/hyphenation/import_patterns.dart — não editar.\n'
      '// Origem, commit e licença: ORIGEM.md (mesmo diretório).\n'
      '\n'
      '/// Padrões de hifenização `hyph-$lang.tex` do hyph-utf8, byte a byte\n'
      '/// iguais ao original (licença no cabeçalho do próprio texto).\n'
      "const String kHyph${name}Source = r'''$source''';\n"
      '\n'
      '/// SHA-1 (hex) dos bytes UTF-8 de [kHyph${name}Source].\n'
      "const String kHyph${name}Sha1 = '$digest';\n"
      '\n'
      '/// Mínimo de letras antes do primeiro hífen (`hyphenmins`).\n'
      'const int kHyph${name}LeftMin = $left;\n'
      '\n'
      '/// Mínimo de letras depois do último hífen (`hyphenmins`).\n'
      'const int kHyph${name}RightMin = $right;\n',
    );
    outputs.add(out);
    stdout.writeln('${out.path}: sha1 $digest, left $left, right $right');
  }
  // Formata como o CI exige (`dart format --set-exit-if-changed`): a
  // string em si não muda, só a quebra antes de `r'''`.
  final format = Process.runSync('dart', [
    'format',
    for (final out in outputs) out.path,
  ]);
  if (format.exitCode != 0) {
    stderr.write(format.stderr);
    exitCode = 70;
    return;
  }
  var total = 0;
  for (final out in outputs) {
    final size = out.lengthSync();
    total += size;
    stdout.writeln('${out.path}: $size bytes');
  }
  stdout.writeln('total: $total bytes');
}

/// Mínimos de composição (`hyphenmins: typesetting: left/right`) do
/// cabeçalho YAML-em-comentário do hyph-utf8.
(int, int) _hyphenMins(String source, String path) {
  final lines = source.split('\n');
  var inMins = false;
  var inTypesetting = false;
  int? left;
  int? right;
  for (final raw in lines) {
    if (!raw.startsWith('%')) continue;
    final line = raw.substring(1);
    final trimmed = line.trim();
    final indent = line.length - line.trimLeft().length;
    if (trimmed == 'hyphenmins:') {
      inMins = true;
      continue;
    }
    if (!inMins) continue;
    if (trimmed.isEmpty) continue;
    if (indent <= 1) break; // próxima chave de topo
    if (trimmed == 'typesetting:') {
      inTypesetting = true;
      continue;
    }
    if (trimmed.endsWith(':')) {
      inTypesetting = false;
      continue;
    }
    if (!inTypesetting) continue;
    final m = RegExp(r'^(left|right):\s*(\d+)$').firstMatch(trimmed);
    if (m == null) continue;
    final value = int.parse(m.group(2)!);
    if (m.group(1) == 'left') {
      left = value;
    } else {
      right = value;
    }
  }
  if (left == null || right == null) {
    throw StateError('$path: hyphenmins/typesetting ausente');
  }
  return (left, right);
}

String _camel(String snake) =>
    snake.split('_').map((p) => p[0].toUpperCase() + p.substring(1)).join();
