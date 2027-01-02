// `PageIndex.nodeAfterPage`: o nó de menor página depois de outra.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

void main() {
  test('páginas fora da ordem do texto, sorteadas: a mesma resposta de olhar '
      'nó por nó', () {
    var found = 0;
    for (var seed = 0; seed < 300; seed++) {
      final random = math.Random(seed);
      final index = PageIndex(1);
      final pages = 1 + random.nextInt(8);
      // Alguns nós não aparecem; o resto cai em qualquer página, às vezes a
      // partir do meio do texto dele, e um nó pode ir a mais de uma.
      final shown = [for (var p = 0; p < pages; p++) <PositionSpan>[]];
      for (var node = 2; node < 40; node++) {
        for (var part = 0; part < 1 + random.nextInt(2); part++) {
          if (random.nextInt(3) == 0) continue;
          final start = part * 10 + random.nextInt(3);
          shown[random.nextInt(pages)].add(
            PositionSpan(
              const LayoutRect(0, 0, 9, 9),
              node,
              start,
              start + 1 + random.nextInt(7),
            ),
          );
        }
      }
      for (final spans in shown) {
        index.addPage(0, spans, fallback: const DocumentPosition(0, 0, 0));
      }
      final nodes = [
        for (var node = 0; node < 45; node++)
          if (random.nextInt(4) == 0) node,
      ];
      void check() {
        for (var page = -1; page <= pages; page++) {
          int? best;
          int? expected;
          for (final node in nodes) {
            final at = index.localPageOf(0, DocumentPosition(0, node, 0));
            if (at > page && (best == null || at < best)) {
              best = at;
              expected = node;
            }
          }
          final actual = index.nodeAfterPage(0, page, (after, upTo) {
            for (final node in nodes) {
              if (node > after && node <= upTo) return node;
            }
            return null;
          });
          expect(actual, expected, reason: 'semente $seed, página $page');
          if (actual != null) found++;
        }
      }

      check();
      index.completeChapter(0);
      check();
    }
    expect(found, greaterThan(1000), reason: 'controle');
  });

  test('capítulo com páginas e nenhum trecho: tudo na página 0', () {
    final index = PageIndex(1)
      ..addPage(0, const [], fallback: const DocumentPosition(0, 0, 0))
      ..addPage(0, const [], fallback: const DocumentPosition(0, 0, 0))
      ..completeChapter(0);
    expect(index.nodeAfterPage(0, -1, (after, upTo) => 3), 3);
    expect(index.nodeAfterPage(0, 0, (after, upTo) => 3), isNull);
  });
}
