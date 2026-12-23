import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/models/manifest.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';

ReaderChapter _chapter(int i) => ReaderChapter(
  spineIndex: i,
  item: SpineItem(
    item: ManifestItem(id: 'c$i', path: 'c$i.xhtml', mediaType: 'x'),
  ),
);

void _distinct<T>(T base, List<T> others) {
  expect(base, base);
  for (final o in others) {
    expect(o, isNot(base));
    expect(o.hashCode, isNot(base.hashCode));
  }
}

void main() {
  test('SearchOptions', () {
    expect(const SearchOptions().maxResults, 1000);
    expect(const SearchOptions(), const SearchOptions());
    expect(const SearchOptions().hashCode, const SearchOptions().hashCode);
    _distinct(const SearchOptions(), const [
      SearchOptions(matchCase: true),
      SearchOptions(matchDiacritics: true),
      SearchOptions(maxResults: 5),
      SearchOptions(highlightAll: true),
    ]);
    expect(const SearchOptions().toString(), contains('maxResults: 1000'));
  });

  test('SearchProgress', () {
    const b = SearchProgress(
      chaptersDone: 1,
      chaptersTotal: 2,
      found: 3,
      truncated: false,
    );
    expect(
      b,
      const SearchProgress(
        chaptersDone: 1,
        chaptersTotal: 2,
        found: 3,
        truncated: false,
      ),
    );
    _distinct(b, const [
      SearchProgress(
        chaptersDone: 2,
        chaptersTotal: 2,
        found: 3,
        truncated: false,
      ),
      SearchProgress(
        chaptersDone: 1,
        chaptersTotal: 3,
        found: 3,
        truncated: false,
      ),
      SearchProgress(
        chaptersDone: 1,
        chaptersTotal: 2,
        found: 4,
        truncated: false,
      ),
      SearchProgress(
        chaptersDone: 1,
        chaptersTotal: 2,
        found: 3,
        truncated: true,
      ),
    ]);
    expect(b.toString(), contains('found: 3'));
  });

  test('SearchSummary', () {
    const b = SearchSummary(total: 1, truncated: false, cancelled: false);
    expect(
      b,
      const SearchSummary(total: 1, truncated: false, cancelled: false),
    );
    _distinct(b, const [
      SearchSummary(total: 2, truncated: false, cancelled: false),
      SearchSummary(total: 1, truncated: true, cancelled: false),
      SearchSummary(total: 1, truncated: false, cancelled: true),
      SearchSummary(
        total: 1,
        truncated: false,
        cancelled: false,
        skippedChapters: [2],
      ),
    ]);
    expect(b.toString(), contains('total: 1'));
    expect(b.skippedChapters, isEmpty);
    // Por conteúdo, não por identidade.
    SearchSummary skipped(List<int> chapters) => SearchSummary(
      total: 1,
      truncated: false,
      cancelled: false,
      skippedChapters: chapters,
    );
    expect(skipped([2, 5]), skipped([2, 5]));
    expect(skipped([2, 5]).hashCode, skipped([2, 5]).hashCode);
    expect(skipped([2, 5]), isNot(skipped([2, 6])));
    expect(skipped([2, 5]), isNot(skipped([2])));
    expect(skipped([2, 5]).toString(), contains('skippedChapters: [2, 5]'));
  });

  test('SpeechOptions', () {
    const d = SpeechOptions();
    expect(d.skipNotes, isTrue);
    expect(d.skipRubyAnnotations, isTrue);
    expect(d.readImageAlt, isFalse);
    expect(d, const SpeechOptions());
    _distinct(d, const [
      SpeechOptions(skipNotes: false),
      SpeechOptions(skipRubyAnnotations: false),
      SpeechOptions(readImageAlt: true),
    ]);
    expect(d.toString(), contains('readImageAlt: false'));
  });

  test('SearchHit', () {
    final chapter = _chapter(0);
    SearchHit make({
      DocumentPosition? start,
      DocumentPosition? end,
      int spine = 0,
      ReaderChapter? ch,
      String excerpt = 'abc',
      int ms = 0,
      int me = 1,
    }) => SearchHit(
      start: start ?? const DocumentPosition(0, 1, 0),
      end: end ?? const DocumentPosition(0, 1, 1),
      spineIndex: spine,
      chapter: ch ?? chapter,
      excerpt: excerpt,
      matchStart: ms,
      matchEnd: me,
    );
    _distinct(make(), [
      make(start: const DocumentPosition(0, 1, 1)),
      make(end: const DocumentPosition(0, 1, 2)),
      make(spine: 1),
      make(ch: _chapter(0)),
      make(excerpt: 'abd'),
      make(ms: 1),
      make(me: 2),
    ]);
    expect(make(), make());
    expect(make().hashCode, make().hashCode);
    expect(make().toString(), contains('abc'));
  });

  test('PageChangeOrigin tem 5 casos', () {
    String name(PageChangeOrigin o) => switch (o) {
      PageChangeOrigin.gesture => 'g',
      PageChangeOrigin.program => 'p',
      PageChangeOrigin.accessibility => 'a',
      PageChangeOrigin.restore => 'r',
      PageChangeOrigin.speech => 's',
    };
    expect(PageChangeOrigin.values.map(name).toSet().length, 5);
  });
}
