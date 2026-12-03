// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../bench.dart';
import '../corpus/handmade.dart';
import 'document_suites.dart';
import 'layout_suites.dart';

/// Tamanho do capítulo do `reading/text-build-large`.
const int kReadingLargeBytes = 1 << 20;

/// Ambiente de página (o mesmo das suítes de estilo).
const StyleEnvironment _env = StyleEnvironment(pageWidth: 500, pageHeight: 800);

/// Repetições da abertura dos 10 livros `hm/*`, para o ciclo cair em
/// 10–50 ms.
const int _openRepeats = 6;

/// Repetições do `restyle` dos 10 livros `hm/*`.
const int _restyleRepeats = 10;

/// Notas do `reading/notes-detect`: metade `aside` semântico, metade
/// `<sup><a>` com link de volta.
const int kNotesDetectCount = 500;

/// Capítulo sintético com [kNotesDetectCount] notas: 250 `aside` com
/// `epub:type` e chamada `noteref`, 250 `<sup><a>` cujo alvo é um parágrafo
/// com link de volta.
Uint8List _notesChapter() {
  final b = StringBuffer(
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>n</title></head>'
    '<body>',
  );
  const half = kNotesDetectCount ~/ 2;
  for (var i = 0; i < half; i++) {
    b.write(
      '<p>Texto da chamada semântica $i, com palavras para encher.'
      '<a epub:type="noteref" id="sr$i" href="#sn$i">${i + 1}</a> Mais texto.'
      '</p>',
    );
  }
  for (var i = 0; i < half; i++) {
    b.write(
      '<p>Texto da chamada heurística $i, com palavras para encher.'
      '<sup><a id="hr$i" href="#hn$i">${i + 1}</a></sup> Mais texto.</p>',
    );
  }
  for (var i = 0; i < half; i++) {
    b.write(
      '<aside epub:type="footnote" id="sn$i"><p>Nota semântica $i com um '
      'texto de tamanho razoável para a extração.</p><p>Segundo parágrafo '
      'da nota $i.</p></aside>',
    );
  }
  for (var i = 0; i < half; i++) {
    b.write(
      '<div><p id="hn$i"><a href="#hr$i">\u21a9</a> Nota heurística $i, '
      'também com texto de tamanho razoável.</p></div>',
    );
  }
  b.write('</body></html>');
  return Uint8List.fromList(utf8.encode(b.toString()));
}

/// Um item do spine: bytes, caminho e tipo.
typedef _SpineItem = ({Uint8List bytes, String path, String mediaType});

/// Um livro `hm/*`: o spine em bytes e o contexto de estilo aquecido.
typedef _Book = ({List<_SpineItem> items, BookStyleContext context});

Future<List<_Book>>? _books;

/// Os 10 livros `hm/*` ([kHandmadeSpineBooks]), com as folhas lidas e o
/// contexto aquecido (um casamento por capítulo fora da medição).
Future<List<_Book>> _handmadeBooks() => _books ??= () async {
  final corpus = await buildHandmadeCorpus();
  final out = <_Book>[];
  for (final name in kHandmadeSpineBooks) {
    final book = await EpubBook.fromBytes(corpus['hm/$name']!);
    try {
      final resources = <String, Uint8List>{
        for (final item in book.manifest.values)
          if (item.mediaType == 'text/css')
            item.path: await book.resource(item.path),
      };
      final items = <_SpineItem>[
        for (final item in book.spine.items)
          (
            bytes: await book.resource(item.item.path),
            path: item.item.path,
            mediaType: item.item.mediaType,
          ),
      ];
      final context = BookStyleContext(
        resolve: (p) => resources[p],
        bookKey: 'reading/hm/$name',
      );
      for (final i in items) {
        _checkedMatch(
          matchDocument(
            context,
            parseDocumentBytes(i.bytes, path: i.path, mediaType: i.mediaType),
            _env,
          ),
        );
      }
      out.add((items: items, context: context));
    } finally {
      await book.close();
    }
  }
  return out;
}();

MatchedDocument _checkedMatch(MatchedDocument m) {
  if (m.internalError != null) {
    throw StateError('erro interno no casamento: ${m.internalError}');
  }
  return m;
}

StyledDocument _checkedStyled(StyledDocument s) {
  if (s.internalError != null) {
    throw StateError('erro interno no estilo: ${s.internalError}');
  }
  return s;
}

/// Checksum do texto: tamanho do texto mais o número de links.
int _textChecksum(ReadingText text, ChapterLinks links) =>
    text.text.length + links.entries.length;

/// Checksum das passagens de base (sem texto): estilos distintos e nós.
int _styledChecksum(StyledDocument s) =>
    s.distinctStyleCount + s.elementStyles.length;

/// A passagem de abertura do worker sobre o spine dos livros; com
/// [reading], também `linkPass` e `buildReadingText`.
int _open(List<_Book> books, {required bool reading}) {
  var sum = 0;
  for (final book in books) {
    for (var spine = 0; spine < book.items.length; spine++) {
      final item = book.items[spine];
      final document = parseDocumentBytes(
        item.bytes,
        path: item.path,
        mediaType: item.mediaType,
      );
      final links = reading ? linkPass(document.tree, path: item.path) : null;
      final matched = _checkedMatch(
        matchDocument(book.context, document, _env),
      );
      final styled = _checkedStyled(restyle(matched, ReaderPreferences.none));
      if (links == null) {
        sum += _styledChecksum(styled);
      } else {
        final text = buildReadingText(spine, document.tree, styled, links);
        sum += _textChecksum(text, links);
      }
    }
  }
  return sum;
}

