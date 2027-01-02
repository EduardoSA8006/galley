// As páginas que faltam até a próxima entrada do sumário
// (`ReaderState.pagesLeftInChapter`).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

/// Sonda que nunca responde, nem pede à fonte, os capítulos de [unread], e dá
/// os de [broken] por indisponíveis.
class _Unread extends ProbeChapterSource {
  _Unread(super.inner, this.unread, this.broken);

  final Set<int> unread;
  final Set<int> broken;

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) => unread.contains(spine)
      ? Completer<ChapterInput>().future
      : broken.contains(spine)
      ? Future.error(const ResourceNotFoundException('teste'))
      : super.chapter(spine, priority: priority);
}

ControllerHarness _reader({
  ReadingMode mode = ReadingMode.singlePage,
  Completer<void>? stats,
  Set<int> unread = const {},
  Set<int> broken = const {},
  double? microsPerChar,
}) {
  final h = ControllerHarness(
    layout: GalleyLayout(mode: mode),
    wrap: (inner) => _Unread(inner, unread, broken)..holdStats = stats,
    wrapMeasurer: microsPerChar == null
        ? null
        : (m) => FakeTextMeasurer(
            clock: (m as FakeTextMeasurer).clock,
            microsPerChar: microsPerChar,
          ),
  );
  addTearDown(h.close);
  return h;
}

Future<EpubBook> _book(List<String> bodies, String toc) async {
  final book = await tocBook(
    bodies,
    toc: toc,
    css: '$kRigCss h2{margin:0} table{border-collapse:collapse} td{padding:0}',
  );
  addTearDown(book.close);
  return book;
}

/// Um livro com os atributos do spine em [spineAttrs] e os arquivos de
/// [nonLinear] com `linear="no"`.
Future<EpubBook> _spineBook(
  List<String> bodies,
  String toc, {
  String spineAttrs = '',
  Set<int> nonLinear = const {},
}) async {
  final book = await EpubBook.fromBytes(
    buildEpub({
      readerStylePath: kRigCss,
      for (final (i, body) in bodies.indexed)
        readerChapterPath(i): readerChapter(body),
      'OEBPS/nav.xhtml': readerChapter(
        '<nav epub:type="toc"><ol>$toc</ol></nav>',
      ),
      'OEBPS/content.opf': opf3(
        manifest: [
          '<item id="css" href="style.css" media-type="text/css"/>',
          '<item id="nav" href="nav.xhtml" properties="nav" '
              'media-type="application/xhtml+xml"/>',
          for (var i = 0; i < bodies.length; i++)
            '<item id="c$i" href="ch$i.xhtml" '
                'media-type="application/xhtml+xml"/>',
        ].join(),
        spine: [
          for (var i = 0; i < bodies.length; i++)
            '<itemref idref="c$i"${nonLinear.contains(i) ? ' linear="no"' : ''}'
                '/>',
        ].join(),
        spineAttrs: spineAttrs,
      ),
    }),
  );
  addTearDown(book.close);
  return book;
}

/// Cabem 30 linhas numa página.
String _p(int lines) => '<p>${wordsForLines(lines)}</p>';
String _h(String id) => '<h2 id="$id">$id</h2>';

/// Entradas `arquivo#âncora`, ou só `arquivo` (o começo dele).
String _toc(List<String> places) => [
  for (final p in places)
    tocItem(p, switch (p.split('#')) {
      [final file, final id] => 'ch$file.xhtml#$id',
      [final file] => 'ch$file.xhtml',
      _ => throw ArgumentError(p),
    }),
].join();

BookPaginator _paginator(ControllerHarness h) =>
    readerPaginatorOf(h.controller)!;

int? _left(ControllerHarness h) => h.state.pagesLeftInChapter;
String? _name(ControllerHarness h) => h.state.chapter?.tocEntry?.label;

double _width(ReadingMode mode) => mode == ReadingMode.spread ? 896 : 448;

/// Abre [book] e monta tudo.
Future<void> _open(
  ControllerHarness h,
  EpubBook book, {
  DocumentPosition? at,
}) async {
  await h.openReady(book, at: at, width: _width(h.controller.layout.mode));
  await h.drain();
}

