// A entrada do sumário na leitura: os lugares que o worker manda chegam à
// tabela da sessão.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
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

/// A página global que mostra [p].
int _pageOf(ControllerHarness h, DocumentPosition p) =>
    _paginator(h).pageOf(p)!;

/// O nome publicado.
String? _name(ControllerHarness h) => _nameIn(h.state);

String? _nameIn(ReaderState s) => s.chapter?.tocEntry?.label;

BookPaginator _paginator(ControllerHarness h) =>
    readerPaginatorOf(h.controller)!;

/// O lugar do elemento [id] do arquivo [spine].
Future<DocumentPosition> _placeOf(
  ControllerHarness h,
  int spine,
  String id,
) async => DocumentPosition(spine, (await h.source.nodeOfId(spine, id))!, 0);

/// Um leitor fechado no fim do teste. Com [stats], a estatística espera.
ControllerHarness _reader({
  ReadingMode mode = ReadingMode.singlePage,
  Completer<void>? stats,
  Set<int> unread = const {},
}) {
  final h = ControllerHarness(
    layout: GalleyLayout(mode: mode),
    wrap: (inner) => _Unread(inner, unread)..holdStats = stats,
  );
  addTearDown(h.close);
  return h;
}

Future<EpubBook> _book(List<String> bodies, String toc, {String? css}) async {
  final book = await tocBook(bodies, toc: toc, css: css ?? kRigCss);
  addTearDown(book.close);
  return book;
}

/// Anda do começo ao fim do livro e devolve o nome em cada vista, com as
/// páginas globais dela.
Future<List<({int first, int last, String? name})>> _walk(
  ControllerHarness h,
) async {
  final out = <({int first, int last, String? name})>[];
  for (var i = 0; i < 400; i++) {
    final first = h.globalPage!;
    final key = h.currentPage!;
    final open =
        h.controller.layout.mode == ReadingMode.spread &&
        key.local + 1 < _paginator(h).index.pageCountOf(key.spine);
    out.add((first: first, last: open ? first + 1 : first, name: _name(h)));
    if (h.state.isLastPage) return out;
    await h.run(h.controller.next);
  }
  fail('o livro não acaba');
}

/// A regra, pelas páginas: [starts] são os capítulos na ordem do texto, com a
/// página em que cada um começa.
String? _expected(List<(String, int)> starts, int first, int last) {
  for (final (name, page) in starts) {
    if (page >= first && page <= last) return name;
  }
  String? passed;
  for (final (name, page) in starts) {
    if (page < first) passed = name;
  }
  return passed;
}

/// Sonda que nunca responde, nem pede à fonte, os capítulos de [unread].
class _Unread extends ProbeChapterSource {
  _Unread(super.inner, this.unread);

  final Set<int> unread;

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) => unread.contains(spine)
      ? Completer<ChapterInput>().future
      : super.chapter(spine, priority: priority);
}

