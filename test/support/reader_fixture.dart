import 'dart:async';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import 'epub_builder.dart';
import 'layout_fixture.dart' show wordsForLines;

export 'layout_fixture.dart' show wordsForLines;

/// Caminho do capítulo [spine] (0-based) nos livros de [readerBook].
String readerChapterPath(int spine) => 'OEBPS/ch$spine.xhtml';

/// Caminho da folha do livro de [readerBook].
const String readerStylePath = 'OEBPS/style.css';

/// Documento XHTML de capítulo com a folha do livro ligada e [body].
String readerChapter(String body, {String head = ''}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>c</title>'
    '<link rel="stylesheet" type="text/css" href="style.css"/>$head</head>'
    '<body>$body</body></html>';

/// Livro de teste do leitor, sobre o `buildEpub`: [chapters] capítulos
/// (`OEBPS/ch0.xhtml`, …) de um parágrafo com [linesPerChapter] linhas
/// ([wordsForLines]) cada, todos ligados à folha `OEBPS/style.css` com
/// [css].
///
/// [body] troca o corpo do capítulo `i` (o padrão é o parágrafo acima);
/// [spineAttrs] vai no elemento `<spine>` (ex.: `page-progression-direction="rtl"`).
///
/// [extra] acrescenta arquivos ao zip (caminho → `String` ou `List<int>`)
/// ou substitui os gerados (ex.: um capítulo com outro conteúdo). Cada
/// arquivo novo fora de `META-INF/` entra no manifest com o tipo pela
/// extensão (`.xhtml`, `.css`, `.png`, `.jpg`, `.svg`, `.otf`, `.ttf`,
/// `.woff`, `.woff2`); os que não são capítulos não entram no spine.
///
/// [source] envolve a fonte dos bytes (ex.: `CountingByteSource`).
///
/// [limits] são os da abertura (e da reabertura no worker).
Future<EpubBook> readerBook({
  int chapters = 3,
  int linesPerChapter = 100,
  String css = '',
  Map<String, Object> extra = const {},
  String Function(int spine)? body,
  String spineAttrs = '',
  ZipLimits limits = const ZipLimits(),
  ByteSource Function(ByteSource inner)? source,
}) {
  final files = <String, Object>{
    readerStylePath: css,
    for (var i = 0; i < chapters; i++)
      readerChapterPath(i): readerChapter(
        body?.call(i) ?? '<p>${wordsForLines(linesPerChapter)}</p>',
      ),
  };
  final generated = files.keys.toSet();
  final manifest = StringBuffer()
    ..write('<item id="css" href="style.css" media-type="text/css"/>');
  for (var i = 0; i < chapters; i++) {
    manifest.write(
      '<item id="c$i" href="ch$i.xhtml" '
      'media-type="application/xhtml+xml"/>',
    );
  }
  var n = 0;
  for (final path in extra.keys) {
    if (generated.contains(path) || path.startsWith('META-INF/')) continue;
    if (!path.startsWith('OEBPS/')) continue;
    final type = _mediaTypeOf(path);
    if (type == null) continue;
    manifest.write(
      '<item id="x${n++}" href="${path.substring('OEBPS/'.length)}" '
      'media-type="$type"/>',
    );
  }
  files
    ..addAll(extra)
    ..['OEBPS/content.opf'] = opf3(
      manifest: manifest.toString(),
      spine: [for (var i = 0; i < chapters; i++) '<itemref idref="c$i"/>']
          .join(),
      spineAttrs: spineAttrs,
    );
  final bytes = buildEpub(files);
  return source == null
      ? EpubBook.fromBytes(bytes, limits: limits)
      : EpubBook.fromSource(source(MemoryByteSource(bytes)), limits: limits);
}

/// Como [readerBook], com sumário: uma entrada por capítulo, "Capítulo 1"
/// em diante, apontando para o arquivo dele.
Future<EpubBook> readerTocBook({
  int chapters = 3,
  int linesPerChapter = 100,
  String css = '',
}) {
  final spine = [for (var i = 0; i < chapters; i++) i];
  return EpubBook.fromBytes(
    buildEpub({
      readerStylePath: css,
      for (final i in spine)
        readerChapterPath(i): readerChapter(
          '<p>${wordsForLines(linesPerChapter)}</p>',
        ),
      'OEBPS/nav.xhtml': readerChapter(
        '<nav epub:type="toc"><ol>'
        '${[for (final i in spine) '<li><a href="ch$i.xhtml">Capítulo ${i + 1}</a></li>'].join()}'
        '</ol></nav>',
      ),
      'OEBPS/content.opf': opf3(
        manifest: [
          '<item id="css" href="style.css" media-type="text/css"/>',
          '<item id="nav" href="nav.xhtml" properties="nav" '
              'media-type="application/xhtml+xml"/>',
          for (final i in spine)
            '<item id="c$i" href="ch$i.xhtml" '
                'media-type="application/xhtml+xml"/>',
        ].join(),
        spine: [for (final i in spine) '<itemref idref="c$i"/>'].join(),
      ),
    }),
  );
}

/// Livro com um arquivo por corpo de [bodies] (`OEBPS/ch0.xhtml`, …) e o
/// sumário livre: [toc] são os `<li>` da lista de fora.
///
/// [limits] são os da abertura (e da reabertura no worker).
Future<EpubBook> tocBook(
  List<String> bodies, {
  required String toc,
  String css = '',
  ZipLimits limits = const ZipLimits(),
}) => EpubBook.fromBytes(
  buildEpub({
    readerStylePath: css,
    for (final (i, body) in bodies.indexed)
      readerChapterPath(i): readerChapter(body),
    'OEBPS/nav.xhtml': readerChapter(
      '<nav epub:type="toc"><ol>$toc</ol></nav>',
    ),
    'OEBPS/content.opf': opf3(
      manifest: [
        '<item id="css" href="style.css" media-type="text/css"/>',
        '<item id="nav" href="nav.xhtml" properties="nav" '
            'media-type="application/xhtml+xml"/>',
        for (final (i, _) in bodies.indexed)
          '<item id="c$i" href="ch$i.xhtml" '
              'media-type="application/xhtml+xml"/>',
      ].join(),
      spine: [for (final (i, _) in bodies.indexed) '<itemref idref="c$i"/>']
          .join(),
    ),
  }),
  limits: limits,
);

/// Um `<li>` do sumário de [tocBook]: [label], que leva a [href]
/// (`ch0.xhtml#a`), com os `<li>` de [children] dentro.
String tocItem(String label, String href, [String children = '']) =>
    '<li><a href="$href">$label</a>'
    '${children.isEmpty ? '' : '<ol>$children</ol>'}</li>';

String? _mediaTypeOf(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  return switch (path.substring(dot + 1).toLowerCase()) {
    'xhtml' => 'application/xhtml+xml',
    'css' => 'text/css',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'svg' => 'image/svg+xml',
    'otf' => 'font/otf',
    'ttf' => 'font/ttf',
    'woff' => 'font/woff',
    'woff2' => 'font/woff2',
    _ => null,
  };
}

/// Pedido de capítulo visto por [ProbeChapterSource].
typedef ChapterCall = ({int spine, ChapterPriority priority});

/// [ChapterSource] que repassa a [inner] e registra os pedidos: os de
/// capítulo ([chapterCalls], com a prioridade), os `focus` ([focusCalls]) e
/// os `stats` ([statsCalls]). [holdChapter] segura a entrega de um
/// capítulo até o `Completer` completar (o pedido a [inner] já foi feito);
/// [holdStats] segura a primeira estatística do `stats()`.
class ProbeChapterSource implements ChapterSource {
  /// Sonda sobre [inner].
  ProbeChapterSource(this.inner);

  /// A fonte real.
  final ChapterSource inner;

  /// Pedidos de capítulo, em ordem.
  final List<ChapterCall> chapterCalls = [];

  /// Argumentos de cada `focus`.
  final List<Set<int>> focusCalls = [];

  /// Quantos `stats()` foram pedidos.
  int statsCalls = 0;

  /// Capítulos segurados (spine → liberação).
  final Map<int, Completer<void>> holdChapter = {};

  /// Segura as estatísticas até completar.
  Completer<void>? holdStats;

  /// Se dado, `languages` lança isto.
  Object? languagesError;

  /// Capítulos entregues por [chapter], em ordem.
  final List<int> delivered = [];

  /// Pedidos de paleta (`colors`), em ordem: (capítulo, época).
  final List<(int, int)> colorsCalls = [];

  /// Ambientes de cada `restyle`, em ordem.
  final List<StyleEnvironment> restyleEnvironments = [];

  /// Preferências de cada `restyle`, em ordem.
  final List<ReaderPreferences> restylePreferences = [];

  /// Se dado, todo `restyle` lança isto (depois de registrar o pedido).
  Object? restyleError;

  /// Se dado, todo `chapter` lança isto (sem pedir ao [inner]).
  Object? chapterError;

  /// `dispose` foi chamado.
  bool disposed = false;

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    chapterCalls.add((spine: spine, priority: priority));
    final error = chapterError;
    if (error != null) throw error;
    final input = await inner.chapter(spine, priority: priority);
    final hold = holdChapter[spine];
    if (hold != null) await hold.future;
    delivered.add(spine);
    return input;
  }

  @override
  void focus(Set<int> spines) {
    focusCalls.add(Set.of(spines));
    inner.focus(spines);
  }

  @override
  Stream<(int, ChapterStats)> stats() async* {
    statsCalls++;
    final hold = holdStats;
    if (hold != null) await hold.future;
    yield* inner.stats();
  }

  /// Buscas pedidas, em ordem: (consulta, opções).
  final List<(String, SearchOptions)> searchCalls = [];

  @override
  Stream<ChapterSearchResult> search(String query, SearchOptions options) {
    searchCalls.add((query, options));
    return inner.search(query, options);
  }

  /// Lotes de citações pedidos, em ordem (o `bySpine` de cada).
  final List<Map<int, List<QuoteQuery>>> matchQuotesCalls = [];

  /// Assinaturas de `matchQuotes` ainda abertas (nem fechadas nem
  /// canceladas).
  int matchQuotesActive = 0;

  /// Assinaturas de `matchQuotes` canceladas antes do fim.
  int matchQuotesCancelled = 0;

  @override
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine) {
    matchQuotesCalls.add(bySpine);
    // O lote vai à fila já na chamada, como no supervisor.
    final stream = inner.matchQuotes(bySpine);
    StreamSubscription<ChapterQuoteResult>? sub;
    var finished = false;
    late final StreamController<ChapterQuoteResult> out;
    out = StreamController<ChapterQuoteResult>(
      onListen: () {
        matchQuotesActive++;
        sub = stream.listen(
          out.add,
          onError: out.addError,
          onDone: () {
            if (!finished) {
              finished = true;
              matchQuotesActive--;
            }
            unawaited(out.close());
          },
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        if (finished) return null;
        finished = true;
        matchQuotesActive--;
        matchQuotesCancelled++;
        return sub?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Future<ChapterSummary> summary(int spine) => inner.summary(spine);

  @override
  Future<ChapterColors> colors(int spine, int styleEpoch) {
    colorsCalls.add((spine, styleEpoch));
    return inner.colors(spine, styleEpoch);
  }

  @override
  Future<Set<String>> languages(int spine) async {
    final error = languagesError;
    if (error != null) throw error;
    return inner.languages(spine);
  }

  @override
  Future<int?> nodeOfId(int spine, String id) => inner.nodeOfId(spine, id);

  @override
  Future<Map<String, ImageSize?>> imageSizes(List<String> paths) =>
      inner.imageSizes(paths);

  @override
  Future<Uint8List?> resource(String path) => inner.resource(path);

  @override
  Future<String?> digest(String path) => inner.digest(path);

  @override
  Future<RestyleKind> restyle(
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) {
    restyleEnvironments.add(environment);
    restylePreferences.add(preferences);
    final error = restyleError;
    if (error != null) return Future.error(error);
    return inner.restyle(preferences, environment);
  }

  @override
  Stream<ChapterReading> get readings => inner.readings;

  @override
  Stream<TocPlaces> get tocPlaces => inner.tocPlaces;

  /// Pedidos de texto de leitura, em ordem.
  final List<ChapterCall> readingCalls = [];

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) {
    readingCalls.add((spine: spine, priority: priority));
    return inner.reading(spine, priority: priority);
  }

  @override
  ChapterReading? peekReading(int spine) => inner.peekReading(spine);

  /// Pedidos de fragmento de nota, em ordem: (capítulo, chamada).
  final List<(int, int)> noteCalls = [];

  @override
  Future<NoteFragment?> noteFragment(
    int spine,
    int callElement, {
    required bool callSuperscript,
    ChapterPriority priority = ChapterPriority.target,
  }) {
    noteCalls.add((spine, callElement));
    noteSuperscripts.add(callSuperscript);
    final error = noteError;
    if (error != null) return Future.error(error);
    final hold = holdNote;
    final f = inner.noteFragment(
      spine,
      callElement,
      callSuperscript: callSuperscript,
      priority: priority,
    );
    if (hold == null) return f;
    return hold.future.then((_) => f);
  }

  /// Tabelas pedidas, em ordem: (capítulo, elemento).
  final List<(int, int)> tableCalls = [];

  /// Se dado, cada `tableFragment` falha com isto.
  Object? tableError;

  /// Se dado, a resposta de cada `tableFragment` espera por ele.
  Completer<void>? holdTable;

  @override
  Future<ChapterInput?> tableFragment(
    int spine,
    int tableElement, {
    ChapterPriority priority = ChapterPriority.target,
  }) {
    tableCalls.add((spine, tableElement));
    final error = tableError;
    if (error != null) return Future.error(error);
    final f = inner.tableFragment(spine, tableElement, priority: priority);
    final hold = holdTable;
    return hold == null ? f : hold.future.then((_) => f);
  }

  /// O sinal "sobrescrito" de cada pedido de [noteCalls].
  final List<bool> noteSuperscripts = [];

  /// Se dado, cada `noteFragment` falha com isto.
  Object? noteError;

  /// Se dado, a resposta de cada `noteFragment` espera por ele.
  Completer<void>? holdNote;

  @override
  Stream<Diagnostic> get diagnostics => inner.diagnostics;

  @override
  Future<void> dispose() {
    disposed = true;
    return inner.dispose();
  }
}
