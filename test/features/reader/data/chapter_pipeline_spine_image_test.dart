/// Itens do spine que não são documento (#34): o `ChapterPipeline` segue a
/// cadeia de fallback do manifest até um documento suportado; sem ela,
/// uma imagem vira um documento mínimo com a `<img>`; os demais tipos
/// continuam como capítulo vazio, com `document.unsupportedMediaType`.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/core/path/epub_path.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show RestyleKind;
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/controller_harness.dart';
import '../../../support/counting_byte_source.dart';
import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart'
    show kLayoutTestEnvironment, kTestContentHeight, kTestContentWidth;
import '../../../support/metadata_fixtures.dart' show fakePng;

final class _Sink implements DiagnosticSink {
  final all = <Diagnostic>[];
  @override
  void report(Diagnostic diagnostic) => all.add(diagnostic);

  Iterable<String> codesAt(String path) =>
      all.where((d) => d.location == path).map((d) => d.code);
}

String _doc(String body, {String head = ''}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops">'
    '<head><title>t</title>$head</head><body>$body</body></html>';

const String _ch0 = 'OEBPS/ch0.xhtml';

/// O livro: `ch0.xhtml` (spine 0, com uma chamada de nota para o
/// fallback), a ilustração `ill.png` (800 × 1600), `text/wrap.xhtml` (o
/// XHTML de fallback, com a imagem por caminho relativo e uma nota) e os
/// itens de [manifest]; o spine é `ch0` seguido de [spine].
Future<(EpubBook, ChapterPipeline, _Sink)> _open(
  String manifest,
  String spine, {
  String wrapHead = '',
  Map<String, Object> files = const {},
  Set<String> encrypted = const {},
  ZipLimits limits = const ZipLimits(),
  CountingByteSource? Function(ByteSource source)? count,
}) async {
  final bytes = buildEpub(encrypted: encrypted, {
    'OEBPS/content.opf': opf3(
      manifest:
          '<item id="c0" href="ch0.xhtml" '
          'media-type="application/xhtml+xml"/>$manifest',
      spine: '<itemref idref="c0"/>$spine',
    ),
    _ch0: _doc(
      '<p>Texto<a epub:type="noteref" href="text/wrap.xhtml#n1" '
      'id="r1">1</a>.</p>',
    ),
    'OEBPS/text/wrap.xhtml': _doc(
      '<p id="w1"><img src="../ill.png" alt="ilustração"/></p>'
      '<aside epub:type="footnote" id="n1"><p>Nota.</p></aside>',
      head: wrapHead,
    ),
    'OEBPS/ill.png': fakePng(800, 1600),
    ...files,
  });
  final sink = _Sink();
  final memory = MemoryByteSource(bytes);
  final book = await EpubBook.fromSource(
    count?.call(memory) ?? memory,
    diagnostics: sink,
    limits: limits,
  );
  final pipeline = await ChapterPipeline.start(
    book,
    preferences: const ReaderPreferences(),
    environment: kLayoutTestEnvironment,
    sink: sink,
  );
  addTearDown(() async {
    await pipeline.close();
    await book.close();
  });
  return (book, pipeline, sink);
}

/// Os `(src resolvido, alt)` das `<img>` do capítulo [spine].
Future<List<(String?, String?)>> _images(ChapterPipeline p, int spine) async {
  final ch = await p.chapter(spine, epoch: 1);
  final document = ch.input.document;
  final tree = document.tree;
  final out = <(String?, String?)>[];
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.element || tree.localNameOf(n) != 'img') {
      continue;
    }
    final src = tree.attribute(n, Namespaces.none, 'src');
    out.add((
      src == null ? null : resolveHref(document.path, src)?.path,
      tree.attribute(n, Namespaces.none, 'alt'),
    ));
  }
  return out;
}

const String _png = '<item id="i" href="ill.png" media-type="image/png"';
const String _wrap =
    '<item id="w" href="text/wrap.xhtml" media-type="application/xhtml+xml"/>';
