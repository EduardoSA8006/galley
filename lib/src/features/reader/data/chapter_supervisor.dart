/// A supervisão comum das implementações de `ChapterSource` (spec §8.14.1,
/// preflight A10): fila por prioridade, rebaixamento por `focus`, épocas e
/// representantes de estilo, deduplicação de diagnósticos, recuperação de
/// queda do worker e `dispose`. As implementações só dizem como criar um
/// worker ([WorkerChannel]): num isolate (`IsolateChapterSource`) ou no
/// mesmo isolate (`InProcessChapterSource`, dos testes).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:meta/meta.dart';

/// O worker morreu (sinal interno entre o canal e a supervisão; nunca sai
/// da `ChapterSource`).
final class WorkerDied implements Exception {
  /// Cria o sinal.
  const WorkerDied();
}

/// Uma encarnação do worker. Atende um pedido de cada vez.
abstract interface class WorkerChannel {
  /// Atende [request]. Se o worker morrer antes de responder, o `Future`
  /// falha com [WorkerDied] (e [onDeath] é chamado). Com [crash], o worker
  /// morre ao receber o pedido (queda de teste durante um pedido); com
  /// [hang], trava ao receber e nunca responde (só o [kill] o tira dali).
  Future<WorkerReply> execute(
    WorkerRequest request, {
    bool crash = false,
    bool hang = false,
  });

  /// Chamado uma vez quando o worker morre sem [close] (com ou sem pedido
  /// em execução).
  set onDeath(void Function() callback);

  /// Derruba o worker agora (queda ociosa de teste).
  void crash();

  /// Mata o worker já (o prazo do pedido estourou), mesmo no meio de um
  /// laço síncrono. Não chama [onDeath]: quem mata trata a queda. O
  /// pedido em execução não responde mais.
  void kill();

  /// Encerra o worker (sem [onDeath]).
  Future<void> close();
}

/// Quedas atribuídas a um capítulo (de qualquer tipo de pedido, somadas)
/// que o deixam indisponível na sessão.
const int kChapterDeathLimit = 2;

/// Quedas sem culpado (ociosa, pedido sem capítulo, falha ao recriar) que a
/// sessão aguenta; a seguinte encerra o leitor.
const int kSessionDeathBudget = 4;

/// A espera antes de cada recriação por queda sem culpado, na ordem.
const List<Duration> kRespawnWaits = [
  Duration.zero,
  Duration(milliseconds: 250),
  Duration(seconds: 1),
  Duration(seconds: 2),
];

/// Capítulos indisponíveis que fazem o livro ser tratado como tóxico (o
/// leitor falha).
const int kPoisonedChapterLimit = 12;

/// Cria um worker com [preferences] e [environment].
typedef WorkerSpawner = Future<WorkerChannel> Function(
  ReaderPreferences preferences,
  StyleEnvironment environment,
);

enum _State { running, restarting, failed, disposed }

/// Um pedido na fila.
final class _Job {
  _Job(this.request, this.priority, this.queuedAt, {this.chapterSpine});

  final WorkerRequest request;
  ChapterPriority priority;

  /// Quando entrou na fila e quando foi enviado (µs do relógio da
  /// supervisão).
  final int queuedAt;
  int sentAt = 0;

  /// O capítulo de um pedido `chapter` (os que `focus` rebaixa).
  final int? chapterSpine;

  /// Já repetido depois de uma queda atribuída (não se repete de novo).
  bool retried = false;

  /// O texto de leitura que o raiz tinha ao enviar o pedido (o que vale se
  /// o worker responde "versão já conhecida").
  ChapterReading? knownReading;

  final Completer<Object?> completer = Completer<Object?>();

  void fail(Object error) {
    if (!completer.isCompleted) completer.completeError(error);
  }
}

/// A `ChapterSource` supervisionada: tudo menos o transporte.
///
/// Vigia: cada pedido enviado ganha um prazo (`WatchdogDeadlines`, desde o
/// envio). Se estoura, sai `reader.workerTimedOut`, o worker é morto
/// (`WorkerChannel.kill`) e conta como queda durante o pedido.
///
/// Quedas: todo worker que morre é recriado e os pendentes seguem no
/// novo; o `reader.workerRestarted` sai quando o novo nasce (uma vez por
/// queda, nunca se a supervisão falha antes). A queda é de um de dois tipos:
/// - **atribuída** ao capítulo (`requestSpine`) do pedido em voo (o worker
///   sai durante ele, o prazo estoura ou o `execute` falha com
///   `WorkerDied`). Na 1ª queda do capítulo, o pedido é repetido uma vez, à
///   frente da sua fila, no worker novo, sem espera. Na
///   [kChapterDeathLimit]ª (somando todos os tipos de pedido do capítulo),
///   o capítulo fica indisponível na sessão (`restyle` não limpa) e o
///   pedido falha com `WorkerFailedException('capítulo N indisponível',
///   fatal: false)`; o que dele já estava na fila não vai ao worker. Não
///   gasta o orçamento da sessão;
/// - **sem culpado** (queda ociosa, pedido sem capítulo, falha ao recriar):
///   gasta o orçamento da sessão ([kSessionDeathBudget]), com a espera de
///   [kRespawnWaits] antes de cada recriação. O pedido sem capítulo em voo
///   falha com `fatal: false`.
///
/// Acima do orçamento, ou com [kPoisonedChapterLimit] capítulos
/// indisponíveis (livro tóxico), sai `reader.workerFailed` e todos os
/// pendentes e futuros falham com `WorkerFailedException(fatal: true)`.
/// Uma resposta GalleyException ou um erro interno respondido não é queda:
/// só o pedido falha. A exceção é a `ArchiveLimitExceededException` num
/// pedido com capítulo (teto de tamanho ou de nós do `ZipLimits`): também
/// não é queda, mas o capítulo fica indisponível na hora.
abstract class SupervisedChapterSource implements ChapterSource {
  /// Supervisiona [channel] (o primeiro worker, já pronto); [spawn] cria
  /// o substituto. [spineLength] é o tamanho do spine do livro e
  /// [chapterBytes], o tamanho do XHTML de cada item dele
  /// (`spineContentSizes`), que dá o prazo de cada pedido ([deadlines],
  /// medido por [clock]; ×4 com [debugBuild], que por padrão segue os
  /// asserts).
  SupervisedChapterSource(
    WorkerChannel channel, {
    required this._spawn,
    required this._spineLength,
    required this._preferences,
    required this._environment,
    required List<int> chapterBytes,
    SupervisorClock clock = const SystemSupervisorClock(),
    this._deadlines = const WatchdogDeadlines(),
    bool? debugBuild,
    List<Duration> respawnWaits = kRespawnWaits,
  }) : assert(
         respawnWaits.length == kSessionDeathBudget,
         'uma espera por queda sem culpado do orçamento',
       ),
       _respawnWaits = respawnWaits,
       _channel = channel,
       _chapterBytes = List.unmodifiable(chapterBytes),
       _watchClock = clock,
       _debugBuild = debugBuild ?? isDebugBuild {
    _attach(channel);
  }

