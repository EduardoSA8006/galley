// A entrada do sumário na leitura: os lugares que o worker manda chegam à
// tabela da sessão.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../../../support/worker_faults.dart';

/// Um arquivo com dois capítulos: `a` no alto e `b` depois de [lines] linhas.
String _twoChapters({int lines = 60}) =>
    '<h2 id="a">A</h2><p>${wordsForLines(lines)}</p>'
    '<h2 id="b">B</h2><p>${wordsForLines(lines)}</p>';

/// O sumário de [files] arquivos de [_twoChapters]: `0.a`, `0.b`, `1.a`, …
String _toc(int files) => [
  for (var i = 0; i < files; i++)
    tocItem('$i.a', 'ch$i.xhtml#a') + tocItem('$i.b', 'ch$i.xhtml#b'),
].join();

void main() {
  /// O nome que a tabela dá ao nó [node] do arquivo [spine].
  String? entryAt(ControllerHarness h, int spine, int node) => h
      .engine
      .session!
      .tocTable
      .entryAt(DocumentPosition(spine, node, 0))
      ?.label;

  /// O último nó do arquivo: depois de qualquer lugar.
  const end = 1 << 20;

  test(
    'depois da estatística, a tabela responde em todos os arquivos',
    () async {
      final book = await tocBook(
        [for (var i = 0; i < 3; i++) _twoChapters()],
        toc: _toc(3),
        css: kRigCss,
      );
      addTearDown(book.close);
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      for (var i = 0; i < 3; i++) {
        expect(entryAt(h, i, 0), '$i.a');
        expect(entryAt(h, i, end), '$i.b');
      }
      // A tabela já se completou.
      expect(h.engine.session!.tocTable.finish(), isFalse);
    },
  );

  test('arquivo que derruba o worker duas vezes: as entradas dele ficam no '
      'começo', () async {
    final book = await tocBook(
      [for (var i = 0; i < 3; i++) _twoChapters()],
      toc: _toc(3),
      css: kRigCss,
    );
    addTearDown(book.close);
    late InProcessChapterSource source;
    final h = ControllerHarness(
      sourceFactory: (book, preferences, environment) async {
        source = await InProcessChapterSource.start(
          book,
          preferences: preferences,
          environment: environment,
          respawnWaits: kNoRespawnWaits,
        );
        // Antes de o leitor pedir qualquer coisa: o pedido do arquivo 1 e a
        // repetição dele derrubam o worker.
        var sends = 0;
        source.onSendForTest = (request) {
          if (request is SummaryRequest && sends++ == 0) {
            source.crashForTest(duringRequest: true);
          }
        };
        source
          ..crashForTest(duringRequest: true)
          ..summary(1).ignore();
        return source;
      },
    );
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    expect(source.isUnavailable(1), isTrue);
    expect(entryAt(h, 1, 0), '1.a');
    expect(entryAt(h, 1, end), '1.a');
    // Controle: os outros têm os lugares reais.
    expect(entryAt(h, 0, end), '0.b');
    expect(entryAt(h, 2, end), '2.b');
  });

  test('arquivo acima do teto do ZipLimits: o mesmo', () async {
    final book = await tocBook(
      [_twoChapters(lines: 2), _twoChapters(), _twoChapters(lines: 2)],
      toc: _toc(3),
      css: kRigCss,
      limits: const ZipLimits(maxContentDocumentSize: 2000),
    );
    addTearDown(book.close);
    final h = ControllerHarness(raw: true);
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    expect(h.inners.single.isUnavailable(1), isTrue);
    expect(entryAt(h, 1, end), '1.a');
    expect(entryAt(h, 2, end), '2.b');
  });

  test('os lugares não avisam os ouvintes: o mesmo número de avisos da '
      'abertura até o fim', () async {
    final book = await tocBook(
      [for (var i = 0; i < 3; i++) _twoChapters()],
      toc: _toc(3),
      css: kRigCss,
    );
    addTearDown(book.close);
    final h = ControllerHarness();
    addTearDown(h.close);
    await h.openReady(book);
    await h.drain();
    // Medido antes de a sessão guardar os lugares.
    expect(h.states, hasLength(6));
    // Controle: a tabela responde.
    expect(entryAt(h, 2, end), '2.b');
  });
}
