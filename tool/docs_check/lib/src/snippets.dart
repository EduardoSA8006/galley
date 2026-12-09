// Trechos de código dos guias: regiões de `doc/snippets/*.dart` e os blocos
// ```dart que as repetem. Só `dart:` (D4).
import 'dart:io';

import 'markdown_scan.dart';

final RegExp _regionStart = RegExp(r'^\s*//\s*#docregion\s+(\S+)\s*$');
final RegExp _regionEnd = RegExp(r'^\s*//\s*#enddocregion\s+(\S+)\s*$');
final RegExp _snippetFile = RegExp(
  r'^[A-Za-z0-9_\-]+(?:/[A-Za-z0-9_\-]+)*\.dart$',
);

/// Regiões de [dartSource] (`// #docregion nome` … `// #enddocregion nome`):
/// o conteúdo sai sem a indentação comum, com `\n` final (vazio se a região
/// não tem linhas), sem as linhas de marcação de outras regiões e com CRLF
/// tratado como LF.
///
/// Lança [FormatException] se uma região abre duas vezes, fecha sem abrir
/// ou não fecha.
Map<String, String> regionsOf(String dartSource) {
  final regions = <String, String>{};
  final open = <String, List<String>>{};
  for (final line in markdownLines(dartSource)) {
    final start = _regionStart.firstMatch(line);
    final end = _regionEnd.firstMatch(line);
    if (start != null) {
      final name = start[1]!;
      if (regions.containsKey(name) || open.containsKey(name)) {
        throw FormatException('região "$name" duplicada');
      }
      open[name] = [];
    } else if (end != null) {
      final name = end[1]!;
      final lines = open.remove(name);
      if (lines == null) {
        throw FormatException('#enddocregion $name sem #docregion $name');
      }
      regions[name] = _dedent(lines);
    } else {
      for (final lines in open.values) {
        lines.add(line);
      }
    }
  }
  if (open.isNotEmpty) {
    throw FormatException('região sem #enddocregion: ${open.keys.join(', ')}');
  }
  return regions;
}

/// Confere os trechos de cada arquivo de [markdown] contra as regiões dos
/// arquivos de [snippetsDir]. Lista vazia: ok; são problemas a região (ou o
/// arquivo) ausente, o bloco diferente da região, o bloco ```` ```dart ````
/// sem marcador e o marcador sem bloco.
List<String> checkSnippets(Directory snippetsDir, List<File> markdown) {
  final problems = <String>[];
  final sources = _RegionCache(snippetsDir);
  for (final file in markdown) {
    final md = file.readAsStringSync();
    final label = file.path.replaceAll(r'\', '/');
    for (final ref in snippetRefsOf(md)) {
      final name = '${ref.file}#${ref.region}';
      final regions = sources.load(ref.file);
      switch (regions) {
        case final String error:
          problems.add('$label: trecho $name: $error');
        case final Map<String, String> map when !map.containsKey(ref.region):
          problems.add('$label: trecho $name: região ausente em ${ref.file}');
        case final Map<String, String> map when map[ref.region] != ref.code:
          problems.add(
            '$label: trecho $name difere da região '
            '(rode `dart run tool/docs/sync_snippets.dart`)',
          );
        default:
          break;
      }
    }
    for (final _ in dartBlocksWithoutMarker(md)) {
      problems.add(
        '$label: bloco ```dart sem <!-- snippet: arquivo#região --> antes',
      );
    }
    for (final name in snippetMarkersWithoutBlock(md)) {
      problems.add('$label: marcador de trecho $name sem bloco ```dart depois');
    }
  }
  return problems;
}

/// Reescreve em [md] cada bloco ```` ```dart ```` marcado com o conteúdo da
/// região de [snippetsDir]. Blocos com região ausente ou sem fechamento
/// ficam como estão (`checkSnippets` os aponta). Mantém CRLF e BOM.
String syncSnippets(String md, Directory snippetsDir) {
  final sources = _RegionCache(snippetsDir);
  final lines = markdownLines(md);
  final blocks = fencedBlocksOf(md).reversed;
  for (final block in blocks) {
    final marker = block.marker;
    if (marker == null || block.close >= lines.length) continue;
    final regions = sources.load(marker.file);
    if (regions is! Map<String, String>) continue;
    final code = regions[marker.region];
    if (code == null || code == block.code) continue;
    final pad = ' ' * block.indent;
    // A região termina em `\n`: o último pedaço do split é vazio.
    final body = code.split('\n')..removeLast();
    lines.replaceRange(block.open + 1, block.close, [
      for (final line in body) line.isEmpty ? line : '$pad$line',
    ]);
  }
  final bom = md.startsWith('﻿') ? '﻿' : '';
  return bom + lines.join(md.contains('\r\n') ? '\r\n' : '\n');
}

/// Tira a indentação comum das linhas não vazias; linhas só com espaço
/// viram vazias.
String _dedent(List<String> lines) {
  if (lines.isEmpty) return '';
  var common = -1;
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final indent = line.length - line.trimLeft().length;
    if (common < 0 || indent < common) common = indent;
  }
  return '${[for (final line in lines) line.trim().isEmpty ? '' : line.substring(common)].join('\n')}\n';
}

/// Regiões lidas de cada arquivo de trechos (uma leitura por arquivo), ou o
/// motivo de não poder lê-las.
class _RegionCache {
  _RegionCache(this.dir);

  final Directory dir;
  final Map<String, Object> _cache = {};

  /// `Map<String, String>` com as regiões, ou `String` com o problema.
  Object load(String name) => _cache.putIfAbsent(name, () {
    if (!_snippetFile.hasMatch(name)) {
      return 'caminho de trecho inválido (esperado `nome.dart` em doc/snippets/)';
    }
    final file = File('${dir.path}/$name');
    if (!file.existsSync()) return 'arquivo $name ausente em ${dir.path}';
    try {
      return regionsOf(file.readAsStringSync());
    } on FormatException catch (e) {
      return '$name: ${e.message}';
    }
  });
}
