import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show RestyleKind;
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';

void main() {
  late EpubBook book;
  late ChapterWorkerCore core;

  setUp(() async {
    book = await readerBook(
      body: (i) => i == 1
          ? '<p>A ação começa aqui.</p><p>${wordsForLines(2)}</p>'
          : '<p>Nada por aqui.</p><p>${wordsForLines(2)}</p>',
    );
    core = await ChapterWorkerCore.forBook(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
  });

  tearDown(() async {
    await core.close();
    await book.close();
  });

  Future<List<bool>> found(QuoteRequest request) async {
    final reply = await core.execute(request);
    expect(reply.error, isNull);
    final result = reply.value! as ChapterQuoteResult;
    expect(result.spine, request.spine);
    expect(result.token, request.token);
    return [for (final m in result.matches) m != null];
  }

  final acao = [
    QuoteQuery(TextQuote('ação')),
    QuoteQuery(TextQuote('Nada por')),
  ];
  final nada = [QuoteQuery(TextQuote('Nada por'))];

  group('conjunto de citações', () {
    test('registrado no 1º pedido, usado pelos que só o referenciam: o '
        'mesmo resultado que com as consultas', () async {
      expect(core.quoteSetForTest, 0);
      expect(await found(QuoteRequest(0, acao, 1, set: 7)), [false, true]);
      expect(core.quoteSetForTest, 7);
      expect(await found(const QuoteRequest(1, null, 1, set: 7)), [
        true,
        false,
      ]);
      expect(await found(const QuoteRequest(2, null, 1, set: 7)), [
        false,
        true,
      ]);
      // Controle: as mesmas consultas avulsas.
      expect(await found(QuoteRequest(1, acao, 2)), [true, false]);
    });

    test('um conjunto novo solta o anterior: referenciar o antigo falha só '
        'aquele pedido, sem derrubar o worker', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      await found(QuoteRequest(0, nada, 2, set: 8));
      expect(core.quoteSetForTest, 8);
      final stale = await core.execute(const QuoteRequest(1, null, 1, set: 7));
      expect(stale.value, isNull);
      expect(
        stale.error,
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
      );
      // O guardado segue valendo.
      expect(await found(const QuoteRequest(0, null, 2, set: 8)), [true]);
      expect(await found(const QuoteRequest(1, null, 2, set: 8)), [false]);
    });

    test('consultas avulsas (set 0) não trocam o conjunto guardado', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      expect(await found(QuoteRequest(1, nada, 2)), [false]);
      expect(core.quoteSetForTest, 7);
      expect(await found(const QuoteRequest(1, null, 1, set: 7)), [
        true,
        false,
      ]);
    });

    test(
      'pedido que referencia antes de qualquer registro: falha só ele',
      () async {
        final reply = await core.execute(
          const QuoteRequest(0, null, 1, set: 3),
        );
        expect(reply.error, isA<WorkerFailedException>());
        expect(core.quoteSetForTest, 0);
        // Controle: o worker segue atendendo.
        expect(await found(QuoteRequest(0, nada, 1, set: 3)), [true]);
      },
    );

    test('close solta o conjunto', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      expect(core.quoteSetForTest, 7);
      await core.close();
      expect(core.quoteSetForTest, 0);
    });
  });

  group('lugares do sumário', () {
    const three =
        '<h2 id="a">A</h2><p>x</p><h2 id="b">B</h2><p>y</p>'
        '<h2 id="c">C</h2>';
    final toc =
        tocItem('1', 'ch0.xhtml#a') +
        tocItem('2', 'ch0.xhtml#b') +
        tocItem('3', 'ch0.xhtml#c');

    Future<(EpubBook, ChapterWorkerCore)> open(
      List<String> bodies,
      String toc,
    ) async {
      final book = await tocBook(bodies, toc: toc);
      addTearDown(book.close);
      final core = await ChapterWorkerCore.forBook(
        book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      );
      addTearDown(core.close);
      return (book, core);
    }

    Future<WorkerReply> ok(
      ChapterWorkerCore core,
      WorkerRequest request,
    ) async {
      final reply = await core.execute(request);
      expect(reply.error, isNull);
      return reply;
    }

    test('vêm na resposta da primeira leitura do arquivo, e só nela', () async {
      final (_, core) = await open([three, '<p>sem entrada</p>'], toc);
      final reply = await ok(core, const StatsRequest(0));
      final (:spine, :places) = reply.tocPlaces.single;
      expect(spine, 0);
      expect(places, hasLength(6));
      expect([places[0], places[1], places[3], places[5]], [0, 0, 1, 2]);
      expect(places[2], lessThan(places[4]));
      // `withValue` os mantém.
      expect(reply.withValue(null).tocPlaces, reply.tocPlaces);

      final chapter = await ok(core, const ChapterRequest(0, 1));
      expect(chapter.tocPlaces, isEmpty);
      final tree = (chapter.value! as PipelineChapter).input.document.tree;
      expect(tree.idOf(places[2]), 'b');
      expect(tree.idOf(places[4]), 'c');
    });

    test('ler o arquivo de novo, depois de trocar o estilo, não os manda de '
        'novo', () async {
      // A largura decide a folha: trocar o ambiente refaz o casamento.
      final book = await tocBook(
        [three],
        toc: toc,
        css: '@media (min-width: 600px) { p { font-size: 30px } }',
      );
      addTearDown(book.close);
      final pipeline = await ChapterPipeline.start(
        book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
        sink: const NullDiagnosticSink(),
      );
      addTearDown(pipeline.close);
      await pipeline.chapter(0, epoch: 1);
      expect(pipeline.takeTocPlaces().single.spine, 0);
      expect(
        await pipeline.restyle(
          ReaderPreferences.none,
          const StyleEnvironment(pageWidth: 800, pageHeight: 624),
        ),
        RestyleKind.metrics,
      );
      final before = pipeline.debugMatchCount;
      await pipeline.chapter(0, epoch: 2);
      expect(pipeline.takeTocPlaces(), isEmpty);
      // Controle: o arquivo foi lido e casado de novo.
      expect(pipeline.debugMatchCount, before + 1);
    });

    test('arquivo sem entrada: nenhum; o vizinho com entrada, sim', () async {
      final (_, core) = await open([
        '<p>x</p>',
        three,
      ], tocItem('1', 'ch1.xhtml'));
      expect((await ok(core, const StatsRequest(0))).tocPlaces, isEmpty);
      final reply = await ok(core, const StatsRequest(1));
      expect(reply.tocPlaces.single.spine, 1);
      expect(reply.tocPlaces.single.places, [0, 0]);
    });

    test('nota noutro arquivo ainda não lido: vêm os lugares do arquivo da '
        'nota, com o número dele', () async {
      final (_, core) = await open([
        '<p>Texto<sup><a id="r" href="ch1.xhtml#n">1</a></sup>.</p>',
        '<h1>Notas</h1><p id="n">1. Nota. <a href="ch0.xhtml#r">↩</a></p>',
      ], tocItem('Notas', 'ch1.xhtml'));
      final chapter = await ok(core, const ChapterRequest(0, 1));
      expect(chapter.tocPlaces, isEmpty);
      final tree = (chapter.value! as PipelineChapter).input.document.tree;
      final reply = await ok(
        core,
        NoteFragmentRequest(
          0,
          tree.elementById('r')!,
          callSuperscript: true,
          epoch: 2,
        ),
      );
      expect(reply.value, isNotNull);
      expect(reply.tocPlaces.single.spine, 1);
    });

    test('vão também com o pedido que falha', () async {
      // O `ch9.xhtml` está no spine, mas não no zip.
      final book = await EpubBook.fromBytes(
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
      addTearDown(book.close);
      final tree = (await parseDocument(book, readerChapterPath(0))).tree;
      final core = await ChapterWorkerCore.forBook(
        book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      );
      addTearDown(core.close);
      final reply = await core.execute(
        NoteFragmentRequest(
          0,
          tree.elementById('r')!,
          callSuperscript: true,
          epoch: 1,
        ),
      );
      expect(reply.error, isA<ResourceNotFoundException>());
      expect(reply.tocPlaces.single.spine, 0);
    });
  });
}
