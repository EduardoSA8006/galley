/// Contrato comum das implementações de `ChapterSource` (Task 13): o
/// `InProcessChapterSource` e o `IsolateChapterSource` rodam os mesmos
/// casos (mesmo código do worker, com e sem isolate).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/crc32.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/data/fonts/font_deobfuscator.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/style_fixture.dart' show elementsNamed;

/// Abre a fonte de [book] com [preferences] e [environment].
typedef SourceFactory = Future<ChapterSource> Function(
  EpubBook book, {
  required ReaderPreferences preferences,
  required StyleEnvironment environment,
});

/// Derruba o worker de [source] (o `crashForTest` da implementação).
typedef CrashForTest = void Function(ChapterSource source, bool duringRequest);

const String _uuid = 'urn:uuid:12345678-1234-1234-1234-123456789abc';

/// Bytes da fonte "real" (antes de ofuscar).
final Uint8List contractFont = Uint8List.fromList([
  for (var i = 0; i < 2000; i++) (i * 7) % 251,
]);

/// PNG mínimo 3 × 5 (só o cabeçalho que o leitor de dimensões usa).
final Uint8List contractPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, //
  0, 0, 0, 3, 0, 0, 0, 5, 8, 6, 0, 0, 0, //
]);

const String contractCss =
    '@font-face{font-family:"Livro";src:url(fonts/f.otf)}'
    'body{margin:0;color:#202020} p{margin:0;font-family:"Livro"}'
    'p::before{content:"»";color:#aa0000}'
    'p::first-line{color:#00aa00}'
    // Sem `::marker` no SP4: o marcador usa o estilo do próprio `li`.
    'li{color:#0000aa}'
    'a{color:#123456}'
    '.abs{position:absolute}'
    '@media (min-width: 600px) { p { font-size: 30px } }';

/// O livro do contrato: 5 capítulos com a folha [contractCss], uma PNG,
/// uma fonte ofuscada (IDPF) e `id="nota"` no capítulo 2.
Future<EpubBook> contractBook() => readerBook(
  chapters: 5,
  linesPerChapter: 5,
  css: contractCss,
  extra: {
    'META-INF/encryption.xml':
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
        'xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
        '<enc:EncryptedData>'
        '<enc:EncryptionMethod Algorithm="$idpfObfuscation"/>'
        '<enc:CipherData><enc:CipherReference URI="OEBPS/fonts/f.otf"/>'
        '</enc:CipherData></enc:EncryptedData></encryption>',
    'OEBPS/fonts/f.otf': deobfuscateIdpf(contractFont, _uuid),
    'OEBPS/img.png': contractPng,
    readerChapterPath(1): readerChapter(
      '<p lang="fr">Bonjour <a href="ch2.xhtml#nota">nota</a></p>'
      '<ul><li>um</li><li>dois</li></ul>'
      '<p><img src="img.png" alt="i"/></p>',
    ),
    readerChapterPath(2): readerChapter(
      '<p>${wordsForLines(3)}</p><p id="nota">nota</p>'
      '<div class="abs">fora</div>',
    ),
  },
);

/// O cálculo direto de um capítulo, sem worker.
final class DirectChapter {
  DirectChapter(this.document, this.styled);

  final ParsedDocument document;
  final StyledDocument styled;

  BoxTree get boxes =>
      buildBoxTree(document, styled, sink: const NullDiagnosticSink());
}

/// Calcula o capítulo [spine] direto: folhas `text/css` do manifest
/// pré-carregadas, chave do livro `identificador|OPF`.
Future<DirectChapter> directChapter(
  EpubBook book,
  int spine, {
  ReaderPreferences preferences = ReaderPreferences.none,
  StyleEnvironment environment = kLayoutTestEnvironment,
}) async {
  final css = <String, Uint8List>{};
  for (final item in book.manifest.values) {
    if (item.mediaType == 'text/css') {
      css[item.path] = await book.resource(item.path);
    }
  }
  final context = BookStyleContext(
    resolve: (p) => css[p],
    bookKey: book.contentFingerprint,
  );
  final document = await parseDocument(book, book.spine.items[spine].item.path);
  final matched = matchDocument(context, document, environment);
  return DirectChapter(document, restyle(matched, preferences));
}

/// Percurso determinístico da árvore de caixas (uma linha por caixa e por
/// segmento).
List<String> dumpBoxes(BoxTree tree) {
  final out = <String>['caixas ${tree.boxCount}', 'imagens ${tree.imagePaths}'];
  void box(LayoutBox b, int depth) {
    final pad = '  ' * depth;
    out.add('$pad$b estilo ${b.style}');
    switch (b) {
      case TableBox(:final rows, :final caption, :final columnStyles):
        out.add('$pad colunas $columnStyles');
        if (caption != null) box(caption, depth + 1);
        for (final r in rows) {
          box(r, depth + 1);
        }
      case TableRowBox(:final cells):
        for (final c in cells) {
          box(c, depth + 1);
        }
      case BlockBox(:final children):
        for (final c in children) {
          box(c, depth + 1);
        }
      case InlineContentBox(:final segments, :final firstLineStyle):
        out.add('$pad primeira linha $firstLineStyle');
        for (final s in segments) {
          out.add('$pad  $s');
          if (s is AtomicSegment) box(s.box, depth + 2);
        }
      case FloatBox(:final content):
        box(content, depth + 1);
      case ImageBox(:final intrinsicSize, :final path):
        out.add('$pad $path $intrinsicSize');
    }
  }

  box(tree.root, 0);
  return out;
}

void _expectSameStyle(StyledDocument a, StyledDocument b) {
  expect(a.styles, b.styles);
  expect(a.elementStyles, b.elementStyles);
  expect(layoutStyleHash(a), layoutStyleHash(b));
  expect(a.pageMargins, b.pageMargins);
  expect(a.pageBackground, b.pageBackground);
}

void _expectSameStats(ChapterStats a, ChapterStats b) {
  expect(a.blocks, b.blocks);
  expect(a.hasNonTextContent, b.hasNonTextContent);
}

