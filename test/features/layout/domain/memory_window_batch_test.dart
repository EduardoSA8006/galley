// `MemoryWindow.batch`: o descarte das páginas soltas fica para o fim do
// lote (o de fora decide), sobrevive a exceções e a `dispose` que lança.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/memory_window.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

final class _Para implements MeasuredParagraph {
  _Para({this.throwOnDispose = false});

  final bool throwOnDispose;
  int disposed = 0;

  @override
  void dispose() {
    disposed++;
    if (throwOnDispose) throw StateError('dispose');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PageContent _page(List<MeasuredParagraph> paragraphs) => PageContent(
  paragraphs: paragraphs,
  items: const [],
  positions: const [],
  clip: const LayoutRect(0, 0, 1, 1),
  start: const DocumentPosition(0, 0, 0),
);

MemoryWindow _window() => MemoryWindow(PageIndex(1), (_) => null);

void main() {
  test('lote: nada sai antes do fim; no fim, só o que ninguém mostra', () {
    final w = _window();
    final gone = _Para();
    final kept = _Para();
    final keeper = _page([kept]);
    w.pin('a', _page([gone]));
    w.pin('b', keeper);
    w.batch(() {
      w.pin('a', null);
      expect(gone.disposed, 0);
    });
    expect(gone.disposed, 1);
    expect(kept.disposed, 0);
  });

  test('lote aninhado: o de fora decide', () {
    final w = _window();
    final p = _Para();
    w.pin('a', _page([p]));
    w.batch(() {
      w.batch(() => w.pin('a', null));
      expect(p.disposed, 0, reason: 'o de dentro não descarta');
    });
    expect(p.disposed, 1);
  });

  test('exceção no corpo: o finally descarta o pendente e ela propaga', () {
    final w = _window();
    final p = _Para();
    w.pin('a', _page([p]));
    expect(
      () => w.batch(() {
        w.pin('a', null);
        throw ArgumentError('corpo');
      }),
      throwsArgumentError,
    );
    expect(p.disposed, 1);
    // O lote fechou: o próximo descarte volta a ser imediato.
    final q = _Para();
    w.pin('b', _page([q]));
    w.pin('b', null);
    expect(q.disposed, 1);
  });

  test('parágrafo solto e guardado de novo no mesmo lote não é descartado', () {
    final w = _window();
    final p = _Para();
    final page = _page([p]);
    final control = _Para();
    w.pin('a', page);
    w.pin('c', _page([control]));
    w.batch(() {
      w.pin('a', null);
      w.pin('b', page);
      w.pin('c', null);
    });
    expect(p.disposed, 0);
    expect(control.disposed, 1, reason: 'controle: o solto de verdade sai');
  });

  test('dispose que lança: os demais saem e a exceção sobe', () {
    final w = _window();
    final bad = _Para(throwOnDispose: true);
    final next = _Para();
    w.pin('a', _page([bad, next]));
    expect(() => w.pin('a', null), throwsStateError);
    expect(next.disposed, 1);
    expect(bad.disposed, 1);
  });

  test('lote: dispose que lança sobe se o corpo não lançou', () {
    final w = _window();
    final bad = _Para(throwOnDispose: true);
    final next = _Para();
    w.pin('a', _page([bad, next]));
    expect(() => w.batch(() => w.pin('a', null)), throwsStateError);
    expect(next.disposed, 1);
  });

  test('lote: dispose que lança não esconde a exceção do corpo', () {
    final w = _window();
    final bad = _Para(throwOnDispose: true);
    final next = _Para();
    w.pin('a', _page([bad, next]));
    expect(
      () => w.batch(() {
        w.pin('a', null);
        throw ArgumentError('corpo');
      }),
      throwsArgumentError,
    );
    expect(next.disposed, 1);
  });
}
