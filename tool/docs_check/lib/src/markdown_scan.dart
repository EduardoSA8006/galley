// Leitura do Markdown dos guias: títulos, blocos cercados, marcadores de
// trecho e links. Só `dart:` (D4): os testes da raiz importam este arquivo
// por caminho relativo. CRLF conta como LF em tudo (clone no Windows com
// `core.autocrlf`).

/// Título ATX (`#`…`######`): nível e texto, sem os `#` de fechamento.
typedef Heading = ({int level, String text});

/// Bloco ```` ```dart ```` precedido por `<!-- snippet: arquivo#região -->`.
typedef SnippetRef = ({String file, String region, String code});

/// Bloco cercado: linhas de abertura e de fechamento (índices em
/// [markdownLines]; `close == lines.length` se o bloco não fecha), recuo da
/// cerca, linguagem (primeira palavra da info), código com `\n` final e o
/// marcador `arquivo#região` que o precede, se houver.
typedef FencedBlock = ({
  int open,
  int close,
  int indent,
  String lang,
  String code,
  ({String file, String region})? marker,
});

final RegExp _fenceOpen = RegExp(r'^( {0,3})(`{3,}|~{3,})(.*)$');
final RegExp _heading = RegExp(r'^ {0,3}(#{1,6})(?:[ \t]+(.*))?$');
final RegExp _headingClose = RegExp(r'(?:^|[ \t]+)#+[ \t]*$');
final RegExp _snippetMarker = RegExp(
  r'^ {0,3}<!--\s*snippet:\s*([^\s#]+)#(\S+?)\s*-->\s*$',
);
final RegExp _codeSpan = RegExp(r'(`+)[\s\S]*?\1');
final RegExp _htmlComment = RegExp(r'<!--[\s\S]*?-->');
final RegExp _inlineLink = RegExp(
  r'!?\[(?:[^\[\]]|\[[^\]]*\])*\]\(\s*(<[^>\n]*>|[^\s)]+)'
  r'''(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*\)''',
);
final RegExp _referenceDefinition = RegExp(
  r'^ {0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)',
);
final RegExp _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]*:');

/// Linhas de [md] sem BOM e com CRLF tratado como LF.
List<String> markdownLines(String md) {
  final text = md.startsWith('﻿') ? md.substring(1) : md;
  return text.replaceAll('\r\n', '\n').split('\n');
}

/// Blocos cercados (```` ``` ```` ou `~~~`) de [md], na ordem.
List<FencedBlock> fencedBlocksOf(String md) {
  final lines = markdownLines(md);
  final blocks = <FencedBlock>[];
  ({String file, String region})? pending;
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final open = _fenceOpen.firstMatch(line);
    if (open != null && !(open[2]!.startsWith('`') && open[3]!.contains('`'))) {
      final indent = open[1]!.length;
      final fence = open[2]!;
      final closing = RegExp(
        '^ {0,3}${RegExp.escape(fence[0])}{${fence.length},}[ \t]*\$',
      );
      var close = i + 1;
      while (close < lines.length && !closing.hasMatch(lines[close])) {
        close++;
      }
      final body = [
        for (final l in lines.sublist(i + 1, close)) _stripIndent(l, indent),
      ];
      final lang = open[3]!.trim().split(RegExp(r'\s+')).first;
      blocks.add((
        open: i,
        close: close,
        indent: indent,
        lang: lang,
        code: body.isEmpty ? '' : '${body.join('\n')}\n',
        marker: lang == 'dart' ? pending : null,
      ));
      pending = null;
      i = close + 1;
      continue;
    }
    final marker = _snippetMarker.firstMatch(line);
    if (marker != null) {
      pending = (file: marker[1]!, region: marker[2]!);
    } else if (line.trim().isNotEmpty) {
      pending = null;
    }
    i++;
  }
  return blocks;
}

/// Títulos ATX de [md] fora de blocos cercados, na ordem.
List<Heading> headingsOf(String md) {
  final headings = <Heading>[];
  for (final line in _linesOutsideFences(md)) {
    final match = _heading.firstMatch(line);
    if (match == null) continue;
    final text = (match[2] ?? '').replaceFirst(_headingClose, '').trim();
    headings.add((level: match[1]!.length, text: text));
  }
  return headings;
}

