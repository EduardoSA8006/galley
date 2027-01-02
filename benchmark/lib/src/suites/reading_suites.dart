// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/sentences.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../bench.dart';
import '../corpus/epub_writer.dart';
import '../corpus/handmade.dart';
import 'document_suites.dart';
import 'layout_suites.dart';

/// Tamanho do capítulo do `reading/text-build-large`.
const int kReadingLargeBytes = 1 << 20;

/// Arquivos do livro do `reading/worker-stats-toc`.
const int kTocFiles = 8;

/// Entradas do sumário, todas com âncora, em cada arquivo dele.
const int kTocEntriesPerFile = 64;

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

/// Capítulos do livro de busca (cada um com [kReadingLargeBytes]).
const int kSearchChapters = 4;

/// Termo frequente da busca (casa em `kSyntheticProse` e em `casamento`...).
const String kSearchCommon = 'casa';

/// Termo raro: uma vez por capítulo ("texto épico número 57," do XHTML
/// sintético), já normalizado (sem caixa nem acentos).
const String kSearchRare = 'epico numero 57,';

/// Teto de resultados da busca comum (o padrão do `SearchOptions` + 1).
const int kSearchCommonLimit = 1001;

/// Parágrafos fixos em grego e cirílico do `reading/normalize-large`.
const String _greek =
    'Η τυπογραφία των ψηφιακών βιβλίων πρέπει να ισορροπεί το μέγεθος της '
    'γραμματοσειράς με το πλάτος της στήλης και τα κενά μεταξύ των γραμμών.';
const String _cyrillic =
    'Цифровая типографика должна уравновешивать размер шрифта, ширину '
    'колонки и интервалы между строками, чтобы долгое чтение было удобным.';

/// Prosa inglesa fixa do `reading/sentences-large` (com abreviações e
/// iniciais, que o segmentador precisa pular).
const String _english =
    'Mr. Smith walked down the long road, thinking about the house at the '
    'end of the street. Nobody had lived there since the rain of March '
    'brought the porch roof down! Did the children still dare each other to '
    'touch the gate? J. R. R. Tolkien would have said so; e.g. the lights '
    'upstairs came on by themselves, or so the story went. It cost 3.14 '
    'dollars, no more.';

/// [bytes] unidades de texto: o texto de [parts] repetido em sequência.
String _repeatTo(int bytes, List<String> parts) {
  final b = StringBuffer();
  var i = 0;
  while (b.length < bytes) {
    b
      ..write(parts[i % parts.length])
      ..write(' ');
    i++;
  }
  return b.toString().substring(0, bytes);
}

/// O livro de busca: [kSearchChapters] capítulos de [kReadingLargeBytes] com
/// o `ReadingText` e o `NormalizedText` montados (como no cache do worker).
({List<ReadingText> texts, List<NormalizedText> normalized}) _searchBook() {
  final chapter = largeStyledChapter(kReadingLargeBytes);
  final tree = chapter.document.tree;
  final links = linkPass(tree, path: chapter.matched.path);
  final texts = <ReadingText>[
    for (var i = 0; i < kSearchChapters; i++)
      buildReadingText(i, tree, chapter.styled, links),
  ];
  return (
    texts: texts,
    normalized: [
      for (final t in texts)
        normalizeForSearch(
          t.text,
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
          isBlockBreak: t.isBlockBreak,
        ),
    ],
  );
}

/// Busca [query] (já normalizada) em ordem de livro até [limit] resultados
/// ou o fim; devolve quantos achou.
int searchBook(
  ({List<ReadingText> texts, List<NormalizedText> normalized}) book,
  String query, {
  required int limit,
}) {
  var found = 0;
  for (var i = 0; i < book.texts.length && found < limit; i++) {
    found += searchChapter(
      book.texts[i],
      book.normalized[i],
      query,
      limit: limit - found,
    ).matches.length;
  }
  return found;
}