  final WorkerSpawner _spawn;
  final int _spineLength;

  /// Tamanho do XHTML de cada item do spine (o prazo cresce com ele).
  final List<int> _chapterBytes;
  final SupervisorClock _watchClock;
  final WatchdogDeadlines _deadlines;
  final bool _debugBuild;

  /// A espera antes de cada recriação sem culpado ([kRespawnWaits]; os
  /// testes de contrato com relógio real usam zeros).
  final List<Duration> _respawnWaits;

  /// Quedas atribuídas por capítulo e quedas sem culpado da sessão.
  final Map<int, int> _chapterDeaths = {};
  int _sessionDeaths = 0;

  /// A espera da próxima recriação (`null` fora dela).
  Timer? _respawnTimer;

  /// O prazo do pedido em execução (`null` sem pedido em voo).
  Timer? _deadline;
  WorkerChannel _channel;
  _State _state = _State.running;

  /// Preferências e ambiente do último `restyle` atendido (o worker
  /// recriado nasce com eles).
  ReaderPreferences _preferences;
  StyleEnvironment _environment;

  final List<ListQueue<_Job>> _queues = [
    for (final _ in ChapterPriority.values) ListQueue<_Job>(),
  ];
  _Job? _current;
  final Stopwatch _sent = Stopwatch();
  bool _crashNext = false;
  bool _hangNext = false;

  /// Relógio da espera na fila ([ChapterTiming.queueMicros]).
  final Stopwatch _clock = Stopwatch()..start();

  /// Chamado com cada pedido enviado ao worker, no envio (só testes).
  @visibleForTesting
  void Function(WorkerRequest request)? onSendForTest;

  /// Buscas vivas (o `token` de cada): a resposta de uma busca cancelada
  /// é descartada.
  final Set<int> _liveSearches = {};
  int _nextSearchToken = 1;

  /// Lotes de citações vivos (o `token` de cada): a resposta de um lote
  /// cancelado é descartada.
  final Set<int> _liveQuotes = {};
  int _nextQuoteToken = 1;

  /// O conjunto de citações que o worker atual guarda (ver
  /// `QuoteRequest.set`; `null` = nenhum): os pedidos dele vão sem as
  /// consultas. Esquecido quando o worker cai.
  int? _workerQuoteSet;
  int _nextQuoteSet = 1;

  int _nextEpoch = 1;

  /// Representantes de cada época viva: época → (capítulo, representantes).
  final Map<int, (int, StyleRepresentatives)> _epochs = {};

  final Set<Diagnostic> _seen = {};
  final StreamController<Diagnostic> _diagnostics =
      StreamController<Diagnostic>.broadcast(sync: true);
  final StreamController<ChapterTiming> _timings =
      StreamController<ChapterTiming>.broadcast(sync: true);

  /// Textos de leitura recebidos, do menos ao mais recente (LRU com a
  /// janela do worker): o que volta, sem cópia, enquanto o worker diz que
  /// a versão não mudou.
  final LinkedHashMap<int, _CachedReading> _readingCache = LinkedHashMap();
  final StreamController<ChapterReading> _readings =
      StreamController<ChapterReading>.broadcast(sync: true);
  final StreamController<TocPlaces> _tocPlaces =
      StreamController<TocPlaces>.broadcast(sync: true);

  @override
  Stream<Diagnostic> get diagnostics => _diagnostics.stream;

  @override
  Stream<ChapterReading> get readings => _readings.stream;

  @override
  Stream<TocPlaces> get tocPlaces => _tocPlaces.stream;

  /// Se a supervisão falhou de vez (`reader.workerFailed`).
  @visibleForTesting
  bool get debugFailed => _state == _State.failed;

  /// Capítulos indisponíveis na sessão (cópia).
  @visibleForTesting
  Set<int> get debugPoisoned => Set.of(_poisoned);

  /// Se o capítulo [spine] está indisponível na sessão (caiu
  /// [kChapterDeathLimit] vezes).
  @internal
  bool isUnavailable(int spine) => _poisoned.contains(spine);

  final Set<int> _poisoned = {};

  /// Pedidos enviados ao worker desde a criação (depuração e testes).
  @visibleForTesting
  int get requestsSent => _requestsSent;
  int _requestsSent = 0;

