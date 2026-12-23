import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/linked_elements.dart';

DocumentTree _tree(String body) => parseDocumentBytes(
  Uint8List.fromList(
    utf8.encode(
      '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t</title>'
      '</head><body>$body</body></html>',
    ),
  ),
  path: 'a.xhtml',
).tree;

List<int> _named(DocumentTree tree, String name) =>
    tree.elementsNamed(Namespaces.xhtml, name);

/// A resposta pela definição: sobe de cada link até a raiz.
Set<int> _expected(DocumentTree tree) => {
  for (final a in _named(tree, 'a'))
    if (tree.attribute(a, Namespaces.none, 'href') != null)
      for (var n = a; n >= 0; n = tree.parentOf(n)) n,
};

void main() {
  test('o link e tudo o que o contém; mais nada', () {
    final tree = _tree(
      '<p>x</p><div><p><a id="p1">y</a></p></div>'
      '<div><p>z</p><p><b><a href="#p1">w</a><i>v</i></b></p></div>'
      '<table><tr><td><a href="b">1</a><a href="c">2</a></td><td>3</td></tr>'
      '<tr><td>4</td></tr></table><p>fim</p>',
    );
    final linked = LinkedElements(tree);
    final expected = _expected(tree);
    expect(expected, hasLength(greaterThan(8)));
    for (var n = 0; n < tree.nodeCount; n++) {
      if (tree.kindOf(n) != NodeKind.element) continue;
      expect(linked.contains(n), expected.contains(n), reason: 'nó $n');
    }
  });

  test('sem link, nenhum', () {
    final tree = _tree('<p><a id="x">y</a></p>');
    final linked = LinkedElements(tree);
    for (var n = 0; n < tree.nodeCount; n++) {
      expect(linked.contains(n), isFalse);
    }
    expect(linked.debugSteps, 0);
  });

  test('muitas linhas antes de um link fundo: custo linear no documento', () {
    const rows = 10000;
    const depth = 10000;
    final tree = _tree(
      '<table>${'<tr><td>a</td><td>b</td></tr>' * rows}</table>'
      '${'<div>' * depth}<a href="x">z</a>${'</div>' * depth}',
    );
    final linked = LinkedElements(tree);
    for (final tr in _named(tree, 'tr')) {
      expect(linked.contains(tr), isFalse);
    }
    expect(linked.contains(_named(tree, 'div').first), isTrue);
    expect(linked.debugSteps, lessThanOrEqualTo(2 * tree.nodeCount));
  });

  test('tabelas aninhadas, com muitos links no fundo: custo linear', () {
    const depth = 3000;
    final tree = _tree(
      '${'<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>' * depth}'
      '${'<a href="x">z</a>' * depth}'
      '${'</td></tr></table>' * depth}',
    );
    final linked = LinkedElements(tree);
    final rows = _named(tree, 'tr');
    expect(rows, hasLength(2 * depth));
    for (final (i, tr) in rows.indexed) {
      expect(linked.contains(tr), i.isOdd, reason: 'linha $i');
    }
    expect(linked.debugSteps, lessThanOrEqualTo(2 * tree.nodeCount));
  });
}