/// Passagem `stats()` do worker pelo pipeline real, em todos os capítulos
/// dos livros dados (monta e guarda o texto de leitura de cada um). Mede
/// também a partida do pipeline (CSS do livro), não só o `stats()`.
Future<int> _workerStats(List<EpubBook> books) async {
  var sum = 0;
  for (final book in books) {
    final pipeline = await ChapterPipeline.start(
      book,
      preferences: ReaderPreferences.none,
      environment: _env,
      sink: const NullDiagnosticSink(),
    );
    try {
      for (var i = 0; i < book.spine.items.length; i++) {
        final stats = (await pipeline.stats(i)).stats;
        sum += stats.blocks.length + 1;
      }
    } finally {
      await pipeline.close();
    }
  }
  return sum;
}

/// EPUB sintético do `reading/worker-stats-toc`: [kTocFiles] arquivos com
/// [kTocEntriesPerFile] títulos com `id` cada, dois parágrafos depois de
/// cada título e uma entrada com âncora no sumário para cada um.
Uint8List _tocBook() {
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add)
    ..addBytes('mimetype', ascii.encode('application/epub+zip'), deflate: false)
    ..addBytes('META-INF/container.xml', utf8.encode(containerXml('b.opf')))
    ..addBytes(
      'b.opf',
      utf8.encode(
        buildOpf(
          version: '3.0',
          title: 'Sumário',
          identifier: 'urn:galley:bench:toc',
          language: 'pt-BR',
          items: [
            const OpfItem(
              'nav',
              'nav.xhtml',
              'application/xhtml+xml',
              properties: 'nav',
            ),
            for (var f = 0; f < kTocFiles; f++)
              OpfItem('c$f', 'c$f.xhtml', 'application/xhtml+xml'),
          ],
          spineIds: [for (var f = 0; f < kTocFiles; f++) 'c$f'],
        ),
      ),
    )
    ..addBytes(
      'nav.xhtml',
      utf8.encode(
        buildNavXhtml(
          language: 'pt-BR',
          title: 'Sumário',
          entries: [
            for (var f = 0; f < kTocFiles; f++)
              for (var e = 0; e < kTocEntriesPerFile; e++)
                ('c$f.xhtml#s$e', 'Capítulo ${f * kTocEntriesPerFile + e + 1}'),
          ],
        ),
      ),
    );
  for (var f = 0; f < kTocFiles; f++) {
    final body = StringBuffer();
    for (var e = 0; e < kTocEntriesPerFile; e++) {
      body
        ..write('<h2 id="s$e">')
        ..write('Capítulo ${f * kTocEntriesPerFile + e + 1}</h2>')
        ..write('<p>${kSyntheticProse[e % 2]}</p>')
        ..write('<p>${kSyntheticProse[(e + 1) % 2]}</p>');
    }
    zip.addBytes(
      'c$f.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml">'
        '<head><title>c$f</title></head><body>$body</body></html>',
      ),
    );
  }
  zip.finish();
  return out.takeBytes();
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
  // A passagem `stats()` da abertura pelo pipeline real: cascata de
  // estilo mais o texto de leitura de todos os capítulos no cache.
  PreparedBench('reading/worker-stats-hm', () async {
    final corpus = await buildHandmadeCorpus();
    final books = <EpubBook>[
      for (final name in kHandmadeSpineBooks)
        await EpubBook.fromBytes(corpus['hm/$name']!),
    ];
    return () => _workerStats(books);
  }),
  // A mesma passagem num livro com muitas âncoras do sumário por arquivo
  // (os `hm/*` têm uma entrada por arquivo, sem âncora).
  PreparedBench('reading/worker-stats-toc', () async {
    final book = await EpubBook.fromBytes(_tocBook());
    final entries = book.navigation.toc.where((p) => p.fragment != null);
    if (entries.length != kTocFiles * kTocEntriesPerFile) {
      throw StateError('sumário com ${entries.length} entradas com âncora');
    }
    return () => _workerStats([book]);
  }),
  PreparedBench('reading/normalize-large', () async {
    final mixed = _repeatTo(kReadingLargeBytes, [
      ...kSyntheticProse,
      _greek,
      ...kSyntheticProse,
      _cyrillic,
    ]);
    return () {
      final normalized = normalizeForSearch(
        mixed,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      return normalized.text.length;
    };
  }),
  PreparedBench('reading/search-common', () async {
    final book = _searchBook();
    return () {
      final found = searchBook(book, kSearchCommon, limit: kSearchCommonLimit);
      if (found != kSearchCommonLimit) {
        throw StateError('esperados $kSearchCommonLimit, vieram $found');
      }
      return found;
    };
  }),
  PreparedBench('reading/search-rare', () async {
    final book = _searchBook();
    return () {
      final found = searchBook(book, kSearchRare, limit: 1 << 20);
      if (found != kSearchChapters) {
        throw StateError('esperados $kSearchChapters, vieram $found');
      }
      return found;
    };
  }),
  // O caso frio, o que o worker faz na PRIMEIRA busca de cada capítulo: o
  // `NormalizedText` não sai do `stats()`, é montado sob demanda; então um
  // pedido de busca = normalizar + varrer. Só os `ReadingText` são prévios.
  PreparedBench('reading/search-rare-cold', () async {
    final texts = _searchBook().texts;
    return () {
      var found = 0;
      for (final t in texts) {
        final normalized = normalizeForSearch(
          t.text,
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
          isBlockBreak: t.isBlockBreak,
        );
        found += searchChapter(
          t,
          normalized,
          kSearchRare,
          limit: 1 << 20,
        ).matches.length;
      }
      if (found != kSearchChapters) {
        throw StateError('esperados $kSearchChapters, vieram $found');
      }
      return found;
    };
  }),
  PreparedBench('reading/sentences-large', () async {
    final half = kReadingLargeBytes ~/ 2;
    final pt = _repeatTo(half, kSyntheticProse);
    final en = _repeatTo(half, [_english]);
    return () {
      var count = 0;
      for (final (text, language) in [(pt, 'pt'), (en, 'en')]) {
        var from = 0;
        while (true) {
          final s = nextSentence(text, from, language: language);
          if (s == null) break;
          count++;
          from = s.end;
        }
      }
      return count;
    };
  }),
  // As citações de um capítulo de 1 MiB com os normalizados prontos (o
  // cache do worker quente): o custo é a varredura do `_findAll` (um
  // passe por dobra para todas as citações) e o `_best` dos candidatos.
  PreparedBench('reading/quotes-1m-500-mix', () async {
    final chapter = largeStyledChapter(kReadingLargeBytes);
    final tree = chapter.document.tree;
    final text = buildReadingText(
      0,
      tree,
      chapter.styled,
      linkPass(tree, path: chapter.matched.path),
    );
    final normalized = [
      for (final f in const [false, true])
        normalizeForQuote(
          text.text,
          kFoldTable,
          foldCase: f,
          foldDiacritics: f,
        ),
    ];
    final queries = _quoteQueries(text.text, kQuotesLargeCount);
    return () {
      final found = matchQuotes(
        text,
        (folded) => normalized[folded ? 1 : 0],
        queries,
        table: kFoldTable,
      );
      var sum = 0;
      for (final m in found) {
        if (m != null) sum += m.start.offset + m.score + m.ties;
      }
      return sum;
    };
  }),
  // Um lote de [kQuotesBatchCount] citações de outro capítulo (nenhuma
  // casa: os dois passes) pelo pipeline real, um pedido por capítulo de
  // 8 KiB e um `token` por lote, como a re-ancoragem sem dica: o custo é
  // normalizar as citações (texto, prefixo e sufixo).
  PreparedBench('reading/quotes-8k-batch', () async {
    final book = await EpubBook.fromBytes(
      _quotesBook(kQuotesBatchChapters, 8 * 1024),
    );
    final pipeline = await ChapterPipeline.start(
      book,
      preferences: ReaderPreferences.none,
      environment: _env,
      sink: const NullDiagnosticSink(),
    );
    final queries = _absentQuotes(kQuotesBatchCount);
    // Texto e normalizados de cada capítulo no cache, fora da medição.
    for (var i = 0; i < kQuotesBatchChapters; i++) {
      await pipeline.matchQuotes(i, queries, token: 0);
    }
    var token = 0;
    return () async {
      token++;
      var sum = 0;
      for (var i = 0; i < kQuotesBatchChapters; i++) {
        final r = await pipeline.matchQuotes(i, queries, token: token);
        sum += r.matches.length - r.matches.nonNulls.length;
      }
      if (sum != kQuotesBatchCount * kQuotesBatchChapters) {
        throw StateError('alguma citação casou: $sum');
      }
      return sum;
    };
  }),
  // As dimensões de uma imagem grande pelo pipeline (o que a carga do
  // capítulo faz): um JPEG de 2 MiB incompressível, deflate, com o SOF
  // nos primeiros bytes; [kImageSizesRepeats] pedidos por iteração (ver
  // a constante).
  PreparedBench('reading/image-sizes-large-x10', () async {
    final book = await EpubBook.fromBytes(
      _resourcesBook({'OEBPS/big.jpg': _largeJpeg(2 << 20)}),
    );
    final pipeline = await ChapterPipeline.start(
      book,
      preferences: ReaderPreferences.none,
      environment: _env,
      sink: const NullDiagnosticSink(),
    );
    return () async {
      var sum = 0;
      for (var i = 0; i < kImageSizesRepeats; i++) {
        final size = (await pipeline.imageSizes(['OEBPS/big.jpg']))
            .values
            .single;
        if (size == null) throw StateError('sem dimensões');
        sum += size.width.toInt() * 10000 + size.height.toInt();
      }
      return sum;
    };
  }),
  // O digest de uma fonte de 1 MiB para o cache de fontes (pedido a cada
  // abertura, mesmo com o cache quente); [kFontDigestRepeats] pedidos por
  // iteração (ver a constante).
  PreparedBench('reading/font-digest-1mib-x2000', () async {
    final font = Uint8List(1 << 20);
    for (var i = 0; i < font.length; i++) {
      font[i] = (i * 2654435761 >> 13) & 0xFF;
    }
    final book = await EpubBook.fromBytes(
      _resourcesBook({'OEBPS/f.otf': font}),
    );
    final pipeline = await ChapterPipeline.start(
      book,
      preferences: ReaderPreferences.none,
      environment: _env,
      sink: const NullDiagnosticSink(),
    );
    return () async {
      var sum = 0;
      for (var i = 0; i < kFontDigestRepeats; i++) {
        final digest = await pipeline.digest('OEBPS/f.otf');
        if (digest == null) throw StateError('sem digest');
        sum += digest.length;
      }
      return sum;
    };
  }),
];

