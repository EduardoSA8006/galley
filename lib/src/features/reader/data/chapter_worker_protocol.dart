/// Protocolo do worker de capítulos (spec §8.14.1): os pedidos que o raiz
/// manda, a resposta que volta e o núcleo que os atende sobre um
/// [ChapterPipeline]. Tudo aqui é copiável pelo `SendPort` (sem closures).
library;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:meta/meta.dart';

/// Um pedido ao worker.
sealed class WorkerRequest {
  const WorkerRequest();
}

/// O capítulo (item do spine) de [request]; `null` nos pedidos sem
/// capítulo (`Restyle`, `ImageSizes`, `Resource`, `Digest`, `Flush`). Dá o
/// prazo do vigia e a quem se atribui uma queda durante o pedido.
int? requestSpine(WorkerRequest request) => switch (request) {
  ChapterRequest(:final spine) ||
  ReadingRequest(:final spine) ||
  NoteFragmentRequest(:final spine) ||
  TableFragmentRequest(:final spine) ||
  SummaryRequest(:final spine) ||
  ColorsRequest(:final spine) ||
  StatsRequest(:final spine) ||
  LanguagesRequest(:final spine) ||
  NodeOfIdRequest(:final spine) ||
  SearchRequest(:final spine) ||
  QuoteRequest(:final spine) => spine,
  RestyleRequest() ||
  ImageSizesRequest() ||
  ResourceRequest() ||
  DigestRequest() ||
  FlushRequest() => null,
};

/// `chapter`: o capítulo [spine] com a época [epoch] (dada pelo raiz, que
/// numera as épocas de todas as encarnações do worker).
final class ChapterRequest extends WorkerRequest {
  /// Cria o pedido.
  const ChapterRequest(this.spine, this.epoch, {this.knownReading = 0});

  /// Item do spine.
  final int spine;

  /// Época do estilo entregue.
  final int epoch;

  /// Versão do texto de leitura de [spine] que o raiz já tem (0 =
  /// nenhuma): se é a atual, o texto não vem na resposta.
  final int knownReading;

  /// O mesmo pedido com [knownReading].
  ChapterRequest withKnownReading(int knownReading) =>
      ChapterRequest(spine, epoch, knownReading: knownReading);
}

/// `reading`: o texto de leitura de [spine] (sem caixas).
final class ReadingRequest extends WorkerRequest {
  /// Cria o pedido.
  const ReadingRequest(this.spine, {this.knownReading = 0});

  /// Item do spine.
  final int spine;

  /// Versão que o raiz já tem (0 = nenhuma); ver [ChapterRequest].
  final int knownReading;

  /// O mesmo pedido com [knownReading].
  ReadingRequest withKnownReading(int knownReading) =>
      ReadingRequest(spine, knownReading: knownReading);
}

/// `noteFragment`: a nota chamada pelo `<a>` [callElement] de [spine].
final class NoteFragmentRequest extends WorkerRequest {
  /// Cria o pedido.
  const NoteFragmentRequest(
    this.spine,
    this.callElement, {
    required this.callSuperscript,
    required this.epoch,
  });

  /// Item do spine da chamada.
  final int spine;

  /// O elemento `<a>` da chamada.
  final int callElement;

  /// A chamada está em sobrescrito (calculado no raiz).
  final bool callSuperscript;

  /// Época do estilo do fragmento.
  final int epoch;
}

/// `tableFragment`: a tabela do elemento [tableElement] de [spine].
final class TableFragmentRequest extends WorkerRequest {
  /// Cria o pedido.
  const TableFragmentRequest(
    this.spine,
    this.tableElement, {
    required this.epoch,
  });

  /// Item do spine.
  final int spine;

  /// O elemento da tabela.
  final int tableElement;

  /// Época do estilo do fragmento.
  final int epoch;
}

/// `summary` de [spine].
final class SummaryRequest extends WorkerRequest {
  /// Cria o pedido.
  const SummaryRequest(this.spine);

  /// Item do spine.
  final int spine;
}

