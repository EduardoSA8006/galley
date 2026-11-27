// Modelo de posição por faixas (Task 12, fix round 4, Ruling T12 modelo de
// posição): pageOf(pos) = a página que mostra pos; ida e volta posição ↔
// página em toda página que mostra algo; toda posição mostrada mapeia para
// uma página que a mostra; e, na repaginação entre dois tamanhos (nos dois
// sentidos), positionOf(i) num tamanho cai, no outro, numa página que mostra
// essa posição.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/style_fixture.dart' show checkedMatch, checkedStyle;

const LayoutConfig _small = LayoutConfig(
  viewportWidth: 260,
  viewportHeight: 320,
);
const LayoutConfig _medium = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

String _words(int n) => List.filled(n, 'aaaa').join(' ');

/// As sondas do revisor (rodadas 1 e 2), reconstruídas.
final Map<String, String> _probes = {
  'float-beside-big':
      '<div style="float:left;width:150px">${_words(600)}</div>'
      '<p>${wordsForLines(300)}</p>',
  'float-right-paras':
      '<div style="float:right;width:120px">${_words(400)}</div>'
      '${List.generate(30, (i) => '<p>parágrafo $i ${_words(70)}</p>').join()}',
  'cell-2tall':
      '<p>${wordsForLines(5)}</p><table><tr>'
      '<td>${List.generate(80, (i) => 'linha $i').join('<br/>')}</td>'
      '<td>${List.generate(60, (i) => 'outra $i').join('<br/>')}</td>'
      '</tr></table><p>${wordsForLines(20)}</p>',
  'cell-tall-short':
      '<p>${wordsForLines(10)}</p><table><tr>'
      '<td>${List.generate(80, (i) => 'linha $i').join('<br/>')}</td>'
      '<td>curto</td></tr></table><p>${wordsForLines(40)}</p>',
  'float-alone':
      '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
      '${_words(400)}</div><p>${wordsForLines(5)}</p>',
  'float-deferred':
      '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
      '${_words(240)}</div><p>${wordsForLines(200)}</p>',
  'table-400':
      '<p>antes</p><table>'
      '${List.generate(400, (i) => '<tr><td>linha $i</td><td>${_words(10)}</td></tr>').join()}'
      '</table><p>depois</p>',
  // Rodada 4 (modelo de posição por faixas).
  'combo':
      '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
      '${_words(400)}</div><p>${wordsForLines(5)}</p>'
      '<p>${wordsForLines(10)}</p><table><tr>'
      '<td>${List.generate(80, (i) => 'linha $i').join('<br/>')}</td>'
      '<td>curto</td></tr></table><p>${wordsForLines(40)}</p>',
  'float-mid-paras':
      '${List.generate(10, (i) => '<p>a$i ${_words(60)}</p>').join()}'
      '<div style="float:right;width:140px">${_words(500)}</div>'
      '${List.generate(20, (i) => '<p>b$i ${_words(60)}</p>').join()}',
  'float-alone-long-after':
      '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
      '${_words(400)}</div><p>${wordsForLines(60)}</p>',
  'cell-short-tall':
      '<p>${wordsForLines(10)}</p><table><tr><td>curto</td>'
      '<td>${List.generate(80, (i) => 'linha $i').join('<br/>')}</td>'
      '</tr></table><p>${wordsForLines(40)}</p>',
  'cell-3col':
      '<table><tr>'
      '<td>${List.generate(90, (i) => 'x$i').join('<br/>')}</td>'
      '<td>${List.generate(40, (i) => 'y$i').join('<br/>')}</td>'
      '<td>${List.generate(120, (i) => 'z$i').join('<br/>')}</td>'
      '</tr></table><p>${wordsForLines(20)}</p>',
};

final class _Paged {
  _Paged(this.p, this.pages);
  final BookPaginator p;
  final List<PageContent> pages;
}

Future<_Paged> _paginate(List<ChapterInput> book, LayoutConfig config) async {
  final p = BookPaginator(
    chapterCount: book.length,
    provider: (s) async => book[s],
    measurer: FakeTextMeasurer(),
    config: config,
    resources: (_) async => null,
    imageSizes: resolveImageSizes,
    hyphenators: HyphenationCatalog.forLanguage,
    bookLanguage: 'en',
  );
  for (var i = 0; i < 1000000; i++) {
    if (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ) ==
        LayoutStep.complete) {
      break;
    }
  }
  expect(p.complete, isTrue);
  return _Paged(p, [for (var i = 0; i < p.index.length; i++) await p.page(i)]);
}

bool _shown(PositionSpan s, PageContent page) =>
    s.rect.bottom > page.clip.top + 0.01 &&
    s.rect.top < page.clip.bottom - 0.01;

/// A página mostra algo (algum trecho de posição dentro do recorte).
bool _showsAny(PageContent page) => page.positions.any((s) => _shown(s, page));

/// A página [page] (do capítulo [spine]) mostra a posição [pos]: um trecho
/// dentro do recorte cobre o deslocamento (trecho sem extensão: o próprio
/// ponto).
bool _showsPos(PageContent page, int spine, DocumentPosition pos) {
  if (pos.spineIndex != spine) return false;
  for (final s in page.positions) {
    if (!_shown(s, page) || s.node != pos.node) continue;
    if (s.start == s.end
        ? pos.offset == s.start
        : pos.offset >= s.start && pos.offset < s.end) {
      return true;
    }
  }
  return false;
}

