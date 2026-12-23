/// O worker em isolate (spec §8.1, §8.14.1): um isolate de longa duração
/// por livro aberto, que reabre o EPUB, lê o XML, casa as folhas, calcula
/// o estilo e monta as caixas — nada disso no isolate raiz.
///
/// Protocolo: o livro vai uma vez (o caminho, se aberto de arquivo; senão
/// os bytes em pedaços de [kWorkerChunkBytes], um por evento, para a cópia
/// não caber num quadro só); os pedidos vão um de cada vez (a fila por
/// prioridade fica no raiz, em `SupervisedChapterSource`); as respostas
/// voltam copiadas pelo `SendPort`, os recursos por `TransferableTypedData`
/// e a `GalleyException` do worker como o próprio objeto.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/epub_origin.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:meta/meta.dart';

/// Tamanho de cada pedaço dos bytes do livro enviados ao worker.
const int kWorkerChunkBytes = 4 * 1024 * 1024;

/// Fonte de capítulos num isolate de longa duração (produção).
final class IsolateChapterSource extends SupervisedChapterSource {
  IsolateChapterSource._(
    _IsolateChannel super.channel, {
    required super.spawn,
    required super.spineLength,
    required super.preferences,
    required super.environment,
    required super.chapterBytes,
    required super.clock,
    required super.deadlines,
    required super.debugBuild,
    required super.respawnWaits,
  }) : _last = channel;

  /// Cria o worker de [book] com [preferences] e [environment] e espera
  /// ele ficar pronto. Lança a `GalleyException` da reabertura, se houver.
  /// O relógio, os prazos e o modo de depuração do vigia ([clock],
  /// [deadlines], [debugBuild]) só mudam nos testes.
  static Future<IsolateChapterSource> spawn(
    EpubBook book, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
    @visibleForTesting SupervisorClock clock = const SystemSupervisorClock(),
    @visibleForTesting WatchdogDeadlines deadlines = const WatchdogDeadlines(),
    @visibleForTesting bool? debugBuild,
    @visibleForTesting List<Duration> respawnWaits = kRespawnWaits,
  }) async {
    late IsolateChapterSource source;
    Future<WorkerChannel> respawn(
      ReaderPreferences p,
      StyleEnvironment e,
    ) async {
      final channel = await _IsolateChannel.spawn(book, p, e);
      source._last = channel;
      return channel;
    }

    // Antes do isolate: o livro do chamador está aberto agora.
    final chapterBytes = spineContentSizes(book);
    final first = await _IsolateChannel.spawn(book, preferences, environment);
    return source = IsolateChapterSource._(
      first,
      spawn: respawn,
      spineLength: book.spine.items.length,
      preferences: preferences,
      environment: environment,
      chapterBytes: chapterBytes,
      clock: clock,
      deadlines: deadlines,
      debugBuild: debugBuild,
      respawnWaits: respawnWaits,
    );
  }

  /// O último worker criado.
  _IsolateChannel _last;

  /// Completa quando o isolate do último worker criado sai (`onExit`).
  @visibleForTesting
  Future<void> get debugWorkerExited => _last._exited.future;

  /// Pedaços de bytes do livro enviados ao último worker criado (0 quando
  /// foi só o caminho).
  @visibleForTesting
  int get debugChunksSent => _last.chunksSent;
}

// ------------------------------------------------------------ mensagens

/// Primeira mensagem ao isolate.
final class _Init {
  const _Init({
    required this.replies,
    required this.path,
    required this.totalBytes,
    required this.limits,
    required this.preferences,
    required this.environment,
  });

  final SendPort replies;

  /// Caminho do arquivo, ou `null` (os bytes vêm em pedaços).
  final String? path;

  final int totalBytes;
  final ZipLimits limits;
  final ReaderPreferences preferences;
  final StyleEnvironment environment;
}

/// O worker abriu o livro e está pronto.
final class _Ready {
  const _Ready();
}

