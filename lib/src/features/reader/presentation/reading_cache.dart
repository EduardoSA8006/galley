/// O texto de leitura dos capítulos no raiz (SP7 7a, Task 10): o que
/// marcações, seleção e notas consultam sem ir ao worker a cada pintura.
library;

import 'dart:async';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';

/// Acesso do leitor ao texto de leitura dos capítulos, sobre o cache da
/// própria [ChapterSource] (o LRU do raiz, com a janela do worker, que
/// deixa de servir um texto depois de um `restyle` até o worker conferi-lo):
/// não guarda texto próprio, então nunca serve um texto velho.
///
/// [arrived] emite o spine quando um texto dele entra ou muda (cada
/// capítulo paginado, por [ChapterSource.readings], e cada [get] que foi
/// ao worker); o mesmo objeto de novo não emite.
final class ReadingCache {
  /// Acesso sobre [source].
  ReadingCache(this._source) {
    _subscription = _source.readings.listen(_announce);
  }

  final ChapterSource _source;
  late final StreamSubscription<ChapterReading> _subscription;

  /// O último texto anunciado por spine (sem segurar o texto).
  final Map<int, WeakReference<ChapterReading>> _announced = {};
  final Map<int, Future<ChapterReading>> _pending = {};
  final StreamController<int> _arrived = StreamController<int>.broadcast();
  bool _disposed = false;

  /// Os spines cujo texto entrou ou mudou.
  Stream<int> get arrived => _arrived.stream;

  /// O texto de [spine] se a fonte o tem conferido no raiz (`null` senão,
  /// ou depois do [dispose]). Síncrono.
  ChapterReading? peek(int spine) {
    if (_disposed) return null;
    return _source.peekReading(spine);
  }

  /// O texto de [spine]: do cache da fonte ou pedido ao worker (pedidos
  /// juntos do mesmo spine se fundem). Depois do [dispose],
  /// [BookClosedException].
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
      _announce(r);
      return r;
    } finally {
      _pending.remove(spine);
    }
  }

  void _announce(ChapterReading r) {
    if (_disposed) return;
    final spine = r.spine;
    if (identical(_announced[spine]?.target, r)) return;
    _announced[spine] = WeakReference(r);
    _arrived.add(spine);
  }

  /// Para de ouvir a fonte (idempotente). Não descarta a fonte.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _announced.clear();
    unawaited(_subscription.cancel());
    unawaited(_arrived.close());
  }
}