/// Texto dos segmentos de texto de [boxes] (de [tree]), com os espaços
/// colapsados.
String boxesText(DocumentTree tree, BoxTree boxes) {
  final out = StringBuffer();
  void box(LayoutBox b) {
    switch (b) {
      case TableBox(:final rows, :final caption):
        if (caption != null) box(caption);
        rows.forEach(box);
      case TableRowBox(:final cells):
        cells.forEach(box);
      case BlockBox(:final children):
        children.forEach(box);
      case InlineContentBox(:final segments):
        for (final s in segments) {
          if (s is TextSegment) {
            out.write(tree.textOf(s.node).substring(s.start, s.end));
          } else if (s is AtomicSegment) {
            box(s.box);
          }
        }
      case FloatBox(:final content):
        box(content);
      case ImageBox():
        break;
    }
  }

  box(boxes.root);
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Texto do fragmento da nota.
String fragmentText(NoteFragment f) =>
    boxesText(f.input.document.tree, f.input.boxes!);

/// O livro `corpus/handmade/notes` (cap1, cap2 e a folha) num EPUB.
Future<EpubBook> handmadeNotesBook() {
  var dir = Directory.current.absolute;
  while (!Directory('${dir.path}/corpus/handmade/notes').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('corpus/handmade/notes');
    dir = parent;
  }
  String read(String name) =>
      File('${dir.path}/corpus/handmade/notes/$name').readAsStringSync();
  return EpubBook.fromBytes(
    buildEpub({
      'OEBPS/content.opf': opf3(
        manifest:
            '<item id="css" href="style.css" media-type="text/css"/>'
            '<item id="c1" href="cap1.xhtml" '
            'media-type="application/xhtml+xml"/>'
            '<item id="c2" href="cap2.xhtml" '
            'media-type="application/xhtml+xml"/>',
        spine: '<itemref idref="c1"/><itemref idref="c2"/>',
      ),
      'OEBPS/style.css': read('style.css'),
      'OEBPS/cap1.xhtml': read('cap1.xhtml'),
      'OEBPS/cap2.xhtml': read('cap2.xhtml'),
    }),
  );
}

/// Roda o contrato contra [open]; [crash] é o `crashForTest` da
/// implementação.
void chapterSourceContract(SourceFactory open, CrashForTest crash) {
  late EpubBook book;
  late ChapterSource source;
  late List<Diagnostic> diagnostics;
  StreamSubscription<Diagnostic>? sub;

  Future<ChapterSource> start({
    ReaderPreferences preferences = ReaderPreferences.none,
    StyleEnvironment environment = kLayoutTestEnvironment,
    EpubBook? from,
  }) async {
    source = await open(
      from ?? book,
      preferences: preferences,
      environment: environment,
    );
    diagnostics = [];
    sub = source.diagnostics.listen(diagnostics.add);
    return source;
  }

  /// Gasta as [kSessionDeathBudget] quedas sem culpado da sessão (ociosas,
  /// cada uma esperando a recriação): a próxima sem culpado é fatal.
  Future<void> spendIdleBudget() async {
    for (var i = 0; i < kSessionDeathBudget; i++) {
      crash(source, false);
      await source.languages(0);
    }
  }

  setUp(() async {
    book = await contractBook();
  });

  tearDown(() async {
    await sub?.cancel();
    sub = null;
    await source.dispose();
    await book.close();
  });

  test('chapter(1): documento, estilos e caixas iguais ao cálculo direto; '
      'resumo, paleta e épocas', () async {
    await start();
    final direct = await directChapter(book, 1);
    final input = await source.chapter(1);

    expect(_dumpTree(input.document.tree), _dumpTree(direct.document.tree));
    expect(input.document.path, direct.document.path);
    expect(input.document.head.lang, direct.document.head.lang);
    _expectSameStyle(input.styled, direct.styled);
    expect(input.boxes, isNotNull);
    expect(dumpBoxes(input.boxes!), dumpBoxes(direct.boxes));
    expect(input.summary!.styleHash, layoutStyleHash(direct.styled));
    expect(input.summary!.nodeCount, direct.document.tree.nodeCount);
    expect(
      input.colors,
      ChapterColors.of(direct.styled, tree: direct.document.tree),
    );
    // A fonte do livro ficou com o nome interno da chave identificador|OPF.
    expect(
      input.styled.fontFaces.map((f) => f.family),
      direct.styled.fontFaces.map((f) => f.family),
    );

    final again = await source.chapter(1);
    expect(again.styleEpoch, isNot(input.styleEpoch));
  });

  test('summary é o do estilo atual', () async {
    await start();
    final direct = await directChapter(book, 2);
    final s = await source.summary(2);
    expect(s.styleHash, layoutStyleHash(direct.styled));
    expect(s.nodeCount, direct.document.tree.nodeCount);
  });

  test('restyle só de tema: colors da época antiga = remap(antigo, novo), '
      'inclusive ::before, ::first-line e o marcador', () async {
    await start();
    final old = await source.chapter(1);
    const theme = ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
      ),
    );
    expect(
      await source.restyle(theme, kLayoutTestEnvironment),
      RestyleKind.colorsOnly,
    );
    final before = await directChapter(book, 1);
    final after = await directChapter(book, 1, preferences: theme);
    final tree = before.document.tree;
    final colors = await source.colors(1, old.styleEpoch);
    expect(
      colors,
      ChapterColors.remap(before.styled, after.styled, tree: tree),
    );

    final newColors = ChapterColors.of(after.styled, tree: tree);
    final p = elementsNamed(tree, 'p').first;
    final li = elementsNamed(tree, 'li').first;
    for (final (node, kind) in [
      (p, PseudoElement.before),
      (p, PseudoElement.firstLine),
    ]) {
      final oldRef = before.styled.pseudoStyleOf(node, kind)!;
      final newRef = after.styled.pseudoStyleOf(node, kind)!;
      expect(
        colors.textColor(oldRef),
        newColors.textColor(newRef),
        reason: '$kind',
      );
    }
    // O marcador do `li` (estilo do próprio elemento).
    expect(
      colors.textColor(before.styled.elementStyles[li]),
      newColors.textColor(after.styled.elementStyles[li]),
    );
    // O tema mudou mesmo a cor de algo.
    expect(colors, isNot(old.colors));
  });

  test('restyle de métricas descarta as épocas anteriores', () async {
    await start();
    final old = await source.chapter(1);
    expect(
      await source.restyle(
        const ReaderPreferences(fontSize: Preference(1.5)),
        kLayoutTestEnvironment,
      ),
      RestyleKind.metrics,
    );
    expect(() => source.colors(1, old.styleEpoch), throwsStateError);
    final fresh = await source.chapter(1);
    expect(await source.colors(1, fresh.styleEpoch), fresh.colors);
  });

  test('stats, languages, nodeOfId, imageSizes, resource e digest', () async {
    await start();
    final stats = <int, ChapterStats>{};
    await for (final (i, s) in source.stats()) {
      expect(stats.containsKey(i), isFalse);
      stats[i] = s;
    }
    expect(stats.keys.toSet(), {0, 1, 2, 3, 4});
    for (var i = 0; i < 5; i++) {
      final d = await directChapter(book, i);
      _expectSameStats(stats[i]!, chapterStats(d.document, d.styled));
    }

    final d1 = await directChapter(book, 1);
    expect(
      await source.languages(1),
      documentLanguages(d1.document, bookLanguage: 'pt-BR'),
    );
    expect(await source.languages(1), containsAll(['fr', 'pt-BR']));

    final d2 = await directChapter(book, 2);
    final nota = await source.nodeOfId(2, 'nota');
    expect(nota, isNotNull);
    expect(nota, d2.document.tree.elementById('nota'));
    expect(await source.nodeOfId(2, 'nada'), isNull);

    expect(await source.imageSizes(['OEBPS/img.png', 'OEBPS/nada.png']), {
      'OEBPS/img.png': const ImageSize(3, 5),
      'OEBPS/nada.png': null,
    });
    expect(await source.resource('OEBPS/fonts/f.otf'), contractFont);
    expect(await source.resource('OEBPS/nada.otf'), isNull);
    // O digest vem do diretório central: o CRC dos bytes guardados
    // (ofuscados) e o tamanho, sem ler a fonte.
    final stored = deobfuscateIdpf(contractFont, _uuid);
    expect(
      await source.digest('OEBPS/fonts/f.otf'),
      '${crc32(stored).toRadixString(16).padLeft(8, '0')}-'
      '${contractFont.length}',
    );
    expect(await source.digest('OEBPS/nada.otf'), isNull);
  });

  test('restyle: tema → colorsOnly; fontSize → metrics; largura 448 → 800 '
      '→ metrics e font-size 30', () async {
    await start();
    await source.chapter(1);
    const dark = ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF000000, text: 0xFFFFFFFF, link: 0xFF00FF00),
      ),
    );
    expect(
      await source.restyle(dark, kLayoutTestEnvironment),
      RestyleKind.colorsOnly,
    );
    expect(
      await source.restyle(
        const ReaderPreferences(fontSize: Preference(2)),
        kLayoutTestEnvironment,
      ),
      RestyleKind.metrics,
    );
    expect(
      await source.restyle(ReaderPreferences.none, kLayoutTestEnvironment),
      RestyleKind.metrics,
    );
    await source.chapter(1);
    const wide = StyleEnvironment(pageWidth: 800, pageHeight: 624);
    expect(
      await source.restyle(ReaderPreferences.none, wide),
      RestyleKind.metrics,
    );
    final input = await source.chapter(1);
    final p = elementsNamed(input.document.tree, 'p').first;
    final size =
        input.styled.styles[input.styled.elementStyles[p]][PropertyId.fontSize];
    expect(size, isA<CssLength>());
    expect((size as CssLength).px, 30);
  });

  test('capítulo cujo arquivo falta → ResourceNotFoundException com o path', () async {
    final broken = await EpubBook.fromBytes(
      buildEpub({
        'OEBPS/content.opf': opf3(
          manifest:
              '<item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="b" href="b.xhtml" media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="a"/><itemref idref="b"/>',
        ),
        'OEBPS/a.xhtml': readerChapter('<p>a</p>'),
      }),
    );
    try {
      await start(from: broken);
      await expectLater(
        source.chapter(1),
        throwsA(
          isA<ResourceNotFoundException>().having(
            (e) => e.path,
            'path',
            'OEBPS/b.xhtml',
          ),
        ),
      );
      // A fonte segue utilizável.
      expect((await source.chapter(0)).document.path, 'OEBPS/a.xhtml');
      await expectLater(
        source.chapter(9),
        throwsA(isA<InvalidPositionException>()),
      );
    } finally {
      await broken.close();
    }
  });

  test('diagnósticos das caixas (position: absolute) chegam antes do '
      'capítulo, uma vez por livro', () async {
    await start();
    final input = await source.chapter(2);
    expect(input.boxes, isNotNull);
    bool unsupported(Diagnostic d) =>
        d.code == DiagnosticCodes.layoutUnsupported &&
        d.message.contains('absolute');
    expect(diagnostics.where(unsupported), hasLength(1));
    await source.chapter(2);
    expect(diagnostics.where(unsupported), hasLength(1));
  });

  test('fila: 10 background e um target → o target antes dos background '
      'restantes', () async {
    await start();
    final order = <String>[];
    final all = <Future<void>>[
      for (var i = 0; i < 10; i++)
        source
            .chapter(i % 5, priority: ChapterPriority.background)
            .then((_) => order.add('b$i')),
    ];
    all.add(source.chapter(3).then((_) => order.add('t')));
    await Future.wait(all);
    // O primeiro background já estava em execução.
    expect(order.indexOf('t'), 1);
    expect(order.where((e) => e.startsWith('b')), [
      for (var i = 0; i < 10; i++) 'b$i',
    ]);
  });

  test('focus({4}) rebaixa os target antigos: o pedido novo do 4 completa '
      'antes deles', () async {
    await start();
    final order = <String>[];
    final all = <Future<void>>[
      for (var i = 0; i < 3; i++)
        source.chapter(1).then((_) => order.add('c1-$i')),
      source
          .chapter(0, priority: ChapterPriority.prefetch)
          .then((_) => order.add('p0')),
    ];
    source.focus({4});
    all.add(source.chapter(4).then((_) => order.add('c4')));
    await Future.wait(all);
    // c1-0 já estava em execução; os outros dois do 1 viraram background
    // (depois até do prefetch), mas completam.
    expect(order, ['c1-0', 'c4', 'p0', 'c1-1', 'c1-2']);
  });

  test('queda durante um pedido: ele é repetido e entregue, 1 '
      'reader.workerRestarted; a 2ª queda do mesmo capítulo o deixa '
      'indisponível e o leitor segue', () async {
    await start();
    final first = await source.chapter(0);
    crash(source, true);
    final repeated = await source.chapter(1);
    expect(repeated.document.path, readerChapterPath(1));
    final after = await source.chapter(2);
    expect(after.document.path, readerChapterPath(2));
    // Época nova mesmo depois de recriar o worker.
    expect(after.styleEpoch, isNot(first.styleEpoch));
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerRestarted),
      hasLength(1),
    );
    // A paleta de uma época anterior à queda continua atendida.
    expect(await source.colors(0, first.styleEpoch), first.colors);

    // 2ª queda atribuída ao capítulo 1 (outro tipo de pedido): indisponível.
    crash(source, true);
    await expectLater(
      source.summary(1),
      throwsA(
        isA<WorkerFailedException>()
            .having((e) => e.fatal, 'fatal', false)
            .having((e) => e.message, 'message', 'chapter 1 unavailable'),
      ),
    );
    expect((await source.chapter(3)).document.path, readerChapterPath(3));
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerFailed),
      isEmpty,
    );
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerRestarted),
      hasLength(2),
    );
  });

  test('5 quedas sem culpado: a 5ª é fatal; o em voo, o da fila e os '
      'futuros falham fatal e colors dá a exceção do estado', () async {
    await start();
    final first = await source.chapter(0);
    for (var i = 0; i < 4; i++) {
      crash(source, false);
      // Espera a recriação: o pedido vai ao worker novo.
      await source.languages(0);
    }
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerFailed),
      isEmpty,
    );
    // Em voo, um pedido sem capítulo (a queda nele não tem culpado); na
    // fila, um capítulo.
    final inFlight = source.restyle(
      ReaderPreferences.none,
      kLayoutTestEnvironment,
    );
    final queued = source.chapter(3);
    crash(source, false);
    final pending = [inFlight, queued, source.chapter(2), source.summary(4)];
    for (final f in pending) {
      await expectLater(
        f,
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
        ),
      );
    }
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerFailed),
      hasLength(1),
    );
    await expectLater(
      source.colors(0, first.styleEpoch),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
      ),
    );
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerRestarted),
      hasLength(4),
    );
  });

  test('queda ociosa: o worker é recriado e nenhum pedido falha', () async {
    await start();
    await source.chapter(0);
    crash(source, false);
    expect((await source.chapter(1)).document.path, readerChapterPath(1));
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerRestarted),
      hasLength(1),
    );
  });

  for (final (name, css, inline, kind) in [
    (
      'folha',
      '@media (prefers-color-scheme: dark) { p { font-size: 40px } }',
      '',
      RestyleKind.metrics,
    ),
    (
      '<style> de um capítulo fora do LRU',
      '',
      '<style>@media (prefers-color-scheme: dark) { p { margin: 3em } }'
          '</style>',
      RestyleKind.metrics,
    ),
    (
      'livro sem prefers-color-scheme',
      'p{color:red}',
      '',
      RestyleKind.colorsOnly,
    ),
  ]) {
    test('queda ociosa e restyle de tema com colorScheme novo ($name) → '
        '${kind.name}', () async {
      final b = await readerBook(
        css: css,
        extra: {
          readerChapterPath(2): readerChapter(
            '<p>${wordsForLines(2)}</p>',
            head: inline,
          ),
        },
      );
      try {
        await start(from: b);
        await source.chapter(0);
        // O worker novo nasce sem nenhum casamento guardado.
        crash(source, false);
        const dark = ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF000000,
              text: 0xFFFFFFFF,
              link: 0xFF00FF00,
            ),
          ),
        );
        expect(
          await source.restyle(
            dark,
            const StyleEnvironment(
              pageWidth: 448,
              pageHeight: 624,
              colorScheme: ColorScheme.dark,
            ),
          ),
          kind,
        );
      } finally {
        await b.close();
      }
    });
  }

  test(
    'stats(): cancelar a assinatura tira da fila os pedidos pendentes',
    () async {
      await start();
      final first = Completer<void>();
      final sub = source.stats().listen((_) {
        if (!first.isCompleted) first.complete();
      });
      await first.future;
      await sub.cancel();
      expect((source as SupervisedChapterSource).queuedRequests, 0);
      expect((await source.chapter(0)).document.path, readerChapterPath(0));
    },
  );

  group('leitura e notas', () {
    int sent() => (source as SupervisedChapterSource).requestsSent;

    test('readings: chapter(1) emite o texto antes de o Future completar; '
        'reading(1) não faz pedido extra', () async {
      await start();
      final emitted = <ChapterReading>[];
      final sub = source.readings.listen(emitted.add);
      try {
        await source.chapter(1).then((_) {
          expect(emitted.map((r) => r.spine), [1]);
        });
        final before = sent();
        final r = await source.reading(1);
        expect(sent(), before);
        expect(identical(r, emitted.single), isTrue);
        expect(r.text.text, contains('Bonjour'));
        expect(r.links.entries, hasLength(1));
      } finally {
        await sub.cancel();
      }
    });

    test('reading(2) sem chapter(2): texto do capítulo 2, atrás de um '
        'target', () async {
      await start();
      final order = <String>[];
      final busy = source.chapter(0).then((_) => order.add('c0'));
      final reading = source.reading(2).then((r) {
        order.add('r2');
        return r;
      });
      final target = source.chapter(3).then((_) => order.add('c3'));
      await Future.wait([busy, reading, target]);
      expect(order, ['c0', 'c3', 'r2']);
      final r = await reading;
      expect(r.spine, 2);
      expect(r.text.text, contains('nota'));
    });

    test('restyle só de cor → o ChapterReading emitido é o mesmo objeto; '
        'fonte maior também (estrutura igual)', () async {
      await start();
      final emitted = <ChapterReading>[];
      final sub = source.readings.listen(emitted.add);
      try {
        await source.chapter(1);
        const theme = ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF101010,
              text: 0xFFEEEEEE,
              link: 0xFF88AAFF,
            ),
          ),
        );
        expect(
          await source.restyle(theme, kLayoutTestEnvironment),
          RestyleKind.colorsOnly,
        );
        await source.chapter(1);
        expect(emitted, hasLength(2));
        expect(identical(emitted[0], emitted[1]), isTrue);

        expect(
          await source.restyle(
            const ReaderPreferences(fontSize: Preference(1.5)),
            kLayoutTestEnvironment,
          ),
          RestyleKind.metrics,
        );
        // Depois de métricas, reading confere com o worker (sem cópia).
        final before = sent();
        expect(identical(await source.reading(1), emitted[0]), isTrue);
        expect(sent(), before + 1);
        await source.chapter(1);
        expect(identical(emitted.last, emitted[0]), isTrue);
      } finally {
        await sub.cancel();
      }
    });

    test('restyle que muda display refaz o texto', () async {
      final b = await readerBook(
        chapters: 1,
        css: '@media (min-width: 600px) { .w { display: none } }',
        body: (_) => '<p>a <span class="w">largo</span> b</p>',
      );
      try {
        await start(from: b);
        final first = await source.reading(0);
        expect(first.text.text, contains('largo'));
        expect(identical(source.peekReading(0), first), isTrue);
        expect(
          await source.restyle(
            ReaderPreferences.none,
            const StyleEnvironment(pageWidth: 800, pageHeight: 624),
          ),
          RestyleKind.metrics,
        );
        // Não conferido depois do restyle: peek não serve o velho.
        expect(source.peekReading(0), isNull);
        final wide = await source.reading(0);
        expect(identical(wide, first), isFalse);
        expect(wide.text.text, isNot(contains('largo')));
        expect(identical(source.peekReading(0), wide), isTrue);
      } finally {
        await b.close();
      }
    });

    test(
      'noteFragment (a): semântica, texto sem o número e sem Voltar',
      () async {
        final notes = await notesSemanticAside();
        try {
          await start(from: notes.book);
          final r1 = notes.named('cap1.xhtml', 'a').first;
          final f = await source.noteFragment(0, r1, callSuperscript: false);
          expect(f, isNotNull);
          expect(f!.detection, NoteDetection.semantic);
          expect(fragmentText(f), 'O rio foi desviado no século XIX.');
          expect(fragmentText(f), isNot(contains('Voltar')));
          expect(f.target.spineIndex, 0);
          expect(f.target.node, notes.byId('cap1.xhtml', 'n1'));
          expect(f.target.offset, 0);
          // A nota saiu do fluxo do capítulo.
          final reading = await source.reading(0);
          expect(reading.text.text, isNot(contains('desviado')));
        } finally {
          await notes.book.close();
        }
      },
    );

    for (final (name, css) in [
      ('display: none', 'aside { display: none }'),
      ('visibility: hidden', 'aside { visibility: hidden }'),
    ]) {
      test(
        'noteFragment: aside escondido pela editora ($name) aparece',
        () async {
          final b = await readerBook(
            chapters: 1,
            css: css,
            body: (_) =>
                '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
                '<aside epub:type="footnote" id="n1"><p>1. O rio foi desviado '
                'no século XIX. <a href="#r1">Voltar</a></p></aside>',
          );
          try {
            await start(from: b);
            final input = await source.chapter(0);
            final r1 = input.document.tree.elementById('r1')!;
            final f = await source.noteFragment(0, r1, callSuperscript: false);
            expect(fragmentText(f!), 'O rio foi desviado no século XIX.');
          } finally {
            await b.close();
          }
        },
      );
    }

    test('noteFragment (d): heurística em notas.xhtml', () async {
      final notes = await notesEpub2SeparateFile();
      try {
        await start(from: notes.book);
        final r1 = notes.named('cap1.xhtml', 'a').first;
        final f = await source.noteFragment(0, r1, callSuperscript: true);
        expect(f, isNotNull);
        expect(f!.detection, NoteDetection.heuristic);
        expect(f.target.spineIndex, 1);
        expect(f.target.node, notes.byId('notas.xhtml', 'n1'));
        expect(f.input.document.path, notesPath('notas.xhtml'));
        expect(fragmentText(f), 'Texto da nota.');
      } finally {
        await notes.book.close();
      }
    });

    test('noteFragment: sumário interno → null', () async {
      final notes = await notesFalsePositives();
      try {
        await start(from: notes.book);
        final t3 = notes.byId('cap1.xhtml', 't3');
        expect(
          await source.noteFragment(0, t3, callSuperscript: false),
          isNull,
        );
        // Elemento que não é link: null.
        final p = notes.named('cap1.xhtml', 'p').first;
        expect(await source.noteFragment(0, p, callSuperscript: true), isNull);
      } finally {
        await notes.book.close();
      }
    });

    test('noteFragment: alvo inexistente → null e um '
        'reading.linkTargetMissing por alvo', () async {
      final notes = await notesBook({
        'cap1.xhtml':
            '<p>Texto<sup><a href="notas.xhtml#nada" id="r1">1</a></sup> e'
            '<sup><a href="fora.xhtml#x" id="r2">2</a></sup>.</p>',
        'notas.xhtml': '<h1>Notas</h1><p id="n1">1. Nota.</p>',
      }, epub2: true);
      try {
        await start(from: notes.book);
        bool missing(Diagnostic d) =>
            d.code == DiagnosticCodes.readingLinkTargetMissing;
        final r1 = notes.byId('cap1.xhtml', 'r1');
        expect(await source.noteFragment(0, r1, callSuperscript: true), isNull);
        expect(await source.noteFragment(0, r1, callSuperscript: true), isNull);
        expect(diagnostics.where(missing), hasLength(1));
        // Fora do spine.
        final r2 = notes.byId('cap1.xhtml', 'r2');
        expect(await source.noteFragment(0, r2, callSuperscript: true), isNull);
        expect(diagnostics.where(missing), hasLength(2));
      } finally {
        await notes.book.close();
      }
    });

    test('duas notas heurísticas → um reading.noteHeuristic', () async {
      final notes = await notesEpub2SeparateFile();
      try {
        await start(from: notes.book);
        final [r1, r2, ...] = notes.named('cap1.xhtml', 'a');
        for (final call in [r1, r2]) {
          final f = await source.noteFragment(0, call, callSuperscript: true);
          expect(f?.detection, NoteDetection.heuristic);
        }
        final heuristic = diagnostics.where(
          (d) => d.code == DiagnosticCodes.readingNoteHeuristic,
        );
        expect(heuristic, hasLength(1));
        expect(heuristic.single.severity, DiagnosticSeverity.info);
      } finally {
        await notes.book.close();
      }
    });

    test('hm-notes pelo worker: as notas escondidas saem das caixas e do '
        'texto; o fragmento as mostra', () async {
      final b = await handmadeNotesBook();
      try {
        await start(from: b);
        final input = await source.chapter(0);
        final text = boxesText(input.document.tree, input.boxes!);
        expect(text, contains('O mapa antigo'));
        expect(text, isNot(contains('desviado')));
        expect(text, isNot(contains('pescadores')));
        final reading = await source.reading(0);
        expect(reading.text.text, isNot(contains('desviado')));
        expect(reading.links.hiddenNotes, hasLength(2));
        // A estimativa (stats) também sai sem as notas.
        final stats = await source.stats().firstWhere((e) => e.$1 == 0);
        final direct = await directChapter(b, 0);
        expect(
          stats.$2.blocks.length,
          lessThan(chapterStats(direct.document, direct.styled).blocks.length),
        );

        final r1 = input.document.tree.elementById('r1')!;
        final f = await source.noteFragment(0, r1, callSuperscript: true);
        expect(f!.detection, NoteDetection.semantic);
        expect(fragmentText(f), 'O rio foi desviado no século XIX.');
        // A paleta da época do fragmento é atendida.
        expect(
          await source.colors(f.target.spineIndex, f.input.styleEpoch),
          isNotNull,
        );
      } finally {
        await b.close();
      }
    });
  });

  group('lugares do sumário', () {
    Future<EpubBook> threeFiles() => tocBook(
      [
        for (var i = 0; i < 3; i++)
          '<p>ação</p><h2 id="a">A</h2><p>x</p><h2 id="b">B</h2>',
      ],
      toc: [
        for (var i = 0; i < 3; i++)
          tocItem('$i.a', 'ch$i.xhtml#a') + tocItem('$i.b', 'ch$i.xhtml#b'),
      ].join(),
    );

    test('chapter(0): saem antes de o Future completar, uma vez', () async {
      final b = await threeFiles();
      addTearDown(b.close);
      await start(from: b);
      final got = <TocPlaces>[];
      final s = source.tocPlaces.listen(got.add);
      addTearDown(s.cancel);
      await source.chapter(0).then((input) {
        expect(got.map((p) => p.spine), [0]);
        final places = got.single.places;
        final tree = input.document.tree;
        expect([tree.idOf(places[0]), tree.idOf(places[2])], ['a', 'b']);
        expect([places[1], places[3]], [0, 1]);
      });
      await source.chapter(0);
      await source.chapter(1);
      expect(got.map((p) => p.spine), [0, 1]);
    });

    test('busca cancelada com o pedido em voo: os lugares do arquivo que ela '
        'leu saem mesmo assim', () async {
      final b = await threeFiles();
      addTearDown(b.close);
      await start(from: b);
      final got = <int>[];
      final s = source.tocPlaces.listen((p) => got.add(p.spine));
      addTearDown(s.cancel);
      final sends = <WorkerRequest>[];
      (source as SupervisedChapterSource).onSendForTest = sends.add;
      final results = <ChapterSearchResult>[];
      final search = source
          .search('acao', const SearchOptions())
          .listen(results.add);
      expect(sends.single, isA<SearchRequest>());
      await search.cancel();
      // Um pedido que não lê capítulo nenhum: quando ele volta, o em voo já
      // voltou.
      await source.digest(readerStylePath);
      expect(sends, hasLength(2));
      expect(results, isEmpty);
      expect(got, [0]);
    });

    test('pedido que termina em erro: os lugares do arquivo que ele leu saem '
        'antes de ele falhar', () async {
      // A nota está no `ch9.xhtml`, que o spine tem e o zip não.
      final b = await EpubBook.fromBytes(
        buildEpub({
          readerChapterPath(0): readerChapter(
            '<p>Texto<sup><a id="r" href="ch9.xhtml#n">1</a></sup>.</p>',
          ),
          'OEBPS/nav.xhtml': readerChapter(
            '<nav epub:type="toc"><ol>${tocItem('1', 'ch0.xhtml')}</ol></nav>',
          ),
          'OEBPS/content.opf': opf3(
            manifest:
                '<item id="nav" href="nav.xhtml" properties="nav" '
                'media-type="application/xhtml+xml"/>'
                '<item id="a" href="ch0.xhtml" '
                'media-type="application/xhtml+xml"/>'
                '<item id="b" href="ch9.xhtml" '
                'media-type="application/xhtml+xml"/>',
            spine: '<itemref idref="a"/><itemref idref="b"/>',
          ),
        }),
      );
      addTearDown(b.close);
      final call = (await parseDocument(
        b,
        readerChapterPath(0),
      )).tree.elementById('r')!;
      await start(from: b);
      final got = <int>[];
      final s = source.tocPlaces.listen((p) => got.add(p.spine));
      addTearDown(s.cancel);
      Object? error;
      await source
          .noteFragment(0, call, callSuperscript: true)
          .then<void>(
            (_) {},
            onError: (Object e) {
              error = e;
              expect(got, [0]);
            },
          );
      expect(error, isA<ResourceNotFoundException>());
    });

    test('worker recriado: saem de novo, iguais', () async {
      final b = await threeFiles();
      addTearDown(b.close);
      await start(from: b);
      final got = <TocPlaces>[];
      final s = source.tocPlaces.listen(got.add);
      addTearDown(s.cancel);
      await source.chapter(0);
      crash(source, false);
      await source.chapter(0);
      expect(got.map((p) => p.spine), [0, 0]);
      expect(got.last.places, got.first.places);
    });

    test('dispose fecha o fluxo', () async {
      await start();
      final done = source.tocPlaces.drain<void>();
      await source.dispose();
      await done;
    });
  });

  group('fragmento de tabela', () {
    late EpubBook b;

    setUp(() async {
      b = await readerBook(
        chapters: 2,
        css:
            'table{color:#123456;border:2px solid #aa0000}'
            '.solta{float:right} .linha{display:inline-table}'
            '.bloco{display:block}',
        body: (_) =>
            '<p id="antes">Antes.</p>'
            '<table id="fora"><caption>Legenda</caption>'
            '<tr><td>um</td><td><table id="dentro"><tr><td>dois</td></tr>'
            '</table></td></tr></table>'
            '<table id="solta" class="solta"><tr><td>três</td></tr></table>'
            '<p><table id="linha" class="linha"><tr><td>quatro</td></tr>'
            '</table></p>'
            '<table id="bloco" class="bloco"><tr><td>cinco</td></tr></table>'
            '<p>Depois.</p>',
      );
    });

    tearDown(() => b.close());

    Future<int> node(String id) async =>
        (await source.chapter(0)).document.tree.elementById(id)!;

    test('só as caixas da tabela, com o estilo, a paleta e uma época '
        'próprios', () async {
      await start(from: b);
      final chapter = await source.chapter(0);
      final table = await node('fora');
      final f = (await source.tableFragment(0, table))!;
      final tree = f.document.tree;
      expect(boxesText(tree, f.boxes!), 'Legendaumdois');
      final root = f.boxes!.root;
      expect(root, isA<TableBox>());
      expect(root.node, table);
      // O estilo da raiz é o da tabela: a borda e a cor dela não se perdem.
      expect(root.style, chapter.styled.elementStyles[table]);
      _expectSameStyle(f.styled, chapter.styled);
      expect(f.colors, chapter.colors);
      expect(f.styleEpoch, isNot(chapter.styleEpoch));
      expect(await source.colors(0, f.styleEpoch), isNotNull);
    });

    test('aninhada: só a pedida; float e em linha saem como tabela', () async {
      await start(from: b);
      for (final (id, text) in [
        ('dentro', 'dois'),
        ('solta', 'três'),
        ('linha', 'quatro'),
      ]) {
        final table = await node(id);
        final f = (await source.tableFragment(0, table))!;
        expect(f.boxes!.root, isA<TableBox>(), reason: id);
        expect(f.boxes!.root.node, table, reason: id);
        expect(boxesText(f.document.tree, f.boxes!), text, reason: id);
      }
    });

    test('nó que não é tabela, ou fora da faixa → null', () async {
      await start(from: b);
      final tree = (await source.chapter(0)).document.tree;
      final p = tree.elementById('antes')!;
      for (final n in [
        p,
        p + 1, // o texto dele
        tree.elementById('bloco')!,
        0,
        -1,
        tree.nodeCount,
        1 << 40,
      ]) {
        expect(await source.tableFragment(0, n), isNull, reason: '$n');
      }
    });

    test('spine inválido → InvalidPositionException', () async {
      await start(from: b);
      for (final spine in [-1, 2]) {
        await expectLater(
          source.tableFragment(spine, 0),
          throwsA(isA<InvalidPositionException>()),
        );
      }
    });

    test('restyle no meio: o próximo pedido vem com o estilo novo', () async {
      await start(from: b);
      final table = await node('fora');
      final before = source.tableFragment(0, table);
      final kind = source.restyle(
        const ReaderPreferences(fontSize: Preference(2)),
        kLayoutTestEnvironment,
      );
      final old = (await before)!;
      expect(await kind, RestyleKind.metrics);
      final now = (await source.tableFragment(0, table))!;
      expect(now.styleEpoch, isNot(old.styleEpoch));
      final chapter = await source.chapter(0);
      _expectSameStyle(now.styled, chapter.styled);
      expect(await source.colors(0, now.styleEpoch), isNotNull);
    });

    test('worker cai durante o pedido: o pedido é refeito', () async {
      await start(from: b);
      final table = await node('fora');
      crash(source, true);
      final f = await source.tableFragment(0, table);
      expect(f!.boxes!.root.node, table);
    });

    test('fonte descartada → BookClosedException', () async {
      await start(from: b);
      final table = await node('fora');
      await source.dispose();
      await expectLater(
        source.tableFragment(0, table),
        throwsA(isA<BookClosedException>()),
      );
    });
  });

  group('busca', () {
    SupervisedChapterSource sup() => source as SupervisedChapterSource;

    /// Livro de [chapters] capítulos com `ação` nos de [withTerm].
    Future<EpubBook> searchBook({
      int chapters = 3,
      Set<int> withTerm = const {0, 2},
    }) => readerBook(
      chapters: chapters,
      body: (i) => withTerm.contains(i)
          ? '<p>A ação começa aqui.</p><p>${wordsForLines(2)}</p>'
          : '<p>Nada por aqui.</p><p>${wordsForLines(2)}</p>',
    );

    Future<List<ChapterSearchResult>> all(
      String query, [
      SearchOptions options = const SearchOptions(),
    ]) => source.search(query, options).toList();

    test('depois de stats(), "acao" emite [0, 1, 2] com [1, 0, 1] '
        'casamentos, em ordem de spine', () async {
      final b = await searchBook();
      try {
        await start(from: b);
        await source.stats().drain<void>();
        final results = await all('acao');
        expect(results.map((r) => r.spine), [0, 1, 2]);
        expect(results.map((r) => r.matches.length), [1, 0, 1]);
        expect(results.map((r) => r.token).toSet(), hasLength(1));
        final m = results.first.matches.single;
        expect(m.excerpt.substring(m.matchStart, m.matchEnd), 'ação');
        // Sem stats(): o texto é montado sob demanda, mesmo resultado.
        final again = await all('AÇÃO');
        expect(again.map((r) => r.matches.length), [1, 0, 1]);
        expect(again.first.token, isNot(results.first.token));
        // Com acentos considerados, "acao" não acha.
        final strict = await all(
          'acao',
          const SearchOptions(matchDiacritics: true),
        );
        expect(strict.map((r) => r.matches.length), [0, 0, 0]);
        // O limite por capítulo é maxResults + 1.
        final words = await all('aaaa', const SearchOptions(maxResults: 3));
        expect(words.map((r) => r.matches.length), [4, 4, 4]);
        expect(words.every((r) => r.more), isTrue);
      } finally {
        await b.close();
      }
    });

    test('queda durante o SearchRequest do spine 0: ele é repetido, com o '
        'casamento, e a emissão segue [0, 1, 2]', () async {
      final b = await searchBook();
      try {
        await start(from: b);
        final sends = <int>[];
        sup().onSendForTest = (request) {
          if (request is SearchRequest) sends.add(request.spine);
        };
        // O worker cai ao receber o 1º pedido da busca (o do spine 0).
        sup().crashForTest(duringRequest: true);
        final results = await all('acao');
        expect(results.map((r) => r.spine), [0, 1, 2]);
        expect(results.map((r) => r.matches.length), [1, 0, 1]);
        expect(sends, [0, 0, 1, 2]);
        expect(results.any((r) => r.failed), isFalse);
        expect(
          diagnostics.where(
            (d) => d.code == DiagnosticCodes.readerWorkerRestarted,
          ),
          hasLength(1),
        );
      } finally {
        await b.close();
      }
    });

    test('capítulo ilegível: vazio e `failed` na busca e nas citações; os '
        'outros, não (#40)', () async {
      final b = await readerBook(
        limits: const ZipLimits(maxContentDocumentSize: 8 << 10),
        body: (i) => '<p>A ação. ${wordsForLines(i == 1 ? 320 : 2)}</p>',
      );
      try {
        await start(from: b);
        // Na 2ª vez, o capítulo já está indisponível na sessão.
        for (var round = 0; round < 2; round++) {
          final found = await all('acao');
          expect(found.map((r) => r.matches.length), [1, 0, 1]);
          expect(found.map((r) => r.failed), [false, true, false]);
          final quotes = await source.matchQuotes({
            for (var i = 0; i < 3; i++) i: [QuoteQuery(TextQuote('ação'))],
          }).toList();
          expect(
            {for (final r in quotes) r.spine: r.failed},
            {0: false, 1: true, 2: false},
          );
        }
      } finally {
        await b.close();
      }
    });

    test('queda fatal durante a busca (5ª sem culpado): addError e '
        'fecha', () async {
      final b = await searchBook(chapters: 5);
      try {
        await start(from: b);
        await spendIdleBudget();
        var armed = false;
        sup().onSendForTest = (request) {
          if (request is SearchRequest && !armed) {
            armed = true;
            // O próximo enviado é o restyle (target, à frente da busca):
            // a queda nele não tem culpado e é a 5ª.
            source
                .restyle(ReaderPreferences.none, kLayoutTestEnvironment)
                .ignore();
            sup().crashForTest(duringRequest: true);
          }
        };
        final events = <Object>[];
        final done = Completer<void>();
        source
            .search('acao', const SearchOptions())
            .listen(events.add, onError: events.add, onDone: done.complete);
        await done.future;
        expect(events.last, isA<WorkerFailedException>());
        expect(events.whereType<WorkerFailedException>(), hasLength(1));
      } finally {
        await b.close();
      }
    });

    test('cancelar depois do primeiro resultado: fila sem pedidos, nenhum '
        'evento depois, a resposta em voo descartada', () async {
      final b = await searchBook(
        chapters: 30,
        withTerm: {for (var i = 0; i < 30; i++) i},
      );
      try {
        await start(from: b);
        final events = <int>[];
        final first = Completer<void>();
        late StreamSubscription<ChapterSearchResult> s;
        s = source.search('acao', const SearchOptions()).listen((r) {
          events.add(r.spine);
          if (!first.isCompleted) first.complete();
        });
        await first.future;
        await s.cancel();
        expect(sup().queuedRequests, 0);
        // Um pedido depois do em voo: quando ele volta, o em voo já voltou.
        expect((await source.chapter(0)).document.path, readerChapterPath(0));
        await pumpEventQueue();
        expect(events, [0]);
      } finally {
        await b.close();
      }
    });

    test('busca nova com a anterior ainda na fila: cada uma com o seu token '
        'e sem resultados repetidos', () async {
      final b = await searchBook(chapters: 6, withTerm: {1, 4});
      try {
        await start(from: b);
        final first = source.search('acao', const SearchOptions()).toList();
        final second = source.search('nada', const SearchOptions()).toList();
        final a = await first;
        final c = await second;
        expect(a.map((r) => r.spine), [0, 1, 2, 3, 4, 5]);
        expect(c.map((r) => r.spine), [0, 1, 2, 3, 4, 5]);
        expect(a.map((r) => r.matches.length), [0, 1, 0, 0, 1, 0]);
        expect(c.map((r) => r.matches.length), [1, 0, 1, 1, 0, 1]);
        expect(a.first.token, isNot(c.first.token));
      } finally {
        await b.close();
      }
    });

    test('chapter(5) com 30 SearchRequest na fila: no máximo 1 busca entre o '
        'pedido e o envio; o ChapterTiming tem priority target', () async {
      final b = await searchBook(chapters: 30);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final timings = <ChapterTiming>[];
        final t = sup().timings.listen(timings.add);
        final search = source.search('acao', const SearchOptions()).toList();
        expect(sup().queuedRequests, greaterThanOrEqualTo(29));
        final mark = sends.length;
        final input = await source.chapter(5);
        final at = sends.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(at, greaterThanOrEqualTo(mark));
        expect(
          sends.sublist(mark, at).whereType<SearchRequest>().length,
          lessThanOrEqualTo(1),
        );
        final timing = timings.singleWhere(
          (x) => x.styleEpoch == input.styleEpoch,
        );
        expect(timing.priority, ChapterPriority.target);
        expect(timing.queueMicros, greaterThanOrEqualTo(0));
        expect((await search).map((r) => r.spine), [
          for (var i = 0; i < 30; i++) i,
        ]);
        await t.cancel();
      } finally {
        await b.close();
      }
    });

    test('chapter(5, background) com 30 SearchRequest na fila: no máximo 1 '
        'busca entre o pedido e o envio; as buscas mantêm a ordem', () async {
      final b = await searchBook(chapters: 30);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final timings = <ChapterTiming>[];
        final t = sup().timings.listen(timings.add);
        final search = source.search('acao', const SearchOptions()).toList();
        expect(sup().queuedRequests, greaterThanOrEqualTo(29));
        final mark = sends.length;
        final input = await source.chapter(
          5,
          priority: ChapterPriority.background,
        );
        final at = sends.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(at, greaterThanOrEqualTo(mark));
        expect(
          sends.sublist(mark, at).whereType<SearchRequest>().length,
          lessThanOrEqualTo(1),
        );
        final timing = timings.singleWhere(
          (x) => x.styleEpoch == input.styleEpoch,
        );
        expect(timing.priority, ChapterPriority.background);
        expect((await search).map((r) => r.spine), [
          for (var i = 0; i < 30; i++) i,
        ]);
        expect(sends.whereType<SearchRequest>().map((r) => r.spine), [
          for (var i = 0; i < 30; i++) i,
        ]);
        await t.cancel();
      } finally {
        await b.close();
      }
    });

    test('busca na fila: chapter background saem na ordem de pedido, depois '
        'dos target rebaixados pelo focus e antes das buscas', () async {
      final b = await searchBook(chapters: 30);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final search = source.search('acao', const SearchOptions()).toList();
        final mark = sends.length;
        final chapters = <Future<void>>[source.chapter(1), source.chapter(2)];
        source.focus({9});
        chapters
          ..add(source.chapter(7, priority: ChapterPriority.background))
          ..add(source.chapter(8, priority: ChapterPriority.background));
        await Future.wait(chapters);
        final order = sends
            .sublist(mark)
            .whereType<ChapterRequest>()
            .map((r) => r.spine)
            .toList();
        expect(order, [1, 2, 7, 8]);
        final last = sends.indexWhere(
          (r) => r is ChapterRequest && r.spine == 8,
        );
        expect(
          sends.sublist(mark, last).whereType<SearchRequest>().length,
          lessThanOrEqualTo(1),
        );
        expect((await search).map((r) => r.spine), [
          for (var i = 0; i < 30; i++) i,
        ]);
      } finally {
        await b.close();
      }
    });

    // Regressão, não reprodução: passa também sem o chapter background à
    // frente; guarda que o cancelamento não perde o capítulo reordenado.
    test('regressão: busca cancelada com chapter background à frente: o '
        'capítulo completa e a fila esvazia', () async {
      final b = await searchBook(chapters: 30);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final sub = source.search('acao', const SearchOptions()).listen((_) {});
        final chapter = source.chapter(5, priority: ChapterPriority.background);
        // Controle positivo: o capítulo entrou na fila junto com as buscas.
        expect(sup().queuedRequests, greaterThanOrEqualTo(30));
        await sub.cancel();
        final input = await chapter;
        expect(input.document.path, readerChapterPath(5));
        expect(sup().queuedRequests, 0);
        expect(sends.whereType<SearchRequest>().length, lessThanOrEqualTo(2));
      } finally {
        await b.close();
      }
    });

    test('chapter(5, background) com 30 StatsRequest na fila: no máximo 1 '
        'StatsRequest entre o pedido e o envio', () async {
      final b = await searchBook(chapters: 30);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final stats = source.stats().toList();
        expect(sup().queuedRequests, greaterThanOrEqualTo(29));
        final mark = sends.length;
        await source.chapter(5, priority: ChapterPriority.background);
        final at = sends.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(at, greaterThanOrEqualTo(mark));
        expect(
          sends.sublist(mark, at).whereType<StatsRequest>().length,
          lessThanOrEqualTo(1),
        );
        expect((await stats).map((e) => e.$1).toSet(), {
          for (var i = 0; i < 30; i++) i,
        });
      } finally {
        await b.close();
      }
    });

    test('stats(), search() e chapter background: o capítulo sai primeiro, '
        'as buscas continuam à frente das estatísticas', () async {
      final b = await searchBook(chapters: 10);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final stats = source.stats().drain<void>();
        final search = source.search('acao', const SearchOptions()).toList();
        final mark = sends.length;
        final chapter = source.chapter(5, priority: ChapterPriority.background);
        await Future.wait([stats, search, chapter]);
        final rest = sends.sublist(mark);
        final at = rest.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(rest.take(at).length, lessThanOrEqualTo(1));
        final lastSearch = rest.lastIndexWhere((r) => r is SearchRequest);
        final firstStats = rest.indexWhere((r) => r is StatsRequest);
        expect(firstStats, greaterThan(lastSearch));
        expect((await search).map((r) => r.spine), [
          for (var i = 0; i < 10; i++) i,
        ]);
      } finally {
        await b.close();
      }
    });

    test('stats() e logo depois search(): o primeiro SearchRequest sai antes '
        'do segundo StatsRequest', () async {
      final b = await searchBook(chapters: 5);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final stats = source.stats().drain<void>();
        final search = source.search('acao', const SearchOptions()).toList();
        await Future.wait([stats, search]);
        final firstSearch = sends.indexWhere((r) => r is SearchRequest);
        final secondStats = sends.indexed
            .where((e) => e.$2 is StatsRequest)
            .elementAt(1)
            .$1;
        expect(firstSearch, lessThan(secondStats));
        expect((await search).map((r) => r.matches.length), [1, 0, 1, 0, 0]);
      } finally {
        await b.close();
      }
    });

    test('restyle de métricas no meio da busca: os mesmos casamentos, sem '
        'repetidos', () async {
      final b = await searchBook(chapters: 6, withTerm: {0, 2, 3, 5});
      try {
        await start(from: b);
        await source.stats().drain<void>();
        final baseline = await all('acao');
        final restyled = Completer<RestyleKind>();
        final results = <ChapterSearchResult>[];
        await source.search('acao', const SearchOptions()).forEach((r) {
          results.add(r);
          if (!restyled.isCompleted) {
            restyled.complete(
              source.restyle(
                const ReaderPreferences(fontSize: Preference(1.5)),
                kLayoutTestEnvironment,
              ),
            );
          }
        });
        expect(await restyled.future, RestyleKind.metrics);
        expect(results.map((r) => r.spine), [0, 1, 2, 3, 4, 5]);
        for (var i = 0; i < 6; i++) {
          expect(results[i].matches, baseline[i].matches);
        }
      } finally {
        await b.close();
      }
    });

    test('dispose no meio da busca: BookClosedException e fecha', () async {
      final b = await searchBook(chapters: 10);
      try {
        await start(from: b);
        final events = <Object>[];
        final done = Completer<void>();
        source
            .search('acao', const SearchOptions())
            .listen(events.add, onError: events.add, onDone: done.complete);
        await source.dispose();
        await done.future;
        expect(events.whereType<BookClosedException>(), hasLength(1));
      } finally {
        await b.close();
      }
    });

    test('nota oculta (aside semântico) não é achada', () async {
      final notes = await notesSemanticAside();
      try {
        await start(from: notes.book);
        final results = await all('desviado');
        expect(results.map((r) => r.matches.length), [0]);
      } finally {
        await notes.book.close();
      }
    });

    test('nota de fim no fluxo é achada', () async {
      final notes = await notesEndnotesFile();
      try {
        await start(from: notes.book);
        final results = await all('outra');
        expect(results.map((r) => r.matches.length), [0, 1]);
      } finally {
        await notes.book.close();
      }
    });

    test('volta numérica em sobrescrito em notas.xhtml não é chamada: o '
        'capítulo fica só com noteRef, as notas ganham noteBody', () async {
      final notes = await notesBook({
        'cap1.xhtml':
            '<h1>Capítulo 1</h1>'
            '<p>Texto<sup><a href="notas.xhtml#n1" id="r1">1</a></sup> e '
            'mais.</p>',
        'notas.xhtml':
            '<h1>Notas</h1>'
            '<p id="n1"><sup><a href="cap1.xhtml#r1">1</a></sup> Texto da '
            'nota.</p>',
      }, epub2: true);
      try {
        await start(from: notes.book);
        List<String> roles(ChapterReading r, TextRole role) => [
          for (final x in r.text.roles)
            if (x.role == role) r.text.text.substring(x.start, x.end),
        ];
        final before = await source.reading(0);
        expect(roles(before, TextRole.noteRef), ['1']);
        expect(roles(before, TextRole.noteBody), isEmpty);
        await source.reading(1);
        await source.stats().drain<void>();
        final cap = await source.reading(0);
        expect(roles(cap, TextRole.noteBody), isEmpty);
        expect(roles(cap, TextRole.noteRef), ['1']);
        final notas = await source.reading(1);
        expect(roles(notas, TextRole.noteBody), ['1 Texto da nota.']);
        expect(roles(notas, TextRole.backlink), ['1']);
      } finally {
        await notes.book.close();
      }
    });

    test('EPUB 2 com notas.xhtml: antes do stats() o texto das notas não tem '
        'noteBody; o stats() empurra uma versão nova com noteBody e '
        'backlink', () async {
      final notes = await notesEpub2SeparateFile();
      try {
        await start(from: notes.book);
        bool has(ChapterReading r, TextRole role) =>
            r.text.roles.any((x) => x.role == role);
        final before = await source.reading(1);
        expect(has(before, TextRole.noteBody), isFalse);
        final pushed = <ChapterReading>[];
        final s = source.readings.listen(pushed.add);
        await source.stats().drain<void>();
        await s.cancel();
        expect(pushed.map((r) => r.spine), [1]);
        final after = pushed.single;
        expect(identical(source.peekReading(1), after), isTrue);
        expect(has(after, TextRole.noteBody), isTrue);
        final text = after.text.text;
        final body = after.text.roles.firstWhere(
          (x) => x.role == TextRole.noteBody,
        );
        expect(text.substring(body.start, body.end), contains('Texto da nota'));
        final back = after.text.roles.firstWhere(
          (x) => x.role == TextRole.backlink,
        );
        expect(text.substring(back.start, back.end), '↩');
        // O reading seguinte não copia de novo.
        final sentBefore = sup().requestsSent;
        expect(identical(await source.reading(1), after), isTrue);
        expect(sup().requestsSent, sentBefore);
      } finally {
        await notes.book.close();
      }
    });
  });

  group('citações', () {
    SupervisedChapterSource sup() => source as SupervisedChapterSource;

    /// Livro de [chapters] capítulos com `ação` nos de [withTerm].
    Future<EpubBook> quoteBook({
      int chapters = 3,
      Set<int> withTerm = const {0, 2},
    }) => readerBook(
      chapters: chapters,
      body: (i) => withTerm.contains(i)
          ? '<p>A ação começa aqui.</p><p>Depois vem o resto.</p>'
                '<p>${wordsForLines(2)}</p>'
          : '<p>Nada por aqui.</p><p>${wordsForLines(2)}</p>',
    );

    test('{0: [q0], 2: [q2a, q2b]}: 2 resultados com 1 e 2 casamentos, '
        'um token, e fecha', () async {
      final b = await quoteBook();
      try {
        await start(from: b);
        final results = await source.matchQuotes({
          0: [QuoteQuery(TextQuote('ação'))],
          2: [
            QuoteQuery(TextQuote('começa')),
            QuoteQuery(TextQuote('não existe no livro')),
          ],
        }).toList();
        expect(results.map((r) => r.spine).toSet(), {0, 2});
        final bySpine = {for (final r in results) r.spine: r};
        expect(bySpine[0]!.matches, hasLength(1));
        expect(bySpine[2]!.matches, hasLength(2));
        expect(results.map((r) => r.token).toSet(), hasLength(1));
        final m = bySpine[0]!.matches.single!;
        expect(m.exact, isFalse);
        expect(m.folded, isFalse);
        final text = (await source.reading(0)).text;
        expect(text.textBetween(m.start, m.end), 'ação');
        expect(bySpine[2]!.matches.first, isNotNull);
        expect(bySpine[2]!.matches.last, isNull);
        // Mapa vazio: fecha sem emitir.
        expect(await source.matchQuotes({}).toList(), isEmpty);
      } finally {
        await b.close();
      }
    });

    test('citação que atravessa parágrafos é achada', () async {
      final b = await quoteBook();
      try {
        await start(from: b);
        final results = await source.matchQuotes({
          0: [QuoteQuery(TextQuote('começa aqui. Depois vem'))],
        }).toList();
        final m = results.single.matches.single;
        expect(m, isNotNull);
        expect(m!.folded, isFalse);
        final text = (await source.reading(0)).text;
        final found = text.textBetween(m.start, m.end);
        expect(found, startsWith('começa aqui.'));
        expect(found, endsWith('Depois vem'));
        expect(m.start.spineIndex, 0);
        expect(m.end.spineIndex, 0);
      } finally {
        await b.close();
      }
    });

    test('chapter(5) com 30 capítulos × 20 citações na fila: no máximo 1 '
        'QuoteRequest entre o pedido e o envio; o ChapterTiming tem '
        'priority target', () async {
      final b = await quoteBook(
        chapters: 30,
        withTerm: {for (var i = 0; i < 30; i++) i},
      );
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final timings = <ChapterTiming>[];
        final t = sup().timings.listen(timings.add);
        final batch = source.matchQuotes({
          for (var s = 0; s < 30; s++)
            s: [
              for (var q = 0; q < 20; q++)
                QuoteQuery(TextQuote(q.isEven ? 'ação' : 'Depois vem')),
            ],
        }).toList();
        expect(sup().queuedRequests, greaterThanOrEqualTo(29));
        final mark = sends.length;
        final input = await source.chapter(5);
        final at = sends.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(at, greaterThanOrEqualTo(mark));
        expect(
          sends.sublist(mark, at).whereType<QuoteRequest>().length,
          lessThanOrEqualTo(1),
        );
        final timing = timings.singleWhere(
          (x) => x.styleEpoch == input.styleEpoch,
        );
        expect(timing.priority, ChapterPriority.target);
        final results = await batch;
        expect(results.map((r) => r.spine).toSet(), {
          for (var i = 0; i < 30; i++) i,
        });
        expect(
          results.every(
            (r) => r.matches.length == 20 && !r.matches.contains(null),
          ),
          isTrue,
        );
        // Um pedido por capítulo, com todas as citações dele.
        final quotes = sends.whereType<QuoteRequest>().toList();
        expect(quotes, hasLength(30));
        expect(quotes.every((r) => r.queries?.length == 20), isTrue);
        await t.cancel();
      } finally {
        await b.close();
      }
    });

    test('a mesma lista em 30 capítulos (etapa C): as 50 citações cruzam '
        'o canal uma vez, não 30', () async {
      final b = await quoteBook(
        chapters: 30,
        withTerm: {for (var i = 0; i < 30; i++) i},
      );
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final shared = [
          for (var q = 0; q < 50; q++)
            QuoteQuery(TextQuote(q.isEven ? 'ação' : 'Depois vem')),
        ];
        final results = await source.matchQuotes({
          for (var s = 0; s < 30; s++) s: shared,
        }).toList();
        expect(results, hasLength(30));
        expect(
          results.every(
            (r) => r.matches.length == 50 && !r.matches.contains(null),
          ),
          isTrue,
        );
        final quotes = sends.whereType<QuoteRequest>().toList();
        expect(quotes, hasLength(30));
        expect(quotes.fold<int>(0, (n, r) => n + (r.queries?.length ?? 0)), 50);
      } finally {
        await b.close();
      }
    });

    /// Soma das consultas que cruzaram o canal em [sends].
    int sentQuotes(List<WorkerRequest> sends) => sends
        .whereType<QuoteRequest>()
        .fold(0, (n, r) => n + (r.queries?.length ?? 0));

    test('queda no pedido que registra o conjunto: o primeiro pedido no '
        'worker novo leva as consultas de novo e os outros casam', () async {
      final b = await quoteBook(chapters: 5, withTerm: {0, 1, 2, 3, 4});
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        // Fila vazia: o worker cai ao receber o 1º pedido do lote, o que
        // registra o conjunto.
        sup().crashForTest(duringRequest: true);
        final shared = [
          QuoteQuery(TextQuote('ação')),
          QuoteQuery(TextQuote('Depois vem')),
        ];
        final results = await source.matchQuotes({
          for (var s = 0; s < 5; s++) s: shared,
        }).toList();
        final got = {for (final r in results) r.spine: r};
        expect(got.keys.toSet(), {0, 1, 2, 3, 4});
        // O pedido em que o worker caiu é repetido e casa também.
        for (final s in got.keys) {
          expect(got[s]!.matches, everyElement(isNotNull), reason: '$s');
        }
        final quotes = sends.whereType<QuoteRequest>().toList();
        expect(quotes, hasLength(6));
        // Registro no worker que caiu e de novo no recriado, pelo repetido.
        expect(quotes[1].spine, quotes[0].spine);
        expect(quotes[0].queries, hasLength(2));
        expect(quotes[1].queries, hasLength(2));
        expect(quotes.skip(2).map((r) => r.queries), everyElement(isNull));
        expect(
          diagnostics.where(
            (d) => d.code == DiagnosticCodes.readerWorkerRestarted,
          ),
          hasLength(1),
        );
      } finally {
        await b.close();
      }
    });

    test('queda num pedido que só referencia o conjunto: o worker novo o '
        'recebe de novo antes de qualquer referência', () async {
      final b = await quoteBook(chapters: 6, withTerm: {0, 1, 2, 3, 4, 5});
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        var n = 0;
        sup().onSendForTest = (request) {
          sends.add(request);
          // O 2º pedido (só referência) é o que derruba o worker no 3º.
          if (request is QuoteRequest && ++n == 2) {
            sup().crashForTest(duringRequest: true);
          }
        };
        final shared = [QuoteQuery(TextQuote('ação'))];
        final results = await source.matchQuotes({
          for (var s = 0; s < 6; s++) s: shared,
        }).toList();
        final quotes = sends.whereType<QuoteRequest>().toList();
        expect(quotes, hasLength(7));
        expect(quotes.map((r) => r.queries != null), [
          true,
          false,
          false, // o worker cai ao receber este
          true, // worker novo: o repetido registra de novo
          false,
          false,
          false,
        ]);
        expect(quotes[3].spine, quotes[2].spine);
        final got = {for (final r in results) r.spine: r};
        expect(got.keys.toSet(), {0, 1, 2, 3, 4, 5});
        for (final s in got.keys) {
          expect(got[s]!.matches.single, isNotNull, reason: '$s');
        }
      } finally {
        await b.close();
      }
    });

    test(
      'lotes seguidos com conjuntos diferentes (citação nova e citação '
      'removida): cada lote casa as suas, cada conjunto cruza uma vez',
      () async {
        final b = await quoteBook(chapters: 4, withTerm: {0, 2});
        try {
          await start(from: b);
          final sends = <WorkerRequest>[];
          sup().onSendForTest = sends.add;
          // A mesma lista do chamador, mudada entre os lotes.
          final shared = [QuoteQuery(TextQuote('ação'))];
          final first = await source.matchQuotes({
            for (var s = 0; s < 4; s++) s: shared,
          }).toList();
          shared.add(QuoteQuery(TextQuote('Nada por aqui')));
          final second = await source.matchQuotes({
            for (var s = 0; s < 4; s++) s: shared,
          }).toList();
          shared.removeAt(0);
          final third = await source.matchQuotes({
            for (var s = 0; s < 4; s++) s: shared,
          }).toList();
          Map<int, List<bool>> found(List<ChapterQuoteResult> rs) => {
            for (final r in rs) r.spine: [for (final m in r.matches) m != null],
          };
          expect(found(first), {
            0: [true],
            1: [false],
            2: [true],
            3: [false],
          });
          expect(found(second), {
            0: [true, false],
            1: [false, true],
            2: [true, false],
            3: [false, true],
          });
          expect(found(third), {
            0: [false],
            1: [true],
            2: [false],
            3: [true],
          });
          expect(sentQuotes(sends), 1 + 2 + 1);
        } finally {
          await b.close();
        }
      },
    );

    test('dois lotes com conjuntos ao mesmo tempo, um cancelado no meio: o '
        'outro casa as suas, idêntico a sozinho', () async {
      final b = await quoteBook(chapters: 8, withTerm: {0, 2, 3, 7});
      try {
        await start(from: b);
        final a = [QuoteQuery(TextQuote('ação'))];
        final n = [
          QuoteQuery(TextQuote('Nada')),
          QuoteQuery(TextQuote('por aqui')),
        ];
        List<List<bool>> bySpine(List<ChapterQuoteResult> rs) {
          final sorted = [...rs]..sort((x, y) => x.spine.compareTo(y.spine));
          return [
            for (final r in sorted) [for (final m in r.matches) m != null],
          ];
        }

        final alone = bySpine(
          await source.matchQuotes({for (var s = 0; s < 8; s++) s: n}).toList(),
        );
        final first = Completer<void>();
        final cancelled = <int>[];
        late StreamSubscription<ChapterQuoteResult> sub;
        sub = source.matchQuotes({for (var s = 0; s < 8; s++) s: a}).listen((
          r,
        ) {
          cancelled.add(r.spine);
          if (!first.isCompleted) first.complete();
        });
        final other = source.matchQuotes({
          for (var s = 0; s < 8; s++) s: n,
        }).toList();
        await first.future;
        await sub.cancel();
        expect(bySpine(await other), alone);
        expect(alone, [
          for (var s = 0; s < 8; s++)
            {0, 2, 3, 7}.contains(s) ? [false, false] : [true, true],
        ]);
        await pumpEventQueue();
        expect(cancelled, hasLength(1));
        // Depois do cancelado, o conjunto dele não atrapalha um lote novo.
        expect(
          bySpine(
            await source.matchQuotes({
              for (var s = 0; s < 8; s++) s: a,
            }).toList(),
          ),
          [
            for (var s = 0; s < 8; s++)
              [
                {0, 2, 3, 7}.contains(s),
              ],
          ],
        );
      } finally {
        await b.close();
      }
    });

    test('dois livros abertos, conjuntos de mesmo número: cada worker casa '
        'as citações do seu livro', () async {
      final b1 = await quoteBook(chapters: 3, withTerm: {0});
      final b2 = await quoteBook(chapters: 3, withTerm: {1, 2});
      final first = await start(from: b1);
      final second = await open(
        b2,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      );
      try {
        final shared = [QuoteQuery(TextQuote('ação'))];
        Future<List<bool>> run(ChapterSource s) async {
          final rs = await s.matchQuotes({
            for (var i = 0; i < 3; i++) i: shared,
          }).toList();
          rs.sort((x, y) => x.spine.compareTo(y.spine));
          return [for (final r in rs) r.matches.single != null];
        }

        final both = await Future.wait([run(first), run(second)]);
        expect(both[0], [true, false, false]);
        expect(both[1], [false, true, true]);
        // O primeiro livro fechado: o segundo segue casando.
        await first.dispose();
        expect(await run(second), [false, true, true]);
      } finally {
        await second.dispose();
        await b1.close();
        await b2.close();
      }
    });

    test('chapter(5, background) com 30 QuoteRequest na fila: no máximo 1 '
        'QuoteRequest entre o pedido e o envio', () async {
      final b = await quoteBook(
        chapters: 30,
        withTerm: {for (var i = 0; i < 30; i++) i},
      );
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final batch = source.matchQuotes({
          for (var s = 0; s < 30; s++) s: [QuoteQuery(TextQuote('ação'))],
        }).toList();
        expect(sup().queuedRequests, greaterThanOrEqualTo(29));
        final mark = sends.length;
        await source.chapter(5, priority: ChapterPriority.background);
        final at = sends.indexWhere((r) => r is ChapterRequest && r.spine == 5);
        expect(at, greaterThanOrEqualTo(mark));
        expect(
          sends.sublist(mark, at).whereType<QuoteRequest>().length,
          lessThanOrEqualTo(1),
        );
        expect((await batch).map((r) => r.spine).toSet(), {
          for (var i = 0; i < 30; i++) i,
        });
        expect(sends.whereType<QuoteRequest>(), hasLength(30));
      } finally {
        await b.close();
      }
    });

    test('à frente das estatísticas: stats() e logo depois matchQuotes(): o '
        'primeiro QuoteRequest sai antes do segundo StatsRequest', () async {
      final b = await quoteBook(chapters: 5);
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final stats = source.stats().drain<void>();
        final batch = source.matchQuotes({
          for (var s = 0; s < 5; s++) s: [QuoteQuery(TextQuote('ação'))],
        }).toList();
        await Future.wait([stats, batch]);
        final firstQuote = sends.indexWhere((r) => r is QuoteRequest);
        final secondStats = sends.indexed
            .where((e) => e.$2 is StatsRequest)
            .elementAt(1)
            .$1;
        expect(firstQuote, lessThan(secondStats));
      } finally {
        await b.close();
      }
    });

    test('cancelar depois do primeiro resultado: fila sem pedidos, nenhum '
        'evento depois, a resposta em voo descartada', () async {
      final b = await quoteBook(
        chapters: 30,
        withTerm: {for (var i = 0; i < 30; i++) i},
      );
      try {
        await start(from: b);
        final events = <int>[];
        final first = Completer<void>();
        late StreamSubscription<ChapterQuoteResult> s;
        s = source
            .matchQuotes({
              for (var i = 0; i < 30; i++) i: [QuoteQuery(TextQuote('ação'))],
            })
            .listen((r) {
              events.add(r.spine);
              if (!first.isCompleted) first.complete();
            });
        await first.future;
        await s.cancel();
        expect(sup().queuedRequests, 0);
        // Um pedido depois do em voo: quando ele volta, o em voo já voltou.
        expect((await source.chapter(0)).document.path, readerChapterPath(0));
        await pumpEventQueue();
        expect(events, hasLength(1));
      } finally {
        await b.close();
      }
    });

    test('queda durante o QuoteRequest do spine 1: ele é repetido e casa, e '
        'os outros chegam', () async {
      final b = await quoteBook();
      try {
        await start(from: b);
        sup().onSendForTest = (request) {
          // A queda pega o pedido seguinte ao do spine 0: o do spine 1.
          if (request is QuoteRequest && request.spine == 0) {
            sup().crashForTest(duringRequest: true);
          }
        };
        final results = await source.matchQuotes({
          0: [QuoteQuery(TextQuote('ação'))],
          1: [QuoteQuery(TextQuote('Nada')), QuoteQuery(TextQuote('aqui'))],
          2: [QuoteQuery(TextQuote('ação'))],
        }).toList();
        final bySpine = {for (final r in results) r.spine: r};
        expect(bySpine.keys.toSet(), {0, 1, 2});
        expect(bySpine[1]!.matches, everyElement(isNotNull));
        expect(bySpine[1]!.matches, hasLength(2));
        // A queda isolada não deixa rastro (#40).
        expect(results.any((r) => r.failed), isFalse);
        expect(bySpine[0]!.matches.single, isNotNull);
        expect(bySpine[2]!.matches.single, isNotNull);
        expect(
          diagnostics.where(
            (d) => d.code == DiagnosticCodes.readerWorkerRestarted,
          ),
          hasLength(1),
        );
      } finally {
        await b.close();
      }
    });

    test('o lote copia as consultas na chamada: mudar o mapa depois não '
        'muda os resultados, nem os do pedido repetido de uma queda', () async {
      final b = await quoteBook();
      try {
        await start(from: b);
        sup().onSendForTest = (request) {
          if (request is QuoteRequest && request.spine == 0) {
            sup().crashForTest(duringRequest: true);
          }
        };
        final bySpine = {
          0: [QuoteQuery(TextQuote('ação'))],
          1: [QuoteQuery(TextQuote('Nada')), QuoteQuery(TextQuote('aqui'))],
          2: [QuoteQuery(TextQuote('ação'))],
        };
        final batch = source.matchQuotes(bySpine).toList();
        bySpine[1]!.add(QuoteQuery(TextQuote('mais uma')));
        bySpine[2]!.clear();
        bySpine[5] = [QuoteQuery(TextQuote('ação'))];
        final results = await batch;
        final got = {for (final r in results) r.spine: r};
        expect(got.keys.toSet(), {0, 1, 2});
        // O repetido usa as 2 consultas copiadas, não as 3 de agora.
        expect(got[1]!.matches, hasLength(2));
        expect(got[1]!.matches, everyElement(isNotNull));
        expect(got[2]!.matches.single, isNotNull);
      } finally {
        await b.close();
      }
    });

    test('capítulo fora do spine (−1, 3): resultado com nulls, sem pedido ao '
        'worker; os outros chegam', () async {
      final b = await quoteBook();
      try {
        await start(from: b);
        final sends = <WorkerRequest>[];
        sup().onSendForTest = sends.add;
        final results = await source.matchQuotes({
          -1: [QuoteQuery(TextQuote('ação'))],
          0: [QuoteQuery(TextQuote('ação'))],
          3: [QuoteQuery(TextQuote('ação')), QuoteQuery(TextQuote('Nada'))],
        }).toList();
        final got = {for (final r in results) r.spine: r};
        expect(got.keys.toSet(), {-1, 0, 3});
        expect(got[-1]!.matches, [null]);
        expect(got[3]!.matches, [null, null]);
        // Não havia capítulo a ler: não é falha (#40).
        expect(results.any((r) => r.failed), isFalse);
        expect(got[0]!.matches.single, isNotNull);
        expect(results.map((r) => r.token).toSet(), hasLength(1));
        expect(sends.whereType<QuoteRequest>().map((r) => r.spine), [0]);
        // Só fora do spine: fecha sem pedir nada.
        final only = await source.matchQuotes({
          7: [QuoteQuery(TextQuote('ação'))],
        }).toList();
        expect(only.single.matches, [null]);
        expect(sends.whereType<QuoteRequest>(), hasLength(1));
      } finally {
        await b.close();
      }
    });

    test('depois do dispose: só BookClosedException, mesmo com capítulo fora '
        'do spine', () async {
      await start();
      await source.dispose();
      final events = <Object>[];
      final done = Completer<void>();
      source
          .matchQuotes({
            0: [QuoteQuery(TextQuote('a'))],
            9: [QuoteQuery(TextQuote('a'))],
          })
          .listen(events.add, onError: events.add, onDone: done.complete);
      await done.future;
      expect(events, [isA<BookClosedException>()]);
    });

    test('queda fatal durante o lote (5ª sem culpado): addError e '
        'fecha', () async {
      final b = await quoteBook(chapters: 5);
      try {
        await start(from: b);
        await spendIdleBudget();
        var armed = false;
        sup().onSendForTest = (request) {
          if (request is QuoteRequest && !armed) {
            armed = true;
            // O próximo enviado é o restyle (target, à frente do lote).
            source
                .restyle(ReaderPreferences.none, kLayoutTestEnvironment)
                .ignore();
            sup().crashForTest(duringRequest: true);
          }
        };
        final events = <Object>[];
        final done = Completer<void>();
        source
            .matchQuotes({
              for (var i = 0; i < 5; i++) i: [QuoteQuery(TextQuote('ação'))],
            })
            .listen(events.add, onError: events.add, onDone: done.complete);
        await done.future;
        expect(events.last, isA<WorkerFailedException>());
        expect(events.whereType<WorkerFailedException>(), hasLength(1));
      } finally {
        await b.close();
      }
    });

    test('dispose no meio do lote: BookClosedException, fecha e a fila fica '
        'vazia', () async {
      final b = await quoteBook(chapters: 10);
      try {
        await start(from: b);
        final events = <Object>[];
        final done = Completer<void>();
        source
            .matchQuotes({
              for (var i = 0; i < 10; i++) i: [QuoteQuery(TextQuote('ação'))],
            })
            .listen(events.add, onError: events.add, onDone: done.complete);
        await source.dispose();
        await done.future;
        expect(events.whereType<BookClosedException>(), hasLength(1));
        expect(events.last, isA<BookClosedException>());
        expect(sup().queuedRequests, 0);
      } finally {
        await b.close();
      }
    });

    test('busca e lote ao mesmo tempo: a busca emite os mesmos casamentos que '
        'sozinha, em ordem de spine', () async {
      final b = await quoteBook(chapters: 8, withTerm: {0, 2, 3, 7});
      try {
        await start(from: b);
        final alone = await source
            .search('acao', const SearchOptions())
            .toList();
        final batch = source.matchQuotes({
          for (var i = 0; i < 8; i++)
            i: [QuoteQuery(TextQuote('ação')), QuoteQuery(TextQuote('Nada'))],
        }).toList();
        final search = source.search('acao', const SearchOptions()).toList();
        final both = await search;
        expect(both.map((r) => r.spine), [for (var i = 0; i < 8; i++) i]);
        for (var i = 0; i < 8; i++) {
          expect(both[i].matches, alone[i].matches);
        }
        final quotes = await batch;
        expect(quotes, hasLength(8));
        for (final r in quotes) {
          final hasTerm = {0, 2, 3, 7}.contains(r.spine);
          expect(r.matches[0] != null, hasTerm);
          expect(r.matches[1] != null, !hasTerm);
        }
      } finally {
        await b.close();
      }
    });
  });

  test(
    'dispose com 3 pendentes: os 3 completam com BookClosedException',
    () async {
      await start();
      final pending = [
        source.chapter(0),
        source.chapter(1, priority: ChapterPriority.background),
        source.resource('OEBPS/img.png'),
      ];
      final results = [
        for (final f in pending)
          f.then<Object?>((v) => v, onError: (Object e) => e),
      ];
      await source.dispose();
      for (final r in await Future.wait(results)) {
        expect(r, isA<BookClosedException>());
      }
      await expectLater(source.chapter(0), throwsA(isA<BookClosedException>()));
      await expectLater(
        source.colors(0, 1),
        throwsA(isA<BookClosedException>()),
      );
      // O livro do chamador continua aberto.
      expect(await book.resource('OEBPS/img.png'), contractPng);
    },
  );
}

List<String> _dumpTree(DocumentTree tree) {
  final lines = <String>[];
  for (var n = 0; n < tree.nodeCount; n++) {
    switch (tree.kindOf(n)) {
      case NodeKind.document:
        lines.add('$n document');
      case NodeKind.element:
        final attributes = [
          for (final a in tree.attributesOf(n))
            '${tree.names.namespaceOf(a.name)}:'
                '${tree.names.localNameOf(a.name)}=${a.value}',
        ]..sort();
        lines.add(
          '$n <${tree.localNameOf(n)}> pai ${tree.parentOf(n)} $attributes',
        );
      case NodeKind.text:
        lines.add('$n "${tree.textOf(n)}" pai ${tree.parentOf(n)}');
    }
  }
  return lines;
}