/// O worker não conseguiu reabrir o livro.
final class _InitFailed {
  const _InitFailed(this.error);

  final GalleyException error;
}

/// Um pedido numerado.
final class _Call {
  const _Call(this.id, this.request, {required this.crash, required this.hang});

  final int id;
  final WorkerRequest request;

  /// Morrer ao receber (teste).
  final bool crash;

  /// Travar num laço síncrono ao receber (teste).
  final bool hang;
}

/// A resposta a [id]; os bytes de recurso vão em [bytes], sem cópia.
final class _Answer {
  const _Answer(this.id, this.reply, this.bytes);

  final int id;
  final WorkerReply reply;
  final TransferableTypedData? bytes;
}

// ----------------------------------------------------------- lado raiz

final class _IsolateChannel implements WorkerChannel {
  _IsolateChannel._(this._isolate, this._replies, this._exit, this._send)
    : chunksSent = 0;

  /// Cria o isolate, manda o livro e espera o `_Ready`.
  static Future<_IsolateChannel> spawn(
    EpubBook book,
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) async {
    final origin = book.origin;
    final String? path;
    final Uint8List? bytes;
    final ZipLimits limits;
    switch (origin) {
      case EpubFileOrigin():
        path = origin.path;
        bytes = null;
        limits = origin.limits;
      case EpubBytesOrigin():
        path = null;
        bytes = origin.bytes;
        limits = origin.limits;
      case null:
        path = null;
        bytes = await book.readAllBytes();
        limits = const ZipLimits();
    }
    final replies = ReceivePort('galley-worker');
    final exit = ReceivePort('galley-worker-exit');
    final inbox = StreamIterator<Object?>(replies);
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _workerMain,
        _Init(
          replies: replies.sendPort,
          path: path,
          totalBytes: bytes?.length ?? 0,
          limits: limits,
          preferences: preferences,
          environment: environment,
        ),
        onExit: exit.sendPort,
        debugName: 'galley-chapter-worker',
      );
      final died = Completer<void>();
      final exitSub = exit.listen((_) {
        if (!died.isCompleted) died.complete();
      });
      Future<Object?> next() async {
        final got = await Future.any<bool>([
          inbox.moveNext(),
          died.future.then((_) => false),
        ]);
        if (!got) throw const WorkerDied();
        return inbox.current;
      }

