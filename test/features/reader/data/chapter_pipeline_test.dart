/// O cache do arquivo de notas do `ChapterPipeline` (revisão final da 7a,
/// I1): notas de fim num arquivo próprio não reprocessam o arquivo a cada
/// toque.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show RestyleKind;
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';

void main() {
  late NotesBook notes;
  late ChapterPipeline pipeline;

  setUp(() async {
    notes = await notesEpub2SeparateFile();
    pipeline = await ChapterPipeline.start(
      notes.book,
      preferences: const ReaderPreferences(),
      environment: kLayoutTestEnvironment,
      sink: const NullDiagnosticSink(),
    );
    // O capítulo da chamada fica na janela de leitura (retido).
    await pipeline.chapter(0, epoch: 1);
  });

  tearDown(() async {
    await pipeline.close();
    await notes.book.close();
  });

  Future<void> tap(int call, {bool note = true}) async {
    final f = await pipeline.noteFragment(
      0,
      call,
      callSuperscript: true,
      epoch: 1,
    );
    expect(f, note ? isNotNull : isNull);
  }

  int call(int i) => notes.named('cap1.xhtml', 'a')[i];

  test('segunda nota do mesmo arquivo não reprocessa o arquivo', () async {
    final before = pipeline.debugMatchCount;
    await tap(call(0)); // notas.xhtml#n1
    expect(pipeline.debugMatchCount, before + 1);
    await tap(call(1)); // notas.xhtml#n2
    await tap(call(0));
    expect(pipeline.debugMatchCount, before + 1);
    // Não entra na janela de leitura.
    expect(pipeline.retainedSpines, [0]);
  });

  test('guarda só o último arquivo de notas', () async {
    final before = pipeline.debugMatchCount;
    await tap(call(0)); // notas.xhtml
    // notas-soltas.xhtml (o primeiro bloco do arquivo não é nota, mas o
    // arquivo é lido e casado).
    await tap(call(2), note: false);
    expect(pipeline.debugMatchCount, before + 2);
    await tap(call(0)); // notas.xhtml de novo: saiu do cache
    expect(pipeline.debugMatchCount, before + 3);
  });

  test('restyle de métricas invalida o arquivo de notas guardado', () async {
    await tap(call(0));
    final before = pipeline.debugMatchCount;
    final kind = await pipeline.restyle(
      const ReaderPreferences(fontSize: Preference(1.5)),
      kLayoutTestEnvironment,
    );
    expect(kind, RestyleKind.metrics);
    await tap(call(1));
    expect(pipeline.debugMatchCount, before + 1);
  });

  test('restyle só de cores mantém o casamento guardado', () async {
    await tap(call(0));
    final before = pipeline.debugMatchCount;
    await pipeline.restyle(
      const ReaderPreferences(),
      const StyleEnvironment(pageWidth: 448, pageHeight: 624),
    );
    await tap(call(1));
    expect(pipeline.debugMatchCount, before);
  });

  test('close solta o arquivo de notas guardado', () async {
    await tap(call(0));
    expect(pipeline.debugNoteTargetSpine, 1);
    await pipeline.close();
    expect(pipeline.debugNoteTargetSpine, isNull);
  });

  _textCacheTests();
}

/// Coletor de diagnósticos dos testes do cache de texto.
final class _ListSink implements DiagnosticSink {
  final List<Diagnostic> all = [];

  @override
  void report(Diagnostic diagnostic) => all.add(diagnostic);
}