/// Abre [book] com um capítulo retido e espera [test]: a fatia que pede o
/// retido nunca acaba, e por isso não se espera por ela.
Future<void> _openHeld(
  ControllerHarness h,
  EpubBook book,
  bool Function() test,
) async {
  h.controller.engineAttach(448, 624);
  unawaited(h.controller.open(book));
  var busy = false;
  for (var i = 0; i < 2000; i++) {
    if (h.state.status is ReaderReady && test()) return;
    await h.settle();
    if (busy) continue;
    busy = true;
    unawaited(h.driver.pump().whenComplete(() => busy = false));
  }
  fail('condição não alcançada: ${h.state}');
}

/// Cada vista, do começo ao fim: primeira e última página global, o número e o
/// nome.
Future<List<({int first, int last, int? left, String? name})>> _walk(
  ControllerHarness h,
) async {
  await h.run(() => h.controller.goToSpine(0));
  final out = <({int first, int last, int? left, String? name})>[];
  for (var i = 0; i < 400; i++) {
    final first = h.globalPage!;
    final key = h.currentPage!;
    final open =
        h.controller.layout.mode == ReadingMode.spread &&
        key.local + 1 < _paginator(h).index.pageCountOf(key.spine);
    out.add((
      first: first,
      last: open ? first + 1 : first,
      left: _left(h),
      name: _name(h),
    ));
    if (h.state.isLastPage) return out;
    await h.run(h.controller.next);
  }
  fail('o livro não acaba');
}

Future<DocumentPosition> _placeOf(
  ControllerHarness h,
  int spine,
  String id,
) async => DocumentPosition(spine, (await h.source.nodeOfId(spine, id))!, 0);

/// A página global em que se vê o título [id] do arquivo [spine]: percorre
/// todas as do arquivo, sem passar pelo índice de posições.
Future<int> _seenOn(ControllerHarness h, int spine, String id) async {
  final title = await _placeOf(h, spine, id);
  final paginator = _paginator(h);
  final first = paginator.index.firstPageOfChapter(spine);
  final count = paginator.index.pageCountOf(spine);
  for (var n = first; n < first + count; n++) {
    var page = paginator.pageIfReady(n);
    while (page == null) {
      page = await paginator.preparePage(n);
    }
    if (page.positions.any((p) => p.node == title.node + 1)) return n;
  }
  fail('título $spine#$id não aparece');
}

