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
import 'package:galley/src/features/container/data/crypto/sha1.dart';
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
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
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
    bookKey: '${book.metadata.uniqueIdentifier}|${book.packagePath}',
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

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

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
    expect(await source.digest('OEBPS/fonts/f.otf'), _hex(sha1(contractFont)));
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

  test('queda durante um pedido: ele falha fatal: false, o seguinte '
      'funciona, 1 reader.workerRestarted; a segunda queda é fatal', () async {
    await start();
    final first = await source.chapter(0);
    crash(source, true);
    await expectLater(
      source.chapter(1),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
      ),
    );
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

    crash(source, true);
    final pending = [source.chapter(3), source.summary(4)];
    for (final f in pending) {
      await expectLater(
        f,
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
        ),
      );
    }
    await expectLater(
      source.chapter(0),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
      ),
    );
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerFailed),
      hasLength(1),
    );
    // Depois da falha, `colors` também dá a `GalleyException` do estado.
    await expectLater(
      source.colors(0, first.styleEpoch),
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
      ),
    );
    expect(
      diagnostics.where((d) => d.code == DiagnosticCodes.readerWorkerRestarted),
      hasLength(1),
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
