/// Gerador dos padrões de hifenização embutidos.
///
/// Uso: `dart run tool/hyphenation/import_patterns.dart <dir>`, onde `<dir>`
/// contém os `hyph-<idioma>.tex` do hyph-utf8 (ver
/// `lib/src/features/layout/data/hyphenation/ORIGEM.md`). Para cada idioma,
/// grava `lib/src/features/layout/data/hyphenation/hyph_<idioma>.dart` com os
/// **bytes UTF-8 do `.tex`, sem modificação**, numa string de um byte por
/// unidade de código (0–255), o SHA-1 desses bytes e os mínimos
/// `left`/`right` de composição tirados dos metadados `hyphenmins` do próprio
/// cabeçalho.
///
/// Por que bytes e não o texto: o AOT guarda em UTF-16 (2 bytes/caractere)
/// toda string com algum caractere acima de U+00FF — bastam as aspas “ ” da
/// licença do alemão para dobrar o custo no APK. Uma string só com unidades
/// 0–255 fica em Latin-1 (1 byte/unidade), e os bytes UTF-8 cabem nela 1:1
/// (base64 custaria 4/3; lista `const` de inteiros, 4 bytes ou mais por
/// elemento). O hifenizador decodifica com `utf8.decode(s.codeUnits)`.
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
      '/// Bytes UTF-8 de `hyph-$lang.tex` (hyph-utf8), um por unidade de\n'
      '/// código (0–255), byte a byte iguais ao original (licença no\n'
      '/// cabeçalho do próprio texto). Texto: `utf8.decode(…codeUnits)`.\n'
      "const String kHyph${name}Utf8 = '''${_latin1Literal(bytes)}''';\n"
      '\n'
      '/// SHA-1 (hex) dos bytes de [kHyph${name}Utf8].\n'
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
  // string em si não muda, só a quebra antes de `'''`.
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

/// Corpo de um literal `'''…'''` (não cru) cujas unidades de código são
/// exatamente [bytes]: ASCII imprimível e `\n` literais; `\\`, `\$` e o
/// `'` que formaria `'''` (ou fecharia o literal) escapados; o resto em
/// `\xHH`. O primeiro byte em branco também vai escapado, para a regra de
/// "primeira linha em branco" do literal multilinha não o descartar.
String _latin1Literal(List<int> bytes) {
  final out = StringBuffer();
  for (var i = 0; i < bytes.length; i++) {
    final b = bytes[i];
    final last = i == bytes.length - 1;
    if (i == 0 && (b == 0x0A || b == 0x20 || b == 0x09)) {
      out.write(_hex(b));
    } else if (b == 0x5C) {
      out.write(r'\\');
    } else if (b == 0x24) {
      out.write(r'\$');
    } else if (b == 0x27 && (last || bytes[i + 1] == 0x27)) {
      out.write(_hex(b));
    } else if (b == 0x0A || (b >= 0x20 && b <= 0x7E)) {
      out.writeCharCode(b);
    } else {
      out.write(_hex(b));
    }
  }
  return out.toString();
}

String _hex(int b) => '\\x${b.toRadixString(16).padLeft(2, '0')}';

String _camel(String snake) =>
    snake.split('_').map((p) => p[0].toUpperCase() + p.substring(1)).join();
