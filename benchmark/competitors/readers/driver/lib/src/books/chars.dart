// ignore_for_file: implementation_imports

// Igualdade de texto por tela (§7.4): quantos caracteres cada leitor mostra
// na primeira página de texto. Roda em `dart run`, sem Flutter: usa as APIs
// internas do Galley que não importam Flutter (as mesmas do
// `benchmark/lib/src/competitors/document_adapter.dart`).

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';

/// Maior trecho que cabe numa tela, em caracteres sem espaço: limita a busca
/// do fim depois do começo (um fim repetido dentro dela é ambíguo).
const int maxScreenChars = 5000;

/// Caracteres que não contam: espaço em branco, hífen suave (U+00AD) e os de
/// largura zero (U+200B–U+200D, U+2060, U+FEFF).
final RegExp _ignored = RegExp(r'[\s­​-‍⁠﻿]');

String _compact(String s) => s.replaceAll(_ignored, '');

/// Conta os caracteres que não são espaço em branco (pontuação inclusa) do
/// começo de [firstWords] ao fim de [lastWords] em [chapterText].
///
/// Hífens suaves e caracteres de largura zero não contam (nem no texto nem
/// nos trechos, então a palavra hifenizada na tela casa com a do livro).
/// [firstWords] tem de aparecer uma só vez no capítulo; [lastWords], uma só
/// vez nos [maxScreenChars] seguintes ao começo. Ausente ou ambíguo →
/// [ArgumentError].
int charsBetween(String chapterText, String firstWords, String lastWords) {
  final text = _compact(chapterText);
  final first = _compact(firstWords);
  final last = _compact(lastWords);
  if (first.isEmpty || last.isEmpty) {
    throw ArgumentError('Trechos vazios: "$firstWords" / "$lastWords".');
  }
  final starts = _occurrences(text, first, 0, text.length);
  if (starts.isEmpty) {
    throw ArgumentError.value(firstWords, 'firstWords', 'não está no capítulo');
  }
  if (starts.length > 1) {
    throw ArgumentError.value(
      firstWords,
      'firstWords',
      'aparece ${starts.length} vezes no capítulo (ambíguo)',
    );
  }
  final start = starts.single;
  final ends = _occurrences(
    text,
    last,
    start,
    start + maxScreenChars + last.length,
  ).where((i) => i + last.length > start + first.length - 1).toList();
  if (ends.isEmpty) {
    throw ArgumentError.value(
      lastWords,
      'lastWords',
      'não está depois do começo',
    );
  }
  if (ends.length > 1) {
    throw ArgumentError.value(
      lastWords,
      'lastWords',
      'aparece ${ends.length} vezes depois do começo (ambíguo)',
    );
  }
  return ends.single + last.length - start;
}

/// Inícios de [needle] em [text] com o início em `[from, to)`.
List<int> _occurrences(String text, String needle, int from, int to) {
  final out = <int>[];
  var i = text.indexOf(needle, from);
  while (i != -1 && i < to) {
    out.add(i);
    i = text.indexOf(needle, i + 1);
  }
  return out;
}

/// Texto do capítulo [href] do [epub]: os nós de texto do `<body>`, em ordem
/// de documento, concatenados (sem `<head>`, `<script>` e
/// `<style>`).
///
/// [href] é o caminho no ZIP (`OEBPS/c1.xhtml`) ou o seu final (`c1.xhtml`),
/// que tem de casar com um só arquivo; ausente ou ambíguo → [ArgumentError].
String chapterText(Uint8List epub, String href) {
  final archive = ZipDecoder().decodeBytes(epub);
  var file = archive.findFile(href);
  if (file == null) {
    final hits = archive.files
        .where((f) => f.isFile && f.name.endsWith('/$href'))
        .toList();
    if (hits.length != 1) {
      throw ArgumentError.value(
        href,
        'href',
        hits.isEmpty
            ? 'capítulo ausente do EPUB'
            : 'casa com ${hits.length} '
                  'arquivos',
      );
    }
    file = hits.single;
  }
  final parsed = parseDocumentBytes(
    Uint8List.fromList(file.readBytes()!),
    path: file.name,
  );
  final tree = parsed.tree;
  final parts = <String>[];
  void walk(int n, {required bool inBody}) {
    switch (tree.kindOf(n)) {
      case NodeKind.text:
        if (inBody) parts.add(tree.textOf(n));
      case NodeKind.element:
        final name = tree.localNameOf(n);
        if (name == 'head' || name == 'script' || name == 'style') return;
        final body = inBody || name == 'body';
        for (final c in tree.childrenOf(n)) {
          walk(c, inBody: body);
        }
      default:
        for (final c in tree.childrenOf(n)) {
          walk(c, inBody: inBody);
        }
    }
  }

  walk(tree.documentNode, inBody: false);
  return parts.join();
}