void _textCacheTests() {
  group('cache de texto do livro', () {
    late EpubBook book;
    late ChapterPipeline pipeline;
    late _ListSink sink;

    Future<ChapterPipeline> open(
      EpubBook b, {
      int textCacheBytes = kSearchTextCacheBytes,
    }) async {
      sink = _ListSink();
      return ChapterPipeline.start(
        b,
        preferences: const ReaderPreferences(),
        environment: kLayoutTestEnvironment,
        sink: sink,
        textCacheBytes: textCacheBytes,
      );
    }

    Future<void> drainStats(ChapterPipeline p, EpubBook b) async {
      for (var i = 0; i < b.spine.items.length; i++) {
        await p.stats(i);
      }
    }

    Future<List<List<ChapterMatch>>> searchAll(
      ChapterPipeline p,
      String query, [
      SearchOptions options = const SearchOptions(),
    ]) async => [
      for (var i = 0; i < book.spine.items.length; i++)
        (await p.search(
          i,
          query,
          options,
          limit: options.maxResults + 1,
          token: 1,
        )).matches,
    ];

    setUp(() async {
      book = await readerBook(
        chapters: 5,
        body: (i) => i.isEven
            ? '<p>A ação começa.</p><p>${wordsForLines(20)}</p>'
            : '<p>Nada.</p><p>${wordsForLines(20)}</p>',
      );
      pipeline = await open(book);
    });

    tearDown(() async {
      await pipeline.close();
      await book.close();
    });

    test('depois de stats(), a busca não monta texto', () async {
      await drainStats(pipeline, book);
      final builds = pipeline.debugTextBuilds;
      expect(builds, 5);
      final matches = await searchAll(pipeline, 'acao');
      expect(matches.map((m) => m.length), [1, 0, 1, 0, 1]);
      expect(pipeline.debugTextBuilds, builds);
      // A segunda busca com a mesma dobra reaproveita o normalizado.
      expect(await searchAll(pipeline, 'ACAO'), matches);
      expect(pipeline.debugTextBuilds, builds);
    });

    test('chapter() depois de stats() reaproveita o texto guardado', () async {
      await drainStats(pipeline, book);
      final builds = pipeline.debugTextBuilds;
      final c = await pipeline.chapter(2, epoch: 1);
      expect(c.reading, isNotNull);
      expect(pipeline.debugTextBuilds, builds);
    });

    test('teto (I1): o prefixo fica quente, a segunda busca monta no máximo '
        '3 textos, 1 reading.textCacheLimited', () async {
      await pipeline.stats(0);
      final one = pipeline.debugTextCacheBytes;
      expect(one, greaterThan(0));
      final expected = await searchAll(pipeline, 'acao');

      final capped = await open(book, textCacheBytes: (one * 2.5).round());
      try {
        await drainStats(capped, book);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(one * 2.5));
        final first = await searchAll(capped, 'acao');
        final builds = capped.debugTextBuilds;
        final second = await searchAll(capped, 'acao');
        expect(capped.debugTextBuilds - builds, lessThanOrEqualTo(3));
        expect(first, expected);
        expect(second, expected);
        final limited = sink.all.where(
          (d) => d.code == DiagnosticCodes.readingTextCacheLimited,
        );
        expect(limited, hasLength(1));
        expect(limited.single.severity, DiagnosticSeverity.info);
        expect(limited.single.location, isNotNull);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(one * 2.5));
      } finally {
        await capped.close();
      }
    });

    test('teto só dos normalizados: o prefixo normalizado sobrevive à '
        'segunda busca (o novo que não cabe não entra)', () async {
      // Sem teto: o tamanho de todos os textos e o de um normalizado.
      await drainStats(pipeline, book);
      final texts = pipeline.debugTextCacheBytes;
      await searchAll(pipeline, 'acao');
      final perNormalized = (pipeline.debugTextCacheBytes - texts) / 5;
      expect(perNormalized, greaterThan(0));

      // Cabem todos os textos e só dois normalizados e meio.
      final cap = texts + (perNormalized * 2.5).round();
      final capped = await open(book, textCacheBytes: cap);
      try {
        await drainStats(capped, book);
        final expected = await searchAll(capped, 'acao');
        expect(capped.debugNormalizations, 5);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(cap));
        final before = capped.debugNormalizations;
        final builds = capped.debugTextBuilds;
        expect(await searchAll(capped, 'ACAO'), expected);
        // Os capítulos 0 e 1 ficam quentes; só 2, 3 e 4 normalizam de novo
        // (com expulsão do mais antigo, seriam os 5).
        expect(capped.debugNormalizations - before, 3);
        expect(capped.debugTextBuilds, builds);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(cap));
        // Nenhum texto ficou de fora: sem reading.textCacheLimited.
        expect(
          sink.all.where(
            (d) => d.code == DiagnosticCodes.readingTextCacheLimited,
          ),
          isEmpty,
        );

        // Outra dobra: os normalizados da dobra antiga dão lugar aos novos.
        const exact = SearchOptions(matchDiacritics: true);
        await searchAll(capped, 'ação', exact);
        final again = capped.debugNormalizations;
        await searchAll(capped, 'ação', exact);
        expect(capped.debugNormalizations - again, 3);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(cap));
      } finally {
        await capped.close();
      }
    });

    test('search → matchQuotes → search no mesmo capítulo: 2 normalizações, '
        'não 3 (um normalizado por modo)', () async {
      await drainStats(pipeline, book);
      final before = pipeline.debugNormalizations;
      final first = await pipeline.search(
        0,
        'acao',
        const SearchOptions(),
        limit: 10,
        token: 1,
      );
      expect(pipeline.debugNormalizations - before, 1);
      // Casamento estrito: o normalizado com dobra (preguiçoso) não é
      // montado.
      final quotes = await pipeline.matchQuotes(0, [
        QuoteQuery(TextQuote('ação')),
      ], token: 7);
      expect(quotes.spine, 0);
      expect(quotes.token, 7);
      final m = quotes.matches.single!;
      expect(m.folded, isFalse);
      expect(
        (await pipeline.reading(0)).reading!.text.textBetween(m.start, m.end),
        'ação',
      );
      expect(pipeline.debugNormalizations - before, 2);
      final again = await pipeline.search(
        0,
        'acao',
        const SearchOptions(),
        limit: 10,
        token: 2,
      );
      expect(again.matches, first.matches);
      expect(pipeline.debugNormalizations - before, 2);
      // A citação de novo também reaproveita o seu.
      await pipeline.matchQuotes(0, [QuoteQuery(TextQuote('ação'))], token: 8);
      expect(pipeline.debugNormalizations - before, 2);
    });

    test('matchQuotes sem texto guardado monta o texto e oferece ao cache; '
        'casamento dobrado só quando não há estrito', () async {
      final builds = pipeline.debugTextBuilds;
      final r = await pipeline.matchQuotes(2, [
        QuoteQuery(TextQuote('ACAO COMECA')),
        QuoteQuery(TextQuote('não existe')),
      ], token: 3);
      expect(pipeline.debugTextBuilds, builds + 1);
      expect(r.matches.first!.folded, isTrue);
      expect(r.matches.last, isNull);
      // O texto ficou no cache: a busca não monta de novo.
      await pipeline.search(
        2,
        'acao',
        const SearchOptions(),
        limit: 10,
        token: 4,
      );
      expect(pipeline.debugTextBuilds, builds + 1);
    });

    test('teto com citações (F9): o lote despeja o modo de busca de OUTROS '
        'capítulos, do mais antigo ao mais novo; o do capítulo guardado '
        'fica; sem nada a despejar, o novo não entra', () async {
      const search = (true, true, false);
      const quote = (false, false, true);
      final q = [QuoteQuery(TextQuote('aaaa'))];
      // Sem teto: o tamanho dos textos e o de um normalizado de cada modo.
      await drainStats(pipeline, book);
      final texts = pipeline.debugTextCacheBytes;
      await searchAll(pipeline, 'acao');
      final withSearch = pipeline.debugTextCacheBytes;
      for (var i = 0; i < 5; i++) {
        await pipeline.matchQuotes(i, q, token: 1);
      }
      final perSearch = (withSearch - texts) / 5;
      final perQuote = (pipeline.debugTextCacheBytes - withSearch) / 5;
      final unit = perSearch > perQuote ? perSearch : perQuote;
      expect(unit, greaterThan(0));

      // Cabem os textos e três normalizados e meio.
      final cap = texts + (unit * 3.5).round();
      final capped = await open(book, textCacheBytes: cap);
      try {
        await drainStats(capped, book);
        Future<void> searchIn(int spine) => capped.search(
          spine,
          'acao',
          const SearchOptions(),
          limit: 10,
          token: 1,
        );
        List<Set<(bool, bool, bool)>> modes() => [
          for (var i = 0; i < 5; i++) capped.debugNormalizedModes(i),
        ];
        // Busca em 1, 0, 2: do mais antigo ao mais novo, (1, 0, 2).
        await searchIn(1);
        await searchIn(0);
        await searchIn(2);
        expect(modes(), [
          {search},
          {search},
          {search},
          <(bool, bool, bool)>{},
          <(bool, bool, bool)>{},
        ]);

        // Citação no 1: sai a busca do 0 (a mais antiga de outro
        // capítulo), não a do 1, que é mais antiga ainda.
        await capped.matchQuotes(1, q, token: 2);
        expect(modes(), [
          <(bool, bool, bool)>{},
          {search, quote},
          {search},
          <(bool, bool, bool)>{},
          <(bool, bool, bool)>{},
        ]);
        // Citação no 2: sai a busca do 1; a do 2 fica.
        await capped.matchQuotes(2, q, token: 2);
        expect(modes(), [
          <(bool, bool, bool)>{},
          {quote},
          {search, quote},
          <(bool, bool, bool)>{},
          <(bool, bool, bool)>{},
        ]);
        // Citação no 3: sai a busca do 2.
        await capped.matchQuotes(3, q, token: 2);
        expect(modes(), [
          <(bool, bool, bool)>{},
          {quote},
          {quote},
          {quote},
          <(bool, bool, bool)>{},
        ]);
        // Citação no 4: só há normalizados do mesmo modo; o novo não entra
        // e o resultado sai igual.
        final before = capped.debugNormalizations;
        final r = await capped.matchQuotes(4, q, token: 2);
        expect(r.matches.single, isNotNull);
        expect(capped.debugNormalizations, before + 1);
        expect(modes(), [
          <(bool, bool, bool)>{},
          {quote},
          {quote},
          {quote},
          <(bool, bool, bool)>{},
        ]);
        expect(capped.debugTextCacheBytes, lessThanOrEqualTo(cap));
      } finally {
        await capped.close();
      }
    });

    test('livro com chamadas entre arquivos: o segundo stats() (depois de um '
        'restyle de fonte) não monta texto', () async {
      // notas.xhtml chama cap1.xhtml de volta: o texto de cap1, guardado
      // antes, fica com as chamadas velhas (só os papéis mudam).
      final notes = await notesEpub2SeparateFile();
      final p = await open(notes.book);
      try {
        await drainStats(p, notes.book);
        final builds = p.debugTextBuilds;
        await p.restyle(
          const ReaderPreferences(fontSize: Preference(1.5)),
          kLayoutTestEnvironment,
        );
        await drainStats(p, notes.book);
        expect(p.debugTextBuilds, builds);
        // A busca usa o texto guardado (o texto não depende das chamadas).
        final r = await p.search(
          0,
          'texto',
          const SearchOptions(),
          limit: 10,
          token: 1,
        );
        expect(r.matches, hasLength(1));
        expect(p.debugTextBuilds, builds);
      } finally {
        await p.close();
        await notes.book.close();
      }
    });

    test('depois do stats(), cargas repetidas de um capítulo '
        'chamado de volta não remontam o texto nem mudam a versão', () async {
      // notas.xhtml chama cap1.xhtml de volta: o stats() sobe a versão das
      // chamadas de cap1 depois de guardar o texto dele.
      final notes = await notesEpub2SeparateFile();
      final p = await open(notes.book);
      try {
        await drainStats(p, notes.book);
        final builds = p.debugTextBuilds;
        var known = 0;
        final versions = <int>[];
        final copies = <bool>[];
        for (var k = 0; k < 4; k++) {
          final r = await p.reading(0, knownReading: known);
          versions.add(r.version);
          copies.add(r.reading != null);
          known = r.version;
        }
        // A primeira carga refaz os papéis (chamadas novas: o controle
        // positivo); as outras reaproveitam o texto refeito.
        expect(p.debugTextBuilds - builds, 1);
        expect(versions.toSet(), hasLength(1));
        expect(copies, [true, false, false, false]);
      } finally {
        await p.close();
        await notes.book.close();
      }
    });

    test('restyle de fonte (I2): stats() de novo não monta texto e a busca '
        'seguinte não casa documento', () async {
      await drainStats(pipeline, book);
      final builds = pipeline.debugTextBuilds;
      expect(
        await pipeline.restyle(
          const ReaderPreferences(fontSize: Preference(1.5)),
          kLayoutTestEnvironment,
        ),
        RestyleKind.metrics,
      );
      await drainStats(pipeline, book);
      expect(pipeline.debugTextBuilds, builds);
      final matches = pipeline.debugMatchCount;
      expect((await searchAll(pipeline, 'acao')).map((m) => m.length), [
        1,
        0,
        1,
        0,
        1,
      ]);
      expect(pipeline.debugMatchCount, matches);
    });

    group('restyle com mídia que muda', () {
      late EpubBook media;

      setUp(() async {
        media = await readerBook(
          chapters: 1,
          css: '@media (max-width: 300px) { p.x { display: none } }',
          body: (_) => '<p>a</p><p class="x">largo</p><p>b</p>',
        );
      });

      tearDown(() => media.close());

      Future<int> count(ChapterPipeline p) async => (await p.search(
        0,
        'largo',
        const SearchOptions(),
        limit: 10,
        token: 1,
      )).matches.length;

      const narrow = StyleEnvironment(pageWidth: 200, pageHeight: 624);

      test('a entrada vira unchecked; depois do stats() o texto de p.x '
          'sai', () async {
        final p = await open(media);
        try {
          await p.stats(0);
          expect(await count(p), 1);
          expect(p.debugTextUnchecked(0), isFalse);
          await p.restyle(const ReaderPreferences(), narrow);
          expect(p.debugTextUnchecked(0), isTrue);
          await p.stats(0);
          expect(p.debugTextUnchecked(0), isFalse);
          expect(await count(p), 0);
        } finally {
          await p.close();
        }
      });

      test('a busca sobre entrada unchecked confere antes de usar', () async {
        final p = await open(media);
        try {
          await p.stats(0);
          await p.restyle(const ReaderPreferences(), narrow);
          expect(await count(p), 0);
          expect(p.debugTextUnchecked(0), isFalse);
        } finally {
          await p.close();
        }
      });

      test(
        'mídia que muda sem mudar o texto: a conferência reaproveita',
        () async {
          final b = await readerBook(
            chapters: 1,
            css: '@media (max-width: 300px) { p { font-size: 30px } }',
            body: (_) => '<p>a largo b</p>',
          );
          final p = await open(b);
          try {
            await p.stats(0);
            final builds = p.debugTextBuilds;
            await p.restyle(const ReaderPreferences(), narrow);
            expect(p.debugTextUnchecked(0), isTrue);
            await p.stats(0);
            expect(p.debugTextUnchecked(0), isFalse);
            expect(p.debugTextBuilds, builds);
          } finally {
            await p.close();
            await b.close();
          }
        },
      );
    });
  });
}