/// Cada `<!-- snippet: arquivo#região -->` seguido (linhas em branco no
/// meio são aceitas) de um bloco ```` ```dart ````, na ordem.
List<SnippetRef> snippetRefsOf(String md) => [
  for (final block in fencedBlocksOf(md))
    if (block.marker case final marker?)
      (file: marker.file, region: marker.region, code: block.code),
];

/// Código dos blocos ```` ```dart ```` sem marcador de trecho antes.
List<String> dartBlocksWithoutMarker(String md) => [
  for (final block in fencedBlocksOf(md))
    if (block.lang == 'dart' && block.marker == null) block.code,
];

/// Marcadores `arquivo#região` que não são seguidos por um bloco
/// ```` ```dart ````.
List<String> snippetMarkersWithoutBlock(String md) {
  final used = {
    for (final block in fencedBlocksOf(md))
      if (block.marker != null) block.open,
  };
  final orphans = <String>[];
  final lines = markdownLines(md);
  final outside = _outsideFenceMask(md);
  for (var i = 0; i < lines.length; i++) {
    if (!outside[i]) continue;
    final marker = _snippetMarker.firstMatch(lines[i]);
    if (marker == null) continue;
    // O marcador vale para o primeiro bloco depois dele, pulando linhas em
    // branco; se esse bloco não está em `used`, o marcador ficou sozinho.
    var next = i + 1;
    while (next < lines.length && lines[next].trim().isEmpty) {
      next++;
    }
    if (!used.contains(next)) orphans.add('${marker[1]}#${marker[2]}');
  }
  return orphans;
}

/// Destinos de link e imagem relativos de [md] (sem esquema, sem `//`, não
/// só `#…`), já sem o `#fragmento`, fora de blocos cercados, de código
/// inline e de comentários HTML.
List<String> relativeLinksOf(String md) {
  final links = <String>[];
  final text = _linesOutsideFences(md).join('\n').replaceAll(_htmlComment, '');
  for (final rawLine in text.split('\n')) {
    final line = rawLine.replaceAll(_codeSpan, '');
    final definition = _referenceDefinition.firstMatch(line);
    final destinations = definition != null
        ? [definition[1]!]
        : [for (final m in _inlineLink.allMatches(line)) m[1]!];
    for (var destination in destinations) {
      if (destination.startsWith('<') && destination.endsWith('>')) {
        destination = destination.substring(1, destination.length - 1);
      }
      destination = destination.trim();
      if (destination.isEmpty ||
          destination.startsWith('#') ||
          destination.startsWith('//') ||
          _scheme.hasMatch(destination)) {
        continue;
      }
      final hash = destination.indexOf('#');
      links.add(hash < 0 ? destination : destination.substring(0, hash));
    }
  }
  return links;
}

/// Primeira linha de [md] (sem BOM e sem `\r`), ou `null` se vazio.
String? firstLine(String md) {
  final lines = markdownLines(md);
  if (lines.length == 1 && lines.single.isEmpty) return null;
  return lines.first;
}

/// Tira até [indent] espaços do começo de [line] (conteúdo de cerca
/// recuada, como no CommonMark).
String _stripIndent(String line, int indent) {
  var i = 0;
  while (i < indent && i < line.length && line[i] == ' ') {
    i++;
  }
  return line.substring(i);
}

/// `true` para cada linha de [md] que está fora de blocos cercados (as
/// cercas contam como dentro).
List<bool> _outsideFenceMask(String md) {
  final mask = List<bool>.filled(markdownLines(md).length, true);
  for (final block in fencedBlocksOf(md)) {
    for (var i = block.open; i <= block.close && i < mask.length; i++) {
      mask[i] = false;
    }
  }
  return mask;
}

/// Linhas de [md] fora de blocos cercados.
List<String> _linesOutsideFences(String md) {
  final lines = markdownLines(md);
  final mask = _outsideFenceMask(md);
  return [
    for (var i = 0; i < lines.length; i++)
      if (mask[i]) lines[i],
  ];
}