/// `colors`: a paleta atual de [spine] no espaço de [representatives].
final class ColorsRequest extends WorkerRequest {
  /// Cria o pedido.
  const ColorsRequest(this.spine, this.representatives);

  /// Item do spine.
  final int spine;

  /// Os representantes da época pedida (guardados no raiz).
  final StyleRepresentatives representatives;
}

/// A estatística de [spine].
final class StatsRequest extends WorkerRequest {
  /// Cria o pedido.
  const StatsRequest(this.spine);

  /// Item do spine.
  final int spine;
}

/// `BookStyleContext.flush` (fim das estatísticas).
final class FlushRequest extends WorkerRequest {
  /// Cria o pedido.
  const FlushRequest();
}

/// `languages` de [spine].
final class LanguagesRequest extends WorkerRequest {
  /// Cria o pedido.
  const LanguagesRequest(this.spine);

  /// Item do spine.
  final int spine;
}

/// `nodeOfId`.
final class NodeOfIdRequest extends WorkerRequest {
  /// Cria o pedido.
  const NodeOfIdRequest(this.spine, this.id);

  /// Item do spine.
  final int spine;

  /// O `id` procurado.
  final String id;
}

/// `imageSizes`.
final class ImageSizesRequest extends WorkerRequest {
  /// Cria o pedido.
  const ImageSizesRequest(this.paths);

  /// Caminhos das imagens.
  final List<String> paths;
}

/// `resource`.
final class ResourceRequest extends WorkerRequest {
  /// Cria o pedido.
  const ResourceRequest(this.path);

  /// Caminho do recurso.
  final String path;
}

/// `digest`.
final class DigestRequest extends WorkerRequest {
  /// Cria o pedido.
  const DigestRequest(this.path);

  /// Caminho do recurso.
  final String path;
}

/// `search`: a busca de [query] no capítulo [spine]. A resposta é um
/// `ChapterSearchResult` com o [token] ecoado (a supervisão descarta a de
/// uma busca cancelada).
final class SearchRequest extends WorkerRequest {
  /// Cria o pedido.
  const SearchRequest(
    this.spine,
    this.query,
    this.options,
    this.token,
    this.limit,
  );

  /// Item do spine.
  final int spine;

  /// A consulta, como o usuário a deu (o worker a normaliza).
  final String query;

  /// Caixa, acentos e teto da busca.
  final SearchOptions options;

  /// A busca do raiz a que o pedido pertence.
  final int token;

  /// Resultados no máximo (o raiz pede `maxResults + 1`).
  final int limit;
}

/// `quotes`: o casamento das citações [queries] no capítulo [spine]. A
/// resposta é um `ChapterQuoteResult` com o [token] ecoado (a supervisão
/// descarta a de um lote cancelado).
///
/// Uma lista de consultas repetida em vários capítulos (a etapa C da
/// re-ancoragem: as mesmas ~5000 citações em cada capítulo do livro) é um
/// conjunto [set]: cruza o `SendPort` uma vez, no primeiro pedido dele ao
/// worker, que o guarda; os pedidos seguintes vão sem [queries] e o worker
/// usa o guardado. A cópia de cada envio roda no remetente (o raiz).
final class QuoteRequest extends WorkerRequest {
  /// Cria o pedido.
  const QuoteRequest(this.spine, this.queries, this.token, {this.set = 0})
    : assert(queries != null || set != 0, 'sem consultas nem conjunto');

  /// Item do spine.
  final int spine;

  /// As consultas do capítulo, na ordem do resultado; `null` quando o
  /// worker já guarda o conjunto [set].
  final List<QuoteQuery>? queries;

  /// O lote do raiz a que o pedido pertence.
  final int token;

  /// O conjunto de [queries] (0 = avulsas, o worker não as guarda). Com
  /// [queries], o worker passa a guardar este conjunto no lugar do
  /// anterior (um só por vez).
  final int set;

