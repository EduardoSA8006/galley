// Busca no controller (SP7b, Task 9): `GalleyController.search` com
// resultados em ordem do livro, andamento, teto, cancelamento e as
// interrupções (busca nova, virada, restyle, dispose, worker caído);
// `showSearchHit`/`clearSearchHighlight` (destaque só nas camadas) e as
// cores de destaque do tema (troca só de cor de destaque = só repintura).
import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/search/galley_search.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/faulty_file.dart';
import '../../../support/paint_fixture.dart' show Pixels;
import '../../../support/real_fonts.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

final GlobalKey _boundaryKey = GlobalKey();

/// Todos os resultados e o resumo de [s].
Future<(List<SearchHit>, SearchSummary)> _all(GalleySearch s) async {
  final hits = await s.results.toList();
  return (hits, await s.done);
}

Future<ControllerHarness> _openPlain(
  EpubBook book, {
  ProbeChapterSource Function(ChapterSource inner)? wrap,
  ReaderPreferences preferences = ReaderPreferences.none,
}) async {
  final h = ControllerHarness(wrap: wrap, preferences: preferences);
  addTearDown(h.close);
  await h.openReady(book);
  return h;
}

/// Um parágrafo com [word] [n] vezes, entre palavras de recheio.
String _repeat(String word, int n) =>
    '<p>${List.generate(n, (k) => 'x$k $word').join(' ')} fim.</p>';

/// Livro de [chapters] capítulos com "palavra" 3 vezes em cada.
Future<EpubBook> _wordBook({int chapters = 3}) =>
    readerBook(chapters: chapters, body: (_) => _repeat('palavra', 3));

/// Sonda cuja busca emite o primeiro capítulo e depois [error].
final class _FailingSearch extends ProbeChapterSource {
  _FailingSearch(super.inner, this.error);
  final Object error;

  @override
  Stream<ChapterSearchResult> search(String query, SearchOptions options) {
    searchCalls.add((query, options));
    return inner.search(query, options).take(1).followedBy(error);
  }
}

extension on Stream<ChapterSearchResult> {
  Stream<ChapterSearchResult> followedBy(Object error) async* {
    yield* this;
    throw error;
  }
}

// ------------------------------------------------------------ widgets

/// O leitor numa árvore de widgets, com a harness.
Future<ControllerHarness> _openView(
  WidgetTester tester,
  EpubBook book, {
  GalleyLayout layout = const GalleyLayout(),
  ReaderPreferences preferences = ReaderPreferences.none,
  TextMeasurer? measurer,
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(
    layout: layout,
    preferences: preferences,
    measurer: measurer,
  )..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: _boundaryKey,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _w,
            height: _h,
            child: GalleyReader(controller: h.controller),
          ),
        ),
      ),
    ),
  );
  await h.openReady(book);
  await _settle(tester, h);
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

Future<void> _settle(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

/// Busca até o fim dentro de um `testWidgets` (fatias e eventos).
Future<(List<SearchHit>, SearchSummary)> _searchAll(
  WidgetTester tester,
  ControllerHarness h,
  String query, {
  SearchOptions options = const SearchOptions(),
}) async {
  final s = h.controller.search(query, options: options);
  final hits = <SearchHit>[];
  s.results.listen(hits.add);
  SearchSummary? summary;
  unawaited(s.done.then((v) => summary = v));
  await h.until(() => summary != null);
  await tester.pump();
  return (hits, summary!);
}

Future<Pixels> _pixels(WidgetTester tester) async {
  final boundary =
      _boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      return await Pixels.of(image);
    } finally {
      image.dispose();
    }
  }))!;
}

/// [fg] (ARGB, com alfa) sobre [bg] opaco.
int _blend(int fg, int bg) {
  final a = ((fg >>> 24) & 0xFF) / 255;
  int ch(int shift) {
    final f = (fg >> shift) & 0xFF;
    final b = (bg >> shift) & 0xFF;
    return (f * a + b * (1 - a)).round();
  }

  return 0xFF000000 | ch(16) << 16 | ch(8) << 8 | ch(0);
}

