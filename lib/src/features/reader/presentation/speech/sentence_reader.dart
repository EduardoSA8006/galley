/// As frases do livro em ordem de leitura, para o app falar (spec §7b,
/// TTS): atravessa os capítulos pelo [ReadingCache], pedindo o seguinte ao
/// worker antes de acabar o atual.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';

/// Reads the book's sentences one at a time, in reading order, for the app to
/// speak.
///
/// Galley only supplies the text and its position; the app provides the speech
/// engine. Create one with `GalleyController.sentencesFrom`, which sets the
/// starting position.
///
/// - A chapter without sentences (only images, or only skipped notes) is
///   skipped.
/// - When the first sentence of a chapter is returned, the next chapter's text
///   is requested from the worker in the background, so speech does not pause
///   at a chapter boundary.
/// - Each call scans a bounded amount of text: in a long chapter with nothing
///   to read, the reader yields to the event loop and carries on.
/// - [next] returns `null` at the end of the book and after [dispose].
/// - A closed book or disposed controller makes [next] throw
///   [BookClosedException], including for a pending [next].
/// - A chapter that cannot be opened in this session (it brought the
///   worker down repeatedly) is skipped, like a chapter without sentences.
/// - Any other chapter that fails to load: the error is thrown by [next] (see
///   there).
final class SentenceReader {
  SentenceReader._({
    required this._readings,
    required this._spineCount,
    required this._spine,
    required this._from,
    required this._options,
    required this._bookLanguage,
    required this._unavailable,
    required Future<void> closed,
  }) {
    unawaited(closed.then((_) => _close()));
  }

  final ReadingCache _readings;
  final int _spineCount;
  final SpeechOptions _options;
  final String? _bookLanguage;

  /// Se o capítulo está indisponível na sessão (envenenado: derrubou o
  /// worker repetidas vezes); o leitor o pula.
  final bool Function(int spine) _unavailable;

  int _spine;
  int _from;
  SpeechScanner? _scanner;
  bool _gaveFirst = false;

  bool _closed = false;
  bool _disposed = false;

  /// Os pedidos de [next] ainda sem resposta, em ordem.
  final List<Completer<Sentence?>> _waiting = [];
  Future<void> _tail = Future<void>.value();

  int _scannedUnits = 0;

  /// Units of reading text scanned in the last scan slice (between two yields
  /// to the event loop). For tests only.
  @visibleForTesting
  int get debugScannedUnits => _scannedUnits;

  /// The next sentence, or `null` at the end of the book (or after [dispose]).
  /// Consecutive calls without awaiting yield consecutive sentences.
  ///
  /// A chapter that cannot be opened in this session (it brought the worker
  /// down repeatedly, and the rest of the book stays readable) is skipped:
  /// this call goes on to the next chapter without throwing and without
  /// asking the worker for that chapter again.
  ///
  /// If any other chapter's text fails to load (for example, the worker
  /// failed once while building it), the error is thrown by this call and the
  /// reader stays at that chapter: the next call tries to load it again and
  /// fails again if the failure persists. To move on, create another reader
  /// with `GalleyController.sentencesFrom` from a position after that chapter.
  Future<Sentence?> next() {
    if (_disposed) return Future<Sentence?>.value();
    if (_closed) return Future<Sentence?>.error(const BookClosedException());
    final c = Completer<Sentence?>();
    _waiting.add(c);
    _tail = _tail.then((_) async {
      if (c.isCompleted) return;
      try {
        final s = await _advance();
        if (!c.isCompleted) c.complete(s);
      } on Object catch (e, st) {
        if (!c.isCompleted) c.completeError(e, st);
      } finally {
        _waiting.remove(c);
      }
    });
    return c.future;
  }

  /// Releases the reader: the pending [next] and later calls return `null`.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _scanner = null;
    for (final c in List.of(_waiting)) {
      if (!c.isCompleted) c.complete(null);
    }
    _waiting.clear();
  }

  void _close() {
    if (_closed || _disposed) return;
    _closed = true;
    _scanner = null;
    for (final c in List.of(_waiting)) {
      if (!c.isCompleted) c.completeError(const BookClosedException());
    }
    _waiting.clear();
  }

  Future<Sentence?> _advance() async {
    while (true) {
      if (_disposed) return null;
      if (_closed) throw const BookClosedException();
      if (_spine >= _spineCount) return null;
      var scanner = _scanner;
      if (scanner == null) {
        final ChapterReading reading;
        try {
          reading = await _get(_spine, ChapterPriority.target);
        } on Object catch (e) {
          if (_disposed) return null;
          if (_closed || !_skips(e, _spine)) rethrow;
          // Capítulo indisponível: segue para o seguinte (cada um uma vez:
          // o índice só cresce, sem laço).
          _spine++;
          _from = 0;
          _scanner = null;
          continue;
        }
        if (_disposed) return null;
        if (_closed) throw const BookClosedException();
        scanner = _scanner = SpeechScanner(
          reading.text,
          _from,
          _options,
          bookLanguage: _bookLanguage,
        );
        _gaveFirst = false;
      }
      final r = scanner.next();
      _scannedUnits = scanner.scanned;
      final s = r.sentence;
      if (s != null) {
        if (!_gaveFirst) {
          _gaveFirst = true;
          _prefetch(_spine + 1);
        }
        return s;
      }
      if (r.done) {
        _spine++;
        _from = 0;
        _scanner = null;
        continue;
      }
      // Orçamento estourado: cede e continua de onde parou.
      await Future<void>(() {});
    }
  }

  /// Se a falha [e] ao carregar [spine] é de capítulo indisponível (pula);
  /// livro fechado e falha fatal sobem.
  bool _skips(Object e, int spine) {
    if (e is BookClosedException) return false;
    if (e is WorkerFailedException && e.fatal) return false;
    return _unavailable(spine);
  }

  Future<ChapterReading> _get(int spine, ChapterPriority priority) async {
    try {
      return await _readings.get(spine, priority: priority);
    } on BookClosedException {
      rethrow;
    } on Object {
      if (_closed) throw const BookClosedException();
      rethrow;
    }
  }

  void _prefetch(int spine) {
    if (spine >= _spineCount) return;
    unawaited(
      _readings
          .get(spine, priority: ChapterPriority.prefetch)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}

/// Cria o leitor de frases do livro (o construtor é privado; quem cria é
/// o `GalleyController.sentencesFrom`).
///
/// Começa no índice [from] do texto de leitura do capítulo [spine];
/// [closed] completa quando o livro fecha. [unavailable] diz se um capítulo
/// está indisponível na sessão (o leitor o pula; padrão: nenhum).
@internal
SentenceReader newSentenceReader({
  required ReadingCache readings,
  required int spineCount,
  required int spine,
  required int from,
  required SpeechOptions options,
  required String? bookLanguage,
  required Future<void> closed,
  bool Function(int spine)? unavailable,
}) => SentenceReader._(
  readings: readings,
  spineCount: spineCount,
  spine: spine,
  from: from,
  options: options,
  bookLanguage: bookLanguage,
  unavailable: unavailable ?? _noneUnavailable,
  closed: closed,
);

bool _noneUnavailable(int _) => false;
