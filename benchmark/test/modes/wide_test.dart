// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:galley_benchmark/src/corpus/fetcher.dart';
import 'package:galley_benchmark/src/corpus/handmade.dart';
import 'package:galley_benchmark/src/corpus/manifest.dart';
import 'package:galley_benchmark/src/corpus/pg_wide.dart';
import 'package:galley_benchmark/src/modes/docdiff.dart'
    show DocumentBytesParser;
import 'package:galley_benchmark/src/modes/wide.dart';
import 'package:test/test.dart';

import '../support/mini_epub.dart';

String _sha(List<int> b) => sha256.convert(b).toString();

const _xhtmlNs = 'http://www.w3.org/1999/xhtml';

void main() {
  late HttpServer server;
  late Directory cacheDir;
  late Map<int, Uint8List> routes;
  late Uint8List good;

  Uri uri(int n) =>
      Uri.parse('http://${server.address.host}:${server.port}/$n.epub');

  PgWideEntry entry(int n, {String? sha}) => PgWideEntry(
    ebookNo: n,
    url: uri(n),
    sha256: sha ?? _sha(routes[n] ?? Uint8List(0)),
  );

  Future<WideReport> run(
    List<PgWideEntry> entries, {
    WideReader? reader,
    DocumentBytesParser? documentParser,
    DocumentStyler? documentStyler,
    BookPaginate? bookPaginate,
  }) async {
    final fetcher = CorpusFetcher(cacheDir: cacheDir);
    addTearDown(fetcher.close);
    return runWide(
      entries,
      cacheDir: cacheDir,
      fetcher: fetcher,
      reader: reader,
      documentParser: documentParser,
      documentStyler: documentStyler,
      bookPaginate: bookPaginate,
      log: StringBuffer(),
    );
  }

  setUpAll(() async {
    final books = await buildHandmadeCorpus();
    good = books.values.first;
  });

  setUp(() async {
    routes = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final n = int.tryParse(r.uri.pathSegments.last.split('.').first);
      final body = routes[n];
      if (body == null) {
        r.response.statusCode = HttpStatus.notFound;
      } else {
        r.response.add(body);
      }
      await r.response.close();
    });
    cacheDir = await Directory.systemTemp.createTemp('galley-wide-');
  });

  tearDown(() async {
    await server.close(force: true);
    await cacheDir.delete(recursive: true);
  });

  test('livro bom: ok, exit 0', () async {
    routes[1] = good;
    final report = await run([entry(1)]);

    expect(report.results.single.cls, WideClass.ok);
    expect(report.counts[WideClass.ok], 1);
    expect(report.exitCode, 0);
  });

  test('EPUB truncado: failed (GalleyException), exit 0', () async {
    routes[2] = Uint8List.sublistView(good, 0, good.length ~/ 2);
    final report = await run([entry(2)]);

    expect(report.results.single.cls, WideClass.failed);
    expect(report.results.single.detail, isNotEmpty);
    expect(report.exitCode, 0);
  });

  test('sha256 diferente na origem: drift, não reprova', () async {
    routes[3] = good;
    final report = await run([entry(3, sha: '0' * 64)]);

    expect(report.results.single.cls, WideClass.drift);
    expect(report.exitCode, 0);
  });

  test('404: unavailable, não reprova', () async {
    final report = await run([entry(4, sha: '1' * 64)]);

    expect(report.results.single.cls, WideClass.unavailable);
    expect(report.exitCode, 0);
  });

  test('StateError no leitor: crashed com stack, exit 1', () async {
    routes[5] = good;
    final report = await run([
      entry(5),
    ], reader: (file) async => throw StateError('bug do galley'));

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('StateError'));
    expect(r.detail, contains('bug do galley'));
    expect(report.exitCode, 1);
  });

  test('parser de documento que lança StateError: crashed, exit 1', () async {
    routes[8] = good;
    final report = await run(
      [entry(8)],
      documentParser: (bytes, {required path, mediaType = ''}) =>
          throw StateError('bug no montador'),
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('bug no montador'));
    expect(report.exitCode, 1);
  });

  test('documento com internalError: crashed com o tipo e o caminho', () async {
    routes[11] = good;
    final report = await run(
      [entry(11)],
      documentParser: (bytes, {required path, mediaType = ''}) {
        final real = parseDocumentBytes(bytes, path: path);
        return ParsedDocument(
          path: real.path,
          tree: real.tree,
          head: real.head,
          diagnostics: real.diagnostics,
          recovered: true,
          internalError: 'RangeError',
        );
      },
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('RangeError'));
    expect(r.detail, contains('.xhtml'));
    expect(report.exitCode, 1);
  });

  test('estilizador que lança StateError: crashed, exit 1', () async {
    routes[12] = good;
    final report = await run(
      [entry(12)],
      documentStyler: (context, document) => throw StateError('bug no estilo'),
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('StateError'));
    expect(r.detail, contains('bug no estilo'));
    expect(report.exitCode, 1);
  });

  test('estilo com internalError: crashed com o tipo e o caminho', () async {
    routes[13] = good;
    final report = await run(
      [entry(13)],
      documentStyler: (context, document) {
        final real = defaultDocumentStyler(context, document);
        return StyledDocument(
          styles: real.styles,
          elementStyles: real.elementStyles,
          pseudoElements: Int32List(0),
          pseudoKinds: Uint8List(0),
          pseudoStyles: Int32List(0),
          generatedTexts: const [],
          fontFaces: real.fontFaces,
          pageMargins: real.pageMargins,
          internalError: 'RangeError',
        );
      },
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('RangeError'));
    expect(r.detail, contains('.xhtml'));
    expect(report.exitCode, 1);
  });

  test('hm/publisher-css: todos os documentos estilizados', () async {
    final books = await buildHandmadeCorpus();
    routes[14] = books['hm/publisher-css']!;
    final report = await run([entry(14)]);

    final r = report.results.single;
    expect(r.cls, WideClass.ok);
    expect(r.documents, greaterThan(0));
    expect(r.styledDocuments, r.documents);
    expect(report.styledDocuments, r.documents);
    expect(report.summary(), contains('estilizados'));
    expect((report.toBmf()['wide/documents-styled']! as Map)['count'], {
      'value': r.styledDocuments.toDouble(),
    });
  });

  test('paginador que lança StateError: crashed, exit 1', () async {
    routes[16] = good;
    final report = await run(
      [entry(16)],
      bookPaginate: (book, chapters, resources) =>
          throw StateError('bug no layout'),
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('StateError'));
    expect(r.detail, contains('bug no layout'));
    expect(report.exitCode, 1);
  });

  test('layout.internalError do paginador: crashed, exit 1', () async {
    routes[17] = good;
    final report = await run(
      [entry(17)],
      bookPaginate: (book, chapters, resources) => paginateBook(
        book,
        chapters,
        resources,
        measurer: _ThrowingMeasurer(),
      ),
    );

    final r = report.results.single;
    expect(r.cls, WideClass.crashed);
    expect(r.detail, contains('layout.internalError'));
    expect(report.exitCode, 1);
  });

  test('paginateBook real: conta as falhas por capítulo e filtra os '
      'diagnósticos pelo documento', () async {
    routes[21] = buildMiniEpub([
      '<html xmlns="$_xhtmlNs"><body><p>a</p></body></html>',
      '<html xmlns="$_xhtmlNs"><body>'
          '<p style="font-size:900px;line-height:1">b</p></body></html>',
    ]);
    final seen = <String, List<String>>{};
    final report = await run(
      [entry(21)],
      bookPaginate: (book, chapters, resources) => paginateBook(
        book,
        chapters,
        resources,
        check: (chapter, pages, diagnostics) {
          final path = chapter.document.path;
          seen[path] = [for (final d in diagnostics) d.code];
          final real = conservationCheck(chapter, pages, diagnostics);
          // O primeiro capítulo "perde" 2 elementos.
          return path == 'c0.xhtml'
              ? ChapterCheckResult(
                  violations: real.violations + 2,
                  exceptions: real.exceptions,
                  textFailures: real.textFailures,
                )
              : real;
        },
      ),
    );

    final r = report.results.single;
    expect(r.cls, WideClass.ok, reason: r.detail);
    expect(seen.keys, ['c0.xhtml', 'c1.xhtml']);
    // A linha de 900 px é cortada (último recurso) só no segundo
    // documento: o diagnóstico chega só à conferência dele.
    expect(seen['c0.xhtml'], isEmpty);
    expect(seen['c1.xhtml'], contains('layout.oversizedContent'));
    expect(r.pagination.violations, 2);
    expect(r.pagination.violatingChapters, 1);
    // O mini-EPUB conserva o texto de leitura nas páginas.
    expect(r.pagination.textFailures, 0);
    expect(report.textFailures, 0);
    expect(r.pagination.exceptions, greaterThan(0));
    expect(r.pagination.oversized, greaterThan(0));
    expect(report.booksWithViolations, 1);
    expect(report.exitCode, 1);
  });

  test('hm/typography: páginas > 0 e nada visível some', () async {
    final books = await buildHandmadeCorpus();
    routes[18] = books['hm/typography']!;
    final report = await run([entry(18)]);

    final r = report.results.single;
    expect(r.cls, WideClass.ok, reason: r.detail);
    expect(r.pages, greaterThan(0));
    expect(r.conservationChecked, r.styledDocuments);
    expect(r.conservationViolations, 0);
    expect(r.pagination.textFailures, 0);
    expect(report.pages, r.pages);
    expect(report.summary(), contains('páginas'));
    final bmf = report.toBmf();
    expect((bmf['wide/pages']! as Map)['count'], {'value': r.pages.toDouble()});
    expect((bmf['wide/conservation-violations']! as Map)['count'], {
      'value': 0.0,
    });
    expect(report.exitCode, 0);
  });

  test('violação de conservação: agregados por livro e exit 1', () async {
    routes[19] = good;
    routes[20] = good;
    var calls = 0;
    final report = await run(
      [entry(19), entry(20)],
      bookPaginate: (book, chapters, resources) async => calls++ == 0
          ? const BookPagination(
              pages: 4,
              chapters: 2,
              violations: 3,
              violatingChapters: 1,
              exceptions: 2,
              oversized: 1,
            )
          : const BookPagination(pages: 5, chapters: 1, exceptions: 1),
    );

    expect(report.results.map((r) => r.cls), [WideClass.ok, WideClass.ok]);
    expect(report.pages, 9);
    expect(report.conservationViolations, 3);
    expect(report.booksWithViolations, 1);
    expect(report.conservationExceptions, 3);
    expect(report.oversized, 1);
    expect(report.exitCode, 1);
    final summary = report.summary();
    expect(summary, contains('conservação'));
    expect(summary, contains('#19'));
    expect(summary, isNot(contains('#20')));
    final bmf = report.toBmf();
    expect(
      bmf.keys,
      containsAll([
        'wide/pages',
        'wide/conservation-violations',
        'wide/conservation-books',
        'wide/conservation-exceptions',
        'wide/oversized-content',
      ]),
    );
    expect((bmf['wide/conservation-books']! as Map)['count'], {'value': 1.0});
  });

  test('livro bom: parseia todos os documentos do spine', () async {
    routes[9] = good;
    final report = await run([entry(9)]);

    final r = report.results.single;
    expect(r.cls, WideClass.ok);
    expect(r.documents, greaterThan(0));
    expect(r.tolerantDocuments, 0);
    expect(report.summary(), contains('documentos do spine'));
  });

  test(
    'itemref repetido no spine: documento lido e estilizado uma vez',
    () async {
      routes[15] = buildMiniEpub(
        [
          '<html xmlns="$_xhtmlNs"><body><p>a</p></body></html>',
          '<html xmlns="$_xhtmlNs"><body><p>b</p></body></html>',
        ],
        spine: [0, 1, 0, 1, 0],
      );
      final styledPaths = <String>[];
      final report = await run(
        [entry(15)],
        documentStyler: (context, document) {
          styledPaths.add(document.path);
          return defaultDocumentStyler(context, document);
        },
      );

      final r = report.results.single;
      expect(r.cls, WideClass.ok);
      expect(styledPaths, ['c0.xhtml', 'c1.xhtml']);
      expect(r.documents, 2);
      expect(r.styledDocuments, 2);
    },
  );

  test('documento no modo tolerante: contado, não reprova', () async {
    routes[10] = buildMiniEpub([
      '<html xmlns="$_xhtmlNs"><body><p>ok</p></body></html>',
      '<html xmlns="$_xhtmlNs"><body><p>aberto</div></body></html>',
    ]);
    final report = await run([entry(10)]);

    final r = report.results.single;
    expect(r.cls, WideClass.ok);
    expect(r.tolerantDocuments, greaterThan(0));
    expect(report.tolerantDocuments, r.tolerantDocuments);
    expect(report.exitCode, 0);
    final bmf = report.toBmf();
    expect((bmf['wide/documents-tolerant']! as Map)['count'], {
      'value': r.tolerantDocuments.toDouble(),
    });
  });

  test('diagnóstico error: diagnostics-error, não reprova', () async {
    routes[6] = good;
    final report = await run([
      entry(6),
    ], reader: (file) async => const WideRead(hasError: true));

    expect(report.results.single.cls, WideClass.diagnosticsError);
    expect(report.exitCode, 0);
  });

  test('mistura: contagens por classe e BMF com todas as classes', () async {
    routes[1] = good;
    routes[2] = Uint8List.sublistView(good, 0, 100);
    routes[3] = good;
    final report = await run([
      entry(1),
      entry(2),
      entry(3, sha: '0' * 64),
      entry(4, sha: '1' * 64),
    ]);

    expect(report.counts[WideClass.ok], 1);
    expect(report.counts[WideClass.failed], 1);
    expect(report.counts[WideClass.drift], 1);
    expect(report.counts[WideClass.unavailable], 1);
    final bmf = report.toBmf();
    expect(
      bmf.keys,
      containsAll([
        'wide/ok',
        'wide/diagnostics-error',
        'wide/failed',
        'wide/crashed',
        'wide/drift',
        'wide/unavailable',
      ]),
    );
    expect((bmf['wide/ok']! as Map)['count'], {'value': 1.0});
    expect((bmf['wide/crashed']! as Map)['count'], {'value': 0.0});
    expect(report.summary(), contains('2')); // ebook do failed
  });

  test('runWideMode grava o BMF e devolve o exit code', () async {
    routes[7] = good;
    final manifest = File('${cacheDir.path}/pg-wide.json')
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'books': [
            {'ebookNo': 7, 'url': '${uri(7)}', 'sha256': _sha(good)},
          ],
        }),
      );
    final out = File('${cacheDir.path}/wide.json');

    final code = await runWideMode(
      manifestPath: manifest.path,
      cacheDir: cacheDir,
      outPath: out.path,
      log: StringBuffer(),
    );

    expect(code, 0);
    final bmf = jsonDecode(out.readAsStringSync()) as Map<String, Object?>;
    expect((bmf['wide/ok']! as Map)['count'], {'value': 1.0});
  });

  group('catraca dos contadores', () {
    BookPagination pag({int exceptions = 0, int text = 0}) => BookPagination(
      pages: 1,
      chapters: 3,
      exceptions: exceptions,
      textFailures: text,
      exceptionCases: [
        for (var i = 0; i < exceptions; i++)
          const WideCase('OEBPS/poema.xhtml', 'textHole'),
      ],
      textCases: [
        for (var i = 0; i < text; i++)
          WideCase('OEBPS/c$i.xhtml', WideCase.readingTextKind),
      ],
    );

    Future<WideReport> withPagination(BookPagination p) async {
      routes[31] = good;
      return run([entry(31)], bookPaginate: (_, _, _) async => p);
    }

    const limits = WideLimits(
      conservationExceptions: 2,
      readingTextFailures: 1,
    );

    test('no limite passa', () async {
      final report = await withPagination(pag(exceptions: 2, text: 1));
      expect(report.limitBreaches(limits), isEmpty);
    });

    test('abaixo do limite passa', () async {
      final report = await withPagination(pag());
      expect(report.limitBreaches(limits), isEmpty);
    });

    test('acima do limite reprova e lista os casos, sem texto', () async {
      final report = await withPagination(pag(exceptions: 3, text: 2));
      final b = report.limitBreaches(limits);
      expect(b, hasLength(2));
      expect(b[0], contains('exceções de conservação subiu para 3'));
      expect(b[0], contains('limite 2'));
      expect(b[0], contains('#31 OEBPS/poema.xhtml textHole ×3'));
      expect(b[1], contains('#31 OEBPS/c1.xhtml reading-text'));
      expect(report.summary(), contains('#31 OEBPS/poema.xhtml textHole ×3'));
    });

    test('runWideMode: exit 1 e relatório com a mensagem', () async {
      routes[7] = good;
      final manifest = File('${cacheDir.path}/pg-wide.json')
        ..writeAsStringSync(
          jsonEncode({
            'version': 1,
            'books': [
              {'ebookNo': 7, 'url': '${uri(7)}', 'sha256': _sha(good)},
            ],
          }),
        );
      final lim = File('${cacheDir.path}/limites.json');
      final rep = File('${cacheDir.path}/r.md');
      Future<int> go() => runWideMode(
        manifestPath: manifest.path,
        limitsPath: lim.path,
        cacheDir: cacheDir,
        reportPath: rep.path,
        log: StringBuffer(),
      );
      // O livro bom não gera exceção: 0 passa com limite 0.
      lim.writeAsStringSync(
        '{"version":1,"conservationExceptions":0,"readingTextFailures":0}',
      );
      expect(await go(), 0);
      expect(rep.readAsStringSync(), isNot(contains('CATRACA')));

      // Uma linha de 900 px é cortada (exceção): o limite 0 reprova.
      final cut = buildMiniEpub([
        '<html xmlns="$_xhtmlNs"><body>'
            '<p style="font-size:900px;line-height:1">b</p></body></html>',
      ]);
      routes[8] = cut;
      manifest.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'books': [
            {'ebookNo': 8, 'url': '${uri(8)}', 'sha256': _sha(cut)},
          ],
        }),
      );
      expect(await go(), 1);
      final text = rep.readAsStringSync();
      expect(text, contains('CATRACA: exceções de conservação'));
      expect(text, contains('#8 c0.xhtml textHole'));
      lim.writeAsStringSync(
        '{"version":1,"conservationExceptions":99,"readingTextFailures":99}',
      );
      expect(await go(), 0);
    });

    test('abaixo do limite: aviso informativo, sem reprovar', () async {
      final report = await withPagination(pag(exceptions: 1, text: 1));
      expect(report.limitBreaches(limits), isEmpty);
      final notes = report.limitNotes(limits);
      expect(notes, [
        'contador exceções de conservação abaixo do limite (1 < 2): '
            'baixe o limite para 1',
      ]);
    });

    test('runWideMode: limites inválidos falham antes do corpus', () async {
      final bad = File('${cacheDir.path}/ruim.json')..writeAsStringSync('{}');
      // O manifesto nem existe: se os limites não falhassem primeiro, a
      // exceção seria outra (FileSystemException).
      await expectLater(
        runWideMode(
          manifestPath: '${cacheDir.path}/nao-existe.json',
          limitsPath: bad.path,
          cacheDir: cacheDir,
          log: StringBuffer(),
        ),
        throwsFormatException,
      );
    });

    test('WideLimits.load valida o arquivo', () {
      final f = File('${cacheDir.path}/l.json')..writeAsStringSync('{}');
      expect(() => WideLimits.load(f.path), throwsFormatException);
      f.writeAsStringSync(
        '{"version":1,"conservationExceptions":-1,"readingTextFailures":0}',
      );
      expect(() => WideLimits.load(f.path), throwsFormatException);
      f.writeAsStringSync(
        '{"version":1,"conservationExceptions":5,"readingTextFailures":6}',
      );
      final l = WideLimits.load(f.path);
      expect(l.conservationExceptions, 5);
      expect(l.readingTextFailures, 6);
    });

    test('o arquivo do repositório é válido', () {
      final l = WideLimits.load('../corpus/pg-wide-limites.json');
      expect(l.conservationExceptions, greaterThanOrEqualTo(0));
    });
  });

  test('loadPgWide valida a estrutura', () {
    final f = File('${cacheDir.path}/bad.json')..writeAsStringSync('{}');
    expect(() => loadPgWide(f.path), throwsFormatException);
    f.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'books': [
          {'ebookNo': 84, 'url': 'https://x/84.epub', 'sha256': 'AB' * 32},
        ],
      }),
    );
    final entries = loadPgWide(f.path);
    expect(entries.single.ebookNo, 84);
    expect(entries.single.sha256, 'ab' * 32);
  });

  test(
    'Retry-After longo: para de pedir; cache continua, resto unavailable',
    () async {
      routes[1] = good;
      routes[2] = good;
      // 1 entra no cache; 3 devolve 503 com Retry-After longo; 4 e 5 não podem
      // chegar ao servidor.
      final fetcher = CorpusFetcher(cacheDir: cacheDir);
      addTearDown(fetcher.close);
      await fetcher.fetch(
        CorpusEntry(
          id: 'x',
          url: uri(1),
          mirrorUrl: null,
          sha256: _sha(good),
          license: '',
          source: '',
          tags: const {},
          mirrorable: false,
        ),
      );
      var hits = 0;
      await server.close(force: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        hits++;
        r.response.statusCode = HttpStatus.serviceUnavailable;
        r.response.headers.set('retry-after', '21600');
        await r.response.close();
      });
      final entries = [
        PgWideEntry(ebookNo: 3, url: uri(3), sha256: '3' * 64),
        PgWideEntry(ebookNo: 4, url: uri(4), sha256: '4' * 64),
        PgWideEntry(ebookNo: 1, url: uri(1), sha256: _sha(good)),
        PgWideEntry(ebookNo: 5, url: uri(5), sha256: '5' * 64),
      ];

      final report = await runWide(
        entries,
        cacheDir: cacheDir,
        fetcher: fetcher,
        log: StringBuffer(),
      );

      expect(hits, 1);
      expect(report.results.map((r) => r.cls), [
        WideClass.unavailable,
        WideClass.unavailable,
        WideClass.ok,
        WideClass.unavailable,
      ]);
      expect(report.exitCode, 0);
    },
  );
}

/// Medidor que lança uma exceção que não é `GalleyException`: o paginador
/// a captura e emite `layout.internalError`.
final class _ThrowingMeasurer implements TextMeasurer {
  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      throw StateError('medidor quebrado');

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      throw StateError('medidor quebrado');
}