/// Pedidos de digest por iteração do `reading/font-digest-1mib-x2000`.
///
/// Um digest sozinho custa ~4 mil instruções, e o total do processo varia
/// ~4 mil entre execuções iguais (a libc relê o `/proc/self/maps`, cujo
/// número de linhas muda com o layout da memória); dividido pelas 3
/// iterações da diferença do gate, isso dava ±50% sem mudança no código
/// (PR #77). Com 2.000 pedidos a iteração fica na casa dos 8 M e o ruído,
/// abaixo de 0,02%.
const int kFontDigestRepeats = 2000;

/// Pedidos de dimensões por iteração do `reading/image-sizes-large-x10`: um
/// pedido custa ~0,8 M de instruções; com 10, a iteração passa de 7 M e o
/// ruído do processo (ver [kFontDigestRepeats]) fica abaixo de 0,02%.
const int kImageSizesRepeats = 10;

/// Citações do `reading/quotes-1m-500-mix`.
const int kQuotesLargeCount = 500;

/// Citações e capítulos do `reading/quotes-8k-batch`.
const int kQuotesBatchCount = 1000;

/// Capítulos do `reading/quotes-8k-batch`.
const int kQuotesBatchChapters = 3;

/// [n] citações de 80 unidades de [text]: metade com contexto de
/// [kAnchorContext] unidades de cada lado, 4 de cada 10 sem contexto e 1
/// de cada 10 ausente (como o `mix` do `tool/anchor_costs.dart`).
List<QuoteQuery> _quoteQueries(String text, int n) {
  const exact = 80;
  final span = text.length - exact - 2 * kAnchorContext;
  return [
    for (var i = 0; i < n; i++)
      if (i % 10 == 9)
        QuoteQuery(TextQuote('zqxw inexistente $i '.padRight(exact, 'zqxw')))
      else
        () {
          final at = kAnchorContext + (i * 7919) % span;
          final e = text.substring(at, at + exact);
          return QuoteQuery(
            i.isEven
                ? TextQuote(
                    e,
                    prefix: text.substring(at - kAnchorContext, at),
                    suffix: text.substring(
                      at + exact,
                      at + exact + kAnchorContext,
                    ),
                  )
                : TextQuote(e),
          );
        }(),
  ];
}