  /// O mesmo pedido sem as consultas (o worker já tem o conjunto [set]).
  QuoteRequest withoutQueries() => QuoteRequest(spine, null, token, set: set);
}

/// `restyle`.
final class RestyleRequest extends WorkerRequest {
  /// Cria o pedido.
  const RestyleRequest(this.preferences, this.environment);

  /// Preferências novas.
  final ReaderPreferences preferences;

  /// Ambiente novo.
  final StyleEnvironment environment;
}

/// A resposta a um pedido: o valor ou a `GalleyException` (o próprio
/// objeto, com `path`, `algorithms` etc.), os diagnósticos emitidos ao
/// atendê-lo, os lugares do sumário nos arquivos que ele leu pela primeira
/// vez e o tempo de cálculo no worker.
final class WorkerReply {
  /// Cria a resposta.
  const WorkerReply({
    required this.value,
    required this.error,
    required this.diagnostics,
    required this.micros,
    this.tocPlaces = const [],
  });

  /// O resultado (`null` com [error]).
  final Object? value;

  /// A falha do pedido, se houve.
  final GalleyException? error;

  /// Diagnósticos emitidos ao atender o pedido (sem deduplicar).
  final List<Diagnostic> diagnostics;

  /// Tempo de cálculo no worker (µs).
  final int micros;

  /// Os lugares do sumário nos arquivos lidos pela primeira vez ao atender o
  /// pedido (também com [error]).
  final List<TocPlaces> tocPlaces;

  /// A mesma resposta com outro [value].
  WorkerReply withValue(Object? value) => WorkerReply(
    value: value,
    error: error,
    diagnostics: diagnostics,
    micros: micros,
    tocPlaces: tocPlaces,
  );
}

/// O lado do worker: um [ChapterPipeline] e o coletor dos diagnósticos de
/// cada pedido. Atende um pedido de cada vez.
final class ChapterWorkerCore {
  ChapterWorkerCore._(this._pipeline, this._sink);