/// Ida e volta em toda página que mostra algo.
void _expectRoundTrip(_Paged r, String name) {
  for (var i = 0; i < r.pages.length; i++) {
    if (!_showsAny(r.pages[i])) continue;
    expect(r.p.pageOf(r.p.positionOf(i)), i, reason: '$name: página $i');
    expect(
      _showsPos(r.pages[i], r.p.index.spineOf(i), r.p.positionOf(i)),
      isTrue,
      reason: '$name: página $i não mostra ${r.p.positionOf(i)}',
    );
  }
}

/// Exaustivo: todo deslocamento de todo trecho mostrado tem pageOf numa
/// página que o mostra.
void _expectShownMapsToShowing(_Paged r, String name) {
  final bad = <String>[];
  for (var i = 0; i < r.pages.length; i++) {
    final page = r.pages[i];
    final spine = r.p.index.spineOf(i);
    for (final s in page.positions) {
      if (!_shown(s, page)) continue;
      final end = s.end > s.start ? s.end : s.start + 1;
      for (var o = s.start; o < end; o++) {
        final pos = DocumentPosition(spine, s.node, o);
        final j = r.p.pageOf(pos);
        if (j == null || !_showsPos(r.pages[j], r.p.index.spineOf(j), pos)) {
          if (bad.length < 5) bad.add('$pos (mostrada em $i) → $j');
          if (bad.length >= 5) break;
        }
      }
    }
  }
  expect(bad, isEmpty, reason: '$name: ${bad.join('; ')}');
}

/// Repaginação: a posição de cada página (que mostra algo) de [from] cai,
/// em [to], numa página que mostra essa posição.
void _expectKeeps(_Paged from, _Paged to, String name) {
  final bad = <String>[];
  for (var i = 0; i < from.pages.length; i++) {
    if (!_showsAny(from.pages[i])) continue;
    final pos = from.p.positionOf(i);
    final j = to.p.pageOf(pos);
    if (j == null || !_showsPos(to.pages[j], to.p.index.spineOf(j), pos)) {
      bad.add('página $i ($pos) → $j');
    }
  }
  expect(bad, isEmpty, reason: '$name: ${bad.join('; ')}');
}

Future<void> _check(String name, List<ChapterInput> book) async {
  final a = await _paginate(book, _small);
  final b = await _paginate(book, _medium);
  _expectRoundTrip(a, '$name @ pequeno');
  _expectRoundTrip(b, '$name @ médio');
  _expectShownMapsToShowing(a, '$name @ pequeno');
  _expectShownMapsToShowing(b, '$name @ médio');
  _expectKeeps(a, b, '$name pequeno → médio');
  _expectKeeps(b, a, '$name médio → pequeno');
}

ChapterInput _input(TestChapter c) =>
    ChapterInput(document: c.document, styled: c.styled);

Directory _corpusRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('corpus/handmade');
    dir = parent;
  }
}

const List<String> _books = [
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
];

List<ChapterInput> _hmBook(String book) {
  final root = _corpusRoot();
  final dir = Directory('${root.path}/$book');
  final names =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.xhtml'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();
  final context = BookStyleContext(
    resolve: (path) {
      final f = File('${root.path}/$path');
      return f.existsSync() ? Uint8List.fromList(f.readAsBytesSync()) : null;
    },
    bookKey: 'hm/$book',
  );
  return [
    for (final name in names)
      () {
        final path = '$book/$name';
        final document = parseDocumentBytes(
          File('${root.path}/$path').readAsBytesSync(),
          path: path,
        );
        final styled = checkedStyle(
          restyle(
            checkedMatch(
              matchDocument(context, document, kLayoutTestEnvironment),
            ),
            ReaderPreferences.none,
          ),
        );
        return ChapterInput(document: document, styled: styled);
      }(),
  ];
}

void main() {
  group('repaginação entre 260×320 e 448×624 mantém a posição', () {
    for (final MapEntry(:key, :value) in _probes.entries) {
      test(key, () => _check(key, [_input(chapter(value))]));
    }
    for (final book in _books) {
      test('hm/$book', () => _check('hm/$book', _hmBook(book)));
    }
  });

  test('float sozinho em 260×320: ida e volta e uma posição por página '
      '(a continuação do float é a posição das páginas dela)', () async {
    final r = await _paginate([
      _input(chapter(_probes['float-alone']!)),
    ], _small);
    expect(r.pages.length, greaterThan(6));
    _expectRoundTrip(r, 'float-alone');
    final positions = {
      for (var i = 0; i < r.pages.length; i++) r.p.positionOf(i),
    };
    expect(positions, hasLength(r.pages.length));
  });

  test('texto em fluxo ao lado de float: cada linha inteira mapeia para '
      'a página que a mostra', () async {
    final c = chapter(_probes['float-beside-big']!);
    final tree = c.document.tree;
    for (final config in [_small, _medium]) {
      final r = await _paginate([_input(c)], config);
      var main = -1;
      for (var n = 0; n < tree.nodeCount; n++) {
        if (tree.kindOf(n) == NodeKind.text &&
            tree.textOf(n).startsWith('aaaa') &&
            tree.textOf(n).length > 10000) {
          main = n;
        }
      }
      expect(main, isNot(-1));
      for (var i = 0; i < r.pages.length; i++) {
        final page = r.pages[i];
        for (final sp in page.positions) {
          if (sp.node != main ||
              sp.rect.top < page.clip.top - 0.01 ||
              sp.rect.bottom > page.clip.bottom + 0.01) {
            continue;
          }
          expect(
            r.p.pageOf(DocumentPosition(0, sp.node, sp.start)),
            i,
            reason: 'página $i, ${sp.start}',
          );
        }
      }
    }
  });
}