/// Pixels de [rect] a até 3 por canal de [argb].
int _near(Pixels px, Rect rect, int argb) {
  var n = 0;
  for (var y = rect.top.floor(); y < rect.bottom.ceil(); y++) {
    for (var x = rect.left.floor(); x < rect.right.ceil(); x++) {
      if (x < 0 || y < 0 || x >= px.width || y >= px.height) continue;
      final c = px.at(x, y);
      var ok = true;
      for (final shift in const [16, 8, 0]) {
        if ((((c >> shift) & 0xFF) - ((argb >> shift) & 0xFF)).abs() > 3) {
          ok = false;
        }
      }
      if (ok) n++;
    }
  }
  return n;
}

/// Capítulo 0 com "alvo" na primeira linha; capítulo 2 com "alvo" no
/// meio de um texto longo; o resto, texto longo sem ele.
String _targetBody(int spine) => switch (spine) {
  0 => '<p>Um alvo dois.</p><p>${wordsForLines(60)}</p>',
  2 => '<p>${wordsForLines(40)} alvo ${wordsForLines(20)}</p>',
  _ => '<p>${wordsForLines(60)}</p>',
};

Future<EpubBook> _targetBook(WidgetTester tester) async =>
    (await tester.runAsync(() => readerBook(css: kRigCss, body: _targetBody)))!;

