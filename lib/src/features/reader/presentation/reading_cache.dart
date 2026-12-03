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
/// [peek] pode ser `null` para um capítulo que já veio: depois de um
/// `restyle` de métricas (fonte, tamanho, área), até o worker reconferir o
/// texto (um [get], ou o capítulo paginado de novo). Um `restyle` só de
/// cor não o invalida.
///
/// [arrived] emite o spine quando um texto dele entra ou muda (cada
/// capítulo paginado, por [ChapterSource.readings]) e a cada [get] que foi
/// ao worker, mesmo com o mesmo objeto (o [peek] dele estava nulo: quem
/// pinta por [peek] precisa repintar); o mesmo objeto de novo por
/// [ChapterSource.readings] não emite.
final class ReadingCache {
  /// Acesso sobre [source].
  ReadingCache(this._source) {
    _subscription = _source.readings.listen(_announce);
  }

  final ChapterSource _source;
  late final StreamSubscription<ChapterReading> _subscription;

  /// O último texto anunciado por spine (sem segurar o texto).
  final Map<int, WeakReference<ChapterReading>> _announced = {};
  final Map<int, ({Future<ChapterReading> future, ChapterPriority priority})>
  _pending = {};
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
  /// [BookClosedException]. [priority] é a do pedido ao worker (um gesto do
  /// usuário pede em primeiro plano); um pedido mais urgente que o que já
  /// espera vai ao worker com a prioridade dele.
  Future<ChapterReading> get(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) {
    if (_disposed) return Future.error(const BookClosedException());
    final cached = peek(spine);
    if (cached != null) return Future.value(cached);
    final pending = _pending[spine];
    if (pending != null && pending.priority.index <= priority.index) {
      return pending.future;
    }
    // Sai da espera ao terminar, só se ainda é a entrada dela (um pedido
    // mais urgente pode tê-la trocado, e outro entrado depois).
    late final Future<ChapterReading> future;
    future = _fetch(spine, priority).whenComplete(() {
      if (identical(_pending[spine]?.future, future)) _pending.remove(spine);
    });
    _pending[spine] = (future: future, priority: priority);
    return future;
  }

  Future<ChapterReading> _fetch(int spine, ChapterPriority priority) async {
    final r = await _source.reading(spine, priority: priority);
    if (_disposed) throw const BookClosedException();
    // O peek estava nulo: avisa mesmo com o mesmo objeto.
    _announce(r, force: true);
    return r;
  }

  void _announce(ChapterReading r, {bool force = false}) {
    if (_disposed) return;
    final spine = r.spine;
    if (!force && identical(_announced[spine]?.target, r)) return;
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