void main() {
  group('em páginas', () {
    test('três capítulos num arquivo: até a página antes do próximo; na '
        'última antes dele, 0; o último conta até o fim do livro', () async {
      final h = _reader();
      await _open(
        h,
        await _book([
          '${_h('a')}${_p(80)}${_h('b')}${_p(50)}${_h('c')}${_p(70)}',
          _p(40),
        ], _toc(['0#a', '0#b', '0#c'])),
      );
      // `a` na página 0, `b` no meio da 2, `c` no meio da 4; o arquivo 0
      // tem 7 páginas e o 1, sem entrada, 2.
      expect(_paginator(h).index.pageCountOf(0), 7);
      expect(_paginator(h).index.pageCountOf(1), 2);
      final walk = await _walk(h);
      expect([for (final v in walk) v.left], [1, 0, 1, 0, 4, 3, 2, 1, 0]);
      expect(
        [for (final v in walk) v.name],
        ['0#a', '0#a', '0#b', '0#b', '0#c', '0#c', '0#c', '0#c', '0#c'],
      );
    });

    test('capítulo em três arquivos: atravessa os três; antes da primeira '
        'entrada, até ela', () async {
      final h = _reader();
      await _open(
        h,
        await _book([_p(40), _p(40), _p(70), _p(20), _p(40)], _toc(['1', '4'])),
      );
      final walk = await _walk(h);
      expect([for (final v in walk) v.left], [1, 0, 5, 4, 3, 2, 1, 0, 1, 0]);
      expect(walk.first.name, isNull);
    });

    test('próxima num arquivo sem página: até o fim do anterior; e texto '
        'antes da próxima, noutro arquivo', () async {
      final h = _reader();
      await _open(
        h,
        await _book([
          _p(40),
          '',
          _p(40),
          '${_p(40)}${_h('z')}${_p(5)}',
        ], _toc(['0', '1', '3#z'])),
      );
      final walk = await _walk(h);
      // `3#z` está na segunda página do arquivo 3.
      expect([for (final v in walk) v.left], [1, 0, 2, 1, 0, 0]);
      expect([for (final v in walk) v.name], ['0', '0', '1', '1', '1', '3#z']);
    });

    test('livro sem sumário: até o fim do arquivo', () async {
      final h = _reader();
      await _open(h, await _book([_p(70), _p(40)], ''));
      expect([for (final v in await _walk(h)) v.left], [2, 1, 0, 1, 0]);
    });

    test('sumário aninhado e fora da ordem: a próxima do texto, de qualquer '
        'nível', () async {
      final h = _reader();
      await _open(
        h,
        await _book(
          ['${_h('a')}${_p(60)}${_h('b')}${_p(60)}${_h('c')}${_p(5)}'],
          tocItem('C', 'ch0.xhtml#c') +
              tocItem('A', 'ch0.xhtml#a', tocItem('B', 'ch0.xhtml#b')),
        ),
      );
      final walk = await _walk(h);
      expect([for (final v in walk) v.left], [1, 0, 1, 0, 0]);
      expect([for (final v in walk) v.name], ['A', 'A', 'B', 'B', 'C']);
    });

    test('a entrada tocada muda o nome, não a contagem', () async {
      final h = _reader();
      final book = await _book([
        '${_h('a')}${_p(3)}${_h('b')}${_p(70)}${_h('c')}${_p(5)}',
      ], _toc(['0#a', '0#b', '0#c']));
      await _open(h, book);
      expect((_name(h), _left(h)), ('0#a', 1));
      await h.run(() => h.controller.goToTocEntry(book.navigation.toc[1]));
      expect((_name(h), _left(h)), ('0#b', 1));
    });

    test('duas células altas: a próxima é a da menor página', () async {
      final h = _reader();
      String cell(List<(String, int)> parts) =>
          '<td>${[for (final (id, n) in parts) '${_h(id)}${_p(n)}'].join()}'
          '</td>';
      await _open(
        h,
        await _book([
          '<table><tr>${cell([('a', 30), ('b', 5)])}'
              '${cell([('c', 50), ('d', 5)])}</tr></table>',
        ], _toc(['0#a', '0#b', '0#c', '0#d'])),
      );
      final pages = [
        for (final id in ['a', 'b', 'c', 'd']) await _seenOn(h, 0, id),
      ];
      // Controle: a página desce da primeira célula para a segunda.
      expect(pages[2], lessThan(pages[1]));
      for (final v in await _walk(h)) {
        final later = pages.where((p) => p > v.last);
        final end = later.isEmpty
            ? _paginator(h).index.length
            : later.reduce(math.min);
        expect(v.left, end - v.last - 1, reason: '$v em $pages');
      }
    });
  });

  for (final count in [64, 65]) {
    test('$count entradas num arquivo com células lado a lado: o número '
        'certo em cada página', () async {
      for (var seed = 0; seed < 3; seed++) {
        final random = math.Random(seed);
        final ids = <String>[];
        String title() {
          ids.add('t${ids.length}');
          return _h(ids.last);
        }

        final body = StringBuffer();
        while (ids.length < count) {
          body.write(
            ids.length + 4 <= count && random.nextInt(4) == 0
                ? '<table><tr><td>${title()}${_p(40)}${title()}${_p(20)}</td>'
                      '<td>${_p(3)}${title()}${_p(30)}${title()}${_p(5)}</td>'
                      '</tr></table>'
                : '${title()}${_p(random.nextInt(50))}',
          );
        }
        final h = _reader();
        await _open(
          h,
          await _book(['$body'], _toc([for (final id in ids) '0#$id'])),
        );
        final starts = [for (final id in ids) await _seenOn(h, 0, id)];
        // Controle: as páginas descem em algum ponto.
        expect(starts, isNot([...starts]..sort()));
        final total = _paginator(h).index.length;
        for (final v in await _walk(h)) {
          final later = starts.where((p) => p > v.last);
          final end = later.isEmpty ? total : later.reduce(math.min);
          expect(v.left, end - v.last - 1, reason: 'semente $seed: $v');
        }
        await h.close();
      }
    });
  }

  test('arquivos linear="no", no meio e no fim, contam', () async {
    final h = _reader();
    await _open(
      h,
      await _spineBook(
        [_p(40), _p(40), _p(40), _p(10)],
        _toc(['0', '2']),
        nonLinear: {1, 3},
      ),
    );
    final walk = await _walk(h);
    expect([for (final v in walk) v.left], [3, 2, 1, 0, 2, 1, 0]);
  });

  test('livro da direita para a esquerda, lado a lado: o mesmo', () async {
    final h = _reader(mode: ReadingMode.spread);
    final book = await _spineBook(
      ['${_h('a')}${_p(100)}${_h('b')}${_p(20)}'],
      _toc(['0#a', '0#b']),
      spineAttrs: 'page-progression-direction="rtl"',
    );
    await _open(h, book);
    final walk = await _walk(h);
    final b = await _seenOn(h, 0, 'b');
    final total = _paginator(h).index.length;
    expect(walk.length, greaterThan(1));
    for (final v in walk) {
      expect(v.left, (b > v.last ? b : total) - v.last - 1, reason: '$v');
    }
  });

  test('âncora inexistente: com outra válida no arquivo, não conta; sozinha, é '
      'o começo dele', () async {
    final h = _reader();
    await _open(
      h,
      await _book([
        _p(40),
        '${_p(40)}${_h('b')}${_p(5)}',
        _p(40),
      ], _toc(['0', '1#nada', '1#b', '2#nada'])),
    );
    // `b` na segunda página do arquivo 1.
    final walk = await _walk(h);
    expect([for (final v in walk) v.left], [2, 1, 0, 0, 1, 0]);
  });

  test('entradas em imagens, sem texto', () async {
    const image =
        '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="500">'
        '<rect width="300" height="500"/></svg>';
    final h = _reader();
    await _open(
      h,
      await _book([
        [
          for (var i = 0; i < 4; i++) '<div id="i$i">$image</div>',
          _p(40),
        ].join(),
      ], _toc(['0#i0', '0#i2', '0#i3'])),
    );
    final walk = await _walk(h);
    // Uma imagem por página.
    expect([for (final v in walk) v.left], [1, 0, 0, 2, 1, 0]);
    expect(walk[1].name, '0#i0');
    expect(walk[2].name, '0#i2');
  });

  test('lado a lado: por página; 1 quando a próxima começa na da direita da '
      'vista seguinte', () async {
    final h = _reader(mode: ReadingMode.spread);
    await _open(
      h,
      await _book([
        '${_h('a')}${_p(100)}${_h('b')}${_p(20)}',
      ], _toc(['0#a', '0#b'])),
    );
    final walk = await _walk(h);
    expect([for (final v in walk) (v.first, v.last)], [(0, 1), (2, 3), (4, 4)]);
    expect([for (final v in walk) v.left], [1, 1, 0]);
    expect([for (final v in walk) v.name], ['0#a', '0#b', '0#b']);
  });

  for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
    test('${mode.name}, livros sorteados: 0 se, e só se, uma entrada começa na '
        'página seguinte ou o livro acaba', () async {
      var checked = 0;
      var zeros = 0;
      for (var seed = 0; seed < 8; seed++) {
        final random = math.Random(seed);
        final bodies = <String>[];
        final ids = <(int, String)>[];
        for (var file = 0; file < 12; file++) {
          final body = StringBuffer();
          final titles = random.nextInt(6);
          if (random.nextBool()) body.write(_p(1 + random.nextInt(50)));
          var t = 0;
          String title() {
            final id = 't${t++}';
            ids.add((file, id));
            return _h(id);
          }

          while (t < titles) {
            switch (random.nextInt(4)) {
              case 0 when t + 1 < titles:
                body.write(
                  '<table><tr>'
                  '<td>${title()}${_p(random.nextInt(40))}</td>'
                  '<td>${_p(random.nextInt(40))}${title()}'
                  '${_p(random.nextInt(30))}</td></tr></table>',
                );
              case 1:
                body.write(
                  '<div style="float:left;width:50%">${title()}'
                  '${_p(random.nextInt(25))}</div>${_p(random.nextInt(40))}',
                );
              case _:
                body.write('${title()}${_p(random.nextInt(60))}');
            }
          }
          body.write(_p(1 + random.nextInt(20)));
          bodies.add('$body');
        }
        final toc = [for (final (file, id) in ids) '$file#$id']
          ..shuffle(random);
        final h = _reader(mode: mode);
        await _open(h, await _book(bodies, _toc(toc)));
        final starts = [
          for (final (file, id) in ids) await _seenOn(h, file, id),
        ];
        final total = _paginator(h).index.length;
        for (final v in await _walk(h)) {
          final later = starts.where((p) => p > v.last);
          final end = later.isEmpty ? total : later.reduce(math.min);
          expect(v.left, end - v.last - 1, reason: 'semente $seed: $v');
          checked++;
          if (v.left == 0) zeros++;
        }
        await h.close();
      }
      // Controle: há dos dois.
      expect(zeros, inExclusiveRange(20, checked - 20));
    });
  }

  group('enquanto não se sabe: null', () {
    test('a próxima, com âncora, num arquivo por ler: a contagem conhecida '
        'passa a null; depois da estatística, o número', () async {
      final stats = Completer<void>();
      final h = _reader(stats: stats, unread: {1});
      await _openHeld(
        h,
        await _book([
          '${_h('a')}${_p(40)}${_h('b')}${_p(40)}',
          '${_h('c')}${_p(20)}',
        ], _toc(['0#a', '0#b', '1#c'])),
        () => _paginator(h).index.isComplete(0),
      );
      // Vira, para o estado sair de novo: a fatia presa não publica.
      Future<void> turn(Future<void> Function() action, int page) async {
        unawaited(action());
        for (var i = 0; i < 50; i++) {
          await h.settle();
        }
        expect(h.currentPage!.local, page);
      }

      await turn(h.controller.next, 1);
      expect((_name(h), _left(h)), ('0#b', null));
      await turn(h.controller.previous, 0);
      expect((_name(h), _left(h)), ('0#a', 0));
      await turn(h.controller.next, 1);
      expect((_name(h), _left(h)), ('0#b', null));
      stats.complete();
      for (var i = 0; i < 200 && _left(h) == null; i++) {
        await h.settle();
      }
      // `c` abre o arquivo 1: ele não precisa estar paginado.
      expect(_paginator(h).index.isComplete(1), isFalse);
      expect(_left(h), 1);
    });

    test('capítulo indisponível no caminho, com entrada por achar: null até o '
        'fim da estatística', () async {
      final stats = Completer<void>();
      final h = _reader(stats: stats, broken: {1});
      await h.openReady(
        await _book([
          _p(40),
          '${_h('a')}${_p(20)}',
          _p(40),
        ], _toc(['0', '1#a'])),
      );
      await h.until(() => _paginator(h).index.isComplete(2));
      expect(_paginator(h).index.isComplete(1), isTrue);
      expect(_left(h), isNull);
      stats.complete();
      await h.drain();
      expect(_left(h), 1);
    });

    test('texto antes da próxima, ou um arquivo no meio, por paginar; a '
        'próxima no começo de um por paginar, o número', () async {
      for (final (toc, expected) in [
        (['0', '1#z'], null),
        (['0', '2'], null),
        (['0'], null),
        (['0', '1'], 2),
      ]) {
        final stats = Completer<void>();
        final h = _reader(stats: stats, unread: {1});
        await _openHeld(
          h,
          await _book([_p(70), '${_p(40)}${_h('z')}', _p(10)], _toc(toc)),
          () => _paginator(h).index.isComplete(0),
        );
        // A fatia presa não publica; o fim da estatística, sim.
        stats.complete();
        for (var i = 0; i < 200; i++) {
          await h.settle();
        }
        expect(_left(h), expected, reason: '$toc');
      }
    });

    test('o arquivo na tela ainda em paginação, com a próxima já posta: nunca '
        'um número que depois muda', () async {
      final h = _reader(microsPerChar: 20);
      await h.openReady(
        await _book([
          '${_h('a')}${_p(40)}${_h('b')}'
              '${[for (var i = 0; i < 40; i++) _p(10)].join()}',
        ], _toc(['0#a', '0#b'])),
      );
      final index = _paginator(h).index;
      await h.until(() => index.pageCountOf(0) > 3);
      expect(index.isComplete(0), isFalse);
      expect(_left(h), isNull);
      await h.drain();
      expect(_left(h), 0);
      final seen = {
        for (final s in h.states)
          if (s.page != null) s.pagesLeftInChapter,
      };
      expect(seen, {null, 0});
    });

    test('o worker cai de vez: o número conhecido fica, e o que depende do '
        'que não foi lido é null', () async {
      for (final (next, expected) in [('1#a', null), ('1', 2)]) {
        final h = _reader(stats: Completer<void>(), unread: {1});
        await _openHeld(
          h,
          await _book([_p(70), '${_h('a')}${_p(20)}'], _toc(['0', next])),
          () => _paginator(h).index.isComplete(0),
        );
        for (var i = 0; i < 20 && h.state.status is! ReaderFailed; i++) {
          h.inners.single.crashForTest();
          await h.settle();
        }
        expect(h.state.status, isA<ReaderFailed>());
        expect(_left(h), expected, reason: next);
      }
    });
  });

  group('rolagem', () {
    /// Põe o topo em [top], com as faixas globais [strips] na tela.
    void show(ControllerHarness h, DocumentPosition top, List<int> strips) {
      final index = _paginator(h).index;
      h.engine.session!.focusScroll(
        top,
        [
          for (final n in strips)
            PageKey(
              index.spineOf(n),
              n - index.firstPageOfChapter(index.spineOf(n)),
              h.currentPage!.generation,
            ),
        ],
        origin: PageChangeOrigin.gesture,
        moved: true,
        scrolled: true,
      );
    }

    test(
      'a partir da última faixa na tela; 0 com o próximo título já nela',
      () async {
        final h = _reader(mode: ReadingMode.scroll);
        await _open(
          h,
          await _book([
            '${_h('a')}${_p(70)}${_h('b')}${_p(100)}',
            _p(70),
            _p(40),
          ], _toc(['0#a', '0#b', '2'])),
        );
        final paginator = _paginator(h);
        final b = await _placeOf(h, 0, 'b');
        final strip = paginator.pageOf(b)!;
        final text = DocumentPosition(0, b.node + 2, 0);
        expect(strip, greaterThan(1));
        show(h, paginator.positionOf(0), [0]);
        expect((_name(h), _left(h)), ('0#a', strip - 1));
        // O título na tela, abaixo do topo.
        final above = paginator.positionOf(strip);
        expect(above < b, isTrue);
        show(h, above, [strip]);
        expect((_name(h), _left(h)), ('0#a', 0));
        show(h, above, [strip, strip + 1]);
        expect((_name(h), _left(h)), ('0#a', 0));
        // Passou dele: até o arquivo 2, a partir da última faixa.
        final second = paginator.index.firstPageOfChapter(1);
        final third = paginator.index.firstPageOfChapter(2);
        show(h, text, [strip]);
        expect((_name(h), _left(h)), ('0#b', third - strip - 1));
        // O fim do arquivo 0 e o começo do 1.
        show(h, text, [second - 1, second]);
        expect((_name(h), _left(h)), ('0#b', third - second - 1));
        // O fim do 1 e o começo do 2: a próxima já está na tela.
        show(h, paginator.positionOf(third - 1), [third - 1, third]);
        expect((_name(h), _left(h)), ('0#b', 0));
        // A última entrada, até o fim do livro.
        show(h, paginator.positionOf(third), [third]);
        expect((_name(h), _left(h)), ('2', paginator.index.length - third - 1));
      },
    );

    test('o próximo título e o arquivo seguinte na tela: 0', () async {
      final h = _reader(mode: ReadingMode.scroll);
      await _open(
        h,
        await _book([
          '${_h('a')}${_p(100)}${_h('b')}${_p(2)}',
          _p(70),
        ], _toc(['0#a', '0#b'])),
      );
      final next = _paginator(h).index.firstPageOfChapter(1);
      expect(await _seenOn(h, 0, 'b'), next - 1);
      show(h, _paginator(h).positionOf(next - 1), [next - 1, next]);
      expect((_name(h), _left(h)), ('0#a', 0));
    });

    test(
      'livro sem sumário: o fim do arquivo do topo já na tela dá 0',
      () async {
        final h = _reader(mode: ReadingMode.scroll);
        await _open(h, await _book([_p(100), _p(70)], ''));
        final paginator = _paginator(h);
        final second = paginator.index.firstPageOfChapter(1);
        bool atEnd() => h.engine.session!.atFileEnd;
        show(h, paginator.positionOf(0), [0]);
        expect((_left(h), atEnd()), (second - 1, false));
        show(h, paginator.positionOf(second - 1), [second - 1, second]);
        expect((_left(h), atEnd()), (0, true));
        show(h, paginator.positionOf(second), [second]);
        expect(
          (_left(h), atEnd()),
          (paginator.index.length - second - 1, false),
        );
      },
    );

    test('troca de letra: o de antes; null se o leitor rola até outro capítulo '
        'na espera', () async {
      for (final cross in [false, true]) {
        final h = _reader(mode: ReadingMode.scroll);
        await _open(
          h,
          await _book([
            '${_h('a')}${_p(70)}${_h('b')}${_p(100)}',
          ], _toc(['0#a', '0#b'])),
        );
        final before = _left(h);
        expect(before, isNotNull);
        final b = await _placeOf(h, 0, 'b');
        final old = h.currentPage!;
        final strip = PageKey(0, _paginator(h).pageOf(b)!, old.generation);
        final a = await _placeOf(h, 0, 'a');
        h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(2),
        );
        await h.until(() => h.engine.session!.hasPendingRequest);
        expect(_left(h), before);
        h.engine.session!.followScroll(
          DocumentPosition(0, (cross ? b : a).node + 2, 20),
          cross ? strip : old,
          PageChangeOrigin.gesture,
        );
        expect(h.currentPage!.generation, old.generation);
        expect(_name(h), cross ? '0#b' : '0#a');
        expect(_left(h), cross ? isNull : before);
        await h.drain();
        expect(h.currentPage!.generation, isNot(old.generation));
        expect(_left(h), isNotNull);
      }
    });
  });

  for (final (what, change) in <(String, void Function(ControllerHarness))>[
    ('o tamanho da tela', (h) => h.controller.engineAttach(360, 500)),
    (
      'o modo, para lado a lado',
      (h) => h.controller
        ..engineAttach(896, 624)
        ..layout = const GalleyLayout(mode: ReadingMode.spread),
    ),
    (
      'o modo, para rolagem',
      (h) => h.controller.layout = const GalleyLayout(mode: ReadingMode.scroll),
    ),
  ]) {
    test('troca $what durante a contagem: na página nova, null ou o número '
        'final', () async {
      final h = _reader(microsPerChar: 20);
      await h.openReady(
        await _book([
          '${_h('a')}${_p(40)}${_h('b')}'
              '${[for (var i = 0; i < 40; i++) _p(10)].join()}',
          _p(70),
        ], _toc(['0#a', '0#b'])),
        at: const DocumentPosition(0, 8, 0),
      );
      final first = h.currentPage!.generation;
      final seen = <(Object?, int?)>[];
      h.controller.addListener(() => seen.add((h.currentPage, _left(h))));
      // A primeira contagem não acabou.
      expect(_paginator(h).complete, isFalse);
      change(h);
      await h.until(() => h.currentPage!.generation != first);
      expect(_left(h), isNull);
      await h.drain();
      final page = h.currentPage;
      final last = _left(h);
      expect(last, isNotNull);
      expect(
        {
          for (final (key, left) in seen)
            if (key == page && left != null) left,
        },
        {last},
      );
    });
  }

  for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
    test(
      '${mode.name}, troca de letra: o de antes até a página nova',
      () async {
        final h = _reader(mode: mode);
        await _open(
          h,
          await _book([
            '${_h('a')}${_p(130)}${_h('b')}${_p(40)}',
          ], _toc(['0#a', '0#b'])),
        );
        final before = _left(h)!;
        final old = h.currentPage!.generation;
        h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(2),
        );
        final waiting = <int?>{};
        await h.until(() {
          if (h.currentPage!.generation != old) return true;
          waiting.add(_left(h));
          return false;
        });
        expect(waiting, {before});
        await h.drain();
        final b = await _seenOn(h, 0, 'b');
        final last = mode == ReadingMode.spread ? 1 : 0;
        expect(_left(h), b - last - 1);
        expect(_left(h), greaterThan(before));
      },
    );
  }
}