/// [n] citações de 80 unidades em letras pseudoaleatórias (de outro
/// capítulo: não casam com o `_quotesBook`), com prefixo e sufixo
/// distintos.
List<QuoteQuery> _absentQuotes(int n) {
  const exact = 80;
  return [
    for (var i = 0; i < n; i++)
      () {
        var x = i * 2654435761 + 12345;
        final b = StringBuffer();
        while (b.length < exact) {
          x = (x * 1103515245 + 12345) & 0x7fffffff;
          b.writeCharCode(0x61 + (x >> 16) % 26);
          if ((x >> 8) % 6 == 0) b.write(' ');
        }
        final e = b.toString().substring(0, exact);
        return QuoteQuery(
          TextQuote(e, prefix: e.substring(0, 32), suffix: e.substring(48)),
        );
      }(),
  ];
}

/// Livro de [chapters] capítulos de cerca de [chapterBytes] bytes de prosa
/// ([kSyntheticProse]).
Uint8List _quotesBook(int chapters, int chapterBytes) {
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add)
    ..addBytes('mimetype', ascii.encode('application/epub+zip'), deflate: false)
    ..addBytes(
      'META-INF/container.xml',
      utf8.encode(containerXml('OEBPS/content.opf')),
    )
    ..addBytes(
      'OEBPS/content.opf',
      utf8.encode(
        buildOpf(
          version: '3.0',
          title: 'Citações',
          identifier: 'urn:galley:quotes',
          language: 'pt-BR',
          items: [
            for (var i = 0; i < chapters; i++)
              OpfItem('c$i', 'ch$i.xhtml', 'application/xhtml+xml'),
          ],
          spineIds: [for (var i = 0; i < chapters; i++) 'c$i'],
        ),
      ),
    );
  for (var i = 0; i < chapters; i++) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR">'
      '<head><title>c$i</title></head><body>',
    );
    var p = 0;
    while (b.length < chapterBytes) {
      b.write(
        '<p>${kSyntheticProse[(i + p) % kSyntheticProse.length]} '
        'Marco $i-${p++}.</p>',
      );
    }
    b.write('</body></html>');
    zip.addBytes('OEBPS/ch$i.xhtml', utf8.encode(b.toString()));
  }
  zip.finish();
  return out.takeBytes();
}

