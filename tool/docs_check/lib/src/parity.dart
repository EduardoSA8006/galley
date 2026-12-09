// Paridade das árvores `doc/en/` × `doc/pt-BR/`. Só `dart:` (D4).
import 'dart:io';

import 'files.dart';
import 'markdown_scan.dart';

final RegExp _switchLink = RegExp(r'^\[[^\]]+\]\(([^)\s]+)\)\s*$');

/// Confere a paridade entre `en/` e `pt-BR/` dentro de [docRoot] (a pasta
/// `doc/`). Lista vazia: ok; cada item é um problema legível, que começa pelo
/// arquivo (`<língua>/<arquivo>`).
///
/// Lista as pastas por conta própria, sem `docsMarkdownFiles`: o manifesto e
/// a paridade valem só para os guias, mesmo que outros `.md` entrem na
/// conferência de trechos.
List<String> checkParity(Directory docRoot) {
  final problems = <String>[];
  final trees = {
    for (final lang in docLanguages)
      lang: markdownPathsIn(Directory('${docRoot.path}/$lang')).toSet(),
  };
  final (en, pt) = (trees['en']!, trees['pt-BR']!);
  for (final lang in docLanguages) {
    if (!Directory('${docRoot.path}/$lang').existsSync()) {
      problems.add('$lang/: pasta ausente em ${docRoot.path}');
    }
  }

  // Arquivo sem par: um problema só; as outras regras valem para os pares.
  for (final path in en.difference(pt)) {
    problems.add('en/$path: sem par em pt-BR/ (falta pt-BR/$path)');
  }
  for (final path in pt.difference(en)) {
    problems.add('pt-BR/$path: sem par em en/ (falta en/$path)');
  }
  final paired = (en.intersection(pt).toList()..sort());

  for (final path in paired) {
    final text = {
      for (final lang in docLanguages)
        lang: File('${docRoot.path}/$lang/$path').readAsStringSync(),
    };

    final levels = {
      for (final lang in docLanguages)
        lang: [for (final h in headingsOf(text[lang]!)) '#' * h.level],
    };
    if (!_sameList(levels['en']!, levels['pt-BR']!)) {
      problems.add(
        'en/$path × pt-BR/$path: estrutura de títulos diferente '
        '(en: ${_describe(levels['en']!)}; pt-BR: ${_describe(levels['pt-BR']!)})',
      );
    }

    final snippets = {
      for (final lang in docLanguages)
        lang: [
          for (final ref in snippetRefsOf(text[lang]!))
            '${ref.file}#${ref.region}',
        ],
    };
    if (!_sameList(snippets['en']!, snippets['pt-BR']!)) {
      problems.add(
        'en/$path × pt-BR/$path: sequência de trechos diferente '
        '(en: ${_describe(snippets['en']!)}; '
        'pt-BR: ${_describe(snippets['pt-BR']!)})',
      );
    }

    for (final lang in docLanguages) {
      final other = lang == 'en' ? 'pt-BR' : 'en';
      final depth = path.split('/').length - 1;
      final expected = '${'../' * (depth + 1)}$other/$path';
      final first = firstLine(text[lang]!) ?? '';
      if (_switchLink.firstMatch(first)?[1] != expected) {
        problems.add(
          '$lang/$path: a primeira linha deve ser o link de troca de língua '
          '[…]($expected)',
        );
      }

      final dir = File('${docRoot.path}/$lang/$path').parent.path;
      for (final link in relativeLinksOf(text[lang]!)) {
        final target = '$dir/${_decode(link)}';
        if (FileSystemEntity.typeSync(target) ==
            FileSystemEntityType.notFound) {
          problems.add('$lang/$path: link relativo quebrado: $link');
        }
      }
    }
  }

  for (final lang in docLanguages) {
    final tree = trees[lang]!;
    if (!tree.contains('README.md')) {
      if (tree.isNotEmpty) problems.add('$lang/README.md: índice ausente');
      continue;
    }
    if (!paired.contains('README.md')) continue;
    final index = File('${docRoot.path}/$lang/README.md').readAsStringSync();
    final linked = {
      for (final link in relativeLinksOf(index))
        if (_normalize(_decode(link)) case final path?) path,
    };
    for (final path in paired) {
      if (path != 'README.md' && !linked.contains(path)) {
        problems.add('$lang/README.md: o índice não liga $path');
      }
    }
  }
  return problems;
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _describe(List<String> items) =>
    items.isEmpty ? 'nenhum' : '${items.length}: ${items.join(' ')}';

/// Tira o `%xx` do destino; se não decodifica, fica como está.
String _decode(String link) {
  try {
    return Uri.decodeFull(link);
  } on ArgumentError {
    return link;
  }
}

/// Caminho de [link] relativo à pasta da língua (o índice fica na raiz
/// dela), ou `null` se sai da pasta.
String? _normalize(String link) {
  final parts = <String>[];
  for (final part in link.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return parts.join('/');
}