/// Capítulos casados (com a tabela de links) dos livros, para o restyle.
Future<List<({MatchedDocument matched, ChapterLinks links})>>
_restyleInput() async {
  final books = await _handmadeBooks();
  return [
    for (final book in books)
      for (final item in book.items)
        () {
          final document = parseDocumentBytes(
            item.bytes,
            path: item.path,
            mediaType: item.mediaType,
          );
          return (
            matched: _checkedMatch(matchDocument(book.context, document, _env)),
            links: linkPass(document.tree, path: item.path),
          );
        }(),
  ];
}

/// Benchmarks da leitura (Dart puro): o custo que o `ReadingText` e a
/// tabela de links acrescentam à abertura e ao `restyle` do worker (lado a
/// lado com as bases sem eles) e a montagem num capítulo de 1 MiB.
List<Bench> readingBenches() => <Bench>[
  PreparedBench('reading/worker-open-hm', () async {
    final books = await _handmadeBooks();
    return () {
      var sum = 0;
      for (var r = 0; r < _openRepeats; r++) {
        sum += _open(books, reading: true);
      }
      return sum;
    };
  }),
  PreparedBench('reading/worker-open-hm-base', () async {
    final books = await _handmadeBooks();
    return () {
      var sum = 0;
      for (var r = 0; r < _openRepeats; r++) {
        sum += _open(books, reading: false);
      }
      return sum;
    };
  }),
  PreparedBench('reading/worker-restyle-hm', () async {
    final input = await _restyleInput();
    return () {
      var sum = 0;
      for (var r = 0; r < _restyleRepeats; r++) {
        for (var i = 0; i < input.length; i++) {
          final (:matched, :links) = input[i];
          final styled = _checkedStyled(
            restyle(matched, ReaderPreferences.none),
          );
          sum += _textChecksum(
            buildReadingText(i, matched.tree, styled, links),
            links,
          );
        }
      }
      return sum;
    };
  }),
  // O que o worker faz (Task 9): o texto só é refeito se o estilo novo o
  // muda (`sameReadingStyle`); num `restyle` de fonte, tamanho ou
  // espaçamento, só a conferência linear.
  PreparedBench('reading/worker-restyle-hm-reuse', () async {
    final input = await _restyleInput();
    final kept = [
      for (final (i, (:matched, :links)) in input.indexed)
        () {
          final styled = _checkedStyled(
            restyle(matched, ReaderPreferences.none),
          );
          return (styled, buildReadingText(i, matched.tree, styled, links));
        }(),
    ];
    return () {
      var sum = 0;
      for (var r = 0; r < _restyleRepeats; r++) {
        for (var i = 0; i < input.length; i++) {
          final (:matched, :links) = input[i];
          final styled = _checkedStyled(
            restyle(matched, ReaderPreferences.none),
          );
          var (from, text) = kept[i];
          if (!sameReadingStyle(from, styled)) {
            text = buildReadingText(i, matched.tree, styled, links);
          }
          kept[i] = (styled, text);
          sum += _textChecksum(text, links);
        }
      }
      return sum;
    };
  }),
  PreparedBench('reading/worker-restyle-hm-base', () async {
    final input = await _restyleInput();
    return () {
      var sum = 0;
      for (var r = 0; r < _restyleRepeats; r++) {
        for (final (:matched, links: _) in input) {
          sum += _styledChecksum(
            _checkedStyled(restyle(matched, ReaderPreferences.none)),
          );
        }
      }
      return sum;
    };
  }),
  PreparedBench('reading/text-build-large', () async {
    final chapter = largeStyledChapter(kReadingLargeBytes);
    final tree = chapter.document.tree;
    final path = chapter.matched.path;
    return () {
      final links = linkPass(tree, path: path);
      return _textChecksum(
        buildReadingText(0, tree, chapter.styled, links),
        links,
      );
    };
  }),
  // O custo da detecção preguiçosa: por chamada, `classifyNote` e
  // `extractNote` (o que o toque faz), mais o `linkPass` do capítulo.
  PreparedBench('reading/notes-detect', () async {
    final document = parseDocumentBytes(
      _notesChapter(),
      path: 'n.xhtml',
      mediaType: 'application/xhtml+xml',
    );
    final tree = document.tree;
    final context = BookStyleContext(resolve: (_) => null, bookKey: 'notes');
    final styled = _checkedStyled(
      restyle(
        _checkedMatch(matchDocument(context, document, _env)),
        ReaderPreferences.none,
      ),
    );
    return () {
      final links = linkPass(tree, path: 'n.xhtml');
      var notes = 0;
      var size = 0;
      for (final entry in links.entries) {
        final id = entry.targetId;
        if (entry.kind != LinkKind.internal || id == null) continue;
        final target = tree.elementById(id);
        if (target == null) continue;
        final detection = classifyNote(
          callTree: tree,
          callElement: entry.element,
          callSuperscript: callIsSuperscript(tree, styled, entry.element),
          targetTree: tree,
          targetElement: target,
          targetIsNavTarget: false,
          sameDocument: true,
        );
        if (detection == null) continue;
        final extraction = extractNote(
          tree,
          target,
          callId: callIdOf(tree, entry.element),
          callLabel: textContentOf(tree, entry.element),
        );
        if (extraction == null) continue;
        notes++;
        for (final block in extraction.blocks) {
          size += subtreeEnd(tree, block) - block;
        }
      }
      if (notes != kNotesDetectCount) {
        throw StateError('esperadas $kNotesDetectCount notas, vieram $notes');
      }
      return notes + size;
    };
  }),
];
