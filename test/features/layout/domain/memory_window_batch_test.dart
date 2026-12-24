// `MemoryWindow.batch`: o descarte das páginas soltas fica para o fim do
// lote (o de fora decide), sobrevive a exceções e a `dispose` que lança.
// Soltar uma página custa os parágrafos dela (contagem de referências por
// parágrafo), não os vivos.
import 'dart:math' as math;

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

  // D13b: `_release` montava o conjunto de todos os parágrafos vivos (a
  // página presa do layout em andamento é o capítulo inteiro na rolagem) a
  // cada página solta: O(páginas soltas × vivos).
  test('soltar uma página visita os parágrafos dela, não os vivos', () {
    final w = _window();
    final layout = _page([for (var i = 0; i < 10000; i++) _Para()]);
    w.pin('layout', layout);
    final offered = <_Para>[];
    final before = w.paragraphVisits;
    for (var i = 0; i < 100; i++) {
      final ps = [for (var j = 0; j < 10; j++) _Para()];
      offered.addAll(ps);
      // Fora da janela (o índice não tem páginas): descartada na hora.
      w.offer(0, i, _page(ps));
    }
    expect(w.paragraphVisits - before, lessThanOrEqualTo(2 * 100 * 10));
    // Controle: as oferecidas saíram, a presa ficou.
    expect(offered.every((p) => p.disposed == 1), isTrue);
    expect(layout.paragraphs.every((p) => (p as _Para).disposed == 0), isTrue);
  });

  test('parágrafo partido: sai só quando a última página que o mostra '
      'sai', () {
    final w = _window();
    final shared = _Para();
    final own = _Para();
    w.pin('a', _page([shared]));
    w.pin('b', _page([own, shared]));
    w.pin('b', null);
    expect(own.disposed, 1, reason: 'controle: o só dela sai');
    expect(shared.disposed, 0);
    w.pin('a', null);
    expect(shared.disposed, 1);
  });

  test('a mesma página presa por dois donos e guardada fica até o último '
      'soltar', () {
    final w = _window();
    final p = _Para();
    final page = _page([p]);
    w.pin('a', page);
    w.pin('b', page);
    w.offer(0, 0, page, requested: true);
    w.pin('a', page); // prender de novo a mesma não conta duas vezes
    w.pin('a', null);
    w.pin('b', null);
    expect(p.disposed, 0, reason: 'a pedida segue guardada');
    w.dropChapter(0);
    expect(p.disposed, 1);
  });

  // Achado pelo teste ao acaso: a pedida anterior saía antes de a nova
  // entrar, e o parágrafo partido entre as duas era descartado com a nova
  // ainda mostrando-o.
  test('pedida nova que divide um parágrafo com a anterior não o '
      'descarta', () {
    final w = _window();
    final shared = _Para();
    final own = _Para();
    w.offer(0, 0, _page([own, shared]), requested: true);
    w.offer(0, 1, _page([shared]), requested: true);
    expect(own.disposed, 1, reason: 'controle: a anterior saiu');
    expect(shared.disposed, 0);
    w.dropChapter(0);
    expect(shared.disposed, 1);
  });

  test('soltar uma página nunca presa não estraga a contagem', () {
    final w = _window();
    final shared = _Para();
    final own = _Para();
    w.pin('layout', _page([shared]));
    // Soltar um dono que nunca prendeu nada e oferecer fora da janela (a
    // página sai sem ter sido contada) não tira contagem de ninguém.
    w.pin('ninguém', null);
    w.offer(0, 5, _page([own, shared]));
    expect(own.disposed, 1, reason: 'controle: a oferecida saiu');
    expect(shared.disposed, 0);
    w.pin('layout', null);
    expect(shared.disposed, 1);
  });

  // A contagem usa uma tabela própria (sondagem linear, remoção por
  // deslocamento): páginas grandes fazem a tabela crescer, colidir e dar a
  // volta no fim, e cada troca de presa remove no meio das sequências.
  test('ao acaso, páginas grandes: descartado ⇔ nenhuma presa o mostra', () {
    for (var seed = 0; seed < 8; seed++) {
      final rnd = math.Random(seed);
      final w = _window();
      final all = <_Para>[];
      final pinned = <int, PageContent>{};
      for (var step = 0; step < 60; step++) {
        final owner = rnd.nextInt(4);
        if (rnd.nextInt(4) == 0) {
          w.pin(owner, null);
          pinned.remove(owner);
        } else {
          final shown = [for (final page in pinned.values) ...page.paragraphs];
          final page = _page([
            for (var i = rnd.nextInt(600); i > 0; i--)
              if (shown.isNotEmpty && rnd.nextInt(4) == 0)
                shown[rnd.nextInt(shown.length)]
              else
                (all..add(_Para())).last,
          ]);
          w.pin(owner, page);
          pinned[owner] = page;
        }
        final live = Set<MeasuredParagraph>.identity()
          ..addAll([for (final page in pinned.values) ...page.paragraphs]);
        for (final p in all) {
          expect(
            p.disposed,
            live.contains(p) ? 0 : 1,
            reason: 'seed $seed, passo $step',
          );
        }
      }
    }
  });

  // Operações ao acaso: depois de cada uma, um parágrafo está descartado
  // (uma vez) se e só se nenhuma página guardada, presa ou capítulo preso o
  // mostra.
  test('ao acaso: descartado ⇔ nenhuma página viva o mostra', () {
    for (var seed = 0; seed < 40; seed++) {
      final rnd = math.Random(seed);
      final w = _window();
      final all = <_Para>[];
      List<MeasuredParagraph> live() => [
        for (final page in w.livePages) ...page.paragraphs,
      ];
      MeasuredParagraph made() {
        final p = _Para();
        all.add(p);
        return p;
      }

      PageContent fresh() {
        final current = live();
        final ps = <MeasuredParagraph>[
          for (var i = rnd.nextInt(4); i > 0; i--)
            if (current.isNotEmpty && rnd.nextInt(3) == 0)
              current[rnd.nextInt(current.length)]
            else
              made(),
        ];
        return _page(ps);
      }

      PageContent? anyLive() {
        final pages = w.livePages.toList();
        return pages.isEmpty ? null : pages[rnd.nextInt(pages.length)];
      }

      for (var step = 0; step < 300; step++) {
        final op = rnd.nextInt(13);
        switch (op) {
          case 0 || 1:
            w.pin(rnd.nextInt(3), rnd.nextBool() ? fresh() : null);
          case 2:
            final again = anyLive();
            if (again != null) w.pin(rnd.nextInt(3), again);
          case 3 || 4:
            w.offer(0, rnd.nextInt(3), fresh(), requested: rnd.nextBool());
          case 5:
            // As faixas são fatias da página única (mesmos parágrafos).
            final whole = fresh();
            final ps = whole.paragraphs;
            w.hold(0, [
              _page(ps.take(1).toList()),
              _page(ps.skip(1).toList()),
            ], requested: rnd.nextBool());
          case 6:
            w.batch(() {
              w.pin(rnd.nextInt(3), null);
              w.offer(0, rnd.nextInt(3), fresh(), requested: true);
            });
          case 7:
            w.dropChapter(0);
          case 8:
            final lo = rnd.nextInt(3);
            w.beginBand(0, lo, lo + rnd.nextInt(3));
          case 9:
            w.offer(0, rnd.nextInt(5), fresh(), band: true);
          case 10:
            // Faixas em partes: seguem as presas ou, soltas, vão para a
            // janela.
            final strips = [fresh(), fresh()];
            final first = rnd.nextInt(3);
            if (!w.holdMore(0, first, strips)) {
              w.offer(0, first, strips[0]);
              w.offer(0, first + 1, strips[1]);
            }
          case 11:
            w.releaseHold(0);
          default:
            w.focusPosition(const DocumentPosition(0, 0, 0));
        }
        final alive = Set<MeasuredParagraph>.identity()..addAll(live());
        for (final p in all) {
          expect(
            p.disposed,
            alive.contains(p) ? 0 : 1,
            reason: 'seed $seed step $step op $op',
          );
        }
      }
      w.clear();
      for (final k in [0, 1, 2]) {
        w.pin(k, null);
      }
      expect(all.every((p) => p.disposed == 1), isTrue, reason: 'seed $seed');
    }
  });
}