String _p(int lines) => '<p>${wordsForLines(lines)}</p>';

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

  group('o nome na tela', () {
    /// Três capítulos de 80 linhas num arquivo (30 linhas por página).
    Future<EpubBook> three() => _book(
      [
        [
          for (final id in ['a', 'b', 'c']) '<h2 id="$id">$id</h2>${_p(80)}',
        ].join(),
      ],
      [
        for (final id in ['a', 'b', 'c']) tocItem(id, 'ch0.xhtml#$id'),
      ].join(),
    );

    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      test('${mode.name}: três capítulos num arquivo: muda na vista em que '
          'cada um começa, também no meio da página', () async {
        final h = _reader(mode: mode);
        await h.openReady(
          await three(),
          width: mode == ReadingMode.spread ? 896 : 448,
        );
        await h.drain();
        final starts = [
          for (final id in ['a', 'b', 'c'])
            (id, _pageOf(h, await _placeOf(h, 0, id))),
        ];
        final b = await _placeOf(h, 0, 'b');
        final walk = await _walk(h);
        for (final v in walk) {
          expect(v.name, _expected(starts, v.first, v.last), reason: '$v');
        }
        expect(walk.map((v) => v.name).toSet(), {'a', 'b', 'c'});
        // Controle: `b` começa no meio da página dele.
        expect(_paginator(h).positionOf(starts[1].$2) < b, isTrue);
        if (mode == ReadingMode.spread) {
          // E um deles, só na página da direita.
          expect(
            walk.any(
              (v) => starts.any((s) => s.$2 == v.last && s.$2 > v.first),
            ),
            isTrue,
          );
        }
      });
    }

    test('parte e capítulo na mesma página, com texto entre eles: a parte; '
        'na seguinte, o capítulo', () async {
      final h = _reader();
      await h.openReady(
        await _book([
          '<h1 id="p">P</h1>${_p(3)}<h2 id="c">C</h2>${_p(60)}',
        ], tocItem('Parte I', 'ch0.xhtml#p', tocItem('Cap 1', 'ch0.xhtml#c'))),
      );
      await h.drain();
      expect(_name(h), 'Parte I');
      await h.run(h.controller.next);
      expect(_name(h), 'Cap 1');
    });

    group('arquivo sem entrada, ou com texto antes da primeira dele', () {
      Future<EpubBook> book() => _book(
        [_p(40), _twoChapters(), _p(40), '${_p(60)}<h2 id="z">Z</h2>${_p(9)}'],
        tocItem('a', 'ch1.xhtml#a') +
            tocItem('b', 'ch1.xhtml#b') +
            tocItem('z', 'ch3.xhtml#z'),
      );

      test('o nome do arquivo anterior; antes da primeira, nenhum', () async {
        final h = _reader();
        await h.openReady(await book());
        await h.drain();
        expect(_name(h), isNull);
        expect(h.state.chapter!.spineIndex, 0);
        for (final spine in [2, 3]) {
          await h.run(() => h.controller.goToSpine(spine));
          expect(_name(h), 'b');
          expect(h.state.chapter!.spineIndex, spine);
        }
        await h.run(() async => h.controller.goTo(await _placeOf(h, 3, 'z')));
        expect(_name(h), 'z');
      });

      for (final spine in [2, 3]) {
        test('abrir no arquivo $spine antes da estatística: o mesmo nome, já '
            'na primeira publicação com página', () async {
          final stats = Completer<void>();
          final h = _reader(stats: stats);
          await h.openReady(await book(), at: DocumentPosition(spine, 0, 0));
          final first = h.states.firstWhere((s) => s.page != null);
          expect(_nameIn(first), 'b');
          stats.complete();
          await h.drain();
          expect(_name(h), 'b');
        });
      }
    });

    group('arquivo sem página', () {
      for (final (label, hidden) in [
        ('vazio', ''),
        ('só display:none', '<p style="display:none">aaaa</p>'),
      ]) {
        test('$label: nunca dá o nome a uma página que tem o dela', () async {
          final h = _reader();
          await h.openReady(
            await _book(
              [
                _p(5),
                hidden,
                _p(5),
                hidden,
                _p(5),
                hidden,
                '${_p(5)}<h2 id="m">M</h2>${_p(5)}',
              ],
              tocItem('zero', 'ch0.xhtml') +
                  tocItem('um', 'ch1.xhtml') +
                  tocItem('dois', 'ch2.xhtml') +
                  tocItem('tres', 'ch3.xhtml') +
                  tocItem('cinco', 'ch5.xhtml') +
                  tocItem('m', 'ch6.xhtml#m'),
            ),
          );
          await h.drain();
          final walk = await _walk(h);
          // 1 e 3 não têm página; o 4, sem entrada, herda a do 3; o 6 tem
          // texto antes de `m`, na mesma página.
          expect([for (final v in walk) v.name], ['zero', 'dois', 'tres', 'm']);
        });
      }
    });

    test('arquivo ainda em paginação: um capítulo sem página pronta não dá '
        'o nome à última que há', () async {
      // Medida lenta: uma fatia não faz mais que uma página.
      final h = ControllerHarness(
        wrapMeasurer: (m) => FakeTextMeasurer(
          clock: (m as FakeTextMeasurer).clock,
          microsPerChar: 20,
        ),
      );
      addTearDown(h.close);
      await h.openReady(
        await _book([
          '${[for (var i = 0; i < 40; i++) _p(10)].join()}<h2 id="z">Z</h2>',
        ], tocItem('z', 'ch0.xhtml#z')),
      );
      // Anda sempre uma página além das prontas.
      final index = _paginator(h).index;
      var onLastReady = 0;
      h.controller.addListener(() {
        if (!index.isComplete(0) &&
            h.currentPage!.local == index.pageCountOf(0) - 1) {
          onLastReady++;
        }
      });
      while (index.pageCountOf(0) < 8) {
        final ready = index.pageCountOf(0);
        for (var i = h.currentPage!.local; i < ready; i++) {
          unawaited(h.controller.next());
        }
        await h.until(() => !h.engine.session!.hasPendingRequest);
      }
      // Controle: a tela esteve na última pronta, com o arquivo por acabar.
      expect(onLastReady, greaterThan(0));
      await h.drain();
      for (final s in h.states.where((s) => s.page != null)) {
        expect(_nameIn(s), isNull);
      }
      await h.run(() async => h.controller.goTo(await _placeOf(h, 0, 'z')));
      expect(_name(h), 'z');
    });

    test('rolagem: só quando a linha do título chega ao topo', () async {
      final h = _reader(mode: ReadingMode.scroll);
      await h.openReady(await three());
      await h.drain();
      final session = h.engine.session!;
      final b = await _placeOf(h, 0, 'b');
      final strip = _pageOf(h, b);
      void scrollTo(DocumentPosition top) => session.focusScroll(
        top,
        [PageKey(0, strip, h.currentPage!.generation)],
        origin: PageChangeOrigin.gesture,
        moved: true,
        scrolled: true,
      );
      // O título está a meia tela: o topo é a faixa dele, antes dele.
      final top = _paginator(h).positionOf(strip);
      expect(top < b, isTrue);
      scrollTo(top);
      expect(_name(h), 'a');
      scrollTo(DocumentPosition(0, b.node + 1, 0));
      expect(_name(h), 'b');
      scrollTo(top);
      expect(_name(h), 'a');
    });

    test('entrada para o documento de fallback do item', () async {
      final book = await EpubBook.fromBytes(
        buildEpub({
          readerChapterPath(0): readerChapter(_p(5)),
          'OEBPS/x.pdf': '%PDF',
          'OEBPS/nav.xhtml': readerChapter(
            '<nav epub:type="toc"><ol>${tocItem('f', 'ch0.xhtml')}</ol></nav>',
          ),
          'OEBPS/content.opf': opf3(
            manifest:
                '<item id="nav" href="nav.xhtml" properties="nav" '
                'media-type="application/xhtml+xml"/>'
                '<item id="a" href="ch0.xhtml" '
                'media-type="application/xhtml+xml"/>'
                '<item id="x" href="x.pdf" media-type="application/pdf" '
                'fallback="a"/>',
            spine: '<itemref idref="x"/>',
          ),
        }),
      );
      addTearDown(book.close);
      final h = _reader();
      await h.openReady(book);
      await h.drain();
      expect(_name(h), 'f');
    });

    test('linha de tabela com duas células altas: em cada página, o primeiro '
        'do texto que começa nela', () async {
      const left = ['a', 'b', 'c', 'd'];
      const right = ['e', 'f', 'g', 'h'];
      String cell(List<String> ids) =>
          '<td>${[for (final id in ids) '<h2 id="$id">$id</h2>${_p(12)}'].join()}</td>';
      final h = _reader();
      await h.openReady(
        await _book(
          ['<table><tr>${cell(left)}${cell(right)}</tr></table>'],
          [
            for (final id in [...left, ...right]) tocItem(id, 'ch0.xhtml#$id'),
          ].join(),
        ),
      );
      await h.drain();
      final starts = [
        for (final id in [...left, ...right])
          (id, _pageOf(h, await _placeOf(h, 0, id))),
      ];
      // Controle: a página desce da primeira célula para a segunda.
      expect(starts[4].$2, lessThan(starts[3].$2));
      for (final v in await _walk(h)) {
        final here = starts.where((s) => s.$2 == v.first);
        if (here.isNotEmpty) expect(v.name, here.first.$1, reason: '$v');
        expect(v.name, isNotNull);
      }
    });
  });

  group('repaginação', () {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      test('${mode.name}: até a página nova chegar, o nome de antes', () async {
        final h = _reader(mode: mode);
        await h.openReady(
          await _book([_twoChapters(lines: 75)], _toc(1)),
          width: mode == ReadingMode.spread ? 896 : 448,
        );
        await h.drain();
        // A vista em que `b` começa no meio: o nome é o dele, e o da posição
        // publicada, não.
        while (_name(h) != '0.b') {
          await h.run(h.controller.next);
        }
        expect(
          h.controller.chapterOf(h.state.position!)!.tocEntry!.label,
          '0.a',
        );
        final old = h.currentPage!.generation;
        h.states.clear();
        h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(2),
        );
        final waiting = <String?>[];
        await h.until(() {
          if (h.currentPage!.generation != old) return true;
          waiting.add(_name(h));
          return false;
        });
        expect(waiting, isNotEmpty);
        expect(waiting.toSet(), {'0.b'});
        await h.drain();
        // Com a letra maior, o começo da vista antiga fica numa página sem
        // `b`.
        expect(_name(h), '0.a');
      });
    }

    test('rolagem: rolar as faixas antigas na espera leva o nome com a '
        'posição', () async {
      final h = _reader(mode: ReadingMode.scroll);
      await h.openReady(await _book([_twoChapters()], _toc(1)));
      await h.drain();
      expect(_name(h), '0.a');
      final b = await _placeOf(h, 0, 'b');
      final old = h.currentPage!;
      final strip = PageKey(0, _pageOf(h, b), old.generation);
      final top = DocumentPosition(0, b.node + 1, 0);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(2),
      );
      await h.until(() => h.engine.session!.hasPendingRequest);
      expect(h.currentPage, old);
      expect(_name(h), '0.a');
      h.engine.session!.followScroll(top, strip, PageChangeOrigin.gesture);
      expect(h.currentPage!.generation, old.generation);
      expect(h.state.position, top);
      expect(_name(h), '0.b');
      await h.drain();
      expect(_name(h), '0.b');
    });
  });

  group('o aviso da tabela', () {
    test('sai no mesmo aviso do progresso, e chapterOf já responde', () async {
      final counts = <int>[];
      for (final anchors in [true, false]) {
        final stats = Completer<void>();
        final h = _reader(stats: stats, unread: {7});
        await h.openReady(
          await _book(
            [for (var i = 0; i < 8; i++) _twoChapters()],
            anchors
                ? _toc(8)
                : [for (var i = 0; i < 8; i++) tocItem('$i.a', 'ch$i.xhtml')]
                      .join(),
          ),
        );
        const far = DocumentPosition(7, 0, 0);
        String? nameAt() => h.controller.chapterOf(far)!.tocEntry?.label;
        // Controle: antes, com âncora, não se sabe.
        expect(nameAt(), anchors ? isNull : '7.a');
        expect(h.controller.progressOf(far), isNull);
        h.states.clear();
        final seen = <(String?, bool)>[];
        h.controller.addListener(
          () => seen.add((nameAt(), h.controller.progressOf(far) != null)),
        );
        stats.complete();
        for (var i = 0; i < 200; i++) {
          await h.settle();
        }
        expect(seen.first, ('7.a', true));
        counts.add(seen.length);
      }
      // As âncoras não avisam a mais.
      expect(counts.first, counts.last);
    });

    test('com o progresso já conhecido, avisa do que só o fim da estatística '
        'deu', () async {
      final stats = Completer<void>();
      final book = await tocBook(
        ['<h2 id="a">A</h2>', _twoChapters()],
        toc: _toc(2),
        css: kRigCss,
        limits: const ZipLimits(maxContentDocumentSize: 2000),
      );
      addTearDown(book.close);
      final h = _reader(stats: stats);
      await h.openReady(book);
      await h.drain();
      const lost = DocumentPosition(1, 0, 0);
      expect(h.controller.progressOf(lost), isNotNull);
      expect(h.controller.chapterOf(lost)!.tocEntry, isNull);
      var notices = 0;
      h.controller.addListener(() => notices++);
      stats.complete();
      await h.drain();
      expect(h.controller.chapterOf(lost)!.tocEntry!.label, '1.a');
      expect(notices, 1);
    });
  });

  group('a entrada tocada', () {
    /// `a` e `b` começam na primeira página; `a2` é outra entrada no lugar de
    /// `a`, `sumiu` não existe, e `so` é a entrada do outro arquivo, sem
    /// âncora, com outra no mesmo lugar.
    Future<EpubBook> book() => _book(
      ['<h2 id="a">A</h2>${_p(3)}<h2 id="b">B</h2>${_p(150)}', _p(40)],
      [
        tocItem('A', 'ch0.xhtml#a'),
        tocItem('A2', 'ch0.xhtml#a'),
        tocItem('B', 'ch0.xhtml#b'),
        tocItem('Sumiu', 'ch0.xhtml#sumiu'),
        tocItem('So', 'ch1.xhtml'),
        tocItem('So2', 'ch1.xhtml'),
      ].join(),
    );

    late EpubBook current;
    NavPoint entry(String label) =>
        current.navigation.toc.singleWhere((e) => e.label == label);

    Future<void> tap(ControllerHarness h, String label) =>
        h.run(() => h.controller.goToTocEntry(entry(label)));

    Future<ControllerHarness> opened({
      ReadingMode mode = ReadingMode.singlePage,
      DocumentPosition? at,
    }) async {
      final h = _reader(mode: mode);
      await h.openReady(current = await book(), at: at);
      await h.drain();
      return h;
    }

    void viewSettled(ControllerHarness h) => h.engine.session!.viewSettled();

    test('dá o nome, também com a página já na tela: um aviso, sem '
        'PageChanged', () async {
      final h = await opened();
      expect(_name(h), 'A');
      final changes = h.pageChanges.length;
      h.states.clear();
      await tap(h, 'B');
      expect(_name(h), 'B');
      expect(h.states, hasLength(1));
      expect(h.pageChanges, hasLength(changes));
      await tap(h, 'A');
      expect(_name(h), 'A');
      // Vindo de outra página.
      await h.run(h.controller.next);
      await tap(h, 'B');
      expect(_name(h), 'B');
    });

    test('duas entradas no mesmo lugar, e a de âncora que não existe: a '
        'tocada', () async {
      final h = await opened();
      for (final label in ['A2', 'Sumiu', 'A', 'So2', 'So']) {
        await tap(h, label);
        expect(_name(h), label);
      }
      // Controle: pela regra, as duas últimas dão o mesmo nome.
      await h.run(() => h.controller.goToSpine(0));
      await h.run(() => h.controller.goToSpine(1));
      final rule = _name(h);
      await tap(h, rule == 'So' ? 'So2' : 'So');
      expect(_name(h), isNot(rule));
      // `goToSpine` para o mesmo destino apaga a tocada.
      await h.run(() => h.controller.goToSpine(1));
      expect(_name(h), rule);
    });

    test('letra, margem, modo e giro, ida e volta', () async {
      final h = await opened();
      await tap(h, 'B');
      h.states.clear();
      Future<void> change(void Function() change) async {
        final g = h.currentPage!.generation;
        change();
        await h.until(() => h.currentPage!.generation != g);
        await h.drain();
        expect(h.states.map(_nameIn).toSet(), {'B'});
      }

      const plain = GalleyLayout();
      final c = h.controller;
      await change(
        () => c.preferences = const ReaderPreferences(fontSize: Preference(2)),
      );
      await change(() => c.preferences = ReaderPreferences.none);
      await change(
        () => c.layout = plain.copyWith(margins: const PageInsets.all(60)),
      );
      await change(() => c.layout = plain);
      await change(() => c.layout = plain.copyWith(mode: ReadingMode.scroll));
      await change(() => c.layout = plain.copyWith(mode: ReadingMode.spread));
      await change(() => c.layout = plain);
      await change(() => c.engineAttach(624, 448));
      await change(() => c.engineAttach(448, 624));
    });

    test(
      'da lista de páginas, de um marco ou criada pelo app: navega, e o nome '
      'é o do lugar; aninhada no sumário, a tocada',
      () async {
        final h = _reader();
        // `tocBook` fecha o último `nav`.
        final b = await _book(
          [
            '<h2 id="a">A</h2>${_p(3)}<h2 id="b">B</h2>${_p(150)}',
            _twoChapters(),
          ],
          '${tocItem('A', 'ch0.xhtml#a', tocItem('B', 'ch0.xhtml#b'))}'
          '${tocItem('C', 'ch1.xhtml#a')}${tocItem('D', 'ch1.xhtml#b')}'
          '</ol></nav><nav epub:type="landmarks"><ol>'
          '<li><a epub:type="bodymatter" href="ch1.xhtml#b">Início</a></li>'
          '</ol></nav><nav epub:type="page-list"><ol>'
          '${tocItem('7', 'ch0.xhtml#b')}${tocItem('8', 'ch1.xhtml#b')}',
        );
        await h.openReady(b);
        await h.drain();
        final navigation = b.navigation;
        Future<void> go(NavPoint entry) =>
            h.run(() => h.controller.goToTocEntry(entry));
        final nested = navigation.toc.first.children.single;
        await go(nested);
        expect(_name(h), 'B');
        // O mesmo destino, pela lista de páginas: o nome da regra.
        final target = h.state.resumePosition;
        await go(navigation.pageList.first);
        expect(h.state.resumePosition, target);
        expect(_name(h), 'A');
        for (final entry in [
          navigation.pageList.last,
          navigation.landmarks.single,
          NavPoint(label: 'do app', path: readerChapterPath(1), fragment: 'b'),
        ]) {
          await h.run(() => h.controller.goToSpine(0));
          await go(entry);
          expect(h.state.resumePosition, await _placeOf(h, 1, 'b'));
          expect(_name(h), 'D', reason: entry.label);
        }
        await go(nested);
        expect(_name(h), 'B');
      },
    );

    test('virada desfeita devolve a tocada; assentada, não', () async {
      final h = await opened();
      await tap(h, 'B');
      viewSettled(h);
      final target = h.state.resumePosition;
      await h.run(h.controller.next);
      await h.run(h.controller.previous);
      expect(_name(h), 'B');
      expect(h.state.resumePosition, target);

      await h.run(h.controller.next);
      viewSettled(h);
      await h.run(h.controller.previous);
      expect(_name(h), 'A');
    });

    test('virada desfeita na espera de uma repaginação: também', () async {
      final h = await opened();
      await tap(h, 'B');
      viewSettled(h);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.1),
      );
      await h.until(() => h.engine.session!.hasPendingRequest);
      await h.run(h.controller.next);
      expect(_name(h), isNot('A'));
      final there = h.globalPage;
      await h.run(h.controller.previous);
      expect(h.globalPage, lessThan(there!));
      expect(_name(h), 'B');
    });

    test('next() antes de o salto pousar: o nome da página em que pousa; '
        'enquanto espera, o de antes', () async {
      final h = _reader();
      await h.openReady(
        current = await book(),
        at: const DocumentPosition(1, 0, 0),
      );
      final before = _name(h);
      h.states.clear();
      unawaited(h.controller.goToTocEntry(entry('A2')));
      // Sem fatias, a página do destino não fica pronta.
      await h.settle();
      await h.settle();
      expect(h.engine.session!.hasPendingRequest, isTrue);
      expect(_name(h), before);
      unawaited(h.controller.next());
      await h.drain();
      expect(h.currentPage, PageKey(0, 1, h.currentPage!.generation));
      expect(_name(h), 'B');
      expect(h.states.map(_nameIn), everyElement(anyOf(before, 'B')));
      // E a virada desfeita não traz a tocada.
      await h.run(h.controller.previous);
      expect(_name(h), 'A');
    });

    test('goTo para outro lugar, e de volta à página: a da regra', () async {
      final h = await opened();
      await tap(h, 'B');
      await h.run(() => h.controller.goToSpine(1));
      await h.run(() => h.controller.goToSpine(0));
      expect(_name(h), 'A');
      // O mesmo destino, por `goTo`.
      await tap(h, 'B');
      final b = h.state.resumePosition!;
      await h.run(() => h.controller.goTo(b));
      expect(h.state.resumePosition, b);
      expect(_name(h), 'A');
    });

    test('rolagem: rolar uma linha dá o nome da regra', () async {
      final h = await opened(mode: ReadingMode.scroll);
      await tap(h, 'A2');
      expect(_name(h), 'A2');
      final session = h.engine.session!;
      final strip = h.currentPage!;
      final text = h.state.resumePosition!.node + 2;
      session.focusScroll(
        DocumentPosition(0, text, 60),
        [strip],
        origin: PageChangeOrigin.gesture,
        moved: true,
        scrolled: true,
      );
      // `A` e `A2` têm o mesmo lugar: pela regra, a primeira.
      expect(_name(h), 'A');
    });

    for (final settled in [true, false]) {
      test(
        'rolagem: a âncora passa para o texto da linha (salto '
        '${settled ? 'já' : 'ainda não'} assentado): continua a tocada',
        () async {
          final h = await opened(mode: ReadingMode.scroll);
          await tap(h, 'A2');
          final session = h.engine.session!;
          final target = session.anchor;
          void show(DocumentPosition top, {bool refine = false}) =>
              session.focusScroll(
                top,
                [h.currentPage!],
                origin: PageChangeOrigin.program,
                moved: false,
                refine: refine,
              );
          show(target);
          if (settled) session.viewSettled();
          final text = DocumentPosition(0, target.node + 1, 0);
          show(text, refine: true);
          // Controle: a âncora foi, e pela regra seria a outra.
          expect(session.anchor, text);
          expect(h.controller.chapterOf(text)!.tocEntry!.label, 'A');
          expect(_name(h), 'A2');
        },
      );
    }

    testWidgets('virada por gesto desfeita: a tocada', (tester) async {
      tester.view
        ..physicalSize = const Size(448, 624)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = ControllerHarness()..settler = tester.pump;
      current = (await tester.runAsync(book))!;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: h.controller),
        ),
      );
      Future<void> wait(Future<void> f) async {
        var done = false;
        unawaited(f.whenComplete(() => done = true));
        for (var i = 0; i < 5000 && !done; i++) {
          await tester.pump();
          await h.driver.pump();
        }
        expect(done, isTrue);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          await h.driver.pump();
        }
      }

      await wait(h.controller.open(current));
      await wait(h.controller.goToTocEntry(entry('B')));
      expect(_name(h), 'B');
      final target = h.state.resumePosition;
      final settles = h.settles.length;
      final page = h.currentPage;
      await tester.fling(
        find.byType(GalleyReader),
        const Offset(-200, 0),
        1000,
      );
      expect(h.currentPage, isNot(page));
      await tester.fling(find.byType(GalleyReader), const Offset(200, 0), 1000);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.pump();
      }
      expect(h.currentPage, page);
      expect(h.settles, hasLength(settles));
      expect(h.state.resumePosition, target);
      expect(_name(h), 'B');
      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('sumário fora da ordem do texto, com o arquivo anterior por ler', () {
    // Comportamento aceito: o arquivo sem entrada herda um palpite, a última
    // entrada do anterior que tem alguma, na ordem do sumário.
    Future<ControllerHarness> opened(Completer<void> stats) async {
      final h = _reader(stats: stats, unread: {0, 1, 2, 3});
      await h.openReady(
        await _book([
          _twoChapters(),
          for (var i = 0; i < 7; i++) _p(40),
        ], tocItem('b', 'ch0.xhtml#b') + tocItem('a', 'ch0.xhtml#a')),
        at: const DocumentPosition(7, 0, 0),
      );
      expect(_name(h), 'a');
      return h;
    }

    String? asked(ControllerHarness h) => h.controller
        .chapterOf(const DocumentPosition(7, 0, 0))!
        .tocEntry
        ?.label;

    test('o nome na tela se corrige quando o arquivo é lido', () async {
      final stats = Completer<void>();
      final h = await opened(stats);
      expect(asked(h), 'a');
      stats.complete();
      for (var i = 0; i < 200 && _name(h) != 'b'; i++) {
        await h.settle();
      }
      expect(_name(h), 'b');
      expect(asked(h), 'b');
    });

    test('o worker cai de vez antes: o palpite fica, e no arquivo não lido '
        'não há nome', () async {
      final h = await opened(Completer<void>());
      for (var i = 0; i < 20 && h.state.status is! ReaderFailed; i++) {
        h.inners.single.crashForTest();
        await h.settle();
      }
      expect(h.state.status, isA<ReaderFailed>());
      expect(_name(h), 'a');
      expect(asked(h), 'a');
      final unread = h.controller.chapterOf(const DocumentPosition(0, 0, 0))!;
      expect(unread.tocEntry, isNull);
    });
  });

  test(
    'chapterOf num capítulo com subseções: a entrada do lugar (#196)',
    () async {
      final h = _reader();
      final book = await _book(
        [
          '<p id="intro">${wordsForLines(60)}</p>'
              '<h2 id="a">A</h2><p id="pa">${wordsForLines(60)}</p>'
              '<h2 id="b">B</h2><p id="pb">${wordsForLines(60)}</p>',
        ],
        tocItem(
          'Cap 2',
          'ch0.xhtml',
          tocItem('Seção 2.1', 'ch0.xhtml#a') +
              tocItem('Seção 2.2', 'ch0.xhtml#b'),
        ),
      );
      await h.openReady(book);
      await h.drain();
      Future<String?> nameAt(String id) async =>
          h.controller.chapterOf(await _placeOf(h, 0, id))?.tocEntry?.label;
      expect(
        [await nameAt('intro'), await nameAt('pa'), await nameAt('pb')],
        ['Cap 2', 'Seção 2.1', 'Seção 2.2'],
      );
    },
  );

  test('abrindo num arquivo com âncoras ainda não lido: o estado já tem o '
      'arquivo, sem nome', () async {
    final h = _reader();
    await h.openReady(await _book([_twoChapters()], _toc(1)));
    final before = h.states.where((s) => s.page == null && s.chapter != null);
    expect(before, isNotEmpty);
    expect(_nameIn(before.first), isNull);
    expect(_name(h), '0.a');
  });

  test('o worker cai de vez antes do fim da estatística: fica o nome da tela; '
      'do que não foi lido, nenhum', () async {
    final h = _reader(stats: Completer<void>(), unread: {6, 7, 8});
    await h.openReady(
      await _book([
        for (var i = 0; i < 8; i++) _twoChapters(),
        _p(5),
      ], _toc(7) + tocItem('7', 'ch7.xhtml') + tocItem('8', 'ch8.xhtml')),
    );
    for (var i = 0; i < 9 && _name(h) != '0.b'; i++) {
      await h.until(
        () => !h.state.isLastPage && !h.engine.session!.hasPendingRequest,
      );
      unawaited(h.controller.next());
      await h.until(() => !h.engine.session!.hasPendingRequest);
    }
    expect(_name(h), '0.b');
    final shown = h.state.chapter;
    final inner = h.inners.single;
    for (var i = 0; i < 20 && h.state.status is! ReaderFailed; i++) {
      inner.crashForTest();
      await h.settle();
      await h.driver.pump();
    }
    expect(
      (h.state.status as ReaderFailed).error,
      isA<WorkerFailedException>(),
    );
    expect(h.state.chapter, shown);
    // O que já foi lido continua certo.
    String? at(int spine, int node) => h.controller
        .chapterOf(DocumentPosition(spine, node, 0))!
        .tocEntry
        ?.label;
    expect(at(0, 0), '0.a');
    expect(at(0, end), '0.b');
    // Por ler: com âncora, nenhum nome; sem, o do arquivo.
    expect(at(6, 0), isNull);
    expect(at(6, end), isNull);
    expect(at(7, 0), '7');
    expect(
      h.controller.chapterOf(const DocumentPosition(6, 0, 0))!.spineIndex,
      6,
    );
  });
}