const String _spineImage = '<itemref idref="i"/>';

void main() {
  group('imagem sem fallback', () {
    test('vira um documento com a <img> do próprio item, alt vazio', () async {
      final (_, p, sink) = await _open('$_png/>', _spineImage);
      expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
      expect(sink.codesAt('OEBPS/ill.png'), isEmpty);
      // Os nós do capítulo vazio da 0.2.0 (documento, `<html>`, `<body>`)
      // continuam os mesmos: uma posição salva nele cai no `<body>`.
      final tree = (await p.chapter(1, epoch: 1)).input.document.tree;
      expect(tree.kindOf(0), NodeKind.document);
      expect(tree.localNameOf(1), 'html');
      expect(tree.localNameOf(2), 'body');
    });

    test(
      'nome com espaço: o src resolve para o item e o tamanho é lido',
      () async {
        final (_, p, sink) = await _open(
          '<item id="i" href="my%20ill.jpg" media-type="image/jpeg"/>',
          _spineImage,
          files: {'OEBPS/my ill.jpg': fakePng(800, 1600)},
        );
        expect(await _images(p, 1), [('OEBPS/my ill.jpg', '')]);
        final sizes = await p.imageSizes(['OEBPS/my ill.jpg']);
        expect(sizes['OEBPS/my ill.jpg'], isNotNull);
        expect(sink.codesAt('OEBPS/my ill.jpg'), isEmpty);
      },
    );

    for (final type in ['image/gif', 'image/webp']) {
      test('$type também vira <img>', () async {
        final (_, p, _) = await _open(
          '<item id="i" href="ill.png" media-type="$type"/>',
          _spineImage,
        );
        expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
      });
    }

    test('a imagem 800 × 1600 cabe inteira numa página', () async {
      final (_, p, sink) = await _open('$_png/>', _spineImage);
      final input = (await p.chapter(1, epoch: 1)).input;
      final sizes = await p.imageSizes(['OEBPS/ill.png']);
      final flow = FlowLayouter(
        input.boxes!,
        input.document,
        input.styled,
        LayoutContext(
          measurer: FakeTextMeasurer(),
          fonts: const FontContext(),
          imageSizes: sizes,
          viewportWidth: 448,
          viewportHeight: 624,
          sink: sink,
        ),
        spineIndex: 1,
        contentWidth: kTestContentWidth,
        fragmentainerHeight: kTestContentHeight,
      );
      final pages = <PageContent>[];
      for (var guard = 0; ; guard++) {
        expect(guard, lessThan(10000));
        final step = flow.step();
        if (step is FlowPage) pages.add(step.page);
        if (step is FlowEnd) break;
      }
      final images = [
        for (final page in pages) ...page.items.whereType<ImageItem>(),
      ];
      expect(pages.where((pg) => pg.items.isNotEmpty), hasLength(1));
      final rect = images.single.rect;
      expect(rect.height, lessThanOrEqualTo(kTestContentHeight));
      expect(rect.width, lessThanOrEqualTo(kTestContentWidth));
      expect(rect.width / rect.height, closeTo(0.5, 0.01));
      expect(
        sink.all.map((d) => d.code),
        isNot(contains(DiagnosticCodes.layoutOversizedContent)),
      );
    });

    test(
      'capítulo sem texto: leitura, busca, estatística, idiomas e id',
      () async {
        final (_, p, _) = await _open('$_png/>', _spineImage);
        final reading = await p.reading(1);
        // Só o caractere de objeto da imagem.
        expect(reading.reading?.text.text, '\uFFFC');
        final found = await p.search(
          1,
          'Texto',
          const SearchOptions(),
          limit: 10,
          token: 1,
        );
        expect(found.matches, isEmpty);
        // Controle positivo: a mesma busca acha o texto do capítulo 0.
        final control = await p.search(
          0,
          'Texto',
          const SearchOptions(),
          limit: 10,
          token: 2,
        );
        expect(control.matches, hasLength(1));
        final stats = await p.stats(1);
        expect(stats.stats.blocks.every((b) => b.$4 == 0), isTrue);
        expect(stats.stats.hasNonTextContent, isTrue);
        expect(await p.languages(1), isNotNull);
        expect(await p.nodeOfId(1, 'w1'), isNull);
      },
    );
  });

  group('fallback', () {
    test(
      'imagem com fallback para XHTML usa o documento do fallback',
      () async {
        final (_, p, sink) = await _open(
          '$_wrap$_png fallback="w"/>',
          _spineImage,
        );
        final ch = await p.chapter(1, epoch: 1);
        expect(ch.input.document.path, 'OEBPS/text/wrap.xhtml');
        // O src relativo resolve pelo caminho do documento de fallback.
        expect(await _images(p, 1), [('OEBPS/ill.png', 'ilustração')]);
        expect(await p.nodeOfId(1, 'w1'), isNotNull);
        expect(sink.codesAt('OEBPS/ill.png'), isEmpty);
      },
    );

    test('link para o documento de fallback cai no spine da imagem', () async {
      final (_, p, _) = await _open('$_wrap$_png fallback="w"/>', _spineImage);
      final call = (await p.chapter(
        0,
        epoch: 1,
      )).input.document.tree.elementById('r1')!;
      final note = await p.noteFragment(
        0,
        call,
        callSuperscript: true,
        epoch: 1,
      );
      expect(note, isNotNull);
    });

    test('cadeia: imagem → tipo estrangeiro → XHTML', () async {
      final (_, p, _) = await _open(
        '$_wrap'
        '<item id="d" href="ill.dtb" media-type="application/x-dtbook+xml" '
        'fallback="w"/>'
        '$_png fallback="d"/>',
        _spineImage,
        files: {'OEBPS/ill.dtb': '<dtbook/>'},
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', 'ilustração')]);
    });

    test('tipo estrangeiro com fallback para XHTML', () async {
      final (_, p, _) = await _open(
        '$_wrap'
            '<item id="d" href="a.pdf" media-type="application/pdf" '
            'fallback="w"/>',
        '<itemref idref="d"/>',
        files: {'OEBPS/a.pdf': '%PDF-1.4'},
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', 'ilustração')]);
    });

    test('fallback para outra imagem: a imagem do spine vira <img>', () async {
      final (_, p, _) = await _open(
        '<item id="j" href="b.jpg" media-type="image/jpeg"/>'
        '$_png fallback="j"/>',
        _spineImage,
        files: {'OEBPS/b.jpg': fakePng(10, 10)},
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
    });

    test(
      'tipo estrangeiro com fallback para imagem: a imagem vira <img>',
      () async {
        final (_, p, _) = await _open(
          '$_png/>'
              '<item id="d" href="a.pdf" media-type="application/pdf" '
              'fallback="i"/>',
          '<itemref idref="d"/>',
          files: {'OEBPS/a.pdf': '%PDF-1.4'},
        );
        expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
      },
    );

    test('ciclo de fallback termina: imagem vira <img>', () async {
      final (_, p, _) = await _open(
        '<item id="d" href="a.pdf" media-type="application/pdf" '
        'fallback="i"/>'
        '$_png fallback="d"/>',
        _spineImage,
        files: {'OEBPS/a.pdf': '%PDF-1.4'},
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
    });

    test('ciclo sem imagem nem documento: capítulo vazio', () async {
      final (_, p, sink) = await _open(
        '<item id="d" href="a.pdf" media-type="application/pdf" '
            'fallback="e"/>'
            '<item id="e" href="b.pdf" media-type="application/pdf" '
            'fallback="d"/>',
        '<itemref idref="d"/>',
        files: {'OEBPS/a.pdf': '%PDF-1.4', 'OEBPS/b.pdf': '%PDF-1.4'},
      );
      expect(await _images(p, 1), isEmpty);
      expect(sink.codesAt('OEBPS/a.pdf'), [
        DiagnosticCodes.unsupportedMediaType,
      ]);
    });

    test('fallback ausente no manifest: a imagem vira <img>', () async {
      final (_, p, _) = await _open('$_png fallback="nada"/>', _spineImage);
      expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
    });
  });

  group('tipo não suportado', () {
    test('sem fallback: capítulo vazio com unsupportedMediaType', () async {
      final (_, p, sink) = await _open(
        '<item id="d" href="a.pdf" media-type="application/pdf" '
            'fallback="nada"/>',
        '<itemref idref="d"/>',
        files: {'OEBPS/a.pdf': '%PDF-1.4'},
      );
      final ch = await p.chapter(1, epoch: 1);
      final tree = ch.input.document.tree;
      // A mesma árvore de antes (`<html>` e `<body>` virtuais): as
      // posições salvas continuam válidas.
      expect(tree.nodeCount, 3);
      final codes = sink.codesAt('OEBPS/a.pdf').toList();
      expect(codes, [DiagnosticCodes.unsupportedMediaType]);
      expect(
        sink.all.singleWhere((d) => d.location == 'OEBPS/a.pdf').severity,
        DiagnosticSeverity.error,
      );
    });
  });

  group('tipo antigo ou errado com conteúdo XHTML', () {
    Future<String?> textOf(ChapterPipeline p, int spine) async =>
        (await p.reading(spine)).reading?.text.text;

    test('text/x-oeb1-document é lido como XHTML, sem aviso', () async {
      final (_, p, sink) = await _open(
        '<item id="d" href="oeb.htm" media-type="text/x-oeb1-document"/>',
        '<itemref idref="d"/>',
        files: {'OEBPS/oeb.htm': _doc('<p>Texto OEB</p>')},
      );
      expect(await textOf(p, 1), contains('Texto OEB'));
      expect(sink.codesAt('OEBPS/oeb.htm'), isEmpty);
    });

    for (final (name, href, mediaType, body) in [
      ('XHTML pelos bytes', 'cap.xml', 'application/xml', _doc('<p>Xml</p>')),
      (
        'HTML sem declaração pelos bytes',
        'cap.bin',
        'application/octet-stream',
        '<!DOCTYPE html>\n<HTML><body><p>Html',
      ),
      (
        'extensão .xhtml sem <html> no início',
        'cap.xhtml',
        'text/plain',
        '<body><p>Corpo</p></body>',
      ),
    ]) {
      test('$name: lido como XHTML, com mediaTypeMismatch', () async {
        final (_, p, sink) = await _open(
          '<item id="d" href="$href" media-type="$mediaType"/>',
          '<itemref idref="d"/>',
          files: {'OEBPS/$href': body},
        );
        expect(await textOf(p, 1), isNotEmpty);
        final d = sink.all.singleWhere(
          (d) => d.code == DiagnosticCodes.mediaTypeMismatch,
        );
        expect(d.location, 'OEBPS/$href');
        expect(d.severity, DiagnosticSeverity.warning);
        expect(
          sink.codesAt('OEBPS/$href'),
          isNot(contains(DiagnosticCodes.unsupportedMediaType)),
        );
      });
    }

    for (final (name, href, bytes) in [
      ('PNG com extensão .html', 'img.html', fakePng(10, 10)),
      ('PDF com extensão .xhtml', 'doc.xhtml', '%PDF-1.4 <html>'),
      ('binário com NUL e <html', 'x.htm', '<html\u0000\u0001\u0002>'),
      ('XML que não é HTML', 'data.xml', '<?xml version="1.0"?><svg/>'),
    ]) {
      test('$name: continua vazio, com unsupportedMediaType', () async {
        final (_, p, sink) = await _open(
          '<item id="d" href="$href" media-type="application/octet-stream"/>',
          '<itemref idref="d"/>',
          files: {'OEBPS/$href': bytes},
        );
        expect((await p.chapter(1, epoch: 1)).input.document.tree.nodeCount, 3);
        expect(sink.codesAt('OEBPS/$href'), [
          DiagnosticCodes.unsupportedMediaType,
        ]);
      });
    }
  });

  group('sondagem dos bytes: só o começo, sem exceção nova', () {
    // Vídeo grande e incompressível (pseudoaleatório): o deflate não o
    // encolhe, então ler tudo custa os 4 MiB.
    final video = Uint8List(4 << 20);
    var x = 0x12345678;
    for (var i = 0; i < video.length; i++) {
      x = (x * 1103515245 + 12345) & 0x7FFFFFFF;
      video[i] = x >> 16;
    }
    const videoItem = '<item id="v" href="v.mp4" media-type="video/mp4"/>';

    test('vídeo grande: lê só o começo, e uma vez', () async {
      CountingByteSource? counter;
      // Mais capítulos que o LRU dos casados, para o vídeo sair dele.
      const others = kRetainedMatchedChapters + 1;
      final (_, p, sink) = await _open(
        '$videoItem${[for (var i = 0; i < others; i++) '<item id="o$i" href="o$i.xhtml" media-type="application/xhtml+xml"/>'].join()}',
        '<itemref idref="v"/>'
            '${[for (var i = 0; i < others; i++) '<itemref idref="o$i"/>'].join()}',
        files: {
          'OEBPS/v.mp4': video,
          for (var i = 0; i < others; i++) 'OEBPS/o$i.xhtml': _doc('<p>$i</p>'),
        },
        count: (s) => counter = CountingByteSource(s),
      );
      final before = counter!.bytesRead;
      await p.chapter(1, epoch: 1);
      expect(counter!.bytesRead - before, lessThan(256 * 1024));
      expect(sink.codesAt('OEBPS/v.mp4'), [
        DiagnosticCodes.unsupportedMediaType,
      ]);
      // O vídeo sai do LRU e é casado de novo: a sondagem não se repete.
      for (var i = 0; i < others; i++) {
        await p.chapter(2 + i, epoch: 1);
      }
      final matches = p.debugMatchCount;
      final again = counter!.bytesRead;
      await p.chapter(1, epoch: 1);
      expect(p.debugMatchCount, matches + 1);
      expect(counter!.bytesRead - again, 0);
    });

    for (final (name, encrypted, limits) in [
      ('entrada cifrada', {'OEBPS/v.mp4'}, const ZipLimits()),
      (
        'entrada acima do limite',
        <String>{},
        const ZipLimits(maxEntrySize: 1 << 20),
      ),
    ]) {
      test('$name: capítulo vazio com unsupportedMediaType', () async {
        final (_, p, sink) = await _open(
          videoItem,
          '<itemref idref="v"/>',
          files: {'OEBPS/v.mp4': video},
          encrypted: encrypted,
          limits: limits,
        );
        final ch = await p.chapter(1, epoch: 1);
        expect(ch.input.document.tree.nodeCount, 3);
        expect(sink.codesAt('OEBPS/v.mp4'), [
          DiagnosticCodes.unsupportedMediaType,
        ]);
      });
    }

    test('entrada ausente do zip: capítulo vazio', () async {
      final (_, p, sink) = await _open(videoItem, '<itemref idref="v"/>');
      expect((await p.chapter(1, epoch: 1)).input.document.tree.nodeCount, 3);
      expect(
        sink.all.map((d) => d.code),
        contains(DiagnosticCodes.unsupportedMediaType),
      );
    });
  });

  group('vizinhos', () {
    test('XHTML comum continua intacto', () async {
      final (_, p, sink) = await _open('$_png/>', _spineImage);
      final reading = await p.reading(0);
      expect(reading.reading?.text.text, contains('Texto'));
      expect(sink.codesAt(_ch0), isEmpty);
    });

    test(
      'capa spineImage continua achada e o capítulo mostra a imagem',
      () async {
        final bytes = buildEpub({
          'OEBPS/content.opf': opf3(
            manifest:
                '$_png/>'
                '<item id="c0" href="ch0.xhtml" '
                'media-type="application/xhtml+xml"/>',
            spine: '$_spineImage<itemref idref="c0"/>',
          ),
          _ch0: _doc('<p>Texto</p>'),
          'OEBPS/ill.png': fakePng(800, 1600),
        });
        final book = await EpubBook.fromBytes(bytes);
        final p = await ChapterPipeline.start(
          book,
          preferences: const ReaderPreferences(),
          environment: kLayoutTestEnvironment,
          sink: const NullDiagnosticSink(),
        );
        addTearDown(() async {
          await p.close();
          await book.close();
        });
        expect(book.cover?.path, 'OEBPS/ill.png');
        expect(await _images(p, 0), [('OEBPS/ill.png', '')]);
      },
    );

    for (final (name, fallback, kind) in [
      ('com fallback que cita', ' fallback="w"', RestyleKind.metrics),
      ('sem fallback (controle)', '', RestyleKind.colorsOnly),
    ]) {
      test('prefers-color-scheme no documento de fallback ($name)', () async {
        final (_, p, _) = await _open(
          '$_wrap$_png$fallback/>',
          _spineImage,
          wrapHead:
              '<style>@media (prefers-color-scheme: dark) '
              '{ p { margin: 3em } }</style>',
        );
        await p.chapter(1, epoch: 1);
        final got = await p.restyle(
          const ReaderPreferences(),
          const StyleEnvironment(
            pageWidth: 448,
            pageHeight: 624,
            colorScheme: ColorScheme.dark,
          ),
        );
        expect(got, kind);
      });
    }
  });

  group('media type sem diferença de caixa', () {
    test('XHTML com media type em maiúsculas é lido', () async {
      final (_, p, sink) = await _open(
        '<item id="w" href="text/wrap.xhtml" '
            'media-type="Application/XHTML+XML"/>',
        '<itemref idref="w"/>',
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', 'ilustração')]);
      expect(sink.codesAt('OEBPS/text/wrap.xhtml'), isEmpty);
    });

    test('imagem com media type em maiúsculas vira <img>', () async {
      final (_, p, _) = await _open(
        '<item id="i" href="ill.png" media-type="IMAGE/PNG"/>',
        _spineImage,
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', '')]);
    });

    test('fallback com media type em maiúsculas', () async {
      final (_, p, _) = await _open(
        '<item id="w" href="text/wrap.xhtml" media-type="TEXT/HTML"/>'
            '<item id="d" href="a.pdf" media-type="application/pdf" '
            'fallback="w"/>',
        '<itemref idref="d"/>',
        files: {'OEBPS/a.pdf': '%PDF-1.4'},
      );
      expect(await _images(p, 1), [('OEBPS/ill.png', 'ilustração')]);
    });
  });

  group('posição salva na 0.2.0 (capítulo vazio: nós 0 a 2)', () {
    for (final (name, manifest) in [
      ('imagem sintética', '$_png/>'),
      ('fallback XHTML', '$_wrap$_png fallback="w"/>'),
    ]) {
      for (final node in [0, 1, 2]) {
        test('$name: (1, $node, 0) abre no capítulo da imagem', () async {
          final (book, _, _) = await _open(manifest, _spineImage);
          final h = ControllerHarness();
          addTearDown(h.close);
          await h.openReady(
            book,
            at: DocumentPosition(1, node, 0, href: 'OEBPS/ill.png'),
          );
          expect(h.state.status, isA<ReaderReady>());
          expect(h.currentPage!.spine, 1);
          expect(h.state.position!.spineIndex, 1);
          // A página na tela é a primeira do capítulo, que mostra a
          // imagem (ou o texto do fallback).
          expect(h.currentPage!.local, 0);
        });
      }
    }
  });
}
