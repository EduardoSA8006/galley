import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';
import '../../../support/worker_faults.dart';
import 'chapter_source_contract.dart';

void main() {
  chapterSourceContract(
    (book, {required preferences, required environment}) =>
        InProcessChapterSource.start(
          book,
          preferences: preferences,
          environment: environment,
          // Sem espera entre recriações: o contrato provoca 5 quedas sem
          // culpado; as esperas reais são do teste do vigia.
          respawnWaits: kNoRespawnWaits,
        ),
    (source, duringRequest) => (source as InProcessChapterSource).crashForTest(
      duringRequest: duringRequest,
    ),
  );

  test('timings: o capítulo informa o tempo de cálculo', () async {
    final book = await readerBook();
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    final timings = <ChapterTiming>[];
    final sub = source.timings.listen(timings.add);
    final input = await source.chapter(0);
    expect(timings, hasLength(1));
    expect(timings.single.spine, 0);
    expect(timings.single.styleEpoch, input.styleEpoch);
    expect(timings.single.workerMicros, greaterThan(0));
    expect(
      timings.single.replyMicros,
      greaterThanOrEqualTo(timings.single.workerMicros),
    );
    await sub.cancel();
    await source.dispose();
    await book.close();
  });
}