  /// Abre o núcleo sobre [book]: reabre-o pela origem (com os limites da
  /// abertura) quando há origem, como o worker em isolate faz; sem origem,
  /// usa [book] direto (sem fechá-lo no fim).
  static Future<ChapterWorkerCore> forBook(
    EpubBook book, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
  }) async {
    final origin = book.origin;
    final sink = _ReplySink();
    final own = origin == null ? null : await reopenBook(origin, sink);
    return _start(
      own ?? book,
      owns: own != null,
      sink: sink,
      preferences: preferences,
      environment: environment,
    );
  }

  /// Abre o núcleo sobre o livro já reaberto pelo worker ([book], do
  /// worker, fechado em [close]); [sink] é o que a reabertura recebeu.
  static Future<ChapterWorkerCore> forOwnBook(
    EpubBook book,
    ReplySink sink, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
  }) => _start(
    book,
    owns: true,
    sink: sink as _ReplySink,
    preferences: preferences,
    environment: environment,
  );

  static Future<ChapterWorkerCore> _start(
    EpubBook book, {
    required bool owns,
    required _ReplySink sink,
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
  }) async {
    final pipeline = await ChapterPipeline.start(
      book,
      preferences: preferences,
      environment: environment,
      sink: sink,
      ownsBook: owns,
    );
    return ChapterWorkerCore._(pipeline, sink);
  }

  /// Coletor para a reabertura do livro em [forOwnBook].
  static ReplySink newSink() => _ReplySink();

  final ChapterPipeline _pipeline;
  final _ReplySink _sink;

  /// Atende [request]. Nunca lança: a `GalleyException` vai em
  /// [WorkerReply.error]; um defeito interno vira
  /// `WorkerFailedException(fatal: false)` (só aquele pedido falha).
  Future<WorkerReply> execute(WorkerRequest request) async {
    final watch = Stopwatch()..start();
    Object? value;
    GalleyException? error;
    try {
      value = await _run(request);
    } on GalleyException catch (e) {
      error = e;
    } on Object catch (e) {
      error = WorkerFailedException(
        'internal error in the worker (${e.runtimeType}) while handling '
        '${request.runtimeType}',
        fatal: false,
      );
    }
    return WorkerReply(
      value: value,
      error: error,
      diagnostics: _sink.take(),
      micros: watch.elapsedMicroseconds,
      tocPlaces: _pipeline.takeTocPlaces(),
    );
  }

  Future<Object?> _run(WorkerRequest request) => switch (request) {
    ChapterRequest(:final spine, :final epoch, :final knownReading) =>
      _pipeline.chapter(spine, epoch: epoch, knownReading: knownReading),
    ReadingRequest(:final spine, :final knownReading) => _pipeline.reading(
      spine,
      knownReading: knownReading,
    ),
    NoteFragmentRequest(
      :final spine,
      :final callElement,
      :final callSuperscript,
      :final epoch,
    ) =>
      _pipeline.noteFragment(
        spine,
        callElement,
        callSuperscript: callSuperscript,
        epoch: epoch,
      ),
    TableFragmentRequest(:final spine, :final tableElement, :final epoch) =>
      _pipeline.tableFragment(spine, tableElement, epoch: epoch),
    SummaryRequest(:final spine) => _pipeline.summary(spine),
    ColorsRequest(:final spine, :final representatives) => _pipeline.colors(
      spine,
      representatives,
    ),
    StatsRequest(:final spine) => _pipeline.stats(spine),
    FlushRequest() => Future.sync(_pipeline.flushStyleDiagnostics),
    LanguagesRequest(:final spine) => _pipeline.languages(spine),
    NodeOfIdRequest(:final spine, :final id) => _pipeline.nodeOfId(spine, id),
    ImageSizesRequest(:final paths) => _pipeline.imageSizes(paths),
    ResourceRequest(:final path) => _pipeline.resource(path),
    DigestRequest(:final path) => _pipeline.digest(path),
    RestyleRequest(:final preferences, :final environment) => _pipeline.restyle(
      preferences,
      environment,
    ),
    SearchRequest(
      :final spine,
      :final query,
      :final options,
      :final token,
      :final limit,
    ) =>
      _pipeline.search(spine, query, options, limit: limit, token: token),
    final QuoteRequest r => _pipeline.matchQuotes(
      r.spine,
      _quotesOf(r),
      token: r.token,
    ),
  };

  // O conjunto de citações guardado (ver [QuoteRequest]): um só, trocado
  // pelo próximo registrado e solto no [close].
  int _quoteSet = 0;
  List<QuoteQuery>? _quoteSetQueries;

  /// O conjunto guardado (0 = nenhum; só testes).
  @visibleForTesting
  int get quoteSetForTest => _quoteSetQueries == null ? 0 : _quoteSet;

  /// As consultas de [r]: as que vieram (guardadas, se são de um
  /// conjunto) ou as do conjunto guardado. Um conjunto que o worker não
  /// tem é defeito da supervisão (só o pedido falha).
  List<QuoteQuery> _quotesOf(QuoteRequest r) {
    final queries = r.queries;
    if (queries != null) {
      if (r.set != 0) {
        _quoteSet = r.set;
        _quoteSetQueries = queries;
      }
      return queries;
    }
    final held = _quoteSetQueries;
    if (held == null || _quoteSet != r.set) {
      throw StateError('conjunto de citações ${r.set} não registrado');
    }
    return held;
  }

  /// Fecha o livro, se é do worker.
  Future<void> close() {
    _quoteSet = 0;
    _quoteSetQueries = null;
    return _pipeline.close();
  }
}

/// O coletor dos diagnósticos de um pedido (opaco fora deste arquivo).
sealed class ReplySink implements DiagnosticSink {}

final class _ReplySink implements ReplySink {
  final List<Diagnostic> _pending = [];

  @override
  void report(Diagnostic diagnostic) => _pending.add(diagnostic);

  List<Diagnostic> take() {
    final out = List<Diagnostic>.of(_pending);
    _pending.clear();
    return out;
  }
}
