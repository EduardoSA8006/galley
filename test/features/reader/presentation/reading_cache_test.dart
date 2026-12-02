// `ReadingCache` (Task 10): o texto de leitura por spine no raiz, LRU, que
// ouve `ChapterSource.readings` e avisa em `arrived`.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart'
    show kRetainedMatchedChapters;
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';

ChapterReading _reading(int spine, [String text = 'abc']) => ChapterReading(
  ReadingText(
    spine: spine,
    nodeCount: 3,
    text: text,
    pieceStart: Int32List.fromList([0]),
    pieceNode: Int32List.fromList([2]),
    pieceOffset: Int32List.fromList([0]),
    imageAlts: const {},
    roles: const [],
  ),
  ChapterLinks(const [], Int32List(0)),
);

/// Fonte só com `readings` e `reading`.
final class _Source implements ChapterSource {
  final StreamController<ChapterReading> controller =
      StreamController<ChapterReading>.broadcast(sync: true);
  final List<int> calls = [];
  final Map<int, Completer<ChapterReading>> pending = {};

  @override
  Stream<ChapterReading> get readings => controller.stream;

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) {
    calls.add(spine);
    return (pending[spine] ??= Completer<ChapterReading>()).future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('o teto é o dos capítulos que o worker retém', () {
    expect(kReadingCacheChapters, kRetainedMatchedChapters);
  });

  test('readings preenche o cache e avisa em arrived', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    expect(cache.peek(2), isNull);
    final r = _reading(2);
    source.controller.add(r);
    expect(cache.peek(2), same(r));
    // O mesmo objeto de novo não avisa; um novo avisa.
    source.controller.add(r);
    final r2 = _reading(2, 'xyz');
    source.controller.add(r2);
    await pumpEventQueue();
    expect(arrived, [2, 2]);
    expect(cache.peek(2), same(r2));
    expect(await cache.get(2), same(r2));
    expect(source.calls, isEmpty, reason: 'no cache: sem pedido');
    cache.dispose();
  });

  test('get pede uma vez (pedidos juntos se fundem) e guarda', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    final a = cache.get(1);
    final b = cache.get(1);
    expect(source.calls, [1]);
    final r = _reading(1);
    source.pending[1]!.complete(r);
    expect(await a, same(r));
    expect(await b, same(r));
    expect(cache.peek(1), same(r));
    expect(await cache.get(1), same(r));
    expect(source.calls, [1]);
    await pumpEventQueue();
    expect(arrived, [1]);
    cache.dispose();
  });

  test('LRU por spine: o menos usado sai', () {
    final source = _Source();
    final cache = ReadingCache(source, capacity: 2);
    source.controller
      ..add(_reading(0))
      ..add(_reading(1));
    expect(cache.peek(0), isNotNull); // 0 passa a ser o mais recente
    source.controller.add(_reading(2));
    expect(cache.peek(1), isNull);
    expect(cache.peek(0), isNotNull);
    expect(cache.peek(2), isNotNull);
    cache.dispose();
  });

  test('dispose: para de ouvir, peek nulo, get lança, arrived fecha', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    var done = false;
    cache.arrived.listen(null, onDone: () => done = true);
    source.controller.add(_reading(0));
    final inFlight = cache.get(1);
    cache.dispose();
    expect(cache.peek(0), isNull);
    source.controller.add(_reading(3));
    expect(cache.peek(3), isNull);
    await expectLater(cache.get(0), throwsA(isA<BookClosedException>()));
    source.pending[1]!.complete(_reading(1));
    await expectLater(inFlight, throwsA(isA<BookClosedException>()));
    await pumpEventQueue();
    expect(done, isTrue);
    cache.dispose(); // idempotente
  });

  test('erro da fonte passa ao get e não fica no cache', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    final f = cache.get(4);
    source.pending.remove(4)!.completeError(StateError('x'));
    await expectLater(f, throwsStateError);
    final again = cache.get(4);
    expect(source.calls, [4, 4]);
    source.pending[4]!.complete(_reading(4));
    expect((await again).spine, 4);
    cache.dispose();
  });
}
