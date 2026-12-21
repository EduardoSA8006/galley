/// A `ChapterSource` dos testes de controller e widget (preflight A10):
/// o mesmo código do worker ([ChapterWorkerCore] sobre o
/// `ChapterPipeline`) e a mesma supervisão do `IsolateChapterSource`
/// (fila, rebaixamento, épocas, recuperação, `crashForTest`), sem isolate.
///
/// Construção: `InProcessChapterSource.start(book, preferences:,
/// environment:)` — a mesma forma do `IsolateChapterSource.spawn`, para
/// servir de `sourceFactory` nos testes.
library;

import 'dart:async';

import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:meta/meta.dart';

/// Fonte de capítulos no isolate atual (testes).
///
/// Como o worker, reabre o livro pela origem (`EpubBook.origin`, com os
/// limites da abertura); um livro sem origem (aberto por `fromSource`) é
/// usado direto e não é fechado no `dispose`. O livro do chamador nunca é
/// fechado.
final class InProcessChapterSource extends SupervisedChapterSource {
  InProcessChapterSource._(
    super.channel, {
    required super.spawn,
    required super.spineLength,
    required super.preferences,
    required super.environment,
    required super.chapterBytes,
    required super.clock,
    required super.deadlines,
    required super.debugBuild,
    required super.respawnWaits,
  });

  /// Abre a fonte sobre [book] com [preferences] e [environment]. O
  /// relógio, os prazos e o modo de depuração do vigia ([clock],
  /// [deadlines], [debugBuild]) só mudam nos testes.
  static Future<InProcessChapterSource> start(
    EpubBook book, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
    @visibleForTesting SupervisorClock clock = const SystemSupervisorClock(),
    @visibleForTesting WatchdogDeadlines deadlines = const WatchdogDeadlines(),
    @visibleForTesting bool? debugBuild,
    @visibleForTesting List<Duration> respawnWaits = kRespawnWaits,
  }) async {
    Future<WorkerChannel> spawn(
      ReaderPreferences p,
      StyleEnvironment e,
    ) async => _InProcessChannel(
      await ChapterWorkerCore.forBook(book, preferences: p, environment: e),
    );

    return InProcessChapterSource._(
      await spawn(preferences, environment),
      spawn: spawn,
      spineLength: book.spine.items.length,
      preferences: preferences,
      environment: environment,
      chapterBytes: spineContentSizes(book),
      clock: clock,
      deadlines: deadlines,
      debugBuild: debugBuild,
      respawnWaits: respawnWaits,
    );
  }
}

/// Um "worker" no isolate atual: atende pelo núcleo e simula a morte.
final class _InProcessChannel implements WorkerChannel {
  _InProcessChannel(this._core);

  final ChapterWorkerCore _core;
  void Function()? _onDeath;
  bool _dead = false;
  bool _closed = false;

  @override
  set onDeath(void Function() callback) => _onDeath = callback;

  @override
  Future<WorkerReply> execute(
    WorkerRequest request, {
    bool crash = false,
    bool hang = false,
  }) async {
    if (_dead || _closed) throw const WorkerDied();
    if (crash) {
      // Morre ao receber o pedido, como o isolate.
      await null;
      _die();
      throw const WorkerDied();
    }
    // Travado: nunca responde (o `kill` abandona este `Future`). Um laço
    // síncrono aqui travaria o isolate atual.
    if (hang) return Completer<WorkerReply>().future;
    final reply = await _core.execute(request);
    if (_dead || _closed) throw const WorkerDied();
    return reply;
  }

  @override
  void crash() => _die();

  @override
  void kill() {
    // Morta sem aviso: o `Future` do pedido em execução é abandonado (o
    // núcleo pode seguir até o fim, mas a resposta não sai daqui).
    if (_dead || _closed) return;
    _dead = true;
    unawaited(_core.close().catchError((Object _) {}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _core.close();
  }

  void _die() {
    if (_dead || _closed) return;
    _dead = true;
    unawaited(_core.close().catchError((Object _) {}));
    // Como o aviso de saída do isolate: assíncrono.
    scheduleMicrotask(() => _onDeath?.call());
  }
}
