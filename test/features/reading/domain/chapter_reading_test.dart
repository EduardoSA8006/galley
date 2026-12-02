// `clampToChapter` (Task 10, ruling F17): corta um intervalo ao capítulo de
// um `ReadingText` e leva posições fora do texto ao próximo ponto visível.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';

const int _spine = 1;

({DocumentTree tree, ReadingText text}) _build(String body) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return (
    tree: matched.tree,
    text: buildReadingText(_spine, matched.tree, styled, links),
  );
}

int _node(DocumentTree tree, bool Function(int n) test) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (test(n)) return n;
  }
  throw StateError('nó não encontrado');
}

int _textNode(DocumentTree tree, String prefix) => _node(
  tree,
  (n) => tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix),
);

DocumentPosition _p(int node, int offset) =>
    DocumentPosition(_spine, node, offset);

void main() {
  final built = _build(
    '<p>Primeiro bloco</p>'
    '<aside style="display: none">oculto aqui</aside>'
    '<p>um<br/>dois</p>',
  );
  final tree = built.tree;
  final text = built.text;
  final first = _textNode(tree, 'Primeiro');
  final hidden = _textNode(tree, 'oculto');
  final um = _textNode(tree, 'um');
  final dois = _textNode(tree, 'dois');
  final br = _node(
    tree,
    (n) => tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == 'br',
  );

  test('fim em outro capítulo → text.end, ajustado', () {
    final r = clampToChapter(
      _p(first, 2),
      const DocumentPosition(2, 0, 0),
      text,
    );
    expect(r.start, _p(first, 2));
    expect(r.end, text.end);
    expect(r.adjusted, isTrue);
  });

  test('início em capítulo anterior → primeiro ponto visível, ajustado', () {
    final r = clampToChapter(const DocumentPosition(0, 9, 3), _p(um, 1), text);
    expect(r.start, _p(first, 0));
    expect(r.end, _p(um, 1));
    expect(r.adjusted, isTrue);
  });

  test('pontas trocadas são ordenadas sem ajuste', () {
    final r = clampToChapter(_p(um, 2), _p(first, 3), text);
    expect(r.start, _p(first, 3));
    expect(r.end, _p(um, 2));
    expect(r.adjusted, isFalse);
  });

  test('fim no fim de um nó de texto e text.end não são ajuste', () {
    final r = clampToChapter(_p(first, 0), _p(first, 14), text);
    expect(r.end, _p(first, 14));
    expect(r.adjusted, isFalse);
    final all = clampToChapter(_p(first, 0), text.end, text);
    expect(all.end, text.end);
    expect(all.adjusted, isFalse);
  });

  test('(br, 1) vale (br, 0), sem ajuste', () {
    final r1 = clampToChapter(_p(br, 1), _p(dois, 2), text);
    final r0 = clampToChapter(_p(br, 0), _p(dois, 2), text);
    expect(r1.start, _p(br, 0));
    expect(r1.start, r0.start);
    expect(r1.adjusted, isFalse);
    expect(r0.adjusted, isFalse);
    // Como fim também.
    final e = clampToChapter(_p(um, 0), _p(br, 1), text);
    expect(e.end, _p(br, 0));
    expect(e.adjusted, isFalse);
  });

  test('início dentro de conteúdo oculto → próximo ponto visível', () {
    final r = clampToChapter(_p(hidden, 3), _p(dois, 2), text);
    expect(r.start, _p(um, 0));
    expect(r.end, _p(dois, 2));
    expect(r.adjusted, isTrue);
  });

  test('nó além do capítulo → text.end, ajustado', () {
    final r = clampToChapter(_p(um, 0), _p(tree.nodeCount + 40, 0), text);
    expect(r.end, text.end);
    expect(r.adjusted, isTrue);
    final cut = clampToChapter(_p(um, 0), _p(1 << 30, 0), text);
    expect(cut.end, text.end);
    expect(cut.adjusted, isTrue);
  });

  test('deslocamento além do fim do texto do nó → ajustado', () {
    final r = clampToChapter(_p(first, 0), _p(first, 99), text);
    expect(r.end, isNot(_p(first, 99)));
    expect(r.adjusted, isTrue);
  });

  test('texto vazio: tudo vai a text.end', () {
    final empty = _build('<p style="display: none">nada</p>').text;
    final r = clampToChapter(_p(0, 0), _p(3, 0), empty);
    expect(r.start, empty.end);
    expect(r.end, empty.end);
  });
}