/// JPEG de [total] bytes: SOI, SOF0 de 1600×1200 e dados pseudoaleatórios
/// (incompressíveis).
Uint8List _largeJpeg(int total) {
  final b = Uint8List(total);
  b.setAll(0, [
    0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0x04, 0xB0, 0x06, 0x40, 3, 1, 0x22, //
    0, 2, 0x11, 1, 3, 0x11, 1, 0xFF, 0xDA,
  ]);
  var x = 12345;
  for (var i = 23; i < total; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    b[i] = x >> 16;
  }
  return b;
}

/// Livro de um capítulo pequeno com os recursos [files] (fora do manifest:
/// o pipeline os lê pelo caminho).
Uint8List _resourcesBook(Map<String, Uint8List> files) {
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add)
    ..addBytes('mimetype', ascii.encode('application/epub+zip'), deflate: false)
    ..addBytes(
      'META-INF/container.xml',
      utf8.encode(containerXml('OEBPS/content.opf')),
    )
    ..addBytes(
      'OEBPS/content.opf',
      utf8.encode(
        buildOpf(
          version: '3.0',
          title: 'Recursos',
          identifier: 'urn:galley:resources',
          language: 'pt-BR',
          items: [const OpfItem('c', 'c.xhtml', 'application/xhtml+xml')],
          spineIds: ['c'],
        ),
      ),
    )
    ..addBytes(
      'OEBPS/c.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title>'
        '</head><body><p>c</p></body></html>',
      ),
    );
  files.forEach(zip.addBytes);
  zip.finish();
  return out.takeBytes();
}