  /// Estatísticas de capítulo entregues pelo worker desde a criação
  /// (depuração; o benchmark da Task 24 espera por `spine.length`).
  @internal
  int get statsDelivered => _statsDelivered;
  int _statsDelivered = 0;

  /// Tempos de cada capítulo entregue (depuração; benchmark da Task 24).
  @internal
  Stream<ChapterTiming> get timings => _timings.stream;

  /// Épocas cujos representantes estão guardados.
  @visibleForTesting
  int get liveEpochs => _epochs.length;

  /// Pedidos na fila (fora o em execução).
  @visibleForTesting
  int get queuedRequests => _queues.fold(0, (n, q) => n + q.length);

  /// Pausa o vigia enquanto o app está oculto (fora de `resumed`): o SO
  /// pode congelar o processo, e o prazo não pode estourar em falso.
  /// Idempotente.
  ///
  /// Pausado, nenhum prazo é armado nem corre: o do pedido em voo é
  /// desarmado, e um pedido enviado durante a pausa segue sem prazo. A
  /// espera de recriação depois de uma queda também fica retida, mesmo a
  /// de zero: nenhum isolate novo nasce com o app oculto, que o SO pode
  /// congelar no meio, e o `reader.workerRestarted` só sai quando ele
  /// nasce, depois da volta. Uma recriação já em curso na pausa termina
  /// (não há como interrompê-la); os pedidos dela seguem sem prazo até a
  /// volta. Ver [resumeWatchdog].
  @internal
  void pauseWatchdog() {
    if (_watchPaused) return;
    _watchPaused = true;
    _disarm();
    final timer = _respawnTimer;
    if (timer != null) {
      timer.cancel();
      _respawnTimer = null;
      _heldRespawn = _respawnWait;
    }
  }

  /// Retoma o vigia na volta do app: o pedido em voo ganha o prazo cheio
  /// de novo, e uma espera de recriação retida recomeça cheia.
  /// Idempotente.
  @internal
  void resumeWatchdog() {
    if (!_watchPaused) return;
    _watchPaused = false;
    final held = _heldRespawn;
    _heldRespawn = null;
    if (held != null && _state == _State.restarting) {
      _respawn(held);
      return;
    }
    final job = _current;
    if (job != null && _state == _State.running && _deadline == null) {
      _arm(_channel, job);
    }
  }

  /// Se o vigia está pausado ([pauseWatchdog]).
  @visibleForTesting
  bool get debugWatchdogPaused => _watchPaused;

  bool _watchPaused = false;

  /// A espera de recriação retida pela pausa (`null` sem nenhuma).
  Duration? _heldRespawn;

  /// A espera do `_respawnTimer` armado (retida inteira na pausa).
  Duration _respawnWait = Duration.zero;

  /// Esquece os representantes da época [styleEpoch] (as páginas postas
  /// com ela saíram de uso); um `colors` dela passa a lançar `StateError`.
  @internal
  void release(int styleEpoch) => _epochs.remove(styleEpoch);

  /// Derruba o worker: com [duringRequest], ao receber o próximo pedido
  /// (que falha com `fatal: false` na primeira queda); senão, agora (queda
  /// ociosa).
  @visibleForTesting
  void crashForTest({bool duringRequest = false}) {
    if (_state != _State.running) return;
    if (duringRequest) {
      _crashNext = true;
    } else {
      // A supervisão já trata a queda (o aviso do canal chega depois e é
      // ignorado): um pedido feito logo em seguida vai ao worker novo.
      final channel = _channel..crash();
      _onDeath(channel);
    }
  }

