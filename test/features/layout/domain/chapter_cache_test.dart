// Cache de layout por capítulo (Task 13, spec §8.6): chave por valor,
// até 4 configurações por capítulo com descarte da menos usada, e o
// instantâneo do índice que volta idêntico.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/chapter_cache.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';

ChapterLayoutKey _key({
  int styleHash = 7,
  double width = 448,
  double height = 624,
  ReadingMode mode = ReadingMode.singlePage,
  int configHash = 99,
}) => ChapterLayoutKey(
  styleHash: styleHash,
  width: width,
  height: height,
  mode: mode,
  configHash: configHash,
);

ChapterPages _pages(int n) => ChapterPages(
  pageCount: n,
  startNodes: Int32List(n),
  startOffsets: Int32List(n),
  runNodes: Int32List(0),
  runEnds: Int32List(0),
  runPages: Int32List(0),
  headNode: 0,
  headOffset: 0,
);

PositionSpan _span(int node, int start, int end) =>
    PositionSpan(const LayoutRect(0, 0, 10, 10), node, start, end);

void main() {
  group('ChapterLayoutKey', () {
    test('igualdade por valor', () {
      expect(_key(), _key());
      expect(_key().hashCode, _key().hashCode);
      expect(_key(styleHash: 8), isNot(_key()));
      expect(_key(height: 600), isNot(_key()));
      expect(_key(mode: ReadingMode.scroll), isNot(_key()));
      expect(_key(configHash: 1), isNot(_key()));
    });

    test('mesmo styleHash e largura diferente → falta no cache', () {
      final cache = ChapterCache()..store(_key(), _pages(3));
      expect(cache.lookup(_key()), isNotNull);
      expect(cache.lookup(_key(width: 400)), isNull);
    });
  });

  group('ChapterCache', () {
    test('até 4 configurações; a menos usada sai', () {
      final cache = ChapterCache();
      for (var i = 0; i < 4; i++) {
        cache.store(_key(configHash: i), _pages(i + 1));
      }
      expect(cache.length, kChapterCacheEntries);
      // Usar a 0 a torna a mais recente: a 1 é a menos usada.
      expect(cache.lookup(_key(configHash: 0))!.pageCount, 1);
      cache.store(_key(configHash: 4), _pages(5));
      expect(cache.length, 4);
      expect(cache.lookup(_key(configHash: 1)), isNull);
      for (final i in [0, 2, 3, 4]) {
        expect(cache.lookup(_key(configHash: i))!.pageCount, i + 1);
      }
    });

    test('guardar de novo a mesma chave substitui', () {
      final cache = ChapterCache()
        ..store(_key(), _pages(1))
        ..store(_key(), _pages(2));
      expect(cache.length, 1);
      expect(cache.lookup(_key())!.pageCount, 2);
    });
  });

  group('instantâneo do índice', () {
    test('restaurar devolve as mesmas páginas, posições e pageOf', () {
      final a = PageIndex(2);
      for (var page = 0; page < 3; page++) {
        a.addPage(1, [
          _span(5, page * 10, page * 10 + 10),
        ], fallback: const DocumentPosition(1, 0, 0));
      }
      a.completeChapter(1);
      final snap = a.snapshotChapter(1);
      expect(snap, isNotNull);
      expect(snap!.pageCount, 3);
      expect(snap.startOf(1), (node: 5, offset: 10));
      final b = PageIndex(2)..restoreChapter(1, snap);
      expect(b.isComplete(1), isTrue);
      expect(b.isStarted(0), isFalse);
      expect(b.pageCountOf(1), 3);
      for (var i = 0; i < 3; i++) {
        expect(b.startOf(i), a.startOf(i));
      }
      for (final o in [0, 9, 10, 25, 40]) {
        final p = DocumentPosition(1, 5, o);
        expect(b.pageOf(p), a.pageOf(p), reason: 'offset $o');
      }
    });

    test('capítulo em andamento não tem instantâneo', () {
      final a = PageIndex(1)
        ..addPage(0, [
          _span(1, 0, 5),
        ], fallback: const DocumentPosition(0, 0, 0));
      expect(a.snapshotChapter(0), isNull);
    });

    test('capítulo terminado sem páginas', () {
      final a = PageIndex(1)
        ..beginChapter(0)
        ..completeChapter(0);
      final snap = a.snapshotChapter(0)!;
      expect(snap.pageCount, 0);
      final b = PageIndex(1)..restoreChapter(0, snap);
      expect(b.isComplete(0), isTrue);
      expect(b.length, 0);
    });
  });
}
