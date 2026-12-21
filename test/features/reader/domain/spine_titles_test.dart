// Título de um item do spine pelo sumário (bloco de aviso do capítulo
// indisponível).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/reader/domain/spine_titles.dart';

NavPoint _p(String label, [String? path, List<NavPoint> children = const []]) =>
    NavPoint(label: label, path: path, children: children);

void main() {
  const paths = ['a.xhtml', 'b.xhtml', 'c.xhtml'];

  test('a primeira entrada, na ordem do sumário, que leva ao item', () {
    final toc = [
      _p('Parte 1', null, [
        _p('A', 'a.xhtml', [_p('A.1', 'a.xhtml')]),
        _p('B', 'b.xhtml'),
      ]),
      _p('B de novo', 'b.xhtml'),
    ];
    expect(spineTitle(toc, paths, 0), 'A');
    expect(spineTitle(toc, paths, 1), 'B');
  });

  test('sem entrada, sem sumário ou item fora do spine: null', () {
    final toc = [_p('A', 'a.xhtml'), _p('sem link')];
    expect(spineTitle(toc, paths, 2), isNull);
    expect(spineTitle(const [], paths, 0), isNull);
    expect(spineTitle(toc, paths, 3), isNull);
    expect(spineTitle(toc, paths, -1), isNull);
    // Controle.
    expect(spineTitle(toc, paths, 0), 'A');
  });

  test('entrada sem texto é pulada; espaços e quebras viram um espaço', () {
    final toc = [_p(' \n ', 'a.xhtml'), _p('  Um\n\t dois ', 'a.xhtml')];
    expect(spineTitle(toc, paths, 0), 'Um dois');
  });

  test('título gigante é cortado, sem partir um par substituto', () {
    final long = spineTitle([_p('x' * 100000, 'a.xhtml')], paths, 0)!;
    expect(long.length, kMaxSpineTitleLength + 1);
    expect(long, endsWith('…'));
    final pairs = spineTitle([_p('x${'😀' * 1000}', 'a.xhtml')], paths, 0)!;
    expect(pairs.length, lessThanOrEqualTo(kMaxSpineTitleLength + 1));
    final last = pairs.codeUnitAt(pairs.length - 2);
    expect(last & 0xFC00, 0xDC00);
  });
}