  /// Trava o worker ao receber o próximo pedido (no isolate, um
  /// `while (true) {}`): só o vigia, pelo prazo, derruba o worker.
  @visibleForTesting
  void hangForTest() {
    if (_state != _State.running) return;
    _hangNext = true;
  }

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    final epoch = _nextEpoch++;
    final value = await _submit(
      ChapterRequest(spine, epoch),
      priority,
      chapterSpine: spine,
    );
    return (value! as PipelineChapter).input;
  }

  @override
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  }) async {
    final cached = peekReading(spine);
    if (cached != null) return cached;
    return (await _submit(ReadingRequest(spine), priority))! as ChapterReading;
  }

  @override
  ChapterReading? peekReading(int spine) {
    if (_state != _State.running && _state != _State.restarting) return null;
    final cached = _readingCache[spine];
    if (cached == null || !cached.verified) return null;
    _readingCache
      ..remove(spine)
      ..[spine] = cached;
    return cached.reading;
  }

  @override
  Future<NoteFragment?> noteFragment(
    int spine,
    int callElement, {
    required bool callSuperscript,
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    final value = await _submit(
      NoteFragmentRequest(
        spine,
        callElement,
        callSuperscript: callSuperscript,
        epoch: _nextEpoch++,
      ),
      priority,
    );
    return (value as PipelineNote?)?.fragment;
  }

  @override
  Future<ChapterInput?> tableFragment(
    int spine,
    int tableElement, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    final value = await _submit(
      TableFragmentRequest(spine, tableElement, epoch: _nextEpoch++),
      priority,
    );
    return (value as PipelineTable?)?.input;
  }

  @override
  void focus(Set<int> spines) {
    final target = _queues[ChapterPriority.target.index];
    final demoted = <_Job>[];
    target.removeWhere((job) {
      final s = job.chapterSpine;
      if (s == null || spines.contains(s)) return false;
      demoted.add(job);
      return true;
    });
    final background = _queues[ChapterPriority.background.index];
    for (final job in demoted.reversed) {
      job.priority = ChapterPriority.background;
      background.addFirst(job);
    }
  }

  @override
  Future<ChapterSummary> summary(int spine) async =>
      (await _submit(SummaryRequest(spine), ChapterPriority.target))!
          as ChapterSummary;

  @override
  Future<ChapterColors> colors(int spine, int styleEpoch) async {
    // Fechada ou falha: a `GalleyException` do estado vem antes da época.
    switch (_state) {
      case _State.disposed:
        throw const BookClosedException();
      case _State.failed:
        throw _fatal();
      case _State.running:
      case _State.restarting:
        break;
    }
    // Capítulo indisponível: a mesma falha não fatal dos outros pedidos,
    // qualquer que seja a época.
    if (_poisoned.contains(spine)) throw _unavailable(spine);
    final known = _epochs[styleEpoch];
    if (known == null || known.$1 != spine) {
      throw StateError(
        'época $styleEpoch do capítulo $spine desconhecida ou descartada',
      );
    }
    return (await _submit(
          ColorsRequest(spine, known.$2),
          ChapterPriority.target,
        ))!
        as ChapterColors;
  }

  @override
  Stream<(int, ChapterStats)> stats() {
    final jobs = <_Job>[];
    var cancelled = false;
    final out = StreamController<(int, ChapterStats)>(
      onCancel: () {
        // O assinante desistiu: os pedidos ainda na fila saem dela.
        cancelled = true;
        for (final job in jobs) {
          if (_queues[job.priority.index].remove(job)) {
            job.fail(const BookClosedException());
          }
        }
      },
    );
    var remaining = _spineLength;
    var failed = false;

    void finish() {
      if (cancelled) return;
      _submit(
        const FlushRequest(),
        ChapterPriority.background,
      ).then<void>((_) {}, onError: (Object _) {}).whenComplete(out.close);
    }

    if (remaining == 0) {
      finish();
      return out.stream;
    }
    for (var i = 0; i < _spineLength; i++) {
      _submit(StatsRequest(i), ChapterPriority.background, onQueued: jobs.add)
          .then<void>(
            (value) => out.add((i, value! as ChapterStats)),
            onError: (Object e) {
              if (_endsBook(e)) {
                if (!failed) out.addError(e);
                failed = true;
              } else {
                // Capítulo ilegível: estatística vazia.
                out.add((i, const ChapterStats([])));
              }
            },
          )
          .whenComplete(() {
            if (--remaining == 0) finish();
          });
    }
    return out.stream;
  }

  @override
  Stream<ChapterSearchResult> search(String query, SearchOptions options) {
    final token = _nextSearchToken++;
    final jobs = <_Job>[];
    var closed = false;
    void forget() {
      closed = true;
      _liveSearches.remove(token);
    }

    final out = StreamController<ChapterSearchResult>(
      onCancel: () {
        // O assinante desistiu: os pedidos ainda na fila saem dela, e a
        // resposta do em execução é descartada pelo `token`.
        forget();
        for (final job in jobs) {
          if (_queues[job.priority.index].remove(job)) {
            job.fail(const BookClosedException());
          }
        }
      },
    );
    if (_spineLength == 0) {
      forget();
      unawaited(out.close());
      return out.stream;
    }
    _liveSearches.add(token);
    // Em ordem de spine: o que chega fora de ordem espera aqui.
    final arrived = <int, ChapterSearchResult>{};
    var next = 0;
    void emit(int spine, ChapterSearchResult result) {
      if (closed) return;
      arrived[spine] = result;
      while (arrived.containsKey(next)) {
        out.add(arrived.remove(next)!);
        next++;
      }
      if (next == _spineLength) {
        forget();
        unawaited(out.close());
      }
    }

    final limit = options.maxResults + 1;
    final futures = _submitAll(
      [
        for (var i = 0; i < _spineLength; i++)
          SearchRequest(i, query, options, token, limit),
      ],
      ChapterPriority.background,
      // À frente das estatísticas da abertura ainda na fila; os capítulos
      // em `background` (layout ocioso) continuam à frente: são páginas.
      aheadOf: (job) => job.request is StatsRequest,
      onQueued: jobs.add,
    );
    for (final (i, future) in futures.indexed) {
      future.then<void>(
        (value) => emit(i, value! as ChapterSearchResult),
        onError: (Object e) {
          if (closed) return;
          if (_endsBook(e)) {
            forget();
            out.addError(e);
            unawaited(out.close());
          } else {
            // Capítulo ilegível, ou pedido perdido numa queda não fatal.
            emit(
              i,
              ChapterSearchResult(
                spine: i,
                token: token,
                matches: const [],
                more: false,
                failed: true,
              ),
            );
          }
        },
      );
    }
    return out.stream;
  }

  @override
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine) {
    final token = _nextQuoteToken++;
    final jobs = <_Job>[];
    var closed = false;
    void forget() {
      closed = true;
      _liveQuotes.remove(token);
    }

    final out = StreamController<ChapterQuoteResult>(
      onCancel: () {
        // O assinante desistiu: os pedidos ainda na fila saem dela, e a
        // resposta do em execução é descartada pelo `token`.
        forget();
        for (final job in jobs) {
          if (_queues[job.priority.index].remove(job)) {
            job.fail(const BookClosedException());
          }
        }
      },
    );
    final spines = bySpine.keys.toList();
    if (spines.isEmpty) {
      forget();
      unawaited(out.close());
      return out.stream;
    }
    if (_state == _State.disposed || _state == _State.failed) {
      // Antes dos vazios de fora do spine: o erro vem sozinho.
      forget();
      out.addError(
        _state == _State.disposed ? const BookClosedException() : _fatal(),
      );
      unawaited(out.close());
      return out.stream;
    }
    _liveQuotes.add(token);
    var remaining = spines.length;
    // Em ordem de chegada: cada resultado traz o seu capítulo.
    void emit(ChapterQuoteResult result) {
      if (closed) return;
      out.add(result);
      if (--remaining == 0) {
        forget();
        unawaited(out.close());
      }
    }

    // As consultas copiadas na chamada: o mapa do chamador pode mudar
    // depois, e o resultado de reserva tem o tamanho do pedido. Uma lista
    // repetida em vários capítulos (a etapa C da re-ancoragem) é copiada
    // uma vez só e vira um conjunto, que cruza o `SendPort` uma vez por
    // worker (ver `QuoteRequest.set`): o custo cresce com as consultas
    // distintas, não com consultas × capítulos.
    final uses = Map<List<QuoteQuery>, int>.identity();
    for (final spine in spines) {
      // Fora do spine não vai ao worker: não conta.
      if (spine < 0 || spine >= _spineLength) continue;
      uses.update(bySpine[spine]!, (n) => n + 1, ifAbsent: () => 1);
    }
    final copies = Map<List<QuoteQuery>, (List<QuoteQuery>, int)>.identity();
    QuoteRequest requestFor(int spine) {
      final list = bySpine[spine]!;
      final (queries, set) = copies.putIfAbsent(
        list,
        () => (
          List.unmodifiable(list),
          (uses[list] ?? 0) > 1 ? _nextQuoteSet++ : 0,
        ),
      );
      return QuoteRequest(spine, queries, token, set: set);
    }

    final requests = [for (final spine in spines) requestFor(spine)];
    ChapterQuoteResult empty(QuoteRequest r, {required bool failed}) =>
        ChapterQuoteResult(
          spine: r.spine,
          token: token,
          matches: List.filled(r.queries!.length, null),
          failed: failed,
        );
    // Capítulo fora do spine: sem pedido ao worker, sai vazio (não fatal, e
    // sem `failed`: não havia capítulo a ler).
    final valid = [
      for (final r in requests)
        if (r.spine >= 0 && r.spine < _spineLength) r,
    ];
    final futures = _submitAll(
      valid,
      ChapterPriority.background,
      // À frente das estatísticas da abertura ainda na fila, como a busca.
      aheadOf: (job) => job.request is StatsRequest,
      onQueued: jobs.add,
    );
    for (final r in requests) {
      if (r.spine < 0 || r.spine >= _spineLength) emit(empty(r, failed: false));
    }
    for (final (i, future) in futures.indexed) {
      final request = valid[i];
      future.then<void>(
        (value) => emit(value! as ChapterQuoteResult),
        onError: (Object e) {
          if (closed) return;
          if (_endsBook(e)) {
            forget();
            out.addError(e);
            unawaited(out.close());
          } else {
            // Capítulo ilegível, ou pedido perdido numa queda não fatal.
            emit(empty(request, failed: true));
          }
        },
      );
    }
    return out.stream;
  }

  @override
  Future<Set<String>> languages(int spine) async =>
      (await _submit(LanguagesRequest(spine), ChapterPriority.target))!
          as Set<String>;

  @override
  Future<int?> nodeOfId(int spine, String id) async =>
      await _submit(NodeOfIdRequest(spine, id), ChapterPriority.target) as int?;

  @override
  Future<Map<String, ImageSize?>> imageSizes(List<String> paths) async =>
      (await _submit(
            ImageSizesRequest(List.of(paths)),
            ChapterPriority.target,
          ))!
          as Map<String, ImageSize?>;

  @override
  Future<Uint8List?> resource(String path) async =>
      await _submit(ResourceRequest(path), ChapterPriority.target)
          as Uint8List?;

  @override
  Future<String?> digest(String path) async =>
      await _submit(DigestRequest(path), ChapterPriority.target) as String?;

  @override
  Future<RestyleKind> restyle(
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) async =>
      (await _submit(
            RestyleRequest(preferences, environment),
            ChapterPriority.target,
          ))!
          as RestyleKind;

  @override
  Future<void> dispose() async {
    if (_state == _State.disposed) return;
    _state = _State.disposed;
    final jobs = [?_current, for (final q in _queues) ...q];
    _current = null;
    _disarm();
    _respawnTimer?.cancel();
    _heldRespawn = null;
    for (final q in _queues) {
      q.clear();
    }
    for (final job in jobs) {
      job.fail(const BookClosedException());
    }
    _epochs.clear();
    _readingCache.clear();
    _liveSearches.clear();
    _liveQuotes.clear();
    try {
      await _channel.close();
    } finally {
      await _diagnostics.close();
      await _timings.close();
      await _readings.close();
      await _tocPlaces.close();
    }
  }

  // ------------------------------------------------------------- fila

  Future<Object?> _submit(
    WorkerRequest request,
    ChapterPriority priority, {
    int? chapterSpine,
    void Function(_Job job)? onQueued,
  }) {
    switch (_state) {
      case _State.disposed:
        return Future.error(const BookClosedException());
      case _State.failed:
        return Future.error(_fatal());
      case _State.running:
      case _State.restarting:
        // Capítulo indisponível: falha já, sem fila (nem esperar a
        // recriação do worker) e sem ir ao worker.
        final spine = requestSpine(request);
        if (spine != null && _poisoned.contains(spine)) {
          return Future.error(_unavailable(spine));
        }
        final job = _Job(
          request,
          priority,
          _clock.elapsedMicroseconds,
          chapterSpine: chapterSpine,
        );
        final queue = _queues[priority.index];
        if (priority == ChapterPriority.background &&
            request is ChapterRequest) {
          // Layout ocioso: páginas antes da varredura. À frente da busca, das
          // citações e das estatísticas já na fila (um pedido por capítulo
          // do livro), que senão prenderiam o passo serial do paginador.
          _insertAhead(
            queue,
            [job],
            (j) =>
                j.request is SearchRequest ||
                j.request is QuoteRequest ||
                j.request is StatsRequest,
          );
        } else {
          queue.add(job);
        }
        onQueued?.call(job);
        _pump();
        return job.completer.future;
    }
  }

  /// Põe [requests] na fila [priority], nesta ordem, à frente do primeiro
  /// pedido da fila para o qual [aheadOf] vale (no fim, se nenhum): uma
  /// passada só pela fila, qualquer que seja o número de pedidos.
  List<Future<Object?>> _submitAll(
    List<WorkerRequest> requests,
    ChapterPriority priority, {
    required bool Function(_Job job) aheadOf,
    required void Function(_Job job) onQueued,
  }) {
    switch (_state) {
      case _State.disposed:
        return [
          for (final _ in requests) Future.error(const BookClosedException()),
        ];
      case _State.failed:
        return [for (final _ in requests) Future.error(_fatal())];
      case _State.running:
      case _State.restarting:
        final now = _clock.elapsedMicroseconds;
        // Os de capítulo indisponível falham já, sem fila; os outros vão
        // à fila, na ordem dada.
        final futures = <Future<Object?>>[];
        final jobs = <_Job>[];
        for (final r in requests) {
          final spine = requestSpine(r);
          if (spine != null && _poisoned.contains(spine)) {
            futures.add(Future.error(_unavailable(spine)));
            continue;
          }
          final job = _Job(r, priority, now);
          jobs.add(job);
          futures.add(job.completer.future);
        }
        if (jobs.isEmpty) return futures;
        _insertAhead(_queues[priority.index], jobs, aheadOf);
        jobs.forEach(onQueued);
        _pump();
        return futures;
    }
  }

  /// Põe [jobs] em [queue], nesta ordem, à frente do primeiro pedido para
  /// o qual [aheadOf] vale (no fim, se nenhum).
  static void _insertAhead(
    ListQueue<_Job> queue,
    List<_Job> jobs,
    bool Function(_Job job) aheadOf,
  ) {
    final rest = <_Job>[];
    // Tira do fim da fila tudo a partir do primeiro de [aheadOf].
    final at = queue.toList().indexWhere(aheadOf);
    if (at >= 0) {
      while (queue.length > at) {
        rest.add(queue.removeLast());
      }
    }
    queue
      ..addAll(jobs)
      ..addAll(rest.reversed);
  }

  /// O próximo pedido da fila; os de capítulo indisponível (entraram na
  /// fila antes do envenenamento) falham aqui, sem ir ao worker.
  _Job? _takeNext() {
    while (true) {
      final queue = _queues.where((q) => q.isNotEmpty).firstOrNull;
      if (queue == null) return null;
      final job = queue.removeFirst();
      final spine = requestSpine(job.request);
      if (spine == null || !_poisoned.contains(spine)) return job;
      job.fail(_unavailable(spine));
    }
  }

  void _pump() {
    if (_state != _State.running || _current != null) return;
    final job = _takeNext();
    if (job == null) return;
    _current = job;
    final crash = _crashNext;
    _crashNext = false;
    final hang = _hangNext;
    _hangNext = false;
    final channel = _channel;
    final request = _withQuoteSet(_withKnownReading(job));
    job.sentAt = _clock.elapsedMicroseconds;
    onSendForTest?.call(request);
    _requestsSent++;
    _sent
      ..reset()
      ..start();
    final future = channel.execute(request, crash: crash, hang: hang);
    // O prazo conta desde o envio: a espera na fila não entra. Com o vigia
    // pausado, ele só é armado na volta (`resumeWatchdog`).
    if (!_watchPaused) _arm(channel, job);
    future.then(
      (reply) {
        if (!identical(_current, job) || !identical(_channel, channel)) {
          return;
        }
        final micros = _sent.elapsedMicroseconds;
        _current = null;
        _disarm();
        _deliver(job, reply, micros);
        _pump();
      },
      onError: (Object e) {
        if (e is WorkerDied) {
          // Em geral a morte já chegou por `onDeath` (idempotente).
          _onDeath(channel);
          return;
        }
        if (!identical(_current, job) || !identical(_channel, channel)) {
          return;
        }
        _current = null;
        _disarm();
        // Sem resposta, não se sabe se o worker guardou o conjunto.
        _workerQuoteSet = null;
        job.fail(
          WorkerFailedException(
            'failed to talk to the worker (${e.runtimeType})',
            fatal: false,
          ),
        );
        _pump();
      },
    );
  }

  /// O pedido de [job] com a versão do texto de leitura que o raiz tem
  /// agora (no worker atual: o cache é esvaziado quando ele cai).
  WorkerRequest _withKnownReading(_Job job) {
    final request = job.request;
    final spine = switch (request) {
      ChapterRequest(:final spine) || ReadingRequest(:final spine) => spine,
      _ => null,
    };
    if (spine == null) return request;
    final cached = _readingCache[spine];
    job.knownReading = cached?.reading;
    if (cached == null) return request;
    return switch (request) {
      final ChapterRequest r => r.withKnownReading(cached.version),
      final ReadingRequest r => r.withKnownReading(cached.version),
      _ => request,
    };
  }

  /// [request] sem as consultas, se é de um conjunto que o worker atual já
  /// guarda; senão, com elas (o worker passa a guardar o conjunto dele).
  /// Os pedidos chegam ao worker na ordem de envio: o que registra chega
  /// antes dos que só referenciam.
  WorkerRequest _withQuoteSet(WorkerRequest request) {
    if (request is! QuoteRequest || request.set == 0) return request;
    if (_workerQuoteSet == request.set) return request.withoutQueries();
    _workerQuoteSet = request.set;
    return request;
  }

  /// Guarda o texto de leitura [version] de [spine] (o [sent] pelo worker
  /// ou, sem ele, o que o raiz já tinha) e o devolve.
  ChapterReading _acceptReading(
    _Job job,
    int spine,
    int version,
    ChapterReading? sent,
  ) {
    final reading = sent ?? job.knownReading!;
    _readingCache
      ..remove(spine)
      ..[spine] = _CachedReading(version, reading);
    while (_readingCache.length > kRetainedMatchedChapters) {
      _readingCache.remove(_readingCache.keys.first);
    }
    return reading;
  }

  void _deliver(_Job job, WorkerReply reply, int replyMicros) {
    for (final d in reply.diagnostics) {
      if (_seen.add(d)) _diagnostics.add(d);
    }
    // Antes de olhar o erro e o pedido: o arquivo foi lido de qualquer jeito,
    // e o worker não os manda outra vez.
    reply.tocPlaces.forEach(_tocPlaces.add);
    final error = reply.error;
    if (error != null) {
      // Um pedido de citações que falhou pode ser o de um conjunto que o
      // worker não tem: o próximo registra de novo.
      if (job.request is QuoteRequest) _workerQuoteSet = null;
      // Teto de tamanho ou de nós: o capítulo nunca vai caber. Envenenado
      // já, sem queda e sem repetir o trabalho em outros pedidos; antes de
      // falhar o pedido, para quem o recebe já ver o capítulo indisponível.
      final spine = requestSpine(job.request);
      if (error is ArchiveLimitExceededException && spine != null) {
        _poison(spine);
      }
      job.fail(error);
      return;
    }
    final value = reply.value;
    switch (job.request) {
      case ChapterRequest(:final spine, :final epoch):
        final chapter = value! as PipelineChapter;
        _epochs[epoch] = (spine, chapter.representatives);
        _timings.add(
          ChapterTiming(
            spine: spine,
            styleEpoch: epoch,
            workerMicros: reply.micros,
            replyMicros: replyMicros,
            queueMicros: job.sentAt - job.queuedAt,
            // A de envio: um `focus` só mexe nos que ainda estão na fila.
            priority: job.priority,
          ),
        );
        final reading = _acceptReading(
          job,
          spine,
          chapter.readingVersion,
          chapter.reading,
        );
        if (!_readings.isClosed) _readings.add(reading);
      case ReadingRequest(:final spine):
        final r = value! as PipelineReading;
        job.completer.complete(
          _acceptReading(job, spine, r.version, r.reading),
        );
        return;
      case NoteFragmentRequest(:final epoch):
        if (value is PipelineNote) {
          _epochs[epoch] = (
            value.fragment.target.spineIndex,
            value.representatives,
          );
        }
      case TableFragmentRequest(:final spine, :final epoch):
        if (value is PipelineTable) {
          _epochs[epoch] = (spine, value.representatives);
        }
      case StatsRequest():
        _statsDelivered++;
        final stats = value! as PipelineStats;
        // Textos que o worker refez por chamadas novas de outros arquivos:
        // troca os que o raiz guarda (e os anuncia); os que saíram do
        // cache do raiz virão no próximo `reading`.
        for (final r in stats.readings) {
          final reading = r.reading!;
          final spine = reading.spine;
          if (!_readingCache.containsKey(spine)) continue;
          _readingCache[spine] = _CachedReading(r.version, reading);
          if (!_readings.isClosed) _readings.add(reading);
        }
        job.completer.complete(stats.stats);
        return;
      case SearchRequest(:final token):
        if (!_liveSearches.contains(token)) {
          // Busca cancelada: a resposta em voo é descartada.
          job.fail(const BookClosedException());
          return;
        }
      case QuoteRequest(:final token):
        if (!_liveQuotes.contains(token)) {
          // Lote cancelado: a resposta em voo é descartada.
          job.fail(const BookClosedException());
          return;
        }
      case RestyleRequest(:final preferences, :final environment):
        _preferences = preferences;
        _environment = environment;
        if (value == RestyleKind.metrics) _epochs.clear();
        // Depois de um restyle de métricas, o texto guardado volta a ser
        // conferido pelo worker (sem cópia se não mudou). Só de cor, o
        // texto não muda (não depende de cor): segue valendo.
        if (value != RestyleKind.colorsOnly) {
          for (final cached in _readingCache.values) {
            cached.verified = false;
          }
        }
      default:
        break;
    }
    job.completer.complete(value);
  }

  // ---------------------------------------------------------- quedas

  void _attach(WorkerChannel channel) {
    channel.onDeath = () => _onDeath(channel);
  }

  /// O prazo de [job] estourou em [channel]: mata o worker e segue como
  /// queda durante o pedido.
  void _onTimeout(WorkerChannel channel, _Job job) {
    if (!identical(_current, job) ||
        !identical(_channel, channel) ||
        _state != _State.running) {
      return;
    }
    final request = job.request;
    final spine = requestSpine(request);
    _report(
      DiagnosticCodes.readerWorkerTimedOut,
      DiagnosticSeverity.warning,
      spine == null
          ? 'Request ${request.runtimeType} timed out; the chapter '
                'worker was killed.'
          : 'Request ${request.runtimeType} for chapter $spine timed '
                'out; the chapter worker was killed.',
    );
    channel.kill();
    _onDeath(channel);
  }

  /// Arma o prazo de [job], em voo em [channel], pelo tamanho do
  /// capítulo dele.
  void _arm(WorkerChannel channel, _Job job) {
    final spine = requestSpine(job.request);
    _deadline = _watchClock.timer(
      _deadlines.of(
        chapterBytes: spine == null
            ? null
            : (spine >= 0 && spine < _chapterBytes.length
                  ? _chapterBytes[spine]
                  : 0),
        debugBuild: _debugBuild,
      ),
      () => _onTimeout(channel, job),
    );
  }

  /// Desarma o prazo do pedido em voo.
  void _disarm() {
    _deadline?.cancel();
    _deadline = null;
  }

  void _onDeath(WorkerChannel channel) {
    if (!identical(channel, _channel) || _state != _State.running) return;
    final inFlight = _current;
    _current = null;
    _disarm();
    // As versões de texto e o conjunto de citações são do worker que caiu.
    _readingCache.clear();
    _workerQuoteSet = null;
    final spine = inFlight == null ? null : requestSpine(inFlight.request);
    var wait = Duration.zero;
    if (inFlight != null && spine != null) {
      // Queda atribuída: não gasta o orçamento da sessão.
      final deaths = (_chapterDeaths[spine] ?? 0) + 1;
      _chapterDeaths[spine] = deaths;
      // `retried` é só defesa: um pedido repetido já implica a 2ª queda do
      // capítulo. O `queueMicros` do repetido inclui a 1ª tentativa.
      if (deaths >= kChapterDeathLimit || inFlight.retried) {
        inFlight.fail(_unavailable(spine));
        if (_poison(spine)) return;
      } else {
        // Repetido uma vez, à frente da sua fila, no worker novo.
        inFlight.retried = true;
        _queues[inFlight.priority.index].addFirst(inFlight);
      }
    } else {
      final budget = _spendSessionDeath();
      if (budget == null) {
        inFlight?.fail(_fatal());
        _fail(_budgetSpent);
        return;
      }
      wait = budget;
      inFlight?.fail(
        WorkerFailedException(
          'The worker crashed while handling ${inFlight.request.runtimeType}.',
          fatal: false,
        ),
      );
    }
    // O `reader.workerRestarted` sai quando o worker novo nasce (`_respawn`),
    // não aqui: com o app oculto, a recriação espera a volta.
    _state = _State.restarting;
    _respawn(wait);
  }

  /// Gasta uma queda sem culpado: a espera antes da recriação, ou `null`
  /// se o orçamento acabou.
  Duration? _spendSessionDeath() {
    _sessionDeaths++;
    if (_sessionDeaths > kSessionDeathBudget) return null;
    return _respawnWaits[_sessionDeaths - 1];
  }

  /// Recria o worker depois de [wait] (já, sem espera). Uma falha ao
  /// recriar é queda sem culpado: tenta de novo com a espera seguinte.
  void _respawn(Duration wait) {
    if (_watchPaused) {
      // App oculto: a recriação espera a volta (`resumeWatchdog`).
      _heldRespawn = wait;
      return;
    }
    if (wait > Duration.zero) {
      _respawnWait = wait;
      _respawnTimer = _watchClock.timer(wait, () {
        _respawnTimer = null;
        if (_state == _State.restarting) _respawn(Duration.zero);
      });
      return;
    }
    _spawn(_preferences, _environment).then(
      (fresh) {
        if (_state != _State.restarting) {
          unawaited(fresh.close());
          return;
        }
        _channel = fresh;
        _attach(fresh);
        _state = _State.running;
        // Um por queda: as tentativas que falharam não chegam aqui.
        _report(
          DiagnosticCodes.readerWorkerRestarted,
          DiagnosticSeverity.warning,
          'The chapter worker crashed and was restarted.',
        );
        _pump();
      },
      onError: (Object _) {
        if (_state != _State.restarting) return;
        final next = _spendSessionDeath();
        if (next == null) {
          _fail(_budgetSpent);
        } else {
          _respawn(next);
        }
      },
    );
  }

  /// Torna [spine] indisponível na sessão; `true` se o livro ficou tóxico
  /// (o leitor falhou).
  bool _poison(int spine) {
    _poisoned.add(spine);
    if (_poisoned.length < kPoisonedChapterLimit) return false;
    _fail(
      '$kPoisonedChapterLimit chapters became unavailable (the book '
      'seems corrupted); the reader cannot continue.',
    );
    return true;
  }

  WorkerFailedException _unavailable(int spine) =>
      WorkerFailedException('chapter $spine unavailable', fatal: false);

  static const String _budgetSpent =
      'The chapter worker crashed more times than the session allows; the '
      'reader cannot continue.';

  /// Encerra o leitor; [reason] é a mensagem do `reader.workerFailed` (vira
  /// o erro do `ReaderFailed`).
  void _fail(String reason) {
    _state = _State.failed;
    _disarm();
    _respawnTimer?.cancel();
    _respawnTimer = null;
    _heldRespawn = null;
    _report(
      DiagnosticCodes.readerWorkerFailed,
      DiagnosticSeverity.error,
      reason,
    );
    final jobs = [for (final q in _queues) ...q];
    for (final q in _queues) {
      q.clear();
    }
    for (final job in jobs) {
      job.fail(_fatal());
    }
    unawaited(_channel.close().catchError((Object _) {}));
  }

  WorkerFailedException _fatal() =>
      WorkerFailedException('The chapter worker failed.');

  void _report(String code, DiagnosticSeverity severity, String message) {
    if (_diagnostics.isClosed) return;
    _diagnostics.add(
      Diagnostic(severity: severity, code: code, message: message),
    );
  }

  bool _endsBook(Object e) =>
      e is BookClosedException || (e is WorkerFailedException && e.fatal);
}

/// Um texto de leitura guardado no raiz: a versão do worker e se já foi
/// conferido depois do último `restyle`.
final class _CachedReading {
  _CachedReading(this.version, this.reading);

  final int version;
  final ChapterReading reading;

  /// `false` depois de um `restyle`: o próximo `reading` confere com o
  /// worker.
  bool verified = true;
}