void main() {
  group('busca', () {
    test('aceitação: "acao" acha "ação" no capítulo 1', () async {
      final book = await readerBook(
        body: (i) => i == 1
            ? '<p>Antes. Uma ação de verdade. Depois.</p>'
            : '<p>Nada aqui.</p>',
      );
      final h = await _openPlain(book);
      final (hits, summary) = await _all(h.controller.search('acao'));
      expect(hits, hasLength(1));
      final hit = hits.single;
      expect(hit.spineIndex, 1);
      expect(hit.chapter.spineIndex, 1);
      expect(hit.excerpt, contains('ação'));
      expect(hit.excerpt.substring(hit.matchStart, hit.matchEnd), 'ação');
      expect(
        summary,
        const SearchSummary(total: 1, truncated: false, cancelled: false),
      );
    });

    test('assinatura tardia: assinar results depois de rodar não perde '
        'resultado', () async {
      final h = await _openPlain(await _wordBook());
      final s = h.controller.search('palavra');
      await s.done;
      await pumpEventQueue();
      final hits = await s.results.toList();
      expect(hits, hasLength(9));
    });

    test('ordem do livro e progresso por capítulo', () async {
      final h = await _openPlain(await _wordBook());
      final s = h.controller.search('palavra');
      final seen = <SearchProgress>[];
      s.progress.addListener(() => seen.add(s.progress.value));
      final (hits, summary) = await _all(s);
      expect(hits, hasLength(9));
      for (var i = 1; i < hits.length; i++) {
        expect(hits[i - 1].start < hits[i].start, isTrue);
      }
      expect([for (final x in hits) x.spineIndex], [0, 0, 0, 1, 1, 1, 2, 2, 2]);
      expect(s.progress.value.chaptersDone, 3);
      expect(s.progress.value.chaptersTotal, 3);
      expect(s.progress.value.found, 9);
      expect([for (final p in seen) p.chaptersDone], [1, 2, 3]);
      expect(summary.total, 9);
    });

    test('teto: os primeiros maxResults e truncated, também com o teto no '
        'meio de um capítulo', () async {
      final h = await _openPlain(await _wordBook());
      final all = (await _all(h.controller.search('palavra'))).$1;
      final (five, s5) = await _all(
        h.controller.search(
          'palavra',
          options: const SearchOptions(maxResults: 5),
        ),
      );
      expect(five, all.take(5).toList());
      expect(
        s5,
        const SearchSummary(total: 5, truncated: true, cancelled: false),
      );
      // Teto exato (3 = o capítulo 0 inteiro): o resultado 4 está no
      // capítulo seguinte.
      final (three, s3) = await _all(
        h.controller.search(
          'palavra',
          options: const SearchOptions(maxResults: 3),
        ),
      );
      expect(three, all.take(3).toList());
      expect(s3.truncated, isTrue);
      // Teto acima do total: não truncado.
      final (nine, s9) = await _all(
        h.controller.search(
          'palavra',
          options: const SearchOptions(maxResults: 9),
        ),
      );
      expect(nine, all);
      expect(
        s9,
        const SearchSummary(total: 9, truncated: false, cancelled: false),
      );
    });

    test(
      'teto [U]: search("a", maxResults: 5) → exatamente 5, os primeiros',
      () async {
        final h = await _openPlain(
          await readerBook(body: (i) => '<p>a b a b a c$i</p>'),
        );
        final (hits, summary) = await _all(
          h.controller.search('a', options: const SearchOptions(maxResults: 5)),
        );
        expect(hits, hasLength(5));
        expect([for (final x in hits) x.spineIndex], [0, 0, 0, 1, 1]);
        expect(
          summary,
          const SearchSummary(total: 5, truncated: true, cancelled: false),
        );
      },
    );

    test(
      'consulta vazia depois de normalizar: total 0 sem ir ao worker',
      () async {
        final h = await _openPlain(await _wordBook());
        final s = h.controller.search(' ­ ');
        expect(await s.results.toList(), isEmpty);
        expect(
          await s.done,
          const SearchSummary(total: 0, truncated: false, cancelled: false),
        );
        expect(h.source.searchCalls, isEmpty);
      },
    );

    group('skippedChapters (#40)', () {
      /// "palavra" 3 vezes por capítulo; os de [unreadable] não abrem.
      Future<ControllerHarness> open(
        Set<int> unreadable, {
        int chapters = 5,
      }) async => _openPlain(
        await readerBook(
          chapters: chapters,
          limits: const ZipLimits(maxContentDocumentSize: 8 << 10),
          body: (i) =>
              _repeat('palavra', 3) +
              (unreadable.contains(i) ? '<p>${wordsForLines(320)}</p>' : ''),
        ),
      );

      test('os resultados dos outros capítulos e os ilegíveis no resumo, em '
          'ordem e imutáveis', () async {
        final h = await open({1, 3});
        final (hits, summary) = await _all(h.controller.search('palavra'));
        expect(
          [for (final x in hits) x.spineIndex],
          [
            for (final i in [0, 2, 4]) ...[i, i, i],
          ],
        );
        expect(
          summary,
          const SearchSummary(
            total: 9,
            truncated: false,
            cancelled: false,
            skippedChapters: [1, 3],
          ),
        );
        expect(() => summary.skippedChapters.add(9), throwsUnsupportedError);
      });

      test('no teto: só os ilegíveis até onde a busca chegou', () async {
        final h = await open({1, 3});
        final (_, summary) = await _all(
          h.controller.search(
            'palavra',
            options: const SearchOptions(maxResults: 4),
          ),
        );
        expect(summary.truncated, isTrue);
        expect(summary.skippedChapters, [1]);
      });

      test('cancelada: só os ilegíveis até onde a busca chegou', () async {
        final h = await open({1, 3});
        final s = h.controller.search('palavra');
        s.progress.addListener(() {
          if (s.progress.value.chaptersDone == 3) s.cancel();
        });
        final summary = await s.done;
        expect(summary.cancelled, isTrue);
        expect(summary.skippedChapters, [1]);
      });

      test('livro sadio: lista vazia', () async {
        final h = await open({});
        final (_, summary) = await _all(h.controller.search('palavra'));
        expect(summary.total, 15);
        expect(summary.skippedChapters, isEmpty);
      });

      test('disco que falha e volta: a falha não fica na lista da busca nem '
          'da âncora seguintes', () async {
        final dir = Directory.systemTemp.createTempSync('galley_search');
        addTearDown(() => dir.deleteSync(recursive: true));
        final disk = FaultyFile('${dir.path}/livro.epub');
        final memory = await _wordBook(chapters: 5);
        File(disk.path).writeAsBytesSync(await memory.readAllBytes());
        await memory.close();
        // Falha a partir da fonte criada: nenhum capítulo é lido na abertura.
        final h = await disk.run(
          () async => _openPlain(
            await EpubBook.open(disk.path),
            wrap: (inner) {
              disk.readError = const FileSystemException('disco ocupado');
              return ProbeChapterSource(inner);
            },
          ),
        );
        await h.drain();
        expect(h.diagnostics('layout.chapterUnavailable'), isNotEmpty);
        final anchor = TextAnchor(
          start: DocumentPosition(4, 0, 0, href: readerChapterPath(4)),
          end: DocumentPosition(4, 0, 14, href: readerChapterPath(4)),
          quote: TextQuote('x2 palavra fim'),
        );

        final (_, lost) = await _all(h.controller.search('palavra'));
        expect(lost.total, 0);
        expect(lost.skippedChapters, [0, 1, 2, 3, 4]);
        final unknown = await h.controller.resolveAnchors([anchor]).single;
        expect(unknown.status, AnchorStatus.notFound);
        expect(unknown.skippedChapters, [0, 1, 2, 3, 4]);

        disk.readError = null;
        final (_, found) = await _all(h.controller.search('palavra'));
        expect(found.total, 15);
        expect(found.skippedChapters, isEmpty);
        final resolved = await h.controller.resolveAnchors([anchor]).single;
        expect(resolved.status, isNot(AnchorStatus.notFound));
        expect(resolved.skippedChapters, isEmpty);
      });
    });

    test('busca nova cancela a anterior; nada de s1 depois de s2', () async {
      final h = await _openPlain(
        await readerBook(
          chapters: 10,
          body: (i) => '<p>casa rio $i ${wordsForLines(20)} casa rio</p>',
        ),
      );
      final s1 = h.controller.search('casa');
      final hits1 = <SearchHit>[];
      var closed1 = false;
      GalleySearch? s2;
      s1.results.listen(hits1.add, onDone: () => closed1 = true);
      // A busca nova chega com o capítulo 0 de s1 entregue.
      SearchProgress? progress1;
      s1.progress.addListener(() {
        if (s2 != null) return;
        progress1 = s1.progress.value;
        s2 = h.controller.search('rio');
      });
      while (s2 == null) {
        await Future<void>.delayed(Duration.zero);
      }
      final (hits2, summary2) = await _all(s2!);
      final summary1 = await s1.done;
      await pumpEventQueue();
      expect(progress1!.chaptersDone, 1);
      expect(
        summary1,
        const SearchSummary(total: 2, truncated: false, cancelled: true),
      );
      // Só os do capítulo 0, entregues antes da busca nova; depois, fim.
      expect(hits1, hasLength(2));
      expect(hits1.every((x) => x.spineIndex == 0), isTrue);
      expect(closed1, isTrue);
      expect(s1.progress.value, progress1);
      expect(hits2, hasLength(20));
      expect(summary2.cancelled, isFalse);
      expect(h.inners.last.queuedRequests, 0);
    });

    test(
      'cancel() no meio de 30 capítulos: cancelled e nada na fila',
      () async {
        final h = await _openPlain(await _wordBook(chapters: 30));
        final s = h.controller.search('palavra');
        final hits = <SearchHit>[];
        var closed = false;
        s.results.listen(hits.add, onDone: () => closed = true);
        // Cancela com o capítulo 3 entregue (o worker tem o resto na fila).
        s.progress.addListener(() {
          if (s.progress.value.chaptersDone == 3) s.cancel();
        });
        final summary = await s.done;
        final at = s.progress.value;
        expect(at.chaptersDone, 3);
        expect(summary.cancelled, isTrue);
        expect(summary.total, at.found);
        expect(h.inners.last.queuedRequests, 0);
        await pumpEventQueue(times: 50);
        expect(closed, isTrue);
        expect(hits, hasLength(at.found));
        expect(s.progress.value, at);
        // Depois do fim, cancel() não faz nada.
        s.cancel();
        expect(await s.done, summary);
      },
    );

    test(
      'virada durante a busca: next() em ≤ 3 quadros, PageChanged(program)',
      () async {
        final h = await _openPlain(await _wordBook(chapters: 30));
        await h.drain();
        final s = h.controller.search('palavra');
        final before = h.pageChanges.length;
        var done = false;
        unawaited(h.controller.next().whenComplete(() => done = true));
        for (var i = 0; i < 3 && !done; i++) {
          await h.settle();
          await h.driver.pump();
        }
        await h.settle();
        expect(done, isTrue);
        expect(h.pageChanges.length, before + 1);
        expect(h.pageChanges.last.origin, PageChangeOrigin.program);
        expect((await s.done).total, 90);
      },
    );

    test('restyle de métrica no meio (fontSize): o mesmo total', () async {
      final h = await _openPlain(await _wordBook(chapters: 12));
      final full = await _all(h.controller.search('palavra'));
      final s = h.controller.search('palavra');
      final hits = <SearchHit>[];
      s.results.listen(hits.add);
      s.progress.addListener(() {
        if (s.progress.value.chaptersDone != 1) return;
        h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.4),
        );
      });
      final summary = await s.done;
      await pumpEventQueue();
      expect(summary.total, full.$2.total);
      expect(hits, full.$1);
      expect(h.source.restylePreferences, isNotEmpty);
    });

    test('dispose no meio: done lança BookClosedException e results fecha '
        'sem erro', () async {
      final h = await _openPlain(await _wordBook(chapters: 30));
      final s = h.controller.search('palavra');
      final errors = <Object>[];
      var closed = false;
      s.results.listen(
        (_) {},
        onError: errors.add,
        onDone: () => closed = true,
      );
      s.progress.addListener(() {
        if (s.progress.value.chaptersDone == 2) h.controller.dispose();
      });
      await expectLater(s.done, throwsA(isA<BookClosedException>()));
      await pumpEventQueue();
      expect(errors, isEmpty);
      expect(closed, isTrue);
    });

    test('livro fechado no meio com results assinado sem onError: nenhum '
        'erro não tratado; results fecha e done traz o erro', () async {
      // Um erro em `results` sem `onError` escaparia para a zona do teste
      // e o reprovaria.
      final h = await _openPlain(await _wordBook(chapters: 30));
      final s = h.controller.search('palavra');
      final hits = <SearchHit>[];
      var closed = false;
      // Como no README: só o callback de dados.
      s.results.listen(hits.add, onDone: () => closed = true);
      s.progress.addListener(() {
        if (s.progress.value.chaptersDone == 2) h.controller.dispose();
      });
      await expectLater(s.done, throwsA(isA<BookClosedException>()));
      await pumpEventQueue(times: 50);
      expect(closed, isTrue);
      expect(hits, isNotEmpty);
    });

    test('dispose sem ninguém ouvindo done nem results: nenhum erro não '
        'tratado', () async {
      final h = await _openPlain(await _wordBook(chapters: 30));
      final s = h.controller.search('palavra');
      h.controller.dispose();
      await pumpEventQueue(times: 50);
      // A falha está lá para quem perguntar depois.
      await expectLater(s.done, throwsA(isA<BookClosedException>()));
    });

    test('sem livro: busca já terminada com BookClosedException', () async {
      final h = ControllerHarness();
      addTearDown(h.close);
      final s = h.controller.search('casa');
      await expectLater(s.done, throwsA(isA<BookClosedException>()));
      expect(await s.results.toList(), isEmpty);
    });

    test('falha fatal do worker: done e results falham com a '
        'WorkerFailedException', () async {
      final error = WorkerFailedException('caiu', fatal: true);
      final h = await _openPlain(
        await _wordBook(),
        wrap: (inner) => _FailingSearch(inner, error),
      );
      final s = h.controller.search('palavra');
      final hits = <SearchHit>[];
      final errors = <Object>[];
      s.results.listen(hits.add, onError: errors.add);
      await expectLater(s.done, throwsA(same(error)));
      await pumpEventQueue();
      expect(hits, hasLength(3));
      expect(errors, [same(error)]);
    });

    test('highlightAll: searchHits com todos; clearSearchHighlight limpa; '
        'busca nova limpa o destaque da anterior', () async {
      final h = await _openPlain(await _wordBook());
      final marks = h.engine.session!.marks;
      final (hits, summary) = await _all(
        h.controller.search(
          'palavra',
          options: const SearchOptions(highlightAll: true),
        ),
      );
      expect(marks.searchHits, hasLength(summary.total));
      expect(marks.searchHits.first, (
        start: hits.first.start,
        end: hits.first.end,
      ));
      await h.controller.showSearchHit(hits.first);
      expect(marks.searchHit, isNotNull);
      h.controller.clearSearchHighlight();
      expect(marks.searchHit, isNull);
      expect(marks.searchHits, isEmpty);

      await _all(
        h.controller.search(
          'palavra',
          options: const SearchOptions(highlightAll: true),
        ),
      );
      await h.controller.showSearchHit(hits.first);
      final s = h.controller.search('nada');
      expect(marks.searchHit, isNull);
      expect(marks.searchHits, isEmpty);
      await s.done;
    });

    test('ruby e chamada de nota: achados, com posições e destaques no '
        'texto original', () async {
      final book = await readerBook(
        chapters: 2,
        body: (i) => i == 1
            ? '<p><ruby>漢字<rt>かんじ</rt></ruby>が好き。</p>'
                  '<p>Era o fim da frase<a epub:type="noteref" '
                  'href="#n1">1</a>. Depois.</p>'
                  '<aside epub:type="footnote" id="n1"><p>Nota.</p></aside>'
            : '<p>Nada aqui.</p>',
      );
      final h = await _openPlain(book);
      final marks = h.engine.session!.marks;
      for (final (query, original) in [
        ('漢字が', '漢字かんじが'),
        ('fim da frase.', 'fim da frase1.'),
      ]) {
        final (hits, summary) = await _all(
          h.controller.search(
            query,
            options: const SearchOptions(highlightAll: true),
          ),
        );
        expect(summary.total, 1, reason: query);
        final hit = hits.single;
        expect(hit.spineIndex, 1);
        // O trecho é o do texto original; o termo cobre a anotação ou a
        // chamada do meio.
        expect(hit.excerpt.substring(hit.matchStart, hit.matchEnd), original);
        expect(marks.searchHits, [(start: hit.start, end: hit.end)]);
      }
    });

    test(
      'chamada sem sobrescrito: a busca a atravessa, como as outras',
      () async {
        final h = await _openPlain(
          await readerBook(
            chapters: 1,
            body: (_) =>
                '<p>O rio secou<a id="r1" href="#n1">[1]</a> ontem.</p>'
                '<p>Meio.</p>'
                '<p id="n1"><a href="#r1">[1]</a> A nota do rio.</p>',
          ),
        );
        final (hits, _) = await _all(h.controller.search('secou ontem'));
        final hit = hits.single;
        expect(
          hit.excerpt.substring(hit.matchStart, hit.matchEnd),
          'secou[1] ontem',
        );
        // O corpo da nota continua buscável.
        expect(
          (await _all(h.controller.search('nota do rio'))).$1,
          hasLength(1),
        );
      },
    );

    test(
      'start e end levam o href do capítulo; a igualdade não o olha',
      () async {
        final book = await _wordBook();
        final h = await _openPlain(book);
        final (hits, _) = await _all(h.controller.search('palavra'));
        expect(hits, hasLength(9));
        for (final hit in hits) {
          final href = book.spine.items[hit.spineIndex].item.path;
          expect(hit.start.href, href);
          expect(hit.end.href, href);
          final bare = SearchHit(
            start: hit.start.withHref(null),
            end: hit.end.withHref(null),
            spineIndex: hit.spineIndex,
            chapter: hit.chapter,
            excerpt: hit.excerpt,
            matchStart: hit.matchStart,
            matchEnd: hit.matchEnd,
          );
          expect(hit, bare);
          expect(hit.hashCode, bare.hashCode);
        }
      },
    );

    test('sem highlightAll: searchHits fica vazio', () async {
      final h = await _openPlain(await _wordBook());
      await _all(h.controller.search('palavra'));
      expect(h.engine.session!.marks.searchHits, isEmpty);
    });
  });

  group('o capítulo de cada resultado', () {
    /// Três capítulos por arquivo, com `zebra` em cada um (duas no segundo).
    Future<EpubBook> book() => tocBook(
      [
        for (var i = 0; i < 3; i++)
          '<h2 id="a">A</h2><p>zebra</p>'
              '<h2 id="b">B</h2><p>zebra zebra</p>'
              '<h2 id="c">C</h2><p>zebra</p>',
      ],
      toc: [
        for (var i = 0; i < 3; i++)
          for (final id in ['a', 'b', 'c']) tocItem('$i.$id', 'ch$i.xhtml#$id'),
      ].join(),
    );

    for (final held in [false, true]) {
      test('o do trecho, e não o do arquivo'
          '${held ? ', também antes do fim da estatística' : ''}', () async {
        final stats = Completer<void>();
        if (!held) stats.complete();
        final h = ControllerHarness(
          wrap: (inner) => ProbeChapterSource(inner)..holdStats = stats,
        );
        addTearDown(h.close);
        final b = await book();
        addTearDown(b.close);
        await h.openReady(b);
        final (hits, _) = await _all(h.controller.search('zebra'));
        expect(
          [for (final hit in hits) hit.chapter.tocEntry?.label],
          [
            for (var i = 0; i < 3; i++) ...['$i.a', '$i.b', '$i.b', '$i.c'],
          ],
        );
        expect(hits[0].chapter, isNot(hits[1].chapter));
        expect(hits[1].chapter, hits[2].chapter);
        // Por arquivo, pelo índice.
        expect(hits[0].spineIndex, hits[3].spineIndex);
        if (held) stats.complete();
      });
    }
  });

  group('cores', () {
    test('tema escuro sem campos → cor derivada 0x668AB4F8', () async {
      final h = await _openPlain(
        await _wordBook(),
        preferences: const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF121212,
              text: 0xFFE0E0E0,
              link: 0xFF8AB4F8,
            ),
          ),
        ),
      );
      expect(h.engine.session!.marks.searchHitColor, 0x668AB4F8);
    });

    test('o worker nunca recebe as cores de destaque', () async {
      const theme = ReaderTheme(
        background: 0xFFFFFFFF,
        text: 0xFF000000,
        link: 0xFF0000EE,
        searchHighlight: 0x80FF0000,
        speechHighlight: 0x2000FF00,
      );
      final h = await _openPlain(
        await _wordBook(),
        preferences: const ReaderPreferences(theme: Preference(theme)),
      );
      expect(h.engine.session!.marks.searchHitColor, 0x80FF0000);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
        theme: Preference(theme),
      );
      await h.drain();
      final sent = h.source.restylePreferences.single.theme!.value;
      expect(sent.searchHighlight, isNull);
      expect(sent.speechHighlight, isNull);
      expect(sent.background, theme.background);
    });
  });

  group('na tela', () {
    testWidgets('trocar só searchHighlight: só repintura (sem restyle, sem '
        'repaginar, sem regravar)', (tester) async {
      const base = ReaderTheme(
        background: 0xFFFFFFFF,
        text: 0xFF000000,
        link: 0xFF0000EE,
      );
      final h = await _openView(
        tester,
        await _targetBook(tester),
        preferences: const ReaderPreferences(theme: Preference(base)),
      );
      final marks = h.engine.session!.marks;
      final restyles = h.source.restylePreferences.length;
      final records = h.engine.pictures!.recordCount;
      final context = h.engine.paintContext;
      final states = h.states.length;
      var repaints = 0;
      marks.addListener(() => repaints++);
      h.controller.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFFFFFFFF,
            text: 0xFF000000,
            link: 0xFF0000EE,
            searchHighlight: 0x80FF0000,
          ),
        ),
      );
      await _settle(tester, h);
      expect(marks.searchHitColor, 0x80FF0000);
      expect(repaints, 1);
      expect(h.source.restylePreferences, hasLength(restyles));
      expect(h.engine.pictures!.recordCount, records);
      expect(identical(h.engine.paintContext, context), isTrue);
      expect(h.states.skip(states).where((s) => s.isRepaginating), isEmpty);
      expect(h.state.isRepaginating, isFalse);
      await _close(tester, h);
    });

    testWidgets('showSearchHit: resultado no capítulo 2 → vai até ele, um '
        'PageChanged(program) e o destaque', (tester) async {
      final h = await _openView(tester, await _targetBook(tester));
      final (hits, _) = await _searchAll(tester, h, 'alvo');
      expect([for (final x in hits) x.spineIndex], [0, 2]);
      final hit = hits[1];
      final before = h.pageChanges.length;
      var done = false;
      unawaited(
        h.controller.showSearchHit(hit).whenComplete(() => done = true),
      );
      await h.until(() => done);
      await _settle(tester, h);
      expect(h.state.chapter!.spineIndex, 2);
      expect(h.pageChanges.length, before + 1);
      expect(h.pageChanges.last.origin, PageChangeOrigin.program);
      expect(h.engine.session!.marks.searchHit, (
        start: hit.start,
        end: hit.end,
      ));
      expect(h.controller.rectsFor(hit.start, hit.end), isNotEmpty);
      await _close(tester, h);
    });

    testWidgets('showSearchHit: resultado já visível → nenhum PageChanged e '
        'nenhum Picture regravado', (tester) async {
      final h = await _openView(tester, await _targetBook(tester));
      final (hits, _) = await _searchAll(tester, h, 'alvo');
      final before = h.pageChanges.length;
      final records = h.engine.pictures!.recordCount;
      await h.controller.showSearchHit(hits.first);
      await tester.pump();
      expect(h.pageChanges.length, before);
      expect(h.engine.pictures!.recordCount, records);
      expect(h.engine.session!.marks.searchHit, (
        start: hits.first.start,
        end: hits.first.end,
      ));
      await _close(tester, h);
    });

    testWidgets('rolagem (I3): resultado na metade de baixo de uma faixa da '
        'qual só os 20 px de cima aparecem → rola e emite PageChanged', (
      tester,
    ) async {
      final h = await _openView(
        tester,
        await _targetBook(tester),
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(position.pixels + 20);
      await _settle(tester, h);
      final session = h.engine.session!;
      final strips = session.visiblePages;
      expect(strips, hasLength(2));
      final second = strips.last.rect;
      expect(second.top, closeTo(_h - 20, 1));
      final p = h.controller.positionAt(
        Offset(_w / 2, second.top + second.height * 0.75),
      )!;
      final hit = SearchHit(
        start: p,
        end: DocumentPosition(p.spineIndex, p.node, p.offset + 1),
        spineIndex: p.spineIndex,
        chapter: session.chapterAtPosition(p),
        excerpt: 'a',
        matchStart: 0,
        matchEnd: 1,
      );
      expect(session.isInView(hit.start), isFalse);
      // Um ponto na primeira faixa, no meio da tela, está na vista.
      final middle = h.controller.positionAt(const Offset(_w / 2, _h / 2))!;
      expect(session.isInView(middle), isTrue);
      final before = h.pageChanges.length;
      var done = false;
      unawaited(
        h.controller.showSearchHit(hit).whenComplete(() => done = true),
      );
      await h.until(() => done);
      await _settle(tester, h);
      expect(h.pageChanges.length, greaterThan(before));
      expect(session.isInView(hit.start), isTrue);
      await _close(tester, h);
    });

    testWidgets('pixel (medidor real): a cor derivada aparece dentro da '
        'caixa, por baixo do texto, só depois do showSearchHit', (
      tester,
    ) async {
      await loadRealFonts();
      final h = await _openView(
        tester,
        await _targetBook(tester),
        measurer: const FlutterTextMeasurer(),
      );
      final (hits, _) = await _searchAll(tester, h, 'alvo');
      final hit = hits.first;
      final box = h.controller.rectsFor(hit.start, hit.end).single;
      final tint = _blend(h.engine.session!.marks.searchHitColor, 0xFFFFFFFF);
      final records = h.engine.pictures!.recordCount;
      expect(_near(await _pixels(tester), box, tint), 0);
      await h.controller.showSearchHit(hit);
      await tester.pump();
      final px = await _pixels(tester);
      expect(
        _near(px, box, tint),
        greaterThan((box.width * box.height * 0.3).floor()),
      );
      // Nada fora da caixa (duas linhas abaixo).
      expect(_near(px, box.shift(Offset(0, box.height * 2)), tint), 0);
      expect(h.engine.pictures!.recordCount, records, reason: 'só a camada');
      h.controller.clearSearchHighlight();
      await tester.pump();
      expect(_near(await _pixels(tester), box, tint), 0);
      await _close(tester, h);
    });

    testWidgets('dispose no meio: tester.takeException() é nulo', (
      tester,
    ) async {
      final h = await _openView(
        tester,
        (await tester.runAsync(() => _wordBook(chapters: 30)))!,
      );
      final s = h.controller.search('palavra');
      // Sem ouvinte em done nem em results.
      h.controller.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await expectLater(s.done, throwsA(isA<BookClosedException>()));
    });
  });
}