      final send = await next() as SendPort;
      var chunks = 0;
      if (bytes != null) {
        for (var at = 0; at < bytes.length; at += kWorkerChunkBytes) {
          final end = at + kWorkerChunkBytes < bytes.length
              ? at + kWorkerChunkBytes
              : bytes.length;
          send.send(
            TransferableTypedData.fromList([
              Uint8List.sublistView(bytes, at, end),
            ]),
          );
          chunks++;
          // Um pedaço por evento: o raiz volta ao laço entre as cópias.
          await Future<void>.delayed(Duration.zero);
        }
      }
      final ready = await next();
      if (ready is _InitFailed) throw ready.error;
      final channel = _IsolateChannel._(isolate, replies, exit, send)
        ..chunksSent = chunks;
      exitSub.onData((_) {
        if (!channel._exited.isCompleted) channel._exited.complete();
        channel._exit.close();
        channel._die();
      });
      // Morreu logo depois do `_Ready`: o primeiro pedido já falha (e a
      // supervisão trata a queda por ele).
      if (died.isCompleted) {
        channel._exited.complete();
        channel._die();
      }
      channel._listen(inbox);
      return channel;
    } catch (e) {
      isolate?.kill(priority: Isolate.immediate);
      replies.close();
      exit.close();
      if (e is GalleyException) rethrow;
      throw WorkerFailedException('The chapter worker failed to start ($e).');
    }
  }

  final Isolate _isolate;
  final ReceivePort _replies;
  final ReceivePort _exit;
  final SendPort _send;

  /// Pedaços de bytes enviados na criação.
  int chunksSent;

  void Function()? _onDeath;
  final Completer<void> _exited = Completer<void>();
  final Map<int, Completer<WorkerReply>> _pending = {};
  int _nextId = 0;
  bool _dead = false;
  bool _closed = false;

  void _listen(StreamIterator<Object?> inbox) {
    () async {
      while (await inbox.moveNext()) {
        final message = inbox.current;
        if (message is! _Answer) continue;
        final completer = _pending.remove(message.id);
        if (completer == null) continue;
        final bytes = message.bytes;
        completer.complete(
          bytes == null
              ? message.reply
              : message.reply.withValue(bytes.materialize().asUint8List()),
        );
      }
    }();
  }

  @override
  set onDeath(void Function() callback) => _onDeath = callback;

  @override
  Future<WorkerReply> execute(
    WorkerRequest request, {
    bool crash = false,
    bool hang = false,
  }) {
    if (_dead || _closed) return Future.error(const WorkerDied());
    final id = _nextId++;
    final completer = Completer<WorkerReply>();
    _pending[id] = completer;
    _send.send(_Call(id, request, crash: crash, hang: hang));
    return completer.future;
  }

  @override
  void crash() => _isolate.kill(priority: Isolate.immediate);

  @override
  void kill() {
    if (_dead || _closed) return;
    // Morto sem `onDeath` (quem mata trata a queda). O aviso de saída
    // ainda chega e completa `_exited`; o `_die` dele não faz nada.
    _dead = true;
    _isolate.kill(priority: Isolate.immediate);
    _replies.close();
    _failPending();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _isolate.kill(priority: Isolate.immediate);
    _failPending();
    _replies.close();
    // A porta de saída fecha quando o aviso de saída chega.
  }

  void _die() {
    if (_dead || _closed) return;
    _dead = true;
    _replies.close();
    _exit.close();
    _onDeath?.call();
    _failPending();
  }

  void _failPending() {
    final pending = List.of(_pending.values);
    _pending.clear();
    for (final c in pending) {
      c.completeError(const WorkerDied());
    }
  }
}

// --------------------------------------------------------- lado worker

Future<void> _workerMain(_Init init) async {
  final port = ReceivePort();
  init.replies.send(port.sendPort);
  final inbox = StreamIterator<Object?>(port);
  final EpubOrigin origin;
  final path = init.path;
  if (path != null) {
    origin = EpubFileOrigin(path, limits: init.limits);
  } else {
    final bytes = Uint8List(init.totalBytes);
    var at = 0;
    while (at < bytes.length && await inbox.moveNext()) {
      final chunk = (inbox.current! as TransferableTypedData)
          .materialize()
          .asUint8List();
      bytes.setRange(at, at + chunk.length, chunk);
      at += chunk.length;
    }
    origin = EpubBytesOrigin(bytes, limits: init.limits);
  }

  final ChapterWorkerCore core;
  try {
    final sink = ChapterWorkerCore.newSink();
    core = await ChapterWorkerCore.forOwnBook(
      await reopenBook(origin, sink),
      sink,
      preferences: init.preferences,
      environment: init.environment,
    );
  } on GalleyException catch (e) {
    init.replies.send(_InitFailed(e));
    port.close();
    return;
  }
  init.replies.send(const _Ready());

  while (await inbox.moveNext()) {
    final call = inbox.current;
    if (call is! _Call) continue;
    if (call.crash) Isolate.exit();
    if (call.hang) _spin();
    final reply = await core.execute(call.request);
    final value = reply.value;
    if (value is Uint8List) {
      init.replies.send(
        _Answer(
          call.id,
          reply.withValue(null),
          TransferableTypedData.fromList([value]),
        ),
      );
    } else {
      init.replies.send(_Answer(call.id, reply, null));
    }
  }
}

/// Laço síncrono sem fim (teste): o isolate não volta ao laço de eventos,
/// e só o `Isolate.kill` do vigia o interrompe.
Never _spin() {
  while (true) {}
}
