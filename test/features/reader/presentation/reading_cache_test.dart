// `ReadingCache` (Task 10): o texto de leitura por spine, sobre o cache da
// própria fonte (`peekReading`), que ouve `ChapterSource.readings` e avisa
// em `arrived`.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/reader_fixture.dart';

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

/// Fonte só com `readings`, `reading` e `peekReading` (o cache dela é
/// [cached]).
final class _Source implements ChapterSource {
  final StreamController<ChapterReading> controller =
      StreamController<ChapterReading>.broadcast(sync: true);
  final List<int> calls = [];
  final Map<int, Completer<ChapterReading>> pending = {};
  final Map<int, ChapterReading> cached = {};

  void emit(ChapterReading r) {
    cached[r.spine] = r;
    controller.add(r);
  }

  @override
  Stream<ChapterReading> get readings => controller.stream;

  @override
  ChapterReading? peekReading(int spine) => cached[spine];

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

/// Fonte com um `Completer` por chamada de `reading` (sem cache:
/// `peekReading` sempre nulo).
final class _CallSource implements ChapterSource {
  final List<Completer<ChapterReading>> calls = [];

  @override
  Stream<ChapterReading> get readings => const Stream.empty();

  @override
  ChapterReading? peekReading(int spine) => null;

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) {
    final c = Completer<ChapterReading>();
    calls.add(c);
    return c.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('readings avisa em arrived; peek é o da fonte', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    expect(cache.peek(2), isNull);
    final r = _reading(2);
    source.emit(r);
    expect(cache.peek(2), same(r));
    // O mesmo objeto de novo não avisa; um novo avisa.
    source.emit(r);
    final r2 = _reading(2, 'xyz');
    source.emit(r2);
    await pumpEventQueue();
    expect(arrived, [2, 2]);
    expect(cache.peek(2), same(r2));
    expect(await cache.get(2), same(r2));
    expect(source.calls, isEmpty, reason: 'no cache da fonte: sem pedido');
    // A fonte deixou de servir (restyle): o cache também.
    source.cached.clear();
    expect(cache.peek(2), isNull);
    cache.dispose();
  });

  test('get pede uma vez (pedidos juntos se fundem) e avisa', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    final a = cache.get(1);
    final b = cache.get(1);
    expect(source.calls, [1]);
    final r = _reading(1);
    source.pending.remove(1)!.complete(r);
    expect(await a, same(r));
    expect(await b, same(r));
    await pumpEventQueue();
    expect(arrived, [1]);
    // Outra ida ao worker (peek nulo) que devolve o mesmo objeto avisa:
    // quem pinta por peek precisa repintar.
    final again = cache.get(1);
    source.pending[1]!.complete(r);
    expect(await again, same(r));
    await pumpEventQueue();
    expect(arrived, [1, 1]);
    // Pelo readings, o mesmo objeto não avisa.
    source.emit(r);
    await pumpEventQueue();
    expect(arrived, [1, 1]);
    cache.dispose();
  });

  test('dispose: para de ouvir, peek nulo, get lança, arrived fecha', () async {
    final source = _Source();
    final cache = ReadingCache(source);
    var done = false;
    final arrived = <int>[];
    cache.arrived.listen(arrived.add, onDone: () => done = true);
    source.emit(_reading(0));
    final inFlight = cache.get(1);
    cache.dispose();
    expect(cache.peek(0), isNull);
    source.emit(_reading(3));
    await expectLater(cache.get(0), throwsA(isA<BookClosedException>()));
    source.pending[1]!.complete(_reading(1));
    await expectLater(inFlight, throwsA(isA<BookClosedException>()));
    await pumpEventQueue();
    expect(done, isTrue);
    expect(arrived, [0]);
    cache.dispose(); // idempotente
  });

  test('erro da fonte passa ao get e o pedido seguinte vai de novo', () async {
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

  test('o pedido mais antigo que termina depois não tira o mais novo da '
      'espera (mesma prioridade)', () async {
    final source = _CallSource();
    final cache = ReadingCache(source);
    // A (background), B (target) o substitui e termina antes; C
    // (background) entra na espera; A termina por último.
    final a = cache.get(1);
    final b = cache.get(1, priority: ChapterPriority.target);
    expect(source.calls, hasLength(2));
    source.calls[1].complete(_reading(1));
    await b;
    final c = cache.get(1);
    expect(source.calls, hasLength(3));
    source.calls[0].complete(_reading(1));
    await a;
    // C continua na espera: um get igual se funde a ele.
    final d = cache.get(1);
    expect(identical(d, c), isTrue);
    expect(source.calls, hasLength(3));
    source.calls[2].complete(_reading(1));
    expect((await d).spine, 1);
    cache.dispose();
  });

  test('fonte real: restyle só de cor mantém o peek; de métricas o anula '
      'até o get reconfirmar, e arrived emite uma vez', () async {
    final book = await readerBook(chapters: 2);
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: const StyleEnvironment(pageWidth: 400, pageHeight: 624),
    );
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    try {
      await source.chapter(0);
      final r = cache.peek(0);
      expect(r, isNotNull);
      await pumpEventQueue();
      expect(arrived, [0]);

      expect(
        await source.restyle(
          const ReaderPreferences(
            theme: Preference(
              ReaderTheme(
                background: 0xFF101010,
                text: 0xFFEEEEEE,
                link: 0xFF88AAFF,
              ),
            ),
          ),
          const StyleEnvironment(pageWidth: 400, pageHeight: 624),
        ),
        RestyleKind.colorsOnly,
      );
      expect(cache.peek(0), same(r), reason: 'cor não invalida o texto');

      expect(
        await source.restyle(
          const ReaderPreferences(fontSize: Preference(1.5)),
          const StyleEnvironment(pageWidth: 400, pageHeight: 624),
        ),
        RestyleKind.metrics,
      );
      expect(cache.peek(0), isNull);
      final again = await cache.get(0);
      expect(again, same(r), reason: 'estrutura igual: o mesmo objeto');
      expect(cache.peek(0), same(r));
      await pumpEventQueue();
      expect(arrived, [0, 0]);
    } finally {
      cache.dispose();
      await source.dispose();
      await book.close();
    }
  });

  test('fonte real: depois de um restyle que muda a estrutura, peek/get '
      'não devolvem o texto velho de um capítulo fora da janela', () async {
    final book = await readerBook(
      chapters: 2,
      css: '@media (min-width: 600px) { .w { display: none } }',
      body: (i) => '<p>c$i a <span class="w">largo</span> b</p>',
    );
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: const StyleEnvironment(pageWidth: 400, pageHeight: 624),
    );
    final cache = ReadingCache(source);
    final arrived = <int>[];
    cache.arrived.listen(arrived.add);
    try {
      await source.chapter(0);
      await source.chapter(1); // o 0 sai do foco
      final old = cache.peek(0);
      expect(old, isNotNull);
      expect(old!.text.text, contains('largo'));
      expect(
        await source.restyle(
          ReaderPreferences.none,
          const StyleEnvironment(pageWidth: 800, pageHeight: 624),
        ),
        RestyleKind.metrics,
      );
      expect(cache.peek(0), isNull, reason: 'não conferido depois do restyle');
      final fresh = await cache.get(0);
      expect(identical(fresh, old), isFalse);
      expect(fresh.text.text, isNot(contains('largo')));
      expect(cache.peek(0), same(fresh));
      await pumpEventQueue();
      expect(arrived, [0, 1, 0]);
    } finally {
      cache.dispose();
      await source.dispose();
      await book.close();
    }
  });
}
