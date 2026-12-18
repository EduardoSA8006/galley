/// Livro, worker em processo, paginador e agendador amarrados como o
/// controller do leitor fará (Task 17), para os testes do agendador e da
/// estimativa.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import 'fake_frame_driver.dart';
import 'layout_fixture.dart' show kLayoutTestEnvironment;
import 'reader_fixture.dart';
import 'worker_faults.dart';

/// Folha dos livros do agendador: sem margens. Com margem positiva no
/// `body`, abrir o layout de um capítulo mede as larguras intrínsecas do
/// conteúdo inteiro (Ruling r7, `_keepInside`), fora do orçamento do passo
/// mas dentro da fatia — ver o relatório da Task 16.
const String kRigCss = 'body{margin:0} p{margin:0}';

/// Configuração dos testes do agendador (área de conteúdo 400 × 576).
const LayoutConfig kRigConfig = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

/// Livro, worker em processo, paginador e agendador amarrados como o
/// controller fará (Task 17): o `priorityOf` do paginador lê o agendador.
final class Rig {
  Rig._(this.book, this.inner, this.source, this.config);

  final EpubBook book;
  final InProcessChapterSource inner;
  final ProbeChapterSource source;
  final LayoutConfig config;
  final FakeClock clock = FakeClock();
  late final FakeTextMeasurer measurer = FakeTextMeasurer(
    clock: clock,
    microsPerChar: 1,
  );
  late final FakeFrameDriver driver = FakeFrameDriver(clock: clock);
  final List<WorkerFailedException> fatal = [];

  /// Diagnósticos do agendador.
  final CollectingDiagnosticSink sink = CollectingDiagnosticSink();
  late final BookPaginator paginator;
  late final LayoutScheduler scheduler;
  int changes = 0;

  static Future<Rig> open({
    int chapters = 5,
    int lines = 300,
    LayoutConfig config = kRigConfig,
    String css = kRigCss,
    String Function(int spine)? body,
    void Function(int spine, ChapterInput input)? onInput,
    Map<String, Object> extra = const {},
  }) async {
    final book = await readerBook(
      chapters: chapters,
      linesPerChapter: lines,
      css: css,
      body: body,
      extra: extra,
    );
    final inner = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
      respawnWaits: kNoRespawnWaits,
    );
    final rig = Rig._(book, inner, ProbeChapterSource(inner), config);
    rig.paginator = buildPaginator(
      book: book,
      source: rig.source,
      pool: HyphenatorPool(
        build: (key) async => HyphenationCatalog.buildForKey(key),
      ),
      config: config,
      measurer: rig.measurer,
      priorityOf: (s) => rig.scheduler.priorityOf(s),
      onFatal: rig.fatal.add,
      onInput: onInput,
      clock: rig.clock,
    );
    rig.scheduler = LayoutScheduler(
      paginator: rig.paginator,
      driver: rig.driver,
      source: rig.source,
      clock: rig.clock,
      sink: rig.sink,
    );
    rig.scheduler.changes.listen((_) => rig.changes++);
    return rig;
  }

  /// Fatias urgentes até o alvo ficar pronto (com teto).
  Future<void> untilTargetReady() async {
    for (var i = 0; !scheduler.targetReady; i++) {
      if (i > 10000) fail('o alvo não ficou pronto');
      await driver.pump();
    }
  }

  Future<void> close() async {
    scheduler.dispose();
    await source.dispose();
    await book.close();
  }
}

/// O nó de texto mais longo do capítulo [spine].
Future<int> longestTextNode(ChapterSource source, int spine) async {
  final tree = (await source.chapter(spine)).document.tree;
  var best = -1;
  var length = -1;
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    final l = tree.textOf(n).length;
    if (l > length) {
      best = n;
      length = l;
    }
  }
  return best;
}
