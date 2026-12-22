/// Worker com falhas programadas (testes do vigia e das quedas): atende
/// pelo `ChapterWorkerCore` real, no isolate atual, e aplica o [FaultPlan]
/// pelo capítulo de cada pedido (`requestSpine`).
library;

import 'dart:async';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import 'manual_supervisor_clock.dart';

/// As falhas programadas, compartilhadas entre as encarnações do worker.
final class FaultPlan {
  final Map<int, int> _hangs = {};
  final Map<int, int> _crashes = {};
  final Map<int, Duration> _slow = {};
  final Map<int, int> _stalls = {};
  final Map<int, Duration> _stallFor = {};
  int _hangsWithoutChapter = 0;
  int _spawnFailures = 0;

  /// Todo pedido que lê um destes caminhos (tamanhos de imagens, recurso ou
  /// digest) derruba o worker.
  final Set<String> killerPaths = {};

  bool _kills(WorkerRequest request) => switch (request) {
    ImageSizesRequest(:final paths) => paths.any(killerPaths.contains),
    ResourceRequest(:final path) ||
    DigestRequest(:final path) => killerPaths.contains(path),
    _ => false,
  };

  /// As preferências com que cada encarnação nasceu, em ordem.
  final List<ReaderPreferences> spawnPreferences = [];

  /// Tentativas de criar uma encarnação (a primeira inclusa, as que
  /// falham também).
  int get spawns => _spawns;
  int _spawns = 0;

  /// Para cada tentativa de recriação, o tempo do relógio manual entre a
  /// última morte e a tentativa.
  final List<Duration> spawnWaits = [];

  Duration? _lastDeath;

  /// Os próximos [times] pedidos de [spine] nunca respondem.
  void hangOn(int spine, {int times = 1 << 30}) => _hangs[spine] = times;

  /// Os próximos [times] pedidos sem capítulo (`requestSpine` nulo:
  /// `Restyle`, `ImageSizes`, `Resource`, `Digest`, `Flush`) nunca
  /// respondem.
  void hangWithoutChapter({int times = 1 << 30}) =>
      _hangsWithoutChapter = times;

  /// Os próximos [times] pedidos de [spine] calculam a resposta e só a
  /// entregam quando o relógio manual anda [d], **mesmo que a encarnação
  /// tenha sido morta** nesse meio-tempo (resposta já a caminho).
  void stallOn(int spine, Duration d, {int times = 1}) {
    _stalls[spine] = times;
    _stallFor[spine] = d;
  }

  /// As próximas [times] tentativas de recriar o worker falham.
  void failSpawns(int times) => _spawnFailures = times;

  /// Os próximos [times] pedidos de [spine] derrubam o worker ao chegar.
  void crashOn(int spine, {required int times}) => _crashes[spine] = times;

  /// Todo pedido de [spine] (não só o próximo) responde só quando o
  /// relógio manual anda [d] desde o envio. Com
  /// `ManualSupervisorClock.advanceAsync`, a resposta chega à supervisão
  /// antes de um prazo que vença depois dela no mesmo avanço.
  void slowOn(int spine, Duration d) => _slow[spine] = d;

  bool _takeHangWithoutChapter() {
    if (_hangsWithoutChapter <= 0) return false;
    _hangsWithoutChapter--;
    return true;
  }

  bool _take(Map<int, int> counts, int? spine) {
    if (spine == null) return false;
    final left = counts[spine] ?? 0;
    if (left <= 0) return false;
    counts[spine] = left - 1;
    return true;
  }
}

/// Um `SupervisedChapterSource` sobre o worker com falhas de [FaultPlan].
final class FaultChapterSource extends SupervisedChapterSource {
  FaultChapterSource._(
    super.channel, {
    required super.spawn,
    required super.spineLength,
    required super.chapterBytes,
    required super.clock,
    required super.deadlines,
    required super.debugBuild,
  }) : super(
         preferences: ReaderPreferences.none,
         environment: kLayoutTestEnvironment,
       );

  /// Abre a fonte sobre [book]; [chapterBytes] substitui os tamanhos
  /// declarados no zip (para simular capítulos grandes).
  static Future<FaultChapterSource> open(
    EpubBook book,
    FaultPlan plan,
    ManualSupervisorClock clock, {
    List<int>? chapterBytes,
    WatchdogDeadlines deadlines = const WatchdogDeadlines(),
    bool debugBuild = false,
  }) async {
    Future<WorkerChannel> spawn(ReaderPreferences p, StyleEnvironment e) async {
      final last = plan._lastDeath;
      if (plan._spawns > 0 && last != null) {
        plan.spawnWaits.add(clock.now - last);
      }
      plan._spawns++;
      if (plan._spawnFailures > 0) {
        plan._spawnFailures--;
        throw WorkerFailedException('recriação recusada pelo plano');
      }
      plan.spawnPreferences.add(p);
      return _FaultChannel(
        await ChapterWorkerCore.forBook(book, preferences: p, environment: e),
        plan,
        clock,
      );
    }

    return FaultChapterSource._(
      await spawn(ReaderPreferences.none, kLayoutTestEnvironment),
      spawn: spawn,
      spineLength: book.spine.items.length,
      chapterBytes: chapterBytes ?? spineContentSizes(book),
      clock: clock,
      deadlines: deadlines,
      debugBuild: debugBuild,
    );
  }
}

final class _FaultChannel implements WorkerChannel {
  _FaultChannel(this._core, this._plan, this._clock);

  final ChapterWorkerCore _core;
  final FaultPlan _plan;
  final ManualSupervisorClock _clock;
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
    final spine = requestSpine(request);
    if (crash || _plan._kills(request) || _plan._take(_plan._crashes, spine)) {
      await null;
      _die(notify: true);
      throw const WorkerDied();
    }
    final hangs =
        hang ||
        _plan._take(_plan._hangs, spine) ||
        (spine == null && _plan._takeHangWithoutChapter());
    if (hangs) {
      // Travado: nunca responde (o `kill` abandona este `Future`).
      return Completer<WorkerReply>().future;
    }
    if (_plan._take(_plan._stalls, spine)) {
      final reply = await _core.execute(request);
      final waited = Completer<void>();
      _clock.timer(_plan._stallFor[spine]!, waited.complete);
      await waited.future;
      return reply;
    }
    final slow = spine == null ? null : _plan._slow[spine];
    if (slow != null) {
      final waited = Completer<void>();
      _clock.timer(slow, waited.complete);
      await waited.future;
    }
    if (_dead || _closed) throw const WorkerDied();
    final reply = await _core.execute(request);
    if (_dead || _closed) throw const WorkerDied();
    return reply;
  }

  @override
  void crash() => _die(notify: true);

  @override
  void kill() => _die(notify: false);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _core.close();
  }

  void _die({required bool notify}) {
    if (_dead || _closed) return;
    _dead = true;
    _plan._lastDeath = _clock.now;
    unawaited(_core.close().catchError((Object _) {}));
    if (notify) scheduleMicrotask(() => _onDeath?.call());
  }
}
