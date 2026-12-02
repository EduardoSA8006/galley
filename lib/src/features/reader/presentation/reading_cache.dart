/// O texto de leitura dos capítulos no raiz (SP7 7a, Task 10): o que
/// marcações, seleção e notas consultam sem ir ao worker a cada pintura.
library;

import 'dart:async';
import 'dart:collection';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';

/// Capítulos guardados pelo [ReadingCache]: o mesmo teto de capítulos
/// casados que o worker retém (`kRetainedMatchedChapters`), para o raiz
/// guardar o texto dos capítulos que o worker mantém quentes.
const int kReadingCacheChapters = 8;

/// O [ChapterReading] por spine, LRU, alimentado por
/// [ChapterSource.readings] (cada capítulo paginado) e por [get].
///
/// [arrived] emite o spine quando o texto dele entra ou muda (outro
/// objeto: um `restyle` que mexeu em `display`); o mesmo objeto de novo
/// não emite.
final class ReadingCache {
  /// Cache sobre [source], com até [capacity] capítulos.
  ReadingCache(this._source, {int capacity = kReadingCacheChapters})
    : _capacity = capacity < 1 ? 1 : capacity {
    _subscription = _source.readings.listen(_put);
  }

  final ChapterSource _source;
  final int _capacity;
  late final StreamSubscription<ChapterReading> _subscription;

  /// Por spine, do menos ao mais recente.
  final LinkedHashMap<int, ChapterReading> _entries =
      LinkedHashMap<int, ChapterReading>();
  final Map<int, Future<ChapterReading>> _pending = {};
  final StreamController<int> _arrived = StreamController<int>.broadcast();
  bool _disposed = false;

  /// Os spines cujo texto entrou ou mudou.
  Stream<int> get arrived => _arrived.stream;

  /// O texto de [spine] se já está no cache (`null` senão, ou depois do
  /// [dispose]). Conta como uso no LRU.
  ChapterReading? peek(int spine) {
    if (_disposed) return null;
    final r = _entries.remove(spine);
    if (r != null) _entries[spine] = r;
    return r;
  }

  /// O texto de [spine]: do cache ou pedido à fonte (pedidos juntos do
  /// mesmo spine se fundem). Depois do [dispose], [BookClosedException].
  Future<ChapterReading> get(int spine) {
    if (_disposed) return Future.error(const BookClosedException());
    final cached = peek(spine);
    if (cached != null) return Future.value(cached);
    return _pending[spine] ??= _fetch(spine);
  }

  Future<ChapterReading> _fetch(int spine) async {
    try {
      final r = await _source.reading(spine);
      if (_disposed) throw const BookClosedException();
      _put(r);
      return r;
    } finally {
      _pending.remove(spine);
    }
  }

  void _put(ChapterReading r) {
    if (_disposed) return;
    final spine = r.spine;
    final old = _entries.remove(spine);
    _entries[spine] = r;
    while (_entries.length > _capacity) {
      _entries.remove(_entries.keys.first);
    }
    if (!identical(old, r)) _arrived.add(spine);
  }

  /// Para de ouvir a fonte e esvazia o cache (idempotente). Não descarta
  /// a fonte.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _entries.clear();
    unawaited(_subscription.cancel());
    unawaited(_arrived.close());
  }
}
